-- Host calls step AFTER payroll/welfare/pressures and multiplies factor next shift.
-- No money issuance, transfers, pressure edits, or production writes here.
local L = require('ledger.ledger')
local A = require('governance.authority')
local copy = require('governance.validation').copy
local M = {}
local sectors = {
  {key='wage1',region='industrial',facility='fac_state_factory',payer='soe_enterprise',receiver='class_workers',due=12},
  {key='wage2',region='agricultural',facility='fac_agri_farm',payer='ministry_agriculture',receiver='class_farmers',due=8}
}
local choices={observe='观察：维持有限停工，等待原通道补薪或期限结束',
  coordinate='全国劳动协调协议：两班能力降至35%，再两班65%，随后恢复；不自动清欠'}
local function no(s) return {ok=false,reason=s} end
local function actor(a) return type(a)=='table' and a.id or a end
local function enabled(w) return w.national_strike and w.national_strike.enabled~=false end
function M.init(w)
  if not w.national_strike then
    w.national_strike={enabled=true,last_tick=w.tick,clock=0,serial=0,bad=0,cooldown=0,used={}}
  end
end
-- Accumulate genuine supplemental payroll once, even across a new payroll cycle.
-- The cache is updated only by the private simulation state, never by a command.
local function repayment(w,d)
  local state=w.national_strike
  local sums=state.repaid_by_effect or {};state.repaid_by_effect=sums
  local entries=w.ledger.entries
  for i=(state.repayment_cursor or 0)+1,#entries do
    local e=entries[i];local terms=e.conditions or {}
    if e.status=='COMMITTED' and e.effect_id and e.source and e.source.kind=='decision'
      and terms.family=='wage_arrears' and type(terms.payroll_tick)=='number' then
      for _,x in ipairs(sectors) do
        for _,tr in ipairs(e.transfers or {}) do
          if tr.from==x.payer and tr.to==x.receiver and tr.resource=='money' then
            local key=e.effect_id..'|'..terms.payroll_tick..'|'..tostring(terms.payroll_ledger_id)..'|'..x.receiver
            sums[key]=(sums[key] or 0)+tr.amount
          end
        end
      end
    end
  end
  state.repayment_cursor=#entries
  local key=d.effect_id..'|'..d.payroll_tick..'|'..tostring(d.payroll_ledger_id)..'|'..d.receiver
  return math.max(0,d.amount-(sums[key] or 0))
end
-- The calendar writes a genuine monthly report even if no pay could be made.
-- Its observation is evidence, never a fabricated zero-money payroll entry.
function M.zero_payroll_report(w,tick)
  if tick<=0 or tick%w.days_per_month~=0 or w.ledger.by_request_id['monthly_wages_t'..tick] then return end
  for i=#w.events,1,-1 do
    local e=w.events[i]; if e.tick<tick then break end
    if e.tick==tick and e.type=='monthly_report' and e.month_index==tick/w.days_per_month
      and e.metrics and e.metrics.wages_paid==0 and e.id then return e.id end
  end
end
local function proof(w,x)
  local c=((w.pressures or {}).slots or {})[x.key]
  local f=w.facilities[x.facility]
  if not c or not f or f.region_id~=x.region or f.owner_id~=x.payer or not w.regions[x.region]
    or c.family~='wage_arrears' or c.region~=x.region or c.payer~=x.payer or c.receiver~=x.receiver
    or c.scheduled~=x.due or type(c.payroll_tick)~='number' then return end
  local e=w.ledger.by_request_id['monthly_wages_t'..c.payroll_tick]
  if not e then
    local report=M.zero_payroll_report(w,c.payroll_tick)
    if report and not c.payroll_ledger_id and c.paid==0 and c.amount==x.due then
      local out=copy(c);out.payroll_report_id=report;return out
    end
    return
  end
  if e.status~='COMMITTED' or e.authority_ref~='monthly_payroll'
    or e.tick~=c.payroll_tick or e.id~=c.payroll_ledger_id then return end
  local paid=0
  for _,t in ipairs(e.transfers or {}) do
    if t.from==x.payer and t.to==x.receiver and t.resource=='money' then paid=paid+t.amount end
  end
  if math.abs(c.amount-(x.due-paid))>0.001 or c.amount<=0 then return end
  return copy(c)
