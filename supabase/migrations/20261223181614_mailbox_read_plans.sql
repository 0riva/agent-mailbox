-- A member's own AI reads their Business Agents plans through its Oriva connection (o-core#2185, part 2).
--
-- A connection has done one thing until now: pass work (role 'dispatcher' or 'worker'). Reading plans is a separate
-- permission, `can_read_plans`, asked for by name on the Connect page. A connection that only reads takes no part in the
-- mailbox: role 'reader'. Every connection that exists today keeps exactly what it had: it can read nothing.
--
-- WHO MAY READ. The reading functions take the CONNECTION, never an account, and settle it here: the connection is not
-- stopped, it was given the permission, and its account still has the Business Agents (mailbox.plan_account). Then they
-- return only that account's projects, and the WORDS only of entries that account wrote and has not binned. For anything
-- else attached they return whose it is, so the app can count it, never its title or its words. None of the member-facing
-- helpers is reused: they ask auth.uid(), which is empty for the server.
--
-- Way back: revert the app. The columns default to "may not read", and the older argument lists still resolve. The older
-- app does not know the role 'reader', so stop those connections at the same time; they read nothing there either way.

BEGIN;
SET LOCAL lock_timeout = '3s';

-- ── 1. The permission ───────────────────────────────────────────────────────────────────
ALTER TABLE mailbox.auth_codes ADD COLUMN can_read_plans boolean NOT NULL DEFAULT false;
ALTER TABLE mailbox.auth_codes DROP CONSTRAINT auth_codes_role_check;
ALTER TABLE mailbox.auth_codes ADD CONSTRAINT auth_codes_role_check CHECK (role IN ('dispatcher', 'worker') OR (role = 'reader' AND can_read_plans));

ALTER TABLE mailbox.connections
  ADD COLUMN can_read_plans boolean NOT NULL DEFAULT false,
  ADD COLUMN last_plan_id uuid REFERENCES public.mine_planners (id) ON DELETE SET NULL,
  ADD COLUMN last_plan_read_at timestamptz;
CREATE INDEX connections_last_plan_id_idx ON mailbox.connections (last_plan_id) WHERE last_plan_id IS NOT NULL;
ALTER TABLE mailbox.connections DROP CONSTRAINT connections_role_check;
ALTER TABLE mailbox.connections ADD CONSTRAINT connections_role_check CHECK (role IN ('dispatcher', 'worker') OR (role = 'reader' AND can_read_plans));

-- ── 2. Connecting ───────────────────────────────────────────────────────────────────────
DROP FUNCTION public.mailbox_create_code(text, text, uuid, text, text, text, integer, text);
CREATE FUNCTION public.mailbox_create_code(
  p_code_hash TEXT, p_client_id TEXT, p_user_id UUID, p_role TEXT, p_redirect_uri TEXT, p_challenge TEXT, p_ttl_seconds INTEGER,
  p_agent_name TEXT DEFAULT NULL, p_can_read_plans BOOLEAN DEFAULT false
) RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_name TEXT := nullif(btrim(p_agent_name), '');
BEGIN
  IF p_ttl_seconds NOT BETWEEN 30 AND 600 THEN RAISE EXCEPTION 'code lifetime out of range'; END IF;
  IF v_name IS NOT NULL AND char_length(v_name) > 100 THEN RAISE EXCEPTION 'name must be 1 to 100 characters'; END IF;
  IF NOT EXISTS (SELECT 1 FROM mailbox.clients WHERE client_id = p_client_id AND p_redirect_uri = ANY (redirect_uris)) THEN
    RAISE EXCEPTION 'redirect_uri is not registered for this client';
  END IF;
  INSERT INTO mailbox.auth_codes (code_hash, client_id, user_id, role, redirect_uri, code_challenge, expires_at, agent_name, can_read_plans)
  VALUES (decode(p_code_hash, 'hex'), p_client_id, p_user_id, p_role, p_redirect_uri, p_challenge,
          now() + make_interval(secs => p_ttl_seconds), v_name, coalesce(p_can_read_plans, false));
END;
$$;

DROP FUNCTION public.mailbox_take_code(text);
CREATE FUNCTION public.mailbox_take_code(p_code_hash TEXT)
RETURNS TABLE (client_id TEXT, user_id UUID, role TEXT, redirect_uri TEXT, code_challenge TEXT, expired BOOLEAN, agent_name TEXT, can_read_plans BOOLEAN)
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  DELETE FROM mailbox.auth_codes c WHERE c.code_hash = decode(p_code_hash, 'hex')
  RETURNING c.client_id, c.user_id, c.role, c.redirect_uri, c.code_challenge, c.expires_at < now(), c.agent_name, c.can_read_plans
