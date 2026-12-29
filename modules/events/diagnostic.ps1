[CmdletBinding()]
param(
    [ValidateRange(1, 720)]
    [int]$SinceHours = 24,

    [switch]$IncludeWarnings,

    [ValidateRange(1, 500)]
    [int]$MaxEvents = 50
)

$ErrorActionPreference = 'Stop'

. $PSScriptRoot\..\..\scripts\report-common.ps1
. $PSScriptRoot\..\..\scripts\diagnostic-data.ps1

function Write-Section {
    param([Parameter(Mandatory = $true)][string]$Title)
    Write-Host ''
    Write-Host "== $Title =="
}

function ConvertTo-OneLineMessage {
    param(
        [string]$Message,
        [int]$MaxLength = 240
    )

    if ([string]::IsNullOrWhiteSpace($Message)) {
        return 'No message'
    }

    $singleLine = (($Message -replace '\s+', ' ').Trim())

    if ($singleLine.Length -le $MaxLength) {
        return $singleLine
    }

    return ($singleLine.Substring(0, $MaxLength - 3) + '...')
}


function Get-EventErrorCodes {
    param([AllowEmptyString()][string]$Message)

    if ([string]::IsNullOrWhiteSpace($Message)) {
        return @()
    }

    # Event messages often contain many hexadecimal values that are not error
    # codes (timestamps, fault offsets, handles, identifiers). Only accept
    # values explicitly labelled as an error/status/exception code.
    $labelPattern = '(?:HRESULT|NTSTATUS|(?:error|exception|failure|status|return)\s+code|status|\u043A\u043E\u0434\s+(?:\u043E\u0448\u0438\u0431\u043A\u0438|\u0438\u0441\u043A\u043B\u044E\u0447\u0435\u043D\u0438\u044F|\u0441\u043E\u0441\u0442\u043E\u044F\u043D\u0438\u044F|\u0441\u0431\u043E\u044F|\u0432\u043E\u0437\u0432\u0440\u0430\u0442\u0430)|\b(?:error|\u043E\u0448\u0438\u0431\u043A[\u0430\u0438])\s*[:=]?\s*(?=0x[0-9A-F]))'
    # A malformed hex token must not fall through to a decimal zero or
    # yield a valid-looking prefix. Allow ordinary sentence punctuation.
    $valuePattern = '(?<Code>0x[0-9A-F]{1,16}|-?[0-9]+)(?!\w|\.[0-9])'
    $regex = New-Object System.Text.RegularExpressions.Regex(
        ('(?i)\b{0}\s*[:=]?\s*{1}' -f $labelPattern, $valuePattern)
    )

    $seen = @{}
    $codes = New-Object System.Collections.Generic.List[string]
    foreach ($match in $regex.Matches($Message)) {
        $value = [string]$match.Groups['Code'].Value
        if ($value -match '^(?i)0x') {
            $normalized = '0x' + $value.Substring(2).ToUpperInvariant()
        }
        else {
            $normalized = $value
        }

        if ($seen.ContainsKey($normalized)) {
            continue
        }

        $seen[$normalized] = $true
        $codes.Add($normalized)
    }

    return @($codes.ToArray())
}

function Get-EventDesignation {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$ProviderName,
        [Parameter(Mandatory = $true)][int]$Id,
        [AllowEmptyString()][string]$Message,
        $SignalRule
    )

    if ($null -ne $SignalRule -and -not [string]::IsNullOrWhiteSpace([string]$SignalRule.Message)) {
        return ([string]$SignalRule.Message).Trim().TrimEnd('.')
    }

    if (-not [string]::IsNullOrWhiteSpace($Message)) {
        # Preserve the first meaningful line before collapsing the full event
        # text. Many Windows events are multiline key/value records; joining
        # them first makes the designation unreadable.
        $firstLine = @(
            [System.Text.RegularExpressions.Regex]::Split($Message, '\r?\n') |
                ForEach-Object { $_.Trim() } |
                Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
                Select-Object -First 1
        )

        $designationSource = if ($firstLine.Count -gt 0) { [string]$firstLine[0] } else { $Message }
        $normalized = ConvertTo-OneLineMessage -Message $designationSource -MaxLength 160
        if ($normalized -match '^.+?[.!?](?=\s|$)') {
            return $Matches[0].Trim()
        }

        return $normalized
    }

    $providerLabel = if ([string]::IsNullOrWhiteSpace($ProviderName)) { 'Unknown provider' } else { $ProviderName }
    return ('{0} event {1}' -f $providerLabel, $Id)
}

