-- Source-specific validation and public evidence allowlists. Tokens never live
-- in world state or event rows, and cannot be replayed through events.emit.
local M={}
local copy=require('governance.validation').copy
local tokens=setmetatable({},{__mode='k'})
local families={national_rail={national_railway=true},national_strike={general_strike=true},
  national_fiscal={national_fiscal_crisis=true,national_market_expansion=true},
  national_food={national_food_crisis=true,national_harvest=true,national_cold_wave=true,basin_flood=true}}
local function receipt(w,id)
  for _,r in ipairs(w.ledger.entries) do if r.id==id and r.status=='COMMITTED' then return r end end
end
local function pick(t,keys)
  local out={}; for _,k in ipairs(keys) do out[k]=copy(t[k]) end; return out
end
function M.verify(w,source,e)
  if not (families[source] or {})[e.family] or e.audience~='national' or type(e.summary)~='string' or e.summary=='' then return end
  local s=w[source]; local c=s and (s.case or (s.cases or {})[e.incident_id])
  if source=='national_fiscal' and s then
    for _,x in ipairs(s.cases) do if x.case_id==e.incident_id then c=x; break end end
  end
  if not c or (c.id or c.case_id)~=e.incident_id or (c.family and c.family~=e.family) then return end
  local regions={}; local n=0
  for _,rid in ipairs(e.affected_regions or {}) do
    if not w.regions[rid] then return end
    if not regions[rid] then regions[rid]=true; n=n+1 end
  end
  if n<2 or type(e.evidence)~='table' then return end
  local v=e.evidence; local out={}; local assessment='observed'
  if source=='national_rail' then
    if n~=3 or not regions.industrial or not regions.agricultural or not regions.admin_commercial then return end
    if not c.study or c.study.observed_tick>w.tick or #c.segments~=2 then return end
    for rid in pairs(regions) do if not c.study.population[rid] or c.study.population[rid]<=0 then return end end
    for _,seg in ipairs(c.segments) do
      if not regions[seg.from] or not regions[seg.to] then return end
      if seg.status=='COMPLETED' then
        local r=receipt(w,seg.ledger_id)
        if not r or (r.conditions or {}).family~='national_railway' or r.source.id~=c.id then return end
      end
    end
    if c.status=='OPEN' and (c.stage~=2 or c.days~=36) then return end
    out=pick(v,{'completed_days','budget_total','materials_total','paid','materials_consumed','blocked_days','last_blocked_tick','capacity_realized','expected_raw_limit','expected_food_limit','statement'})
    out.study=pick(c.study,{'observed_tick','population','existing_transport_capacity','facility_output_base','downstream_raw_recipe','cross_region_food_daily','basis'})
    out.segments={}
    for _,seg in ipairs(c.segments) do out.segments[#out.segments+1]=pick(seg,{'from','to','days','status'}) end
    assessment=c.status=='OPEN' and 'observed' or 'expected'
  elseif source=='national_strike' then
    if n~=2 or not regions.industrial or not regions.agricultural or #c.debts~=2 then return end
    for _,d in ipairs(c.debts) do
      local r=receipt(w,d.payroll_ledger_id)
      if not regions[d.region] then return end
      if not r then
        if not d.payroll_report_id or require('world.national_strike').zero_payroll_report(w,d.payroll_tick)~=d.payroll_report_id then return end
      elseif r.authority_ref~='monthly_payroll' or r.tick~=d.payroll_tick then return end
    end
    out=pick(v,{'outstanding_total','scheduled_monthly_total','affected_sector_count','covered_region_population','population_label','realized_outputs','next_shift_factor','forecast_label','remaining_shifts','arrears_automatically_cleared'})
    out.next_shift_assessment='expected'; out.realized_outputs_assessment='observed'
    assessment=c.status=='RECOVERED' and 'observed' or 'expected'
  elseif source=='national_fiscal' then
    if #c.affected_regions~=n or #c.evidence.months~=5 then return end
    for _,rid in ipairs(c.affected_regions) do if not regions[rid] then return end end
    out={baseline_months=2,change_months=3,monthly_national_tax={},regional_changes={},units='货币'}
    for i,b in ipairs(c.evidence.months) do
      local sum=0
      for _,rid in ipairs(w.region_order) do sum=sum+(b.regions[rid].tax or 0) end
      out.monthly_national_tax[i]=sum
    end
    for _,rid in ipairs(c.affected_regions) do
      local h=c.evidence.months;local base=(h[1].regions[rid].revenue+h[2].regions[rid].revenue)/2
      local tax=(h[1].regions[rid].tax+h[2].regions[rid].tax)/2
      if base<50 or tax<5 then return end
      for i=3,5 do local x=h[i].regions[rid]
        if e.family=='national_fiscal_crisis' then
          if x.revenue>base*0.7 or base-x.revenue<20 or x.tax>tax*0.7 or tax-x.tax<3 then return end
        elseif x.revenue<base*1.3 or x.revenue-base<20 or x.tax<tax*1.3 or x.tax-tax<3 then return end
      end
      local last=h[5].regions[rid]
      out.regional_changes[rid]={base_revenue=base,last_revenue=last.revenue,base_tax=tax,last_tax=last.tax}
    end
    if e.ledger_id then local r=receipt(w,e.ledger_id);if not r or not (r.conditions or {}).non_operating then return end end
  else
    local count=0; for _,rid in ipairs(c.regions) do if not regions[rid] then return end; count=count+1 end
    if count~=n then return end
    if e.kind=='relief_settled' then
      local r=receipt(w,e.ledger_id); if not r or r.effect_id~=c.id then return end
      local gains={}; for _,t in ipairs(r.transfers or {}) do
        local rid=({class_workers='industrial',class_farmers='agricultural',admin_commercial_pool='admin_commercial'})[t.to]
        if rid and regions[rid] and t.from=='national_treasury' and t.resource=='survival_goods' then gains[rid]=(gains[rid] or 0)+t.amount end
      end
      out={regional_food_increase=gains,realized=true}
    elseif e.family=='national_food_crisis' then
      out=pick(v,{'realized','consecutive_days','population','unmet_population_equivalent','weighted_shortage','recovery_days','minimum_reserve_days'})
      out.regions={}
      for rid in pairs(regions) do local r=w.regions[rid]
        if e.kind=='opened' and ((s.streak[rid] or 0)<3 or (r.food_shortage or 0)<(r.daily_food_requirement or 0)*0.25) then return end
        out.regions[rid]={food_shortage=r.food_shortage,daily_food_requirement=r.daily_food_requirement}
      end
    elseif e.family=='national_harvest' then
      if not receipt(w,v.harvest_ledger_id) then return end
      for _,id in ipairs(v.delivery_ledger_ids or {}) do if not receipt(w,id) then return end end
      if not v.national_daily_need or (v.total_net_delivered or 0)+1e-7<7*v.national_daily_need
        or #(v.delivery_days or {})<5 then return end
      out=pick(v,{'realized','harvest_bonus','regional_net_deliveries','origin_region','total_net_delivered','national_daily_need','national_ration_days','delivery_day_count','delivery_days','substantial_delivery_days','substantial_regions'})
    else
      if e.kind=='opened' then
        for rid in pairs(regions) do
          local found=false
          for _,fid in ipairs(w.facility_order) do
            local r=w.ledger.by_request_id['production_'..fid..w.tick]
            if w.facilities[fid].region_id==rid and r and r.status=='COMMITTED' and require('world.seasons').factor(w,fid)<=0.85 then found=true end
          end
          if not found then return end
        end
      end
      out=pick(v,{'realized','regions','temporary_effect_ended'})
    end
  end
  local status=c.status
  local stage=status..':'..(c.decided or '')
  if e.kind=='relief_settled' then stage=status..':relief' end
  if source=='national_strike' then stage=status..':'..(c.coordinated and 'coordinated' or c.observed and 'observed' or '') end
  local p={status=status,stage=stage,evidence=out,assessment=assessment,
    severity=(source=='national_rail' or e.family=='national_harvest' or e.family=='national_market_expansion') and 'development' or 'major'}
  tokens[p]={world=w,row=copy(e)}; return p
end
function M.consume(p,w,e)
  local t=tokens[p]; tokens[p]=nil
  if not t or t.world~=w then return false end
  for _,k in ipairs({'family','incident_id','kind','summary'}) do if t.row[k]~=e[k] then return false end end
  return true
end
return M
