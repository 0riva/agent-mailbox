/** The mailbox's token endpoint: code exchange and refresh (o-core#2069). A new connection is e-mailed to its owner (o-core#2071). */
import { after } from 'next/server';

import { serviceRoleClient } from '../../../_lib/serviceRoleClient';
import { sendConnectNotice } from '../../../../../lib/mailbox/connectNotice';
import { json, oauthErrorResponse, preflight, readParams } from '../../../../../lib/mailbox/http';
import { OAuthError, exchangeCode, refreshTokens } from '../../../../../lib/mailbox/oauth';
import { rpcStore } from '../../../../../lib/mailbox/store';

export const dynamic = 'force-dynamic';

export async function POST(request: Request) {
  try {
    const p = await readParams(request);
    const db = serviceRoleClient();
    const store = rpcStore(db);
    if (p.grant_type === 'authorization_code') {
      const connectedAt = new Date();
      // After the answer has gone out: the agent never waits on, or fails because of, an e-mail.
      return json(await exchangeCode(store, p, (c) => after(() => sendConnectNotice(db, store, c, connectedAt))));
    }
    if (p.grant_type === 'refresh_token') return json(await refreshTokens(store, p));
    throw new OAuthError('unsupported_grant_type', 'grant_type must be authorization_code or refresh_token');
  } catch (error) {
    return oauthErrorResponse(error, 'token');
  }
}

export const OPTIONS = preflight;
