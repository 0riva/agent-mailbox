/**
 * Everything one Business Agents project has to say to its owner's own AI (o-core#2185): the current pages, what the owner
 * approved, what they sent to Dominoes, and the notes behind the plan.
 *
 * Two ways in, one set of rules. The member's own copy reads with their session (`sessionReads`); an AI they connected
 * reads through the database functions of its connection (`lib/mailbox/plans.ts`). Both hand rows to `loadPlan`, which
 * alone decides what is approved and what may leave.
 *
 * What leaves Oriva is only what the owner wrote. An attached Team Planner holds teammates' pages, and a collection can
 * hold other people's entries; the owner may read those here, but they are not the owner's to hand to another service.
 * So every page and note is checked against its writer, and the rest is counted, never named. A page of another Business
 * Agents project is the owner's entry too, but an agent may have written its words: it is left out and counted as well.
 */
import { createHash } from 'node:crypto';

import { CONSENT_BOXES, PLANNERS, boxTextFromSection, plannerPages } from '@oriva/shared/constants/planners';
import { pageBoxes } from '@oriva/shared/services/planner/agentRun';
import { lineWords, type ApprovedHow, type BoxApproval } from '@oriva/shared/services/planner/boxApproval';
import { cardTaskPriorities, entryText } from '@oriva/shared/services/planner/plannerCard';
import type { PlanInput, PlanPage } from '@oriva/shared/services/planner/planDocument';
import { AgentRunError, must, sectionsOf, textOf, withShownText, type Db, type NoteRow } from '../run/agentRunData';

export type EntryRow = NoteRow & { trashed_at: string | null };
export type PageRow = { id: string; page_key: string; entry_id: string; added_at: string; sort_order: number | null };
const ENTRY = 'id, user_id, title, content, sections, trashed_at';
/** Ids asked for in one read, so an address never grows past what the database takes. */
const PER_READ = 100;
/** The most notes read from one attached collection or Obsidian Base. */
export const PLAN_NOTES_PER_SOURCE = 200;
/** The most runs whose read notes are looked through, newest first. */
export const PLAN_RUNS_READ = 500;

/** The rows a plan is made of. Every read is the owner's own, or fails; `entries` may return rows without their words. */
export interface PlanReads {
  /** The project, or null when it is not one of the owner's Business Agents projects. Refuses an account without them. */
  planner(id: string): Promise<{ title: string | null } | null>;
  pages(plannerId: string, what: string): Promise<PageRow[]>;
  entries(ids: readonly string[], what: string): Promise<EntryRow[]>;
  cards(plannerId: string): Promise<Array<{ entry_id: string; page_entry_id: string | null }>>;
  approvals(entryIds: readonly string[]): Promise<Array<{ entry_id: string; box_key: string; approved_text: string; how: ApprovedHow }>>;
  /** Newest first. */
  runs(plannerId: string, limit: number): Promise<Array<{ read_sources: unknown }>>;
  items(plannerId: string): Promise<Array<{ kind: 'planner' | 'entry' | 'collection' | 'base'; target_id: string; title: string }>>;
  collection(id: string, limit: number): Promise<Array<{ entry_id: string }>>;
  baseNotes(id: string, limit: number): Promise<Array<{ path: string; title: string; oriva_id: string | null; body?: string | null }>>;
  /** Which of these entries are a planner's pages or cards; `kind` null when the planner cannot be told apart. */
  belongs(entryIds: readonly string[]): Promise<Array<{ entry_id: string; planner_id: string; kind: string | null; card: boolean }>>;
}

/** One thing behind the plan, and where its words are. */
export interface PlanRef {
  /** Stable within a plan: `note:<id>`, `planner:<id>` or `base:<id>:<the note's path, hashed>`. */
  id: string;
  title: string;
  /** The entries whose words it is made of, in order; none for a note that is only in an Obsidian Base. */
  entryIds: string[];
  base?: { id: string; path: string; body?: string | null };
}
export type LoadedPlan = Omit<PlanInput, 'sources'> & { refs: PlanRef[] };

const inChunks = async <T,>(ids: readonly string[], read: (some: string[]) => Promise<T[]>): Promise<T[]> => {
  const unique = [...new Set(ids)];
  const reads: Array<Promise<T[]>> = [];
  for (let i = 0; i < unique.length; i += PER_READ) reads.push(read(unique.slice(i, i + PER_READ)));
  return (await Promise.all(reads)).flat();
};
const BEHIND = 'The notes behind the plan';
const isAgents = (p: { kind: string } | undefined): boolean => p?.kind === 'agents';

