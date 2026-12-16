// 나이스 확인·알림 창 이어 누르기 (Playwright run_code용, 사용법은 references/playwright.md 9번)
//
// 설정은 pw_build.py로 끼워 넣는다(나이스 탭을 스스로 찾는다). 한 번 쓴 생성 파일은 다시 돌리지 않는다.
// 다른 시스템 화면이면 현재 탭에 window.__neisChain으로 넣고 이 파일을 그대로 실행한다(한 번 읽으면 지워진다).
//   {
//     start:  '상신',                        // 처음 누를 버튼 글자. 이미 창이 떠 있으면 생략
//     press:  ['^상신하겠습니까\\?$'],        // [확인]을 눌러도 되는 문구(정규식). 공백은 한 칸으로 줄여 비교
//     done:   '^상신을 완료하였습니다\\.?$',  // 이 문구의 창을 닫으면 끝
//     expect: ['2026-01-05 08:30', '상신(진행)'],  // (선택) 모두 든 목록 행이 나타날 때까지 확인
//     timeoutMs: 30000 }                     // 창 하나를 기다리는 한도
//
// press·done에 없는 창이 뜨면 누르지 않고 status 'unexpected'로 그 문구를 돌려준다.
async (page) => {
  const built = null/*CFG*/;
  if (built) {
    page = page.context().pages().find(x => x.url().includes('neis.go.kr/jsp'));
    if (!page) return { status: 'no-neis-tab' };
    await page.bringToFront();
    // 같은 생성 파일을 두 번 돌려 또 누르는 일을 막는다
    if (built.start && await page.evaluate(k => { const s = window.__neisChainUsed = window.__neisChainUsed || {}; const u = s[k]; s[k] = 1; return u; }, JSON.stringify(built))) return { status: 'already-run' };
  }
  const cfg = built || await page.evaluate(() => { const c = window.__neisChain; delete window.__neisChain; return c || null; });
  if (!cfg || !cfg.done) return { status: 'no-config' };
  const press = (cfg.press || []).map(s => new RegExp(s)), done = new RegExp(cfg.done);
  const limit = cfg.timeoutMs || 30000, t0 = Date.now(), log = [];
  const end = (status, more) => ({ status, totalMs: Date.now() - t0, log, ...more });

  // 맨 위 메시지 창. 버튼은 글자가 정확히 '확인'인 것만 잡는다.
  const top = () => page.evaluate(() => {
    const vis = e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0; };
    const d = [...document.querySelectorAll('[role=dialog].modal-msg')].filter(vis).pop();
    if (!d) return null;
    const body = d.querySelector('.cl-dialog-body') || d;
    const btns = [...body.querySelectorAll('[role=button]')].filter(vis);
    const text = [...body.querySelectorAll('.cl-text')].filter(e => !btns.some(b => b.contains(e)))
      .map(e => e.textContent).join(' ').replace(/\s+/g, ' ').trim();
    const ok = btns.filter(b => b.textContent.trim() === '확인'), r = ok.length === 1 ? ok[0].getBoundingClientRect() : null;
    return { id: d.getAttribute('data-ndid'), text, buttons: btns.map(b => b.textContent.trim()),
      x: r && r.x + r.width / 2, y: r && r.y + r.height / 2 };
  });

  if (cfg.start) {
    const open = await top();
    if (open) return end('unexpected', { text: open.text, buttons: open.buttons, note: '시작 전에 이미 창이 떠 있음' });
    const b = await page.evaluate(label => {
      const vis = e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0; };
      const scope = [...document.querySelectorAll('[role=dialog]')].filter(vis).pop() || document;
      // 기안문서상신처럼 같은 버튼이 창 위아래에 둘 있는 화면이 있어, 지금 화면에서 실제로 눌리는 것만 센다
      const live = e => { const r = e.getBoundingClientRect();
        const t = document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2); return !!t && e.contains(t); };
      const hit = [...scope.querySelectorAll('[role=button]')].filter(e => vis(e) && e.textContent.trim() === label && live(e));
      if (hit.length !== 1) return { n: hit.length };
      const r = hit[0].getBoundingClientRect(); return { n: 1, x: r.x + r.width / 2, y: r.y + r.height / 2 };
    }, cfg.start);
    if (b.n !== 1) return end('start-not-found', { count: b.n });
    await page.mouse.click(b.x, b.y);
  }

  for (let step = 0; step < 8; step++) {
    const s = Date.now(); let d = null, prev = null;
    for (;;) {
      d = await top();
      // 뜬 직후 위치가 옮겨지는 창이 있어, 두 번 연속 같은 모습일 때만 쓴다
      if (d && d.text && prev && prev.id === d.id && prev.text === d.text && prev.x === d.x && prev.y === d.y) break;
      prev = d;
      if (Date.now() - s > limit) return end('timeout');
      await page.waitForTimeout(100);
    }
    const isDone = done.test(d.text);
    log.push({ text: d.text, waitedMs: Date.now() - s });
    if (!isDone && !press.some(r => r.test(d.text))) return end('unexpected', { text: d.text, buttons: d.buttons });
    if (d.x == null) return end('no-ok-button', { text: d.text, buttons: d.buttons });
    await page.mouse.click(d.x, d.y);
    // 닫힐 때까지 기다린다. 안 닫혀도 다시 누르지 않는다(이중 처리 방지)
    const c = Date.now();
    for (;;) {
      const n = await top();
      if (!n || n.id !== d.id) break;
      if (Date.now() - c > 10000) return end('not-closed', { text: d.text });
      await page.waitForTimeout(50);
    }
    if (!isDone) continue;
    if (!cfg.expect) return end('done');
    const e = Date.now();
    for (;;) {
      const row = await page.evaluate(want => [...document.querySelectorAll('[role=grid] [role=row]')]
        .map(r => r.innerText.replace(/\s+/g, ' ').trim()).find(t => want.every(w => t.includes(w))) || null, cfg.expect);
      if (row) return end('done', { row, rowWaitedMs: Date.now() - e });
      if (Date.now() - e > 15000) return end('done-row-missing');
      await page.waitForTimeout(150);
    }
  }
  return end('too-many-dialogs');
}
