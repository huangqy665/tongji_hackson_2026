-- Host calls step AFTER resource/payroll settlement. No host wiring here.
local M = {}
local L = require('ledger.ledger')
local H = require('governance.authority')
local S = require('world.seasons')
local regions = {'industrial','agricultural','admin_commercial'}
local homes = {industrial='class_workers', agricultural='class_farmers',admin_commercial='admin_commercial_pool'}
local function copy(x)
  if type(x)~='table' then return x end
  local t={}; for k,v in pairs(x) do t[k]=copy(v) end; return t
end
local function floor2(x) return math.floor(math.max(0,x)*100+1e-7)/100 end
local function deny(r) return {ok=false,reason=r} end
local function avail(w,a) return L.get_available_balance(w,a,'survival_goods') end
function M.init(w)
  if w.national_food then return end
  w.national_food={enabled=true,disabled={},last_tick=-1,clock=0,serial=0,
    streak={},cases={},seen={},cooldown={},weather={},history={},requests={}}
end
-- Saved with the world; missing fields use defaults for older saves.
local defaults={harvest_bonus_days=5,harvest_window_days=30,harvest_delivery_days=5,harvest_national_days=7,
  harvest_region_share=0.20,harvest_daily_days=0.5,relief_days=6,
  relief_min_days=1,leader_wait_days=3}
local function param(w,k)
  local v=(w.national_food.parameters or {})[k]
  if type(v)~='number' or v~=v or v==math.huge or v<defaults[k] then return defaults[k] end
  if k=='harvest_window_days' then return 30 end
  if k=='relief_days' then return math.min(7,v) end
  return v
