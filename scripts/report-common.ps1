[CmdletBinding()]
param()

$script:WdtFindingPrefix = '@@WDT_FINDING@@'

function Get-WdtFindingPrefix {
    param([AllowEmptyString()][string]$FindingNonce = $env:WDT_FINDING_NONCE)

    if ([string]::IsNullOrWhiteSpace($FindingNonce)) {
        return $script:WdtFindingPrefix
    }

    if ($FindingNonce -notmatch '^[A-Fa-f0-9]{32}$') {
        throw 'The finding protocol nonce must contain exactly 32 hexadecimal characters.'
    }

    return $script:WdtFindingPrefix + $FindingNonce + ':'
}

function Protect-WdtSensitiveUrlText {
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)

    if ([string]::IsNullOrEmpty($Text) -or $Text -notmatch '[@?&#]') {
        return $Text
    }

    $uriCredentialPattern = '(?i)(?<Prefix>\b(?:https?|socks[45]?)://)[^/\s@]+@'
    $protectedText = [System.Text.RegularExpressions.Regex]::Replace(
        $Text,
        $uriCredentialPattern,
        '${Prefix}<REDACTED>@'
    )

    $proxyCredentialPattern = '(?i)(?<Prefix>\b(?:(?:https?|socks|proxy)=|proxy(?:\s*(?:url|server(?:\(s\))?))?\s*:\s*))[^/\s;@]+@'
    $protectedText = [System.Text.RegularExpressions.Regex]::Replace(
        $protectedText,
        $proxyCredentialPattern,
        '${Prefix}<REDACTED>@'
    )

    $sensitiveQueryPattern = '(?<Prefix>[?&#])(?<Key>[^=&#\s]+)=(?<Value>[^&#\s]*)'
    $sensitiveQueryEvaluator = [System.Text.RegularExpressions.MatchEvaluator]{
        param([System.Text.RegularExpressions.Match]$Match)

        try {
            $normalizedKey = [System.Uri]::UnescapeDataString($Match.Groups['Key'].Value)
        }
        catch [System.UriFormatException] {
            return $Match.Value
        }

        if ($normalizedKey -notmatch '(?i)^(?:access[_-]?token|refresh[_-]?token|id[_-]?token|client[_-]?secret|api[_-]?token|api[_-]?key|token|key|secret|password|passwd|pwd|credential|auth|authorization|signature|sig|sas|code|session(?:id)?|jwt|x-amz-[a-z0-9_-]+)$') {
            return $Match.Value
        }

        return $Match.Groups['Prefix'].Value + $Match.Groups['Key'].Value + '=<REDACTED>'
    }

    return [System.Text.RegularExpressions.Regex]::Replace(
        $protectedText,
        $sensitiveQueryPattern,
        $sensitiveQueryEvaluator
    )
}

function Protect-WdtCommandLineSecrets {
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)

    if ([string]::IsNullOrEmpty($Text)) {
        return $Text
    }

    $secretArgumentPattern = '(?i)(?<Option>(?<![A-Z0-9_-])(?:--?|/)(?:api[-_]?(?:token|key)|(?:access|refresh|id)[-_]?token|client[-_]?secret|token|password|passwd|pwd|secret|key)(?![A-Z0-9_-]))(?:(?<Separator>[ \t]*[=:][ \t]*)(?<Value>"[^"\r\n]*"|''[^''\r\n]*''|[^\s"''`;&|]+)|(?<Separator>[ \t]+)(?<Value>"[^"\r\n]*"|''[^''\r\n]*''|[^\s"''`;&|]+))'
    $secretArgumentEvaluator = [System.Text.RegularExpressions.MatchEvaluator]{
        param([System.Text.RegularExpressions.Match]$Match)

        $value = $Match.Groups['Value'].Value
        $replacement = '<REDACTED>'
        if ($value.Length -ge 2 -and (($value[0] -eq '"' -and $value[$value.Length - 1] -eq '"') -or ($value[0] -eq "'" -and $value[$value.Length - 1] -eq "'"))) {
            $replacement = [string]$value[0] + '<REDACTED>' + [string]$value[$value.Length - 1]
        }

        return $Match.Groups['Option'].Value + $Match.Groups['Separator'].Value + $replacement
    }

    return [System.Text.RegularExpressions.Regex]::Replace(
        $Text,
        $secretArgumentPattern,
        $secretArgumentEvaluator
    )
}

