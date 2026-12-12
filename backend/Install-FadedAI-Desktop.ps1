[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $InstallRoot = (Join-Path $env:LOCALAPPDATA 'FadedAI/WindowsApp'),
    [string] $ShortcutDirectory = [Environment]::GetFolderPath('DesktopDirectory')
)

$ErrorActionPreference = 'Stop'

function Write-ShortcutIcon {
    param([string] $ImagePath, [string] $IconPath)

    Add-Type -AssemblyName System.Drawing
    $sizes = @(16, 24, 32, 48, 64, 128, 256)
    $source = [System.Drawing.Image]::FromFile($ImagePath)
    try {
        $images = foreach ($size in $sizes) {
            $bitmap = [System.Drawing.Bitmap]::new($size, $size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
            $png = [IO.MemoryStream]::new()
            try {
                $canvas = [System.Drawing.Graphics]::FromImage($bitmap)
                try {
                    $canvas.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                    $canvas.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
                    $canvas.DrawImage($source, 0, 0, $size, $size)
                } finally { $canvas.Dispose() }
                $bitmap.Save($png, [System.Drawing.Imaging.ImageFormat]::Png)
                ,$png.ToArray()
            } finally {
                $png.Dispose()
                $bitmap.Dispose()
            }
        }
    } finally { $source.Dispose() }

    $buffer = [IO.MemoryStream]::new()
    $ico = [IO.BinaryWriter]::new($buffer)
    try {
        $ico.Write([uint16]0)
        $ico.Write([uint16]1)
        $ico.Write([uint16]$sizes.Count)
        $offset = 6 + 16 * $sizes.Count
        for ($index = 0; $index -lt $sizes.Count; $index++) {
            # ICO encodes a 256-pixel dimension as zero.
            $dimension = [byte]($sizes[$index] % 256)
            $ico.Write($dimension)
            $ico.Write($dimension)
            $ico.Write([uint16]0)
            $ico.Write([uint16]1)
            $ico.Write([uint16]32)
            $ico.Write([uint32]$images[$index].Length)
            $ico.Write([uint32]$offset)
            $offset += $images[$index].Length
        }
        foreach ($image in $images) { $ico.Write([byte[]]$image) }
        [IO.File]::WriteAllBytes($IconPath, $buffer.ToArray())
    } finally { $ico.Dispose() }
}

$python = (Get-Command python.exe).Source
$pythonw = Join-Path (Split-Path -Parent $python) 'pythonw.exe'
if (-not (Test-Path -LiteralPath $pythonw -PathType Leaf)) {
    throw 'FadedAI kræver en almindelig Python 3.11 eller nyere installation med pythonw.exe.'
}
& $python -B -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)'
if ($LASTEXITCODE -ne 0) { throw 'FadedAI kræver Python 3.11 eller nyere.' }

$sourceFiles = @(
    'start_fadedai_desktop.pyw',
    'sweatcaster/desktop_app.py',
    'sweatcaster/desktop_agenda.py',
    'sweatcaster/desktop_companion.py',
    'sweatcaster/desktop_window_support.py',
    'sweatcaster/desktop_performance.py',
    'sweatcaster/desktop_helpers.py',
    'sweatcaster/desktop_cases.py',
    'sweatcaster/arian_case_store.py',
    'sweatcaster/document_reader.py',
    'sweatcaster/desktop_companion_hotkeys.py',
    'sweatcaster/desktop_microphone.py',
    'sweatcaster/desktop_turn.py',
    'sweatcaster/desktop_assets/desktop_turn.js',
    'sweatcaster/desktop_assets/desktop_turn_worklet.js',
    'sweatcaster/desktop_opencode.py',
    'sweatcaster/desktop_repair_checks.py',
    'sweatcaster/agent_repair_runner.py',
    'sweatcaster/window_capture.py',
    'sweatcaster/window_automation.py',
    'sweatcaster/desktop_ci_repair.py',
    'sweatcaster/desktop_continue.py',
    'sweatcaster/desktop_live.py',
    'sweatcaster/desktop_models.py',
    'sweatcaster/desktop_power.py',
    'sweatcaster/desktop_repair.py',
    'sweatcaster/desktop_runtime.py',
    'sweatcaster/desktop_studios.py',
    'sweatcaster/desktop_studio_inputs.py',
    'sweatcaster/desktop_tasks.py',
    'sweatcaster/desktop_agent.py',
    'sweatcaster/desktop_skills.py',
    'sweatcaster/CODEX-LICENSE.txt',
    'sweatcaster/CODEX-NOTICE.txt',
    'sweatcaster/desktop_memory.py',
    'sweatcaster/desktop_followups.py',
    'sweatcaster/desktop_assets/desktop_work.js',
    'sweatcaster/desktop_assets/index.html',
    'sweatcaster/desktop_assets/desktop.css',
    'sweatcaster/desktop_assets/desktop.js',
    'sweatcaster/desktop_assets/desktop_companion.js',
    'sweatcaster/desktop_assets/desktop_performance.js',
    'sweatcaster/desktop_assets/desktop_cases.js',
    'sweatcaster/desktop_assets/desktop_helpers.js',
    'sweatcaster/desktop_assets/desktop_microphone.js',
    'sweatcaster/desktop_assets/desktop_agenda.js',
    'sweatcaster/desktop_assets/desktop_live.js',
    'sweatcaster/desktop_assets/desktop_live.css',
    'sweatcaster/desktop_assets/desktop_studio_flow.js',
    'sweatcaster/desktop_assets/desktop_studio_flow.css'
)
$icon = Join-Path (Split-Path -Parent $PSScriptRoot) 'App/Assets.xcassets/AppIcon.appiconset/FadedAI.png'
$hashes = @(foreach ($name in $sourceFiles) {
    (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot $name) -Algorithm SHA256).Hash
})
$hashes += (Get-FileHash -LiteralPath $icon -Algorithm SHA256).Hash
$projectRoot = Split-Path -Parent $PSScriptRoot
$projectConfig = [pscustomobject]@{source=$projectRoot} | ConvertTo-Json -Compress
$hasher = [Security.Cryptography.SHA256]::Create()
try {
    $releaseId = [BitConverter]::ToString($hasher.ComputeHash([Text.Encoding]::UTF8.GetBytes(($hashes -join '') + $projectConfig))).Replace('-', '').Substring(0, 20)
} finally {
    $hasher.Dispose()
}
$release = Join-Path $InstallRoot "releases/$releaseId"
$shortcut = Join-Path $ShortcutDirectory 'FadedAI på PC.lnk'
if (-not $PSCmdlet.ShouldProcess($shortcut, 'Installér FadedAI til Windows')) { return }

