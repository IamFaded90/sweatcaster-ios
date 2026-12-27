# Start the existing isolated AnimateDiff provider without changing the main ComfyUI server.
[CmdletBinding()]
param([string]$Root = 'F:\FadedAI')

$ErrorActionPreference = 'Stop'
$comfy = Join-Path $Root 'ComfyUI'
$base = Join-Path $Root 'FadedBot-media'
$node = 'ComfyUI-AnimateDiff-Evolved-9257651221002dcba0a12f9cff37e1944e58fb60'
$python = Join-Path $comfy '.venv\Scripts\python.exe'
$paths = Join-Path $base 'fadedbot-model-paths.yaml'
foreach ($file in @(
    $python, $paths,
    (Join-Path $comfy 'main.py'),
    (Join-Path $base "custom_nodes\$node\__init__.py"),
    (Join-Path $base 'models\animatediff_models\mm_sd_v15_v2.fp16.safetensors'),
    (Join-Path $comfy 'models\checkpoints\v1-5-pruned-emaonly.safetensors')
)) {
    if (!(Test-Path -LiteralPath $file -PathType Leaf)) { throw "Missing $file" }
}
if (Get-NetTCPConnection -LocalPort 8190 -State Listen -ErrorAction SilentlyContinue) {
    Write-Output 'Port 8190 is already in use. No additional process started.'
    return
}
$pending = Get-CimInstance Win32_Process -Filter "Name='python.exe'" | Where-Object {
    $_.CommandLine -match 'main\.py\s' -and $_.CommandLine -match '--port\s+8190(\s|$)'
}
if ($pending) {
    Write-Output 'AnimateDiff is already starting.'
    return
}
$stamp = Get-Date -Format yyyyMMdd-HHmmss
$arguments = @(
    '-B main.py --listen 127.0.0.1 --port 8190',
    "--base-directory `"$base`" --extra-model-paths-config `"$paths`"",
    '--reserve-vram 1.0 --disable-all-custom-nodes',
    "--whitelist-custom-nodes $node --offline"
)
Start-Process -FilePath $python -WorkingDirectory $comfy -WindowStyle Hidden -ArgumentList $arguments `
    -RedirectStandardError "$base\animation-$stamp.err" -RedirectStandardOutput "$base\animation-$stamp.out" -PassThru |
    Select-Object Id
