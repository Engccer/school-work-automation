<#
  새 기안 창을 설정 파일대로 채우고 대조한다. 결재올림은 Submit 을 따로 불러야만 한다.
  서식은 나이스 스킬의 open_screen.js 로 먼저 연다(references/기안.md 「한 번에 처리하기」).

  사용(반드시 -STA, Windows PowerShell):
    powershell -STA -NoProfile -ExecutionPolicy Bypass -File draft_doc.ps1 -Spec <설정.json> [-Action Fill|Check|Submit] [-SkipAutosave]

  설정(UTF-8 JSON). 없는 항목은 건드리지 않는다:
    { "form": "일반기안문 서식", "title": "제목", "bodyFile": "본문.txt", "open": "부분공개", "reasons": [6],
      "attach": [ { "path": "C:\\...\\신청서.hwpx", "open": "not_open" } ], "card": "[교육행정서무관리]",
      "approvers": ["교감 이름", "교장 이름"], "receiver": "서울특별시교육감(담당관)",
      "receiverOrg": "서울특별시교육청 ○○담당관" }
    approvers 는 기안자를 뺀 결재 순서. 학교 루트 목록에 없는 사람(부장 등)은 "부서명/이름".
    receiverOrg 는 수신자지정 조직도에서 검색되는 정식 이름(한 곳). 여러 곳·공용그룹은 손으로 지정한다(기안.md 10-5).
    receiver 는 수신 칸에 찍혀야 할 표기. 내부결재면 둘 다 뺀다.
    결재경로·수신자 단계는 실제 마우스를 움직이므로 실행 중 마우스·키보드를 만지지 않는다.
  같은 서식의 자동저장 문서를 불러올지 묻는 창이 뜨면 멈춘다. 쓰던 글이 아님을 확인했으면 -SkipAutosave 로 [취소]하고 간다.
  Submit(비가역): 사용자가 대조 결과를 보고 결재올림을 승인한 뒤에만 부른다. 모든 항목을 다시 대조해 하나라도
    다르면 올리지 않고, 낯선 메시지 창이 뜨면 누르지 않고 멈춘다.
  Check 는 읽기만 한다. 종료 코드: 0 모두 맞음 / 2 인자 오류 / 3 다르거나 멈춤 / 4 시간 초과
#>
param(
  [Parameter(Mandatory = $true)][string]$Spec,
  [ValidateSet('Fill', 'Check', 'Submit')][string]$Action = 'Fill',
  [switch]$SkipAutosave,
  [int]$TimeoutSec = 30,
  [string]$ProcName = "WXSClient"
)
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'
$s = Get-Content -LiteralPath $Spec -Raw -Encoding UTF8 | ConvertFrom-Json
$Card = [string]$s.card
. (Join-Path $PSScriptRoot 'kedu_common.ps1')
if ($SkipAutosave) { $script:CancelMessage = '^현재 서식의 자동저장문서가 존재합니다' }

Add-Type -TypeDefinition @"
using System; using System.Text; using System.Runtime.InteropServices;
public class Drf {
  delegate bool EP(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, EP cb, IntPtr l);
  [DllImport("user32.dll")] static extern int GetDlgCtrlID(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int m);
  [DllImport("user32.dll", EntryPoint="SendMessageW", CharSet=CharSet.Unicode)] static extern IntPtr SetT(IntPtr h, uint m, IntPtr w, string l);
  [DllImport("user32.dll", EntryPoint="SendMessageW", CharSet=CharSet.Unicode)] static extern IntPtr GetT(IntPtr h, uint m, IntPtr w, StringBuilder l);
  public static IntPtr Edit(IntPtr root) {
    IntPtr f = IntPtr.Zero;
    EnumChildWindows(root, delegate(IntPtr h, IntPtr l) { StringBuilder c = new StringBuilder(64); GetClassName(h, c, 64);
      if (c.ToString() == "Edit" && GetDlgCtrlID(h) == 1148) { f = h; return false; } return true; }, IntPtr.Zero);
    return f;
  }
  // WM_SETTEXT·WM_GETTEXT 만 쓴다(시스템이 문자열을 옮겨 준다. WM_USER 계열은 대상이 죽는다)
  public static string Put(IntPtr h, string t) { SetT(h, 0x0C, IntPtr.Zero, t); StringBuilder b = new StringBuilder(2048); GetT(h, 0x0D, (IntPtr)2048, b); return b.ToString(); }
}
"@

