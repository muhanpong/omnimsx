# Starts OmniMSX.exe on a Windows desktop, opens a game and drags its window
# by the edges with real mouse input. Needs a screen of 1024x768 or more.
#   windows-drag.ps1 <folder with OmniMSX.exe> <a ROM> <folder for pictures>
param([string]$App, [string]$Rom, [string]$Shots, [string]$Driver = 'opengl3_angle', [switch]$Maximized, [string[]]$More = @())
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type @'
using System; using System.Text; using System.Runtime.InteropServices; using System.Threading;
public struct RECT { public int L, T, R, B; }
public static class W {
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int how);
  [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] public static extern int GetSystemMetrics(int i);
  [DllImport("user32.dll")] static extern void mouse_event(uint f, int x, int y, uint d, UIntPtr e);
  [DllImport("user32.dll")] static extern void keybd_event(byte k, byte s, uint f, UIntPtr e);
  public static void Move(int x, int y) {
    int w = GetSystemMetrics(0), h = GetSystemMetrics(1);
    mouse_event(0x8001, (int)((x * 65536L + 32768) / w), (int)((y * 65536L + 32768) / h), 0, UIntPtr.Zero);
    Thread.Sleep(60);
  }
  public static void Down() { mouse_event(2, 0, 0, 0, UIntPtr.Zero); Thread.Sleep(150); }
  public static void Up() { mouse_event(4, 0, 0, 0, UIntPtr.Zero); Thread.Sleep(150); }
  public static void Key(byte k, bool up) { keybd_event(k, 0, up ? 2u : 0u, UIntPtr.Zero); Thread.Sleep(100); }
}
'@
[void][W]::SetProcessDPIAware()
New-Item -ItemType Directory -Force $Shots | Out-Null
$userDir = Join-Path $Shots 'home'
New-Item -ItemType Directory -Force "$userDir/share/software/roms" | Out-Null
Copy-Item $Rom "$userDir/share/software/roms/Hello.rom"
$env:OMNIMSX_HOME = (Resolve-Path $userDir).Path
$exe = (Resolve-Path (Join-Path $App 'OmniMSX.exe')).Path
$p = Start-Process $exe -ArgumentList (@('--verbose', '--rendering-driver', $Driver, '--audio-driver', 'Dummy') + $More) -PassThru `
  -RedirectStandardOutput "$Shots/out.log" -RedirectStandardError "$Shots/err.log"

function Shot($name) {
  $b = New-Object Drawing.Bitmap ([W]::GetSystemMetrics(0)), ([W]::GetSystemMetrics(1))
  $g = [Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0, 0, 0, 0, $b.Size)
  $b.Save("$Shots/$name.png"); $g.Dispose(); $b.Dispose()
}
function Rect { $r = New-Object RECT; [void][W]::GetWindowRect($script:h, [ref]$r); $r }
function Say($r) { "$($r.L),$($r.T) $($r.R - $r.L)x$($r.B - $r.T)" }
function Click($x, $y) { [W]::Move($x - 3, $y); [W]::Move($x, $y); [W]::Down(); [W]::Up() }
function Pull($x, $y, $dx, $dy, $name = '') {
  [W]::Move($x - 2, $y - 2); [W]::Move($x, $y); Start-Sleep -Milliseconds 200; [W]::Down()
  foreach ($i in 1..10) { [W]::Move($x + $dx * $i / 10, $y + $dy * $i / 10) }
  Start-Sleep -Milliseconds 300
  if ($name) { Shot $name }   # still held: the picture must already fit
  [W]::Up(); Start-Sleep -Milliseconds 500
}

$failed = 0
try {
  foreach ($i in 1..120) {
    Start-Sleep 1; $p.Refresh()
    if ($p.HasExited) { throw "OmniMSX ended: $($p.ExitCode)" }
    if ($p.MainWindowHandle -ne 0) { break }
  }
  $script:h = $p.MainWindowHandle
  Start-Sleep 15
  [void][W]::SetForegroundWindow($h)
  Shot '1-library'
  $r = Rect; "screen $([W]::GetSystemMetrics(0))x$([W]::GetSystemMetrics(1)), library $(Say $r)"
  if ($Maximized) { [void][W]::ShowWindow($h, 3); Start-Sleep 2; $r = Rect; "maximized $(Say $r)" }
  # the first game, then 시작: both in the middle of the window
  $mid = ($r.L + $r.R) / 2
  Click $mid ($r.B - 462); Start-Sleep 3; Shot '2-game-page'
  Click $mid ($r.T + 145); Start-Sleep 8; Shot '3-game'
  $r = Rect; "game $(Say $r), style $('{0:x8}' -f [W]::GetWindowLong($h, -16))"
  if ([W]::GetWindowLong($h, -16) -band 0xC00000) { throw 'no game: the title bar is still there' }

  $w = { param($r) $r.R - $r.L }; $tall = { param($r) $r.B - $r.T }
  function Check($what, $ok, $more) {
    if (-not $ok) { $script:failed++ }
    "drag $(if ($ok) { 'ok' } else { 'FAIL' }): ${what}: $more"
  }
  function Same($a, $l, $t, $r, $b) { (@(($a.L - $l), ($a.T - $t), ($a.R - $r), ($a.B - $b)) | ForEach-Object { [math]::Abs($_) } | Measure-Object -Maximum).Maximum -le 3 }
  if ($Maximized) {
    # a game started from a maximized window: as large, and still to be dragged
    $s = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $a = Rect; Check 'fills the screen' (Same $a $s.Left $s.Top $s.Right $s.Bottom) (Say $a)
    Pull ($a.R - 4) ($a.T + 300) (-200) 0; $b = Rect
    Check 'right edge' (Same $b $a.L $a.T ($a.R - 200) $a.B) (Say $b); Shot '4-right'
    # an empty place of the row: twice to fill the screen, twice to go back
    $x = $b.L + 200; $y = $b.B - 20
    Click $x $y; [W]::Down(); [W]::Up(); Start-Sleep 2; $c = Rect
    Check 'row pressed twice' (Same $c $a.L $a.T $a.R $a.B) (Say $c); Shot '5-filled'
    Click $x $y; [W]::Down(); [W]::Up(); Start-Sleep 2; $c = Rect
    Check 'and again' (Same $c $b.L $b.T $b.R $b.B) (Say $c)
    Click $x ($c.B - 20); [W]::Down(); [W]::Up(); Start-Sleep 2
    Pull $x ($a.B - 20) 60 (-100); $c = Rect
    Check 'filled, pulled by the row' ((& $w $c) -eq (& $w $b) -and [math]::Abs($c.L - ($x + 60 - ($x - $a.L) * (& $w $b) / (& $w $a))) -le 5) (Say $c); Shot '6-moved'
    # filled again, then out of the game (F10, 나가기): the library is maximized as before
    $x = $c.L + 200; $y = $c.B - 20
    Click $x $y; [W]::Down(); [W]::Up(); Start-Sleep 2; $c = Rect
    [W]::Key(0x79, $false); [W]::Key(0x79, $true); Start-Sleep 2; Shot '7-menu'
    Click ($c.L + 776) ($c.B - 281); Start-Sleep 4; $c = Rect
    Check 'library maximized again' ([W]::IsZoomed($h) -and ([W]::GetWindowLong($h, -16) -band 0xC00000)) (Say $c); Shot '8-library'
    "drag done, $failed failed"
    return
  }
  # name, where in the window, how far, and what must change: left top right bottom
  $drags = @(
    @('bottom right', 1, 1, -120, -90, 0, 0, 1, 1), @('right', 1, .4, 60, 0, 0, 0, 1, 0),
    @('bottom', .3, 1, 0, 50, 0, 0, 0, 1), @('top left', 0, 0, 70, 50, 1, 1, 0, 0),
    @('left', 0, .4, -30, 0, 1, 0, 0, 0), @('top', .4, 0, 0, -20, 0, 1, 0, 0),
    @('top right', 1, 0, -40, 30, 0, 1, 1, 0), @('bottom left', 0, 1, 30, -30, 1, 0, 0, 1))
  foreach ($d in $drags) {
    $a = Rect
    $x = [int]($a.L + 3 + ((& $w $a) - 7) * $d[1]); $y = [int]($a.T + 3 + ((& $tall $a) - 7) * $d[2])
    Pull $x $y $d[3] $d[4] "4-$($d[0] -replace ' ', '-')"
    $b = Rect
    $want = @(($a.L + $d[3] * $d[5]), ($a.T + $d[4] * $d[6]), ($a.R + $d[3] * $d[7]), ($a.B + $d[4] * $d[8]))
    $got = @($b.L, $b.T, $b.R, $b.B)
    $off = (0..3 | ForEach-Object { [math]::Abs($want[$_] - $got[$_]) } | Measure-Object -Maximum).Maximum
    Check "$($d[0]) by $($d[3]),$($d[4])" ($off -le 3) "$(Say $a) -> $(Say $b)"
  }
  Shot '4-dragged'
  # Alt+drag moves it
  $a = Rect; [W]::Key(0x12, $false)
  Pull ([int](($a.L + $a.R) / 2)) ([int](($a.T + $a.B) / 2)) 40 30
  [W]::Key(0x12, $true); $b = Rect
  $ok = [math]::Abs($b.L - $a.L - 40) -le 3 -and [math]::Abs($b.T - $a.T - 30) -le 3 -and (& $w $a) -eq (& $w $b)
  Check 'Alt moves' $ok "$(Say $a) -> $(Say $b)"
  # smaller than it may be
  $a = Rect; Pull ($a.R - 4) ($a.B - 4) (-600) (-500); $b = Rect
  $ok = $b.L -eq $a.L -and $b.T -eq $a.T -and (& $w $b) -ge 480 -and (& $w $b) -lt 500
  Check 'smallest' $ok "$(Say $a) -> $(Say $b)"
  Shot '5-smallest'
  "drag done, $failed failed"
} finally {
  if (-not $p.HasExited) { Stop-Process $p -Force }
  Get-Content "$Shots/out.log", "$Shots/err.log" -ErrorAction SilentlyContinue | Select-Object -Last 15
}
if ($failed) { exit 1 }
