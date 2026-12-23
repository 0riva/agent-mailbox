/**
 * What counts as approved on a Business Agents project (o-core#2185), decided here and nowhere else: the planner's Draft
 * mark, the copy a subscriber takes and what their own AI reads all ask this file.
 *
 * An approval is the box's WORDING, stored when the owner writes the box, applauds it, applauds a suggestion for it or
 * consents to its proposal (`agent_box_approvals`). A box is approved only while it still says that. Anything without a
 * matching record is a draft: a missing record can only make approved text a draft, never the reverse.
 *
 * A line the owner sent to Dominoes is approved on its own. Only the page's own card says so (`mine_planner_cards`): a
 * checkmark written in the box is never proof, since an agent can write one.
 */
import { CONSENT_BOXES, PLANNERS, PROPOSAL_BRIEF_KEY, plannerPages, type PlannerPage } from '../../constants/planners';
import { splitTaskPriority } from '../../utils/taskUtils';

export type ApprovedHow = 'edit' | 'applaud' | 'suggestion' | 'consent';
export interface BoxApproval {
  text: string;
  how: ApprovedHow;
}
/** The words of each line on a page's own card, as `lineWords` gives them. */
export type SentLines = ReadonlySet<string>;

const LIST_MARK = /^\s*[-*+•]\s+/;
const TASK_MARK = /^\s*(?:[☐☑✓◐]|\[[\sxX-]\])\s*/;

/**
 * A line's words without its layout: its list mark, and a task's box, tick and priority. Accepting a suggestion re-lays
 * its lines as bullets, and Dominoes ticks a task or moves its priority in the box itself; none of that changes what the
 * line says.
 */
function plainLine(line: string): string {
  const bare = line.replace(LIST_MARK, '');
  const task = bare.replace(TASK_MARK, '');
  return (task === bare ? bare : splitTaskPriority(task).text).replace(/\s+/g, ' ').trim();
}

/** A box's words, its layout aside. */
export function boxWords(text: string | null | undefined): string {
  return (text ?? '').split(/\r?\n/).map(plainLine).filter(Boolean).join(' ');
}

/** One line's words as a card of the page is matched against them. */
export function lineWords(line: string): string {
  return splitTaskPriority(plainLine(line)).text.replace(/\s+/g, ' ').trim().toLowerCase();
}

export function isApproved(text: string | null | undefined, approval: BoxApproval | undefined): boolean {
  const words = boxWords(text);
  return !!words && !!approval && boxWords(approval.text) === words;
}

const CONSENT_KEYS: ReadonlySet<string> = new Set([CONSENT_BOXES.opportunity.key, CONSENT_BOXES.approach.key]);

/** What a box says, split into what the owner approved and what is still a draft. */
export function boxStanding(boxKey: string, text: string | null | undefined, approval: BoxApproval | undefined, sent?: SentLines): { approved: string[]; draft: string[] } {
  const lines = (text ?? '').split(/\r?\n/).filter((l) => plainLine(l));
  // Only the owner writes a proposal's brief: no agent is ever offered it (`agentSlots`).
  if (boxKey === PROPOSAL_BRIEF_KEY || isApproved(text, approval)) return { approved: lines, draft: [] };
  return { approved: lines.filter((l) => sent?.has(lineWords(l))), draft: lines.filter((l) => !sent?.has(lineWords(l))) };
}

/** A box with anything in it not approved. An empty box and a consent date are neither draft nor approved. */
export function isDraft(boxKey: string, text: string | null | undefined, approval: BoxApproval | undefined, sent?: SentLines): boolean {
  return !CONSENT_KEYS.has(boxKey) && boxStanding(boxKey, text, approval, sent).draft.length > 0;
}

const agentPage = (pageKey: string): PlannerPage | undefined => plannerPages(PLANNERS.agents).find((p) => p.page.key === pageKey)?.page;

/** The boxes one consent covers: the Opportunity's are the proposal's own, the Approach's the ones it opens. */
export function consentPart(pageKey: string, consentKey: string): readonly string[] {
  const page = agentPage(pageKey);
  if (!page?.rows?.consent) return [];
  if (consentKey === CONSENT_BOXES.opportunity.key) return page.boxes.filter((b) => !b.owner).map((b) => b.key);
  if (consentKey === CONSENT_BOXES.approach.key) return (page.rows.expand?.boxes ?? []).map((b) => b.key);
  return [];
}

export const isConsentKey = (boxKey: string): boolean => CONSENT_KEYS.has(boxKey);
