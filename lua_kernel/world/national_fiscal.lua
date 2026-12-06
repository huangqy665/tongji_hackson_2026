-- Call init before simulation, step AFTER payroll and welfare, once per day.
-- Observations are incremental committed receipts, never reports or balances.
local M = {}
local sectors = {
  {account='soe_enterprise', region='industrial', facility='fac_state_factory'},
  {account='ministry_agriculture', region='agricultural', facility='fac_agri_farm'},
  {account='admin_commercial_pool', region='admin_commercial', facility='fac_commercial_hub'}
}
local names={industrial='工业区',agricultural='农业区',admin_commercial='行政商业区'}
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
    history={},cases={},serial=0,regions={},requests={}}
end
local function observe(w,b,e)
  if e.status~='COMMITTED' or not e.request_id or w.ledger.by_request_id[e.request_id]~=e then return end
  b.seen=b.seen or {}
  if b.seen[e.request_id] then return end
  b.seen[e.request_id]=true
  for _,t in ipairs(e.transfers or {}) do
    if t.resource=='money' and t.from=='national_treasury' and t.to~=t.from then
      b.treasury_spend=b.treasury_spend+t.amount
    end
  end
  for _,s in ipairs(sectors) do
    local r=b.regions[s.region]
    if not mapped(w,s) then r.invalid=true end
    for _,t in ipairs(e.transfers or {}) do
      if t.resource=='money' and t.amount>0 and t.from~=t.to then
        if t.from==s.account and t.to=='national_treasury' and
          e.actor=='ministry_finance' and e.type=='resource_transfer' and
          e.authority_ref=='monthly_tax_collection' and e.tick%30==0 and
          e.request_id=='monthly_tax_t'..e.tick then
          r.tax=r.tax+t.amount; r.tax_ledger_id=e.id
        end
        if t.to==s.account and not e.loan_delta and not (e.conditions or {}).non_operating then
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
    if a.invalid or b.invalid or math.min(a.revenue,b.revenue)<50 or math.min(a.tax,b.tax)<5 then d=false; g=false end
    for i=3,5 do
      local r=h[i].regions[s.region]
      d=d and not r.invalid and r.revenue<=base.revenue*0.7 and base.revenue-r.revenue>=20 and
        r.tax<=base.tax*0.7 and base.tax-r.tax>=3
      g=g and not r.invalid and r.trades>0 and r.revenue>=base.revenue*1.3 and r.revenue-base.revenue>=20 and
        r.tax>=base.tax*1.3 and r.tax-base.tax>=3
    end
    if d then down[#down+1]=s.region end
    if g then up[#up+1]=s.region end
  end
  return down,up
end
local function announce(c,emit,kind)
  if emit then local row=emit({family=c.family,kind=kind,audience='leadership',affected_regions=copy(c.affected_regions),
    incident_id=c.case_id,summary=c.summary,evidence=copy(c.evidence),ledger_id=c.ledger_id,cause_event_id=c.opening_event},
    {'player_leader','ministry_finance','central_finance_comm'}); if not c.opening_event and row then c.opening_event=type(row)=='table' and row.id or row end end
end
-- A tax trend reports realized operations. Ordinary budgets retain their own receipts.
function M.step(w,emit)
  M.init(w); local s=w.national_fiscal
  if w.paused or w.tick==s.last_tick then return end
  if w.tick~=s.last_tick+1 then
    -- Missing integration days cannot be interpreted as zero economic activity.
    for _,state in pairs(s.regions) do state.history={} end
    s.history={}; s.bucket=fresh(math.floor((w.tick-1)/30)+1); s.complete=false
    s.cursor=#w.ledger.entries
  end
  s.bucket.first=s.bucket.first or (s.cursor+1)
  s.last_tick=w.tick
  for _,sec in ipairs(sectors) do
    if not mapped(w,sec) then s.bucket.regions[sec.region].invalid=true end
  end
  for i=s.cursor+1,#w.ledger.entries do
    local e=w.ledger.entries[i]
    -- A command posted just after closing belongs to this open accounting month.
    if e.tick<=w.tick then observe(w,s.bucket,e) else s.complete=false end
  end
  s.cursor=#w.ledger.entries; s.bucket.last=s.cursor
  if w.tick%30~=0 then return end
  for _,sec in ipairs(sectors) do
    local rid=sec.region
    local state=s.regions[rid] or {history={},next_tick=0,neutral=0}
    s.regions[rid]=state
    if s.complete and mapped(w,sec) and not s.bucket.regions[rid].invalid then
      state.history[#state.history+1]=copy(s.bucket)
      if #state.history>5 then table.remove(state.history,1) end
    else state.history={} end
    local down,up=signals(state.history)
    local crisis,growth=false,false
    for _,r in ipairs(down) do if r==rid then crisis=true end end
    for _,r in ipairs(up) do if r==rid then growth=true end end
    state.neutral=(crisis or growth) and 0 or state.neutral+1
    if state.latched and state.neutral>=2 and w.tick>=state.next_tick then
      state.latched=false; state.history={}
    elseif not state.latched and w.tick>=state.next_tick and (crisis or growth) then
      s.serial=s.serial+1
      local c={case_id='national_fiscal_'..rid..'_'..s.serial,
        status=crisis and 'OPEN' or 'MILESTONE',
        family=crisis and 'national_fiscal_crisis' or 'national_market_expansion',
        affected_regions={rid},opened_tick=w.tick,
        history=copy(state.history)}
      local baseline=c.history[1].regions[rid]
      local second=c.history[2].regions[rid]
      local current=c.history[5].regions[rid]
      local revenue=(baseline.revenue+second.revenue)/2
      local tax=(baseline.tax+second.tax)/2
      c.summary=string.format('%s%s：连续三个月营业收款和实缴税款较本区两个基期月%s至少三成；基期月均→当期营业收款%.2f→%.2f，实缴税款%.2f→%.2f。',
        names[rid],crisis and '税收持续衰退' or '市场持续扩张',crisis and '下降' or '增长',
        revenue,current.revenue,tax,current.tax)
      c.evidence={regions={[rid]={months={}}},baseline_months=2,change_months=3,units='账本货币单位'}
      for i,b in ipairs(c.history) do
        local r=b.regions[rid]
        c.evidence.regions[rid].months[i]={month=b.month,revenue=r.revenue,tax=r.tax,trades=r.trades,cross=r.cross}
      end
      s.cases[#s.cases+1]=c
      state.latched=true; state.neutral=0; state.next_tick=w.tick+180
      announce(c,emit,crisis and 'stabilization_proposed' or 'sustained_market_growth')
    end
  end
  s.bucket=fresh(w.tick/30+1); s.bucket.first=s.cursor+1; s.complete=true
end

local function findcase(w,id)
  for _,c in ipairs((w.national_fiscal or {}).cases or {}) do
    if c.case_id==id then return c end
  end
end
function M.owns(w,id) return findcase(w,id)~=nil end
local function verified(w,c)
  local rid=c.affected_regions[1]
  local sec
  for _,v in ipairs(sectors) do if v.region==rid then sec=v end end
  if not sec or not mapped(w,sec) or #c.affected_regions~=1 or #c.history~=5 then return end
  local h,public={},{}
  for i,old in ipairs(c.history) do
    if not old.first or not old.last then return end
    local b=fresh(old.month)
    for j=old.first,old.last do
      local e=w.ledger.entries[j]
      if not e then return end
      observe(w,b,e)
    end
    local r=b.regions[rid]
    local original=old.regions[rid]
    for _,key in ipairs({'revenue','tax','trades','cross'}) do
      if r[key]~=original[key] then return end
    end
    h[i]=b
    public[i]={month=old.month,revenue=r.revenue,tax=r.tax,trades=r.trades,cross=r.cross}
  end
  local down,up=signals(h)
  local found=false
  for _,r in ipairs(c.family=='national_fiscal_crisis' and down or up) do if r==rid then found=true end end
  if not found then return end
  return {regions={[rid]={months=public}},baseline_months=2,change_months=3,units='账本货币单位'}
end
function M.public_evidence(w,row)
  if type(row)~='table' then return end
  local c=findcase(w,row.incident_id)
  if not c or row.family~=c.family or row.audience~='leadership' or
    type(row.affected_regions)~='table' or #row.affected_regions~=1 or
    row.affected_regions[1]~=c.affected_regions[1] then return end
  local kinds={OPEN='stabilization_proposed',MILESTONE='sustained_market_growth'}
  if not kinds[c.status] or row.kind~=kinds[c.status] or row.ledger_id~=c.ledger_id then return end
  for k in pairs(row.affected_regions) do if k~=1 then return end end
  local evidence=verified(w,c)
  if not evidence then return end
  return {status=c.status,stage=c.case_id..':'..c.status,assessment='observed',
    severity=c.family=='national_fiscal_crisis' and 'major' or 'development',evidence=evidence}
end
-- There was no institutional stabilization candidate here. Do not turn the
-- removed player-only grant into a new institutional spending power.
function M.command(w,cmd,emit)
  if type(cmd)~='table' or cmd.type~='national_event_decision' or not findcase(w,cmd.case_id) then return nil end
  return no('observational_event')
end
function M.view(w,actor)
  local out={cases={}}
  if actor~='player_leader' and actor~='ministry_finance' and actor~='central_finance_comm' then return out end
  for _,c in ipairs((w.national_fiscal or {}).cases or {}) do
    out.cases[#out.cases+1]={case_id=c.case_id,family=c.family,status=c.status,
      affected_regions=copy(c.affected_regions),summary=c.summary,evidence=copy(c.evidence),ledger_id=c.ledger_id}
  end
  return out
end
function M.candidates(w,actor,list) return list or {} end
function M.act(w,request,actor,candidate,emit)
  return no('observational_event')
end
return M