function New-WdtRedactionContext {
    param(
        [AllowEmptyString()][string]$ComputerName = $env:COMPUTERNAME,
        [AllowEmptyString()][string]$UserName = $env:USERNAME,
        [AllowEmptyString()][string]$UserDomain = $env:USERDOMAIN,
        [AllowEmptyString()][string]$UserProfile = $env:USERPROFILE
    )

    # Build these expressions once per report. Keep identity-specific expressions
    # and token maps private to the same context.
    $guidValuePattern = '[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}'
    $patterns = @{
        Email              = [regex]'(?i)(?<![A-Z0-9.!#$%&''*+/=?^_`{|}~-])[A-Z0-9.!#$%&''*+/=?^_`{|}~-]+@(?:[A-Z0-9](?:[A-Z0-9-]*[A-Z0-9])?\.)+[A-Z0-9](?:[A-Z0-9-]*[A-Z0-9])?(?![A-Z0-9_-])'
        DnsField           = [regex]'(?im)(?:^|;)[ \t]*DNS[ \t]*(?:suffix|search[ \t]*list)[ \t]*[:=][ \t]*(?<WdtValue>[^\r\n]*?)[ \t]*\r?$'
        ProxyField         = [regex]'(?im)(?:^|;)[ \t]*(?:Proxy[ \t]*server|Auto[ \t]*config[ \t]*URL)[ \t]*[:=][ \t]*(?<WdtValue>[^\r\n]*?)[ \t]*\r?$'
        WinHttpDetail      = [regex]'(?im)\bWinHTTP proxy details:[ \t]*(?<WdtValue>[^\r\n]*?)[ \t]*\r?$'
        UserProfile     = [regex]'(?i)(?:[A-Z]:)?[\\/](?:Users|Documents and Settings)[\\/](?<WdtValue>[^\\/\r\n:]+)(?=$|[\\/])'
        UserField          = [regex]'(?im)(?:^|;)\s*(?:InstalledBy|UserName|RunAs|Owner|Account|User)\s*[:=]\s*(?<WdtValue>[^;\r\n]*?)\s*(?=;|$)'
        HostField          = [regex]'(?im)(?:^|;)\s*(?:PSComputerName|ComputerName|Computer Name|HostName|Host Name|MachineName|Machine Name|System Name|CSName|Computer|Host)\s*[:=]\s*(?<WdtValue>[^;\r\n]*?)\s*(?=;|$)'
        UncHost            = [regex]'(?i)\\\\(?<WdtValue>[^\\/\s]+)(?=\\)'
        MacField           = [regex]'(?im)(?:^|;)\s*(?:MAC|MACAddress|MAC Address|PhysicalAddress|Physical Address)\s*[:=]\s*(?<WdtValue>[^;\r\n]*?)\s*(?=;|$)'
        Mac                = [regex]'(?i)(?<![0-9A-F:-])(?:[0-9A-F]{2}(?:-[0-9A-F]{2}){5}|[0-9A-F]{2}(?::[0-9A-F]{2}){5}|[0-9A-F]{4}(?:\.[0-9A-F]{4}){2})(?![0-9A-F:-])'
        DeviceId           = [regex]'(?i)(?<![A-Z0-9_])(?<WdtValue>(?:PCI|USB|HID|SCSI|IDE|SWD|ACPI|BTH|BTHENUM|DISPLAY|STORAGE|WPDBUSENUM|ROOT|HTREE|VMBUS|UMB|UEFI)\\[^\s,;]*[A-Z0-9_&*#{}\\%+-])(?![A-Z0-9_&*#{}\\%+-])'
        LabelledDeviceId   = [regex]'(?im)^\s*(?:DeviceId|Device ID|PNPDeviceID|InstanceId|Instance ID|HardwareId|Hardware ID)\s*:\s*(?<WdtValue>[^\r\n]*?)\s*$'
        Sid                = [regex]'(?i)S-\d-\d+(?:-\d+)+(?![0-9-])'
        Guid               = [regex]('(?i)(?<![0-9A-F])(?:\{' + $guidValuePattern + '\}|\(' + $guidValuePattern + '\)|' + $guidValuePattern + ')(?![0-9A-F])')
        VolumeLabel        = [regex]'(?im)^\s*(?:VolumeLabel|Volume Label|Label)\s*:\s*(?<WdtValue>[^\r\n]*?)\s*$'
        Ipv6Candidate      = [regex]'(?i)(?<![0-9A-Z_.:%-])[0-9A-F:.]*:[0-9A-F:.]*[0-9A-F:](?:%[0-9A-Z_.-]+)?(?![0-9A-Z_:%-]|\.[0-9A-F])'
        Ipv4Candidate      = [regex]'(?i)(?<![0-9A-Z_.])(?:\d{1,3}\.){3}\d{1,3}(?![0-9A-Z_]|\.[0-9])'
    }

    $tokenMaps = @{}
    $tokenCounters = @{}
    foreach ($category in @('HOST', 'USER', 'IP', 'MAC', 'ID')) {
        $tokenMaps[$category] = New-Object System.Collections.Hashtable ([System.StringComparer]::OrdinalIgnoreCase)
        $tokenCounters[$category] = 0
    }

    return [pscustomobject][ordered]@{
        ComputerName    = $ComputerName
        UserName        = $UserName
        UserDomain      = $UserDomain
        UserProfile     = $UserProfile
        Patterns        = $patterns
        LiteralPatterns = @{}
        TokenMaps       = $tokenMaps
        TokenCounters   = $tokenCounters
    }
}

function Get-WdtRedactionToken {
    param(
        [Parameter(Mandatory = $true)]$Context,

        [Parameter(Mandatory = $true)]
        [ValidateSet('HOST', 'USER', 'IP', 'MAC', 'ID')]
        [string]$Category,

        [Parameter(Mandatory = $true)][string]$Value
    )

    $map = $Context.TokenMaps[$Category]
    if ($map.ContainsKey($Value)) {
        return [string]$map[$Value]
    }

    $nextNumber = [int]$Context.TokenCounters[$Category] + 1
    $Context.TokenCounters[$Category] = $nextNumber
    $token = '<{0}-{1}>' -f $Category, $nextNumber
    $map[$Value] = $token
    return $token
}

