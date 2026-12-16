<#
    조직도에서 한 사람을 찾아 새 메시지를 쓰고, 선택적으로 보낸다.
    같은 안내문을 여러 사람에게 "개별 발송"할 때 이 스크립트를 사람 수만큼 돌린다.

      pwsh -NoProfile -File scripts/cm_send_new.ps1 -Name 홍길동 `
           [-TitleFile 제목.txt] -BodyFile 본문.txt -Attach '.\양식.hwp' -Shot shot.png [-Send]

    열기와 채우기를 한 번에 해야 한다. 조직도에서 연 작성 창은 손대지 않으면 저절로 닫힌다(실측).
    -Send 없이 부르면 채우기까지만 하고 캡처를 남긴다. 발송 여부는 창이 아니라 tbl_send로 판정한다.
    -TitleFile을 빼거나 빈 파일을 주면 제목 칸을 건드리지 않는다. 쿨메신저가 본문 앞 약 30자를
    제목으로 채운다(실측 2026-11-12).
#>
param(
    [Parameter(Mandatory = $true)][string]$Name,
    [string]$TitleFile,
    [Parameter(Mandatory = $true)][string]$BodyFile,
    [string[]]$Attach,
    [string]$Shot,
    [switch]$PlainText,
    [switch]$Send
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\cm_tree.ps1"
. "$PSScriptRoot\cm_compose.ps1"


foreach ($a in @($Attach)) { if ($a -and -not (Test-Path -LiteralPath $a)) { throw "첨부 파일이 없습니다: $a" } }
$titleText = ''
if ($TitleFile) { $titleText = [string](Get-Content -LiteralPath $TitleFile -Raw -Encoding UTF8) }
if (Find-CMCompose) { throw '이미 열린 작성 창이 있습니다. 먼저 정리하세요.' }
if (Test-CMDesktopLocked) { throw 'Windows 잠금 화면이거나 맨 앞 창이 없습니다(화면 꺼짐·보안 데스크톱). 사용자에게 잠금 해제를 요청한 뒤 다시 실행하세요(아무것도 보내지 않음).' }

# 1. 조직도에서 대상을 찾아 더블클릭
$mainWin = [IntPtr](Find-CMWindow -Title 'COOLMESSENGER')
if ([CM]::IsIconic($mainWin)) { [void][CM]::ShowWindow($mainWin, 9); Start-Sleep -Milliseconds 500 }   # SW_RESTORE
[void](Set-CMActive $mainWin)
Start-Sleep -Milliseconds 300
$tree = Get-CMTree
$buf = New-CMRemoteBuf
try {
    $person = Find-CMPerson -Tree $tree -Buf $buf -Name $Name
    Write-Output "대상 계정: $($person.Account) (조직도 $($person.Count)곳)"
    Invoke-CMTreeDoubleClick -Tree $tree -Item $person.Item -Buf $buf
} finally { Remove-CMRemoteBuf $buf }

$win = $null
for ($i = 0; $i -lt 40; $i++) { Start-Sleep -Milliseconds 300; $win = Find-CMCompose; if ($win) { break } }
if (-not $win) { throw '작성 창이 열리지 않았습니다.' }
[void](Set-CMActive ([IntPtr]$win))
Start-Sleep -Milliseconds 400

# 2. 받는사람 검증 · 학생 라벨은 '이름(학년-반) 번호 담당(이름)', 교직원 라벨은 '이름 계정번호 담당(이름)' 꼴이다
#    (예: '홍길동 101 기획(홍길동)'). 첨부 라벨 '파일명 (NN KB)'은 두 꼴 어디에도 맞지 않는다.
$kids = [CM]::Kids([IntPtr]$win)
$recips = @()
foreach ($k in $kids) {
    $t = [CM]::Txt($k)
    # 계정번호 뒤에 담당이 띄어쓰기 없이 붙는 라벨도 있다(예: '홍길동 777동아리(홍길동)', 2026-12-02 실측)
    $isRecip = ($t -match '^\S+\(\d-\d\)') -or ($t -match '^\S+ \d+\s*\D.*\(\S+\)$')
    if ($isRecip -and [CM]::IsWindowVisible($k)) { $recips += $t }
}
Write-Output "받는사람: $($recips -join ' | ')"
if ($recips.Count -ne 1 -or $recips[0] -notlike "*$Name*") {
    throw "받는사람이 기대와 다릅니다: $($recips -join ' | ')"
}

$titleEdit = $kids | Where-Object { [CM]::Cls($_) -eq 'Edit' -and [CM]::GetDlgCtrlID($_) -eq 4362 } | Select-Object -First 1
$btnAttach = $kids | Where-Object { [CM]::Txt($_) -eq '파일첨부' } | Select-Object -First 1
$btnSend   = $kids | Where-Object { [CM]::Txt($_) -eq '보내기' } | Select-Object -First 1
$bodyWnd   = $kids | Where-Object { [CM]::Cls($_) -eq 'AfxWnd140u' -and ((Get-Rect $_).B - (Get-Rect $_).T) -gt 300 } | Select-Object -First 1
if (-not $titleEdit -or -not $btnAttach -or -not $btnSend -or -not $bodyWnd) { throw '작성 창 컨트롤을 찾지 못했습니다.' }

# 3. 제목 · GetWindowText로는 빈 문자열로 읽힌다. 캡처나 tbl_send로 확인한다
#    제목이 비면 칸을 건드리지 않는다(쿨메신저가 본문 앞부분으로 채움). 빈 문자열을 붙여 넣으려다
#    클립보드에 남은 엉뚱한 글이 제목에 들어가는 일을 막는다.
if ($titleText.Trim()) {
    Set-Clipboard -Value $titleText
    $rt = Get-Rect $titleEdit
    Invoke-PointClick ([int](($rt.L + $rt.R) / 2)) ([int](($rt.T + $rt.B) / 2))
    Send-CtrlKey 0x41; Send-CtrlKey 0x56
    Start-Sleep -Milliseconds 300
} else {
    Write-Output '제목: 비움(쿨메신저가 본문 앞부분으로 채움)'
}

# 4. 본문 · CEF라 클립보드로 붙인다. 캐럿을 맨 앞으로 두고 붙인다
#    기본은 HTML 붙여넣기다. 평문으로 붙이면 URL이 글자로만 들어가 받는 쪽에서 눌리지 않는다
#    (에디터는 손으로 스페이스·엔터를 칠 때만 자동 링크를 건다). 그래서 손으로 친 메시지와 같은
#    <div> 줄 구조에 URL을 <a href> 링크로 감싸 CF_HTML로 넣는다. -PlainText면 예전처럼 평문.
$bodyText = [string](Get-Content -LiteralPath $BodyFile -Raw -Encoding UTF8)
if ($PlainText) { Set-Clipboard -Value $bodyText }
else {
    $html = ConvertTo-CMBodyHtml $bodyText
    Set-CMClipboardHtml -Html $html -Text $bodyText
    Write-Output "본문: HTML 붙여넣기(링크 $(([regex]::Matches($html, '<a href=')).Count)개)"
}
$rb = Get-Rect $bodyWnd
Invoke-PointClick ([int](($rb.L + $rb.R) / 2)) ([int]($rb.T + 60))
Send-CtrlKey 0x24; Send-CtrlKey 0x56
Start-Sleep -Milliseconds 600

# 5. 첨부 · 모달이라 PostMessage, "열기" 창은 경로 입력란(1148) + WM_COMMAND 1
#    -Attach에 여러 파일을 주면 한 개씩 차례로 붙인다(-Attach a,b,c).
foreach ($att in @($Attach | Where-Object { $_ })) {
    [void][CM]::PostMessage($btnAttach, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
    $dlg = $null
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 300
        foreach ($t in [CM]::Tops([uint32](Get-CMPid))) {
            if ([CM]::IsWindowVisible($t) -and [CM]::Cls($t) -eq '#32770' -and [CM]::Txt($t) -like '*열기*') { $dlg = $t; break }
        }
        if ($dlg) { break }
    }
    if (-not $dlg) { throw '"열기" 대화상자가 뜨지 않았습니다.' }
    $edit = [CM]::Kids([IntPtr]$dlg) | Where-Object { [CM]::GetDlgCtrlID($_) -eq 1148 } | Select-Object -First 1
    if (-not $edit) { throw '"열기" 대화상자의 경로 입력란(1148)을 찾지 못했습니다.' }
    $ptr = [Runtime.InteropServices.Marshal]::StringToHGlobalUni('"' + $att + '"')
    try { [void][CM]::Msg($edit, 0x000C, [IntPtr]::Zero, $ptr) }
    finally { [Runtime.InteropServices.Marshal]::FreeHGlobal($ptr) }
    Start-Sleep -Milliseconds 400
    [void][CM]::PostMessage([IntPtr]$dlg, 0x0111, [IntPtr]1, [IntPtr]::Zero)
    Start-Sleep -Seconds 3

    $stem = [IO.Path]::GetFileNameWithoutExtension($att)
    $labels = @()
    foreach ($k in [CM]::Kids([IntPtr]$win)) {
        $t = [CM]::Txt($k)
        # 첨부가 4개를 넘으면 라벨 칸이 스크롤돼 뒤 라벨은 IsWindowVisible가 false다(실측). 보임 여부는 보지 않는다
        if ($t -like "*$stem*" -and $t -match '\(\d[\d,.]* ?[KMG]?B\)$') { $labels += $t }
    }
    Write-Output "첨부: $($labels -join ' | ')"
    if ($labels.Count -lt 1) { throw '첨부가 붙지 않았습니다.' }
}

if ($Shot) { Save-WindowShot ([IntPtr]$win) $Shot; Write-Output "캡처: $Shot" }

# 6. 발송 · 사용자가 발송에 동의했을 때만
if ($Send) {
    [void][CM]::Msg($btnSend, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
    Start-Sleep -Seconds 5
    Write-Output "보내기 클릭함. 작성 창 남음=$([bool](Find-CMCompose)). 다시 누르지 말고 tbl_send로 확인하세요."
} else {
    Write-Output '채우기까지만 했습니다(미발송).'
}
