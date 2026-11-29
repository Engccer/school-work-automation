# ego lite 경로

ego lite 브라우저와 `ego-browser` CLI로 업무포털과 K-에듀파인 목록 화면을 다룰 때 Playwright 경로와 달라지는 점만 적는다. 문서 창(WXSClient) 안은 브라우저와 관계없으므로 SKILL.md 5단계 이후를 그대로 따른다.

## 실행

- 작업 전에 `ego-browser skill`로 설치된 버전의 사용법을 읽는다.
- PowerShell에서는 UTF-8 `.mjs` 파일을 만들어 `ego-browser nodejs -e "await import('file:///C:/.../round-01.mjs')"`로 실행한다. 회차마다 새 파일을 쓴다. 작업 공간(TaskSpace)과 탭 이름(`p1`, `p2`)은 회차를 넘어 유지되고, 스크립트 변수는 유지되지 않는다.
- 로그인(EVPN 웹, AXGATE 클라이언트, 업무포털 인증서)은 `task.handOff()`로 사용자에게 넘긴다. 사용자가 마쳤다고 하면 `takeOverTaskSpace(<id>)`로 이어받는다.
- 같은 계정으로 다른 브라우저(Playwright 크롬 등)에서 업무포털에 로그인하면 ego lite 쪽 세션이 끊겨, 다음 이동이 SSO 오류 화면(`error.jsp?errorCode=1800`)으로 간다. 두 브라우저를 번갈아 쓸 때는 쓰는 쪽에서 다시 로그인한다.
- 페이지를 불러오는 중에 `waitForFunction`의 조건식이 예외를 내면 다시 시도하지 않고 바로 실패한다. `document.body?.innerText`처럼 빈 값을 견디게 쓴다.
- ego lite 창에는 스페이스가 여럿 있을 수 있다. 에이전트 작업 공간에는 「Need your action」 표시가 붙는다. 로그인은 그 스페이스 안에서 해야 이어받을 수 있으므로, 사용자에게 Alt+S로 그 스페이스로 옮기라고 안내한다.

## 로컬 네트워크 접근 허용

- EVPN(`evpn.sen.go.kr`), 업무포털(`sen.eduptl.kr`), K-에듀파인(`klef.sen.go.kr`)은 PC 프로그램(AXGATE, KCase, VeraPort)에 처음 연결할 때 사이트마다 접근 허용 창을 한 번씩 띄운다. ego lite는 이 창을 감지하면 `A browser permission prompt for local network access has appeared` 오류로 멈추고 제어를 사용자에게 넘긴다. 사용자가 F6으로 [허용]을 누르면 이어받는다. 한 번 허용한 사이트는 다시 묻지 않았다.
- ego lite에는 `Browser.grantPermissions`가 없다(`'Browser.grantPermissions' wasn't found`). Playwright 경로의 CDP 권한 부여는 쓸 수 없고, 사용자가 [허용]을 누르는 것이 유일한 방법이다.
- 허용 여부는 페이지에서 `navigator.permissions.query({ name: "local-network-access" })`와 `"loopback-network"`가 `granted`인지로 본다.
- 허용 전에는 EVPN 상태가 설치·실행·연결 모두 No로 나오고, K-에듀파인 `main.do`는 「통합설치 프로그램이 설치되지 않았습니다」 alert를 띄운다. 미설치로 판단하지 않는다.

## EVPN 클라이언트 호출

- [VPN 실행](`runVpnBtn2.click()`)은 탭을 `axvpn://connect?...`로 보낸다. ego lite는 외부 앱 주소를 Windows에 넘기지 않아 탭이 `ERR_UNKNOWN_URL_SCHEME` 오류 화면이 되고, 크롬의 외부 앱 열기 확인창도 뜨지 않는다.
- 우회: 오류 탭의 `page.info().title`이 `axvpn://` 주소 그대로다. 이 값을 파일로 받아 PowerShell `Start-Process <주소>`로 열면 AXGATE 로그인 창이 뜬다(`HKCR\axvpn`이 AxgateVpnClient.exe에 연결되어 있다). 탭은 `history.back()`으로 EVPN 화면에 돌린다. 이렇게 돌아가면 웹 로그인이 유지된다.
- 주소에는 1회용 값이 들어 있으므로 화면에 출력하지 않고, 쓰고 나면 파일을 지운다.
- 연결 판정은 [EVPN.md](../../neis-automation/references/EVPN.md)와 같다(TAP 어댑터 Up, 포털 443 응답).

## 업무포털에서 K-에듀파인으로

