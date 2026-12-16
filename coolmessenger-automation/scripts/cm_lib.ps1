# 쿨메신저(CoolMessenger Gentoo) UI 자동화 공용 라이브러리
#
#   . "$PSScriptRoot\cm_lib.ps1"
#
# 쿨메신저는 32비트 MFC 셸 + CEF(크롬) 뷰 구조다. 목록·버튼·대화상자는
# 전부 네이티브 Win32라 메시지로 다룰 수 있고, 본문 에디터만 CEF다.

Add-Type @"
using System;using System.Text;using System.Runtime.InteropServices;using System.Collections.Generic;
public class CM {
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int GetWindowTextW(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr PostMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
  [DllImport("user32.dll",EntryPoint="SendMessageTimeoutW")]
    public static extern IntPtr SendMessageTimeout(IntPtr h,uint m,IntPtr w,IntPtr l,uint f,uint t,out IntPtr res);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk,byte scan,uint flags,IntPtr extra);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h,int c);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f,uint x,uint y,uint d,IntPtr e);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(POINT p);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  // 가려진 창도 찍힌다(플래그 2 = PW_RENDERFULLCONTENT). CopyFromScreen은 맨 앞 창만 찍힌다.
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [DllImport("kernel32.dll")] public static extern IntPtr OpenProcess(uint a,bool i,uint pid);
  [DllImport("kernel32.dll")] public static extern IntPtr VirtualAllocEx(IntPtr p,IntPtr a,UIntPtr s,uint t,uint pr);
  [DllImport("kernel32.dll")] public static extern bool VirtualFreeEx(IntPtr p,IntPtr a,UIntPtr s,uint t);
  [DllImport("kernel32.dll")] public static extern bool WriteProcessMemory(IntPtr p,IntPtr a,byte[] b,UIntPtr s,out UIntPtr w);
  [DllImport("kernel32.dll")] public static extern bool ReadProcessMemory(IntPtr p,IntPtr a,byte[] b,UIntPtr s,out UIntPtr r);
  [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
  [StructLayout(LayoutKind.Sequential)] public struct RECT  { public int L, T, R, B; }
  public static string Cls(IntPtr h){var s=new StringBuilder(256);GetClassName(h,s,256);return s.ToString();}
  public static string Txt(IntPtr h){var s=new StringBuilder(1024);GetWindowTextW(h,s,1024);return s.ToString();}
  public static List<IntPtr> Kids(IntPtr p){var l=new List<IntPtr>();EnumChildWindows(p,(h,x)=>{l.Add(h);return true;},IntPtr.Zero);return l;}
  public static List<IntPtr> Tops(uint pid){var l=new List<IntPtr>();EnumWindows((h,x)=>{uint p;GetWindowThreadProcessId(h,out p);if(p==pid)l.Add(h);return true;},IntPtr.Zero);return l;}
  // SendMessage는 상대 앱이 모달을 띄우면 영영 안 돌아온다. 항상 타임아웃판을 쓴다.
  public static IntPtr Msg(IntPtr h,uint m,IntPtr w,IntPtr l){ IntPtr r; SendMessageTimeout(h,m,w,l,0x0002,5000,out r); return r; }
}
"@

# ------------------------------------------------------------------ 기본 조회
function Get-CMPid { (Get-Process CoolMessenger -ErrorAction Stop).Id }

function Find-CMWindow {
    <# 제목으로 쿨메신저 최상위 창을 찾는다. #>
    param([string]$TitlePattern, [string]$Class = '#32770')
    foreach ($t in [CM]::Tops([uint32](Get-CMPid))) {
        if ([CM]::Cls($t) -eq $Class -and [CM]::Txt($t) -match $TitlePattern) { return $t }
    }
    return [IntPtr]::Zero
}

