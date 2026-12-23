-- Contract test for 20261223181614_mailbox_read_plans.sql (o-core#2185). Rolled back by scripts/test-mailbox-read-plans.mjs.
DROP SCHEMA IF EXISTS mailbox CASCADE;
DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
            WHERE n.nspname = 'public' AND p.proname LIKE 'mailbox\_%' LOOP
    EXECUTE format('DROP FUNCTION %s', f);
  END LOOP;
END $$;

--@@MIGRATION@@

CREATE TEMP TABLE rp_results (name text PRIMARY KEY, ok boolean);
CREATE TEMP TABLE rp_got (k text PRIMARY KEY, v jsonb);
GRANT ALL ON rp_results, rp_got TO service_role;

-- A is the member; B a teammate and another subscriber.
INSERT INTO auth.users (id, instance_id, aud, role, email, created_at, updated_at) VALUES
  ('00182185-0000-4000-8000-00000000000a', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rp-a@example.invalid', now(), now()),
  ('00182185-0000-4000-8000-00000000000b', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rp-b@example.invalid', now(), now());
INSERT INTO private.profiles (id, account_id, display_name, is_anonymous, is_active, is_default) VALUES
  ('00182185-0000-4000-8000-0000000000a1', '00182185-0000-4000-8000-00000000000a', 'A', false, true, false), ('00182185-0000-4000-8000-0000000000b1', '00182185-0000-4000-8000-00000000000b', 'B', false, true, false);
INSERT INTO public.planner_grants (account_id, kind, reason) VALUES
  ('00182185-0000-4000-8000-00000000000a', 'agents', 'contract test'), ('00182185-0000-4000-8000-00000000000a', 'team', 'contract test'), ('00182185-0000-4000-8000-00000000000b', 'agents', 'contract test');
INSERT INTO private.entries (id, user_id, profile_id, title, content, sections, status, audience, entry_type) VALUES
  ('00182185-0000-4000-8000-0000000000e1', '00182185-0000-4000-8000-00000000000a', '00182185-0000-4000-8000-0000000000a1', 'Focus', to_jsonb('A PAGE'::text), '[{"content":"## Target\n\nA PLAN WORDS","metadata":{"plannerBox":"target"}}]', 'published', '{"type":"private"}', 'standard'),
  ('00182185-0000-4000-8000-0000000000e2', '00182185-0000-4000-8000-00000000000a', '00182185-0000-4000-8000-0000000000a1', 'A NOTE TITLE', to_jsonb('A NOTE WORDS'::text), '[]', 'published', '{"type":"private"}', 'standard'),
  ('00182185-0000-4000-8000-0000000000e3', '00182185-0000-4000-8000-00000000000b', '00182185-0000-4000-8000-0000000000b1', 'SECRET TITLE', to_jsonb('SECRET WORDS'::text), '[{"content":"SECRET WORDS"}]', 'published', '{"type":"private"}', 'standard'),
  ('00182185-0000-4000-8000-0000000000e4', '00182185-0000-4000-8000-00000000000b', '00182185-0000-4000-8000-0000000000b1', 'SECRET FOCUS', to_jsonb('SECRET WORDS'::text), '[{"content":"SECRET WORDS"}]', 'published', '{"type":"private"}', 'standard'),
  ('00182185-0000-4000-8000-0000000000e7', '00182185-0000-4000-8000-00000000000b', '00182185-0000-4000-8000-0000000000b1', 'SECRET PAGE', to_jsonb('SECRET WORDS'::text), '[{"content":"SECRET WORDS"}]', 'published', '{"type":"private"}', 'standard'),
  ('00182185-0000-4000-8000-0000000000e5', '00182185-0000-4000-8000-00000000000a', '00182185-0000-4000-8000-0000000000a1', 'BINNED TITLE', to_jsonb('BINNED WORDS'::text), '[]', 'published', '{"type":"private"}', 'standard'),
  ('00182185-0000-4000-8000-0000000000e6', '00182185-0000-4000-8000-00000000000a', '00182185-0000-4000-8000-0000000000a1', 'Team page', to_jsonb('A TEAM WORDS'::text), '[]', 'published', '{"type":"private"}', 'standard');
UPDATE private.entries SET trashed_at = now() WHERE id = '00182185-0000-4000-8000-0000000000e5';
INSERT INTO public.mine_planners (id, profile_id, kind, title, chain_id) VALUES
  ('00182185-0000-4000-8000-0000000000c1', '00182185-0000-4000-8000-0000000000a1', 'agents', 'Garden', gen_random_uuid()), ('00182185-0000-4000-8000-0000000000c2', '00182185-0000-4000-8000-0000000000a1', 'team', 'Garden team', gen_random_uuid()),
  ('00182185-0000-4000-8000-0000000000c3', '00182185-0000-4000-8000-0000000000b1', 'agents', 'SECRET PLAN', gen_random_uuid());
INSERT INTO public.mine_planner_pages (planner_id, page_key, entry_id) VALUES
  ('00182185-0000-4000-8000-0000000000c1', 'director-focus', '00182185-0000-4000-8000-0000000000e1'),
  -- Somebody else's entry on A's own project, and a teammate's page on A's Team planner.
  ('00182185-0000-4000-8000-0000000000c1', 'product-focus', '00182185-0000-4000-8000-0000000000e3'), ('00182185-0000-4000-8000-0000000000c2', 'notes', '00182185-0000-4000-8000-0000000000e6'), ('00182185-0000-4000-8000-0000000000c2', 'notes', '00182185-0000-4000-8000-0000000000e7'), ('00182185-0000-4000-8000-0000000000c3', 'director-focus', '00182185-0000-4000-8000-0000000000e4');
INSERT INTO private.collections (id, user_id, created_by_user_id, is_custom, name) VALUES ('00182185-0000-4000-8000-0000000000d1', '00182185-0000-4000-8000-00000000000a', '00182185-0000-4000-8000-00000000000a', true, 'Guides'), ('00182185-0000-4000-8000-0000000000d2', '00182185-0000-4000-8000-00000000000b', '00182185-0000-4000-8000-00000000000b', true, 'SECRET LIST');
INSERT INTO public.collection_entries (collection_id, entry_id, added_by) VALUES ('00182185-0000-4000-8000-0000000000d1', '00182185-0000-4000-8000-0000000000e2', '00182185-0000-4000-8000-00000000000a'), ('00182185-0000-4000-8000-0000000000d1', '00182185-0000-4000-8000-0000000000e3', '00182185-0000-4000-8000-00000000000a'), ('00182185-0000-4000-8000-0000000000d1', '00182185-0000-4000-8000-0000000000e5', '00182185-0000-4000-8000-00000000000a'), ('00182185-0000-4000-8000-0000000000d2', '00182185-0000-4000-8000-0000000000e4', '00182185-0000-4000-8000-00000000000b');
INSERT INTO public.agent_bases (id, user_id, path, name) VALUES ('00182185-0000-4000-8000-0000000000f1', '00182185-0000-4000-8000-00000000000a', 'a.base', 'Vault'), ('00182185-0000-4000-8000-0000000000f2', '00182185-0000-4000-8000-00000000000b', 'b.base', 'SECRET VAULT');
INSERT INTO public.agent_base_notes (base_id, path, title, body) VALUES ('00182185-0000-4000-8000-0000000000f1', 'a.md', 'Vault note', 'A VAULT WORDS'), ('00182185-0000-4000-8000-0000000000f2', 'b.md', 'SECRET TITLE', 'SECRET WORDS');
INSERT INTO public.agent_project_context (planner_id, kind, target_id) VALUES
  ('00182185-0000-4000-8000-0000000000c1', 'planner', '00182185-0000-4000-8000-0000000000c2'), ('00182185-0000-4000-8000-0000000000c1', 'collection', '00182185-0000-4000-8000-0000000000d1'), ('00182185-0000-4000-8000-0000000000c1', 'base', '00182185-0000-4000-8000-0000000000f1'),
  -- Attached rows that are not A's to read (handed over since, or written some other way).
  ('00182185-0000-4000-8000-0000000000c1', 'collection', '00182185-0000-4000-8000-0000000000d2'), ('00182185-0000-4000-8000-0000000000c1', 'base', '00182185-0000-4000-8000-0000000000f2'), ('00182185-0000-4000-8000-0000000000c1', 'planner', '00182185-0000-4000-8000-0000000000c3'), ('00182185-0000-4000-8000-0000000000c1', 'entry', '00182185-0000-4000-8000-0000000000e4');
INSERT INTO public.agent_box_approvals (entry_id, box_key, approved_text, how) VALUES ('00182185-0000-4000-8000-0000000000e1', 'target', 'A PLAN WORDS', 'edit'), ('00182185-0000-4000-8000-0000000000e4', 'target', 'SECRET WORDS', 'edit');
INSERT INTO public.agent_runs (planner_id, account_id, agent, question, status, read_sources) VALUES
  ('00182185-0000-4000-8000-0000000000c1', '00182185-0000-4000-8000-00000000000a', 'director', 'q', 'done', jsonb_build_array(jsonb_build_object('kind', 'entry', 'id', '00182185-0000-4000-8000-0000000000e2'), jsonb_build_object('kind', 'entry', 'id', 'not-an-id'), jsonb_build_object('kind', 'entry', 'id', '00182185-0000-4000-8000-0000000000e4')));
INSERT INTO private.responses (id, entry_id, user_id, profile_id, response_type, content, created_at) VALUES
  ('00182185-0000-4000-8000-000000000071', '00182185-0000-4000-8000-0000000000e2', '00182185-0000-4000-8000-00000000000a', '00182185-0000-4000-8000-0000000000a1', 'iterate', 'A NEWEST WORDS', now()), ('00182185-0000-4000-8000-000000000072', '00182185-0000-4000-8000-0000000000e2', '00182185-0000-4000-8000-00000000000b', '00182185-0000-4000-8000-0000000000b1', 'iterate', 'SECRET SUGGESTION', now());

INSERT INTO mailbox.clients (client_id, client_name, redirect_uris) VALUES
  ('rp-claude', 'Claude', ARRAY['https://claude.ai/api/mcp/auth_callback']), ('rp-claude-again', 'Claude', ARRAY['https://claude.ai/api/mcp/auth_callback']),
  ('rp-code', 'Claude Code', ARRAY['http://localhost:4000/callback']), ('rp-code-again', 'Claude Code', ARRAY['http://127.0.0.1:5555/callback']),
  ('rp-other', 'Claude', ARRAY['https://other.example/callback']);
INSERT INTO mailbox.connections (id, user_id, client_id, agent_name, role, public_key, can_read_plans) VALUES
  ('00182185-0000-4000-8000-000000000001', '00182185-0000-4000-8000-00000000000a', 'rp-claude', 'Reader', 'reader', decode(repeat('11', 32), 'hex'), true),
  ('00182185-0000-4000-8000-000000000002', '00182185-0000-4000-8000-00000000000a', 'rp-other', 'Worker', 'worker', decode(repeat('12', 32), 'hex'), false),
  ('00182185-0000-4000-8000-000000000003', '00182185-0000-4000-8000-00000000000b', 'rp-claude', 'B reader', 'reader', decode(repeat('13', 32), 'hex'), true),
  ('00182185-0000-4000-8000-000000000005', '00182185-0000-4000-8000-00000000000a', 'rp-other', 'Both', 'dispatcher', decode(repeat('15', 32), 'hex'), true);
INSERT INTO mailbox.connections (id, user_id, client_id, agent_name, role, public_key, can_read_plans, stopped_at) VALUES
  ('00182185-0000-4000-8000-000000000004', '00182185-0000-4000-8000-00000000000a', 'rp-claude', 'Stopped', 'reader', decode(repeat('14', 32), 'hex'), true, now());

-- What each call says when it is refused; 'ok' when it is not.
CREATE FUNCTION pg_temp.says(p_sql text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN EXECUTE p_sql; RETURN 'ok'; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $$;
CREATE FUNCTION pg_temp.all_say(p_connection uuid, p_words text) RETURNS boolean LANGUAGE sql AS $$
  SELECT pg_temp.says(format('SELECT * FROM public.mailbox_plans(%L)', p_connection)) = p_words
     AND pg_temp.says(format('SELECT public.mailbox_plan_rows(%L, ''00182185-0000-4000-8000-0000000000c1'', 201, 501)', p_connection)) = p_words
     AND pg_temp.says(format('SELECT public.mailbox_plan_notes(%L, ARRAY[''00182185-0000-4000-8000-0000000000e2'']::uuid[])', p_connection)) = p_words
$$;

INSERT INTO rp_got SELECT 'plan', public.mailbox_plan_rows('00182185-0000-4000-8000-000000000001', '00182185-0000-4000-8000-0000000000c1', 201, 501);
INSERT INTO rp_got SELECT 'notes', public.mailbox_plan_notes('00182185-0000-4000-8000-000000000001', ARRAY['00182185-0000-4000-8000-0000000000e2', '00182185-0000-4000-8000-0000000000e3', '00182185-0000-4000-8000-0000000000e4', '00182185-0000-4000-8000-0000000000e5']::uuid[], '00182185-0000-4000-8000-0000000000f1', 'a.md');

INSERT INTO rp_results SELECT 't01_lists_only_the_members_own_projects', (SELECT array_agg(title) = ARRAY['Garden'] FROM public.mailbox_plans('00182185-0000-4000-8000-000000000001'));
INSERT INTO rp_results SELECT 't02_reads_the_plan_and_what_is_approved', (SELECT v::text LIKE '%A PLAN WORDS%' AND jsonb_array_length(v -> 'approvals') = 1 AND v ->> 'title' = 'Garden' FROM rp_got WHERE k = 'plan');
INSERT INTO rp_results SELECT 't03_another_accounts_plan_is_not_there', public.mailbox_plan_rows('00182185-0000-4000-8000-000000000001', '00182185-0000-4000-8000-0000000000c3', 201, 501) IS NULL AND public.mailbox_plan_rows('00182185-0000-4000-8000-000000000001', '00182185-0000-4000-8000-0000000000c2', 201, 501) IS NULL;
INSERT INTO rp_results SELECT 't04_nothing_written_by_anyone_else_leaves', (SELECT bool_and(v::text NOT LIKE '%SECRET%') FROM rp_got);
INSERT INTO rp_results SELECT 't05_nothing_binned_leaves', (SELECT bool_and(v::text NOT LIKE '%BINNED%') FROM rp_got);
INSERT INTO rp_results SELECT 't06_what_is_left_out_can_be_counted', (SELECT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'notes') n WHERE n ->> 'id' = '00182185-0000-4000-8000-0000000000e3' AND n ->> 'user_id' = '00182185-0000-4000-8000-00000000000b' AND n ->> 'title' IS NULL) FROM rp_got WHERE k = 'plan');
INSERT INTO rp_results SELECT 't07_only_what_is_still_the_members_counts_as_attached', (SELECT (SELECT array_agg(i ->> 'kind' ORDER BY i ->> 'kind') = ARRAY['base', 'collection', 'entry', 'planner'] FROM jsonb_array_elements(v -> 'items') i)
   AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'items') i WHERE i ->> 'target_id' IN ('00182185-0000-4000-8000-0000000000d2', '00182185-0000-4000-8000-0000000000f2', '00182185-0000-4000-8000-0000000000c3')) FROM rp_got WHERE k = 'plan');
