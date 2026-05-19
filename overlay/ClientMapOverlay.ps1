Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$script:BaseDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:StatePath = Join-Path $script:BaseDir "clientmap_overlay.json"
$script:LogPath = Join-Path $script:BaseDir "clientmap_overlay.log"
function Write-OverlayLog($message) {
    try {
        Add-Content -LiteralPath $script:LogPath -Value ("{0:u} {1}" -f [datetime]::UtcNow, $message)
    } catch {
    }
}
Write-OverlayLog "start pid=$PID"
$script:State = $null
$script:LastStateWriteUtc = [datetime]::MinValue
$script:BackBuffer = $null
$script:LastClientSize = [System.Drawing.Size]::Empty
$script:StartedUtc = [datetime]::UtcNow
$script:GameSeen = $false
$createdNew = $false
$script:Mutex = New-Object System.Threading.Mutex($true, "Global\ClientMapOverlay", [ref]$createdNew)
if (-not $createdNew) {
    Write-OverlayLog "exit existing instance detected"
    return
}
Write-OverlayLog "mutex acquired"

$native = @"
using System;
using System.Runtime.InteropServices;
public class OverlayForm : System.Windows.Forms.Form {
    protected override bool ShowWithoutActivation {
        get { return true; }
    }
    public OverlayForm() {
        this.SetStyle(
            System.Windows.Forms.ControlStyles.AllPaintingInWmPaint |
            System.Windows.Forms.ControlStyles.UserPaint |
            System.Windows.Forms.ControlStyles.OptimizedDoubleBuffer |
            System.Windows.Forms.ControlStyles.ResizeRedraw,
            true);
        this.UpdateStyles();
    }
}
public static class Win32 {
    public const int GWL_EXSTYLE = -20;
    public const int WS_EX_TRANSPARENT = 0x20;
    public const int WS_EX_LAYERED = 0x80000;
    public const int WS_EX_TOOLWINDOW = 0x80;
    public const int WS_EX_NOACTIVATE = 0x08000000;
    public static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
    public const UInt32 SWP_NOSIZE = 0x0001;
    public const UInt32 SWP_NOMOVE = 0x0002;
    public const UInt32 SWP_NOACTIVATE = 0x0010;
    public const UInt32 SWP_SHOWWINDOW = 0x0040;
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll", SetLastError=true)] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, UInt32 uFlags);
}
public struct RECT {
    public int Left;
    public int Top;
    public int Right;
    public int Bottom;
}
"@
Add-Type -TypeDefinition $native -ReferencedAssemblies System.Windows.Forms,System.Drawing
Write-OverlayLog "native types loaded"

function Get-GameProcess {
    Get-Process -Name "MISERY-Win64-Shipping" -ErrorAction SilentlyContinue |
        Select-Object -First 1
}

function Test-MapRequested {
    Read-State
    if ($null -eq $script:State) { return $false }
    return (($script:State.fullscreen -and $script:State.fullscreen.open) -or ($script:State.minimap -and $script:State.minimap.open))
}

function Test-GameActive($game) {
    if ($null -eq $game) { return $false }
    if ($game.MainWindowHandle -ne 0 -and [Win32]::IsIconic($game.MainWindowHandle)) {
        return $false
    }
    $foreground = [Win32]::GetForegroundWindow()
    if ($foreground -eq [IntPtr]::Zero) { return $false }
    [uint32]$foregroundPid = 0
    [Win32]::GetWindowThreadProcessId($foreground, [ref]$foregroundPid) | Out-Null
    $miseryIds = Get-Process -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like "MISERY*" } |
        ForEach-Object { [int]$_.Id }
    return $miseryIds -contains [int]$foregroundPid
}

