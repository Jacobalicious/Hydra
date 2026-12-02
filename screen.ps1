# Hydra's hands and eyes: takes screenshots and sends mouse/keyboard
# input. screen.mjs keeps one copy running and talks to it one JSON line at a
# time over stdin/stdout. Ends by itself when Hydra closes stdin.
$ErrorActionPreference = 'Stop'

Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class MCScreen {
  [StructLayout(LayoutKind.Sequential)] struct MOUSEINPUT { public int dx, dy, mouseData; public uint dwFlags, time; public IntPtr extra; }
  [StructLayout(LayoutKind.Sequential)] struct KEYBDINPUT { public ushort wVk, wScan; public uint dwFlags, time; public IntPtr extra; }
  [StructLayout(LayoutKind.Explicit)] struct UNION { [FieldOffset(0)] public MOUSEINPUT mi; [FieldOffset(0)] public KEYBDINPUT ki; }
  [StructLayout(LayoutKind.Sequential)] struct INPUT { public uint type; public UNION u; }
  public struct RECT { public int Left, Top, Right, Bottom; }
  delegate bool EnumProc(IntPtr h, IntPtr l);

  [DllImport("user32.dll")] static extern uint SendInput(uint n, INPUT[] a, int size);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] static extern uint MapVirtualKey(uint code, uint type);
  [DllImport("user32.dll")] public static extern short VkKeyScan(char c);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);

  static void Send(INPUT i) { SendInput(1, new[] { i }, Marshal.SizeOf(typeof(INPUT))); }

  public static void Mouse(uint flags, int dx, int dy, int data) {
    INPUT i = new INPUT(); i.type = 0;
    i.u.mi.dx = dx; i.u.mi.dy = dy; i.u.mi.mouseData = data; i.u.mi.dwFlags = flags;
    Send(i);
  }

  // Sends the scan code too: games (Minecraft included) read the scan code,
  // not the virtual key, so a key with no scan code does nothing there.
  static readonly HashSet<int> Extended = new HashSet<int> { 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x28, 0x2D, 0x2E, 0x5B, 0x5C, 0x5D, 0x6F, 0x90, 0xA3, 0xA5 };
  public static void Key(int vk, bool up) {
    INPUT i = new INPUT(); i.type = 1;
    i.u.ki.wVk = (ushort)vk; i.u.ki.wScan = (ushort)MapVirtualKey((uint)vk, 0);
    i.u.ki.dwFlags = (Extended.Contains(vk) ? 1u : 0u) | (up ? 2u : 0u);
    Send(i);
  }

  public static void Char(char c) {
    foreach (bool up in new[] { false, true }) {
      INPUT i = new INPUT(); i.type = 1;
      i.u.ki.wScan = c; i.u.ki.dwFlags = 4u | (up ? 2u : 0u);
      Send(i);
    }
  }

  static string Title(IntPtr h) {
    int n = GetWindowTextLength(h); if (n == 0) return "";
    StringBuilder s = new StringBuilder(n + 1); GetWindowText(h, s, s.Capacity); return s.ToString();
  }

  public static List<object[]> Windows() {
    List<object[]> list = new List<object[]>();
    IntPtr fg = GetForegroundWindow();
    EnumWindows((h, l) => {
      if (!IsWindowVisible(h)) return true;
      string t = Title(h); if (t.Length == 0) return true;
      RECT r; GetWindowRect(h, out r);
      if (r.Right - r.Left < 50 || r.Bottom - r.Top < 50) return true;
      list.Add(new object[] { h.ToInt64(), t, r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top, h == fg, IsIconic(h) });
      return true;
    }, IntPtr.Zero);
    return list;
  }

  public static bool Focus(long handle) {
    IntPtr h = new IntPtr(handle);
    if (IsIconic(h)) ShowWindow(h, 9);
    // Windows only lets the program that sent the last input bring a window
    // forward, so send a mouse nudge of zero first. A tap of Alt also works but
    // opens menus and swallows the next key, so it is only the fallback.
    Mouse(1, 0, 0, 0);
    if (SetForegroundWindow(h) && GetForegroundWindow() == h) return true;
    Key(0x12, false); Key(0x12, true);
    return SetForegroundWindow(h);
  }

  // ---- Background windows: see and use a window without bringing it to the front. ----
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
  [StructLayout(LayoutKind.Sequential)] struct GUITHREADINFO { public int cbSize, flags; public IntPtr hwndActive, hwndFocus, hwndCapture, hwndMenuOwner, hwndMoveSize, hwndCaret; public RECT rcCaret; }
  [StructLayout(LayoutKind.Sequential)] struct WINDOWPLACEMENT { public int length, flags, showCmd; public POINT minPos, maxPos; public RECT normal; }
  [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern IntPtr ChildWindowFromPointEx(IntPtr h, POINT p, uint flags);
  [DllImport("user32.dll")] static extern bool ScreenToClient(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, IntPtr pid);
  [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint tid, ref GUITHREADINFO g);
  [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] static extern bool GetWindowPlacement(IntPtr h, ref WINDOWPLACEMENT p);
  [DllImport("user32.dll")] static extern bool SetWindowPlacement(IntPtr h, ref WINDOWPLACEMENT p);
  [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);

  public static RECT Rect(long id) { RECT r; if (!IsWindow(new IntPtr(id))) throw new Exception("That window is gone; list windows again."); GetWindowRect(new IntPtr(id), out r); return r; }

  // PW_RENDERFULLCONTENT (2) also gets windows drawn by the GPU (browsers, Electron).
  public static System.Drawing.Bitmap Capture(long id) {
    IntPtr h = new IntPtr(id);
    if (IsIconic(h)) throw new Exception("That window is minimized, so it has no picture. Use park_window first (it restores it off-screen without bringing it forward).");
    RECT r = Rect(id);
    var bmp = new System.Drawing.Bitmap(Math.Max(1, r.Right - r.Left), Math.Max(1, r.Bottom - r.Top));
    using (var g = System.Drawing.Graphics.FromImage(bmp)) { IntPtr dc = g.GetHdc(); PrintWindow(h, dc, 2); g.ReleaseHdc(dc); }
    return bmp;
  }

  // The innermost child window under a point (screen coordinates), even if covered or off-screen.
  public static IntPtr Deepest(IntPtr top, int sx, int sy) {
    IntPtr cur = top;
    for (int i = 0; i < 30; i++) {
      POINT p; p.X = sx; p.Y = sy; ScreenToClient(cur, ref p);
      IntPtr c = ChildWindowFromPointEx(cur, p, 1 | 4);   // skip invisible + transparent
      if (c == IntPtr.Zero || c == cur) break;
      cur = c;
    }
    return cur;
  }
  static IntPtr LParam(IntPtr h, int sx, int sy) { POINT p; p.X = sx; p.Y = sy; ScreenToClient(h, ref p); return new IntPtr((p.Y << 16) | (p.X & 0xFFFF)); }

  public static long Click(long id, int sx, int sy, int button, int count) {
    IntPtr h = Deepest(new IntPtr(id), sx, sy), lp = LParam(h, sx, sy);
    uint down = button == 1 ? 0x204u : button == 2 ? 0x207u : 0x201u, mk = button == 1 ? 2u : button == 2 ? 16u : 1u;
    PostMessage(h, 0x200, IntPtr.Zero, lp);
    for (int i = 0; i < count; i++) {
      PostMessage(h, i == 0 ? down : down + 2, new IntPtr(mk), lp);   // 2nd press = double-click message
      System.Threading.Thread.Sleep(30);
      PostMessage(h, down + 1, IntPtr.Zero, lp);
      System.Threading.Thread.Sleep(50);
    }
    return h.ToInt64();
  }
  public static void Wheel(long id, int sx, int sy, int delta, bool horizontal) {
    IntPtr h = Deepest(new IntPtr(id), sx, sy);
    PostMessage(h, horizontal ? 0x20Eu : 0x20Au, new IntPtr(delta << 16), new IntPtr((sy << 16) | (sx & 0xFFFF)));
  }
  // Where typing goes: the window's focused control, else the last thing clicked, else the window.
  public static IntPtr FocusOf(long id, long lastClicked) {
    IntPtr h = new IntPtr(id);
    GUITHREADINFO g = new GUITHREADINFO(); g.cbSize = Marshal.SizeOf(typeof(GUITHREADINFO));
    if (GetGUIThreadInfo(GetWindowThreadProcessId(h, IntPtr.Zero), ref g) && g.hwndFocus != IntPtr.Zero) return g.hwndFocus;
    if (lastClicked != 0 && IsWindow(new IntPtr(lastClicked))) return new IntPtr(lastClicked);
    return h;
  }
  public static void Chars(IntPtr h, string s) { foreach (char c in s) { if (c == '\r') continue; PostMessage(h, 0x102, new IntPtr(c == '\n' ? 13 : c), new IntPtr(1)); System.Threading.Thread.Sleep(5); } }
  public static void VKey(IntPtr h, int vk, bool up) {
    long sc = MapVirtualKey((uint)vk, 0);
    long lp = 1 | (sc << 16) | (up ? (3L << 30) : 0);
    PostMessage(h, up ? 0x101u : 0x100u, new IntPtr(vk), new IntPtr(lp));
  }

  // Park: show the window off to the right of every screen without bringing it forward
  // (restores it if minimized), so it keeps drawing but never covers anything.
  public static void Park(long id, int x, int y) {
    IntPtr h = new IntPtr(id);
    WINDOWPLACEMENT p = new WINDOWPLACEMENT(); p.length = Marshal.SizeOf(typeof(WINDOWPLACEMENT));
    GetWindowPlacement(h, ref p);
    int w = p.normal.Right - p.normal.Left, ht = p.normal.Bottom - p.normal.Top;
    p.normal.Left = x; p.normal.Top = y; p.normal.Right = x + w; p.normal.Bottom = y + ht;
    p.showCmd = 4;   // SW_SHOWNOACTIVATE
    SetWindowPlacement(h, ref p);
    SetWindowPos(h, new IntPtr(1), x, y, 0, 0, 0x0001 | 0x0010);   // bottom of the pile, no resize, no activate
  }
  public static void Unpark(long id, int x, int y) { SetWindowPos(new IntPtr(id), IntPtr.Zero, x, y, 0, 0, 0x0001 | 0x0010); }
}
'@

