# cm_lib.ps1·cm_reply.ps1·cm_save_attachments.ps1 시험. 창 찾기 함수를 가짜로 바꿔 실제 쿨메신저 창은 건드리지 않는다.
#
#   pwsh -NoProfile -File scripts/tests/test_cm_lib.ps1      # 실패가 있으면 종료 코드 1

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\cm_lib.ps1')

$script:fail = 0
function Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { "PASS  $Name" } else { "FAIL  $Name  $Detail"; $script:fail++ }
}

# ---- 가짜 창 환경: 메인 창만 있고, 관리함은 $script:appearAfter번째 조회부터 보인다.
# 관리함 열기 버튼은 [IntPtr]::Zero를 돌려줘 실제 창에 메시지가 가지 않게 한다.
$script:archiveCalls = 0
function Find-CMWindow {
    param([string]$TitlePattern, [string]$Class = '#32770')
    switch ($TitlePattern) {
        '^메시지 관리함$'   { $script:archiveCalls++
                              if ($script:appearAfter -gt 0 -and $script:archiveCalls -ge $script:appearAfter) { return [IntPtr]777 }
                              return [IntPtr]::Zero }
        '^COOLMESSENGER$'   { return [IntPtr]555 }
        '\d+개의 안읽은 메시지$' { if ($script:unreadTitled) { return [IntPtr]888 }; return [IntPtr]::Zero }
        default             { return [IntPtr]::Zero }
    }
}
function Find-CMControl { param([IntPtr]$Parent, [string]$Class, [string]$TextLike) return [IntPtr]::Zero }
function Set-CMActive   { param([IntPtr]$Hwnd, [int]$Tries = 3) return $true }
$script:adCalls = 0; $script:filterCalls = 0; $script:unreadTitled = $false
function Close-CMAdPopups { $script:adCalls++; return 0 }
function Set-CMFilterAll  { param([IntPtr]$MsgWin) $script:filterCalls++; $script:filterTarget = $MsgWin
                            $script:unreadTitled = $false; $script:appearAfter = $script:archiveCalls + 1; return $true }

# 관리함이 늦게 떠도(세 번째 조회) 기다렸다가 핸들을 돌려준다.
$script:archiveCalls = 0; $script:appearAfter = 3
$sw = [Diagnostics.Stopwatch]::StartNew()
$h = Open-CMArchive
Check 'Open-CMArchive: 늦게 뜬 관리함을 기다려 찾는다' (($h -is [IntPtr]) -and $h -eq [IntPtr]777) "got $h"
Check 'Open-CMArchive: 뜨면 바로 돌려준다(10초 미만)' ($sw.Elapsed.TotalSeconds -lt 10) "$($sw.Elapsed.TotalSeconds)s"

# 끝내 안 뜨면 0을 돌려주지 않고 오류를 낸다(최대 20초).
$script:archiveCalls = 0; $script:appearAfter = 0
$sw = [Diagnostics.Stopwatch]::StartNew()
$threw = $false; $msg = ''
try { $h = Open-CMArchive } catch { $threw = $true; $msg = $_.Exception.Message }
$t = $sw.Elapsed.TotalSeconds
Check 'Open-CMArchive: 안 뜨면 오류를 낸다' $threw "returned $h"
Check 'Open-CMArchive: 오류 문구가 관리함을 말한다' ($msg -like '*메시지 관리함*') $msg
Check 'Open-CMArchive: 약 20초 기다린 뒤 포기한다' ($t -ge 18 -and $t -lt 30) "${t}s"
Check 'Open-CMArchive: 기다리는 동안 다시 조회한다' ($script:archiveCalls -ge 5) "calls=$($script:archiveCalls)"
Check 'Open-CMArchive: 버튼을 누르기 전에 광고 팝업을 닫는다' ($script:adCalls -ge 1) "adCalls=$($script:adCalls)"