function Sync-ToGameWindow($form) {
    $game = Get-GameProcess
    $mapRequested = Test-MapRequested
    if ($null -eq $game) {
        if ($script:GameSeen -or (([datetime]::UtcNow - $script:StartedUtc).TotalSeconds -gt 20)) {
            $form.Close()
        } elseif ($form.Visible) {
            $form.Hide()
        }
        return
    }

    $script:GameSeen = $true
    if (-not $mapRequested) {
        if ($form.Visible) { $form.Hide() }
        return
    }

    if (-not (Test-GameActive $game)) {
        if ($form.Visible) { $form.Hide() }
        return
    }

    $rect = New-Object RECT
    if ($game.MainWindowHandle -eq 0 -or -not [Win32]::GetWindowRect($game.MainWindowHandle, [ref]$rect)) {
        $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        $rect.Left = $screen.Left
        $rect.Top = $screen.Top
        $rect.Right = $screen.Right
        $rect.Bottom = $screen.Bottom
    }
    $width = [Math]::Max(1, $rect.Right - $rect.Left)
    $height = [Math]::Max(1, $rect.Bottom - $rect.Top)
    if ($form.Left -ne $rect.Left -or $form.Top -ne $rect.Top -or $form.Width -ne $width -or $form.Height -ne $height) {
        $form.SetBounds($rect.Left, $rect.Top, $width, $height)
    }
    if (-not $form.Visible) { $form.Show() }
    [Win32]::SetWindowPos($form.Handle, [Win32]::HWND_TOPMOST, $rect.Left, $rect.Top, $width, $height, [Win32]::SWP_NOACTIVATE -bor [Win32]::SWP_SHOWWINDOW) | Out-Null
}

function Read-State {
    if (-not (Test-Path -LiteralPath $script:StatePath -PathType Leaf)) { return }
    try {
        $writeTime = [System.IO.File]::GetLastWriteTimeUtc($script:StatePath)
        if ($writeTime -le $script:LastStateWriteUtc -and $null -ne $script:State) { return }
        $raw = Get-Content -LiteralPath $script:StatePath -Raw -ErrorAction Stop
        if (-not [string]::IsNullOrWhiteSpace($raw)) {
            $script:State = $raw | ConvertFrom-Json
            $script:LastStateWriteUtc = $writeTime
        }
    } catch {
    }
}

function Project-Cell($cell, $player, [double]$originX, [double]$originY, [double]$scale, [double]$cellSize) {
    $cx = (($cell.x + 0.5) * $cellSize)
    $cy = (($cell.y + 0.5) * $cellSize)
    return Project-World $cx $cy $player $originX $originY $scale $script:CurrentRotateWithPlayer
}

function Project-World([double]$x, [double]$y, $player, [double]$originX, [double]$originY, [double]$scale, [bool]$rotateWithPlayer) {
    $dx = $x - [double]$player.x
    $dy = $y - [double]$player.y
    if ($rotateWithPlayer) {
        $rad = -([double]$player.heading) * [Math]::PI / 180.0
        $cos = [Math]::Cos($rad)
        $sin = [Math]::Sin($rad)
        $rx = $dx * $cos - $dy * $sin
        $ry = $dx * $sin + $dy * $cos
        $dx = $rx
        $dy = $ry
    }
    [PSCustomObject]@{
        X = $originX + ($dx * $scale)
        Y = $originY + ($dy * $scale)
    }
}

function Clamp-ToRect([double]$x, [double]$y, [System.Drawing.RectangleF]$rect, [double]$padding) {
    $minX = $rect.X + $padding
    $maxX = $rect.X + $rect.Width - $padding
    $minY = $rect.Y + $padding
    $maxY = $rect.Y + $rect.Height - $padding
    $cx = [Math]::Max($minX, [Math]::Min($maxX, $x))
    $cy = [Math]::Max($minY, [Math]::Min($maxY, $y))
    [PSCustomObject]@{
        X = $cx
        Y = $cy
        Edge = ([Math]::Abs($cx - $x) -gt 0.001 -or [Math]::Abs($cy - $y) -gt 0.001)
    }
}

