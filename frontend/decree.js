// Server-owned, versioned decree drafts. The browser edits previews; only Lua executes decrees.
(function (global) {
  'use strict';
  const KEY = 'decreeDock.v2';
  const LABEL = {
    boost_industrial_output: '提高工业产出', ensure_food_supply: '保障粮食供应', stabilize_finance: '稳定财政', raise_employment: '促进就业',
    max_tax_rate: '税率上限', max_fiscal_spend: '财政支出上限', min_food_budget: '粮食预算下限', forbid_action: '禁止动作',
    industrial_priority: '工业优先', food_security_priority: '粮食安全', fiscal_discipline: '财政纪律', social_stability: '社会稳定',
    produce_invest: '生产与投资', resource_transfer: '资源转移', budget_allocation: '预算拨付', contract_org: '跨部门协商',
    admin_execution: '行政执行', info_report: '信息报告', loan: '新增贷款', loan_repayment: '偿还贷款', plan_review: '项目复核',
    central_arbitration: '中央裁决', goals: '政策目标', hard_constraints: '硬约束', scope: '适用范围', duration_ticks: '有效期限',
    soft_priorities: '软优先级', replaces_decree_id: '替换政令'
  };
  const STATUS = { draft: '草案', queued: '排队待生效', active: '生效中', expired: '已期满', repealed: '已废止' };
  const DEF = { goal_types: ['boost_industrial_output', 'ensure_food_supply', 'stabilize_finance', 'raise_employment'],
    hard_constraint_types: ['max_tax_rate', 'max_fiscal_spend', 'min_food_budget', 'forbid_action'],
    soft_priority_types: ['industrial_priority', 'food_security_priority', 'fiscal_discipline', 'social_stability'], action_types: [], agents: [], regions: [] };
  const array = value => Array.isArray(value) ? value : [];
  const copy = value => JSON.parse(JSON.stringify(value));
  const key = value => typeof value === 'string' ? value : value && (value.id || value.type || value.key || value.name);
  const name = value => (value && typeof value === 'object' && (value.label || value.name)) || LABEL[key(value)] || key(value) || '—';
  const canonical = value => Array.isArray(value) ? value.map(canonical) : value && typeof value === 'object'
    ? Object.fromEntries(Object.keys(value).sort().map(k => [k, canonical(value[k])])) : value;

  function normalizeInterpretation(edit) {
    const result = { goals: array(edit.goals).slice(), scope: { agents: array(edit.scope?.agents).slice(), regions: array(edit.scope?.regions).slice() },
      hard_constraints: copy(array(edit.hard_constraints)), soft_priorities: { ...(edit.soft_priorities || {}) } };
    for (const rule of result.hard_constraints) {
      if (rule.type === 'forbid_action') {
        if (typeof rule.action_type !== 'string' || !rule.action_type) throw Error('请为每条“禁止动作”选择具体动作。');
      } else {
        if (typeof rule.limit !== 'number' || !Number.isFinite(rule.limit) || rule.limit < 0) throw Error(`${name(rule.type)}须填写非负数值。`);
        if (rule.type === 'max_tax_rate' && rule.limit > 1) throw Error('税率应介于 0% 和 100%。');
      }
    }
    for (const [priority, value] of Object.entries(result.soft_priorities)) {
      if (typeof value !== 'number' || !Number.isFinite(value) || value < 0 || value > 1) throw Error(`${name(priority)}的权重应介于 0 和 1。`);
    }
    if (!result.goals.length && !result.hard_constraints.length && !Object.values(result.soft_priorities).some(value => value > 0)) {
      throw Error('请至少设置一个政策目标、一条有效硬约束或一个大于 0 的软优先级。');
    }
    if (edit.duration_ticks !== '' && edit.duration_ticks !== null && edit.duration_ticks !== undefined) {
      const days = Number(edit.duration_ticks);
      if (!Number.isSafeInteger(days) || days < 1) throw Error('有效期限须为正整数游戏日，或留空。');
      result.duration_ticks = days;
    }
    if (edit.replaces_decree_id) result.replaces_decree_id = edit.replaces_decree_id;
    return result;
  }

  function createDecreeController({ fetch: request = global.fetch.bind(global), storage,
    uuid = () => global.crypto?.randomUUID?.() || `decree-${Date.now()}-${Math.random().toString(36).slice(2)}`,
    onChange = () => {}, onRefresh = () => {} } = {}) {
    if (!storage) { try { storage = global.localStorage; } catch (_) {} }
    const M = { ready: false, sid: null, tick: null, paused: false, open: true, text: '', list: [], dict: null,
      selectedId: null, envelope: null, edit: null, dirty: false, acknowledge: false, scopeConfirmed: false, remoteChanged: false,
      busy: false, loading: false, message: null, retry: null, formEpoch: 0 };
    let epoch = 0, serial = 0, saved = null;
    try { saved = JSON.parse(storage?.getItem(KEY) || storage?.getItem('decreeDock.v1') || 'null'); if (typeof saved?.open === 'boolean') M.open = saved.open; } catch (_) {}
    const persist = () => {
      if (!M.ready || !M.sid) return;
      try { storage?.setItem(KEY, JSON.stringify({ sid: M.sid, open: M.open, text: M.text, selectedId: M.selectedId })); } catch (_) {}
    };
    const notify = () => { persist(); onChange(copy(M)); };
    const say = (kind, text) => { M.message = { kind, text }; };
    const token = () => ({ epoch, serial: ++serial, sid: M.sid });
    const current = t => t.epoch === epoch && t.serial === serial && t.sid === M.sid;
    const guard = t => { if (!current(t)) throw Object.assign(Error('stale'), { stale: true }); };
    const draftStatus = () => M.envelope?.status || M.list.find(d => String(d.id) === M.selectedId)?.status || 'draft';
    const editable = () => M.ready && !!M.envelope && draftStatus() === 'draft';
    const controls = () => ({ canSave: editable() && !M.busy && M.dirty,
      canConfirm: editable() && !M.busy && !M.dirty && !M.remoteChanged && M.envelope.can_confirm === true
        && M.envelope.draft.interpretation_status === 'ready' && !array(M.envelope.diagnostics).some(d => d.level === 'error'),
      canRetry: !M.busy && !!M.retry && M.retry.sid === M.sid });

    function installEnvelope(envelope, expectedId) {
      const draft = envelope?.draft;
      if (!draft || typeof draft.draft_id !== 'string' || !Number.isSafeInteger(draft.draft_revision) || draft.draft_revision < 1 || !envelope.interpretation) {
        throw Error('服务未返回有效的草案版本，请检查草案接口。');
      }
      if (draft.run_id !== M.sid) throw Object.assign(Error('对局已经变更，正在重新同步。'), { staleRun: true });
      if (expectedId && draft.draft_id !== expectedId) throw Error('草案响应编号与所选草案不一致。');
      M.envelope = copy(envelope); M.selectedId = draft.draft_id;
      M.edit = copy(envelope.interpretation);
      M.edit.goals = array(M.edit.goals); M.edit.hard_constraints = array(M.edit.hard_constraints);
      M.edit.scope = { agents: array(M.edit.scope?.agents), regions: array(M.edit.scope?.regions) };
      M.edit.soft_priorities = M.edit.soft_priorities || {};
      M.dict = envelope.registered_dictionary || M.dict;
      M.acknowledge = envelope.acknowledged === true; M.scopeConfirmed = false; M.dirty = false; M.remoteChanged = false; M.formEpoch++;
    }

    async function read(path, options, t) {
      const response = await request(path, { cache: 'no-store', ...options });
      let data;
      try { data = await response.json(); } catch (_) { throw Error('服务器响应无法读取，可重试同一请求。'); }
      guard(t);
      if (!response.ok || data.ok === false) throw Object.assign(Error(String(data.error?.message || data.error || data.reason || data.message || `请求失败（HTTP ${response.status}）`)), { status: response.status });
      if (data.session_id && data.session_id !== t.sid) throw Object.assign(Error('对局已经变更，正在重新同步。'), { staleRun: true });
      return data;
    }

    async function fetchLatest(id, t) {
      const envelope = await read(`/api/decrees/${encodeURIComponent(id)}/draft`, undefined, t);
      guard(t); installEnvelope(envelope, id);
    }

    async function loadDraft(id) {
      if (!M.ready || !M.sid) return;
      const t = token();
      if (M.envelope?.draft.draft_id !== String(id)) { M.envelope = null; M.edit = null; M.dirty = false; M.formEpoch++; }
      M.selectedId = String(id); M.retry = null; M.busy = true; M.loading = true; M.message = null; notify();
      try { await fetchLatest(String(id), t); }
      catch (error) {
        if (!current(t)) return;
        if (error.staleRun) { M.ready = false; onRefresh(); }
        if (error.status === 404) { M.selectedId = null; M.envelope = null; M.edit = null; M.formEpoch++; }
        say('error', error.status === 404 ? '该草案已不存在，请重新拟办。' : error.message);
      } finally { if (current(t)) { M.busy = false; M.loading = false; notify(); } }
    }

    function operation(kind, path, body) {
      const signature = JSON.stringify(canonical({ sid: M.sid, kind, path, body }));
      return M.retry?.signature === signature ? M.retry
        : { kind, path, body: copy(body), signature, sid: M.sid, commandId: uuid(), draftId: M.selectedId };
    }

    async function run(op) {
      if (!M.ready || M.busy || op.sid !== M.sid) return;
      const t = token(); M.busy = true; M.message = null; M.retry = null; notify();
      try {
        const reply = await read(op.path, { method: 'POST', headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ ...op.body, session_id: op.sid, command_id: op.commandId }) }, t);
        guard(t);
        if (op.kind === 'confirm') {
          if (M.envelope && M.selectedId === op.draftId) {
            M.envelope.status = reply.queued ? 'queued' : 'active'; M.envelope.can_confirm = false;
          }
          say('success', reply.queued ? '政令已排队，恢复运行后由内核确认生效。' : `政令已生效${reply.decree_version ? `，政令版本 ${reply.decree_version}` : ''}。`);
        } else {
          installEnvelope(reply, op.kind === 'save' ? op.draftId : undefined);
          if (op.kind === 'create') M.text = '';
          say('success', op.kind === 'create' ? '已生成结构化预览，请核对解释、范围与诊断。' : `已保存草案 v${M.envelope.draft.draft_revision}，请按该版本确认。`);
        }
        onRefresh();
      } catch (error) {
        if (!current(t)) return;
        if (error.status === 409) {
          M.remoteChanged = true;
          say('error', '草案版本或状态发生冲突，正在读取服务器最新版本；未覆盖服务器内容。');
          notify(); onRefresh();
          if (op.draftId) {
            try {
              await fetchLatest(op.draftId, t);
              say('error', `版本冲突：已载入服务器草案 v${M.envelope.draft.draft_revision}，请重新核对。旧编辑未提交。`);
            } catch (reloadError) {
              if (!current(t)) return;
              if (reloadError.staleRun) M.ready = false;
              say('error', `版本冲突，最新草案读取失败：${reloadError.message}`);
            }
          }
        } else if (error.staleRun) {
          M.ready = false; say('error', error.message); onRefresh();
        } else {
          M.retry = op;
          say('error', `${error.message} 可重试同一请求；修改内容或换稿将创建新请求。`);
        }
      } finally { if (current(t)) { M.busy = false; notify(); } }
    }

    const controller = {
      getState: () => copy(M), controls,
      setOpen(value) { M.open = !!value; notify(); },
      setText(value) { if (M.busy) return; M.text = value; M.retry = null; notify(); },
      compose() { if (M.busy) return; serial++; M.selectedId = null; M.envelope = null; M.edit = null; M.dirty = false; M.scopeConfirmed = false; M.retry = null; M.message = null; M.formEpoch++; notify(); },
      loadDraft,
      edit(change, structural = false) {
        if (!editable() || M.busy) return;
        const next = copy(M.edit); if (typeof change === 'function') change(next); else Object.assign(next, copy(change));
        M.edit = next; M.dirty = true; M.retry = null; M.message = null; if (structural) M.formEpoch++; notify();
      },
      acknowledge(value) { if (!editable() || M.busy) return; M.acknowledge = !!value; M.dirty = true; M.retry = null; notify(); },
      confirmScope(value) { if (!editable() || M.busy) return; M.scopeConfirmed = !!value; M.dirty = true; M.retry = null; notify(); },
      create() {
        if (!M.text.trim()) { say('error', '请先输入政令原文。'); notify(); return Promise.resolve(); }
        return run(operation('create', '/api/decrees', { text: M.text.trim() }));
      },
      saveDraft() {
        if (!controls().canSave) return Promise.resolve();
        let interpretation;
        try { interpretation = normalizeInterpretation(M.edit); }
        catch (error) { say('error', error.message); notify(); return Promise.resolve(); }
        return run(operation('save', `/api/decrees/${encodeURIComponent(M.selectedId)}/draft`, {
          draft_revision: M.envelope.draft.draft_revision, interpretation, acknowledge_warnings: M.acknowledge,
          ...(M.scopeConfirmed ? { scope_confirmed: true } : {}) }));
      },
      confirm() {
        if (!controls().canConfirm) { say('error', M.dirty ? '修改尚未保存，请先保存新草案版本。' : '该草案暂不能确认，请核对并修正诊断。'); notify(); return Promise.resolve(); }
        return run(operation('confirm', `/api/decrees/${encodeURIComponent(M.selectedId)}/confirm`, {
          draft_id: M.selectedId, draft_revision: M.envelope.draft.draft_revision }));
      },
      retry() { return controls().canRetry ? run(M.retry) : Promise.resolve(); },
      receiveState(state) {
        if (!state?.snapshot || !Number.isInteger(state.snapshot.tick) || !Array.isArray(state.decrees)) return;
        const sid = state.session_id ? String(state.session_id) : null;
        if (!sid) { M.ready = false; say('error', '服务器未提供对局编号，草案操作暂不可用。'); notify(); return; }
        if (M.sid && M.sid !== sid) {
          epoch++; serial++; M.text = ''; M.selectedId = null; M.envelope = null; M.edit = null; M.dict = null;
          M.busy = false; M.loading = false; M.dirty = false; M.scopeConfirmed = false; M.retry = null; M.remoteChanged = false; M.message = null; M.formEpoch++;
        }
        M.sid = sid; M.ready = true; M.tick = state.snapshot.tick; M.paused = !!state.snapshot.paused;
        M.list = copy(state.decrees); M.dict = state.registered_dictionary || M.dict;
        const selected = M.list.find(d => String(d.id) === M.selectedId);
        if (selected && M.envelope) {
          if (selected.status !== 'draft') { M.envelope.status = selected.status; M.envelope.can_confirm = false; }
          else if (M.envelope.status !== 'draft') { M.envelope.status = 'draft'; M.envelope.can_confirm = false; M.remoteChanged = true; }
          if (Number.isInteger(selected.draft_revision) && selected.draft_revision > M.envelope.draft.draft_revision) M.remoteChanged = true;
        }
        let restoreId;
        if (saved) {
          if (String(saved.sid || '') === sid) {
            if (typeof saved.text === 'string') { M.text = saved.text; M.formEpoch++; }
            const id = saved.selectedId ?? saved.draft?.id;
            if (id && M.list.some(d => String(d.id) === String(id))) restoreId = String(id);
          }
          saved = null;
        }
        notify();
        if (restoreId) return loadDraft(restoreId); // Persisted interpretations and revisions are never trusted.
      }
    };
    return controller;
  }

  const CSS = `
.dd{background:#fbf9f1;border:1px solid #d9d3c0;padding:16px 20px;color:#2a2a24;font:14px/1.6 "PingFang SC","Microsoft YaHei",system-ui,sans-serif}.dd *{box-sizing:border-box}.dd h3,.dd h4{margin:0 0 8px}.dd-h,.dd-actions{display:flex;align-items:center;gap:10px;flex-wrap:wrap}.dd-h{justify-content:space-between;margin-bottom:12px}.dd-n{font-size:12px;color:#7a7566}.dd textarea,.dd input,.dd select,.dd button{font:inherit}.dd-ta,.dd-in,.dd select{background:#f1eee4;border:1px solid #d9d3c0;border-radius:3px;padding:6px 9px;color:inherit}.dd-ta{width:100%;min-height:90px;resize:vertical}.dd-in{max-width:180px;width:100%}.dd button{cursor:pointer}.dd button:disabled{opacity:.5;cursor:default}.dd-btn{padding:7px 15px;border:1px solid #9fb09a;background:#e6ebd9;color:#1f4d3d;font-weight:700}.dd-btn.primary{background:#6b2c2c;color:#fff;border-color:#6b2c2c}.dd-small{padding:3px 8px;background:transparent;border:1px solid #d9d3c0;color:#6b2c2c}.dd-section{margin:14px 0}.dd-chip{display:inline-flex;align-items:center;gap:6px;margin:0 8px 7px 0;padding:3px 8px;border:1px solid #d9d3c0}.dd-chip:has(input:checked){background:#e6ebd9;border-color:#9fb09a}.dd-fieldset{margin:0;padding:0;border:0;min-width:0}.dd-rule,.dd-priority{display:flex;gap:8px;align-items:center;flex-wrap:wrap;margin:8px 0;padding:8px;border:1px solid #e6e1d0}.dd-rule select{max-width:100%}.dd-scope{max-height:240px;overflow:auto;padding:8px 0}.dd details>summary{cursor:pointer;font-weight:700}.dd-raw{padding:9px 12px;border-left:3px solid #b8955a;background:#f6f2e4;white-space:pre-wrap;overflow-wrap:anywhere}.dd-diagnostics{padding:10px 12px;background:#fff2d6;border:1px solid #d6bd85}.dd-diagnostics ul{margin:5px 0;padding-left:22px}.dd-error{color:#a03a2c}.dd-msg{margin:10px 0;padding:8px 10px;background:#eee9dd;white-space:pre-wrap}.dd-msg.error{color:#a03a2c}.dd-msg.success{color:#1f4d3d}.dd-msg.warning{color:#8a6a2c}.dd-status{padding:8px 0;font-weight:700}.dd-list{list-style:none;padding:0;margin:6px 0;max-height:270px;overflow:auto}.dd-record{display:flex;gap:10px;align-items:flex-start;padding:9px 0;border-top:1px solid #e6e1d0}.dd-record button{flex:1;text-align:left;background:transparent;border:0;color:#6b2c2c;padding:0;overflow-wrap:anywhere}.dd-pill{font-size:12px;background:#ebe8dc;padding:1px 7px;white-space:nowrap}.dd-inline{display:flex;gap:8px;align-items:center;flex-wrap:wrap}.dd-footer{border-top:1px solid #d9d3c0;margin-top:12px;padding-top:12px}@media(max-width:520px){.dd{padding:12px}.dd-rule{align-items:flex-start}.dd-rule select{width:100%}.dd-actions .dd-btn{flex:1}}
`;

  function mount(document) {
    const dock = document.getElementById('decreeDock'); if (!dock) return;
    const h = (tag, attrs, ...children) => {
      const element = document.createElement(tag);
      for (const [k, value] of Object.entries(attrs || {})) {
        if (k.startsWith('on')) element.addEventListener(k.slice(2), value);
        else if (value !== false && value !== null && value !== undefined) element.setAttribute(k, value === true ? '' : value);
      }
      element.append(...children.flat().filter(value => value !== null && value !== undefined && value !== false));
      return element;
    };
    document.head.append(h('style', {}, CSS));
    const title = h('h3', {}, '政令拟办'), headerInfo = h('span', { class: 'dd-n' }), toggle = h('button', { type: 'button', class: 'dd-small' });
    const form = h('div'), messages = h('div', { role: 'status' }), actions = h('div', { class: 'dd-actions dd-screen-actions' });
    const savedStatus = h('div', { class: 'dd-status' }), records = h('div', { class: 'dd-footer' });
    const archive = h('details', { class: 'dd-history' }, h('summary', {}, '政令记录'), records);
    const body = h('div', { class: 'dd-b' }, form, savedStatus, messages, archive);
    const root = h('section', { class: 'dd' }, h('div', { class: 'dd-h' }, title, headerInfo, toggle), body, actions);
    dock.replaceChildren(root);
    let renderedEpoch = -1, recordsSignature = '', fieldset, createButton, scopeSummaries = {};
    const refresh = () => global.dispatchEvent(new CustomEvent('game-refresh'));
    const controller = createDecreeController({ onChange: render, onRefresh: refresh });
    global.GameDecrees = {
      select(id) {
        const s = controller.getState() || {};
        controller.setOpen(true);
        if (id === undefined || id === null || id === '') return;
        const target = String(id);
        const same = s.selectedId !== undefined && s.selectedId !== null && String(s.selectedId) === target;
        if (!same || !s.envelope) controller.loadDraft(target);
      }
    };
    toggle.addEventListener('click', () => controller.setOpen(!controller.getState().open));
    const choices = (state, field) => Array.isArray(state.dict?.[field]) ? state.dict[field] : DEF[field] || [];
    const checkbox = (checked, change, attrs = {}) => h('input', { type: 'checkbox', checked, onchange: e => change(e.target.checked), ...attrs });
    const option = (item, selected) => h('option', { value: key(item), selected: key(item) === selected }, name(item));

    function editor(state) {
      const envelope = state.envelope, edit = state.edit;
      scopeSummaries = {};
      fieldset = h('fieldset', { class: 'dd-fieldset' }); createButton = null;
      if (!envelope) {
        createButton = h('button', { class: 'dd-btn', type: 'button', onclick: () => controller.create() }, '解释原文并生成草案');
        fieldset.append(h('p', { class: 'dd-n' }, '1 解释原文 → 2 核对并保存结构化版本 → 3 确认签发'),
          h('textarea', { class: 'dd-ta', 'aria-label': '政令原文', placeholder: '例如：未来三个月提高就业，财政支出不超过30。', oninput: e => controller.setText(e.target.value) }, state.text),
          h('p', { class: 'dd-n' }, '当前使用词典规则识别目标、动作、范围与常见数量句式。未识别或有歧义的内容会列出，请核对预览。'), createButton);
        form.replaceChildren(fieldset); return;
      }
      const source = envelope.interpreter === 'rules-v1' ? '词典规则解释 · rules-v1（仅识别已登记词条与句式）'
        : envelope.interpreter === 'manual' ? '人工结构化修订' : `解释来源：${envelope.interpreter || '未提供'}`;
      fieldset.append(h('p', { class: 'dd-n' }, `案号 ${state.selectedId} · 草案 v${envelope.draft.draft_revision} · ${source}`),
        h('div', { class: 'dd-raw' }, envelope.draft.original_text || envelope.decree?.raw_text || ''),
        h('p', {}, envelope.draft.summary || '请按下列结构化字段核对政令。'));
      const diagnostics = array(envelope.diagnostics);
      if (diagnostics.length) {
        fieldset.append(h('section', { class: 'dd-diagnostics' }, h('b', {}, '解释诊断'),
          h('ul', {}, diagnostics.map(d => h('li', { class: d.level === 'error' ? 'dd-error' : '' },
            `${d.level === 'error' ? '错误' : '待核对'}：${d.message}${d.field ? `（${name(d.field)}）` : ''}${d.fragment ? ` · 原文片段：“${d.fragment}”` : ''}`))),
          h('p', { class: 'dd-n' }, '错误需修改对应字段或改写原文重建，仅勾选核对不能消除错误。保存后由服务端重新校验。'),
          h('label', {}, checkbox(state.acknowledge, value => controller.acknowledge(value)), ' 我已核对未识别和歧义内容，以保存后的结构化解释为准')));
      }
      const goals = h('section', { class: 'dd-section' }, h('h4', {}, '政策目标（可多选）'), h('p', { class: 'dd-n' }, '有有效硬约束或正数软优先级时，可以不选目标。'));
      for (const item of choices(state, 'goal_types')) goals.append(h('label', { class: 'dd-chip' }, checkbox(edit.goals.includes(key(item)), checked => controller.edit(next => {
        next.goals = next.goals.filter(value => value !== key(item)); if (checked) next.goals.push(key(item));
      })), name(item)));
      fieldset.append(goals);
      const constraints = h('section', { class: 'dd-section' }, h('h4', {}, '硬约束（可添加多条）'));
      edit.hard_constraints.forEach((rule, index) => {
        const type = h('select', { 'aria-label': `第${index + 1}条约束类型`, onchange: e => controller.edit(next => {
          next.hard_constraints[index] = e.target.value === 'forbid_action' ? { type: e.target.value, action_type: '' } : { type: e.target.value, limit: '' };
        }, true) }, choices(state, 'hard_constraint_types').map(item => option(item, rule.type)));
        const input = rule.type === 'forbid_action'
          ? h('select', { 'aria-label': `第${index + 1}条禁止动作`, onchange: e => controller.edit(next => { next.hard_constraints[index].action_type = e.target.value; }) },
            h('option', { value: '' }, '选择要禁止的动作'), choices(state, 'action_types').map(item => option(item, rule.action_type)))
          : h('input', { class: 'dd-in', type: 'number', min: 0, max: rule.type === 'max_tax_rate' ? 100 : undefined, step: 'any',
            'aria-label': `第${index + 1}条约束数值`, value: typeof rule.limit === 'number' ? rule.limit * (rule.type === 'max_tax_rate' ? 100 : 1) : '',
            oninput: e => controller.edit(next => { next.hard_constraints[index].limit = e.target.value === '' ? '' : Number(e.target.value) / (rule.type === 'max_tax_rate' ? 100 : 1); }) });
        constraints.append(h('div', { class: 'dd-rule' }, type, input, rule.type === 'forbid_action' ? '' : rule.type === 'max_tax_rate' ? '%' : '预算单位',
          h('button', { type: 'button', class: 'dd-small', onclick: () => controller.edit(next => { next.hard_constraints.splice(index, 1); }, true) }, '移除')));
      });
      constraints.append(h('button', { type: 'button', class: 'dd-small', onclick: () => controller.edit(next => { next.hard_constraints.push({ type: 'forbid_action', action_type: '' }); }, true) }, '＋ 添加约束'));
      fieldset.append(constraints);
      const scope = h('section', { class: 'dd-section' }, h('h4', {}, '适用范围'), h('p', { class: 'dd-n' }, '任一选中主体或地区匹配即适用；主体和地区都不选时为全国。'));
      for (const [dimension, label] of [['agents', '主体'], ['regions', '地区']]) {
        const summary = h('summary'); scopeSummaries[dimension] = summary;
        const options = h('div', { class: 'dd-scope' });
        for (const item of choices(state, dimension)) options.append(h('label', { class: 'dd-chip' }, checkbox(edit.scope[dimension].includes(key(item)), checked => controller.edit(next => {
          next.scope[dimension] = next.scope[dimension].filter(id => id !== key(item)); if (checked) next.scope[dimension].push(key(item));
        })), name(item)));
        scope.append(h('details', {}, summary, options));
      }
      if (diagnostics.some(d => d.level === 'error' && d.field === 'scope')) {
        scope.append(h('label', { class: 'dd-chip' }, checkbox(state.scopeConfirmed, checked => controller.confirmScope(checked)), '以当前选择的适用范围为准'),
          h('p', { class: 'dd-n' }, '若明确需要全国适用，请将主体和地区都留空，再勾选此项并保存。此项仅确认范围，不忽略其他解析错误。'));
      }
      fieldset.append(scope);
      const duration = h('input', { class: 'dd-in', type: 'number', min: 1, step: 1, value: edit.duration_ticks ?? '', 'aria-label': '期限（游戏日）',
        oninput: e => controller.edit({ duration_ticks: e.target.value }) });
      fieldset.append(h('section', { class: 'dd-section' }, h('h4', {}, '期限（游戏日）'), h('div', { class: 'dd-inline' }, duration,
        [30, 90, 180, 360].map(days => h('button', { type: 'button', class: 'dd-small', onclick: () => { duration.value = days; controller.edit({ duration_ticks: days }); } }, String(days)))),
        h('p', { class: 'dd-n' }, '留空表示未指定期限；实际生效与到期时间由内核确认。')));
      const priorities = h('section', { class: 'dd-section' }, h('h4', {}, '软优先级（0～1，可不设）'));
      for (const item of choices(state, 'soft_priority_types')) {
        const id = key(item), enabled = Object.hasOwn(edit.soft_priorities, id);
        const weight = h('input', { class: 'dd-in', type: 'number', min: 0, max: 1, step: 'any', value: enabled ? edit.soft_priorities[id] : 0.5,
          disabled: !enabled, 'aria-label': `${name(item)}权重`, oninput: e => controller.edit(next => { next.soft_priorities[id] = e.target.value === '' ? '' : Number(e.target.value); }) });
        priorities.append(h('div', { class: 'dd-priority' }, h('label', {}, checkbox(enabled, checked => {
          weight.disabled = !checked; controller.edit(next => { if (checked) next.soft_priorities[id] = Number(weight.value); else delete next.soft_priorities[id]; });
        }), ` ${name(item)}`), weight));
      }
      fieldset.append(priorities);
      const replaces = h('select', { 'aria-label': '替换一份生效中的政令', onchange: e => controller.edit({ replaces_decree_id: e.target.value }) }, h('option', { value: '' }, '不替换现行政令'));
      for (const decree of state.list.filter(d => d.status === 'active' && String(d.id) !== state.selectedId)) replaces.append(h('option', { value: decree.id,
        selected: String(decree.id) === edit.replaces_decree_id }, `${decree.id} · ${String(decree.raw_text || '').slice(0,70)}`));
      fieldset.append(h('section', { class: 'dd-section' }, h('h4', {}, '替换现行政令（可选）'), replaces));
      form.replaceChildren(fieldset);
    }

    function render(state) {
      body.hidden = !state.open; actions.hidden = !state.open || !state.envelope && !controller.controls().canRetry; toggle.textContent = state.open ? '收起' : '展开';
      headerInfo.textContent = state.ready ? `生效 ${state.list.filter(d => d.status === 'active').length} · 排队 ${state.list.filter(d => d.status === 'queued').length}` : '正在同步对局';
      if (renderedEpoch !== state.formEpoch) { editor(state); renderedEpoch = state.formEpoch; }
      if (fieldset) fieldset.disabled = !state.ready || state.busy || (!!state.envelope && state.envelope.status !== 'draft');
      if (createButton) createButton.disabled = !state.ready || state.busy || !state.text.trim();
      for (const [dimension, label] of [['agents', '主体'], ['regions', '地区']]) if (scopeSummaries[dimension]) scopeSummaries[dimension].textContent = `按${label}匹配 · 已选 ${array(state.edit?.scope?.[dimension]).length}`;
      const gate = controller.controls();
      savedStatus.textContent = state.loading ? '正在读取服务器草案…' : state.envelope
        ? state.dirty ? '有未保存的编辑：请先保存新版本，再确认。'
          : `${STATUS[state.envelope.status] || state.envelope.status} · 已保存草案 v${state.envelope.draft.draft_revision}${gate.canConfirm ? ' · 可确认' : ''}`
        : '';
      const notes = [];
      if (state.message) notes.push(h('p', { class: `dd-msg ${state.message.kind}` }, state.message.text));
      if (state.remoteChanged) notes.push(h('p', { class: 'dd-msg warning' }, '服务器已有更新的草案版本，请载入最新版本后核对。'));
      if (state.envelope && state.paused && state.envelope.status === 'draft') notes.push(h('p', { class: 'dd-msg warning' }, '模拟已暂停：确认后的政令先排队，恢复时由内核复核并生效。'));
      messages.replaceChildren(...notes);
      const buttons = [];
      if (state.envelope) buttons.push(
        h('button', { type: 'button', class: 'dd-small', disabled: state.busy, onclick: () => controller.compose() }, '另拟新稿'),
        h('button', { type: 'button', class: 'dd-small', disabled: state.busy, onclick: () => controller.loadDraft(state.selectedId) }, '载入服务器最新版本'),
        h('button', { type: 'button', class: 'dd-btn', disabled: !gate.canSave, onclick: () => controller.saveDraft() }, '保存草案新版本'),
        h('button', { type: 'button', class: 'dd-btn primary', disabled: !gate.canConfirm, onclick: () => controller.confirm() }, state.paused ? '按已保存版本确认并排队' : '按已保存版本确认签发'));
      if (gate.canRetry) buttons.push(h('button', { type: 'button', class: 'dd-btn', onclick: () => controller.retry() }, '重试上次请求（沿用原命令）'));
      actions.replaceChildren(...buttons);
      const signature = JSON.stringify([state.list, state.busy]);
      if (signature !== recordsSignature) {
        recordsSignature = signature;
        records.replaceChildren(h('h4', {}, '政令记录 · 点击从服务器恢复'), state.list.length
          ? h('ul', { class: 'dd-list' }, [...state.list].reverse().map(decree => h('li', { class: 'dd-record' },
            h('button', { type: 'button', disabled: state.busy, onclick: () => controller.loadDraft(String(decree.id)) }, `${decree.id}${decree.draft_revision ? ` · 草案 v${decree.draft_revision}` : ''}　${decree.raw_text || ''}`),
            h('span', { class: 'dd-pill' }, `${STATUS[decree.status] || decree.status}${decree.version ? ` · 政令 v${decree.version}` : ''}${decree.error ? ` · ${decree.error}` : ''}`))))
          : h('p', { class: 'dd-n' }, '尚无政令记录。'));
      }
    }
    global.addEventListener('game-state', event => controller.receiveState(event.detail));
    render(controller.getState()); refresh();
  }

  if (typeof module !== 'undefined' && module.exports) module.exports = { createDecreeController, normalizeInterpretation };
  if (global.document) {
    if (global.document.readyState === 'loading') global.document.addEventListener('DOMContentLoaded', () => mount(global.document));
    else mount(global.document);
  }
})(typeof window !== 'undefined' ? window : globalThis);