/** The rows read with the member's own session, so nothing they could not open is ever read. */
export function sessionReads(viewer: Db): PlanReads {
  return {
    async planner(id) {
      const access = await must<{ agents?: { access?: boolean } }>(viewer.rpc('planner_access'), 'Your subscription');
      if (access.agents?.access !== true) throw new AgentRunError(403, 'The Business Agents come with a subscription.');
      const row = (await must<Array<{ id: string; kind: string; title: string | null }>>(viewer.from('mine_planners').select('id, kind, title').eq('id', id).limit(1), 'The project'))[0];
      return isAgents(row) ? { title: row!.title } : null;
    },
    pages: (plannerId, what) => must<PageRow[]>(viewer.from('mine_planner_pages').select('id, page_key, entry_id, added_at, sort_order').eq('planner_id', plannerId).is('archived_at', null), what),
    entries: (ids, what) => inChunks(ids, (some) => must<EntryRow[]>(viewer.from('entries').select(ENTRY).in('id', some), what)),
    cards: (plannerId) => must(viewer.from('mine_planner_cards').select('entry_id, page_entry_id').eq('planner_id', plannerId), 'The project'),
    approvals: (ids) => inChunks(ids, (some) => must(viewer.from('agent_box_approvals').select('entry_id, box_key, approved_text, how').in('entry_id', some), 'What you approved')),
    runs: (plannerId, limit) => must(viewer.from('agent_runs').select('read_sources, created_at').eq('planner_id', plannerId).order('created_at', { ascending: false }).limit(limit), BEHIND),
    items: (plannerId) => must(viewer.rpc('agent_project_context_items', { p_planner: plannerId }), 'The attachments'),
    collection: (id, limit) => must(viewer.from('collection_entries').select('entry_id').eq('collection_id', id).order('entry_id').limit(limit), 'An attached collection'),
    baseNotes: (id, limit) => must(viewer.from('agent_base_notes').select('path, title, body, oriva_id').eq('base_id', id).order('path').limit(limit), 'An attached Base'),
    async belongs(ids) {
      const of = (table: string, card: boolean) =>
        inChunks(ids, (some) => must<Array<{ entry_id: string; planner_id: string }>>(viewer.from(table).select('entry_id, planner_id').in('entry_id', some), BEHIND)).then((rows) => rows.map((r) => ({ ...r, card })));
      const found = (await Promise.all([of('mine_planner_pages', false), of('mine_planner_cards', true)])).flat();
      const kinds = new Map(
        (await inChunks(found.map((f) => f.planner_id), (some) => must<Array<{ id: string; kind: string }>>(viewer.from('mine_planners').select('id, kind').in('id', some), BEHIND))).map((p) => [p.id, p.kind])
      );
      return found.map((f) => ({ ...f, kind: kinds.get(f.planner_id) ?? null }));
    },
  };
}

