  // ---- pw_lib.js: 업무포털·나이스·K-에듀파인·교데통 공통 함수 (pw_build.py가 끼워 넣는다) ----
  const ctx = page.context(), T0 = Date.now(), marks = {};
  const mark = n => { marks[n] = Date.now() - T0; };
  const SYS = { '나이스': 'neis.go.kr/jsp', '교데통': 'edmgr.kr', 'K-에듀파인': 'klef.' };
  // 고정 대기 대신 조건이 참이 될 때까지 0.1초마다 살핀다. 끝내 안 되면 null.
  const until = async (fn, ms = 15000, step = 100) => {
    const s = Date.now();
    for (;;) {
      const v = await Promise.resolve().then(fn).catch(() => null);
      if (v) return v;
      if (Date.now() - s > ms) return null;
      await page.waitForTimeout(step);
    }
  };
  const has = loc => loc.count().then(n => n > 0);
  const top = p => p.locator('[role=dialog]:visible').last();

  // 업무포털에서 업무 시스템 탭을 연다. 이미 열린 탭의 세션이 살아 있으면 그대로 쓴다.
  const openSystem = async name => {
    const find = () => ctx.pages().find(p => p.url().includes(SYS[name]));
    const ready = p => p.evaluate(n => {
      const t = document.body ? document.body.innerText : '';
      if (n === '나이스') return t.includes('기본 메뉴') && t.includes('월간일정') || document.querySelectorAll('[role=tab]').length > 1;
      if (n === '교데통') return t.includes('내담당') && !document.querySelector('.cl-progress-bar');
      return !!document.querySelector('[id$="btnMenu_A00AAB01"]') && /문서진행 \d/.test(t);
    }, name);
    const left = p => p.evaluate(() => { const t = document.body.innerText, m = t.match(/(\d+)분\s*\d+초|(\d+):\s*분?\s*\d+/);
      return m ? +(m[1] || m[2]) : 0; }).catch(() => 0);
    let p = find();
    if (p && await ready(p).catch(() => false) && await left(p) >= 3) {
      await p.bringToFront(); mark('기존탭'); return { p };
    }
    const portal = ctx.pages().find(x => x.url().includes('eduptl.kr/bpm_man'));
    if (!portal) return { status: 'login-needed', note: '업무포털 메인 탭이 없음. playwright.md 1번으로 로그인' };
    if (p) await p.close();
    await portal.bringToFront();
    await portal.reload({ waitUntil: 'domcontentloaded' }).catch(() => {});   // 끊긴 세션을 여기서 가려낸다
    const menu = portal.locator('a', { hasText: `[${name}]` }).first();
    if (!await until(() => has(menu), 12000)) return { status: 'login-needed', note: await portal.title() };
    await portal.waitForTimeout(600);
    for (let i = 0; i < 6; i++) {
      const b = portal.getByText('전체닫기').filter({ visible: true });
      if (!await has(b)) break;
      await b.first().click({ timeout: 2000 }).catch(() => {}); await portal.waitForTimeout(250);
    }
    if (name === 'K-에듀파인') {
      const cdp = await ctx.newCDPSession(portal);      // 아래 주소는 서울 예. 소속 교육청의 K-에듀파인 주소로 바꾼다
      for (const q of ['localNetworkAccess', 'localNetwork', 'loopbackNetwork'])
        await cdp.send('Browser.grantPermissions', { origin: 'https://klef.sen.go.kr', permissions: [q] }).catch(() => {});
    }
    mark('포털');
    const alerts = [];
    [p] = await Promise.all([ctx.waitForEvent('page', { timeout: 20000 }), menu.click({ force: true })]);
    p.on('dialog', async d => { alerts.push(d.message().slice(0, 200)); await d.accept().catch(() => {}); });
    await p.setViewportSize({ width: 1600, height: 950 });
    if (!await until(() => ready(p), 40000)) return { p, status: 'not-ready', note: await p.title().catch(() => ''), alerts };
    mark(name);
    return { p, alerts };
  };

  // 공지 팝업을 닫는다. 확인·경고 창(.modal-msg)은 건드리지 않고 문구를 돌려준다.
  const closeNotices = async (p, name) => {
    const closed = [];
    if (name === 'K-에듀파인') {      // 진입 뒤 1초쯤 지나 하나씩 뜬다. 1.5초 동안 새로 안 뜰 때까지 닫는다
      const b = p.locator('[id*=".noticePopup"][id$="divPopupBottom.form.btnClose"]:visible');
      for (let i = 0; i < 10 && await until(() => has(b), 1500); i++) { await b.last().click({ force: true }); closed.push('공지'); await p.waitForTimeout(200); }
      return { closed };
    }
    await p.waitForTimeout(400);
    for (let i = 0; i < 10; i++) {
      const d = top(p);
      if (!await has(d)) break;
      if (await d.evaluate(e => e.classList.contains('modal-msg'))) return { closed, blocked: (await d.innerText()).replace(/\s+/g, ' ') };
      closed.push(await d.getAttribute('aria-label'));
      await d.locator('.cl-dialog-close').first().click({ timeout: 3000 }).catch(() => {});
      await p.waitForTimeout(200);
    }
    return { closed };
  };

  // 그리드를 열 이름 → 값 객체 목록으로 읽는다.
  const readGrid = (p, label) => p.evaluate(label => {
    const g = [...document.querySelectorAll('[role=grid]')].filter(e => e.getBoundingClientRect().width && (!label || (e.getAttribute('aria-label') || '').includes(label)))[0];
    if (!g) return null;
    const clean = s => (s || '').replace(/\s+/g, ' ').trim();
    const heads = {};
    g.querySelectorAll('[role=columnheader]').forEach(h => { heads[h.getAttribute('data-cellindex')] = clean(h.getAttribute('aria-label') || h.innerText); });
    return [...g.querySelectorAll('[role=row]')].filter(r => r.querySelector('[role=gridcell]')).map(r => {
      const o = {};
      r.querySelectorAll('[role=gridcell]').forEach(c => { const k = heads[c.getAttribute('data-cellindex')], v = clean(c.innerText); if (k && v) o[k] = v; });
      return o;
    }).filter(o => Object.keys(o).length);
  }, label);
