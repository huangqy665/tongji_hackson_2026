(() => {
  'use strict';

  const directory = document.createElement('dialog');
  directory.className = 'sec-dialog';
  directory.id = 'secDialog';
  directory.setAttribute('aria-labelledby', 'secTitle');
  directory.innerHTML = `
    <div class="sec-head">
      <h2 id="secTitle">调阅目录</h2>
      <button type="button" class="sec-close">关闭</button>
    </div>
    <div class="sec-grid">
      <button type="button" data-open="reports">财政与月报</button>
      <button type="button" data-open="org">机构关系</button>
      <button type="button" data-open="docket">政令案卷</button>
      <button type="button" data-open="events">政务动态</button>
      <button type="button" data-open="help">操作指南</button>
      <button type="button" data-open="decree">拟定政令</button>
      <a href="/atlas/">疆域图集</a>
      <a data-other-room>另一种控制室</a>
    </div>
    <div class="sec-meta"></div>`;
  directory.querySelector('[data-other-room]').href =
    location.pathname.startsWith('/studio/') ? '/room/' : '/studio/index.html';
  document.body.append(directory);

  const status = directory.querySelector('.sec-meta');
  let origin;
  let unsubscribe;

  function close() {
    directory.close();
    unsubscribe?.();
    unsubscribe = undefined;
    origin?.setAttribute('aria-expanded', 'false');
    if (origin?.isConnected) origin.focus({preventScroll:true});
    origin = undefined;
  }

  function open(trigger) {
    if (directory.open) return;
    origin = trigger;
    origin?.setAttribute('aria-expanded', 'true');
    origin?.setAttribute('aria-controls', directory.id);
    origin?.setAttribute('aria-haspopup', 'dialog');
    directory.showModal();
    unsubscribe = window.GameUI.subscribe(vm => {
      const text = vm.ready ? '待签发草案 ' + vm.pendingCount + ' · ' + vm.statusText : vm.statusText;
      if (status.textContent !== text) status.textContent = text;
    });
  }

  directory.addEventListener('cancel', event => {
    event.preventDefault();
    close();
  });
  directory.addEventListener('click', event => {
    const button = event.target.closest('button');
    if (!button) return;
    close();
    if (button.dataset.open) window.GameUI.open(button.dataset.open);
  });

  window.StudioDirectory = {open};
})();