function Protect-WdtRegexMatches {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory = $true)]$Context,

        [Parameter(Mandatory = $true)]
        [ValidateSet('HOST', 'USER', 'IP', 'MAC', 'ID')]
        [string]$Category,

        [Parameter(Mandatory = $true)][System.Text.RegularExpressions.MatchCollection]$RegexMatches,
        [string]$CaptureGroupName,
        [scriptblock]$Validator,
        [scriptblock]$TokenValueSelector
    )

    $builder = New-Object System.Text.StringBuilder
    $nextIndex = 0

    foreach ($match in $regexMatches) {
        $valueMatch = $match
        if (-not [string]::IsNullOrWhiteSpace($CaptureGroupName)) {
            $valueMatch = $match.Groups[$CaptureGroupName]
            if (-not $valueMatch.Success) {
                [void]$builder.Append($Text.Substring($nextIndex, ($match.Index + $match.Length) - $nextIndex))
                $nextIndex = $match.Index + $match.Length
                continue
            }
        }

        [void]$builder.Append($Text.Substring($nextIndex, $valueMatch.Index - $nextIndex))
        $value = $valueMatch.Value
        $isValid = $true
        if ($null -ne $Validator) {
            $isValid = [bool](& $Validator $value $valueMatch $Text)
        }

        if ($isValid) {
            $tokenValue = $value
            if ($null -ne $TokenValueSelector) {
                $tokenValue = [string](& $TokenValueSelector $value)
            }

            [void]$builder.Append((Get-WdtRedactionToken -Context $Context -Category $Category -Value $tokenValue))
        }
        else {
            [void]$builder.Append($value)
        }

        $nextIndex = $valueMatch.Index + $valueMatch.Length
    }

    [void]$builder.Append($Text.Substring($nextIndex))
    return $builder.ToString()
}

function Protect-WdtLiteralValue {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory = $true)]$Context,

        [Parameter(Mandatory = $true)]
        [ValidateSet('HOST', 'USER')]
        [string]$Category,

        [AllowEmptyString()][string]$Value,
        [switch]$UseIdentifierBoundary,
        [switch]$UsePathBoundary,
        [switch]$PreserveDiagnosticFileNames,
        [scriptblock]$Validator,
        [scriptblock]$TokenValueSelector
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $Text
    }

    $pattern = [System.Text.RegularExpressions.Regex]::Escape($Value)
    if ($UseIdentifierBoundary) {
        $rightBoundary = '(?![A-Z0-9_-])'
        if ($PreserveDiagnosticFileNames) {
            $rightBoundary = '(?![A-Z0-9_-]|\.(?:exe|com|dll|sys|msi|msix|appx|lnk|dmp|mdmp|hdmp|wer)\b)'
        }

        $pattern = '(?<![A-Z0-9_-]){0}{1}' -f $pattern, $rightBoundary
    }
    elseif ($UsePathBoundary) {
        $pattern = '{0}(?=$|[\\/])' -f $pattern
    }

    if (-not $Context.LiteralPatterns.ContainsKey($pattern)) {
        $Context.LiteralPatterns[$pattern] = New-Object System.Text.RegularExpressions.Regex(
            $pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
        )
    }
    $hits = $Context.LiteralPatterns[$pattern].Matches($Text)
    if ($hits.Count -eq 0) { return $Text }
    return Protect-WdtRegexMatches -Text $Text -Context $Context -Category $Category -RegexMatches $hits -Validator $Validator -TokenValueSelector $TokenValueSelector
}