function Get-EventSignalRule {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$LogName,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$ProviderName,
        [Parameter(Mandatory = $true)][int]$Id,
        [Parameter(Mandatory = $true)][int]$Level
    )

    # Microsoft documents Event ID 41 as an unexpected restart without a clean shutdown.
    # https://learn.microsoft.com/en-us/troubleshoot/windows-client/performance/event-id-41-restart
    if (
        $LogName -ieq 'System' -and
        $ProviderName -ieq 'Microsoft-Windows-Kernel-Power' -and
        $Id -eq 41 -and
        $Level -eq 1
    ) {
        return [pscustomobject][ordered]@{
            Severity = 'WARN'
            Code     = 'EVENT_UNEXPECTED_SHUTDOWN'
            Message  = 'Windows recorded an unexpected shutdown or restart.'
        }
    }

    # Microsoft documents NTFS Event ID 55 as a corrupt and unusable file-system structure.
    # https://learn.microsoft.com/en-us/services-hub/unified/health/remediation-steps-ad/investigate-a-serious-error-in-the-disk-subsystem
    if (
        $LogName -ieq 'System' -and
        $ProviderName -iin @('Ntfs', 'Microsoft-Windows-Ntfs') -and
        $Id -eq 55 -and
        $Level -eq 2
    ) {
        return [pscustomobject][ordered]@{
            Severity = 'WARN'
            Code     = 'EVENT_FILE_SYSTEM_CORRUPTION'
            Message  = 'Windows recorded an NTFS file-system corruption event.'
        }
    }

    return $null
}

function Group-EventLogEvents {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Events,
        [Parameter(Mandatory = $true)][datetime]$Cutoff
    )

    $eventsInWindow = @(
        foreach ($event in @($Events)) {
            if ($null -eq $event -or $null -eq $event.TimeCreated) {
                continue
            }

            if ([datetime]$event.TimeCreated -lt $Cutoff) {
                continue
            }

            $event
        }
    )

    $rawGroups = @($eventsInWindow | Group-Object -Property ProviderName, Id, Level)
    foreach ($rawGroup in $rawGroups) {
        $orderedEvents = @($rawGroup.Group | Sort-Object -Property TimeCreated)
        if ($orderedEvents.Count -eq 0) {
            continue
        }

        $representativeEvent = $orderedEvents[$orderedEvents.Count - 1]
        $providerName = [string]$representativeEvent.ProviderName
        $eventId = [int]$representativeEvent.Id
        $level = [int]$representativeEvent.Level
        $levelDisplayName = [string]$representativeEvent.LevelDisplayName
        if ([string]::IsNullOrWhiteSpace($levelDisplayName)) {
            $levelDisplayName = [string]$level
        }

        $representativeMessage = ConvertTo-OneLineMessage -Message ([string]$representativeEvent.Message)

        $logNames = @(
            $orderedEvents |
                ForEach-Object { [string]$_.LogName } |
                Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
                Sort-Object -Unique
        )

        $signalRule = $null
        foreach ($logName in $logNames) {
            $signalRule = Get-EventSignalRule -LogName $logName -ProviderName $providerName -Id $eventId -Level $level
            if ($null -ne $signalRule) {
                break
            }
        }

        $eventIdentifier = if ([string]::IsNullOrWhiteSpace($providerName)) {
            'UnknownProvider/{0}' -f $eventId
        }
        else {
            '{0}/{1}' -f $providerName, $eventId
        }
        $designation = Get-EventDesignation -ProviderName $providerName -Id $eventId -Message ([string]$representativeEvent.Message) -SignalRule $signalRule
        $errorCodes = @(Get-EventErrorCodes -Message ([string]$representativeEvent.Message))

        [pscustomobject][ordered]@{
            ProviderName          = $providerName
            Id                    = $eventId
            EventIdentifier       = $eventIdentifier
            Designation           = $designation
            ErrorCodes            = @($errorCodes)
            Level                 = $level
            LevelDisplayName      = $levelDisplayName
            Count                 = $orderedEvents.Count
            FirstOccurrence       = [datetime]$orderedEvents[0].TimeCreated
            LastOccurrence        = [datetime]$representativeEvent.TimeCreated
            RepresentativeMessage = $representativeMessage
            LogNames              = @($logNames)
            IsSignal              = ($null -ne $signalRule)
            SignalSeverity        = if ($null -eq $signalRule) { $null } else { $signalRule.Severity }
            SignalCode            = if ($null -eq $signalRule) { $null } else { $signalRule.Code }
            SignalMessage         = if ($null -eq $signalRule) { $null } else { $signalRule.Message }
        }
    }
}

