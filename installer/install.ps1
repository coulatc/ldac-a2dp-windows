<#
.SYNOPSIS
  Installs LDAC A2DP on the selected Bluetooth headset.
.PARAMETER Device
  Select by exact display name or A2DP device instance ID.
.PARAMETER Check
  List supported headsets without installing.
#>
param([string]$Device, [switch]$Quiet, [switch]$Check)

$ErrorActionPreference = 'Stop'
$src = $PSScriptRoot
$dst = Join-Path $env:ProgramFiles 'LdacA2dp'
$arpKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\LdacA2dp'
. (Join-Path $src 'devices.ps1')

function Step($message) { Write-Host "==> $message" -ForegroundColor Cyan }

function Test-ActiveTestSigning {
    if (-not ('LdacA2dp.CodeIntegrity' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace LdacA2dp
{
    public static class CodeIntegrity
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct Information { public uint Length, Options; }

        [DllImport("ntdll.dll")]
        private static extern int NtQuerySystemInformation(
            int informationClass, ref Information information, uint length, out uint returnedLength);

        public static bool AllowsTestSigning()
        {
            Information info = new Information { Length = 8 };
            uint returnedLength;
            int result = NtQuerySystemInformation(103, ref info, info.Length, out returnedLength);
            if (result < 0)
                throw new InvalidOperationException("Cannot read Code Integrity options: 0x" + result.ToString("X8"));
            return (info.Options & 0x02) != 0;
        }
    }
}
'@
    }
    return [LdacA2dp.CodeIntegrity]::AllowsTestSigning()
}

$headsets = @(Get-Headsets)
if ($Check) {
    [pscustomobject]@{
        WindowsBuild = [Environment]::OSVersion.Version.Build
        TestSigningActive = Test-ActiveTestSigning
    } | Format-List | Out-Host
    $headsets | ForEach-Object {
        [pscustomobject]@{ Device = $_.Name; Address = $_.Address; InstanceId = $_.Profiles[0].InstanceId
            CurrentService = (Get-DeviceBinding $_.Profiles[0].InstanceId).Service }
    }
    return
}

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run install.cmd to request administrator rights.'
}
if ([Environment]::OSVersion.Version.Build -lt 22621 -or
    $(if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }) -ne 'AMD64') {
    throw 'Windows 11 22H2 or later (x64) is required.'
}

$files = 'ldacsvc.exe', 'ldacbind.exe', 'LdacConfig.exe', 'devices.ps1', 'uninstall.ps1', 'uninstall.cmd', 'version.txt', 'README.txt'
foreach ($file in $files + @('driver\LdacA2dp.inf', 'driver\LdacA2dp.sys', 'driver\ldaca2dp.cat')) {
    if (-not (Test-Path -LiteralPath (Join-Path $src $file))) { throw "Package file is missing: $file" }
}
$version = (Get-Content (Join-Path $src 'version.txt') -Raw).Trim()
$selector = Join-Path $src 'ldacbind.exe'
$encoder = Join-Path $src 'ldacsvc.exe'
$inf = Join-Path $src 'driver\LdacA2dp.inf'
$cert = Join-Path $src 'driver\LdacA2dpTest.cer'
$signer = (Get-AuthenticodeSignature (Join-Path $src 'driver\ldaca2dp.cat')).SignerCertificate
if (-not $signer) { throw 'The driver catalog is unsigned. Use a signed package.' }
$hasTestCert = Test-Path -LiteralPath $cert
if (($hasTestCert -or $signer.Subject -eq 'CN=LdacA2dp Test') -and -not (Test-ActiveTestSigning)) {
    throw 'Test signing is inactive. Enable it with bcdedit /set testsigning on in an administrator terminal, then restart Windows.'
}
if ($headsets.Count -eq 0) { throw 'No supported Bluetooth A2DP headset is present. Pair and connect a supported headset first.' }