export async function loadPlan(reads: PlanReads, userId: string, plannerId: string, readAt = new Date().toISOString()): Promise<LoadedPlan> {
  const notFound = () => new AgentRunError(404, 'That Business Agents project was not found.');
  const planner = await reads.planner(plannerId);
  if (!planner) throw notFound();
  const entriesOf = async (ids: readonly string[], what: string) => new Map((await reads.entries(ids, what)).map((e) => [e.id, e]));

  const rows = await reads.pages(plannerId, 'The project');
  const ownPages = new Set(rows.map((r) => r.entry_id));
  const [entries, cards, runs, items] = await Promise.all([
    entriesOf([...ownPages], 'The project'),
    reads.cards(plannerId),
    reads.runs(plannerId, PLAN_RUNS_READ + 1),
    reads.items(plannerId),
  ]);
  const mine = (e: EntryRow | undefined): e is EntryRow => !!e && e.user_id === userId && !e.trashed_at;
  const written = rows
    .filter((r) => mine(entries.get(r.entry_id)))
    // As the page shows them (`orderSlides`, plannerService.ts): moved rows by their place, then the rest as added.
    .sort((a, b) => (a.sort_order ?? Infinity) - (b.sort_order ?? Infinity) || a.added_at.localeCompare(b.added_at));
  if (rows.length > 0 && written.length === 0 && ![...entries.values()].some((e) => e.user_id === userId)) throw notFound();

  const approvals: Record<string, Record<string, BoxApproval>> = {};
  for (const a of await reads.approvals(written.map((r) => r.entry_id))) (approvals[a.entry_id] ??= {})[a.box_key] = { text: a.approved_text, how: a.how };

  // Sent to Dominoes: the lines on the page's own card, never a checkmark written in the box.
  const pageCards = cards.filter((c) => c.page_entry_id && ownPages.has(c.page_entry_id));
  const cardEntries = await entriesOf(pageCards.map((c) => c.entry_id), 'Your Dominoes');
  const sent = new Map<string, Set<string>>();
  for (const c of pageCards) {
    const card = cardEntries.get(c.entry_id);
    if (!mine(card)) continue;
    const words = sent.get(c.page_entry_id!) ?? new Set<string>();
    for (const w of Object.keys(cardTaskPriorities(entryText(card)))) words.add(lineWords(w));
    sent.set(c.page_entry_id!, words);
  }

  const pageOf = new Map(plannerPages(PLANNERS.agents).map((p) => [p.page.key, p.page]));
  const pages: PlanPage[] = written.flatMap((r) => {
    const page = pageOf.get(r.page_key);
    if (!page) return [];
    const sections = sectionsOf(entries.get(r.entry_id)!.sections);
    const keys = [...pageBoxes(page).map((b) => b.key), ...(page.rows?.consent ? [CONSENT_BOXES.opportunity.key, CONSENT_BOXES.approach.key] : [])];
    return [
      {
        id: r.id,
        entryId: r.entry_id,
        pageKey: r.page_key,
        texts: Object.fromEntries(keys.map((k) => [k, boxTextFromSection(sections.find((x) => x?.metadata?.plannerBox === k)?.content)])),
        approvals: approvals[r.entry_id] ?? {},
        sent: sent.get(r.entry_id),
      },
    ];
  });

  // The notes behind the plan: what is attached, then the notes the agents read, each once.
  const refs: PlanRef[] = [];
  const seen = new Set<string>(ownPages);
  const others = new Set<string>();
  const otherPlans = new Set<string>();
  const archived = new Set<string>();
  const ownCards = new Set<string>();
  const shortened: Array<{ title: string; read: number }> = [];
  /**
   * Which of these entries belong to a Business Agents project: its pages, and the Dominoes cards made from them, whose
   * title is a box's words whether or not it was approved. Each is of this project or another.
   */
  const ofPlans = async (ids: readonly string[]): Promise<Map<string, 'own page' | 'own card' | 'other'>> => {
    const out = new Map<string, 'own page' | 'own card' | 'other'>();
    for (const p of await reads.belongs(ids)) {
      // A planner that cannot be told apart is treated as an agents' one: left out rather than let through.
      if (['self', 'team'].includes(p.kind ?? '')) continue;
      out.set(p.entry_id, p.planner_id !== plannerId ? 'other' : p.card ? 'own card' : 'own page');
    }
    return out;
  };
  /** Leaves out what belongs to a plan, counting it, so nothing goes missing without a word. */
  const leftOut = (id: string, plan: 'own page' | 'own card' | 'other' | undefined): boolean => {
    if (plan === 'other') otherPlans.add(id);
    else if (plan === 'own page') archived.add(id);
    else if (plan === 'own card') ownCards.add(id);
    return !!plan;
  };
  const addNotes = async (ids: readonly string[], what: string) => {
    const fresh = [...new Set(ids)].filter((id) => !seen.has(id));
    const found = await entriesOf(fresh, what);
    const plans = await ofPlans([...found.keys()]);
    for (const id of fresh) {
      const e = found.get(id);
      if (e && e.user_id !== userId) others.add(id);
      if (!mine(e)) continue;
      if (leftOut(id, plans.get(id))) continue;
      seen.add(id);
      refs.push({ id: `note:${id}`, title: (e.title ?? '').trim() || 'Untitled note', entryIds: [id] });
    }
  };
  for (const item of items) {
    if (item.kind === 'entry') await addNotes([item.target_id], 'An attached note');
    else if (item.kind === 'collection') {
      const links = await reads.collection(item.target_id, PLAN_NOTES_PER_SOURCE + 1);
      if (links.length > PLAN_NOTES_PER_SOURCE) shortened.push({ title: item.title, read: PLAN_NOTES_PER_SOURCE });
      await addNotes(links.slice(0, PLAN_NOTES_PER_SOURCE).map((l) => l.entry_id), 'An attached collection');
    } else if (item.kind === 'planner') {
      const pagesOf = await reads.pages(item.target_id, 'An attached planner');
      const found = await entriesOf(pagesOf.map((p) => p.entry_id), 'An attached planner');
      for (const e of found.values()) if (e.user_id !== userId) others.add(e.id);
      const entryIds = pagesOf.flatMap((p) => (mine(found.get(p.entry_id)) && !seen.has(p.entry_id) ? [p.entry_id] : []));
      for (const id of entryIds) seen.add(id);
      if (entryIds.length) refs.push({ id: `planner:${item.target_id}`, title: item.title, entryIds });
    } else {
      const notes = await reads.baseNotes(item.target_id, PLAN_NOTES_PER_SOURCE + 1);
      if (notes.length > PLAN_NOTES_PER_SOURCE) shortened.push({ title: item.title, read: PLAN_NOTES_PER_SOURCE });
      // A note also in Oriva is held to the same rule by its Oriva entry: another plan's page, or someone else's words.
      const linked = notes.flatMap((n) => (n.oriva_id ? [n.oriva_id] : []));
      const [inOriva, plans] = await Promise.all([entriesOf(linked, 'An attached Base'), ofPlans(linked)]);
      for (const n of notes.slice(0, PLAN_NOTES_PER_SOURCE)) {
        const e = n.oriva_id ? inOriva.get(n.oriva_id) : undefined;
        if (e && e.user_id !== userId) {
          others.add(e.id);
          continue;
        }
        if (e?.trashed_at) continue;
        // Also in Oriva and already given: once is enough.
        if (n.oriva_id && seen.has(n.oriva_id)) continue;
        if (n.oriva_id && leftOut(n.oriva_id, plans.get(n.oriva_id))) continue;
        if (n.oriva_id) seen.add(n.oriva_id);
        refs.push({ id: `base:${item.target_id}:${createHash('sha256').update(n.path).digest('hex').slice(0, 16)}`, title: n.title, entryIds: [], base: { id: item.target_id, path: n.path, body: n.body } });
      }
    }
  }
  const read = runs.slice(0, PLAN_RUNS_READ).flatMap((r) => (Array.isArray(r.read_sources) ? (r.read_sources as Array<{ kind?: string; id?: string }>) : [])).flatMap((x) => (x?.kind === 'entry' && typeof x.id === 'string' ? [x.id] : []));
  await addNotes(read, 'The notes behind the plan');

  return { title: planner.title ?? '', pages, refs, othersLeftOut: others.size, otherPlansLeftOut: otherPlans.size, archivedLeftOut: archived.size, cardsLeftOut: ownCards.size, shortened, answersRead: runs.length > PLAN_RUNS_READ ? PLAN_RUNS_READ : undefined, readAt };
}