function Read-EventLog {
    param(
        [Parameter(Mandatory = $true)][string]$LogName,
        [Parameter(Mandatory = $true)][datetime]$StartTime,
        [Parameter(Mandatory = $true)][int[]]$Levels,
        [Parameter(Mandatory = $true)][int]$EventLimit,
        [Nullable[datetime]]$EndTime = $null
    )

    try {
        $filter = @{
            LogName   = $LogName
            Level     = $Levels
            StartTime = $StartTime
        }
        if ($null -ne $EndTime) { $filter.EndTime = [datetime]$EndTime }

        # Request one extra record so an exact fit is not mistaken for truncation.
        $rows = @(Get-WinEvent -FilterHashtable $filter -MaxEvents ($EventLimit + 1) -ErrorAction Stop)
        return [pscustomobject]@{
            LogName = $LogName
            Events  = @($rows | Select-Object -First $EventLimit)
            Capped  = $rows.Count -gt $EventLimit
            Error   = $null
        }
    }
    catch {
        if ($_.FullyQualifiedErrorId -like '*NoMatchingEventsFound*') {
            return [pscustomobject]@{
                LogName = $LogName
                Events  = @()
                Capped  = $false
                Error   = $null
            }
        }

        return [pscustomobject]@{
            LogName = $LogName
            Events  = @()
            Capped  = $false
            Error   = $_.Exception.Message
        }
    }
}

function Read-HighSignalEvents {
    param(
        [Parameter(Mandatory = $true)][datetime]$Cutoff,
        [Nullable[datetime]]$EndTime = $null,
        [int]$LimitPerId = 128
    )

    # Keep one frequent signal from consuming the other signal's budget.
    $queries = @(
        @{ Id = 41; Level = 1 }
        @{ Id = 55; Level = 2 }
    )
    $signals = New-Object System.Collections.Generic.List[object]
    $capped = New-Object System.Collections.Generic.List[int]
    $failed = New-Object System.Collections.Generic.List[int]
    foreach ($query in $queries) {
        $filter = @{ LogName='System'; Id=$query.Id; Level=$query.Level; StartTime=$Cutoff }
        if ($null -ne $EndTime) { $filter.EndTime = [datetime]$EndTime }
        try {
            $rows = @(Get-WinEvent -FilterHashtable $filter -MaxEvents ($LimitPerId + 1) -ErrorAction Stop)
            if ($rows.Count -gt $LimitPerId) { $capped.Add($query.Id) }
            foreach ($row in @($rows | Select-Object -First $LimitPerId)) {
                if ($row.Id -ne $query.Id) { continue }
                if ($null -ne (Get-EventSignalRule -LogName ([string]$row.LogName) -ProviderName ([string]$row.ProviderName) -Id ([int]$row.Id) -Level ([int]$row.Level))) {
                    $signals.Add($row)
                }
            }
        }
        catch {
            if ($_.FullyQualifiedErrorId -notlike '*NoMatchingEventsFound*') { $failed.Add($query.Id) }
        }
    }

    $availability = if ($failed.Count -eq $queries.Count) { 'Unavailable' }
        elseif ($failed.Count -gt 0 -or $capped.Count -gt 0) { 'Partial' }
        else { 'Available' }
    return [pscustomobject]@{
        Events       = $signals.ToArray()
        Availability = $availability
        Error        = if ($failed.Count) { 'Unavailable event IDs: ' + ($failed -join ', ') } else { $null }
        CappedIds    = $capped.ToArray()
        LimitPerId   = $LimitPerId
        TotalLimit   = $queries.Count * $LimitPerId
    }
}

