(function () {
      "use strict";

      const TERRAIN_W = 1586;
      const TERRAIN_H = 992;

      const ANCHORS = {
        industrial: { x: TERRAIN_W * 0.49, y: TERRAIN_H * 0.34, label: "工业区" },
        agricultural: { x: TERRAIN_W * 0.27, y: TERRAIN_H * 0.62, label: "农业区" },
        admin_commercial: { x: TERRAIN_W * 0.69, y: TERRAIN_H * 0.63, label: "行政商业区" }
      };

      const state = {channel:'map',topic:'terrain',zoomed:false,draggingSlider:false,vm:{ready:false,speed:1,regions:[],metrics:[]}};

      // Elements
      const dutyRoom = document.getElementById("duty-room");
      const btnDecree = document.getElementById("btn-decree");
      const btnDirectory = document.getElementById("btn-directory");
      const pauseLever = document.getElementById("pause-lever");
      const speedSlider = document.getElementById("speed-slider");
      const sliderPuck = document.getElementById("slider-puck");
      const statusTag = document.getElementById("crt-status-tag");

      const polygonsLayer = document.getElementById("atlas-polygons-layer");
      const overlayLayer = document.getElementById("atlas-overlay-layer");
      const legendTitle = document.getElementById("legend-title");
      const legendBar = document.getElementById("legend-bar");
      const legendMin = document.getElementById("legend-min");
      const legendUnit = document.getElementById("legend-unit");
      const legendMax = document.getElementById("legend-max");
      const legendNote = document.getElementById("legend-note");
      const compactLegend=document.getElementById('compact-legend');
      const entryQuery = new URLSearchParams(location.search);
      const requestedRegion = entryQuery.get('region');
      state.selectedRegionId = Object.hasOwn(ANCHORS, requestedRegion) ? requestedRegion : null;
      const monitorFocus = window.DistrictFocus.monitor({
        host: document.getElementById('studio-focus-host'),
        onAtlas: id => location.assign(atlasDestination(state.topic, id))
      });

      function atlasDestination(topic, region) {
        const query = new URLSearchParams({topic});
        if (region) query.set('region', region);
        return '/atlas/?' + query;
      }

      function syncMapAddress() {
        const address = new URL(location.href);
        const id = state.selectedRegionId;
        if (id) address.searchParams.set('region', id);
        else address.searchParams.delete('region');
        address.searchParams.set('topic', state.topic);
        address.searchParams.delete('channel');
        history.replaceState(history.state, '', address);
      }

      function chooseRegion(id) {
        state.selectedRegionId = id;
        syncMapAddress();
        renderMap();
      }
      compactLegend.addEventListener('click',()=>{
        const open=compactLegend.getAttribute('aria-expanded')!=='true';
        compactLegend.setAttribute('aria-expanded',String(open));
      });
      compactLegend.parentElement.addEventListener('keydown',e=>{
        if(e.key==='Escape'&&compactLegend.getAttribute('aria-expanded')==='true'){
          e.preventDefault();e.stopPropagation();compactLegend.setAttribute('aria-expanded','false');compactLegend.focus({preventScroll:true});
        }
      });

      const mobStatus = document.getElementById("mob-status");
      const mobPause = document.getElementById("mob-pause");
      const mobSpeedCycle = document.getElementById("mob-speed-cycle");
      const mobDecree = document.getElementById("mob-decree");
      const mobDirectory = document.getElementById("mob-directory");

      // Convert [north, east] -> [east, 992 - north]
      function toSvgPoint(pair) {
        const north = Number(pair[0]);
        const east = Number(pair[1]);
        return [east, TERRAIN_H - north];
      }

      function polygonPointsAttr(coords) {
        if (!Array.isArray(coords) || coords.length === 0) return "";
        return coords
          .map((pt) => {
            const [x, y] = toSvgPoint(pt);
            return `${x.toFixed(1)},${y.toFixed(1)}`;
          })
          .join(" ");
      }

      function getDistrictList() {
        const vmRegions = Array.isArray(state.vm.regions) ? state.vm.regions : [];
        const keys = ["industrial", "agricultural", "admin_commercial"];
        return keys.map((id) => {
          const found = vmRegions.find((r) => r && r.id === id);
          return {
            id,
            name: (found && found.name) || ANCHORS[id].label,
            population: found ? found.population : null,
            satisfaction: found ? found.satisfaction : null,
            inventory: found && found.inventory ? found.inventory : {}
          };
        });
      }

      const portraitMode=window.matchMedia('(max-width:600px) and (orientation:portrait)');
      const crt=document.getElementById('crt-screen'), originalCrtParent=crt.parentElement;
      const mobileMonitor=document.getElementById('mobile-monitor');
      function syncCamera(){
        const small=portraitMode.matches;
        const near=small && state.zoomed;
        dutyRoom.classList.toggle('is-mobile-near',near);
        document.body.classList.toggle('mobile-near',near);
        if(near && crt.parentElement!==mobileMonitor)mobileMonitor.append(crt);
        if(!near && crt.parentElement!==originalCrtParent)originalCrtParent.append(crt);
        mobileMonitor.hidden=!near;
        window.StudioInstruments.sync(state.zoomed,near);
        crt.dataset.viewMode=state.zoomed?'near':'far';
      }
      portraitMode.addEventListener('change',syncCamera);

      function setZoom(nextZoomed) {
        state.zoomed = Boolean(nextZoomed);
        syncCamera();
        dutyRoom.classList.toggle("is-zoomed", state.zoomed);
      }

      function setChannel(nextChannel) {
        const valid = ["map", "finance", "regions", "decree"];
        if(nextChannel === 'institutions') { if(state.channel==='decree')returnFromDesk();window.GameUI.open('org'); return; }
        if (!valid.includes(nextChannel)) return;
        if(state.channel==='decree' && nextChannel!=='decree') leaveDesk();
        state.channel = nextChannel; dutyRoom.dataset.channel=nextChannel;

        document.querySelectorAll(".crt-tab").forEach((tab) => {
          const active = tab.getAttribute("data-channel") === nextChannel;
          tab.setAttribute("aria-selected", String(active));
        });

        document.getElementById("view-map").hidden = nextChannel !== "map";
        document.getElementById("view-finance").hidden = nextChannel !== "finance";
        document.getElementById("view-regions").hidden = nextChannel !== "regions";
        document.getElementById("view-decree").hidden = nextChannel !== "decree";

        notifyStudioCharts();
        renderMap();
      }

      function setTopic(nextTopic) {
        const valid = ["terrain", "population", "satisfaction", "production"];
        if (!valid.includes(nextTopic)) return;
        state.topic = nextTopic;
        if (state.selectedRegionId) syncMapAddress();
        document.querySelectorAll(".topic-chip").forEach((chip) => {
          chip.setAttribute("aria-pressed", String(chip.getAttribute("data-topic") === nextTopic));
        });
        renderMap();
      }

      function notifyStudioCharts() {
        const chartChannel = state.channel === "map" ? "map" : state.channel;
        if (window.StudioCharts && typeof window.StudioCharts.update === "function") {
          window.StudioCharts.update(chartChannel, state.vm);
        }
      }

      function satisfactionColor(val) {
        if (val === null || val === undefined || Number.isNaN(Number(val))) {
          return "rgba(110, 125, 120, 0.45)";
        }
        const n = Math.max(0, Math.min(100, Number(val)));
        if (n >= 75) return "rgba(111, 168, 156, 0.65)";
        if (n >= 55) return "rgba(194, 139, 70, 0.65)";
        return "rgba(168, 86, 75, 0.68)";
      }

      function productionColor(val, maxVal) {
        if (val === null || val === undefined || Number.isNaN(Number(val))) {
          return "rgba(110, 125, 120, 0.35)";
        }
        const n = Number(val);
        if (n === 0) return "rgba(70, 95, 115, 0.55)";
        if (!maxVal || maxVal <= 0) return "rgba(242, 184, 102, 0.5)";
        const ratio = Math.max(0.2, Math.min(1, n / maxVal));
        return `rgba(242, 184, 102, ${(0.25 + ratio * 0.55).toFixed(2)})`;
      }

      function renderMap() {
        const vm = state.vm || {};
        const districts = getDistrictList();
        const atlasObj = window.AtlasDistricts || {};
        if(state.channel!=='map')return;
        const loading = !vm.ready;
        const selected = state.selectedRegionId;
        monitorFocus.update(vm, selected, state.topic);
        document.getElementById('view-map').classList.toggle('has-district-focus', !!selected && !loading);
        document.getElementById('national-atlas').href = atlasDestination(state.topic, selected);
        const signature=JSON.stringify([vm.sessionId,state.topic,selected,loading,districts]);
        if(state.mapSignature===signature)return;
        state.mapSignature=signature;
        polygonsLayer.ownerSVGElement.dataset.layer=state.topic;
        const activeDistrict=document.activeElement?.getAttribute('data-testid');
        const maxPopulation=Math.max(0,...districts.map(r=>Number.isFinite(r.population)?r.population:0));

        polygonsLayer.innerHTML = "";
        overlayLayer.innerHTML = "";

        const prodNums = districts
          .map((d) => (d.inventory && d.inventory.production_goods !== null && d.inventory.production_goods !== undefined ? Number(d.inventory.production_goods) : null))
          .filter((v) => v !== null && !Number.isNaN(v));
        const maxProd = prodNums.length ? Math.max(...prodNums) : 0;

        districts.forEach((d) => {
          const polyCoords = Array.isArray(atlasObj[d.id]) && atlasObj[d.id].length >= 3
            ? atlasObj[d.id]
            : [];

          let fill = "rgba(120, 185, 160, 0.14)";
          let stroke = "rgba(200, 247, 220, 0.55)";
          let strokeWidth = 4;

          if (state.topic === "satisfaction") {
            fill = satisfactionColor(d.satisfaction);
            stroke = "#e6fff0";
            strokeWidth = 5;
          } else if (state.topic === "production") {
            const pv = d.inventory ? d.inventory.production_goods : null;
            fill = productionColor(pv, maxProd);
            if(Number.isFinite(pv) && pv>0 && maxProd>0){
              const template=document.getElementById('hatch-stock'), id='stock-'+d.id;
              let pattern=document.getElementById(id);
              if(!pattern){pattern=template.cloneNode(true);pattern.id=id;template.parentNode.append(pattern);}
              const pitch=Math.round(30-18*pv/maxProd);
              pattern.setAttribute('width',pitch);pattern.setAttribute('height',pitch);
              pattern.firstElementChild.setAttribute('y2',pitch);
              fill=`url(#${id})`;
            }
            stroke = "#ffd28a";
            strokeWidth = 5;
          }

          const poly = document.createElementNS("http://www.w3.org/2000/svg", "polygon");
          poly.setAttribute("points", polygonPointsAttr(polyCoords));
          poly.setAttribute("fill", fill);
          poly.setAttribute("stroke", stroke);
          poly.setAttribute("stroke-width", String(strokeWidth));
          poly.setAttribute("class", "district-hit");
          poly.setAttribute("data-testid", `district-${d.id}`);
          poly.setAttribute("tabindex", "0");
          poly.setAttribute("role", "button");
          poly.setAttribute("aria-label", `定位${d.name}`);
          poly.setAttribute("aria-pressed", String(selected === d.id));

          const openRegion = () => {
            setZoom(true);
            chooseRegion(state.selectedRegionId === d.id ? null : d.id);
          };
          poly.addEventListener("click", openRegion);
          poly.addEventListener("keydown", (e) => {
            if (e.key === "Enter" || e.key === " ") {
              e.preventDefault();
              openRegion();
            }
          });
          polygonsLayer.appendChild(poly);

          // Anchor pin & topic-specific graphic encoding at exact anchor percentages
          const anchor = ANCHORS[d.id];
          const g = document.createElementNS("http://www.w3.org/2000/svg", "g");
          g.setAttribute("pointer-events", "visiblePainted");
          g.style.cursor='pointer';
          g.addEventListener('click',openRegion);
          g.setAttribute("transform", `translate(${anchor.x}, ${anchor.y})`);

          if (state.topic === "population") {
            const pop = typeof d.population === "number" ? d.population : 0;
            const radius = !loading && Number.isFinite(d.population) && maxPopulation>0 ? 64*Math.sqrt(Math.max(0,pop)/maxPopulation) : 0;
            const circle = document.createElementNS("http://www.w3.org/2000/svg", "circle");
            circle.setAttribute("r", String(radius.toFixed(1)));
            circle.setAttribute("fill", "rgba(76, 130, 140, 0.48)");
            circle.setAttribute("stroke", "#d0e2e1");
            circle.setAttribute("stroke-width", "5");
            g.appendChild(circle);
          } else {
            const dot = document.createElementNS("http://www.w3.org/2000/svg", "circle");
            dot.setAttribute("r", "12");
            dot.setAttribute("fill", "#0b1714");
            dot.setAttribute("stroke", "#c8f7dc");
            dot.setAttribute("stroke-width", "4");
            g.appendChild(dot);
          }

          const label = document.createElementNS("http://www.w3.org/2000/svg", "text");
          label.setAttribute("y", "-20");
          label.setAttribute("text-anchor", "middle");
          label.setAttribute("fill", "#f2fff8");
          label.setAttribute("font-size", "34");
          label.setAttribute("font-weight", "700");
          label.setAttribute("paint-order", "stroke");
          label.setAttribute("stroke", "#08120f");
          label.setAttribute("stroke-width", "8");

          let valBadge = "";
          if (loading) {
            valBadge = "加载中";
          } else if (state.topic === "population") {
            valBadge = typeof d.population === "number" ? `${d.population.toLocaleString("zh-CN")}人` : "缺测";
          } else if (state.topic === "satisfaction") {
            valBadge = typeof d.satisfaction === "number" ? `${d.satisfaction}分` : "缺测";
          } else if (state.topic === "production") {
            const pv = d.inventory ? d.inventory.production_goods : null;
            valBadge = pv === null || pv === undefined ? "缺测" : `${pv}`;
          }

          label.textContent = valBadge ? `${d.name} · ${valBadge}` : d.name;
          g.appendChild(label);
          overlayLayer.appendChild(g);
        });

        if(activeDistrict?.startsWith('district-'))polygonsLayer.querySelector(`[data-testid="${activeDistrict}"]`)?.focus({preventScroll:true});
        // Update legend scale, units, missing vs 0 separation, and purpose
        if (state.topic === "terrain") {
          legendTitle.textContent = "地形与行政分区";
          legendBar.style.background = "#97b6a5";
          legendMin.textContent = "区界";
          legendUnit.textContent = "";
          legendMax.textContent = "";
          legendNote.textContent = loading ? "加载中 · 地形底图" : "选择地区查阅";
        } else if (state.topic === "population") {
          legendTitle.textContent = "人口 · 圆面积";
          legendBar.style.background = "linear-gradient(90deg, rgba(116,214,255,0.25), rgba(116,214,255,0.85))";
          legendMin.textContent = "0人";
          legendUnit.textContent = "";
          legendMax.textContent = maxPopulation + "人";
          legendNote.textContent = loading ? "加载中" : "圆面积与人口成正比";
        } else if (state.topic === "satisfaction") {
          legendTitle.textContent = "满意度分区（满分100）";
          legendBar.style.background = "linear-gradient(90deg, var(--px-crimson), var(--px-amber), var(--px-phosphor))";
          legendMin.textContent = "0分";
          legendUnit.textContent = "至";
          legendMax.textContent = "100分";
          legendNote.textContent = loading ? "加载中" : "低于55／55至74／75以上";
        } else if (state.topic === "production") {
          legendTitle.textContent = "生产资料库存";
          legendBar.style.background = "linear-gradient(90deg, rgba(70,95,115,0.6), rgba(242,184,102,0.85))";
          legendMin.textContent = "0";
          legendUnit.textContent = "单位";
          legendMax.textContent = prodNums.length ? `${maxProd}` : "缺测";
          legendNote.textContent = loading ? "加载中" : "库存越多，纹线越密";
        }
      }

      function syncSliderUI(speed) {
        const clamped = Math.max(1, Math.min(5, Number(speed) || 1));
        speedSlider.setAttribute("aria-valuenow", String(clamped));
        // Position puck across 5 notches (0%, 25%, 50%, 75%, 100% inside padded track)
        const pct = ((clamped - 1) / 4) * 100;
        sliderPuck.style.left = `calc(8px + (100% - 16px) * ${pct / 100})`;
        mobSpeedCycle.textContent = `倍速 ${clamped}x`;
      }

      function applySpeed(nextSpeed) {
        const clamped = Math.max(1, Math.min(5, Number(nextSpeed) || 1));
        syncSliderUI(clamped);
        if (window.GameUI && typeof window.GameUI.setSpeed === "function") {
          window.GameUI.setSpeed(clamped);
        }
      }

      function applyVm(nextVm) {
        if (!nextVm || typeof nextVm !== "object") return;
        state.vm = Object.assign({}, state.vm, nextVm);

        window.StudioInstruments.setDate(state.vm.ready ? state.vm.dateLabel : '');

        const paused = Boolean(state.vm.paused);
        pauseLever.setAttribute("aria-pressed", String(paused));
        pauseLever.setAttribute("aria-label", paused ? "已暂停，点击运行" : "运行中，点击暂停");

        if(!state.draggingSlider)syncSliderUI(state.vm.speed || 1);

        const stateLabel = `${state.vm.speed}×`;
        const extra = state.vm.statusText ? ` · ${state.vm.statusText}` : "";
        statusTag.textContent = state.vm.ready ? `${stateLabel}${extra}` : state.vm.statusText;
        mobStatus.textContent = statusTag.textContent;

        notifyStudioCharts();
        renderMap();
      }

      const deskState={anchor:null,trigger:null};
      function getDock(){return document.getElementById('decreeDock');}
  function ensureAnchor(dock) {
    if (!dock) return null;
    if (deskState.anchor && deskState.anchor.isConnected) {
      return deskState.anchor;
    }
    const existing = dock.parentNode?.querySelector?.('[data-decree-anchor="1"]');
    if (existing) {
      deskState.anchor = existing;
      return existing;
    }
    const anchor = document.createElement("span");
    anchor.setAttribute("data-decree-anchor", "1");
    anchor.hidden = true;
    anchor.style.display = "none";
    dock.parentNode?.insertBefore(anchor, dock);
    deskState.anchor = anchor;
    return anchor;
  }

  function restoreDockToAnchor() {
    const dock = getDock();
    if (!dock) return;
    const anchor = deskState.anchor;
    if (anchor && anchor.parentNode) {
      anchor.parentNode.insertBefore(dock, anchor);
    }
  }


      function leaveDesk(){
        const dock=getDock();
        if(!dock || dock.parentElement?.id!=='decree-screen-slot')return;
        restoreDockToAnchor(); dock.hidden=true;
      }
      function openDesk(trigger,id){
        const dock=getDock();
        if(!dock || !window.GameDecrees || !state.vm.ready)return false;
        ensureAnchor(dock);deskState.trigger=trigger;
        document.getElementById('decree-screen-slot').appendChild(dock);
        dock.hidden=false;setZoom(true);setChannel('decree');window.GameDecrees.select(id);
        document.getElementById('decree-back').focus({preventScroll:true});
        return true;
      }
      window.StudioDecree={open:openDesk};
      function returnFromDesk(){
        setChannel('map');setZoom(false);
        const source=deskState.trigger;
        const reachable=source?.isConnected && source.getClientRects().length && !source.closest('dialog:not([open])');
        const target=reachable ? source : portraitMode.matches ? mobDecree : btnDecree;
        target.focus({preventScroll:true});
      }
      const sharedObserver=new MutationObserver(()=>{
        const dialogue=document.querySelector('dialog.game-details[open]');
        if(state.channel!=='decree'||!dialogue)return;
        const showDock=!getDock()?.hidden;
        setChannel('map');setZoom(false);
        if(showDock && dialogue.querySelector('.gd-content')?.hidden)getDock().hidden=false;
      });
      sharedObserver.observe(document.body,{subtree:true,attributes:true,attributeFilter:['open']});
      document.getElementById('decree-back').addEventListener('click',returnFromDesk);
      document.getElementById('view-regions').addEventListener('click',e=>{
        const row=e.target.closest('[data-region]');
        if(row) window.GameUI.open('region',row.dataset.region);
      });
      document.getElementById('view-finance').addEventListener('click',e=>{
        if(e.target.closest('[data-go="reports"]'))window.GameUI.open('reports');
      });

      // Physical button & lever bindings
      btnDecree.addEventListener("click", () => openDesk(btnDecree));

      btnDirectory.addEventListener("click", (e) => {
        if (window.StudioDirectory && typeof window.StudioDirectory.open === "function") {
          window.StudioDirectory.open(e.currentTarget);
        }
      });

      pauseLever.addEventListener("click", () => {
        if (window.GameUI && typeof window.GameUI.togglePause === "function") {
          window.GameUI.togglePause();
        }
      });

      window.StudioInstruments.mount(() => {
        if(state.channel === "decree" && state.zoomed) returnFromDesk(); else setZoom(!state.zoomed);
      });

      // 5-notch slider interactions: click notches, drag across track, arrow keys
      speedSlider.querySelectorAll(".slider-notch").forEach((notch) => {
        notch.addEventListener("click", (e) => {
          e.stopPropagation();
          const sp = Number(notch.getAttribute("data-speed"));
          applySpeed(sp);
        });
      });

      function speedFromClientX(clientX) {
        const rect = speedSlider.getBoundingClientRect();
        if (!rect.width) return 1;
        const ratio = Math.max(0, Math.min(1, (clientX - rect.left) / rect.width));
        return Math.round(ratio * 4) + 1;
      }

      speedSlider.addEventListener("pointerdown", (e) => {
        if(e.button!==0 || !state.vm.ready)return;
        e.preventDefault();
        state.draggingSlider = true;
        speedSlider.focus({preventScroll:true});
        speedSlider.setPointerCapture(e.pointerId);
        syncSliderUI(speedFromClientX(e.clientX));
      });

      speedSlider.addEventListener("pointermove", (e) => {
        if (!state.draggingSlider) return;
        syncSliderUI(speedFromClientX(e.clientX));
      });

      speedSlider.addEventListener("pointerup", (e) => {
        if (!state.draggingSlider) return;
        state.draggingSlider = false;
        applySpeed(speedFromClientX(e.clientX));
        if (speedSlider.hasPointerCapture(e.pointerId)) {
          speedSlider.releasePointerCapture(e.pointerId);
        }
      });
      speedSlider.addEventListener('pointercancel',()=>{
        state.draggingSlider=false;syncSliderUI(state.vm.speed);
      });

      speedSlider.addEventListener("keydown", (e) => {
        const cur = Number(speedSlider.getAttribute("aria-valuenow")) || 1;
        if (e.key === "ArrowRight" || e.key === "ArrowUp") {
          e.preventDefault();
          applySpeed(Math.min(5, cur + 1));
        } else if (e.key === "ArrowLeft" || e.key === "ArrowDown") {
          e.preventDefault();
          applySpeed(Math.max(1, cur - 1));
        }
      });

      // Channel tabs & map topic chips
      document.querySelectorAll(".crt-tab").forEach((tab) => {
        tab.addEventListener("click", () => {
          const next=tab.getAttribute('data-channel');
          if(next!=='institutions')setZoom(true);
          setChannel(next);
        });
      });

      document.querySelectorAll(".topic-chip").forEach((chip) => {
        chip.addEventListener("click", () => {
          setTopic(chip.getAttribute("data-topic"));
        });
      });

      // Mobile duty strip controls
      mobPause.addEventListener("click", () => {
        if (window.GameUI && typeof window.GameUI.togglePause === "function") {
          window.GameUI.togglePause();
        }
      });

      mobSpeedCycle.addEventListener("click", () => {
        const cur = Number(state.vm.speed) || 1;
        const next = cur >= 5 ? 1 : cur + 1;
        applySpeed(next);
      });

      mobDecree.addEventListener("click", () => openDesk(mobDecree));

      mobDirectory.addEventListener("click", (e) => {
        if (window.StudioDirectory && typeof window.StudioDirectory.open === "function") {
          window.StudioDirectory.open(e.currentTarget);
        }
      });

      // Escape: close open sub-layers/panels first, then exit close-up to far view
      window.addEventListener("keydown", (e) => {
        if (e.key === "Escape") {
          if(e.defaultPrevented || document.querySelector('dialog[open]') || e.target.closest('input,textarea,select,[contenteditable]'))return;
          if(state.channel==='decree'){returnFromDesk();return;}
          if (state.channel === 'map' && state.selectedRegionId) {
            const id = state.selectedRegionId;
            chooseRegion(null);
            polygonsLayer.querySelector('[data-testid="district-'+id+'"]')?.focus({preventScroll:true});
            return;
          }
          if (state.zoomed) {
            setZoom(false);
          }
        }
      });

      // Connect to shared GameUI contract without duplicating Space or +/- shortcuts
      const initialTopic=entryQuery.get('topic');
      const fromAtlas=['terrain','population','satisfaction','production'].includes(initialTopic);
      setZoom(portraitMode.matches || fromAtlas);
      if(fromAtlas)setTopic(initialTopic);
      if (entryQuery.get('channel') === 'regions') setChannel('regions');
      window.GameUI.subscribe(applyVm);
    })();