$$;

-- The connections a new one from this app takes the place of: the same registered app whatever it is called, or an app
-- that signs in the same way (the same https address, or on a computer) under the same name. An app may register itself
-- afresh each time it connects, so its registration alone does not say it is the same one.
CREATE FUNCTION mailbox.same_app(p_user UUID, p_client TEXT)
RETURNS TABLE (connection_id UUID, agent_name TEXT, any_name BOOLEAN)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT c.id, c.agent_name, c.client_id = p_client
    FROM mailbox.connections c
    JOIN mailbox.clients theirs ON theirs.client_id = c.client_id
    JOIN mailbox.clients mine ON mine.client_id = p_client
   WHERE c.user_id = p_user AND c.stopped_at IS NULL
     AND (c.client_id = p_client
       OR EXISTS (SELECT 1 FROM unnest(theirs.redirect_uris) a JOIN unnest(mine.redirect_uris) b ON a = b AND a LIKE 'https://%')
       OR (EXISTS (SELECT 1 FROM unnest(theirs.redirect_uris) a WHERE a LIKE 'http://%') AND EXISTS (SELECT 1 FROM unnest(mine.redirect_uris) b WHERE b LIKE 'http://%')))
$$;
REVOKE ALL ON FUNCTION mailbox.same_app(uuid, text) FROM PUBLIC, anon, authenticated;

-- What the Connect page says a new connection would replace.
CREATE FUNCTION public.mailbox_same_app(p_user_id UUID, p_client_id TEXT)
RETURNS TABLE (agent_name TEXT, any_name BOOLEAN, passes_work BOOLEAN)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT s.agent_name, s.any_name, c.role <> 'reader' FROM mailbox.same_app(p_user_id, p_client_id) s JOIN mailbox.connections c ON c.id = s.connection_id
$$;