function Read-WheaEventSample {
    param(
        [Parameter(Mandatory = $true)][datetime]$StartTime,
        [Parameter(Mandatory = $true)][int[]]$Levels,
        [Nullable[datetime]]$EndTime = $null,
        [int]$Limit = 20
    )

    # WHEA events are Windows-recorded hardware-error evidence, not proof
    # of a failing component. Query independently of the general log cap.
    # https://learn.microsoft.com/en-us/windows-hardware/drivers/whea/whea-hardware-error-events
    try {
        $filter = @{
            LogName = 'System'
            ProviderName = 'Microsoft-Windows-WHEA-Logger'
            Level = $Levels
            StartTime = $StartTime
        }
        if ($null -ne $EndTime) { $filter.EndTime = [datetime]$EndTime }
        $rows = @(Get-WinEvent -FilterHashtable $filter -MaxEvents ($Limit + 1) -ErrorAction Stop)
        $startUtc = ([datetimeoffset]$StartTime).UtcDateTime
        $endUtc = if ($null -eq $EndTime) { $null } else { ([datetimeoffset]$EndTime).UtcDateTime }
        $matching = @($rows | Where-Object {
            $_.LogName -ieq 'System' -and $_.ProviderName -ieq 'Microsoft-Windows-WHEA-Logger' -and
            $_.Level -in $Levels -and $null -ne $_.TimeCreated -and
            ([datetimeoffset]$_.TimeCreated).UtcDateTime -ge $startUtc -and ($null -eq $endUtc -or ([datetimeoffset]$_.TimeCreated).UtcDateTime -lt $endUtc)
        } | Sort-Object -Property TimeCreated -Descending)
        return [pscustomobject]@{ Events = @($matching | Select-Object -First $Limit); Capped = ($rows.Count -gt $Limit); Error = $null }
    }
    catch {
        if ($_.FullyQualifiedErrorId -like '*NoMatchingEventsFound*') {
            return [pscustomobject]@{ Events = @(); Capped = $false; Error = $null }
        }
        return [pscustomobject]@{ Events = @(); Capped = $false; Error = $_.Exception.Message }
    }
}

function Read-WheaEventContext {
    param(
        [Parameter(Mandatory = $true)][datetime]$StartTime,
        [Nullable[datetime]]$EndTime = $null,
        [int]$Limit = 20
    )

    # A burst of warnings must never displace an older critical/error event.
    $severe = Read-WheaEventSample -StartTime $StartTime -EndTime $EndTime -Levels 1,2 -Limit $Limit
    $warnings = Read-WheaEventSample -StartTime $StartTime -EndTime $EndTime -Levels 3 -Limit $Limit
    return [pscustomobject]@{ Severe = $severe; Warnings = $warnings }
}

function Write-WheaEventContext {
    param([Parameter(Mandatory = $true)]$Result)

    Write-Section 'WHEA Hardware Error Events (Context)'
    $criticalOrError = @($Result.Severe.Events)
    $wheaEvents = @($criticalOrError + $Result.Warnings.Events)
    $severeCount = if ($null -ne $Result.Severe.Error) { 'unavailable' } else { $criticalOrError.Count }
    $warningCount = if ($null -ne $Result.Warnings.Error) { 'unavailable' } else { $Result.Warnings.Events.Count }
    Write-Host ('Critical/error: {0}; warning: {1}' -f $severeCount, $warningCount)
    if ($Result.Severe.Capped) { Write-Host 'Critical/error sample capped; older matches may be omitted.' }
    if ($Result.Warnings.Capped) { Write-Host 'Warning sample capped; older matches may be omitted.' }
    if ($wheaEvents.Count -eq 0) {
        if ($null -ne $Result.Severe.Error -or $null -ne $Result.Warnings.Error) { return }
        Write-Host 'No matching WHEA events returned; this does not establish hardware health.'
        return
    }

    foreach ($eventGroup in @($wheaEvents | Group-Object -Property Id, Level)) {
        $latest = $eventGroup.Group[0]
        Write-Host ('Event ID={0}; Level={1}; Count={2}; Last={3:o}' -f $latest.Id, $latest.Level, $eventGroup.Count, ([datetime]$latest.TimeCreated))
    }
    Write-Host 'Event levels are recorded evidence only; inspect the related event details before attributing a fault to hardware.'
    if ($criticalOrError.Count -gt 0) {
        $coverage = if ($Result.Severe.Capped) { 'sample capped; older matches may be omitted' } else { 'query window' }
        $latestError = $criticalOrError[0]
        Write-WdtFinding -Severity WARN -Code 'EVENT_WHEA_HARDWARE_ERROR' -Message 'Windows recorded a WHEA hardware-error event at critical or error level. The cause is not established.' -Evidence ('Collected={0}; LatestId={1}; LatestTime={2:o}; Coverage={3}' -f $criticalOrError.Count, $latestError.Id, ([datetime]$latestError.TimeCreated), $coverage)
    }
}

