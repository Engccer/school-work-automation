# 작성 창(새 메시지·전달·회신) 공용 함수: 본문 HTML 변환, CF_HTML 클립보드, 키·클릭, 캡처.
#
#   . "$PSScriptRoot\cm_compose.ps1"     (cm_lib.ps1을 먼저 불러야 한다)

# 본문 평문 → 쿨메신저 에디터가 손으로 친 글에 만드는 것과 같은 HTML.
# 줄마다 <div style="line-height: 1.35;">, 빈 줄은 <div ...><br></div>,
# URL은 <a href="URL" style="cursor: pointer;">URL</a> (손으로 스페이스를 쳐 링크가 걸린 메시지의 MessageBody 실측).
function ConvertTo-CMBodyHtml([string]$text) {
    $div = '<div style="line-height: 1.35;">'
    $lines = ($text -replace "`r`n", "`n" -replace "`r", "`n").TrimEnd("`n") -split "`n"
    $sb = [Text.StringBuilder]::new()
    foreach ($ln in $lines) {
        if ($ln -eq '') { [void]$sb.Append("$div<br></div>"); continue }
        $out = [Text.StringBuilder]::new(); $pos = 0
        foreach ($m in [regex]::Matches($ln, 'https?://[^\s<>"]+')) {
            $url = $m.Value -replace '[\.,;:!?\)\]」』]+$', ''    # 문장부호·닫는 괄호는 링크에서 뺀다
            [void]$out.Append([Net.WebUtility]::HtmlEncode($ln.Substring($pos, $m.Index - $pos)))
            $u = [Net.WebUtility]::HtmlEncode($url)
            [void]$out.Append("<a href=`"$u`" style=`"cursor: pointer;`">$u</a>")
            $pos = $m.Index + $url.Length
        }
        [void]$out.Append([Net.WebUtility]::HtmlEncode($ln.Substring($pos)))
        $s = $out.ToString() -replace '  ', ' &nbsp;'     # 연속 공백 보존
        if ($s.StartsWith(' ')) { $s = '&nbsp;' + $s.Substring(1) }
        [void]$sb.Append("$div$s</div>")
    }
    # 기본 글꼴로 감싼다. 빼면 붙인 글이 Times New Roman 12pt가 된다(실측). 평문 붙여넣기의 틀과 같다.
    "$div<font face=`"굴림`" size=`"2`">" + $sb.ToString() + '</font></div>'
}

# CF_HTML(+평문) 클립보드 쓰기. 오프셋은 UTF-8 바이트 기준. pwsh는 MTA라 STA 스레드에서 넣는다.
function Set-CMClipboardHtml([string]$Html, [string]$Text) {
    $pre  = '<html><body><!--StartFragment-->'
    $post = '<!--EndFragment--></body></html>'
    $fmt  = "Version:0.9`r`nStartHTML:{0:D10}`r`nEndHTML:{1:D10}`r`nStartFragment:{2:D10}`r`nEndFragment:{3:D10}`r`n"
    $u = [Text.Encoding]::UTF8
    $hlen = $u.GetByteCount(($fmt -f 0, 0, 0, 0))
    $sH = $hlen; $sF = $sH + $u.GetByteCount($pre); $eF = $sF + $u.GetByteCount($Html); $eH = $eF + $u.GetByteCount($post)
    $cf = ($fmt -f $sH, $eH, $sF, $eF) + $pre + $Html + $post
    if (-not ('CMClip' -as [type])) {
        Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices; using System.Text;
public static class CMClip {
    [DllImport("user32.dll", SetLastError=true)] static extern bool OpenClipboard(IntPtr h);
    [DllImport("user32.dll")] static extern bool CloseClipboard();
    [DllImport("user32.dll")] static extern bool EmptyClipboard();
    [DllImport("user32.dll")] static extern IntPtr SetClipboardData(uint f, IntPtr h);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern uint RegisterClipboardFormat(string s);
    [DllImport("kernel32.dll")] static extern IntPtr GlobalAlloc(uint f, UIntPtr n);
    [DllImport("kernel32.dll")] static extern IntPtr GlobalLock(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool GlobalUnlock(IntPtr h);
    static IntPtr Mem(byte[] b) {
        IntPtr h = GlobalAlloc(0x0002, (UIntPtr)(b.Length + 2));
        IntPtr p = GlobalLock(h); Marshal.Copy(b, 0, p, b.Length);
        Marshal.WriteInt16(p, b.Length, 0); GlobalUnlock(h); return h;
    }
    public static void Set(string cfHtml, string text) {
        bool ok = false;
        for (int i = 0; i < 20 && !(ok = OpenClipboard(IntPtr.Zero)); i++) System.Threading.Thread.Sleep(100);
        if (!ok) throw new Exception("OpenClipboard failed");
        try {
            EmptyClipboard();
            SetClipboardData(RegisterClipboardFormat("HTML Format"), Mem(Encoding.UTF8.GetBytes(cfHtml)));
            SetClipboardData(13, Mem(Encoding.Unicode.GetBytes(text)));   // CF_UNICODETEXT
        } finally { CloseClipboard(); }
    }
}
'@
    }
    [CMClip]::Set($cf, $Text)
}

function Send-CtrlKey([byte]$vk) {
    [CM]::keybd_event(0x11, 0, 0, [IntPtr]::Zero); Start-Sleep -Milliseconds 40
    [CM]::keybd_event($vk, 0, 0, [IntPtr]::Zero);  Start-Sleep -Milliseconds 40
    [CM]::keybd_event($vk, 0, 2, [IntPtr]::Zero);  Start-Sleep -Milliseconds 40
    [CM]::keybd_event(0x11, 0, 2, [IntPtr]::Zero); Start-Sleep -Milliseconds 150
}
function Invoke-PointClick([int]$x, [int]$y) {
    [void][CM]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 120
    [CM]::mouse_event(0x0002, 0, 0, 0, [IntPtr]::Zero)
    [CM]::mouse_event(0x0004, 0, 0, 0, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 250
}
function Get-Rect([IntPtr]$h) { $r = New-Object CM+RECT; [void][CM]::GetWindowRect($h, [ref]$r); $r }
function Find-CMCompose {
    foreach ($t in [CM]::Tops([uint32](Get-CMPid))) {
        if ([CM]::IsWindowVisible($t) -and [CM]::Txt($t) -like '*크롬에디터*') { return $t }
    }
    $null
}
function Save-WindowShot([IntPtr]$win, [string]$path) {
    Add-Type -AssemblyName System.Drawing
    $rw = Get-Rect $win
    $bmp = New-Object Drawing.Bitmap (($rw.R - $rw.L), ($rw.B - $rw.T))
    $g = [Drawing.Graphics]::FromImage($bmp); $hdc = $g.GetHdc()
    [void][CM]::PrintWindow($win, $hdc, 2)     # 가려져 있어도 찍힌다
    $g.ReleaseHdc($hdc); $g.Dispose()
    $bmp.Save($path, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
}
