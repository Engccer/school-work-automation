# EVPN 클라이언트 켜기와 연결 확인 (사용법은 references/EVPN.md)
#   pwsh -NoProfile -ExecutionPolicy Bypass -File evpn.ps1 -Action Start   클라이언트가 꺼져 있으면 켜고 준비될 때까지 기다린다. 관리자 권한 창은 사용자가 누른다
#   pwsh -NoProfile -ExecutionPolicy Bypass -File evpn.ps1 -Action Wait    사용자가 로그인하는 동안 기다리다 연결되면 끝난다
#   pwsh -NoProfile -ExecutionPolicy Bypass -File evpn.ps1 -Action Status  지금 상태만 한 줄로 알려 준다
# -PortalHost 기본값은 서울 예다. 다른 시도는 소속 교육청 업무포털 주소를 준다
# 종료 코드: 0 준비·연결됨, 3 권한 창이 취소되거나 설치되지 않음, 4 시간 초과
param(
  [ValidateSet('Start', 'Wait', 'Status')][string]$Action = 'Status',
  [string]$PortalHost = 'sen.eduptl.kr',
  [string]$ClientExe = 'C:\ProgramData\AXGATE\AXGATE VPN Client\Bin\AxgateVpnClient.exe',
  [int]$ClientPort = 46435,
  [int]$TimeoutSec = 0
)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$t0 = Get-Date
function Write-Mark([string]$Text) { '{0} (+{1:N1}초) {2}' -f (Get-Date -Format 'HH:mm:ss.fff'), ((Get-Date) - $t0).TotalSeconds, $Text }
function Test-Port([string]$HostName, [int]$Port, [int]$Ms) {
  $c = New-Object Net.Sockets.TcpClient
  try { return ($c.ConnectAsync($HostName, $Port).Wait($Ms) -and $c.Connected) } catch { return $false } finally { $c.Dispose() }
}
# 10.x 주소는 끊긴 뒤에도 남으므로 보지 않는다. TAP 어댑터 Up과 업무포털 443 응답을 함께 본다
function Get-State {
  $tap = (Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object InterfaceDescription -like 'TAP-Win32*' | Select-Object -First 1).Status
  [pscustomobject]@{
    Client = Test-Port '127.0.0.1' $ClientPort 200
    Tap    = "$tap" -eq 'Up'
    Portal = if ("$tap" -eq 'Up') { Test-Port $PortalHost 443 500 } else { $false }
  }
}
function Get-Reason($s) {
  if ($s.Tap -and $s.Portal) { return '연결됨' }
  if (-not $s.Client) { return '클라이언트가 꺼져 있음. -Action Start 부터' }
  if (-not $s.Tap) { return '터널이 연결되지 않음. 웹 로그인이 끝났는지, 클라이언트 로그인 창이 떠 있는지 확인' }
  '터널은 올라왔지만 업무포털이 응답하지 않음'
}

switch ($Action) {
  'Status' {
    $s = Get-State
    Write-Mark "클라이언트=$($s.Client) 터널=$($s.Tap) 업무포털=$($s.Portal): $(Get-Reason $s)"
    exit 0
  }
  'Start' {
    if (Test-Port '127.0.0.1' $ClientPort 500) { Write-Mark '이미 실행 중'; exit 0 }
    if (-not (Test-Path -LiteralPath $ClientExe)) { Write-Mark '클라이언트가 설치되어 있지 않음'; exit 3 }
    Write-Mark '실행 요청. 관리자 권한 창에서 사용자가 [예]를 눌러야 한다(약 2분 안)'
    # 권한 창이 닫힐 때까지 이 줄에서 멈춘다
    try { Start-Process -FilePath $ClientExe -WorkingDirectory (Split-Path $ClientExe) -ErrorAction Stop }
    catch { Write-Mark "실행되지 않음: 권한 창이 취소되었거나 시간이 지남. $($_.Exception.Message)"; exit 3 }
    Write-Mark '권한 승인됨'
    $limit = (Get-Date).AddSeconds($(if ($TimeoutSec) { $TimeoutSec } else { 30 }))
    while ((Get-Date) -lt $limit) {
      if (Test-Port '127.0.0.1' $ClientPort 200) { Write-Mark '클라이언트 준비됨'; exit 0 }
      Start-Sleep -Milliseconds 100
    }
    Write-Mark '시간 초과: 클라이언트가 응답하지 않음'; exit 4
  }
  'Wait' {
    $limit = (Get-Date).AddSeconds($(if ($TimeoutSec) { $TimeoutSec } else { 900 }))
    $last = ''
    while ((Get-Date) -lt $limit) {
      $s = Get-State
      $line = "클라이언트=$($s.Client) 터널=$($s.Tap) 업무포털=$($s.Portal)"
      if ($line -ne $last) { Write-Mark $line; $last = $line }
      if ($s.Tap -and $s.Portal) { Write-Mark '연결됨'; exit 0 }
      Start-Sleep -Milliseconds 100
    }
    Write-Mark "시간 초과: $(Get-Reason (Get-State))"; exit 4
  }
}