function Test-CMDesktopLocked {
    <# Windows 잠금 화면이 맨 앞이거나 맨 앞 창이 없으면(화면 꺼짐·보안 데스크톱, GetForegroundWindow=0) $true.
       LockApp 프로세스는 잠금을 풀어도 남아 있으므로 프로세스 존재만으로 판정하지 않는다. 잠금 중에는 실제 클릭이 쿨메신저에 닿지 않아
       WindowFromPoint 검사가 '좌표가 조직도 위가 아님'으로 실패하고 PrintWindow도 빈 그림을 낸다(실측). #>
    $fg = [CM]::GetForegroundWindow()
    if ($fg -eq [IntPtr]::Zero) { return $true }
    [uint32]$fgPid = 0; [void][CM]::GetWindowThreadProcessId($fg, [ref]$fgPid)
    $name = try { (Get-Process -Id $fgPid -ErrorAction Stop).ProcessName } catch { '' }
    $title = [CM]::Txt($fg)
    return ($name -eq 'LockApp') -or ($title -like '*잠금 화면*') -or ($title -like '*Lock screen*')
}

function Open-CMArchive {
    <#  메시지 관리함(받은 메시지 전체)을 연다.

        주의: 새 메시지가 오면 제목이 'N개의 안읽은 메시지'인 **수신 알림 창**이
        저절로 열리는데, 생김새가 관리함과 같아서 헷갈린다. 그 창은 방금 온
        메시지만 담고 있어 목록이 몇 건뿐이고, 시간이 지나면 그마저 빠진다.
        전체 이력과 지난 첨부를 다루려면 그 창을 닫고 메인 창의
        [메시지관리함 열기](Ctrl+B)로 진짜 관리함(제목 '메시지 관리함')을 열어야 한다.
        관리함은 늦게 뜰 때가 있어 제목을 최대 $TimeoutSec초 폴링하고, 못 찾으면 오류를 낸다. #>
    param([int]$TimeoutSec = 20)
    $archive = Find-CMWindow -TitlePattern '^메시지 관리함$'
    if ($archive -ne [IntPtr]::Zero) { return $archive }

    # 광고 팝업이 맨 앞에 있으면 관리함 열기 버튼이 먹지 않는다(2026-11-25 실측).
    $null = Close-CMAdPopups

    # 수신 알림 창이 떠 있으면 닫는다(관리함과 목록이 다르다).
    $popup = Find-CMWindow -TitlePattern '안읽은 메시지'
    if ($popup -ne [IntPtr]::Zero) {
        # 안 읽은 메시지가 남아 있으면 진짜 관리함도 이 제목이다. 목록이 길면 관리함이니 그대로 쓴다.
        if ((Get-CMListCount -MsgWin $popup) -ge 30) { return $popup }
        $null = Set-CMActive -Hwnd $popup
        $btn = Find-CMControl -Parent $popup -Class 'Button' -TextLike '닫기*'
        if ($btn -ne [IntPtr]::Zero) { [void][CM]::Msg($btn, 0x00F5, [IntPtr]0, [IntPtr]0); $null = Wait-CMClosed -Hwnd $popup -TimeoutMs 2000 }
    }
    $main = Find-CMWindow -TitlePattern '^COOLMESSENGER$'
    if ($main -eq [IntPtr]::Zero) { throw '쿨메신저 메인 창을 찾지 못했습니다.' }
    $null = Set-CMActive -Hwnd $main
    $open = Find-CMControl -Parent $main -Class 'Button' -TextLike '메시지관리함 열기*'
    [void][CM]::Msg($open, 0x00F5, [IntPtr]0, [IntPtr]0)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $filtered = $false
    do {
        Start-Sleep -Milliseconds 200
        $archive = Find-CMWindow -TitlePattern '^메시지 관리함$'
        if ($archive -ne [IntPtr]::Zero) { return $archive }
        # 관리함 목록 필터가 '안읽은 메시지'면 관리함 제목이 'N개의 안읽은 메시지'로 뜬다(수신 알림 창과 같은 제목).
        # 버튼을 누른 뒤 이 제목이 뜨면 필터를 '전체 메시지'로 바꿔 제목을 '메시지 관리함'으로 돌린다.
        $unread = Find-CMWindow -TitlePattern '\d+개의 안읽은 메시지$'
        if ($unread -ne [IntPtr]::Zero) {
            if (-not $filtered) { $filtered = $true; if (Set-CMFilterAll -MsgWin $unread) { continue } }
            # 필터가 이미 '전체 메시지'여도 안 읽은 메시지가 남아 있으면 제목이 'N개의 안읽은 메시지'로 남는다
            # (2026-11-25 오후 실측, 목록 1000건). 수신 알림 창은 몇 건뿐이므로 목록 길이로 가른다.
            if ((Get-CMListCount -MsgWin $unread) -ge 30) { return $unread }
        }
    } while ((Get-Date) -lt $deadline)
    throw "메시지 관리함이 ${TimeoutSec}초 안에 열리지 않았습니다."
}