foreach ($name in $sourceFiles) {
    $to = Join-Path $release $name
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $to -Force
}
Copy-Item -LiteralPath $icon -Destination (Join-Path $release 'sweatcaster/desktop_assets/faded-logo.png') -Force
[IO.File]::WriteAllText((Join-Path $release 'build-project.json'), $projectConfig)
$shortcutIcon = Join-Path $release 'FadedAI.ico'
Write-ShortcutIcon -ImagePath $icon -IconPath $shortcutIcon
& $python -B (Join-Path $release 'start_fadedai_desktop.pyw') --help
if ($LASTEXITCODE -ne 0) { throw 'Den nye app kunne ikke starte. Skrivebordsgenvejen er ikke skiftet.' }

& $python -B (Join-Path $release 'sweatcaster/desktop_turn.py') --install (Join-Path $InstallRoot 'models')
if ($LASTEXITCODE -ne 0) {
    Write-Warning 'Smart Turn kunne ikke klargøres. Arian kan stadig tale med dig ved hjælp af pauser.'
} else {
    & $python -B (Join-Path $release 'sweatcaster/desktop_turn.py') --check
    if ($LASTEXITCODE -ne 0) { Write-Warning 'Den lokale Smart Turn-lydprøve fejlede i den nye udgave.' }
}

$pointer = Join-Path $InstallRoot 'current-release.json'
$launcherPort = 48766
$previous = $null
if (Test-Path -LiteralPath $pointer -PathType Leaf) {
    try {
        $selected = Get-Content -LiteralPath $pointer -Raw | ConvertFrom-Json
        if ($selected.port -eq $launcherPort -and $selected.current -cmatch '^[A-F0-9]{20}$' -and $selected.current -cne $releaseId) {
            $previous = $selected.current
        } elseif ($selected.port -eq $launcherPort -and $selected.previous -cmatch '^[A-F0-9]{20}$' -and $selected.previous -cne $releaseId) {
            $previous = $selected.previous
        }
    } catch { $previous = $null }
}
$launcher = Join-Path $InstallRoot 'start_fadedai_desktop.pyw'
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'start_fadedai_desktop.pyw') -Destination $launcher -Force
$entryJson = [pscustomobject]@{current=$releaseId; previous=$previous; port=$launcherPort} | ConvertTo-Json -Compress
$temporary = Join-Path $InstallRoot ([IO.Path]::GetRandomFileName())
try {
    [IO.File]::WriteAllText($temporary, $entryJson)
    if (Test-Path -LiteralPath $pointer -PathType Leaf) {
        [IO.File]::Replace($temporary, $pointer, [NullString]::Value)
    } else {
        [IO.File]::Move($temporary, $pointer)
    }
} finally {
    if (Test-Path -LiteralPath $temporary -PathType Leaf) { Remove-Item -LiteralPath $temporary }
}

New-Item -ItemType Directory -Path $ShortcutDirectory -Force | Out-Null
$shell = New-Object -ComObject WScript.Shell
$entry = $shell.CreateShortcut($shortcut)
$entry.TargetPath = $pythonw
$entry.Arguments = '"' + $launcher + '"'
$entry.WorkingDirectory = $InstallRoot
$entry.IconLocation = "$shortcutIcon,0"
$entry.Description = 'Åbn FadedAI og Modelcenter til Windows'
$entry.Save()
Get-Item -LiteralPath $shortcut