Write-Host 'Windows Diagnostics Toolkit - Event Log Check'
Write-Host 'Mode: read-only'

$startTime = (Get-Date).AddHours(-1 * $SinceHours)
$dataRequest = Get-WdtDataRequest
$dataEndTime = $null
if ($dataRequest.Enabled) {
    $dataEndTime = ([datetimeoffset](Get-Date)).UtcDateTime
    if ($null -ne $dataRequest.StartUtc) {
        $startTime = ([datetimeoffset]$dataRequest.StartUtc).UtcDateTime
        $dataEndTime = ([datetimeoffset]$dataRequest.EndUtc).UtcDateTime
    }
}
$levels = @(1, 2)
$levelNames = @('Critical', 'Error')

if ($IncludeWarnings) {
    $levels += 3
    $levelNames += 'Warning'
}

$logs = @('System', 'Application')
$logResults = foreach ($log in $logs) {
    Read-EventLog -LogName $log -StartTime $startTime -Levels $levels -EventLimit $MaxEvents -EndTime $dataEndTime
}
$signalResult = Read-HighSignalEvents -Cutoff $startTime -EndTime $dataEndTime
$wheaResult = Read-WheaEventContext -StartTime $startTime -EndTime $dataEndTime

$contextEvents = @(
    $logResults |
        ForEach-Object { $_.Events }
)

$events = New-Object System.Collections.Generic.List[object]
$seenEvents = @{}
$eventKeySeparator = [string][char]0
foreach ($event in @($contextEvents + @($signalResult.Events))) {
    $recordId = [string]$event.RecordId
    if (-not [string]::IsNullOrWhiteSpace($recordId)) {
        $eventKey = (@('Record', [string]$event.LogName, $recordId) -join $eventKeySeparator)
    }
    else {
        $eventTime = if ($null -eq $event.TimeCreated) { '' } else { ([datetime]$event.TimeCreated).ToString('o') }
        $eventKey = @(
            'Value',
            [string]$event.LogName,
            [string]$event.ProviderName,
            [string]$event.Id,
            [string]$event.Level,
            $eventTime,
            [string]$event.Message
        ) -join $eventKeySeparator
    }

    if ($seenEvents.ContainsKey($eventKey)) {
        continue
    }

    $seenEvents[$eventKey] = $true
    $events.Add($event)
}