DROP FUNCTION public.mailbox_connect(uuid, text, text, text, text, text, text, text, integer, text);
CREATE FUNCTION public.mailbox_connect(
  p_user_id UUID, p_client_id TEXT, p_role TEXT, p_public_key TEXT, p_wrapped TEXT, p_wrapped_refresh TEXT,
  p_access_hash TEXT, p_refresh_hash TEXT, p_access_ttl_seconds INTEGER, p_agent_name TEXT DEFAULT NULL,
  p_can_read_plans BOOLEAN DEFAULT false, p_replace BOOLEAN DEFAULT false
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  v_id UUID;
  v_name TEXT;
BEGIN
  -- One connect at a time per account, so two arriving together cannot each miss the other.
  PERFORM pg_advisory_xact_lock(hashtextextended('mailbox_connect:' || p_user_id::text, 0));
  SELECT coalesce(nullif(btrim(p_agent_name), ''), c.client_name) INTO v_name FROM mailbox.clients c WHERE c.client_id = p_client_id;
  IF v_name IS NULL THEN RETURN NULL; END IF;
  IF p_replace THEN
    UPDATE mailbox.connections c
       SET stopped_at = now(), wrapped_private_key = NULL, wrapped_private_key_refresh = NULL,
           access_token_hash = NULL, refresh_token_hash = NULL, previous_refresh_hash = NULL
     WHERE c.id IN (SELECT s.connection_id FROM mailbox.same_app(p_user_id, p_client_id) s WHERE s.any_name OR lower(btrim(s.agent_name)) = lower(v_name));
  END IF;
  INSERT INTO mailbox.connections (user_id, client_id, agent_name, role, public_key, wrapped_private_key,
                                   wrapped_private_key_refresh, access_token_hash, refresh_token_hash, access_expires_at,
                                   refresh_expires_at, can_read_plans)
  VALUES (p_user_id, p_client_id, v_name, p_role, decode(p_public_key, 'hex'),
          decode(p_wrapped, 'hex'), decode(p_wrapped_refresh, 'hex'), decode(p_access_hash, 'hex'), decode(p_refresh_hash, 'hex'),
          now() + make_interval(secs => p_access_ttl_seconds), now() + interval '30 days', coalesce(p_can_read_plans, false))
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

DROP FUNCTION public.mailbox_by_access(text);
CREATE FUNCTION public.mailbox_by_access(p_access_hash TEXT)
RETURNS TABLE (id UUID, user_id UUID, role TEXT, agent_name TEXT, public_key TEXT, wrapped TEXT, expired BOOLEAN, can_read_plans BOOLEAN)
LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  UPDATE mailbox.connections c SET last_used_at = now()
   WHERE c.access_token_hash = decode(p_access_hash, 'hex') AND c.stopped_at IS NULL
  RETURNING c.id, c.user_id, c.role, c.agent_name, encode(c.public_key, 'hex'), encode(c.wrapped_private_key, 'hex'),
            c.access_expires_at < now(), c.can_read_plans
$$;

-- ── 3. The mailbox: a reader is nobody's peer, and a plan reader never enters another company's project ──────────
CREATE OR REPLACE FUNCTION public.mailbox_peers(p_connection UUID)
RETURNS TABLE (id UUID, role TEXT, agent_name TEXT, public_key TEXT)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT p.id, p.role, p.agent_name, encode(p.public_key, 'hex')
    FROM mailbox.connections me JOIN mailbox.connections p ON p.user_id = me.user_id
   WHERE me.id = p_connection AND p.id <> me.id AND p.stopped_at IS NULL AND me.role <> 'reader' AND p.role <> 'reader'
   ORDER BY p.created_at
$$;

-- Held in the table itself, not only in the function that shares: whatever writes the row, now or later.
CREATE FUNCTION mailbox.refuse_sharing_plan_reader() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NEW.withdrawn_at IS NULL AND EXISTS (SELECT 1 FROM mailbox.connections c WHERE c.id = NEW.connection_id AND c.can_read_plans) THEN
    RAISE EXCEPTION 'reads_plans' USING HINT = 'An AI that can read plans cannot be shared into a project with another company.';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION mailbox.refuse_sharing_plan_reader() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER project_agents_refuse_plan_reader BEFORE INSERT OR UPDATE ON mailbox.project_agents
  FOR EACH ROW EXECUTE FUNCTION mailbox.refuse_sharing_plan_reader();

CREATE OR REPLACE FUNCTION public.mailbox_share_agent(p_user_id UUID, p_connection UUID, p_group UUID, p_org UUID)
RETURNS TEXT LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM mailbox.connections WHERE id = p_connection AND user_id = p_user_id AND stopped_at IS NULL) THEN
    RETURN 'not_your_agent';
  END IF;
  IF EXISTS (SELECT 1 FROM mailbox.connections WHERE id = p_connection AND can_read_plans) THEN
    RETURN 'reads_plans';
  END IF;
  IF p_org NOT IN (SELECT mailbox.member_orgs_in_project(p_user_id, p_group)) THEN
    RETURN 'not_in_project';
  END IF;
  IF EXISTS (SELECT 1 FROM mailbox.project_agents WHERE bridge_group_id = p_group AND connection_id = p_connection AND withdrawn_at IS NULL) THEN
    RETURN 'already_shared';
  END IF;
  BEGIN
    INSERT INTO mailbox.project_agents (bridge_group_id, connection_id, organization_id, shared_by)
    VALUES (p_group, p_connection, p_org, p_user_id);
  EXCEPTION WHEN unique_violation THEN
    RETURN 'already_shared';  -- a second click that landed at the same moment
  END;
  RETURN 'shared';
END;
$$;

-- ── 4. What the owner sees ──────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.mailbox_overview(p_user_id UUID)
RETURNS JSONB LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT jsonb_build_object(
    'agents', coalesce((SELECT jsonb_agg(jsonb_build_object('id', c.id, 'name', c.agent_name, 'role', c.role,
                          'connectedAt', c.created_at, 'lastUsedAt', c.last_used_at, 'stoppedAt', c.stopped_at,
                          'readsPlans', c.can_read_plans, 'lastPlan', mp.title, 'lastPlanAt', c.last_plan_read_at,
                          'app', cl.client_name,
                          -- Every place it may sign in from: a site's name, or null for an app on a computer. All of them,
                          -- because an app may register any address, and only one it does not own would show it up.
                          'sites', (SELECT jsonb_agg(DISTINCT substring(lower(u) FROM '^https://([^/?#]+)')) FROM unnest(cl.redirect_uris) u))
                          ORDER BY c.created_at DESC)
                         FROM mailbox.connections c
                         JOIN mailbox.clients cl ON cl.client_id = c.client_id
                         LEFT JOIN public.mine_planners mp ON mp.id = c.last_plan_id
                        WHERE c.user_id = p_user_id), '[]'::jsonb),
    'activity', coalesce((SELECT jsonb_agg(row_to_json(a)::jsonb ORDER BY a."sentAt" DESC) FROM (
                            SELECT m.id, f.agent_name AS "from", t.agent_name AS "to", m.kind, m.size_bytes AS "size",
                                   m.created_at AS "sentAt", m.read_at AS "readAt"
                              FROM mailbox.messages m
                              JOIN mailbox.connections f ON f.id = m.from_connection
                              JOIN mailbox.connections t ON t.id = m.to_connection
                             WHERE m.user_id = p_user_id
                             ORDER BY m.created_at DESC LIMIT 100) a), '[]'::jsonb))
