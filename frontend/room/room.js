(() => {
      const KEY_XS = [237,257,277,297,317,337];
      const KEY_DEFS = [
        { speed: 1, label: "1", title: "1倍速" },
        { speed: 2, label: "2", title: "2倍速" },
        { speed: 3, label: "3", title: "3倍速" },
        { speed: 4, label: "4", title: "4倍速" },
        { speed: 5, label: "5", title: "5倍速" },
        { id: "pauseBtn", pause: true, label: "Ⅱ", title: "暂停或继续" }
      ];

      const keyRow = document.getElementById("keyRow");
      const stage = document.getElementById("stage");
      const stageFrame = document.getElementById("stageFrame");
      const secDialog = document.getElementById("secDialog");
      const timeReadout = document.getElementById("timeReadout");
      const metricsStrip = document.getElementById("metricsStrip");
      const secMeta = document.getElementById("secMeta");
      const wall = document.getElementById('wallScreen');
      const mobileConsole = document.getElementById('mobileConsole');
      const compact = window.matchMedia('(max-width: 600px), (max-width: 950px) and (max-height: 500px)');
      const leftChair = document.getElementById('leftChairBtn');
      const rightChair = document.getElementById('rightChairBtn');
      const previewScope = document.getElementById('previewScope');
      previewScope.addEventListener('click',()=>document.getElementById('wallScreenBtn').focus());
      const pins = [
        document.getElementById("pin0"),
        document.getElementById("pin1"),
        document.getElementById("pin2")
      ];

      const speedButtons = [];
      let pauseKeyBtn = null;

      KEY_XS.forEach((x, idx) => {
        const def = KEY_DEFS[idx];
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "phys-btn deck-key";
        btn.style.left = `${x}px`;
        btn.textContent = def.label;
        btn.title = def.title;
        btn.setAttribute("aria-label", def.title);
        if (def.id) btn.id = def.id;
        if (def.speed) {
          btn.dataset.speed = String(def.speed);
          btn.setAttribute("aria-pressed", "false");
          speedButtons.push(btn);
          btn.addEventListener("click", () => window.GameUI?.setSpeed?.(def.speed));
        } else if (def.pause) {
          pauseKeyBtn = btn;
          btn.setAttribute("aria-pressed", "true");
          btn.addEventListener("click", () => window.GameUI?.togglePause?.());
        }
        keyRow.appendChild(btn);
      });

      document.getElementById("leftChairBtn").addEventListener("click", () => window.GameUI?.open?.("decree"));
      document.getElementById("rightChairBtn").addEventListener("click", () => secDialog.showModal());
      document.getElementById("wallScreenBtn").addEventListener("click", () => secDialog.showModal());
      document.getElementById("closeSecBtn").addEventListener("click", () => secDialog.close());

      secDialog.querySelectorAll("[data-open]").forEach((el) => {
        el.addEventListener("click", () => {
          const kind = el.getAttribute("data-open");
          secDialog.close();
          window.GameUI?.open?.(kind);
        });
      });

      function layoutStage() {
        const small = compact.matches;
        document.body.classList.toggle('compact-room',small);
        if(small && mobileConsole.hidden){
          document.getElementById('mobileScope').append(wall);
          document.getElementById('mobileKeys').append(keyRow);
          document.getElementById('mobileStations').append(leftChair,rightChair);
        } else if(!small && !mobileConsole.hidden){
          stage.append(wall,leftChair,rightChair,keyRow);
        }
        mobileConsole.hidden=!small;
        previewScope.hidden=!small;
        const scale = Math.min(stageFrame.clientWidth / 768, stageFrame.clientHeight / 432);
        stage.style.transform = `scale(${scale})`;
      }

      function renderVm(vm) {
        if (!vm) return;
        const dayText = vm.ready ? vm.dateLabel : vm.statusText;
        const stateText = vm.paused ? "暂停" : "运行";
        timeReadout.textContent = `${dayText} · ${stateText} · ${vm.speed ?? 1}×`;

        if (pauseKeyBtn) {
          pauseKeyBtn.setAttribute("aria-pressed", String(Boolean(vm.paused)));
          pauseKeyBtn.classList.toggle("is-active", Boolean(vm.paused));
          pauseKeyBtn.textContent = vm.paused ? '▶' : 'Ⅱ';
          pauseKeyBtn.title = vm.paused ? '继续运行' : '暂停运行';
          pauseKeyBtn.setAttribute('aria-label',pauseKeyBtn.title);
        }
        speedButtons.forEach((btn) => {
          const active = Number(btn.dataset.speed) === Number(vm.speed);
          btn.setAttribute("aria-pressed", String(active));
          btn.classList.toggle("is-active", active);
        });

        const topMetrics = Array.isArray(vm.metrics) ? vm.metrics.slice(0, 3) : [];
        metricsStrip.replaceChildren(...topMetrics.map((m) => {
          const label=document.createElement('span'),value=document.createElement('strong');
          value.textContent=m.value; label.append(m.label+' ',value); return label;
        }));

        const regs = Array.isArray(vm.regions) ? vm.regions : [];
        pins.forEach((pin, i) => {
          const reg = regs.find(r=>r.id === ['industrial','agricultural','admin_commercial'][i]);
          pin.hidden=!reg;
          if (reg) {
            pin.textContent = reg.name;
            pin.onclick = () => window.GameUI?.open?.("region", reg.id);
          } else {
            pin.onclick = null;
          }
        });

        secMeta.textContent = `待签发草案: ${vm.pendingCount ?? 0} · ${vm.statusText || "就绪"}`;
      }

      window.addEventListener("keydown", (e) => {
        if (e.key === " " || e.code === "Space") return;
        if (e.defaultPrevented || e.isComposing || e.repeat || e.ctrlKey || e.altKey || e.metaKey || document.querySelector('dialog[open]')) return;
        const tag = (e.target && e.target.tagName) || "";
        if (/INPUT|TEXTAREA|SELECT/.test(tag) || e.target?.isContentEditable) return;
        if (["1", "2", "3", "4", "5"].includes(e.key)) {
          e.preventDefault();
          window.GameUI?.setSpeed?.(Number(e.key));
        }
      });

      window.addEventListener("resize", layoutStage);
      layoutStage();

      window.GameUI.subscribe(renderVm);
    })();
