# deploy-x64.ps1
# Assembles a self-contained x64 OpenCPN build in $DeployDir.
# Run from the opencpn repo root:
#   .\deploy-x64.ps1
# Or specify a custom output directory:
#   .\deploy-x64.ps1 -DeployDir "D:\opencpn-x64"

param(
    [string]$BuildDir   = "$PSScriptRoot\build",
    [string]$DeployDir  = "$PSScriptRoot\build\Release",
    [string]$WxDllDir   = "$env:USERPROFILE\source\repos\ocpn_wxWidgets\install\lib\vc_x64_dll",
    [string]$VcpkgBin   = "C:\vcpkg\installed\x64-windows\bin",
    [string]$PluginDir  = "$env:USERPROFILE\source\repos\tg_OCPNPlugin\build\Release",
    [string]$PluginSrc  = "$env:USERPROFILE\source\repos\tg_OCPNPlugin"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Step($msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }

# -- 1. cmake --install  ------------------------------------------------------
Step "Running cmake install (prefix = $DeployDir)"
New-Item -ItemType Directory -Force -Path $DeployDir | Out-Null
cmake --install $BuildDir --config Release --prefix $DeployDir
# Non-zero exit is expected when bundled plugins (chartdldr_pi etc.) were not
# built - the important targets (uidata, s57data, opencpn.exe) install first.
if ($LASTEXITCODE -ne 0) {
    Write-Warning "cmake --install reported errors (likely unbuilt bundled plugins). Continuing."
}

# -- 2. Mirror data dirs to build root (wxWidgets strips Release\ from path) --
# wxStandardPaths::IgnoreAppBuildSubDirs() strips the Release subdir from the
# exe path, so GetDataDir() returns build\ not build\Release\. Mirror the data
# dirs there so OpenCPN finds them when launched from VS or the build directory.
Step "Mirroring data dirs to build root (for VS launch / wxStandardPaths quirk)"
foreach ($subdir in @("uidata", "s57data", "filters", "ocpn-plugins.xml", "gshhs", "ssfndata", "sounds", "tcdata", "basemap_shp")) {
    $src = Join-Path $DeployDir $subdir
    $dst = Join-Path $BuildDir $subdir
    if (Test-Path $src) {
        Copy-Item $src $dst -Recurse -Force
        Write-Host "  Mirrored: $subdir"
    }
}

# -- 3. wxWidgets DLLs  -------------------------------------------------------
Step "Copying wxWidgets DLLs from $WxDllDir"
if (-not (Test-Path $WxDllDir)) { throw "wxWidgets DLL dir not found: $WxDllDir" }
$wxCount = (Copy-Item "$WxDllDir\*.dll" $DeployDir -Force -PassThru).Count
Write-Host "  Copied $wxCount wxWidgets DLL(s)"

# -- 4. vcpkg runtime DLLs  ---------------------------------------------------
Step "Copying vcpkg x64-windows DLLs from $VcpkgBin"
if (Test-Path $VcpkgBin) {
    $vcCount = (Copy-Item "$VcpkgBin\*.dll" $DeployDir -Force -PassThru).Count
    Write-Host "  Copied $vcCount vcpkg DLL(s)"
} else {
    Write-Warning "vcpkg bin dir not found, skipping: $VcpkgBin"
}

# -- 5. Plugin DLLs  ----------------------------------------------------------
Step "Copying plugin DLLs from $PluginDir"
$pluginsOut = Join-Path $DeployDir "plugins"
New-Item -ItemType Directory -Force -Path $pluginsOut | Out-Null
if (Test-Path $PluginDir) {
    $piFiles = @(Get-ChildItem "$PluginDir\*_pi.dll" -ErrorAction SilentlyContinue)
    if ($piFiles.Count -gt 0) {
        $piFiles | Copy-Item -Destination $pluginsOut -Force
        Write-Host "  Copied $($piFiles.Count) plugin DLL(s) to plugins\"
    } else {
        Write-Warning "No *_pi.dll found in $PluginDir"
    }
} else {
    Write-Warning "Plugin dir not found, skipping: $PluginDir"
}

# -- 6. Plugin data directory (s100plugin_pi)  --------------------------------
# The plugin's GetPluginDataDir("s100plugin_pi") searches plugins\ for a subdir
# named s100plugin_pi.  It must contain:
#   data\Unify_icon.png   - toolbar icon
#   BridgeApp\*           - the .NET bridge app the plugin auto-launches
Step "Deploying plugin data directory (s100plugin_pi)"
$piDataDir = Join-Path $pluginsOut "s100plugin_pi"
$piDataSubdir = Join-Path $piDataDir "data"
New-Item -ItemType Directory -Force -Path $piDataSubdir | Out-Null
$iconSrc = Join-Path $PluginSrc "data\Unify_icon.png"
if (Test-Path $iconSrc) {
    Copy-Item $iconSrc $piDataSubdir -Force
    Write-Host "  Copied Unify_icon.png"
} else {
    Write-Warning "Unify_icon.png not found at $iconSrc"
}
$bridgeAppSrc = Join-Path $PluginSrc "BridgeApp"
$bridgeAppDst = Join-Path $piDataDir "BridgeApp"
if (Test-Path $bridgeAppSrc) {
    New-Item -ItemType Directory -Force -Path $bridgeAppDst | Out-Null
    $baCount = (Copy-Item "$bridgeAppSrc\*" $bridgeAppDst -Recurse -Force -PassThru).Count
    Write-Host "  Copied $baCount BridgeApp file(s) to plugins\s100plugin_pi\BridgeApp\"
} else {
    Write-Warning "BridgeApp source not found, skipping: $bridgeAppSrc"
}

# -- 7. Portable launcher  ----------------------------------------------------
# Write a launcher so the deployed folder is self-contained without editing
# the OpenCPN ini file on the target machine.  --portable tells OpenCPN to
# look for plugins in the plugins\ subdir next to the exe.
$launcher = Join-Path $DeployDir "opencpn-launch.bat"
@"
@echo off
cd /d "%~dp0"
start "" "%~dp0opencpn.exe" --portable %*
"@ | Set-Content $launcher -Encoding ASCII
Write-Host "  Created launcher : opencpn-launch.bat (uses --portable)"

# -- 8. Summary  ---------------------------------------------------------------
Step "Done"
$exe = Join-Path $DeployDir "opencpn.exe"
if (Test-Path $exe) {
    Write-Host "  opencpn.exe : $exe" -ForegroundColor Green
} else {
    Write-Warning "opencpn.exe not found in $DeployDir - cmake install may have used a subdirectory"
}
$dlls = (Get-ChildItem $DeployDir -Filter "*.dll").Count
Write-Host "  DLLs in deploy dir : $dlls"
Write-Host "  uidata present     : $(Test-Path (Join-Path $DeployDir 'uidata'))"
Write-Host "  s57data present    : $(Test-Path (Join-Path $DeployDir 's57data'))"
Write-Host "  gshhs present      : $(Test-Path (Join-Path $DeployDir 'gshhs'))"
Write-Host "  ssfndata present   : $(Test-Path (Join-Path $DeployDir 'ssfndata'))"
Write-Host ""
Write-Host "To run on another machine, copy the entire folder:" -ForegroundColor Yellow
Write-Host "  $DeployDir" -ForegroundColor Yellow
Write-Host "The target machine needs the MSVC 2022 x64 Redistributable installed." -ForegroundColor Yellow