function Test-WdtDiagnosticNameMatch {
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [Parameter(Mandatory = $true)][int]$Index,
        [Parameter(Mandatory = $true)][int]$Length
    )

    $lineStart = 0
    if ($Index -gt 0) {
        $lastLineFeed = $Text.LastIndexOf([char]10, $Index - 1)
        $lastCarriageReturn = $Text.LastIndexOf([char]13, $Index - 1)
        $lineStart = [Math]::Max($lastLineFeed, $lastCarriageReturn) + 1
    }

    $lineEnd = $Text.Length
    $nextLineFeed = $Text.IndexOf([char]10, $Index)
    $nextCarriageReturn = $Text.IndexOf([char]13, $Index)
    foreach ($candidateEnd in @($nextLineFeed, $nextCarriageReturn)) {
        if ($candidateEnd -ge 0 -and $candidateEnd -lt $lineEnd) {
            $lineEnd = $candidateEnd
        }
    }

    $line = $Text.Substring($lineStart, $lineEnd - $lineStart)
    $relativeIndex = $Index - $lineStart
    $labelPrefix = '(?i:\b(?:Faulting application name|Application(?: Name)?|Process(?: Name)?|Image(?: Name)?|Dump(?: File)?(?: Name)?|DumpFile))[ \t]*[:=][ \t]*'
    $narrativePrefix = '(?i:\b(?:Process|Application))[ \t]+'
    $namePrefix = '(?:' + $labelPrefix + '|' + $narrativePrefix + ')'
    $nameAtom = '[^\s<>:"''/\\|?*,;=]+'
    $titleWord = '\p{Lu}[\p{L}\p{N}_''(){}\[\]&+~-]*'
    $bareName = '(?<WdtValue>(?:' + $titleWord + '(?:[ \t]+' + $titleWord + ')+|' + $nameAtom + '))'
    $fileExtension = '(?i:exe|com|dll|sys|msi|msix|appx|lnk|dmp|mdmp|hdmp|wer)'
    # A completed filename ends the exemption even if prose follows inside
    # quotes. Space-separated name words are conservative: ambiguous prose is
    # masked rather than treated as an extensionless application name.
    $fileName = '(?<WdtValue>(?:' + $titleWord + '[ \t]+)*' + $nameAtom + '\.' + $fileExtension + ')(?=$|[\s,;''"<>)])'
    $diagnosticNamePatterns = @(
        ($namePrefix + '["'']?' + $fileName),
        ($namePrefix + '(?<WdtQuote>["''])' + $bareName + '\k<WdtQuote>'),
        ($labelPrefix + $bareName + '(?=[ \t]*(?:[,;]|$|</))'),
        ($namePrefix + $bareName + '(?=[ \t]+(?i:failed|hung|stopped|terminated|crashed|exited|is|was|has|have)\b)')
    )

    foreach ($pattern in $diagnosticNamePatterns) {
        foreach ($match in [System.Text.RegularExpressions.Regex]::Matches($line, $pattern)) {
            $valueGroup = $match.Groups['WdtValue']
            if (-not $valueGroup.Success -or $valueGroup.Value -match '[\\/]') {
                continue
            }

            # Title casing or quoting does not turn an identity clause into a
            # name. Keep this conservative guard separate from actual files.
            $isFileName = $valueGroup.Value -match ('\.' + $fileExtension + '$')
            if (-not $isFileName -and $valueGroup.Value -match '(?i)\b(?:on[ \t]+behalf[ \t]+of|on|from|for|by|of)[ \t]+(?:computer|host|machine|user|account)\b') {
                continue
            }

            if ($relativeIndex -ge $valueGroup.Index -and
                ($relativeIndex + $Length) -le ($valueGroup.Index + $valueGroup.Length)) {
                return $true
            }
        }
    }

    return $false
}

function Protect-WdtKnownIdentityValue {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory = $true)]$Context,

        [Parameter(Mandatory = $true)]
        [ValidateSet('HOST', 'USER')]
        [string]$Category,

        [AllowEmptyString()][string]$Value,
        [scriptblock]$TokenValueSelector
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $Text
    }

    $diagnosticNameValidator = {
        param([string]$Candidate, $ValueMatch, [string]$SourceText)
        return -not (Test-WdtDiagnosticNameMatch -Text $SourceText -Index $ValueMatch.Index -Length $ValueMatch.Length)
    }

    return Protect-WdtLiteralValue `
        -Text $Text `
        -Context $Context `
        -Category $Category `
        -Value $Value `
        -UseIdentifierBoundary `
        -PreserveDiagnosticFileNames `
        -Validator $diagnosticNameValidator `
        -TokenValueSelector $TokenValueSelector
}

