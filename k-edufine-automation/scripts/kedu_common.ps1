<#
  receive_doc.ps1·draft_doc.ps1 공통 함수. 단독으로 실행하지 않고 dot-source 한다.
  부르는 쪽이 $ProcName, $TimeoutSec, $Card 를 정해 둔다.
#>
$ErrorActionPreference = 'Stop'

$sig = @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public class Rcv {
  public delegate bool EP(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EP cb, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, EP cb, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int m);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int m);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern uint RegisterWindowMessage(string s);
  [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, IntPtr l, uint f, uint t, out IntPtr r);
  [DllImport("user32.dll", EntryPoint="PostMessageW")] public static extern bool PostMsg(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("oleacc.dll")] static extern int ObjectFromLresult(IntPtr lr, ref Guid riid, IntPtr w, [MarshalAs(UnmanagedType.IDispatch)] out object o);
  public static string Txt(IntPtr h) { StringBuilder s = new StringBuilder(2048); GetWindowText(h, s, 2048); return s.ToString(); }
  public static string Cls(IntPtr h) { StringBuilder s = new StringBuilder(256); GetClassName(h, s, 256); return s.ToString(); }
  public static bool Open(IntPtr h) { return IsWindow(h) && IsWindowVisible(h); }
  // pids 가 비면 모든 프로세스
  public static List<IntPtr> Find(int[] pids, string pattern) {
    List<IntPtr> r = new List<IntPtr>();
    EnumWindows(delegate(IntPtr h, IntPtr l) {
      if (!IsWindowVisible(h)) return true;
      uint p; GetWindowThreadProcessId(h, out p);
      if (pids.Length > 0 && Array.IndexOf(pids, (int)p) < 0) return true;
      if (System.Text.RegularExpressions.Regex.IsMatch(Txt(h), pattern)) r.Add(h);
      return true; }, IntPtr.Zero);
    return r;
  }
  public static string Statics(IntPtr root) {
    List<string> t = new List<string>();
    EnumChildWindows(root, delegate(IntPtr h, IntPtr l) { if (Cls(h) == "Static" && Txt(h).Trim().Length > 0) t.Add(Txt(h).Trim()); return true; }, IntPtr.Zero);
    return System.Text.RegularExpressions.Regex.Replace(string.Join(" ", t.ToArray()), @"\s+", " ");
  }
  public static object Doc(IntPtr root) {
    IntPtr ie = IntPtr.Zero;
    EnumChildWindows(root, delegate(IntPtr h, IntPtr l) { if (Cls(h) == "Internet Explorer_Server") { ie = h; return false; } return true; }, IntPtr.Zero);
    if (ie == IntPtr.Zero) return null;
    IntPtr res; SendMessageTimeout(ie, RegisterWindowMessage("WM_HTML_GETOBJECT"), IntPtr.Zero, IntPtr.Zero, 2, 2000, out res);
    if (res == IntPtr.Zero) return null;
    Guid iid = new Guid("626FC520-A41E-11CF-A731-00A0C9082637");
    object doc; return ObjectFromLresult(res, ref iid, IntPtr.Zero, out doc) == 0 ? doc : null;
  }
}
"@
Add-Type -TypeDefinition $sig

