[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

. $PSScriptRoot\..\..\scripts\report-common.ps1
. $PSScriptRoot\..\..\scripts\diagnostic-data.ps1

function Write-Section {
    param([Parameter(Mandatory = $true)][string]$Title)
    Write-Host ''
    Write-Host "== $Title =="
}

function Format-Bytes {
    param([Nullable[double]]$Bytes)

    if ($null -eq $Bytes) {
        return 'Unknown'
    }

    $units = @('B', 'KB', 'MB', 'GB', 'TB')
    $value = [double]$Bytes
    $index = 0

    while ($value -ge 1024 -and $index -lt ($units.Count - 1)) {
        $value = $value / 1024
        $index++
    }

    return ('{0:N2} {1}' -f $value, $units[$index])
}

function Get-CimData {
    param(
        [Parameter(Mandatory = $true)][string]$ClassName,
        [string]$Filter
    )

    try {
        if ([string]::IsNullOrWhiteSpace($Filter)) {
            return Get-CimInstance -ClassName $ClassName
        }

        return Get-CimInstance -ClassName $ClassName -Filter $Filter
    }
    catch {
        Write-Warning "Could not read $ClassName. $($_.Exception.Message)"
        return $null
    }
}

function Get-DisplayAdapterSource {
    param(
        [Parameter(Mandatory = $true)][string]$ClassName,
        [Parameter(Mandatory = $true)][string[]]$Properties,
        [string]$Filter
    )

    # Read only requested display fields and bound each inventory. Do not
    # emit provider error text: it can contain device instance identifiers.
    $rows = New-Object System.Collections.Generic.List[object]
    $state = 'Complete'
    try {
        if ($Filter) {
            Get-CimInstance -ClassName $ClassName -Filter $Filter -Property $Properties -OperationTimeoutSec 5 -ErrorAction Stop -WarningAction SilentlyContinue |
                Select-Object -First 65 | ForEach-Object { $rows.Add($_) }
        }
        else {
            Get-CimInstance -ClassName $ClassName -Property $Properties -OperationTimeoutSec 5 -ErrorAction Stop -WarningAction SilentlyContinue |
                Select-Object -First 65 | ForEach-Object { $rows.Add($_) }
        }
    }
    catch {
        $state = if ($rows.Count -gt 0) { 'Partial' } else { 'Unavailable' }
    }

    if ($rows.Count -gt 64) { $state = 'Capped' }
    return [pscustomobject]@{ Name = $ClassName; State = $state; Rows = @($rows.ToArray() | Select-Object -First 64) }
}

function Get-DisplayAdapterText {
    param([string]$Value)

    $text = ($Value -replace '[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]', ' ').Trim()
    # A provider can return a PnP path as a name when no friendly name is available.
    if ($text -and $text -notmatch '\\') { return $text }
}

function Get-DisplayAdapterProblemCode {
    param([string]$Value)

    if ($Value -match '^[0-9]{1,10}$' -and [uint64]$Value -le [uint32]::MaxValue) {
        return [uint32]$Value
    }
}

function Get-DisplayAdapterInventory {
    $classGuid = '{4d36e968-e325-11ce-bfc1-08002be10318}'
    $pnp = Get-DisplayAdapterSource -ClassName 'Win32_PnPEntity' -Filter "ClassGuid='$classGuid'" -Properties Name, DeviceID, PNPDeviceID, Present, ConfigManagerErrorCode
    $video = Get-DisplayAdapterSource -ClassName 'Win32_VideoController' -Properties Name, PNPDeviceID, DriverVersion, ConfigManagerErrorCode
    $drivers = Get-DisplayAdapterSource -ClassName 'Win32_PnPSignedDriver' -Filter "ClassGuid='$classGuid' OR DeviceClass='DISPLAY'" -Properties DeviceID, DriverProviderName, DriverVersion

    # Correlate by device instance, since multiple adapters can share a friendly name.
    $byInstanceId = @{}
    $adapters = New-Object System.Collections.Generic.List[object]
    foreach ($device in $pnp.Rows) {
        $instanceId = [string]$device.DeviceID
        if (-not $instanceId) { $instanceId = [string]$device.PNPDeviceID }
        if ($instanceId -and $byInstanceId.ContainsKey($instanceId)) { continue }

        $presence = 'Presence unknown'
        if ($device.Present -is [bool]) {
            $presence = if ($device.Present) { 'Present' } else { 'Previously enumerated / non-present' }
        }
        $adapter = [pscustomobject]@{
            Name           = Get-DisplayAdapterText $device.Name
            Presence       = $presence
            DriverProvider = $null
            DriverVersion  = $null
            ProblemCode    = Get-DisplayAdapterProblemCode $device.ConfigManagerErrorCode
        }
        $adapters.Add($adapter)
        if ($instanceId) { $byInstanceId[$instanceId] = $adapter }
    }

    foreach ($controller in $video.Rows) {
        $instanceId = [string]$controller.PNPDeviceID
        $adapter = if ($instanceId) { $byInstanceId[$instanceId] }
        if ($null -eq $adapter) {
            $adapter = [pscustomobject]@{
                Name           = $null
                Presence       = 'Presence unknown'
                DriverProvider = $null
                DriverVersion  = $null
                ProblemCode    = $null
            }
            $adapters.Add($adapter)
            if ($instanceId) { $byInstanceId[$instanceId] = $adapter }
        }
        if (-not $adapter.Name) { $adapter.Name = Get-DisplayAdapterText $controller.Name }
        if (-not $adapter.DriverVersion) { $adapter.DriverVersion = Get-DisplayAdapterText $controller.DriverVersion }
        if ($null -eq $adapter.ProblemCode) { $adapter.ProblemCode = Get-DisplayAdapterProblemCode $controller.ConfigManagerErrorCode }
    }

    foreach ($group in @($drivers.Rows | Where-Object { $_.DeviceID } | Group-Object -Property DeviceID)) {
        $adapter = $byInstanceId[$group.Name]
        # Leave ambiguous driver records unresolved for this instance.
        if ($null -eq $adapter -or $drivers.State -ne 'Complete' -or $group.Count -ne 1) { continue }

        $driver = $group.Group[0]
        $adapter.DriverProvider = Get-DisplayAdapterText $driver.DriverProviderName
        $version = Get-DisplayAdapterText $driver.DriverVersion
        if ($version) { $adapter.DriverVersion = $version }
    }

    return [pscustomobject]@{ Adapters = $adapters.ToArray(); Sources = @($pnp, $video, $drivers); DisplayDevices = $pnp.Rows }
}

function Write-DisplayAdapterInventory {
    param([Parameter(Mandatory = $true)]$Inventory)

    Write-Section 'Graphics Adapters'
    foreach ($source in $inventory.Sources) {
        Write-Host ('{0}: {1} ({2} records)' -f $source.Name, $source.State, $source.Rows.Count)
    }

    if ($inventory.Adapters.Count -eq 0) {
        if ($inventory.Sources[0].State -eq 'Complete' -and $inventory.Sources[1].State -eq 'Complete') {
            Write-Host 'No display adapter records returned by Windows.'
        }
        else {
            Write-Host 'No display adapter records available from the collected sources.'
            Write-WdtFinding -Severity 'WARN' -Code 'SYSTEM_GPU_UNAVAILABLE' -Message 'Graphics adapter inventory could not be completed.' -Evidence 'Sources: Win32_PnPEntity, Win32_VideoController'
        }
        return
    }

    Write-Host 'Device status codes are context; see Device Manager Problems for confirmed selected findings.'
    foreach ($presence in @('Present', 'Previously enumerated / non-present', 'Presence unknown')) {
        $adapters = @($inventory.Adapters | Where-Object { $_.Presence -eq $presence } | Sort-Object -Property Name)
        Write-Host ''
        Write-Host ('{0}: {1} reported' -f $presence, $adapters.Count)
        foreach ($adapter in $adapters) {
            $name = if ($adapter.Name) { $adapter.Name } else { 'Unnamed display adapter' }
            $provider = if ($adapter.DriverProvider) { $adapter.DriverProvider } else { 'Unknown' }
            $version = if ($adapter.DriverVersion) { $adapter.DriverVersion } else { 'Unknown' }
            $code = if ($null -ne $adapter.ProblemCode) { $adapter.ProblemCode } else { 'Unknown' }
            Write-Host ('  GPU             : {0}' -f $name)
            Write-Host ('  Driver provider : {0}' -f $provider)
            Write-Host ('  Driver version  : {0}' -f $version)
            Write-Host ('  Problem code    : {0}' -f $code)
        }
    }
}

function Convert-CimDateTime {
    param([object]$Value)

    if ($null -eq $Value) {
        return $null
    }

    if ($Value -is [datetime]) {
        return $Value
    }

    try {
        return [Management.ManagementDateTimeConverter]::ToDateTime([string]$Value)
    }
    catch {
        Write-Warning "Could not parse CIM date value. $($_.Exception.Message)"
        Write-WdtFinding -Severity 'WARN' -Code 'SYSTEM_BOOT_TIME_UNAVAILABLE' -Message 'The last boot time could not be parsed, so uptime is unavailable.' -Evidence $_.Exception.Message
        return $null
    }
}

function Get-PnpProblemContext {
    param([object[]]$DisplayDevices = @())

    # Query only devices with nonzero ConfigManagerErrorCode; verify presence
    # independently, and do not treat disabled or non-present entries as faults.
    # https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-pnpentity
    $queryError = $null
    try {
        $rows = @(Get-CimInstance -ClassName Win32_PnPEntity -Filter 'Present = TRUE AND ConfigManagerErrorCode <> 0' -Property Name, DeviceID, PNPDeviceID, Present, ConfigManagerErrorCode -ErrorAction Stop | Select-Object -First 101)
    }
    catch {
        $rows = @()
        $queryError = $_.Exception.Message
    }

    $problems = New-Object System.Collections.Generic.List[object]
    $otherCount = 0
    $unknownCount = 0
    # Keep the newer device query authoritative for overlapping instances.
    # Reuse only explicit display PnP observations, never video-only records.
    $selectedCodes = @(1, 10, 12, 28, 31, 37, 39, 43, 48, 52)
    $displayProblems = @($DisplayDevices | Where-Object {
        $_.Present -is [bool] -and $_.Present -and [string]$_.ConfigManagerErrorCode -in $selectedCodes
    })
    $seen = @{}
    foreach ($device in (@($rows | Select-Object -First 100) + $displayProblems)) {
        $instanceId = [string]$device.DeviceID
        if (-not $instanceId) { $instanceId = [string]$device.PNPDeviceID }
        if ($instanceId) {
            if ($seen.ContainsKey($instanceId)) { continue }
            $seen[$instanceId] = $true
        }
        $code = if ([string]$device.ConfigManagerErrorCode -match '^\d+$') { [string]$device.ConfigManagerErrorCode -as [int] } else { $null }
        if ($null -eq $code -or $device.Present -isnot [bool]) {
            $unknownCount++
            continue
        }
        if ($code -eq 0) { continue }
        # A narrow set of Device Manager codes describes a current device or
        # driver problem; skip other codes (disabled, absent, pending, etc.).
        if (-not $device.Present -or $code -notin $selectedCodes) {
            $otherCount++
            continue
        }
        $name = ([string]$device.Name -replace '[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]', ' ').Trim()
        if (-not $name -or $name -match '\\') { $name = 'Unknown device' }
        $problems.Add([pscustomobject]@{ Name = $name; Code = $code })
    }
    return [pscustomobject]@{ Problems = @($problems.ToArray()); OtherCount = $otherCount; UnknownCount = $unknownCount; Capped = ($rows.Count -gt 100); Error = $queryError }
}

function Write-PnpProblemContext {
    param([Parameter(Mandatory = $true)]$Result)

    Write-Section 'Device Manager Problems (Context)'
    $problems = @($Result.Problems)
    $coverage = if ($null -ne $Result.Error) {
        Write-Host 'Device problem inventory: unavailable.'
        if ($problems.Count -eq 0) { return }
        'display PnP inventory only'
    }
    elseif ($Result.Capped) { 'sample capped; additional devices may not be shown' }
    else { 'query result' }
    Write-Host ('Present devices with selected problem codes: {0} ({1})' -f $problems.Count, $coverage)
    if ($null -eq $Result.Error) {
        Write-Host ('Other returned nonzero results (context only): {0}; Unknown presence or code: {1}' -f $Result.OtherCount, $Result.UnknownCount)
    }
    if ($problems.Count -gt 0) {
        $shown = @($problems | Select-Object -First 10)
        foreach ($device in $shown) { Write-Host ('Device: {0}; Problem code: {1}' -f $device.Name, $device.Code) }
        if ($problems.Count -gt $shown.Count) { Write-Host ('Showing {0} of {1} collected problem devices.' -f $shown.Count, $problems.Count) }
        $codes = @($problems | ForEach-Object { $_.Code } | Sort-Object -Unique)
        Write-WdtFinding -Severity WARN -Code 'SYSTEM_PNP_PROBLEM_DEVICE' -Message 'Windows reports problem codes for present Plug and Play devices.' -Evidence ('Collected devices={0}; Problem codes={1}; Coverage={2}' -f $problems.Count, ($codes -join ', '), $coverage)
    }
    else { Write-Host 'No selected problem codes confirmed for present devices in collected data.' }
    Write-Host 'Disabled, absent and other contextual device states do not by themselves establish a fault.'
}

Write-Host 'Windows Diagnostics Toolkit - System Information'
Write-Host 'Mode: read-only'

$os = Get-CimData -ClassName 'Win32_OperatingSystem'
$dataRequest = Get-WdtDataRequest
if ($dataRequest.Enabled) {
    $available = if ($null -ne $os) { 'Available' } else { 'Unavailable' }
    $knownVersion = $null -ne $os -and -not [string]::IsNullOrWhiteSpace([string]$os.Version) -and -not [string]::IsNullOrWhiteSpace([string]$os.BuildNumber)
    $source = New-WdtDataSource -Id 'os' -Kind Configuration -Scope 'Win32_OperatingSystem.Version.BuildNumber' -Availability $available -QueryComplete ($null -ne $os) -Coverage CurrentState
    $fact = New-WdtDataFact -Id f1 -Type OsVersion -Key 'windows-version' -ValueState $(if ($knownVersion) { 'Known' } else { 'Unknown' }) -Values @{Version=$(if ($knownVersion) {[string]$os.Version} else {$null}); Build=$(if ($knownVersion) {[string]$os.BuildNumber} else {$null})} -Comparison Configuration -SourceIds @('os')
    Write-WdtDiagnosticData (New-WdtDiagnosticData -ModuleId System -Sources @($source) -Facts @($fact))
}
$computer = Get-CimData -ClassName 'Win32_ComputerSystem'
$processor = Get-CimData -ClassName 'Win32_Processor' | Select-Object -First 1
$systemDrive = $env:SystemDrive
$systemDisk = $null

if (-not [string]::IsNullOrWhiteSpace($systemDrive)) {
    $driveLetter = $systemDrive.TrimEnd(':')
    $systemDisk = Get-CimData -ClassName 'Win32_LogicalDisk' -Filter "DeviceID='$($driveLetter):'"
}

Write-Section 'Windows'
if ($null -ne $os) {
    Write-Host ('Computer name : {0}' -f $env:COMPUTERNAME)
    Write-Host ('Caption       : {0}' -f $os.Caption)
    Write-Host ('Version       : {0}' -f $os.Version)
    Write-Host ('Build number  : {0}' -f $os.BuildNumber)

    $lastBoot = Convert-CimDateTime -Value $os.LastBootUpTime
    if ($null -ne $lastBoot) {
        $uptime = (Get-Date) - $lastBoot
        Write-Host ('Last boot     : {0}' -f $lastBoot)
        Write-Host ('Uptime        : {0} days, {1:00}:{2:00}:{3:00}' -f $uptime.Days, $uptime.Hours, $uptime.Minutes, $uptime.Seconds)
    }
}
else {
    Write-Host 'Windows details: unavailable'
    Write-WdtFinding -Severity 'WARN' -Code 'SYSTEM_OS_UNAVAILABLE' -Message 'Windows operating system details are unavailable.' -Evidence 'Source: Win32_OperatingSystem'
}

Write-Section 'Hardware'
if ($null -ne $processor) {
    Write-Host ('CPU           : {0}' -f $processor.Name)
}
else {
    Write-Host 'CPU           : unavailable'
    Write-WdtFinding -Severity 'WARN' -Code 'SYSTEM_CPU_UNAVAILABLE' -Message 'Processor details are unavailable.' -Evidence 'Source: Win32_Processor'
}

if ($null -ne $computer) {
    Write-Host ('Memory        : {0}' -f (Format-Bytes -Bytes $computer.TotalPhysicalMemory))
}
else {
    Write-Host 'Memory        : unavailable'
    Write-WdtFinding -Severity 'WARN' -Code 'SYSTEM_MEMORY_UNAVAILABLE' -Message 'Physical memory details are unavailable.' -Evidence 'Source: Win32_ComputerSystem'
}

$displayInventory = Get-DisplayAdapterInventory
Write-DisplayAdapterInventory -Inventory $displayInventory

Write-Section 'System Drive'
if ($null -ne $systemDisk) {
    Write-Host ('Drive         : {0}' -f $systemDisk.DeviceID)
    Write-Host ('File system   : {0}' -f $systemDisk.FileSystem)
    Write-Host ('Size          : {0}' -f (Format-Bytes -Bytes $systemDisk.Size))
    Write-Host ('Free space    : {0}' -f (Format-Bytes -Bytes $systemDisk.FreeSpace))

    $freePercent = Get-WdtAvailablePercent -Available $systemDisk.FreeSpace -Total $systemDisk.Size
    $freePercentText = if ($null -eq $freePercent) { 'Unknown' } else { '{0:N1}%' -f $freePercent }
    Write-Host ('Free percent  : {0}' -f $freePercentText)
}
else {
    Write-Host 'System drive details: unavailable'
    Write-WdtFinding -Severity 'WARN' -Code 'SYSTEM_DRIVE_UNAVAILABLE' -Message 'System drive details are unavailable.' -Evidence 'Source: Win32_LogicalDisk'
}

# Display-only inventory: the System snapshot schema remains OS-version facts.
$deviceContext = Get-PnpProblemContext -DisplayDevices $displayInventory.DisplayDevices
Write-PnpProblemContext -Result $deviceContext
if ($deviceContext.Error -or $deviceContext.Capped -or $null -eq $os -or $null -eq $computer -or
    $null -eq $processor -or $null -eq $systemDisk -or @($displayInventory.Sources | Where-Object { $_.State -ne 'Complete' }).Count -gt 0) {
    Write-WdtSourceLimit
}