function Protect-WdtText {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [Parameter(Mandatory = $true)]$Context,
        [switch]$SystemOutput
    )

    if ([string]::IsNullOrEmpty($Text)) {
        return $Text
    }

    $patterns = $Context.Patterns
    $protectedText = Protect-WdtCommandLineSecrets -Text $Text

    # Protect the whole address before a known user can replace only its local part.
    $hits = $patterns.Email.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category USER -RegexMatches $hits
    }

    # These configuration payloads can identify private infrastructure even when
    # they contain no known machine name or IP. Tokens represent opaque values.
    $networkValueValidator = {
        param([string]$Candidate)
        return -not [string]::IsNullOrWhiteSpace($Candidate) -and
            $Candidate.Trim() -notmatch '^(?:None|Unavailable|NotTested|Unknown|<(?:HOST|ID)-\d+>)$'
    }
    $hits = $patterns.DnsField.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category HOST -RegexMatches $hits -CaptureGroupName 'WdtValue' -Validator $networkValueValidator
    }
    $hits = $patterns.ProxyField.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category ID -RegexMatches $hits -CaptureGroupName 'WdtValue' -Validator $networkValueValidator
    }
    # The network collector tags raw netsh lines/errors so protection does not
    # depend on the display language or on interpreting the proxy configuration.
    $hits = $patterns.WinHttpDetail.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category ID -RegexMatches $hits -CaptureGroupName 'WdtValue' -Validator $networkValueValidator
    }

    # A known profile prefix shares the current user's token.
    $profileTokenValueSelector = {
        param([string]$Candidate)

        if (-not [string]::IsNullOrWhiteSpace($Context.UserName)) {
            return $Context.UserName
        }

        return $Candidate
    }
    $protectedText = Protect-WdtLiteralValue -Text $protectedText -Context $Context -Category USER -Value $Context.UserProfile -UsePathBoundary -TokenValueSelector $profileTokenValueSelector

    $hits = $patterns.UserProfile.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category USER -RegexMatches $hits -CaptureGroupName 'WdtValue'
    }

    $identityValueValidator = {
        param([string]$Candidate)
        return -not [string]::IsNullOrWhiteSpace($Candidate) -and $Candidate -notmatch '^\s*<(?:USER|HOST)-\d+>\s*$'
    }
    $userTokenValueSelector = {
        param([string]$Candidate)

        $normalized = $Candidate.Trim()
        if ($normalized.Contains('\')) {
            return $normalized.Substring($normalized.LastIndexOf('\') + 1)
        }

        return $normalized
    }
    $hits = $patterns.UserField.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category USER -RegexMatches $hits -CaptureGroupName 'WdtValue' -Validator $identityValueValidator -TokenValueSelector $userTokenValueSelector
    }

    $hostTokenValueSelector = {
        param([string]$Candidate)

        $normalized = $Candidate.Trim().TrimEnd('.')
        if (-not [string]::IsNullOrWhiteSpace($Context.ComputerName) -and
            ($normalized.Equals($Context.ComputerName, [System.StringComparison]::OrdinalIgnoreCase) -or
                $normalized.StartsWith($Context.ComputerName + '.', [System.StringComparison]::OrdinalIgnoreCase))) {
            return $Context.ComputerName
        }

        return $normalized
    }
    $hits = $patterns.HostField.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category HOST -RegexMatches $hits -CaptureGroupName 'WdtValue' -Validator $identityValueValidator -TokenValueSelector $hostTokenValueSelector
    }

    if (-not [string]::IsNullOrWhiteSpace($Context.UserDomain) -and -not [string]::IsNullOrWhiteSpace($Context.UserName)) {
        $qualifiedUserName = '{0}\{1}' -f $Context.UserDomain, $Context.UserName
        $protectedText = Protect-WdtKnownIdentityValue -Text $protectedText -Context $Context -Category USER -Value $qualifiedUserName -TokenValueSelector $userTokenValueSelector
    }

    if (-not [string]::IsNullOrWhiteSpace($Context.UserName)) {
        $protectedText = Protect-WdtKnownIdentityValue -Text $protectedText -Context $Context -Category USER -Value $Context.UserName -TokenValueSelector $userTokenValueSelector
    }

    if (-not [string]::IsNullOrWhiteSpace($Context.ComputerName)) {
        $protectedText = Protect-WdtKnownIdentityValue -Text $protectedText -Context $Context -Category HOST -Value $Context.ComputerName -TokenValueSelector $hostTokenValueSelector
    }

    $uncHostValidator = {
        param([string]$Candidate)
        return -not [string]::IsNullOrWhiteSpace($Candidate) -and $Candidate -notin @('?', '.', 'localhost') -and $Candidate -notmatch '^<HOST-\d+>$'
    }
    $hits = $patterns.UncHost.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category HOST -RegexMatches $hits -CaptureGroupName 'WdtValue' -Validator $uncHostValidator -TokenValueSelector $hostTokenValueSelector
    }

    $macTokenValueSelector = {
        param([string]$Candidate)
        return (($Candidate.Trim()) -replace '[-:.]', '').ToUpperInvariant()
    }

    $macFieldValidator = {
        param([string]$Candidate)

        $normalized = $Candidate.Trim()
        if ($normalized -match '^<MAC-\d+>$') {
            return $false
        }

        return $normalized -match '^(?:[0-9A-F]{2}(?:-[0-9A-F]{2}){5}|[0-9A-F]{2}(?::[0-9A-F]{2}){5}|[0-9A-F]{4}(?:\.[0-9A-F]{4}){2}|[0-9A-F]{2}(?:-[0-9A-F]{2}){7}|[0-9A-F]{2}(?::[0-9A-F]{2}){7}|[0-9A-F]{4}(?:\.[0-9A-F]{4}){3})$'
    }
    $hits = $patterns.MacField.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category MAC -RegexMatches $hits -CaptureGroupName 'WdtValue' -Validator $macFieldValidator -TokenValueSelector $macTokenValueSelector
    }

    $hits = $patterns.Mac.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category MAC -RegexMatches $hits -TokenValueSelector $macTokenValueSelector
    }

    $hits = $patterns.DeviceId.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category ID -RegexMatches $hits -CaptureGroupName 'WdtValue'
    }

    $identifierValueValidator = {
        param([string]$Candidate)
        return -not [string]::IsNullOrWhiteSpace($Candidate) -and $Candidate -notmatch '^\s*<ID-\d+>\s*$'
    }
    $hits = $patterns.LabelledDeviceId.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category ID -RegexMatches $hits -CaptureGroupName 'WdtValue' -Validator $identifierValueValidator
    }

    $hits = $patterns.Sid.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category ID -RegexMatches $hits
    }

    $guidTokenValueSelector = {
        param([string]$Candidate)

        $guid = [System.Guid]::Empty
        if ([System.Guid]::TryParse($Candidate, [ref]$guid)) {
            return $guid.ToString('D')
        }

        return $Candidate
    }
    $hits = $patterns.Guid.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category ID -RegexMatches $hits -TokenValueSelector $guidTokenValueSelector
    }

    $hits = $patterns.VolumeLabel.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category ID -RegexMatches $hits -CaptureGroupName 'WdtValue' -Validator $identifierValueValidator
    }

    $ipv6Validator = {
        param([string]$Candidate)

        $address = $null
        if (-not [System.Net.IPAddress]::TryParse($Candidate, [ref]$address)) {
            return $false
        }

        return $address.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetworkV6
    }
    $ipTokenValueSelector = {
        param([string]$Candidate)

        $address = $null
        if ([System.Net.IPAddress]::TryParse($Candidate, [ref]$address)) {
            return $address.ToString()
        }

        return $Candidate
    }
    $hits = $patterns.Ipv6Candidate.Matches($protectedText)
    if ($hits.Count) {
        $protectedText = Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category IP -RegexMatches $hits -Validator $ipv6Validator -TokenValueSelector $ipTokenValueSelector
    }

    # Only the exact numeric GPU version field can resemble a standalone IPv4
    # address. Never exempt free text, event messages or other output streams.
    if ($SystemOutput -and $Text -cmatch '\A  Driver version  : [0-9]{1,5}(?:\.[0-9]{1,5}){3}\z') {
        return $protectedText
    }

    $ipv4Validator = {
        param([string]$Candidate)

        $address = $null
        if (-not [System.Net.IPAddress]::TryParse($Candidate, [ref]$address)) {
            return $false
        }

        return $address.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork
    }
    $hits = $patterns.Ipv4Candidate.Matches($protectedText)
    if ($hits.Count) {
        return Protect-WdtRegexMatches -Text $protectedText -Context $Context -Category IP -RegexMatches $hits -Validator $ipv4Validator -TokenValueSelector $ipTokenValueSelector
    }
    return $protectedText
}

