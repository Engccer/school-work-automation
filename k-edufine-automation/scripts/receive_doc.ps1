<#
  접수 공문 한 건을 한 프로세스에서 이어 처리한다(단계마다 고정 대기 대신 창·DOM 이 준비되는 즉시 진행).

  Prepare: 문서 창 열림 대기(크롬 "WXSClient … 열기" 확인창 포함) → 상태 판독 → 본문·첨부 PC저장 → 본문 글자 출력
           → -Card 를 주면 과제카드 지정과 검증. 문서처리는 하지 않는다.
  Process: 문서처리 확정. 되돌릴 수 없으므로 사용자 승인 뒤에만 부른다. 제목과 과제카드가 인자와 다르면 멈춘다.

  사용(반드시 -STA, Windows PowerShell):
    powershell -STA -NoProfile -ExecutionPolicy Bypass -File receive_doc.ps1 -Action Prepare -ExpectTitle "<공문 제목>" -Dest "<저장 폴더>" [-Card "[교육행정서무관리]"]
    powershell -STA -NoProfile -ExecutionPolicy Bypass -File receive_doc.ps1 -Action Process -ExpectTitle "<공문 제목>" -Card "[교육행정서무관리]"

  -Dest 를 비우면 저장을 건너뛴다. -TempDir 는 ASCII 경로여야 한다.
  종료 코드: 0 끝남 / 2 인자 오류 / 3 예상과 달라 멈춤 / 4 시간 초과. 3·4 면 다시 부르기 전에 창 상태부터 본다.
#>
param(
  [ValidateSet('Prepare', 'Process')][string]$Action = 'Prepare',
  [string]$ExpectTitle = "",
  [string]$Dest = "",
  [string]$Card = "",
  [string]$TempDir = "",
  [int]$TimeoutSec = 30,
  [string]$ProcName = "WXSClient"
)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'kedu_common.ps1')

if (-not $ExpectTitle) { Stop-Run 2 'ERR: -ExpectTitle 이 필요하다' }
if ($Action -eq 'Process' -and -not $Card) { Stop-Run 2 'ERR: Process 에는 -Card 가 필요하다' }
if ($Dest) {
  if (-not $TempDir) { $TempDir = Join-Path $env:TEMP 'kedu_rcv' }
  if ($TempDir -match '[^\x21-\x7E]') { Stop-Run 2 "ERR: -TempDir 에 한글·공백이 있다: $TempDir" }
}

# ---- 1. 문서 창
# 완료 문서(문서등록대장에서 연 것)는 창 제목이 공문 제목이다
$docPat = '^(문서관리카드|HCLTAPP_KYUL|' + [regex]::Escape($ExpectTitle) + ')'
$pressed = $false
$doc = Wait-Until '문서 창' {
  $w = Find-App $docPat
  if ($w.Count -gt 1) { Stop-Run 3 "STOP: 문서 창이 $($w.Count)개. 처리할 것 하나만 남긴다" }
  if ($w.Count) { $t = Get-DocField $w[0] 'title'; if ($t -and $t -notlike 'ERR*') { return $w[0] } }
  elseif ($Action -eq 'Prepare' -and -not $script:pressed) {
    $b = Get-ChromeOpenButton
    if ($b) { $b.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke(); $script:pressed = $true; Write-Host '크롬 확인창 [열기] 누름' }
  }
}
$title = Format-Text (Get-DocField $doc 'title')
if ($title -cne (Format-Text $ExpectTitle)) { Stop-Run 3 "STOP: 제목이 다름 [$title]" }
Write-Step "문서 창 준비: $title"
"첨부: $(Get-DocField $doc 'attach')"
"공개여부: $(Get-DocField $doc 'open')"
"과제카드: $(Get-DocField $doc 'card')"


# ---- 문서처리(비가역)
if ($Action -eq 'Process') {
  $c = Get-DocField $doc 'card'
  if (-not (Test-Card $c)) { Stop-Run 3 "STOP: 과제카드가 다름 [$c]" }
  Assert-NoMessage
  Start-Js $doc 'fncProcessDoc();'
  $p = Wait-Dialog '^문서처리 \|' 'var e=document.getElementById("docprocess");return !!e&&typeof fncVerify=="function";'
  if ((Invoke-Js $p 'var e=document.getElementById("docprocess");return e.checked&&e.offsetParent!==null;') -ne 'true') { Stop-Run 3 'STOP: 처리구분이 문서처리가 아님' }
  Write-Step '문서처리 창 확인'
  Start-Js $p 'fncVerify();'
  & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'dlg_chain.ps1') -Press '^문서를 결재하시겠습니까' -Done '^정상적으로 처리되었습니다' -TimeoutSec $TimeoutSec
  if ($LASTEXITCODE) { Stop-Run $LASTEXITCODE 'STOP: 확인창 처리가 끝나지 않음. 다시 누르지 말고 창과 결재대기 목록부터 확인' }
  $null = Wait-Until '문서 창 닫힘' { -not [Rcv]::Open($doc) }
  Write-Step '확인창 처리, 문서 창 닫힘'
  Stop-Run 0 'OK: 문서처리 완료'
}