/** Every note behind the plan written out, read with the member's own session: for the copy. */
export async function planInput(viewer: Db, userId: string, plannerId: string, readAt?: string): Promise<PlanInput> {
  const { refs, ...plan } = await loadPlan(sessionReads(viewer), userId, plannerId, readAt);
  const rows = await inChunks(refs.flatMap((r) => r.entryIds), (some) => must<EntryRow[]>(viewer.from('entries').select(ENTRY).in('id', some), BEHIND));
  const notes = rows.filter((e) => e.user_id === userId && !e.trashed_at);
  const shown = await withShownText(viewer, notes);
  return { ...plan, sources: sourcesFrom(refs, shown) };
}

/** The words of each thing behind the plan. A note reads as its page shows it; a planner's page is its boxes. */
export function sourcesFrom(refs: readonly PlanRef[], notes: ReadonlyArray<NoteRow & { text: string }>): Array<{ title: string; text: string }> {
  const byId = new Map(notes.map((n) => [n.id, n]));
  return refs.map((r) => {
    if (r.base) return { title: r.title, text: r.base.body ?? '' };
    const words = r.entryIds.flatMap((id) => {
      const n = byId.get(id);
      return n ? [r.id.startsWith('planner:') ? textOf(sectionsOf(n.sections)) : n.text] : [];
    });
    return { title: r.title, text: words.filter(Boolean).join('\n\n') };
  });
}
