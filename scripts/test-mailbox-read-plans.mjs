#!/usr/bin/env node
/**
 * Behavioural contract: a member's connected AI reads their Business Agents plans, and nothing else (o-core#2185).
 *
 *   node scripts/test-mailbox-read-plans.mjs
 *
 * Applies the mailbox migrations and the reading permission inside one transaction, tries every way to reach a plan that is not one's own, and rolls back.
 * The database must be as current as the repo (the shared local one lags): point DATABASE_URL at a fresh copy, made by
 * scratch-oriva-db.sh in the oriva-local-dev-environment skill.
 *  - NO SECOND COPY: the migration files themselves are applied; only the reading migration's own BEGIN/COMMIT lines are
 *    taken out, or its COMMIT would save the test's changes;
 *  - NO FOOTPRINT: one transaction, always rolled back;
 *  - NO FALSE PASS: every declared assertion must be reported, and all true.
 */
import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync, mkdtempSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const read = (f) => readFileSync(join(ROOT, 'supabase/migrations', f), 'utf8');
// The suite removes any copy of the mailbox first, then these put it back as the reading migration found it.
const MAILBOX = [
  '20261023201527_agent_mailbox.sql', '20261023202708_agent_mailbox_tighten.sql', '20261023203732_agent_mailbox_rpc.sql',
  '20261023215923_agent_mailbox_rename.sql', '20261023222354_agent_mailbox_name_at_connect.sql', '20261107174512_mailbox_project_handover.sql',
  '20261126000328_mailbox_tasks.sql',
].map(read);
const PGURL = process.env.DATABASE_URL || 'postgresql://postgres:postgres@127.0.0.1:54331/postgres';

const fail = (msg) => {
  console.error(`\n✗ ${msg}`);
  process.exit(1);
};

const reading = read('20261223181614_mailbox_read_plans.sql').replace(/^(BEGIN|COMMIT);$/gm, '');
if (/^\s*(BEGIN|COMMIT)\s*;/im.test(reading)) fail('the reading migration still commits: refusing to run it');
const suite = readFileSync(join(ROOT, 'supabase/migrations/__tests__/mailbox_read_plans.test.sql'), 'utf8');
const declared = [...new Set([...suite.matchAll(/'(t\d+_[a-z0-9_]+)'/g)].map((m) => m[1]))];
if (declared.length === 0) fail('the suite declares no assertions — refusing to report a pass');
if (!suite.includes('--@@MIGRATION@@')) fail('the suite has no --@@MIGRATION@@ marker');
const script = join(mkdtempSync(join(tmpdir(), 'mailbox-read-plans-')), 'run.sql');
writeFileSync(script, ['BEGIN;', suite.replace('--@@MIGRATION@@', () => [...MAILBOX, reading].join('\n')), 'ROLLBACK;'].join('\n'));

let out;
try {
  out = execFileSync('psql', [PGURL, '-v', 'ON_ERROR_STOP=1', '-At', '-f', script], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
} catch (error) {
  const lines = String(error.stderr || error.message).split('\n').filter(Boolean);
  fail(`psql failed: ${lines.find((l) => l.includes('ERROR')) || lines[0]}`);
}
const results = new Map(out.split('\n').map((l) => l.match(/^(t\d+_[a-z0-9_]+)=(true|false)$/)).filter(Boolean).map((m) => [m[1], m[2] === 'true']));
const missing = declared.filter((n) => !results.has(n));
if (missing.length) fail(`${missing.length} declared assertion(s) never reported: ${missing.join(', ')}`);
for (const [name, ok] of results) console.log(`${ok ? '✓' : '✗'} ${name}`);
const failed = [...results].filter(([, ok]) => !ok);
if (failed.length) fail(`${failed.length} of ${results.size} assertions false`);
console.log(`\n✓ ${results.size} of ${declared.length} reading assertions true (rolled back)`);