# ---- 2. PC저장
if ($Dest) {
  New-Item -ItemType Directory -Force $TempDir, $Dest | Out-Null
  if (@(Get-ChildItem -LiteralPath $TempDir -File).Count) { Stop-Run 3 "STOP: 임시 폴더가 비어 있지 않음: $TempDir" }
  Start-Js $doc 'fncSavePC();'
  $s1 = Wait-Dialog '^파일저장' 'return typeof fncVerify=="function"&&!!document.getElementById("HWPDISTSAVE01");'
  $opt = Invoke-Js $s1 'var a=["hwpsave","attsave","HWPDISTSAVE01"],o=[];for(var i=0;i<3;i++)o.push(document.getElementById(a[i]).checked);return o.join();'
  if ($opt -ne 'true,true,true') { Stop-Run 3 "STOP: 저장 옵션이 기본값이 아님 [$opt]" }
  Start-Js $s1 'fncVerify();'
  $f = Wait-Until '폴더 찾아보기' { $w = Find-App '^폴더 찾아보기$'; if ($w.Count) { $w[0] } }
  [Rcv]::PostMsg($f, 0x111, [IntPtr]2, [IntPtr]::Zero) | Out-Null      # 취소 → 문서저장 창은 살아 있다
  $null = Wait-Until '폴더 창 닫힘' { -not [Rcv]::Open($f) }
  $s2 = Wait-Dialog '^문서저장' 'return /취소/.test(document.getElementById("pMsg").innerHTML);'
  $patch = 'var P=String.fromCharCode(92),D="' + ($TempDir -replace '\\', '/') + '".split("/").join(P+P),s=init.toString(),re=/FileManager\.selectFolderEx\([^)]*\)/;' +
    'if(!re.test(s))return "NO MATCH";var m=document.getElementById("pMsg"),pi;eval("pi="+s.replace(re,function(){return "\""+D+"\"";}));if(typeof pi!="function")return "NO FUNCTION";' +
    'm.innerHTML="";setTimeout(function(){try{pi();}catch(e){m.innerHTML="저장 중 오류: "+e.message;}},50);return "ok";'
  $r = Invoke-Js $s2 $patch; if ($r -ne 'ok') { Stop-Run 3 "STOP: 저장 경로 지정 실패 [$r]" }
  $null = Wait-Until '저장 완료 문구' { $x = Invoke-Js $s2 'return document.getElementById("pMsg").innerHTML;'; if ($x -match '저장 중 오류|취소하였') { Stop-Run 3 "STOP: $x" }; $x -match '모두 저장하였습니다' } 120
  foreach ($d in $s2, $s1) { if ([Rcv]::Open($d)) { $null = Invoke-Js $d 'setTimeout(function(){try{fncClose();}catch(e){}},50);return 1;' }; $null = Wait-Until '저장 창 닫힘' { -not [Rcv]::Open($d) } }
  $files = @(Get-ChildItem -LiteralPath $TempDir -File); if (-not $files.Count) { Stop-Run 3 'STOP: 저장된 파일이 없음' }
  Write-Step "저장 $($files.Count)건"
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  foreach ($x in $files) {
    $to = Join-Path $Dest $x.Name
    if (Test-Path -LiteralPath $to) {
      if ((Get-FileHash -LiteralPath $to).Hash -ne (Get-FileHash -LiteralPath $x.FullName).Hash) { Stop-Run 3 "STOP: 같은 이름의 다른 파일이 이미 있음. 새 파일은 $($x.FullName)" }
      Remove-Item -LiteralPath $x.FullName; "이미 있음(같은 내용): $to"
    } else { Move-Item -LiteralPath $x.FullName -Destination $to; "저장: $to ($($x.Length) bytes)" }
    if ($x.Name -match '\(본문\).*\.odt$') {
      $z = [IO.Compression.ZipFile]::OpenRead($to)
      try { $sr = New-Object IO.StreamReader($z.GetEntry('content.xml').Open(), [Text.Encoding]::UTF8); $xml = $sr.ReadToEnd(); $sr.Close() } finally { $z.Dispose() }
      $xml = [regex]::Replace($xml, '</text:p>|<text:line-break/>', "`n"); $xml = [Net.WebUtility]::HtmlDecode([regex]::Replace($xml, '<[^>]+>', ''))
      '---- 본문'; [regex]::Replace($xml, '\s*\n\s*', "`n").Trim(); '---- 본문 끝'
    }
  }
  Remove-Item -LiteralPath $TempDir -ErrorAction SilentlyContinue
  Write-Step '파일 옮김, 본문 추출'
}

# ---- 3. 과제카드
if ($Card) {
  Set-Card $doc
  Write-Step "과제카드 확인: $(Get-DocField $doc 'card')"
}
Stop-Run 0 'OK: 준비 완료(문서처리 전)'