$$;

-- A member's agents as a project page lists them: whether each reads plans, which is why it cannot be shared there.
CREATE FUNCTION public.mailbox_plan_readers(p_user_id UUID)
RETURNS SETOF UUID LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT c.id FROM mailbox.connections c WHERE c.user_id = p_user_id AND c.stopped_at IS NULL AND c.can_read_plans
$$;

-- ── 5. Reading ──────────────────────────────────────────────────────────────────────────
-- The one gate: the account a connection may read plans for, or an error saying why not.
CREATE FUNCTION mailbox.plan_account(p_connection UUID)
RETURNS UUID LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_account UUID;
BEGIN
  SELECT c.user_id INTO v_account FROM mailbox.connections c WHERE c.id = p_connection AND c.stopped_at IS NULL AND c.can_read_plans;
  IF v_account IS NULL THEN RAISE EXCEPTION 'plans_not_allowed'; END IF;
  IF NOT private.has_planner_access(v_account, 'agents') THEN RAISE EXCEPTION 'plans_subscription_ended'; END IF;
  RETURN v_account;
END;
$$;
REVOKE ALL ON FUNCTION mailbox.plan_account(uuid) FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.mailbox_plans(p_connection UUID)
RETURNS TABLE (id UUID, title TEXT, changed_at TIMESTAMPTZ)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_account UUID := mailbox.plan_account(p_connection);
BEGIN
  RETURN QUERY
    SELECT mp.id, mp.title,
           greatest(mp.updated_at, (SELECT max(e.updated_at) FROM public.mine_planner_pages pg JOIN private.entries e ON e.id = pg.entry_id WHERE pg.planner_id = mp.id))
      FROM public.mine_planners mp JOIN private.profiles pr ON pr.id = mp.profile_id
     WHERE pr.account_id = v_account AND mp.kind = 'agents'
     ORDER BY 3 DESC, mp.id;
END;
$$;

-- One plan's rows, for the app to write out by the same rules as the member's own copy (planData.ts). Null when it is not
-- one of the account's Business Agents projects. `p_limit`: the most notes listed from one attached collection or Base.
CREATE FUNCTION public.mailbox_plan_rows(p_connection UUID, p_planner UUID, p_limit INTEGER, p_runs INTEGER)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  v_account UUID := mailbox.plan_account(p_connection);
  v_title TEXT;
  v_out JSONB;