end
local function evidence(w,c)
  local debt,pop,output=0,0,{}
  for i,x in ipairs(sectors) do
    debt=debt+repayment(w,c.debts[i]); pop=pop+w.regions[x.region].population
    local e=w.ledger.by_request_id['production_'..x.facility..w.tick]
    local qty=0
    if e and e.status=='COMMITTED' and e.authority_ref=='facility_operation' then
      for _,b in ipairs(e.mints_burns or {}) do if b.reason=='facility_output' and b.delta>0 then qty=qty+b.delta end end
    end
    output[#output+1]={region=x.region,facility_id=x.facility,output=e and qty or nil,
      receipt_verified=e~=nil and e.status=='COMMITTED',tick=w.tick}
  end
  return {outstanding_total=debt,scheduled_monthly_total=20,affected_sector_count=2,
    covered_region_population=pop,population_label='涉及地区覆盖人口，非罢工参加人数',
    realized_outputs=output,next_shift_factor=M.factor(w,sectors[1].facility),
    forecast_label='下一班能力系数为有据预期；实际产出以结算流水为准',
    remaining_shifts=math.max(0,c.ends-w.national_strike.clock),arrears_automatically_cleared=false}
end
local function publish(w,c,kind,summary,emit,ledger)
  local row=emit({audience='national',family='general_strike',kind=kind,incident_id=c.id,
    affected_regions={'industrial','agricultural'},summary=summary,evidence=evidence(w,c),
    cause_event_id=c.cause_event_id,ledger_id=ledger}, {'player_leader','soe_enterprise','ministry_agriculture'})
  if not c.cause_event_id then c.cause_event_id=row and row.id end
end
function M.factor(w,fid)
  local s=w.national_strike; local c=s and s.case
  if not enabled(w) or not c or c.status~='ACTIVE' then return 1 end
  if fid~=sectors[1].facility and fid~=sectors[2].facility then return 1 end
  if c.coordinated then return s.clock-c.coordinated<2 and 0.35 or 0.65 end
  return 0.5
end
function M.step(w,emit)
  local s=w.national_strike
  if w.paused or not enabled(w) or w.tick<=s.last_tick or w.welfare_settled_tick~=w.tick
    or not w.pressures or w.pressures.last_tick~=w.tick then return end
  local consecutive=w.tick==s.last_tick+1
  s.last_tick=w.tick; s.clock=s.clock+1
  local c=s.case
  if c and c.status=='ACTIVE' then
    local paid=repayment(w,c.debts[1])+repayment(w,c.debts[2])<0.001
    c.good=paid and (c.good+1) or 0
    if s.clock>=c.ends or c.good>=2 then
      c.status='RECOVERED'; s.cooldown=s.clock+30; s.bad=0
      publish(w,c,'general_strike_recovered',c.good>=2 and
        '原补薪通道已实际清偿两区本案欠薪，连续两期核验后下一班恢复；其他压力仍独立生效。' or
        '有限停工或全国协调期限已完成，下一班能力恢复；未付工资仍欠付，其他压力独立生效。',emit)
    end
    return
  end
  if s.clock<s.cooldown then return end
  local a,b=proof(w,sectors[1]),proof(w,sectors[2])
  if not a or not b or a.payroll_tick~=b.payroll_tick then s.bad=0; return end
  local signature=a.effect_id..'|'..b.effect_id
  local total=repayment(w,a)+repayment(w,b)
  if s.used[signature] or repayment(w,a)<2.4 or repayment(w,b)<1.6 or total<6 then s.bad=0; return end
  s.bad=consecutive and s.signature==signature and s.bad+1 or 1; s.signature=signature
  if s.bad<4 then return end
  s.serial=s.serial+1; s.used[signature]=true; s.bad=0
  c={id='general_strike_'..s.serial,status='ACTIVE',debts={a,b},good=0,ends=s.clock+12}
  s.case=c
  publish(w,c,'general_strike_opened',
    '两区月结和欠薪记录共同确认，工业与农业合计欠付至少占应发工资30%，连续四个游戏日未解决，跨区大罢工已形成；下一班两设施能力预计降至50%，最长12班。可观察、经授权订立有代价的全国劳动协调协议，或通过原欠薪通道实际补薪。',emit)