function Draw-Cardinals($g, [System.Drawing.RectangleF]$rect, [bool]$large) {
    $font = New-Object System.Drawing.Font "Segoe UI", $(if ($large) { 13 } else { 10 }), ([System.Drawing.FontStyle]::Bold)
    $brush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(235, 220, 255, 255))
    $shadow = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(185, 0, 0, 0))
    $fmt = New-Object System.Drawing.StringFormat
    $fmt.Alignment = [System.Drawing.StringAlignment]::Center
    $fmt.LineAlignment = [System.Drawing.StringAlignment]::Center
    $labels = @(
        @("N", $rect.X + $rect.Width / 2, $rect.Y - 13),
        @("S", $rect.X + $rect.Width / 2, $rect.Y + $rect.Height + 13),
        @("O", $rect.X - 13, $rect.Y + $rect.Height / 2),
        @("E", $rect.X + $rect.Width + 13, $rect.Y + $rect.Height / 2)
    )
    foreach ($label in $labels) {
        $box = New-Object System.Drawing.RectangleF ([float]([double]$label[1] - 10), [float]([double]$label[2] - 8), 20, 16)
        $shadowBox = New-Object System.Drawing.RectangleF ($box.X + 1, $box.Y + 1, $box.Width, $box.Height)
        $g.DrawString([string]$label[0], $font, $shadow, $shadowBox, $fmt)
        $g.DrawString([string]$label[0], $font, $brush, $box, $fmt)
    }
    $fmt.Dispose()
    $font.Dispose()
    $brush.Dispose()
    $shadow.Dispose()
}

