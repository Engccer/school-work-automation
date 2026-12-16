// 나이스 나의지급명세서를 여러 달 한 번에 내려받는다 (조회 전용, Playwright run_code용. 사용법은 references/급여명세서.md)
//   { "months": ["2026-10", "2026-11"], "formats": ["pdf", "xlsx"], "dir": "C:/작업폴더/.playwright-mcp" }
// 달마다 조회 → 저장하고 `급여명세서_YYYY-MM.<확장자>`로 이름을 붙인다. 파일 속 달은 payslip_csv.py의 ym으로 대조한다.
async (page) => {
  /*LIB*/
  const cfg = null/*CFG*/;
  if (!cfg || !cfg.months || !cfg.months.length || !cfg.dir) return { status: 'no-config' };
  const BTN = { pdf: 'PDF 파일로 저장', xlsx: 'Microsoft Excel 파일로 저장' }, formats = cfg.formats || ['pdf', 'xlsx'];
  if (formats.some(f => !BTN[f])) return { status: 'bad-format' };
  const o = await openSystem('나이스');
  if (o.status) return { status: o.status, note: o.note, alerts: o.alerts, marks };
  const p = o.p, n = await closeNotices(p, '나이스'), files = [];
  const end = (status, more) => ({ status, files, marks, totalMs: Date.now() - T0, ...more });
  if (n.blocked) return end('unexpected', { text: n.blocked });

  const month = p.locator('input[aria-label="급여지급월"]:visible'), kind = p.locator('[role=combobox][aria-label^="급여구분"]:visible');
  // 메뉴: [급여] 아래에 다시 [급여]가 있다. n번째를 누르고, 화면 밖이면 먼저 스크롤한다
  const at = (t, n) => p.evaluate(([t, n]) => {
    const e = [...document.querySelectorAll('.cl-sidenavigation-item')].filter(e => { const r = e.getBoundingClientRect();
      return r.width && r.height && e.textContent.replace(/\s*\d+단계.*$/s, '').trim() === t; })[n];
    if (!e) return null; e.scrollIntoView({ block: 'center' });
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
  }, [t, n]);
  const menu = async (t, n) => { if (!await until(() => at(t, n), 6000)) return false;
    await p.waitForTimeout(250); const a = await at(t, n); await p.mouse.click(a.x, a.y); return true; };
  if (!await has(month)) {
    if (!await at('나의지급명세서', 0)) {
      if (!await at('급여', 1) && !await menu('급여', 0)) return end('menu-not-found');
      if (!await menu('급여', 1)) return end('menu-not-found');
    }
    if (!await menu('나의지급명세서', 0)) return end('menu-not-found');
    if (!await until(() => has(month), 15000)) return end('screen-not-open');
    await p.waitForTimeout(500);
  }
  mark('화면');

  const viewer = async () => { for (const f of p.frames()) if (f !== p.mainFrame() && await f.evaluate(() => !window.__old && !!document.querySelector('#crownix-toolbar-save') &&
    !!document.querySelector('canvas') && /\/ ?[1-9]/.test(document.body.innerText) && !/Loading/.test(document.body.innerText)).catch(() => false)) return f; return null; };
  for (const ym of cfg.months) {
    const [y, m] = ym.split('-').map(Number);
    if (await month.inputValue() !== ym) {
      await p.locator('[role=button][aria-label="달력으로 날짜 선택"]:visible').first().click();
      const cal = p.locator('.cl-calendar-month:visible').last(), year = async () => +(await cal.locator('.cl-calendar-header-text').innerText());
      if (!await until(() => has(cal), 5000)) return end('calendar-not-open', { month: ym });
      for (let i = 0; i < 10 && await year() !== y; i++) { await cal.locator(await year() > y ? '.cl-calendar-header-prev' : '.cl-calendar-header-next').click(); await p.waitForTimeout(200); }
      await cal.locator(`.cl-calendar-content-month[aria-label$="${m}월, ${y}"]`).filter({ hasText: new RegExp(`^\\s*${m}\\s*$`) }).click();
      if (!await until(async () => await month.inputValue() === ym, 5000)) return end('month-not-set', { month: ym });
      await p.waitForTimeout(700);      // 급여구분은 서버에 물어 다시 채워진다
    }
    const k = (await kind.innerText()).trim();
    if (!k || /급여작업없음/.test(k)) { files.push({ month: ym, skipped: k || '급여구분 빈칸' }); continue; }
    for (const f of p.frames()) if (f !== p.mainFrame()) await f.evaluate(() => { window.__old = 1; }).catch(() => {});   // 앞 달 뷰어와 구분
    await p.locator('[role=button]:visible').filter({ hasText: /^\s*조회\s*$/ }).first().click();
    const v = await until(viewer, 25000);
    if (!v) return end('viewer-not-ready', { month: ym, kind: k });
    for (const fmt of formats) {
      const s = Date.now(), item = v.locator(`button[title="${BTN[fmt]}"]`);
      if (!await item.isVisible()) await v.locator('#crownix-toolbar-save > button').first().click();
      if (!await until(() => item.isVisible(), 3000)) return end('save-menu-not-open', { month: ym });
      const [d] = await Promise.all([p.waitForEvent('download', { timeout: 30000 }), item.click()]);
      const path = `${cfg.dir}/급여명세서_${ym}.${fmt}`;
      await d.saveAs(path); files.push({ month: ym, kind: k, fmt, ms: Date.now() - s });
    }
    mark(ym);
  }
  return end('ok');
}
