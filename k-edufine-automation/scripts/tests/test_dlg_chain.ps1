#Requires -Version 7.0
<#
  dlg_chain.ps1 시험. 제목이 다른 가짜 메시지 창만 띄우므로 실제 K-에듀파인 창은 건드리지 않는다.
  사용: pwsh -NoProfile -File scripts\tests\test_dlg_chain.ps1   (종료 코드 0 = 통과)
#>
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8   # 자식 출력의 한글을 바르게 읽는다
$target = Join-Path $PSScriptRoot '..\dlg_chain.ps1'
$title = 'dlg-chain-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
$tmp = Join-Path ([IO.Path]::GetTempPath()) $title; New-Item -ItemType Directory $tmp | Out-Null
$fail = 0
function Check($name, $cond, $got) { if ($cond) { "PASS $name" } else { "FAIL $name :: $got"; $script:fail++ } }
# 가짜 창: @(문구, 종류(0=확인만, 1=확인·취소, 4=예·아니요), 뜨기 전 대기ms) 를 차례로 띄우고 누른 결과를 파일에 남긴다
function Start-Fake($boxes) {
  $log = Join-Path $tmp ([guid]::NewGuid().ToString('N') + '.txt')
  $body = "Add-Type -Namespace W -Name U -MemberDefinition '[DllImport(""user32.dll"",CharSet=CharSet.Unicode)] public static extern int MessageBoxW(IntPtr h,string t,string c,uint f);'`n"
  foreach ($b in $boxes) { $body += "Start-Sleep -Milliseconds $($b[2]); `$r=[W.U]::MessageBoxW([IntPtr]::Zero,'$($b[0])','$(if ($b[3]) { $b[3] } else { $title })',$($b[1])); Add-Content -LiteralPath '$log' -Value `$r`nif(`$r -ne 1){exit}`n" }
  $f = $log + '.ps1'; Set-Content -LiteralPath $f -Value $body -Encoding utf8BOM
  @{ p = Start-Process pwsh -ArgumentList '-NoProfile', '-File', "`"$f`"" -WindowStyle Hidden -PassThru; log = $log }
}
function Invoke-Chain([string[]]$a, $exe = 'powershell') {
  $o = & $exe -NoProfile -ExecutionPolicy Bypass -File $target -Title $title @a 2>&1 | Out-String
  @{ code = $LASTEXITCODE; out = $o }
}
function Stop-Fake($f) { if (-not $f.p.HasExited) { $f.p.Kill() }; $f.p.WaitForExit(); if (Test-Path $f.log) { @(Get-Content $f.log) -join ',' } else { '' } }
try {
  $ask = '수신자를 지정하지 않으면 내부결재로 처리됩니다. 계속하시겠습니까?'; $ok = '정상적으로 처리되었습니다.'
  foreach ($exe in 'powershell', 'pwsh') {
    $f = Start-Fake @(@($ask, 1, 200), @($ok, 0, 300))
    $r = Invoke-Chain @('-Press', '^수신자를 지정하지 않으면', '-Done', '^정상적으로 처리되었습니다') $exe
    $null = $f.p.WaitForExit(3000); $x = Stop-Fake $f
    Check "$exe 두 창을 이어 누름" ($r.code -eq 0 -and $x -eq '1,1') $r.out
  }
  $f = Start-Fake @(, @('공개 문서 주의', 1, 0))
  $r = Invoke-Chain @('-Press', '^수신자를', '-Done', '^정상적으로')
  $x = Stop-Fake $f
  Check '허용하지 않은 창은 누르지 않음' ($r.code -eq 3 -and $r.out -match '공개 문서 주의' -and $r.out -notmatch 'CLICKED' -and $x -eq '') $r.out
  $f = Start-Fake @(, @($ok, 4, 0))
  $r = Invoke-Chain @('-Done', '^정상적으로')
  $x = Stop-Fake $f
  Check '[확인]이 없는 창은 누르지 않음' ($r.code -eq 3 -and $r.out -notmatch 'CLICKED' -and $x -eq '') $r.out
  $f = Start-Fake @(, @($ok, 0, 0)); $g = Start-Fake @(, @($ok, 0, 0)); Start-Sleep 3
  $r = Invoke-Chain @('-Done', '^정상적으로')
  $x = (Stop-Fake $f) + (Stop-Fake $g)
  Check '창이 둘이면 누르지 않음' ($r.code -eq 3 -and $x -eq '') $r.out
  $r = Invoke-Chain @('-Done', '^정상적으로', '-TimeoutSec', '1')
  Check '창이 없으면 시간 초과' ($r.code -eq 4) $r.out
  $f = Start-Fake @(@($ask, 1, 0), @('다음 대화상자', 0, 300))
  $r = Invoke-Chain @('-Press', '^수신자를', '-UntilWindow', '없는 창 제목 |', '-TimeoutSec', '3')
  $x = Stop-Fake $f
  Check '다음 창이 허용 밖이면 거기서 멈춤' ($r.code -eq 3 -and $x -eq '1') $r.out
  $f = Start-Fake @(@($ask, 1, 0), @('본문', 0, 300, "다음-$title | 대화 상자"))
  $r = Invoke-Chain @('-Press', '^수신자를', '-UntilWindow', "다음-$title |")
  $x = Stop-Fake $f
  Check '중간 창을 누르고 다음 대화상자가 뜨면 끝' ($r.code -eq 0 -and $r.out -match '창 나타남' -and $x -eq '1') $r.out
  $f = Start-Fake @(, @($ask, 1, 0))
  $r = Invoke-Chain @()
  $x = Stop-Fake $f
  Check '끝 조건이 없으면 인자 오류' ($r.code -eq 2 -and $x -eq '') $r.out
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
if ($fail) { "실패 $fail 건"; exit 1 } else { '모두 통과' }