function Set-CMArchiveTab {
    <#  관리함 탭을 '받은메시지'·'보낸메시지' 중 하나로 바꾼다. 관리함은 마지막 탭을 기억하므로
        받은 메시지를 다루는 스크립트는 열자마자 '받은메시지'로 돌린다. 보낸메시지 탭인 채로 첨부 저장을
        돌리면 보낸 목록을 받은 목록으로 읽어 엉뚱한 행을 집는다(2026-12-10 실측). 탭 버튼이 없으면 $false. #>
    param([IntPtr]$MsgWin, [ValidateSet('받은메시지', '보낸메시지')][string]$Tab = '받은메시지')
    $btn = Find-CMControl -Parent $MsgWin -Class 'Button' -TextLike $Tab
    if ($btn -eq [IntPtr]::Zero) { return $false }
    [void][CM]::Msg($btn, 0x00F5, [IntPtr]0, [IntPtr]0)     # 목록이 바뀐 뒤에 돌아온다(약 0.35초 실측)
    Start-Sleep -Milliseconds 200
    return $true
}

function Get-CMListCount {
    <#  창 안 '메시지 리스트' 목록의 행 수. 목록이 없으면 0. #>
    param([IntPtr]$MsgWin)
    $list = Find-CMControl -Parent $MsgWin -Class 'SysListView32' -TextLike '메시지 리스트*'
    if ($list -eq [IntPtr]::Zero) { return 0 }
    return [int][CM]::Msg($list, 0x1004, [IntPtr]0, [IntPtr]0)
}

function Close-CMAdPopups {
    <#  쿨메신저 광고 팝업('크리스마스부터…' 등)을 닫는다. 표지는 자식 버튼 '오늘 하루 이창 보지 않기'다.
        맨 앞에 남아 있으면 관리함 열기 등 버튼 클릭이 조용히 먹지 않는다. 닫은 개수를 돌려준다. #>
    $n = 0
    try { $tops = [CM]::Tops([uint32](Get-CMPid)) } catch { return 0 }
    foreach ($t in $tops) {
        if (-not [CM]::IsWindowVisible($t) -or [CM]::Cls($t) -ne '#32770') { continue }
        $ad = Find-CMControl -Parent $t -Class 'Button' -TextLike '*오늘 하루 이창 보지 않기*'
        if ($ad -ne [IntPtr]::Zero) { [void][CM]::PostMessage($t, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero); $n++ }
    }
    if ($n) { Start-Sleep -Seconds 1 }
    return $n
}

function Set-CMFilterAll {
    <#  관리함 목록 필터를 '전체 메시지'로 바꾼다. 필터 버튼 글자가 현재 필터 이름이다('안읽은 메시지' 등).
        드롭다운은 커스텀 팝업 CMenuEx라 실제 마우스로 버튼을 누르고, 첫 항목 '전체 메시지'(팝업 위에서 약 17px)를
        다시 누른 뒤 남는 팝업 창을 WM_CLOSE로 닫는다(2026-11-25 실측, 팝업 높이 190px에 7항목). #>
    param([IntPtr]$MsgWin)
    $btn = Find-CMControl -Parent $MsgWin -Class 'Button' -TextLike '안읽은 메시지'
    if ($btn -eq [IntPtr]::Zero) { return $false }
    $null = Set-CMActive -Hwnd $MsgWin
    $r = New-Object CM+RECT; [void][CM]::GetWindowRect($btn, [ref]$r)
    Invoke-CMClick -X ([int](($r.L + $r.R) / 2)) -Y ([int](($r.T + $r.B) / 2))
    Start-Sleep -Milliseconds 800
    $menu = Find-CMWindow -TitlePattern '^CMenuEx$'
    if ($menu -eq [IntPtr]::Zero) { return $false }
    $m = New-Object CM+RECT; [void][CM]::GetWindowRect($menu, [ref]$m)
    Invoke-CMClick -X ([int](($m.L + $m.R) / 2)) -Y ($m.T + 17)
    Start-Sleep -Milliseconds 800
    $menu = Find-CMWindow -TitlePattern '^CMenuEx$'
    if ($menu -ne [IntPtr]::Zero) { [void][CM]::PostMessage($menu, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) }
    return $true
}

