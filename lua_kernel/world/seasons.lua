-- Seasonal observations and temporary economics; no resource issuance here.
local M = {}
local Ledger = require('ledger.ledger')
local Authority = require('governance.authority')
local OWNER, REGION, GOODS, COST = 'ministry_agriculture', 'agricultural', 'production_goods', 2
local function copy(x)
  if type(x) ~= 'table' then return x end
  local t = {}; for k,v in pairs(x) do t[k] = copy(v) end; return t
end
local function calendar(t)
  return 2026 + math.floor(t/360), math.floor(t/30)%12+1
end
local function season(t)
  local _,m = calendar(t)
  return m>=3 and m<=5 and 'spring' or m>=6 and m<=8 and 'summer'
    or m>=9 and m<=11 and 'autumn' or 'winter'
end
-- Separate streams by climate year and season. Products stay exact in doubles.
local function random(seed, year, salt)
  if type(seed)~='number' or seed~=seed or math.abs(seed)==math.huge then seed=20261205 end
  local n=(math.floor(seed)%2147483646 + year*104729 + salt*13007)%2147483646+1
  for _=1,3 do n=n*48271%2147483647 end
  return function(size) n=n*48271%2147483647; return n%size end
end
local descriptions = {
  spring_rain='春雨润田，土壤墒情改善，农业有效作业量暂时提高。',
  late_frost='晚霜损伤幼苗，农业有效作业量暂时下降。',
  summer_drought='夏季持续少雨，农田受旱；本区本年不具备丰收资格。',
  summer_flood='夏季强降雨造成严重积涝，农田与商业流通暂时受阻；本年不具备丰收资格。',
  fair_summer='夏季雨热适宜，作物长势良好，农业有效作业量提高。',
  cold_wave='寒潮来临，居民生活物资需求暂时增加，设施作业量下降。',
  mild_winter='冬日温和，居民生活物资需求暂时减少，设施作业条件改善。',
}
local function add(s,day,kind,year,duration)
  s.pending[#s.pending+1]={day=day,family=kind,year=year,duration=duration}
end
local function winter(w,s,year,partial)
  local r=random(w.seed,year,4)
  local day=(year-2026)*360+330+r(46)
  local kind=r(2)==0 and 'cold_wave' or 'mild_winter'
  -- January reset observes the remaining winter, without invented prior rows.
  add(s,partial and math.max(0,day) or day,kind,year,24+r(12))
end
local function plan(w,s,year)
  local base=(year-2026)*360
  local r=random(w.seed,year,1)
  add(s,base+60+r(46),r(4)==0 and 'late_frost' or 'spring_rain',year,20+r(16))
  r=random(w.seed,year,2)
  local kind=({'summer_drought','summer_flood','fair_summer','fair_summer'})[r(4)+1]
  add(s,base+150+r(46),kind,year,25+r(16))
  r=random(w.seed,year,3)
  s.crop={year=year,day=base+240+r(90),region='agricultural',observations={}}
  add(s,base+240,'crop_outlook',year)
  winter(w,s,year,false)
  s.year=year
end
function M.init(w)
  local year=calendar(w.tick)
  local s={pending={},effects={},history={},last_tick=-1}
  w.seasons=s
  winter(w,s,year-1,true)
  plan(w,s,year)
end
local function reference(row)
  return {id=row.id,tick=row.tick,date=row.date,family=row.family}
end
local function post(w,s,emit,family,year,region,summary,causes,extra)
  local row={kind='seasonal_weather',family=family,year=year,region=region,
    summary=summary,incident_id='evt:seasons:'..year..':'..family,
    causes=copy(causes or {})}
  if #row.causes>0 then row.cause_event_id=row.causes[#row.causes].id end
  for k,v in pairs(extra or {}) do row[k]=v end
  local wakes={}
  local recipients={'ministry_agriculture','class_farmers'}
  -- The commercial pool is an account, not an agent. Its regional governor
  -- handles disrupted circulation and restoration; crop-only news does not.
  if family=='summer_flood' or family=='summer_flood_recovery' or family=='summer_drainage' then
    recipients[#recipients+1]='local_commercial'
  end
  for _,id in ipairs(recipients) do
    if w.agents[id] then wakes[#wakes+1]=id end
  end
  row.wake_ids=copy(wakes)
  local inserted=assert(emit(row,wakes),'seasons requires emit to return public row')
  assert(inserted.id,'seasons requires public event id')
  local ref=reference(inserted)
  -- Host owns the full public log; this module keeps a small detached window.
  s.history[#s.history+1]=copy(inserted)
  if #s.history>32 then table.remove(s.history,1) end
  return ref
end
local function observe(w,s,e,emit)
  local f=e.family
  if f=='crop_outlook' then
    local c=s.crop; local a,b=c.observations.spring,c.observations.summer
    local outcome='ordinary'
    if b and (b.family=='summer_drought' or b.family=='summer_flood') then outcome='poor'
    elseif a and b and a.family=='spring_rain' and b.family=='fair_summer' then outcome='bumper'
    elseif a and a.family=='late_frost' and not b then outcome='poor' end
    local causes={}; if a then causes[#causes+1]=a end; if b then causes[#causes+1]=b end
    local labels={poor='春夏观测显示收成偏差。',ordinary='春夏观测显示收成普通。',
      bumper='春夏条件有利，具备候选丰收资格；实际增收须待收获日核验入账。'}
    local ref=post(w,s,emit,f,e.year,'agricultural',labels[outcome],causes,
      {outcome=outcome,harvest_day=c.day})
    c.harvest={year=e.year,region='agricultural',day=c.day,outcome=outcome,
      cause_event_id=ref.id,causes=copy(causes),determined_tick=w.tick,
      drought=b and b.family=='summer_drought' or false,
      heavy_flood=b and b.family=='summer_flood' or false}
    if outcome~='bumper' then add(s,c.day,outcome..'_harvest',e.year) end
  elseif f=='poor_harvest' or f=='ordinary_harvest' then
    local h=s.crop.harvest
    local outlook=s.crop.outlook
    local causes={outlook}
    local extra={harvest_day=h.day,outcome=h.outcome}
    local msg='本年秋收平常，沿用每日生产结算。'
    if f=='poor_harvest' then
      local aid=s.crop.relief
      if aid then causes[#causes+1]=aid end
      local factor=aid and 0.90 or 0.80
      s.crop.harvest_loss={first=w.tick+1,last=w.tick+10,factor=factor}
      extra.effective_from=w.tick+1;extra.effective_through=w.tick+10;extra.output_factor=factor
      msg=aid and '夏季救灾保住部分作物。秋收仍歉，接下来十日农业产能为平常的九成。'
        or '秋收歉收，接下来十日农业产能为平常的八成，库中已收的粮食不再扣减。'
    end
    post(w,s,emit,f,e.year,'agricultural',msg,causes,extra)
  elseif e.recovery then
    post(w,s,emit,f,e.year,e.region,'本轮天气影响结束，临时作业与需求系数恢复。', {e.cause})
  else
    local iswinter=f=='cold_wave' or f=='mild_winter'
    local region=iswinter and 'all' or 'agricultural'
    local ref=post(w,s,emit,f,e.year,region,descriptions[f],nil,
      {effective_from=w.tick+1,effective_through=w.tick+e.duration})
    s.last_weather=copy(s.history[#s.history])
    local eff={family=f,start=w.tick,finish=w.tick+e.duration,cause=ref,region=region}
    s.effects[#s.effects+1]=eff
    s.pending[#s.pending+1]={day=eff.finish,family=f..'_recovery',year=e.year,
      recovery=true,cause=ref,region=region}
    if e.year==s.crop.year then
      if f=='spring_rain' or f=='late_frost' then s.crop.observations.spring=ref
      elseif not iswinter then s.crop.observations.summer=ref end
    end
  end
  if f=='crop_outlook' then s.crop.outlook=reference(s.history[#s.history]) end
end
function M.step(w,emit)
  if w.paused then return end
  local s=assert(w.seasons,'seasons.init required')
  if w.tick<=s.last_tick then return end
  local year=calendar(w.tick)
  if year~=s.year then plan(w,s,year) end
  -- Sort each removal: autumn day 1 may enqueue a same-day classification.
  while true do
    table.sort(s.pending,function(a,b)
      if a.day==b.day then return a.family<b.family end
      return a.day<b.day
    end)
    if not s.pending[1] or s.pending[1].day>w.tick then break end
    observe(w,s,table.remove(s.pending,1),emit)
  end
  for i=#s.effects,1,-1 do
    if s.effects[i].finish<=w.tick then table.remove(s.effects,i) end
  end
  s.last_tick=w.tick
end
local function affected(e,region)
  return e.region=='all' or e.region==region or
    (e.family=='summer_flood' and region=='admin_commercial')
end
function M.factor(w,facility_id)
  local fac=(w.facilities or {})[facility_id]
  if not fac or not w.seasons then return 1 end
  local value=1
  local factors={spring_rain=1.16,late_frost=0.72,summer_drought=0.60,
    summer_flood=0.65,fair_summer=1.12,cold_wave=0.85,mild_winter=1.06}
  for _,e in ipairs(w.seasons.effects) do
    if w.tick>e.start and w.tick<=e.finish and affected(e,fac.region_id) then
      local factor=factors[e.family]
      if e.response and w.tick>e.response.tick then
        factor=e.family=='summer_drought' and 0.85 or (fac.region_id==REGION and 0.90 or 1)
      end
      value=value*factor
    end
  end
  local h=w.seasons.crop.harvest_loss
  if h and fac.region_id==REGION and w.tick>=h.first and w.tick<=h.last then value=value*h.factor end
  return math.max(0.4,math.min(1.3,value))
end
function M.demand(w,region_id)
  if not (w.regions or {})[region_id] or not w.seasons then return 1 end
  local value=1
  for _,e in ipairs(w.seasons.effects) do
    if w.tick>e.start and w.tick<=e.finish and affected(e,region_id) then
      if e.family=='cold_wave' then value=value*1.22
      elseif e.family=='mild_winter' then value=value*0.92 end
    end
  end
  return math.max(0.8,math.min(1.3,value))
end
function M.health_weather(w,region)
  local out={cold=false,flood=false}
  if not w.seasons or not (w.regions or {})[region] then return out end
  for _,e in ipairs(w.seasons.effects) do
    if w.tick>=e.start and w.tick<e.finish and affected(e,region) then
      if e.family=='cold_wave' then out.cold=true; out.cause_event_id=e.cause.id
      elseif e.family=='summer_flood' then out.flood=true; out.cause_event_id=e.cause.id end
    end
  end
  return out
end
function M.harvest(w)
  local s=w.seasons
  if s and s.crop.year==calendar(w.tick) then return copy(s.crop.harvest) end
end
function M.view(w,viewer)
  local s=w.seasons
  local result={year=calendar(w.tick),season=season(w.tick),
    last_weather=s and copy(s.last_weather),chronology=s and copy(s.history) or {},
    crop_outlook=M.harvest(w)}
  if viewer=='player_leader' or viewer==OWNER or viewer=='class_farmers'
    or viewer=='local_agricultural' or viewer=='admin_commercial_pool' then
    result.responses={}
    for _,e in ipairs(s and s.effects or {}) do
      if e.response then result.responses[#result.responses+1]=copy(e.response) end
    end
  end
  return result
end
local function eligible(w,e)
  return (e.family=='summer_drought' or e.family=='summer_flood')
    and e.region==REGION and e.cause and e.cause.id
    and w.tick>=e.start and w.tick<e.finish and season(w.tick)=='summer'
end
local function candidate(e)
  local drought=e.family=='summer_drought'
  return {candidate_id='cand_seasons_'..e.cause.id,action_type='produce_invest',
    label=drought and '灌溉：消耗农业部2份生产资料，次日起本轮农业天气系数由0.60升至0.85；秋收仍偏差'
      or '排涝：消耗农业部2份生产资料，次日起本轮农业天气系数由0.65升至0.90、商业恢复；秋收仍偏差',
    params={world_event_module='seasons',effect_id=e.cause.id,weather_event_id=e.cause.id,
      receiver=REGION,region_id=REGION,resource=GOODS,amount=COST}}
end
local function permitted(w)
  local ok,ref=Authority.check_permission(w,OWNER,'produce_invest',REGION)
  if not ok then return false,ref end
  local allowed,why=Authority.check_hard_constraints(w,{actor_id=OWNER,target_id=REGION,
    action_type='produce_invest',receiver=REGION,region_id=REGION,resource=GOODS,amount=COST})
  return allowed,allowed and ref or why
end
function M.candidates(w,actor,list)
  actor=type(actor)=='table' and actor.id or actor
  if w.paused or actor~=OWNER or not w.seasons or not permitted(w)
    or Ledger.get_available_balance(w,OWNER,GOODS)<COST then return list end
  for _,e in ipairs(w.seasons.effects) do
    if eligible(w,e) and not e.response then list[#list+1]=candidate(e) end
  end
  return list
end
function M.act(w,request,actor,candidate,emit)
  local function deny(reason) return {ok=false,reason=reason} end
  if w.paused then return deny('world_paused') end
  actor=type(actor)=='table' and actor.id or actor
  if actor~=OWNER or not w.agents[actor] then return deny('wrong_actor') end
  if type(request)~='string' or #request==0 or #request>128 or request:find('%c')
    or request:sub(1,4)=='evt:' then return deny('invalid_request_id') end
  local p=type(candidate)=='table' and candidate.params
  if type(p)~='table' or p.world_event_module~='seasons' or candidate.action_type~='produce_invest'
    or p.receiver~=REGION or p.region_id~=REGION or p.resource~=GOODS or p.amount~=COST
    or type(p.effect_id)~='string' or p.weather_event_id~=p.effect_id
    or candidate.candidate_id~='cand_seasons_'..p.effect_id then return deny('invalid_candidate') end
  local e
  for _,item in ipairs(w.seasons and w.seasons.effects or {}) do
    if item.cause.id==p.effect_id and eligible(w,item) then e=item; break end
  end
  if not e then return deny('weather_episode_closed') end
  local ok,ref=permitted(w); if not ok then return deny(ref) end
  local old=w.ledger.by_request_id[request]
  if old then
    if not e.response or e.response.ledger_id~=old.id or old.actor~=actor
      or old.effect_id~=e.cause.id or not old.source or old.source.kind~='decision'
      or old.source.id~=request then return deny('request_id_conflict') end
    return {ok=true,idempotent_hit=true,ledger_entry=copy(old)}
  end
  if e.response then return deny('weather_already_relieved') end
  if Ledger.get_available_balance(w,OWNER,GOODS)<COST then return deny('insufficient_available_stock') end
  if type(emit)~='function' then return deny('missing_public_emitter') end
  local drought=e.family=='summer_drought'
  local summary=drought and '灌溉已核销2份生产资料，次日起剩余旱期农业天气系数升至0.85；本年秋收仍偏差。'
    or '排涝已核销2份生产资料，次日起剩余涝期农业天气系数升至0.90、商业天气系数恢复；本年秋收仍偏差。'
  local result=Ledger.commit_atomic(w,{request_id=request,actor=OWNER,target=REGION,
    type='produce_invest',source={kind='decision',id=request},authority_ref=ref,
    cause_event_id=e.cause.id,parent_event_id=e.cause.id,effect_id=e.cause.id,
    mints_burns={{account=OWNER,resource=GOODS,delta=-COST,
      reason=drought and 'irrigation_materials' or 'drainage_materials'}},
    conditions={world_event_module='seasons',effective_from=w.tick+1,effective_through=e.finish},summary=summary})
  if not result.ok then return result end
  e.response={tick=w.tick,ledger_id=result.ledger_entry.id,cause_event_id=e.cause.id,
    effect_id=e.cause.id,amount=COST,resource=GOODS,effective_from=w.tick+1,effective_through=e.finish}
  w.seasons.crop.relief=post(w,w.seasons,emit,drought and 'summer_irrigation' or 'summer_drainage',calendar(w.tick),
    REGION,summary,{e.cause},e.response)
  return result
end
return M
