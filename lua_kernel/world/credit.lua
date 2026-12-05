-- Bounded, zero-interest game credit. See CREDIT.md for the public protocol.
local Loans = require('world.loans')
local Ledger = require('ledger.ledger')
local M = {}
local BANK, BORROWER = 'commercial_bank', 'private_enterprise'
local POOL, EQUITY = 'admin_commercial_pool', 10
local choices = { credit_5 = 5, credit_10 = 10 }
local function reject(reason) return {ok=false, reason=reason} end
local function copy(t)
  if type(t) ~= 'table' then return t end
  local out = {}; for k,v in pairs(t) do out[k]=copy(v) end; return out
end
local function participant(w, actor)
  return (actor == BANK or actor == BORROWER) and w.agents[actor] and w.accounts[actor]
end

function M.initialize(w)
  if w.credit then return end
  -- Initial paid-in equity, not a loan or a money mint: admin_commercial_pool -> bank 10,
  -- recorded as reciprocal equity claims. Farmers are untouched. Applied once before the baseline.
  local pool = w.accounts[POOL]
  assert(pool and (pool.money or 0) >= EQUITY, 'credit_equity_source_unavailable')
  pool.money = pool.money - EQUITY
  w.accounts[BANK].money = w.accounts[BANK].money + EQUITY
  w.credit = {seq=0, proposals={}, requests={},
    equity={paid_in={[BANK]={holder=POOL, amount=EQUITY}},
      holdings={[POOL]={issuer=BANK, amount=EQUITY}}},
    funding={
    source=POOL, recipient=BANK, amount=EQUITY, kind='initial_paid_in_equity'}}
end

function M.candidates(w, actor)
  if actor ~= BORROWER or not participant(w, actor) then return reject('invalid_borrower') end
  return {ok=true, candidates={
    {candidate_id='credit_5', lender=BANK, borrower=BORROWER, amount=5, interest=0},
    {candidate_id='credit_10', lender=BANK, borrower=BORROWER, amount=10, interest=0}}}
end

function M.positions(w, actor)
  if not participant(w, actor) then return reject('not_credit_participant') end
  local positions = {}
  for i=1,w.credit.seq do
    local p=w.credit.proposals['credit_'..i]
    local row=copy(p)
    local loan=(w.loans or {})[p.id]
    row.outstanding=loan and loan.outstanding or 0
    positions[#positions+1]=row
  end
  return {ok=true, actor=actor, positions=positions,
    available_money=Ledger.get_available_balance(w,actor,'money'),
    debt=w.accounts[actor].debt or 0, receivable=w.accounts[actor].loan_assets or 0}
end

-- One dispatcher also used on resume; all checks happen at execution time.
function M.command(w, operation, request, actor, reference, amount)
  if not participant(w, actor) then return reject('not_credit_participant') end
  if type(request)~='string' or #request==0 or #request>128
    or type(reference)~='string' then return reject('invalid_request') end
  if operation=='propose' then
    if actor~=BORROWER then return reject('invalid_borrower') end
    if not choices[reference] or amount~=nil then return reject('invalid_candidate') end
  elseif operation=='confirm' then
    if actor~=BANK then return reject('invalid_lender') end
    if amount~=nil then return reject('fixed_terms') end
  elseif operation=='repay' then
    if actor~=BORROWER then return reject('invalid_borrower') end
    if type(amount)~='number' or amount~=amount or amount<=0 or amount>10
      or math.abs(amount*100-math.floor(amount*100+0.5))>1e-6 then return reject('invalid_amount') end
  else return reject('invalid_credit_operation') end
  local old=w.credit.requests[request]
  if old then
    if old.operation~=operation or old.actor~=actor or old.reference~=reference or old.amount~=amount then
      return reject('request_conflict')
    end
    local result=copy(old.result); result.idempotent_hit=true; return result
  end
  if w.paused then
    w.ledger.ai_queue[#w.ledger.ai_queue+1]={type='credit',operation=operation,
      request_id=request,actor_id=actor,reference=reference,amount=amount}
    return {ok=true,queued=true,queue='ai_queue'}
  end
  local result
  if operation=='propose' then
    for _,p in pairs(w.credit.proposals) do
      if p.status=='PENDING' or ((w.loans or {})[p.id] and w.loans[p.id].outstanding>0) then
        return reject('existing_credit')
      end
    end
    w.credit.seq=w.credit.seq+1
    local id='credit_'..w.credit.seq
    local p={id=id,lender=BANK,borrower=BORROWER,amount=choices[reference],interest=0,status='PENDING'}
    w.credit.proposals[id]=p
    result={ok=true,proposal=copy(p),proposal_id=id}
  else
    local p=w.credit.proposals[reference]
    if not p or p.lender~=BANK or p.borrower~=BORROWER then return reject('unknown_agreement') end
    if operation=='confirm' and p.status=='FUNDED' then
      result=copy(p.confirmation); result.idempotent_hit=true
    else
      -- Private namespace; never return an unrelated ledger request's result.
      local ledger_request='credit:'..operation..':'..request
      if w.ledger.by_request_id[ledger_request] then return reject('ledger_request_conflict') end
      if operation=='confirm' then
        result=Loans.issue(w,{id=p.id,request_id=ledger_request,lender=BANK,borrower=BORROWER,amount=p.amount})
      else
        if p.status~='FUNDED' then return reject('not_funded') end
        result=Loans.repay(w,{id=p.id,request_id=ledger_request,amount=amount})
      end
      if not result.ok then return result end
      -- No yield occurs between primitive commit and this visibility assignment.
      result.ledger_entry.visibility='private'
      result={ok=true,proposal_id=p.id,ledger_id=result.ledger_entry.id}
      if operation=='confirm' then p.status='FUNDED'; p.confirmation=copy(result) end
    end
  end
  w.credit.requests[request]={operation=operation,actor=actor,reference=reference,amount=amount,result=copy(result)}
  return copy(result)
end
-- Dispatch of a typed credit item drained from the AI queue on resume.
function M.run_queued(w, item)
  if type(item) ~= 'table' or item.type ~= 'credit' then return reject('invalid_credit_item') end
  if w.paused then return reject('credit_dispatch_requires_running_clock') end
  if type(item.operation) ~= 'string' then return reject('invalid_credit_operation') end
  return M.command(w, item.operation, item.request_id, item.actor_id, item.reference, item.amount)
end
return M