INSERT INTO rp_results SELECT 't08_a_listed_note_has_no_words_until_it_is_opened', (SELECT v::text NOT LIKE '%A NOTE WORDS%' AND v::text NOT LIKE '%A VAULT WORDS%' AND v::text LIKE '%A NOTE TITLE%' FROM rp_got WHERE k = 'plan');
INSERT INTO rp_results SELECT 't09_opens_the_members_own_note_newest_version_and_vault_note', (SELECT jsonb_array_length(v -> 'entries') = 1 AND jsonb_array_length(v -> 'versions') = 1 AND v::text LIKE '%A NEWEST WORDS%' AND v ->> 'body' = 'A VAULT WORDS' FROM rp_got WHERE k = 'notes');
INSERT INTO rp_results SELECT 't10_another_accounts_vault_opens_nothing', public.mailbox_plan_notes('00182185-0000-4000-8000-000000000001', '{}', '00182185-0000-4000-8000-0000000000f2', 'b.md') ->> 'body' IS NULL;
INSERT INTO rp_results SELECT 't11_records_which_plan_was_read_and_when', (SELECT last_plan_id = '00182185-0000-4000-8000-0000000000c1' AND last_plan_read_at IS NOT NULL FROM mailbox.connections WHERE id = '00182185-0000-4000-8000-000000000001');
INSERT INTO rp_results SELECT 't12_without_the_permission_reads_nothing', pg_temp.all_say('00182185-0000-4000-8000-000000000002', 'plans_not_allowed');
INSERT INTO rp_results SELECT 't13_stopped_reads_nothing', pg_temp.all_say('00182185-0000-4000-8000-000000000004', 'plans_not_allowed');
INSERT INTO rp_results SELECT 't14_unknown_connection_reads_nothing', pg_temp.all_say(gen_random_uuid(), 'plans_not_allowed');
INSERT INTO rp_results SELECT 't15_another_member_does_not_reach_this_plan', public.mailbox_plan_rows('00182185-0000-4000-8000-000000000003', '00182185-0000-4000-8000-0000000000c1', 201, 501) IS NULL
   AND public.mailbox_plan_notes('00182185-0000-4000-8000-000000000003', ARRAY['00182185-0000-4000-8000-0000000000e1', '00182185-0000-4000-8000-0000000000e2']::uuid[], '00182185-0000-4000-8000-0000000000f1', 'a.md')::text NOT LIKE '%A %WORDS%';
