// 政令拟办与政令记录，挂载到 #decreeDock。两步提交：POST /api/decrees，再 POST /api/decrees/:id/confirm。
(() => {
  const KEY = 'decreeDock.v1';
  const LABEL = { boost_industrial_output: '提高工业产出', ensure_food_supply: '保障粮食供应', stabilize_finance: '稳定财政', raise_employment: '促进就业', max_tax_rate: '税率上限', max_fiscal_spend: '财政支出上限', min_food_budget: '粮食预算下限', forbid_action: '禁止动作' };
  const UNIT = { max_tax_rate: '%', max_fiscal_spend: '预算单位', min_food_budget: '预算单位' };
  const STATUS = { draft: '草案', queued: '排队待生效', active: '生效中', expired: '已期满', repealed: '已废止' };
  const DEF = { goal_types: ['boost_industrial_output', 'ensure_food_supply', 'stabilize_finance', 'raise_employment'], hard_constraint_types: ['max_tax_rate', 'max_fiscal_spend', 'min_food_budget', 'forbid_action'], action_types: [] };
  const CSS = `
.dd{background:#fbf9f1;border:1px solid #d9d3c0;padding:0 22px;color:#2a2a24;font:14px/1.6 "Songti SC",STSong,SimSun,"Noto Serif CJK SC",serif}.dd *{box-sizing:border-box}
.dd-h{display:flex;align-items:center;gap:14px;padding:12px 0}.dd-c .dd-h{padding:7px 0}.dd-t{margin:0;font-size:20px;font-weight:700;letter-spacing:.04em}.dd-c .dd-t{font-size:16px}
.dd-n{font:12px ui-monospace,Consolas,monospace;color:#7a7566}.dd-h .dd-n{margin-left:auto;color:#6b2c2c}
.dd-ta,.dd-in{background:#f1eee4;border:1px solid #d9d3c0;border-radius:2px;color:inherit;font:inherit;padding:8px 12px}.dd-ta{width:100%;min-height:64px;resize:vertical}.dd-in{width:130px;padding:3px 8px}
.dd-row{display:flex;justify-content:space-between;align-items:center;gap:12px;margin-top:12px}
.dd-btn{padding:7px 22px;border:1px solid #9fb09a;background:#e6ebd9;color:#1f4d3d;font:inherit;font-weight:700;cursor:pointer}.dd-btn.p{background:#6b2c2c;border-color:#6b2c2c;color:#fff}
.dd button:disabled{opacity:.5;cursor:default}.dd-l{margin:14px 0 6px;font-size:12px;font-weight:700;letter-spacing:.2em;color:#6b2c2c}
.dd-tg{padding:2px 10px;border:1px solid #d9d3c0;background:none;color:#6b2c2c;font-family:inherit;font-size:12px;cursor:pointer}
.dd-chip{display:inline-flex;align-items:center;gap:6px;margin:0 8px 6px 0;padding:2px 10px;border:1px solid #d9d3c0;cursor:pointer}.dd-chip:has(input:checked){background:#e6ebd9;border-color:#9fb09a;color:#1f4d3d}
.dd-cr{display:flex;align-items:center;gap:10px;margin-bottom:6px}.dd-cr .dd-chip{width:160px;margin:0}
.dd-raw{margin:0;padding:8px 12px;border-left:3px solid #b8955a;background:#f6f2e4}.dd-msg{margin:10px 0 0;font-size:13px}.dd-msg.e{color:#a03a2c}.dd-msg.o{color:#1f4d3d}.dd-msg.w{color:#8a6a2c}
.dd-b{padding-bottom:16px}.dd-li{list-style:none;margin:0;padding:0;max-height:220px;overflow:auto}
.dd-it{display:grid;grid-template-columns:auto 1fr auto;gap:12px;align-items:baseline;padding:8px 0;border-top:1px solid #e6e1d0}.dd-id{font:12px ui-monospace,Consolas,monospace;color:#7a7566}
.dd-tx{display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden}
.dd-pill{padding:0 8px;font-size:12px;background:#ebe8dc;color:#7a7566;white-space:nowrap}.dd-s-active{background:#dfe8dc;color:#1f4d3d}.dd-s-queued{background:#f1e6cc;color:#8a6a2c}.dd-s-draft,.dd-s-repealed{background:#f0e4df;color:#6b2c2c}`;
  const key = x => (typeof x === 'string' ? x : x && (x.id || x.type || x.name || x.key));
  const nm = x => (x && x.label) || window.GameText?.label(key(x), LABEL[key(x)] || '其他事项') || LABEL[key(x)] || '其他事项';
  const fileNumber = id => window.GameText?.label(id) || ('政令第' + String(id).split('_').at(-1) + '号');
  const h = (tag, attrs, ...kids) => {
    const el = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) k.startsWith('on') ? el.addEventListener(k.slice(2), v) : v !== false && v != null && el.setAttribute(k, v === true ? '' : v);
    el.append(...kids.flat().filter(x => x != null && x !== false));
    return el;
  };
  const M = { open: true, text: '', draft: null, dict: null, skip: [], list: [], paused: false, live: false, busy: false, msg: null, sid: null, legacy: false, ready: false, tick: null, reqSeq: 0, _saved: null };
  try {
    const raw = JSON.parse(localStorage.getItem(KEY));
    if (raw && typeof raw === 'object') {
      if (typeof raw.open === 'boolean') M.open = raw.open;
      M._saved = raw;
    }
  } catch (_) {}
  const save = () => {
    if (!M.ready) return;
    try {
      if (M.legacy) {
        localStorage.setItem(KEY, JSON.stringify({ open: M.open }));
        return;
      }
      if (!M.sid) return;
      const payload = { sid: M.sid, open: M.open, text: M.text, draft: M.draft, dict: M.dict, skip: M.skip };
      localStorage.setItem(KEY, JSON.stringify(payload));
    } catch (_) {}
  };
  const pick = k => (M.dict && Array.isArray(M.dict[k]) && M.dict[k].length ? M.dict[k] : DEF[k]);
  const say = (k, s) => { M.msg = { k, s }; };
  const bad = s => { say('e', s); drawForm(); };
  const root = h('section', { class: 'dd' }), head = h('div', { class: 'dd-h' }), form = h('div'), recs = h('div'), body = h('div', { class: 'dd-b' }, form, recs);
  const screenActions = h('div', {class:'dd-screen-actions'});
  root.append(head, body, screenActions);
  const post = async (path, body) => {
    const gen = M.reqSeq;
    const snapSid = M.sid, snapLegacy = M.legacy, snapTick = M.tick, snapId = M.draft && M.draft.id, snapRaw = M.draft && M.draft.raw_text;
    const checkStale = () => {
      const stale = gen !== M.reqSeq
        || M.sid !== snapSid
        || M.legacy !== snapLegacy
        || (typeof snapTick === 'number' && typeof M.tick === 'number' && M.tick < snapTick)
        || (snapId != null && M.draft && String(M.draft.id) === String(snapId) && M.draft.raw_text !== snapRaw);
      if (stale) throw Object.assign(new Error('stale'), { stale: true });
    };
    const mConfirm = M.legacy && typeof path === 'string' && path.match(/^\/api\/decrees\/([^/]+)\/confirm$/);
    if (mConfirm) {
      const targetId = decodeURIComponent(mConfirm[1]);
      const sr = await fetch('/api/state');
      const st = await sr.json().catch(() => ({}));
      const arr = Array.isArray(st && st.decrees) ? st.decrees : [];
      const cur = arr.find(d => String(d.id) === String(targetId));
      if (!cur || cur.status !== 'draft' || cur.raw_text !== snapRaw) {
        throw Object.assign(new Error('草案状态或原文已变化，请重新核对后再签发。'), { status: 409 });
      }
      checkStale();
    }
    const basePayload = (!M.legacy && M.sid && body && typeof body === 'object' && !Object.prototype.hasOwnProperty.call(body, 'session_id'))
      ? { ...body, session_id: M.sid }
      : body;
    const payload = { ...basePayload, command_id: globalThis.crypto?.randomUUID?.() || `decree-${Date.now()}-${Math.random().toString(36).slice(2)}` };
    const r = await fetch(path, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) });
    const j = await r.json().catch(() => ({}));
    checkStale();
    if (!r.ok || j.ok === false) {
      const reason = String(j.error || j.reason || j.message || '办理失败，请重试');
      throw Object.assign(new Error(window.GameText?.narrative(reason) || reason), { status: r.status });
    }
    return j;
  };
  const call = async fn => {
    if (M.busy) return;
    const token = ++M.reqSeq;
    const snap = {
      sid: M.sid,
      legacy: M.legacy,
      tick: M.tick,
      draftId: M.draft && M.draft.id,
      draftRaw: M.draft && M.draft.raw_text,
    };
    const stillMine = () =>
      token === M.reqSeq
      && M.sid === snap.sid
      && M.legacy === snap.legacy
      && !(typeof snap.tick === 'number' && typeof M.tick === 'number' && M.tick < snap.tick)
      && !(snap.draftId != null && M.draft && String(M.draft.id) === String(snap.draftId) && M.draft.raw_text !== snap.draftRaw);

    M.busy = true; M.msg = null; drawForm();
    try {
      await fn();
      if (!stillMine()) return;
      M.busy = false; save(); draw(true);
      window.dispatchEvent(new CustomEvent('game-refresh'));
    } catch (e) {
      if (!stillMine() || (e && e.stale)) {
        if (token === M.reqSeq && M.busy) {
          M.busy = false;
          draw(true);
        }
        return;
      }
      if (e && e.status === 404) M.draft = null;
      say('e', (e && e.status === 404) ? '草案已不存在，请重新拟办。' : e instanceof TypeError ? '网络中断，请重试。' : (e && e.message) || '请求失败');
      M.busy = false; save(); draw(true);
      window.dispatchEvent(new CustomEvent('game-refresh'));
    }
  };
  const create = () => {
    const text = M.text.trim();
    if (!text) return bad('请先输入政令原文。');
    call(async () => {
      const { decree, registered_dictionary: dict } = await post('/api/decrees', { text });
      M.draft = { id: decree.id, raw_text: decree.raw_text || text, goals: [], cons: {}, days: 90, seen: false };
      M.dict = dict || M.dict; M.text = '';
      say('o', `${fileNumber(decree.id)}已拟定，请核对目标与限制。`);
    });
  };
  const submit = () => {
    const d = M.draft, hc = [], days = parseInt(d.days, 10);
    if (!d.goals.length) return bad('请至少选择一个目标。');
    if (!(days > 0)) return bad('期限须为正整数（游戏日）。');
    for (const [k, s] of Object.entries(d.cons)) {
      if (!s.on) continue;
      const v = parseFloat(s.v), pct = k === 'max_tax_rate';
      if (k === 'forbid_action') { if (!s.v) return bad('请为“禁止动作”选择动作。'); hc.push({ type: k, action_type: s.v }); }
      else if (!(v >= 0) || (pct && v > 100)) return bad(`“${nm(k)}”的数值无效${pct ? '（应为 0～100）' : ''}。`);
      else hc.push({ type: k, limit: pct ? v / 100 : v });
    }
    call(async () => {
      const r = await post(`/api/decrees/${encodeURIComponent(d.id)}/confirm`, { interpretation: { goals: d.goals, hard_constraints: hc, duration_ticks: days } });
      M.draft = null; M.skip.push(String(d.id));
      say('o', r.queued ? `${fileNumber(d.id)}已排队，恢复运行后生效。` : `${fileNumber(d.id)}已生效${r.decree_version ? `，版本 ${r.decree_version}` : ''}。`);
    });
  };
  const inScreen = () => Boolean(root.closest('#decree-screen-slot'));
  const drawCompose = () => {
    const text = h('textarea', { class: 'dd-ta', 'aria-label':'政令原文', placeholder: '写下你要下达的政令…', oninput: e => { M.text = e.target.value; save(); } }, M.text);
    const generate = h('button', { class: 'dd-btn', type: 'button', disabled: M.busy, onclick: create }, '生成政令草案 ↗');
    if (inScreen()) return [text, h('div', {class:'dd-act-bar'}, h('span', {}, '下一步核对目标、期限及约束'), generate)];
    return [text, h('div', { class: 'dd-row' }, h('span', { class: 'dd-n' }, '拟稿后核对政策解释，再予签发。'), generate)];
  };
  const drawDraft = d => {
    const chk = (on, fn) => h('input', { type: 'checkbox', checked: on, onchange: e => { fn(e.target.checked); save(); } });
    const days = h('input', { class: 'dd-in', 'aria-label':'政令有效天数', type: 'number', min: 1, step: 1, value: d.days, oninput: e => { d.days = e.target.value; save(); } });
    const acts = pick('action_types');
    const goals = pick('goal_types').map(g => h('label', { class: 'dd-chip' }, chk(d.goals.includes(key(g)), on => { d.goals = d.goals.filter(x => x !== key(g)).concat(on ? [key(g)] : []); }), nm(g)));
    const constraints = pick('hard_constraint_types').map(c => {
        const k = key(c), s = d.cons[k] || (d.cons[k] = { on: false, v: '' }), set = e => { s.v = e.target.value; save(); };
        const field = k === 'forbid_action'
          ? h('select', { class: 'dd-in', 'aria-label':'选择禁止的行动', onchange: set }, h('option', { value: '' }, acts.length ? '选择行动' : '暂无登记行动'), ...acts.map(a => h('option', { value: key(a), selected: s.v === key(a) }, nm(a))))
          : h('input', { class: 'dd-in', 'aria-label':nm(c), type: 'number', min: 0, step: 'any', value: s.v, oninput: set });
        return h('div', { class: 'dd-cr' }, h('label', { class: 'dd-chip' }, chk(s.on, on => { s.on = on; }), nm(c)), field, h('span', { class: 'dd-n' }, UNIT[k] || ''));
      });
    const screen = inScreen();
    const presets = (screen ? [20,30,90,180,360] : [30,90,180,360]).map(n => h('button', {class:'dd-tg',type:'button',onclick:()=>{d.days=days.value=n;save();}}, n));
    const newDraft = h('button', {class:'dd-tg',type:'button',disabled:M.busy,onclick:()=>{M.skip.push(String(d.id));M.draft=null;save();draw(true);}}, '另拟新稿');
    const sign = h('button', {class:'dd-btn p',type:'button',disabled:M.busy,onclick:submit},M.paused ? '确认并排队　→' : '确认签发　→');
    const raw = h('p', {class:'dd-raw'}, d.raw_text);
    if (screen) {
      const box = (title,...fields) => h('div',{class:'dd-blk'},h('div',{class:'dd-lbl'},title),...fields);
      const spacious = matchMedia('(min-width:800px) and (min-height:520px)').matches;
      const settings = h('details',{class:'dd-sec dd-limits',open:spacious||Object.values(d.cons).some(c=>c.on)},h('summary',{},'附加约束（可选）'),h('div',{class:'dd-crs'},constraints));
      return [
        h('div',{class:'dd-form-grid'},
          h('div',{class:'dd-col'},
            box('政令目标（至少一项）',h('div',{class:'dd-chips'},goals)),
            box('有效期限（天）',h('div',{class:'dd-days-row'},days,...presets))),
          h('div',{class:'dd-col'},h('details',{class:'dd-sec',open:spacious},h('summary',{},'政令原文'),raw),settings)),
        h('div',{class:'dd-act-bar'},h('span',{},M.paused?'恢复走时后生效':'签发后生效'),h('div',{class:'dd-act-btns'},newDraft,sign))
      ];
    }
    raw.prepend(fileNumber(d.id)+'　');
    return [raw,h('div',{class:'dd-l'},'目标（可多选）'),...goals,h('div',{class:'dd-l'},'硬约束（可不选）'),...constraints,h('div',{class:'dd-l'},'期限（游戏日）'),h('div',{class:'dd-cr'},days,...presets),h('div',{class:'dd-row'},newDraft,sign),
      M.paused&&h('p',{class:'dd-msg w'},'模拟已暂停：确认后的政令先排队，恢复运行后生效。')];
  };
  const drawForm = () => {
    const fields = M.draft ? drawDraft(M.draft) : drawCompose();
    screenActions.replaceChildren();
    if (inScreen()) screenActions.append(fields.pop());
    const notice = M.msg && h('p',{class:'dd-msg '+M.msg.k,role:M.msg.k==='e'?'alert':'status'},M.msg.s);
    if (notice && (!M.draft || !inScreen() || M.msg.k!=='o')) {
      if (inScreen()) fields.unshift(notice); else fields.push(notice);
    }
    form.replaceChildren(...fields.filter(Boolean));
  };
  const drawRecs = () => {const recordList = M.list.length
    ? h('ul', { class: 'dd-li' }, ...[...M.list].reverse().map(d => h('li', { class: 'dd-it' }, h('span', { class: 'dd-id' }, fileNumber(d.id)), h('span', { class: 'dd-tx', title: d.raw_text }, d.raw_text),
      h('span', { class: 'dd-pill dd-s-' + d.status }, (STATUS[d.status] || '办理中') + (d.status !== 'draft' && d.version ? ` · 第${d.version}版` : '') + (d.error ? ' · '+(window.GameText?.narrative(d.error) || d.error) : '')))))
    : h('p', { class: 'dd-n' }, '尚无政令记录。');
    const open = Boolean(recs.querySelector('details[open]'));
    recs.replaceChildren(...(inScreen() ? [h('details',{class:'dd-sec dd-history',open},h('summary',{},'政令记录 · '+M.list.length),recordList)] : [h('div',{class:'dd-l'},'政令记录'),recordList]));
  };
  const drawHead = () => {
    const cnt = s => M.list.filter(d => d.status === s).length;
    head.replaceChildren(h('h3', { class: 'dd-t' }, '政令拟办'),
      h('span', { class: 'dd-n' }, `本期生效 ${String(cnt('active')).padStart(2, '0')}${cnt('queued') ? ` · 排队 ${cnt('queued')}` : ''}${M.draft ? ` · 待签 ${fileNumber(M.draft.id)}` : ''}`),
      h('button', { class: 'dd-tg', type: 'button', onclick: () => { M.open = !M.open; save(); draw(); } }, M.open ? '收起' : '展开'));
  };
  const sigs = {}, part = (id, v, fn) => { const x = JSON.stringify(v); if (sigs[id] !== x) { sigs[id] = x; fn(); } };
  const draw = force => {
    const a = document.activeElement, typing = form.contains(a) && (a.tagName === 'TEXTAREA' || (a.tagName === 'INPUT' && a.type === 'number'));
    if (force) for (const k in sigs) delete sigs[k];
    root.classList.toggle('dd-c', !M.open); body.hidden = !M.open; screenActions.hidden = !M.open;
    if (!M.ready) {
      part('h', [M.open, 'loading'], () => head.replaceChildren(
        h('h3', { class: 'dd-t' }, '政令拟办'),
        h('span', { class: 'dd-n' }, '同步中'),
        h('button', { class: 'dd-tg', type: 'button', onclick: () => { M.open = !M.open; draw(); } }, M.open ? '收起' : '展开')
      ));
      part('f', ['loading'], () => form.replaceChildren(h('p', { class: 'dd-n' }, '正在同步对局状态，请稍候…')));
      part('r', ['loading'], () => recs.replaceChildren(h('div', { class: 'dd-l' }, '政令记录'), h('p', { class: 'dd-n' }, '正在加载政令记录…')));
      return;
    }
    part('h', [M.open, M.sid, M.draft && M.draft.id, M.list.map(d => d.status)], drawHead);
    const fSig = [M.sid, M.legacy, M.draft && M.draft.id, M.draft && M.draft.raw_text, M.paused, M.busy, M.msg && M.msg.k, M.msg && M.msg.s, ['goal_types', 'hard_constraint_types', 'action_types'].map(pick)];
    if (force || !typing) part('f', fSig, drawForm);
    part('r', [M.sid, M.list.map(d => [d.id, d.status, d.version, d.raw_text])], drawRecs);
  };
  const onState = ev => {
    const s = ev && ev.detail;
    if (!s || typeof s !== 'object') return;
    if (!s.snapshot || !Number.isInteger(s.snapshot.tick) || !Array.isArray(s.decrees)) return;

    const hasSid = Object.prototype.hasOwnProperty.call(s, 'session_id') && s.session_id != null && String(s.session_id) !== '';
    const nextSid = hasSid ? String(s.session_id) : null;
    const decrees = s.decrees;
    const nextTick = s.snapshot.tick;
    let forceDraw = false;

    const switched = (hasSid && M.sid != null && M.sid !== nextSid)
      || (!hasSid && M.sid != null)
      || (hasSid && M.ready && M.legacy)
      || (typeof M.tick === 'number' && nextTick < M.tick);

    if (switched) {
      M.draft = null;
      M.skip = [];
      M.text = '';
      M.dict = null;
      M.msg = null;
      M.busy = false;
      M.reqSeq++;
      forceDraw = true;
    }
    M.tick = nextTick;

    if (hasSid) {
      const saved = M._saved;
      M._saved = null;
      if ((!M.ready || M.legacy) && saved && typeof saved === 'object') {
        const sameSavedSid = saved.sid != null && String(saved.sid) === nextSid;
        const isLegacySaved = !saved.sid;
        const sd = saved.draft && typeof saved.draft === 'object' ? saved.draft : null;

        if (sameSavedSid) {
          if (typeof saved.text === 'string' && !M.text) M.text = saved.text;
          M.skip = Array.isArray(saved.skip) ? saved.skip.map(String) : [];
        } else {
          M.skip = [];
        }

        if ((sameSavedSid || isLegacySaved) && sd && sd.id != null) {
          const hit = decrees.find(d => d.status === 'draft' && String(d.id) === String(sd.id) && d.raw_text === sd.raw_text);
          if (hit) {
            M.draft = {
              id: hit.id,
              raw_text: hit.raw_text,
              goals: Array.isArray(sd.goals) ? sd.goals : [],
              cons: (sd.cons && typeof sd.cons === 'object') ? sd.cons : {},
              days: sd.days || 90,
              seen: true,
            };
          }
        } else if (!sameSavedSid) {
          M.draft = null;
        }
      }
      M.sid = nextSid;
      M.legacy = false;
      M.ready = true;
    } else {
      M.sid = null;
      M._saved = null;
      M.legacy = true;
      M.ready = true;
    }

    M.list = decrees;
    M.paused = !!s.snapshot.paused;
    if (s.registered_dictionary && typeof s.registered_dictionary === 'object') {
      M.dict = s.registered_dictionary;
    }

    const ds = M.list.filter(d => d.status === 'draft');
    M.skip = M.skip.filter(id => ds.some(d => String(d.id) === String(id)));

    if (M.draft) {
      const cur = M.list.find(d => String(d.id) === String(M.draft.id));
      if (cur) {
        if (cur.raw_text !== M.draft.raw_text) {
          M.busy = false;
          M.reqSeq++;
          M.draft = null;
          forceDraw = true;
        } else if (cur.status === 'draft') {
          M.draft.raw_text = cur.raw_text;
          M.draft.seen = true;
        } else {
          M.draft = null;
          forceDraw = true;
        }
      } else if (M.draft.seen || !M.live) {
        M.draft = null;
        forceDraw = true;
      }
    }

    const next = M.draft ? null : ds.filter(d => !M.skip.includes(String(d.id))).pop();
    if (next) {
      M.draft = { id: next.id, raw_text: next.raw_text, goals: [], cons: {}, days: 90, seen: true };
      forceDraw = true;
    }

    M.live = true;
    save();
    draw(forceDraw);
  };
  const start = () => {
    const dock = document.getElementById('decreeDock'); if (!dock) return;
    document.head.append(h('style', {}, CSS));
    dock.replaceChildren(root);
    window.addEventListener('game-state', onState);
    draw(true);
    window.dispatchEvent(new CustomEvent('game-refresh'));
  };
  window.GameDecrees = {
    select(id) {
      if (M.busy) return;
      M.open = true;
      const d = M.list.find(x => x.id === id && x.status === 'draft');
      if (d && d.id !== M.draft?.id) {
        M.draft = {id:d.id, raw_text:d.raw_text, goals:[], cons:{}, days:90, seen:true};
        M.skip = M.skip.filter(x=>x!==id);
        M.msg = null;
      } else if (id === '' && M.draft) {
        M.skip = M.list.filter(x=>x.status==='draft').map(x=>String(x.id));
        M.draft = null;
        M.msg = null;
      }
      save(); draw(true);
    }
  };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start); else start();
})();
