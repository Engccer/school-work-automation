<#
  문서함 목록(공람대기·문서등록대장)에서 고른 공문 여러 건을 한 번에 PC저장하고 본문 글자를 꺼낸다.
  목록의 행 선택과 [PC저장] 누르기는 브라우저 쪽에서 한다. 이 스크립트는 그 뒤에 뜨는 크롬 확인창과 저장 창을 맡는다.
  읽기만 한다. 문서 창을 열지 않고 공람 확인도 하지 않는다.

  사용(반드시 -STA, Windows PowerShell):
    powershell -STA -NoProfile -ExecutionPolicy Bypass -File save_docs.ps1 -Dest "<저장 폴더>" -Numbers "10001,10002"

  -Numbers: 고른 공문의 접수번호(뒤 숫자). 본문이 하나라도 없으면 종료 코드 3 으로 알린다.
  본문은 <저장 폴더>\<접수번호>.txt 로도 남긴다. 종료 코드는 receive_doc.ps1 과 같다.
#>
param(
  [Parameter(Mandatory)][string]$Dest,
  [Parameter(Mandatory)][string]$Numbers,
  [string]$TempDir = "",
  [int]$TimeoutSec = 30,
  [string]$ProcName = "WXSClient"
)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$Card = ''
. (Join-Path $PSScriptRoot 'kedu_common.ps1')

$want = @($Numbers -split '[,\s]+' | Where-Object { $_ })
if (-not $TempDir) { $TempDir = Join-Path $env:TEMP 'kedu_docs' }
if ($TempDir -match '[^\x21-\x7E]') { Stop-Run 2 "ERR: -TempDir 에 한글·공백이 있다: $TempDir" }
New-Item -ItemType Directory -Force $TempDir, $Dest | Out-Null
if (@(Get-ChildItem -LiteralPath $TempDir -File).Count) { Stop-Run 3 "STOP: 임시 폴더가 비어 있지 않음: $TempDir" }

$script:pressed = $false
$null = Wait-Until '파일저장 창' {
  if ((Find-App '^파일저장').Count) { return $true }
  if (-not $script:pressed) {
    $b = Get-ChromeOpenButton
    if ($b) { $b.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke(); $script:pressed = $true; Write-Host '크롬 확인창 [열기] 누름' }
  }
}
Write-Step '파일저장 창'
Save-FromDialog $TempDir (60 + 20 * $want.Count)
$files = @(Get-ChildItem -LiteralPath $TempDir -File)
Write-Step "저장 $($files.Count)개"
$utf8 = New-Object Text.UTF8Encoding($false)
foreach ($x in $files) {
  $to = Join-Path $Dest $x.Name
  if (Test-Path -LiteralPath $to) { Stop-Run 3 "STOP: 같은 이름의 파일이 이미 있음. 새 파일은 $($x.FullName)" }
  Move-Item -LiteralPath $x.FullName -Destination $to
  "{0} ({1} bytes)" -f $x.Name, $x.Length
  if ($x.Name -match '-(\d+) \(본문\).*\.odt$') { $no = $Matches[1]; [IO.File]::WriteAllText((Join-Path $Dest "$no.txt"), (Get-OdtText $to), $utf8) }
}
Remove-Item -LiteralPath $TempDir -ErrorAction SilentlyContinue
$miss = @($want | Where-Object { $n = $_; -not @($files | Where-Object { $_.Name -match "-$n \(본문\)" }).Count })
$zero = @($files | Where-Object { $_.Length -eq 0 })
if ($miss.Count) { Stop-Run 3 "STOP: 본문이 없는 접수번호: $($miss -join ', ')" }
if ($zero.Count) { Stop-Run 3 "STOP: 빈 파일: $(($zero | ForEach-Object Name) -join '; ')" }
Stop-Run 0 "OK: $($want.Count)건 저장"