DELETE FROM public.planner_grants WHERE account_id = '00182185-0000-4000-8000-00000000000a' AND kind = 'agents';
INSERT INTO rp_results SELECT 't16_when_the_subscription_ends_reading_ends', pg_temp.all_say('00182185-0000-4000-8000-000000000001', 'plans_subscription_ended');
INSERT INTO public.planner_grants (account_id, kind, reason) VALUES ('00182185-0000-4000-8000-00000000000a', 'agents', 'contract test');
INSERT INTO rp_results SELECT 't17_server_only', NOT EXISTS (
  SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace CROSS JOIN unnest(ARRAY['anon', 'authenticated']) r
   WHERE ((n.nspname = 'public' AND p.proname LIKE 'mailbox\_%') OR n.nspname = 'mailbox') AND p.prokind = 'f' AND p.proname NOT IN ('redirect_uris_safe') AND has_function_privilege(r, p.oid, 'EXECUTE') AND has_schema_privilege(r, n.oid, 'USAGE'));
INSERT INTO rp_results SELECT 't18_the_server_may_call_each', (SELECT count(*) = 9 AND bool_and(has_function_privilege('service_role', p.oid, 'EXECUTE')) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.proname IN ('mailbox_create_code', 'mailbox_take_code', 'mailbox_same_app', 'mailbox_connect', 'mailbox_by_access', 'mailbox_plan_readers', 'mailbox_plans', 'mailbox_plan_rows', 'mailbox_plan_notes'));

