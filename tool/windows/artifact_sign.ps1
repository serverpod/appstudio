<#
.SYNOPSIS
Signs one file with Azure Artifact Signing. Inno Setup's sign tool in the
release workflow.

.DESCRIPTION
Inno Setup signs Setup, its uninstaller and the temporary copies Setup makes
of itself at run time while it compiles, through a sign tool it runs once per
file (windows/installer/app_studio.iss, SignTool). Signing the finished
setup .exe afterwards would sign Setup alone: the uninstaller is packed inside
it by then, and Inno's documentation warns that security software can block
unsigned temporary copies.

So this signs with the ArtifactSigning PowerShell module, the one
azure/artifact-signing-action installs and runs, with the same account,
certificate profile, digests and timestamp server as that action's step in
.github/workflows/release.yml. It needs, in the same job:

- azure/artifact-signing-action to have run once (it installs the module),
- azure/login to have signed the Azure CLI in (the only credential tried),
- ARTIFACT_SIGNING_ENDPOINT, ARTIFACT_SIGNING_ACCOUNT and
  ARTIFACT_SIGNING_PROFILE set (ARTIFACT_SIGNING_TIMESTAMP_URL is optional).

Run it with pwsh: the action installs the module for PowerShell 7.

.PARAMETER File
The file to sign, in place.
#>
param(
  [Parameter(Mandatory)][string]$File
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$endpoint = $env:ARTIFACT_SIGNING_ENDPOINT
$account = $env:ARTIFACT_SIGNING_ACCOUNT
$certificateProfile = $env:ARTIFACT_SIGNING_PROFILE
$timestamp = $env:ARTIFACT_SIGNING_TIMESTAMP_URL
if (-not $timestamp) { $timestamp = 'http://timestamp.acs.microsoft.com' }
if (-not $endpoint -or -not $account -or -not $certificateProfile) {
  throw ('Set ARTIFACT_SIGNING_ENDPOINT, ARTIFACT_SIGNING_ACCOUNT and ' +
    'ARTIFACT_SIGNING_PROFILE.')
}
if (-not (Test-Path -LiteralPath $File -PathType Leaf)) {
  throw "No file at $File."
}
if (-not (Get-Module -ListAvailable -Name ArtifactSigning)) {
  throw ('The ArtifactSigning module is not installed. Run ' +
    'azure/artifact-signing-action earlier in the same job.')
}
Import-Module ArtifactSigning

# Inno hands over files that are executables but not named like one (its
# uninstaller and self-copies are compiled from .e32 templates). Sign a copy
# named .exe, so nothing on the way picks a signer by extension, then put the
# signed bytes back.
$work = Join-Path ([IO.Path]::GetTempPath()) "artifact-sign-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $work | Out-Null
try {
  $copy = Join-Path $work (([IO.Path]::GetFileNameWithoutExtension($File)) + '.exe')
  Copy-Item -LiteralPath $File -Destination $copy

  $params = @{
    Endpoint = $endpoint
    CodeSigningAccountName = $account
    CertificateProfileName = $certificateProfile
    Files = $copy
    FileDigest = 'SHA256'
    TimestampRfc3161 = $timestamp
    TimestampDigest = 'SHA256'
    # azure/login signed the Azure CLI in; trying anything before it only
    # costs time (the managed identity probe waits on a timeout).
    ExcludeEnvironmentCredential = $true
    ExcludeWorkloadIdentityCredential = $true
    ExcludeManagedIdentityCredential = $true
    ExcludeSharedTokenCacheCredential = $true
    ExcludeVisualStudioCredential = $true
    ExcludeVisualStudioCodeCredential = $true
    ExcludeAzureCliCredential = $false
    ExcludeAzurePowerShellCredential = $true
    ExcludeAzureDeveloperCliCredential = $true
    ExcludeInteractiveBrowserCredential = $true
  }
  Invoke-ArtifactSigning @params

  $signature = Get-AuthenticodeSignature -LiteralPath $copy
  if ($signature.Status -ne 'Valid') {
    throw "Signing $File failed: its signature is $($signature.Status). $($signature.StatusMessage)"
  }
  if (-not $signature.TimeStamperCertificate) {
    throw "Signing $File left it without a timestamp."
  }
  Copy-Item -LiteralPath $copy -Destination $File -Force
  Write-Host "Signed $File"
} finally {
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
