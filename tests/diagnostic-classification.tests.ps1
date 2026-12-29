[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repositoryRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repositoryRoot 'scripts\report-common.ps1')
function Assert-True { param([bool]$Condition, [string]$Message) if (-not $Condition) { throw $Message } }
function Assert-Equal { param($Expected, $Actual, [string]$Message) if ($Expected -ne $Actual) { throw "$Message Expected=$Expected Actual=$Actual" } }
function Import-TestFunctions {
    param([string]$Path, [string[]]$Names)
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    foreach ($name in $Names) {
        $definition = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name }, $true)
        $scriptDefinition = $definition.Extent.Text -replace ('^function\s+' + [regex]::Escape($name)), ('function script:' + $name)
        Invoke-Expression $scriptDefinition
    }
}

$now = Get-Date

# Event Log fixtures: severity alone is context; exact rules, grouping, cutoff,
# provider identity, and partial source availability are deterministic.
$eventsScript = Join-Path $repositoryRoot 'modules\events\diagnostic.ps1'
Import-TestFunctions $eventsScript @('ConvertTo-OneLineMessage','Get-EventErrorCodes','Get-EventDesignation','Get-EventSignalRule','Group-EventLogEvents','Read-EventLog')
Assert-True ($null -eq (Get-EventSignalRule 'Application' 'Fixture-Provider' 1000 2)) 'A generic Error event must remain context.'
Assert-True ($null -eq (Get-EventSignalRule 'System' 'Microsoft-Windows-DistributedCOM' 10016 2)) 'Expected DCOM 10016 noise must remain context.'
Assert-True ($null -eq (Get-EventSignalRule 'System' 'Fixture-Kernel-Power' 41 1)) 'Event ID 41 from another provider must not match.'
Assert-True ($null -eq (Get-EventSignalRule 'System' 'Microsoft-Windows-Kernel-Power' 41 2)) 'Kernel-Power 41 with the wrong level must not match.'
Assert-Equal 'EVENT_UNEXPECTED_SHUTDOWN' (Get-EventSignalRule 'System' 'Microsoft-Windows-Kernel-Power' 41 1).Code 'Kernel-Power 41 must be a documented signal.'
Assert-Equal 'EVENT_FILE_SYSTEM_CORRUPTION' (Get-EventSignalRule 'System' 'Ntfs' 55 2).Code 'NTFS 55 must be a documented signal.'

$errorCodeFixture = 'Failure HRESULT 0x80070005; status 0xc0000005; duplicate HRESULT 0X80070005.'
$errorCodeValues = @(Get-EventErrorCodes $errorCodeFixture)
Assert-Equal 2 $errorCodeValues.Count 'Event error-code extraction must deduplicate codes case-insensitively.'
Assert-Equal '0x80070005' $errorCodeValues[0] 'HRESULT normalization failed.'
Assert-Equal '0xC0000005' $errorCodeValues[1] 'NTSTATUS-style code normalization failed.'
Assert-Equal 0 @(Get-EventErrorCodes 'No hexadecimal error code here.').Count 'Events without hexadecimal codes must not invent one.'
$applicationErrorCodes = @(Get-EventErrorCodes 'Faulting app timestamp: 0x5c157f86; faulting module timestamp: 0x5c157efa; Exception code: 0xc0000005; Fault offset: 0x00001581; process id: 0x9adc.')
Assert-Equal 1 $applicationErrorCodes.Count 'Unlabelled hexadecimal metadata must not be reported as error codes.'
Assert-Equal '0xC0000005' $applicationErrorCodes[0] 'The labelled exception code must be retained.'
$russianErrorText = '"\u041A\u043E\u0434 \u043E\u0448\u0438\u0431\u043A\u0438: -2147024891"' | ConvertFrom-Json
$decimalErrorCodes = @(Get-EventErrorCodes $russianErrorText)
Assert-Equal 1 $decimalErrorCodes.Count 'A labelled decimal Windows error code must produce exactly one code.'
Assert-Equal '-2147024891' $decimalErrorCodes[0] 'Labelled decimal Windows error codes must be retained.'
foreach ($malformed in @('Status: 0x', 'Error code: 0xABCDZZ', 'HRESULT 0x00000000000000001234', 'Status: 123abc', 'Status: 123.4', 'Substatus: 0xFF')) {
    Assert-Equal 0 @(Get-EventErrorCodes $malformed).Count 'Malformed values and label suffixes must not produce partial codes.'
}
Assert-Equal '0xABCDEF' @(Get-EventErrorCodes 'Status: 0x; error code: 0xabcdef.')[0] 'A broken value must not suppress a later valid code.'
Assert-Equal 'Service failed to start.' (Get-EventDesignation 'Fixture-Service' 7000 'Service failed to start. Extra diagnostic text follows.' $null) 'Generic event designation must use the first concise sentence from the event message.'
Assert-Equal 'Faulting application: app.exe' (Get-EventDesignation 'Application Error' 1000 "Faulting application: app.exe`r`nFaulting module: module.dll`r`nException code: 0xc0000005" $null) 'Multiline event designations must use only the first meaningful line.'
Assert-Equal 'Windows recorded an unexpected shutdown or restart' (Get-EventDesignation 'Microsoft-Windows-Kernel-Power' 41 'fixture' (Get-EventSignalRule 'System' 'Microsoft-Windows-Kernel-Power' 41 1)) 'Documented signal designation must take precedence over raw event text.'

$eventCutoff = $now.AddHours(-24)
$eventFixtures = @(
    [pscustomobject]@{ ProviderName='Fixture-Provider'; Id=7000; Level=2; LevelDisplayName='Error'; LogName='Application'; TimeCreated=$now.AddHours(-3); Message='first'; RecordId=1 },
    [pscustomobject]@{ ProviderName='Fixture-Provider'; Id=7000; Level=2; LevelDisplayName='Error'; LogName='Application'; TimeCreated=$now.AddHours(-2); Message='second'; RecordId=2 },
    [pscustomobject]@{ ProviderName='Fixture-Provider'; Id=7000; Level=2; LevelDisplayName='Error'; LogName='Application'; TimeCreated=$now.AddHours(-1); Message='Representative failure. Error code: 0x80070005'; RecordId=3 },
    [pscustomobject]@{ ProviderName='Other-Provider'; Id=7000; Level=2; LevelDisplayName='Error'; LogName='Application'; TimeCreated=$now.AddMinutes(-30); Message='other provider'; RecordId=4 },
    [pscustomobject]@{ ProviderName='Microsoft-Windows-Kernel-Power'; Id=41; Level=1; LevelDisplayName='Critical'; LogName='System'; TimeCreated=$now.AddDays(-2); Message='old signal'; RecordId=5 }
)
$eventGroups = @(Group-EventLogEvents $eventFixtures $eventCutoff)
Assert-Equal 2 $eventGroups.Count 'Different providers with the same Event ID must remain separate, and old events must be excluded.'
$repeatedEventGroup = @($eventGroups | Where-Object { $_.ProviderName -eq 'Fixture-Provider' })[0]
Assert-Equal 3 $repeatedEventGroup.Count 'Repeated events must be grouped.'
Assert-Equal 'Representative failure. Error code: 0x80070005' $repeatedEventGroup.RepresentativeMessage 'The latest event must provide the representative message.'
Assert-Equal 'Fixture-Provider/7000' $repeatedEventGroup.EventIdentifier 'Grouped events must expose a stable provider/Event ID identifier.'
Assert-Equal 'Representative failure.' $repeatedEventGroup.Designation 'Generic grouped events must expose a concise human-readable designation.'
Assert-Equal 1 @($repeatedEventGroup.ErrorCodes).Count 'Grouped events must expose error codes from the representative event text.'
Assert-Equal '0x80070005' $repeatedEventGroup.ErrorCodes[0] 'Grouped event error code was not normalized.'
Assert-True (-not $repeatedEventGroup.IsSignal) 'A grouped generic Error event must not become a finding.'

