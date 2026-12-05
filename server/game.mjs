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
    this.queued = new Map();
    this.eventCursor = 0;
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
    const state = { snapshot: this.snapshot, session_id: this.reports.session_id, regional_offices: this.regionalOffices, speed: this.speed, events: this.events, decrees: [...this.decrees.values()],
      decision_runtime: this.scheduler?.status() ?? { mode: 'local', worker_status: 'not_started', in_flight: 0, pending: 0, recent_decisions: [] },
      ...(this.dictionary ? { registered_dictionary: this.dictionary } : {}) };
    const signature = JSON.stringify(state);
    if (signature !== this.stateSignature) {
      this.stateSignature = signature;
      this.stateSequence = (this.stateSequence ?? 0) + 1;
    }
    return { ...state, state_sequence: this.stateSequence };
  }

  async attach() {
    return this.initializeSession(await this.kernel.call('get_snapshot'));
  }

  async reset() {
    const { snapshot } = await this.kernel.call('reset');
    return this.initializeSession(snapshot);
  }

  async initializeSession(snapshot) {
    this.reports = { session_id: randomUUID(), days: [], months: [] };
    this.monthEvidence = new Map();
    this.updateSnapshot(snapshot);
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
    this.queued.clear();
    this.eventCursor = 0;
    this.dictionary = undefined;
    await this.syncDecrees();
    await this.collectEvents({ wake: false });
    return this.state();
  }

  async syncDecrees() {
    const registry = await this.kernel.call('get_decree_registry');
    this.dictionary = registry.dictionary;
    const states = { PENDING_CONFIRM: 'draft', DRAFT: 'draft', ACTIVE: 'active', EXPIRED: 'expired', REPEALED: 'repealed' };
    for (const raw of list(registry.decrees)) {
      const previous = this.decrees.get(raw.id) ?? {};
      const decree = normalizeDecree(raw);
      this.decrees.set(raw.id, { ...previous, ...decree,
        status: this.queued.has(raw.id) ? 'queued' : (states[raw.status] ?? raw.status.toLowerCase()) });
    }
  }

  async collectEvents({ wake = true } = {}) {
    for (;;) {
      const page = await this.kernel.call('get_events', this.eventCursor, 200);
      if (page.error) throw Error(page.error);
      for (const [index, event] of list(page.events).entries()) {
        const entry = { ...event, id: event.id ?? `event-${this.eventCursor + index + 1}`,
          summary: event.summary || event.type || '世界状态更新' };
        this.events.push(entry);
        if (entry.type === 'monthly_report' && !this.reports.months.some(m => m.month_index === entry.month_index)) {
          const month = { ...entry };
          if (entry.tick === this.snapshot.tick) {
            month.regions = list(this.snapshot.regions).map(({ id, name, population, inventory, satisfaction }) => ({
              id, name, population, satisfaction, inventory: { production_goods: inventory?.production_goods }
            }));
          }
          this.reports.months.push(month);
          if (this.reports.months.length > maxMonths) this.monthEvidence.delete(this.reports.months.shift().month_index);
          await this.recordMonthEvidence(entry);
        }
        const recipients = [...list(entry.receivers), ...(typeof entry.receiver === 'string' ? [entry.receiver] : [])];
        if (wake) this.scheduler?.wake(recipients, entry.type);
      }
      if (!Number.isSafeInteger(page.next_cursor) || page.next_cursor < this.eventCursor ||
          (page.has_more && page.next_cursor === this.eventCursor)) throw Error('事件游标没有向前推进');
      this.eventCursor = page.next_cursor;
      if (!page.has_more) break;
    }
    if (this.events.length > 200) this.events.splice(0, this.events.length - 200);
  }

  async refresh({ decrees = false } = {}) {
    this.updateSnapshot(await this.kernel.call('get_snapshot'));
    if (decrees) await this.syncDecrees();
    await this.collectEvents();
    return this.state();
  }

  async step() {
    const result = await this.kernel.call('step_tick');
    this.updateSnapshot(result.snapshot);
    await this.syncDecrees();
    await this.collectEvents();
    this.scheduler?.wake(list(result.woken_agents), 'world_tick');
    this.scheduler?.kick();
    return this.state();
  }

  async recordMonthEvidence({ month_index, tick }) {
    const agent_id = 'ministry_finance';
    const receipt = { session_id: this.reports.session_id, month_index, tick, agent_id };
    try {
      let cursor = 0;
      const entries = [];
      for (;;) {
        const page = await this.kernel.call('get_agent_ledger_page', agent_id, tick, cursor, 100);
        if (page.error || !page.entries) throw Error(page.error || '缺少主体可见账目');
        entries.push(...list(page.entries));
        if (!page.has_more) break;
        if (!Number.isSafeInteger(page.next_cursor) || page.next_cursor <= cursor) throw Error('账目游标没有向前推进');
        cursor = page.next_cursor;
      }
      this.monthEvidence.set(month_index, { ...receipt, available: true, complete: true, entries });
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
    return { ...this.reports, revision: this.snapshot.revision,
      historical_samples: { ...history, months: list(history.months), years: list(history.years) } };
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
    if (['commercial_bank', 'soe_enterprise', 'private_enterprise'].includes(id)) {
      const credit = await this.kernel.call('credit_positions', id);
      if (!credit.error && credit.ok !== false) view.visible_state.credit_positions = credit;
    }
    view.session_id = this.reports.session_id;
    view.revision = this.snapshot.revision;
    view.decision_history = this.scheduler?.history.filter(d => d.agent_id === id).slice(-10) ?? [];
    return view;
  }

  async submit(text) {
    check(typeof text === 'string' && text.trim().length > 0, '请输入政令原文');
    const result = await this.kernel.call('submit_decree', text);
    if (!result.decree) throw new RequestError(400, result.reason);
    const decree = normalizeDecree(result.decree);
    this.decrees.set(decree.id, { id: decree.id, raw_text: decree.raw_text, status: 'draft', version: decree.version });
    this.dictionary = result.registered_dictionary;
    await this.refresh({ decrees: true });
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

  async confirm(id, interpretation, commandId) {
    const decree = this.decrees.get(id);
    if (!decree) throw new RequestError(404, '找不到该政令');
    if (decree.status !== 'draft') throw new RequestError(409, '这份草案已确认');
    const parsed = interpretationOf(interpretation, this.dictionary, this.decrees);
    const result = commandId
      ? await this.kernel.call('enqueue_player_command', { type: 'confirm_decree', decree_id: id, interpretation: parsed, command_id: commandId })
      : await this.kernel.call('confirm_decree', id, parsed);
    if (!result.ok) throw new RequestError(400, result.reason);
    decree.interpretation = parsed;
    if (result.queued) {
      decree.status = 'queued';
      this.queued.set(id, { command_id: commandId });
    } else {
      this.activate(decree, result);
    }
    await this.refresh({ decrees: true });
    return result;
  }

  async pause(paused) {
    check(typeof paused === 'boolean', 'paused 必须为布尔值');
    const result = await this.kernel.call('set_paused', paused);
    if (!paused) {
      for (const reply of list(result.drained?.player_results)) {
        const id = reply.decree_id ?? [...this.queued].find(([, v]) => v.command_id && v.command_id === reply.command_id)?.[0];
        const decree = this.decrees.get(id);
        if (!decree) continue; // Other player commands share this queue.
        if (reply.ok) this.activate(decree, reply);
        else {
          decree.status = 'draft';
          decree.error = reply.reason;
        }
      }
      this.queued.clear();
      this.scheduler?.observeDrained(result.drained);
    }
    await this.refresh({ decrees: true });
    if (!paused) this.scheduler?.kick();
    return this.state();
  }

  async wakeAgent(id) {
    const result = await this.kernel.call('wake_agent', id);
    if (!result.ok) throw new RequestError(400, result.reason || '无法唤醒主体');
    await this.refresh();
    this.scheduler?.wake([id], 'manual');
    return this.state();
  }
}
