(function () {
  const TOPICS = {
    terrain: { label: "基础地形", numeric: false },
    population: { label: "人口", unit: "人", numeric: true, get: (r) => r?.population },
    satisfaction: { label: "满意度", unit: "分", numeric: true, get: (r) => r?.satisfaction },
    production: { label: "生产物资库存", unit: "单位", numeric: true, get: (r) => r?.inventory?.production_goods }
  };

  const isNum = (v) => typeof v === "number" && Number.isFinite(v);
  const fmt = (v) => (isNum(v) ? v.toLocaleString("zh-CN") : "读数未报");
  const getTopic = (t) => (TOPICS[t] ? t : "terrain");
  const getRegions = (vm) => (Array.isArray(vm?.regions) ? vm.regions.filter((r) => r && r.id) : []);

  function el(tag, cls, text) {
    const node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  function monitor({ host, onAtlas }) {
    host.classList.add("focus-monitor");
    host.hidden = true;
    const textEl = el("span", "focus-monitor__text");
    const btnAtlas = el("button", "focus-monitor__btn", "地图");
    btnAtlas.type = "button";
    let currentId = null;

    btnAtlas.addEventListener("click", () => {
      if (currentId && typeof onAtlas === "function") onAtlas(currentId);
    });
    host.replaceChildren(textEl, btnAtlas);

    return {
      update(vm, selectedId, topic) {
        const regions = getRegions(vm);
        const reg = regions.find((r) => r.id === selectedId);
        if (!reg) {
          currentId = null;
          host.hidden = true;
          return;
        }
        currentId = reg.id;
        const tKey = getTopic(topic);
        const spec = TOPICS[tKey];
        if (!spec.numeric) {
          textEl.textContent = `定位 · ${reg.name}`;
        } else {
          const val = spec.get(reg);
          const reading = isNum(val) ? `${fmt(val)} ${spec.unit}` : "读数未报";
          textEl.textContent = `${reg.name} · ${spec.label} ${reading}`;
        }
        host.hidden = false;
      }
    };
  }

  function atlas({ host, onOffice, onClear }) {
    host.classList.add("focus-atlas");
    host.hidden = true;

    const headEl = el("strong", "focus-atlas__name");
    const readingEl = el("span", "focus-atlas__reading");
    const cmpWrap = el("label", "focus-atlas__cmp-wrap");
    const cmpLabel = el("span", "focus-atlas__cmp-label", "对照地区");
    const selectEl = el("select", "focus-atlas__select");
    selectEl.setAttribute("aria-label", "对照地区");
    cmpWrap.append(cmpLabel, selectEl);
    const diffEl = el("span", "focus-atlas__diff");
    diffEl.setAttribute("aria-live", "polite");

    const actionsEl = el("div", "focus-atlas__actions");
    const btnOffice = el("button", "focus-atlas__btn is-primary", "属地机构");
    btnOffice.type = "button";
    const btnClear = el("button", "focus-atlas__btn", "取消选择");
    btnClear.type = "button";
    actionsEl.append(btnOffice, btnClear);

    host.replaceChildren(headEl, readingEl, cmpWrap, diffEl, actionsEl);

    let lastVm = null;
    let currentId = null;
    let currentTopic = "terrain";
    let compareId = null;

    selectEl.addEventListener("change", () => {
      compareId = selectEl.value;
      render();
    });
    btnOffice.addEventListener("click", () => {
      if (currentId && typeof onOffice === "function") onOffice(currentId);
    });
    btnClear.addEventListener("click", () => {
      if (typeof onClear === "function") onClear();
    });

    function render() {
      const regions = getRegions(lastVm);
      const reg = regions.find((r) => r.id === currentId);
      if (!reg) {
        host.hidden = true;
        return;
      }
      host.hidden = false;
      headEl.textContent = reg.name || reg.id;
      const spec = TOPICS[getTopic(currentTopic)];

      if (!spec.numeric) {
        readingEl.hidden = true;
        cmpWrap.hidden = true;
        diffEl.hidden = true;
        return;
      }

      const val = spec.get(reg);
      readingEl.hidden = false;
      readingEl.textContent = `${spec.label}：${isNum(val) ? `${fmt(val)}${spec.unit}` : "读数未报"}`;

      const others = regions.filter((r) => r.id !== reg.id);
      if (!others.length) {
        cmpWrap.hidden = true;
        diffEl.hidden = true;
        return;
      }

      cmpWrap.hidden = false;
      diffEl.hidden = false;
      if (!others.some((r) => r.id === compareId)) {
        compareId = others[0].id;
      }

      const hadFocus = document.activeElement === selectEl;
      const existingIds = Array.from(selectEl.options).map((o) => o.value);
      const nextIds = others.map((o) => o.id);
      if (existingIds.join(",") !== nextIds.join(",")) {
        selectEl.replaceChildren(
          ...others.map((o) => {
            const opt = el("option", "", o.name || o.id);
            opt.value = o.id;
            return opt;
          })
        );
      } else {
        others.forEach((o, i) => {
          const label = o.name || o.id;
          if (selectEl.options[i].textContent !== label) selectEl.options[i].textContent = label;
        });
      }
      selectEl.value = compareId;
      if (hadFocus) selectEl.focus({ preventScroll: true });

      const peer = others.find((r) => r.id === compareId) || others[0];
      const peerName = peer.name || peer.id;
      const peerVal = spec.get(peer);

      let comparison;
      if (!isNum(val) || !isNum(peerVal)) {
        comparison = !isNum(val) && !isNum(peerVal)
          ? `与${peerName}均读数未报`
          : !isNum(val) ? `${reg.name || reg.id}读数未报` : `${peerName}读数未报`;
      } else {
        const delta = val - peerVal;
        if (delta === 0) {
          comparison = "两区持平";
        } else {
          const dir = delta > 0 ? "高" : "低";
          comparison = `比${peerName}${dir} ${fmt(Math.abs(delta))} ${spec.unit}`;
        }
      }
      if (diffEl.textContent !== comparison) diffEl.textContent = comparison;
    }

    return {
      update(vm, selectedId, topic) {
        lastVm = vm;
        currentId = selectedId || null;
        currentTopic = topic || "terrain";
        render();
      }
    };
  }

  window.DistrictFocus = { monitor, atlas };
})();
