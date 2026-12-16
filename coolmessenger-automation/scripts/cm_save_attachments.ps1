# 쿨메신저 받은메시지의 첨부파일을 골라서 일괄로 내려받아 지정 폴더에 모은다.
#
#   pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/cm_save_attachments.ps1 -Match '*체크리스트*' -Dest "$env:USERPROFILE\Documents\수합\체크리스트"
#   pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/cm_save_attachments.ps1 -Match '*체크리스트*' -Dest '...' -WhatIf   # 대상만 확인
#   pwsh -NoProfile -ExecutionPolicy Bypass -File scripts/cm_save_attachments.ps1 -Match '*' -From '홍길동' -Dest '...'       # 그 사람이 보낸 첨부만
#   ... -Overwrite                                                                                                                   # 저장 폴더의 같은 이름 파일을 덮어쓰고 받기
#
# 저장 위치는 레지스트리 DownPath로 정해져 있고 선택할 수 없다.
# 그래서 저장된 파일을 파일명으로 찾아 -Dest로 옮기는 방식으로 동작한다.
# 첨부가 여럿인 메시지(목록에 '그룹파일')는 DB에서 실제 파일명을 읽어 -Match와 맞추고, 하나라도 맞으면
# [모든파일 저장]이 그 메시지 첨부를 모두 받으므로 전부 -Dest로 옮긴다.

[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$Match,      # 첨부파일명 와일드카드
    [Parameter(Mandatory)][string]$Dest,       # 모아 둘 폴더
    [string]$From,                             # 보낸사람 이름에 이 문구가 들어간 것만
    [string[]]$WatchDirs,                      # 저장 위치 후보(생략 시 기본값)
    [int]$DownloadTimeoutSec = 25,             # 다운로드가 이만큼 진전이 없으면 멈춘 것으로 본다
    [int]$SaveWaitSec = 45,                    # 저장된 파일이 보일 때까지 기다리는 시간(동기화 드라이브 대비)
    [switch]$DeepSearch,                       # 못 찾으면 사용자 프로필·드라이브 전체를 뒤진다(몇 분 걸릴 수 있음)
    [switch]$Overwrite                         # 저장 폴더에 같은 이름이 있어도 덮어쓰고 받는다
)
[Console]::OutputEncoding = [Text.Encoding]::UTF8   # 에이전트가 출력을 받아도 한글이 깨지지 않게

# 상대 경로 -Dest는 Split-Path -Qualifier가 실패해 드라이브 루트 탐색이 깨지므로 먼저 절대 경로로 바꾼다
$Dest = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Dest)

. "$PSScriptRoot\cm_lib.ps1"

if (-not $WatchDirs) {
    $WatchDirs = @(
        "$env:USERPROFILE\Documents\CoolMessenger Files\Received Files",
        "$env:USERPROFILE\Downloads", "$env:USERPROFILE\Desktop",
        "$env:USERPROFILE\OneDrive\Desktop", $Dest, (Split-Path $Dest -Parent)
    )
}
# 실제 저장 위치는 레지스트리 DownPath다. 이것이 빠져 있으면 파일을 저장해 놓고도 못 찾아
# 전부 '저장안됨'으로 끝난다.
$DownPath = $null
try {
    $DownPath = (Get-ItemProperty 'HKCU:\Software\Jiransoft\CoolMsg50\Option\GetFile' -ErrorAction Stop).DownPath
    $WatchDirs = @($DownPath) + $WatchDirs
} catch {}
# 열린 탐색기 창의 폴더도 폴백 후보에 넣는다(저장 후 탐색기가 저장 폴더로 열릴 때가 있다).
foreach ($w in (New-Object -ComObject Shell.Application).Windows()) {
    try { $WatchDirs += $w.Document.Folder.Self.Path } catch {}
}
$WatchDirs = $WatchDirs | Where-Object { $_ -and (Test-Path $_) } | Select-Object -Unique

