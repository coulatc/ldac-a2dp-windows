<#
.SYNOPSIS
  Installs (or removes) the test-signed LdacA2dp driver on the TEST VM.

.DESCRIPTION
  Refuses to run unless test signing is already enabled, so it cannot be used
  by accident on a normal machine. Steps:
    1. trust LdacA2dpTest.cer (LocalMachine Root + TrustedPublisher),
    2. stage LdacA2dp.inf and bind only the selected headset,
    3. show which driver the headphones' A2DP device now uses.
  Run from an elevated PowerShell inside the VM, in the folder produced by
  tools\stand\make-bundle.cmd.

.EXAMPLE
  .\install-on-vm.ps1
  .\install-on-vm.ps1 -Uninstall
#>
param([switch] $Uninstall, [string] $Device = 'JBL Live 780NC')
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run elevated.' }

$bcd = bcdedit /enum '{current}' | Out-String
if ($bcd -notmatch 'testsigning\s+Yes') {
    throw "Test signing is off. On the TEST VM only: 'bcdedit /set testsigning on', reboot, run again."
}

function Show-Binding {
    Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match '^BTHENUM\\\{0000110B' } | ForEach-Object {
        $svc = (Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName DEVPKEY_Device_Service).Data
        $inf = (Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName DEVPKEY_Device_DriverInfPath).Data
        [pscustomobject]@{ Device = $_.FriendlyName; Status = $_.Status; Service = $svc; Inf = $inf }
    } | Format-Table -AutoSize
}

if ($Uninstall) {
    $published = pnputil /enum-drivers | Out-String
    $blocks = $published -split "(\r?\n){2,}" | Where-Object { $_ -match 'ldaca2dp\.inf' }
    foreach ($b in $blocks) {
        if ($b -match '(oem\d+\.inf)') {
            Write-Host "Removing $($Matches[1])"
            pnputil /delete-driver $Matches[1] /uninstall /force
        }
    }
    Show-Binding
    return
}

foreach ($f in 'LdacA2dp.inf', 'LdacA2dp.sys', 'ldaca2dp.cat', 'LdacA2dpTest.cer', 'ldacbind.exe', 'devices.ps1') {
    if (-not (Test-Path "$here\$f")) { throw "Missing $f next to this script (run sign-driver.ps1 and make-bundle.cmd)." }
}

. (Join-Path $here 'devices.ps1')
$headsets = @(Get-Headsets | Where-Object { $_.Name -eq $Device -or $_.Model -eq $Device })
if ($headsets.Count -ne 1) { throw 'Select exactly one paired headset with -Device.' }
$headset = $headsets[0]
$selector = Join-Path $here 'ldacbind.exe'
Import-Certificate -FilePath "$here\LdacA2dpTest.cer" -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
Import-Certificate -FilePath "$here\LdacA2dpTest.cer" -CertStoreLocation Cert:\LocalMachine\TrustedPublisher | Out-Null

$published = & $selector stage "$here\LdacA2dp.inf"
if ($LASTEXITCODE -ne 0 -or "$published" -notmatch '^oem\d+\.inf$') { throw 'Driver staging failed.' }
foreach ($profile in $headset.Profiles) {
    Invoke-DeviceBinding $selector $profile.InstanceId $published $profile.Section
}
Restart-Headset $headset.RemoteId $headset.Address
Show-Binding