-- The mailbox and other companies.
INSERT INTO rp_results SELECT 't19_a_reader_is_nobodys_peer', (SELECT array_agg(agent_name) = ARRAY['Both'] FROM public.mailbox_peers('00182185-0000-4000-8000-000000000002')) AND NOT EXISTS (SELECT 1 FROM public.mailbox_peers('00182185-0000-4000-8000-000000000001'));
INSERT INTO oriva_bridge.organizations (id, name, slug) VALUES ('00182185-0000-4000-8000-000000000091', 'Acme', 'test-2185-acme');
INSERT INTO oriva_bridge.organization_members (organization_id, user_id, role) VALUES ('00182185-0000-4000-8000-000000000091', '00182185-0000-4000-8000-00000000000a', 'owner');
INSERT INTO oriva_bridge.bridge_groups (id, name, created_by_org_id, created_by_user_id) VALUES ('00182185-0000-4000-8000-000000000092', 'Shared', '00182185-0000-4000-8000-000000000091', '00182185-0000-4000-8000-00000000000a');
INSERT INTO oriva_bridge.organization_group_memberships (organization_id, bridge_group_id, role, status, joined_at) VALUES ('00182185-0000-4000-8000-000000000091', '00182185-0000-4000-8000-000000000092', 'owner', 'active', now());
INSERT INTO rp_results SELECT 't20_a_plan_reader_cannot_be_shared_with_another_company', public.mailbox_share_agent('00182185-0000-4000-8000-00000000000a', '00182185-0000-4000-8000-000000000005', '00182185-0000-4000-8000-000000000092', '00182185-0000-4000-8000-000000000091') = 'reads_plans'
   AND public.mailbox_share_agent('00182185-0000-4000-8000-00000000000a', '00182185-0000-4000-8000-000000000002', '00182185-0000-4000-8000-000000000092', '00182185-0000-4000-8000-000000000091') = 'shared';