function ConvertTo-WdtSingleLineText {
    param([AllowEmptyString()][string]$Text)

    if ($null -eq $Text) {
        return $null
    }

    return (($Text -replace '[\r\n]+', ' ') -replace '\s{2,}', ' ').Trim()
}

function New-WdtFindingObject {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Module,

        [Parameter(Mandatory = $true)]
        [ValidateSet('OK', 'WARN', 'ERROR')]
        [string]$Severity,

        [Parameter(Mandatory = $true)]
        [ValidatePattern('^[A-Z][A-Z0-9_]*$')]
        [string]$Code,

        [Parameter(Mandatory = $true)][string]$Message,
        [string]$Evidence
    )

    $normalizedMessage = ConvertTo-WdtSingleLineText -Text $Message
    $normalizedEvidence = ConvertTo-WdtSingleLineText -Text $Evidence

    return [pscustomobject][ordered]@{
        Module   = $Module
        Severity = $Severity
        Code     = $Code
        Message  = $normalizedMessage
        Evidence = $normalizedEvidence
    }
}

function ConvertTo-WdtFindingMarker {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('WARN', 'ERROR')]
        [string]$Severity,

        [Parameter(Mandatory = $true)]
        [ValidatePattern('^[A-Z][A-Z0-9_]*$')]
        [string]$Code,

        [Parameter(Mandatory = $true)][string]$Message,
        [string]$Evidence,
        [AllowEmptyString()][string]$FindingNonce = $env:WDT_FINDING_NONCE
    )

    $normalizedMessage = ConvertTo-WdtSingleLineText -Text $Message
    $normalizedEvidence = ConvertTo-WdtSingleLineText -Text $Evidence
    $payload = [ordered]@{
        Severity = $Severity
        Code     = $Code
        Message  = $normalizedMessage
    }

    if (-not [string]::IsNullOrWhiteSpace($normalizedEvidence)) {
        $payload.Evidence = $normalizedEvidence
    }

    return (Get-WdtFindingPrefix -FindingNonce $FindingNonce) + ($payload | ConvertTo-Json -Compress)
}

function Get-WdtFindingNextCheck {
    param([AllowEmptyString()][string]$Code)

    # Static, read-only follow-up hints for reviewed high-signal findings.
    # They do not alter the finding protocol, severity, or structured data.
    switch ($Code) {
        'SECURITY_FIREWALL_PROFILE_DISABLED' { return 'Review the affected profiles with Get-NetFirewallProfile and check whether organizational policy explains the state.' }
        'SECURITY_SECURE_BOOT_DISABLED' { return 'Check Secure Boot State in System Information (msinfo32); confirm whether this is expected for the machine.' }
        'SECURITY_TPM_NOT_READY' { return 'Review TpmPresent and TpmReady in Get-Tpm or the Security processor page in Windows Security.' }
        'SECURITY_BITLOCKER_NOT_PROTECTED' { return 'Check ProtectionStatus and VolumeStatus in Get-BitLockerVolume against the expected encryption policy.' }
        'TIME_SOURCE_LOCAL_CLOCK' { return 'Run w32tm /query /status and review the current source and last successful synchronization.' }
        'WINDOWS_UPDATE_INSTALL_FAILURE' { return 'Check Windows Update history for the update and timestamp in Evidence; verify whether a later attempt succeeded.' }
        'WINDOWS_UPDATE_DOWNLOAD_FAILURE' { return 'Review the update and error in Windows Update history and verify whether a later download succeeded.' }
        'EVENT_WHEA_HARDWARE_ERROR' { return 'Inspect the indicated WHEA-Logger event in Event Viewer; correlate its timestamp with the reported symptom.' }
        'SYSTEM_PNP_PROBLEM_DEVICE' { return 'Open Device Manager and review the affected device Properties and Device status.' }
        default { return $null }
    }
}