function Draw-Map($g, $view, [System.Drawing.RectangleF]$rect, [bool]$large, [string]$mapMode) {
    if ($null -eq $view -or $null -eq $view.player) { return }
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $panel = New-Object System.Drawing.Drawing2D.LinearGradientBrush $rect, ([System.Drawing.Color]::FromArgb(215, 8, 13, 16)), ([System.Drawing.Color]::FromArgb(205, 21, 31, 31)), 45
    $border = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(235, 84, 230, 215), 2)
    $innerBorder = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(120, 190, 255, 235), 1)
    $g.FillRectangle($panel, $rect)
    $g.DrawRectangle($border, $rect.X, $rect.Y, $rect.Width, $rect.Height)
    $g.DrawRectangle($innerBorder, $rect.X + 4, $rect.Y + 4, $rect.Width - 8, $rect.Height - 8)

    $radius = [Math]::Max([double]$view.viewRadius, 1.0)
    $zoom = [Math]::Max([double]$view.zoom, 0.1)
    $scale = ([Math]::Min($rect.Width, $rect.Height) / 2.0) / $radius * $zoom
    $cellSize = [double]$script:State.cellSize
    if ($cellSize -le 0) { $cellSize = 500.0 }
    $cellPx = [Math]::Max($(if ($large) { 4 } else { 2 }), $cellSize * $scale)
    $ox = $rect.X + $rect.Width / 2
    $oy = $rect.Y + $rect.Height / 2
    $script:CurrentRotateWithPlayer = $view.rotateWithPlayer -eq $true

    $floorBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb($(if ($large) { 92 } else { 55 }), 28, 42, 36))
    $g.FillRectangle($floorBrush, $rect)
    $floorBrush.Dispose()

    $gridPen = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(48, 150, 210, 195), 1)
    $ringPen = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(70, 92, 235, 215), 1)
    for ($gx = $rect.X + 32; $gx -lt $rect.X + $rect.Width; $gx += 32) {
        $g.DrawLine($gridPen, [float]$gx, [float]$rect.Y, [float]$gx, [float]($rect.Y + $rect.Height))
    }
    for ($gy = $rect.Y + 32; $gy -lt $rect.Y + $rect.Height; $gy += 32) {
        $g.DrawLine($gridPen, [float]$rect.X, [float]$gy, [float]($rect.X + $rect.Width), [float]$gy)
    }
    foreach ($r in @(0.28, 0.48, 0.68, 0.86)) {
        $d = [float]([Math]::Min($rect.Width, $rect.Height) * $r)
        $g.DrawEllipse($ringPen, [float]($ox - $d / 2), [float]($oy - $d / 2), $d, $d)
    }

    $activeMap = if ([string]::IsNullOrWhiteSpace($mapMode)) { [string]$view.activeMap } else { $mapMode }
    if ([string]::IsNullOrWhiteSpace($activeMap)) { $activeMap = "exploration" }
    if ($activeMap -eq "exploration") {
        foreach ($cell in @($view.fog.cells)) {
            $pt = Project-Cell $cell $view.player $ox $oy $scale $cellSize
            if ($pt.X -lt $rect.X -or $pt.X -gt ($rect.X + $rect.Width) -or $pt.Y -lt $rect.Y -or $pt.Y -gt ($rect.Y + $rect.Height)) { continue }
            $color = if ($cell.v -eq "active_vision") {
                [System.Drawing.Color]::FromArgb(150, 45, 235, 210)
            } elseif ($cell.v -eq "explored") {
                [System.Drawing.Color]::FromArgb(115, 80, 130, 135)
            } else {
                [System.Drawing.Color]::FromArgb(175, 0, 0, 0)
            }
            $brush = New-Object System.Drawing.SolidBrush $color
            $g.FillRectangle($brush, [float]($pt.X - $cellPx / 2), [float]($pt.Y - $cellPx / 2), [float]$cellPx, [float]$cellPx)
            $brush.Dispose()
        }
    }

    foreach ($object in @($view.objects)) {
        $opt = Project-World ([double]$object.x) ([double]$object.y) $view.player $ox $oy $scale ($view.rotateWithPlayer -eq $true)
        $sx = $opt.X
        $sy = $opt.Y
        if ($sx -lt $rect.X -or $sx -gt ($rect.X + $rect.Width) -or $sy -lt $rect.Y -or $sy -gt ($rect.Y + $rect.Height)) { continue }
        $kind = [string]$object.kind
        $color = $null
        if ($object.color) {
            $alpha = [Math]::Max(0, [Math]::Min(255, [int]([double]$object.color.a * 255)))
            $red = [Math]::Max(0, [Math]::Min(255, [int]([double]$object.color.r * 255)))
            $green = [Math]::Max(0, [Math]::Min(255, [int]([double]$object.color.g * 255)))
            $blue = [Math]::Max(0, [Math]::Min(255, [int]([double]$object.color.b * 255)))
            $color = [System.Drawing.Color]::FromArgb($alpha, $red, $green, $blue)
        }
        if ($null -eq $color) {
            $color = switch ($kind) {
                "wall" { [System.Drawing.Color]::FromArgb(225, 210, 210, 210); break }
                "building" { [System.Drawing.Color]::FromArgb(210, 166, 166, 166); break }
                "road" { [System.Drawing.Color]::FromArgb(200, 90, 90, 90); break }
                "safezone" { [System.Drawing.Color]::FromArgb(210, 50, 180, 80); break }
                "danger" { [System.Drawing.Color]::FromArgb(220, 205, 38, 26); break }
                "water" { [System.Drawing.Color]::FromArgb(210, 38, 89, 204); break }
                "poi" { [System.Drawing.Color]::FromArgb(220, 217, 179, 51); break }
                "structure" { [System.Drawing.Color]::FromArgb(210, 135, 170, 210); break }
                "floor" { [System.Drawing.Color]::FromArgb(95, 90, 110, 95); break }
                "path" { [System.Drawing.Color]::FromArgb(160, 165, 135, 80); break }
                "opening" { [System.Drawing.Color]::FromArgb(220, 255, 190, 90); break }
                default { [System.Drawing.Color]::FromArgb(160, 120, 150, 130) }
            }
        }
        $brush = New-Object System.Drawing.SolidBrush $color
        $baseSize = [Math]::Max([double]($object.w), [double]($object.h))
        if ($baseSize -le 0) { $baseSize = 80 }
        $size = [Math]::Max(2.0, [Math]::Min(10.0, $baseSize * $scale))
        if ($kind -eq "wall") { $size = [Math]::Max(4.0, $size) }
        if ($kind -eq "path" -or $kind -eq "road") { $size = [Math]::Max(3.0, [Math]::Min(6.0, $size)) }
        $g.FillRectangle($brush, [float]($sx - $size / 2), [float]($sy - $size / 2), [float]$size, [float]$size)
        $brush.Dispose()
    }

    foreach ($marker in @($view.markers)) {
        $mpt = Project-World ([double]$marker.x) ([double]$marker.y) $view.player $ox $oy $scale ($view.rotateWithPlayer -eq $true)
        $clamped = Clamp-ToRect $mpt.X $mpt.Y $rect 10
        $mx = $clamped.X
        $my = $clamped.Y
        $isDeath = ([string]$marker.kind -eq "death" -or [string]$marker.color -eq "yellow")
        $palette = @{
            red = [System.Drawing.Color]::FromArgb(255, 255, 64, 46)
            cyan = [System.Drawing.Color]::FromArgb(255, 26, 217, 255)
            green = [System.Drawing.Color]::FromArgb(255, 51, 242, 89)
            orange = [System.Drawing.Color]::FromArgb(255, 255, 148, 31)
            purple = [System.Drawing.Color]::FromArgb(255, 184, 89, 255)
            blue = [System.Drawing.Color]::FromArgb(255, 64, 115, 255)
            pink = [System.Drawing.Color]::FromArgb(255, 255, 97, 184)
            white = [System.Drawing.Color]::FromArgb(255, 242, 242, 230)
            lime = [System.Drawing.Color]::FromArgb(255, 158, 255, 31)
            yellow = [System.Drawing.Color]::FromArgb(255, 255, 226, 64)
        }
        $colorKey = [string]$marker.color
        $markerColor = if ($isDeath) { $palette.yellow } elseif ($palette.ContainsKey($colorKey)) { $palette[$colorKey] } else { [System.Drawing.Color]::FromArgb(255, 255, 100, 60) }
        $haloColor = [System.Drawing.Color]::FromArgb($(if ($isDeath) { 90 } else { 65 }), $markerColor.R, $markerColor.G, $markerColor.B)
        $halo = New-Object System.Drawing.SolidBrush $haloColor
        $g.FillEllipse($halo, [float]($mx - 9), [float]($my - 9), 18, 18)
        $halo.Dispose()
        $pen = New-Object System.Drawing.Pen ($markerColor, $(if ($isDeath) { 4 } else { 3 }))
        $cross = if ($clamped.Edge) { 5 } else { 6 }
        $g.DrawLine($pen, [float]($mx - $cross), [float]$my, [float]($mx + $cross), [float]$my)
        $g.DrawLine($pen, [float]$mx, [float]($my - $cross), [float]$mx, [float]($my + $cross))
        if ($clamped.Edge) {
            $edgeBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(210, 255, 100, 60))
            $g.FillEllipse($edgeBrush, [float]($mx - 3), [float]($my - 3), 6, 6)
            $edgeBrush.Dispose()
        }
        $pen.Dispose()
        if ($marker.slot -ne $null -and [int]$marker.slot -gt 0) {
            $font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
            $textBrush = New-Object System.Drawing.SolidBrush $markerColor
            $shadowBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(180, 0, 0, 0))
            $slotText = [string]([int]$marker.slot)
            $g.DrawString($slotText, $font, $shadowBrush, [float]($mx + 7), [float]($my - 13))
            $g.DrawString($slotText, $font, $textBrush, [float]($mx + 6), [float]($my - 14))
            $shadowBrush.Dispose()
            $textBrush.Dispose()
            $font.Dispose()
        }
    }

    $heading = if ($view.rotateWithPlayer -eq $true) { 0.0 } else { [double]$view.player.heading }
    $rad = $heading * [Math]::PI / 180.0
    $fx = [Math]::Cos($rad)
    $fy = [Math]::Sin($rad)
    $rx = -$fy
    $ry = $fx
    $arrowLen = $(if ($large) { 15.0 } else { 11.0 })
    $arrowWide = $(if ($large) { 6.0 } else { 5.0 })
    $points = New-Object 'System.Drawing.PointF[]' 3
    $points[0] = New-Object System.Drawing.PointF -ArgumentList ([float]($ox + $fx * $arrowLen)), ([float]($oy + $fy * $arrowLen))
    $points[1] = New-Object System.Drawing.PointF -ArgumentList ([float]($ox - $fx * 8 + $rx * $arrowWide)), ([float]($oy - $fy * 8 + $ry * $arrowWide))
    $points[2] = New-Object System.Drawing.PointF -ArgumentList ([float]($ox - $fx * 8 - $rx * $arrowWide)), ([float]($oy - $fy * 8 - $ry * $arrowWide))
    $playerBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 255, 240, 60))
    $playerPen = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(255, 20, 35, 30), 2)
    $g.FillPolygon($playerBrush, $points)
    $g.DrawPolygon($playerPen, $points)
    $playerBrush.Dispose()
    $playerPen.Dispose()

    Draw-Cardinals $g $rect $large

    $font = New-Object System.Drawing.Font "Segoe UI", $(if ($large) { 12 } else { 9 }), ([System.Drawing.FontStyle]::Bold)
    $textBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(235, 220, 255, 255))
    $label = "ClientMap $activeMap  cells=$($view.fog.explored)  markers=$(@($view.markers).Count)"
    $g.DrawString($label, $font, $textBrush, [float]($rect.X + 10), [float]($rect.Y + 8))
    $font.Dispose()
    $textBrush.Dispose()
    $gridPen.Dispose()
    $ringPen.Dispose()
    $panel.Dispose()
    $border.Dispose()
    $innerBorder.Dispose()
}

