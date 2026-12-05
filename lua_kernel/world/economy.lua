-- world/economy.lua
-- 即时固定时间步推演 step_tick()（1 Tick = 1 游戏日）+ 月报/年度预算日历事件
-- 每日：跨天预留分期核销推进项目进度、商业/农业原料市场采购、设施按日生产、人口按日消费
-- 每 30 天：monthly_report 日历事件（发月工资、征月税回流国库、月度统计报告）
-- 每 360 天：annual_budget 日历事件

local World = require("world.world")
local Decree = require("governance.decree")
local Ledger = require("ledger.ledger")
local Contracts = require("ledger.contracts")

local M = {}

local function round2(x)
  return math.floor(x * 100 + 0.5) / 100
end

-- 1. 推进已获批多日专项计划：从国库 LOCKED 预留单分期核销划款，按日推进建设进度
local function advance_active_plans(world, tick_events)
  for _, aid in ipairs(world.agent_order) do
    local ag = world.agents[aid]
    for _, plan in ipairs(ag.active_plans or {}) do
      if plan.status == "ACTIVE" and plan.remaining_ticks > 0 then
        local tranche = round2(plan.budget_remaining / plan.remaining_ticks)
        if plan.remaining_ticks == 1 then
          tranche = round2(plan.budget_remaining)
        elseif tranche <= 0 and plan.budget_remaining > 0 then
          tranche = round2(math.min(plan.budget_remaining, 0.01))
        end
        local fac = world.facilities[plan.target_facility]
        if fac and tranche > 0 then
          local target_acc = fac.owner_id
          local transfers = {}
          if plan.reservation_id then
            -- 跨时间步分期核销国库 LOCKED 预留单 -> 直接划拨给执行主体
            transfers[#transfers + 1] = {
              from = "national_treasury",
              to = target_acc,
              resource = "money",
              amount = tranche,
              partial_reservation_id = plan.reservation_id
            }
          elseif target_acc ~= aid then
            transfers[#transfers + 1] = {
              from = aid,
              to = target_acc,
              resource = "money",
              amount = tranche
            }
          end

          local prod_boost = round2(tranche * 0.45)
          local res = Ledger.commit_atomic(world, {
            request_id = string.format("plan_%s_t%d", plan.plan_id, world.tick),
            parent_event_id = plan.parent_event_id,
            actor = aid,
            target = target_acc,
            type = "produce_invest",
            plan_id = plan.plan_id,
            proposal_id = plan.proposal_id,
            reservation_id = plan.reservation_id,
            approval_ledger_id = plan.approval_ledger_id,
            decree_id = plan.decree_id,
            decree_version = plan.decree_version,
            time_cost = 1,
            transfers = transfers,
            mints_burns = {
              { account = target_acc, resource = "money", delta = -tranche, reason = "project_expenditure" },
              { account = target_acc, resource = "production_goods", delta = prod_boost, reason = "project_procurement" }
            },
            method = "authorized_admin",
            visibility = "ministry",
            scope = { aid, target_acc, "ministry_finance" },
            authority_ref = "approved_plan:" .. plan.plan_id,
            summary = string.format("%s 推进项目进度（当日核销预留 %.2f，补充生产物资 %.2f）", ag.name, tranche, prod_boost)
          })

          if res.ok and not res.idempotent_hit then
            fac.capacity = round2(fac.capacity + tranche * 0.15)
            plan.budget_remaining = round2(math.max(0, plan.budget_remaining - tranche))
            plan.remaining_ticks = plan.remaining_ticks - 1
            local done_days = (plan.total_ticks or 30) - plan.remaining_ticks
            plan.progress_pct = round2(done_days / (plan.total_ticks or 30) * 100)
            if plan.remaining_ticks <= 0 or plan.budget_remaining <= 1e-6 then
              plan.remaining_ticks = 0
              plan.status = "COMPLETED"
              plan.progress_pct = 100
              tick_events[#tick_events + 1] = {
                tick = world.tick,
                date = world.date,
                plan_id = plan.plan_id,
                parent_event_id = plan.parent_event_id,
                proposal_id = plan.proposal_id,
                reservation_id = plan.reservation_id,
                approval_ledger_id = plan.approval_ledger_id,
                decree_id = plan.decree_id,
                decree_version = plan.decree_version,
                ledger_id = res.ledger_entry.id,
                type = "plan_completed",
                actor = aid,
                summary = string.format("%s 专项项目竣工（累计核销预算 %.1f，进度 100%%）", ag.name, plan.budget_total)
              }
            end
          end
        end
      end
    end
  end