$total = [Diagnostics.Stopwatch]::StartNew(); $lap = [Diagnostics.Stopwatch]::StartNew()
function Write-Step($m) { "[{0,6}ms] {1}" -f $lap.ElapsedMilliseconds, $m; $lap.Restart() }
function Stop-Run([int]$Code, [string]$Msg) { [Console]::Out.WriteLine(("{0}  total={1}ms" -f $Msg, $total.ElapsedMilliseconds)); exit $Code }
function Format-Text([string]$s) { ($s -replace '\s+', ' ').Trim() }
function Get-AppPids { , [int[]]@(Get-Process -Name $ProcName -ErrorAction SilentlyContinue | ForEach-Object { $_.Id }) }
function Find-App([string]$Pattern) { $p = Get-AppPids; if ($p.Count) { , @([Rcv]::Find($p, $Pattern)) } else { , @() } }
# 예상하지 못한 메시지 창은 누르지 않고 문구를 알리고 멈춘다
# $CancelMessage(정규식)에 맞는 창만 [취소](id 2)를 누른다
$script:CancelMessage = ''
function Assert-NoMessage {
  $m = Find-App '^웹 페이지 메시지$'; if (-not $m.Count) { return }
  $t = [Rcv]::Statics($m[0])
  if (-not $t) { Start-Sleep -Milliseconds 150; if (-not [Rcv]::Open($m[0])) { return }; $t = [Rcv]::Statics($m[0]) }
  if ($script:CancelMessage -and $t -match $script:CancelMessage) {
    [Rcv]::PostMsg($m[0], 0x111, [IntPtr]2, [IntPtr]::Zero) | Out-Null; Write-Host "[취소] 누름: $t"
    for ($i = 0; $i -lt 30 -and [Rcv]::Open($m[0]); $i++) { Start-Sleep -Milliseconds 100 }
    if (-not [Rcv]::Open($m[0])) { return }
  }
  Stop-Run 3 "STOP: 예상하지 못한 메시지 창 [$t] 누르지 않음"
}
function Wait-Until([string]$What, [scriptblock]$Test, [int]$Sec = $TimeoutSec, [switch]$AllowMessage) {
  $w = [Diagnostics.Stopwatch]::StartNew()
  while ($true) {
    $r = & $Test; if ($r) { return $r }
    if (-not $AllowMessage) { Assert-NoMessage }
    if ($w.Elapsed.TotalSeconds -gt $Sec) { Stop-Run 4 "TIMEOUT: $What" }
    Start-Sleep -Milliseconds 100
  }
}
function Get-Prop($o, $n) { $o.GetType().InvokeMember($n, [Reflection.BindingFlags]::GetProperty, $null, $o, $null) }
# 창에 JS 를 넣고 window.__r 을 돌려준다. 창이 아직 준비되지 않았으면 빈 값
function Invoke-Js([IntPtr]$h, [string]$Code) {
  try {
    $doc = [Rcv]::Doc($h); if ($null -eq $doc) { return '' }
    $win = Get-Prop $doc 'parentWindow'; $body = Get-Prop $doc 'body'; if ($null -eq $body) { return '' }
    $js = 'window.__r="";try{window.__r=String((function(){' + $Code + '})());}catch(e){window.__r="ERR "+e.message;}'
    $el = $doc.GetType().InvokeMember('createElement', [Reflection.BindingFlags]::InvokeMethod, $null, $doc, @('script'))
    $el.GetType().InvokeMember('text', [Reflection.BindingFlags]::SetProperty, $null, $el, @($js)) | Out-Null
    $body.GetType().InvokeMember('appendChild', [Reflection.BindingFlags]::InvokeMethod, $null, $body, @($el)) | Out-Null
    return [string](Get-Prop $win '__r')
  } catch { return '' }
}
# 모달을 띄울 수 있는 호출은 setTimeout 으로 예약한다
function Start-Js([IntPtr]$h, [string]$Call) {
  $r = Invoke-Js $h ('setTimeout(function(){try{' + $Call + '}catch(e){}},200);return "scheduled";')
  # 응답을 읽기 전에 창이 스스로 닫혔으면 실행된 것이다. 뒤의 검증이 결과를 확인한다
  if ($r -ne 'scheduled' -and [Rcv]::Open($h)) { Stop-Run 3 "STOP: 호출 예약 실패 [$Call] $r" }
}
function Wait-Dialog([string]$Pattern, [string]$ReadyJs) {
  Wait-Until "창 [$Pattern]" { $w = Find-App $Pattern; if ($w.Count -gt 1) { Stop-Run 3 "STOP: [$Pattern] 창이 $($w.Count)개" }; if ($w.Count -and (Invoke-Js $w[0] $ReadyJs) -eq 'true') { $w[0] } }
}
function Get-DocField([IntPtr]$h, [string]$Name) {
  switch ($Name) {
    'title' { Invoke-Js $h 'return document.getElementById("Sj").value;' }
    'card' { Invoke-Js $h 'var m=/<cardName>([^<]*)<\/cardName>/.exec(domHox1.xml);return m?m[1]:"";' }
    'attach' { Invoke-Js $h 'var a=document.getElementById("HSAttach1"),n=a.getFilesCount(),s=[];for(var i=0;i<n;i++)s.push(a.getFileName(i));return n+" "+s.join("; ");' }
    'open' { Invoke-Js $h 'var n=["공개","부분공개","비공개"],o="?";for(var i=1;i<4;i++)if(document.getElementById("othbcLmtt"+i).checked)o=n[i-1];return o;' }
  }
}

