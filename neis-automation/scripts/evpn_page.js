// EVPN 웹 화면과 업무포털 로그인 화면을 여는 단계 (Playwright run_code용, 사용법은 references/EVPN.md)
//   { "step": "open" }     EVPN 접속 페이지 → 안내 팝업 닫기 → 설치·실행 Yes 확인. 로그인은 사용자가 한다
//   { "step": "portal" }   연결된 뒤 업무포털 로그인 화면 → 인증서 창이 뜰 때까지. 암호는 사용자가 넣는다
//   { "step": "portal", "waitLogin": 100 }   위와 같고, 로그인이 끝나면 logged-in 으로 바로 돌아온다
// 아래 주소는 모두 서울 예다. 다른 시도는 소속 교육청의 주소로 바꾼다.
// 비밀번호 칸의 값은 읽지 않는다. 멈추면 status에 이유가 담긴다.
async (page) => {
  /*LIB*/
  const cfg = null/*CFG*/;
  const grant = async (p, origins) => {
    const cdp = await ctx.newCDPSession(p);
    const { targetInfo: { browserContextId } } = await cdp.send('Target.getTargetInfo');   // 분리된 창에서도 권한이 걸리게 한다
    for (const origin of origins) for (const q of ['localNetworkAccess', 'localNetwork', 'loopbackNetwork'])
      await cdp.send('Browser.grantPermissions', { origin, permissions: [q], browserContextId }).catch(() => {});
  };
  const end = (status, more) => ({ status, marks, totalMs: Date.now() - T0, ...more });

  if (cfg && cfg.step === 'open') {
    const p = ctx.pages().find(x => x.url().includes('evpn.')) || page;
    await p.bringToFront();
    await grant(p, ['https://evpn.sen.go.kr']);
    const ok = await p.goto('https://evpn.sen.go.kr/', { waitUntil: 'domcontentloaded', timeout: 20000 }).catch(e => ({ err: e.message.split('\n')[0] }));
    if (ok && ok.err) return end('page-not-open', { note: ok.err });
    mark('페이지');
    const st = () => p.evaluate(() => Object.fromEntries(['install', 'running', 'connect'].map(k => [k, document.getElementById(k + '_status')?.textContent.trim()])));
    const s = await until(async () => { const v = await st(); return v.running === 'Yes' ? v : null; }, 10000);
    // 안내 팝업은 0.1초 뒤에 뜨고 화면 전체의 마우스 클릭을 삼킨다
    await p.evaluate(() => { if (typeof closePop === 'function') closePop(); document.getElementById('closeBtn')?.click(); }).catch(() => {});
    mark('상태');
    if (!s) return end('client-off', { state: await st(), note: 'evpn.ps1 -Action Start 로 클라이언트를 먼저 켠다' });
    if (s.connect === 'Yes') return end('already-connected', { state: s });
    await p.locator('#username').focus().catch(() => {});
    return end('ready', { state: s, next: '사용자 웹 로그인' });
  }

  if (cfg && cfg.step === 'portal') {
    await grant(page, ['https://sen.eduptl.kr', 'https://idp1-sen.neis.go.kr:9443', 'https://sen.neis.go.kr', 'https://klef.sen.go.kr']);
    const r = await page.goto('https://sen.eduptl.kr/bpm_lgn_lg00_001.do', { waitUntil: 'domcontentloaded', timeout: 20000 }).catch(e => ({ err: e.message.split('\n')[0] }));
    if (r && r.err) return end('portal-not-open', { note: r.err + ' / evpn.ps1 -Action Wait 로 연결부터 확인' });
    mark('페이지');
    const alerts = [], onDialog = async d => { alerts.push(d.message().slice(0, 200)); await d.accept().catch(() => {}); };
    page.on('dialog', onDialog);
    try {
      // 보안 프로그램 로딩 막은 문서가 다 열린 뒤에 늦게 덮인다. 한 번 덮였다 걷히거나 2초 동안 안 덮여야 준비된 것이다
      let seen = false, clear = 0;
      const idle = async () => {
        if (/bpm_man/.test(page.url())) return true;
        const v = await page.evaluate(() => [document.readyState === 'complete', [...document.querySelectorAll('.isloading-overlay')].some(o => getComputedStyle(o).display !== 'none')]);
        if (v[1]) { seen = true; clear = 0; return false; }
        if (!v[0]) return false;
        clear = clear || Date.now();
        return Date.now() - clear > (seen ? 200 : 2000);
      };
      if (!await until(idle, 30000)) return end('overlay-stuck', { alerts, note: '크롬의 로컬 네트워크 접근 허용 창이 떠 있는지 사용자에게 확인(F6)' });
      mark('준비');
      // 이미 로그인되어 있으면 로그인 화면 대신 업무포털 메인으로 넘어간다
      const inside = () => /bpm_man/.test(page.url());
      if (inside()) return end('already-logged-in', { alerts });
      const shown = () => page.locator('#kc_cert_list').isVisible();
      const clicked = await Promise.race([page.locator('#btnLgn').click({ timeout: 12000 }).then(() => true, () => false), page.waitForURL(/bpm_man/, { timeout: 12000 }).then(() => true, () => false)]);
      if (inside()) return end('already-logged-in', { alerts });
      if (!clicked && !await shown()) return end('click-failed', { alerts });
      mark('누름');
      if (!await until(async () => await shown() || alerts.length, 15000) || alerts.length) return end('no-cert-window', { alerts });
      mark('인증서 창');
      // waitLogin(초)을 주면 사용자가 로그인을 마칠 때까지 지켜보다가 바로 돌아온다
      if (cfg.waitLogin && await until(async () => inside() && await page.evaluate(() => document.readyState === 'complete'), cfg.waitLogin * 1000)) { mark('로그인'); return end('logged-in', { alerts }); }
      return end('ready', { alerts, next: '사용자 인증서 암호 입력' });
    } finally { page.off('dialog', onDialog); }
  }
  return { status: 'no-config' };
}
