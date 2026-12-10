$bindingKey = 'HKLM:\SOFTWARE\LdacA2dp'
$controlProfile = '0000110e'
$targetProfile = '0000110c'

function Get-Headsets {
    $devices = @(Get-PnpDevice -PresentOnly | Where-Object InstanceId -like 'BTHENUM\*')
    foreach ($audio in $devices) {
        if ($audio.InstanceId -notmatch '^BTHENUM\\\{0000110b-[^}]+\}[^\\]*\\.*&([0-9a-f]{12})_C0+$') { continue }
        $address = $Matches[1]
        $model = switch -Regex ($audio.InstanceId) {
            '_VID&000102b0_PID&0000\\' { 'JBL Live 780NC'; break }
            '_VID&0002054c_PID&0d58\\' { 'Sony WH-1000XM4'; break }
            default { if ($audio.FriendlyName -eq 'realme Buds T200') { 'realme Buds T200' } }
        }
        if (-not $model) { continue }
        # BTHBRB is the profile bus. Restart the separate remote-device node, not the bus.
        $remote = @($devices | Where-Object InstanceId -like "BTHENUM\Dev_$address\*&BluetoothDevice_$address")
        if ($remote.Count -ne 1) { continue }
        $profiles = @([pscustomobject]@{ InstanceId = $audio.InstanceId; Section = 'LdacA2dp_Device' })
        if ($model -ne 'realme Buds T200') {
            foreach ($profile in @($controlProfile, $targetProfile)) {
                $peer = @($devices | Where-Object InstanceId -like "BTHENUM\{$profile-*\*&${address}_C0*")
                if ($peer.Count -eq 1) {
                    $section = if ($profile -eq $controlProfile) { 'LdacA2dp_Avrcp' } else { 'LdacA2dp_Idle' }
                    $profiles += [pscustomobject]@{ InstanceId = $peer[0].InstanceId; Section = $section }
                }
            }
        }
        [pscustomobject]@{
            Name = $audio.FriendlyName
            Model = $model
            Address = ($address -split '(..)' | Where-Object { $_ }) -join ':'
            RemoteId = $remote[0].InstanceId
            Profiles = $profiles
        }
    }
}

function Get-DeviceBinding($instance) {
    $keys = Get-PnpDeviceProperty -InstanceId $instance -KeyName DEVPKEY_Device_DriverInfPath,DEVPKEY_Device_DriverInfSection,DEVPKEY_Device_Service -ErrorAction SilentlyContinue
    [pscustomobject]@{
        InstanceId = $instance
        Inf = ($keys | Where-Object KeyName -eq DEVPKEY_Device_DriverInfPath).Data
        Section = ($keys | Where-Object KeyName -eq DEVPKEY_Device_DriverInfSection).Data
        Service = ($keys | Where-Object KeyName -eq DEVPKEY_Device_Service).Data
    }
}

function Read-BindingState {
    $json = (Get-ItemProperty -LiteralPath $bindingKey -Name DeviceBinding -ErrorAction SilentlyContinue).DeviceBinding
    if ($json) { ConvertFrom-Json -InputObject $json -ErrorAction Stop }
}

function Write-BindingState($state) {
    if (-not (Test-Path -LiteralPath $bindingKey)) { New-Item -Path $bindingKey -Force | Out-Null }
    $json = ConvertTo-Json -InputObject $state -Depth 8 -Compress
    New-ItemProperty -LiteralPath $bindingKey -Name DeviceBinding -Value $json -PropertyType String -Force | Out-Null
}

function Open-InstallLock {
    $mutex = New-Object Threading.Mutex($false, 'Global\LdacA2dpInstaller')
    try {
        if ($mutex.WaitOne(0)) { return $mutex }
    } catch [Threading.AbandonedMutexException] {
        return $mutex
    }
    $mutex.Dispose()
    throw 'Another LDAC A2DP installer is running.'
}

function Invoke-DeviceBinding($selector, $instance, $inf, $section, [switch]$Inspect) {
    if ($inf -notmatch '^[\w-]+\.inf$' -or $instance -notlike 'BTHENUM\{0000110*') {
        throw 'Invalid Bluetooth profile or published INF.'
    }
    $action = if ($Inspect) { 'inspect' } else { 'bind' }
    $arguments = @($action, $instance, (Join-Path "$env:windir\INF" $inf), $section)
    & $selector @arguments | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Driver selection for $instance returned $LASTEXITCODE." }
}

function Restore-DeviceBindings($selector, $profiles, [switch]$ManagedOnly) {
    foreach ($profile in $profiles) {
        $instance = $profile.InstanceId
        if (-not (Get-PnpDevice -InstanceId $instance -PresentOnly -ErrorAction SilentlyContinue)) { continue }
        $current = Get-DeviceBinding $instance
        if ($current.Inf -ne $profile.Inf -and (-not $ManagedOnly -or $current.Service -eq 'LdacA2dp')) {
            Invoke-DeviceBinding $selector $instance $profile.Inf $profile.Section
        }
    }
}

function Restart-Headset($remoteId, $address) {
    $hex = $address.Replace(':', '')
    if ($hex -notmatch '^[0-9a-f]{12}$' -or $remoteId -notlike "BTHENUM\Dev_$hex\*&BluetoothDevice_$hex") {
        throw 'The remote Bluetooth device could not be validated.'
    }
    pnputil.exe /restart-device $remoteId | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Restarting the selected headset returned $LASTEXITCODE." }
}

function Wait-LdacLink($encoder, $address) {
    $ErrorActionPreference = 'Continue'
    $limit = [Diagnostics.Stopwatch]::StartNew()
    $observed = $null
    do {
        $report = & $encoder status $address 2>$null
        if ($LASTEXITCODE -eq 0) {
            $line = $report | Where-Object { $_ -match '^AVDTP state' }
            if ($line -match '^AVDTP state\s+(7|9), codec (\d+),.*MTU [1-9]\d*') {
                $observed = [pscustomobject]@{ Codec = [int]$Matches[2]; Report = $report }
                if ($observed.Codec -eq 2) { return $observed }
            }
        }
        Start-Sleep -Milliseconds 400
    } while ($limit.Elapsed.TotalSeconds -lt 16)
    return $observed
}