# ---- 크롬 외부 앱 확인창: 이름으로 버튼을 찾아 누른다(좌표·"항상 허용" 체크는 쓰지 않음)
$script:uia = $false
function Get-ChromeOpenButton {
  if (-not $script:uia) { Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes; $script:uia = $true }
  $A = [Windows.Automation.AutomationElement]
  $c = New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty, [Windows.Automation.ControlType]::Button)
  foreach ($h in [Rcv]::Find([int[]]@(), '(K-에듀파인.*Chrome$|WXSClient)')) {
    if ([Rcv]::Cls($h) -ne 'Chrome_WidgetWin_1') { continue }
    try { foreach ($b in $A::FromHandle($h).FindAll([Windows.Automation.TreeScope]::Descendants, $c)) { if ($b.Current.Name -match '^WXSClient.*열기$') { return $b } } } catch { }
  }
}

function Test-Card([string]$Name) { $Name -and $Name -notlike 'ERR*' -and ($Name -ceq $Card -or $Name.StartsWith($Card + ' ')) }
# 과제카드 팝업(Nexacro)에서 $Card 와 맞는 행 하나를 골라 반영까지 확인한다
function Set-Card([IntPtr]$doc) {
  if (-not (Test-Card (Get-DocField $doc 'card'))) {
    $null = Invoke-Js $doc 'document.getElementById("property").getElementsByTagName("A")[0].click();return 1;'
    $null = Wait-Until '결재정보 탭' { (Invoke-Js $doc 'return document.getElementById("property").className;') -match 'Lcurrent' }
    Start-Js $doc 'fncChooseTkcrd();'
    $g = 'var f=nexacro.getApplication().mainframe.QuickViewFrame.form.Tab00.Tabpage1.form,ds=f.divTkcrd.form.grdAList.getBindDataset();'
    $k = Wait-Dialog '^K-에듀파인 -- ' ($g + 'return ds.getRowCount()>0;')
    $names = @((Invoke-Js $k ($g + 'var o=[];for(var r=0;r<ds.getRowCount();r++)o.push(ds.getColumn(r,"tkcrdNm"));return o.join("\n");')) -split "`n")
    $hit = @(0..($names.Count - 1) | Where-Object { Test-Card $names[$_] })
    if ($hit.Count -ne 1) { [Rcv]::PostMsg($k, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null; Stop-Run 3 ("STOP: 과제카드를 하나로 정할 수 없음. 목록: " + ($names -join ' | ')) }
    Start-Js $k ($g + "for(var r=0;r<ds.getRowCount();r++)ds.setColumn(r,'chk',0);ds.setColumn($($hit[0]),'chk',1);ds.set_rowposition($($hit[0]));f.divAuth.form.btnAuthC01.click();")
    $null = Wait-Until '과제카드 창 닫힘' { -not [Rcv]::Open($k) }
    $null = Wait-Until '과제카드 반영' { Test-Card (Get-DocField $doc 'card') } 10
  }
}

# ---- 팝업(수신자지정·결재경로설정)은 내부 상태 때문에 스크립트로 누르면 안 된다.
#      위치만 DOM 에서 읽어 화면 좌표로 바꾸고, 그 자리가 정말 그 팝업인지 확인한 뒤 실제 마우스로 누른다.
$script:mouse = $false
function Invoke-MouseOn([IntPtr]$h, [string]$ElemJs, [string]$What) {
  if (-not $script:mouse) {
    Add-Type -TypeDefinition @"
using System; using System.Text; using System.Runtime.InteropServices;
public class Mou {
  delegate bool EP(IntPtr h, IntPtr l);
  [StructLayout(LayoutKind.Sequential)] public struct PT { public int X, Y; }
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, EP cb, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int m);
  [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr h, ref PT p);
  [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(PT p);
  [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint f);
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern void keybd_event(byte k, byte s, uint f, IntPtr e);
  [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] static extern bool GetCursorPos(out PT p);
  [DllImport("user32.dll")] static extern void mouse_event(uint f, uint x, uint y, uint d, IntPtr e);
  public static string Click(IntPtr top, int x, int y) {
    IntPtr ie = IntPtr.Zero;
    EnumChildWindows(top, delegate(IntPtr h, IntPtr l) { StringBuilder c = new StringBuilder(64); GetClassName(h, c, 64); if (c.ToString() == "Internet Explorer_Server") { ie = h; return false; } return true; }, IntPtr.Zero);
    if (ie == IntPtr.Zero) return "no-ie";
    // 터미널이 앞에 있으면 SetForegroundWindow 가 조용히 실패한다. ALT 를 눌렀다 떼며 부른다
    for (int i = 0; i < 3 && GetForegroundWindow() != top; i++) { keybd_event(0x12, 0, 0, IntPtr.Zero); SetForegroundWindow(top); keybd_event(0x12, 0, 2, IntPtr.Zero); System.Threading.Thread.Sleep(120); }
    PT p = new PT(); p.X = x; p.Y = y; ClientToScreen(ie, ref p);
    if (GetAncestor(WindowFromPoint(p), 2) != top) return "covered";
    PT was; GetCursorPos(out was); SetCursorPos(p.X, p.Y); System.Threading.Thread.Sleep(40);
    if (GetAncestor(WindowFromPoint(p), 2) != top) return "covered";
    mouse_event(2, 0, 0, 0, IntPtr.Zero); mouse_event(4, 0, 0, 0, IntPtr.Zero); System.Threading.Thread.Sleep(40); SetCursorPos(was.X, was.Y);
    return "ok";
  }
}
"@
    $script:mouse = $true
  }
  # $ElemJs 는 e 에 요소를 넣는다. iframe 안이면 그 프레임 위치를 더하고, 화면 밖이면 스크롤한다
  # 그 자리의 맨 위 요소가 바로 그 요소인지(스크롤 상자에 잘려 있지 않은지)도 본다
  $pos = Invoke-Js $h ($ElemJs + ';if(!e)return "none";var vis=function(){var r=e.getBoundingClientRect(),x=r.left+Math.min(r.width/2,60),y=r.top+r.height/2,d=e.ownerDocument,w=d.parentWindow||d.defaultView,t=r.width>0?d.elementFromPoint(x,y):null,ok=!!t&&(t==e||e.contains(t));while(w!=window){var f=w.frameElement,b=f.getBoundingClientRect();x+=b.left+f.clientLeft;y+=b.top+f.clientTop;w=w.parent;}return [ok&&y<document.documentElement.clientHeight,x,y];};var v=vis();if(!v[0]){e.scrollIntoView(false);v=vis();}var z=screen.deviceXDPI/screen.logicalXDPI;return v[0]+" "+Math.round(v[1]*z)+" "+Math.round(v[2]*z);')
  if ($pos -notmatch '^true (\d+) (\d+)$') { Stop-Run 3 "STOP: 누를 곳을 찾지 못함 [$What] $pos" }
  $r = [Mou]::Click($h, [int]$Matches[1], [int]$Matches[2])
  if ($r -ne 'ok') { Stop-Run 3 "STOP: [$What] 자리가 다른 창에 가려 있어 누르지 않음 ($r)" }
}

# ---- PC저장: 이미 뜬(또는 곧 뜰) 파일저장 창부터 $TempDir(ASCII 임시 폴더)에 다 받아질 때까지. 폴더 선택 창은 취소하고 경로를 소스에 넣는다
function Save-FromDialog([string]$TempDir, [int]$SaveSec = 120) {
  $s1 = Wait-Dialog '^파일저장' 'return typeof fncVerify=="function"&&!!document.getElementById("HWPDISTSAVE01");'
  $opt = Invoke-Js $s1 'var a=["hwpsave","attsave","HWPDISTSAVE01"],o=[];for(var i=0;i<3;i++)o.push(document.getElementById(a[i]).checked);return o.join();'
  if ($opt -ne 'true,true,true') { Stop-Run 3 "STOP: 저장 옵션이 기본값이 아님 [$opt]" }
  Start-Js $s1 'fncVerify();'
  $f = Wait-Until '폴더 찾아보기' { $w = Find-App '^폴더 찾아보기$'; if ($w.Count) { $w[0] } }
  [Rcv]::PostMsg($f, 0x111, [IntPtr]2, [IntPtr]::Zero) | Out-Null      # 취소 → 문서저장 창은 살아 있다
  $null = Wait-Until '폴더 창 닫힘' { -not [Rcv]::Open($f) }
  $s2 = Wait-Dialog '^문서저장' 'return /취소/.test(document.getElementById("pMsg").innerHTML);'
  $patch = 'var P=String.fromCharCode(92),D="' + ($TempDir -replace '\\', '/') + '".split("/").join(P+P),s=init.toString(),re=/FileManager\.selectFolderEx\([^)]*\)/;' +
    'if(!re.test(s))return "NO MATCH";var m=document.getElementById("pMsg"),pi;eval("pi="+s.replace(re,function(){return "\""+D+"\"";}));if(typeof pi!="function")return "NO FUNCTION";' +
    'm.innerHTML="";setTimeout(function(){try{pi();}catch(e){m.innerHTML="저장 중 오류: "+e.message;}},50);return "ok";'
  $r = Invoke-Js $s2 $patch; if ($r -ne 'ok') { Stop-Run 3 "STOP: 저장 경로 지정 실패 [$r]" }
  $null = Wait-Until '저장 완료 문구' { $x = Invoke-Js $s2 'return document.getElementById("pMsg").innerHTML;'; if ($x -match '저장 중 오류|취소하였') { Stop-Run 3 "STOP: $x" }; $x -match '모두 저장하였습니다' } $SaveSec
  foreach ($d in $s2, $s1) { if ([Rcv]::Open($d)) { $null = Invoke-Js $d 'setTimeout(function(){try{fncClose();}catch(e){}},50);return 1;' }; $null = Wait-Until '저장 창 닫힘' { -not [Rcv]::Open($d) } }
}
function Get-OdtText([string]$to) {
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $z = [IO.Compression.ZipFile]::OpenRead($to)
  try { $sr = New-Object IO.StreamReader($z.GetEntry('content.xml').Open(), [Text.Encoding]::UTF8); $xml = $sr.ReadToEnd(); $sr.Close() } finally { $z.Dispose() }
  $xml = [regex]::Replace($xml, '</text:p>|<text:line-break/>', "`n"); $xml = [Net.WebUtility]::HtmlDecode([regex]::Replace($xml, '<[^>]+>', ''))
  [regex]::Replace($xml, '\s*\n\s*', "`n").Trim()
}
