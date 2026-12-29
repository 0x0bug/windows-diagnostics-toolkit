[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$repositoryRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path -Path $repositoryRoot -ChildPath 'scripts\report-common.ps1')

function Assert-Equal {
    param(
        [Parameter(Mandatory = $true)]$Expected,
        [Parameter(Mandatory = $true)]$Actual,
        [Parameter(Mandatory = $true)][string]$Message
    )

    if ($Expected -ne $Actual) {
        throw "$Message Expected '$Expected', got '$Actual'."
    }
}

function Assert-True {
    param(
        [Parameter(Mandatory = $true)][bool]$Condition,
        [Parameter(Mandatory = $true)][string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function New-TestDiagnosticResult {
    param(
        [Parameter(Mandatory = $true)][string]$Title,
        [int]$ExitCode = 0,
        [string[]]$OutputLines = @()
    )

    return [pscustomobject][ordered]@{
        Title       = $Title
        Command     = 'test command'
        ExitCode    = $ExitCode
        OutputLines = @($OutputLines)
        ErrorLines  = @()
    }
}

$previousProtocolMode = $env:WDT_FINDING_PROTOCOL
try {
    $env:WDT_FINDING_PROTOCOL = '1'
    $protocolOutput = @(Write-WdtFinding -Severity WARN -Code 'PROTOCOL_WARNING' -Message 'Protocol output.' 6>&1 | ForEach-Object { [string]$_ })
}
finally {
    $env:WDT_FINDING_PROTOCOL = $previousProtocolMode
}

Assert-Equal -Expected 1 -Actual $protocolOutput.Count -Message 'Protocol mode must emit exactly one finding marker.'
Assert-True -Condition (Test-WdtFindingLine -Line $protocolOutput[0]) -Message 'Protocol mode must emit a parseable finding marker.'

$warningMarker = ConvertTo-WdtFindingMarker -Severity WARN -Code 'TEST_WARNING' -Message 'A warning was detected.' -Evidence 'Value=1'
$warningResult = Resolve-WdtDiagnosticResult -Result (New-TestDiagnosticResult -Title 'Warning Module' -OutputLines @('detail line', $warningMarker, $warningMarker))

Assert-Equal -Expected 0 -Actual $warningResult.ExitCode -Message 'Findings must not change the module exit code.'
Assert-Equal -Expected 1 -Actual $warningResult.OutputLines.Count -Message 'Finding markers must be removed from diagnostic detail output.'
Assert-Equal -Expected 'detail line' -Actual $warningResult.OutputLines[0] -Message 'Non-marker output must be preserved.'

$warningSummary = Get-WdtFindingsSummary -Results @($warningResult)
Assert-Equal -Expected 'WARN' -Actual $warningSummary.OverallStatus -Message 'A warning must set WARN overall status.'
Assert-Equal -Expected 1 -Actual $warningSummary.WarningCount -Message 'Duplicate findings must be removed from the summary.'
Assert-Equal -Expected 0 -Actual $warningSummary.ErrorCount -Message 'A warning-only result must not add errors.'

$multilineMarker = ConvertTo-WdtFindingMarker -Severity WARN -Code 'MULTILINE_WARNING' -Message "First line`r`nSecond line" -Evidence "Value one`nValue two"
$multilineFinding = ConvertFrom-WdtFindingLine -Line $multilineMarker
Assert-Equal -Expected 'First line Second line' -Actual $multilineFinding.Message -Message 'Finding messages must be normalized to one line.'
Assert-Equal -Expected 'Value one Value two' -Actual $multilineFinding.Evidence -Message 'Finding evidence must be normalized to one line.'

$errorMarker = ConvertTo-WdtFindingMarker -Severity ERROR -Code 'TEST_ERROR' -Message 'An error was detected.'
$errorResult = Resolve-WdtDiagnosticResult -Result (New-TestDiagnosticResult -Title 'Error Module' -OutputLines @($errorMarker))
$okResult = Resolve-WdtDiagnosticResult -Result (New-TestDiagnosticResult -Title 'OK Module' -OutputLines @('normal output'))
$mixedSummary = Get-WdtFindingsSummary -Results @($warningResult, $errorResult, $okResult)

Assert-Equal -Expected 'ERROR' -Actual $mixedSummary.OverallStatus -Message 'ERROR must take precedence over WARN and OK.'
Assert-Equal -Expected 1 -Actual $mixedSummary.ErrorCount -Message 'The error count is incorrect.'
Assert-Equal -Expected 1 -Actual $mixedSummary.WarningCount -Message 'The warning count is incorrect.'
Assert-Equal -Expected 1 -Actual $mixedSummary.OkModuleCount -Message 'A clean module must produce one OK item.'
Assert-Equal -Expected 'ERROR' -Actual $mixedSummary.Items[0].Severity -Message 'Errors must be listed before warnings and OK modules.'
Assert-Equal -Expected 'WARN' -Actual $mixedSummary.Items[1].Severity -Message 'Warnings must be listed after errors.'
Assert-Equal -Expected 'OK' -Actual $mixedSummary.Items[2].Severity -Message 'OK modules must be listed last.'

$invalidResult = Resolve-WdtDiagnosticResult -Result (New-TestDiagnosticResult -Title 'Invalid Marker Module' -OutputLines @('@@WDT_FINDING@@{invalid json'))
$invalidSummary = Get-WdtFindingsSummary -Results @($invalidResult)

Assert-Equal -Expected 'ERROR' -Actual $invalidSummary.OverallStatus -Message 'An invalid marker must produce an ERROR summary.'
Assert-Equal -Expected 'FINDING_PROTOCOL_INVALID' -Actual $invalidSummary.Items[0].Code -Message 'An invalid marker must use the protocol error code.'
Assert-Equal -Expected 0 -Actual $invalidResult.OutputLines.Count -Message 'Invalid internal markers must not appear in report details.'

$failedResult = Resolve-WdtDiagnosticResult -Result (New-TestDiagnosticResult -Title 'Failed Module' -ExitCode 7)
$failedSummary = Get-WdtFindingsSummary -Results @($failedResult)

Assert-Equal -Expected 'MODULE_EXECUTION_FAILED' -Actual $failedSummary.Items[0].Code -Message 'A non-zero exit code must create a module execution finding.'
Assert-Equal -Expected 7 -Actual $failedResult.ExitCode -Message 'Result processing must preserve the original exit code.'
Assert-True -Condition (@($failedSummary.Items | Where-Object { $_.Severity -eq 'OK' }).Count -eq 0) -Message 'A failed module must not be marked OK.'

$redactionContext = New-WdtRedactionContext `
    -ComputerName 'WORKSTATION-42' `
    -UserName 'Alice' `
    -UserDomain 'CONTOSO' `
    -UserProfile 'C:\Users\Alice'
$originalIpPattern = $redactionContext.Patterns.Ipv4Candidate
$redactionFixture = @'
Host: WORKSTATION-42
User: CONTOSO\Alice
InstalledBy: Alice
Profile: C:\Users\Alice\Documents\report.txt
IPv4: 192.0.2.10, repeated: 192.0.2.10, second: 198.51.100.20
IPv6: 2001:db8::10 and fe80::20%12
MAC: 00-11-22-33-44-55 and 00:11:22:33:44:66
SID: S-1-5-21-111111111-222222222-333333333-1001
GUID: {12345678-1234-5678-9ABC-1234567890AB}
Devices: PCI\VEN_1234&DEV_5678\1 and USB\VID_1234&PID_5678\ABCDEF
Process: example.exe, Alice.exe, and WORKSTATION-42.exe
Application: Alice Photo Editor
Message: The computer WORKSTATION-42 was restarted by user Alice.
Message: Faulting application name: Alice Photo Editor.exe, version: 1.0
Message: Process Alice Helper failed for user Alice.
Custom path: D:\Exports\Alice\report.txt
InstalledBy: CONTOSO\Bob
Timestamp: 2026-07-10T12:34:56
Clock: 12:34:56
OS version: 10.0.22631.3155
CommandLine: Alice.exe --token secret-value
'@

$protectedFixture = Protect-WdtText -Text $redactionFixture -Context $redactionContext
Assert-True ([object]::ReferenceEquals($originalIpPattern, $redactionContext.Patterns.Ipv4Candidate)) 'Report patterns must be reused.'
Assert-True ($redactionContext.LiteralPatterns.Count -gt 0) 'Known identities should reuse literal expressions.'
Assert-Equal 0 (New-WdtRedactionContext).LiteralPatterns.Count 'Identity expressions must not carry over to another report.'
foreach ($sensitiveValue in @(
    'CONTOSO\Alice',
    'C:\Users\Alice',
    '192.0.2.10',
    '198.51.100.20',
    '2001:db8::10',
    'fe80::20%12',
    '00-11-22-33-44-55',
    '00:11:22:33:44:66',
    'S-1-5-21-111111111-222222222-333333333-1001',
    '{12345678-1234-5678-9ABC-1234567890AB}',
    'PCI\VEN_1234&DEV_5678\1',
    'USB\VID_1234&PID_5678\ABCDEF'
)) {
    Assert-True -Condition (-not $protectedFixture.Contains($sensitiveValue)) -Message "Sensitive value '$sensitiveValue' was not redacted."
}

Assert-True -Condition (-not $protectedFixture.Contains('Host: WORKSTATION-42')) -Message 'A host name in a host field must be redacted.'
Assert-True -Condition ([regex]::IsMatch($protectedFixture, 'IPv4: (?<Token><IP-\d+>), repeated: \k<Token>')) -Message 'A repeated value must use the same token.'
Assert-True -Condition ([regex]::Matches($protectedFixture, '<IP-\d+>').Count -ge 4) -Message 'Different IP values must receive category tokens.'
Assert-True -Condition $protectedFixture.Contains('<USER-1>\Documents\report.txt') -Message 'A user-profile prefix must use the current user token.'
Assert-True -Condition (-not $protectedFixture.Contains('InstalledBy: Alice')) -Message 'A bare user name in an identity field must be redacted.'
Assert-True -Condition $protectedFixture.Contains('Process: example.exe, Alice.exe, and WORKSTATION-42.exe') -Message 'Process and application names must be preserved.'
Assert-True -Condition $protectedFixture.Contains('Application: Alice Photo Editor') -Message 'An application name without a file extension must be preserved in an application field.'
Assert-True -Condition (-not $protectedFixture.Contains('The computer WORKSTATION-42 was restarted by user Alice')) -Message 'Known host and user names in event-style free text must be redacted.'
Assert-True -Condition (-not $protectedFixture.Contains('computer WORKSTATION-42')) -Message 'A known host name in free text must be redacted.'
Assert-True -Condition (-not $protectedFixture.Contains('by user Alice.')) -Message 'A known user name in free text must be redacted.'
Assert-True -Condition $protectedFixture.Contains('Faulting application name: Alice Photo Editor.exe') -Message 'An application name inside an event-style message must be preserved.'
Assert-True -Condition $protectedFixture.Contains('Process Alice Helper failed') -Message 'A process name inside an event-style message must be preserved.'
Assert-True -Condition (-not $protectedFixture.Contains('for user Alice.')) -Message 'A user mentioned after a process name must still be redacted.'
Assert-True -Condition (-not $protectedFixture.Contains('D:\Exports\Alice\report.txt')) -Message 'A known user name in a non-standard path must be redacted.'
Assert-True -Condition (-not $protectedFixture.Contains('InstalledBy: CONTOSO\Bob')) -Message 'A different qualified user in an identity field must be redacted.'
Assert-True -Condition $protectedFixture.Contains('2026-07-10T12:34:56') -Message 'Timestamps must not be over-redacted as IPv6 addresses.'
Assert-True -Condition $protectedFixture.Contains('Clock: 12:34:56') -Message 'Clock values must not be over-redacted as IPv6 addresses.'
Assert-True -Condition $protectedFixture.Contains('10.0.22631.3155') -Message 'OS versions must not be over-redacted as IPv4 addresses.'
Assert-True -Condition (-not $protectedFixture.Contains('secret-value')) -Message 'A labelled process command line must be redacted.'
Assert-Equal -Expected $protectedFixture -Actual (Protect-WdtText -Text $protectedFixture -Context $redactionContext) -Message 'Redaction must be idempotent for an existing context.'

$taskSid = 'S-1-5-21-111111111-222222222-333333333-1001'
$taskNames = Protect-WdtText -Text ("OneDrive Reporting Task-$taskSid`nGoogleUpdateTaskUser${taskSid}Core`nSID: $taskSid") -Context $redactionContext
Assert-True -Condition (-not $taskNames.Contains($taskSid)) -Message 'A SID embedded in a scheduled-task name must be redacted.'
Assert-True -Condition ([regex]::IsMatch($taskNames, 'OneDrive Reporting Task-(?<Token><ID-\d+>)\r?\nGoogleUpdateTaskUser\k<Token>Core\r?\nSID: \k<Token>')) -Message 'Embedded SID redaction must preserve task context and reuse the SID token.'

$narrativeContext = New-WdtRedactionContext -ComputerName 'SyntheticPrivateHost' -UserName 'SyntheticPrivateUser' -UserDomain '' -UserProfile ''
foreach ($narrative in @(
    'The process svchost.exe has initiated the restart of computer SyntheticPrivateHost on behalf of user SyntheticPrivateUser.',
    'The process svchost.exe running on computer SyntheticPrivateHost on behalf of user SyntheticPrivateUser was terminated.',
    'Process: svchost.exe has initiated the restart of computer SyntheticPrivateHost on behalf of user SyntheticPrivateUser.',
    'Application name: helper running on computer SyntheticPrivateHost on behalf of user SyntheticPrivateUser was stopped.',
    'The process helper running on computer SyntheticPrivateHost on behalf of user SyntheticPrivateUser was terminated.',
    'Process: "svchost.exe running on computer SyntheticPrivateHost on behalf of user SyntheticPrivateUser" was terminated.',
    "Process: 'svchost.exe running on computer SyntheticPrivateHost on behalf of user SyntheticPrivateUser' was terminated.",
    'Process "helper running on computer SyntheticPrivateHost on behalf of user SyntheticPrivateUser" was terminated.',
    'Process: "Helper Running On Computer SyntheticPrivateHost On Behalf Of User SyntheticPrivateUser" was terminated.',
    "Process 'Helper Running On Computer SyntheticPrivateHost On Behalf Of User SyntheticPrivateUser' was terminated.",
    'Application name: Helper Running On Computer SyntheticPrivateHost On Behalf Of User SyntheticPrivateUser',
    'Dump file: audit.dmp containing data from computer SyntheticPrivateHost for user SyntheticPrivateUser was found.',
    'The application helper has reported computer SyntheticPrivateHost and user SyntheticPrivateUser',
    'The process status for computer SyntheticPrivateHost and user SyntheticPrivateUser',
    '<Event><Data>The process svchost.exe has initiated the restart of computer SyntheticPrivateHost on behalf of user SyntheticPrivateUser.</Data></Event>',
    '<Event><Data>Process: svchost.exe running on computer SyntheticPrivateHost on behalf of user SyntheticPrivateUser was terminated.</Data></Event>'
)) {
    $safeNarrative = Protect-WdtText -Text $narrative -Context $narrativeContext
    Assert-True -Condition ($safeNarrative -notmatch 'SyntheticPrivateHost|SyntheticPrivateUser') -Message 'Narrative text after a process/application name bypassed identity masking.'
    Assert-Equal -Expected $safeNarrative -Actual (Protect-WdtText -Text $safeNarrative -Context $narrativeContext) -Message 'Narrative masking must remain idempotent.'
    $safeCrlf = Protect-WdtText -Text ($narrative + "`r`n" + $narrative) -Context $narrativeContext
    Assert-Equal -Expected ($safeNarrative + "`r`n" + $safeNarrative) -Actual $safeCrlf -Message 'CRLF must not extend a diagnostic name into another line.'
}

# Only the actual name is exempt: the same identity appearing later in a
# narrative must still use a token, including inside a quoted payload.
foreach ($nameFixture in @(
    [pscustomobject]@{ Text='Process SyntheticPrivateUser Helper failed on computer SyntheticPrivateHost for user SyntheticPrivateUser.'; Name='SyntheticPrivateUser Helper' },
    [pscustomobject]@{ Text='Process: "SyntheticPrivateUser Helper" failed on computer SyntheticPrivateHost for user SyntheticPrivateUser.'; Name='"SyntheticPrivateUser Helper"' },
    [pscustomobject]@{ Text="Application 'SyntheticPrivateUser Helper' failed on computer SyntheticPrivateHost for user SyntheticPrivateUser."; Name="'SyntheticPrivateUser Helper'" },
    [pscustomobject]@{ Text='Faulting application name: SyntheticPrivateUser Photo Editor.exe running on computer SyntheticPrivateHost for user SyntheticPrivateUser.'; Name='SyntheticPrivateUser Photo Editor.exe' },
    [pscustomobject]@{ Text='Application: SyntheticPrivateUser For User.exe running on computer SyntheticPrivateHost for user SyntheticPrivateUser.'; Name='SyntheticPrivateUser For User.exe' },
    [pscustomobject]@{ Text='Process: "SyntheticPrivateUser Photo Editor.exe running on computer SyntheticPrivateHost for user SyntheticPrivateUser" was terminated.'; Name='SyntheticPrivateUser Photo Editor.exe' }
)) {
    $safeName = Protect-WdtText -Text $nameFixture.Text -Context $narrativeContext
    Assert-True -Condition $safeName.Contains($nameFixture.Name) -Message 'A delimited diagnostic name lost its useful identity collision.'
    Assert-True -Condition (-not $safeName.Contains('computer SyntheticPrivateHost') -and -not $safeName.Contains('for user SyntheticPrivateUser')) -Message 'Preserving a name exempted a repeated identity later in the narrative.'
    Assert-Equal -Expected $safeName -Actual (Protect-WdtText -Text $safeName -Context $narrativeContext) -Message 'Name preservation and narrative masking must be idempotent together.'
}
$unicodeUser = [string][char]0x00C5 + 'lice'
$unicodeName = 'Application: ' + $unicodeUser + ' ' + [char]0x00C9 + 'diteur'
$unicodeContext = New-WdtRedactionContext -ComputerName '' -UserName $unicodeUser -UserDomain '' -UserProfile ''
Assert-Equal -Expected $unicodeName -Actual (Protect-WdtText -Text $unicodeName -Context $unicodeContext) -Message 'A standalone Unicode application name must remain useful.'
$benignContext = New-WdtRedactionContext -ComputerName 'WINDOWS' -UserName 'User' -UserDomain '' -UserProfile ''
$benignNames = 'Process User Helper failed; Application: Windows User Photo Editor; User.exe Windows.dll; NotTested; Unavailable'
Assert-Equal -Expected $benignNames -Actual (Protect-WdtText -Text $benignNames -Context $benignContext) -Message 'Product names, diagnostic names and neutral statuses must stay visible.'

$networkPrivacyFixture = @'
DNS suffix      : private.corp.test
DNS search list : branch.private.test, second.private.test
Proxy server   : http=proxy.private.test:8080;https=secure.private.test:8443
Auto config URL: https://pac.private.test/private/config.pac
WinHTTP proxy details: arbitrary localized label: hidden.private.test:9090; bypass=*.private.test
netsh.exe exited with code 5; WinHTTP proxy details: localized error: proxy.error.private.test:6060
DNS / www.microsoft.com: Resolved
TCP HTTPS / https://www.microsoft.com/: Reachable
'@
$safeNetworkContext = New-WdtRedactionContext -ComputerName '' -UserName '' -UserDomain '' -UserProfile ''
$safeNetwork = Protect-WdtText -Text $networkPrivacyFixture -Context $safeNetworkContext
foreach ($sensitiveValue in @('private.corp.test','branch.private.test','second.private.test','proxy.private.test','secure.private.test','pac.private.test','/private/config.pac','hidden.private.test','*.private.test','proxy.error.private.test')) {
    Assert-True -Condition (-not $safeNetwork.Contains($sensitiveValue)) -Message "Sensitive network configuration '$sensitiveValue' was not redacted."
}
Assert-True -Condition $safeNetwork.Contains('DNS / www.microsoft.com: Resolved') -Message 'Privacy Mode must preserve the public DNS probe name.'
Assert-True -Condition $safeNetwork.Contains('TCP HTTPS / https://www.microsoft.com/: Reachable') -Message 'Privacy Mode must preserve the public HTTPS probe endpoint.'
Assert-True -Condition $safeNetwork.Contains('netsh.exe exited with code 5; WinHTTP proxy details: <ID-') -Message 'Privacy Mode must preserve source status/code before the WinHTTP payload.'
Assert-Equal -Expected $safeNetwork -Actual (Protect-WdtText -Text $safeNetwork -Context $safeNetworkContext) -Message 'Network-field masking must be idempotent.'
$crlfNetwork = Protect-WdtText -Text ($networkPrivacyFixture -replace '\r?\n', "`r`n") -Context $safeNetworkContext
Assert-Equal -Expected ($safeNetwork -replace '\r?\n', "`n") -Actual ($crlfNetwork -replace '\r?\n', "`n") -Message 'CRLF and LF network fields must receive identical privacy protection.'
foreach ($field in @('DNS suffix','DNS search list','Proxy server','Auto config URL')) {
    foreach ($value in @('None','Unavailable','NotTested','Unknown','')) {
        $neutralField = '{0}: {1}' -f $field, $value
        Assert-Equal -Expected $neutralField -Actual (Protect-WdtText -Text $neutralField -Context $safeNetworkContext) -Message 'A canonical empty or unavailable network field must retain its status.'
    }
}
$emailContext = New-WdtRedactionContext -ComputerName '' -UserName 'SyntheticPrivateUser' -UserDomain '' -UserProfile ''
$emailFixture = 'Contact SyntheticPrivateUser.smith+tag@example.test; again SyntheticPrivateUser.smith+tag@example.test; <Data Name="Email">other.person@private.example.test</Data>'
$safeEmail = Protect-WdtText -Text $emailFixture -Context $emailContext
Assert-True -Condition ($safeEmail -notmatch 'SyntheticPrivateUser|smith|example\.test|other\.person|private\.example') -Message 'Email masking must remove the complete address before known-user replacement.'
Assert-True -Condition ([regex]::IsMatch($safeEmail, 'Contact (?<Token><USER-\d+>); again \k<Token>; <Data Name="Email"><USER-\d+></Data>')) -Message 'Email redaction must preserve surrounding text/XML and use stable per-context tokens.'
Assert-Equal -Expected $safeEmail -Actual (Protect-WdtText -Text $safeEmail -Context $emailContext) -Message 'Email masking must be idempotent.'

$pathBoundaryContext = New-WdtRedactionContext -ComputerName '' -UserName 'Ann' -UserDomain '' -UserProfile 'C:\Users\Ann'
$pathBoundaryResult = Protect-WdtText -Text 'Other profile: C:\Users\Anna\report.txt' -Context $pathBoundaryContext
Assert-True -Condition $pathBoundaryResult.Contains('C:\Users\<USER-1>\report.txt') -Message 'A longer user-profile name must be redacted as its own profile instead of a partial literal match.'

$canonicalContext = New-WdtRedactionContext -ComputerName '' -UserName '' -UserDomain '' -UserProfile ''
$canonicalResult = Protect-WdtText -Text @'
IPv4 forms: 192.0.2.10. 192.0.2.10:443 192.0.2.10/24
IPv6 forms: [2001:db8::10]:443 and 2001:0db8:0:0:0:0:0:10
IPv6 byte groups: 20:01:0d:b8:00:00:00:01
MAC forms: 00-11-22-33-44-55 and 00:11:22:33:44:55
GUID forms: {12345678-1234-5678-9ABC-1234567890AB} and (12345678-1234-5678-9abc-1234567890ab)
'@ -Context $canonicalContext
Assert-True -Condition ([regex]::IsMatch($canonicalResult, 'IPv4 forms: (?<Token><IP-\d+>)\. \k<Token>:443 \k<Token>/24')) -Message 'IPv4 punctuation, port, and CIDR forms must share one stable token.'
Assert-True -Condition ([regex]::IsMatch($canonicalResult, 'IPv6 forms: \[(?<Token><IP-\d+>)\]:443 and \k<Token>')) -Message 'Equivalent IPv6 spellings must share one stable token.'
Assert-True -Condition ([regex]::IsMatch($canonicalResult, 'IPv6 byte groups: <IP-\d+>')) -Message 'A valid IPv6 address with eight two-digit groups must use an IP token, not a MAC token.'
Assert-True -Condition ([regex]::IsMatch($canonicalResult, 'MAC forms: (?<Token><MAC-\d+>) and \k<Token>')) -Message 'Equivalent MAC spellings must share one stable token.'
Assert-True -Condition ([regex]::IsMatch($canonicalResult, 'GUID forms: (?<Token><ID-\d+>) and \k<Token>')) -Message 'Equivalent GUID spellings must share one stable token.'

$euiContext = New-WdtRedactionContext -ComputerName '' -UserName '' -UserDomain '' -UserProfile ''
$euiResult = Protect-WdtText -Text "PhysicalAddress: 00-11-22-33-44-55-66-77`nMAC: 00:11:22:33:44:55:66:77`nExpanded IPv6: 20:01:0d:b8:00:00:00:01" -Context $euiContext
Assert-Equal -Expected 2 -Actual ([regex]::Matches($euiResult, '<MAC-1>').Count) -Message 'Equivalent labelled EUI-64 formats must share a MAC token.'
Assert-True -Condition $euiResult.Contains('Expanded IPv6: <IP-1>') -Message 'An unlabelled expanded IPv6 address must use an IP token.'

$resetContext = New-WdtRedactionContext -ComputerName '' -UserName '' -UserDomain '' -UserProfile ''
$resetResult = Protect-WdtText -Text 'Addresses: 203.0.113.7:443, 203.0.113.8/24, and 203.0.113.9.' -Context $resetContext
Assert-True -Condition $resetResult.Contains('<IP-1>') -Message 'A new context must reset token numbering.'
Assert-True -Condition $resetResult.Contains('<IP-2>') -Message 'Different values in a new context must increment token numbering.'
Assert-True -Condition $resetResult.Contains('<IP-1>:443') -Message 'An IPv4 address followed by a port must be redacted without removing its port.'
Assert-True -Condition $resetResult.Contains('<IP-2>/24') -Message 'An IPv4 address followed by CIDR must be redacted without removing its prefix length.'
Assert-True -Condition $resetResult.Contains('<IP-3>.') -Message 'Sentence punctuation after an IPv4 address must be preserved.'

$edgeContext = New-WdtRedactionContext -ComputerName 'BUILD' -UserName 'Alice' -UserDomain 'CONTOSO' -UserProfile 'C:\Users\Ann'
$edgeFixture = 'Host: BUILD; apps: BUILD.exe, Alice.exe, Alice.dmp; other profile: C:\Users\Anna\file.txt; IPv6: [::ffff:192.0.2.128]:443 and [fe80::1%12]/64'
$protectedEdgeFixture = Protect-WdtText -Text $edgeFixture -Context $edgeContext
Assert-True -Condition $protectedEdgeFixture.Contains('Host: <HOST-1>') -Message 'A local computer name in an identity field must be redacted.'
Assert-True -Condition $protectedEdgeFixture.Contains('BUILD.exe, Alice.exe, Alice.dmp') -Message 'Computer and user names inside app or dump filenames must be preserved.'
Assert-True -Condition $protectedEdgeFixture.Contains('C:\Users\<USER-1>\file.txt') -Message 'A different profile name must be redacted as a complete path segment.'
Assert-True -Condition $protectedEdgeFixture.Contains('[<IP-1>]:443') -Message 'A bracketed mapped IPv6 address must be redacted without removing its port.'
Assert-True -Condition $protectedEdgeFixture.Contains('[<IP-2>]/64') -Message 'A scoped IPv6 address must be redacted without removing its CIDR prefix length.'

$canonicalContext = New-WdtRedactionContext -ComputerName '' -UserName '' -UserDomain '' -UserProfile ''
$canonicalResult = Protect-WdtText -Text "MAC: 00-11-22-33-44-55 / 00:11:22:33:44:55`nIPv6: 2001:0db8::1 / 2001:db8::1`nGUID: {12345678-1234-5678-9ABC-1234567890AB} / 12345678-1234-5678-9abc-1234567890ab`nLabel : Backup Drive" -Context $canonicalContext
Assert-Equal -Expected 2 -Actual ([regex]::Matches($canonicalResult, '<MAC-1>').Count) -Message 'Equivalent MAC formats must use one stable token.'
Assert-Equal -Expected 2 -Actual ([regex]::Matches($canonicalResult, '<IP-1>').Count) -Message 'Equivalent IPv6 formats must use one stable token.'
Assert-Equal -Expected 2 -Actual ([regex]::Matches($canonicalResult, '<ID-1>').Count) -Message 'Equivalent GUID formats must use one stable token.'
Assert-True -Condition $canonicalResult.Contains('Label : <ID-2>') -Message 'A volume label must be redacted as an identifier.'

$deviceMessageContext = New-WdtRedactionContext -ComputerName '' -UserName '' -UserDomain '' -UserProfile ''
$protectedDeviceMessage = Protect-WdtText -Text 'Message: device (ROOT\NET\0000) failed to start.' -Context $deviceMessageContext
Assert-True -Condition (-not $protectedDeviceMessage.Contains('ROOT\NET\0000')) -Message 'A ROOT device identifier inside free text must be redacted.'
Assert-True -Condition $protectedDeviceMessage.Contains('<ID-1>') -Message 'A ROOT device identifier must use an ID token.'

$emptyLabelContext = New-WdtRedactionContext -ComputerName '' -UserName '' -UserDomain '' -UserProfile ''
$emptyLabelResult = Protect-WdtText -Text 'Label        : ' -Context $emptyLabelContext
Assert-Equal -Expected 'Label        : ' -Actual $emptyLabelResult -Message 'An empty volume label must remain empty and must not consume an ID token.'

$proxyFixture = 'Proxy=proxy-user:proxy-password@proxy.example.test:8443/path?token=top-secret&mode=direct&api_key=second-secret&client_secret=third-secret&refresh_token=fourth-secret&x-amz-signature=fifth-secret'
$protectedProxyFixture = Protect-WdtSensitiveUrlText -Text $proxyFixture
Assert-True -Condition (-not $protectedProxyFixture.Contains('proxy-user:proxy-password')) -Message 'Proxy credentials must be removed independently of Privacy Mode.'
Assert-True -Condition (-not $protectedProxyFixture.Contains('top-secret')) -Message 'A sensitive proxy query value must be removed independently of Privacy Mode.'
Assert-True -Condition (-not $protectedProxyFixture.Contains('second-secret')) -Message 'All sensitive proxy query values must be removed independently of Privacy Mode.'
Assert-True -Condition (-not $protectedProxyFixture.Contains('third-secret')) -Message 'OAuth client secrets must be removed independently of Privacy Mode.'
Assert-True -Condition (-not $protectedProxyFixture.Contains('fourth-secret')) -Message 'Refresh tokens must be removed independently of Privacy Mode.'
Assert-True -Condition (-not $protectedProxyFixture.Contains('fifth-secret')) -Message 'Signed proxy query values must be removed independently of Privacy Mode.'
Assert-True -Condition $protectedProxyFixture.Contains('proxy.example.test:8443/path') -Message 'Proxy host and path must remain useful after credential removal.'
Assert-True -Condition $protectedProxyFixture.Contains('mode=direct') -Message 'Non-sensitive proxy query parameters must remain visible.'

$labelledProxyFixture = Protect-WdtSensitiveUrlText -Text 'WinHTTP Proxy Server(s) : domain\user:password@proxy.example.test:8080'
Assert-True -Condition (-not $labelledProxyFixture.Contains('domain\user:password')) -Message 'Credentials in a labelled proxy value without a URL scheme must be removed.'
Assert-True -Condition $labelledProxyFixture.Contains('proxy.example.test:8080') -Message 'A labelled proxy host must remain visible after credential removal.'

foreach ($proxyLabel in @('Proxy URL:', 'ProxyServer:')) {
    $proxyLabelResult = Protect-WdtSensitiveUrlText -Text ("{0} user:password@proxy.example.test:8080" -f $proxyLabel)
    Assert-True -Condition (-not $proxyLabelResult.Contains('user:password')) -Message ("Credentials were not removed from '{0}'." -f $proxyLabel)
}

$semicolonCredentialFixture = Protect-WdtSensitiveUrlText -Text 'Endpoint=https://user:pa;ss@example.test/path'
Assert-True -Condition (-not $semicolonCredentialFixture.Contains('user:pa;ss')) -Message 'Semicolons in URI userinfo must not bypass credential redaction.'
Assert-True -Condition $semicolonCredentialFixture.Contains('https://<REDACTED>@example.test/path') -Message 'URI host and path must remain visible after semicolon credential redaction.'

$fragmentSecretFixture = Protect-WdtSensitiveUrlText -Text 'https://example.test/callback#access_token=fragment-secret&mode=ok'
Assert-True -Condition (-not $fragmentSecretFixture.Contains('fragment-secret')) -Message 'Sensitive URL fragment values must be redacted.'
Assert-True -Condition $fragmentSecretFixture.Contains('#access_token=<REDACTED>&mode=ok') -Message 'Non-sensitive URL fragment context must remain visible.'

$commandSecretFixtures = @(
    [pscustomobject]@{ Input = 'tool.exe --api-token alpha --mode safe'; Secrets = @('alpha'); Preserved = @('tool.exe', '--mode safe') },
    [pscustomobject]@{ Input = 'tool.exe --api-token=bravo --token charlie --token=delta'; Secrets = @('bravo', 'charlie', 'delta'); Preserved = @('tool.exe') },
    [pscustomobject]@{ Input = 'tool.exe --api-key=api-secret --access-token access-secret --client-secret="client secret" --pwd pwd-secret'; Secrets = @('api-secret', 'access-secret', 'client secret', 'pwd-secret'); Preserved = @('tool.exe', '--client-secret="<REDACTED>"') },
    [pscustomobject]@{ Input = "tool.exe --api_key 'underscored secret' /Access_Token:slash-access -ClientSecret=compact-client /PWD:slash-pwd --refresh-token refresh-secret --id-token=id-secret --passwd passwd-secret"; Secrets = @('underscored secret', 'slash-access', 'compact-client', 'slash-pwd', 'refresh-secret', 'id-secret', 'passwd-secret'); Preserved = @('tool.exe') },
    [pscustomobject]@{ Input = 'tool.exe --password "quoted secret" --secret=''single secret'''; Secrets = @('quoted secret', 'single secret'); Preserved = @('tool.exe', '--password "<REDACTED>"', "--secret='<REDACTED>'") },
    [pscustomobject]@{ Input = "tool.exe`t-Key`tEcho-Secret`t/ToKeN:slash-secret --KEY=last-secret"; Secrets = @('Echo-Secret', 'slash-secret', 'last-secret'); Preserved = @('tool.exe') },
    [pscustomobject]@{ Input = 'tool.exe "--token=outer-secret" --password trailing\ --verbose'; Secrets = @('outer-secret', 'trailing\'); Preserved = @('tool.exe', '--verbose') }
)
foreach ($fixture in $commandSecretFixtures) {
    $actual = Protect-WdtCommandLineSecrets -Text $fixture.Input
    foreach ($secretValue in $fixture.Secrets) {
        Assert-True -Condition (-not $actual.Contains($secretValue)) -Message "Command secret '$secretValue' was disclosed on PowerShell $($PSVersionTable.PSVersion)."
    }
    foreach ($preservedValue in $fixture.Preserved) {
        Assert-True -Condition $actual.Contains($preservedValue) -Message "Useful command text '$preservedValue' was removed on PowerShell $($PSVersionTable.PSVersion)."
    }
}

$commandNegativeFixtures = @(
    'tool.exe --mode safe --monkey banana',
    'tool.exe /endpoint:https://example.test/path -KeyboardLayout en-US',
    'tool.exe --tokenizer enabled --password-policy strict',
    'tool.exe --api-keyring public --access-token-lifetime 30 --client-secret-name public --pwd-policy strict'
)
foreach ($fixture in $commandNegativeFixtures) {
    Assert-Equal -Expected $fixture -Actual (Protect-WdtCommandLineSecrets -Text $fixture) -Message "A non-secret command argument changed on PowerShell $($PSVersionTable.PSVersion)."
}

$encodedUrlFixtures = @(
    [pscustomobject]@{ Input = 'https://example.test/?api%5Ftoken=query-secret&mode=ok'; Secret = 'query-secret'; Preserved = 'mode=ok' },
    [pscustomobject]@{ Input = 'https://example.test/#access%2Dtoken=fragment-secret&view=summary'; Secret = 'fragment-secret'; Preserved = 'view=summary' },
    [pscustomobject]@{ Input = 'https://example.test/?client%5Fsecret=client-value&api%2Dkey=key-value'; Secret = 'client-value'; SecondSecret = 'key-value'; Preserved = 'example.test' },
    [pscustomobject]@{ Input = 'https://client%5Fsecret:userinfo-value@example.test/path'; Secret = 'userinfo-value'; Preserved = 'example.test/path' }
)
foreach ($fixture in $encodedUrlFixtures) {
    $actual = Protect-WdtSensitiveUrlText -Text $fixture.Input
    Assert-True -Condition (-not $actual.Contains($fixture.Secret)) -Message "Encoded URL key or userinfo secret '$($fixture.Secret)' was disclosed on PowerShell $($PSVersionTable.PSVersion)."
    if ($fixture.PSObject.Properties.Name -contains 'SecondSecret') {
        Assert-True -Condition (-not $actual.Contains($fixture.SecondSecret)) -Message "Repeated encoded URL secret '$($fixture.SecondSecret)' was disclosed on PowerShell $($PSVersionTable.PSVersion)."
    }
    Assert-True -Condition $actual.Contains($fixture.Preserved) -Message "Non-secret URL context '$($fixture.Preserved)' was removed on PowerShell $($PSVersionTable.PSVersion)."
}

$encodedUrlNegativeFixtures = @(
    'https://example.test/?api%255Ftoken=not-double-decoded&mode=ok',
    'https://example.test/?public%5Fkey=visible-value&access%5Flevel=reader',
    'https://example.test/?caption=client%5Fsecret&mode=ok'
)
foreach ($fixture in $encodedUrlNegativeFixtures) {
    Assert-Equal -Expected $fixture -Actual (Protect-WdtSensitiveUrlText -Text $fixture) -Message "A non-sensitive or double-encoded URL parameter changed on PowerShell $($PSVersionTable.PSVersion)."
}

$privacyCommandContext = New-WdtRedactionContext -ComputerName '' -UserName '' -UserDomain '' -UserProfile ''
$privacyCommand = Protect-WdtText -Text 'CommandLine: tool.exe --token report-secret --mode diagnose' -Context $privacyCommandContext
Assert-True -Condition (-not $privacyCommand.Contains('report-secret')) -Message 'Privacy Mode leaked a command-line secret.'
Assert-True -Condition $privacyCommand.Contains('CommandLine: tool.exe --token <REDACTED> --mode diagnose') -Message 'Privacy Mode removed diagnostically useful command text.'

$findingNonce = '0123456789abcdef0123456789abcdef'
$otherNonce = 'fedcba9876543210fedcba9876543210'
$nonceMarker = ConvertTo-WdtFindingMarker -Severity WARN -Code 'NONCE_WARNING' -Message 'Authenticated protocol output.' -FindingNonce $findingNonce
$legacyMarker = ConvertTo-WdtFindingMarker -Severity WARN -Code 'FORGED_LEGACY' -Message 'Untrusted legacy-looking output.' -FindingNonce ''
$otherNonceMarker = ConvertTo-WdtFindingMarker -Severity WARN -Code 'FORGED_OTHER_NONCE' -Message 'Untrusted nonce-looking output.' -FindingNonce $otherNonce
$nonceResult = Resolve-WdtDiagnosticResult -Result (New-TestDiagnosticResult -Title 'Nonce Module' -OutputLines @($legacyMarker, $nonceMarker, $otherNonceMarker)) -FindingNonce $findingNonce
$nonceSummary = Get-WdtFindingsSummary -Results @($nonceResult)
Assert-Equal -Expected 1 -Actual $nonceSummary.WarningCount -Message 'Only the marker carrying the per-process nonce may become a finding.'
Assert-Equal -Expected 'NONCE_WARNING' -Actual $nonceSummary.Items[0].Code -Message 'The authenticated marker was not parsed.'
Assert-Equal -Expected 2 -Actual $nonceResult.OutputLines.Count -Message 'Legacy and foreign-nonce marker lookalikes must remain ordinary output.'
Assert-True -Condition ($nonceResult.OutputLines -contains $legacyMarker) -Message 'A forged legacy marker was removed from ordinary output.'
Assert-True -Condition ($nonceResult.OutputLines -contains $otherNonceMarker) -Message 'A foreign-nonce marker was removed from ordinary output.'

$invalidNonceMarker = (Get-WdtFindingPrefix -FindingNonce $findingNonce) + '{invalid json'
$invalidNonceResult = Resolve-WdtDiagnosticResult -Result (New-TestDiagnosticResult -Title 'Invalid Nonce Marker' -OutputLines @($invalidNonceMarker)) -FindingNonce $findingNonce
$invalidNonceSummary = Get-WdtFindingsSummary -Results @($invalidNonceResult)
Assert-Equal -Expected 'FINDING_PROTOCOL_INVALID' -Actual $invalidNonceSummary.Items[0].Code -Message 'An invalid authenticated marker must remain a protocol error.'
Assert-Equal -Expected 0 -Actual $invalidNonceResult.OutputLines.Count -Message 'An invalid authenticated marker must not appear in report details.'
$entrypointPath = Join-Path -Path $repositoryRoot -ChildPath 'Invoke-WindowsDiagnostics.ps1'
$entrypointTokens = $null
$entrypointErrors = $null
$entrypointAst = [System.Management.Automation.Language.Parser]::ParseFile($entrypointPath, [ref]$entrypointTokens, [ref]$entrypointErrors)
Assert-Equal -Expected 0 -Actual @($entrypointErrors).Count -Message 'Entrypoint did not parse for report hardening tests.'
foreach ($functionName in @('Add-MarkdownSection', 'ConvertTo-MarkdownInlineText', 'Add-TextFindingsSummary', 'Add-MarkdownFindingsSummary', 'Protect-WdtDiagnosticResults')) {
    $definition = $entrypointAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $functionName }, $true)
    Assert-True -Condition ($null -ne $definition) -Message "Missing report hardening function: $functionName"
    . ([scriptblock]::Create($definition.Extent.Text))
}
$optionalFenceDefinition = $entrypointAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-WdtMarkdownFence' }, $true)
if ($null -ne $optionalFenceDefinition) {
    . ([scriptblock]::Create($optionalFenceDefinition.Extent.Text))
}

$wrongNonceError = ''
try { ConvertFrom-WdtFindingLine -Line $nonceMarker -FindingNonce $otherNonce }
catch { $wrongNonceError = $_.Exception.Message }
Assert-True -Condition (-not [string]::IsNullOrWhiteSpace($wrongNonceError)) -Message 'A wrong nonce must reject the finding marker.'
Assert-True -Condition (-not $wrongNonceError.Contains($findingNonce)) -Message 'A user-facing protocol error disclosed the finding nonce.'

$serializationResult = [pscustomobject]@{
    Title = 'Nonce serialization fixture'
    Command = 'fixture'
    ExitCode = 0
    Status = 'Success'
    Duration = [timespan]::Zero
    Completeness = 'Complete'
    OutputLines = @($nonceResult.OutputLines)
    ErrorLines = @()
}
$textSerialization = New-Object System.Collections.Generic.List[string]
$markdownSerialization = New-Object System.Collections.Generic.List[string]
$addTextDefinition = $entrypointAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Add-TextSection' }, $true)
. ([scriptblock]::Create($addTextDefinition.Extent.Text))
Add-TextSection -Lines $textSerialization -Result $serializationResult
Add-MarkdownSection -Lines $markdownSerialization -Result $serializationResult
Assert-True -Condition (-not (($textSerialization -join "`n").Contains($findingNonce))) -Message 'TXT serialization disclosed the active finding nonce.'
Assert-True -Condition (-not (($markdownSerialization -join "`n").Contains($findingNonce))) -Message 'Markdown serialization disclosed the active finding nonce.'

$versionLine = '  Driver version  : 2.4.0.0'
$gpuResult = Resolve-WdtDiagnosticResult -Result (New-TestDiagnosticResult -Title 'System Information' -OutputLines @(
    $versionLine, '  Driver version  : 32.0.15.6123', '  Driver version  : 3.1.0.0 (192.0.2.1)', 'Address: 2.4.0.0'
))
$gpuResult.ErrorLines = @($versionLine)
$eventResult = Resolve-WdtDiagnosticResult -Result (New-TestDiagnosticResult -Title 'Event Log Check' -OutputLines @($versionLine))
Protect-WdtDiagnosticResults -Results @($gpuResult, $eventResult) -Context (New-WdtRedactionContext)
Assert-Equal $versionLine $gpuResult.OutputLines[0] 'Numeric driver versions must survive Privacy Mode.'
Assert-Equal '  Driver version  : 32.0.15.6123' $gpuResult.OutputLines[1] 'Long driver versions must remain unchanged.'
Assert-True ($gpuResult.OutputLines[2] -notmatch '3\.1\.0\.0|192\.0\.2\.1') 'A version with trailing text must not bypass IP masking.'
foreach ($line in @($gpuResult.ErrorLines[0], $eventResult.OutputLines[0], $gpuResult.OutputLines[3])) {
    Assert-True ($line -match '<IP-\d+>' -and -not $line.Contains('2.4.0.0')) 'Only the exact System output field may preserve a dotted quad.'
}

$markdownFixtures = @(
    [pscustomobject]@{ Name = 'triple backticks'; Command = 'fixture'; Output = @('```', '![outside](https://example.test/image.png)'); ExpectedOutputFence = '````' },
    [pscustomobject]@{ Name = 'long backticks'; Command = 'fixture'; Output = @('prefix ``````` suffix'); ExpectedOutputFence = '````````' },
    [pscustomobject]@{ Name = 'tildes'; Command = 'fixture'; Output = @('~~~~~~~', 'safe text'); ExpectedOutputFence = '```' },
    [pscustomobject]@{ Name = 'multiline command'; Command = ('tool.exe --mode inspect' + [Environment]::NewLine + ('`' * 5) + ' injected' + [Environment]::NewLine + 'second line'); Output = @('safe output'); ExpectedOutputFence = '```'; ExpectedCommandFence = '``````' },
    [pscustomobject]@{ Name = 'empty content'; Command = ''; Output = @(); ExpectedOutputFence = '```'; ExpectedCommandFence = '```' }
)
foreach ($fixture in $markdownFixtures) {
    $markdownLines = New-Object System.Collections.Generic.List[string]
    $markdownResult = [pscustomobject]@{
        Title = 'Fixture'
        Command = $fixture.Command
        ExitCode = 0
        Status = 'Success'
        Duration = [timespan]::Zero
        Completeness = 'Complete'
        OutputLines = @($fixture.Output)
        ErrorLines = @()
    }
    Add-MarkdownSection -Lines $markdownLines -Result $markdownResult

    $expectedCommandFence = if ($fixture.PSObject.Properties.Name -contains 'ExpectedCommandFence') { $fixture.ExpectedCommandFence } else { '```' }
    $commandOpeningIndex = $markdownLines.IndexOf($expectedCommandFence + 'text')
    $commandClosingIndex = if ($commandOpeningIndex -ge 0) { $markdownLines.IndexOf($expectedCommandFence, $commandOpeningIndex + 1) } else { -1 }
    Assert-True -Condition ($commandOpeningIndex -ge 0 -and $commandClosingIndex -gt $commandOpeningIndex) -Message ("Markdown command fence failed for fixture '{0}'." -f $fixture.Name)

    $outputOpeningIndex = $markdownLines.IndexOf($fixture.ExpectedOutputFence + 'text', $commandClosingIndex + 1)
    $outputClosingIndex = if ($outputOpeningIndex -ge 0) { $markdownLines.IndexOf($fixture.ExpectedOutputFence, $outputOpeningIndex + 1) } else { -1 }
    Assert-True -Condition ($outputOpeningIndex -ge 0 -and $outputClosingIndex -gt $outputOpeningIndex) -Message ("Markdown output fence failed for fixture '{0}'." -f $fixture.Name)
    foreach ($contentLine in @($fixture.Output)) {
        $contentIndex = $markdownLines.IndexOf($contentLine, $outputOpeningIndex + 1)
        Assert-True -Condition ($contentIndex -gt $outputOpeningIndex -and $contentIndex -lt $outputClosingIndex) -Message ("Markdown content escaped its fence for fixture '{0}'." -f $fixture.Name)
    }
}

$partialResult = Resolve-WdtDiagnosticResult -Result ([pscustomobject]@{
    Title='Partial Fixture'; OutputLines=@('partial context'); ExitCode=0; OutputComplete=$false
}) -FindingNonce ''
if ($partialResult.ExitCode -ne 0 -or $partialResult.Findings.Count -ne 1 -or
    $partialResult.Findings[0].Code -ne 'MODULE_OUTPUT_INCOMPLETE' -or $partialResult.Findings[0].Severity -ne 'WARN') {
    throw 'Incomplete output must be visible without changing a successful exit to a process failure.'
}
# Reviewed next checks must never alter report status or the marker/schema.
$knownCodes=@('SECURITY_FIREWALL_PROFILE_DISABLED','SECURITY_SECURE_BOOT_DISABLED','SECURITY_TPM_NOT_READY','SECURITY_BITLOCKER_NOT_PROTECTED','TIME_SOURCE_LOCAL_CLOCK','WINDOWS_UPDATE_INSTALL_FAILURE','WINDOWS_UPDATE_DOWNLOAD_FAILURE','EVENT_WHEA_HARDWARE_ERROR','SYSTEM_PNP_PROBLEM_DEVICE')
foreach ($knownCode in $knownCodes) {
    Assert-True (-not [string]::IsNullOrWhiteSpace((Get-WdtFindingNextCheck -Code $knownCode))) "Missing reviewed hint for $knownCode."
}
Assert-True ($null -eq (Get-WdtFindingNextCheck -Code 'TEST_WARNING')) 'Unreviewed finding codes must not fabricate a hint.'
$hintMarker=ConvertTo-WdtFindingMarker -Severity WARN -Code 'TIME_SOURCE_LOCAL_CLOCK' -Message 'Fixture warning.'
$hintResult=Resolve-WdtDiagnosticResult -Result (New-TestDiagnosticResult -Title 'Time module' -OutputLines @($hintMarker))
$hintSummary=Get-WdtFindingsSummary @($hintResult,$warningResult,$okResult)
$txtLines=New-Object 'System.Collections.Generic.List[string]'
$mdLines=New-Object 'System.Collections.Generic.List[string]'
Add-TextFindingsSummary -Lines $txtLines -Summary $hintSummary
Add-MarkdownFindingsSummary -Lines $mdLines -Summary $hintSummary
Assert-Equal 1 ([regex]::Matches(($txtLines -join "`n"),'Next check:').Count) 'TXT must show a next check only for reviewed codes, never generic warnings or OK.'
Assert-Equal 1 ([regex]::Matches(($mdLines -join "`n"),'Next check:').Count) 'Markdown must show the same reviewed next check.'
Assert-True (($txtLines -join "`n").Contains('w32tm /query /status')) 'Next check must be the specific read-only follow-up.'
Assert-Equal 2 $hintSummary.WarningCount 'Next checks must not create additional findings.'

$coveragePrefix = '@@WDT_COVERAGE@@' + $findingNonce + ':'
$otherCoverage = '@@WDT_COVERAGE@@00000000000000000000000000000000:Partial'
$limitedSource = Resolve-WdtDiagnosticResult -Result (New-TestDiagnosticResult -Title 'Events' -OutputLines @(
    $otherCoverage, ($coveragePrefix + 'Partial'), ($coveragePrefix + 'Unavailable'), ($coveragePrefix + 'Partial')
)) -FindingNonce $findingNonce
Assert-Equal 1 $limitedSource.OutputLines.Count 'Valid source markers must be consumed.'
Assert-Equal $otherCoverage $limitedSource.OutputLines[0] 'A different nonce was trusted.'
$summary = Get-WdtFindingsSummary @($limitedSource)
Assert-Equal OK $summary.OverallStatus 'Source availability must stay separate from findings.'
Assert-Equal 'Events=Unavailable' $summary.SourceLimits[0] 'Partial coverage must not mask unavailability.'
$txtLines.Clear()
$mdLines.Clear()
Add-TextFindingsSummary -Lines $txtLines -Summary $summary
Add-MarkdownFindingsSummary -Lines $mdLines -Summary $summary
foreach ($report in @(($txtLines -join ' '), ($mdLines -join ' '))) {
    Assert-True ($report.Contains('Events=Unavailable') -and $report.Contains('collected data only')) 'Source coverage missing in findings summary.'
}

Write-Host 'Report common tests passed.'