$messageFixtures = @(
    [pscustomobject]@{ ProviderName='Fixture-Whitespace'; Id=7100; Level=2; LevelDisplayName='Error'; LogName='Application'; TimeCreated=$now.AddHours(-1); Message="   `r`n`t "; RecordId=6 },
    [pscustomobject]@{ ProviderName='Fixture-LongMessage'; Id=7101; Level=2; LevelDisplayName='Error'; LogName='Application'; TimeCreated=$now.AddHours(-1); Message=("line1`r`nline2 " + ('x' * 300)); RecordId=7 }
)
$messageGroups = @(Group-EventLogEvents $messageFixtures $eventCutoff)
$whitespaceGroup = @($messageGroups | Where-Object { $_.ProviderName -eq 'Fixture-Whitespace' })[0]
Assert-Equal 'No message' $whitespaceGroup.RepresentativeMessage 'A whitespace-only message must normalize to No message.'
$longGroup = @($messageGroups | Where-Object { $_.ProviderName -eq 'Fixture-LongMessage' })[0]
Assert-Equal 240 $longGroup.RepresentativeMessage.Length 'A long message must be truncated to 240 characters.'
Assert-True ($longGroup.RepresentativeMessage.EndsWith('...')) 'A truncated message must end with an ellipsis.'
Assert-True ($longGroup.RepresentativeMessage.StartsWith('line1 line2 ')) 'Message whitespace runs must collapse to single spaces.'

function script:Get-WinEvent {
    [CmdletBinding()]
    param([hashtable]$FilterHashtable, [int]$MaxEvents)
    throw 'Fixture event log access denied.'
}
try {
    $unavailableEventLog = Read-EventLog 'Application' $eventCutoff @(1,2) 50
    Assert-True ($null -ne $unavailableEventLog.Error) 'An unavailable event log must be returned as context.'
    Assert-Equal 0 @($unavailableEventLog.Events).Count 'An unavailable event log must not invent events.'
}
finally {
    Remove-Item Function:\Get-WinEvent -ErrorAction SilentlyContinue
}

Import-TestFunctions $eventsScript @('Read-HighSignalEvents')
$signals = & {
    function Get-WinEvent {
        [CmdletBinding()] param([hashtable]$FilterHashtable,[int]$MaxEvents)
        if ($MaxEvents -ne 3) { throw 'Expected a bounded query with one lookahead.' }
        if ($FilterHashtable.Id -eq 41) {
            1..3 | ForEach-Object { [pscustomobject]@{LogName='System'; ProviderName='Microsoft-Windows-Kernel-Power'; Id=41; Level=1} }
        }
        else {
            [pscustomobject]@{LogName='System'; ProviderName='Ntfs'; Id=55; Level=2}
            [pscustomobject]@{LogName='System'; ProviderName='Other'; Id=55; Level=2}
        }
    }
    Read-HighSignalEvents -Cutoff $eventCutoff -LimitPerId 2
}
Assert-Equal Partial $signals.Availability 'A truncated signal sample must be partial.'
Assert-Equal 3 $signals.Events.Count 'Frequent restarts must not displace NTFS corruption or admit unrelated events.'
Assert-Equal 55 $signals.Events[-1].Id 'The independent NTFS query must survive a restart flood.'
Assert-Equal '41' ($signals.CappedIds -join ',') 'Only the query with an extra record is truncated.'
$oneSignal = & {
    function Get-WinEvent {
        [CmdletBinding()] param([hashtable]$FilterHashtable,[int]$MaxEvents)
        if ($FilterHashtable.Id -eq 41) { throw 'Fixture unavailable.' }
        [pscustomobject]@{LogName='System'; ProviderName='Ntfs'; Id=55; Level=2}
    }
    Read-HighSignalEvents -Cutoff $eventCutoff
}
Assert-Equal Partial $oneSignal.Availability 'A failed restart query must not discard the NTFS query.'
Assert-Equal 55 $oneSignal.Events[0].Id 'A valid NTFS result must survive a partial query failure.'

$previousProtocolMode = $env:WDT_FINDING_PROTOCOL
try {
    $eventModuleOutput = @(& {
            function Get-WinEvent {
                [CmdletBinding()]
                param([hashtable]$FilterHashtable, [int]$MaxEvents)

                $recent = Get-Date
                if ($FilterHashtable.LogName -eq 'Application') { throw 'Fixture application log access denied.' }
                if ($FilterHashtable.ContainsKey('Id')) {
                    return [pscustomobject]@{ ProviderName='Microsoft-Windows-Kernel-Power'; Id=41; Level=1; LevelDisplayName='Critical'; LogName='System'; TimeCreated=$recent; Message='fixture unexpected restart'; RecordId=42 }
                }
                return @(
                    [pscustomobject]@{ ProviderName='Fixture-Provider'; Id=1000; Level=2; LevelDisplayName='Error'; LogName='System'; TimeCreated=$recent; Message='Generic failure. HRESULT 0x80070005.'; RecordId=41 },
                    [pscustomobject]@{ ProviderName='Microsoft-Windows-Kernel-Power'; Id=41; Level=1; LevelDisplayName='Critical'; LogName='System'; TimeCreated=$recent; Message='fixture unexpected restart'; RecordId=42 }
                )
            }

            $env:WDT_FINDING_PROTOCOL = '1'
            & $eventsScript -SinceHours 24 6>&1 | ForEach-Object { [string]$_ }
        })

    $eventAssessmentUnavailableOutput = @(& {
            function Get-WinEvent {
                [CmdletBinding()]
                param([hashtable]$FilterHashtable, [int]$MaxEvents)

                throw 'Fixture all event sources unavailable.'
            }

            $env:WDT_FINDING_PROTOCOL = '1'
            & $eventsScript -SinceHours 24 6>&1 | ForEach-Object { [string]$_ }
        })
}
finally {
    $env:WDT_FINDING_PROTOCOL = $previousProtocolMode
}
$eventModuleText = $eventModuleOutput -join "`n"
Assert-True ($eventModuleText.Contains('EVENT_UNEXPECTED_SHUTDOWN')) 'A documented high-signal event must emit a finding.'
Assert-True ($eventModuleText.Contains('Event identifier      : Fixture-Provider/1000')) 'Event output must include provider/Event ID identifier.'
Assert-True ($eventModuleText.Contains('Designation           : Generic failure.')) 'Event output must include a concise designation.'
Assert-True ($eventModuleText.Contains('Error code(s)         : 0x80070005')) 'Event output must include hexadecimal Windows error codes found in the event message.'
Assert-True (-not $eventModuleText.Contains('RECENT_ERROR_EVENTS')) 'A generic Error event must not emit the legacy blanket finding.'
Assert-True (-not $eventModuleText.Contains('EVENT_LOG_SOURCE_UNAVAILABLE')) 'Partial event-log access must remain context.'
Assert-True (-not $eventModuleText.Contains('EVENT_LOG_ASSESSMENT_UNAVAILABLE')) 'One unavailable Event Log source with working fallbacks must remain context.'
Assert-True (-not ($eventModuleText -match '"Severity":"ERROR"')) 'Partial event-log access must not create ERROR.'
$eventAssessmentUnavailableText = $eventAssessmentUnavailableOutput -join "`n"
Assert-Equal 1 ([regex]::Matches($eventAssessmentUnavailableText, '@@WDT_FINDING@@').Count) 'Complete Event Log source loss must emit exactly one finding.'
Assert-Equal 1 ([regex]::Matches($eventAssessmentUnavailableText, 'EVENT_LOG_ASSESSMENT_UNAVAILABLE').Count) 'Complete Event Log source loss must emit one assessment-level code.'
Assert-True ($eventAssessmentUnavailableText.Contains('assessment could not be completed')) 'Event Log availability message must describe an incomplete assessment.'
Assert-True ($eventAssessmentUnavailableText.Contains('"Severity":"WARN"')) 'Event Log assessment availability must emit WARN.'
Assert-True (-not ($eventAssessmentUnavailableText -match '"Severity":"ERROR"')) 'Event Log availability must never create ERROR.'

