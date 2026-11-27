# Fetches ForeverTank's embedded libraries into .\Libs using git only (no svn).
# Usage (from the repo root):  pwsh -File scripts/fetch-libs.ps1
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$libs = Join-Path $root 'Libs'
$tmp  = Join-Path ([IO.Path]::GetTempPath()) ("forevertank-libs-" + [guid]::NewGuid())

# Ace3 (GitHub mirror). LibStub and CallbackHandler-1.0 ship inside it.
$ace3Repo = 'https://github.com/WoWUIDev/Ace3.git'
$ace3Libs = @(
    'LibStub',
    'CallbackHandler-1.0',
    'AceAddon-3.0',
    'AceEvent-3.0',
    'AceConsole-3.0',
    'AceDB-3.0',
    'AceGUI-3.0',
    'AceConfig-3.0'
)

try {
    git clone --quiet --depth 1 $ace3Repo (Join-Path $tmp 'Ace3')
    if ($LASTEXITCODE -ne 0) { throw "git clone failed: $ace3Repo" }

    New-Item -ItemType Directory -Force $libs | Out-Null
    foreach ($lib in $ace3Libs) {
        $dest = Join-Path $libs $lib
        if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
        Copy-Item -Recurse (Join-Path $tmp "Ace3\$lib") $dest
        Write-Host "  $lib"
    }
    Write-Host "Libraries fetched into $libs"
}
finally {
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
}