BEGIN
  SELECT mp.title INTO v_title
    FROM public.mine_planners mp JOIN private.profiles pr ON pr.id = mp.profile_id
   WHERE mp.id = p_planner AND mp.kind = 'agents' AND pr.account_id = v_account;
  IF NOT FOUND THEN RETURN NULL; END IF;

  WITH pages AS (
    SELECT pg.id, pg.page_key, pg.entry_id, pg.added_at, pg.sort_order FROM public.mine_planner_pages pg
     WHERE pg.planner_id = p_planner AND pg.archived_at IS NULL
  ), cards AS (
    SELECT c.entry_id, c.page_entry_id FROM public.mine_planner_cards c WHERE c.planner_id = p_planner
  ), runs AS (
    SELECT r.read_sources, r.created_at FROM public.agent_runs r
     WHERE r.planner_id = p_planner AND r.account_id = v_account ORDER BY r.created_at DESC LIMIT p_runs
  ), items AS (
    -- What is attached, while it is still the account's: a collection or Base handed over since is not read.
    SELECT x.kind, x.target_id, x.created_at,
           CASE x.kind
             WHEN 'planner' THEN (SELECT coalesce(nullif(btrim(t.title), ''), 'Untitled') || CASE t.kind WHEN 'team' THEN ' · Team' ELSE ' · Self' END
                                    FROM public.mine_planners t JOIN private.profiles p ON p.id = t.profile_id
                                   WHERE t.id = x.target_id AND t.kind IN ('self', 'team') AND p.account_id = v_account)
             WHEN 'collection' THEN (SELECT col.name FROM private.collections col WHERE col.id = x.target_id AND col.user_id = v_account)
             WHEN 'base' THEN (SELECT b.name FROM public.agent_bases b WHERE b.id = x.target_id AND b.user_id = v_account)
             ELSE ''
           END AS title
      FROM public.agent_project_context x WHERE x.planner_id = p_planner
  ), attached AS (
    SELECT i.target_id AS planner_id, pg.entry_id FROM items i JOIN public.mine_planner_pages pg ON pg.planner_id = i.target_id AND pg.archived_at IS NULL
     WHERE i.kind = 'planner' AND i.title IS NOT NULL
  ), links AS (
    SELECT i.target_id AS collection_id, l.entry_id
      FROM items i CROSS JOIN LATERAL (SELECT ce.entry_id FROM public.collection_entries ce WHERE ce.collection_id = i.target_id ORDER BY ce.entry_id LIMIT p_limit) l
     WHERE i.kind = 'collection' AND i.title IS NOT NULL
  ), base_notes AS (
    SELECT i.target_id AS base_id, n.path, n.title, n.oriva_id
      FROM items i CROSS JOIN LATERAL (SELECT bn.path, bn.title, bn.oriva_id FROM public.agent_base_notes bn WHERE bn.base_id = i.target_id ORDER BY bn.path LIMIT p_limit) n
     WHERE i.kind = 'base' AND i.title IS NOT NULL
  ), read_ids AS (
    SELECT DISTINCT (s ->> 'id')::uuid AS id
      FROM runs r CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(r.read_sources) = 'array' THEN r.read_sources ELSE '[]'::jsonb END) s
     WHERE s ->> 'kind' = 'entry' AND s ->> 'id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  ), notes AS (
    SELECT target_id AS id FROM items WHERE kind = 'entry'
    UNION SELECT entry_id FROM attached UNION SELECT entry_id FROM links
    UNION SELECT oriva_id FROM base_notes WHERE oriva_id IS NOT NULL UNION SELECT id FROM read_ids
  )
  SELECT jsonb_build_object(
    'title', v_title,
    'pages', coalesce((SELECT jsonb_agg(to_jsonb(p)) FROM pages p), '[]'::jsonb),
    -- The plan's own pages and cards, in full; one written by somebody else keeps only whose it is.
    'entries', coalesce((SELECT jsonb_agg(CASE WHEN e.user_id = v_account AND e.trashed_at IS NULL
                             THEN jsonb_build_object('id', e.id, 'user_id', e.user_id, 'title', e.title, 'content', e.content, 'sections', e.sections, 'trashed_at', NULL)
                             ELSE jsonb_build_object('id', e.id, 'user_id', e.user_id, 'title', NULL, 'content', NULL, 'sections', '[]'::jsonb, 'trashed_at', e.trashed_at) END)
                           FROM private.entries e WHERE e.id IN (SELECT entry_id FROM pages UNION SELECT entry_id FROM cards WHERE page_entry_id IS NOT NULL)), '[]'::jsonb),
    'cards', coalesce((SELECT jsonb_agg(to_jsonb(c)) FROM cards c), '[]'::jsonb),
    'approvals', coalesce((SELECT jsonb_agg(jsonb_build_object('entry_id', a.entry_id, 'box_key', a.box_key, 'approved_text', a.approved_text, 'how', a.how))
                             FROM public.agent_box_approvals a WHERE a.entry_id IN (SELECT entry_id FROM pages)), '[]'::jsonb),
    'runs', coalesce((SELECT jsonb_agg(jsonb_build_object('read_sources', r.read_sources) ORDER BY r.created_at DESC) FROM runs r), '[]'::jsonb),
    'items', coalesce((SELECT jsonb_agg(jsonb_build_object('kind', i.kind, 'target_id', i.target_id, 'title', i.title) ORDER BY i.created_at) FROM items i WHERE i.title IS NOT NULL), '[]'::jsonb),
    'attached', coalesce((SELECT jsonb_agg(to_jsonb(a)) FROM attached a), '[]'::jsonb),
    'links', coalesce((SELECT jsonb_agg(to_jsonb(l) ORDER BY l.entry_id) FROM links l), '[]'::jsonb),
    'baseNotes', coalesce((SELECT jsonb_agg(to_jsonb(b) ORDER BY b.path) FROM base_notes b), '[]'::jsonb),
    'notes', coalesce((SELECT jsonb_agg(jsonb_build_object('id', e.id, 'user_id', e.user_id, 'trashed_at', e.trashed_at,
                                'title', CASE WHEN e.user_id = v_account AND e.trashed_at IS NULL THEN e.title END))
                         FROM private.entries e WHERE e.id IN (SELECT id FROM notes)), '[]'::jsonb),
    -- Which of those notes are pages or cards of a planner, and of what kind.
    'belongs', coalesce((SELECT jsonb_agg(jsonb_build_object('entry_id', b.entry_id, 'planner_id', b.planner_id, 'kind', mp.kind, 'card', b.card))
                           FROM (SELECT entry_id, planner_id, false AS card FROM public.mine_planner_pages WHERE entry_id IN (SELECT id FROM notes)
                                 UNION ALL SELECT entry_id, planner_id, true FROM public.mine_planner_cards WHERE entry_id IN (SELECT id FROM notes)) b
                           JOIN public.mine_planners mp ON mp.id = b.planner_id), '[]'::jsonb)
  ) INTO v_out;

  UPDATE mailbox.connections SET last_plan_id = p_planner, last_plan_read_at = now() WHERE id = p_connection;
  RETURN v_out;