if ($Device) {
    $matchesForName = @($headsets | Where-Object { $_.Name -eq $Device -or $_.Profiles[0].InstanceId -eq $Device })
    if ($matchesForName.Count -ne 1) { throw 'Device selection is missing or ambiguous. Use -Check and select an exact instance ID.' }
    $target = $matchesForName[0]
} else {
    if ($Quiet) { throw '-Quiet requires an explicit -Device.' }
    Write-Host 'Select a headset to switch to LDAC A2DP:'
    for ($i = 0; $i -lt $headsets.Count; $i++) {
        Write-Host ("  {0}. {1} [{2}]" -f ($i + 1), $headsets[$i].Name, $headsets[$i].Address)
    }
    $answer = Read-Host 'Enter the device number or press Enter to cancel'
    if ([string]::IsNullOrWhiteSpace($answer)) { return }
    $index = 0
    if (-not [int]::TryParse($answer, [ref]$index) -or $index -lt 1 -or $index -gt $headsets.Count) {
        throw 'The selection is out of range.'
    }
    $target = $headsets[$index - 1]
}

$lock = Open-InstallLock
$old = $null
$baseline = @()
$trustAdded = @()
$published = $null
$bindingChanged = $false
$serviceTouched = $false
$previousService = $null
try {
    Step "LDAC A2DP $version - $($target.Name)"
    $old = Read-BindingState
    $previousService = Get-Service LdacSvc -ErrorAction SilentlyContinue
    if ($old -and $old.Address -ne $target.Address) {
        throw 'Uninstall LDAC A2DP from the headset it currently serves before selecting another one.'
    }
    if ($previousService -and -not $old) {
        throw 'Uninstall the previous LDAC A2DP package before switching to this single-headset installer.'
    }

    foreach ($profile in $target.Profiles) {
        $prior = Get-DeviceBinding $profile.InstanceId
        if (-not $prior.Inf -or -not $prior.Section) { throw "Cannot save the current driver for $($profile.InstanceId)." }
        Invoke-DeviceBinding $selector $profile.InstanceId $prior.Inf $prior.Section -Inspect
        $baseline += $prior
    }

    if ($hasTestCert) {
        $certificate = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($cert)
        if ($certificate.Thumbprint -ne $signer.Thumbprint) { throw 'The test certificate does not match the catalog.' }
        foreach ($store in 'Root', 'TrustedPublisher') {
            $location = "Cert:\LocalMachine\$store"
            $certificatePath = "$location\$($certificate.Thumbprint)"
            if (-not (Test-Path -LiteralPath $certificatePath)) {
                Import-Certificate -FilePath $cert -CertStoreLocation $location | Out-Null
                $trustAdded += $certificatePath
            }
        }
    }

    $published = & $selector stage $inf
    if ($LASTEXITCODE -ne 0 -or "$published" -notmatch '^oem\d+\.inf$') { throw 'Could not stage the LDAC A2DP package.' }
    $oldPackages = @(if ($old) { $old.Packages })
    $oldTrust = @(if ($old) { $old.TrustedCertificates })
    $restore = @(if ($old) { $old.OriginalProfiles })
    $known = @($restore | ForEach-Object InstanceId)
    $restore = @($restore) + @($baseline | Where-Object InstanceId -notin $known)
    $state = @{
        Address = $target.Address
        RemoteId = $target.RemoteId
        OriginalProfiles = @($restore)
        Packages = @(@($oldPackages) + @($published) | Select-Object -Unique)
        TrustedCertificates = @(@($oldTrust) + $trustAdded | Select-Object -Unique)
    }
    Write-BindingState $state

    if ($previousService) { Stop-Service LdacSvc -Force }
    Step "Switching $($target.Name)"
    foreach ($profile in $target.Profiles) {
        $bindingChanged = $true
        Invoke-DeviceBinding $selector $profile.InstanceId $published $profile.Section
    }
    if ((Get-DeviceBinding $target.Profiles[0].InstanceId).Inf -ne $published) {
        throw 'The selected A2DP driver did not bind.'
    }

    Step "Reconnecting $($target.Name) and verifying LDAC"
    $link = $null
    for ($attempt = 0; $attempt -lt 2; $attempt++) {
        Restart-Headset $target.RemoteId $target.Address
        Start-Sleep -Seconds 4
        $link = Wait-LdacLink $encoder $target.Address
        if ($link -and $link.Codec -eq 2) { break }
        if ($link) { $link.Report | Out-Host }
        if ($attempt -eq 0) { Write-Host 'LDAC has not opened. Reconnecting the selected headset once more.' }
    }
    if (-not $link -or $link.Codec -ne 2) {
        throw 'LDAC did not open after reconnecting. The installer will restore the prior drivers.'
    }
    foreach ($profile in $target.Profiles) {
        if ((Get-DeviceBinding $profile.InstanceId).Inf -ne $published) {
            throw "The selected driver did not stay bound to $($profile.InstanceId)."
        }
    }
    $link.Report | Out-Host

    Step "Installing the encoder service and settings utility"
    Get-Process LdacConfig -ErrorAction SilentlyContinue | Where-Object Path -eq (Join-Path $dst 'LdacConfig.exe') | Stop-Process
    New-Item -ItemType Directory -Force -Path $dst | Out-Null
    foreach ($file in $files) { Copy-Item (Join-Path $src $file) $dst -Force }
    $config = Join-Path $env:ProgramData 'LdacA2dp\config'
    New-Item -ItemType Directory -Force -Path $config | Out-Null
    $users = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-545')
    $settingsAccess = New-Object Security.AccessControl.FileSystemAccessRule($users, 'Modify', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
    $acl = Get-Acl -LiteralPath $config
    $acl.SetAccessRule($settingsAccess)
    Set-Acl -LiteralPath $config -AclObject $acl

    $installedEncoder = Join-Path $dst 'ldacsvc.exe'
    $serviceTouched = $true
    & $installedEncoder install --address $target.Address
    if ($LASTEXITCODE -ne 0) { throw 'The encoder service did not start.' }
    $service = Get-Service LdacSvc
    $service.WaitForStatus([ServiceProcess.ServiceControllerStatus]::Running, [TimeSpan]::FromSeconds(10))

    $programs = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'
    $shell = New-Object -ComObject WScript.Shell
    $lnk = $shell.CreateShortcut((Join-Path $programs 'LDAC A2DP.lnk'))
    $lnk.TargetPath = Join-Path $dst 'LdacConfig.exe'
    $lnk.WorkingDirectory = $dst
    $lnk.Save()

    New-Item -Path $arpKey -Force | Out-Null
    $values = @{
        DisplayName = 'LDAC A2DP'
        DisplayVersion = $version
        Publisher = 'LDAC A2DP Project'
        InstallLocation = $dst
        DisplayIcon = Join-Path $dst 'LdacConfig.exe'
        UninstallString = "`"$dst\uninstall.cmd`""
        QuietUninstallString = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$dst\uninstall.ps1`" -Quiet"
    }
    foreach ($key in $values.Keys) {
        New-ItemProperty -Path $arpKey -Name $key -Value $values[$key] -PropertyType String -Force | Out-Null
    }
    foreach ($key in 'NoModify', 'NoRepair') {
        New-ItemProperty -Path $arpKey -Name $key -Value 1 -PropertyType DWord -Force | Out-Null
    }
    Step "LDAC is active for $($target.Name)"
} catch {
    $failure = $_
    try {
        if ($serviceTouched -and -not $previousService -and (Get-Service LdacSvc -ErrorAction SilentlyContinue)) {
            & (Join-Path $dst 'ldacsvc.exe') uninstall | Out-Host
        }
        if ($bindingChanged) {
            Restore-DeviceBindings $selector $baseline
            Restart-Headset $target.RemoteId $target.Address
        }
        if ($published -match '^oem\d+\.inf$' -and (-not $old -or $published -notin $old.Packages)) {
            pnputil.exe /delete-driver $published | Out-Host
            if ($LASTEXITCODE -ne 0) { throw 'The staged package could not be removed.' }
        }
        foreach ($entry in $trustAdded) { Remove-Item -LiteralPath $entry -ErrorAction SilentlyContinue }
        if ($old) { Write-BindingState $old } else {
            Remove-ItemProperty -LiteralPath $bindingKey -Name DeviceBinding -ErrorAction SilentlyContinue
        }
        if ($previousService -and $previousService.Status -eq 'Running') { Start-Service LdacSvc }
    } catch {
        Write-Warning "Automatic rollback needs attention: $_. The saved bindings were retained for uninstall."
    }
    throw $failure
} finally {
    $lock.ReleaseMutex()
    $lock.Dispose()
}
