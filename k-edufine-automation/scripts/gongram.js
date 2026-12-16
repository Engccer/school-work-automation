// 공람대기 목록 읽기와 일괄처리 (Playwright run_code용, 사용법은 references/공람.md)
// 먼저 open_screen.js 로 {"system":"K-에듀파인","menu":["공람","공람대기"]} 화면을 열어 둔다.
//   { "step": "list", "from": "2026-03-01" }            기간 안의 공람대기 전체를 .playwright-mcp/gongram.json 으로 저장
//   { "step": "select", "from": "…", "numbers": ["10001"] }   접수번호로 행을 골라 [PC저장]을 누른다. 이어서 save_docs.ps1
//   { "step": "process", "from": "…", "ids": ["B10…"], "batch": 50 }   ids 에 든 문서만 읽음 처리한다. 사용자 승인 뒤에만 돌린다
async (page) => {
  /*LIB*/
  const cfg = null/*CFG*/;
  const ASK = '선택하신 공람문서를 일괄처리하시겠습니까?';
  const end = (status, more) => ({ status, marks, totalMs: Date.now() - T0, ...more });
  const p = ctx.pages().find(x => x.url().includes(SYS['K-에듀파인']));
  if (!cfg || !p) return { status: cfg ? 'screen-not-open' : 'no-config' };
  // 다른 스크립트가 걸어 둔 '모두 수락' 처리기가 남아 있으면 확인창이 저절로 눌린다
  p.removeAllListeners('dialog');
  const frame = async () => { for (const f of p.frames().filter(f => /webWork_WebBrowser$/.test(f.name())).reverse())
    if (await f.evaluate(() => /retrieveCnrsWaitDocList/.test(location.pathname)).catch(() => false)) return f; return null; };
  if (!await frame()) return end('screen-not-open', { note: '공람 > 공람대기 화면을 먼저 연다' });

  // 화면 기본 기간은 최근 한 달이다. 기간을 넓히고 한 쪽에 모두 나오게 다시 조회한다
  const search = async () => {
    await (await frame()).evaluate(from => {
      window.__old = 1;
      document.getElementById('reportDe').value = from.replace(/-/g, '');
      document.getElementById('basicReportDe').value = from;
      const u = document.getElementById('pageUnit');
      if (![...u.options].some(o => o.value === '1000')) u.add(new Option('1000', '1000'));
      u.value = '1000';
      setTimeout(() => fncSearch(1), 30);
    }, cfg.from);
    return until(async () => { const f = await frame();
      return f && await f.evaluate(() => !window.__old && document.readyState === 'complete' && /총 [\d,]+건/.test(document.body.innerText)) ? f : null; }, 30000);
  };
  const read = f => f.evaluate(() => ({
    total: +document.body.innerText.match(/총 ([\d,]+)건/)[1].replace(/,/g, ''),
    from: document.getElementById('reportDe').value,
    rows: [...document.querySelectorAll('input[name=docinfo]')].map(i => {
      const tr = i.closest('tr'), c = [...tr.cells].map(x => x.innerText.replace(/\s+/g, ' ').trim());
      const id = (tr.innerHTML.match(/doCallClientApp\(0,\s*(?:'|&#39;)(\w+)/) || [])[1] || '';
      return { id, kind: c[2], no: c[3], title: c[4], org: c[5], by: c[6], drafted: c[8], arrived: c[9] };
    }) }));

  let f = await search();
  if (!f) return end('search-timeout');
  let r = await read(f); mark('조회');
  if (r.from !== cfg.from.replace(/-/g, '') || r.rows.length !== r.total || r.rows.some(x => !x.id)) return end('list-mismatch', { total: r.total, rows: r.rows.length, from: r.from });

  if (cfg.step === 'list') {
    const tab = ctx.pages().find(x => x.url().includes('eduptl.kr')) || p;     // run_code 에는 파일 쓰기가 없어 내려받기로 저장한다
    const [d] = await Promise.all([tab.waitForEvent('download', { timeout: 10000 }), tab.evaluate(s => {
      const a = document.createElement('a'); a.href = URL.createObjectURL(new Blob([s], { type: 'application/json' }));
      a.download = 'gongram.json'; document.body.appendChild(a); a.click(); a.remove(); }, JSON.stringify(r.rows))]);
    await d.saveAs('.playwright-mcp/gongram.json');
    return end('ok', { total: r.total, file: '.playwright-mcp/gongram.json' });
  }
  const check = (f, ids) => f.evaluate(ids => { let n = 0;
    document.querySelectorAll('input[name=docinfo]').forEach(i => { const id = (i.closest('tr').innerHTML.match(/doCallClientApp\(0,\s*(?:'|&#39;)(\w+)/) || [])[1];
      i.checked = ids.includes(id); if (i.checked) n++; }); return n; }, ids);
  const press = (f, what) => f.evaluate(what => { const a = [...document.querySelectorAll('a')].filter(a => a.offsetParent && ((a.getAttribute('onclick') || '') + (a.getAttribute('href') || '')).includes(what));
    if (a.length !== 1) return false; setTimeout(() => a[0].click(), 30); return true; }, what);

  if (cfg.step === 'select') {
    const hit = r.rows.filter(x => cfg.numbers.includes(x.no.split('-').pop()));
    if (hit.length !== cfg.numbers.length) return end('number-mismatch', { found: hit.map(x => x.no) });
    if (await check(f, hit.map(x => x.id)) !== hit.length) return end('check-mismatch');
    if (!await press(f, 'doCallFileManager(HCLTAPP_FILESAVE)')) return end('button-not-found');
    return end('pressed', { docs: hit.map(x => `${x.no} ${x.title}`), next: 'save_docs.ps1. 다시 누르지 않는다' });
  }

  if (cfg.step === 'process') {
    const here = new Set(r.rows.map(x => x.id)), todo = cfg.ids.filter(x => here.has(x)), before = r.total, size = cfg.batch || 50, done = [];
    for (let i = 0; i < todo.length; i += size) {
      const part = todo.slice(i, i + size), seen = [];
      if (await check(f, part) !== part.length) return end('check-mismatch', { done: done.length });
      const h = async d => { seen.push(d.message()); await (d.type() === 'confirm' && d.message().trim() === ASK && seen.length === 1 ? d.accept() : d.dismiss()).catch(() => {}); };
      p.on('dialog', h);
      const ok = await press(f, 'fncProcessBnde()');
      await until(() => seen.length, 8000);
      // 처리가 끝나면 화면이 스스로 새로 고쳐진다. 고정 시간 대신 고른 문서가 목록에서 빠지는지로 판단한다
      const gone = ok && seen.length === 1 && seen[0].trim() === ASK && await until(async () => {
        const g = await frame(); return g && await g.evaluate(ids => document.readyState === 'complete' && /총 [\d,]+건/.test(document.body.innerText) && !ids.some(x => document.body.innerHTML.includes(x)), part); }, 30000);
      p.off('dialog', h);
      if (!gone) return end('stopped', { dialogs: seen, done: done.length, note: '다시 누르지 말고 목록부터 조회한다' });
      f = await search(); if (!f) return end('search-timeout', { done: done.length });
      r = await read(f);
      if (part.some(x => r.rows.some(y => y.id === x))) return end('still-listed', { done: done.length });
      done.push(...part);
    }
    mark('처리');
    return end('ok', { before, asked: cfg.ids.length, notListed: cfg.ids.length - todo.length, processed: done.length, after: r.total });
  }
  return end('no-step');
}