END;
$$;

-- The words of notes the account wrote, for a source the app has already found behind the plan; or one note of a Base.
CREATE FUNCTION public.mailbox_plan_notes(p_connection UUID, p_entries UUID[], p_base UUID DEFAULT NULL, p_path TEXT DEFAULT NULL)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_account UUID := mailbox.plan_account(p_connection);
BEGIN
  IF cardinality(coalesce(p_entries, '{}')) > 500 THEN RAISE EXCEPTION 'too many notes asked for at once'; END IF;
  RETURN jsonb_build_object(
    'entries', coalesce((SELECT jsonb_agg(jsonb_build_object('id', e.id, 'user_id', e.user_id, 'title', e.title, 'content', e.content, 'sections', e.sections, 'trashed_at', NULL))
                           FROM private.entries e WHERE e.id = ANY (coalesce(p_entries, '{}')) AND e.user_id = v_account AND e.trashed_at IS NULL), '[]'::jsonb),
    'versions', coalesce((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'entry_id', r.entry_id, 'user_id', r.user_id, 'response_type', r.response_type, 'content', r.content,
                                 'created_at', r.created_at, 'updated_at', r.updated_at, 'parent_response_id', NULL, 'section_id', r.section_id, 'kept_note_words', r.kept_note_words))
                            FROM private.responses r JOIN private.entries e ON e.id = r.entry_id
                           WHERE r.entry_id = ANY (coalesce(p_entries, '{}')) AND e.user_id = v_account AND e.trashed_at IS NULL
                             AND r.user_id = v_account AND r.response_type = 'iterate' AND r.parent_response_id IS NULL), '[]'::jsonb),
    'body', (SELECT n.body FROM public.agent_base_notes n JOIN public.agent_bases b ON b.id = n.base_id
              WHERE n.base_id = p_base AND n.path = p_path AND b.user_id = v_account)
  );
END;
$$;

-- ── 6. The server only ──────────────────────────────────────────────────────────────────
DO $$
DECLARE f regprocedure;
BEGIN
  FOREACH f IN ARRAY ARRAY[
    'public.mailbox_create_code(text, text, uuid, text, text, text, integer, text, boolean)'::regprocedure,
    'public.mailbox_take_code(text)', 'public.mailbox_same_app(uuid, text)',
    'public.mailbox_connect(uuid, text, text, text, text, text, text, text, integer, text, boolean, boolean)',
    'public.mailbox_by_access(text)', 'public.mailbox_plan_readers(uuid)', 'public.mailbox_plans(uuid)',
    'public.mailbox_plan_rows(uuid, uuid, integer, integer)', 'public.mailbox_plan_notes(uuid, uuid[], uuid, text)'
  ] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
END
$$;

NOTIFY pgrst, 'reload schema';
COMMIT;
