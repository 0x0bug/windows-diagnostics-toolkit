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
    # Query only devices with nonzero ConfigManagerErrorCode; verify presence
    # independently, and do not treat disabled or non-present entries as faults.
    # https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-pnpentity
    try {
        $rows = @(Get-CimInstance -ClassName Win32_PnPEntity -Filter 'Present = TRUE AND ConfigManagerErrorCode <> 0' -Property Name, Present, ConfigManagerErrorCode -ErrorAction Stop | Select-Object -First 101)
    }
    catch {
        return [pscustomobject]@{ Problems = @(); OtherCount = 0; UnknownCount = 0; Capped = $false; Error = $_.Exception.Message }
    }

    $problems = New-Object System.Collections.Generic.List[object]
    $otherCount = 0
    $unknownCount = 0
    foreach ($device in @($rows | Select-Object -First 100)) {
        $code = if ([string]$device.ConfigManagerErrorCode -match '^\d+$') { [string]$device.ConfigManagerErrorCode -as [int] } else { $null }
        if ($null -eq $code -or $device.Present -isnot [bool]) {
            $unknownCount++
            continue
        }
        if ($code -eq 0) { continue }
        # A narrow set of Device Manager codes describes a current device or
        # driver problem; skip other codes (disabled, absent, pending, etc.).
        if (-not $device.Present -or $code -notin @(1, 10, 12, 28, 31, 37, 39, 43, 48, 52)) {
            $otherCount++
            continue
        }
        $name = if ([string]::IsNullOrWhiteSpace([string]$device.Name)) { 'Unknown device' } else { ([string]$device.Name -replace '\s+', ' ').Trim() }
        $problems.Add([pscustomobject]@{ Name = $name; Code = $code })
    }
    return [pscustomobject]@{ Problems = @($problems.ToArray()); OtherCount = $otherCount; UnknownCount = $unknownCount; Capped = ($rows.Count -gt 100); Error = $null }
}

function Write-PnpProblemContext {
    param([Parameter(Mandatory = $true)]$Result)

    Write-Section 'Device Manager Problems (Context)'
    if ($null -ne $Result.Error) {
        Write-Host 'Device problem inventory: unavailable.'
        return
    }
    $problems = @($Result.Problems)
    $coverage = if ($Result.Capped) { 'sample capped; additional devices may not be shown' } else { 'query result' }
    Write-Host ('Present devices with selected problem codes: {0} ({1})' -f $problems.Count, $coverage)
    Write-Host ('Other returned nonzero results (context only): {0}; Unknown presence or code: {1}' -f $Result.OtherCount, $Result.UnknownCount)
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
$gpuList = Get-CimData -ClassName 'Win32_VideoController'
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

if ($null -ne $gpuList) {
    foreach ($gpu in $gpuList) {
        Write-Host ('GPU           : {0}' -f $gpu.Name)
    }
}
else {
    Write-Host 'GPU           : unavailable'
    Write-WdtFinding -Severity 'WARN' -Code 'SYSTEM_GPU_UNAVAILABLE' -Message 'Graphics adapter details are unavailable.' -Evidence 'Source: Win32_VideoController'
}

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
Write-PnpProblemContext -Result (Get-PnpProblemContext)
