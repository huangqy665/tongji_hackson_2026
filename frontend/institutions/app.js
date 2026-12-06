(function () {
  'use strict';

  const BACK_ROUTES = {
    atlas: '/atlas/',
    studio: '/studio/index.html',
    room: '/room/'
  };

  const TYPE_META = {
    trade: { label: '交易', color: '#2b6e63' },
    funding: { label: '拨付', color: '#9c6a1c' },
    decree: { label: '政令', color: '#9e382b' },
    proposal: { label: '提案', color: '#2f5c85' },
    counter: { label: '协商', color: '#6c4675' },
    arbitration: { label: '仲裁', color: '#7d3350' },
    other: { label: '其它', color: '#4d5753' }
  };

  const state = {
    vm: null,
    rawLinks: [],
    governance: null,
    governanceError: false,
    selectedNodeId: null,
    selectedEdgeKey: null,
    activeType: 'all',
    activeDir: 'all',
    showVouchers: false,
    lastDataHash: ''
  };

  const els = {
    backLink: document.getElementById('back-link'),
    clock: document.getElementById('meta-clock'),
    typeFilters: document.getElementById('type-filters'),
    dirFilters: document.getElementById('dir-filters'),
    edgeLayer: document.getElementById('edge-layer'),
    inspector: document.getElementById('inspector')
  };

  function setupBackLink() {
    const params = new URLSearchParams(window.location.search);
    const from = params.get('from');
    els.backLink.href = Object.hasOwn(BACK_ROUTES, from) ? BACK_ROUTES[from] : BACK_ROUTES.studio;
    els.backLink.textContent = from === 'atlas' ? '◀ 返回全国图册' : '◀ 返回';
  }

  function normType(t) {
    return Object.hasOwn(TYPE_META, t) ? t : 'other';
  }

  function translateEndpoint(id, agentMap) {
    if (agentMap.has(id)) return agentMap.get(id).name;
    if (window.GameText && typeof window.GameText.label === 'function') {
      return window.GameText.label(id, '相关方');
    }
    return id || '相关方';
  }

  function translateNarrative(text) {
    if (window.GameText && typeof window.GameText.narrative === 'function') {
      return window.GameText.narrative(text || '');
    }
    return text || '';
  }

  function computeModel() {
    const agents = (state.vm && Array.isArray(state.vm.agents)) ? state.vm.agents : [];
    const agentMap = new Map();
    const groupsOrder = [];
    const groupMap = new Map();

    agents.forEach((a) => {
      if (!a || !a.id) return;
      agentMap.set(a.id, a);
      const g = a.group || '未分组系统';
      if (!groupMap.has(g)) {
        groupMap.set(g, []);
        groupsOrder.push(g);
      }
      groupMap.get(g).push(a);
    });

    const edgeBundles = new Map();
    const activeTypes = new Map();
    const nodeStats = new Map();
    const externalIds = new Set();

    function ensureStat(id) {
      if (!nodeStats.has(id)) nodeStats.set(id, { out: 0, in: 0, total: 0 });
      return nodeStats.get(id);
    }

    state.rawLinks.forEach((item) => {
      if (!item || !item.from || !item.to) return;
      const type = normType(item.link_type);
      activeTypes.set(type, (activeTypes.get(type) || 0) + 1);

      if (!agentMap.has(item.from)) externalIds.add(item.from);
      if (!agentMap.has(item.to)) externalIds.add(item.to);

      const sFrom = ensureStat(item.from);
      const sTo = ensureStat(item.to);
      sFrom.out += 1;
      sFrom.total += 1;
      sTo.in += 1;
      sTo.total += 1;

      const key = `${item.from}__${item.to}__${type}`;
      if (!edgeBundles.has(key)) {
        edgeBundles.set(key, {
          key,
          from: item.from,
          to: item.to,
          type,
          records: []
        });
      }
      edgeBundles.get(key).records.push({
        label: item.label || '',
        tick: item.tick
      });
    });

    const authorityMode = state.activeType === 'authority';
    const allBundles = authorityMode ? (state.governance?.edges || []) : Array.from(edgeBundles.values());
    const visibleBundles = allBundles.filter((b) => {
      if (!authorityMode && state.activeType !== 'all' && b.type !== state.activeType) return false;
      if (state.selectedNodeId) {
        if (state.activeDir === 'out' && b.from !== state.selectedNodeId) return false;
        if (state.activeDir === 'in' && b.to !== state.selectedNodeId) return false;
        if (state.activeDir === 'all' && b.from !== state.selectedNodeId && b.to !== state.selectedNodeId) {
          return false;
        }
      }
      return true;
    });

    return {
      agents,
      authorityMode,
      agentMap,
      groupsOrder,
      groupMap,
      externalIds: Array.from(externalIds),
      nodeStats,
      activeTypes,
      allBundles,
      visibleBundles
    };
  }

  function buildDataHash() {
    const aKey = (state.vm && Array.isArray(state.vm.agents))
      ? state.vm.agents.map((a) => `${a.id}:${a.name}:${a.group}:${a.stateLabel}:${a.active}`).join('|')
      : '';
    const lKey = state.rawLinks.map((l) => `${l.from}>${l.to}:${l.link_type}:${l.tick}:${l.label}`).join('|');
    const dKey = state.vm?.sessionId || '';
    return `${dKey}##${aKey}##${lKey}`;
  }

  function renderClock() {
    if (!state.vm || !state.vm.ready) {
      els.clock.textContent = '同步中';
      return;
    }
    const parts = [];
    if (state.vm.dateLabel) parts.push(state.vm.dateLabel);
    if (state.vm.day !== undefined && state.vm.day !== null) parts.push(`第${state.vm.day}日`);
    els.clock.textContent = parts.join(' · ') || '值班在线';
  }

  function renderTopControls(model) {
    renderClock();
    if (!model.authorityMode && state.activeType !== 'all' && !model.activeTypes.has(state.activeType)) {
      state.activeType = 'all';
    }

    const totalCount = state.rawLinks.length;
    const authorityStatus = state.governanceError ? '重试' : state.governance ? state.governance.edges.length : '读取中';
    let html = `<button type="button" class="cmd-btn ${model.authorityMode ? 'is-active' : ''}" data-type="authority" aria-pressed="${model.authorityMode}">制度关系（${authorityStatus}）</button>
      <button type="button" class="cmd-btn ${state.activeType === 'all' ? 'is-active' : ''}" data-type="all" aria-pressed="${state.activeType === 'all'}">近期往来（${totalCount}）</button>`;
    Object.keys(TYPE_META).forEach((t) => {
      const count = model.activeTypes.get(t) || 0;
      if (count > 0) {
        const meta = TYPE_META[t];
        const activeCls = state.activeType === t ? 'is-active' : '';
        html += `<button type="button" class="cmd-btn ${activeCls}" data-type="${t}">${meta.label}(${count})</button>`;
      }
    });
    els.typeFilters.innerHTML = html;

    if (state.selectedNodeId) {
      els.dirFilters.hidden = false;
      els.dirFilters.querySelectorAll('[data-dir]').forEach((btn) => {
        btn.classList.toggle('is-active', btn.getAttribute('data-dir') === state.activeDir);
        if (btn.dataset.dir === 'out') btn.textContent = model.authorityMode ? '由本机构指向' : '仅看发出';
        if (btn.dataset.dir === 'in') btn.textContent = model.authorityMode ? '指向本机构' : '仅看收到';
      });
      els.dirFilters.setAttribute('aria-label', model.authorityMode ? '制度关系方向筛选' : '收发方向筛选');
    } else {
      els.dirFilters.hidden = true;
      state.activeDir = 'all';
    }

  }

  function renderEdges(model) {
    const edges = model.visibleBundles.map(b => ({
      key: b.key, from: b.from, to: b.to, fromName: translateEndpoint(b.from, model.agentMap),
      toName: translateEndpoint(b.to, model.agentMap), type: b.type,
      typeName: model.authorityMode ? b.typeName : TYPE_META[b.type].label,
      count: model.authorityMode ? 1 : b.records.length
    }));
    window.InstitutionDiagram.draw(els.edgeLayer, {agents: model.agents, edges,
      selectedNode: state.selectedNodeId, selectedEdge: state.selectedEdgeKey, authorityMode: model.authorityMode,
      networkNotice: model.authorityMode && !state.governance ? (state.governanceError ? '关系未读取' : '读取制度关系中') : ''});
  }

  function renderInspector(model) {
    els.inspector.hidden = false;
    if (state.selectedEdgeKey) {
      const bundle = model.allBundles.find(b => b.key === state.selectedEdgeKey);
      if (bundle) {
        if (model.authorityMode) {
          els.inspector.innerHTML = window.InstitutionGovernance.renderEdge(bundle,
            translateEndpoint(bundle.from, model.agentMap), translateEndpoint(bundle.to, model.agentMap), escapeAttr);
          return;
        }
        renderEdgeInspector(bundle, model);
        return;
      }
      state.selectedEdgeKey = null;
    }

    if (state.selectedNodeId) {
      renderNodeInspector(state.selectedNodeId, model);
      return;
    }

    els.inspector.hidden = true;
    els.inspector.replaceChildren();
  }

  function renderEdgeInspector(bundle, model) {
    const fromName = translateEndpoint(bundle.from, model.agentMap);
    const toName = translateEndpoint(bundle.to, model.agentMap);
    const typeLabel = TYPE_META[bundle.type].label;
    const ticks = bundle.records.map((r) => r.tick).filter((t) => t !== undefined && t !== null);
    const latestTick = ticks.length ? Math.max.apply(null, ticks) : null;

    let vouchersHtml = '';
    if (state.showVouchers) {
      const items = bundle.records.slice().reverse().map((rec) => {
        const dayStr = Number.isFinite(rec.tick) ? `第${rec.tick}日` : '近期';
        const text = translateNarrative(rec.label) || `${fromName} → ${toName}（${typeLabel}）`;
        return `<div class="voucher-card">
          <div class="voucher-head">${escapeHtml(dayStr)} ·${escapeHtml(typeLabel)}凭据</div>
          <div>${escapeHtml(text)}</div>
        </div>`;
      }).join('');
      vouchersHtml = `<div class="voucher-list" data-role="voucher-list">${items}</div>`;
    }

    els.inspector.innerHTML = `
      <div class="panel-box" data-inspector-mode="edge">
        <div class="panel-title">有向往来汇总</div>
        <div class="kv-row"><span>发出方</span><strong>${escapeHtml(fromName)}</strong></div>
        <div class="kv-row"><span>接收方</span><strong>${escapeHtml(toName)}</strong></div>
        <div class="kv-row"><span>往来类别</span><strong>${escapeHtml(typeLabel)}</strong></div>
        <div class="kv-row"><span>近期频次</span><strong>共 ${bundle.records.length} 条记录</strong></div>
        ${latestTick !== null ? `<div class="kv-row"><span>最近发生</span><strong>第${latestTick}日</strong></div>` : ''} <div style="display:flex;gap:6px;flex-wrap:wrap;margin-top:4px;"> <button type="button" class="cmd-btn" data-action="toggle-vouchers"> ${state.showVouchers ? '收起近期凭据原文' : `展开近期凭据(${bundle.records.length})`}
          </button>
          <button type="button" class="cmd-btn" data-action="select-node" data-node-id="${escapeAttr(bundle.from)}">查发出方</button>
          <button type="button" class="cmd-btn" data-action="select-node" data-node-id="${escapeAttr(bundle.to)}">查接收方</button>
          <button type="button" class="cmd-btn" data-action="clear-selection">返回总览</button>
        </div>
        ${vouchersHtml}
      </div>
    `;
  }

  function renderNodeInspector(nodeId, model) {
    const registered = model.agentMap.get(nodeId);
    const name = translateEndpoint(nodeId, model.agentMap);
    const st = model.nodeStats.get(nodeId) || { out: 0, in: 0, total: 0 };

    const related = model.allBundles.filter((b) => {
      if (state.activeType !== 'all' && b.type !== state.activeType) return false;
      if (state.activeDir === 'out') return b.from === nodeId;
      if (state.activeDir === 'in') return b.to === nodeId;
      return b.from === nodeId || b.to === nodeId;
    });

    const relItems = related.length > 0
      ? related.map((b) => {
        const isOut = b.from === nodeId;
        const peerId = isOut ? b.to : b.from;
        const peerName = translateEndpoint(peerId, model.agentMap);
        const dirTag = model.authorityMode ? (isOut ? '指向 →' : '来自 ←') : (isOut ? '发出 →' : '← 收到');
        const descriptor = model.authorityMode ? b.typeName : TYPE_META[b.type].label+' ×'+b.records.length;
        return `<li>
          <button type="button" class="rel-item" data-action="select-edge" data-edge-key="${escapeAttr(b.key)}">
            <span>${dirTag} <strong>${escapeHtml(peerName)}</strong></span>
            <span>${escapeHtml(descriptor)}</span>
          </button>
        </li>`;
      }).join('')
      : '<li class="node-sub">' + (model.authorityMode
        ? (state.governanceError ? '制度关系暂时无法读取。' : !state.governance ? '正在读取制度关系。' : '当前方向没有登记有效关系。')
        : '当前筛选条件下无近期往来记录。') + '</li>';

    const openArchiveBtn = registered
      ? `<button type="button" class="cmd-btn" data-action="open-agent" data-agent-id="${escapeAttr(nodeId)}">查阅主体档案</button>`
      : '';

    els.inspector.innerHTML = `
      <div class="panel-box" data-inspector-mode="node" data-current-node="${escapeAttr(nodeId)}">
        <div class="panel-title">${escapeHtml(name)}</div>
        <div class="kv-row"><span>所属系统</span><strong>${escapeHtml(registered ? registered.group : '系统外相关方')}</strong></div>
        <div class="kv-row"><span>当前状态</span><strong>${escapeHtml(registered ? (registered.stateLabel || '正常') : '外部端点')}</strong></div>
        ${registered && state.governance ? window.InstitutionGovernance.renderOffice(state.governance, nodeId, escapeAttr) : ''}
        <div class="kv-row"><span>近期收发</span><strong>发出 ${st.out} · 收到 ${st.in}</strong></div>
        <div style="display:flex;gap:6px;flex-wrap:wrap;margin-top:4px;">
          ${openArchiveBtn}
          <button type="button" class="cmd-btn" data-action="clear-selection">清除焦点</button>
        </div>
      </div>
      <div class="panel-box">
        <div class="panel-title">${model.authorityMode ? '制度关系（点击查依据）' : '近期往来对手方汇总（点击查凭据）'}</div>
        <ul class="rel-list">${relItems}</ul>
      </div>
    `;
  }

  function renderAll(onlyEdges) {
    const active = document.activeElement;
    const key = active?.closest('[data-view="institutions-graph"]')
      ? [...active.attributes].filter(a => a.name.startsWith('data-')).map(a => '['+a.name+'="'+CSS.escape(a.value)+'"]').join('') : '';
    const model = computeModel();
    if (!onlyEdges) {
      renderTopControls(model);
      renderInspector(model);
    }
    renderEdges(model);
    if (key && !active.isConnected) {
      document.querySelector('[data-view="institutions-graph"] '+key)?.focus({preventScroll:true});
    }
  }

  function escapeHtml(str) {
    return String(str === undefined || str === null ? '' : str)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function escapeAttr(str) {
    return escapeHtml(str).replace(/'/g, '&#39;');
  }

  document.addEventListener('click', (e) => {
    if (!e.target.closest('[data-view="institutions-graph"]')) return;
    const typeBtn = e.target.closest('[data-type]');
    if (typeBtn) {
      state.activeType = typeBtn.getAttribute('data-type');
      if (state.activeType === 'authority' && state.governanceError) refreshGovernance(state.vm?.sessionId);
      state.selectedEdgeKey = null; state.showVouchers = false;
      renderAll(false);
      return;
    }

    const dirBtn = e.target.closest('[data-dir]');
    if (dirBtn) {
      state.activeDir = dirBtn.getAttribute('data-dir');
      renderAll(false);
      return;
    }

    const nodeBtn = e.target.closest('[data-diagram-node]');
    if (nodeBtn) {
      const id = nodeBtn.dataset.diagramNode;
      state.selectedEdgeKey = null;
      state.showVouchers = false;
      state.selectedNodeId = state.selectedNodeId === id ? null : id;
      state.activeDir = 'all';
      renderAll(false);
      return;
    }

    const edgeEl = e.target.closest('[data-edge-key], [data-diagram-edge]');
    if (edgeEl) {
      state.selectedEdgeKey = edgeEl.dataset.diagramEdge || edgeEl.dataset.edgeKey;
      state.selectedNodeId = null;
      state.showVouchers = false;
      renderAll(false);
      return;
    }

    const actEl = e.target.closest('[data-action]');
    if (!actEl) return;
    const act = actEl.getAttribute('data-action');

    if (act === 'toggle-vouchers') {
      state.showVouchers = !state.showVouchers;
      renderAll(false);
    } else if (act === 'select-edge') {
      state.selectedEdgeKey = actEl.getAttribute('data-edge-key');
      state.showVouchers = false;
      renderAll(false);
    } else if (act === 'select-node') {
      state.selectedNodeId = actEl.getAttribute('data-node-id');
      state.activeDir = 'all';
      state.selectedEdgeKey = null;
      state.showVouchers = false;
      renderAll(false);
    } else if (act === 'clear-selection') {
      state.selectedNodeId = null;
      state.selectedEdgeKey = null;
      state.showVouchers = false;
      renderAll(false);
    } else if (act === 'open-agent') {
      const agentId = actEl.getAttribute('data-agent-id');
      if (agentId && window.GameUI && typeof window.GameUI.open === 'function') {
        window.GameUI.open('agent', agentId);
      }
    }
  });

  document.addEventListener('keydown', (e) => {
    if (document.querySelector('dialog[open]')) return;
    if (e.key === 'Escape' && (state.selectedNodeId || state.selectedEdgeKey)) {
      state.selectedNodeId = null; state.selectedEdgeKey = null; state.showVouchers = false;
      renderAll(false);
    } else if ((e.key === 'Enter' || e.key === ' ') && e.target.matches('[data-diagram-node], [data-diagram-edge]')) {
      e.preventDefault();
      e.target.dispatchEvent(new MouseEvent('click', {bubbles:true}));
    }
  });

  window.addEventListener('resize', () => renderAll(true));

  let networkRequest = 0, networkPending = false, targetSession = null, networkHash = '';
  async function refreshGovernance(session) {
    if (!session) return;
    targetSession = session;
    networkRequest++;
    if (networkPending) return;
    networkPending = true;
    try {
      let read;
      do {
        read = networkRequest;
        const requestedSession = targetSession;
        try {
          const response = await fetch('/api/governance', {cache: 'no-store'});
          if (!response.ok) throw Error('governance');
          const network = await response.json();
          if (network.session_id !== requestedSession || targetSession !== requestedSession) continue;
          const signature = JSON.stringify([network.organizations, network.offices, network.persons, network.edges]);
          if (signature !== networkHash || state.governanceError) {
            networkHash = signature;
            state.governance = window.InstitutionGovernance.project(network);
            state.governanceError = false;
            renderAll(false);
          }
        } catch {
          if (targetSession === requestedSession) {
            state.governance = null;
            state.governanceError = true;
            renderAll(false);
          }
        }
      } while (read !== networkRequest);
    } finally {
      networkPending = false;
    }
  }

  window.addEventListener('game-state', (ev) => {
    const detail = ev.detail;
    if (detail?.session_id && state.vm?.sessionId && detail.session_id !== state.vm.sessionId) {
      state.selectedNodeId = null; state.selectedEdgeKey = null; state.showVouchers = false;
      state.activeDir = 'all'; state.activeType = 'all';
      state.governance = null; state.governanceError = false; networkHash = '';
    }
    state.rawLinks = Array.isArray(detail?.snapshot?.message_links) ? detail.snapshot.message_links : [];
    refreshGovernance(detail?.session_id);
  });

  function init() {
    setupBackLink();
    if (window.GameUI && typeof window.GameUI.subscribe === 'function') {
      window.GameUI.subscribe((vm) => {
        state.vm = vm || null;
        const nextHash = buildDataHash();
        if (nextHash !== state.lastDataHash) {
          state.lastDataHash = nextHash;
          renderAll(false);
        } else {
          renderClock();
        }
      });
    } else {
      renderAll(false);
    }
  }

  init();
})();