if ($dataRequest.Enabled) {
    $dataSources = New-Object 'System.Collections.Generic.List[object]'
    $dataFacts = New-Object 'System.Collections.Generic.List[object]'
    $dataEvidence = New-Object 'System.Collections.Generic.List[object]'
    $sourceByLog=@{}; $sourceIndex=0; $recordIndex=0
    foreach ($logResult in @($logResults)) {
        $sourceIndex++; $sourceId='event-log-' + $sourceIndex; $sourceByLog[$logResult.LogName]=$sourceId
        $availability = if ($logResult.Capped) { 'Partial' } else { Get-WdtDataAvailability $logResult.Error }
        $dataSources.Add((New-WdtDataSource -Id $sourceId -Kind History -Scope ($logResult.LogName + '/Levels=' + ($levels -join ',')) -Availability $availability -QueryComplete ($availability -eq 'Available') -Truncated ($availability -eq 'Partial') -Limit $MaxEvents -StartUtc ([datetimeoffset]$startTime) -EndUtc ([datetimeoffset]$dataEndTime) -Error $logResult.Error))
    }
    $signalAvailability = $signalResult.Availability
    $dataSources.Add((New-WdtDataSource -Id 'high-signals' -Kind History -Scope 'System/Id=41,55/ProviderLevelRules' -Limit $signalResult.TotalLimit -Truncated ($signalResult.CappedIds.Count -gt 0) -Availability $signalAvailability -QueryComplete ($signalAvailability -eq 'Available') -StartUtc ([datetimeoffset]$startTime) -EndUtc ([datetimeoffset]$dataEndTime) -Error $signalResult.Error))
    # The merge keeps primary records first. Index them once for snapshot attribution.
    $primaryRecords = @{}
    foreach ($record in $contextEvents) { $primaryRecords[$record] = $true }
    foreach ($event in @($events.ToArray())) {
        $time=Get-WdtDataTimestamp $event.TimeCreated
        if (-not (Test-WdtDataInWindow $time.Utc ([datetimeoffset]$startTime) ([datetimeoffset]$dataEndTime))) { continue }
        $recordIndex++; $evidenceId='e' + $recordIndex
        $sourceId=$sourceByLog[[string]$event.LogName]
        if ($null -eq $sourceId -or -not $primaryRecords.ContainsKey($event)) { $sourceId='high-signals' }
        $dataEvidence.Add((New-WdtDataEvidence -Id $evidenceId -SourceId $sourceId -TimestampUtc $time.Utc -TimePrecision $time.Precision -OriginalOffset $time.Offset -LogName ([string]$event.LogName) -Provider ([string]$event.ProviderName) -EventId ([int]$event.Id) -RecordId ([string]$event.RecordId) -Kind Event -Message (ConvertTo-WdtDataMessage ([string]$event.Message))))
        $dataFacts.Add((New-WdtDataFact -Id ('f'+$recordIndex) -Type EventObservation -Key ('{0}|{1}|{2}' -f $event.ProviderName,$event.Id,$event.Level) -Values @{Provider=[string]$event.ProviderName; EventId=[int]$event.Id; Level=[int]$event.Level} -Comparison Windowed -SourceIds @($sourceId) -EvidenceIds @($evidenceId)))
    }
    Write-WdtDiagnosticData (New-WdtDiagnosticData -ModuleId Events -WindowStartUtc ([datetimeoffset]$startTime) -WindowEndUtc ([datetimeoffset]$dataEndTime) -Sources @($dataSources.ToArray()) -Facts @($dataFacts.ToArray()) -Evidence @($dataEvidence.ToArray()))
}

$groupSort = @(
    @{ Expression = { if ($_.IsSignal) { 0 } else { 1 } }; Ascending = $true },
    @{ Expression = { $_.LastOccurrence }; Descending = $true },
    @{ Expression = { $_.Count }; Descending = $true },
    @{ Expression = { $_.ProviderName }; Ascending = $true },
    @{ Expression = { $_.Id }; Ascending = $true }
)
$eventGroups = @(
    Group-EventLogEvents -Events @($events.ToArray()) -Cutoff $startTime |
        Sort-Object -Property $groupSort
)
$displayedGroups = @($eventGroups | Select-Object -First $MaxEvents)
$totalEventCount = 0
foreach ($group in $eventGroups) {
    $totalEventCount += $group.Count
}

$sourceGroups = @(
    $events.ToArray() |
        Group-Object -Property ProviderName |
        Sort-Object -Property @{ Expression = 'Count'; Descending = $true }, @{ Expression = 'Name'; Ascending = $true } |
        Select-Object -First 10
)

$unavailableLogs = @($logResults | Where-Object { $null -ne $_.Error })
$cappedLogs = @($logResults | Where-Object { $_.Capped })
$dataAvailability = if ($unavailableLogs.Count -eq 0 -and $cappedLogs.Count -eq 0 -and $signalResult.Availability -eq 'Available') {
    'Available'
}
elseif ($unavailableLogs.Count -eq $logs.Count -and $signalResult.Availability -eq 'Unavailable') {
    'Unavailable'
}
else {
    'Partial'
}

if ($dataAvailability -ne 'Available') {
    Write-WdtSourceLimit -Status $dataAvailability
}
elseif ($wheaResult.Severe.Error -or $wheaResult.Warnings.Error -or $wheaResult.Severe.Capped -or $wheaResult.Warnings.Capped) {
    # WHEA is additional text context and does not change schema-1 history.
    Write-WdtSourceLimit
}

if ($dataAvailability -eq 'Unavailable') {
    Write-WdtFinding -Severity WARN -Code 'EVENT_LOG_ASSESSMENT_UNAVAILABLE' -Message 'Event Log assessment could not be completed because all primary event sources were unavailable.' -Evidence 'Unavailable=System, Application, High-signal query'
}

