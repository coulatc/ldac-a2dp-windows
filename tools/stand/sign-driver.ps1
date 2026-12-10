<#
.SYNOPSIS
  Test-signs the LdacA2dp driver package with a self-signed certificate.

.DESCRIPTION
  Run on the development machine after build_driver.cmd. Creates (once) a
  code-signing certificate "CN=LdacA2dp Test" in CurrentUser\My, exports its
  public part to LdacA2dpTest.cer next to the package, and signs LdacA2dp.sys
  and ldaca2dp.cat with SHA-256.

  The certificate is trusted only where install-on-vm.ps1 imports it, i.e. on
  the test VM. Nothing here changes boot options or installs drivers.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\stand\sign-driver.ps1 -Configuration Release
#>
param(
    [ValidateSet('Debug', 'Release')] [string] $Configuration = 'Debug'
)
$ErrorActionPreference = 'Stop'

$root = Resolve-Path "$PSScriptRoot\..\.."
$package = Join-Path $root "build\LdacA2dp\$Configuration\LdacA2dp"
$signtool = (Get-Command signtool.exe -ErrorAction SilentlyContinue).Source
if (-not $signtool) {
    $signtool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\signtool.exe" -ErrorAction SilentlyContinue |
        Sort-Object { [version]$_.Directory.Parent.Name } -Descending | Select-Object -First 1 -ExpandProperty FullName
}
$subject = 'CN=LdacA2dp Test'

if (-not (Test-Path "$package\LdacA2dp.sys")) { throw "No package at ${package}: run build_driver.cmd $Configuration first." }
if (-not $signtool) { throw 'signtool not found: install the Windows SDK' }
$kitBin = Split-Path (Split-Path $signtool)
$inf2cat = @('x64', 'x86') | ForEach-Object { Join-Path $kitBin "$_\Inf2Cat.exe" } |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $inf2cat) { throw 'Inf2Cat not found: install the Windows Driver Kit' }

$cert = Get-ChildItem Cert:\CurrentUser\My | Where-Object { $_.Subject -eq $subject -and $_.HasPrivateKey } |
    Sort-Object NotAfter -Descending | Select-Object -First 1
if (-not $cert) {
    Write-Host "Creating test certificate '$subject' in CurrentUser\My"
    $cert = New-SelfSignedCertificate -Subject $subject -Type CodeSigningCert -KeyAlgorithm RSA -KeyLength 3072 `
        -HashAlgorithm SHA256 -CertStoreLocation Cert:\CurrentUser\My -NotAfter (Get-Date).AddYears(3)
}
Export-Certificate -Cert $cert -FilePath "$package\LdacA2dpTest.cer" | Out-Null

& $signtool sign /fd SHA256 /sha1 $cert.Thumbprint /s My /v "$package\LdacA2dp.sys"
if ($LASTEXITCODE -ne 0) { throw 'Failed to sign the driver binary' }

# Rebuild the catalog against the exact files shipped in the package.
& $inf2cat "/driver:$package" '/os:10_NI_X64,10_GE_X64'
if ($LASTEXITCODE -ne 0) { throw 'Failed to generate the driver catalog' }
& $signtool sign /fd SHA256 /sha1 $cert.Thumbprint /s My /v "$package\ldaca2dp.cat"
if ($LASTEXITCODE -ne 0) { throw 'Failed to sign the driver catalog' }
Write-Host "Signed package: $package (certificate thumbprint $($cert.Thumbprint))"