# Windows Update fixtures: only confirmed event templates, update-specific reboot
# indicators, and explicit core-infrastructure failures create findings.
$updatesScript = Join-Path $repositoryRoot 'modules\updates\diagnostic.ps1'
Import-TestFunctions $updatesScript @('Get-PendingRebootFindingIndicators','Get-WindowsUpdateInfrastructureState','ConvertTo-WindowsUpdateFailure','Group-WindowsUpdateFailures','Read-WindowsUpdateEvents')
$manualUpdateService = [pscustomobject]@{ Name='wuauserv'; State='Stopped'; StartMode='Manual'; ExitCode=0 }
Assert-Equal 'Normal' (Get-WindowsUpdateInfrastructureState @($manualUpdateService) $true).State 'A stopped manual update service must remain context.'
$notStartedUpdateService = [pscustomobject]@{ Name='wuauserv'; State='Stopped'; StartMode='Manual'; ExitCode=1077 }
Assert-Equal 'Normal' (Get-WindowsUpdateInfrastructureState @($notStartedUpdateService) $true).State 'ExitCode 1077 must not turn an idle update service into a finding.'
Assert-Equal 'ConfirmedProblem' (Get-WindowsUpdateInfrastructureState @([pscustomobject]@{ Name='wuauserv'; State='Stopped'; StartMode='Disabled'; ExitCode=0 }) $true).State 'A disabled core update service must be explicit infrastructure damage.'
Assert-Equal 'ConfirmedProblem' (Get-WindowsUpdateInfrastructureState @() $true).State 'A missing core update service must be explicit infrastructure damage.'
Assert-Equal 'Indeterminate' (Get-WindowsUpdateInfrastructureState @() $false).State 'Unavailable service inventory must remain indeterminate.'

$pendingIndicators = @(
    [pscustomobject]@{ Name='PendingFileRenameOperations' },
    [pscustomobject]@{ Name='Windows Update Auto Update RebootRequired' }
)
$findingIndicators = @(Get-PendingRebootFindingIndicators $pendingIndicators)
Assert-Equal 1 $findingIndicators.Count 'Only an update-specific reboot indicator must create PENDING_REBOOT.'
Assert-Equal 'Windows Update Auto Update RebootRequired' $findingIndicators[0].Name 'The update-specific reboot indicator was not selected.'
Assert-Equal 0 @(Get-PendingRebootFindingIndicators @([pscustomobject]@{ Name='PendingFileRenameOperations' })).Count 'A generic pending file rename must remain context.'

$updateGuid = '11111111-2222-3333-4444-555555555555'
$installFailure = ConvertTo-WindowsUpdateFailure ([pscustomobject]@{
        ProviderName='Microsoft-Windows-WindowsUpdateClient'; Id=20; Version=1; LogName='System'; TimeCreated=$now.AddHours(-2)
        Properties=@(-2147024894, 'Fixture cumulative update', $updateGuid, 1); Message='fixture install failure'
    }) -IncludeMessage
Assert-Equal 'Installation' $installFailure.Kind 'Event 20 must be classified as an installation failure.'
Assert-Equal '0x80070002' $installFailure.ErrorCode 'A signed Windows Update error code must be normalized.'
Assert-Equal $updateGuid $installFailure.UpdateIdentifier 'Event 20 update identifier was not extracted.'

$downloadV0 = ConvertTo-WindowsUpdateFailure ([pscustomobject]@{
        ProviderName='Microsoft-Windows-WindowsUpdateClient'; Id=31; Version=0; LogName='Microsoft-Windows-WindowsUpdateClient/Operational'; TimeCreated=$now.AddHours(-1)
        Properties=@('0x80240017', $updateGuid, 7)
    })
Assert-Equal 'Download' $downloadV0.Kind 'Event 31 must be classified as a download failure.'
Assert-Equal 'Unknown update' $downloadV0.Title 'Event 31 version 0 has no title field.'
Assert-Equal '0x80240017' $downloadV0.ErrorCode 'Event 31 version 0 error code was not extracted.'
Assert-Equal $updateGuid $downloadV0.UpdateIdentifier 'Event 31 version 0 update identifier was not extracted.'

$downloadV1 = ConvertTo-WindowsUpdateFailure ([pscustomobject]@{
        ProviderName='Microsoft-Windows-WindowsUpdateClient'; Id=31; Version=1; LogName='Microsoft-Windows-WindowsUpdateClient/Operational'; TimeCreated=$now.AddMinutes(-30)
        Properties=@('Fixture feature update', '0x80240017', $updateGuid, 7)
    })
Assert-Equal 'Fixture feature update' $downloadV1.Title 'Event 31 version 1 title was not extracted.'
Assert-True ($null -eq (ConvertTo-WindowsUpdateFailure ([pscustomobject]@{ ProviderName='Fixture-Provider'; Id=20; LogName='System'; TimeCreated=$now }))) 'An Event 20 from another provider must remain context.'
Assert-True ($null -eq (ConvertTo-WindowsUpdateFailure ([pscustomobject]@{ ProviderName='Microsoft-Windows-WindowsUpdateClient'; Id=20; LogName='Microsoft-Windows-WindowsUpdateClient/Operational'; TimeCreated=$now }))) 'Event 20 outside its manifest-defined System channel must remain context.'
Assert-True ($null -eq (ConvertTo-WindowsUpdateFailure ([pscustomobject]@{ ProviderName='Microsoft-Windows-WindowsUpdateClient'; Id=31; LogName='System'; TimeCreated=$now }))) 'Event 31 outside its manifest-defined Operational channel must remain context.'

$boundedUpdates = & {
    function Get-WinEvent {
        [CmdletBinding()] param([hashtable]$FilterHashtable, [int]$MaxEvents)
        if ($MaxEvents -ne 3) { throw 'Expected a bounded query with one lookahead.' }
        $count = if ($FilterHashtable.LogName -eq 'System') { 3 } else { 2 }
        1..$count | ForEach-Object {
            [pscustomobject]@{ ProviderName=$FilterHashtable.ProviderName; Id=$FilterHashtable.Id[0]; LogName=$FilterHashtable.LogName; TimeCreated=$now.AddMinutes(-$_); Title="Fixture $_"; ErrorCode='0x80070005' }
        }
    }
    Read-WindowsUpdateEvents -StartTime $now.AddDays(-30) -LimitPerLog 2
}
Assert-Equal 4 $boundedUpdates.TotalFailures 'Each update log must retain its own bounded sample.'
Assert-Equal 'System' ($boundedUpdates.CappedLogs -join ',') 'Exactly reaching the per-log limit must not count as truncation.'
Assert-Equal 0 @($boundedUpdates.Failures | Where-Object Title -eq 'Fixture 3').Count 'Lookahead records must not count as failures.'

$repeatedFailure = $installFailure.PSObject.Copy()
$repeatedFailure.Timestamp = $now.AddHours(-1)
$oldFailure = $installFailure.PSObject.Copy()
$oldFailure.Timestamp = $now.AddDays(-40)
$failureGroups = @(Group-WindowsUpdateFailures @($installFailure, $repeatedFailure, $oldFailure, $downloadV1) $now.AddDays(-30))
Assert-Equal 2 $failureGroups.Count 'Different Windows Update failure types must remain separate and old failures must be excluded.'
$installGroup = @($failureGroups | Where-Object { $_.Kind -eq 'Installation' })[0]
Assert-Equal 2 $installGroup.Count 'Repeated Windows Update failures must be grouped.'

function script:Get-WinEvent {
    [CmdletBinding()]
    param([hashtable]$FilterHashtable, [int]$MaxEvents)
    throw 'Fixture Windows Update event log unavailable.'
}
try {
    $unavailableUpdateLog = Read-WindowsUpdateEvents $now.AddDays(-30)
    Assert-Equal 2 @($unavailableUpdateLog.Errors).Count 'Both unavailable update logs must be retained as context.'
    Assert-Equal 0 @($unavailableUpdateLog.Failures).Count 'Unavailable update logs must not invent failures.'
}
finally {
    Remove-Item Function:\Get-WinEvent -ErrorAction SilentlyContinue
}

