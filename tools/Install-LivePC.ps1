param([Parameter(Mandatory=$true)][string]$CheckpointRoot)
$ErrorActionPreference = 'Stop'
$checkpoint = (Resolve-Path -LiteralPath $CheckpointRoot).Path
$python = Join-Path $checkpoint '.venv\Scripts\python.exe'
if (!(Test-Path -LiteralPath (Join-Path $checkpoint 'sweatcaster\api.py')) -or !(Test-Path -LiteralPath $python)) {
    throw 'Vælg FadedAIs eksisterende PC-checkpoint med sweatcaster/api.py og .venv.'
}
$requirements = Join-Path $PSScriptRoot '..\backend\requirements-remote-desktop.txt'
& $python -m pip install --only-binary=:all: -r $requirements
if ($LASTEXITCODE -ne 0) { throw 'Live PC-komponenterne kunne ikke installeres.' }
Write-Host 'Live PC-komponenterne er installeret. Anvend også backend-opdateringen, og genstart FadedAI når det passer.'