# 필터가 '안읽은 메시지'라 관리함이 'N개의 안읽은 메시지' 제목으로 뜨면 필터를 바꿔 '메시지 관리함'을 돌려준다.
$script:archiveCalls = 0; $script:appearAfter = 0; $script:filterCalls = 0; $script:unreadTitled = $true
$h = $null
try { $h = Open-CMArchive -TimeoutSec 6 } catch {}
Check 'Open-CMArchive: 안읽은 메시지 제목이면 필터를 전체로 바꾼다' ($script:filterCalls -eq 1 -and $script:filterTarget -eq [IntPtr]888) "filterCalls=$($script:filterCalls)"
Check 'Open-CMArchive: 필터를 바꾼 뒤 관리함 핸들을 돌려준다' ($h -eq [IntPtr]777) "got $h"
$script:unreadTitled = $false

# ---- 발송 뒤 안내: 창이 닫혔든 남았든 '발송 완료'라고 단정하지 않고 tbl_send 확인으로 보낸다.
$hasNotice = [bool](Get-Command Get-CMSendNotice -ErrorAction SilentlyContinue)
Check 'Get-CMSendNotice가 있다' $hasNotice
if ($hasNotice) {
    # 창이 남은 경우는 실제로 살아 있는 숨은 창(화면에 띄우지 않는 폼)의 핸들로, 닫힌 경우는 0 핸들로 본다.
    Add-Type -AssemblyName System.Windows.Forms
    $form = New-Object System.Windows.Forms.Form
    $live = $form.Handle
    $closed = Get-CMSendNotice -Compose ([IntPtr]::Zero) -Name '홍길동'
    $open   = Get-CMSendNotice -Compose $live -Name '홍길동'
    $form.Dispose()
    foreach ($pair in @(@('창 닫힘', $closed), @('창 남음', $open))) {
        $label, $text = $pair
        Check "${label}: '발송 완료'라고 하지 않는다" ($text -notmatch '발송 완료') $text
        Check "${label}: tbl_send 확인을 안내한다" ($text -match 'tbl_send' -and $text -match 'cm_export\.py --sent') $text
    }
    Check '창 남음: 다시 누르지 말라고 한다' ($open -match '다시 누르지') $open
    Check '창 닫힘: 창이 닫혔다고만 말한다' ($closed -match '창 닫힘') $closed
}

$reply = Get-Content (Join-Path $PSScriptRoot '..\cm_reply.ps1') -Raw -Encoding utf8
Check "cm_reply.ps1: '발송 완료' 문구가 없다" ($reply -notmatch '발송 완료')
Check 'cm_reply.ps1: 회신 창 핸들을 그대로 넘겨 안내한다' ($reply -match 'Get-CMSendNotice -Compose \$compose ')

# ---- 첨부 대상 고르기: 파일명 패턴과 보낸사람 필터
$rows = @(
    [pscustomobject]@{ Index = 0; C0 = '홍길동'; C3 = '체크리스트.hwp' },
    [pscustomobject]@{ Index = 1; C0 = '김철수'; C3 = '체크리스트.hwp' },
    [pscustomobject]@{ Index = 2; C0 = '홍길동'; C3 = '사진.jpg' },
    [pscustomobject]@{ Index = 3; C0 = '이[영]희'; C3 = '계획서.hwp' }
)
$r = Find-CMAttachmentRow -Rows $rows -Match '*체크리스트*'
Check 'Find-CMAttachmentRow: -From 없으면 파일명만 본다' ($r.Count -eq 2) "count=$($r.Count)"
$r = Find-CMAttachmentRow -Rows $rows -Match '*체크리스트*' -From '홍길동'
Check 'Find-CMAttachmentRow: -From으로 보낸사람을 가린다' ($r.Count -eq 1 -and $r[0].C0 -eq '홍길동') "count=$($r.Count)"
$r = Find-CMAttachmentRow -Rows $rows -Match '*' -From '홍'
Check 'Find-CMAttachmentRow: -From은 부분일치다' ($r.Count -eq 2) "count=$($r.Count)"
$r = Find-CMAttachmentRow -Rows $rows -Match '*' -From '이[영]희'
Check 'Find-CMAttachmentRow: -From의 대괄호는 글자 그대로 본다' ($r.Count -eq 1 -and $r[0].Index -eq 3) "count=$($r.Count)"
$r = Find-CMAttachmentRow -Rows $rows -Match '*.pdf' -From '홍길동'
Check 'Find-CMAttachmentRow: 맞는 게 없으면 0건' ($r.Count -eq 0) "count=$($r.Count)"