# Emit only a fixed status and the runner's per-process nonce. Standalone
# output keeps its existing human-readable source notes.
function Write-WdtSourceLimit {
    param([ValidateSet('Partial','Unavailable')][string]$Status = 'Partial')

    if ($env:WDT_FINDING_PROTOCOL -eq '1' -and $env:WDT_FINDING_NONCE -cmatch '^[0-9a-f]{32}$') {
        Write-Host ('@@WDT_COVERAGE@@{0}:{1}' -f $env:WDT_FINDING_NONCE, $Status)
    }
}

function Write-WdtFinding {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('WARN', 'ERROR')]
        [string]$Severity,

        [Parameter(Mandatory = $true)]
        [ValidatePattern('^[A-Z][A-Z0-9_]*$')]
        [string]$Code,

        [Parameter(Mandatory = $true)][string]$Message,
        [string]$Evidence
    )

    $normalizedMessage = ConvertTo-WdtSingleLineText -Text $Message
    $normalizedEvidence = ConvertTo-WdtSingleLineText -Text $Evidence

    if ($env:WDT_FINDING_PROTOCOL -eq '1') {
        $marker = ConvertTo-WdtFindingMarker -Severity $Severity -Code $Code -Message $normalizedMessage -Evidence $normalizedEvidence -FindingNonce $env:WDT_FINDING_NONCE
        if ([string]::IsNullOrWhiteSpace($env:WDT_FINDING_NONCE)) {
            Write-Host $marker
        }
        else {
            [System.Console]::Out.WriteLine($marker)
        }
        return
    }

    if ([string]::IsNullOrWhiteSpace($normalizedEvidence)) {
        Write-Host ('[{0}] {1} - {2}' -f $Severity, $Code, $normalizedMessage)
        return
    }

    Write-Host ('[{0}] {1} - {2} Evidence: {3}' -f $Severity, $Code, $normalizedMessage, $normalizedEvidence)
}

function Test-WdtFindingLine {
    param(
        [AllowEmptyString()][string]$Line,
        [AllowEmptyString()][string]$FindingNonce = $env:WDT_FINDING_NONCE
    )

    if ($null -eq $Line) {
        return $false
    }

    $prefix = Get-WdtFindingPrefix -FindingNonce $FindingNonce
    return $Line.StartsWith($prefix, [System.StringComparison]::Ordinal)
}

function ConvertFrom-WdtFindingLine {
    param(
        [Parameter(Mandatory = $true)][string]$Line,
        [AllowEmptyString()][string]$FindingNonce = $env:WDT_FINDING_NONCE
    )

    if (-not (Test-WdtFindingLine -Line $Line -FindingNonce $FindingNonce)) {
        throw 'The line is not a Windows Diagnostics Toolkit finding marker.'
    }

    $prefix = Get-WdtFindingPrefix -FindingNonce $FindingNonce
    $json = $Line.Substring($prefix.Length)
    if ([string]::IsNullOrWhiteSpace($json)) {
        throw 'The finding marker payload is empty.'
    }

    try {
        $payload = $json | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw "The finding marker payload is invalid JSON. $($_.Exception.Message)"
    }

    $propertyNames = @($payload.PSObject.Properties | ForEach-Object { $_.Name })
    foreach ($requiredProperty in @('Severity', 'Code', 'Message')) {
        if ($propertyNames -notcontains $requiredProperty) {
            throw "The finding marker is missing the '$requiredProperty' property."
        }
    }

    $severity = ([string]$payload.Severity).ToUpperInvariant()
    if ($severity -notin @('WARN', 'ERROR')) {
        throw "The finding severity '$severity' is unsupported."
    }

    $code = [string]$payload.Code
    if ($code -notmatch '^[A-Z][A-Z0-9_]*$') {
        throw "The finding code '$code' is invalid."
    }

    $message = ConvertTo-WdtSingleLineText -Text ([string]$payload.Message)
    if ([string]::IsNullOrWhiteSpace($message)) {
        throw 'The finding message is empty.'
    }

    $evidence = $null
    if ($propertyNames -contains 'Evidence' -and $null -ne $payload.Evidence) {
        $evidence = ConvertTo-WdtSingleLineText -Text ([string]$payload.Evidence)
    }

    return New-WdtFindingObject -Module '' -Severity $severity -Code $code -Message $message -Evidence $evidence
}