end

-- 2. 简化原料市场流通：商业区枢纽与农业基地从国企采购生产物资，避免长跑断料
local function run_raw_material_market(world)
  local price = round2(1.2 * world.macro.price_index)
  local buyers = {
    { account = "admin_commercial_pool", target_stock = 12, daily_buy = 0.8 },
    { account = "ministry_agriculture", target_stock = 15, daily_buy = 0.8 }
  }
  for _, b in ipairs(buyers) do
    local cur_stock = Ledger.get_available_balance(world, b.account, "production_goods")
    local soe_stock = Ledger.get_available_balance(world, "soe_enterprise", "production_goods")
    local buyer_money = Ledger.get_available_balance(world, b.account, "money")
    if cur_stock < b.target_stock and soe_stock > 10 then
      local qty = round2(math.min(b.daily_buy, soe_stock - 10, buyer_money / price))
      local cost = round2(qty * price)
      if qty >= 0.1 and cost > 0 then
        local res = Ledger.commit_atomic(world, {
          request_id = string.format("mkt_prod_%s_t%d", b.account, world.tick),
          actor = b.account,
          target = "soe_enterprise",
          type = "resource_transfer",
          transfers = {
            { from = "soe_enterprise", to = b.account, resource = "production_goods", amount = qty },
            { from = b.account, to = "soe_enterprise", resource = "money", amount = cost }
          },
          method = "voluntary_trade",
          visibility = "public",
          authority_ref = "market_trade",
          summary = string.format("%s 向国企采购生产物资 %.2f（支付 %.2f）", b.account, qty, cost)
        })
        if res.ok then
          Ledger.record_link(world, {
            from = "soe_enterprise",
            to = b.account,
            link_type = "trade",
            label = string.format("原料交易 %.1f", qty),
            ledger_id = res.ledger_entry.id
          })
        end
      end
    end
  end
end