$save = Get-Content (Join-Path $PSScriptRoot '..\cm_save_attachments.ps1') -Raw -Encoding UTF8
Check 'cm_save_attachments.ps1: 행을 다시 찾을 때 보낸사람과 일시까지 맞춘다' ($save -match '\$_\.C0 -eq \$t\.C0 -and \$_\.C2 -eq \$t\.C2')
Check 'cm_save_attachments.ps1: 전체 드라이브 탐색은 -DeepSearch일 때만' ($save -match '\$DeepSearch -and')

# ---- 저장 대기: 가짜 창과 임시 폴더의 실제 파일로 본다
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('cmtest' + [guid]::NewGuid().ToString('N').Substring(0, 8)); New-Item -ItemType Directory $tmp | Out-Null
$script:fakeDlg = [IntPtr]::Zero; $script:fakeDup = [IntPtr]::Zero; $script:closed = @()
function Find-CMWindow { param([string]$TitlePattern, [string]$Class = '#32770')
    if ($TitlePattern -eq '이미 존재') { return $script:fakeDup }; if ($TitlePattern -eq '파일 다운로드 중') { return $script:fakeDlg }; [IntPtr]::Zero }
function Close-CMDialog { param([IntPtr]$Dialog, [string]$ButtonText) $script:closed += $ButtonText; return $true }
try {
    $bytes = { param($n, $len) [IO.File]::WriteAllBytes((Join-Path $tmp $n), [byte[]]::new($len)) }
    & $bytes '가[1].hwp' 10; & $bytes '나.hwp' 20
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Wait-CMSavedFiles -Names '가[1].hwp', '나.hwp' -Sizes 10, 20 -Dirs $tmp
    Check 'Wait-CMSavedFiles: 크기가 맞으면 바로 끝난다(대괄호 이름 포함)' ($r.State -eq 'OK' -and $r.Found.Count -eq 2 -and $sw.ElapsedMilliseconds -lt 1000) "$($r.State) $($sw.ElapsedMilliseconds)ms"
    $r = Wait-CMSavedFiles -Names '가[1].hwp', '나.hwp' -Sizes 10, 99 -Dirs $tmp -SaveWaitSec 1
    Check 'Wait-CMSavedFiles: 덜 받은 파일은 완료로 보지 않는다' ($r.State -eq 'TIMEOUT' -and $r.Found.Count -eq 1) "$($r.State) $($r.Found.Count)"
    $f = Get-Item (Join-Path $tmp '나.hwp'); $b = @{ $f.FullName = "$($f.Length) $($f.LastWriteTimeUtc.Ticks)" }
    $r = Wait-CMSavedFiles -Names '나.hwp' -Sizes 20 -Dirs $tmp -Before $b -SaveWaitSec 1
    Check 'Wait-CMSavedFiles: 누르기 전부터 있던 파일은 받은 것으로 치지 않는다' ($r.State -eq 'TIMEOUT') $r.State
    $r = Wait-CMSavedFiles -Names '나.hwp' -Dirs $tmp
    Check 'Wait-CMSavedFiles: 크기를 모르면 크기가 멈춘 것으로 본다' ($r.State -eq 'OK') $r.State
    $script:fakeDup = [IntPtr]1
    $r = Wait-CMSavedFiles -Names '없음.hwp' -Sizes 5 -Dirs $tmp
    Check 'Wait-CMSavedFiles: 동명 확인 창이면 받기취소하고 DUPLICATE' ($r.State -eq 'DUPLICATE' -and $script:closed -contains '받기취소') $r.State
    $script:fakeDup = [IntPtr]::Zero; $script:fakeDlg = [IntPtr]2; $script:closed = @()
    $r = Wait-CMSavedFiles -Names '없음.hwp' -Sizes 5 -Dirs $tmp -StallSec 1
    Check 'Wait-CMSavedFiles: 진전 없는 다운로드는 취소하고 STALLED' ($r.State -eq 'STALLED' -and $script:closed -contains '취소') $r.State
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }

""
if ($script:fail) { "실패 $($script:fail)건"; exit 1 } else { '모두 통과'; exit 0 }