function Get-CMSendNotice {
    <#  [보내기] 뒤 안내 문구. 클릭은 5~15초 늦게 반영될 때가 있어 창이 닫혔는지로
        발송을 단정하지 않는다. 창이 남았다고 다시 누르면 중복 발송이 된다. #>
    param([IntPtr]$Compose, [string]$Name)
    $check = "발송 여부는 'python scripts/cm_export.py --sent --since <보낸 시각>'으로 tbl_send를 조회해 확인하세요."
    if ([CM]::IsWindow($Compose)) { "회신 창이 아직 열려 있습니다($Name). [보내기]를 다시 누르지 말고 먼저 $check" }
    else                          { "회신 창 닫힘($Name). $check" }
}

function Find-CMControl {
    param([IntPtr]$Parent, [string]$Class, [string]$TextLike)
    foreach ($c in [CM]::Kids($Parent)) {
        if ($Class -and [CM]::Cls($c) -ne $Class) { continue }
        if ($TextLike) { if ([CM]::Txt($c) -like $TextLike) { return $c } } else { return $c }
    }
    return [IntPtr]::Zero
}

function Get-CMShownSender {
    <# 미리보기 창에 실제로 떠 있는 메시지의 보낸사람. 선택 행과 다를 수 있어 매번 확인한다. #>
    param([IntPtr]$MsgWin)
    foreach ($c in [CM]::Kids($MsgWin)) {
        if ([CM]::Txt($c) -match '^보낸사람\s*:\s*(.+)$') { return $Matches[1].Trim() }
    }
    return ''
}

# ------------------------------------------------------------------ 창 활성화
function Set-CMActive {
    <#  SetForegroundWindow는 포그라운드 잠금 때문에 그냥은 실패한다.
        ALT를 눌렀다 떼면 시스템이 사용자 조작으로 간주해 통과된다.
        실제 마우스 클릭을 쓰려면 이 활성화가 선행되어야 한다. #>
    param([IntPtr]$Hwnd, [int]$Tries = 3)
    if (-not [CM]::IsIconic($Hwnd) -and [CM]::GetForegroundWindow() -eq $Hwnd) { return $true }
    for ($i = 0; $i -lt $Tries; $i++) {
        if ([CM]::IsIconic($Hwnd)) { [void][CM]::ShowWindow($Hwnd, 9) }
        [CM]::keybd_event(0x12, 0, 0, [IntPtr]::Zero)
        [void][CM]::SetForegroundWindow($Hwnd)
        [CM]::keybd_event(0x12, 0, 2, [IntPtr]::Zero)
        for ($k = 0; $k -lt 10; $k++) {
            Start-Sleep -Milliseconds 50
            if ([CM]::GetForegroundWindow() -eq $Hwnd) { Start-Sleep -Milliseconds 150; return $true }   # 앞으로 온 뒤 그려질 틈
        }
    }
    return $false
}

function Invoke-CMClick {
    param([int]$X, [int]$Y, [switch]$Right)
    [void][CM]::SetCursorPos($X, $Y); Start-Sleep -Milliseconds 250
    if ($Right) { [CM]::mouse_event(0x0008,0,0,0,[IntPtr]::Zero); [CM]::mouse_event(0x0010,0,0,0,[IntPtr]::Zero) }
    else        { [CM]::mouse_event(0x0002,0,0,0,[IntPtr]::Zero); [CM]::mouse_event(0x0004,0,0,0,[IntPtr]::Zero) }
    Start-Sleep -Milliseconds 400
}