# Real pixels, not Windows' scaled ones, so clicks land where the screenshot says.
try { [void][MCScreen]::SetProcessDpiAwarenessContext([IntPtr](-4)) } catch { }
[void][MCScreen]::SetProcessDPIAware()
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

# Smaller pictures cost less on every later step; zoom reads small text when needed.
$MaxW = 1024; $MaxH = 640
$script:screenIdx = -1   # screen of the last screenshot; -1 = primary

function Get-Screens { [System.Windows.Forms.Screen]::AllScreens }
function Get-Target($idx) {
  $all = @(Get-Screens)
  if ($null -eq $idx -or $idx -lt 0) { $idx = $script:screenIdx }
  if ($idx -lt 0 -or $idx -ge $all.Count) { $idx = [array]::IndexOf($all, ($all | Where-Object Primary | Select-Object -First 1)) }
  $b = $all[$idx].Bounds
  $scale = [Math]::Min(1.0, [Math]::Min($MaxW / $b.Width, $MaxH / $b.Height))
  @{ idx = $idx; count = $all.Count; b = $b; scale = $scale }
}
# Screenshot coordinates -> real screen coordinates.
function To-Screen($x, $y) {
  $t = Get-Target $null
  @([int]($t.b.X + [double]$x / $t.scale), [int]($t.b.Y + [double]$y / $t.scale))
}

