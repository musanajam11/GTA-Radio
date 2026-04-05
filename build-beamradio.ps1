# build-beamradio.ps1
# Packages BeamRadio into the standard BeamMP Resources layout:
#
#   Releases/beamradio-v{Version}.zip
#     Resources/
#       Client/
#         beamradio.zip              (inner zip: lua + scripts + sounds)
#       Server/
#         beamradio/
#           main.lua                 (server plugin)
#
# Usage:
#   .\build-beamradio.ps1 -Version "0.8.0"
#
# The outer zip can be extracted directly into a BeamMP server root.
# The BeamMP Content Manager also understands this Resources/ layout
# automatically (multiplayer_scope: "both", outer-zip aware).


param(
    [string]$Version = "0.1"
)

$ErrorActionPreference = "Stop"
$projectRoot = Split-Path -Parent $MyInvocation.MyCommand.Definition

$modSource   = Join-Path $projectRoot "Resources\Client\beamradio"
$serverSource = Join-Path $projectRoot "Resources\Server\beamradio"
$releasesDir = Join-Path $projectRoot "Releases"
if (-not (Test-Path $releasesDir)) { New-Item -ItemType Directory -Path $releasesDir -Force | Out-Null }
$outputZip   = Join-Path $releasesDir "beamradio-v${Version}.zip"

# --- Working directories ---
$buildRoot   = Join-Path $projectRoot "_beamradio_build"
$clientBuild = Join-Path $buildRoot "client_inner"
$outerBuild  = Join-Path $buildRoot "Resources"

if (Test-Path $buildRoot) { Remove-Item $buildRoot -Recurse -Force }
New-Item -ItemType Directory -Path $clientBuild -Force | Out-Null
New-Item -ItemType Directory -Path "$outerBuild\Client" -Force | Out-Null
New-Item -ItemType Directory -Path "$outerBuild\Server\beamradio" -Force | Out-Null

# =======================================================================
# 1. Build inner client zip contents
# =======================================================================

# Copy lua extension
$luaDst = Join-Path $clientBuild "lua\ge\extensions"
New-Item -ItemType Directory -Path $luaDst -Force | Out-Null
Copy-Item (Join-Path $modSource "lua\ge\extensions\beamradio.lua") -Destination $luaDst

# Copy modScript loader
$scriptsDst = Join-Path $clientBuild "scripts\beamradio"
New-Item -ItemType Directory -Path $scriptsDst -Force | Out-Null
Copy-Item (Join-Path $modSource "scripts\beamradio\modScript.lua") -Destination $scriptsDst

# Copy audio files (flat OGG structure — one file per station)
$audioSrc = Join-Path $modSource "sounds\beamradio"
$audioDst = Join-Path $clientBuild "sounds\beamradio"
New-Item -ItemType Directory -Path $audioDst -Force | Out-Null
$totalFiles = 0
$totalBytes = [long]0

if (-not (Test-Path $audioSrc)) {
    Write-Warning "Audio source folder missing: $audioSrc"
} else {
    Get-ChildItem -Path $audioSrc -Filter "*.ogg" -File | ForEach-Object {
        Copy-Item $_.FullName -Destination $audioDst
        $totalFiles++
        $totalBytes += $_.Length
        Write-Host "  Copied: $($_.Name)"
    }
}

$sizeMB = [math]::Round($totalBytes / 1MB, 1)
Write-Host ""
Write-Host "--- $totalFiles audio files, ${sizeMB} MB total ---"
Write-Host ""

if ($sizeMB -gt 200) {
    Write-Warning "Mod is ${sizeMB} MB. Large mods increase player join time."
}

# Create the inner client zip (must use forward slashes per zip spec; BeamNG requires it)
$innerZip = Join-Path $outerBuild "Client\beamradio.zip"
Write-Host "Creating inner client zip..."
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zipStream = [System.IO.File]::Create($innerZip)
$archive = New-Object System.IO.Compression.ZipArchive($zipStream, [System.IO.Compression.ZipArchiveMode]::Create)
Get-ChildItem -Path $clientBuild -Recurse -File | ForEach-Object {
    $relPath = $_.FullName.Substring($clientBuild.Length + 1).Replace('\', '/')
    [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $_.FullName, $relPath, [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
}
$archive.Dispose()
$zipStream.Dispose()
Write-Host "  -> $innerZip"

# Remove staging dir so it doesn't end up in the outer zip
Remove-Item $clientBuild -Recurse -Force

# =======================================================================
# 2. Copy server plugin
# =======================================================================
Copy-Item (Join-Path $serverSource "main.lua") -Destination "$outerBuild\Server\beamradio\"
Write-Host "Copied server plugin"

# =======================================================================
# 3. Create outer distribution zip
# =======================================================================
if (Test-Path $outputZip) { Remove-Item $outputZip -Force }
Write-Host "Creating outer zip..."
$outerZipStream = [System.IO.File]::Create($outputZip)
$outerArchive = New-Object System.IO.Compression.ZipArchive($outerZipStream, [System.IO.Compression.ZipArchiveMode]::Create)
Get-ChildItem -Path $buildRoot -Recurse -File | ForEach-Object {
    $relPath = $_.FullName.Substring($buildRoot.Length + 1).Replace('\', '/')
    [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($outerArchive, $_.FullName, $relPath, [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
}
$outerArchive.Dispose()
$outerZipStream.Dispose()
Write-Host "Built: $outputZip"

# =======================================================================
# 4. Update pre-built zip in Resources/Client/
# =======================================================================
$prebuilt = Join-Path $projectRoot "Resources\Client\beamradio.zip"
if (Test-Path $prebuilt) { Remove-Item $prebuilt -Force }
$innerSrc = Join-Path $outerBuild "Client\beamradio.zip"
Copy-Item $innerSrc $prebuilt
Write-Host "Updated pre-built: Resources/Client/beamradio.zip"

# =======================================================================
# 5. Clean up
# =======================================================================
Remove-Item $buildRoot -Recurse -Force
Write-Host ""
Write-Host "Done. Extract into your BeamMP server root."
Write-Host "It will place files into Resources/Client/ and Resources/Server/."
