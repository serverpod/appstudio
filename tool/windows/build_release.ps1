<#
.SYNOPSIS
Builds App Studio for Windows: the release bundle and its installer.

.DESCRIPTION
1. Takes the version from pubspec.yaml and the build number from
   windows/release.json (-BumpBuild increments it first and saves it).
2. flutter build windows --release with that version and build, then puts
   back the generated plugin files the release build rewrites: release builds
   leave out plugins only dev dependencies bring (url_launcher via Widgetbook).
3. Checks the bundle has what a clean PC needs: the Visual C++ runtime,
   WinSparkle and CEF.
4. Signs the executables and DLLs that carry no signature yet, when a sign
   tool is given. A file its vendor signed keeps that signature.
5. Compiles windows/installer/app_studio.iss into
   dist\windows\AppStudio-<version>-x64-setup.exe, with a .sha256 sidecar.
   With a sign tool, Inno Setup signs Setup, its uninstaller and the
   temporary copies Setup makes of itself while it compiles.

The release workflow (.github/workflows/release.yml) runs it in two halves:
-BundleOnly, then azure/artifact-signing-action signs the bundle, then
-SkipBuild -ArtifactSigning packages and signs the installer.

.PARAMETER BumpBuild
Increment windows/release.json's build number before building. Every build
that is published needs a new number; WinSparkle compares them.

.PARAMETER BundleOnly
Stop after step 4: build and check the bundle, make no installer.

.PARAMETER SkipBuild
Start at step 3, with the bundle already in build\windows\x64\runner\Release
(from -BundleOnly, and signed since).

.PARAMETER SignCommand
An Authenticode command that signs the file named after it, for example
  signtool sign /fd SHA256 /tr http://timestamp.acs.microsoft.com /td SHA256 /a
Unsigned builds work, but SmartScreen warns about every download.

.PARAMETER ArtifactSigning
Sign with Azure Artifact Signing through tool\windows\artifact_sign.ps1, which
needs the ArtifactSigning module, a signed-in Azure CLI and the
ARTIFACT_SIGNING_* variables. In CI only: see that script.

.PARAMETER Iscc
Path to Inno Setup's ISCC.exe. Found in the usual install folders otherwise.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File tool\windows\build_release.ps1 -BumpBuild
#>
param(
  [switch]$BumpBuild,
  [switch]$BundleOnly,
  [switch]$SkipBuild,
  [string]$SignCommand,
  [switch]$ArtifactSigning,
  [string]$Iscc
)

. "$PSScriptRoot\release_common.ps1"

if ($BundleOnly -and $SkipBuild) {
  throw 'Pass -BundleOnly or -SkipBuild, not both.'
}
if ($SkipBuild -and $BumpBuild) {
  throw '-BumpBuild with -SkipBuild would package a bundle built with the old number.'
}
if ($ArtifactSigning) {
  if ($SignCommand) { throw 'Pass -SignCommand or -ArtifactSigning, not both.' }
  $SignCommand = 'pwsh -NoProfile -NonInteractive -ExecutionPolicy Bypass -File ' +
    "`"$(Join-Path $PSScriptRoot 'artifact_sign.ps1')`""
}

$version = Get-AppVersion
$config = Get-ReleaseConfig
if ($BumpBuild) {
  $config.build = [int]$config.build + 1
  Save-ReleaseConfig $config
}
$build = [int]$config.build
if (-not $config.appcastUrl -or -not $config.eddsaPublicKey) {
  Write-Warning ('windows/release.json has no appcastUrl or eddsaPublicKey: ' +
    'this build will not check for updates.')
}

$bundle = $BundleDir
if ($SkipBuild) {
  Write-Step "Packaging the bundle already built for App Studio $version (Windows build $build)"
} else {
  Write-Step "Building App Studio $version (Windows build $build)"
  Push-Location $RepoRoot
  try {
    & flutter build windows --release --build-name $version --build-number $build
    if ($LASTEXITCODE -ne 0) { throw 'flutter build windows failed.' }
  } finally {
    & git checkout -- windows/flutter/generated_plugin_registrant.cc `
      windows/flutter/generated_plugins.cmake
    Pop-Location
  }
}

Write-Step 'Checking the bundle'
# flutter_pty2.dll is a native asset (Publish to Cloud's terminal), built by
# the package's hook rather than CMake, so nothing else would notice it gone.
foreach ($file in 'appstudio.exe', 'flutter_windows.dll', 'libcef.dll',
                  'WinSparkle.dll', 'vcruntime140.dll', 'vcruntime140_1.dll',
                  'msvcp140.dll', 'flutter_pty2.dll', 'data\app.so') {
  if (-not (Test-Path (Join-Path $bundle $file))) {
    throw "The release bundle has no $file."
  }
}

if ($SignCommand) {
  Write-Step 'Signing the executables and DLLs'
  foreach ($file in Get-UnsignedBinaries $bundle) {
    Invoke-Expression "$SignCommand `"$($file.FullName)`""
    if ($LASTEXITCODE -ne 0) { throw "Signing $($file.Name) failed." }
  }
}

if ($BundleOnly) {
  Write-Step "Built $bundle"
  return
}

if (-not $Iscc) {
  $Iscc = @(
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
    "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
  ) | Where-Object { Test-Path $_ } | Select-Object -First 1
}
if (-not $Iscc) {
  throw 'Inno Setup 6 (ISCC.exe) not found. Install it, or pass -Iscc.'
}

Write-Step 'Compiling the installer'
New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
$isccArgs = @(
  "/DAppVersion=$version",
  "/DAppBuild=$build",
  "/DSourceDir=$bundle",
  "/DOutputDir=$DistDir"
)
if ($SignCommand) {
  # Inno signs the setup and its uninstaller with this; $f is the file. A
  # quote inside one argument does not survive Windows PowerShell's call to a
  # native program, so the command's quotes go over as Inno's $q.
  $isccArgs += "/Ssigntool=$($SignCommand.Replace('"', '$q')) `$f"
  $isccArgs += '/DSignTool=signtool'
}
$isccArgs += (Join-Path $RepoRoot 'windows\installer\app_studio.iss')
& $Iscc @isccArgs
if ($LASTEXITCODE -ne 0) { throw 'ISCC failed.' }

$installer = Join-Path $DistDir (Get-InstallerName $version)
$sha = Get-Sha256 $installer
[IO.File]::WriteAllText("$installer.sha256",
  "$sha  $(Get-InstallerName $version)`n")

Write-Step "Built $installer"
Write-Host "    sha256 $sha"
Write-Host "    $((Get-Item $installer).Length) bytes"
