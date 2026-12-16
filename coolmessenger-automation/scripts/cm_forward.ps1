<#
    메시지 관리함에서 이미 주고받은 메시지 한 통을 골라 [전달]로 다른 사람에게 보낸다.
    본문은 원문이 인용된 채("<보낸사람>님의 보낸 메시지 전달 >> 일시") 들어가고, 첨부도 그대로 따라간다.

      pwsh -NoProfile -File scripts/cm_forward.ps1 -Box Sent -With 홍길동 -At '2026/12/10 16:09' `
           -To 김철수[,이영희] [-PrependFile 앞줄.txt] [-TitleFile 제목.txt] -Shot shot.png [-Send | -Discard]

    고르기: -Match(제목 와일드카드), -With(상대 이름 일부), -At(목록 날짜 칸 일부, 예 '2026/12/10 16:09')
            중 하나 이상을 주고, 관리함 목록 앞 200행에서 정확히 한 통만 맞아야 진행한다.
    -Send 없이 부르면 채우기까지만 하고 창을 남긴다. -Discard는 채운 뒤 보내지 않고 창을 닫는다(시험용).
    발송 여부는 창이 아니라 tbl_send로 판정한다(cm_export.py --sent).

    실측(2026-12-10):
    - [전달]을 누르면 첨부가 있는 메시지는 먼저 안내 창('첨부 파일 포함한 메시지 '전달' 시 파일 추가 및 삭제가
      불가능하며…', [확인] id=5025)이 뜬다. 전달 창에서는 [파일첨부] 버튼이 숨겨져 첨부를 바꿀 수 없다.
      쿨메신저 서버 보관 기간이 지나 지워진 파일은 받는 사람도 못 받는다.
    - 전달 창의 GetWindowText는 '메시지 전달'이다(화면 제목줄은 '메시지 전송 (크롬에디터)'). 받는사람·제목은 비어 있다.
    - 받는사람은 [받는사람](id 1656) → '사용자 선택' 창 왼쪽 조직도(id 1400) 더블클릭 → 오른쪽(id 1401) 확인 → [확인](3007).
    - [닫기](id 1440)는 '이 창을 닫으시겠습니까?' 확인([확인] id=5025)을 띄운다.
#>
param(
    [ValidateSet('Sent', 'Received')][string]$Box = 'Sent',
    [string]$Match,
    [string]$With,
    [string]$At,
    [Parameter(Mandatory = $true)][string[]]$To,
    [string]$PrependFile,
    [string]$TitleFile,
    [string]$Shot,
    [switch]$Send,
    [switch]$Discard
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\cm_tree.ps1"
. "$PSScriptRoot\cm_compose.ps1"

if (-not ($Match -or $With -or $At)) { throw '-Match, -With, -At 가운데 하나 이상으로 전달할 메시지를 지정하세요.' }
if ($Send -and $Discard) { throw '-Send와 -Discard는 함께 쓸 수 없습니다.' }
$To = @($To | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if ($To.Count -lt 1) { throw '-To에 받는 사람을 한 명 이상 주세요.' }
$prependText = ''
if ($PrependFile) { $prependText = [string](Get-Content -LiteralPath $PrependFile -Raw -Encoding UTF8) }
$titleText = ''
if ($TitleFile) { $titleText = [string](Get-Content -LiteralPath $TitleFile -Raw -Encoding UTF8) }

function Find-CMTop([string]$Pattern) {
    foreach ($t in [CM]::Tops([uint32](Get-CMPid))) {
        if ([CM]::IsWindowVisible($t) -and [CM]::Cls($t) -eq '#32770' -and [CM]::Txt($t) -match $Pattern) { return $t }
    }
    [IntPtr]::Zero
}
function Wait-CMTop([string]$Pattern, [int]$Sec = 10) {
    $deadline = (Get-Date).AddSeconds($Sec)
    do { $w = Find-CMTop $Pattern; if ($w -ne [IntPtr]::Zero) { return $w }; Start-Sleep -Milliseconds 300 } while ((Get-Date) -lt $deadline)
    [IntPtr]::Zero
}
function Get-CMKidById([IntPtr]$Parent, [int]$Id) {
    [CM]::Kids($Parent) | Where-Object { [CM]::GetDlgCtrlID($_) -eq $Id } | Select-Object -First 1
}
function Get-CMRecipLabels([IntPtr]$Win) {
    # cm_send_new.ps1과 같은 판별: 학생 '이름(학년-반) 번호 담당(이름)', 교직원 '이름 계정번호 담당(이름)'
    @([CM]::Kids($Win) | ForEach-Object { [CM]::Txt($_) } |
        Where-Object { ($_ -match '^\S+\(\d-\d\)') -or ($_ -match '^\S+ \d+\s*\D.*\(\S+\)$') } |
        Where-Object { $_ -notmatch '\(\d[\d,.]* ?[KMG]?B\)$' })
}
function Get-CMAttachLabels([IntPtr]$Win) {
    @([CM]::Kids($Win) | ForEach-Object { [CM]::Txt($_) } | Where-Object { $_ -match '\(\d[\d,.]* ?[KMG]?B\)$' })
}

if (Test-CMDesktopLocked) { throw 'Windows 잠금 화면이거나 맨 앞 창이 없습니다. 쿨메신저 메인 창을 Set-CMActive로 앞에 두거나 잠금 해제 뒤 다시 실행하세요(아무것도 보내지 않음).' }
if ((Find-CMTop '^메시지 전달$') -ne [IntPtr]::Zero) { throw '이미 열린 전달 창이 있습니다. 먼저 정리하세요.' }

# 1. 관리함 → 보낸메시지/받은메시지 탭
$arch = [IntPtr](Open-CMArchive)
$null = Set-CMActive -Hwnd $arch
$tabText = if ($Box -eq 'Sent') { '보낸메시지' } else { '받은메시지' }
if (-not (Set-CMArchiveTab -MsgWin $arch -Tab $tabText)) { throw "관리함에서 [$tabText] 탭을 찾지 못했습니다." }
$null = Set-CMFilterAll -MsgWin $arch      # 필터가 '안읽은 메시지'일 때만 바꾼다
$list = Find-CMControl -Parent $arch -Class 'SysListView32' -TextLike '메시지 리스트*'

# 2. 대상 한 통 고르기
$rows = (Read-CMList -List $list -Cols 4 -Max 200).Rows
$hit = @($rows | Where-Object {
    (-not $Match -or $_.C1 -like $Match) -and
    (-not $With -or $_.C0.Contains($With)) -and
    (-not $At -or $_.C2.Contains($At))
})
if ($hit.Count -ne 1) {
    $show = ($hit | Select-Object -First 5 | ForEach-Object { "$($_.C2) | $($_.C0) | $($_.C1)" }) -join "`n  "
    throw "전달할 메시지가 정확히 한 통이어야 합니다(맞은 수 $($hit.Count)).`n  $show"
}
$row = $hit[0]
Write-Output "원문: $($row.C2) | $($row.C0) | $($row.C1) | 첨부: $($row.C3)"