if ($Action -eq 'Submit') { foreach ($k in 'title', 'bodyFile', 'open', 'card', 'approvers') { if (-not $s.$k) { Stop-Run 2 "ERR: Submit 에는 설정의 $k 가 필요하다" } } }
$form = if ($s.form) { [string]$s.form } else { '일반기안문 서식' }
$openNames = @('공개', '부분공개', '비공개')
if ($s.open -and $openNames -notcontains $s.open) { Stop-Run 2 "ERR: open 은 공개·부분공개·비공개 가운데 하나: $($s.open)" }
if ($s.open -eq '부분공개' -and -not @($s.reasons | Where-Object { $_ }).Count) { Stop-Run 2 'ERR: 부분공개에는 reasons(공개제한 근거 호)가 필요하다' }
$att = @($s.attach | Where-Object { $_ })
foreach ($a in $att) {
  if (-not (Test-Path -LiteralPath $a.path -PathType Leaf)) { Stop-Run 2 "ERR: 첨부 파일 없음: $($a.path)" }
  if (@('open', 'not_open') -notcontains $a.open) { Stop-Run 2 "ERR: 첨부마다 open 을 open 또는 not_open 으로 적는다: $($a.path)" }
}
$body = if ($s.bodyFile) { (Get-Content -LiteralPath $s.bodyFile -Raw -Encoding UTF8).TrimEnd() -replace '\r?\n', "`r`n" } else { $null }
function ConvertTo-Js([string]$t) { ConvertTo-Json $t -Compress }
$ED = 'var ed=document.getElementById("editor1").contentWindow.document.getElementById("editor1");'

$pressed = $false
$doc = Wait-Until '기안 창' {
  $w = Find-App ([regex]::Escape($form))
  if ($w.Count -gt 1) { Stop-Run 3 "STOP: 기안 창이 $($w.Count)개. 하나만 남긴다" }
  if ($w.Count) { if ((Invoke-Js $w[0] ($ED + 'return document.readyState=="complete"&&!!document.getElementById("Sj")&&ed.GetFieldList(1,0).length>20;')) -eq 'true') { return $w[0] } }
  elseif ($Action -eq 'Fill' -and -not $script:pressed) {
    $b = Get-ChromeOpenButton
    if ($b) { $b.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke(); $script:pressed = $true; Write-Host '크롬 확인창 [열기] 누름' }
  }
}
Write-Step '기안 창 준비'
function Get-Files { $r = Invoke-Js $doc 'var a=document.getElementById("HSAttach1"),n=a.getFilesCount(),o=[];for(var i=0;i<n;i++)o.push(a.getFileName(i));return o.join("\n");'; , @($r -split "`n" | Where-Object { $_ } | ForEach-Object { $_.Trim() }) }