foreach ($group in @($eventGroups | Where-Object { $_.IsSignal })) {
    $findingEvidence = 'Count={0}; First={1:o}; Last={2:o}; Provider={3}; Id={4}; Level={5}; Logs={6}' -f
        $group.Count,
        $group.FirstOccurrence,
        $group.LastOccurrence,
        $group.ProviderName,
        $group.Id,
        $group.Level,
        ($group.LogNames -join ', ')

    Write-WdtFinding -Severity $group.SignalSeverity -Code $group.SignalCode -Message $group.SignalMessage -Evidence $findingEvidence
}

Write-Section 'Summary'
if ($dataRequest.Enabled -and $null -ne $dataRequest.StartUtc) {
    Write-Host ('Time window [UTC) : {0} / {1}' -f $dataRequest.StartUtc,$dataRequest.EndUtc)
}
else { Write-Host ('Time window     : Last {0} hour(s), since {1}' -f $SinceHours, $startTime) }
Write-Host ('Logs checked    : {0}' -f ($logs -join ', '))
Write-Host ('Levels included : {0}' -f ($levelNames -join ', '))
Write-Host ('Data availability: {0}' -f $dataAvailability)
Write-Host ('Total events    : {0}' -f $totalEventCount)
Write-Host ('Event groups    : {0}' -f $eventGroups.Count)
Write-Host ('Displayed groups: {0}' -f $displayedGroups.Count)

foreach ($result in $logResults) {
    if ($null -eq $result.Error) {
        Write-Host ('{0,-15}: {1} context event(s)' -f $result.LogName, $result.Events.Count)
    }
    else {
        Write-Host ('{0,-15}: unavailable - {1}' -f $result.LogName, (ConvertTo-OneLineMessage -Message $result.Error))
    }
}

foreach ($log in $cappedLogs) {
    Write-Host ('Partial history: {0} capped at {1} context events. Older records may be omitted.' -f $log.LogName, $MaxEvents)
}

Write-Host ('High-signal query: {0} event(s)' -f $signalResult.Events.Count)
if ($signalResult.CappedIds.Count) {
    Write-Host ('Partial history: event IDs {0} capped at {1} records each.' -f ($signalResult.CappedIds -join ', '), $signalResult.LimitPerId)
}
if ($signalResult.Error) { Write-Host $signalResult.Error }

Write-Section 'Top Sources'
if ($sourceGroups.Count -eq 0) {
    Write-Host 'No matching event sources found.'
}
else {
    foreach ($group in $sourceGroups) {
        $providerName = if ([string]::IsNullOrWhiteSpace($group.Name)) { 'Unknown' } else { $group.Name }
        Write-Host ('{0,-50} {1,5}' -f $providerName, $group.Count)
    }
}

Write-Section 'Recent Events'
if ($displayedGroups.Count -eq 0) {
    Write-Host 'No matching events found.'
}
else {
    foreach ($group in $displayedGroups) {
        $errorCodeText = if (@($group.ErrorCodes).Count -eq 0) { 'None detected in event text' } else { @($group.ErrorCodes) -join ', ' }

        Write-Host ('ProviderName          : {0}' -f $group.ProviderName)
        Write-Host ('Id                    : {0}' -f $group.Id)
        Write-Host ('Event identifier      : {0}' -f $group.EventIdentifier)
        Write-Host ('Designation           : {0}' -f $group.Designation)
        Write-Host ('Error code(s)         : {0}' -f $errorCodeText)
        Write-Host ('Level                 : {0}' -f $group.LevelDisplayName)
        Write-Host ('LogNames              : {0}' -f ($group.LogNames -join ', '))
        Write-Host ('Count                 : {0}' -f $group.Count)
        Write-Host ('First occurrence      : {0}' -f $group.FirstOccurrence)
        Write-Host ('Last occurrence       : {0}' -f $group.LastOccurrence)
        Write-Host ('Representative message: {0}' -f $group.RepresentativeMessage)
        if ($group.IsSignal) {
            Write-Host ('Signal                : {0}' -f $group.SignalCode)
        }
        Write-Host ''
    }
}

# Supplementary context does not alter the structured snapshot or incident contract.
Write-WheaEventContext -Result $wheaResult