$named = @{
  enter = 0x0D; return = 0x0D; esc = 0x1B; escape = 0x1B; tab = 0x09; space = 0x20; backspace = 0x08
  delete = 0x2E; del = 0x2E; insert = 0x2D; home = 0x24; end = 0x23; pageup = 0x21; pagedown = 0x22
  up = 0x26; down = 0x28; left = 0x25; right = 0x27; shift = 0xA0; ctrl = 0xA2; control = 0xA2
  alt = 0xA4; win = 0x5B; windows = 0x5B; super = 0x5B; cmd = 0x5B; meta = 0x5B; capslock = 0x14
  printscreen = 0x2C; menu = 0x5D; plus = 0xBB; minus = 0xBD
}
1..24 | ForEach-Object { $named["f$_"] = 0x6F + $_ }

# "ctrl+shift+t" -> list of virtual keys (plus shift if a character needs it).
# mouseleft / mouseright are allowed so a mouse button can be held down too.
function Parse-Keys([string]$combo) {
  $out = New-Object System.Collections.ArrayList
  foreach ($part in ($combo -split '\+(?!$)' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
    $p = $part.ToLower()
    if ($p -in 'mouseleft', 'mouseright', 'mousemiddle') { [void]$out.Add($p) }
    elseif ($named.ContainsKey($p)) { [void]$out.Add($named[$p]) }
    elseif ($part.Length -eq 1) {
      $s = [MCScreen]::VkKeyScan($part[0])
      if ($s -eq -1) { throw "No key on this keyboard types '$part'; use the type tool for it" }
      if (($s -shr 8) -band 1) { [void]$out.Add(0xA0) }
      [void]$out.Add($s -band 0xFF)
    }
    else { throw "Unknown key '$part'" }
  }
  if ($out.Count -eq 0) { throw 'No keys given' }
  , $out
}
function Press($k, [bool]$up) {
  if ($k -is [string]) {
    $f = @{ mouseleft = @(2, 4); mouseright = @(8, 16); mousemiddle = @(32, 64) }[$k]
    [MCScreen]::Mouse($f[[int]$up], 0, 0, 0)
  } else { [MCScreen]::Key([int]$k, $up) }
}
function Hold($keys, [int]$ms) {
  foreach ($k in $keys) { Press $k $false; Start-Sleep -Milliseconds 15 }
  Start-Sleep -Milliseconds $ms
  for ($i = $keys.Count - 1; $i -ge 0; $i--) { Press $keys[$i] $true; Start-Sleep -Milliseconds 15 }
}
function Mods($list) { if ($list) { , (Parse-Keys ($list -join '+')) } else { , @() } }
function Button($name) { @{ left = @(2, 4); right = @(8, 16); middle = @(32, 64) }[$(if ($name) { $name } else { 'left' })] }

# Background windows: each window picture's scale, so window_click knows where to land.
$script:wscale = @{}; $script:wlast = @{}
function Encode($bmp, [long]$q) {
  $s = [Math]::Min(1.0, [Math]::Min($MaxW / $bmp.Width, $MaxH / $bmp.Height))
  $w = [int][Math]::Round($bmp.Width * $s); $h = [int][Math]::Round($bmp.Height * $s)
  $small = New-Object System.Drawing.Bitmap $w, $h
  $g2 = [System.Drawing.Graphics]::FromImage($small); $g2.InterpolationMode = 'HighQualityBicubic'; $g2.DrawImage($bmp, 0, 0, $w, $h)
  $ms = New-Object System.IO.MemoryStream
  $jpg = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object MimeType -eq 'image/jpeg'
  $ep = New-Object System.Drawing.Imaging.EncoderParameters 1
  $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter ([System.Drawing.Imaging.Encoder]::Quality), $q
  $small.Save($ms, $jpg, $ep); $g2.Dispose(); $small.Dispose()
  @{ data = [Convert]::ToBase64String($ms.ToArray()); width = $w; height = $h; scale = $s }
}
function WPoint($c) {
  $r = [MCScreen]::Rect([long]$c.id); $s = $script:wscale["$($c.id)"]
  if (-not $s) { throw 'Take a window_screenshot of this window first, so x/y mean something.' }
  @([int]($r.Left + [double]$c.x / $s), [int]($r.Top + [double]$c.y / $s))
}

function Run($c) {
  switch ($c.op) {
    'screenshot' {
      $t = Get-Target $c.screen
      $script:screenIdx = $t.idx
      $b = $t.b
      $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
      $g = [System.Drawing.Graphics]::FromImage($bmp)
      $g.CopyFromScreen($b.X, $b.Y, 0, 0, $bmp.Size)
      $w = [int][Math]::Round($b.Width * $t.scale); $h = [int][Math]::Round($b.Height * $t.scale)
      $small = New-Object System.Drawing.Bitmap $w, $h
      $g2 = [System.Drawing.Graphics]::FromImage($small)
      $g2.InterpolationMode = 'HighQualityBicubic'
      $g2.DrawImage($bmp, 0, 0, $w, $h)
      $ms = New-Object System.IO.MemoryStream
      $jpg = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object MimeType -eq 'image/jpeg'
      $ep = New-Object System.Drawing.Imaging.EncoderParameters 1
      $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter ([System.Drawing.Imaging.Encoder]::Quality), 80L
      $small.Save($ms, $jpg, $ep)
      $g.Dispose(); $g2.Dispose(); $bmp.Dispose(); $small.Dispose()
      return @{ data = [Convert]::ToBase64String($ms.ToArray()); width = $w; height = $h; screen = $t.idx + 1; screens = $t.count; realWidth = $b.Width; realHeight = $b.Height }
    }
    'zoom' {
      # A box from the last screenshot, at real resolution (shrunk only if it is bigger than the cap).
      $p1 = To-Screen ([Math]::Min($c.x1, $c.x2)) ([Math]::Min($c.y1, $c.y2))
      $p2 = To-Screen ([Math]::Max($c.x1, $c.x2)) ([Math]::Max($c.y1, $c.y2))
      $rw = [Math]::Max(8, $p2[0] - $p1[0]); $rh = [Math]::Max(8, $p2[1] - $p1[1])
      $bmp = New-Object System.Drawing.Bitmap $rw, $rh
      $g = [System.Drawing.Graphics]::FromImage($bmp)
      $g.CopyFromScreen($p1[0], $p1[1], 0, 0, $bmp.Size)
      $s = [Math]::Min(1.0, [Math]::Min($MaxW / $rw, $MaxH / $rh))
      $w = [int][Math]::Round($rw * $s); $h = [int][Math]::Round($rh * $s)
      $small = New-Object System.Drawing.Bitmap $w, $h
      $g2 = [System.Drawing.Graphics]::FromImage($small)
      $g2.InterpolationMode = 'HighQualityBicubic'
      $g2.DrawImage($bmp, 0, 0, $w, $h)
      $ms = New-Object System.IO.MemoryStream
      $jpg = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object MimeType -eq 'image/jpeg'
      $ep = New-Object System.Drawing.Imaging.EncoderParameters 1
      $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter ([System.Drawing.Imaging.Encoder]::Quality), 85L
      $small.Save($ms, $jpg, $ep)
      $g.Dispose(); $g2.Dispose(); $bmp.Dispose(); $small.Dispose()
      return @{ data = [Convert]::ToBase64String($ms.ToArray()); width = $w; height = $h }
    }
    'click' {
      $p = To-Screen $c.x $c.y
      [void][MCScreen]::SetCursorPos($p[0], $p[1]); Start-Sleep -Milliseconds 40
      $f = Button $c.button
      $mods = Mods $c.hold
      foreach ($k in $mods) { Press $k $false }
      for ($n = 0; $n -lt [Math]::Max(1, [int]$c.count); $n++) {
        [MCScreen]::Mouse($f[0], 0, 0, 0); Start-Sleep -Milliseconds 30; [MCScreen]::Mouse($f[1], 0, 0, 0); Start-Sleep -Milliseconds 60
      }
      foreach ($k in $mods) { Press $k $true }
      return @{}
    }
    'move' {
      if ($c.relative) {
        # Small steps, so games that turn the camera from mouse movement follow it.
        $steps = [Math]::Max(1, [int]([Math]::Max([Math]::Abs($c.dx), [Math]::Abs($c.dy)) / 20))
        $sx = 0; $sy = 0
        for ($i = 1; $i -le $steps; $i++) {
          $nx = [int]($c.dx * $i / $steps); $ny = [int]($c.dy * $i / $steps)
          [MCScreen]::Mouse(1, $nx - $sx, $ny - $sy, 0); $sx = $nx; $sy = $ny
          Start-Sleep -Milliseconds 8
        }
      } else { $p = To-Screen $c.x $c.y; [void][MCScreen]::SetCursorPos($p[0], $p[1]) }
      return @{}
    }
    'drag' {
      $a = To-Screen $c.x1 $c.y1; $z = To-Screen $c.x2 $c.y2; $f = Button $c.button
      [void][MCScreen]::SetCursorPos($a[0], $a[1]); Start-Sleep -Milliseconds 50
      [MCScreen]::Mouse($f[0], 0, 0, 0); Start-Sleep -Milliseconds 80
      for ($i = 1; $i -le 20; $i++) {
        [void][MCScreen]::SetCursorPos([int]($a[0] + ($z[0] - $a[0]) * $i / 20), [int]($a[1] + ($z[1] - $a[1]) * $i / 20)); Start-Sleep -Milliseconds 15
      }
      Start-Sleep -Milliseconds 60; [MCScreen]::Mouse($f[1], 0, 0, 0)
      return @{}
    }
    'scroll' {
      if ($null -ne $c.x) { $p = To-Screen $c.x $c.y; [void][MCScreen]::SetCursorPos($p[0], $p[1]); Start-Sleep -Milliseconds 30 }
      $n = [Math]::Max(1, [int]$c.amount)
      for ($i = 0; $i -lt $n; $i++) {
        switch ($c.direction) {
          'up' { [MCScreen]::Mouse(0x800, 0, 0, 120) } 'down' { [MCScreen]::Mouse(0x800, 0, 0, -120) }
          'left' { [MCScreen]::Mouse(0x1000, 0, 0, -120) } 'right' { [MCScreen]::Mouse(0x1000, 0, 0, 120) }
        }
        Start-Sleep -Milliseconds 40
      }
      return @{}
    }
    'type' {
      foreach ($ch in ([string]$c.text).ToCharArray()) {
        if ($ch -eq "`n") { [MCScreen]::Key(0x0D, $false); [MCScreen]::Key(0x0D, $true) }
        elseif ($ch -ne "`r") { [MCScreen]::Char($ch) }
        Start-Sleep -Milliseconds 8
      }
      return @{}
    }
    'key' {
      $keys = Parse-Keys $c.keys
      for ($n = 0; $n -lt [Math]::Max(1, [int]$c.repeat); $n++) { Hold $keys 40; Start-Sleep -Milliseconds 40 }
      return @{}
    }
    'hold' { Hold (Parse-Keys $c.keys) ([int]([double]$c.seconds * 1000)); return @{} }
    'windows' {
      return @{ windows = @([MCScreen]::Windows() | ForEach-Object { @{ id = $_[0]; title = $_[1]; x = $_[2]; y = $_[3]; w = $_[4]; h = $_[5]; active = $_[6]; minimized = $_[7] } }) }
    }
    'focus' { return @{ focused = [MCScreen]::Focus([long]$c.id) } }
    'wshot' {
      $bmp = [MCScreen]::Capture([long]$c.id)
      $e = Encode $bmp 80; $script:wscale["$($c.id)"] = $e.scale; $bmp.Dispose()
      return @{ data = $e.data; width = $e.width; height = $e.height }
    }
    'wclick' {
      $p = WPoint $c
      $b = @{ left = 0; right = 1; middle = 2 }[$(if ($c.button) { $c.button } else { 'left' })]
      $script:wlast["$($c.id)"] = [MCScreen]::Click([long]$c.id, $p[0], $p[1], $b, [Math]::Max(1, [int]$c.count))
      return @{}
    }
    'wscroll' {
      $p = if ($null -ne $c.x) { WPoint $c } else { $r = [MCScreen]::Rect([long]$c.id); @([int](($r.Left + $r.Right) / 2), [int](($r.Top + $r.Bottom) / 2)) }
      $d = @{ up = 120; down = -120; left = -120; right = 120 }[$c.direction]
      for ($i = 0; $i -lt [Math]::Max(1, [int]$c.amount); $i++) { [MCScreen]::Wheel([long]$c.id, $p[0], $p[1], $d, ($c.direction -in 'left', 'right')); Start-Sleep -Milliseconds 40 }
      return @{}
    }
    'wtype' {
      $h = [MCScreen]::FocusOf([long]$c.id, [long]$script:wlast["$($c.id)"])
      [MCScreen]::Chars($h, [string]$c.text); return @{}
    }
    'wkey' {
      $h = [MCScreen]::FocusOf([long]$c.id, [long]$script:wlast["$($c.id)"])
      $keys = Parse-Keys $c.keys
      for ($n = 0; $n -lt [Math]::Max(1, [int]$c.repeat); $n++) {
        foreach ($k in $keys) { if ($k -is [string]) { throw 'Mouse buttons are not keys here; use window_click' }; [MCScreen]::VKey($h, [int]$k, $false) }
        for ($i = $keys.Count - 1; $i -ge 0; $i--) { [MCScreen]::VKey($h, [int]$keys[$i], $true) }
        Start-Sleep -Milliseconds 40
      }
      return @{}
    }
    'park' {
      $v = [System.Windows.Forms.SystemInformation]::VirtualScreen
      [MCScreen]::Park([long]$c.id, ($v.Right + 200), $v.Top); return @{}
    }
    'unpark' {
      $b = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea; $r = [MCScreen]::Rect([long]$c.id)
      [MCScreen]::Unpark([long]$c.id, [int]($b.X + [Math]::Max(0, ($b.Width - ($r.Right - $r.Left)) / 2)), [int]($b.Y + [Math]::Max(0, ($b.Height - ($r.Bottom - $r.Top)) / 2)))
      return @{}
    }
    default { throw "Unknown op '$($c.op)'" }
  }
}

while ($null -ne ($line = [Console]::In.ReadLine())) {
  if (-not $line.Trim()) { continue }
  try { $res = Run ($line | ConvertFrom-Json); $res.ok = $true }
  catch { $res = @{ ok = $false; error = $_.Exception.Message } }
  [Console]::Out.WriteLine(($res | ConvertTo-Json -Compress -Depth 5))
  [Console]::Out.Flush()
}