$appr = @($s.approvers | Where-Object { $_ }); $names = @($appr | ForEach-Object { ($_ -split '/')[-1].Trim() })
# 기안자를 뺀 결재선 이름(결재 순서)
function Get-Line([IntPtr]$h) { $r = Invoke-Js $h 'var n=domHox1.selectNodes("/hox/approvalFlow/participant"),o=[];for(var i=1;i<n.length;i++){var x=n[i].selectSingleNode("name");o.push(x?x.text:"?");}return o.join("\n");'; , @($r -split "`n" | Where-Object { $_ }) }
function Set-Line {
  Assert-NoMessage
  Start-Js $doc 'document.getElementById("btnApprProperty").click();'
  $list = 'var f=document.getElementById("reportOrgList").contentWindow.document,t=f.getElementsByTagName("tr"),m=[];for(var i=0;i<t.length;i++){var c=t[i].getElementsByTagName("td");if(c.length>2&&c[2].title==N)m.push(t[i]);}'
  $grid = 'var l=PrtcpList.toArray(),o=[];for(var i=0;i<l.length;i++)o.push(l[i].name);return o.join("\n");'
  $p = Wait-Dialog '^결재경로설정' 'var f=document.getElementById("reportOrgList");return document.readyState=="complete"&&typeof PrtcpList=="object"&&PrtcpList.toArray().length>0&&f.contentWindow.document.getElementsByName("partSelRadio").length>0;'
  $have = @((Invoke-Js $p $grid) -split "`n")
  if ($have.Count -ne 1) { Stop-Run 3 "STOP: 결재선에 이미 다른 사람이 있음 [$($have -join ', ')]. 팝업에서 정리한 뒤 다시 부른다" }
  foreach ($a in $appr) {
    $dept, $name = if ($a -match '^(.+)/(.+)$') { $Matches[1].Trim(), $Matches[2].Trim() } else { '', $a.Trim() }
    $q = "var N=$(ConvertTo-Js $name);" + $list
    if ($dept -or (Invoke-Js $p ($q + 'return m.length;')) -ne '1') {
      # 트리 이름을 눌러 목록을 바꾼다. 부서가 안 보이면 학교 노드를 펼친다
      $node = 'var D=' + (ConvertTo-Js $dept) + ',A=document.getElementsByTagName("a"),e=null;for(var i=0;i<A.length;i++)if(/fncNodeOnClick/.test(A[i].outerHTML)&&A[i].getBoundingClientRect().height>0&&(!D||A[i].innerText.replace(/\s+/g," ").replace(/^ | $/g,"")==D)){e=A[i];break;}'
      if ($dept -and (Invoke-Js $p ($node + 'return !!e;')) -ne 'true') {
        Invoke-MouseOn $p 'var A=document.getElementsByTagName("a"),e=null;for(var i=0;i<A.length;i++)if(/fncOpenCloseCtrl/.test(A[i].outerHTML)){e=A[i];break;}' '조직도 펼치기'
        $null = Wait-Until "조직도의 부서 [$dept]" { (Invoke-Js $p ($node + 'return !!e;')) -eq 'true' } 10
      }
      Invoke-MouseOn $p $node "조직도 $dept"
      $null = Wait-Until "사용자 목록의 [$name]" { (Invoke-Js $p ($q + 'return m.length;')) -eq '1' } 10
    }
    Invoke-MouseOn $p ($q + 'var e=m.length==1?m[0].getElementsByTagName("input")[0]:null') "사용자 $name"
    # 선택이 반영되기 전에 추가하면 직전 사람이 또 들어간다
    $null = Wait-Until "선택 반영 [$name]" { (Invoke-Js $p ($q + 'return m.length==1&&selectedID==m[0].getElementsByTagName("input")[0].id;')) -eq 'true' } 5
    Invoke-MouseOn $p 'var A=document.getElementsByTagName("a"),e=null;for(var i=0;i<A.length;i++)if(/fncAdd\(\)/.test(A[i].outerHTML))e=A[i];' '결재자 추가'
    $have += $name
    $null = Wait-Until "결재선에 [$name] 추가" { (Invoke-Js $p $grid) -ceq ($have -join "`n") } 10
  }
  Invoke-MouseOn $p 'var e=document.getElementById("verifyBtn")' '결재경로 확인'
  $null = Wait-Until '결재경로 창 닫힘' { -not [Rcv]::Open($p) } 15
  $null = Wait-Until '결재경로 반영' { ((Get-Line $doc) -join "`n") -ceq ($names -join "`n") } 10
}