# 3. 실제 클릭으로 선택하고 미리보기가 그 메시지인지 확인(LVM으로 선택만 바꾸면 미리보기가 안 바뀐다)
$first = ($row.C0 -split ';')[0].Trim()
$ok = $false
for ($t = 1; $t -le 4 -and -not $ok; $t++) {
    $null = Set-CMActive -Hwnd $arch
    $p = Get-CMRowPoint -List $list -Index $row.Index
    Invoke-CMClick -X $p.X -Y $p.Y
    Start-Sleep -Milliseconds 1200
    $labels = @([CM]::Kids($arch) | ForEach-Object { [CM]::Txt($_) })
    $whoOk = if ($Box -eq 'Received') { (Get-CMShownSender -MsgWin $arch) -like "*$first*" }
             else { [bool]($labels | Where-Object { $_ -eq $first -or $_ -like "*$first*" -and $_ -notlike '보낸사람*' }) }
    $attOk = (-not $row.C3) -or ($row.C3 -eq '그룹파일') -or [bool]($labels | Where-Object { $_ -like "$($row.C3) (*" })
    $ok = $whoOk -and $attOk
}
if (-not $ok) { throw "미리보기가 고른 메시지($first)로 바뀌지 않았습니다. 아무것도 보내지 않았습니다." }

# 4. [전달]
$btnFwd = Find-CMControl -Parent $arch -Class 'Button' -TextLike '전달'
[void][CM]::PostMessage($btnFwd, 0x00F5, [IntPtr]0, [IntPtr]0)
$fwd = [IntPtr]::Zero
$deadline = (Get-Date).AddSeconds(10)
do {
    Start-Sleep -Milliseconds 300
    $notice = Find-CMTop '^첨부 파일 포함한 메시지'
    if ($notice -ne [IntPtr]::Zero) { [void][CM]::PostMessage($notice, 0x0111, [IntPtr]5025, [IntPtr]::Zero); Write-Output '첨부 전달 안내 창: 확인' }
    $fwd = Find-CMTop '^메시지 전달$'
} while ($fwd -eq [IntPtr]::Zero -and (Get-Date) -lt $deadline)
if ($fwd -eq [IntPtr]::Zero) { throw '전달 창이 열리지 않았습니다.' }
Start-Sleep -Milliseconds 800
$notice = Find-CMTop '^첨부 파일 포함한 메시지'
if ($notice -ne [IntPtr]::Zero) { [void][CM]::PostMessage($notice, 0x0111, [IntPtr]5025, [IntPtr]::Zero); Start-Sleep -Milliseconds 500 }

