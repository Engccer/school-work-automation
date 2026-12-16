<#
  "웹 페이지 메시지"(Win32 메시지 창)를 뜨는 즉시 읽고, 허용한 문구일 때만 [확인]을 이어서 누른다.
  고정 대기(Start-Sleep N 뒤 dlg.ps1)를 대신한다. 허용하지 않은 창은 누르지 않고 멈춘다.

  사용(정규식 여러 개는 ;; 로 잇는다. 문구의 공백은 한 칸으로 줄여 비교):
    powershell -NoProfile -ExecutionPolicy Bypass -File dlg_chain.ps1 -Press "^수신자를 지정하지 않으면 내부결재로" -UntilWindow "문서처리 |"
    powershell -NoProfile -ExecutionPolicy Bypass -File dlg_chain.ps1 -Done "^정상적으로 처리되었습니다" -WaitGone WXSClient

  -Press       눌러도 되는 중간 창 문구
  -Done        이 문구의 창을 닫으면 끝
  -UntilWindow 이 글자가 든 제목의 창이 보이면 끝(메시지 창이 떠 있으면 그것부터 처리)
  -WaitGone    -Done 뒤 이 이름의 프로세스가 모두 사라질 때까지 기다린다
  종료 코드: 0 끝남 / 2 인자 오류 / 3 허용하지 않은 창·후보 여럿·확인 버튼 없음 / 4 시간 초과·안 닫힘
#>
param(
  [string]$Press = "",
  [string]$Done = "",
  [string]$UntilWindow = "",
  [string]$WaitGone = "",
  [int]$TimeoutSec = 30,
  [string]$Title = "웹 페이지 메시지"
)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
if (-not $Done -and -not $UntilWindow) { "ERR: -Done 이나 -UntilWindow 가 필요하다"; exit 2 }

$sig = @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public class DlgChain {
  public delegate bool EP(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EP cb, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, EP cb, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int m);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int m);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll")] static extern int GetDlgCtrlID(IntPtr h);
  [DllImport("user32.dll", EntryPoint="PostMessageW")] static extern bool PostMsg(IntPtr h, uint m, IntPtr w, IntPtr l);
  static string Txt(IntPtr h) { StringBuilder s = new StringBuilder(2048); GetWindowText(h, s, 2048); return s.ToString(); }
  static string Cls(IntPtr h) { StringBuilder s = new StringBuilder(256); GetClassName(h, s, 256); return s.ToString(); }
  public static bool Open(IntPtr h) { return IsWindow(h) && IsWindowVisible(h); }
  public static List<IntPtr> Messages(string title) {
    List<IntPtr> r = new List<IntPtr>();
    EnumWindows(delegate(IntPtr h, IntPtr l) { if (IsWindowVisible(h) && Cls(h) == "#32770" && Txt(h) == title) r.Add(h); return true; }, IntPtr.Zero);
    return r;
  }
  public static bool HasWindow(string part) {
    bool f = false;
    EnumWindows(delegate(IntPtr h, IntPtr l) { if (IsWindowVisible(h) && Txt(h).Contains(part)) { f = true; return false; } return true; }, IntPtr.Zero);
    return f;
  }
  public static string Text; public static List<string> Buttons; public static int OkId; public static int OkCount;
  public static void Read(IntPtr root) {
    List<string> t = new List<string>(); Buttons = new List<string>(); OkId = -1; OkCount = 0;
    EnumChildWindows(root, delegate(IntPtr h, IntPtr l) {
      string c = Cls(h), s = Txt(h).Trim();
      if (c == "Static" && s.Length > 0) t.Add(s);
      if (c == "Button") { Buttons.Add(s + "(" + GetDlgCtrlID(h) + ")"); if (s == "확인") { OkCount++; OkId = GetDlgCtrlID(h); } }
      return true; }, IntPtr.Zero);
    Text = System.Text.RegularExpressions.Regex.Replace(string.Join(" ", t.ToArray()), @"\s+", " ").Trim();
  }
  public static void Command(IntPtr h, int id) { PostMsg(h, 0x111, (IntPtr)id, IntPtr.Zero); }
}
"@
Add-Type -TypeDefinition $sig

$allow = @($Press -split ';;' | Where-Object { $_ })
$t0 = [Diagnostics.Stopwatch]::StartNew()
function Stop-Chain([int]$Code, [string]$Msg) { "{0}  total={1}ms" -f $Msg, $t0.ElapsedMilliseconds; exit $Code }

for ($n = 0; $n -lt 8; $n++) {
  $s = [Diagnostics.Stopwatch]::StartNew(); $h = [IntPtr]::Zero
  while ($true) {
    $m = [DlgChain]::Messages($Title)
    if ($m.Count -gt 1) { Stop-Chain 3 "STOP: 메시지 창이 $($m.Count)개라 누르지 않음. dlg.ps1 로 확인" }
    if ($m.Count -eq 1) { [DlgChain]::Read($m[0]); if ([DlgChain]::Text) { $h = $m[0]; break } }
    elseif ($UntilWindow -and [DlgChain]::HasWindow($UntilWindow)) { Stop-Chain 0 "OK: 창 나타남 [$UntilWindow]" }
    if ($s.Elapsed.TotalSeconds -gt $TimeoutSec) { Stop-Chain 4 "TIMEOUT: ${TimeoutSec}초 동안 창이 없음" }
    Start-Sleep -Milliseconds 100
  }
  $text = [DlgChain]::Text
  "DIALOG waited={0}ms [{1}] {2}" -f $s.ElapsedMilliseconds, $text, ([DlgChain]::Buttons -join ' ')
  $isDone = $Done -and $text -cmatch $Done
  if (-not $isDone -and -not @($allow | Where-Object { $text -cmatch $_ }).Count) { Stop-Chain 3 "STOP: 허용하지 않은 창이라 누르지 않음" }
  if ([DlgChain]::OkCount -ne 1) { Stop-Chain 3 "STOP: [확인] 버튼을 하나로 정할 수 없음" }
  $id = [DlgChain]::OkId
  [DlgChain]::Command($h, $id); "CLICKED id=$id"
  # 안 닫혀도 다시 누르지 않는다(이중 처리 방지)
  $c = [Diagnostics.Stopwatch]::StartNew()
  while ([DlgChain]::Open($h)) {
    if ($c.Elapsed.TotalSeconds -gt 10) { Stop-Chain 4 "TIMEOUT: 누른 창이 닫히지 않음" }
    Start-Sleep -Milliseconds 50
  }
  if ($isDone) {
    if ($WaitGone) {
      $g = [Diagnostics.Stopwatch]::StartNew()
      while (Get-Process -Name $WaitGone -ErrorAction SilentlyContinue) {
        if ($g.Elapsed.TotalSeconds -gt $TimeoutSec) { Stop-Chain 4 "TIMEOUT: $WaitGone 이 닫히지 않음(다른 문서 창이 열려 있을 수 있음)" }
        Start-Sleep -Milliseconds 100
      }
    }
    Stop-Chain 0 "OK: 완료"
  }
}
Stop-Chain 3 "STOP: 창이 너무 많이 이어짐"