function Get-Field([string]$n) { Invoke-Js $doc ($ED + 'return ed.GetFieldText(' + (ConvertTo-Js $n) + ');') }
function Set-Receiver {
  $org = [string]$s.receiverOrg; $key = ($org -split ' ')[-1]
  Start-Js $doc 'document.getElementById("btnRcverAppn").click();'
  $p = Wait-Dialog '^수신자지정' 'return document.readyState=="complete"&&typeof fncVerifyChoose=="function"&&!!document.getElementById("recipientCount")&&!!document.getElementById("RecpOrgTree-tab");'
  $cnt = 'return document.getElementById("recipientCount").value;'
  if ((Invoke-Js $p $cnt) -ne '0') { Stop-Run 3 'STOP: 이미 지정된 수신자가 있음. 팝업에서 확인한다' }
  $shown = 'var e=document.getElementsByName("orgnztNm")[0];return !!e&&e.getBoundingClientRect().height>0;'
  if ((Invoke-Js $p $shown) -ne 'true') { Invoke-MouseOn $p 'var e=document.getElementById("RecpOrgTree-tab")' '조직도 탭'; $null = Wait-Until '조직도 탭' { (Invoke-Js $p $shown) -eq 'true' } 15 }
  $null = Invoke-Js $p ('document.getElementsByName("orgnztNm")[0].value=' + (ConvertTo-Js $key) + ';return 1;')
  Invoke-MouseOn $p 'var A=document.getElementsByTagName("a"),e=null;for(var i=0;i<A.length;i++)if(/fncOrgnztSearch2/.test(A[i].outerHTML))e=A[i];' '조직명 조회'
  $box = 'var T=' + (ConvertTo-Js $org) + ',c=document.getElementsByName("orgnztChk"),m=[],all=0,x=[];for(var i=0;i<c.length;i++)if(c[i].getBoundingClientRect().height>0){all++;if(x.length<15)x.push(c[i].title);if(c[i].title==T)m.push(c[i]);}'
  $w = [Diagnostics.Stopwatch]::StartNew()
  while ((Invoke-Js $p ($box + 'return m.length;')) -ne '1') { Assert-NoMessage; if ($w.Elapsed.TotalSeconds -gt 10) { Stop-Run 3 ("STOP: [$org] 을 한 곳으로 정할 수 없음. 보이는 조직: " + (Invoke-Js $p ($box + 'return x.join(" | ");'))) }; Start-Sleep -Milliseconds 100 }
  Invoke-MouseOn $p ($box + 'var e=m[0];') "조직 $org"
  $null = Wait-Until '조직 체크' { (Invoke-Js $p ($box + 'var k=0;for(i=0;i<c.length;i++)if(c[i].checked)k++;return m.length==1&&m[0].checked&&k==1;')) -eq 'true' } 5
  # 체크만으로는 수신자 0 으로 남는다. >> 로 옮긴다
  Invoke-MouseOn $p 'var A=document.getElementsByTagName("a"),e=null;for(var i=0;i<A.length;i++)if(A[i].getAttribute("aria-label")=="수신자 추가")e=A[i];' '수신자 추가'
  $null = Wait-Until '수신처수 1' { (Invoke-Js $p $cnt) -eq '1' } 10
  Invoke-MouseOn $p 'var A=document.getElementsByTagName("a"),e=null;for(var i=0;i<A.length;i++)if(/fncVerifyChoose\(\)/.test(A[i].outerHTML))e=A[i];' '수신자 확인'
  $null = Wait-Until '수신자 창 닫힘' { -not [Rcv]::Open($p) } 15
  $null = Wait-Until '수신 반영' { $v = Get-Field '수신'; $v -and $v -ne '내부결재' } 10
}

