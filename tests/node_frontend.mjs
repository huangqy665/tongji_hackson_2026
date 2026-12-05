import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const html = readFileSync(new URL('../frontend/index.html', import.meta.url), 'utf8');
const reports = readFileSync(new URL('../frontend/reports.js', import.meta.url), 'utf8');

test('frontend scripts parse and one ingress rejects stale states and retired sessions', () => {
  for (const match of html.matchAll(/<script>([\s\S]*?)<\/script>/g)) new vm.Script(match[1]);
  const source = html.slice(html.indexOf('function apply(st,force='), html.indexOf('// All transport inputs'));
  const state = { session_id: 'new-run', state_sequence: 8, snapshot: { tick: 5, revision: 10 } };
  const sandbox = { S: state, getSid: s => s.session_id || '', retiredSessions: new Set(['retired']),
    AG: {}, AGT: {}, selectedTx: null, lastRegionId: null, sel: {}, agentReqSeq: 0,
    getSp: s => s.speed, speedSupported: false, last: '', render() {}, emit() {}, loadAgent() {} };
  const context = vm.createContext(sandbox); vm.runInContext(source, context);
  assert.equal(context.apply({ ...state, state_sequence: 7 }), false);
  assert.equal(context.apply({ ...state, snapshot: { tick: 5, revision: 9 } }), false);
  assert.equal(context.apply({ ...state, snapshot: { tick: 4, revision: 11 } }), false);
  assert.equal(context.apply({ ...state, session_id: 'retired' }), false);
  assert.equal(context.apply({ ...state, state_sequence: 9, snapshot: { tick: 5, revision: 11 } }), true);
  assert.equal(context.S.snapshot.revision, 11);
});

test('same-day revision refreshes agent view instead of reusing the old decree cache', async () => {
  const source = html.slice(html.indexOf('async function loadAgent()'), html.indexOf('\nfunction renderRuntime()'));
  let calls = 0;
  const id = 'central_general_office';
  const sandbox = { sel: { agent: id }, S: { session_id: 'run', snapshot: { tick: 0, revision: 2 } },
    getSid: s => s.session_id, AG: { [id]: { _sid: 'run', visible_state: { active_decrees: [] } } },
    AGT: { [id]: '0:1' }, agentReqSeq: 0, pane() {},
    api: async () => { calls++; return { tick: 0, revision: 2, session_id: 'run', visible_state: { active_decrees: [{ id: 'decree_001' }] } }; } };
  const context = vm.createContext(sandbox); vm.runInContext(source, context);
  await context.loadAgent();
  assert.equal(calls, 1);
  assert.equal(sandbox.AG[id].visible_state.active_decrees[0].id, 'decree_001');
});

test('temporary evidence failure can be retried successfully without resetting the game', async () => {
  const source = reports.slice(reports.indexOf('  async function loadEvidence('), reports.indexOf('\n  function syncMonthSelect('));
  let calls = 0, displayed;
  const sandbox = { state: { sessionId: 'run', evidenceCache: {}, evidenceOpen: true }, evidenceRequests: new Map(),
    evidenceEl: {}, targetEvidenceMonth: () => 1, renderEvidence: r => { displayed = r; },
    fetchJson: async () => { calls++; if (calls === 1) throw Error('temporary'); return { session_id: 'run', available: true, entries: [{ ledger_id: 'ledger-1' }] }; } };
  const context = vm.createContext(sandbox); vm.runInContext(source, context);
  await context.loadEvidence(1);
  assert.equal(displayed.available, false);
  await context.loadEvidence(1);
  assert.equal(calls, 2);
  assert.equal(displayed.entries[0].ledger_id, 'ledger-1');
  await context.loadEvidence(1);
  assert.equal(calls, 2, 'Successful archived evidence remains cached');
});