# ------------------------------------------------------------------ 메시지 목록
# 대상이 32비트라 LVITEMW의 포인터는 4바이트다. 64비트 구조체를 그대로 쓰면 안 된다.
function Read-CMList {
    <# 메시지 리스트를 읽어 [보낸사람, 제목, 날짜/시간, 첨부파일] 행으로 돌려준다. #>
    param([IntPtr]$List, [int]$Cols = 4, [int]$Max = 200)
    $LVM_GETITEMCOUNT = 0x1004; $LVM_GETITEMTEXTW = 0x1073
    $count = [int][CM]::Msg($List, $LVM_GETITEMCOUNT, [IntPtr]0, [IntPtr]0)
    $hProc = [CM]::OpenProcess(0x0438, $false, [uint32](Get-CMPid))
    if ($hProc -eq [IntPtr]::Zero) { throw '쿨메신저 프로세스를 열 수 없습니다.' }
    $rem = [CM]::VirtualAllocEx($hProc, [IntPtr]::Zero, [UIntPtr]4096, 0x3000, 4)
    $textOff = 256
    $rows = @()
    for ($i = 0; $i -lt [Math]::Min($count, $Max); $i++) {
        $row = [ordered]@{ Index = $i }
        for ($j = 0; $j -lt $Cols; $j++) {
            $b = New-Object byte[] 64
            [BitConverter]::GetBytes([uint32]1).CopyTo($b, 0)                              # mask = LVIF_TEXT
            [BitConverter]::GetBytes([int32]$i).CopyTo($b, 4)                              # iItem
            [BitConverter]::GetBytes([int32]$j).CopyTo($b, 8)                              # iSubItem
            [BitConverter]::GetBytes([uint32]([int64]$rem + $textOff)).CopyTo($b, 20)      # pszText (32비트 포인터)
            [BitConverter]::GetBytes([int32]512).CopyTo($b, 24)                            # cchTextMax
            $w = [UIntPtr]::Zero
            [void][CM]::WriteProcessMemory($hProc, $rem, $b, [UIntPtr]64, [ref]$w)
            [void][CM]::Msg($List, $LVM_GETITEMTEXTW, [IntPtr]$i, $rem)
            $buf = New-Object byte[] 1024; $r = [UIntPtr]::Zero
            [void][CM]::ReadProcessMemory($hProc, [IntPtr]([int64]$rem + $textOff), $buf, [UIntPtr]1024, [ref]$r)
            $s = [System.Text.Encoding]::Unicode.GetString($buf)
            $z = $s.IndexOf([char]0); if ($z -ge 0) { $s = $s.Substring(0, $z) }
            $row["C$j"] = $s
        }
        $rows += [pscustomobject]$row
    }
    [void][CM]::VirtualFreeEx($hProc, $rem, [UIntPtr]0, 0x8000)
    [void][CM]::CloseHandle($hProc)
    return @{ Count = $count; Rows = $rows }
}

function Find-CMAttachmentRow {
    <# Read-CMList 행 가운데 첨부파일명(C3)이 -Match 와일드카드와 맞는 것을 고른다.
       -From을 주면 보낸사람(C0)에 그 문구가 들어간 것만 남긴다(와일드카드 문자는 글자 그대로). #>
    param($Rows, [string]$Match, [string]$From)
    $who = if ($From) { '*' + [WildcardPattern]::Escape($From) + '*' }
    @($Rows | Where-Object { $_.C3 -like $Match -and (-not $who -or $_.C0 -like $who) })
}

function Get-CMRowPoint {
    <# 목록 행의 화면 좌표. 행이 추가되면 인덱스가 밀리므로 클릭 직전에 다시 구한다. #>
    param([IntPtr]$List, [int]$Index)
    $LVM_GETITEMRECT = 0x100E
    [void][CM]::Msg($List, 0x1013, [IntPtr]$Index, [IntPtr]0)      # LVM_ENSUREVISIBLE. 화면 밖 행의 좌표는 목록을 벗어난다
    $hProc = [CM]::OpenProcess(0x0438, $false, [uint32](Get-CMPid))
    $rem = [CM]::VirtualAllocEx($hProc, [IntPtr]::Zero, [UIntPtr]64, 0x3000, 4)
    $b = New-Object byte[] 16
    [BitConverter]::GetBytes([int32]0).CopyTo($b, 0)      # LVIR_BOUNDS
    $w = [UIntPtr]::Zero
    [void][CM]::WriteProcessMemory($hProc, $rem, $b, [UIntPtr]16, [ref]$w)
    [void][CM]::Msg($List, $LVM_GETITEMRECT, [IntPtr]$Index, $rem)
    $buf = New-Object byte[] 16; $r = [UIntPtr]::Zero
    [void][CM]::ReadProcessMemory($hProc, $rem, $buf, [UIntPtr]16, [ref]$r)
    [void][CM]::VirtualFreeEx($hProc, $rem, [UIntPtr]0, 0x8000)
    [void][CM]::CloseHandle($hProc)
    $p = New-Object CM+POINT
    $p.X = [BitConverter]::ToInt32($buf, 0) + 40
    $p.Y = [int](([BitConverter]::ToInt32($buf, 4) + [BitConverter]::ToInt32($buf, 12)) / 2)
    [void][CM]::ClientToScreen($List, [ref]$p)
    return $p
}