INSERT INTO rp_results SELECT 't21_nor_by_writing_the_row', pg_temp.says('INSERT INTO mailbox.project_agents (bridge_group_id, connection_id, organization_id, shared_by) VALUES (''00182185-0000-4000-8000-000000000092'', ''00182185-0000-4000-8000-000000000005'', ''00182185-0000-4000-8000-000000000091'', ''00182185-0000-4000-8000-00000000000a'')') = 'reads_plans';
INSERT INTO rp_results SELECT 't22_a_reader_must_be_able_to_read', pg_temp.says($q$INSERT INTO mailbox.connections (user_id, client_id, agent_name, role, public_key) VALUES ('00182185-0000-4000-8000-00000000000a', 'rp-claude', 'x', 'reader', decode(repeat('16', 32), 'hex'))$q$) LIKE '%connections_role_check%';

-- Connecting: the permission travels on the one-time code, and only when asked for.
SELECT public.mailbox_create_code(repeat('a1', 32), 'rp-claude', '00182185-0000-4000-8000-00000000000a', 'reader', 'https://claude.ai/api/mcp/auth_callback', repeat('c', 43), 300, 'Claude', true);
INSERT INTO rp_results SELECT 't23_the_permission_travels_on_the_code', (SELECT can_read_plans AND role = 'reader' FROM public.mailbox_take_code(repeat('a1', 32)));
-- The site's older code: no new arguments.
SELECT public.mailbox_create_code(p_code_hash => repeat('a2', 32), p_client_id => 'rp-claude', p_user_id => '00182185-0000-4000-8000-00000000000a', p_role => 'worker', p_redirect_uri => 'https://claude.ai/api/mcp/auth_callback', p_challenge => repeat('c', 43), p_ttl_seconds => 300, p_agent_name => 'Reader');
INSERT INTO rp_got SELECT 'old', to_jsonb(public.mailbox_connect(p_user_id => '00182185-0000-4000-8000-00000000000a', p_client_id => 'rp-claude', p_role => 'worker', p_public_key => repeat('17', 32), p_wrapped => repeat('01', 60), p_wrapped_refresh => repeat('01', 60), p_access_hash => repeat('b1', 32), p_refresh_hash => repeat('b2', 32), p_access_ttl_seconds => 3600, p_agent_name => 'Reader'));
INSERT INTO rp_results SELECT 't24_the_older_site_still_connects_reads_nothing_and_replaces_nothing', (SELECT NOT can_read_plans FROM public.mailbox_take_code(repeat('a2', 32)))
   AND (SELECT NOT c.can_read_plans FROM mailbox.connections c, rp_got g WHERE g.k = 'old' AND c.id = (g.v #>> '{}')::uuid)
   AND (SELECT stopped_at IS NULL FROM mailbox.connections WHERE id = '00182185-0000-4000-8000-000000000001');
INSERT INTO rp_results SELECT 't25_by_access_says_whether_it_may_read', (SELECT NOT can_read_plans FROM public.mailbox_by_access(repeat('b1', 32)));

-- Connecting the same app again takes the earlier one's place: registered afresh, under the same name.
INSERT INTO rp_results SELECT 't26_the_connect_page_is_told_what_is_replaced', (SELECT bool_or(agent_name = 'Reader' AND NOT any_name AND NOT passes_work) AND bool_and(agent_name NOT IN ('Worker', 'Both', 'B reader', 'Stopped')) FROM public.mailbox_same_app('00182185-0000-4000-8000-00000000000a', 'rp-claude-again'));
INSERT INTO rp_got SELECT 'new', to_jsonb(public.mailbox_connect('00182185-0000-4000-8000-00000000000a', 'rp-claude-again', 'reader', repeat('18', 32), repeat('01', 60), repeat('01', 60), repeat('b3', 32), repeat('b4', 32), 3600, ' reader ', true, true));
INSERT INTO rp_results SELECT 't27_the_same_app_again_replaces_it_and_only_it', (SELECT count(*) = 1 FROM mailbox.connections WHERE user_id = '00182185-0000-4000-8000-00000000000a' AND lower(btrim(agent_name)) = 'reader' AND stopped_at IS NULL)
   AND pg_temp.all_say('00182185-0000-4000-8000-000000000001', 'plans_not_allowed')
   AND (SELECT count(*) = 3 FROM mailbox.connections WHERE id IN ('00182185-0000-4000-8000-000000000002', '00182185-0000-4000-8000-000000000003', '00182185-0000-4000-8000-000000000005') AND stopped_at IS NULL)
   AND (SELECT wrapped_private_key IS NULL AND access_token_hash IS NULL FROM mailbox.connections WHERE id = '00182185-0000-4000-8000-000000000001');
SELECT public.mailbox_connect('00182185-0000-4000-8000-00000000000a', 'rp-code', 'reader', repeat('19', 32), repeat('01', 60), repeat('01', 60), repeat('b5', 32), repeat('b6', 32), 3600, 'Laptop', true, true);
SELECT public.mailbox_connect('00182185-0000-4000-8000-00000000000a', 'rp-code-again', 'reader', repeat('20', 32), repeat('01', 60), repeat('01', 60), repeat('b7', 32), repeat('b8', 32), 3600, 'Desktop', true, true);
INSERT INTO rp_results SELECT 't28_another_name_keeps_both', (SELECT count(*) = 2 FROM mailbox.connections WHERE agent_name IN ('Laptop', 'Desktop') AND stopped_at IS NULL);
INSERT INTO rp_results SELECT 't29_settings_show_what_it_reads_and_read_last', (SELECT EXISTS (SELECT 1 FROM jsonb_array_elements(o -> 'agents') a WHERE a ->> 'id' = '00182185-0000-4000-8000-000000000001' AND (a ->> 'readsPlans')::boolean AND a ->> 'lastPlan' = 'Garden' AND a -> 'sites' = '["claude.ai"]')
   AND EXISTS (SELECT 1 FROM jsonb_array_elements(o -> 'agents') a WHERE a ->> 'name' = 'Laptop' AND a -> 'sites' = '[null]') FROM public.mailbox_overview('00182185-0000-4000-8000-00000000000a') o);
INSERT INTO rp_results SELECT 't30_plan_readers_names_only_this_members', (SELECT bool_and(r <> '00182185-0000-4000-8000-000000000003') AND bool_or(r = '00182185-0000-4000-8000-000000000005') AND bool_and(r <> '00182185-0000-4000-8000-000000000002') FROM public.mailbox_plan_readers('00182185-0000-4000-8000-00000000000a') r);

-- An app that also registers an address it does not own is told apart from the one that does.
UPDATE mailbox.clients SET redirect_uris = ARRAY['https://claude.ai/api/mcp/auth_callback', 'https://other.example/cb'] WHERE client_id = 'rp-other';
INSERT INTO rp_results SELECT 't31_a_borrowed_address_shows', (SELECT a -> 'sites' = '["claude.ai", "other.example"]' FROM jsonb_array_elements(public.mailbox_overview('00182185-0000-4000-8000-00000000000a') -> 'agents') a WHERE a ->> 'name' = 'Worker');

SELECT name || '=' || coalesce(ok, false) FROM rp_results ORDER BY name;