end
local function enabled(s,f) return s.enabled and not s.disabled[f] end
local function post(w,c,kind,summary,evidence,emit,ledger)
  local row={audience='national',family=c.family,kind=kind,incident_id=c.id,
    affected_regions=copy(c.regions),summary=summary,evidence=copy(evidence),
    cause_event_id=c.cause,ledger_id=ledger}
  local wakes={}; for _,id in ipairs({'player_leader','ministry_agriculture','ministry_finance'}) do
    if w.agents[id] then wakes[#wakes+1]=id end
  end
  local inserted=emit(row,wakes)
  if not c.cause and inserted then c.cause=inserted.id end
  local hist=w.national_food.history; hist[#hist+1]=copy(row)
  if #hist>32 then table.remove(hist,1) end
end
local function newcase(w,f,rs)
  local s=w.national_food; s.serial=s.serial+1
  local c={id='national_food:'..f..':'..s.serial,family=f,regions=copy(rs),status='OPEN',recovery=0}
  s.cases[c.id]=c; return c
end
local function sample(w)
  local out={}; local population=0
  for _,id in ipairs(regions) do
    local r=w.regions[id]
    if r and w.accounts[homes[id]] then
      local need=r.daily_food_requirement or 0
      local gap=math.min(need,math.max(0,r.food_shortage or 0))
      out[id]={population=r.population,need=need,gap=gap,
        ratio=need>0 and gap/need or 0,stock=avail(w,homes[id])}
      population=population+r.population
    end
  end
  return out,population
end
local function allocation(w,c)
  local data=sample(w); local gaps,total,need={},0,0
  local horizon=param(w,'relief_days')
  for _,id in ipairs(c.regions) do
    local d=data[id]
    -- Severity scales the six-day target; existing unlocked local food offsets
    -- it. Surplus in another region is never treated as public relief stock.
    local n=d and floor2(math.max(0,d.gap*horizon-d.stock)) or 0
    if n>0 then
      gaps[#gaps+1]={region=id,gap=n,need=d.need}; total=total+n; need=need+d.need
    end
  end
  if #gaps<2 then return nil end
  local budget=floor2(math.min(total,avail(w,'national_treasury')))
  if budget<need*param(w,'relief_min_days') then return nil end
  local transfers,benefits,paid={},{},0
  for _,g in ipairs(gaps) do
    local n=floor2(budget*g.gap/total)
    if n<g.need*0.25 then return nil end
    transfers[#transfers+1]={from='national_treasury',to=homes[g.region],resource='survival_goods',amount=n}
    benefits[g.region]=n; paid=paid+n
  end
  if paid+1e-7<need*param(w,'relief_min_days') then return nil end
  return transfers,benefits,{target_days=horizon,total_delivered=paid,
    region_count=#gaps,effective_gap=total,affected_daily_need=need,
    equivalent_ration_days=paid/need,unit='survival_goods游戏单位'}
end

local function legal(w,actor,transfers)
  if actor~='player_leader' and actor~='ministry_finance' then return false,'wrong_actor' end
  -- A finance office alone is not ownership of the treasury: require an
  -- actual authority edge/grant. Missing authority leaves the case pending.
  local ok,ref=H.check_permission(w,actor,'resource_transfer','national_treasury')
  if not ok then return false,ref end
  for _,tr in ipairs(transfers) do
    ok,ref=H.check_permission(w,actor,'resource_transfer',tr.to)
    if not ok then return false,ref end
    for _,rid in ipairs(regions) do if homes[rid]==tr.to then
      ok,ref=H.check_hard_constraints(w,{actor_id=actor,target_id=tr.to,
        region_id=rid,action_type='resource_transfer',from=tr.from,to=tr.to,
        resource=tr.resource,amount=tr.amount})
      if not ok then return false,ref end
    end end
  end
  return true,ref
end
local function decide(w,actor,cmd,emit,internal)
  local s=w.national_food
  if w.paused then return deny('world_paused') end
  if not s or not enabled(s,'national_food_crisis') then return deny('disabled') end
  if type(cmd)~='table' then return deny('invalid_command') end
  for k in pairs(cmd) do
    if k~='type' and k~='case_id' and k~='choice_id' and k~='request_id' then return deny('unexpected_field') end
  end
  if cmd.type~='national_event_decision' or (cmd.choice_id~='relief' and cmd.choice_id~='defer') then return deny('invalid_choice') end
  local req=cmd.request_id
  if type(req)~='string' or #req==0 or #req>128 or req:find('%c') then return deny('invalid_request_id') end
  if not internal and L.external_request_error(w,req) then return deny('reserved_request_id') end
  local old=s.requests[req]
  if old then
    if old.actor~=actor or old.case_id~=cmd.case_id or old.choice_id~=cmd.choice_id then return deny('request_id_conflict') end
    local result=copy(old.result); result.idempotent_hit=true; return result
  end
  if w.ledger.by_request_id[req] then return deny('request_id_conflict') end
  local c=s.cases[cmd.case_id]
  if not c or c.family~='national_food_crisis' or c.status~='OPEN' or c.decided then return deny('case_closed') end
  if actor~='player_leader' and actor~='ministry_finance' then return deny('wrong_actor') end
  if actor=='ministry_finance' and s.clock<(c.decision_after or math.huge) then return deny('leader_choice_window') end
  local result
  if cmd.choice_id=='defer' then
    if actor~='player_leader' then return deny('wrong_actor') end
    result={ok=true,status='DEFERRED'}
  else
    local transfers,benefits,evidence=allocation(w,c)
    if not transfers then return deny('insufficient_effective_gap_or_stock') end
    local ok,ref=legal(w,actor,transfers); if not ok then return deny(ref) end
    if type(emit)~='function' then return deny('missing_public_emitter') end
    result=L.commit_atomic(w,{request_id=req,actor=actor,type='resource_transfer',
      source={kind=internal and 'event' or 'decision',id=req},effect_id=c.id,
      cause_event_id=c.cause,authority_ref=ref,transfers=transfers,
      visibility='private',scope={actor},summary='全国粮食保供：按有效缺口原子拨付国库可用粮。'})
    if not result.ok then return result end
    result={ok=true,ledger_id=result.ledger_entry.id,benefits=benefits}
    evidence.realized=true; evidence.regional_food_increase=benefits
    post(w,c,'relief_settled',string.format('国家应急赈济已实交%.2f游戏单位口粮至%d个地区，相当于受援地区%.2f天口粮；按严重度与本地可用库存核定，保障目标上限%d天。未来消费与恢复待核验，本批不重复拨付。',
      evidence.total_delivered,evidence.region_count,evidence.equivalent_ration_days,evidence.target_days),
      evidence,emit,result.ledger_id)
  end
  c.decided=cmd.choice_id
  s.requests[req]={actor=actor,case_id=c.id,choice_id=cmd.choice_id,result=copy(result)}
  return result
end
function M.command(w,cmd,emit) return decide(w,'player_leader',cmd,emit,false) end
function M.candidates(w,actor,list)
  list=list or {}; actor=type(actor)=='table' and actor.id or actor
  local s=w.national_food
  if w.paused or not s or not enabled(s,'national_food_crisis') then return list end
  for _,c in pairs(s.cases) do if c.family=='national_food_crisis' and c.status=='OPEN' and not c.decided then
    local tr=allocation(w,c)
    if tr and (actor~='ministry_finance' or s.clock>=(c.decision_after or math.huge)) and legal(w,actor,tr) then list[#list+1]={candidate_id='cand_'..c.id,
      action_type='resource_transfer',label='按实际缺口拨付国库可用粮',
      params={world_event_module='national_food',case_id=c.id,choice_id='relief'}} end
  end end
  return list
end
function M.act(w,request,actor,cand,emit)
  actor=type(actor)=='table' and actor.id or actor
  if type(cand)~='table' or type(cand.params)~='table' then return deny('invalid_candidate') end
  local p=cand.params
  for k in pairs(p) do if k~='world_event_module' and k~='case_id' and k~='choice_id' then return deny('invalid_candidate') end end
  if p.world_event_module~='national_food' or p.choice_id~='relief' or type(p.case_id)~='string'
    or cand.candidate_id~='cand_'..p.case_id or cand.action_type~='resource_transfer' then return deny('invalid_candidate') end
  return decide(w,actor,{type='national_event_decision',case_id=p.case_id,choice_id=p.choice_id,request_id=request},emit,false)
end
function M.view(w,viewer)
  local s=w.national_food; if not s then return {} end
  return {enabled=s.enabled,history=copy(s.history),candidates=M.candidates(w,viewer,{})}
end
local function crisis(w,s,emit)
  local f='national_food_crisis'; if not enabled(s,f) then return end
  if s.crisis_tick and w.tick~=s.crisis_tick+1 then
    s.streak={}; for _,c in pairs(s.cases) do if c.family==f then c.recovery=0 end end
  end
  s.crisis_tick=w.tick
  local data,pop=sample(w); local rs,weighted={},0
  for _,id in ipairs(regions) do
    local d=data[id]
    s.streak[id]=d and d.ratio>=0.25 and (s.streak[id] or 0)+1 or 0
    if s.streak[id]>=3 then rs[#rs+1]=id; weighted=weighted+d.population*d.ratio end
  end
  local active=s.active and s.cases[s.active]
  if active and active.status=='OPEN' then
    local recovered=true
    for _,id in ipairs(active.regions) do
      local d=data[id]; if not d or d.need<=0 or d.gap>0 or d.stock<d.need*2 then recovered=false end
    end
    active.recovery=recovered and active.recovery+1 or 0
    if active.recovery>=3 then
      active.status='RECOVERED'; s.cooldown[f]=s.clock+30
      post(w,active,'recovered','全国粮食保供危机解除：连续三日实际无口粮缺口且可用库存达到两日需求；恢复常态监测。',
        {realized=true,recovery_days=3,minimum_reserve_days=2},emit)
    elseif not active.decided and s.clock>=(active.decision_after or math.huge) then
      decide(w,'ministry_finance',{type='national_event_decision',case_id=active.id,
        choice_id='relief',request_id='evt:national_food:relief:'..active.id},emit,true)
    end
  elseif #rs>=2 and pop>0 and weighted/pop>=0.20 and s.clock>=(s.cooldown[f] or 0) then
    local c=newcase(w,f,rs); s.active=c.id
    c.decision_after=s.clock+param(w,'leader_wait_days')
    post(w,c,'opened','全国粮食保供危机：至少两个大区连续三日实际口粮不足，人口加权短缺达到全国两成。领导可选择多日应急赈济或暂缓；自主等候期后财政部才依法尝试；缺少授权或可用国库粮则待议，赈济效果尚未实现。',
      {realized=true,consecutive_days=3,population=pop,unmet_population_equivalent=weighted,
        weighted_shortage=weighted/pop,leader_wait_days=param(w,'leader_wait_days'),
        decision_after_clock=c.decision_after,relief_target_days=param(w,'relief_days'),choices={'relief','defer'}},emit)
  end
end
-- Positive news is retrospective: an autumn voucher alone is never national.
function M.harvest_evidence(w)
  local s=w.national_food
  if not s then return end
  local h=S.harvest(w)
  if not h or h.outcome~='bumper' or h.drought or h.heavy_flood or w.tick<h.day or w.tick>h.day+param(w,'harvest_window_days') then return end
  local fac=w.facilities.fac_agri_farm
  if not fac then return end
  local production=require('world.occurrences').harvest_production(w,fac,h.day)
  local request='evt:occurrences:harvest:'..h.year..':'..fac.id
  local voucher,bonus,voucher_index
  for index,e in ipairs(w.ledger.entries) do
    if e==w.ledger.by_request_id[request] and e.request_id==request and e.tick==h.day and e.status=='COMMITTED'
      and e.actor==fac.owner_id and e.type=='produce_invest' and e.source and e.source.kind=='event' and e.source.id==request
      and (e.conditions or {}).crop_year==h.year and e.conditions.facility_id==fac.id then
      for _,mb in ipairs(e.mints_burns or {}) do
        if mb.account=='ministry_agriculture' and mb.resource=='survival_goods' and mb.reason=='occurrences_bumper_crop' and mb.delta>0 then voucher=e; bonus=mb.delta; voucher_index=index end
      end
    end
  end
  if not voucher or bonus>math.floor(production*0.15*100+0.5)/100 then return end
  local gains,ids,days,seen_receipts={},{},{},{}
  for index,e in ipairs(w.ledger.entries) do
    if index>voucher_index and e.tick>h.day and e.tick<=w.tick and e.status=='COMMITTED' and not seen_receipts[e.id] then
      seen_receipts[e.id]=true
      for _,tr in ipairs(e.transfers or {}) do
        if tr.resource=='survival_goods' and tr.amount>0 then
          -- Agricultural households buying local grain do not cross a regional border.
          for _,rid in ipairs({'industrial','admin_commercial'}) do
            if tr.from=='ministry_agriculture' and tr.to==homes[rid] then
              gains[rid]=(gains[rid] or 0)+tr.amount; ids[e.id]=true
              days[e.tick]=(days[e.tick] or 0)+tr.amount
            elseif tr.to=='ministry_agriculture' and tr.from==homes[rid] then
              gains[rid]=(gains[rid] or 0)-tr.amount; ids[e.id]=true
              days[e.tick]=(days[e.tick] or 0)-tr.amount
            end
          end
        end
      end
    end
  end
  local rs,total,pop={},0,0
  for _,rid in ipairs(regions) do
    pop=pop+w.regions[rid].population
    if (gains[rid] or 0)>0 then rs[#rs+1]=rid; total=total+gains[rid] end
  end
  local daily=pop*0.003
  local threshold=daily*param(w,'harvest_national_days')
  local qualified,total_net={},0
  for _,rid in ipairs(regions) do
    total_net=total_net+(gains[rid] or 0)
    if (gains[rid] or 0)>=math.max(threshold,total)*param(w,'harvest_region_share') then qualified[#qualified+1]=rid end
  end
  local delivery_days={}
  for tick,n in pairs(days) do
    if n>=daily*param(w,'harvest_daily_days') then delivery_days[#delivery_days+1]=tick end
  end
  table.sort(delivery_days)
  if daily<=0 or bonus+1e-7<daily*param(w,'harvest_bonus_days') or #qualified<2 or total_net<threshold or #delivery_days<param(w,'harvest_delivery_days') then return end
  local receipts={}; for id in pairs(ids) do receipts[#receipts+1]=id end; table.sort(receipts)
  return {realized=true,harvest_bonus=bonus,harvest_fact_only=true,
      harvest_ration_days=bonus/daily,required_harvest_bonus=daily*param(w,'harvest_bonus_days'),
      production_total=production,production_window_days=60,
      unit='survival_goods游戏单位',origin_region='agricultural',regional_net_deliveries=gains,delivery_ledger_ids=receipts,
      delivery_days=delivery_days,delivery_day_count=#delivery_days,region_count=#rs,
      substantial_regions=qualified,total_net_delivered=total_net,national_daily_need=daily,
      national_ration_days=total_net/daily,required_total=threshold,
      harvest_ledger_id=voucher.id}
end
local function harvest(w,s,emit)
  local f='national_harvest'; if not enabled(s,f) then return end
  local h=S.harvest(w); if not h then return end
  local key=tostring(h.year)
  if s.seen['harvest:'..key] or s.clock<(s.cooldown[f] or 0) then return end
  local v=M.harvest_evidence(w); if not v then return end
  local c=newcase(w,f,{'industrial','admin_commercial'}); c.status='SETTLED'; c.cause=h.cause_event_id
  post(w,c,'settled',string.format('全国秋粮丰收及跨区供应：真实额外增收%.2f游戏单位，折合全国%.2f天基础口粮；秋收后工业区净交付%.2f、行政商业区净交付%.2f，合计%.2f，折合全国%.2f天，覆盖%d个实质交付日。增收与供给为两项独立事实；交易供给并非全部源自额外增收，已交付不等于仍在库。',
      v.harvest_bonus,v.harvest_ration_days,v.regional_net_deliveries.industrial,v.regional_net_deliveries.admin_commercial,
      v.total_net_delivered,v.national_ration_days,v.delivery_day_count),v,emit,v.harvest_ledger_id)
  s.seen['harvest:'..key]=true; s.cooldown[f]=s.clock+90
end
local function weather(w,s,emit)
  local present={}
  for _,e in ipairs(w.seasons and w.seasons.effects or {}) do
    local f=e.family=='summer_flood' and 'basin_flood' or e.family=='cold_wave' and 'national_cold_wave'
    local key=e.cause and e.cause.id
    if f and key and enabled(s,f) and w.tick>e.start and w.tick<=e.finish then
      present[key]=true
      if not s.weather[key] and not s.seen[key] and s.clock>=(s.cooldown[f] or 0) then
        local rs,evidence={},{}
        for _,fid in ipairs(w.facility_order) do
          local fac=w.facilities[fid]; local rid=fac.region_id
          local hit=f=='national_cold_wave' or rid=='agricultural' or rid=='admin_commercial'
          local entry=w.ledger.by_request_id['production_'..fid..w.tick]
          local factor=S.factor(w,fid)
          if hit and entry and entry.status=='COMMITTED' and factor<=0.85 then
            rs[#rs+1]=rid; evidence[rid]={realized_output=w.regions[rid] and (entry.resource_delta[fac.owner_id] or {})[fac.output_resource],
              applied_output_factor=factor,demand_factor=S.demand(w,rid),production_ledger_id=entry.id}
          end
        end
        local unique,seen={},{}; for _,rid in ipairs(rs) do if not seen[rid] then seen[rid]=true; unique[#unique+1]=rid end end
        if #unique>=2 and (f~='national_cold_wave' or #unique==3) then
          local c=newcase(w,f,unique); c.cause=key; s.weather[key]=c.id; s.seen[key]=true
          post(w,c,'opened',f=='basin_flood' and '严重流域洪灾已影响农业与行政商业大区，当日生产已按受灾系数结算。后续损失属预期；可沿现有季节排涝候选处置，国家层不重复减产。'
            or '全国寒潮已覆盖三区，当日生产已按寒潮系数结算，生活需求提高；持续影响属预期，可监测粮食保供，无新增扣账决策。',
            {realized=true,regions=evidence},emit)
        end
      end
    end
  end
  for key,id in pairs(s.weather) do
    local c=s.cases[id]
    if enabled(s,c.family) and not present[key] then
      c.status='RECOVERED'; s.cooldown[c.family]=s.clock+30; s.weather[key]=nil
      post(w,c,'recovered','本轮全国灾害的季节性临时影响已结束，恢复常态监测；不代表此前经济损失已补回，无追加结算。',
        {realized=true,temporary_effect_ended=true},emit)
    end
  end
end
function M.step(w,emit)
  local s=assert(w.national_food,'national_food.init required')
  if w.paused or not s.enabled or w.tick<=s.last_tick then return end
  assert(type(emit)=='function','public emitter required')
  if s.last_tick>=0 and w.tick~=s.last_tick+1 then s.streak={}; for _,c in pairs(s.cases) do c.recovery=0 end end
  s.last_tick=w.tick; s.clock=s.clock+1
  crisis(w,s,emit); harvest(w,s,emit); weather(w,s,emit)
end
return M