# 5. 받는사람 추가
$null = Set-CMActive -Hwnd $fwd
[void][CM]::PostMessage((Get-CMKidById $fwd 1656), 0x00F5, [IntPtr]0, [IntPtr]0)
$sel = Wait-CMTop '사용자 선택' 10
if ($sel -eq [IntPtr]::Zero) { throw "'사용자 선택' 창이 뜨지 않았습니다(전달 창은 열려 있음)." }
$null = Set-CMActive -Hwnd $sel
$left = Get-CMKidById $sel 1400; $right = Get-CMKidById $sel 1401
$buf = New-CMRemoteBuf
try {
    foreach ($n in $To) {
        $person = Find-CMPerson -Tree $left -Buf $buf -Name $n
        Write-Output "대상 계정: $($person.Account) (조직도 $($person.Count)곳)"
        Invoke-CMTreeDoubleClick -Tree $left -Item $person.Item -Buf $buf
        Start-Sleep -Milliseconds 600
    }
    $picked = @(Get-CMTreeItems $right $buf | ForEach-Object Text | Where-Object { $_ -ne '선택된 사람' })
} finally { Remove-CMRemoteBuf $buf }
Write-Output "선택된 사람: $($picked -join ' | ')"
[void][CM]::PostMessage($sel, 0x0111, [IntPtr]3007, [IntPtr]::Zero)
Start-Sleep -Milliseconds 1500

$recips = Get-CMRecipLabels $fwd
Write-Output "받는사람: $($recips -join ' | ')"
$missing = @($To | Where-Object { $n = $_; -not ($recips | Where-Object { $_ -like "$n *" -or $_ -like "$n(*" }) })
if ($recips.Count -ne $To.Count -or $missing.Count) { throw "받는사람이 기대와 다릅니다(빠짐: $($missing -join ', ')). 전달 창은 열어 둔 채 멈춥니다." }
Write-Output "첨부: $((Get-CMAttachLabels $fwd) -join ' | ')"

# 6. 제목(선택) · 비우면 쿨메신저가 본문 앞부분으로 채운다
if ($titleText.Trim()) {
    Set-Clipboard -Value $titleText
    $rt = Get-Rect (Get-CMKidById $fwd 4362)
    Invoke-PointClick ([int](($rt.L + $rt.R) / 2)) ([int](($rt.T + $rt.B) / 2))
    Send-CtrlKey 0x41; Send-CtrlKey 0x56
    Start-Sleep -Milliseconds 300
}

# 7. 앞줄(선택) · 인용 머리 위, 본문 맨 앞에 붙인다
if ($prependText.Trim()) {
    $body = [CM]::Kids($fwd) | Where-Object { [CM]::Cls($_) -eq 'CefBrowserWindow' } | Select-Object -First 1
    Set-CMClipboardHtml -Html (ConvertTo-CMBodyHtml ($prependText.TrimEnd() + "`n")) -Text $prependText
    $rb = Get-Rect $body
    Invoke-PointClick ([int](($rb.L + $rb.R) / 2)) ([int]($rb.T + 60))
    Send-CtrlKey 0x24; Send-CtrlKey 0x56
    Start-Sleep -Milliseconds 600
    Write-Output '앞줄: 붙임'
}

if ($Shot) { Save-WindowShot $fwd $Shot; Write-Output "캡처: $Shot" }

# 관리함 탭을 받은메시지로 돌려 둔다. 보낸메시지 탭으로 남기면 다음 첨부 저장이 보낸 목록을 읽는다(2026-12-10 실측).
if ($Box -eq 'Sent' -and [CM]::IsWindow($arch)) { $null = Set-CMArchiveTab -MsgWin $arch -Tab '받은메시지' }

# 8. 발송·폐기
if ($Send) {
    [void][CM]::Msg((Get-CMKidById $fwd 3249), 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
    Start-Sleep -Seconds 5
    Write-Output "보내기 클릭함. 전달 창 남음=$([CM]::IsWindow($fwd)). 다시 누르지 말고 tbl_send로 확인하세요."
} elseif ($Discard) {
    [void][CM]::PostMessage((Get-CMKidById $fwd 1440), 0x00F5, [IntPtr]0, [IntPtr]0)
    $c = Wait-CMTop '닫으시겠습니까' 5
    if ($c -ne [IntPtr]::Zero) { [void][CM]::PostMessage($c, 0x0111, [IntPtr]5025, [IntPtr]::Zero) }
    Start-Sleep -Milliseconds 1500
    Write-Output "보내지 않고 닫음. 전달 창 남음=$([CM]::IsWindow($fwd))"
} else {
    Write-Output '채우기까지만 했습니다(미발송, 전달 창 열림).'
}
