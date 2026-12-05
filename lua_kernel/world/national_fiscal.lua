-- Call init before simulation, step AFTER payroll and welfare, once per day.
-- Observations are incremental committed receipts, never reports or balances.
local L = require('ledger.ledger')
local A = require('governance.authority')
local M = {}
local sectors = {
  {account='soe_enterprise', region='industrial', facility='fac_state_factory'},
  {account='ministry_agriculture', region='agricultural', facility='fac_agri_farm'},
  {account='admin_commercial_pool', region='admin_commercial', facility='fac_commercial_hub'}
}
local homes = {class_workers='industrial', class_farmers='agricultural'}
for _,s in ipairs(sectors) do homes[s.account]=s.region end
local function copy(v)
  if type(v)~='table' then return v end
  local t={}; for k,x in pairs(v) do t[k]=copy(x) end; return t
end
local function no(r) return {ok=false,reason=r} end
local function fresh(month)
  local b={month=month, regions={}, treasury_spend=0}
  for _,s in ipairs(sectors) do b.regions[s.region]={revenue=0,tax=0,cross=0,trades=0} end
  return b
end
local function mapped(w,s)
  local f=w.facilities[s.facility]
  return w.regions[s.region] and w.accounts[s.account] and f and
    f.owner_id==s.account and f.region_id==s.region
end
function M.init(w)
  if w.national_fiscal then return end
  w.national_fiscal={cursor=#w.ledger.entries,last_tick=w.tick,
    bucket=fresh(math.floor(w.tick/30)+1),complete=w.tick%30==0,
    history={},cases={},serial=0,next_tick=0,latched=false,neutral=0,requests={}}
end
local function observe(w,b,e)
  if e.status~='COMMITTED' then return end
  for _,t in ipairs(e.transfers or {}) do
    if t.resource=='money' and t.from=='national_treasury' and t.to~=t.from then
      b.treasury_spend=b.treasury_spend+t.amount
    end
  end
  for _,s in ipairs(sectors) do
    local r=b.regions[s.region]
    if not mapped(w,s) then b.invalid=true end
    for _,t in ipairs(e.transfers or {}) do
      if t.resource=='money' and t.amount>0 and t.from~=t.to then
        if t.from==s.account and t.to=='national_treasury' and
          e.actor=='ministry_finance' and e.type=='resource_transfer' and
          e.authority_ref=='monthly_tax_collection' and e.tick%30==0 and
          e.request_id=='monthly_tax_t'..e.tick then
          r.tax=r.tax+t.amount; r.tax_ledger_id=e.id
        end
        if t.to==s.account and not e.loan_delta then
          local sale=false
          if e.type=='resource_transfer' and e.method=='voluntary_trade' and e.authority_ref=='market_trade' then
            for _,g in ipairs(e.transfers or {}) do
              if g.from==t.to and g.to==t.from and g.amount>0 and
                (g.resource=='production_goods' or g.resource=='survival_goods') then sale=true end
            end
          elseif s.account=='admin_commercial_pool' and e.type=='produce_invest' and
            e.actor==s.account and e.authority_ref=='facility_operation' and
            e.request_id=='production_'..s.facility..e.tick and homes[t.from] then
            -- Existing service recipe: paid household service plus consumed input.
            for _,g in ipairs(e.mints_burns or {}) do
              if g.account==s.account and g.resource=='production_goods' and
                g.delta<0 and g.reason=='facility_input' then sale=true end
            end
          end
          if sale then
            r.revenue=r.revenue+t.amount; r.trades=r.trades+1; r.sale_ledger_id=e.id
            if homes[t.from] and homes[t.from]~=s.region then r.cross=r.cross+t.amount end
          end
        end
      end
    end
  end
