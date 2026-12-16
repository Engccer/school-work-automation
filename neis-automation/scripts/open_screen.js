// 업무포털 → 업무 시스템 → 메뉴 화면까지 한 번에 연다 (Playwright run_code용, 사용법은 references/playwright.md 2번)
//   { "system": "나이스", "menu": ["복무", "개인근무상황관리"], "grid": "근무상황목록", "rows": 20 }
//   { "system": "K-에듀파인", "menu": ["기안", "공용서식"], "click": "일반기안문 서식(결재4인,협조4인)" }
//   { "system": "K-에듀파인", "menu": ["결재", "결재대기"] }   목록 행을 읽어 온다. "click"에 공문 제목을 주면 연다
//   { "system": "K-에듀파인" }   메뉴 없이 진입과 공지 닫기까지만
async (page) => {
  /*LIB*/
  const cfg = null/*CFG*/;
  if (!cfg || !SYS[cfg.system]) return { status: 'no-config' };
  const o = await openSystem(cfg.system);
  if (o.status) return { status: o.status, note: o.note, alerts: o.alerts, marks };
  const p = o.p, n = await closeNotices(p, cfg.system);
  const end = (status, more) => ({ status, tab: ctx.pages().indexOf(p), closed: n.closed, alerts: o.alerts, marks, totalMs: Date.now() - T0, ...more });
  if (n.blocked) return end('unexpected', { text: n.blocked });
  if (!cfg.menu || !cfg.menu.length) return end('ok');
  if (cfg.system === 'K-에듀파인') {
    const node = t => p.locator('[id*=".divLnb.form.gridMenu."][id$="treeitemtext:text"]:visible, [id*="gridMenu.body"][id$="treeitemtext:text"]:visible').filter({ hasText: new RegExp(`^\\s*${t}\\s*$`) });
    const work = () => p.frames().filter(f => /webWork_WebBrowser$/.test(f.name()));
    // 열어 둔 화면들이 같은 자리에 겹쳐 있어 모두 '보임'으로 나온다. 맨 위에 놓인 프레임이 지금 화면이다
    const onTop = e => e.evaluate(e => { const r = e.getBoundingClientRect(); return !!r.width && document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2) === e; });
    const front = async () => { for (const f of work()) { const e = await f.frameElement().catch(() => null); if (e && await onTop(e).catch(() => false)) return f; } return null; };
    const first = await front(), firstUrl = first && first.url();
    for (let i = 0; i < cfg.menu.length; i++) {
      if (i < cfg.menu.length - 1 && await has(node(cfg.menu[i + 1]))) continue;     // 펼쳐져 있으면 누르지 않는다
      if (!await until(() => has(node(cfg.menu[i])), 6000)) return end('menu-not-found', { menu: cfg.menu[i] });
      await node(cfg.menu[i]).first().click();
    }
    mark('메뉴');
    const shown = async () => { const f = await front();
      return f && await f.evaluate(() => document.readyState === 'complete' && !!document.body && document.body.innerText.trim().length > 20) ? f : null; };
    // 다른 메뉴로 옮길 때는 이전 화면이 한동안 그대로 보인다. 2.5초 뒤에도 같은 화면이면 메뉴 이름이 화면에 있을 때만 받아들인다
    const label = cfg.menu[cfg.menu.length - 1];
    let f = await until(async () => { const x = await shown(), t = Date.now() - T0 - marks['메뉴'];
      if (!x || x !== first || x.url() !== firstUrl || t > 10000) return x;
      return t > 2500 && await x.evaluate(l => document.body.innerText.replace(/\s+/g, '').includes(l.replace(/\s+/g, '')), label) ? x : null; }, 20000);
    if (!f) return end('screen-not-open');
    await p.waitForTimeout(300); mark('화면');
    const rows = (await f.evaluate(() => [...document.querySelectorAll('tr')].filter(r => !r.querySelector('tr')).map(r => r.innerText.replace(/\s+/g, ' ').trim()).filter(Boolean))).slice(0, cfg.rows ?? 40);
    if (!cfg.click) return end('ok', { path: new URL(f.url()).pathname, rows });
    const link = f.locator('a:visible', { hasText: cfg.click }).filter({ hasText: new RegExp(`^\\s*${cfg.click.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/\s+/g, '\\s+')}\\s*$`) });
    const cnt = await link.count();
    if (cnt !== 1) return end('click-target', { count: cnt, rows });
    // 두 줄 제목은 가운데가 줄 사이라 클릭이 빗나간다. 첫 줄 높이를 누른다
    const h = await link.evaluate(e => { const r = e.getClientRects()[0]; const b = e.getBoundingClientRect(); return { x: Math.min(20, r.width / 2) + r.x - b.x, y: r.y - b.y + r.height / 2 }; });
    await link.click({ position: h }); mark('누름');      // 화면 무변화가 정상. 다시 누르지 않는다
    return end('clicked', { next: '문서 창(WXSClient)은 PowerShell 쪽에서 확인' });
  }
  if (cfg.system !== '나이스') return end('menu-unsupported');
  // 메뉴 글자 뒤에 화면에 안 보이는 ' N단계…'가 붙어 있어 완전일치 검색은 실패한다. 떼고 비교한다.
  const at = label => p.evaluate(label => {
    const e = [...document.querySelectorAll('.cl-sidenavigation-item')].find(e => { const r = e.getBoundingClientRect();
      return r.width && r.height && e.textContent.replace(/\s*\d+단계.*$/s, '').trim() === label; });
    if (!e) return null; e.scrollIntoView({ block: 'nearest' });
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
  }, label);
  for (let i = 0; i < cfg.menu.length; i++) {
    const last = i === cfg.menu.length - 1;
    if (!last && await at(cfg.menu[i + 1])) continue;      // 이미 펼쳐져 있으면 누르면 접힌다
    let a = await until(() => at(cfg.menu[i]), 6000);
    if (!a) return end('menu-not-found', { menu: cfg.menu[i] });
    await p.waitForTimeout(150); a = await at(cfg.menu[i]); await p.mouse.click(a.x, a.y);
  }
  mark('메뉴');
  if (cfg.grid) {
    if (!await until(() => readGrid(p, cfg.grid), 15000)) return end('grid-not-found');
    // 목록이 다 실릴 때까지: 행 수가 0.5초 동안 그대로이고 로딩 표시가 없을 때
    let last = -1, since = Date.now();
    await until(async () => { const c = (await readGrid(p, cfg.grid)).length, busy = await p.evaluate(() => /로딩 ?중/.test(document.body.innerText));
      if (c !== last || busy) { last = c; since = Date.now(); } return Date.now() - since > (c ? 500 : 1500); }, 15000);
    mark('목록');
    const rows = await readGrid(p, cfg.grid);
    return end('ok', { count: rows.length, rows: rows.slice(0, cfg.rows ?? 30) });
  }
  return end('ok');
}
