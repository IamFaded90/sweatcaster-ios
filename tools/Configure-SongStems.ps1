param(
    [Parameter(Mandatory)] [string] $OutputRoot,
    [Parameter(Mandatory)] [string] $Python,
    [Parameter(Mandatory)] [string] $Packages,
    [Parameter(Mandatory)] [string] $Models
)
$ErrorActionPreference = 'Stop'
foreach ($path in @($OutputRoot, $Python, $Packages, $Models)) {
    if ($path -notmatch '^[A-Za-z]:[\\/]' -or -not (Test-Path -LiteralPath $path)) {
        throw 'Alle stier skal være eksisterende, absolutte lokale stier.'
    }
}
if (-not (Test-Path -LiteralPath $Python -PathType Leaf) -or
    -not (Test-Path -LiteralPath (Join-Path $Packages 'audio_separator/separator') -PathType Container)) {
    throw 'Python eller audio-separator mangler.'
}
$required = @('bs_roformer_vocals_revive_v2_unwa.ckpt', 'config_bs_roformer_vocals_revive_unwa.yaml',
    'htdemucs_ft.yaml', 'f7e0c4bc-ba3fe64a.th', 'd12395a8-e57c48e6.th', '92cfc3b6-ef3bcb9c.th', '04573f0d-f3cf25b2.th')
foreach ($name in $required) {
    if (-not (Test-Path -LiteralPath (Join-Path $Models $name) -PathType Leaf)) { throw "Modelfilen $name mangler." }
}
$null = Get-Command ffmpeg -ErrorAction Stop
$config = @{ python = (Resolve-Path -LiteralPath $Python).Path; packages = (Resolve-Path -LiteralPath $Packages).Path; models = (Resolve-Path -LiteralPath $Models).Path }
$target = Join-Path (Resolve-Path -LiteralPath $OutputRoot).Path 'song-stems.json'
$config | ConvertTo-Json | Set-Content -LiteralPath $target -Encoding utf8
Write-Output 'B-vokal og C-instrumenter er tilsluttet. Ingen sange eller modeller er slettet.'
