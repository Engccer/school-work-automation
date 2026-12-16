// 교데통 제출자료 조회 (Playwright run_code용, neis-automation/scripts/pw_build.py로 만든다). 읽기만 한다.
//   { "query": "방과후", "tabs": ["기관접수대기", "내담당", "제출완료"] }   탭마다 열 이름 → 값 목록
//   { "query": "방과후", "open": "2026-0000000" }                          제출번호가 같은 건의 작성상세까지 열고 본문을 돌려준다
async (page) => {
  /*LIB*/
  const cfg = null/*CFG*/;
  if (!cfg) return { status: 'no-config' };
  const o = await openSystem('교데통');
  if (o.status) return { status: o.status, note: o.note, alerts: o.alerts, marks };
  const p = o.p, GRID = '데이터취합', n = await closeNotices(p, '교데통');
  const end = (status, more) => ({ status, tab: ctx.pages().indexOf(p), closed: n.closed, marks, totalMs: Date.now() - T0, ...more });
  if (n.blocked) return end('unexpected', { text: n.blocked });
  const idle = () => p.evaluate(() => !document.querySelector('.cl-progress-bar'));
  const q = p.locator('input[aria-label="집계자료명"]:visible').first();
  if (!await has(q)) {
    const item = p.locator('a.cl-navigationbar-listitem:visible', { hasText: '제출자료' }).first();
    for (let i = 0; i < 3 && !await has(item); i++) {       // 메뉴 버튼은 누를 때마다 열림과 닫힘이 바뀐다
      await p.locator('.cl-navigationbar-text:visible', { hasText: /^\s*데이터취합/ }).first().click(); await until(() => has(item), 2000);
    }
    await item.click({ timeout: 5000 });
    if (!await until(() => has(q), 15000)) return end('list-not-open');
  }
  const tabText = () => p.evaluate(() => [...document.querySelectorAll('[role=tab]')].filter(e => e.getBoundingClientRect().width).map(e => e.innerText.replace(/\s+/g, '')));
  const settled = async () => { await p.waitForTimeout(250); let last = '', since = Date.now();
    return until(async () => { const s = JSON.stringify([await tabText(), await readGrid(p, GRID)]), busy = !await idle() || /\(\)/.test(s);
      if (s !== last || busy) { last = s; since = Date.now(); } return Date.now() - since > 500; }, 15000); };
  await settled(); mark('목록');
  if ((await q.inputValue()) !== (cfg.query || '')) {
    await q.fill(cfg.query || ''); await q.press('Enter');
    if (!await settled()) return end('search-timeout');
  }
  mark('검색');
  const out = {}, want = cfg.tabs || ['내담당', '기관접수대기', '제출완료'];
  for (const t of want) {
    const tab = p.locator('[role=tab]:visible', { hasText: t }).first();
    if (!await has(tab)) { out[t] = null; continue; }
    if (await tab.getAttribute('aria-selected') !== 'true') { await tab.click(); if (!await settled()) return end('tab-timeout', { tab: t }); }
    out[t] = (await readGrid(p, GRID) || []).filter(r => !cfg.query || JSON.stringify(r).includes(cfg.query));
    if (cfg.open && out[t].some(r => r['제출번호'] === cfg.open)) {
      const link = p.locator('[role=grid]:visible [role=row]', { hasText: cfg.open }).first().locator('[role=gridcell]').filter({ hasText: '자세히 보기' }).first();
      const at = await link.evaluate(c => { const x = [...c.querySelectorAll('.cl-text,a')].filter(e => e.getBoundingClientRect().width)[0] || c, r = x.getBoundingClientRect(); return { x: r.x + Math.min(40, r.width / 2), y: r.y + r.height / 2 }; });
      await p.mouse.click(at.x, at.y);
      if (!await until(async () => /작성요령/.test(await p.evaluate(() => document.body.innerText)) && await idle(), 15000)) return end('detail-not-open', { lists: out });
      await p.waitForTimeout(500); mark('상세');
      const body = await p.evaluate(() => { const t = document.body.innerText.replace(/[ \t]*\n\s*/g, '\n'), i = t.lastIndexOf('데이터취합 작성상세'); return t.slice(Math.max(0, i)).slice(0, 6000); });
      const files = []; for (const f of p.frames().slice(1)) { const t = await f.evaluate(() => document.body ? document.body.innerText : '').catch(() => ''); if (t.trim()) files.push(t.replace(/\s+/g, ' ').slice(0, 600)); }
      return end('opened', { where: t, detail: body, files });
    }
  }
  return end(cfg.open ? 'open-not-found' : 'ok', { counts: await tabText(), lists: out });
}
