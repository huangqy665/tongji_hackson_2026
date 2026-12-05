import { randomUUID } from 'node:crypto';

// Ten model years of 360 days and 12 months, including the opening balance.
const maxDays = 10 * 360 + 1;
const maxMonths = 10 * 12;

export class RequestError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

// A's encoder represents an empty Lua list as {}. Only canonicalize list fields.
function list(value) {
  return Array.isArray(value) ? value : [];
}

function check(condition, message) {
  if (!condition) throw new RequestError(400, message);
}

function record(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

function interpretationOf(value, dictionary, decrees) {
  check(record(value), '请提交结构化政令解释');
  const supported = ['goals', 'hard_constraints', 'soft_priorities', 'duration_ticks', 'replaces_decree_id'];
  check(Object.keys(value).every(k => supported.includes(k)), '政令解释含不支持的字段');
  const { goals = [], hard_constraints = [], soft_priorities = {}, duration_ticks, replaces_decree_id } = value;
  check(Array.isArray(goals) && goals.every(goal => dictionary.goal_types.includes(goal)), '政令目标无效');
  check(Array.isArray(hard_constraints), '硬约束应为列表');
  for (const c of hard_constraints) {
    check(record(c) && dictionary.hard_constraint_types.includes(c.type), '硬约束类型无效');
    if (c.type === 'forbid_action') {
      check(dictionary.action_types.includes(c.action_type), '请选择要禁止的动作');
    } else {
      check(Number.isFinite(c.limit) && c.limit >= 0, '预算或税率限制必须为非负数');
      check(c.type !== 'max_tax_rate' || c.limit <= 1, '税率应介于 0 和 1');
    }
  }
  check(record(soft_priorities) && Object.entries(soft_priorities).every(([key, weight]) =>
    dictionary.soft_priority_types.includes(key) && Number.isFinite(weight) && weight >= 0 && weight <= 1
  ), '软优先级应使用已登记项目和 0 至 1 的权重');
  if (duration_ticks !== undefined) check(Number.isSafeInteger(duration_ticks) && duration_ticks > 0, '有效期必须为正整数天');
  if (replaces_decree_id !== undefined) check(decrees.get(replaces_decree_id)?.status === 'active', '要修订的政令尚未生效或已经失效');
  return { goals, hard_constraints, soft_priorities, duration_ticks, replaces_decree_id };
}

function normalizeDecree(decree) {
  decree.goals = list(decree.goals);
  decree.hard_constraints = list(decree.hard_constraints);
  if (decree.scope) {
    decree.scope.agents = list(decree.scope.agents);
    decree.scope.regions = list(decree.scope.regions);
  }
  return decree;
}

export class Game {
  constructor(kernel) {
    this.kernel = kernel;
    this.events = [];
    this.decrees = new Map();
    this.queued = [];
  }

  updateSnapshot(snapshot) {
    snapshot.message_links = list(snapshot.message_links);
    this.snapshot = snapshot;
    const { tick, date, macro } = snapshot;
    const { treasury_balance, treasury_available, treasury_locked } = macro;
    const day = { tick, date, treasury_balance, treasury_available, treasury_locked };
    const { days } = this.reports;
    if (days.at(-1)?.tick === tick) {
      days[days.length - 1] = day;
    } else {
      days.push(day);
      if (days.length > maxDays) days.shift();
    }
  }

  state() {
    return { snapshot: this.snapshot, session_id: this.reports.session_id, regional_offices: this.regionalOffices, speed: this.speed, events: this.events, decrees: [...this.decrees.values()],
      ...(this.dictionary ? { registered_dictionary: this.dictionary } : {}) };
  }

  async reset() {
    const result = await this.kernel.call('reset');
    this.reports = { session_id: randomUUID(), days: [], months: [] };
    this.monthEvidence = new Map();
    this.updateSnapshot(result.snapshot);
    // A restricts local government views to their jurisdictions. Keep only the IDs.
    this.regionalOffices = {};
    for (const agent of this.snapshot.agents_status.filter(agent => agent.system_group === 'local_gov')) {
      const view = await this.kernel.call('get_agent_view', agent.id);
      for (const regionId of Object.keys(view.visible_state.regions)) {
        (this.regionalOffices[regionId] ??= []).push(agent.id);
      }
    }
    this.speed = 1;
    this.events = [];
    this.decrees.clear();
    this.queued.length = 0;
    this.dictionary = undefined;
    return this.state();
  }

  async step() {
    const result = await this.kernel.call('step_tick');
    this.updateSnapshot(result.snapshot);
    for (const [index, event] of list(result.events).entries()) {
      const entry = { ...event, id: event.id ?? `day-${event.tick}-${index + 1}` };
      this.events.push(entry);
      if (entry.type === 'monthly_report') {
        const regions = list(this.snapshot.regions).map(({ id, name, population, inventory, satisfaction }) => ({
          id, name, population, satisfaction, inventory: { production_goods: inventory?.production_goods }
        }));
        this.reports.months.push({ ...entry, regions });
        if (this.reports.months.length > maxMonths) {
          this.monthEvidence.delete(this.reports.months.shift().month_index);
        }
        await this.recordMonthEvidence(entry);
      }
    }
    // The unmodified kernel exposes expiry through the live agent view.
    const due = [...this.decrees.values()].filter(d => d.status === 'active' && this.snapshot.tick > d.expiry_tick);
    if (due.length) {
      const active = new Set(list(await this.kernel.call('active_decrees')).map(d => d.id));
      for (const decree of due) {
        if (!active.has(decree.id)) decree.status = 'expired';
      }
    }
    if (this.events.length > 200) this.events.splice(0, this.events.length - 200);
    return this.state();
  }

  async recordMonthEvidence({ month_index, tick }) {
    const agent_id = 'ministry_finance';
    const receipt = { session_id: this.reports.session_id, month_index, tick, agent_id };
    try {
      // A caps a subject's visible history at the latest 200 entries.
      const view = await this.kernel.call('get_agent_view', agent_id, 200);
      if (view.error || !view.confirmed_deltas) throw Error('缺少主体可见账目');
      const entries = list(view.confirmed_deltas);
      const possiblyTruncated = entries[0]?.tick === tick && view.total_confirmed_deltas > entries.length;
      this.monthEvidence.set(month_index, { ...receipt, available: true, possibly_truncated: possiblyTruncated,
        entries: entries.filter(item => item.tick === tick) });
    } catch (error) {
      console.error('月结凭据读取失败', month_index, error.message);
      this.monthEvidence.set(month_index, { ...receipt, available: false, entries: null });
    }
  }

  reportEvidence(monthIndex) {
    const evidence = this.monthEvidence.get(monthIndex);
    if (!evidence) throw new RequestError(404, '找不到该月报');
    return evidence;
  }

  async governance() {
    const network = await this.kernel.call('get_governance_network');
    return { ...network, edges: list(network.edges), session_id: this.reports.session_id, tick: this.snapshot.tick };
  }

  async fiscalReports() {
    const { historical_samples: history } = await this.kernel.call('get_player_report', { limit: 0 });
    return { ...this.reports, historical_samples: { ...history, months: list(history.months), years: list(history.years) } };
  }

  async reportObservation(period, index) {
    const source_id = `chronicle:${period}:${index}`;
    const trace = await this.kernel.call('get_trace', { source_id }, 'player_leader');
    const observations = list(trace.observations);
    if (!observations.length) throw new RequestError(404, '该期还没有结算样本');
    return { ...trace, observations, session_id: this.reports.session_id };
  }

  async agent(id) {
    const view = await this.kernel.call('get_agent_view', id);
    if (view.error) throw new RequestError(404, '找不到该主体');
    view.confirmed_deltas = list(view.confirmed_deltas);
    view.execution_results = list(view.execution_results);
    view.visible_state.active_decrees = list(view.visible_state.active_decrees).map(normalizeDecree);
    view.visible_state.active_plans = list(view.visible_state.active_plans);
    return view;
  }

  async submit(text) {
    check(typeof text === 'string' && text.trim().length > 0, '请输入政令原文');
    const result = await this.kernel.call('submit_decree', text);
    if (!result.decree) throw new RequestError(400, result.reason);
    const decree = normalizeDecree(result.decree);
    this.decrees.set(decree.id, { id: decree.id, raw_text: decree.raw_text, status: 'draft', version: decree.version });
    this.dictionary = result.registered_dictionary;
    return { decree, registered_dictionary: this.dictionary };
  }

  activate(decree, result) {
    decree.status = 'active';
    decree.version = result.decree_version;
    decree.effective_tick = result.effective_tick;
    decree.expiry_tick = result.expiry_tick;
    const replaced = this.decrees.get(decree.interpretation.replaces_decree_id);
    if (replaced) replaced.status = 'repealed';
  }

  async confirm(id, interpretation) {
    const decree = this.decrees.get(id);
    if (!decree) throw new RequestError(404, '找不到该政令');
    if (decree.status !== 'draft') throw new RequestError(409, '这份草案已确认');
    const parsed = interpretationOf(interpretation, this.dictionary, this.decrees);
    const result = await this.kernel.call('confirm_decree', id, parsed);
    if (!result.ok) throw new RequestError(400, result.reason);
    decree.interpretation = parsed;
    if (result.queued) {
      decree.status = 'queued';
      this.queued.push(id);
    } else {
      this.activate(decree, result);
      this.updateSnapshot(await this.kernel.call('get_snapshot'));
    }
    return result;
  }

  async pause(paused) {
    check(typeof paused === 'boolean', 'paused 必须为布尔值');
    const result = await this.kernel.call('set_paused', paused);
    if (!paused && this.queued.length) {
      for (const [i, reply] of list(result.drained.player_results).entries()) {
        const decree = this.decrees.get(this.queued[i]);
        if (reply.ok) this.activate(decree, reply);
        else {
          decree.status = 'draft';
          decree.error = reply.reason;
        }
      }
      this.queued.length = 0;
    }
    this.updateSnapshot(await this.kernel.call('get_snapshot'));
    return this.state();
  }
}