if ($Action -eq 'Fill') {
  # 이미 쓰던 기안 위에 덮어쓰지 않는다. 같은 값이면 이어서 채운다
  $t0 = Invoke-Js $doc 'return document.getElementById("Sj").value;'; $b0 = Invoke-Js $doc ($ED + 'return ed.GetFieldText("본문");')
  if ($t0 -and $t0 -cne $s.title) { Stop-Run 3 "STOP: 제목 칸에 다른 글이 있음 [$t0]" }
  if ($b0.Trim() -and $body -and (Format-Text $b0) -cne (Format-Text $body)) { Stop-Run 3 'STOP: 본문에 다른 글이 있음(자동저장 복원 등). 확인 뒤 지우고 다시 부른다' }
  if ($s.title) { $null = Invoke-Js $doc ('var e=document.getElementById("Sj");e.value=' + (ConvertTo-Js $s.title) + ';input_changed(e);return 1;') }
  if ($body) { $null = Invoke-Js $doc ($ED + 'ed.PutFieldText("본문",' + (ConvertTo-Js $body) + ');return 1;') }
  Assert-NoMessage
  Write-Step '제목·본문'
  if ($s.open) {
    $n = [array]::IndexOf($openNames, [string]$s.open) + 1
    $want = '[' + (@($s.reasons | Where-Object { $_ }) -join ',') + ']'
    Start-Js $doc "document.getElementById('othbcLmtt$n').click();var w=$want;setTimeout(function(){for(var i=1;i<9;i++){var e=document.getElementById('othbcAt'+i),on=false;for(var j=0;j<w.length;j++)if(w[j]==i)on=true;if(e&&!e.disabled&&e.checked!=on)e.click();}},100);"
    $null = Wait-Until '공개구분 반영' { (Invoke-Js $doc ("var w=$want,g=[];for(var i=1;i<9;i++)if(document.getElementById('othbcAt'+i).checked)g.push(i);return document.getElementById('othbcLmtt$n').checked&&g.join()==w.join();")) -eq 'true' } 10
    Write-Step "공개구분 $($s.open) $want"
  }
  $have = Get-Files
  foreach ($a in $att) {
    $name = [IO.Path]::GetFileName($a.path)
    if ($have -contains $name) { "이미 붙어 있음: $name"; continue }
    Start-Js $doc 'document.getElementById("btnAttAdd").click();'
    $dlg = Wait-Until '"열기" 대화상자' { $w = Find-App '^열기$'; if ($w.Count -and [Drf]::Edit($w[0]) -ne [IntPtr]::Zero) { $w[0] } }
    $q = '"' + $a.path + '"'
    $null = Wait-Until '경로 입력' { [Drf]::Put([Drf]::Edit($dlg), $q) -ceq $q } 5
    [Rcv]::PostMsg($dlg, 0x111, [IntPtr]1, [IntPtr]::Zero) | Out-Null
    $cnt = $have.Count
    $null = Wait-Until "첨부 $name" { $x = Get-Files; if ($x.Count -eq $cnt + 1 -and $x -contains $name) { $script:have = $x; $true } } 60
  }
  if ($att.Count) {
    # 라디오만 바꾸면 실제 판정값(fileListAtGroup[].open)이 남는 일이 있어 둘 다 맞춘다
    $map = ($att | ForEach-Object { (ConvertTo-Js ([IO.Path]::GetFileName($_.path))) + ':"' + $_.open + '"' }) -join ','
    $null = Invoke-Js $doc ('var m={' + $map + '},a=document.getElementById("HSAttach1"),n=a.getFilesCount();for(var i=0;i<n;i++){var v=m[a.getFileName(i)];if(!v)continue;var r=document.getElementsByName("modiAttachOthbcSe"+(i+1));for(var j=0;j<r.length;j++)if(r[j].value==v&&!r[j].checked)r[j].click();var g=Attach.fileBox.fileListAtGroup(0);if(g[i].open!=v)g[i].open=v;}return 1;')
    Write-Step "첨부 $($att.Count)건"
  }
  if ($Card) { Set-Card $doc; Write-Step '과제카드' }
  if ($s.receiverOrg -and (Get-Field '수신') -eq '내부결재') { Set-Receiver; Write-Step '수신자' }
  if ($appr.Count -and ((Get-Line $doc) -join ' → ') -cne ($names -join ' → ')) { Set-Line; Write-Step '결재경로' }
}

