// confirm_chain.js 모의 시험. 나이스에 접속하지 않고 가짜 화면에서만 돈다.
// 사용: node scripts/tests/test_confirm_chain.mjs   (종료 코드 0 = 통과)
// playwright-core는 전역 설치분을 찾는다. 다른 위치면 PLAYWRIGHT_CORE에 폴더를 준다.
import { createRequire } from 'node:module';
import { readFileSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
const here = dirname(fileURLToPath(import.meta.url));
const core = [process.env.PLAYWRIGHT_CORE,
  join(process.env.APPDATA || '', 'npm/node_modules/playwright/node_modules/playwright-core'),
  join(process.env.APPDATA || '', 'npm/node_modules/playwright-core')].find(p => p && existsSync(p));
if (!core) { console.log('ABORT: playwright-core 없음'); process.exit(2); }
const { chromium } = createRequire(import.meta.url)(core);
const src = readFileSync(join(here, '../confirm_chain.js'), 'utf8').replace(/^(\s*\/\/.*\r?\n)+/, '');
const run = eval(src);

const html = `<body><div role="dialog" class="cl-dialog"><div role="button" onclick="go()"><div class="cl-text">상신</div></div></div>
<div role="grid"><div role="row">머리글</div></div><script>
let n=0; window.pressed=[];
function show(text,btns,next,move){const d=document.createElement('div');d.className='cl-dialog modal-msg';d.setAttribute('role','dialog');d.setAttribute('data-ndid','n'+(++n));
 d.style.cssText='position:fixed;left:200px;top:'+(move?100:200)+'px;width:300px;height:150px;background:#eee';
 d.innerHTML='<div class="cl-dialog-header"><div class="cl-text">확인</div></div><div class="cl-dialog-body"><div class="cl-text">'+text+'</div><div class="cl-text"></div></div>';
 for(const b of btns){const e=document.createElement('div');e.setAttribute('role','button');e.innerHTML='<div class="cl-text">'+b+'</div>';e.style.cssText='display:inline-block;width:60px;height:30px';
  e.onclick=()=>{window.pressed.push(text+'/'+b);if(window.stuck)return;d.remove();if(b==='확인'&&next)next();};d.querySelector('.cl-dialog-body').append(e);}
 document.body.append(d); if(move)setTimeout(()=>d.style.top='300px',120);}
function fin(){show('상신을 완료하였습니다.',['확인'],()=>setTimeout(()=>{const r=document.createElement('div');r.setAttribute('role','row');r.textContent='육아시간 2026-01-05 08:30 상신(진행)';document.querySelector('[role=grid]').append(r);},300));}
function ask(){setTimeout(()=>show('상신하겠습니까?',['확인','취소'],()=>setTimeout(fin,400),true),300);}
function go(){window.pressed.push('상신');window.absent?setTimeout(()=>show('부재중인 결재자가 있습니다<br>계속 진행하겠습니까?',['확인','취소'],ask),200):ask();}
</script>`;
const base = { start: '상신', press: ['^상신하겠습니까\\?$'], done: '^상신을 완료하였습니다\\.?$', timeoutMs: 1500 };
const browser = await chromium.launch({ channel: 'msedge', headless: true });
let fail = 0;
const check = (name, ok, got) => { console.log((ok ? 'PASS ' : 'FAIL ') + name + (ok ? '' : ' ' + JSON.stringify(got))); if (!ok) fail++; };
async function scene(cfg, setup) {
  const page = await browser.newPage(); await page.setContent(html);
  if (setup) await page.evaluate(setup);
  if (cfg) await page.evaluate(c => { window.__neisChain = c; }, cfg);
  const r = await run(page); const pressed = await page.evaluate(() => window.pressed);
  const left = await page.evaluate(() => typeof window.__neisChain); await page.close(); return { r, pressed, left };
}
let s = await scene({ ...base, expect: ['2026-01-05 08:30', '상신(진행)'] });
check('두 창을 이어 누르고 목록 행까지 확인', s.r.status === 'done' && /상신\(진행\)/.test(s.r.row) && s.pressed.length === 3, s);
check('3초 안에 끝남', s.r.totalMs < 3000, s.r.totalMs);
check('설정은 한 번 쓰고 지워짐', s.left === 'undefined', s.left);
s = await scene(base, () => { window.absent = true; });
check('허용하지 않은 창은 누르지 않고 멈춤', s.r.status === 'unexpected' && /부재중/.test(s.r.text) && s.pressed.join() === '상신', s);
s = await scene({ ...base, press: ['^부재중인 결재자가 있습니다', ...base.press] }, () => { window.absent = true; });
check('허용하면 세 창을 이어 누름', s.r.status === 'done' && s.pressed.length === 4, s);
s = await scene(null);
check('설정이 없으면 아무것도 누르지 않음', s.r.status === 'no-config' && !s.pressed.length, s);
s = await scene(base, () => show('다른 알림', ['확인']));
check('시작 전에 창이 떠 있으면 멈춤', s.r.status === 'unexpected' && !s.pressed.length, s);
s = await scene(base, () => { window.go = () => window.pressed.push('상신'); });
check('창이 안 뜨면 시간 초과, 버튼은 한 번만', s.r.status === 'timeout' && s.pressed.length === 1, s);
s = await scene(base, () => { document.querySelector('[role=dialog]').append(document.querySelector('[role=button]').cloneNode(true)); });
check('시작 버튼이 둘이면 누르지 않음', s.r.status === 'start-not-found' && !s.pressed.length, s);
s = await scene(base, () => { const b = document.querySelector('[role=button]').cloneNode(true); b.style.cssText = 'position:absolute;top:5000px'; document.querySelector('[role=dialog]').append(b); });
check('화면 밖에 같은 버튼이 있으면 보이는 것만 누름', s.r.status === 'done' && s.pressed.length === 3, s);
s = await scene(base, () => { window.stuck = true; });
check('창이 안 닫혀도 다시 누르지 않음', s.r.status === 'not-closed' && s.pressed.length === 2, s);
// pw_build.py로 설정을 끼워 넣은 경우: 나이스 탭을 찾아 쓰고, 같은 파일은 두 번 누르지 않는다
{
  const built = eval(src.replace('null/*CFG*/', JSON.stringify(base)));
  const ctx = await browser.newContext(); const other = await ctx.newPage(), neis = await ctx.newPage();
  await ctx.route('**/*', r => r.fulfill({ contentType: 'text/html; charset=utf-8', body: html }));
  await neis.goto('https://x.neis.go.kr/jsp/main.jsp');
  const r = await built(other), n = await neis.evaluate(() => window.pressed.length), r2 = await built(other);
  check('설정을 끼워 넣으면 나이스 탭에서 처리', r.status === 'done' && n === 3, { r, n });
  check('같은 설정을 다시 돌리면 누르지 않음', r2.status === 'already-run' && await neis.evaluate(() => window.pressed.length) === 3, r2);
  await neis.close(); const r3 = await built(other);
  check('나이스 탭이 없으면 멈춤', r3.status === 'no-neis-tab', r3);
}
await browser.close();
console.log(fail ? `실패 ${fail}건` : '모두 통과'); process.exit(fail ? 1 : 0);
