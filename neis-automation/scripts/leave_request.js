// 근무상황 신청(육아시간·근무시간면제·조퇴 등)을 직전 완결 건 [복사]로 채운다 (Playwright run_code용)
// 사용법은 references/근무상황-신청.md 「한 번에 처리하기」. 개인근무상황관리 화면이 열린 뒤 실행한다.
//   1) { "step": "fill", "type": "육아시간", "start": "2026-01-05", "end": "2026-01-08", "from": "08:30", "to": "08:50",
//        "expect": {"일": "4", "시간": "0", "분": "20"} }          채우고 대조한 뒤 [승인요청] 앞에서 멈춘다
//   2) { "step": "line", "line": "결재선 이름", "approvers": ["검토자 이름", "결재자 이름"], "must": "2026-01-05 08:30" }
//        [승인요청] → [개인결재선] → [지정]까지. 결재선 그리드를 대조하고 [상신] 앞에서 멈춘다
//   3) { "step": "close" }  신청 창을 올리지 않고 닫는다
// [상신]은 confirm_chain.js가 맡는다. 이 스크립트는 [상신]을 누르지 않는다.
async (page) => {
  /*LIB*/
  const cfg = null/*CFG*/;
  const p = ctx.pages().find(x => x.url().includes(SYS['나이스']));
  if (!cfg || !p) return { status: cfg ? 'no-neis-tab' : 'no-config' };
  await p.bringToFront();
  const LIST = '근무상황목록';
  const end = (status, more) => ({ status, marks, totalMs: Date.now() - T0, ...more });
  const msg = async () => { const m = p.locator('[role=dialog].modal-msg:visible').last(); return await has(m) ? (await m.innerText()).replace(/\s+/g, ' ').trim() : null; };
  const stop = async status => end((await msg()) ? 'unexpected' : status, { text: await msg() });
  const btn = (scope, label) => scope.locator('[role=button]:visible').filter({ hasText: new RegExp(`^\\s*${label}\\s*$`) });   // 접근성 이름은 '복사(새 창 열림)'처럼 달라 글자로 찾는다
  const form = () => p.locator('[role=dialog]:visible', { has: p.locator('input[aria-label="신청기간 시작일자"]') }).last();
  const input = l => form().locator(`input[aria-label="${l}"]`).first();
  const combo = l => form().locator(`[role=combobox][aria-label^="${l},"]`).first();
  const valOf = l => input(l).inputValue(), comboOf = async l => (await combo(l).innerText()).trim();

  // 날짜는 달력으로만 들어간다. 보이는 달을 옮겨 가며 날짜 버튼(aria-label)을 누른다.
  const setDate = async (scope, label, ymd) => {
    const inp = scope.locator(`input[aria-label="${label}"]`).first();
    if (await inp.inputValue() === ymd) return true;
    const [y, m, d] = ymd.split('-').map(Number);
    const cal = p.locator('.cl-calendar:visible').last();
    const btnAt = await inp.evaluate(e => { const b = (e.closest('.cl-dateinput') || e.parentElement.parentElement).querySelector('.cl-dateinput-button'); const r = b.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; });
    await p.mouse.click(btnAt.x, btnAt.y);
    if (!await until(() => has(cal), 4000)) return false;
    for (let i = 0; i < 24; i++) {
      const h = (await cal.locator('.cl-calendar-header-text').innerText()).match(/(\d{4})\D+(\d+)/);
      const diff = (y - +h[1]) * 12 + m - +h[2];
      if (!diff) break;
      await cal.locator(diff > 0 ? '.cl-calendar-header-next' : '.cl-calendar-header-prev').click(); await p.waitForTimeout(120);
    }
    await cal.locator(`[role=button][aria-label^="${y}년 ${m}월 ${d}일 "]`).click({ timeout: 3000 });
    return !!await until(async () => await inp.inputValue() === ymd, 6000);
  };
  // 시·분 목록은 보이는 부분만 눌린다. 목록 안에서 휠로 옮긴 뒤 실제 클릭한다.
  const setCombo = async (label, want) => {
    if (await comboOf(label) === want) return true;
    await combo(label).click();
    const ok = await until(async () => {
      const b = await p.evaluate(v => {
        const V = e => e.getBoundingClientRect().height > 0, lb = [...document.querySelectorAll('[role=listbox]')].filter(V).pop(); if (!lb) return null;
        const o = [...lb.querySelectorAll('[role=option]')].filter(V), L = lb.getBoundingClientRect(), t = o.find(e => e.innerText.trim() === v);
        if (t) { const r = t.getBoundingClientRect(); if (r.y >= L.y - 2 && r.bottom <= L.bottom + 2) return { x: r.x + 20, y: r.y + r.height / 2 }; }
        return o.length ? { s: +v < +o[0].innerText ? -60 : 60, x: L.x + 20, y: L.y + L.height / 2 } : null;
      }, want);
      if (!b) return false;
      if (b.s) { await p.mouse.move(b.x, b.y); await p.mouse.wheel(0, b.s); return false; }
      await p.waitForTimeout(120); await p.mouse.click(b.x, b.y); return true;
    }, 12000, 130);
    return !!ok && !!await until(async () => await comboOf(label) === want, 4000);
  };

  if (cfg.step === 'close') {
    const f = form(); if (!await has(f)) return end('no-form');
    await f.locator('.cl-dialog-close').first().click();
    const gone = await until(async () => !await has(f), 5000);
    return gone ? end('closed') : stop('not-closed');
  }

  if (cfg.step === 'fill') {
    if (await has(p.locator('[role=dialog]:visible'))) return stop('dialog-open');
    const hm = `${cfg.from}`, pick = async () => {
      const rows = p.locator(`[role=grid][aria-label="${LIST}"] [role=row]`), all = await rows.evaluateAll(rs => rs.map(r => r.innerText.replace(/\s+/g, ' ')));
      const ok = all.map((t, i) => ({ t, i })).filter(x => x.t.includes(` ${cfg.type} `) && / 완결 /.test(x.t));
      const same = ok.filter(x => new RegExp(`\\d{4}-\\d\\d-\\d\\d ${hm} ~ \\d{4}-\\d\\d-\\d\\d ${cfg.to}`).test(x.t));
      const c = same[0] || ok[0]; return c ? { row: rows.nth(c.i), text: c.t } : null;
    };
    const all = await readGrid(p, LIST); if (!all) return stop('list-not-open');
    // 겹치는 신청이 이미 있으면 멈춘다. 취소된 건은 뺀다.
    const dup = all.filter(r => r['근무상황'] === cfg.type && !/취소|반려/.test(r['결재상태'] || '')).filter(r => {
      const m = (r['기간'] || '').match(/(\d{4}-\d\d-\d\d).*?~\s*(\d{4}-\d\d-\d\d)/); return m && m[1] <= cfg.end && m[2] >= cfg.start; });
    if (dup.length && !cfg.allowOverlap) return end('overlap', { rows: dup });
    let src = await pick();
    if (!src) {      // 이번 달 목록에 같은 유형의 완결 건이 없으면 조회 시작일을 두 달 앞으로
      const s = await p.locator('input[aria-label="기간 시작일자"]').first().inputValue(), [y, m] = s.split('-').map(Number), d = new Date(Date.UTC(y, m - 3, 1));
      if (!await setDate(p, '기간 시작일자', d.toISOString().slice(0, 10))) return stop('search-date-failed');
      await btn(p, '조회').first().click(); src = await until(pick, 10000);
      if (!src) return stop('no-source');
    }
    mark('원본');
    const marked = p.locator(`[role=grid][aria-label="${LIST}"] [role=gridcell] [role=checkbox][aria-checked=true]`);
    while (await has(marked)) { await marked.first().click(); await p.waitForTimeout(100); }
    const box = src.row.locator('[role=checkbox]'); await box.click();
    if (!await until(async () => await box.getAttribute('aria-checked') === 'true' && await marked.count() === 1, 3000)) return stop('check-failed');
    await btn(p, '복사').first().click({ timeout: 5000 });
    const from = src.text.match(/(\d{4}-\d\d-\d\d) \d\d:\d\d ~/)[1];
    if (!await until(async () => await has(form()) && await valOf('신청기간 시작일자') === from && await comboOf('근무상황소분류') === cfg.type, 10000)) return stop('form-not-open');
    mark('복사');
    // 복사 직후 사용현황 조회가 끝나며 폼을 다시 그린다. 값이 0.5초 그대로일 때까지 기다린다.
    const snap = () => form().evaluate(d => [...d.querySelectorAll('input,[role=combobox]')].map(e => e.value ?? e.innerText).join('|'));
    let prev = '', since = Date.now();
    await until(async () => { const s = await snap(); if (s !== prev) { prev = s; since = Date.now(); } return Date.now() - since > 500; }, 6000);

    // 시작일을 바꾸면 종료일이 따라 바뀌므로 시작 → 종료 순서
    if (!await setDate(form(), '신청기간 시작일자', cfg.start)) return stop('start-date-failed');
    await p.waitForTimeout(400);
    if (!await setDate(form(), '신청기간 종료일자', cfg.end)) return stop('end-date-failed');
    await p.waitForTimeout(250); mark('날짜');
    const want = { '시작 시': cfg.from.slice(0, 2), '시작 분': cfg.from.slice(3), '종료 시': cfg.to.slice(0, 2), '종료 분': cfg.to.slice(3) };
    for (const [k, v] of Object.entries(want)) if (!await setCombo(k, v)) return stop(`combo-failed:${k}`);
    const rep = form().locator('[role=checkbox][aria-label="일 반복"]'), multi = cfg.start !== cfg.end;
    if ((await rep.getAttribute('aria-checked') === 'true') !== multi) {
      await rep.click(); if (!await until(async () => (await rep.getAttribute('aria-checked') === 'true') === multi, 3000)) return stop('repeat-failed');
    }
    for (const [k, v] of Object.entries(cfg.text || {})) {      // 연락처·사유 등 바꿀 글자 칸
      await input(k).click({ clickCount: 3 }); await p.keyboard.insertText(v); await p.keyboard.press('Tab');
    }
    mark('시각');
    const read = async () => {
      const v = { '근무상황': await comboOf('근무상황소분류') };
      for (const l of ['신청기간 시작일자', '신청기간 종료일자', '일', '시간', '분', '연락처', '사유 또는 용무', '목적지']) v[l] = await has(input(l)) ? await valOf(l) : null;
      for (const l of Object.keys(want)) v[l] = await comboOf(l);
      if (await has(combo('자녀명'))) v['자녀명'] = await comboOf('자녀명');
      v['일반복'] = await rep.getAttribute('aria-checked'); return v;
    };
    const exp = { '신청기간 시작일자': cfg.start, '신청기간 종료일자': cfg.end, ...want, ...(cfg.expect || {}), ...(cfg.text || {}) };
    const diff = v => Object.entries(exp).filter(([k, x]) => String(v[k]) !== String(x)).map(([k, x]) => `${k}: ${v[k]} (기대 ${x})`);
    let v; await until(async () => { v = await read(); return !diff(v).length; }, 4000, 200);
    const usage = await form().evaluate(d => { const t = d.innerText.replace(/\s+/g, ' '), i = t.indexOf('근무상황사용현황'), j = t.indexOf('근무상황신청입력'); return i < 0 ? null : t.slice(i, j < 0 ? i + 400 : j).slice(0, 500); });
    return end(diff(v).length ? 'mismatch' : 'filled', { copiedFrom: src.text.trim(), values: v, diff: diff(v), usage, text: await msg() });
  }

  if (cfg.step === 'line') {
    const doc = p.locator('[role=dialog]:visible', { hasText: '기안내용' }).last();
    if (!await has(doc)) {
      if (!await has(form())) return stop('no-form');
      const b = btn(form(), '승인요청').first(); await b.scrollIntoViewIfNeeded(); await b.click();
      if (!await until(async () => await has(doc) && (await doc.innerText()).includes(cfg.must) && await has(doc.locator('[role=gridcell]', { hasText: '기안' })), 20000)) return stop('draft-not-open');
    }
    mark('기안화면'); await p.waitForTimeout(500);
    const names = async () => { const r = await doc.locator('[role=row]').evaluateAll(rs => rs.map(r => r.innerText.replace(/\s+/g, ' ').trim())); return r.filter(t => /^\d+ (기안|검토|결재|협조) /.test(t)); };
    const line = p.locator('[role=dialog]:visible', { hasText: '나의 결재선 목록' }).last();
    // 화면이 덜 실렸을 때의 첫 클릭은 무시된다. 창이 안 뜨면 한 번 더 누른다.
    for (let i = 0; i < 3 && !await has(line); i++) { await btn(doc, '개인결재선').first().click(); await until(() => has(line), 3000); }
    const row = line.locator('[role=row]', { hasText: cfg.line });
    if (!await until(async () => await row.count() >= 1, 8000)) return stop('line-not-found');
    if (await row.count() !== 1) return end('line-ambiguous', { count: await row.count() });
    await p.waitForTimeout(250); await row.click();
    // 누른 행과 다른 결재선이 실리는 일이 있어, 결재자가 모두 보일 때만 [지정]
    if (!await until(async () => { const t = await line.innerText(); return cfg.approvers.every(a => t.includes(a)); }, 6000)) return stop('line-mismatch');
    await btn(line, '지정').first().click();
    if (!await until(async () => !await has(line) && (await names()).length === cfg.approvers.length + 1, 8000)) return stop('line-not-applied');
    const got = await names(); mark('결재선');
    const right = cfg.approvers.every((a, i) => got[i + 1].includes(a));
    const body = (await doc.innerText()).replace(/\s+/g, ' '), j = body.indexOf('기안내용');
    return end(right ? 'ready-to-submit' : 'line-order-mismatch', { line: got, absent: got.filter(t => /부재/.test(t)), content: body.slice(j, j + 400) });
  }
  return end('unknown-step');
}
