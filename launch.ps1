param(
    [string]$HtmlPath = "pomodoro.html",
    [int]$Width = 900,
    [int]$Height = 620
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$fullPath = Join-Path $scriptDir $HtmlPath

if (-not (Test-Path $fullPath)) {
    Write-Error "HTML file not found: $fullPath"
    exit 1
}

$fileUrl = "file:///$($fullPath -replace '\\', '/' -replace ' ', '%20')"

# Find a compatible browser (Edge first, then Chrome)
$browserPath = $null
$edgePaths = @(
    "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
    "C:\Program Files\Microsoft\Edge\Application\msedge.exe",
    "${env:LOCALAPPDATA}\Microsoft\Edge\Application\msedge.exe"
)
$chromePaths = @(
    "C:\Program Files\Google\Chrome\Application\chrome.exe",
    "C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
    "${env:LOCALAPPDATA}\Google\Chrome\Application\chrome.exe"
)

foreach ($p in $edgePaths) {
    if (Test-Path $p) { $browserPath = $p; break }
}
if (-not $browserPath) {
    foreach ($p in $chromePaths) {
        if (Test-Path $p) { $browserPath = $p; break }
    }
}

if (-not $browserPath) {
    Write-Warning "Edge/Chrome not found. Opening in default browser (no always-on-top)."
    Start-Process $fullPath
    exit 0
}

Write-Host "Launching Pomodoro Timer..." -ForegroundColor Green

$proc = Start-Process -FilePath $browserPath `
    -ArgumentList "--app=$fileUrl", "--new-window", "--window-size=$Width,$Height" `
    -PassThru

# Wait for window to materialize
Start-Sleep -Milliseconds 2000

# P/Invoke definitions for Win32 window manipulation
$pinvoke = @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public class Win32Window {
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SetWindowPos(
        IntPtr hWnd,
        IntPtr hWndInsertAfter,
        int X, int Y, int cx, int cy,
        uint uFlags
    );

    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    public static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
    public const uint SWP_NOMOVE = 0x0002;
    public const uint SWP_NOSIZE = 0x0001;
    public const uint SWP_SHOWWINDOW = 0x0040;
}
'@

if (-not ([System.Management.Automation.PSTypeName]'Win32Window').Type) {
    Add-Type -TypeDefinition $pinvoke
}

$targetPid = $proc.Id
$foundHwnd = [IntPtr]::Zero

$callback = {
    param([IntPtr]$hWnd, [IntPtr]$lParam)
    $pid = 0
    [Win32Window]::GetWindowThreadProcessId($hWnd, [ref]$pid)
    if ($pid -eq $targetPid) {
        $sb = New-Object System.Text.StringBuilder(256)
        [Win32Window]::GetWindowText($hWnd, $sb, 256)
        $title = $sb.ToString()
        if ($title -and $title -ne "") {
            $script:foundHwnd = $hWnd
            return $false
        }
    }
    return $true
}

$foundHwnd = [IntPtr]::Zero
[Win32Window]::EnumWindows($callback, [IntPtr]::Zero)

if ($foundHwnd -ne [IntPtr]::Zero) {
    $result = [Win32Window]::SetWindowPos(
        $foundHwnd,
        [Win32Window]::HWND_TOPMOST,
        0, 0, 0, 0,
        [Win32Window]::SWP_NOMOVE -bor
        [Win32Window]::SWP_NOSIZE -bor
        [Win32Window]::SWP_SHOWWINDOW
    )
    if ($result) {
        Write-Host "Pomodoro Timer is running and pinned on top." -ForegroundColor Green
    } else {
        Write-Warning "Could not set window to always-on-top. Timer launched but not pinned."
    }
} else {
    Write-Warning "Launched but could not find the window to pin. The timer should still be running."
}