try {
    $updateModuleOutput = @(& {
            function Get-CimInstance {
                [CmdletBinding()]
                param([string]$ClassName)
                if ($ClassName -eq 'Win32_OperatingSystem') { return [pscustomobject]@{ Caption='Fixture Windows'; Version='10.0'; BuildNumber='1'; InstallDate=$null; LastBootUpTime=(Get-Date).AddHours(-2) } }
                return [pscustomobject]@{ Name='wuauserv'; DisplayName='Windows Update'; State='Stopped'; StartMode='Manual'; ExitCode=1077 }
            }
            function Get-HotFix { [CmdletBinding()] param(); return @() }
            function Test-Path {
                [CmdletBinding()]
                param([string]$LiteralPath)
                return $LiteralPath -like '*WindowsUpdate\Auto Update\RebootRequired'
            }
            function Get-ItemProperty { [CmdletBinding()] param([string]$LiteralPath); return [pscustomobject]@{} }
            function Get-WinEvent {
                [CmdletBinding()]
                param([hashtable]$FilterHashtable, [int]$MaxEvents)
                if ($FilterHashtable.LogName -ne 'System') { return @() }
                return @(
                    [pscustomobject]@{
                        ProviderName='Microsoft-Windows-WindowsUpdateClient'; Id=20; Version=1; LogName='System'; TimeCreated=(Get-Date).AddMinutes(-20)
                        Properties=@(-2147024894, 'Fixture cumulative update', 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee', 1); Message='fixture install failure one'
                    },
                    [pscustomobject]@{
                        ProviderName='Microsoft-Windows-WindowsUpdateClient'; Id=20; Version=1; LogName='System'; TimeCreated=(Get-Date).AddMinutes(-10)
                        Properties=@(-2147024894, 'Second fixture update', 'ffffffff-bbbb-cccc-dddd-eeeeeeeeeeee', 1); Message='fixture install failure two'
                    }
                )
            }

            $env:WDT_FINDING_PROTOCOL = '1'
            & $updatesScript -SinceDays 30 -MaxEvents 1 6>&1 | ForEach-Object { [string]$_ }
        })

    $partialUpdateAvailabilityOutput = @(& {
            function Get-CimInstance {
                [CmdletBinding()]
                param([string]$ClassName)
                if ($ClassName -eq 'Win32_OperatingSystem') { return [pscustomobject]@{ Caption='Fixture Windows'; Version='10.0'; BuildNumber='1'; InstallDate=$null; LastBootUpTime=(Get-Date).AddHours(-2) } }
                return [pscustomobject]@{ Name='wuauserv'; DisplayName='Windows Update'; State='Stopped'; StartMode='Manual'; ExitCode=0 }
            }
            function Get-HotFix { [CmdletBinding()] param(); return @() }
            function Test-Path { [CmdletBinding()] param([string]$LiteralPath); return $false }
            function Get-ItemProperty { [CmdletBinding()] param([string]$LiteralPath); return [pscustomobject]@{} }
            function Get-WinEvent {
                [CmdletBinding()]
                param([hashtable]$FilterHashtable, [int]$MaxEvents)
                if ($FilterHashtable.LogName -eq 'System') { throw 'Fixture System update log unavailable.' }
                return @()
            }

            $env:WDT_FINDING_PROTOCOL = '1'
            & $updatesScript -SinceDays 30 6>&1 | ForEach-Object { [string]$_ }
        })

    $updateAssessmentUnavailableOutput = @(& {
            function Get-CimInstance {
                [CmdletBinding()]
                param([string]$ClassName)
                if ($ClassName -eq 'Win32_OperatingSystem') { return [pscustomobject]@{ Caption='Fixture Windows'; Version='10.0'; BuildNumber='1'; InstallDate=$null; LastBootUpTime=(Get-Date).AddHours(-2) } }
                throw 'Fixture update service inventory unavailable.'
            }
            function Get-HotFix { [CmdletBinding()] param(); return @() }
            function Test-Path { [CmdletBinding()] param([string]$LiteralPath); throw 'Fixture reboot indicator unavailable.' }
            function Get-ItemProperty { [CmdletBinding()] param([string]$LiteralPath); throw 'Fixture pending rename unavailable.' }
            function Get-WinEvent { [CmdletBinding()] param([hashtable]$FilterHashtable, [int]$MaxEvents); throw 'Fixture update event log unavailable.' }

            $env:WDT_FINDING_PROTOCOL = '1'
            & $updatesScript -SinceDays 30 6>&1 | ForEach-Object { [string]$_ }
        })
}
finally {
    $env:WDT_FINDING_PROTOCOL = $previousProtocolMode
}
$updateModuleText = $updateModuleOutput -join "`n"
Assert-True ($updateModuleText.Contains('WINDOWS_UPDATE_INSTALL_FAILURE')) 'A confirmed recent update failure must emit WARN.'
Assert-Equal 1 ([regex]::Matches($updateModuleText, 'WINDOWS_UPDATE_INSTALL_FAILURE').Count) 'Different installation failure groups must aggregate into one finding.'
Assert-True ($updateModuleText.Contains('Displayed groups  : 1')) 'MaxEvents must limit the detailed Windows Update group list.'
Assert-True ($updateModuleText.Contains('PENDING_REBOOT')) 'An update-specific reboot indicator must emit its own finding.'
Assert-True (-not $updateModuleText.Contains('WINDOWS_UPDATE_INFRASTRUCTURE_UNAVAILABLE')) 'Stopped Manual wuauserv with ExitCode 1077 must not emit WARN.'
$partialUpdateAvailabilityText = $partialUpdateAvailabilityOutput -join "`n"
Assert-True (-not $partialUpdateAvailabilityText.Contains('WINDOWS_UPDATE_ASSESSMENT_UNAVAILABLE')) 'One unavailable update channel with working source groups must remain context.'
Assert-True (-not $partialUpdateAvailabilityText.Contains('@@WDT_FINDING@@')) 'Partial Windows Update source availability must not emit a finding without a failure signal.'
$updateAssessmentUnavailableText = $updateAssessmentUnavailableOutput -join "`n"
Assert-Equal 1 ([regex]::Matches($updateAssessmentUnavailableText, '@@WDT_FINDING@@').Count) 'Complete Windows Update source-group loss must emit exactly one finding.'
Assert-Equal 1 ([regex]::Matches($updateAssessmentUnavailableText, 'WINDOWS_UPDATE_ASSESSMENT_UNAVAILABLE').Count) 'Complete Windows Update source-group loss must emit one assessment-level code.'
Assert-True ($updateAssessmentUnavailableText.Contains('assessment could not be completed')) 'Windows Update availability message must describe an incomplete assessment.'
Assert-True ($updateAssessmentUnavailableText.Contains('"Severity":"WARN"')) 'Windows Update assessment availability must emit WARN.'
Assert-True (-not ($updateAssessmentUnavailableText -match '"Severity":"ERROR"')) 'Windows Update availability must never create ERROR.'

# Service fixtures: idle and optional inventories remain context; only reviewed
# exit codes and the one curated critical-service rule create findings.
$servicesScript = Join-Path $repositoryRoot 'modules\services\diagnostic.ps1'
Import-TestFunctions $servicesScript @('Get-ServiceDiagnosticState')
Assert-Equal 'Indeterminate' (Get-ServiceDiagnosticState ([pscustomobject]@{ Name='Fixture'; StartMode='Auto'; State='Stopped'; ExitCode=0 })) 'Stopped automatic service must remain neutral.'
Assert-Equal 'Suspicious' (Get-ServiceDiagnosticState ([pscustomobject]@{ Name='Fixture'; StartMode='Auto'; State='Start Pending'; ExitCode=0 })) 'Pending state must remain suspicious context.'
Assert-Equal 'Normal' (Get-ServiceDiagnosticState ([pscustomobject]@{ Name='Fixture'; StartMode='Manual'; State='Stopped'; ExitCode=1077 })) 'ExitCode 1077 must remain normal context.'
Assert-Equal 'ConfirmedProblem' (Get-ServiceDiagnosticState ([pscustomobject]@{ Name='Fixture'; StartMode='Manual'; State='Stopped'; ExitCode=1066 })) 'An actionable non-zero ExitCode must be confirmed.'
Assert-Equal 'ConfirmedProblem' (Get-ServiceDiagnosticState ([pscustomobject]@{ Name='RpcSs'; StartMode='Disabled'; State='Stopped'; ExitCode=0 })) 'The curated disabled critical-service rule must be confirmed.'
Assert-Equal 'Normal' (Get-ServiceDiagnosticState ([pscustomobject]@{ Name='CustomRpcLikeName'; StartMode='Disabled'; State='Stopped'; ExitCode=0 })) 'An unknown custom service must not be judged by its name.'

try {
    $serviceModuleOutput = @(& {
            function Get-CimInstance {
                [CmdletBinding()]
                param([string]$ClassName)
                return [pscustomobject]@{ Name='FixtureService'; DisplayName='Fixture Service'; State='Stopped'; StartMode='Auto'; ExitCode=0; ProcessId=0 }
            }
            function Test-Path { [CmdletBinding()] param([string]$LiteralPath); return $true }
            function Get-ItemProperty { [CmdletBinding()] param([string]$LiteralPath); return [pscustomobject]@{ FixtureStartup='C:\Fixture\app.exe' } }
            function Get-Command { [CmdletBinding()] param([string]$Name); return [pscustomobject]@{ Name=$Name } }
            function Get-ScheduledTask { [CmdletBinding()] param(); return [pscustomobject]@{ TaskName='FixtureTask'; TaskPath='\'; State='Ready' } }
            function Get-ScheduledTaskInfo { [CmdletBinding()] param([string]$TaskName, [string]$TaskPath); return [pscustomobject]@{ LastRunTime=(Get-Date); LastTaskResult=1; NextRunTime=(Get-Date).AddDays(1) } }

            $env:WDT_FINDING_PROTOCOL = '1'
            & $servicesScript -IncludeStartup -IncludeScheduledTasks 6>&1 | ForEach-Object { [string]$_ }
        })

    $serviceInventoryUnavailableOutput = @(& {
            function Get-CimInstance { [CmdletBinding()] param([string]$ClassName); throw 'Fixture Win32_Service inventory unavailable.' }
            function Test-Path { [CmdletBinding()] param([string]$LiteralPath); throw 'Fixture startup source unavailable.' }
            function Get-Command { [CmdletBinding()] param([string]$Name); return $null }

            $env:WDT_FINDING_PROTOCOL = '1'
            & $servicesScript -IncludeStartup -IncludeScheduledTasks 6>&1 | ForEach-Object { [string]$_ }
        })
}
finally {
    $env:WDT_FINDING_PROTOCOL = $previousProtocolMode
}
$serviceModuleText = $serviceModuleOutput -join "`n"
Assert-True (-not $serviceModuleText.Contains('@@WDT_FINDING@@')) 'Startup entries and scheduled task results without a confirmed service signal must not emit WARN.'
$serviceInventoryUnavailableText = $serviceInventoryUnavailableOutput -join "`n"
Assert-Equal 1 ([regex]::Matches($serviceInventoryUnavailableText, '@@WDT_FINDING@@').Count) 'Unavailable core service inventory must emit exactly one finding even when optional sources are unavailable.'
Assert-Equal 1 ([regex]::Matches($serviceInventoryUnavailableText, 'SERVICE_INVENTORY_UNAVAILABLE').Count) 'Unavailable Win32_Service inventory must emit the core availability code once.'
Assert-True (-not $serviceInventoryUnavailableText.Contains('STARTUP_SOURCE_UNAVAILABLE')) 'Unavailable startup inventory must remain context only.'
Assert-True (-not $serviceInventoryUnavailableText.Contains('SCHEDULED_TASK_SOURCE_UNAVAILABLE')) 'Unavailable scheduled-task inventory must remain context only.'
Assert-True ($serviceInventoryUnavailableText.Contains('assessment could not be completed')) 'Services availability message must describe an incomplete assessment.'
Assert-True ($serviceInventoryUnavailableText.Contains('"Severity":"WARN"')) 'Unavailable core service inventory must emit WARN.'
Assert-True (-not ($serviceInventoryUnavailableText -match '"Severity":"ERROR"')) 'Service inventory availability must never create ERROR.'

Import-TestFunctions (Join-Path $repositoryRoot 'modules\network\diagnostic.ps1') @('Get-NetworkReachabilityClassification','Test-TcpEndpointConnection')
Assert-Equal 'Reachable' (Get-NetworkReachabilityClassification $true 'Unavailable' 'Resolved: 1.2.3.4' 'Reachable' $true) 'Unavailable route inventory must not override working DNS/TCP.'
Assert-Equal 'Unreachable' (Get-NetworkReachabilityClassification $true 'Absent' 'Failed: fixture' 'Unreachable: fixture' $true) 'Confirmed absent route plus failed probes must be unreachable.'
Assert-Equal 'Indeterminate' (Get-NetworkReachabilityClassification $false 'Present' 'Resolved: 192.0.2.9' 'Indeterminate: timeout' $true 'Unavailable') 'Unavailable adapter inventory and a confirmed route must not prove a connectivity failure.'
Assert-Equal 'BlockedOrFiltered' (Get-NetworkReachabilityClassification $false 'Present' 'Resolved: 192.0.2.9' 'BlockedOrFiltered: fixture' $true 'Unavailable') 'Unavailable adapter inventory with a route and blocked TCP must not prove a connectivity failure.'
Assert-Equal 'Unreachable' (Get-NetworkReachabilityClassification $false 'Absent' 'Failed: fixture' 'Unreachable: fixture' $true 'Available') 'A confirmed empty adapter inventory and absent route must remain a failure.'
Assert-Equal 'NotTested' (Get-NetworkReachabilityClassification $false 'Unavailable' 'NotTested' 'NotTested' $false) 'Disabled external tests must be explicit.'
Assert-True ((Test-TcpEndpointConnection 'not a uri').StartsWith('Indeterminate:')) 'Invalid endpoint must be indeterminate.'

Import-TestFunctions (Join-Path $repositoryRoot 'modules\performance\diagnostic.ps1') @('Get-ProcessCpuActivity','Get-MemorySnapshot')
$missingMemory = & {
    function Get-CimInstance { [pscustomobject]@{TotalVisibleMemorySize=1000; FreePhysicalMemory=$null} }
    Get-MemorySnapshot
}
Assert-Equal $null $missingMemory.AvailablePercent 'Missing free memory must not become zero percent.'
Assert-True (-not [string]::IsNullOrWhiteSpace($missingMemory.Error)) 'The reason for unavailable memory must be retained.'
$zeroMemory = & {
    function Get-CimInstance { [pscustomobject]@{TotalVisibleMemorySize=1000; FreePhysicalMemory=0} }
    Get-MemorySnapshot
}
Assert-True ($null -ne $zeroMemory.AvailablePercent -and $zeroMemory.AvailablePercent -eq 0) 'A real zero must remain a reported measurement.'
$activity = @(Get-ProcessCpuActivity @([pscustomobject]@{Id=1;Name='old';CpuTime=10;StartTime=[datetime]'2024-01-01'}) @([pscustomobject]@{Id=1;Name='new';CpuTime=12;StartTime=[datetime]'2024-01-01'}) 1 4)
Assert-Equal 0 $activity.Count 'Same PID with a different process name must not match.'

Import-TestFunctions (Join-Path $repositoryRoot 'modules\disk\diagnostic.ps1') @('Get-StorageReliabilityData','Get-PhysicalDiskInfo','Get-VolumeInfo')
$diskApiFailure = @(& {
        function Get-Command { [CmdletBinding()] param([string]$Name); if ($Name -in @('Get-PhysicalDisk','Get-Volume')) { return [pscustomobject]@{Name=$Name} }; return $null }
        function Get-PhysicalDisk { throw 'Fixture primary disk API unavailable.' }
        function Get-Volume { throw 'Fixture primary volume API unavailable.' }
        function Get-CimInstance { [CmdletBinding()] param([string]$ClassName, [string]$Filter); throw 'Fixture CIM storage API unavailable.' }
        [pscustomobject]@{ PhysicalCount=@(Get-PhysicalDiskInfo).Count; VolumeCount=@(Get-VolumeInfo).Count }
    })[0]
Assert-Equal 0 $diskApiFailure.PhysicalCount 'Failed physical disk APIs must produce an empty collection, not a null record.'
Assert-Equal 0 $diskApiFailure.VolumeCount 'Failed volume APIs must produce an empty collection, not a null record.'
$diskUnavailableOutput = @(& {
        function Get-Command { [CmdletBinding()] param([string]$Name); if ($Name -in @('Get-PhysicalDisk','Get-Volume')) { return [pscustomobject]@{Name=$Name} }; return $null }
        function Get-PhysicalDisk { throw 'Fixture primary disk API unavailable.' }
        function Get-Volume { throw 'Fixture primary volume API unavailable.' }
        function Get-CimInstance { [CmdletBinding()] param([string]$ClassName, [string]$Filter); throw 'Fixture CIM storage API unavailable.' }
        & (Join-Path $repositoryRoot 'modules\disk\diagnostic.ps1') 6>&1 | ForEach-Object { [string]$_ }
    })
$diskUnavailableText = $diskUnavailableOutput -join "`n"
Assert-True $diskUnavailableText.Contains('Data availability: physical disk status is unavailable.') 'Physical disk source loss must retain its data availability message.'
Assert-True $diskUnavailableText.Contains('Data availability: volume free-space data is unavailable.') 'Volume source loss must retain its data availability message.'
Assert-True (-not $diskUnavailableText.Contains('Name         :')) 'Failed disk sources must not print a null disk record.'
Assert-True $diskUnavailableText.Contains('DISK_DATA_UNAVAILABLE') 'Physical disk source loss must emit a stable availability finding.'
Assert-True $diskUnavailableText.Contains('VOLUME_DATA_UNAVAILABLE') 'Volume source loss must emit a stable availability finding.'

function Invoke-StorageAvailabilityFixture {
    param([string]$Mode, [bool]$DiskAvailable = $true, [bool]$VolumeAvailable = $true, [Nullable[int]]$FreeSpace = 500)
    $previousProtocol = $env:WDT_FINDING_PROTOCOL
    $previousNonce = $env:WDT_FINDING_NONCE
    try {
        $env:WDT_FINDING_PROTOCOL = '1'; $env:WDT_FINDING_NONCE = ''
        function Get-Command { [CmdletBinding()] param([string]$Name); if ($Mode -ne 'Empty' -and $Name -in @('Get-PhysicalDisk', 'Get-Volume')) { [pscustomobject]@{Name=$Name} } }
        function Get-PhysicalDisk {
            if ($Mode -ne 'Primary') { throw 'Fixture primary disk unavailable.' }
            if ($DiskAvailable) { [pscustomobject]@{FriendlyName='Fixture disk'; Model='Fixture'; MediaType='SSD'; HealthStatus='Healthy'; Size=1000} }
        }
        function Get-Volume {
            if ($Mode -ne 'Primary') { throw 'Fixture primary volumes unavailable.' }
            if ($VolumeAvailable) { [pscustomobject]@{DriveLetter='C'; FileSystemLabel='Fixture'; FileSystem='NTFS'; Size=1000; SizeRemaining=$FreeSpace} }
        }
        function Get-CimInstance {
            [CmdletBinding()] param([string]$ClassName, [string]$Filter)
            if ($Mode -eq 'Empty') { return }
            if ($Mode -ne 'Fallback') { throw 'Fixture fallback unavailable.' }
            if ($ClassName -eq 'Win32_DiskDrive' -and $DiskAvailable) { [pscustomobject]@{Caption='Fixture disk'; Model='Fixture'; MediaType='Fixed'; Status='OK'; Size=1000} }
            if ($ClassName -eq 'Win32_LogicalDisk' -and $VolumeAvailable) { [pscustomobject]@{DeviceID='C:'; VolumeName='Fixture'; FileSystem='NTFS'; Size=1000; FreeSpace=$FreeSpace} }
        }
        $lines = @(& (Join-Path $repositoryRoot 'modules\disk\diagnostic.ps1') 6>&1 | ForEach-Object { [string]$_ })
        return Resolve-WdtDiagnosticResult -FindingNonce '' -Result ([pscustomobject]@{Title='Storage';ExitCode=0;OutputLines=$lines})
    }
    finally { $env:WDT_FINDING_PROTOCOL = $previousProtocol; $env:WDT_FINDING_NONCE = $previousNonce }
}
foreach ($mode in @('Failed', 'Empty')) {
    $unavailableStorage = Invoke-StorageAvailabilityFixture $mode
    $storageSummary = Get-WdtFindingsSummary @($unavailableStorage)
    Assert-Equal 'WARN' $storageSummary.OverallStatus 'Unavailable storage must not be summarized as MODULE_OK or a health ERROR.'
    Assert-Equal 2 $storageSummary.WarningCount 'Unavailable disk and volume assessments must each emit exactly one WARN.'
    Assert-Equal 0 $storageSummary.ErrorCount 'Unavailable storage is not a confirmed health problem.'
    Assert-Equal 0 $storageSummary.OkModuleCount 'Unavailable storage must not claim MODULE_OK.'
    foreach ($availabilityFinding in $storageSummary.Items) {
        Assert-True ($availabilityFinding.Message -match 'assessment.*could not be completed') 'Availability finding must describe the incomplete assessment.'
        Assert-True ($availabilityFinding.Evidence -match 'Get-(PhysicalDisk|Volume)' -and $availabilityFinding.Evidence -match 'Win32_(DiskDrive|LogicalDisk)') 'Availability finding must identify primary and fallback sources.'
    }
}
foreach ($mode in @('Primary', 'Fallback')) {
    $unknownSpace = Invoke-StorageAvailabilityFixture $mode -FreeSpace $null
    Assert-True (($unknownSpace.OutputLines -join "`n").Contains('Free percent : Unknown')) 'Missing free space must be visible as unknown.'
    Assert-True ($unknownSpace.Findings.Code -notcontains 'VOLUME_LOW_FREE_SPACE') 'Missing free space must not create a false finding.'
    $zeroSpace = Invoke-StorageAvailabilityFixture $mode -FreeSpace 0
    Assert-True ($zeroSpace.Findings.Code -contains 'VOLUME_LOW_FREE_SPACE') 'A full volume must still create a low-space finding.'
    $healthyStorage = Invoke-StorageAvailabilityFixture $mode
    Assert-Equal 'MODULE_OK' $healthyStorage.Findings[0].Code 'A successful storage source must not emit an unavailable finding.'
    Assert-Equal 1 @($healthyStorage.Findings).Count 'Optional missing reliability counters must remain context.'
    $partialStorage = Invoke-StorageAvailabilityFixture $mode -DiskAvailable $false
    Assert-Equal 1 @($partialStorage.Findings).Count 'A working volume source must not be marked unavailable with disks.'
    Assert-Equal 'DISK_DATA_UNAVAILABLE' $partialStorage.Findings[0].Code 'Only the unavailable disk assessment must emit a finding.'
    $partialStorage = Invoke-StorageAvailabilityFixture $mode -VolumeAvailable $false
    Assert-Equal 1 @($partialStorage.Findings).Count 'A working disk source must not be marked unavailable with volumes.'
    Assert-Equal 'VOLUME_DATA_UNAVAILABLE' $partialStorage.Findings[0].Code 'Only the unavailable volume assessment must emit a finding.'
}
$storage = Get-StorageReliabilityData $null
Assert-Equal $false $storage.Available 'Missing reliability counters must be unavailable.'
Assert-True (-not ($storage.PSObject.Properties.Name -contains 'Error')) 'Unused storage Error field must not return.'
$storageSource = Get-Content -LiteralPath (Join-Path $repositoryRoot 'modules\disk\diagnostic.ps1') -Raw
Assert-True ($storageSource.Contains('Data availability:')) 'Storage availability wording is missing.'
Assert-True (-not $storageSource.Contains('Completeness: Partial')) 'Storage must not redefine execution completeness.'

# Practical ordinary-report regressions (synthetic data only).
$localizedUpdateText = '"\u041E\u0448\u0438\u0431\u043A\u0430 \u0443\u0441\u0442\u0430\u043D\u043E\u0432\u043A\u0438: \u0438\u0437-\u0437\u0430 \u043E\u0448\u0438\u0431\u043A\u0438 0x80073d02: Fixture.Update."' | ConvertFrom-Json
Assert-Equal '0x80073D02' @(Get-EventErrorCodes $localizedUpdateText)[0] 'Localized update failure with error but no explicit code label must be parsed.'
Assert-Equal '0x80070005' @(Get-EventErrorCodes 'Update failed with error 0x80070005.')[0] 'An English error HRESULT without a code label must be parsed.'
Assert-Equal 0 @(Get-EventErrorCodes 'Error details 0x1234; terror 0x4321; error 15.').Count 'Do not extract unlabelled metadata or generic decimal text.'

Import-TestFunctions $eventsScript @('Read-WheaEventSample','Read-WheaEventContext','Write-WheaEventContext','Write-Section')
$wheaContext = & {
    $fixtureNow=Get-Date
    function Get-WinEvent {
        [CmdletBinding()]
        param([hashtable]$FilterHashtable, [int]$MaxEvents)
        Assert-Equal 'Microsoft-Windows-WHEA-Logger' $FilterHashtable.ProviderName 'The hardware error lookup must be scoped by provider.'
        Assert-Equal 3 $MaxEvents 'Read at most limit + 1 events to detect a cap.'
        $entries = @(
            1..25 | ForEach-Object {
                [pscustomobject]@{ ProviderName='Microsoft-Windows-WHEA-Logger'; Id=19; Level=3; LogName='System'; TimeCreated=$fixtureNow.AddMinutes(-$_) }
            }
            [pscustomobject]@{ ProviderName='Microsoft-Windows-WHEA-Logger'; Id=18; Level=2; LogName='System'; TimeCreated=$fixtureNow.AddMinutes(-30) }
        )
        $entries | Where-Object { $_.Level -in $FilterHashtable.Level } | Select-Object -First $MaxEvents
    }
    Read-WheaEventContext -StartTime $fixtureNow.AddHours(-1) -Limit 2
}
Assert-True ($wheaContext.Warnings.Capped -and -not $wheaContext.Severe.Capped) 'WHEA limits must be independent.'
Assert-Equal 2 $wheaContext.Warnings.Events.Count 'The warning sample must be bounded.'
Assert-Equal 1 $wheaContext.Severe.Events.Count 'Recent warnings must not displace an older WHEA error.'
$wheaFloodText = (Write-WheaEventContext -Result $wheaContext 6>&1) -join "`n"
Assert-Equal 1 ([regex]::Matches($wheaFloodText, 'EVENT_WHEA_HARDWARE_ERROR')).Count 'A warning flood must retain one hardware error finding.'
Assert-True ($wheaFloodText.Contains('LatestId=18') -and $wheaFloodText.Contains('Warning sample capped')) 'Retain the error ID and disclose the warning cap.'
$wheaUnavailable = & {
    function Get-WinEvent { throw 'Fixture WHEA source unavailable.' }
    Read-WheaEventContext -StartTime (Get-Date).AddHours(-1)
}
Assert-True ($null -ne $wheaUnavailable.Severe.Error -and $null -ne $wheaUnavailable.Warnings.Error) 'Missing WHEA source must not look like a healthy empty inventory.'
$wheaEmpty = & {
    function Get-WinEvent { }
    Read-WheaEventContext -StartTime (Get-Date).AddHours(-1)
}
foreach ($sample in @($wheaEmpty.Severe, $wheaEmpty.Warnings)) {
    Assert-Equal 0 $sample.Events.Count 'Available source with no events must be empty.'
    Assert-True ($null -eq $sample.Error -and -not $sample.Capped) 'An empty WHEA query must not invent a source failure.'
}
$partialWhea = & {
    function Get-WinEvent {
        [CmdletBinding()] param([hashtable]$FilterHashtable,[int]$MaxEvents)
        if (3 -in $FilterHashtable.Level) { throw 'Fixture warning query failed.' }
        [pscustomobject]@{ProviderName='Microsoft-Windows-WHEA-Logger'; Id=18; Level=1; LogName='System'; TimeCreated=(Get-Date).AddMinutes(-5)}
    }
    Read-WheaEventContext -StartTime (Get-Date).AddHours(-1)
}
$partialText = (Write-WheaEventContext -Result $partialWhea 6>&1) -join "`n"
Assert-True ($partialText.Contains('warning: unavailable') -and $partialText.Contains('EVENT_WHEA_HARDWARE_ERROR')) 'A failed warning query must preserve critical events.'
$warningsOnly = [pscustomobject]@{ Severe=$wheaUnavailable.Severe; Warnings=$wheaContext.Warnings }
$warningsText = (Write-WheaEventContext -Result $warningsOnly 6>&1) -join "`n"
Assert-True ($warningsText.Contains('Critical/error: unavailable; warning: 2') -and -not $warningsText.Contains('EVENT_WHEA_HARDWARE_ERROR')) 'Warnings must stay contextual when the critical/error query fails.'

$wheaModuleText = @(& {
    $fixtureNow=Get-Date
    function Get-WinEvent {
        [CmdletBinding()] param([hashtable]$FilterHashtable,[int]$MaxEvents)
        if ($FilterHashtable.ProviderName -eq 'Microsoft-Windows-WHEA-Logger') {
            @(
                [pscustomobject]@{ProviderName='Microsoft-Windows-WHEA-Logger'; Id=18; Level=2; LogName='System'; TimeCreated=$fixtureNow.AddMinutes(-5); RecordId=43; Message='Fixture WHEA error'},
                [pscustomobject]@{ProviderName='Fixture-Other'; Id=18; Level=2; LogName='System'; TimeCreated=$fixtureNow.AddMinutes(-5); RecordId=44; Message='Not WHEA'},
                [pscustomobject]@{ProviderName='Microsoft-Windows-WHEA-Logger'; Id=19; Level=3; LogName='System'; TimeCreated=$fixtureNow.AddMinutes(-6); RecordId=45; Message='Fixture WHEA context'}
            )
        }
    }
    $savedProtocol=$env:WDT_FINDING_PROTOCOL
    try { $env:WDT_FINDING_PROTOCOL='1'; & $eventsScript -SinceHours 1 }
    finally { $env:WDT_FINDING_PROTOCOL=$savedProtocol }
} 6>&1 | ForEach-Object { [string]$_ }) -join "`n"
Assert-True ($wheaModuleText.Contains('EVENT_WHEA_HARDWARE_ERROR')) 'A recent WHEA critical/error event must be visible as a signal, not a component diagnosis.'
Assert-True ($wheaModuleText.Contains('Critical/error: 1; warning: 1')) 'WHEA context must keep warning-level events separate and ignore unrelated providers.'
Assert-True (-not $wheaModuleText.Contains('Fixture-Other')) 'Unrelated providers must not appear in WHEA context.'

Import-TestFunctions $servicesScript @('Get-ScheduledTaskResultContext')
Assert-Equal 'NeverRun' (Get-ScheduledTaskResultContext 267011).Category '0x41303 means not yet run, not a failed task.'
Assert-Equal 'Context' (Get-ScheduledTaskResultContext 267009).Category 'Running status is lifecycle context.'
Assert-Equal 'Context' (Get-ScheduledTaskResultContext -2147216609).Category 'Signed already-running HRESULT is contextual.'
Assert-Equal '0x8004131F' (Get-ScheduledTaskResultContext -2147216609).Hex 'Signed HRESULT must normalize to the unsigned hexadecimal representation.'
Assert-Equal 'Context' (Get-ScheduledTaskResultContext (2147750687L)).Category 'Unsigned already-running HRESULT is also contextual.'
Assert-Equal 'Review' (Get-ScheduledTaskResultContext 267035).Category 'Some triggers failed must remain visible for review.'
Assert-Equal 'Review' (Get-ScheduledTaskResultContext 1).Category 'Unknown nonzero application result must remain visible for review.'
Assert-Equal 'Zero' (Get-ScheduledTaskResultContext 0).Category 'Zero is not a failure.'
Assert-Equal 'Unknown' (Get-ScheduledTaskResultContext $null).Category 'Missing last result is not zero.'

Import-TestFunctions $servicesScript @('Get-ScheduledTaskInventory')
$batchStats = @{ Batches=0; Lookups=0; Processed=0 }
$batchResult = & {
    function Get-ScheduledTask {
        [CmdletBinding()] param()
        1..500 | ForEach-Object { [pscustomobject]@{TaskName='Same name'; TaskPath="\Folder$_\"; State='Ready'} }
    }
    function Get-ScheduledTaskInfo {
        [CmdletBinding()] param([Parameter(ValueFromPipeline)]$InputObject, [string]$TaskName, [string]$TaskPath)
        begin {
            $pending = @()
            if (-not $TaskName) { $batchStats.Batches++ }
        }
        process {
            if ($TaskName) {
                $batchStats.Lookups++
                if ($TaskPath -eq '\Folder4\') { throw 'Fixture unavailable.' }
                [pscustomobject]@{ LastTaskResult=4 }
            }
            else {
                $batchStats.Processed++
                $number = [int]($InputObject.TaskPath -replace '\D','')
                if ($number -ne 4) {
                    $row = [pscustomobject]@{TaskName='Same name'; TaskPath=$InputObject.TaskPath; LastTaskResult=$number}
                    $pending = @($row) + $pending
                    if ($number -eq 6) { $pending += $row }
                }
            }
        }
        end { $pending }
    }
    $emptyBudget = Get-ScheduledTaskInventory -BudgetMilliseconds 0
    Assert-Equal 500 $emptyBudget.Skipped 'Expired budget must stop detail collection.'
    Assert-Equal 0 $batchStats.Processed 'No batch may start after budget expiry.'
    Get-ScheduledTaskInventory -BudgetMilliseconds 60000
}
Assert-Equal 16 $batchStats.Batches '500 tasks should use 16 pipeline invocations.'
Assert-Equal 500 $batchStats.Processed 'Every input must be visited once on the batch path.'
Assert-Equal 2 $batchStats.Lookups 'Only missing and ambiguous results should be retried.'
Assert-Equal 1 $batchResult.Errors.Count 'One failed retry should leave all other task results intact.'
Assert-Equal 499 $batchResult.Tasks.Count 'Successful task results were lost.'
Assert-Equal 0 $batchResult.Skipped 'No task should be counted as skipped after an individual error.'
Assert-Equal 1 $batchResult.Tasks[0].LastTaskResult 'A reordered batch must join by name and folder.'
Assert-Equal 4 $batchResult.Tasks[4].LastTaskResult 'Ambiguous rows require a scalar lookup.'
Assert-Equal 500 $batchResult.Tasks[-1].LastTaskResult 'The final partial batch must be included.'

$taskReport = @(& {
    function Get-CimInstance {
        [CmdletBinding()] param([string]$ClassName)
        [pscustomobject]@{Name='FixtureService'; DisplayName='Fixture'; State='Running'; StartMode='Auto'; ExitCode=0; ProcessId=0}
    }
    function Get-ScheduledTask {
        [CmdletBinding()] param()
        foreach ($taskName in @('NeverRun1','NeverRun2','NeverRun3','FixtureTask','FixtureUnknown','FixtureContext','FixtureZero','FixtureUnavailable')) {
            [pscustomobject]@{ TaskName=$taskName; TaskPath='\'; State='Ready' }
        }
    }
    function Get-ScheduledTaskInfo {
        [CmdletBinding()] param([string]$TaskName, [string]$TaskPath)
        if ($TaskName -eq 'FixtureUnavailable') { throw 'Fixture task info unavailable.' }
        $result = switch -Wildcard ($TaskName) {
            'NeverRun*' { 267011 }
            'FixtureContext' { 267009 }
            'FixtureZero' { 0 }
            'FixtureUnknown' { $null }
            default { 1 }
        }
        [pscustomobject]@{ LastRunTime=(Get-Date); LastTaskResult=$result; NextRunTime=(Get-Date).AddDays(1) }
    }
    $savedProtocol=$env:WDT_FINDING_PROTOCOL
    try { $env:WDT_FINDING_PROTOCOL='1'; & $servicesScript -IncludeScheduledTasks -MaxItems 2 }
    finally { $env:WDT_FINDING_PROTOCOL=$savedProtocol }
} 6>&1 | ForEach-Object { [string]$_ }) -join "`n"
Assert-True ($taskReport.Contains('Not yet run (0x00041303)     : 3')) 'Never-run task results must be counted.'
Assert-True ($taskReport.Contains('Other lifecycle context      : 1')) 'Lifecycle states must be counted separately.'
Assert-True ($taskReport.Contains('Task info unavailable        : 1')) 'Missing task sources must be counted.'
Assert-True ($taskReport.Contains('Nonzero results to review    : 1')) 'Other nonzero results must remain visible.'
Assert-True ($taskReport.Contains('Unknown last result          : 1')) 'Missing result must remain unknown.'
Assert-True ($taskReport.Contains('TaskName      : FixtureTask')) 'Actual review item must not be crowded out by context.'
Assert-True ($taskReport.Contains('TaskName      : FixtureUnknown')) 'Unknown results must remain visible.'
Assert-True (-not ($taskReport -match 'TaskName\s*:\s*NeverRun')) 'Never-run tasks must not flood the report detail section.'
Assert-True (-not $taskReport.Contains('@@WDT_FINDING@@')) 'Scheduled task results remain context without a confirmed service problem.'

$systemScript = Join-Path $repositoryRoot 'modules\system\diagnostic.ps1'
Import-TestFunctions $systemScript @('Get-PnpProblemContext','Write-PnpProblemContext','Write-Section')
$pnp = & {
    function Get-CimInstance {
        [CmdletBinding()] param([string]$ClassName,[string]$Filter,[string[]]$Property)
        Assert-Equal 'Win32_PnPEntity' $ClassName 'Read only the PnP inventory.'
        Assert-True ($Filter -match 'Present = TRUE' -and $Filter -match 'ConfigManagerErrorCode <> 0') 'Exclude routine healthy and non-present inventory in the query.'
        @(
            [pscustomobject]@{Name='FixtureProblem'; Present=$true; ConfigManagerErrorCode=28},
            [pscustomobject]@{Name='FixtureDisabled'; Present=$true; ConfigManagerErrorCode=22},
            [pscustomobject]@{Name='FixturePhantom'; Present=$false; ConfigManagerErrorCode=43},
            [pscustomobject]@{Name='FixturePending'; Present=$true; ConfigManagerErrorCode=14},
            [pscustomobject]@{Name='FixtureUnknownPresence'; Present=$null; ConfigManagerErrorCode=43},
            [pscustomobject]@{Name='FixtureUnknownCode'; Present=$true; ConfigManagerErrorCode=$null}
        )
    }
    Get-PnpProblemContext
}
Assert-Equal 1 @($pnp.Problems).Count 'Only a present device with selected problem code must be a problem.'
Assert-Equal 'FixtureProblem' $pnp.Problems[0].Name 'The correct device must be retained.'
Assert-Equal 3 $pnp.OtherCount 'Disabled, phantom, or pending state remains contextual.'
Assert-Equal 2 $pnp.UnknownCount 'Missing evidence must remain unknown.'
$pnpUnavailable = & {
    function Get-CimInstance { throw 'Fixture PnP unavailable.' }
    Get-PnpProblemContext
}
Assert-True ($null -ne $pnpUnavailable.Error) 'PnP source failure must be distinguishable from no problems.'
$pnpCapped = & {
    function Get-CimInstance {
        1..105 | ForEach-Object { [pscustomobject]@{Name=('Fixture'+$_); Present=$true; ConfigManagerErrorCode=10} }
    }
    Get-PnpProblemContext
}
Assert-True $pnpCapped.Capped 'A PnP inventory reaching its cap must disclose the bound.'
Assert-Equal 100 @($pnpCapped.Problems).Count 'The PnP inventory must be bounded.'
$pnpText = @(& {
    $savedProtocol=$env:WDT_FINDING_PROTOCOL
    try {
        $env:WDT_FINDING_PROTOCOL='1'
        Write-PnpProblemContext -Result $pnp
    }
    finally { $env:WDT_FINDING_PROTOCOL=$savedProtocol }
} 6>&1 | ForEach-Object { [string]$_ }) -join "`n"
Assert-True ($pnpText.Contains('SYSTEM_PNP_PROBLEM_DEVICE')) 'A confirmed PnP issue must produce a WARN.'
Assert-True (-not ($pnpText -match 'FixtureDisabled|FixturePhantom|FixtureUnknownPresence')) 'Contextual devices must not be rendered as problem rows.'

Write-Host 'Diagnostic classification tests passed.'