function Find-Deep {
    <# -DeepSearch일 때만. 후보 폴더 밖에 떨어진 파일을 이름으로 찾는다. #>
    param([string]$FileName, [datetime]$Since)
    foreach ($root in @($env:USERPROFILE, (Split-Path $Dest -Qualifier) + '\')) {
        $hit = Get-ChildItem -LiteralPath $root -Recurse -File -ErrorAction SilentlyContinue |
               Where-Object { $_.Name -eq $FileName -and $_.LastWriteTime -gt $Since.AddSeconds(-5) } | Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
}

# 실제 파일명과 크기는 DB에만 있다(보낸사람 + 일시로 목록 행과 잇는다). 최근 첨부만 읽는다.
$db = @{}
$json = & { $env:PYTHONUTF8 = '1'; python (Join-Path $PSScriptRoot 'cm_export.py') --attachments 2>$null } | Out-String
if ($LASTEXITCODE -eq 0 -and $json) { foreach ($m in ($json | ConvertFrom-Json)) { $db["$($m.상대)|$($m.일시)"] = $m } }
else { Write-Host '주의: DB를 읽지 못해 그룹파일과 크기 확인은 하지 않습니다.' }

if (-not (Test-Path $Dest)) { New-Item -ItemType Directory -Force $Dest | Out-Null }

$msgWin = Open-CMArchive
$null = Set-CMArchiveTab -MsgWin $msgWin -Tab '받은메시지'     # 관리함은 마지막 탭(보낸메시지일 수 있음)을 기억한다
$list = Find-CMControl -Parent $msgWin -Class 'SysListView32' -TextLike '메시지 리스트*'
$save = Find-CMControl -Parent $msgWin -Class 'Button' -TextLike '모든파일 저장*'

function Get-RowFiles($Row) {
    $m = $db["$($Row.C0)|$($Row.C2)"]
    if ($m) { @{ Names = @($m.첨부목록); Sizes = @($m.첨부크기) } }
    elseif ($Row.C3 -and $Row.C3 -ne '그룹파일') { @{ Names = @($Row.C3); Sizes = @() } }
    else { @{ Names = @(); Sizes = @() } }
}
$rows = @((Read-CMList -List $list).Rows | Where-Object { $_.C3 })
if ($From) { $rows = @(Find-CMAttachmentRow -Rows $rows -Match '*' -From $From) }
$targets = @($rows | Where-Object { @((Get-RowFiles $_).Names -like $Match).Count })
Write-Host ("대상 메시지 {0}건 (패턴 {1}{2})" -f $targets.Count, $Match, $(if ($From) { ", 보낸사람 $From" }))

$result = @()
function Add-Result($Row, [string[]]$Files, [string]$State) {
    Write-Host ("  {0}  {1} · {2}" -f $State, $Row.C0, ($Files -join ', '))
    foreach ($f in $Files) { $script:result += [pscustomobject]@{ 보낸사람 = $Row.C0; 파일 = $f; 결과 = $State } }
}
foreach ($t in $targets) {
    $files = Get-RowFiles $t; $names = $files.Names; $sizes = $files.Sizes
    # 같은 이름이라도 크기가 다르면 다른 파일이다(수정본을 같은 이름으로 다시 보낸 경우)
    $state = for ($i = 0; $i -lt $names.Count; $i++) {
        $o = Get-Item -LiteralPath (Join-Path $Dest $names[$i]) -ErrorAction SilentlyContinue
        if (-not $o) { 'none' } elseif ($i -lt $sizes.Count -and $o.Length -ne $sizes[$i]) { 'diff' } else { 'same' }
    }
    if (@($state) -notcontains 'none' -and @($state) -notcontains 'diff') { Add-Result $t $names '이미보관'; continue }
    if (@($state) -contains 'diff' -and -not $Overwrite) { Add-Result $t $names "같은 이름의 다른 파일이 -Dest에 있음(확인 뒤 -Overwrite)"; continue }
    if (-not $PSCmdlet.ShouldProcess("$($t.C0) $($t.C2): $($names -join ', ')", '첨부 저장')) { continue }

    # 저장 폴더에 같은 이름이 남아 있으면 덮어쓰기 확인 창이 떠 전송이 멈춘다. 먼저 걸러 낸다.
    $clash = @($names | Where-Object { $DownPath -and (Test-Path -LiteralPath (Join-Path $DownPath $_)) })
    if ($clash.Count -and -not $Overwrite) { Add-Result $t $names "동명파일(저장폴더 '$DownPath'에 $($clash -join ', ') 있음 · 치우고 재시도하거나 -Overwrite)"; continue }

    # 새 메시지가 들어오면 행이 밀리므로 인덱스를 다시 찾는다. 보낸사람·일시·첨부까지 같은 행이어야 한다.
    $cur = (Read-CMList -List $list).Rows | Where-Object { $_.C3 -eq $t.C3 -and $_.C0 -eq $t.C0 -and $_.C2 -eq $t.C2 } | Select-Object -First 1
    if (-not $cur) { Add-Result $t $names '목록없음'; continue }
    if (-not (Select-CMMessage -MsgWin $msgWin -List $list -ExpectSender $t.C0 -Index $cur.Index -ExpectFile $names[0])) { Add-Result $t $names '선택실패(미리보기 전환 안 됨)'; continue }

    $before = @{}
    foreach ($d in $WatchDirs) { foreach ($n in $names) { $f = Get-Item -LiteralPath (Join-Path $d $n) -ErrorAction SilentlyContinue; if ($f) { $before[$f.FullName] = "$($f.Length) $($f.LastWriteTimeUtc.Ticks)" } } }
    $t0 = Get-Date
    [void][CM]::Msg($save, 0x00F5, [IntPtr]0, [IntPtr]0)     # BM_CLICK
    $r = Wait-CMSavedFiles -Names $names -Sizes $sizes -Dirs $WatchDirs -Before $before -StallSec $DownloadTimeoutSec -SaveWaitSec $SaveWaitSec -Overwrite:$Overwrite
    $why = switch ($r.State) { 'DUPLICATE' { "동명파일(저장폴더 '$DownPath')" } 'STALLED' { '전송멈춤(관리함에서 재시도)' } default { '저장안됨(후보 폴더에 없음. 늦게 나타날 수 있으니 저장폴더를 다시 보고, 없으면 -DeepSearch)' } }
    foreach ($n in $names) {
        $saved = $r.Found[$n]
        if (-not $saved -and $DeepSearch -and $r.State -eq 'TIMEOUT') { $saved = Find-Deep -FileName $n -Since $t0 }
        if (-not $saved) { Add-Result $t @($n) $why; continue }
        if ((Split-Path $saved -Parent) -ne $Dest.TrimEnd('\')) { Move-Item -LiteralPath $saved -Destination (Join-Path $Dest $n) -Force:$Overwrite -ErrorAction Stop }
        Add-Result $t @($n) ('저장 {0:N1}초' -f ((Get-Date) - $t0).TotalSeconds)
    }
}

Write-Host ''
$result | Format-Table -AutoSize