- 로그인 화면에서는 `loc=role:button[name='교육행정 전자서명 인증서 로그인']`을 눌러 인증서 창을 띄운 뒤 사용자에게 넘긴다.
- 메인에 공지 팝업이 있으면 [K-에듀파인] 클릭이 `<div> intercepts pointer events`로 실패한다. `text=전체닫기`를 먼저 누른다.
- [K-에듀파인]은 `a.menuBtn:text-is("[K-에듀파인]")`이다. 클릭 전에 `page.waitForEvent("popup")`을 걸어 새 탭(`p2`)을 받는다.
- 허용 전에 뜬 `main.do` alert는 렌더러를 멈춘다. 이때는 `page.info()`와 `evaluate`가 15초 뒤 `renderer is probably hung` 오류를 내지만 `page.acceptDialog()`로는 닫힌다. 닫은 뒤 `goto("https://klef.sen.go.kr/keris_ui/main.do")`로 다시 들어가면 메인이 4초 안에 열렸다.
- K-에듀파인 공지 팝업(Nexacro)은 id가 `...MainFrame.noticePopupN`이다. 보이는 팝업마다 `[id='<팝업 id>.form.divPopupBottom.form.btnClose']`를 누르면 된다. 팝업 다섯 개를 스크린샷 없이 4초 만에 닫았다.

## 문서등록대장 검색

- 메뉴는 `text="문서함"`, `text="문서등록대장"` 순으로 누른다. 화면을 연 뒤에는 같은 글자가 메뉴, 탭, 경로 표시에 세 번 나와 모호 오류가 난다. 다시 열 때는 업무 프레임의 `src`를 `https://klef.sen.go.kr/bms/cz/cb/dbx/retrieveDocRegistRegstrList.do?leftMenu=1`로 바꾼다.
- 업무 프레임은 `name`이 비어 있다. `[...document.querySelectorAll("iframe")].find(f => f.id.endsWith(".form.webWork_WebBrowser"))`로 찾고, `page.evaluate` 안에서 그 프레임의 `contentWindow`와 `contentDocument`를 쓴다(같은 출처라 접근된다).
- 입력은 `page.fill("#basicReportDe", "YYYY-MM-DD")`, `page.fill("#basicSj", 검색어)`처럼 선택자를 그대로 쓴다. 상위 문서에 없는 선택자는 프레임 안에서 찾아 준다. 내부 날짜 `#reportDe`는 조회할 때 표시값에서 옮겨지므로 조회 뒤에 범위를 확인한다.
- `fncSearch(1)`은 프레임 문서를 새로 불러온다. 호출 전에 프레임 창에 표지(`w.__old = 1`)를 달고, `page.waitForFunction`으로 표지가 사라지고 `readyState === "complete"`이며 `#sj` 값이 검색어와 같아질 때까지 기다린다. 옛 문서를 붙잡고 기다리면 결과가 검색어 하나씩 밀린다. 이 방식으로 검색어 다섯 개를 한 회차에 3.2초(검색어당 0.6~0.7초)에 돌렸다.
- 페이지당 건수는 `page.selectOption("#pageUnit", "100")`으로 바꾼다. 바꾸는 즉시 다시 조회되어 프레임이 새로 불리므로 같은 표지 방식으로 기다린다.
- 결과 행은 `input[name=docinfo]`가 있는 `tr`이다. 칸에는 문서번호, 제목, 기안자, 결재자, 등록일 등이 있으니 문서번호·제목·등록일만 꺼낸다.
- 6개월이 넘는 기간으로 조회하면 alert가 `page.info().dialog`에 문구와 함께 잡히고 `page.acceptDialog()`로 닫힌다. 이때 내부 날짜가 `2026-01-01`처럼 하이픈이 붙은 채 남으므로 날짜를 고쳐 다시 조회한다.
- alert가 열려 있으면 `evaluate`가 `PageDialogOpenedError: ... alert dialog ("<문구>") is open`으로 멈춘다. 열람이 제한된 문서의 제목을 누르면 「열람권한이 없습니다.」가 이렇게 뜬다. 문구를 확인하고 `acceptDialog()`로 닫는다.

## 문서 열기(WXSClient)

- 문서 제목을 누르면 업무 프레임이 `wxsclient://...`로 이동한다. ego lite에서는 문서 창이 뜨지 않고 프레임이 회색 오류 화면이 된다.
- 우회: 클릭 전에 `page.cdp("Page.enable")`을 부르고 `page.events()`로 버퍼를 비운다. 클릭 뒤 `page.events()`의 `Page.frameRequestedNavigation`에서 `wxsclient:` 주소를 꺼내 파일로 받고, `Start-Process <주소>`로 연다(`HKCR\wxsclient`가 WXSClient.exe에 연결되어 있다). 약 12초 뒤 문서 제목을 창 제목으로 한 문서 창이 떴다. 이후는 SKILL.md 5단계 「창 확인」부터 같다.
- 주소에는 세션 값이 들어 있으므로 출력하지 않고, 쓰고 나면 파일을 지운다.
- 오류 화면이 된 업무 프레임은 위의 `src` 재지정으로 되살린다.