# ---- 대조
$bad = 0
function Compare-Item([string]$n, $got, $want) { if ($null -eq $want -or $want -eq '') { "      $n = $got"; return }; if ((Format-Text $got) -ceq (Format-Text $want)) { "맞음  $n = $got" } else { $script:bad++; "다름  $n = [$got] 기대 [$want]" } }
Compare-Item '제목' (Get-Field '결재제목') $s.title
$b = Get-Field '본문'; if ($body) { if ((Format-Text $b) -ceq (Format-Text $body)) { "맞음  본문 $($body.Length)자" } else { $bad++; "다름  본문 = [$b]" } } else { "      본문 = $b" }
Compare-Item '공개' (Get-DocField $doc 'open') $s.open
"      공개여부 필드 = $(Get-Field '공개여부')"
$hox = Invoke-Js $doc 'var x=domHox1.xml,e=/<enforceType>([^<]*)</.exec(x),m=/<sendMethod>([^<]*)</.exec(x);return (e?e[1]:"-")+" "+(m?m[1]:"-");'
$enf, $snd = $hox -split ' '
Compare-Item '수신' (Get-Field '수신') $s.receiver
if ($s.receiver) { Compare-Item '시행종류' $enf 'enforcetype_external'; Compare-Item '자동발송' $snd 'auto' } else { Compare-Item '시행종류(내부결재)' $enf 'enforcetype_not' }
$c = Get-DocField $doc 'card'; if ($Card) { if (Test-Card $c) { "맞음  과제카드 = $c" } else { $bad++; "다름  과제카드 = [$c] 기대 [$Card]" } } else { "      과제카드 = $c" }
$files = Get-Files
Compare-Item '첨부 건수' $files.Count $(if ($Action -eq 'Submit' -or $s.PSObject.Properties['attach']) { [string]$att.Count } else { '' })
for ($i = 0; $i -lt $files.Count; $i++) {
  $o = Invoke-Js $doc "var r=document.getElementsByName('modiAttachOthbcSe$($i+1)'),v='-';for(var j=0;j<r.length;j++)if(r[j].checked)v=r[j].value;return v+' '+Attach.fileBox.fileListAtGroup(0)[$i].open;"
  $want = if ($i -lt $att.Count) { $att[$i] }
  if ($want) { Compare-Item "첨부 $($i+1)" "$($files[$i]) $o" "$([IO.Path]::GetFileName($want.path)) $($want.open) $($want.open)" } else { "      첨부 $($i+1) = $($files[$i]) $o" }
}
"      첨부 목록 글자 = $(Format-Text (Invoke-Js $doc 'return document.getElementById("HSFileBox").innerText;'))"
Compare-Item '결재경로(기안자 제외)' ((Get-Line $doc) -join ' → ') ($names -join ' → ')
if ($bad) { Stop-Run 3 "STOP: 설정과 다른 항목 $($bad)개" }
if ($Action -ne 'Submit') { Stop-Run 0 'OK: 대조 끝(결재올림 전)' }

# ---- 결재올림(비가역)
Assert-NoMessage
$chain = Join-Path $PSScriptRoot 'dlg_chain.ps1'
Start-Js $doc 'var e=document.getElementById("sanctn");(e.tagName=="A"?e:e.getElementsByTagName("A")[0]||e).click();'
if (-not $s.receiver) {   # 내부결재는 확인창이 먼저 뜬다
  & powershell -NoProfile -ExecutionPolicy Bypass -File $chain -Press '^수신자를 지정하지 않으면 내부결재로' -UntilWindow '문서처리 |' -TimeoutSec $TimeoutSec
  if ($LASTEXITCODE) { Stop-Run $LASTEXITCODE 'STOP: 결재올림 전에 멈춤. 창을 확인한다' }
}
$p = Wait-Dialog '^문서처리 \|' 'return document.readyState=="complete"&&typeof fncVerify=="function";'
Write-Step '문서처리 창'
"      $((Format-Text (Invoke-Js $p 'return document.body.innerText;')) -replace '^(.{600}).*$', '$1')"
Start-Js $p 'fncVerify();'
& powershell -NoProfile -ExecutionPolicy Bypass -File $chain -Done '^정상적으로 처리되었습니다' -TimeoutSec $TimeoutSec
if ($LASTEXITCODE) { Stop-Run $LASTEXITCODE 'STOP: 확인창 처리가 끝나지 않음. 다시 올리지 말고 창과 결재 > 문서진행부터 확인' }
$null = Wait-Until '기안 창 닫힘' { -not [Rcv]::Open($doc) }
Stop-Run 0 'OK: 결재올림 완료. 결재 > 문서진행 목록으로 확인한다'
