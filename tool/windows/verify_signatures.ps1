<#
.SYNOPSIS
Checks the Authenticode signatures of a Windows release before it is
published.

.DESCRIPTION
-Bundle: every .exe and .dll in the release bundle has a valid signature,
ours or its vendor's, and appstudio.exe has ours.

-Installer: the setup .exe has a valid signature, and it is ours.

"Ours" is a signature made through Azure Artifact Signing, whose certificates
Microsoft issues from its "Microsoft ID Verified" CAs. Each of ours must also
be timestamped: an Artifact Signing certificate is valid for three days, and a
signature without a timestamp stops validating when it expires. All of ours
must name the same publisher.

Prints the publisher. In GitHub Actions it also writes a notice and the step
output `publisher`.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File tool\windows\verify_signatures.ps1 -Bundle build\windows\x64\runner\Release -Installer dist\windows\AppStudio-1.2.3-x64-setup.exe
#>
param(
  [string]$Bundle,
  [string]$Installer
)

. "$PSScriptRoot\release_common.ps1"

if (-not $Bundle -and -not $Installer) {
  throw 'Pass -Bundle, -Installer or both.'
}

$OurIssuer = '*CN=Microsoft ID Verified *'
$failures = New-Object System.Collections.Generic.List[string]
$publishers = @{}

# One file's signature: 'ours', 'vendor' (valid, someone else's) or 'bad'.
function Test-Signature([string]$Path, [switch]$MustBeOurs) {
  $name = Split-Path -Leaf $Path
  $signature = Get-AuthenticodeSignature -LiteralPath $Path
  if ($signature.Status -eq 'NotSigned') {
    $failures.Add("${name}: not signed.")
    return 'bad'
  }
  if ($signature.Status -ne 'Valid') {
    $failures.Add("${name}: $($signature.Status). $($signature.StatusMessage)")
    return 'bad'
  }
  $signer = $signature.SignerCertificate
  if (-not ($signer -and $signer.Issuer -like $OurIssuer)) {
    if ($MustBeOurs) {
      $failures.Add("${name}: signed by $($signer.Subject), issued by $($signer.Issuer), not through Artifact Signing.")
      return 'bad'
    }
    return 'vendor'
  }
  if (-not $signature.TimeStamperCertificate) {
    $failures.Add("${name}: signed but not timestamped.")
    return 'bad'
  }
  $publishers[$signer.Subject] = $true
  return 'ours'
}

if ($Bundle) {
  if (-not (Test-Path -LiteralPath $Bundle -PathType Container)) {
    throw "No bundle at $Bundle."
  }
  $binaries = @(Get-BundleBinaries $Bundle)
  if ($binaries.Count -eq 0) { throw "No .exe or .dll in $Bundle." }
  $app = Join-Path (Resolve-Path -LiteralPath $Bundle).Path 'appstudio.exe'
  if (-not (Test-Path -LiteralPath $app)) { throw "No appstudio.exe in $Bundle." }
  $count = @{ ours = 0; vendor = 0; bad = 0 }
  foreach ($file in $binaries) {
    $count[(Test-Signature $file.FullName -MustBeOurs:($file.FullName -eq $app))]++
  }
  Write-Step ("Bundle: $($binaries.Count) binaries: $($count.ours) signed by us, " +
    "$($count.vendor) by their vendors, $($count.bad) failing")
}

if ($Installer) {
  if (-not (Test-Path -LiteralPath $Installer -PathType Leaf)) {
    throw "No installer at $Installer."
  }
  if ((Test-Signature (Resolve-Path -LiteralPath $Installer).Path -MustBeOurs) -eq 'ours') {
    Write-Step "Installer: $(Split-Path -Leaf $Installer) signed by us"
  }
}

if ($publishers.Count -gt 1) {
  $failures.Add("Signed under more than one publisher: $($publishers.Keys -join ' | ')")
}
if ($failures.Count -gt 0) {
  foreach ($failure in $failures) {
    if ($env:GITHUB_ACTIONS -eq 'true') {
      Write-Host "::error title=Authenticode::$failure"
    } else {
      Write-Host "    $failure"
    }
  }
  throw "$($failures.Count) signature check(s) failed."
}

$publisher = @($publishers.Keys)[0]
Write-Host "    publisher $publisher"
if ($env:GITHUB_ACTIONS -eq 'true') {
  Write-Host "::notice title=Authenticode::Signed by $publisher"
  if ($env:GITHUB_OUTPUT) {
    [IO.File]::AppendAllText($env:GITHUB_OUTPUT, "publisher=$publisher`n")
  }
}