end
local function exact(t,keys)
  if type(t)~='table' then return false end
  for k in pairs(t) do if not keys[k] then return false end end
  return true
end
function M.command(w,cmd,emit)
  if w.paused or not enabled(w) then return no('paused_or_disabled') end
  if not exact(cmd,{type=true,case_id=true,choice_id=true,request_id=true}) or cmd.type~='national_event_decision'
    or type(cmd.case_id)~='string' or #cmd.case_id>128
    or not choices[cmd.choice_id] or type(cmd.request_id)~='string' then return no('invalid_command') end
  local err=L.external_request_error(w,cmd.request_id); if err then return no(err) end
  if #cmd.request_id<1 or #cmd.request_id>128 or cmd.request_id:find('%c') then return no('invalid_request') end
  local old=w.ledger.by_request_id[cmd.request_id]
  if old then
    if old.actor~='player_leader' or old.effect_id~=cmd.case_id..':'..cmd.choice_id
      or (old.conditions or {}).family~='general_strike' then return no('request_id_conflict') end
    return {ok=true,idempotent_hit=true,ledger_entry=old}
  end
  local s=w.national_strike; local c=s.case
  if not c or c.id~=cmd.case_id or c.status~='ACTIVE' then return no('case_closed_or_unknown') end
  if c.coordinated or (cmd.choice_id=='observe' and c.observed) then return no('choice_already_applied') end
  if cmd.choice_id=='coordinate' and c.ends-s.clock<=4 then return no('too_late_to_coordinate') end
  local ok,ref=A.check_permission(w,'player_leader','admin_execution','world')
  if not ok then return no(ref) end
  ok,err=A.check_hard_constraints(w,{actor_id='player_leader',action_type='admin_execution',target_id='world'})
  if not ok then return no(err) end
  local result=L.commit_atomic(w,{request_id=cmd.request_id,actor='player_leader',target='world',
    type='admin_execution',source={kind='decision',id=cmd.request_id},authority_ref=ref,
    effect_id=c.id..':'..cmd.choice_id,conditions={family='general_strike',choice_id=cmd.choice_id},
    visibility='public',transfers={},summary=choices[cmd.choice_id]})
  if not result.ok then return result end
  if cmd.choice_id=='coordinate' then c.coordinated=s.clock; c.ends=s.clock+4 else c.observed=true end
  publish(w,c,'general_strike_decision','两区持续欠薪引发的国家生产冲击：'..choices[cmd.choice_id]..'；已登记决定，后续产出按真实结算核验。',emit,result.ledger_entry.id)
  return result
end
local function candidate(c,id)
  return {candidate_id=c.id..':'..id,action_type='admin_execution',label=choices[id],
    params={world_event_module='national_strike',case_id=c.id,choice_id=id}}
end
function M.candidates(w,a,list)
  local s=w.national_strike; local c=s and s.case
  if actor(a)~='player_leader' or w.paused or not enabled(w) or not c or c.status~='ACTIVE' or c.coordinated then return end
  if not c.observed then list[#list+1]=candidate(c,'observe') end
  if c.ends-s.clock>4 then list[#list+1]=candidate(c,'coordinate') end
end
function M.act(w,request,a,cand,emit)
  if actor(a)~='player_leader' or not exact(cand,{candidate_id=true,action_type=true,label=true,params=true})
    or not exact(cand.params,{world_event_module=true,case_id=true,choice_id=true}) then return no('invalid_candidate') end
  local p=cand.params
  if type(p.case_id)~='string' or not choices[p.choice_id] or p.world_event_module~='national_strike'
    or cand.action_type~='admin_execution' or cand.candidate_id~=p.case_id..':'..p.choice_id then return no('invalid_candidate') end
  return M.command(w,{type='national_event_decision',request_id=request,case_id=p.case_id,choice_id=p.choice_id},emit)
end
function M.view(w,a)
  local s=w.national_strike; local c=s and s.case; local out={family='general_strike',enabled=enabled(w),cases={}}
  if c then
    local options={}; M.candidates(w,a,options)
    out.cases[1]={case_id=c.id,status=c.status,evidence=evidence(w,c),choices=options,
      affected_regions={'industrial','agricultural'}}
  end
  return out
end
return M