function Format-TimerTime([double]$seconds) {
    if ($seconds -lt 0) { $seconds = 0 }
    $total = [int][Math]::Floor($seconds)
    $m = [int][Math]::Floor($total / 60)
    $s = [int]($total % 60)
    return "{0:00}:{1:00}" -f $m, $s
}

function Draw-TimerPanel($g, $timer, [System.Drawing.RectangleF]$mapRect) {
    if ($null -eq $timer) { return }
    $x = $mapRect.X
    $y = $mapRect.Y + $mapRect.Height + 8
    $w = $mapRect.Width
    $h = 78
    $rect = New-Object System.Drawing.RectangleF ($x, $y, $w, $h)
    $panel = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(185, 5, 10, 12))
    $border = New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(210, 100, 230, 215), 1.5)
    $g.FillRectangle($panel, $rect)
    $g.DrawRectangle($border, [float]$rect.X, [float]$rect.Y, [float]$rect.Width, [float]$rect.Height)

    $remaining = [double]$timer.remainingSeconds
    $cycle = [double]$timer.cycleSeconds
    if ($cycle -le 0) { $cycle = [double]$timer.durationSeconds }
    $statusRaw = ([string]$timer.status).ToUpperInvariant()
    if ([string]::IsNullOrWhiteSpace($statusRaw)) { $statusRaw = "BUSCANDO" }
    $status = switch ($statusRaw) {
        "DETECTED" { "DETECTADO"; break }
        "ESTIMATING" { "ESTIMANDO"; break }
        "LEARNING" { "APRENDIENDO"; break }
        "SEARCHING" { "BUSCANDO"; break }
        default { $statusRaw }
    }
    $timeText = Format-TimerTime $remaining
    $cycleText = if ($cycle -gt 0) { Format-TimerTime $cycle } else { "--:--" }
    $confidence = [int][Math]::Max(0, [Math]::Min(100, [double]$timer.confidence))
    $candidateCount = [int][Math]::Max(0, [double]$timer.candidateCount)

    $fontBig = New-Object System.Drawing.Font("Segoe UI", 15, [System.Drawing.FontStyle]::Bold)
    $fontSmall = New-Object System.Drawing.Font("Segoe UI", 8, [System.Drawing.FontStyle]::Bold)
    $fontTiny = New-Object System.Drawing.Font("Segoe UI", 7, [System.Drawing.FontStyle]::Regular)
    $timeBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(245, 230, 255, 255))
    $mutedBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(210, 155, 210, 205))
    $accentBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(235, 255, 126, 92))
    $warnBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(235, 255, 226, 64))

    $g.DrawString($timeText, $fontBig, $timeBrush, [float]($x + 10), [float]($y + 6))
    $g.DrawString("Emission / nuclear blast", $fontSmall, $accentBrush, [float]($x + 98), [float]($y + 8))
    $g.DrawString(("{0}  ciclo {1}  conf {2}%" -f $status, $cycleText, $confidence), $fontSmall, $mutedBrush, [float]($x + 98), [float]($y + 24))

    $detail = [string]$timer.detail
    if ([string]::IsNullOrWhiteSpace($detail)) { $detail = "Buscando datos del evento" }
    if ($detail.Length -gt 45) { $detail = $detail.Substring(0, 45) + "..." }
    $source = [string]$timer.source
    if ([string]::IsNullOrWhiteSpace($source)) { $source = "runtime" }
    if ($source.Length -gt 20) { $source = $source.Substring(0, 20) }
    $g.DrawString($detail, $fontTiny, $warnBrush, [float]($x + 10), [float]($y + 49))
    $g.DrawString(("src {0}  cand {1}" -f $source, $candidateCount), $fontTiny, $mutedBrush, [float]($x + 10), [float]($y + 63))

    $warnBrush.Dispose()
    $accentBrush.Dispose()
    $mutedBrush.Dispose()
    $timeBrush.Dispose()
    $fontTiny.Dispose()
    $fontSmall.Dispose()
    $fontBig.Dispose()
    $border.Dispose()
    $panel.Dispose()
}

