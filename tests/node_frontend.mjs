import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const frontend = file => readFileSync(new URL('../frontend/' + file, import.meta.url), 'utf8');
const game = frontend('game-ui.js');
const reports = frontend('reports.js');
function functionsFrom(code, begin, end, env = {}) {
  const start = code.indexOf(begin), stop = code.indexOf(end, start);
  assert(start >= 0 && stop > start);
  const context = vm.createContext(env);
  vm.runInContext(code.slice(start, stop), context);
  return context;
}

test('studio entry uses one state guard for polling, streaming and command results', () => {
  assert.match(frontend('index.html'),/url=.\/studio\/index.html/);
  for (const file of ['game-ui.js','decree.js','reports.js','studio/studio.js']) new vm.Script(frontend(file));
  const {acceptState} = functionsFrom(game,'  function acceptState(', '  function publish(');
  const previous = {session_id:'session',state_sequence:8,snapshot:{tick:5,revision:10}};
  const retired = new Set(['old']);
  for (const update of [{state_sequence:7},{snapshot:{tick:4,revision:11}},{snapshot:{tick:5,revision:9}},{session_id:'old'}]) {
    assert.equal(acceptState(previous,{...previous,...update},retired), false);
  }
  const next = {...previous,session_id:'new'};
  assert.equal(acceptState(previous,{...previous,state_sequence:9},retired),true);
  assert.equal(acceptState(previous,next,retired),true);
  assert.equal(acceptState(next,previous,retired),false);
});

test('same-day revision refreshes the active agency and ignores stale session replies', async () => {
  let calls = 0;
  const id = 'central_general_office';
  const context = functionsFrom(game,'  async function getAgent(', '  const sub=', {
    raw:{session_id:'run',snapshot:{tick:0,revision:2}}, route:{kind:'agent',id},
    agentKey:'run/'+id+'/0/1', agentRequest:0, agentView:null, render(){},
    async api(){calls++;return {session_id:calls===2?'old':'run',tick:0,revision:2,visible_state:{active_decrees:[{id:'decree_001'}]}};}
  });
  await context.getAgent(id);
  assert.equal(calls,1);
  assert.equal(context.agentView.visible_state.active_decrees[0].id,'decree_001');
  await context.getAgent(id); assert.equal(calls,1);
  context.raw.snapshot.revision=3;
  await context.getAgent(id); assert.equal(calls,2);
  assert.equal(context.agentView.session_id,'run');
});

test('monthly audit coalesces requests, retries temporary failure and keeps successful original evidence', async () => {
  let ledgers=0, traces=0, displayed;
  const observation={period_index:1,source_id:'chronicle:month:1',complete:true};
  const context = functionsFrom(reports,'  function shouldRetryFiscalEvidence(', '  function syncMonthSelect(', {
    state:{sessionId:'run',evidenceCache:{},evidenceOpen:true,observedMonths:[observation]},evidenceRequests:new Map(),
    evidenceEl:{},targetEvidenceMonth:()=>1,renderEvidence:r=>{displayed=r;},
    async fetchJson(url){
      if(url.endsWith('/evidence')){
        if(++ledgers===1)throw Error('temporary');
        return {session_id:'run',available:true,entries:[{ledger_id:'ledger-1'}]};
      }
      traces++;return {session_id:'run',observations:[observation]};
    }
  });
  await Promise.all([context.loadEvidence(1),context.loadEvidence(1)]);
  assert.equal(displayed.available,false);
  await context.loadEvidence(1,true);
  assert.equal(displayed.entries[0].ledger_id,'ledger-1');
  assert.equal(displayed.observation.source_id,observation.source_id);
  await context.loadEvidence(1,true);
  assert.deepEqual([ledgers,traces],[2,2]);
});
