/**
 * Tells a member that an AI agent has just connected to their mailbox (o-core#2071), through the
 * mailbox-connect-notice function. Never throws: a connection must not fail because an e-mail did.
 * Logs say why one was not sent and never carry the address.
 */
import type { SupabaseClient } from '@supabase/supabase-js';

import type { Connected } from './oauth';
import type { MailboxStore } from './store';

export async function sendConnectNotice(db: SupabaseClient, store: Pick<MailboxStore, 'client'>, c: Connected, at: Date): Promise<boolean> {
  try {
    const { data, error: accountError } = await db.auth.admin.getUserById(c.userId);
    const to = data?.user?.email;
    if (accountError || !to) return notSent(accountError ? 'the account could not be read' : 'the account has no address');
    // No name typed on the Connect page: the app's own name, as Settings shows it.
    const agentName = c.agentName ?? (await store.client(c.clientId))?.clientName ?? null;
    const { error } = await db.functions.invoke('mailbox-connect-notice', {
      body: { to, agentName, role: c.role, canReadPlans: c.canReadPlans, redirectUri: c.redirectUri, connectedAt: at.toISOString() },
    });
    return error ? notSent('the e-mail service refused it') : true;
  } catch {
    return notSent('something failed on the way');
  }
}

function notSent(why: string): false {
  // eslint-disable-next-line no-console -- the server log is where a notice that did not go out is read
  console.error('[mailbox] new-connection e-mail not sent:', why);
  return false;
}
