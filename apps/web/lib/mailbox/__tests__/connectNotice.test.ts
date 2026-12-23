/**
 * @jest-environment node
 *
 * Telling a member that an agent connected (o-core#2071): the right person, name and address go to the
 * e-mail function, and nothing that goes wrong there reaches the agent or puts an address in the log.
 */
import { sendConnectNotice } from '../connectNotice';

const AT = new Date('2026-12-22T14:05:00.000Z');
const c = { userId: 'u1', clientId: 'mbc_1', role: 'worker' as const, agentName: 'Grok Bot', redirectUri: 'http://127.0.0.1:1/cb', canReadPlans: true };
const store = { client: async () => ({ clientName: 'Cursor', redirectUris: [] }) } as never;

function db(over: { user?: unknown; userError?: unknown; invoke?: () => Promise<unknown> } = {}) {
  const invoke = jest.fn(over.invoke ?? (async () => ({ data: { sent: true }, error: null })));
  const getUserById = jest.fn(async () => ({ data: { user: 'user' in over ? over.user : { email: 'member@example.com' } }, error: over.userError ?? null }));
  return { client: { auth: { admin: { getUserById } }, functions: { invoke } } as never, invoke, getUserById };
}

let log: jest.SpyInstance;
beforeEach(() => { log = jest.spyOn(console, 'error').mockImplementation(() => undefined); });
afterEach(() => jest.restoreAllMocks());

it("sends the owner of the connection the agent's name, role, whether it reads plans, return address and time", async () => {
  const d = db();
  expect(await sendConnectNotice(d.client, store, c, AT)).toBe(true);
  expect(d.getUserById).toHaveBeenCalledWith('u1');
  expect(d.invoke).toHaveBeenCalledWith('mailbox-connect-notice', {
    body: { to: 'member@example.com', agentName: 'Grok Bot', role: 'worker', canReadPlans: true, redirectUri: 'http://127.0.0.1:1/cb', connectedAt: '2026-12-22T14:05:00.000Z' },
  });
  expect(log).not.toHaveBeenCalled();
});

it("uses the app's own name when the owner typed none", async () => {
  const d = db();
  await sendConnectNotice(d.client, store, { ...c, agentName: null }, AT);
  expect((d.invoke.mock.calls as unknown as Array<[string, { body: { agentName: string } }]>)[0]![1].body.agentName).toBe('Cursor');
});

it.each([
  ['the account has no address', { user: {} }],
  ['the account cannot be read', { user: null, userError: new Error('member@example.com not found') }],
  ['the e-mail service refuses', { invoke: async () => ({ data: null, error: new Error('refused member@example.com') }) }],
  ['the call itself fails', { invoke: async () => { throw new Error('network, member@example.com'); } }],
])('never throws, and logs no address, when %s', async (_why, over) => {
  expect(await sendConnectNotice(db(over).client, store, c, AT)).toBe(false);
  expect(log).toHaveBeenCalledTimes(1);
  expect(JSON.stringify(log.mock.calls)).not.toContain('member@example.com');
});
