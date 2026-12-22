# MacShell.ps1 - macOS-inspired menu bar, Dock and Launchpad for Windows 10
# Single file. Needs only Windows PowerShell 5.1 (built into Windows 10). No install, no admin.
#
#   Double-click:     MacShell.vbs (hidden launcher) - or MacShell.exe after running Build-Exe.ps1
#   Run from a shell: powershell -STA -ExecutionPolicy Bypass -File MacShell.ps1
#   Start at sign-in: ... -File MacShell.ps1 -InstallStartup      (or the tray menu / Settings)
#   Stop startup:     ... -File MacShell.ps1 -RemoveStartup
#   Stop it now:      ... -File MacShell.ps1 -Stop                (also restores the Windows taskbar)
#   Restore taskbar:  ... -File MacShell.ps1 -RestoreTaskbar      (use this if the taskbar is ever left hidden)
#   Full uninstall:   ... -File MacShell.ps1 -Uninstall
#   Emergency quit:   Ctrl+Alt+Shift+Q (configurable)    Launchpad: Ctrl+Alt+L (configurable)
#
# The native taskbar is only auto-hidden / hidden, never modified permanently. Its original state is saved to
# %APPDATA%\MacShell\taskbar.state before the first change and put back on exit, Stop, Uninstall and -RestoreTaskbar.

param([switch]$InstallStartup, [switch]$RemoveStartup, [switch]$Stop, [switch]$Uninstall, [switch]$RestoreTaskbar)
$ErrorActionPreference = 'Stop'

# $PSCommandPath is empty when the script was compiled into an .exe (ps2exe)
$global:IsExe = [string]::IsNullOrEmpty($PSCommandPath)
$global:AppDir = Join-Path $env:APPDATA 'MacShell'
$global:StartupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'MacShell.lnk'
$global:Self = $(if ($global:IsExe) { [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName } else { $PSCommandPath })
$AppDir = $global:AppDir; $StartupLnk = $global:StartupLnk; $Self = $global:Self; $IsExe = $global:IsExe
$null = New-Item -ItemType Directory -Force -Path $AppDir

# ---------------------------------------------------------------- native helpers
$cs = @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public struct NPoint { public int X; public int Y; }
public struct NRect { public int Left; public int Top; public int Right; public int Bottom; }
public class WinInfo { public long H; public uint Pid; public string Path; public string Title; }

[StructLayout(LayoutKind.Sequential)] public struct AppBarData { public int cbSize; public IntPtr hWnd; public uint uCallbackMessage; public uint uEdge; public NRect rc; public IntPtr lParam; }

public static class W {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out NPoint p);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out NRect r);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr h, int i, int v);
    [DllImport("user32.dll")] public static extern bool RegisterHotKey(IntPtr h, int id, uint mod, uint vk);
    [DllImport("user32.dll")] public static extern bool UnregisterHotKey(IntPtr h, int id);
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr h);
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vk);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("shell32.dll")] public static extern UIntPtr SHAppBarMessage(uint msg, ref AppBarData data);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll", EntryPoint = "GetClassLongPtrW")] static extern IntPtr GetClassLongPtr64(IntPtr h, int i);
    [DllImport("user32.dll", EntryPoint = "GetClassLongW")] static extern uint GetClassLong32(IntPtr h, int i);
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr h, int flags, StringBuilder s, ref int size);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int attr, out int v, int size);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern uint PrivateExtractIcons(string file, int index, int cx, int cy, IntPtr[] phicon, int[] piconid, uint n, uint flags);

    public static void Chord(byte[] keys) {
        foreach (byte k in keys) keybd_event(k, 0, 0, UIntPtr.Zero);
        for (int i = keys.Length - 1; i >= 0; i--) keybd_event(keys[i], 0, 2, UIntPtr.Zero);
    }

    // Windows taskbar auto-hide state through the documented appbar API (ABM_GETSTATE = 4, ABM_SETSTATE = 10; bit 1 = auto-hide)
    public static int TaskbarState() {
        AppBarData d = new AppBarData(); d.cbSize = Marshal.SizeOf(typeof(AppBarData));
        return (int)(long)SHAppBarMessage(4, ref d);
    }
    public static void SetTaskbarState(int state) {
        AppBarData d = new AppBarData(); d.cbSize = Marshal.SizeOf(typeof(AppBarData));
        d.hWnd = FindWindow("Shell_TrayWnd", null); d.lParam = (IntPtr)state;
        SHAppBarMessage(10, ref d);
    }

    public static string ProcPath(uint pid) {
        IntPtr h = OpenProcess(0x1000, false, pid);
        if (h == IntPtr.Zero) return "";
        try {
            StringBuilder sb = new StringBuilder(1024); int n = 1024;
            return QueryFullProcessImageName(h, 0, sb, ref n) ? sb.ToString() : "";
        } finally { CloseHandle(h); }
    }

    // Window -> real owning app. Store/UWP apps live inside ApplicationFrameHost.exe; the real process owns a child window.
    public static WinInfo Describe(IntPtr h) {
        uint pid; GetWindowThreadProcessId(h, out pid);
        string path = ProcPath(pid);
        if (path.EndsWith("ApplicationFrameHost.exe", StringComparison.OrdinalIgnoreCase)) {
            uint host = pid; uint real = 0;
            EnumChildWindows(h, delegate(IntPtr c, IntPtr l) {
                uint p; GetWindowThreadProcessId(c, out p);
                if (p != host) { real = p; return false; }
                return true;
            }, IntPtr.Zero);
            if (real != 0) { pid = real; path = ProcPath(real); }
        }
        StringBuilder sb = new StringBuilder(256); GetWindowText(h, sb, 256);
        WinInfo wi = new WinInfo();
        wi.H = h.ToInt64(); wi.Pid = pid; wi.Path = path; wi.Title = sb.ToString();
        return wi;
    }

    public static IntPtr WinIcon(IntPtr h) {
        IntPtr res;
        int[] kinds = new int[] { 1, 2, 0 };
        foreach (int t in kinds) {
            if (SendMessageTimeout(h, 0x7F, (IntPtr)t, IntPtr.Zero, 2, 100, out res) != IntPtr.Zero && res != IntPtr.Zero) return res;
        }
        if (IntPtr.Size == 8) return GetClassLongPtr64(h, -14);
        return (IntPtr)(int)GetClassLong32(h, -14);
    }

    public static System.Collections.Generic.List<WinInfo> TopWindows() {
        var res = new System.Collections.Generic.List<WinInfo>();
        EnumWindows(delegate(IntPtr h, IntPtr l) {
            if (!IsWindowVisible(h)) return true;
            if (GetWindow(h, 4) != IntPtr.Zero) return true;
            int ex = GetWindowLong(h, -20);
            if ((ex & 0x80) != 0 && (ex & 0x40000) == 0) return true;
            if ((ex & 0x08000000) != 0 && (ex & 0x40000) == 0) return true;
            if (GetWindowTextLength(h) == 0) return true;
            int cloaked; DwmGetWindowAttribute(h, 14, out cloaked, 4);
            if (cloaked != 0) return true;
            StringBuilder sb = new StringBuilder(64); GetClassName(h, sb, 64);
            string c = sb.ToString();
            if (c == "Progman" || c == "WorkerW" || c == "Shell_TrayWnd" || c == "Shell_SecondaryTrayWnd") return true;
            res.Add(Describe(h));
            return true;
        }, IntPtr.Zero);
        return res;
    }
}

[StructLayout(LayoutKind.Sequential)] struct AccentPolicy { public int AccentState; public int AccentFlags; public int GradientColor; public int AnimationId; }
[StructLayout(LayoutKind.Sequential)] struct WinCompAttrData { public int Attribute; public IntPtr Data; public int SizeOfData; }

public static class Glass {
    [DllImport("user32.dll")] static extern int SetWindowCompositionAttribute(IntPtr hwnd, ref WinCompAttrData data);
    [DllImport("user32.dll")] static extern int SetWindowRgn(IntPtr hwnd, IntPtr rgn, bool redraw);
    [DllImport("gdi32.dll")] static extern IntPtr CreateRoundRectRgn(int l, int t, int r, int b, int w, int h);
    public static bool Accent(IntPtr hwnd, int state, byte a, byte r, byte g, byte b) {
        AccentPolicy p = new AccentPolicy();
        p.AccentState = state; p.AccentFlags = 2;
        p.GradientColor = unchecked((int)(((uint)a << 24) | ((uint)b << 16) | ((uint)g << 8) | (uint)r));
        int size = Marshal.SizeOf(p);
        IntPtr ptr = Marshal.AllocHGlobal(size);
        Marshal.StructureToPtr(p, ptr, false);
        WinCompAttrData d = new WinCompAttrData(); d.Attribute = 19; d.Data = ptr; d.SizeOfData = size;
        int res = SetWindowCompositionAttribute(hwnd, ref d);
        Marshal.FreeHGlobal(ptr);
        return res != 0;
    }
    public static void Round(IntPtr hwnd, int w, int h, int radius) {
        SetWindowRgn(hwnd, CreateRoundRectRgn(0, 0, w + 1, h + 1, radius * 2, radius * 2), true);
    }
}

[Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioEndpointVolume {
    int f(); int g(); int h(); int i();
    int SetMasterVolumeLevelScalar(float fLevel, ref Guid ctx);
    int j();
    int GetMasterVolumeLevelScalar(out float pfLevel);
    int k(); int l(); int m(); int n();
    int SetMute([MarshalAs(UnmanagedType.Bool)] bool bMute, ref Guid ctx);
    int GetMute([MarshalAs(UnmanagedType.Bool)] out bool pbMute);
}
[Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDevice { int Activate(ref Guid id, int clsCtx, int activationParams, out IAudioEndpointVolume aev); }
[Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceEnumerator { int f(); int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice endpoint); }
[ComImport, Guid("BCDE0395-E52F-49B8-8D61-8F9EEBC8C3E6")] class MMDeviceEnumeratorComObject { }

public static class Vol {
    static IAudioEndpointVolume Ep() {
        IMMDeviceEnumerator en = (IMMDeviceEnumerator)(new MMDeviceEnumeratorComObject());
        IMMDevice dev; Marshal.ThrowExceptionForHR(en.GetDefaultAudioEndpoint(0, 1, out dev));
        Guid iid = typeof(IAudioEndpointVolume).GUID; IAudioEndpointVolume ep;
        Marshal.ThrowExceptionForHR(dev.Activate(ref iid, 23, 0, out ep));
        return ep;
    }
    public static float Get() { float v; Marshal.ThrowExceptionForHR(Ep().GetMasterVolumeLevelScalar(out v)); return v; }
    public static bool GetMute() { bool m; Marshal.ThrowExceptionForHR(Ep().GetMute(out m)); return m; }
    public static void Set(float v) { Guid g = Guid.Empty; if (v < 0) v = 0; if (v > 1) v = 1; Marshal.ThrowExceptionForHR(Ep().SetMasterVolumeLevelScalar(v, ref g)); }
    public static void SetMute(bool m) { Guid g = Guid.Empty; Marshal.ThrowExceptionForHR(Ep().SetMute(m, ref g)); }
}
'@

function Ensure-Native {
    if ('W' -as [type]) { return }
    Add-Type -TypeDefinition $cs -Language CSharp
}

function Restore-TaskbarFromFile {
    Ensure-Native
    $f = Join-Path $AppDir 'taskbar.state'
    if (Test-Path -LiteralPath $f) {
        try { [W]::SetTaskbarState([int](Get-Content -LiteralPath $f | Select-Object -First 1)) } catch { }
        Remove-Item -LiteralPath $f -ErrorAction SilentlyContinue
    }
    $h = [W]::FindWindow('Shell_TrayWnd', $null)
    if ($h -ne [IntPtr]::Zero) { [void][W]::ShowWindow($h, 5) }
}

function Stop-OtherInstances {
    if ($IsExe) {
        $n = [IO.Path]::GetFileNameWithoutExtension($Self)
        Get-Process -Name $n -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $PID } | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    }
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
        Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*MacShell.ps1*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

if ($InstallStartup) {
    $w = New-Object -ComObject WScript.Shell
    $s = $w.CreateShortcut($StartupLnk)
    if ($IsExe) { $s.TargetPath = $Self }
    else {
        $s.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $s.Arguments = "-STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Self`""
    }
    $s.WorkingDirectory = Split-Path $Self
    $s.Save()
    Write-Host "Startup enabled: $StartupLnk"
    exit
}
if ($RemoveStartup) { Remove-Item $StartupLnk -ErrorAction SilentlyContinue; Write-Host 'Startup disabled.'; exit }
if ($Stop)          { Stop-OtherInstances; Restore-TaskbarFromFile; Write-Host 'MacShell stopped, Windows taskbar restored.'; exit }
if ($RestoreTaskbar){ Stop-OtherInstances; Restore-TaskbarFromFile; Write-Host 'Windows taskbar restored (MacShell stopped).'; exit }
if ($Uninstall) {
    Stop-OtherInstances
    Restore-TaskbarFromFile
    Remove-Item $StartupLnk -ErrorAction SilentlyContinue
    Remove-Item $AppDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host 'Stopped, taskbar restored, startup entry and settings removed. Delete the MacShell files to finish.'
    exit
}

# WPF needs a single-threaded apartment: relaunch hidden in STA mode if needed (an .exe is built with -STA already).
if (-not $IsExe -and [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $a = @('-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$Self`"")
    Start-Process -FilePath 'powershell.exe' -ArgumentList $a -WindowStyle Hidden
    exit
}

$created = $false
$mutex = New-Object Threading.Mutex($true, 'Local\MacShellDesktop', [ref]$created)
if (-not $created) { exit }

try {
    Ensure-Native
    [void][W]::SetProcessDPIAware()   # must happen before any window exists
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing
} catch {
    Add-Content -Path (Join-Path $AppDir 'error.log') -Value ("{0:s} startup: {1}" -f (Get-Date), $_.Exception.ToString())
    exit
}


# ---------------------------------------------------------------- shared state and config
$global:MS = @{
    Dir = $AppDir; CfgPath = (Join-Path $AppDir 'config.json'); Log = (Join-Path $AppDir 'error.log'); TbState = (Join-Path $AppDir 'taskbar.state')
    IconCache = @{}; NameCache = @{}; Running = @{}
    Items = (New-Object System.Collections.ArrayList); Sig = ''
    PointerX = [double]::NaN
    DockShown = $false; BarShown = $false; BSince = $null; TSince = $null; DLeave = $null; TLeave = $null
    MenuOpen = $false; LaunchpadOpen = $false; Fullscreen = $false; LastApp = 'Desktop'
    Tiles = (New-Object System.Collections.ArrayList); Filtered = @(); Sel = 0; Page = 0; Pages = 1; PerPage = 24; Cols = 7
    LPBuilt = $false; Counter = 0; Tick = 0; GlassW = 0; Glass = $null; GlassHwnd = [IntPtr]::Zero; WheelAt = $null
    BarH = 26; DockH = 110; Base = 40; GlassTop = 0; DockOff = 116; DockZoneTop = 0; PillL = 0; PillW = 0
    DockY = 116; BarY = -28; DockAnim = $null; BarAnim = $null; EndOff = 0.0
    Clock = [System.Diagnostics.Stopwatch]::StartNew(); LastT = 0.0
    Drag = $null; NoClickUntil = [DateTime]::MinValue; PopKey = $null; LPPress = $null
    Radio = @{}; RadioBusy = $false; Jobs = (New-Object System.Collections.ArrayList)
    Flyout = $null; FlyKind = ''; FlyClosedAt = [DateTime]::MinValue; LDown = $false; PwdRow = $null
    TbOrig = -1; TbHidden = $false; Settings = $null
    Skip = @('textinputhost.exe', 'shellexperiencehost.exe', 'searchhost.exe', 'startmenuexperiencehost.exe', 'lockapp.exe')
}

function global:Load-Config {
    $pins = @()
    foreach ($p in @("$env:SystemRoot\explorer.exe", "$env:SystemRoot\System32\notepad.exe", "$env:SystemRoot\System32\calc.exe",
                     "$env:SystemRoot\System32\mspaint.exe", "$env:SystemRoot\System32\cmd.exe",
                     "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe")) {
        if (Test-Path -LiteralPath $p) { $pins += $p }
    }
    # DockIconSize 0 = automatic. GlassMode: acrylic | blur | off. DockTint/DockTintAlpha: colour and strength (0-255) of the Dock glass.
    # RevealDelayMs: target delay before the bar / Dock slide in at the screen edge. AnimSpeed: 0.5 slow ... 2 fast.
    # DockHoldMs: hold time before a Dock icon can be dragged. DoubleClickMs: Bluetooth / Wi-Fi double-click window.
    $cfg = @{ Version = 4; RevealDelayMs = 75; HideDelayMs = 350; AutoHideBar = $true; AutoHideDock = $true; HideTaskbar = $true
              DockIconSize = 0; DockMaxScale = 1.35; AnimSpeed = 1.0
              GlassMode = 'acrylic'; DockTint = '0B0D12'; DockTintAlpha = 120; DockHoldMs = 3000; DoubleClickMs = 350
              LaunchpadHotkey = 'Ctrl+Alt+L'; QuitHotkey = 'Ctrl+Alt+Shift+Q'; Pins = $pins }
    if (Test-Path -LiteralPath $global:MS.CfgPath) {
        try {
            $j = Get-Content -Raw -LiteralPath $global:MS.CfgPath | ConvertFrom-Json
            $oldVer = [int]$j.Version
            foreach ($n in $j.PSObject.Properties.Name) {
                if ($oldVer -lt 2 -and ($n -eq 'DockIconSize' -or $n -eq 'DockMaxScale')) { continue }
                if ($oldVer -lt 4 -and ($n -eq 'RevealDelayMs' -or $n -eq 'DockTint' -or $n -eq 'DockTintAlpha')) { continue }   # new defaults
                if ($n -eq 'AutoHide') { $cfg.AutoHideBar = [bool]$j.$n; $cfg.AutoHideDock = [bool]$j.$n; continue }
                $cfg[$n] = $j.$n
            }
            $cfg.Version = 4
        } catch { Log "config unreadable, using defaults: $_" }
    }
    $cfg.Pins = @($cfg.Pins)
    $cfg.DockMaxScale = [math]::Max(1.0, [math]::Min(1.5, [double]$cfg.DockMaxScale))
    $sz = [double]$cfg.DockIconSize
    if ($sz -ne 0) { $cfg.DockIconSize = [math]::Max(28, [math]::Min(56, $sz)) }
    $cfg.DockTintAlpha = [math]::Max(0, [math]::Min(255, [int]$cfg.DockTintAlpha))
    $cfg.DockHoldMs = [math]::Max(300, [math]::Min(10000, [int]$cfg.DockHoldMs))
    $cfg.DoubleClickMs = [math]::Max(200, [math]::Min(600, [int]$cfg.DoubleClickMs))
    $cfg.RevealDelayMs = [math]::Max(0, [math]::Min(3000, [int]$cfg.RevealDelayMs))
    $cfg.HideDelayMs = [math]::Max(50, [math]::Min(5000, [int]$cfg.HideDelayMs))
    $cfg.AnimSpeed = [math]::Max(0.5, [math]::Min(2.0, [double]$cfg.AnimSpeed))
    if ([string]$cfg.DockTint -notmatch '^[0-9A-Fa-f]{6}$') { $cfg.DockTint = '0B0D12' }
    if (@('acrylic', 'blur', 'off') -notcontains ([string]$cfg.GlassMode)) { $cfg.GlassMode = 'acrylic' }
    $global:MS.Cfg = $cfg
    Save-Config
}

function global:Make-Xaml([string]$tpl, [hashtable]$map) {
    foreach ($k in $map.Keys) { $tpl = $tpl.Replace($k, [string]$map[$k]) }
    return $tpl
}

# Real backdrop blur through the undocumented SetWindowCompositionAttribute call (Windows 10 1803+).
# Returns $false if it cannot be applied, so the caller can fall back to a solid fill.
function global:Apply-Glass($win, [IntPtr]$h, $alpha, [byte]$cr = 0x12, [byte]$cg = 0x15, [byte]$cb = 0x1B) {
    $mode = [string]$global:MS.Cfg.GlassMode
    if ($mode -eq 'off') { return $false }
    try {
        $src = [System.Windows.Interop.HwndSource]::FromHwnd($h)
        $src.CompositionTarget.BackgroundColor = [System.Windows.Media.Colors]::Transparent
        $state = $(if ($mode -eq 'blur') { 3 } else { 4 })
        $a = $(if ($state -eq 4) { [byte]$alpha } else { [byte]1 })
        return [Glass]::Accent($h, $state, $a, $cr, $cg, $cb)
    } catch { Log "glass: $_"; return $false }
}


# ---------------------------------------------------------------- helpers kept from the previous version
function global:Log($m) { try { Add-Content -Path $global:MS.Log -Value ("{0:s} {1}" -f (Get-Date), $m) } catch {} }

function global:Save-Config { try { ConvertTo-Json -InputObject $global:MS.Cfg -Depth 4 | Set-Content -LiteralPath $global:MS.CfgPath -Encoding UTF8 } catch { Log "save config: $_" } }

function global:Br([string]$hex) { (New-Object System.Windows.Media.BrushConverter).ConvertFromString($hex) }

function global:Get-Icon([string]$file, [int]$idx = 0) {
    $key = "$file|$idx"
    if ($global:MS.IconCache.ContainsKey($key)) { return $global:MS.IconCache[$key] }
    $src = $null
    try {
        if ($file -and (Test-Path -LiteralPath $file)) {
            $h = New-Object IntPtr[] 1; $ids = New-Object int[] 1
            $n = [W]::PrivateExtractIcons($file, [Math]::Max($idx, 0), 128, 128, $h, $ids, 1, 0)
            if ($n -ge 1 -and $h[0] -ne [IntPtr]::Zero) {
                $src = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($h[0], [System.Windows.Int32Rect]::Empty, [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
                [void][W]::DestroyIcon($h[0])
            }
            if (-not $src) {
                $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($file)
                if ($ico) {
                    $src = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($ico.Handle, [System.Windows.Int32Rect]::Empty, [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
                    $ico.Dispose()
                }
            }
        }
    } catch { Log "icon $file : $_" }
    if ($src) { $src.Freeze() }
    $global:MS.IconCache[$key] = $src
    return $src
}

function global:Get-AppName([string]$path) {
    $k = $path.ToLower()
    if ($global:MS.NameCache.ContainsKey($k)) { return $global:MS.NameCache[$k] }
    $n = [IO.Path]::GetFileNameWithoutExtension($path)
    try { $d = [Diagnostics.FileVersionInfo]::GetVersionInfo($path).FileDescription; if ($d) { $n = $d } } catch {}
    $global:MS.NameCache[$k] = $n
    return $n
}


# Icon taken from the live window (WM_GETICON). Used when the exe itself gives no icon (Store apps).
function global:Get-WinIcon([int64]$hwnd, [string]$key) {
    $ck = "hwnd|$key"
    if ($global:MS.IconCache.ContainsKey($ck)) { return $global:MS.IconCache[$ck] }
    $src = $null
    try {
        $hi = [W]::WinIcon([IntPtr]$hwnd)
        if ($hi -ne [IntPtr]::Zero) {
            $src = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($hi, [System.Windows.Int32Rect]::Empty, [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
            $src.Freeze()
        }
    } catch { Log "winicon $key : $_" }
    if ($src) { $global:MS.IconCache[$ck] = $src }
    return $src
}

function global:Update-Running {
    $r = @{}
    foreach ($w in [W]::TopWindows()) {
        if ([int]$w.Pid -eq $PID) { continue }
        $path = [string]$w.Path
        if (-not $path) { continue }
        $leaf = [IO.Path]::GetFileName($path).ToLower()
        if ($global:MS.Skip -contains $leaf) { continue }
        $k = $path.ToLower()
        if (-not $r.ContainsKey($k)) { $r[$k] = @{ Hwnd = [int64]$w.H; Pid = [int]$w.Pid; Path = $path; Title = [string]$w.Title } }
    }
    $global:MS.Running = $r
    $global:MS.Counter++
}


function global:Test-Fullscreen {
    $h = [W]::GetForegroundWindow()
    if ($h -eq [IntPtr]::Zero) { return $false }
    $sb = New-Object System.Text.StringBuilder 256
    [void][W]::GetClassName($h, $sb, 256)
    if (@('Progman', 'WorkerW', 'Shell_TrayWnd') -contains $sb.ToString()) { return $false }
    $u = [uint32]0; [void][W]::GetWindowThreadProcessId($h, [ref]$u)
    if ([int]$u -eq $PID) { return $false }
    if (([W]::GetWindowLong($h, -16) -band 0xC00000) -ne 0) { return $false }   # has a caption: ordinary window
    $r = New-Object NRect
    [void][W]::GetWindowRect($h, [ref]$r)
    $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    return ($r.Left -le $b.Left -and $r.Top -le $b.Top -and $r.Right -ge $b.Right -and $r.Bottom -ge $b.Bottom)
}


function global:Get-ActiveName {
    $h = [W]::GetForegroundWindow()
    if ($h -eq [IntPtr]::Zero) { return $global:MS.LastApp }
    $sb = New-Object System.Text.StringBuilder 256
    [void][W]::GetClassName($h, $sb, 256)
    $c = $sb.ToString()
    if ($c -eq 'Progman' -or $c -eq 'WorkerW') { $global:MS.LastApp = 'Desktop'; return 'Desktop' }
    if ($c -eq 'Shell_TrayWnd') { $global:MS.LastApp = 'Taskbar'; return 'Taskbar' }
    $wi = [W]::Describe($h)
    if ([int]$wi.Pid -eq $PID) { return $global:MS.LastApp }
    $path = [string]$wi.Path
    if ($path) {
        $n = Get-AppName $path
        if ($path -match '\\WindowsApps\\' -and $wi.Title) { $n = [string]$wi.Title }
    } else { try { $n = (Get-Process -Id ([int]$wi.Pid) -ErrorAction Stop).ProcessName } catch { $n = $global:MS.LastApp } }
    $global:MS.LastApp = $n
    return $n
}


function global:Activate-Hwnd([int64]$h) {
    $p = [IntPtr]$h
    if ([W]::IsIconic($p)) { [void][W]::ShowWindow($p, 9) }
    [void][W]::SetForegroundWindow($p)
}

function global:Open-Path([string]$path, [bool]$forceNew) {
    $k = $path.ToLower()
    if (-not $forceNew -and $global:MS.Running.ContainsKey($k)) { Activate-Hwnd $global:MS.Running[$k].Hwnd; return }
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo $path
        $psi.UseShellExecute = $true
        [void][System.Diagnostics.Process]::Start($psi)
    } catch { Log "open $path : $_" }
}

function global:Shift-Down { return ((([System.Windows.Forms.Control]::ModifierKeys -band [System.Windows.Forms.Keys]::Shift) -ne 0)) }

function global:Pin-Key([string]$p) { return ([Environment]::ExpandEnvironmentVariables($p)).ToLower() }

function global:Pin-Path([string]$path) {
    foreach ($p in $global:MS.Cfg.Pins) { if ((Pin-Key $p) -eq (Pin-Key $path)) { return } }
    $global:MS.Cfg.Pins = @($global:MS.Cfg.Pins) + $path
    Save-Config; Refresh-Dock
}

function global:Unpin-Path([string]$path) {
    $global:MS.Cfg.Pins = @($global:MS.Cfg.Pins | Where-Object { (Pin-Key $_) -ne (Pin-Key $path) })
    Save-Config; Refresh-Dock
}

function global:Move-Pin([string]$path, [int]$dir) {
    $pins = New-Object System.Collections.ArrayList
    foreach ($p in $global:MS.Cfg.Pins) { [void]$pins.Add($p) }
    $i = -1
    for ($n = 0; $n -lt $pins.Count; $n++) { if ((Pin-Key $pins[$n]) -eq (Pin-Key $path)) { $i = $n } }
    $j = $i + $dir
    if ($i -lt 0 -or $j -lt 0 -or $j -ge $pins.Count) { return }
    $t = $pins[$i]; $pins[$i] = $pins[$j]; $pins[$j] = $t
    $global:MS.Cfg.Pins = @($pins)
    Save-Config; Refresh-Dock
}


# Store apps cannot be launched from their exe path, so they cannot be pinned by path
function global:Test-Pinnable([string]$path) {
    if (-not $path) { return $false }
    if ($path -match '\\WindowsApps\\') { return $false }
    return (Test-Path -LiteralPath $path)
}

# Insert (or move) a pin so it sits before the idx-th shown pinned icon. dragKey = the icon being moved (ignored when counting).
function global:Pin-At([string]$path, [int]$idx, [string]$dragKey) {
    $disp = @($global:MS.Items | Where-Object { $_.Kind -eq 'app' -and $_.Pinned -and $_.Key -ne $dragKey })
    $targetKey = $null
    if ($idx -lt $disp.Count) { $targetKey = [string]$disp[$idx].Key }
    $pins = New-Object System.Collections.ArrayList
    foreach ($p in $global:MS.Cfg.Pins) { if ((Pin-Key $p) -ne (Pin-Key $path)) { [void]$pins.Add($p) } }
    $at = $pins.Count
    if ($targetKey) { for ($i = 0; $i -lt $pins.Count; $i++) { if ((Pin-Key $pins[$i]) -eq $targetKey) { $at = $i; break } } }
    $pins.Insert($at, $path)
    $global:MS.Cfg.Pins = @($pins)
    Save-Config; Refresh-Dock
}


function global:Letter-Tile([string]$name, [double]$size) {
    $cols = @('#D9A441', '#2F7BD9', '#5B6EE1', '#4FA9A0', '#D9654B', '#3D9A6B', '#7B8794', '#8A5FC7')
    $sum = 0; foreach ($ch in $name.ToCharArray()) { $sum += [int]$ch }
    $b = New-Object System.Windows.Controls.Border
    $b.Width = $size; $b.Height = $size
    $b.CornerRadius = New-Object System.Windows.CornerRadius ($size * 0.23)
    $b.Background = Br $cols[$sum % $cols.Count]
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $name.Substring(0, 1).ToUpper(); $t.Foreground = Br '#FFFFFF'; $t.FontSize = $size * 0.45
    $t.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe UI'
    $t.HorizontalAlignment = 'Center'; $t.VerticalAlignment = 'Center'
    $b.Child = $t
    return $b
}


function global:Get-DockModel {
    $m = New-Object System.Collections.ArrayList
    [void]$m.Add(@{ Kind = 'start'; Key = 'start'; Name = 'Start' })
    [void]$m.Add(@{ Kind = 'launchpad'; Key = 'launchpad'; Name = 'Launchpad' })
    [void]$m.Add(@{ Kind = 'sep'; Key = 'sep1'; Name = '' })
    $pinKeys = @{}
    foreach ($p in $global:MS.Cfg.Pins) {
        $path = [Environment]::ExpandEnvironmentVariables([string]$p)
        $k = $path.ToLower()
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $pinKeys[$k] = 1
        [void]$m.Add(@{ Kind = 'app'; Key = $k; Path = $path; Name = (Get-AppName $path); Pinned = $true })
    }
    # every running app that is not pinned (Store apps included) gets its own icon after the second separator
    $extras = @()
    foreach ($k in $global:MS.Running.Keys) {
        if ($pinKeys.ContainsKey($k)) { continue }
        $rp = $global:MS.Running[$k]
        $nm = Get-AppName $rp.Path
        if ($rp.Path -match '\\WindowsApps\\' -and $rp.Title) { $nm = [string]$rp.Title }
        $extras += , @{ Kind = 'app'; Key = $k; Path = $rp.Path; Name = $nm; Pinned = $false }
    }
    if ($extras.Count -gt 0) {
        [void]$m.Add(@{ Kind = 'sep'; Key = 'sep2'; Name = '' })
        foreach ($e in ($extras | Sort-Object { $_.Name })) { [void]$m.Add($e) }
    }
    return $m
}



function global:Refresh-Dock {
    $ms = $global:MS
    $model = Get-DockModel
    $sig = (($model | ForEach-Object { $_.Key }) -join '|')
    $rebuilt = $false
    if ($sig -ne $ms.Sig) { $ms.Sig = $sig; Build-Dock; $rebuilt = $true }
    foreach ($it in $ms.Items) {
        if ($it.Dot) { $it.Dot.Visibility = $(if ($ms.Running.ContainsKey($it.Key)) { 'Visible' } else { 'Hidden' }) }
        if ($it.Kind -eq 'app') { $it.Pinned = [bool]($model | Where-Object { $_.Key -eq $it.Key } | Select-Object -First 1).Pinned }
    }
    if ($rebuilt) { [void](Layout-Dock $true 0.001); Start-Frame }
}

# One render-synchronised loop drives magnification, the drag gap, launch bounce and the slide in/out of Dock and menu bar.
function global:Start-Frame {
    if (-not $global:MS.DockTimer.IsEnabled) { $global:MS.LastT = $global:MS.Clock.Elapsed.TotalSeconds; $global:MS.DockTimer.Start() }
}
function global:Start-DockAnim { Start-Frame }

function global:Dock-Click($it) {
    $ms = $global:MS
    if ($ms.Drag -and $ms.Drag.Mode -ne 'hold') { return }
    if ([DateTime]::UtcNow -lt $ms.NoClickUntil) { return }
    switch ($it.Kind) {
        'start'     { [W]::Chord([byte[]](0x5B)) }
        'launchpad' { Toggle-Launchpad }
        'app'       {
            if (-not $ms.Running.ContainsKey($it.Key)) { $it.BounceStart = $ms.Clock.Elapsed.TotalSeconds; Start-Frame }   # launch bounce
            Open-Path $it.Path (Shift-Down)
        }
    }
}


function global:New-MI([string]$text, $tag) {
    $mi = New-Object System.Windows.Controls.MenuItem
    $mi.Header = $text; $mi.Tag = $tag
    $mi.Add_Click({ param($s, $e) Menu-Act $s.Tag })
    return $mi
}

function global:Menu-Act($t) {
    $it = $t.It
    switch ($t.Act) {
        'show'   { Activate-Hwnd $global:MS.Running[$it.Key].Hwnd }
        'new'    { Open-Path $it.Path $true }
        'pin'    { Pin-Path $it.Path }
        'unpin'  { Unpin-Path $it.Path }
        'left'   { Move-Pin $it.Path -1 }
        'right'  { Move-Pin $it.Path 1 }
        'min'    { [void][W]::ShowWindow([IntPtr]$global:MS.Running[$it.Key].Hwnd, 6) }
        'close'  { [void][W]::PostMessage([IntPtr]$global:MS.Running[$it.Key].Hwnd, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) }
        'locate' { Start-Process -FilePath 'explorer.exe' -ArgumentList "/select,`"$($it.Path)`"" }
    }
}


# Auto-hide: the bar appears only at the very top edge, the Dock only at the very bottom edge (showing one hides the other).
# Everything runs from one 25 ms timer (no per-window timers). The reveal delay is RevealDelayMs (default 75).
function global:Tick-Edges {
    $ms = $global:MS
    Watch-Flyout
    if ($ms.MenuOpen -or $ms.LaunchpadOpen -or $ms.Drag -or $ms.Flyout -or $ms.Settings) {
        $ms.BSince = $null; $ms.TSince = $null; $ms.DLeave = $null; $ms.TLeave = $null
        return
    }
    $pt = New-Object NPoint
    [void][W]::GetCursorPos([ref]$pt)
    $y = $pt.Y / $ms.Scale
    $now = [DateTime]::UtcNow
    $revealMs = [double]$ms.Cfg.RevealDelayMs * $(if ($ms.Fullscreen) { 2 } else { 1 })
    $hideMs = [double]$ms.Cfg.HideDelayMs
    $atTop = ($y -le 1.5)
    $atBottom = ($y -ge ($ms.ScreenH - 2))

    if ($ms.Cfg.AutoHideBar) {
        if ($atTop -and -not $ms.BarShown) {
            if (-not $ms.TSince) { $ms.TSince = $now }
            if (($now - $ms.TSince).TotalMilliseconds -ge $revealMs) { Show-Bar; $ms.TSince = $null }
        } else { $ms.TSince = $null }
        if ($ms.BarShown) {
            if ($y -le ($ms.BarH + 6)) { $ms.TLeave = $null }
            elseif (-not $ms.TLeave) { $ms.TLeave = $now }
            elseif (($now - $ms.TLeave).TotalMilliseconds -ge $hideMs) { Hide-Bar; $ms.TLeave = $null }
        } else { $ms.TLeave = $null }
    }
    if ($ms.Cfg.AutoHideDock) {
        if ($atBottom -and -not $ms.DockShown) {
            if (-not $ms.BSince) { $ms.BSince = $now }
            if (($now - $ms.BSince).TotalMilliseconds -ge $revealMs) { Show-Dock; $ms.BSince = $null }
        } else { $ms.BSince = $null }
        if ($ms.DockShown) {
            if ($y -ge $ms.DockZoneTop) { $ms.DLeave = $null }
            elseif (-not $ms.DLeave) { $ms.DLeave = $now }
            elseif (($now - $ms.DLeave).TotalMilliseconds -ge $hideMs) { Hide-Dock; $ms.DLeave = $null }
        } else { $ms.DLeave = $null }
    }
}



# ---------------------------------------------------------------- background scripts (own runspace, so the UI never freezes)
$global:RadioScript = @'
param([string]$action, [string]$kind, [string]$state)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
function Await($op, $type) {
    $t = $asTask.MakeGenericMethod($type).Invoke($null, @($op))
    [void]$t.Wait(10000)
    return $t.Result
}
[void][Windows.Devices.Radios.Radio,Windows.System.Devices,ContentType=WindowsRuntime]
[void][Windows.Devices.Radios.RadioAccessStatus,Windows.System.Devices,ContentType=WindowsRuntime]
[void][Windows.Devices.Radios.RadioState,Windows.System.Devices,ContentType=WindowsRuntime]
$listType = [System.Collections.Generic.IReadOnlyList[Windows.Devices.Radios.Radio]]
[void](Await ([Windows.Devices.Radios.Radio]::RequestAccessAsync()) ([Windows.Devices.Radios.RadioAccessStatus]))
$radios = Await ([Windows.Devices.Radios.Radio]::GetRadiosAsync()) $listType
if ($action -eq 'set') {
    foreach ($r in $radios) {
        if ([string]$r.Kind -eq $kind) {
            [void](Await ($r.SetStateAsync([Windows.Devices.Radios.RadioState]$state)) ([Windows.Devices.Radios.RadioAccessStatus]))
        }
    }
    $radios = Await ([Windows.Devices.Radios.Radio]::GetRadiosAsync()) $listType
}
$out = @{}
foreach ($r in $radios) { $out[[string]$r.Kind] = [string]$r.State }
$out
'@

$global:BtDevScript = @'
$ErrorActionPreference = 'SilentlyContinue'
$seen = @{}
foreach ($d in @(Get-PnpDevice -Class Bluetooth -PresentOnly)) {
    if ($d.InstanceId -notmatch '^(BTHENUM|BTHLE)\\DEV_') { continue }
    $name = [string]$d.FriendlyName
    if (-not $name) { continue }
    $conn = $false
    try {
        $p = Get-PnpDeviceProperty -InstanceId $d.InstanceId -KeyName '{83DA6326-97A6-4088-9453-A1923F573B29} 15'
        if ($p -and $p.Data -eq $true) { $conn = $true }
    } catch { }
    if (-not $seen.ContainsKey($name)) { $seen[$name] = $conn } elseif ($conn) { $seen[$name] = $true }
}
foreach ($k in ($seen.Keys | Sort-Object)) { [pscustomobject]@{ Name = [string]$k; Connected = [bool]$seen[$k] } }
'@

$global:WifiScanScript = @'
$ErrorActionPreference = 'SilentlyContinue'
$cur = ''
foreach ($l in @(netsh wlan show interfaces)) { if ($l -match '^\s*SSID\s*:\s*(.+?)\s*$') { $cur = $Matches[1] } }
$known = @{}
foreach ($l in @(netsh wlan show profiles)) { if ($l -match '^\s+[^:]+:\s*(.+?)\s*$') { if ($Matches[1] -ne '<None>') { $known[$Matches[1]] = $true } } }
$nets = @{}
$lines = @(netsh wlan show networks mode=bssid)
for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '^\s*SSID\s+\d+\s*:\s*(.*?)\s*$') {
        $name = $Matches[1]
        if (-not $name) { continue }
        $auth = ''
        if (($i + 2) -lt $lines.Count -and $lines[$i + 2] -match ':\s*(.+?)\s*$') { $auth = $Matches[1] }
        $sig = 0
        for ($j = $i + 1; $j -lt $lines.Count; $j++) {
            if ($lines[$j] -match '^\s*SSID\s+\d+') { break }
            if ($lines[$j] -match ':\s*(\d+)%') { $v = [int]$Matches[1]; if ($v -gt $sig) { $sig = $v } }
        }
        if (-not $nets.ContainsKey($name) -or $nets[$name].Signal -lt $sig) {
            $nets[$name] = [pscustomobject]@{ Name = $name; Signal = $sig; Auth = $auth; Secured = ($auth -notmatch '^Open'); Known = [bool]$known.ContainsKey($name); Connected = ($name -eq $cur) }
        }
    }
}
if ($cur -and -not $nets.ContainsKey($cur)) {
    $nets[$cur] = [pscustomobject]@{ Name = $cur; Signal = 60; Auth = ''; Secured = $true; Known = $true; Connected = $true }
}
$nets.Values | Sort-Object @{ Expression = { $_.Connected }; Descending = $true }, @{ Expression = { $_.Signal }; Descending = $true }
'@

$global:WifiConnScript = @'
param([string]$ssid, [string]$auth, [string]$pass, [bool]$known)
$ErrorActionPreference = 'SilentlyContinue'
function Esc([string]$s) { return [System.Security.SecurityElement]::Escape($s) }
if (-not $known) {
    if ($auth -match '^Open') {
        $sec = '<authEncryption><authentication>open</authentication><encryption>none</encryption><useOneX>false</useOneX></authEncryption>'
    } else {
        $a = 'WPA2PSK'
        if ($auth -match 'WPA3') { $a = 'WPA3SAE' }
        $sec = '<authEncryption><authentication>' + $a + '</authentication><encryption>AES</encryption><useOneX>false</useOneX></authEncryption><sharedKey><keyType>passphrase</keyType><protected>false</protected><keyMaterial>' + (Esc $pass) + '</keyMaterial></sharedKey>'
    }
    $n = Esc $ssid
    $xml = '<?xml version="1.0"?><WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1"><name>' + $n + '</name><SSIDConfig><SSID><name>' + $n + '</name></SSID></SSIDConfig><connectionType>ESS</connectionType><connectionMode>auto</connectionMode><MSM><security>' + $sec + '</security></MSM></WLANProfile>'
    $f = Join-Path $env:TEMP ('macshell_' + [guid]::NewGuid().ToString('N') + '.xml')
    [System.IO.File]::WriteAllText($f, $xml, (New-Object System.Text.UTF8Encoding($false)))
    $r1 = netsh wlan add profile filename="$f"
    Remove-Item -LiteralPath $f -Force
}
$r2 = netsh wlan connect name="$ssid" ssid="$ssid"
"$r2"
'@


# ---------------------------------------------------------------- async helpers, Bluetooth / Wi-Fi state
function global:Start-Async([string]$script, [object[]]$ArgList, [scriptblock]$done, $ctx = $null) {
    try {
        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = [System.Threading.ApartmentState]::MTA
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript($script)
        foreach ($a in $ArgList) { [void]$ps.AddArgument($a) }
        $h = $ps.BeginInvoke()
        [void]$global:MS.Jobs.Add(@{ Ps = $ps; Rs = $rs; H = $h; Done = $done; Ctx = $ctx })
        if (-not $global:MS.JobTimer.IsEnabled) { $global:MS.JobTimer.Start() }
    } catch { Log "async start: $_" }
}

function global:Poll-Jobs {
    $ms = $global:MS
    foreach ($j in @($ms.Jobs)) {
        if (-not $j.H.IsCompleted) { continue }
        [void]$ms.Jobs.Remove($j)
        $res = @()
        try {
            $res = $j.Ps.EndInvoke($j.H)
            if ($j.Ps.HadErrors) { foreach ($er in $j.Ps.Streams.Error) { Log "async: $er" } }
        } catch { Log "async: $_" }
        try { $j.Ps.Dispose(); $j.Rs.Close(); $j.Rs.Dispose() } catch { }
        if ($j.Done) { try { & $j.Done $res $j.Ctx } catch { Log "async done: $_" } }
    }
    if ($ms.Jobs.Count -eq 0) { $ms.JobTimer.Stop() }
}

function global:Invoke-Later([int]$delayMs, [scriptblock]$sb) {
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($delayMs)
    $t.Tag = $sb
    $t.Add_Tick({ param($s, $e) $s.Stop(); $b = $s.Tag; try { & $b } catch { Log "later: $_" } })
    $t.Start()
}

function global:Refresh-Radios {
    if ($global:MS.RadioBusy) { return }
    $global:MS.RadioBusy = $true
    Start-Async $global:RadioScript @('get', '', '') { param($res, $ctx) $global:MS.RadioBusy = $false; Apply-Radios $res; Paint-Radios }
}

function global:Apply-Radios($res) {
    $first = @($res) | Select-Object -First 1
    if ($null -eq $first) { return }
    $bo = $first
    if ($bo -is [System.Management.Automation.PSObject]) { $bo = $bo.BaseObject }
    if ($bo -is [System.Collections.IDictionary]) { $global:MS.Radio = @{ Bluetooth = $bo['Bluetooth']; WiFi = $bo['WiFi'] } }
}

# Bluetooth: blue when on, normal colour when off. Wi-Fi: dimmed when off (no colour theme).
function global:Paint-Radios {
    $ms = $global:MS; $bar = $ms.Bar
    if (-not $bar) { return }
    try {
        $st = $ms.Radio['Bluetooth']
        $b = $bar.FindName('BtBtn'); $gl = $bar.FindName('BtGlyph')
        $known = $true
        if (-not $st) {
            $known = $false
            $svc = Get-Service -Name bthserv -ErrorAction SilentlyContinue
            if ($null -eq $svc) { $b.Visibility = 'Collapsed'; $st = '' } else { $st = $(if ($svc.Status -eq 'Running') { 'On' } else { 'Off' }) }
        }
        if ($st) {
            $b.Visibility = 'Visible'
            if ($st -eq 'On') { $gl.Foreground = Br '#2F9BFF' } else { $gl.Foreground = Br '#F2F4F7' }
            $flip = $(if ($st -eq 'On') { 'off' } else { 'on' })
            $b.ToolTip = $(if ($known) { "Bluetooth: $st. Click to turn $flip, double-click for options" } else { "Bluetooth service: $st (switching is not available on this PC)" })
        }
        $rw = $ms.Radio['WiFi']
        $nb = $bar.FindName('NetBtn')
        $flip2 = $(if ($rw -eq 'On') { 'off' } else { 'on' })
        $nb.ToolTip = $(if ($rw) { "Wi-Fi: $rw. Click to turn $flip2, double-click for networks" } else { 'Double-click for networks' })
    } catch { Log "paint radios: $_" }
}

function global:Toggle-Radio([string]$btn) {
    $ms = $global:MS
    $kind = $(if ($btn -eq 'BtBtn') { 'Bluetooth' } else { 'WiFi' })
    $cur = $ms.Radio[$kind]
    if (-not $cur) { Log "toggle $kind : radio state unknown"; return }
    $new = $(if ($cur -eq 'On') { 'Off' } else { 'On' })
    $ms.Radio[$kind] = $new
    Paint-Radios; Update-Status; Flyout-Sync
    $ms.RadioBusy = $true
    Start-Async $global:RadioScript @('set', $kind, $new) { param($res, $ctx)
        $global:MS.RadioBusy = $false; Apply-Radios $res; Paint-Radios; Update-Status; Flyout-Sync; Flyout-Refill }
}

# single click = switch on/off, double click = options panel (the toggle waits one double-click interval)
function global:Radio-Click($btn) {
    $ms = $global:MS
    if (([DateTime]::UtcNow - $ms.FlyClosedAt).TotalMilliseconds -lt 350) { return }
    $t = $ms.ClickTimer; $nm = [string]$btn.Name
    if ($t.IsEnabled -and [string]$t.Tag -eq $nm) { $t.Stop(); Show-Flyout $btn $nm; return }
    if ($t.IsEnabled) { $t.Stop(); Toggle-Radio ([string]$t.Tag) }
    $t.Tag = $nm
    $t.Interval = [TimeSpan]::FromMilliseconds([double]$ms.Cfg.DoubleClickMs)
    $t.Start()
}


function global:Update-Status {
    $bar = $global:MS.Bar
    # Battery: green from 90%, yellow from 40%, red below 40%
    try {
        $ps = [System.Windows.Forms.SystemInformation]::PowerStatus
        $btn = $bar.FindName('BatBtn')
        if (($ps.BatteryChargeStatus -band [System.Windows.Forms.BatteryChargeStatus]::NoSystemBattery) -ne 0 -or $ps.BatteryLifePercent -gt 1) {
            $btn.Visibility = 'Collapsed'
        } else {
            $pct = [int][math]::Round($ps.BatteryLifePercent * 100)
            $chg = ($ps.PowerLineStatus -eq 'Online')
            $glyph = $(if ($chg) { [string][char]0xE83E } elseif ($pct -ge 100) { [string][char]0xE83F } else { [string][char](0xE850 + [math]::Min([math]::Floor($pct / 10), 9)) })
            $col = $(if ($pct -ge 90) { '#32D74B' } elseif ($pct -ge 40) { '#FFD60A' } else { '#FF453A' })
            $brush = Br $col
            $bg = $bar.FindName('BatGlyph'); $bt = $bar.FindName('BatText')
            $bg.Text = $glyph; $bg.Foreground = $brush
            $bt.Text = "$pct%"; $bt.Foreground = $brush
            $btn.ToolTip = $(if ($chg) { 'Plugged in / charging' } else { 'On battery' })
            $btn.Visibility = 'Visible'
        }
    } catch { Log "battery: $_" }
    # Network (real: first connected adapter that has a gateway)
    try {
        $kind = 'none'
        foreach ($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            if ($n.OperationalStatus -ne 'Up') { continue }
            if ($n.NetworkInterfaceType -eq 'Loopback' -or $n.NetworkInterfaceType -eq 'Tunnel') { continue }
            if ($n.Description -match 'virtual|vmware|hyper-v|vbox|bluetooth|pseudo') { continue }
            if ($n.GetIPProperties().GatewayAddresses.Count -eq 0) { continue }
            if ($n.NetworkInterfaceType -eq 'Wireless80211') { $kind = 'wifi'; break }
            if ($kind -eq 'none') { $kind = 'eth' }
        }
        $g = $bar.FindName('NetGlyph'); $t = $bar.FindName('NetText')
        $rw = $global:MS.Radio['WiFi']
        if ($rw -eq 'Off' -and $kind -ne 'eth') { $g.Text = [string][char]0xE701; $t.Text = 'Off'; $g.Opacity = 0.45 }
        elseif ($kind -eq 'wifi') { $g.Text = [string][char]0xE701; $t.Text = 'Wi-Fi'; $g.Opacity = 1 }
        elseif ($kind -eq 'eth') { $g.Text = [string][char]0xE839; $t.Text = 'Ethernet'; $g.Opacity = 1 }
        else { $g.Text = [string][char]0xE701; $t.Text = 'Offline'; $g.Opacity = 0.45 }
    } catch { Log "network: $_" }
    Refresh-Radios
    Paint-Radios
    Update-Volume
}


function global:Update-Volume {
    $bar = $global:MS.Bar
    try {
        $v = [int][math]::Round([Vol]::Get() * 100); $m = [Vol]::GetMute()
        $bar.FindName('VolGlyph').Text = $(if ($m -or $v -eq 0) { [string][char]0xE74F } else { [string][char]0xE767 })
        $bar.FindName('VolText').Text = $(if ($m) { 'Muted' } else { "$v%" })
    } catch { $bar.FindName('VolText').Text = 'n/a' }
}



# ---------------------------------------------------------------- Bluetooth / Wi-Fi options panel (no Settings window is opened)
function global:New-FlyNote([string]$text) {
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = $text; $tb.Foreground = Br '#99FFFFFF'; $tb.FontSize = 12.5; $tb.TextWrapping = 'Wrap'
    $tb.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe UI'
    $tb.Margin = New-Object System.Windows.Thickness 10, 8, 10, 8
    return $tb
}

function global:New-FlyRow([string]$glyph, [string]$text, [string]$sub, $glyphBrush, $tag, [bool]$bold = $false) {
    $row = New-Object System.Windows.Controls.Border
    $row.CornerRadius = New-Object System.Windows.CornerRadius 8
    $row.Padding = New-Object System.Windows.Thickness 8, 7, 8, 7
    $row.Background = Br '#00000000'
    $g = New-Object System.Windows.Controls.Grid
    foreach ($kind in 1, 2, 3) {
        $c = New-Object System.Windows.Controls.ColumnDefinition
        if ($kind -eq 1) { $c.Width = [System.Windows.GridLength]::new(28) }
        elseif ($kind -eq 2) { $c.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star) }
        else { $c.Width = [System.Windows.GridLength]::Auto }
        [void]$g.ColumnDefinitions.Add($c)
    }
    $tg = New-Object System.Windows.Controls.TextBlock
    $tg.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe MDL2 Assets'; $tg.Text = $glyph; $tg.FontSize = 14
    $tg.Foreground = $glyphBrush; $tg.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($tg, 0); [void]$g.Children.Add($tg)
    $tt = New-Object System.Windows.Controls.TextBlock
    $tt.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe UI'; $tt.Text = $text; $tt.FontSize = 13
    $tt.Foreground = Br '#F2F4F7'; $tt.VerticalAlignment = 'Center'; $tt.TextTrimming = 'CharacterEllipsis'
    if ($bold) { $tt.FontWeight = 'SemiBold' }
    [System.Windows.Controls.Grid]::SetColumn($tt, 1); [void]$g.Children.Add($tt)
    if ($sub) {
        $ts = New-Object System.Windows.Controls.TextBlock
        $ts.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe UI'; $ts.Text = $sub; $ts.FontSize = 11.5
        $ts.Foreground = Br '#99FFFFFF'; $ts.VerticalAlignment = 'Center'; $ts.Margin = New-Object System.Windows.Thickness 10, 0, 0, 0
        [System.Windows.Controls.Grid]::SetColumn($ts, 2); [void]$g.Children.Add($ts)
    }
    $row.Child = $g
    if ($tag) {
        $row.Tag = $tag; $row.Cursor = [System.Windows.Input.Cursors]::Hand
        $row.Add_MouseEnter({ param($s, $e) $s.Background = Br '#22FFFFFF' })
        $row.Add_MouseLeave({ param($s, $e) $s.Background = Br '#00000000' })
        $row.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; Fly-Act $s.Tag })
    }
    return $row
}

function global:Fly-Act($t) {
    switch ([string]$t.Act) {
        'bt-file'  { try { Start-Process -FilePath "$env:SystemRoot\System32\fsquirt.exe" } catch { Log "fsquirt: $_" }; Close-Flyout }
        'net-join' { Net-Join $t.Net }
        'net-leave' { Net-Leave }
    }
}

function global:Set-FlyStatus([string]$text) {
    $s = $global:MS.FlyStatus
    if (-not $s) { return }
    $s.Text = $text
    $s.Visibility = $(if ($text) { 'Visible' } else { 'Collapsed' })
}

function global:Set-Switch([bool]$on) {
    $ms = $global:MS
    if (-not $ms.FlySwitch) { return }
    $ms.FlySwitch.Background = $(if ($on) { Br '#0A84FF' } else { Br '#55FFFFFF' })
    $ms.FlyKnob.HorizontalAlignment = $(if ($on) { 'Right' } else { 'Left' })
}

function global:Flyout-Sync {
    $ms = $global:MS
    if (-not $ms.Flyout) { return }
    $kind = $(if ($ms.FlyKind -eq 'BtBtn') { 'Bluetooth' } else { 'WiFi' })
    Set-Switch ($ms.Radio[$kind] -eq 'On')
}

function global:Flyout-Refill {
    $ms = $global:MS
    if (-not $ms.Flyout) { return }
    if ($ms.FlyKind -eq 'BtBtn') { Fill-Bt } else { Fill-Net }
}

function global:Fill-Bt {
    $ms = $global:MS
    if (-not $ms.Flyout -or $ms.FlyKind -ne 'BtBtn') { return }
    $list = $ms.FlyList; $list.Children.Clear()
    if ($ms.Radio['Bluetooth'] -eq 'Off') { [void]$list.Children.Add((New-FlyNote 'Bluetooth is turned off.')); return }
    [void]$list.Children.Add((New-FlyNote 'Looking for paired devices...'))
    Start-Async $global:BtDevScript @() { param($res, $ctx) Show-BtDevices $res }
}

function global:Show-BtDevices($res) {
    $ms = $global:MS
    if (-not $ms.Flyout -or $ms.FlyKind -ne 'BtBtn') { return }
    $list = $ms.FlyList; $list.Children.Clear()
    $devs = @($res)
    if ($devs.Count -eq 0) { [void]$list.Children.Add((New-FlyNote 'No paired devices found.')); return }
    foreach ($d in $devs) {
        $on = [bool]$d.Connected
        $gb = $(if ($on) { Br '#2F9BFF' } else { Br '#B3FFFFFF' })
        [void]$list.Children.Add((New-FlyRow ([string][char]0xE702) ([string]$d.Name) $(if ($on) { 'Connected' } else { 'Paired' }) $gb $null $on))
    }
}

function global:Fill-Net {
    $ms = $global:MS
    if (-not $ms.Flyout -or $ms.FlyKind -ne 'NetBtn') { return }
    $list = $ms.FlyList; $list.Children.Clear(); $ms.PwdRow = $null
    if ($ms.Radio['WiFi'] -eq 'Off') { [void]$list.Children.Add((New-FlyNote 'Wi-Fi is turned off.')); return }
    [void]$list.Children.Add((New-FlyNote 'Looking for networks...'))
    Start-Async $global:WifiScanScript @() { param($res, $ctx) Show-Nets $res }
}

function global:Show-Nets($res) {
    $ms = $global:MS
    if (-not $ms.Flyout -or $ms.FlyKind -ne 'NetBtn') { return }
    $list = $ms.FlyList; $list.Children.Clear(); $ms.PwdRow = $null
    $nets = @($res)
    if ($nets.Count -eq 0) { [void]$list.Children.Add((New-FlyNote 'No networks found.')); return }
    $n = 0; $cur = $null
    foreach ($net in $nets) {
        if ($n -ge 9) { break }
        $n++
        $sub = $(if ($net.Connected) { 'Connected' } elseif ($net.Known) { 'Saved' } elseif ($net.Secured) { 'Secured' } else { 'Open' })
        $row = New-FlyRow ([string][char]0xE701) ([string]$net.Name) $sub (Br '#F2F4F7') @{ Act = 'net-join'; Net = $net } ([bool]$net.Connected)
        try { $row.Child.Children[0].Opacity = [math]::Max(0.35, [math]::Min(1.0, 0.35 + 0.65 * ([double]$net.Signal / 100))) } catch { }
        [void]$list.Children.Add($row)
        if ($net.Connected) { $cur = $net }
    }
    if ($cur) { [void]$list.Children.Add((New-FlyRow ([string][char]0xE711) ('Disconnect from ' + [string]$cur.Name) '' (Br '#B3FFFFFF') @{ Act = 'net-leave' })) }
}

function global:Net-Join($net) {
    if ($net.Connected) { return }
    if ($net.Known -or -not $net.Secured) { Connect-Wifi $net ''; return }
    if ([string]$net.Auth -match 'Enterprise|802\.1X') { Set-FlyStatus 'Enterprise networks must be joined once from Windows Wi-Fi settings.'; return }
    Show-PwdRow $net
}

function global:Show-PwdRow($net) {
    $ms = $global:MS; $list = $ms.FlyList
    if ($ms.PwdRow) { $list.Children.Remove($ms.PwdRow); $ms.PwdRow = $null }
    $at = -1
    for ($i = 0; $i -lt $list.Children.Count; $i++) {
        $c = $list.Children[$i]
        if ($c.Tag -is [hashtable] -and $c.Tag.Net -and $c.Tag.Net.Name -eq $net.Name) { $at = $i; break }
    }
    if ($at -lt 0) { return }
    $bd = New-Object System.Windows.Controls.Border
    $bd.Padding = New-Object System.Windows.Thickness 8, 2, 8, 8
    $dp = New-Object System.Windows.Controls.DockPanel
    $join = New-Object System.Windows.Controls.Border
    $join.Background = Br '#0A84FF'; $join.CornerRadius = New-Object System.Windows.CornerRadius 6
    $join.Padding = New-Object System.Windows.Thickness 12, 0, 12, 0; $join.Cursor = [System.Windows.Input.Cursors]::Hand
    $jt = New-Object System.Windows.Controls.TextBlock
    $jt.Text = 'Join'; $jt.Foreground = Br '#FFFFFF'; $jt.FontSize = 12.5; $jt.VerticalAlignment = 'Center'
    $jt.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe UI'
    $join.Child = $jt
    [System.Windows.Controls.DockPanel]::SetDock($join, 'Right')
    $pb = New-Object System.Windows.Controls.PasswordBox
    $pb.Height = 28; $pb.Margin = New-Object System.Windows.Thickness 0, 0, 8, 0
    $pb.Background = Br '#2A2F3A'; $pb.Foreground = Br '#F2F4F7'; $pb.BorderBrush = Br '#33FFFFFF'; $pb.CaretBrush = Br '#F2F4F7'
    $pb.VerticalContentAlignment = 'Center'; $pb.Padding = New-Object System.Windows.Thickness 6, 0, 6, 0
    $pb.Tag = $net; $join.Tag = $pb
    $join.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; $p = $s.Tag; Connect-Wifi $p.Tag $p.Password })
    $pb.Add_KeyDown({ param($s, $e) if ([string]$e.Key -eq 'Return') { $e.Handled = $true; Connect-Wifi $s.Tag $s.Password } })
    [void]$dp.Children.Add($join); [void]$dp.Children.Add($pb)
    $bd.Child = $dp
    $list.Children.Insert($at + 1, $bd)
    $ms.PwdRow = $bd
    [void]$pb.Focus()
}

function global:Connect-Wifi($net, [string]$pass) {
    Set-FlyStatus ('Connecting to ' + [string]$net.Name + '...')
    Start-Async $global:WifiConnScript @([string]$net.Name, [string]$net.Auth, $pass, [bool]$net.Known) { param($res, $ctx)
        Invoke-Later 2500 { Refresh-Radios; Update-Status
            if ($global:MS.Flyout -and $global:MS.FlyKind -eq 'NetBtn') { Set-FlyStatus ''; Fill-Net } } }
}

function global:Net-Leave {
    Start-Async 'netsh wlan disconnect | Out-Null' @() { param($res, $ctx)
        Invoke-Later 1200 { Update-Status; if ($global:MS.Flyout -and $global:MS.FlyKind -eq 'NetBtn') { Fill-Net } } }
}

function global:Close-Flyout {
    $ms = $global:MS
    $f = $ms.Flyout
    if (-not $f) { return }
    $ms.Flyout = $null; $ms.FlyKind = ''; $ms.FlySwitch = $null; $ms.FlyStatus = $null; $ms.PwdRow = $null
    $ms.FlyClosedAt = [DateTime]::UtcNow
    try { $f.Close() } catch { }
}

function global:Show-Flyout($anchor, [string]$kind) {
    $ms = $global:MS
    if ($ms.Flyout) { $was = $ms.FlyKind; Close-Flyout; if ($was -eq $kind) { return } }
    try {
        $w = [System.Windows.Markup.XamlReader]::Parse($global:XamlFlyout)
        $ms.Flyout = $w; $ms.FlyKind = $kind
        $ms.FlyList = $w.FindName('FList'); $ms.FlyStatus = $w.FindName('FStatus')
        $ms.FlySwitch = $w.FindName('FSwitch'); $ms.FlyKnob = $w.FindName('FKnob')
        $foot = $w.FindName('FFoot')
        $w.FindName('FTitle').Text = $(if ($kind -eq 'BtBtn') { 'Bluetooth' } else { 'Wi-Fi' })
        $ms.FlySwitch.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; Toggle-Radio $global:MS.FlyKind })
        if ($kind -eq 'BtBtn') {
            [void]$foot.Children.Add((New-FlyRow ([string][char]0xE8AD) 'Send or receive a file...' '' (Br '#B3FFFFFF') @{ Act = 'bt-file' }))
        }
        $w.Add_PreviewKeyDown({ param($s, $e) if ([string]$e.Key -eq 'Escape') { $e.Handled = $true; Close-Flyout } })
        $w.Add_Deactivated({ Close-Flyout })
        Flyout-Sync
        $sc = [double]$ms.Scale
        $p = $anchor.PointToScreen((New-Object System.Windows.Point 0, 0))
        $right = $p.X / $sc + $anchor.ActualWidth
        $bottom = $p.Y / $sc + $anchor.ActualHeight
        $w.Left = [math]::Max(4, [math]::Min([double]$ms.ScreenW - 328, $right - 324 + 16))
        $w.Top = $bottom - 8
        $w.Show(); [void]$w.Activate()
        Flyout-Refill
    } catch { Log "flyout: $_"; Close-Flyout }
}

# a click anywhere outside the open panel closes it (the bars never take focus, so Deactivated alone is not enough)
function global:Watch-Flyout {
    $ms = $global:MS
    $dn = (([W]::GetAsyncKeyState(1) -band 0x8000) -ne 0)
    if ($ms.Flyout -and $dn -and -not $ms.LDown) {
        $pt = New-Object NPoint; [void][W]::GetCursorPos([ref]$pt)
        $x = $pt.X / $ms.Scale; $y = $pt.Y / $ms.Scale
        $f = $ms.Flyout
        if ($x -lt ($f.Left + 12) -or $x -gt ($f.Left + $f.ActualWidth - 12) -or $y -lt ($f.Top + 12) -or $y -gt ($f.Top + $f.ActualHeight - 12)) { Close-Flyout }
    }
    $ms.LDown = $dn
}


function global:Get-LaunchItems {
    $wsh = New-Object -ComObject WScript.Shell
    $apps = @{}
    $roots = @("$env:ProgramData\Microsoft\Windows\Start Menu\Programs", "$env:APPDATA\Microsoft\Windows\Start Menu\Programs")
    foreach ($r in $roots) {
        if (-not (Test-Path -LiteralPath $r)) { continue }
        foreach ($f in (Get-ChildItem -LiteralPath $r -Recurse -Filter '*.lnk' -ErrorAction SilentlyContinue)) {
            $name = $f.BaseName
            if ($name -match 'uninstall|readme|release notes|license|documentation') { continue }
            $lk = $name.ToLower()
            if ($apps.ContainsKey($lk)) { continue }
            $target = ''; $iconFile = ''; $iconIdx = 0
            try {
                $s = $wsh.CreateShortcut($f.FullName)
                $target = [Environment]::ExpandEnvironmentVariables([string]$s.TargetPath)
                $il = [string]$s.IconLocation
                if ($il) {
                    if ($il -match ',\s*(-?\d+)$') { $iconIdx = [int]$Matches[1] }
                    $iconFile = [Environment]::ExpandEnvironmentVariables(($il -replace ',\s*-?\d+$', ''))
                }
            } catch { }
            if (-not $iconFile -or -not (Test-Path -LiteralPath $iconFile)) { $iconFile = $target; $iconIdx = 0 }
            if (-not $iconFile -or -not (Test-Path -LiteralPath $iconFile)) { $iconFile = $f.FullName }
            $exe = $(if ($target -match '\.exe$' -and (Test-Path -LiteralPath $target)) { $target } else { '' })
            $apps[$lk] = @{ Name = $name; Lnk = $f.FullName; IconFile = $iconFile; IconIdx = $iconIdx; Exe = $exe; AppId = '' }
        }
    }
    try {
        foreach ($u in (Get-StartApps -ErrorAction SilentlyContinue)) {
            if ($u.AppID -notmatch '!') { continue }
            $lk = $u.Name.ToLower()
            if ($apps.ContainsKey($lk)) { continue }
            $apps[$lk] = @{ Name = $u.Name; Lnk = ''; IconFile = ''; IconIdx = 0; Exe = ''; AppId = $u.AppID }
        }
    } catch { Log "Get-StartApps: $_" }
    return ($apps.Values | Sort-Object { $_.Name })
}

function global:Launch-App($a, [bool]$forceNew) {
    Hide-Launchpad
    try {
        if ($a.AppId) { Start-Process -FilePath 'explorer.exe' -ArgumentList "shell:AppsFolder\$($a.AppId)"; return }
        if ($a.Exe -and -not $forceNew) {
            $k = $a.Exe.ToLower()
            if ($global:MS.Running.ContainsKey($k)) { Activate-Hwnd $global:MS.Running[$k].Hwnd; return }
        }
        $psi = New-Object System.Diagnostics.ProcessStartInfo $a.Lnk
        $psi.UseShellExecute = $true
        [void][System.Diagnostics.Process]::Start($psi)
    } catch { Log "launch $($a.Name): $_" }
}

function global:Parse-Hotkey([string]$s) {
    $mod = 0x4000; $vk = 0
    foreach ($part in ($s -split '\+')) {
        $p = $part.Trim().ToLower()
        switch ($p) {
            'alt' { $mod = $mod -bor 1 } 'ctrl' { $mod = $mod -bor 2 } 'control' { $mod = $mod -bor 2 }
            'shift' { $mod = $mod -bor 4 } 'win' { $mod = $mod -bor 8 }
            'space' { $vk = 0x20 }
            default {
                if ($p -match '^f(\d+)$') { $vk = 0x6F + [int]$Matches[1] }
                elseif ($p.Length -eq 1) { $vk = [int][char]$p.ToUpper() }
            }
        }
    }
    return @{ Mod = [uint32]$mod; Vk = [uint32]$vk }
}

# ---------------------------------------------------------------- XAML
$XamlStyles = @'
<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <Style TargetType="ContextMenu">
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ContextMenu">
          <Border Background="#F4181B22" BorderBrush="#33FFFFFF" BorderThickness="1" CornerRadius="10" Padding="4">
            <StackPanel IsItemsHost="True"/>
          </Border>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
    <Setter Property="HasDropShadow" Value="False"/>
  </Style>
  <Style TargetType="MenuItem">
    <Setter Property="Foreground" Value="#F2F4F7"/>
    <Setter Property="FontFamily" Value="Segoe UI"/>
    <Setter Property="FontSize" Value="12.5"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="MenuItem">
          <Border x:Name="Bd" Background="Transparent" CornerRadius="6" Padding="12,6" MinWidth="180">
            <ContentPresenter ContentSource="Header" RecognizesAccessKey="True"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="#2EFFFFFF"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="#8A94A3"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style TargetType="Separator">
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Separator"><Rectangle Height="1" Fill="#1FFFFFFF" Margin="8,4"/></ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style TargetType="ToolTip">
    <Setter Property="Foreground" Value="#F2F4F7"/>
    <Setter Property="FontFamily" Value="Segoe UI"/>
    <Setter Property="FontSize" Value="12"/>
    <Setter Property="HasDropShadow" Value="False"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ToolTip">
          <Border Background="#F2181B22" BorderBrush="#33FFFFFF" BorderThickness="1" CornerRadius="7" Padding="9,4"><ContentPresenter/></Border>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
</ResourceDictionary>
'@


$XamlBar = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="__AT__" Background="Transparent" ShowInTaskbar="False" Topmost="True"
        ResizeMode="NoResize" ShowActivated="False" Focusable="False" Title="MacShell Bar" SnapsToDevicePixels="True" UseLayoutRounding="True">
  <Border Background="__BARBG__" BorderBrush="#1AFFFFFF" BorderThickness="0,0,0,1">
    <DockPanel LastChildFill="False" Margin="8,0,8,0">
      <StackPanel DockPanel.Dock="Left" Orientation="Horizontal" VerticalAlignment="Center">
        <Border x:Name="StartBtn" Tag="btn" Height="22" Padding="8,0" CornerRadius="5" Background="Transparent" Cursor="Hand" ToolTip="Start">
          <Path Fill="#F2F4F7" Width="11" Height="11" Stretch="Uniform" VerticalAlignment="Center" Data="M0,0 H9 V9 H0 Z M10,0 H19 V9 H10 Z M0,10 H9 V19 H0 Z M10,10 H19 V19 H10 Z"/>
        </Border>
        <Border x:Name="AppBtn" Tag="btn" Height="22" Padding="8,0" CornerRadius="5" Background="Transparent" Cursor="Hand" ToolTip="MacShell menu">
          <TextBlock x:Name="AppName" FontFamily="Segoe UI" FontSize="12.5" FontWeight="SemiBold" Foreground="#F2F4F7" VerticalAlignment="Center" Text="Desktop"/>
        </Border>
      </StackPanel>
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
        <Border x:Name="TrayBtn" Tag="btn" Height="22" Padding="8,0" CornerRadius="5" Background="Transparent" Cursor="Hand" ToolTip="Show hidden tray icons">
          <TextBlock FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="#F2F4F7" VerticalAlignment="Center" Text="&#xE70E;"/>
        </Border>
        <Border x:Name="BtBtn" Tag="btn" Height="22" Padding="8,0" CornerRadius="5" Background="Transparent" Cursor="Hand">
          <TextBlock x:Name="BtGlyph" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="#F2F4F7" VerticalAlignment="Center" Text="&#xE702;"/>
        </Border>
        <Border x:Name="NetBtn" Tag="btn" Height="22" Padding="8,0" CornerRadius="5" Background="Transparent" Cursor="Hand">
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock x:Name="NetGlyph" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="#F2F4F7" VerticalAlignment="Center" Text="&#xE701;"/>
            <TextBlock x:Name="NetText" Margin="6,0,0,0" FontFamily="Segoe UI" FontSize="12" Foreground="#F2F4F7" VerticalAlignment="Center"/>
          </StackPanel>
        </Border>
        <Border x:Name="VolBtn" Tag="btn" Height="22" Padding="8,0" CornerRadius="5" Background="Transparent" Cursor="Hand">
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock x:Name="VolGlyph" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="#F2F4F7" VerticalAlignment="Center" Text="&#xE767;"/>
            <TextBlock x:Name="VolText" Margin="6,0,0,0" FontFamily="Segoe UI" FontSize="12" Foreground="#F2F4F7" VerticalAlignment="Center"/>
          </StackPanel>
        </Border>
        <Border x:Name="BatBtn" Tag="btn" Height="22" Padding="8,0" CornerRadius="5" Background="Transparent" Cursor="Hand" Visibility="Collapsed">
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock x:Name="BatGlyph" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="#F2F4F7" VerticalAlignment="Center" Text="&#xE83F;"/>
            <TextBlock x:Name="BatText" Margin="6,0,0,0" FontFamily="Segoe UI" FontSize="12" Foreground="#F2F4F7" VerticalAlignment="Center"/>
          </StackPanel>
        </Border>
        <Rectangle Width="1" Height="12" Fill="#26FFFFFF" Margin="6,0,2,0" VerticalAlignment="Center"/>
        <Border x:Name="ClockBtn" Tag="btn" Height="22" Padding="8,0" CornerRadius="5" Background="Transparent" Cursor="Hand" ToolTip="Calendar">
          <TextBlock x:Name="ClockText" FontFamily="Segoe UI" FontSize="12.5" Foreground="#F2F4F7" VerticalAlignment="Center"/>
        </Border>
      </StackPanel>
    </DockPanel>
  </Border>
</Window>
'@


$XamlDock = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ShowInTaskbar="False" Topmost="True"
        ResizeMode="NoResize" ShowActivated="False" Focusable="False" Title="MacShell Dock" SnapsToDevicePixels="True">
  <Grid x:Name="DockRoot">
    <Canvas x:Name="DockCanvas">
      <Border x:Name="PillRing" Visibility="Collapsed" CornerRadius="22" BorderBrush="#33000000" BorderThickness="1" IsHitTestVisible="False"/>
      <Border x:Name="Pill" Height="56" CornerRadius="21" BorderThickness="1">
        <Border.Background>
          <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
            <GradientStop Color="#1EFFFFFF" Offset="0"/>
            <GradientStop Color="#06FFFFFF" Offset="0.5"/>
            <GradientStop Color="#0F000000" Offset="1"/>
          </LinearGradientBrush>
        </Border.Background>
        <Border.BorderBrush>
          <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
            <GradientStop Color="#66FFFFFF" Offset="0"/>
            <GradientStop Color="#1FFFFFFF" Offset="0.5"/>
            <GradientStop Color="#14FFFFFF" Offset="1"/>
          </LinearGradientBrush>
        </Border.BorderBrush>
        <Border x:Name="Shine" VerticalAlignment="Top" Height="18" Margin="2,1,2,0" CornerRadius="19,19,0,0" IsHitTestVisible="False">
          <Border.Background>
            <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
              <GradientStop Color="#22FFFFFF" Offset="0"/>
              <GradientStop Color="#00FFFFFF" Offset="1"/>
            </LinearGradientBrush>
          </Border.Background>
        </Border>
      </Border>
      <Border x:Name="Tip" Visibility="Collapsed" CornerRadius="7" Background="#EB15181E" BorderBrush="#2EFFFFFF" BorderThickness="1" Padding="9,3" IsHitTestVisible="False">
        <TextBlock x:Name="TipText" FontFamily="Segoe UI" FontSize="12" Foreground="#F2F4F7"/>
      </Border>
    </Canvas>
  </Grid>
</Window>
'@


$XamlGlass = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="False" Background="Transparent" ShowInTaskbar="False" Topmost="True"
        ResizeMode="NoResize" ShowActivated="False" Focusable="False" Title="MacShell Glass"><Grid/></Window>
'@

$XamlLaunchpad = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="__AT__" Background="Transparent" ShowInTaskbar="False" Topmost="True"
        ResizeMode="NoResize" Title="MacShell Launchpad" SnapsToDevicePixels="True">
  <Grid x:Name="LRoot" Background="__RBG__">
    <Grid x:Name="LContent" RenderTransformOrigin="0.5,0.5">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
      <Border x:Name="SearchBorder" Grid.Row="0" HorizontalAlignment="Center" Margin="0,52,0,0" Width="300" Height="34" CornerRadius="10" Background="#1AFFFFFF" BorderBrush="#26FFFFFF" BorderThickness="1">
        <Grid>
          <TextBlock FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="#B3FFFFFF" Margin="12,0,0,0" VerticalAlignment="Center" HorizontalAlignment="Left" Text="&#xE721;"/>
          <TextBlock x:Name="SearchHint" Text="Search" FontFamily="Segoe UI" FontSize="13.5" Foreground="#80FFFFFF" Margin="34,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <TextBox x:Name="SearchBox" Background="Transparent" BorderThickness="0" Foreground="#F2F4F7" CaretBrush="#F2F4F7" FontFamily="Segoe UI" FontSize="13.5" Padding="30,0,10,0" VerticalContentAlignment="Center"/>
        </Grid>
      </Border>
      <Grid Grid.Row="1" VerticalAlignment="Center" HorizontalAlignment="Center">
        <WrapPanel x:Name="TilePanel"/>
      </Grid>
      <StackPanel x:Name="Dots" Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,0,0,34" Height="10"/>
    </Grid>
  </Grid>
</Window>
'@

$XamlStartTile = '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Background="#2370D4" BorderBrush="#26FFFFFF" BorderThickness="1" Cursor="Hand"><Viewbox Margin="11"><Path Fill="White" Data="M0,0 H9 V9 H0 Z M10,0 H19 V9 H10 Z M0,10 H9 V19 H0 Z M10,10 H19 V19 H10 Z"/></Viewbox></Border>'
$XamlLpTile = '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Background="#2A2F3A" BorderBrush="#2EFFFFFF" BorderThickness="1" Cursor="Hand"><Viewbox Margin="10"><UniformGrid Rows="3" Columns="3" Width="30" Height="30"><Ellipse Fill="#F2F4F7" Margin="3.5"/><Ellipse Fill="#F2F4F7" Margin="3.5"/><Ellipse Fill="#F2F4F7" Margin="3.5"/><Ellipse Fill="#F2F4F7" Margin="3.5"/><Ellipse Fill="#F2F4F7" Margin="3.5"/><Ellipse Fill="#F2F4F7" Margin="3.5"/><Ellipse Fill="#F2F4F7" Margin="3.5"/><Ellipse Fill="#F2F4F7" Margin="3.5"/><Ellipse Fill="#F2F4F7" Margin="3.5"/></UniformGrid></Viewbox></Border>'


$global:XamlGhost = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ShowInTaskbar="False" Topmost="True"
        ResizeMode="NoResize" ShowActivated="False" Focusable="False" IsHitTestVisible="False" Width="64" Height="64" Title="MacShell Drag">
  <Grid x:Name="GhostRoot" Opacity="0.94"/>
</Window>
'@

$global:XamlFlyout = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ShowInTaskbar="False" Topmost="True"
        ResizeMode="NoResize" SizeToContent="Height" Width="324" Title="MacShell Panel" SnapsToDevicePixels="True" UseLayoutRounding="True">
  <Border Margin="12" CornerRadius="14" Background="#F21C1F27" BorderBrush="#33FFFFFF" BorderThickness="1" Padding="10">
    <Border.Effect><DropShadowEffect BlurRadius="22" ShadowDepth="5" Direction="270" Opacity="0.5" Color="Black"/></Border.Effect>
    <StackPanel>
      <Grid Margin="6,2,6,8">
        <TextBlock x:Name="FTitle" FontFamily="Segoe UI" FontSize="14" FontWeight="SemiBold" Foreground="#F2F4F7" VerticalAlignment="Center"/>
        <Border x:Name="FSwitch" HorizontalAlignment="Right" Width="40" Height="24" CornerRadius="12" Background="#55FFFFFF" Cursor="Hand">
          <Ellipse x:Name="FKnob" Width="20" Height="20" Fill="White" HorizontalAlignment="Left" Margin="2,0,2,0"/>
        </Border>
      </Grid>
      <Rectangle Height="1" Fill="#1FFFFFFF" Margin="4,0,4,4"/>
      <StackPanel x:Name="FList"/>
      <TextBlock x:Name="FStatus" Visibility="Collapsed" TextWrapping="Wrap" FontFamily="Segoe UI" FontSize="12" Foreground="#B3FFFFFF" Margin="10,4,10,6"/>
      <StackPanel x:Name="FFoot"/>
    </StackPanel>
  </Border>
</Window>
'@

$global:XamlSettings = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="MacShell Settings" Width="480" SizeToContent="Height" ResizeMode="NoResize" WindowStartupLocation="CenterScreen"
        Background="#1C1F27" Foreground="#F2F4F7" FontFamily="Segoe UI" FontSize="13" Topmost="True">
  <StackPanel Margin="20">
    <TextBlock Text="MacShell Settings" FontSize="19" FontWeight="SemiBold" Margin="0,0,0,10"/>
    <CheckBox x:Name="ChkTb" Content="Hide the Windows taskbar while MacShell runs" Foreground="#F2F4F7" Margin="0,4"/>
    <CheckBox x:Name="ChkBar" Content="Auto-hide the menu bar (top edge)" Foreground="#F2F4F7" Margin="0,4"/>
    <CheckBox x:Name="ChkDock" Content="Auto-hide the Dock (bottom edge)" Foreground="#F2F4F7" Margin="0,4"/>
    <CheckBox x:Name="ChkStart" Content="Start MacShell when I sign in to Windows" Foreground="#F2F4F7" Margin="0,4"/>
    <DockPanel Margin="0,10,0,0"><TextBlock x:Name="LblReveal" DockPanel.Dock="Right" Width="70" TextAlignment="Right"/><TextBlock Text="Reveal delay" Width="140"/><Slider x:Name="SldReveal" Minimum="0" Maximum="1000" TickFrequency="25" IsSnapToTickEnabled="True"/></DockPanel>
    <DockPanel Margin="0,8,0,0"><TextBlock x:Name="LblHide" DockPanel.Dock="Right" Width="70" TextAlignment="Right"/><TextBlock Text="Hide delay" Width="140"/><Slider x:Name="SldHide" Minimum="50" Maximum="2000" TickFrequency="50" IsSnapToTickEnabled="True"/></DockPanel>
    <CheckBox x:Name="ChkAutoIcon" Content="Automatic icon size (follows screen height)" Foreground="#F2F4F7" Margin="0,10,0,0"/>
    <DockPanel Margin="0,6,0,0"><TextBlock x:Name="LblIcon" DockPanel.Dock="Right" Width="70" TextAlignment="Right"/><TextBlock Text="Dock icon size" Width="140"/><Slider x:Name="SldIcon" Minimum="28" Maximum="56" TickFrequency="2" IsSnapToTickEnabled="True"/></DockPanel>
    <DockPanel Margin="0,8,0,0"><TextBlock x:Name="LblZoom" DockPanel.Dock="Right" Width="70" TextAlignment="Right"/><TextBlock Text="Magnification" Width="140"/><Slider x:Name="SldZoom" Minimum="1" Maximum="1.5" TickFrequency="0.05" IsSnapToTickEnabled="True"/></DockPanel>
    <DockPanel Margin="0,8,0,0"><TextBlock x:Name="LblAnim" DockPanel.Dock="Right" Width="70" TextAlignment="Right"/><TextBlock Text="Animation speed" Width="140"/><Slider x:Name="SldAnim" Minimum="0.5" Maximum="2" TickFrequency="0.25" IsSnapToTickEnabled="True"/></DockPanel>
    <DockPanel Margin="0,8,0,0"><TextBlock x:Name="LblTint" DockPanel.Dock="Right" Width="70" TextAlignment="Right"/><TextBlock Text="Dock glass opacity" Width="140"/><Slider x:Name="SldTint" Minimum="0" Maximum="255" TickFrequency="5" IsSnapToTickEnabled="True"/></DockPanel>
    <DockPanel Margin="0,8,0,0"><TextBlock Text="Glass type (needs restart)" Width="170" VerticalAlignment="Center"/><ComboBox x:Name="CmbGlass"><ComboBoxItem Content="acrylic"/><ComboBoxItem Content="blur"/><ComboBoxItem Content="off"/></ComboBox></DockPanel>
    <TextBlock Text="Pinned apps" Margin="0,12,0,4"/>
    <ListBox x:Name="LstPins" Height="100"/>
    <Button x:Name="BtnUnpin" Content="Remove selected pin" Margin="0,6,0,0" HorizontalAlignment="Left" Padding="10,3"/>
    <TextBlock Text="Multi-monitor: MacShell uses the primary monitor only." Foreground="#99FFFFFF" Margin="0,10,0,0" TextWrapping="Wrap"/>
    <TextBlock x:Name="LblNote" Foreground="#FFD60A" Margin="0,6,0,0" TextWrapping="Wrap"/>
    <WrapPanel Margin="0,12,0,0">
      <Button x:Name="BtnApply" Content="Apply" Padding="14,4" Margin="0,0,8,6"/>
      <Button x:Name="BtnTb" Content="Restore Windows taskbar now" Padding="10,4" Margin="0,0,8,6"/>
      <Button x:Name="BtnRestart" Content="Restart MacShell" Padding="10,4" Margin="0,0,8,6"/>
      <Button x:Name="BtnQuit" Content="Quit MacShell" Padding="10,4" Margin="0,0,8,6"/>
    </WrapPanel>
  </StackPanel>
</Window>
'@


# ---------------------------------------------------------------- dock
function global:Build-Dock {
    $ms = $global:MS
    $c = $ms.DockCanvas
    $first = ($ms.Items.Count -eq 0)
    $prev = @{}
    foreach ($it in $ms.Items) {
        $prev[[string]$it.Key] = [double]$it.Cur
        if ($it.El) { $c.Children.Remove($it.El) }
        if ($it.Dot) { $c.Children.Remove($it.Dot) }
    }
    $ms.Items.Clear()
    $ms.EndOff = 0.0
    $base = [double]$ms.Base
    foreach ($it in (Get-DockModel)) {
        $k = [string]$it.Key
        if ($ms.PopKey -and $k -eq $ms.PopKey) { $it.Cur = $base }
        elseif ($first) { $it.Cur = $(if ($it.Kind -eq 'sep') { 1.0 } else { $base }) }
        elseif ($prev.ContainsKey($k)) { $it.Cur = $prev[$k] }
        else { $it.Cur = $(if ($it.Kind -eq 'sep') { 1.0 } else { 0.0 }) }
        $it.Off = 0.0; $it.Hidden = $false; $it.CX = 0.0; $it.BounceStart = $null
        $el = $null
        switch ($it.Kind) {
            'start'     { $el = [System.Windows.Markup.XamlReader]::Parse($XamlStartTile) }
            'launchpad' { $el = [System.Windows.Markup.XamlReader]::Parse($XamlLpTile) }
            'sep'       { $el = New-Object System.Windows.Shapes.Rectangle; $el.Fill = Br '#55A0A8B4'; $el.IsHitTestVisible = $false }
            'app'       {
                $src = Get-Icon $it.Path 0
                if (-not $src -and $ms.Running.ContainsKey($k)) { $src = Get-WinIcon $ms.Running[$k].Hwnd $k }
                if ($src) {
                    $el = New-Object System.Windows.Controls.Image; $el.Source = $src; $el.Stretch = 'Uniform'
                    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($el, [System.Windows.Media.BitmapScalingMode]::HighQuality)
                } else { $el = Letter-Tile $it.Name $base }
                $el.Cursor = [System.Windows.Input.Cursors]::Hand
                $el.RenderTransformOrigin = New-Object System.Windows.Point 0.5, 1.0
                $el.RenderTransform = New-Object System.Windows.Media.ScaleTransform 1, 1
            }
        }
        if ($it.Kind -ne 'sep') {
            $el.Tag = $it
            $el.Add_PreviewMouseLeftButtonDown({ param($s, $e) $s.Opacity = 0.8; Begin-Hold $s.Tag })
            $el.Add_MouseLeftButtonUp({ param($s, $e) $s.Opacity = 1; Dock-Click $s.Tag })
            $el.Add_MouseLeave({ param($s, $e) $s.Opacity = 1 })
            $el.Add_MouseRightButtonUp({ param($s, $e) Dock-Menu $s.Tag $s })
        }
        $it.El = $el
        [void]$c.Children.Add($el)
        if ($it.Kind -eq 'app') {
            $d = New-Object System.Windows.Shapes.Ellipse
            $d.Width = 4; $d.Height = 4; $d.Fill = Br '#F2FFFFFF'; $d.Stroke = Br '#66000000'; $d.StrokeThickness = 0.5
            $d.IsHitTestVisible = $false; $d.Visibility = 'Hidden'
            $it.Dot = $d
            [void]$c.Children.Add($d)
        }
        [void]$ms.Items.Add($it)
    }
    $ms.PopKey = $null
}

function global:Layout-Dock([bool]$anim, [double]$dt = 0.016) {
    $ms = $global:MS
    $items = $ms.Items
    $n = $items.Count
    if ($n -eq 0) { return $true }
    $base = [double]$ms.Base; $max = [double]$ms.Cfg.DockMaxScale
    $gap = [math]::Round($base * 0.14); $pad = [math]::Round($base * 0.28)
    $cw = [double]$ms.ScreenW; $H = [double]$ms.DockH
    $pillH = $base + 16; $pillTop = $H - 10 - $pillH; $bl = $H - 18
    $k = $(if ($anim) { 1 - [math]::Exp(-$dt * [double]$ms.Cfg.AnimSpeed / 0.055) } else { 1.0 })
    $nowS = $ms.Clock.Elapsed.TotalSeconds
    $drag = $ms.Drag
    $dragging = ($drag -and $drag.Mode -eq 'drag')
    $dragKey = $(if ($dragging -and $drag.Key) { [string]$drag.Key } else { '' })
    $slot = $base + $gap

    # where the drop gap opens (index into Items)
    $insertPos = -1
    if ($dragging -and [int]$drag.DropIndex -ge 0) {
        $pl = @($items | Where-Object { $_.Kind -eq 'app' -and $_.Pinned -and $_.Key -ne $dragKey })
        $di = [int]$drag.DropIndex
        if ($di -lt $pl.Count) { $insertPos = $items.IndexOf($pl[$di]) }
        elseif ($pl.Count -gt 0) { $insertPos = $items.IndexOf($pl[$pl.Count - 1]) + 1 }
        else { $insertPos = 3 }
    }

    # resting centres (for the magnification wave)
    $centers = New-Object 'double[]' $n
    $x = $pad
    for ($i = 0; $i -lt $n; $i++) {
        $it = $items[$i]
        $it.Hidden = ($it.Kind -eq 'app' -and $dragKey -ne '' -and [string]$it.Key -eq $dragKey)
        $w = $(if ($it.Kind -eq 'sep') { 1.0 } elseif ($it.Hidden) { 0.0 } else { $base })
        $centers[$i] = $x + $w / 2
        if ($w -gt 0) { $x += $w + $gap }
    }
    $restTotal = $x - $gap + $pad
    $has = (-not [double]::IsNaN($ms.PointerX)) -and (-not $dragging)
    $restP = $ms.PointerX - ($cw / 2 - $restTotal / 2)
    $sig = $base * 0.95
    $settled = $true

    for ($i = 0; $i -lt $n; $i++) {
        $it = $items[$i]
        if ($it.Kind -eq 'sep') { $it.Cur = 1.0 }
        else {
            $tg = $(if ($it.Hidden) { 0.0 } else { $base })
            if ($has -and -not $it.Hidden) { $d = $restP - $centers[$i]; $tg = $base * (1 + ($max - 1) * [math]::Exp(-($d * $d) / (2 * $sig * $sig))) }
            $it.Cur = [double]$it.Cur + ($tg - [double]$it.Cur) * $k
            if ([math]::Abs($tg - $it.Cur) -gt 0.25) { $settled = $false }
        }
        $to = $(if ($insertPos -ge 0 -and $i -ge $insertPos) { $slot } else { 0.0 })
        $it.Off = [double]$it.Off + ($to - [double]$it.Off) * $k
        if ([math]::Abs($to - $it.Off) -gt 0.25) { $settled = $false }
    }
    $endTo = $(if ($insertPos -ge $n) { $slot } else { 0.0 })
    $ms.EndOff = [double]$ms.EndOff + ($endTo - [double]$ms.EndOff) * $k
    if ([math]::Abs($endTo - $ms.EndOff) -gt 0.25) { $settled = $false }

    # total width; the space before an icon shrinks together with the icon (so a hidden / growing icon leaves no hole)
    $total = $pad * 2
    for ($i = 0; $i -lt $n; $i++) {
        $it = $items[$i]
        $total += $it.Cur
        if ($i -gt 0) { $total += $(if ($it.Kind -eq 'sep') { $gap } else { $gap * [math]::Min(1.0, $it.Cur / $base) }) }
    }
    $total += [double]$items[$n - 1].Off + [double]$ms.EndOff
    $left = ($cw - $total) / 2

    $r = [math]::Round($pillH * 0.36)
    $pill = $ms.Pill; $ring = $ms.PillRing
    $pill.Width = $total; $pill.Height = $pillH; $pill.CornerRadius = New-Object System.Windows.CornerRadius $r
    [System.Windows.Controls.Canvas]::SetLeft($pill, $left); [System.Windows.Controls.Canvas]::SetTop($pill, $pillTop)
    $ring.Width = $total + 2; $ring.Height = $pillH + 2; $ring.CornerRadius = New-Object System.Windows.CornerRadius ($r + 1)
    [System.Windows.Controls.Canvas]::SetLeft($ring, $left - 1); [System.Windows.Controls.Canvas]::SetTop($ring, $pillTop - 1)
    if ($ms.Shine) { $ms.Shine.CornerRadius = New-Object System.Windows.CornerRadius ($r - 1), ($r - 1), 0, 0 }
    $ms.PillL = $left; $ms.PillW = $total

    $gl = $ms.Glass
    if ($gl) {
        $gl.Left = $left; $gl.Width = $total; $gl.Height = $pillH
        $wpx = [int][math]::Round($total * $ms.Scale)
        if ($wpx -ne $ms.GlassW) {
            $ms.GlassW = $wpx
            [Glass]::Round($ms.GlassHwnd, $wpx, [int][math]::Round($pillH * $ms.Scale), [int][math]::Round($r * $ms.Scale))
        }
    }

    $x = $left + $pad
    $best = $null; $bestS = 0.0; $bestC = 0.0
    for ($i = 0; $i -lt $n; $i++) {
        $it = $items[$i]; $s = [double]$it.Cur; $el = $it.El
        if ($i -gt 0) { $x += $(if ($it.Kind -eq 'sep') { $gap } else { $gap * [math]::Min(1.0, $s / $base) }) }
        $px = $x + [double]$it.Off
        $it.CX = $px + $s / 2
        if ($it.Kind -eq 'sep') {
            $el.Width = 1; $el.Height = $base * 0.8
            [System.Windows.Controls.Canvas]::SetLeft($el, $px); [System.Windows.Controls.Canvas]::SetTop($el, $bl - $base * 0.9)
        } else {
            $bo = 0.0
            if ($it.BounceStart) {
                $t = $nowS - [double]$it.BounceStart
                if ($t -ge 1.3) { $it.BounceStart = $null }
                else { $bo = $base * 0.6 * [math]::Abs([math]::Sin($t * 8.0)) * [math]::Exp(-$t * 2.4); $settled = $false }
            }
            $vis = [math]::Max(0.01, $s)
            $el.Width = $vis; $el.Height = $vis
            $el.Visibility = $(if ($s -lt 0.5) { 'Collapsed' } else { 'Visible' })
            if ($el -is [System.Windows.Controls.Border]) { $el.CornerRadius = New-Object System.Windows.CornerRadius ($vis * 0.23) }
            [System.Windows.Controls.Canvas]::SetLeft($el, $px); [System.Windows.Controls.Canvas]::SetTop($el, $bl - $vis - $bo)
            if ($it.Dot) {
                $it.Dot.Opacity = [math]::Min(1.0, $s / $base)
                [System.Windows.Controls.Canvas]::SetLeft($it.Dot, $px + $s / 2 - 2); [System.Windows.Controls.Canvas]::SetTop($it.Dot, $bl + 3)
            }
            if ($s -gt $bestS -and -not $it.Hidden) { $bestS = $s; $best = $it; $bestC = $px + $s / 2 }
        }
        $x += $s
    }
    $tip = $ms.Tip
    if ($has -and $best -and $bestS -gt $base * 1.12) {
        $ms.TipText.Text = $best.Name
        $tip.Visibility = 'Visible'
        $tip.Measure((New-Object System.Windows.Size ([double]::PositiveInfinity), ([double]::PositiveInfinity)))
        $tw = $tip.DesiredSize.Width
        $tl = [math]::Max(6, [math]::Min($cw - $tw - 6, $bestC - $tw / 2))
        [System.Windows.Controls.Canvas]::SetLeft($tip, $tl)
        [System.Windows.Controls.Canvas]::SetTop($tip, [math]::Max(2, $bl - $bestS - 32))
    } else { $tip.Visibility = 'Collapsed' }
    return $settled
}


function global:Menu-Anim($cm) {
    try {
        $tt = New-Object System.Windows.Media.TranslateTransform
        $cm.RenderTransform = $tt
        $a = New-Object System.Windows.Media.Animation.DoubleAnimation; $a.From = 0; $a.To = 1; $a.Duration = [TimeSpan]::FromMilliseconds(140)
        $cm.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $a)
        $b = New-Object System.Windows.Media.Animation.DoubleAnimation; $b.From = 6; $b.To = 0; $b.Duration = [TimeSpan]::FromMilliseconds(170)
        $ease = New-Object System.Windows.Media.Animation.QuadraticEase; $ease.EasingMode = 'EaseOut'; $b.EasingFunction = $ease
        $tt.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $b)
    } catch { Log "menu anim: $_" }
}


function global:Dock-Menu($it, $el) {
    if ($it.Kind -ne 'app') { return }
    $cm = New-Object System.Windows.Controls.ContextMenu
    $hdr = New-Object System.Windows.Controls.MenuItem; $hdr.Header = $it.Name; $hdr.IsEnabled = $false; $hdr.FontWeight = 'SemiBold'
    [void]$cm.Items.Add($hdr)
    [void]$cm.Items.Add((New-Object System.Windows.Controls.Separator))
    $running = $global:MS.Running.ContainsKey($it.Key)
    if ($running) { [void]$cm.Items.Add((New-MI 'Show window' @{ Act = 'show'; It = $it })) }
    if (Test-Pinnable $it.Path) { [void]$cm.Items.Add((New-MI 'New window / instance' @{ Act = 'new'; It = $it })) }
    if ($running) { [void]$cm.Items.Add((New-MI 'Minimize' @{ Act = 'min'; It = $it })) }
    [void]$cm.Items.Add((New-Object System.Windows.Controls.Separator))
    if ($it.Pinned) {
        [void]$cm.Items.Add((New-MI 'Remove from Dock' @{ Act = 'unpin'; It = $it }))
        [void]$cm.Items.Add((New-MI 'Move left' @{ Act = 'left'; It = $it }))
        [void]$cm.Items.Add((New-MI 'Move right' @{ Act = 'right'; It = $it }))
    } elseif (Test-Pinnable $it.Path) { [void]$cm.Items.Add((New-MI 'Keep in Dock' @{ Act = 'pin'; It = $it })) }
    if (Test-Path -LiteralPath $it.Path) { [void]$cm.Items.Add((New-MI 'Show in folder' @{ Act = 'locate'; It = $it })) }
    if ($running) { [void]$cm.Items.Add((New-Object System.Windows.Controls.Separator)); [void]$cm.Items.Add((New-MI 'Close window' @{ Act = 'close'; It = $it })) }
    $cm.Add_Opened({ param($s, $e) $global:MS.MenuOpen = $true; Menu-Anim $s })
    $cm.Add_Closed({ $global:MS.MenuOpen = $false })
    $cm.PlacementTarget = $el
    $cm.Placement = [System.Windows.Controls.Primitives.PlacementMode]::Top
    $cm.IsOpen = $true
}


# ---------------------------------------------------------------- slide animations (one clock, same tick for glass + content)
function global:Start-Slide([string]$which, [double]$to) {
    $ms = $global:MS
    $dur = 0.24 / [double]$ms.Cfg.AnimSpeed
    $now = $ms.Clock.Elapsed.TotalSeconds
    if ($which -eq 'Dock') { $ms.DockAnim = @{ From = [double]$ms.DockY; To = $to; T0 = $now; Dur = $dur } }
    else { $ms.BarAnim = @{ From = [double]$ms.BarY; To = $to; T0 = $now; Dur = $dur } }
    Start-Frame
}

function global:Set-DockY([double]$y) {
    $ms = $global:MS
    $ms.DockY = $y; $ms.DockTT.Y = $y
    if ($ms.Glass) { $ms.Glass.Top = $ms.GlassTop + $y }
}
function global:Set-BarY([double]$y) {
    $ms = $global:MS
    $ms.BarY = $y; $ms.Bar.Top = $y
    $span = [double]$ms.BarH + 2
    try { $ms.Bar.Opacity = [math]::Max(0.0, [math]::Min(1.0, 1.0 + $y / $span)) } catch { }   # fades in while it slides down (needs a transparent window)
}

# returns $true while a slide is still running
function global:Step-Slides {
    $ms = $global:MS
    $now = $ms.Clock.Elapsed.TotalSeconds
    $busy = $false
    $a = $ms.DockAnim
    if ($a) {
        $t = [math]::Min(1.0, ($now - $a.T0) / $a.Dur); $e = 1 - [math]::Pow(1 - $t, 3)
        Set-DockY ($a.From + ($a.To - $a.From) * $e)
        if ($t -ge 1.0) { $ms.DockAnim = $null } else { $busy = $true }
    }
    $b = $ms.BarAnim
    if ($b) {
        $t = [math]::Min(1.0, ($now - $b.T0) / $b.Dur); $e = 1 - [math]::Pow(1 - $t, 3)
        Set-BarY ($b.From + ($b.To - $b.From) * $e)
        if ($t -ge 1.0) { $ms.BarAnim = $null } else { $busy = $true }
    }
    return $busy
}

function global:Raise-Dock {
    if ($global:MS.Glass) { $global:MS.Glass.Topmost = $false; $global:MS.Glass.Topmost = $true }
    $global:MS.Dock.Topmost = $false; $global:MS.Dock.Topmost = $true
}
function global:Show-Dock {
    $ms = $global:MS
    if ($ms.BarShown -and $ms.Cfg.AutoHideBar) { Hide-Bar }
    $ms.DockShown = $true; Raise-Dock
    Start-Slide 'Dock' 0
}
function global:Hide-Dock {
    $ms = $global:MS
    $ms.DockShown = $false; $ms.PointerX = [double]::NaN
    Start-Slide 'Dock' ([double]$ms.DockOff)
}
function global:Show-Bar {
    $ms = $global:MS
    if ($ms.DockShown -and $ms.Cfg.AutoHideDock) { Hide-Dock }
    $ms.BarShown = $true; $ms.Bar.Topmost = $false; $ms.Bar.Topmost = $true
    Start-Slide 'Bar' 0
}
function global:Hide-Bar {
    $global:MS.BarShown = $false
    Start-Slide 'Bar' (-([double]$global:MS.BarH + 2))
}


# ---------------------------------------------------------------- hold / drag: add to Dock from Launchpad, reorder inside the Dock
function global:Set-ElScale($el, [double]$sc) {
    try { $el.RenderTransform.ScaleX = $sc; $el.RenderTransform.ScaleY = $sc } catch { }
}

function global:Begin-Hold($it) {
    if ($it.Kind -ne 'app') { return }
    if (-not (Test-Pinnable $it.Path)) { return }
    $ms = $global:MS
    $pt = New-Object NPoint; [void][W]::GetCursorPos([ref]$pt)
    $ms.Drag = @{ Mode = 'hold'; Src = 'dock'; It = $it; Key = [string]$it.Key; Path = [string]$it.Path; Name = [string]$it.Name
                  T0 = [DateTime]::UtcNow; X0 = $pt.X; Y0 = $pt.Y; DropIndex = -1; Icon = $null }
    if ($it.El -is [System.Windows.Controls.Image]) { $ms.Drag.Icon = $it.El.Source }
    if (-not $ms.DragTimer.IsEnabled) { $ms.DragTimer.Start() }
}

function global:Reset-Hold([bool]$block) {
    $ms = $global:MS; $d = $ms.Drag
    if ($d -and $d.It -and $d.It.El) { Set-ElScale $d.It.El 1.0; $d.It.El.Opacity = 1 }
    $ms.Drag = $null
    if ($block) { $ms.NoClickUntil = [DateTime]::UtcNow.AddMilliseconds(300) }
    $ms.DragTimer.Stop()
}

function global:Show-Ghost($d) {
    $ms = $global:MS
    $g = $ms.Ghost; $root = $ms.GhostRoot
    $size = [double]$ms.Base * 1.15
    $root.Children.Clear()
    if ($d.Icon) {
        $im = New-Object System.Windows.Controls.Image; $im.Source = $d.Icon; $im.Stretch = 'Uniform'
        [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($im, [System.Windows.Media.BitmapScalingMode]::HighQuality)
    } else { $im = Letter-Tile $d.Name $size }
    $im.Width = $size; $im.Height = $size
    [void]$root.Children.Add($im)
    $g.Width = $size; $g.Height = $size
    $d.GhostSize = $size
    $pt = New-Object NPoint; [void][W]::GetCursorPos([ref]$pt)
    $g.Left = $pt.X / $ms.Scale - $size / 2; $g.Top = $pt.Y / $ms.Scale - $size / 2
    $g.Show()
    $g.Topmost = $false; $g.Topmost = $true
}

# turn a hold (dock) or a press-and-move (launchpad) into a real drag
function global:Begin-Drag($d) {
    $ms = $global:MS
    $d.Mode = 'drag'; $d.DropIndex = -1
    if ($d.It -and $d.It.El) { Set-ElScale $d.It.El 1.0; $d.It.El.Opacity = 1 }
    $ms.PointerX = [double]::NaN
    if (-not $ms.DockShown) { Show-Dock } else { Raise-Dock }
    if ($ms.BarShown -and $ms.Cfg.AutoHideBar) { Hide-Bar }
    Show-Ghost $d
    Start-Frame
}

function global:Start-LPDrag($tile) {
    $ms = $global:MS
    $a = $tile.Tag
    $path = ''
    if ($a.Exe -and (Test-Pinnable $a.Exe)) { $path = [string]$a.Exe }
    elseif ($a.Lnk -and (Test-Path -LiteralPath $a.Lnk)) { $path = [string]$a.Lnk }
    if (-not $path) { return }     # Store apps cannot be pinned by path
    $icon = $null
    if ($a.IconFile) { $icon = Get-Icon $a.IconFile $a.IconIdx }
    $d = @{ Mode = 'drag'; Src = 'launchpad'; It = $null; Key = (Pin-Key $path); Path = $path; Name = [string]$a.Name; Icon = $icon; DropIndex = -1 }
    $ms.Drag = $d
    Hide-Launchpad          # the Launchpad closes while you carry the app; release outside the Dock and it reopens
    Begin-Drag $d
    if (-not $ms.DragTimer.IsEnabled) { $ms.DragTimer.Start() }
}

function global:End-Drag([bool]$cancel) {
    $ms = $global:MS; $d = $ms.Drag
    if (-not $d) { return }
    $ms.Drag = $null
    $ms.NoClickUntil = [DateTime]::UtcNow.AddMilliseconds(300)
    $ms.DragTimer.Stop()
    try { $ms.Ghost.Hide() } catch { }
    if (-not $cancel -and [int]$d.DropIndex -ge 0) {
        $ms.PopKey = [string]$d.Key
        Pin-At $d.Path ([int]$d.DropIndex) ([string]$d.Key)
    } elseif ($d.Src -eq 'launchpad') { Show-Launchpad }    # released outside the Dock = cancelled, bring the Launchpad back
    Start-Frame
}

function global:Drag-Tick {
    $ms = $global:MS; $d = $ms.Drag
    if (-not $d) { $ms.DragTimer.Stop(); return }
    $down = (([W]::GetAsyncKeyState(1) -band 0x8000) -ne 0)
    $pt = New-Object NPoint; [void][W]::GetCursorPos([ref]$pt)
    $now = [DateTime]::UtcNow
    $dx = $pt.X - $d.X0; $dy = $pt.Y - $d.Y0
    $moved = [math]::Sqrt($dx * $dx + $dy * $dy) / $ms.Scale
    if ($d.Mode -eq 'hold') {
        if (-not $down) { Reset-Hold $false; return }
        $p = [math]::Min(1.0, ($now - $d.T0).TotalMilliseconds / [double]$ms.Cfg.DockHoldMs)
        if ($p -lt 1.0) {
            if ($moved -gt 24) { Reset-Hold $true; return }      # moved away before the hold finished: not a drag
            Set-ElScale $d.It.El (1.0 + 0.14 * $p)
        } else {
            $d.Mode = 'ready'
            Set-ElScale $d.It.El 1.2; $d.It.El.Opacity = 0.9
        }
        return
    }
    if ($d.Mode -eq 'ready') {
        if (-not $down) { Reset-Hold $true; return }
        if ($moved -gt 8) { Begin-Drag $d }
        return
    }
    # drag in progress
    if ([W]::GetAsyncKeyState(0x1B) -band 0x8000) { End-Drag $true; return }
    $sc = $ms.Scale; $x = $pt.X / $sc; $y = $pt.Y / $sc
    $g = $ms.Ghost; $gs = [double]$d.GhostSize
    $g.Left = $x - $gs / 2; $g.Top = $y - $gs / 2
    $inZone = ($y -ge $ms.DockZoneTop) -and ($x -ge $ms.PillL - 90) -and ($x -le $ms.PillL + $ms.PillW + 90)
    if ($inZone) {
        $idx = 0
        foreach ($it in $ms.Items) { if ($it.Kind -eq 'app' -and $it.Pinned -and [string]$it.Key -ne [string]$d.Key -and [double]$it.CX -lt $x) { $idx++ } }
        $d.DropIndex = $idx
    } else { $d.DropIndex = -1 }
    Start-Frame
    if (-not $down) { End-Drag $false }
}


# ---------------------------------------------------------------- native Windows taskbar: hide (auto-hide + hidden window) and restore
# The original state is saved to taskbar.state BEFORE anything is changed, so even after a crash the next start (or
# "MacShell.ps1 -RestoreTaskbar") can put it back. Nothing is written to the registry by MacShell itself.
function global:Hide-Taskbar {
    $ms = $global:MS
    try {
        if ($ms.TbOrig -lt 0) {
            if (Test-Path -LiteralPath $ms.TbState) { $ms.TbOrig = [int](Get-Content -LiteralPath $ms.TbState -ErrorAction Stop | Select-Object -First 1) }   # left over from a crash: keep the TRUE original
            else { $ms.TbOrig = [W]::TaskbarState(); Set-Content -LiteralPath $ms.TbState -Value $ms.TbOrig -Encoding ASCII }
        }
        [W]::SetTaskbarState(([int]$ms.TbOrig -bor 1))
        $h = [W]::FindWindow('Shell_TrayWnd', $null)
        if ($h -ne [IntPtr]::Zero) { [void][W]::ShowWindow($h, 0) }
        $ms.TbHidden = $true
    } catch { Log "hide taskbar: $_" }
}

function global:Restore-Taskbar {
    $ms = $global:MS
    try {
        $orig = [int]$ms.TbOrig
        if ($orig -lt 0 -and (Test-Path -LiteralPath $ms.TbState)) { $orig = [int](Get-Content -LiteralPath $ms.TbState | Select-Object -First 1) }
        if ($orig -ge 0) { [W]::SetTaskbarState($orig) }
        $h = [W]::FindWindow('Shell_TrayWnd', $null)
        if ($h -ne [IntPtr]::Zero) { [void][W]::ShowWindow($h, 5) }
        Remove-Item -LiteralPath $ms.TbState -ErrorAction SilentlyContinue
        $ms.TbOrig = -1; $ms.TbHidden = $false
    } catch { Log "restore taskbar: $_" }
}

# Explorer restarts create a new taskbar window: hide it again (called from the slow timer)
function global:Check-Taskbar {
    $ms = $global:MS
    if (-not $ms.Cfg.HideTaskbar -or -not $ms.TbHidden) { return }
    $h = [W]::FindWindow('Shell_TrayWnd', $null)
    if ($h -ne [IntPtr]::Zero -and [W]::IsWindowVisible($h)) { Hide-Taskbar }
}

function global:Get-LaunchTarget {
    if ($IsExe) { return @{ Path = $Self; Args = '' } }
    return @{ Path = (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'); Args = "-STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Self`"" }
}

function global:Test-Startup { return (Test-Path -LiteralPath $StartupLnk) }

function global:Set-Startup([bool]$on) {
    try {
        if ($on) {
            $t = Get-LaunchTarget
            $w = New-Object -ComObject WScript.Shell
            $s = $w.CreateShortcut($StartupLnk)
            $s.TargetPath = $t.Path; $s.Arguments = $t.Args; $s.WorkingDirectory = (Split-Path $Self)
            $s.Save()
        } else { Remove-Item -LiteralPath $StartupLnk -ErrorAction SilentlyContinue }
    } catch { Log "startup: $_" }
}

# start a fresh copy two seconds from now (after this one has released the single-instance lock), then quit this one
function global:Restart-Shell {
    try {
        $t = Get-LaunchTarget
        $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $cmd = "Start-Sleep -Seconds 2; Start-Process -FilePath '" + $t.Path.Replace("'", "''") + "'"
        if ($t.Args) { $cmd += " -ArgumentList '" + $t.Args.Replace("'", "''") + "'" }
        Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-Command', $cmd) -WindowStyle Hidden
    } catch { Log "restart: $_" }
    Quit-Shell
}

function global:Quit-Shell {
    try { [void][W]::UnregisterHotKey($global:MS.BarHwnd, 1); [void][W]::UnregisterHotKey($global:MS.BarHwnd, 2) } catch {}
    try { $global:MS.Ni.Visible = $false; $global:MS.Ni.Dispose() } catch {}
    $global:MS.App.Shutdown()
}

# ---------------------------------------------------------------- settings window
function global:Show-Settings {
    $ms = $global:MS
    if ($ms.Settings) { try { [void]$ms.Settings.Activate() } catch { }; return }
    try {
        $w = [System.Windows.Markup.XamlReader]::Parse($global:XamlSettings)
        $ms.Settings = $w
        $c = $ms.Cfg
        $w.FindName('ChkTb').IsChecked = [bool]$c.HideTaskbar
        $w.FindName('ChkBar').IsChecked = [bool]$c.AutoHideBar
        $w.FindName('ChkDock').IsChecked = [bool]$c.AutoHideDock
        $w.FindName('ChkStart').IsChecked = (Test-Startup)
        $w.FindName('SldReveal').Value = [double]$c.RevealDelayMs
        $w.FindName('SldHide').Value = [double]$c.HideDelayMs
        $auto = ([double]$c.DockIconSize -eq 0)
        $w.FindName('ChkAutoIcon').IsChecked = $auto
        $w.FindName('SldIcon').Value = $(if ($auto) { [double]$ms.Base } else { [double]$c.DockIconSize })
        $w.FindName('SldZoom').Value = [double]$c.DockMaxScale
        $w.FindName('SldAnim').Value = [double]$c.AnimSpeed
        $w.FindName('SldTint').Value = [double]$c.DockTintAlpha
        $cmb = $w.FindName('CmbGlass')
        for ($i = 0; $i -lt $cmb.Items.Count; $i++) { if ([string]$cmb.Items[$i].Content -eq [string]$c.GlassMode) { $cmb.SelectedIndex = $i } }
        $lst = $w.FindName('LstPins')
        foreach ($p in $c.Pins) { [void]$lst.Items.Add([string]$p) }
        $labels = @{ SldReveal = 'LblReveal'; SldHide = 'LblHide'; SldIcon = 'LblIcon'; SldZoom = 'LblZoom'; SldAnim = 'LblAnim'; SldTint = 'LblTint' }
        foreach ($sn in $labels.Keys) {
            $sl = $w.FindName($sn); $sl.Tag = $w.FindName($labels[$sn])
            $sl.Add_ValueChanged({ param($s, $e)
                $v = [double]$s.Value
                $s.Tag.Text = $(if ($s.Maximum -le 2) { $v.ToString('0.00') } else { [string][int]$v }) })
            $sl.Tag.Text = $(if ($sl.Maximum -le 2) { ([double]$sl.Value).ToString('0.00') } else { [string][int]$sl.Value })
        }
        $w.FindName('BtnUnpin').Add_Click({
            $l = $global:MS.Settings.FindName('LstPins')
            if ($l.SelectedItem) { Unpin-Path ([string]$l.SelectedItem); $l.Items.Remove($l.SelectedItem) } })
        $w.FindName('BtnApply').Add_Click({ Apply-Settings })
        $w.FindName('BtnTb').Add_Click({ Restore-Taskbar; $global:MS.Settings.FindName('ChkTb').IsChecked = $false; $global:MS.Cfg.HideTaskbar = $false; Save-Config
            $global:MS.Settings.FindName('LblNote').Text = 'Taskbar restored. Tick the box and Apply to hide it again.' })
        $w.FindName('BtnRestart').Add_Click({ Restart-Shell })
        $w.FindName('BtnQuit').Add_Click({ Quit-Shell })
        $w.Add_Closed({ $global:MS.Settings = $null })
        $w.Show(); [void]$w.Activate()
    } catch { Log "settings: $_"; $ms.Settings = $null }
}

function global:Apply-Settings {
    $ms = $global:MS; $w = $ms.Settings
    if (-not $w) { return }
    try {
        $c = $ms.Cfg
        $oldMode = [string]$c.GlassMode
        $c.AutoHideBar = [bool]$w.FindName('ChkBar').IsChecked
        $c.AutoHideDock = [bool]$w.FindName('ChkDock').IsChecked
        $c.RevealDelayMs = [int]$w.FindName('SldReveal').Value
        $c.HideDelayMs = [int]$w.FindName('SldHide').Value
        $c.DockIconSize = $(if ([bool]$w.FindName('ChkAutoIcon').IsChecked) { 0 } else { [int]$w.FindName('SldIcon').Value })
        $c.DockMaxScale = [double]$w.FindName('SldZoom').Value
        $c.AnimSpeed = [double]$w.FindName('SldAnim').Value
        $c.DockTintAlpha = [int]$w.FindName('SldTint').Value
        $sel = $w.FindName('CmbGlass').SelectedItem
        if ($sel) { $c.GlassMode = [string]$sel.Content }
        $wantTb = [bool]$w.FindName('ChkTb').IsChecked
        $c.HideTaskbar = $wantTb
        Set-Startup ([bool]$w.FindName('ChkStart').IsChecked)
        # validate (same rules as at start-up), save, apply live
        $c.DockMaxScale = [math]::Max(1.0, [math]::Min(1.5, [double]$c.DockMaxScale))
        if ([double]$c.DockIconSize -ne 0) { $c.DockIconSize = [math]::Max(28, [math]::Min(56, [double]$c.DockIconSize)) }
        Save-Config
        if ($wantTb) { Hide-Taskbar } else { Restore-Taskbar }
        $ms.BarShown = (-not $c.AutoHideBar); $ms.DockShown = (-not $c.AutoHideDock)
        Reposition
        if ($ms.Glass -and [string]$c.GlassMode -ne 'off') {
            $hex = [string]$c.DockTint
            [void](Apply-Glass $ms.Glass $ms.GlassHwnd $c.DockTintAlpha ([Convert]::ToByte($hex.Substring(0, 2), 16)) ([Convert]::ToByte($hex.Substring(2, 2), 16)) ([Convert]::ToByte($hex.Substring(4, 2), 16)))
        }
        $w.FindName('LblNote').Text = $(if ($oldMode -ne [string]$c.GlassMode) { 'Saved. Restart MacShell to apply the new glass type.' } else { 'Saved and applied.' })
    } catch { Log "apply settings: $_"; $w.FindName('LblNote').Text = 'Could not apply: see error.log' }
}


# ---------------------------------------------------------------- launchpad
function global:Scale-Icon($tile, [double]$to) {
    try {
        $ic = $tile.Child.Children[0]
        $a = New-Object System.Windows.Media.Animation.DoubleAnimation; $a.To = $to; $a.Duration = [TimeSpan]::FromMilliseconds(120)
        $ic.RenderTransform.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $a)
        $ic.RenderTransform.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $a)
    } catch {}
}

function global:Update-Sel {
    $f = $global:MS.Filtered
    foreach ($c in $global:MS.LPPanel.Children) {
        if ($c -is [System.Windows.Controls.Border]) {
            $idx = [array]::IndexOf($f, $c)
            if ($idx -ge 0 -and $idx -eq [int]$global:MS.Sel) { $c.Background = Br '#22FFFFFF'; $c.BorderBrush = Br '#2EFFFFFF' }
            else { $c.Background = Br '#00000000'; $c.BorderBrush = Br '#00000000' }
        }
    }
}

function global:Render-Launchpad {
    $panel = $global:MS.LPPanel; $f = $global:MS.Filtered; $pp = [int]$global:MS.PerPage
    $pages = [int][math]::Max(1, [math]::Ceiling($f.Count / $pp))
    if ($global:MS.Page -ge $pages) { $global:MS.Page = $pages - 1 }
    if ($global:MS.Page -lt 0) { $global:MS.Page = 0 }
    $global:MS.Pages = $pages
    $panel.Children.Clear()
    if ($f.Count -eq 0) {
        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.Text = 'No applications found'; $tb.Foreground = Br '#99FFFFFF'; $tb.FontSize = 14
        $tb.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe UI'
        $tb.Margin = New-Object System.Windows.Thickness 0, 60, 0, 0
        [void]$panel.Children.Add($tb)
    } else {
        $start = [int]$global:MS.Page * $pp
        $end = [math]::Min($f.Count, $start + $pp)
        for ($i = $start; $i -lt $end; $i++) { [void]$panel.Children.Add($f[$i]) }
    }
    $d = $global:MS.LPDots; $d.Children.Clear()
    if ($pages -gt 1) {
        for ($i = 0; $i -lt $pages; $i++) {
            $e = New-Object System.Windows.Shapes.Ellipse
            $e.Width = 7; $e.Height = 7; $e.Margin = New-Object System.Windows.Thickness 5, 0, 5, 0
            $e.Fill = $(if ($i -eq [int]$global:MS.Page) { Br '#F2F4F7' } else { Br '#4DFFFFFF' })
            $e.Tag = $i; $e.Cursor = [System.Windows.Input.Cursors]::Hand
            $e.Add_MouseLeftButtonUp({ param($s, $ev)
                $global:MS.Page = [int]$s.Tag
                $global:MS.Sel = [math]::Min([int]$global:MS.Filtered.Count - 1, [int]$global:MS.Page * [int]$global:MS.PerPage)
                Render-Launchpad })
            [void]$d.Children.Add($e)
        }
    }
    Update-Sel
}

function global:Filter-Launchpad {
    $q = $global:MS.LPSearch.Text.Trim().ToLower()
    $global:MS.LPHint.Visibility = $(if ($q) { 'Collapsed' } else { 'Visible' })
    if (-not $q) { $f = @($global:MS.Tiles) }
    else {
        $starts = @(); $contains = @()
        foreach ($t in $global:MS.Tiles) {
            $nm = $t.Tag.Name.ToLower()
            if ($nm.StartsWith($q)) { $starts += $t } elseif ($nm.Contains($q)) { $contains += $t }
        }
        $f = @($starts) + @($contains)
    }
    $global:MS.Filtered = $f; $global:MS.Sel = 0; $global:MS.Page = 0
    Render-Launchpad
}

function global:Move-Sel([int]$delta) {
    $n = $global:MS.Filtered.Count
    if ($n -eq 0) { return }
    $new = [math]::Max(0, [math]::Min($n - 1, [int]$global:MS.Sel + $delta))
    $global:MS.Sel = $new
    $pg = [int][math]::Floor($new / [int]$global:MS.PerPage)
    if ($pg -ne [int]$global:MS.Page) { $global:MS.Page = $pg; Render-Launchpad } else { Update-Sel }
}

function global:Is-InsideLP($d) {
    while ($d) {
        if ($d -eq $global:MS.LPSearchBorder -or $d -eq $global:MS.LPDots) { return $true }
        if ($d -is [System.Windows.Controls.Border] -and $d.Tag -is [hashtable]) { return $true }   # an app tile
        if ($d -is [System.Windows.Media.Visual] -or $d -is [System.Windows.Media.Media3D.Visual3D]) { $d = [System.Windows.Media.VisualTreeHelper]::GetParent($d) }
        else { $d = [System.Windows.LogicalTreeHelper]::GetParent($d) }
    }
    return $false
}

function global:Build-Launchpad {
    if ($global:MS.LPBuilt) { return }
    $global:MS.LPBuilt = $true
    $tileW = 112; $tileH = 108
    $cols = [int][math]::Max(4, [math]::Min(9, [math]::Floor($global:MS.ScreenW * 0.78 / $tileW)))
    $rows = [int][math]::Max(3, [math]::Min(5, [math]::Floor(($global:MS.ScreenH - 250) / $tileH)))
    $global:MS.Cols = $cols; $global:MS.PerPage = $cols * $rows
    $panel = $global:MS.LPPanel
    $panel.Children.Clear(); $global:MS.Tiles.Clear()
    $panel.Width = $cols * $tileW; $panel.Height = $rows * $tileH
    foreach ($a in (Get-LaunchItems)) {
        $tile = New-Object System.Windows.Controls.Border
        $tile.Width = $tileW - 8; $tile.Height = $tileH - 8; $tile.Margin = New-Object System.Windows.Thickness 4
        $tile.CornerRadius = New-Object System.Windows.CornerRadius 10
        $tile.Background = Br '#00000000'; $tile.BorderBrush = Br '#00000000'; $tile.BorderThickness = New-Object System.Windows.Thickness 1
        $tile.Cursor = [System.Windows.Input.Cursors]::Hand
        $tile.Tag = $a
        $sp = New-Object System.Windows.Controls.StackPanel; $sp.HorizontalAlignment = 'Center'; $sp.VerticalAlignment = 'Center'
        $src = $null
        if ($a.IconFile) { $src = Get-Icon $a.IconFile $a.IconIdx }
        if ($src) {
            $ic = New-Object System.Windows.Controls.Image; $ic.Source = $src; $ic.Width = 56; $ic.Height = 56
            [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($ic, [System.Windows.Media.BitmapScalingMode]::HighQuality)
        } else { $ic = Letter-Tile $a.Name 56 }
        $ic.HorizontalAlignment = 'Center'
        $ic.RenderTransformOrigin = New-Object System.Windows.Point 0.5, 0.5
        $ic.RenderTransform = New-Object System.Windows.Media.ScaleTransform 1, 1
        [void]$sp.Children.Add($ic)
        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.Text = $a.Name; $tb.Foreground = Br '#E8EBF0'; $tb.FontSize = 12; $tb.Width = 94
        $tb.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe UI'
        $tb.TextAlignment = 'Center'; $tb.TextTrimming = 'CharacterEllipsis'; $tb.Margin = New-Object System.Windows.Thickness 0, 8, 0, 0
        [void]$sp.Children.Add($tb)
        $tile.Child = $sp
        $tile.Add_MouseEnter({ param($s, $e) $global:MS.Sel = [array]::IndexOf($global:MS.Filtered, $s); Update-Sel; Scale-Icon $s 1.07 })
        $tile.Add_MouseLeave({ param($s, $e) Scale-Icon $s 1.0 })
        $tile.Add_PreviewMouseLeftButtonDown({ param($s, $e) $pt = New-Object NPoint; [void][W]::GetCursorPos([ref]$pt); $global:MS.LPPress = @{ Tile = $s; X = $pt.X; Y = $pt.Y } })
        $tile.Add_MouseLeftButtonUp({ param($s, $e) $e.Handled = $true; $global:MS.LPPress = $null; if (-not $global:MS.Drag) { Launch-App $s.Tag (Shift-Down) } })
        $tile.Add_MouseRightButtonUp({ param($s, $e) $e.Handled = $true; Launchpad-Menu $s.Tag $s })
        [void]$global:MS.Tiles.Add($tile)
    }
    Filter-Launchpad
}

function global:Launchpad-Menu($a, $el) {
    $cm = New-Object System.Windows.Controls.ContextMenu
    $o = New-MI 'Open' @{ Act = 'lpopen'; A = $a }
    $o.Add_Click({ param($s, $e) Launch-App $s.Tag.A $false })
    [void]$cm.Items.Add($o)
    if ($a.Exe) { [void]$cm.Items.Add((New-MI 'Keep in Dock' @{ Act = 'pin'; It = @{ Path = $a.Exe } })) }
    $cm.Add_Opened({ param($s, $e) Menu-Anim $s })
    $cm.PlacementTarget = $el
    $cm.IsOpen = $true
}

function global:Show-Launchpad {
    if ($global:MS.LaunchpadOpen) { return }
    Build-Launchpad
    $lp = $global:MS.LP; $content = $global:MS.LPContent
    $global:MS.LaunchpadOpen = $true
    $global:MS.LPSearch.Text = ''
    Filter-Launchpad
    $lp.Show(); [void]$lp.Activate()
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation; $a.From = 0; $a.To = 1; $a.Duration = [TimeSpan]::FromMilliseconds(190)
    $content.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $a)
    $sa = New-Object System.Windows.Media.Animation.DoubleAnimation; $sa.From = 1.04; $sa.To = 1; $sa.Duration = [TimeSpan]::FromMilliseconds(230)
    $ease = New-Object System.Windows.Media.Animation.QuadraticEase; $ease.EasingMode = 'EaseOut'; $sa.EasingFunction = $ease
    $global:MS.LPScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $sa)
    $global:MS.LPScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $sa)
    [void]$global:MS.LPSearch.Focus()
    [void][System.Windows.Input.Keyboard]::Focus($global:MS.LPSearch)
}

function global:Hide-Launchpad {
    if (-not $global:MS.LaunchpadOpen) { return }
    $global:MS.LaunchpadOpen = $false
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation; $a.To = 0; $a.Duration = [TimeSpan]::FromMilliseconds(140)
    $a.Add_Completed({ if (-not $global:MS.LaunchpadOpen) { $global:MS.LP.Hide() } })
    $global:MS.LPContent.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $a)
}

function global:Toggle-Launchpad { if ($global:MS.LaunchpadOpen) { Hide-Launchpad } else { Show-Launchpad } }

# ---------------------------------------------------------------- geometry
function global:Reposition {
    $ms = $global:MS
    $scr = [System.Windows.Forms.Screen]::PrimaryScreen
    $b = $scr.Bounds; $wa = $scr.WorkingArea
    $sc = $b.Width / [System.Windows.SystemParameters]::PrimaryScreenWidth
    $ms.Scale = $sc; $ms.ScreenW = $b.Width / $sc; $ms.ScreenH = $b.Height / $sc
    $ms.WorkBottom = $wa.Bottom / $sc
    $ms.Geo = "$($b.Width)x$($b.Height)/$($wa.Bottom)"
    $base = [double]$ms.Cfg.DockIconSize
    if ($base -le 0) { $base = [math]::Max(32, [math]::Min(44, [math]::Round($ms.ScreenH / 24))) }
    $ms.Base = $base
    $ms.DockH = [math]::Ceiling($base * [double]$ms.Cfg.DockMaxScale + 64)
    $ms.BarH = 26
    $off = [double]$ms.DockH + 6
    $ms.DockOff = $off

    $bar = $ms.Bar
    $ms.BarAnim = $null
    $bar.Left = 0; $bar.Width = $ms.ScreenW; $bar.Height = $ms.BarH
    Set-BarY $(if ($ms.BarShown) { 0.0 } else { -([double]$ms.BarH + 2) })

    $dk = $ms.Dock
    $ms.DockAnim = $null
    $dk.Left = 0; $dk.Width = $ms.ScreenW; $dk.Height = $ms.DockH; $dk.Top = $ms.WorkBottom - $ms.DockH
    $ms.GlassTop = $dk.Top + $ms.DockH - 10 - ($base + 16)
    $ms.DockZoneTop = $ms.GlassTop - $base * 0.5 - 14
    $gl = $ms.Glass
    if ($gl) { $gl.Height = $base + 16; $ms.GlassW = 0 }
    Set-DockY $(if ($ms.DockShown) { 0.0 } else { $off })

    $lp = $ms.LP; $lp.Left = 0; $lp.Top = 0; $lp.Width = $ms.ScreenW; $lp.Height = $ms.ScreenH
    if ($ms.LPBuilt -and -not $ms.LaunchpadOpen) { $ms.LPBuilt = $false }
    if ($ms.Items.Count -gt 0) { [void](Layout-Dock $false) }
}


# ---------------------------------------------------------------- app icon (tray + dialogs), drawn at run time
function global:Make-AppIcon {
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $gp = New-Object System.Drawing.Drawing2D.GraphicsPath
    $gp.AddArc(0, 0, 12, 12, 180, 90); $gp.AddArc(19, 0, 12, 12, 270, 90); $gp.AddArc(19, 19, 12, 12, 0, 90); $gp.AddArc(0, 19, 12, 12, 90, 90); $gp.CloseFigure()
    $br = New-Object System.Drawing.Drawing2D.LinearGradientBrush ((New-Object System.Drawing.Point 0, 0), (New-Object System.Drawing.Point 0, 32), ([System.Drawing.Color]::FromArgb(255, 58, 64, 78)), ([System.Drawing.Color]::FromArgb(255, 18, 20, 26)))
    $g.FillPath($br, $gp)
    $wb = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(235, 255, 255, 255))
    foreach ($r in @(@(8, 8), @(17, 8), @(8, 17), @(17, 17))) { $g.FillRectangle($wb, $r[0], $r[1], 7, 7) }
    $g.Dispose()
    return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}

function global:App-Act([string]$act) {
    switch ($act) {
        'settings'  { Show-Settings }
        'launchpad' { Toggle-Launchpad }
        'files'     { Start-Process -FilePath 'explorer.exe' }
        'taskmgr'   { Start-Process -FilePath 'taskmgr.exe' }
        'run'       { [W]::Chord([byte[]](0x5B, 0x52)) }
        'restoretb' { Restore-Taskbar; $global:MS.Cfg.HideTaskbar = $false; Save-Config }
        'restart'   { Restart-Shell }
        'quit'      { Quit-Shell }
    }
}

function global:Mac-Menu($el) {
    $cm = New-Object System.Windows.Controls.ContextMenu
    $items = @(
        @('MacShell Settings...', 'settings'), @('Launchpad', 'launchpad'), $null,
        @('File Explorer', 'files'), @('Task Manager', 'taskmgr'), @('Run...', 'run'), $null,
        @('Restore Windows taskbar', 'restoretb'), @('Restart MacShell', 'restart'), @('Quit MacShell', 'quit'))
    foreach ($i in $items) {
        if ($null -eq $i) { [void]$cm.Items.Add((New-Object System.Windows.Controls.Separator)); continue }
        $mi = New-Object System.Windows.Controls.MenuItem
        $mi.Header = $i[0]; $mi.Tag = $i[1]
        $mi.Add_Click({ param($s, $e) App-Act ([string]$s.Tag) })
        [void]$cm.Items.Add($mi)
    }
    $cm.Add_Opened({ param($s, $e) $global:MS.MenuOpen = $true; Menu-Anim $s })
    $cm.Add_Closed({ $global:MS.MenuOpen = $false })
    $cm.PlacementTarget = $el
    $cm.Placement = [System.Windows.Controls.Primitives.PlacementMode]::Bottom
    $cm.IsOpen = $true
}

# ---------------------------------------------------------------- start everything
try {
    $app = New-Object System.Windows.Application
    $app.ShutdownMode = 'OnExplicitShutdown'
    $app.Add_DispatcherUnhandledException({ param($s, $e) Log ("unhandled: " + $e.Exception.ToString()); $e.Handled = $true })
    $global:MS.App = $app

    Load-Config
    $app.Resources.MergedDictionaries.Add([System.Windows.Markup.XamlReader]::Parse($XamlStyles))

    $mode = [string]$global:MS.Cfg.GlassMode
    $glassOn = ($mode -ne 'off')
    $at = $(if ($glassOn) { 'False' } else { 'True' })
    if ($glassOn -and $mode -eq 'acrylic') { $barBg = '#00000000'; $lpBg = '#01000000' }
    elseif ($glassOn) { $barBg = '#A6141720'; $lpBg = '#BF0C0F14' }
    else { $barBg = '#E0141720'; $lpBg = '#EB0C0F14' }

    $bar  = [System.Windows.Markup.XamlReader]::Parse((Make-Xaml $XamlBar @{ '__AT__' = $at; '__BARBG__' = $barBg }))
    $dock = [System.Windows.Markup.XamlReader]::Parse($XamlDock)
    $lp   = [System.Windows.Markup.XamlReader]::Parse((Make-Xaml $XamlLaunchpad @{ '__AT__' = $at; '__RBG__' = $lpBg }))
    $ghost = [System.Windows.Markup.XamlReader]::Parse($global:XamlGhost)
    $glass = $null
    if ($glassOn) { $glass = [System.Windows.Markup.XamlReader]::Parse($XamlGlass) }
    $global:MS.Bar = $bar; $global:MS.Dock = $dock; $global:MS.LP = $lp; $global:MS.Glass = $glass; $global:MS.Ghost = $ghost
    $global:MS.GhostRoot = $ghost.FindName('GhostRoot')
    $global:MS.DockCanvas = $dock.FindName('DockCanvas'); $global:MS.Pill = $dock.FindName('Pill'); $global:MS.PillRing = $dock.FindName('PillRing')
    $global:MS.Shine = $dock.FindName('Shine')
    $global:MS.Tip = $dock.FindName('Tip'); $global:MS.TipText = $dock.FindName('TipText')
    $global:MS.LPPanel = $lp.FindName('TilePanel'); $global:MS.LPSearch = $lp.FindName('SearchBox'); $global:MS.LPHint = $lp.FindName('SearchHint')
    $global:MS.LPSearchBorder = $lp.FindName('SearchBorder'); $global:MS.LPDots = $lp.FindName('Dots'); $global:MS.LPContent = $lp.FindName('LContent')

    $global:MS.DockTT = New-Object System.Windows.Media.TranslateTransform
    $dock.FindName('DockRoot').RenderTransform = $global:MS.DockTT
    $global:MS.LPScale = New-Object System.Windows.Media.ScaleTransform
    $global:MS.LPContent.RenderTransform = $global:MS.LPScale

    # Native window handles and styles: no focus stealing, hidden from Alt-Tab
    $hb = (New-Object System.Windows.Interop.WindowInteropHelper $bar).EnsureHandle()
    $hd = (New-Object System.Windows.Interop.WindowInteropHelper $dock).EnsureHandle()
    $hl = (New-Object System.Windows.Interop.WindowInteropHelper $lp).EnsureHandle()
    $hgh = (New-Object System.Windows.Interop.WindowInteropHelper $ghost).EnsureHandle()
    foreach ($h in @($hb, $hd)) { [void][W]::SetWindowLong($h, -20, ([W]::GetWindowLong($h, -20) -bor 0x08000000 -bor 0x80)) }
    [void][W]::SetWindowLong($hl, -20, ([W]::GetWindowLong($hl, -20) -bor 0x80))
    [void][W]::SetWindowLong($hgh, -20, ([W]::GetWindowLong($hgh, -20) -bor 0x08000000 -bor 0x80 -bor 0x20))   # click-through drag icon
    $global:MS.BarHwnd = $hb
    if ($glass) {
        $hg = (New-Object System.Windows.Interop.WindowInteropHelper $glass).EnsureHandle()
        [void][W]::SetWindowLong($hg, -20, ([W]::GetWindowLong($hg, -20) -bor 0x08000000 -bor 0x80 -bor 0x20))   # click-through
        $global:MS.GlassHwnd = $hg
    }

    # Backdrop blur (falls back to a solid fill if Windows refuses it). Dock: dark obsidian tint, strength from DockTintAlpha.
    if ($glassOn) {
        if (-not (Apply-Glass $bar $hb 0xB4)) { $bar.Background = Br '#F2141720' }
        if (-not (Apply-Glass $lp $hl 0xC8)) { $lp.Background = Br '#F20C0F14' }
        $hex = [string]$global:MS.Cfg.DockTint
        $tr = [Convert]::ToByte($hex.Substring(0, 2), 16); $tg = [Convert]::ToByte($hex.Substring(2, 2), 16); $tb = [Convert]::ToByte($hex.Substring(4, 2), 16)
        if (-not (Apply-Glass $glass $global:MS.GlassHwnd $global:MS.Cfg.DockTintAlpha $tr $tg $tb)) { $glass = $null; $global:MS.Glass = $null }
        elseif ($mode -eq 'blur') { $glass.Background = Br ('#' + ('{0:X2}' -f [int]$global:MS.Cfg.DockTintAlpha) + $hex) }
    }
    if (-not $global:MS.Glass) {
        # no blur available: honest fallback is a mostly opaque dark pill
        $global:MS.Pill.Background = Br '#E0101216'
        $sh = New-Object System.Windows.Media.Effects.DropShadowEffect
        $sh.BlurRadius = 18; $sh.ShadowDepth = 4; $sh.Opacity = 0.4
        $global:MS.Pill.Effect = $sh
    }

    # Hover and pressed feedback for bar buttons
    foreach ($nm in 'StartBtn', 'AppBtn', 'TrayBtn', 'BtBtn', 'NetBtn', 'VolBtn', 'BatBtn', 'ClockBtn') {
        $b = $bar.FindName($nm)
        $b.Add_MouseEnter({ param($s, $e) $s.Background = Br '#22FFFFFF' })
        $b.Add_MouseLeave({ param($s, $e) $s.Background = Br '#00000000' })
        $b.Add_PreviewMouseLeftButtonDown({ param($s, $e) $s.Background = Br '#3DFFFFFF' })
        $b.Add_MouseLeftButtonUp({ param($s, $e) $s.Background = Br '#22FFFFFF' })
    }
    $bar.FindName('StartBtn').Add_MouseLeftButtonUp({ [W]::Chord([byte[]](0x5B)) })
    $bar.FindName('AppBtn').Add_MouseLeftButtonUp({ param($s, $e) Mac-Menu $s })
    # the ^ button: Win+B focuses the tray's "show hidden icons" arrow, Enter then opens it
    $bar.FindName('TrayBtn').Add_MouseLeftButtonUp({ [W]::Chord([byte[]](0x5B, 0x42)); Invoke-Later 320 { [W]::Chord([byte[]](0x0D)) } })
    # clock: the normal Windows calendar / agenda flyout (Win+Alt+D)
    $bar.FindName('ClockBtn').Add_MouseLeftButtonUp({ [W]::Chord([byte[]](0x5B, 0x12, 0x44)) })
    $bar.FindName('BtBtn').Add_MouseLeftButtonUp({ param($s, $e) Radio-Click $s })
    $bar.FindName('NetBtn').Add_MouseLeftButtonUp({ param($s, $e) Radio-Click $s })
    $bar.FindName('BatBtn').Add_MouseLeftButtonUp({ Start-Process 'ms-settings:batterysaver' })
    $vb = $bar.FindName('VolBtn')
    $vb.ToolTip = 'Click: mute / unmute. Mouse wheel: volume. Right-click: sound settings'
    $vb.Add_MouseLeftButtonUp({ try { [Vol]::SetMute(-not [Vol]::GetMute()) } catch { Log "mute: $_" }; Update-Volume })
    $vb.Add_MouseRightButtonUp({ Start-Process 'ms-settings:sound' })
    $vb.Add_MouseWheel({ param($s, $e)
        try { [Vol]::Set([Vol]::Get() + $(if ($e.Delta -gt 0) { 0.05 } else { -0.05 })) } catch { Log "volume: $_" }
        Update-Volume })

    # Launchpad: keyboard, wheel paging, click-outside-to-close, press-and-move to drag an app to the Dock
    $lp.Add_PreviewKeyDown({ param($s, $e)
        switch ([string]$e.Key) {
            'Escape'   { $e.Handled = $true; Hide-Launchpad }
            'Return'   { $f = $global:MS.Filtered; if ($f.Count -gt 0) { $e.Handled = $true; Launch-App $f[[int]$global:MS.Sel].Tag (Shift-Down) } }
            'Left'     { $e.Handled = $true; Move-Sel (-1) }
            'Right'    { $e.Handled = $true; Move-Sel 1 }
            'Up'       { $e.Handled = $true; Move-Sel (-[int]$global:MS.Cols) }
            'Down'     { $e.Handled = $true; Move-Sel ([int]$global:MS.Cols) }
            'PageUp'   { $e.Handled = $true; Move-Sel (-[int]$global:MS.PerPage) }
            'PageDown' { $e.Handled = $true; Move-Sel ([int]$global:MS.PerPage) }
        } })
    $lp.Add_PreviewMouseWheel({ param($s, $e)
        $e.Handled = $true
        $now = [DateTime]::UtcNow
        if ($global:MS.WheelAt -and ($now - $global:MS.WheelAt).TotalMilliseconds -lt 220) { return }
        $global:MS.WheelAt = $now
        if ($e.Delta -lt 0) { Move-Sel ([int]$global:MS.PerPage) } else { Move-Sel (-[int]$global:MS.PerPage) } })
    $lp.Add_PreviewMouseLeftButtonDown({ param($s, $e) if (-not (Is-InsideLP $e.OriginalSource)) { $e.Handled = $true; Hide-Launchpad } })
    $lp.Add_PreviewMouseRightButtonDown({ param($s, $e) if (-not (Is-InsideLP $e.OriginalSource)) { $e.Handled = $true; Hide-Launchpad } })
    $lp.Add_PreviewMouseLeftButtonUp({ $global:MS.LPPress = $null })
    $lp.Add_PreviewMouseMove({ param($s, $e)
        $p = $global:MS.LPPress
        if ($p -and $e.LeftButton -eq 'Pressed' -and -not $global:MS.Drag) {
            $pt = New-Object NPoint; [void][W]::GetCursorPos([ref]$pt)
            $dx = $pt.X - $p.X; $dy = $pt.Y - $p.Y
            if ([math]::Sqrt($dx * $dx + $dy * $dy) / $global:MS.Scale -gt 12) { $global:MS.LPPress = $null; Start-LPDrag $p.Tile }
        } })
    $lp.Add_Deactivated({ if (-not $global:MS.Drag) { Hide-Launchpad } })
    $global:MS.LPSearch.Add_TextChanged({ Filter-Launchpad })
    $global:MS.LPSearch.Add_GotFocus({ $global:MS.LPSearchBorder.BorderBrush = Br '#40FFFFFF' })
    $global:MS.LPSearch.Add_LostFocus({ $global:MS.LPSearchBorder.BorderBrush = Br '#26FFFFFF' })

    # Dock mouse tracking (magnification) + the single render-synchronised frame loop
    $dock.Add_MouseMove({ if (-not $global:MS.Drag) { $global:MS.PointerX = [System.Windows.Input.Mouse]::GetPosition($global:MS.DockCanvas).X; Start-Frame } })
    $dock.Add_MouseLeave({ $global:MS.PointerX = [double]::NaN; Start-Frame })
    $global:MS.DockTimer = [System.Windows.Threading.DispatcherTimer]::new([System.Windows.Threading.DispatcherPriority]::Render)
    $global:MS.DockTimer.Interval = [TimeSpan]::FromMilliseconds(8)
    $global:MS.DockTimer.Add_Tick({
        $ms = $global:MS
        $now = $ms.Clock.Elapsed.TotalSeconds
        $dt = [math]::Min(0.05, $now - $ms.LastT); $ms.LastT = $now
        $busy = Step-Slides
        $ok = Layout-Dock $true $dt
        if ($ok -and -not $busy -and [double]::IsNaN($ms.PointerX) -and -not $ms.Drag) { $ms.DockTimer.Stop() } })
    $global:MS.DragTimer = New-Object System.Windows.Threading.DispatcherTimer
    $global:MS.DragTimer.Interval = [TimeSpan]::FromMilliseconds(16)
    $global:MS.DragTimer.Add_Tick({ try { Drag-Tick } catch { Log "drag: $_"; try { End-Drag $true } catch { }; $global:MS.Drag = $null; $global:MS.DragTimer.Stop() } })
    $global:MS.JobTimer = New-Object System.Windows.Threading.DispatcherTimer
    $global:MS.JobTimer.Interval = [TimeSpan]::FromMilliseconds(100)
    $global:MS.JobTimer.Add_Tick({ try { Poll-Jobs } catch { Log "jobs: $_" } })
    $global:MS.ClickTimer = New-Object System.Windows.Threading.DispatcherTimer
    $global:MS.ClickTimer.Add_Tick({ param($s, $e) $s.Stop(); Toggle-Radio ([string]$s.Tag) })

    # Global hotkeys
    $hk1 = Parse-Hotkey $global:MS.Cfg.LaunchpadHotkey
    $hk2 = Parse-Hotkey $global:MS.Cfg.QuitHotkey
    if (-not [W]::RegisterHotKey($hb, 1, $hk1.Mod, $hk1.Vk)) { Log "Could not register Launchpad hotkey $($global:MS.Cfg.LaunchpadHotkey)" }
    if (-not [W]::RegisterHotKey($hb, 2, $hk2.Mod, $hk2.Vk)) { Log "Could not register Quit hotkey $($global:MS.Cfg.QuitHotkey)" }
    $hook = [System.Windows.Interop.HwndSourceHook]{
        param($hwnd, $msg, $wp, $lpar, [ref]$handled)
        if ($msg -eq 0x0312) {
            $id = $wp.ToInt32()
            if ($id -eq 1) { $null = Toggle-Launchpad } elseif ($id -eq 2) { $null = Quit-Shell }
            $handled.Value = $true
        }
        return [IntPtr]::Zero
    }
    [System.Windows.Interop.HwndSource]::FromHwnd($hb).AddHook($hook)

    # Tray icon: Launchpad / Settings / Restart / Restore taskbar / Startup / Quit
    $ni = New-Object System.Windows.Forms.NotifyIcon
    try { $ni.Icon = Make-AppIcon } catch { $ni.Icon = [System.Drawing.SystemIcons]::Application }
    $ni.Text = 'MacShell'
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    [void]$menu.Items.Add('Open Launchpad', $null, { Toggle-Launchpad })
    [void]$menu.Items.Add('Settings...', $null, { Show-Settings })
    $miStart = New-Object System.Windows.Forms.ToolStripMenuItem 'Start at sign-in'
    $miStart.CheckOnClick = $true
    $miStart.Add_Click({ param($s, $e) Set-Startup ([bool]$s.Checked) })
    [void]$menu.Items.Add($miStart)
    $global:MS.MiStart = $miStart
    $menu.Add_Opening({ $global:MS.MiStart.Checked = (Test-Startup) })
    [void]$menu.Items.Add('Restore Windows taskbar', $null, { App-Act 'restoretb' })
    [void]$menu.Items.Add('Restart MacShell', $null, { Restart-Shell })
    [void]$menu.Items.Add('Quit MacShell', $null, { Quit-Shell })
    $ni.ContextMenuStrip = $menu
    $ni.Add_DoubleClick({ Show-Settings })
    $ni.Visible = $true
    $global:MS.Ni = $ni

    # Initial state: bars hidden when their auto-hide is on
    $global:MS.BarShown = (-not $global:MS.Cfg.AutoHideBar)
    $global:MS.DockShown = (-not $global:MS.Cfg.AutoHideDock)
    if ($global:MS.Cfg.HideTaskbar) { Hide-Taskbar }
    Reposition
    Update-Running; Refresh-Dock; Update-Status
    $bar.FindName('ClockText').Text = (Get-Date).ToString('ddd d MMM  h:mm tt')
    if ($global:MS.Glass) { $global:MS.Glass.Show() }
    $bar.Show(); $dock.Show()
    Raise-Dock
    Reposition   # the working area changes once the taskbar is hidden

    # Timers: one 25 ms edge timer (no per-window timers), one 500 ms housekeeping timer
    $edge = New-Object System.Windows.Threading.DispatcherTimer
    $edge.Interval = [TimeSpan]::FromMilliseconds(25)
    $edge.Add_Tick({ try { Tick-Edges } catch { Log "edges: $_" } })
    $edge.Start()

    $slow = New-Object System.Windows.Threading.DispatcherTimer
    $slow.Interval = [TimeSpan]::FromMilliseconds(500)
    $slow.Add_Tick({
        try {
            $global:MS.Tick = [int]$global:MS.Tick + 1
            $name = Get-ActiveName
            $an = $global:MS.Bar.FindName('AppName')
            if ($an.Text -ne $name) {
                $an.Text = $name
                $global:MS.Bar.Topmost = $false; $global:MS.Bar.Topmost = $true
                Raise-Dock
            }
            $global:MS.Fullscreen = Test-Fullscreen
            $global:MS.Bar.FindName('ClockText').Text = (Get-Date).ToString('ddd d MMM  h:mm tt')
            if ($global:MS.Tick % 2 -eq 0) { Update-Running; Refresh-Dock }
            if ($global:MS.Tick % 6 -eq 0) {
                Update-Status
                Check-Taskbar
                $scr = [System.Windows.Forms.Screen]::PrimaryScreen
                if ("$($scr.Bounds.Width)x$($scr.Bounds.Height)/$($scr.WorkingArea.Bottom)" -ne $global:MS.Geo) { Reposition }
            }
        } catch { Log "slow tick: $_" }
    })
    $slow.Start()

    # Warm the Launchpad icon cache when idle so the first open is instant
    [void]$app.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::ApplicationIdle, [Action]{ try { Build-Launchpad } catch { Log "launchpad build: $_" } })

    [void]$app.Run()
} catch {
    Log ("fatal: " + $_.Exception.ToString())
    try { [void][System.Windows.MessageBox]::Show("MacShell could not start:`n$($_.Exception.Message)`n`nYour normal Windows desktop is unchanged. Details: $AppDir\error.log", 'MacShell') } catch {}
} finally {
    # clean shutdown: give the Windows taskbar back no matter how we got here
    try { Restore-Taskbar } catch {}
    try { [W]::UnregisterHotKey($global:MS.BarHwnd, 1) | Out-Null; [W]::UnregisterHotKey($global:MS.BarHwnd, 2) | Out-Null } catch {}
    try { $global:MS.Ni.Dispose() } catch {}
    try { $mutex.ReleaseMutex() } catch {}
}