function Select-CMMessage {
    <#  목록에서 행을 실제 마우스로 눌러 미리보기까지 바꾼다.
        LVM_SETITEMSTATE로 선택만 바꾸면 선택 표시는 옮겨가도 미리보기는
        그대로라, 첨부 저장이 엉뚱한 메시지에 적용된다. 반드시 클릭해야 한다.
        같은 사람이 여러 통 보냈으면 보낸사람만으로는 가릴 수 없으므로 -ExpectFile(첨부파일명)도 준다. #>
    param([IntPtr]$MsgWin, [IntPtr]$List, [string]$ExpectSender, [int]$Index, [int]$Tries = 4, [string]$ExpectFile)
    for ($t = 1; $t -le $Tries; $t++) {
        $null = Set-CMActive -Hwnd $MsgWin
        $p = Get-CMRowPoint -List $List -Index $Index
        if ([CM]::WindowFromPoint($p) -ne $List) { Start-Sleep -Milliseconds 300; continue }   # 다른 창이 가렸거나 목록 밖
        Invoke-CMClick -X $p.X -Y $p.Y
        # 파일명까지 확인하면 바뀌는 즉시, 보낸사람만 알면 예전 화면일 수 있어 1.2초를 채우고 본다
        if (-not $ExpectFile) { Start-Sleep -Milliseconds 1200 }
        $sw = [Diagnostics.Stopwatch]::StartNew()
        do {
            if ((Get-CMShownSender -MsgWin $MsgWin) -eq $ExpectSender -and (-not $ExpectFile -or (Test-CMShownFile -MsgWin $MsgWin -File $ExpectFile))) { return $true }
            Start-Sleep -Milliseconds 100
        } while ($ExpectFile -and $sw.ElapsedMilliseconds -lt 3000)
    }
    return $false
}

function Test-CMShownFile {
    <# 미리보기 첨부 칸에 '<파일명> (18 KB)' 글자가 보이는지. #>
    param([IntPtr]$MsgWin, [string]$File)
    foreach ($c in [CM]::Kids($MsgWin)) { if ([CM]::IsWindowVisible($c) -and [CM]::Txt($c).StartsWith("$File (")) { return $true } }
    return $false
}

# ------------------------------------------------------------------ 대화상자
function Wait-CMClosed {
    <# 창이 사라지면 바로 $true, 제한 시간까지 남아 있으면 $false. #>
    param([IntPtr]$Hwnd, [int]$TimeoutMs = 2000)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ([CM]::IsWindow($Hwnd)) { if ($sw.ElapsedMilliseconds -gt $TimeoutMs) { return $false }; Start-Sleep -Milliseconds 100 }
    return $true
}

function Close-CMDialog {
    <#  모달 대화상자('파일 다운로드 중' 등)의 버튼은 BM_CLICK을 무시한다. 부모에 WM_COMMAND + 컨트롤 ID를 보내야 한다.
        ID는 창마다 달라 매번 GetDlgCtrlID로 읽는다(확인 1·2·5025 등 제각각). #>
    param([IntPtr]$Dialog, [string]$ButtonText)
    foreach ($c in [CM]::Kids($Dialog)) {
        if ([CM]::Cls($c) -eq 'Button' -and [CM]::Txt($c) -like "*$ButtonText*") {
            $id = [CM]::GetDlgCtrlID($c)
            [void][CM]::PostMessage($Dialog, 0x0111, [IntPtr]$id, $c)
            return Wait-CMClosed -Hwnd $Dialog -TimeoutMs 2000
        }
    }
    return $false
}

