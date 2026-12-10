<#
.SYNOPSIS
  Removes LDAC A2DP: the LdacSvc service, the LdacA2dp driver packages, the
  files, the Start menu shortcut, the Installed apps entry and the package's
  test certificate. Windows selects a driver again for each affected device.

.PARAMETER RemoveSettings
  Also delete %ProgramData%\LdacA2dp (settings, status and the service log).
#>
param([switch] $RemoveSettings, [switch] $Quiet)
$ErrorActionPreference = 'Stop'
$dst = Join-Path $env:ProgramFiles 'LdacA2dp'
$arpKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\LdacA2dp'
. (Join-Path $PSScriptRoot 'devices.ps1')

function Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run uninstall.cmd (it asks for administrator rights).' }

$lock = Open-InstallLock
try {
$state = Read-BindingState
Step 'Removing the LdacSvc service'
$svc = Join-Path $dst 'ldacsvc.exe'
if (Get-Service LdacSvc -ErrorAction SilentlyContinue) {
    if (Test-Path $svc) { & $svc uninstall } else { Stop-Service LdacSvc -Force; sc.exe delete LdacSvc | Out-Null }
    if ($LASTEXITCODE -ne 0) { throw "Unable to remove LdacSvc ($LASTEXITCODE)." }
}
Get-Process LdacConfig -ErrorAction SilentlyContinue | Where-Object Path -eq (Join-Path $dst 'LdacConfig.exe') | Stop-Process

if ($state) {
    Step 'Restoring the selected headset'
    $selector = Join-Path $PSScriptRoot 'ldacbind.exe'
    Restore-DeviceBindings $selector $state.OriginalProfiles -ManagedOnly
    if (Get-PnpDevice -PresentOnly -InstanceId $state.RemoteId -ErrorAction SilentlyContinue) {
        Restart-Headset $state.RemoteId $state.Address
    }
}

Step 'Removing the driver packages'
$packages = if ($state) { $state.Packages } else {
    # Installed versions from before the selected-headset installer had no binding state.
    $list = pnputil /enum-drivers | Out-String
    if ($LASTEXITCODE -ne 0) { throw "Unable to enumerate driver packages ($LASTEXITCODE)." }
    foreach ($block in ($list -split "(\r?\n){2,}")) {
        if ($block -match '(?i)ldaca2dp\.inf' -and $block -match '(oem\d+\.inf)') { $Matches[1] }
    }
}
foreach ($inf in $packages) {
    if ($inf -notmatch '^oem\d+\.inf$') { throw "Invalid published INF name: $inf." }
    if (-not (Test-Path -LiteralPath (Join-Path "$env:windir\INF" $inf))) { continue }
    pnputil /delete-driver $inf /uninstall
    if ($LASTEXITCODE -eq 3010) { throw 'Restart Windows, then run uninstall.cmd again to finish removal.' }
    if ($LASTEXITCODE -ne 0) { throw "Unable to remove $inf ($LASTEXITCODE)." }
}

Step 'Removing the test certificate'
$installedCert = Join-Path $dst 'driver\LdacA2dpTest.cer'
if ($state) {
    foreach ($entry in $state.TrustedCertificates) {
        if ($entry -match '^Cert:\\LocalMachine\\(?:Root|TrustedPublisher)\\[0-9a-f]{40}$') {
            Remove-Item -LiteralPath $entry -ErrorAction SilentlyContinue
        }
    }
} elseif (Test-Path -LiteralPath $installedCert) {
    $thumbprint = (New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($installedCert)).Thumbprint
    foreach ($store in 'Root', 'TrustedPublisher') {
        Remove-Item -LiteralPath "Cert:\LocalMachine\$store\$thumbprint" -ErrorAction SilentlyContinue
    }
}

Step 'Removing files, shortcut and the Installed apps entry'
Remove-Item (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\LDAC A2DP.lnk') -ErrorAction SilentlyContinue
Set-Location -LiteralPath $env:ProgramFiles
$folders = @($dst)
if ($RemoveSettings) { $folders += Join-Path $env:ProgramData 'LdacA2dp' }
foreach ($folder in $folders) {
    $item = Get-Item -LiteralPath $folder -ErrorAction SilentlyContinue
    if ($item) {
        if ($item.FullName -ne $folder -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Unexpected removal path: $($item.FullName)"
        }
        Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
    }
}
Remove-Item $arpKey -Recurse -ErrorAction SilentlyContinue
Remove-ItemProperty -LiteralPath $bindingKey -Name DeviceBinding -ErrorAction SilentlyContinue
if (-not $RemoveSettings) {
    Write-Host "Settings kept in $env:ProgramData\LdacA2dp (uninstall.ps1 -RemoveSettings deletes them)."
}

Step 'Done'
} finally {
    $lock.ReleaseMutex()
    $lock.Dispose()
}
