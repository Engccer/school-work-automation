#Requires -Version 7.0
<#
  draft_doc.ps1 시험. mshta 로 가짜 기안 창을 띄운다. 첨부 "열기" 창과 실제 마우스를 쓰는 팝업은 여기서 시험하지 않는다.
  사용: pwsh -NoProfile -ExecutionPolicy Bypass -File scripts\tests\test_draft_doc.ps1   (종료 코드 0 = 통과)
#>
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
if (Get-Process WXSClient, mshta -ErrorAction SilentlyContinue) { '실제 문서 창이나 다른 mshta 가 떠 있어 시험하지 않음'; exit 2 }
$target = Join-Path $PSScriptRoot '..\draft_doc.ps1'
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('drftest' + [guid]::NewGuid().ToString('N').Substring(0, 8)); New-Item -ItemType Directory $tmp | Out-Null
$log = "$tmp\log.txt"; $fail = 0
function Check($name, $cond, $got) { if ($cond) { "PASS $name" } else { "FAIL $name :: $got"; $script:fail++ } }
function Save-Page($name, $t, $script, $body) {
  Set-Content -LiteralPath "$tmp\$name" -Encoding utf8BOM -Value ("<html><head><meta charset=`"utf-8`"><meta http-equiv=`"X-UA-Compatible`" content=`"IE=edge`"><title>$t</title>" +
    "<script>function msg(t,k){return new ActiveXObject('WScript.Shell').Popup(t,0,'웹 페이지 메시지',k);}$script</script></head><body>$body</body></html>")
}
Save-Page 'proc.html' '문서처리 | 업무관리시스템 -- 웹 페이지 대화 상자' 'function fncVerify(){var c=dialogArguments;if(c.warn&&msg(c.warn,1)!=1)return;c.log("SUBMITTED");msg("정상적으로 처리되었습니다. 결재완료후 확인하세요.",0);window.returnValue=1;window.close();}' '처리구분 결재 대국민공개여부 부분공개'
function Start-Doc([string]$Extra = '', [string]$Line = '<participant><name>검토자</name></participant><participant><name>결재자</name></participant>') {
  Remove-Item $log -ErrorAction SilentlyContinue
  $js = "var F={'결재제목':'','본문':'','수신':'내부결재','공개여부':'비공개'},cfg={warn:'',log:function(s){var f=new ActiveXObject('Scripting.FileSystemObject').OpenTextFile('$($log.Replace('\','\\'))',8,true);f.WriteLine(s);f.Close();}};" +
    "var domHox1=new ActiveXObject('MSXML2.DOMDocument.6.0');domHox1.loadXML('<hox><docInfo><enforceType>enforcetype_not</enforceType><sendMethod/><taskInfo><taskCard><cardName>[가카드] 가카드</cardName></taskCard></taskInfo></docInfo><approvalFlow><participant><name>기안자</name></participant>$Line</approvalFlow></hox>');" +
    'function input_changed(e){F["결재제목"]=e.value;}var EDT={GetFieldList:function(){return "머리표어 로고 발신기관명 심볼 수신 경유 결재제목";},GetFieldText:function(n){return F[n]||"";},PutFieldText:function(n,v){F[n]=v;}};' +
    'function up(){if(msg("수신자를 지정하지 않으면 내부결재로 처리됩니다. 계속하시겠습니까?",1)!=1)return;if(showModalDialog("proc.html",cfg))window.close();}' + $Extra
  $opt = (1..3 | ForEach-Object { "<input type=radio name=L id=othbcLmtt$_ $(if ($_ -eq 3) {'checked'})>" }) + (1..8 | ForEach-Object { "<input type=checkbox id=othbcAt$_>" }) -join ''
  Save-Page 'doc.hta' '일반기안문 서식(가짜)_' $js ('<script>document.getElementById=(function(g){return function(i){return i=="HSAttach1"?{getFilesCount:function(){return 0;}}:i=="editor1"?{contentWindow:{document:{getElementById:function(){return EDT;}}}}:g.call(document,i);};})(document.getElementById);</script>' +
    '<input id=Sj onchange="input_changed(this)"><a id=sanctn href="#" onclick="up();return false;">결재올림</a><div id=HSFileBox></div>' + $opt)
  Start-Process mshta "`"$tmp\doc.hta`""
}
function Stop-Doc { Get-Process mshta -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep -Milliseconds 300 }
function Invoke-Drf([string]$act, $spec, [string[]]$more = @()) {
  ConvertTo-Json $spec -Depth 5 | Set-Content "$tmp\spec.json" -Encoding utf8
  $o = & powershell -STA -NoProfile -ExecutionPolicy Bypass -File $target -ProcName mshta -TimeoutSec 12 -Spec "$tmp\spec.json" -Action $act @more 2>&1 | Out-String; @{ code = $LASTEXITCODE; out = $o }
}
function Test-Submitted { (Test-Path $log) -and (Get-Content $log -Raw) -match 'SUBMITTED' }
Set-Content "$tmp\body.txt" -Encoding utf8 "관련: 시험`n1. `"따옴표`" & <꺾쇠>`n  가. 둘째 줄"
function New-Spec { [ordered]@{ title = '시험 기안'; bodyFile = "$tmp\body.txt"; open = '부분공개'; reasons = @(6); card = '[가카드]'; approvers = @('교무부/검토자', '결재자'); attach = @() } }
try {
  Start-Doc; $s = New-Spec
  $r = Invoke-Drf 'Submit' $s
  Check '채우지 않은 기안은 올리지 않음' ($r.code -eq 3 -and $r.out -match '설정과 다른 항목' -and -not (Test-Submitted)) $r.out
  $r = Invoke-Drf 'Fill' $s; $r.out
  Check '채우고 대조, 올리지는 않음' ($r.code -eq 0 -and $r.out -match '맞음  본문' -and $r.out -match '맞음  결재경로' -and -not (Test-Submitted)) $r.out
  $bad = New-Spec; $bad.approvers = @('결재자')
  $r = Invoke-Drf 'Submit' $bad
  Check '결재선이 다르면 올리지 않음' ($r.code -eq 3 -and $r.out -match '다름  결재경로' -and -not (Test-Submitted)) $r.out
  $r = Invoke-Drf 'Submit' $s; $r.out
  Check '승인 뒤 결재올림' ($r.code -eq 0 -and (Test-Submitted)) $r.out
  Stop-Doc; Start-Doc -Extra 'cfg.warn="개인정보가 포함되어 있습니다. 공개하시겠습니까?";'
  $null = Invoke-Drf 'Fill' $s; $r = Invoke-Drf 'Submit' $s
  Check '낯선 확인창은 누르지 않음' ($r.code -eq 3 -and $r.out -match '개인정보가 포함' -and -not (Test-Submitted)) $r.out
  Stop-Doc; Start-Doc -Extra 'F["본문"]="쓰던 글";'
  $r = Invoke-Drf 'Fill' $s
  Check '쓰던 본문은 덮어쓰지 않음' ($r.code -eq 3 -and $r.out -match '본문에 다른 글') $r.out
  Stop-Doc; Start-Doc -Extra 'setTimeout(function(){cfg.r=msg("현재 서식의 자동저장문서가 존재합니다. 읽어오시겠습니까?",1);cfg.log("AUTO "+cfg.r);},300);'; Start-Sleep 2
  $r = Invoke-Drf 'Fill' $s
  Check '자동저장 물음에서 멈춤' ($r.code -eq 3 -and $r.out -match '자동저장문서' -and -not (Test-Path $log)) $r.out
  $r = Invoke-Drf 'Fill' $s @('-SkipAutosave')
  Check '-SkipAutosave 면 취소하고 이어감' ($r.code -eq 0 -and (Get-Content $log -Raw) -match 'AUTO 2') $r.out
  $bad = New-Spec; $bad.reasons = @(); $r = Invoke-Drf 'Fill' $bad
  Check '부분공개에 근거가 없으면 인자 오류' ($r.code -eq 2) $r.out
  $bad = New-Spec; $bad.attach = @(@{ path = "$tmp\없음.pdf"; open = 'open' }); $r = Invoke-Drf 'Fill' $bad
  Check '첨부 파일이 없으면 인자 오류' ($r.code -eq 2) $r.out
} finally { Stop-Doc; Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
if ($fail) { "실패 $fail 건"; exit 1 } else { '모두 통과' }