-- 3. 设施按日生产（投入不足按比例降产）
local function run_facilities(world, tick_events)
  local ind_out = 0
  local agri_out = 0
  local comm_out = 0

  for _, fid in ipairs(world.facility_order) do
    local fac = world.facilities[fid]
    local owner = fac.owner_id
    local avail_prod = Ledger.get_available_balance(world, owner, "production_goods")
    local need = fac.input_production_goods
    local ratio = 1.0
    if need > 0 then
      ratio = math.min(1.0, avail_prod / need)
    end
    ratio = ratio * (world.regions[fac.region_id].labor_effort or 1)
    fac.utilization = round2(ratio)

    local cap_scale = fac.capacity / 60.0
    local used_prod = round2(need * ratio)
    local out_qty = round2(fac.output_base * ratio * math.max(0.75, cap_scale))
    local money_out = round2((fac.money_output_base or 0) * ratio * math.max(0.75, cap_scale))

    local mints_burns = {}
    if used_prod > 0 then
      mints_burns[#mints_burns + 1] = { account = owner, resource = "production_goods", delta = -used_prod, reason = "facility_input" }
    end
    if out_qty > 0 then
      mints_burns[#mints_burns + 1] = { account = owner, resource = fac.output_resource, delta = out_qty, reason = "facility_output" }
    end
    if money_out > 0 then
      mints_burns[#mints_burns + 1] = { account = owner, resource = "money", delta = money_out, reason = "sales_revenue" }
    end

    if #mints_burns > 0 then
      local res = Ledger.commit_atomic(world, {
        request_id = string.format("fac_%s_t%d", fid, world.tick),
        actor = owner,
        target = fac.region_id,
        type = "produce_invest",
        mints_burns = mints_burns,
        method = "system_tick",
        visibility = "public",
        authority_ref = "facility_operation",
        summary = string.format("%s 日运转率 %.0f%%，产出 %s %.2f", fac.name, ratio * 100, fac.output_resource, out_qty)
      })
      if res.ok then
        -- 累计月度营收（供月末月报统一征税）
        local rev = money_out + (fac.output_resource == "money" and out_qty or 0)
        world.monthly_acc.revenue_by_account[owner] = round2((world.monthly_acc.revenue_by_account[owner] or 0) + rev)

        if fac.region_id == "industrial" then
          ind_out = ind_out + out_qty
          world.monthly_acc.industrial_output = round2(world.monthly_acc.industrial_output + out_qty)
        elseif fac.region_id == "agricultural" then
          agri_out = agri_out + out_qty
          world.monthly_acc.agricultural_output = round2(world.monthly_acc.agricultural_output + out_qty)
        else
          comm_out = comm_out + out_qty
          world.monthly_acc.commercial_output = round2(world.monthly_acc.commercial_output + out_qty)
        end

        if ratio < 0.99 then
          tick_events[#tick_events + 1] = {
            tick = world.tick,
            date = world.date,
            type = "facility_downgrade",
            actor = owner,
            summary = string.format("%s 原料不足，按比例降产至 %.0f%%", fac.name, ratio * 100)
          }
        end
      end
    end
  end

  return ind_out, agri_out, comm_out
end

-- 4. 人口按日消费生存物资并累计短缺
local function run_consumption(world, tick_events)
  local region_consumers = {
    { region = "industrial", account = "class_workers", need = 1.2 },
    { region = "agricultural", account = "class_farmers", need = 1.0 },
    { region = "admin_commercial", account = "admin_commercial_pool", need = 0.7 }
  }

  -- 农业部将当日富余粮食按需调拨至三区
  local agri_avail = Ledger.get_available_balance(world, "ministry_agriculture", "survival_goods")
  if agri_avail > 15 then
    local supply_pool = round2(math.min(4.0, agri_avail - 15))
    local transfers = {
      { from = "ministry_agriculture", to = "class_workers", resource = "survival_goods", amount = round2(supply_pool * 0.45) },
      { from = "ministry_agriculture", to = "class_farmers", resource = "survival_goods", amount = round2(supply_pool * 0.30) },
      { from = "ministry_agriculture", to = "admin_commercial_pool", resource = "survival_goods", amount = round2(supply_pool * 0.25) }
    }
    Ledger.commit_atomic(world, {
      request_id = string.format("food_dist_t%d", world.tick),
      actor = "ministry_agriculture",
      target = "world",
      type = "resource_transfer",
      transfers = transfers,
      method = "system_tick",
      visibility = "public",
      authority_ref = "food_distribution",
      summary = string.format("全国粮食日调拨 %.2f 单位至三区", supply_pool)
    })
  end

  local total_shortage = 0
  local sat_sum = 0

  for _, rc in ipairs(region_consumers) do
    local reg = world.regions[rc.region]
    local avail = Ledger.get_available_balance(world, rc.account, "survival_goods")
    local ate = round2(math.min(avail, rc.need))
    local shortage = round2(math.max(0, rc.need - ate))

    if ate > 0 then
      Ledger.commit_atomic(world, {
        request_id = string.format("consume_%s_t%d", rc.region, world.tick),
        actor = rc.account,
        target = rc.region,
        type = "produce_invest",
        mints_burns = {
          { account = rc.account, resource = "survival_goods", delta = -ate, reason = "population_consumption" }
        },
        method = "system_tick",
        visibility = "public",
        authority_ref = "population_consumption",
        summary = string.format("%s 日消费生存物资 %.2f（短缺 %.2f）", reg.name, ate, shortage)
      })
    end

    reg.inventory.survival_goods = round2(world.accounts[rc.account].survival_goods)
    reg.food_shortage = shortage
    total_shortage = round2(total_shortage + shortage)

    if shortage > 0 then
      reg.satisfaction = math.max(0, round2(reg.satisfaction - shortage * 1.2))
      tick_events[#tick_events + 1] = {
        tick = world.tick,
        date = world.date,
        type = "food_shortage",
        region = rc.region,
        summary = string.format("%s 出现生存物资短缺 %.2f", reg.name, shortage)
      }
    else
      reg.satisfaction = math.min(100, round2(reg.satisfaction + 0.05))
    end
    sat_sum = sat_sum + reg.satisfaction
  end

  world.regions.industrial.inventory.production_goods = round2(world.accounts.soe_enterprise.production_goods)
  world.regions.agricultural.inventory.production_goods = round2(world.accounts.ministry_agriculture.production_goods)
  world.regions.admin_commercial.inventory.production_goods = round2(world.accounts.admin_commercial_pool.production_goods)

  return total_shortage, round2(sat_sum / #region_consumers)
end

-- 5. 日历事件：每 30 天触发 monthly_report（发月工资 + 征月税 + 月报），每 360 天触发 annual_budget
local function run_calendar_events(world, tick_events)
  if world.tick > 0 and (world.tick % world.days_per_month == 0) then
    -- 5a. 发放月工资
    local wage_transfers = {}
    local wages_paid = 0
    local wage_pairs = {
      { from = "soe_enterprise", to = "class_workers", amount = 12.0 },
      { from = "ministry_agriculture", to = "class_farmers", amount = 8.0 }
    }
    for _, wp in ipairs(wage_pairs) do
      local avail = Ledger.get_available_balance(world, wp.from, "money")
      local pay = round2(math.min(avail, wp.amount))
      if pay > 0 then
        wage_transfers[#wage_transfers + 1] = { from = wp.from, to = wp.to, resource = "money", amount = pay }
        wages_paid = round2(wages_paid + pay)
      end
    end
    if #wage_transfers > 0 then
      Ledger.commit_atomic(world, {
        request_id = string.format("monthly_wages_t%d", world.tick),
        actor = "soe_enterprise",
        target = "social_classes",
        type = "resource_transfer",
        transfers = wage_transfers,
        method = "authorized_admin",
        visibility = "public",
        authority_ref = "monthly_payroll",
        summary = string.format("月度工资发放合计 %.2f", wages_paid)
      })
    end

    -- 5b. 征收月度税收回流国库
    local tax_transfers = {}
    local tax_total = 0
    local taxpayers = { "soe_enterprise", "ministry_agriculture", "admin_commercial_pool" }
    for _, acc_id in ipairs(taxpayers) do
      local rev = world.monthly_acc.revenue_by_account[acc_id] or 0
      local due = round2(rev * world.macro.tax_rate)
      local avail = Ledger.get_available_balance(world, acc_id, "money")
      local pay = round2(math.min(due, avail))
      if pay > 0 then
        tax_transfers[#tax_transfers + 1] = { from = acc_id, to = "national_treasury", resource = "money", amount = pay }
        tax_total = round2(tax_total + pay)
      end
      world.monthly_acc.revenue_by_account[acc_id] = 0
    end
    if #tax_transfers > 0 then
      local tax_res = Ledger.commit_atomic(world, {
        request_id = string.format("monthly_tax_t%d", world.tick),
        actor = "ministry_finance",
        target = "national_treasury",
        type = "resource_transfer",
        transfers = tax_transfers,
        method = "authorized_admin",
        visibility = "ministry",
        scope = { "ministry_finance", "central_finance_comm" },
        authority_ref = "monthly_tax_collection",
        summary = string.format("月度税收征缴回流国库 %.2f（税率 %.0f%%）", tax_total, world.macro.tax_rate * 100)
      })
      if tax_res.ok then
        Ledger.record_link(world, {
          from = "soe_enterprise",
          to = "national_treasury",
          link_type = "funding",
          label = string.format("月税回流 %.1f", tax_total),
          ledger_id = tax_res.ledger_entry.id
        })
      end
    end

    -- 5c. 生成 monthly_report 日历事件
    local monthly_gdp = round2(
      world.monthly_acc.industrial_output * 1.5
      + world.monthly_acc.agricultural_output * 1.2
      + world.monthly_acc.commercial_output
    )
    tick_events[#tick_events + 1] = {
      tick = world.tick,
      date = world.date,
      type = "monthly_report",
      month_index = math.floor(world.tick / world.days_per_month),
      metrics = {
        monthly_gdp = monthly_gdp,
        monthly_industrial = world.monthly_acc.industrial_output,
        monthly_agricultural = world.monthly_acc.agricultural_output,
        wages_paid = wages_paid,
        tax_collected = tax_total,
        treasury_balance = world.accounts.national_treasury.money
      },
      summary = string.format(
        "【月报】第 %d 月结：月度 GDP %.1f，发薪 %.1f，税收回流 %.1f，国库余额 %.1f",
        math.floor(world.tick / world.days_per_month), monthly_gdp, wages_paid, tax_total, world.accounts.national_treasury.money
      )
    }

    world.monthly_acc.industrial_output = 0
    world.monthly_acc.agricultural_output = 0
    world.monthly_acc.commercial_output = 0
  end

  if world.tick > 0 and (world.tick % world.days_per_year == 0) then
    tick_events[#tick_events + 1] = {
      tick = world.tick,
      date = world.date,
      type = "annual_budget",
      year_index = math.floor(world.tick / world.days_per_year),
      summary = string.format("【年度预算】第 %d 年预算审议窗口开启", math.floor(world.tick / world.days_per_year))
    }
  end
end

-- 检测低频唤醒条件
local function detect_woken_agents(world)
  local woken = {}
  local pending_budget = #Contracts.get_pending_proposals(world, "ministry_finance", "budget_request")

  for _, aid in ipairs(world.agent_order) do
    local ag = world.agents[aid]
    if ag.active then
      local should_wake = world.pending_wakeups[aid]
      for _, cond in ipairs(ag.wakeup_conditions or {}) do
        if cond.metric == "pending_budget_proposals" and pending_budget > (cond.value or 0) then
          should_wake = true
        elseif cond.metric == "food_shortage" and world.macro.food_shortage > (cond.value or 0) then
          should_wake = true
        elseif cond.metric == "region_shortage" and cond.region and world.regions[cond.region].food_shortage > (cond.value or 0) then
          should_wake = true
        elseif cond.metric == "satisfaction_below" then
          local hr = ag.action_tree.home_region
          if hr and world.regions[hr].satisfaction < (cond.value or 55) then
            should_wake = true
          end
        end
      end
      if should_wake then
        woken[#woken + 1] = aid
      end
    end
  end
  world.pending_wakeups = {}
  return woken
end

-- 固定时间步推进（1 Tick = 1 游戏日）
function M.step_tick(world)
  if world.paused then
    return {
      paused = true,
      snapshot = World.build_snapshot(world),
      events = {},
      woken_agents = {}
    }
  end

  world.tick = world.tick + 1
  Contracts.expire_proposals(world)
  world.date = World.format_date(world.tick)
  local tick_events = {}

  -- 1. 推进多日专项计划（分期核销国库预留单）
  advance_active_plans(world, tick_events)

  -- 2. 原料市场采购流通
  run_raw_material_market(world)

  -- 3. 设施按日生产
  local ind_out, agri_out, comm_out = run_facilities(world, tick_events)

  -- 4. 人口按日消费
  local shortage, avg_sat = run_consumption(world, tick_events)

  -- 5. 日历事件（每 30 天月报/发薪/征税，每 360 天年度预算）
  run_calendar_events(world, tick_events)

  -- 6. 宏观指标汇总（折算年化/日度实时指标）
  world.macro.treasury_balance = round2(world.accounts.national_treasury.money)
  world.macro.industrial_output = round2(ind_out)
  world.macro.agricultural_output = round2(agri_out)
  world.macro.gdp = round2((ind_out * 1.5 + agri_out * 1.2 + comm_out) * 30)
  world.macro.food_shortage = shortage
  world.macro.avg_satisfaction = avg_sat
  world.macro.price_index = round2(1.0 + shortage * 0.04)
  world.macro.employment_rate = round2(math.min(0.99, 0.85 + world.facilities.fac_state_factory.utilization * 0.12))

  -- 7. 政令到期检查
  Decree.expire_decrees(world)

  -- 8. 低频唤醒检测
  local woken = detect_woken_agents(world)

  for _, e in ipairs(tick_events) do
    world.events[#world.events + 1] = e
  end

  return {
    paused = false,
    snapshot = World.build_snapshot(world),
    events = tick_events,
    woken_agents = woken
  }
end

return M
