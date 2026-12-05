(() => {
  'use strict';
  const stage = document.querySelector('.stage');
  const title = document.querySelector('#station-title');
  const date = document.querySelector('#display-date');
  const status = document.querySelector('#clock-state');
  const readout = document.querySelector('#rack-display');
  const hint = document.querySelector('#equipment-hint');
  const speed = document.querySelector('.gear input');
  const gear = speed.closest('.gear');
  const clutch = document.querySelector('.clutch');
  const directorySwitch = document.querySelector('.right-arm');
  const pages = {
    map: document.querySelector('#map-page'),
    library: document.querySelector('#library-page'),
    meters: document.querySelector('#meters-page')
  };
  const titles = { map: '国家态势', library: '调阅目录', meters: '国情读数' };
  const instructions = { map: '点地区查阅', library: '选择卷目', meters: '本日快照' };
  const districts = new Map();
  let currentPage = 'map';
  let readingSwitch;
  let model;
  let editingSpeed = false;
  let activeTip;

  // The atlas uses Leaflet's [latitude, longitude] in native image pixels.
  // Keep the same river-side borders and district coordinates on the CRT.
  const svg = document.querySelector('#territory');
  for (const [id, outline] of Object.entries(window.AtlasDistricts)) {
    const p = document.createElementNS('http://www.w3.org/2000/svg','path');
    const points = outline.map(([north,east]) => east + ',' + (992 - north));
    p.setAttribute('d', 'M' + points.join('L') + 'Z');
    svg.append(p);
    districts.set(id,p);
  }

  function updateHint() {
    hint.textContent = activeTip?.dataset.tip || instructions[currentPage];
  }
  function setPage(page, invoke) {
    if (currentPage === page && page !== 'map') page = 'map';
    for (const [name,node] of Object.entries(pages)) node.hidden = name !== page;
    currentPage = page;
    title.textContent = titles[page];
    directorySwitch.setAttribute('aria-expanded', String(page === 'library'));
    activeTip = null;
    updateHint();
    if (page === 'map') {
      if (readingSwitch?.isConnected) readingSwitch.focus({preventScroll:true});
    } else {
      if (invoke && !invoke.closest('.screen-pages')) readingSwitch = invoke;
      pages[page].querySelector('button,a')?.focus({preventScroll:true});
    }
  }
  function showSpeed(n) {
    speed.value = n;
    speed.setAttribute('aria-valuetext', n + ' 倍速');
    gear.style.setProperty('--notch', String(n - 1));
  }
  function render(vm) {
    model = vm;
    const ready = vm.ready;
    status.textContent = ready ? (vm.paused ? '已暂停' : '运行中') + ' · ' + vm.speed + '×' : vm.statusText;
    if (!ready) return;
    if (vm.statusText.includes('中断')) status.textContent = vm.statusText;
    stage.dataset.paused = String(vm.paused);
    date.textContent = vm.dateLabel;
    readout.textContent = '第 ' + vm.day + ' 日';
    clutch.setAttribute('aria-label', vm.paused ? '恢复时间' : '暂停时间');
    clutch.setAttribute('aria-pressed', String(vm.paused));
    if (!editingSpeed) showSpeed(vm.speed);
    stage.querySelectorAll('[data-meter]').forEach(el => {
      const metric = vm.metrics.find(m => m.key === el.dataset.meter);
      const value = metric?.value ?? '—';
      if (el.textContent !== value) el.textContent = value;
    });
  }

  stage.addEventListener('click', event => {
    const button = event.target.closest('button');
    if (!button) return;
    if (button === clutch) { window.GameUI.togglePause(); return; }
    if (button.dataset.region) { window.GameUI.open('region',button.dataset.region); return; }
    if (button.dataset.go) { window.GameUI.open(button.dataset.go); return; }
    if (button.dataset.page) { setPage(button.dataset.page,button); return; }
    if (button.hasAttribute('data-map')) setPage('map');
  });
  document.addEventListener('keydown', event => {
    if (event.key !== 'Escape' || currentPage === 'map' || document.querySelector('dialog[open]')) return;
    event.preventDefault();
    setPage('map');
  });
  speed.addEventListener('input', () => { editingSpeed = true; showSpeed(Number(speed.value)); });
  speed.addEventListener('change', () => {
    const next = Number(speed.value);
    editingSpeed = false;
    window.GameUI.setSpeed(next);
  });
  speed.addEventListener('pointercancel', () => {
    editingSpeed = false;
    if (model?.ready) showSpeed(model.speed);
  });
  for (const target of stage.querySelectorAll('[data-tip],[data-region]')) {
    const shape = districts.get(target.dataset.region);
    const pick = () => {
      activeTip = target;
      shape?.classList.add('lit');
      updateHint();
    };
    const release = () => {
      if (activeTip === target) activeTip = null;
      shape?.classList.remove('lit');
      updateHint();
    };
    target.addEventListener('pointerenter',pick);
    target.addEventListener('pointerleave',release);
    target.addEventListener('focusin',pick);
    target.addEventListener('focusout',release);
  }
  window.GameUI.subscribe(render);
})();