function Render-Overlay($g, [int]$w, [int]$h) {
    $g.Clear([System.Drawing.Color]::FromArgb(1, 0, 0, 0))
    Read-State
    if ($null -eq $script:State) {
        $font = New-Object System.Drawing.Font "Segoe UI", 14, ([System.Drawing.FontStyle]::Bold)
        $brush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(235, 220, 255, 255))
        $g.DrawString("ClientMap esperando datos...", $font, $brush, 24, 24)
        $font.Dispose()
        $brush.Dispose()
        return
    }
    if ($script:State.minimap -and $script:State.minimap.open) {
        $maxByWidth = [Math]::Min(290, [Math]::Max(230, [int]($w * 0.21)))
        $maxByHeight = [Math]::Min(290, [Math]::Max(230, [int]($h * 0.34)))
        $size = [Math]::Min($maxByWidth, $maxByHeight)
        $x = [float]($w - $size - 34)
        $rect = New-Object System.Drawing.RectangleF ($x, 34, $size, $size)
        Draw-Map $g $script:State.minimap $rect $false "exploration"
        Draw-TimerPanel $g $script:State.minimap.timer $rect
    }
}

$form = New-Object OverlayForm
Write-OverlayLog "form created"
$form.Text = "ClientMap Overlay"
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
$form.ShowInTaskbar = $false
$form.TopMost = $true
$form.BackColor = [System.Drawing.Color]::Black
$form.TransparencyKey = [System.Drawing.Color]::Black
$form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
$bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$form.Bounds = $bounds
$form.Opacity = 0.96

