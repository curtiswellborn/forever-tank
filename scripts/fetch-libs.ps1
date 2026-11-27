# Development only: fetches ForeverTank's embedded libraries into .\Libs using git (no svn).
# Players don't need this; release zips already include the libraries.
# Usage (from the repo root):  pwsh -File scripts/fetch-libs.ps1
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$libs = Join-Path $root 'Libs'

# Same sources as the externals in .pkgmeta.
$externals = @{
    'Ace3' = 'https://github.com/WoWUIDev/Ace3.git'
}

New-Item -ItemType Directory -Force $libs | Out-Null
foreach ($name in $externals.Keys) {
    $dest = Join-Path $libs $name
    if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
    git clone --quiet --depth 1 $externals[$name] $dest
    if ($LASTEXITCODE -ne 0) { throw "git clone failed: $($externals[$name])" }
    Remove-Item -Recurse -Force (Join-Path $dest '.git')
    Write-Host "  $name"
}
Write-Host "Libraries fetched into $libs"