function Wait-CMSavedFiles {
    <#  [모든파일 저장] 뒤 파일이 다 들어올 때까지 본다. 반환: @{ State; Found = 파일명→경로 }
        State: OK / DUPLICATE / STALLED / TIMEOUT

        저장 폴더 후보만 0.2초마다 보고, DB에 적힌 크기와 같아지는 순간 끝낸다. 크기를 모르면 두 번 연속 같아야 한다.
        DUPLICATE: 저장 폴더(DownPath)에 같은 이름 파일이 있으면 '같은 이름을 가진 파일이 이미 존재합니다' 창이 떠
        전송이 멈춘다. 이 창을 모르면 전송멈춤으로 잘못 보고하고 재시도해도 같은 창이 또 뜬다.
        STALLED: 다운로드 창이 0 bytes에서 멈춘 채 오류 없이 남는 경우(57분 멈춘 적이 있다). 받은 크기가 $StallSec 동안
        그대로면 [취소]한다. 큰 파일이 늘고 있으면 계속 기다린다.
        TIMEOUT: 다운로드 창은 끝났는데 $SaveWaitSec 동안 파일이 안 보임(동기화 드라이브는 수십 초 늦기도 한다).
        -Overwrite면 [다시받기]로 DownPath의 기존 파일을 덮어쓴다(미실측, 기존 파일을 잃으므로 기본값이 아니다). #>
    param([string[]]$Names, [long[]]$Sizes, [string[]]$Dirs, [hashtable]$Before = @{}, [int]$StallSec = 25, [int]$SaveWaitSec = 45, [switch]$Overwrite)
    $found = @{}; $last = @{}; $seen = 0L; $sw = [Diagnostics.Stopwatch]::StartNew(); $moved = 0L; $gone = -1L; $dlgSeen = $false
    while ($true) {
        $sum = 0L
        for ($i = 0; $i -lt $Names.Count; $i++) {
            $n = $Names[$i]; if ($found[$n]) { $sum += $last[$n]; continue }
            foreach ($d in $Dirs) {
                $f = Get-Item -LiteralPath (Join-Path $d $n) -ErrorAction SilentlyContinue
                if (-not $f -or $Before["$($f.FullName)"] -eq "$($f.Length) $($f.LastWriteTimeUtc.Ticks)") { continue }
                $sum += $f.Length
                $want = if ($Sizes -and $i -lt $Sizes.Count) { $Sizes[$i] } else { 0 }
                if (($want -gt 0 -and $f.Length -eq $want) -or ($want -le 0 -and $f.Length -gt 0 -and $last[$n] -eq $f.Length)) { $found[$n] = $f.FullName }
                $last[$n] = $f.Length; break
            }
        }
        $dup = Find-CMWindow -TitlePattern '이미 존재'
        if ($dup -ne [IntPtr]::Zero) {
            if (-not $Overwrite) { [void](Close-CMDialog -Dialog $dup -ButtonText '받기취소'); return @{ State = 'DUPLICATE'; Found = $found } }
            [void](Close-CMDialog -Dialog $dup -ButtonText '다시받기')
        }
        $dlg = Find-CMWindow -TitlePattern '파일 다운로드 중'
        if ($dlg -ne [IntPtr]::Zero) { $dlgSeen = $true }
        if ($found.Count -eq $Names.Count -and $dlg -eq [IntPtr]::Zero) { return @{ State = 'OK'; Found = $found } }
        $now = $sw.ElapsedMilliseconds
        if ($sum -ne $seen) { $seen = $sum; $moved = $now }
        if ($dlg -ne [IntPtr]::Zero) {
            $gone = -1L
            if ($now - $moved -gt 1000 * $StallSec) { [void](Close-CMDialog -Dialog $dlg -ButtonText '취소'); return @{ State = 'STALLED'; Found = $found } }
        } else {
            if ($gone -lt 0) { $gone = $now }
            if ($now - [Math]::Max($gone, $moved) -gt 1000 * $SaveWaitSec) { return @{ State = 'TIMEOUT'; Found = $found } }
        }
        Start-Sleep -Milliseconds 200
    }
}
