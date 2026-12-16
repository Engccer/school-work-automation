#Requires -Version 7.0
<#
  receive_doc.ps1 시험. mshta 로 가짜 문서 창과 대화상자를 띄우고 -ProcName mshta 로 그 프로세스만 다룬다.
  사용: pwsh -NoProfile -ExecutionPolicy Bypass -File scripts\tests\test_receive_doc.ps1   (종료 코드 0 = 통과)
#>
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
if (Get-Process WXSClient, mshta -ErrorAction SilentlyContinue) { '실제 문서 창이나 다른 mshta 가 떠 있어 시험하지 않음'; exit 2 }
$target = Join-Path $PSScriptRoot '..\receive_doc.ps1'
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('rcvtest' + [guid]::NewGuid().ToString('N').Substring(0, 8)); New-Item -ItemType Directory $tmp | Out-Null
$save = "$tmp\tmp"; $dest = "$tmp\최종 폴더"; $log = "$tmp\log.txt"; $fail = 0
function Check($name, $cond, $got) { if ($cond) { "PASS $name" } else { "FAIL $name :: $got"; $script:fail++ } }
$head = '<html><head><meta charset="utf-8"><meta http-equiv="X-UA-Compatible" content="IE=edge"><title>{0}</title>'
$title = '2026년 가짜 공문(1차) 안내'
function Save-Page($name, $t, $script, $body) { Set-Content -LiteralPath "$tmp\$name" -Encoding utf8BOM -Value (($head -f $t) + "<script>function msg(t,k){return new ActiveXObject('WScript.Shell').Popup(t,0,'웹 페이지 메시지',k);}$script</script></head><body>$body</body></html>") }
# 실제 ODT 와 같은 구조의 본문 파일
Add-Type -AssemblyName System.IO.Compression.FileSystem
$z = [IO.Compression.ZipFile]::Open("$tmp\src.odt", 'Create'); $w = [IO.StreamWriter]::new($z.CreateEntry('content.xml').Open()); $w.Write('<a><text:p>첫 문단 &amp; 내용</text:p><text:p>둘째 문단</text:p></a>'); $w.Dispose(); $z.Dispose()
$esc = { param($p) $p.Replace('\', '\\') }
Save-Page 'save1.html' '파일저장 | 업무관리시스템 -- 웹 페이지 대화 상자' 'function fncVerify(){showModalDialog("save2.html");}function fncClose(){window.close();}' '<input type=checkbox id=hwpsave checked><input type=checkbox id=attsave checked><input type=radio id=HWPDISTSAVE01 checked>'
# 폴더 고르기 창 대신, 첫 실행은 실제와 같은 제목의 Win32 창을 띄운다
Save-Page 'save2.html' '문서저장 -- 웹 페이지 대화 상자' ('var FileManager={selectFolderEx:function(a,b){new ActiveXObject("WScript.Shell").Popup("f",0,"폴더 찾아보기",1);return "";}};' +
  'function init(){var d=FileManager.selectFolderEx("x",1);if(!d){document.getElementById("pMsg").innerHTML="저장을 취소하였습니다.";return;}' +
  "new ActiveXObject('Scripting.FileSystemObject').CopyFile('$(& $esc "$tmp\src.odt")',d+'\\(본문) a.odt');document.getElementById('pMsg').innerHTML='결재문서들을 모두 저장하였습니다.';}" +
  'function fncClose(){window.close();}window.onload=function(){setTimeout(init,100);};') '<div id=pMsg></div>'
Save-Page 'card.html' 'K-에듀파인 -- 웹 페이지 대화 상자' ('var rows=[["[가카드] 가카드",0],["[교육행정서무관리] 교육행정서무관리",0],["[나카드] 나카드",0]];var n=0;' +
  'var ds={getRowCount:function(){return n;},getColumn:function(r,c){return rows[r][0];},setColumn:function(r,c,v){rows[r][1]=v;},set_rowposition:function(){}};' +
  'var form={divTkcrd:{form:{grdAList:{getBindDataset:function(){return ds;}}}},divAuth:{form:{btnAuthC01:{click:function(){for(var i=0;i<3;i++)if(rows[i][1]){window.returnValue=rows[i][0];window.close();}}}}}};' +
  'var nexacro={getApplication:function(){return {mainframe:{QuickViewFrame:{form:{Tab00:{Tabpage1:{form:form}}}}}};}};setTimeout(function(){n=3;},500);') ''
Save-Page 'proc.html' '문서처리 | 업무관리시스템 -- 웹 페이지 대화 상자' ('function fncVerify(){if(msg(dialogArguments.ask,1)==1){dialogArguments.log("PROCESSED");msg("정상적으로 처리되었습니다.",0);window.returnValue=1;window.close();}}') '<input type=radio id=docprocess checked>'
# HTA 의 alert 는 제목이 달라 실제와 같은 제목의 창을 msg() 로 띄운다
function Start-Doc([string]$Extra = '', [string]$CardXml = '') {
  Remove-Item $log -ErrorAction SilentlyContinue
  $js = "var cfg={ask:'문서를 결재하시겠습니까 ?',log:function(s){var f=new ActiveXObject('Scripting.FileSystemObject').OpenTextFile('$(& $esc $log)',8,true);f.WriteLine(s);f.Close();}};" +
    "var domHox1={xml:'<taskInfo>$CardXml</taskInfo>'};" +
    'function fncSavePC(){showModalDialog("save1.html");}' +
    'function fncChooseTkcrd(){var r=showModalDialog("card.html");if(r){domHox1.xml="<taskCard><cardName>"+r+"</cardName></taskCard>";}}' +
    'function fncProcessDoc(){if(showModalDialog("proc.html",cfg))window.close();}' + $Extra
  Save-Page 'doc.hta' '문서관리카드_' $js ("<script>document.getElementById=(function(g){return function(i){return i=='HSAttach1'?{getFilesCount:function(){return 1;},getFileName:function(){return '붙임.hwpx';}}:g.call(document,i);};})(document.getElementById);</script><input id=Sj value='$title'><li id=property><a href='#' onclick=`"this.parentNode.className='Lcurrent';return false;`">결재정보</a></li><input type=radio id=othbcLmtt1><input type=radio id=othbcLmtt2><input type=radio id=othbcLmtt3 checked>")
  $script:p = Start-Process mshta "`"$tmp\doc.hta`"" -PassThru
}
function Stop-Doc { Get-Process mshta -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep -Milliseconds 300 }
function Invoke-Rcv([string[]]$a) { $o = & powershell -STA -NoProfile -ExecutionPolicy Bypass -File $target -ProcName mshta -TimeoutSec 12 @a 2>&1 | Out-String; @{ code = $LASTEXITCODE; out = $o } }
$card = '[교육행정서무관리]'; $okCard = '<cardName>[교육행정서무관리] 교육행정서무관리</cardName>'
function Test-Processed { (Test-Path $log) -and (Get-Content $log -Raw) -match 'PROCESSED' }
try {
  Start-Doc
  $r = Invoke-Rcv @('-Action', 'Prepare', '-ExpectTitle', $title, '-Dest', $dest, '-TempDir', $save, '-Card', $card); $r.out
  Check '저장·본문 추출·카드 지정' ($r.code -eq 0 -and (Test-Path -LiteralPath "$dest\(본문) a.odt") -and $r.out -match '첫 문단 & 내용\r?\n둘째 문단' -and $r.out -match '첨부: 1 붙임.hwpx' -and $r.out -match '과제카드 확인: \[교육행정서무관리\]') $r.out
  Check 'Prepare 는 문서처리를 하지 않음' (-not (Test-Processed)) 'log'
  $r = Invoke-Rcv @('-Action', 'Process', '-ExpectTitle', $title, '-Card', $card); $r.out
  Check '문서처리' ($r.code -eq 0 -and (Test-Processed)) $r.out
  Stop-Doc; Start-Doc
  $r = Invoke-Rcv @('-Action', 'Process', '-ExpectTitle', $title, '-Card', $card)
  Check '카드 미지정이면 문서처리 안 함' ($r.code -eq 3 -and $r.out -match '과제카드가 다름' -and -not (Test-Processed)) $r.out
  $r = Invoke-Rcv @('-Action', 'Prepare', '-ExpectTitle', $title, '-Card', '[없는카드]')
  Check '없는 카드면 목록을 알리고 멈춤' ($r.code -eq 3 -and $r.out -match '나카드') $r.out
  Stop-Doc; Start-Doc -CardXml $okCard
  $r = Invoke-Rcv @('-Action', 'Process', '-ExpectTitle', '다른 공문', '-Card', $card)
  Check '제목이 다르면 문서처리 안 함' ($r.code -eq 3 -and $r.out -match '제목이 다름' -and -not (Test-Processed)) $r.out
  Stop-Doc; Start-Doc -CardXml $okCard -Extra 'cfg.ask="공개 문서 주의. 계속하시겠습니까?";'
  $r = Invoke-Rcv @('-Action', 'Process', '-ExpectTitle', $title, '-Card', $card)
  Check '낯선 확인창은 누르지 않음' ($r.code -eq 3 -and $r.out -match '공개 문서 주의' -and -not (Test-Processed)) $r.out
  Stop-Doc; Start-Doc -Extra 'fncSavePC=function(){msg("열람권한이 없습니다.",0);};'
  $r = Invoke-Rcv @('-Action', 'Prepare', '-ExpectTitle', $title, '-Dest', $dest, '-TempDir', $save)
  Check '저장이 막히면 문구를 알리고 멈춤' ($r.code -eq 3 -and $r.out -match '열람권한이 없습니다') $r.out
  Stop-Doc; New-Item -ItemType Directory -Force $dest | Out-Null; Set-Content -LiteralPath "$dest\(본문) a.odt" 'old'; Start-Doc
  $r = Invoke-Rcv @('-Action', 'Prepare', '-ExpectTitle', $title, '-Dest', $dest, '-TempDir', $save)
  Check '같은 이름의 다른 파일은 덮어쓰지 않음' ($r.code -eq 3 -and (Get-Content -LiteralPath "$dest\(본문) a.odt") -eq 'old') $r.out
  $r = Invoke-Rcv @('-Action', 'Process', '-ExpectTitle', $title)
  Check 'Process 에 카드가 없으면 인자 오류' ($r.code -eq 2) $r.out
} finally { Stop-Doc; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
if ($fail) { "실패 $fail 건"; exit 1 } else { '모두 통과' }