function Resolve-WdtFilesystemPath {
    param([Parameter(Mandatory = $true)][string]$Path)

    $provider = $null
    $drive = $null
    $resolvedPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path, [ref]$provider, [ref]$drive)
    if ($provider.Name -ne 'FileSystem') { throw 'OutputDirectory must use the filesystem provider.' }
    return $resolvedPath
}

function Get-WdtAvailablePercent {
    param([Nullable[double]]$Available, [Nullable[double]]$Total)

    if ($null -eq $Available -or $null -eq $Total -or $Total -le 0 -or $Available -lt 0 -or $Available -gt $Total) {
        return $null
    }
    return ($Available / $Total) * 100
}

function Resolve-WdtDiagnosticResult {
    param(
        [Parameter(Mandatory = $true)]$Result,
        [AllowEmptyString()][string]$FindingNonce = $env:WDT_FINDING_NONCE
    )

    $cleanOutputLines = New-Object System.Collections.Generic.List[string]
    $findings = New-Object System.Collections.Generic.List[object]

    $limit = $null
    $prefix = '@@WDT_COVERAGE@@' + $FindingNonce + ':'
    foreach ($line in @($Result.OutputLines)) {
        if ($FindingNonce -and $line -ceq ($prefix + 'Unavailable')) {
            $limit = 'Unavailable'
            continue
        }
        if ($FindingNonce -and $line -ceq ($prefix + 'Partial')) {
            if (-not $limit) { $limit = 'Partial' }
            continue
        }
        if (-not (Test-WdtFindingLine -Line $line -FindingNonce $FindingNonce)) {
            $cleanOutputLines.Add([string]$line)
            continue
        }

        try {
            $finding = ConvertFrom-WdtFindingLine -Line $line -FindingNonce $FindingNonce
            $findings.Add((New-WdtFindingObject -Module $Result.Title -Severity $finding.Severity -Code $finding.Code -Message $finding.Message -Evidence $finding.Evidence))
        }
        catch {
            $findings.Add((New-WdtFindingObject -Module $Result.Title -Severity 'ERROR' -Code 'FINDING_PROTOCOL_INVALID' -Message 'The diagnostic emitted an invalid finding marker.' -Evidence $_.Exception.Message))
        }
    }

    if ($Result.ExitCode -ne 0) {
        $findings.Add((New-WdtFindingObject -Module $Result.Title -Severity 'ERROR' -Code 'MODULE_EXECUTION_FAILED' -Message 'The diagnostic completed with a non-zero exit code.' -Evidence ('ExitCode={0}' -f $Result.ExitCode)))
    }
    elseif ($Result.PSObject.Properties['OutputComplete'] -and -not $Result.OutputComplete -and -not ($findings.Severity -contains 'ERROR')) {
        $findings.Add((New-WdtFindingObject -Module $Result.Title -Severity 'WARN' -Code 'MODULE_OUTPUT_INCOMPLETE' -Message 'The diagnostic exited successfully, but some output could not be captured.'))
    }

    if ($findings.Count -eq 0) {
        $findings.Add((New-WdtFindingObject -Module $Result.Title -Severity 'OK' -Code 'MODULE_OK' -Message 'No findings.'))
    }

    if ($Result.DataStatus -eq 'Unavailable' -or ($Result.DataStatus -eq 'Partial' -and -not $limit)) {
        $limit = $Result.DataStatus
    }
    $Result | Add-Member -MemberType NoteProperty -Name SourceLimitation -Value $limit -Force
    $Result.OutputLines = @($cleanOutputLines.ToArray())
    if ($Result.PSObject.Properties.Name -contains 'Findings') {
        $Result.Findings = @($findings.ToArray())
    }
    else {
        $Result | Add-Member -MemberType NoteProperty -Name Findings -Value @($findings.ToArray())
    }

    return $Result
}

function Get-WdtFindingsSummary {
    param([Parameter(Mandatory = $true)][object[]]$Results)

    $items = New-Object System.Collections.Generic.List[object]
    $seen = @{}

    foreach ($result in @($Results)) {
        foreach ($finding in @($result.Findings)) {
            $key = '{0}{5}{1}{5}{2}{5}{3}{5}{4}' -f $finding.Module, $finding.Severity, $finding.Code, $finding.Message, $finding.Evidence, [char]0
            if ($seen.ContainsKey($key)) {
                continue
            }

            $seen[$key] = $true
            $items.Add($finding)
        }
    }

    $errors = @($items | Where-Object { $_.Severity -eq 'ERROR' })
    $warnings = @($items | Where-Object { $_.Severity -eq 'WARN' })
    $okItems = @($items | Where-Object { $_.Severity -eq 'OK' })
    $overallStatus = if ($errors.Count -gt 0) {
        'ERROR'
    }
    elseif ($warnings.Count -gt 0) {
        'WARN'
    }
    else {
        'OK'
    }

    return [pscustomobject][ordered]@{
        OverallStatus = $overallStatus
        SourceLimits  = @($Results | Where-Object { $_.SourceLimitation } | ForEach-Object {
            '{0}={1}' -f $_.Title, $_.SourceLimitation
        })
        ErrorCount    = $errors.Count
        WarningCount  = $warnings.Count
        OkModuleCount = $okItems.Count
        Items         = @($errors + $warnings + $okItems)
    }
}
