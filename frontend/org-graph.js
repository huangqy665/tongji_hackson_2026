(function (global) {
  'use strict';

  const STYLE_ID = 'gd-org-graph-scoped-style';
  const DELEGATE_FLAG = '__gdOrgGraphDelegated';

  function esc(val) {
    if (val === null || val === undefined) return '';
    return String(val)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  function escAttr(val) {
    return esc(val);
  }

  function getScopedCss() {
    return `
.gd-network {
  --gd-bg: var(--detail-bg, #f4f4f4);
  --gd-ink: var(--detail-ink, #161616);
  --gd-muted: var(--detail-muted, #525252);
  --gd-line: var(--detail-line, #c6c6c6);
  --gd-accent: var(--detail-accent, #0f62fe);
  --gd-field: var(--detail-field, #ffffff);
  --gd-accent-soft: color-mix(in srgb, var(--gd-accent) 12%, transparent);
  --gd-accent-border: color-mix(in srgb, var(--gd-accent) 45%, var(--gd-line));
  --gd-field-alt: color-mix(in srgb, var(--gd-field) 82%, var(--gd-bg));
  --gd-ok: #198038;
  --gd-warn: #b28600;

  box-sizing: border-box;
  width: 100%;
  background: var(--gd-bg);
  color: var(--gd-ink);
  border: 1px solid var(--gd-line);
  font-family: "IBM Plex Sans", "PingFang SC", "Noto Sans CJK SC", "Microsoft YaHei", -apple-system, BlinkMacSystemFont, sans-serif;
  line-height: 1.45;
  overflow-x: clip;
}

.gd-network *,
.gd-network *::before,
.gd-network *::after {
  box-sizing: border-box;
}

.gd-network button {
  font-family: inherit;
  color: inherit;
  background: transparent;
  border: 0;
  padding: 0;
  margin: 0;
  cursor: pointer;
  touch-action: manipulation;
}

.gd-network button:focus-visible {
  outline: 2px solid var(--gd-accent);
  outline-offset: 2px;
  z-index: 4;
}

.gd-network .gd-header {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 10px 16px;
  padding: 12px 14px;
  background: var(--gd-field);
  border-bottom: 1px solid var(--gd-line);
}

.gd-network .gd-title-group {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  gap: 8px 12px;
  min-width: 0;
}

.gd-network .gd-title {
  margin: 0;
  font-size: 0.9375rem;
  font-weight: 600;
  letter-spacing: 0.01em;
  color: var(--gd-ink);
}

.gd-network .gd-subtitle {
  margin: 0;
  font-size: 0.75rem;
  color: var(--gd-muted);
  font-variant-numeric: tabular-nums;
}

.gd-network .gd-metrics {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
}

.gd-network .gd-pill {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  min-height: 28px;
  padding: 2px 8px;
  font-size: 0.75rem;
  font-variant-numeric: tabular-nums;
  color: var(--gd-ink);
  background: var(--gd-bg);
  border: 1px solid var(--gd-line);
}

.gd-network .gd-legend {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px 16px;
  padding: 10px 14px;
  background: var(--gd-field-alt);
  border-bottom: 1px solid var(--gd-line);
  font-size: 0.75rem;
  color: var(--gd-muted);
}

.gd-network .gd-legend-item {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-height: 24px;
  white-space: nowrap;
}

.gd-network .gd-legend-line {
  display: inline-block;
  width: 22px;
  height: 2px;
  background: var(--gd-accent);
  position: relative;
}

.gd-network .gd-legend-line::after {
  content: "";
  position: absolute;
  right: -1px;
  top: -3px;
  border-style: solid;
  border-width: 4px 0 4px 6px;
  border-color: transparent transparent transparent var(--gd-accent);
}

.gd-network .gd-legend-line--multi {
  height: 3px;
}

.gd-network .gd-legend-dot {
  width: 8px;
  height: 8px;
  border-radius: 50%;
  background: var(--gd-ok);
  flex-shrink: 0;
}

.gd-network .gd-legend-dot--idle {
  background: var(--gd-muted);
}

.gd-network .gd-bipartite-wrap {
  padding: 14px 12px;
}

.gd-network .gd-col-headers {
  display: grid;
  grid-template-columns: minmax(0, 1fr) 76px minmax(0, 1fr);
  align-items: center;
  gap: 6px;
  margin-bottom: 8px;
  font-size: 0.75rem;
  font-weight: 600;
  color: var(--gd-muted);
}

.gd-network .gd-col-head-left {
  text-align: left;
}

.gd-network .gd-col-head-mid {
  text-align: center;
  font-size: 0.6875rem;
  letter-spacing: 0.04em;
}

.gd-network .gd-col-head-right {
  text-align: right;
}

.gd-network .gd-stage {
  display: grid;
  grid-template-columns: minmax(0, 1fr) 76px minmax(0, 1fr);
  align-items: stretch;
  gap: 6px;
  width: 100%;
}

.gd-network .gd-col {
  display: flex;
  flex-direction: column;
  justify-content: space-between;
  gap: 10px;
  min-width: 0;
}

.gd-network .gd-col:has(> .gd-node-btn:only-child) {
  justify-content: center;
}

.gd-network .gd-node-btn {
  display: flex;
  flex-direction: column;
  justify-content: center;
  gap: 2px;
  width: 100%;
  min-height: 54px;
  padding: 7px 9px;
  text-align: left;
  background: var(--gd-field);
  border: 1px solid var(--gd-line);
  border-left: 3px solid var(--gd-accent);
  transition: background-color 0.14s ease, border-color 0.14s ease;
}

.gd-network .gd-col-right .gd-node-btn {
  text-align: right;
  border-left-width: 1px;
  border-right: 3px solid var(--gd-accent);
}

.gd-network .gd-node-btn:hover {
  background: var(--gd-accent-soft);
  border-color: var(--gd-accent);
}

.gd-network .gd-node-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  min-width: 0;
}

.gd-network .gd-col-right .gd-node-top {
  flex-direction: row-reverse;
}

.gd-network .gd-node-name {
  font-size: 0.8125rem;
  font-weight: 600;
  color: var(--gd-ink);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.gd-network .gd-node-inspect {
  flex-shrink: 0;
  font-size: 0.6875rem;
  font-weight: 500;
  color: var(--gd-accent);
  padding: 1px 5px;
  border: 1px solid var(--gd-accent-border);
  background: var(--gd-field);
}

.gd-network .gd-node-meta {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 0.6875rem;
  color: var(--gd-muted);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.gd-network .gd-col-right .gd-node-meta {
  justify-content: flex-end;
}

.gd-network .gd-status-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  flex-shrink: 0;
  background: var(--gd-ok);
}

.gd-network .gd-status-dot--inactive {
  background: var(--gd-muted);
}

.gd-network .gd-svg-box {
  position: relative;
  min-width: 0;
  width: 100%;
  height: 100%;
}

.gd-network .gd-svg {
  display: block;
  width: 100%;
  height: 100%;
  overflow: visible;
}

.gd-network .gd-edge-path {
  fill: none;
  stroke: var(--gd-accent);
  stroke-width: 2;
  opacity: 0.85;
  transition: opacity 0.14s ease, stroke-width 0.14s ease;
}

.gd-network .gd-edge-path--multi {
  stroke-width: 3;
}

.gd-network .gd-edge-badge-bg {
  fill: var(--gd-field);
  stroke: var(--gd-accent);
  stroke-width: 1.25;
}

.gd-network .gd-edge-badge-text {
  fill: var(--gd-ink);
  font-size: 11px;
  font-weight: 600;
  text-anchor: middle;
  dominant-baseline: central;
  font-variant-numeric: tabular-nums;
}

.gd-network[data-gd-selected] .gd-edge-path {
  opacity: 0.22;
}

.gd-network[data-gd-selected] .gd-edge-path[data-gd-active-edge="1"] {
  opacity: 1;
  stroke-width: 3;
}

.gd-network[data-gd-selected] .gd-node-btn {
  opacity: 0.55;
}

.gd-network[data-gd-selected] .gd-node-btn[data-gd-active-node="1"] {
  opacity: 1;
  background: var(--gd-accent-soft);
  border-color: var(--gd-accent);
}

.gd-network .gd-stream {
  border-top: 1px solid var(--gd-line);
  background: var(--gd-field);
  padding: 12px 14px;
}

.gd-network .gd-stream-title {
  margin: 0 0 8px 0;
  font-size: 0.75rem;
  font-weight: 600;
  color: var(--gd-muted);
  text-transform: none;
}

.gd-network .gd-edge-list {
  list-style: none;
  margin: 0;
  padding: 0;
  display: grid;
  grid-template-columns: 1fr;
  gap: 8px;
}

.gd-network .gd-edge-card {
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding: 9px 10px;
  background: var(--gd-bg);
  border: 1px solid var(--gd-line);
}

.gd-network .gd-edge-route {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  font-size: 0.8125rem;
}

.gd-network .gd-inline-agent {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  min-height: 32px;
  padding: 2px 8px;
  font-size: 0.75rem;
  font-weight: 600;
  color: var(--gd-ink);
  background: var(--gd-field);
  border: 1px solid var(--gd-line);
}

.gd-network .gd-inline-agent:hover {
  border-color: var(--gd-accent);
  color: var(--gd-accent);
}

.gd-network .gd-arrow-tag {
  font-size: 0.75rem;
  font-weight: 600;
  color: var(--gd-accent);
}

.gd-network .gd-count-tag {
  margin-left: auto;
  font-size: 0.6875rem;
  font-variant-numeric: tabular-nums;
  padding: 2px 6px;
  background: var(--gd-accent-soft);
  color: var(--gd-accent);
  border: 1px solid var(--gd-accent-border);
}

.gd-network .gd-edge-detail {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  justify-content: space-between;
  gap: 4px 12px;
  font-size: 0.75rem;
  color: var(--gd-ink);
}

.gd-network .gd-edge-meta {
  font-size: 0.6875rem;
  color: var(--gd-muted);
  font-variant-numeric: tabular-nums;
}

.gd-network .gd-empty {
  padding: 16px 14px;
  background: var(--gd-field);
}

.gd-network .gd-empty-box {
  padding: 14px;
  background: var(--gd-bg);
  border: 1px solid var(--gd-line);
  margin-bottom: 14px;
}

.gd-network .gd-empty-heading {
  margin: 0 0 6px 0;
  font-size: 0.875rem;
  font-weight: 600;
  color: var(--gd-ink);
}

.gd-network .gd-empty-desc {
  margin: 0;
  font-size: 0.8125rem;
  color: var(--gd-muted);
}

.gd-network .gd-state-grid {
  display: grid;
  grid-template-columns: 1fr;
  gap: 8px;
}

.gd-network .gd-state-btn {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  width: 100%;
  min-height: 44px;
  padding: 8px 10px;
  text-align: left;
  background: var(--gd-bg);
  border: 1px solid var(--gd-line);
}

.gd-network .gd-state-btn:hover {
  border-color: var(--gd-accent);
  background: var(--gd-accent-soft);
}

.gd-network .gd-state-main {
  display: flex;
  flex-direction: column;
  gap: 2px;
  min-width: 0;
}

.gd-network .gd-state-name {
  font-size: 0.8125rem;
  font-weight: 600;
  color: var(--gd-ink);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.gd-network .gd-state-sub {
  font-size: 0.75rem;
  color: var(--gd-muted);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.gd-network .gd-state-right {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  flex-shrink: 0;
  font-size: 0.75rem;
  color: var(--gd-muted);
}

@media (min-width: 768px) {
  .gd-network .gd-bipartite-wrap {
    padding: 16px 20px;
  }

  .gd-network .gd-col-headers,
  .gd-network .gd-stage {
    grid-template-columns: minmax(0, 280px) minmax(140px, 1fr) minmax(0, 280px);
    gap: 16px;
  }

  .gd-network .gd-edge-list {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }

  .gd-network .gd-state-grid {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}

@media (min-width: 1200px) {
  .gd-network .gd-col-headers,
  .gd-network .gd-stage {
    grid-template-columns: minmax(0, 320px) minmax(220px, 1fr) minmax(0, 320px);
    gap: 20px;
  }

  .gd-network .gd-state-grid {
    grid-template-columns: repeat(3, minmax(0, 1fr));
  }
}
`.trim();
  }

  function ensureStyleInjected() {
    if (typeof document === 'undefined' || !document.head) return;
    if (document.getElementById(STYLE_ID)) return;
    const styleEl = document.createElement('style');
    styleEl.id = STYLE_ID;
    styleEl.setAttribute('data-gd-scoped', 'true');
    styleEl.textContent = getScopedCss();
    document.head.appendChild(styleEl);
  }

  function applySelectionHighlight(root, agentId) {
    if (!root) return;
    const targetId = agentId ? String(agentId) : '';
    const current = root.getAttribute('data-gd-selected') || '';
    const next = current === targetId ? '' : targetId;

    if (!next) {
      root.removeAttribute('data-gd-selected');
      root.querySelectorAll('[data-gd-active-edge]').forEach((el) => el.removeAttribute('data-gd-active-edge'));
      root.querySelectorAll('[data-gd-active-node]').forEach((el) => el.removeAttribute('data-gd-active-node'));
      return;
    }

    root.setAttribute('data-gd-selected', next);

    const activeNeighbors = new Set([next]);
    root.querySelectorAll('.gd-edge-path[data-gd-from][data-gd-to]').forEach((pathEl) => {
      const f = pathEl.getAttribute('data-gd-from');
      const t = pathEl.getAttribute('data-gd-to');
      if (f === next || t === next) {
        pathEl.setAttribute('data-gd-active-edge', '1');
        activeNeighbors.add(f);
        activeNeighbors.add(t);
      } else {
        pathEl.removeAttribute('data-gd-active-edge');
      }
    });

    root.querySelectorAll('.gd-node-btn[data-gd-id]').forEach((btn) => {
      const bid = btn.getAttribute('data-gd-id');
      if (activeNeighbors.has(bid)) {
        btn.setAttribute('data-gd-active-node', '1');
      } else {
        btn.removeAttribute('data-gd-active-node');
      }
    });
  }

  function ensureDelegationBound() {
    if (typeof document === 'undefined') return;
    if (global.GameOrgGraph && global.GameOrgGraph[DELEGATE_FLAG]) return;

    document.addEventListener('click', (event) => {
      const target = event.target && event.target.closest
        ? event.target.closest('button[data-gd-to="agent"][data-gd-id]')
        : null;
      if (!target) return;

      const agentId = target.getAttribute('data-gd-id');
      const root = target.closest ? target.closest('.gd-network') : null;
      if (root && agentId) {
        applySelectionHighlight(root, agentId);
      }
    });

    if (global.GameOrgGraph) {
      global.GameOrgGraph[DELEGATE_FLAG] = true;
    }
  }

  function normalizeAgents(agents, namesFn) {
    const list = Array.isArray(agents) ? agents : [];
    const map = new Map();

    list.forEach((raw) => {
      if (!raw || raw.id === null || raw.id === undefined) return;
      const id = String(raw.id);
      map.set(id, {
        id,
        rawName: raw.name != null ? String(raw.name) : '',
        group: raw.group != null ? String(raw.group) : '',
        active: Boolean(raw.active),
        stateLabel: raw.stateLabel != null ? String(raw.stateLabel) : ''
      });
    });

    const resolveName = (id) => {
      const sid = String(id ?? '');
      if (typeof namesFn === 'function') {
        try {
          const out = namesFn(sid);
          if (out !== null && out !== undefined && String(out).trim() !== '') {
            return String(out).trim();
          }
        } catch (_) {
          // Ignore external resolver errors and fall back cleanly
        }
      }
      const entry = map.get(sid);
      if (entry && entry.rawName.trim() !== '') return entry.rawName.trim();
      return sid;
    };

    const normalized = Array.from(map.values()).map((item) => ({
      id: item.id,
      name: resolveName(item.id),
      group: item.group.trim(),
      active: item.active,
      stateLabel: item.stateLabel.trim()
    }));

    return { list: normalized, map, resolveName };
  }

  function normalizeLinks(links, seqOffset = 0) {
    const rawList = Array.isArray(links) ? links : [];
    const valid = [];

    rawList.forEach((item, idx) => {
      if (!item || item.from === null || item.from === undefined || item.to === null || item.to === undefined) {
        return;
      }
      const from = String(item.from).trim();
      const to = String(item.to).trim();
      if (!from || !to) return;

      const tickNum = Number(item.tick);
      valid.push({
        from,
        to,
        label: item.label != null ? String(item.label).trim() : '',
        link_type: item.link_type != null ? String(item.link_type).trim() : '',
        tick: item.tick !== undefined && item.tick !== null ? item.tick : '',
        hasNumericTick: Number.isFinite(tickNum),
        numericTick: Number.isFinite(tickNum) ? tickNum : -Infinity,
        order: seqOffset + idx
      });
    });

    return valid;
  }

  function isNewerMessage(candidate, current) {
    if (!current) return true;
    if (candidate.hasNumericTick && current.hasNumericTick) {
      if (candidate.numericTick !== current.numericTick) {
        return candidate.numericTick > current.numericTick;
      }
    }
    return candidate.order >= current.order;
  }

  function mergePairLinks(validLinks) {
    const pairMap = new Map();

    validLinks.forEach((msg) => {
      const key = `${msg.from}\u0000${msg.to}`;
      let pair = pairMap.get(key);
      if (!pair) {
        pair = {
          key,
          from: msg.from,
          to: msg.to,
          count: 0,
          latest: msg,
          labels: [],
          linkTypes: []
        };
        pairMap.set(key, pair);
      }

      pair.count += 1;
      if (isNewerMessage(msg, pair.latest)) {
        pair.latest = msg;
      }
      if (msg.label && !pair.labels.includes(msg.label)) {
        pair.labels.push(msg.label);
      }
      if (msg.link_type && !pair.linkTypes.includes(msg.link_type)) {
        pair.linkTypes.push(msg.link_type);
      }
    });

    return Array.from(pairMap.values()).sort((a, b) => {
      if (isNewerMessage(a.latest, b.latest) && !isNewerMessage(b.latest, a.latest)) return -1;
      if (isNewerMessage(b.latest, a.latest) && !isNewerMessage(a.latest, b.latest)) return 1;
      return b.count - a.count;
    });
  }

  function renderLegend() {
    return `
      <div class="gd-legend" role="note" aria-label="图例说明">
        <span class="gd-legend-item">
          <span class="gd-legend-line" aria-hidden="true"></span>
          <span>单条往来（经办 → 送达）</span>
        </span>
        <span class="gd-legend-item">
          <span class="gd-legend-line gd-legend-line--multi" aria-hidden="true"></span>
          <span>同一方向的多次往来</span>
        </span>
        <span class="gd-legend-item">
          <span class="gd-legend-dot" aria-hidden="true"></span>
          <span>活跃主体</span>
        </span>
        <span class="gd-legend-item">
          <span class="gd-legend-dot gd-legend-dot--idle" aria-hidden="true"></span>
          <span>未启用</span>
        </span>
        <span class="gd-legend-item">
          <span>选择主体查阅档案</span>
        </span>
      </div>
    `.trim();
  }

  function renderAgentNodeButton(agent, roleLabel) {
    const safeId = escAttr(agent.id);
    const safeName = esc(agent.name);
    const metaParts = [];
    if (agent.group) metaParts.push(esc(agent.group));
    if (agent.stateLabel) metaParts.push(esc(agent.stateLabel));
    if (!metaParts.length) metaParts.push(agent.active ? '运行中' : '未激活');

    return `
      <button
        type="button"
        class="gd-node-btn"
        data-gd-to="agent"
        data-gd-id="${safeId}"
        aria-label="${escAttr(`${roleLabel}：${agent.name}，查看详情`)}"
      >
        <span class="gd-node-top">
          <span class="gd-node-name">${safeName}</span>
          <span class="gd-node-inspect">详情</span>
        </span>
        <span class="gd-node-meta">
          <span class="gd-status-dot ${agent.active ? '' : 'gd-status-dot--inactive'}" aria-hidden="true"></span>
          <span>${metaParts.join(' · ')}</span>
        </span>
      </button>
    `.trim();
  }

  function renderEmptyState(agentList) {
    const activeCount = agentList.filter((a) => a.active).length;
    const totalCount = agentList.length;

    return `
      <div class="gd-empty" data-gd-empty="true">
        <div class="gd-empty-box">
          <p class="gd-empty-heading">暂无已发送的机构间消息连线</p>
          <p class="gd-empty-desc">
            已启用 <strong>${activeCount}</strong> 个主体，共登记 <strong>${totalCount}</strong> 个。首批公文或资金往来送达后，这里将显示经办与接收双方。
          </p>
        </div>

      </div>
    `.trim();
  }

  function renderBipartiteGraph(pairs, agentMap, resolveName) {
    const senderIds = [];
    const receiverIds = [];
    const senderOutCount = new Map();
    const receiverInCount = new Map();

    pairs.forEach((p) => {
      if (!senderOutCount.has(p.from)) senderIds.push(p.from);
      senderOutCount.set(p.from, (senderOutCount.get(p.from) || 0) + p.count);

      if (!receiverInCount.has(p.to)) receiverIds.push(p.to);
      receiverInCount.set(p.to, (receiverInCount.get(p.to) || 0) + p.count);
    });

    senderIds.sort((a, b) => {
      const cDiff = (senderOutCount.get(b) || 0) - (senderOutCount.get(a) || 0);
      if (cDiff !== 0) return cDiff;
      return resolveName(a).localeCompare(resolveName(b), 'zh-Hans-CN');
    });

    receiverIds.sort((a, b) => {
      const cDiff = (receiverInCount.get(b) || 0) - (receiverInCount.get(a) || 0);
      if (cDiff !== 0) return cDiff;
      return resolveName(a).localeCompare(resolveName(b), 'zh-Hans-CN');
    });

    const buildAgentMeta = (id) => {
      const known = agentMap.get(id);
      return {
        id,
        name: resolveName(id),
        group: known ? known.group : '',
        active: known ? known.active : true,
        stateLabel: known ? known.stateLabel : id === 'player_leader' ? '玩家' : '往来账户'
      };
    };

    const senders = senderIds.map(buildAgentMeta);
    const receivers = receiverIds.map(buildAgentMeta);

    const rowHeight = 64;
    const padY = 8;
    const rowsCount = Math.max(senders.length, receivers.length, 1);
    const svgHeight = Math.max(88, rowsCount * rowHeight + padY * 2);
    const svgWidth = 240;

    const getCenterY = (index, total) => {
      if (total <= 1) return svgHeight / 2;
      const usable = svgHeight - padY * 2 - 44;
      return padY + 22 + (index / (total - 1)) * Math.max(usable, 1);
    };

    const senderY = new Map();
    senders.forEach((s, idx) => {
      senderY.set(s.id, getCenterY(idx, senders.length));
    });

    const receiverY = new Map();
    receivers.forEach((r, idx) => {
      receiverY.set(r.id, getCenterY(idx, receivers.length));
    });

    const svgElements = pairs.map((pair, idx) => {
      const y1 = senderY.get(pair.from) ?? svgHeight / 2;
      const y2 = receiverY.get(pair.to) ?? svgHeight / 2;
      const x1 = 2;
      const x2 = svgWidth - 8;
      const midX = svgWidth / 2;
      const dy = y2 - y1;
      const curveOffset = Math.min(36, Math.max(14, Math.abs(dy) * 0.25 + ((idx % 3) - 1) * 6));
      const c1x = midX - curveOffset;
      const c2x = midX + curveOffset;
      const d = `M ${x1.toFixed(1)} ${y1.toFixed(1)} C ${c1x.toFixed(1)} ${y1.toFixed(1)}, ${c2x.toFixed(1)} ${y2.toFixed(1)}, ${x2.toFixed(1)} ${y2.toFixed(1)}`;

      const midY = (y1 + y2) / 2;
      const badgeLabel = pair.count > 1 ? `${pair.count}条` : '1条';
      const titleText = `${resolveName(pair.from)} → ${resolveName(pair.to)}（${pair.count}条）${pair.latest.label ? `：${pair.latest.label}` : ''}`;

      return `
        <g class="gd-edge-group" data-gd-from="${escAttr(pair.from)}" data-gd-to-id="${escAttr(pair.to)}">
          <title>${esc(titleText)}</title>
          <path
            class="gd-edge-path ${pair.count > 1 ? 'gd-edge-path--multi' : ''}"
            data-gd-from="${escAttr(pair.from)}"
            data-gd-to="${escAttr(pair.to)}"
            d="${d}"
            marker-end="url(#gd-arrow-head)"
          />
          <rect
            class="gd-edge-badge-bg"
            x="${(midX - 16).toFixed(1)}"
            y="${(midY - 9).toFixed(1)}"
            width="32"
            height="18"
            rx="2"
          />
          <text
            class="gd-edge-badge-text"
            x="${midX.toFixed(1)}"
            y="${midY.toFixed(1)}"
          >${esc(badgeLabel)}</text>
        </g>
      `.trim();
    });

    const svgHtml = `
      <svg
        class="gd-svg"
        viewBox="0 0 ${svgWidth} ${svgHeight}"
        preserveAspectRatio="none"
        role="img"
        aria-label="经办方至送达方有向消息连线图"
      >
        <defs>
          <marker
            id="gd-arrow-head"
            viewBox="0 0 10 10"
            refX="8"
            refY="5"
            markerWidth="6"
            markerHeight="6"
            orient="auto-start-reverse"
          >
            <path d="M 0 1.5 L 9 5 L 0 8.5 z" fill="var(--gd-accent)" />
          </marker>
        </defs>
        ${svgElements.join('\n')}
      </svg>
    `.trim();

    const streamItems = pairs
      .map((pair) => {
        const fromName = esc(resolveName(pair.from));
        const toName = esc(resolveName(pair.to));
        const latestLabel = pair.latest.label ? esc(pair.latest.label) : '无附加摘要';
        const typeText = pair.linkTypes.length ? `类型：${esc(pair.linkTypes.join(' / '))}` : '';
        const tickText =
          pair.latest.tick !== '' && pair.latest.tick !== undefined
            ? `最近办理于第 ${esc(pair.latest.tick)} 日`
            : '';
        const allLabelsText =
          pair.labels.length > 1
            ? `往来事项：${esc(pair.labels.join('、'))}`
            : '';

        const metaLine = [typeText, tickText, allLabelsText].filter(Boolean).join(' · ');

        return `
          <li class="gd-edge-card">
            <div class="gd-edge-route">
              <button
                type="button"
                class="gd-inline-agent"
                data-gd-to="agent"
                data-gd-id="${escAttr(pair.from)}"
                aria-label="${escAttr(`查看经办方 ${resolveName(pair.from)} 详情`)}"
              >${fromName}</button>
              <span class="gd-arrow-tag" aria-hidden="true">经办 → 送达</span>
              <button
                type="button"
                class="gd-inline-agent"
                data-gd-to="agent"
                data-gd-id="${escAttr(pair.to)}"
                aria-label="${escAttr(`查看送达方 ${resolveName(pair.to)} 详情`)}"
              >${toName}</button>
              <span class="gd-count-tag">${pair.count > 1 ? `已合并 ${pair.count} 条` : '1 条消息'}</span>
            </div>
            <div class="gd-edge-detail">
              <span><strong>最新往来：</strong>${latestLabel}</span>
              ${metaLine ? `<span class="gd-edge-meta">${metaLine}</span>` : ''}
            </div>
          </li>
        `.trim();
      })
      .join('');

    return `
      <div class="gd-bipartite-wrap">
        <div class="gd-col-headers">
          <span class="gd-col-head-left">经办方（${senders.length}）</span>
          <span class="gd-col-head-mid">有向流向</span>
          <span class="gd-col-head-right">送达方（${receivers.length}）</span>
        </div>

        <div class="gd-stage" style="min-height:${svgHeight}px;">
          <div class="gd-col gd-col-left" role="list" aria-label="经办方列表">
            ${senders.map((s) => renderAgentNodeButton(s, '经办方')).join('\n')}
          </div>

          <div class="gd-svg-box" style="height:${svgHeight}px;">
            ${svgHtml}
          </div>

          <div class="gd-col gd-col-right" role="list" aria-label="送达方列表">
            ${receivers.map((r) => renderAgentNodeButton(r, '送达方')).join('\n')}
          </div>
        </div>
      </div>

      <section class="gd-stream" aria-label="机构往来摘要与详情入口">
        <h4 class="gd-stream-title">最新机构往来明细（相同机构对已合并）</h4>
        <ul class="gd-edge-list">
          ${streamItems}
        </ul>
      </section>
    `.trim();
  }

  function render(agents, links, names) {
    ensureStyleInjected();
    ensureDelegationBound();

    const { list: agentList, map: agentMap, resolveName } = normalizeAgents(agents, names);
    const validLinks = normalizeLinks(links);
    const pairs = mergePairLinks(validLinks);

    const hasLinks = pairs.length > 0;
    const summaryHtml = `
      <div class="gd-metrics">
        <span class="gd-pill">近期消息 <strong>${validLinks.length}</strong> 条</span>
        <span class="gd-pill">合并通路 <strong>${pairs.length}</strong> 条</span>
        <span class="gd-pill">登记主体 <strong>${agentList.length}</strong> 个</span>
      </div>
    `.trim();

    const bodyHtml = hasLinks
      ? renderBipartiteGraph(pairs, agentMap, resolveName)
      : renderEmptyState(agentList);

    return `
      <section class="gd-network" aria-label="机构关系图">
        <header class="gd-header">
          <div class="gd-title-group">
            <h3 class="gd-title">机构关系图</h3>
            <p class="gd-subtitle">最近机构往来</p>
          </div>
          ${summaryHtml}
        </header>
        ${renderLegend()}
        ${bodyHtml}
      </section>
    `.trim();
  }

  global.GameOrgGraph = global.GameOrgGraph || {};
  global.GameOrgGraph.render = render;
  ensureDelegationBound();
})(typeof window !== 'undefined' ? window : globalThis);