end
local function signals(h)
  if #h<5 then return {},{} end
  local down,up={},{}
  for _,s in ipairs(sectors) do
    local a,b=h[1].regions[s.region],h[2].regions[s.region]
    local base={revenue=(a.revenue+b.revenue)/2,tax=(a.tax+b.tax)/2,cross=(a.cross+b.cross)/2}
    local d,g=true,true
    -- Both baseline months must themselves have material paid operations.
    if math.min(a.revenue,b.revenue)<50 or math.min(a.tax,b.tax)<5 then d=false; g=false end
    for i=3,5 do
      local r=h[i].regions[s.region]
      d=d and r.revenue<=base.revenue*0.7 and base.revenue-r.revenue>=20 and
        r.tax<=base.tax*0.7 and base.tax-r.tax>=3
      g=g and r.revenue>=base.revenue*1.3 and r.revenue-base.revenue>=20 and
        r.tax>=base.tax*1.3 and r.tax-base.tax>=3 and
        math.min(a.cross,b.cross)>=10 and r.cross>=base.cross*1.3 and r.cross-base.cross>=20
    end
    if d then down[#down+1]=s.region end
    if g then up[#up+1]=s.region end
  end
  local base=0
  for _,s in ipairs(sectors) do base=base+(h[1].regions[s.region].tax+h[2].regions[s.region].tax)/2 end
  for i=3,5 do
    local total=0; for _,s in ipairs(sectors) do total=total+h[i].regions[s.region].tax end
    if total>base*0.8 or base-total<6 then down={} end
    if total<base*1.2 or total-base<6 then up={} end
  end
  return down,up
end
local function announce(c,emit,kind)
  if emit then local row=emit({family=c.family,kind=kind,audience='national',affected_regions=copy(c.affected_regions),
    incident_id=c.case_id,summary=c.summary,evidence=copy(c.evidence),ledger_id=c.ledger_id,cause_event_id=c.opening_event},
    {'player_leader','ministry_finance','central_finance_comm'}); if not c.opening_event and row then c.opening_event=type(row)=='table' and row.id or row end end
end
function M.step(w,emit)
  M.init(w); local s=w.national_fiscal
  if w.paused or w.tick==s.last_tick then return end
  if w.tick~=s.last_tick+1 then
    -- Missing integration days cannot be interpreted as zero economic activity.
    s.history={}; s.bucket=fresh(math.floor((w.tick-1)/30)+1); s.complete=false
    s.cursor=#w.ledger.entries
  end
  s.last_tick=w.tick
  for i=s.cursor+1,#w.ledger.entries do
    local e=w.ledger.entries[i]
    -- A command posted just after closing belongs to this open accounting month.
    if e.tick<=w.tick then observe(w,s.bucket,e) else s.complete=false end
  end
  s.cursor=#w.ledger.entries
  for _,c in ipairs(s.cases) do
    if c.status=='OPEN' and w.tick>c.expires_tick then c.status='EXPIRED' end
  end
  if w.tick%30~=0 then return end
  if s.complete and not s.bucket.invalid then
    s.history[#s.history+1]=s.bucket
    if #s.history>5 then table.remove(s.history,1) end
  else s.history={} end
  s.bucket=fresh(w.tick/30+1); s.complete=true
  local down,up=signals(s.history)
  if #down<2 and #up<2 then s.neutral=s.neutral+1 else s.neutral=0 end
  if s.latched and s.neutral>=2 and w.tick>=s.next_tick then
    s.latched=false; s.history={}; return -- fresh baseline for a new cycle
  end
  if s.latched or w.tick<s.next_tick or (#down<2 and #up<2) then return end
  s.serial=s.serial+1
  local crisis=#down>=2
  local c={case_id='national_fiscal_'..s.serial,status=crisis and 'OPEN' or 'MILESTONE',
    family=crisis and 'national_fiscal_crisis' or 'national_market_expansion',
    affected_regions=copy(crisis and down or up),opened_tick=w.tick,expires_tick=w.tick+29,
    evidence={months=copy(s.history),units='账本货币单位',baseline_months=2,change_months=3},
    summary=crisis and '全国税收持续衰退：至少两个经济区连续三个月营业收款和实缴税款较非零基期下降三成，且全国月税下降至少两成。建议一次性向两个受影响地区各拨15、合计30；授权、资金或防重复条件不足则保留国库资金。'
      or '全国市场扩张里程碑：至少两个经济区连续三个月营业收款、实缴税款和跨区成交显著增长，全国实缴月税增长至少两成；无附加奖励。'}
  s.cases[#s.cases+1]=c; s.latched=true; s.neutral=0; s.next_tick=w.tick+180
  announce(c,emit,crisis and 'stabilization_proposed' or 'sustained_market_growth')
end
local function eligible(w,c)
  if w.tick>c.expires_tick or c.status~='OPEN' then return false,'case_closed_or_expired' end
  local s=w.national_fiscal
  if not s.complete or s.bucket.invalid then return false,'incomplete_observation' end
  local down=signals(s.history)
  local hit={}; for _,r in ipairs(down) do hit[r]=true end
  local allocations,transfers={},{}
  for i=1,2 do
    local region=c.affected_regions[i]; if not hit[region] then return false,'evidence_changed' end
    for _,sec in ipairs(sectors) do if sec.region==region then
      if not mapped(w,sec) then return false,'region_mapping_changed' end
      allocations[sec.account]=15
      transfers[#transfers+1]={from='national_treasury',to=sec.account,resource='money',amount=15}
    end end
  end
  -- Only this appropriated case can be paid, once. Unrelated audit or rail
  -- spending does not prohibit relief: those receipts have a different purpose.
  -- Available cash already excludes every live reservation. Keep 20 in reserve.
  if L.get_available_balance(w,'national_treasury','money')<50 then return false,'insufficient_free_treasury' end
  for _,actor in ipairs({'player_leader'}) do
    for _,t in ipairs(transfers) do
      local ok,why=A.check_permission(w,actor,'budget_allocation',t.to)
      if not ok then return false,why end
      ok,why=A.check_permission(w,actor,'resource_transfer',t.to)
      if not ok then return false,why end
      ok,why=A.check_hard_constraints(w,{actor_id=actor,action_type='budget_allocation',
        target_id=t.to,receiver=t.to,region_id=homes[t.to],from='national_treasury',fiscal_spend=30,allocations=allocations})
      if not ok then return false,why end
      ok,why=A.check_hard_constraints(w,{actor_id=actor,action_type='resource_transfer',
        target_id=t.to,receiver=t.to,region_id=homes[t.to],from='national_treasury',to=t.to,resource='money',amount=15,
        fiscal_spend=30,allocations=allocations})
      if not ok then return false,why end
    end
  end
  return true,transfers
end
function M.command(w,cmd,emit)
  if type(cmd)~='table' or cmd.type~='national_event_decision' then return nil end
  local s=w.national_fiscal; if not s then return nil end
  local c; for _,x in ipairs(s.cases) do if x.case_id==cmd.case_id then c=x end end
  if not c then return nil end
  local id=cmd.request_id
  if type(id)~='string' or #id==0 or #id>128 or id:find('%c') or L.external_request_error(w,id) then return no('invalid_request_id') end
  if cmd.choice_id~='stabilize' and cmd.choice_id~='retain' then return no('invalid_choice') end
  local old=s.requests[id]
  if old then
    if old.case_id~=c.case_id or old.choice_id~=cmd.choice_id then return no('request_id_conflict') end
    return copy(old.result)
  end
  if w.ledger.by_request_id[id] then return no('request_id_conflict') end
  -- Desktop owns the queue; this module never stores pre-authorized transfers.
  if w.paused then return no('paused_retry_after_resume') end
  if c.status~='OPEN' or w.tick>c.expires_tick then return no('case_closed_or_expired') end
  local result={ok=true,retained=true}
  if cmd.choice_id=='stabilize' then
    local ok,tr=eligible(w,c); if not ok then return no(tr) end
    result=L.commit_atomic(w,{request_id=id,actor='player_leader',target='national_treasury',
      type='national_fiscal_transfer',method='authorized_admin',authority_ref='national_event_decision',
      cause_event_id=c.opening_event,conditions={family=c.family,non_operating=true},
      transfers=tr,visibility='public',summary='跨区财政稳定拨款：两个受影响运营账户各15，合计30；非营业收入、非工资。'})
    if not result.ok then return result end
    c.ledger_id=result.ledger_entry.id; c.status='FUNDED'
    c.summary='跨区财政稳定拨款已到账：两个确受影响地区的运营账户各15，合计30；使用未锁国库现金，不计营业收入、税基或工资。'
  else
    c.status='RETAINED'; c.summary='全国税收衰退案件已决定保留国库资金；未新增税收、借款或提款权限。'
  end
  s.requests[id]={case_id=c.case_id,choice_id=cmd.choice_id,result=copy(result)}
  announce(c,emit,c.status=='FUNDED' and 'stabilization_paid' or 'treasury_retained')
  return copy(result)
end
function M.view(w,actor)
  local out={cases={}}
  if actor~='player_leader' and actor~='ministry_finance' and actor~='central_finance_comm' then return out end
  for _,c in ipairs((w.national_fiscal or {}).cases or {}) do
    local v=copy(c); v.choices={}
    if c.status=='OPEN' and w.tick<=c.expires_tick then
      local ok,why=eligible(w,c)
      v.choices={{choice_id='retain',label='保留国库资金'},
        {choice_id='stabilize',label='固定跨区拨款30',enabled=ok,reason=not ok and why or nil}}
    end
    out.cases[#out.cases+1]=v
  end
  return out
end
function M.candidates(w,actor,list) return list or {} end
function M.act(w,request,actor,candidate,emit)
  return no('national_leader_command_required')
end
return M