$form.Add_Shown({
    $style = [Win32]::GetWindowLong($form.Handle, [Win32]::GWL_EXSTYLE)
    [Win32]::SetWindowLong($form.Handle, [Win32]::GWL_EXSTYLE, $style -bor [Win32]::WS_EX_LAYERED -bor [Win32]::WS_EX_TRANSPARENT -bor [Win32]::WS_EX_TOOLWINDOW -bor [Win32]::WS_EX_NOACTIVATE) | Out-Null
})

$form.Add_Paint({
    param($sender, $e)
    $w = $form.ClientSize.Width
    $h = $form.ClientSize.Height
    if ($null -eq $script:BackBuffer -or $script:LastClientSize.Width -ne $w -or $script:LastClientSize.Height -ne $h) {
        if ($null -ne $script:BackBuffer) { $script:BackBuffer.Dispose() }
        $script:BackBuffer = New-Object System.Drawing.Bitmap $w, $h
        $script:LastClientSize = $form.ClientSize
    }
    $bg = [System.Drawing.Graphics]::FromImage($script:BackBuffer)
    Render-Overlay $bg $w $h
    $bg.Dispose()
    $e.Graphics.DrawImageUnscaled($script:BackBuffer, 0, 0)
})

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 50
$timer.Add_Tick({
    Sync-ToGameWindow $form
    if ($form.Visible) { $form.Invalidate() }
})
$timer.Start()
Write-OverlayLog "timer started"

$form.Add_Shown({ Sync-ToGameWindow $form })
Write-OverlayLog "application run"
[System.Windows.Forms.Application]::Run($form)
Write-OverlayLog "application exit"
