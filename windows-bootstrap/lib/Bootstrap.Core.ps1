#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function ConvertTo-BootstrapJsonText($Value) {
    $json = $Value | ConvertTo-Json -Depth 20
    # Windows PowerShell 5.1 rejects JSON strings containing an escaped ANSI
    # escape character. External output is sanitized before this point, but keep
    # the serializer defensive for data supplied by providers or child tools.
    return [regex]::Replace($json, '\\u001b', '')
}

function Read-BootstrapJson([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $encoding = New-Object Text.UTF8Encoding($false, $true)
    $text = [IO.File]::ReadAllText($Path, $encoding)
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    return ($text | ConvertFrom-Json -ErrorAction Stop)
}

function ConvertTo-BootstrapSafeText([string]$Text) {
    if ($null -eq $Text) { return '' }
    $ansiPattern = [string][char]27 + '\[[0-?]*[ -/]*[@-~]'
    $clean = [regex]::Replace([string]$Text, $ansiPattern, '')
    $clean = [regex]::Replace($clean, '\\u001b', '')
    $builder = New-Object Text.StringBuilder
    foreach ($character in $clean.ToCharArray()) {
        $code = [int][char]$character
        if ($code -eq 9 -or $code -eq 10 -or $code -eq 13 -or ($code -ge 32 -and $code -ne 127)) {
            [void]$builder.Append($character)
        }
    }
    return $builder.ToString()
}

function Get-BootstrapRegistryValueSnapshot([string]$Path, [string]$Name) {
    if ([string]::IsNullOrWhiteSpace($Path) -or [string]::IsNullOrWhiteSpace($Name)) {
        return [pscustomobject]@{ Exists = $false; Value = $null }
    }
    try {
        $properties = Get-ItemProperty -Path $Path -ErrorAction Stop
        $property = $properties.PSObject.Properties[$Name]
        if ($null -eq $property) { return [pscustomobject]@{ Exists = $false; Value = $null } }
        return [pscustomobject]@{ Exists = $true; Value = $property.Value }
    } catch {
        if (-not (Test-Path -LiteralPath $Path -ErrorAction SilentlyContinue)) {
            return [pscustomobject]@{ Exists = $false; Value = $null }
        }
        throw
    }
}

function Get-BootstrapRegistryValue([string]$Path, [string]$Name) {
    $snapshot = Get-BootstrapRegistryValueSnapshot $Path $Name
    if (-not $snapshot.Exists) { return $null }
    return $snapshot.Value
}

function Get-BootstrapObjectProperty($Object, [string]$Name) {
    if ($null -eq $Object -or [string]::IsNullOrWhiteSpace($Name)) { return $null }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $null
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Get-BootstrapObjectPropertyRecord($Object, [string]$Name) {
    $record = [ordered]@{ exists = $false; value = $null }
    if ($null -eq $Object -or [string]::IsNullOrWhiteSpace($Name)) { return [pscustomobject]$record }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) {
            $record.exists = $true
            $record.value = $Object[$Name]
        }
        return [pscustomobject]$record
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -ne $property) {
        $record.exists = $true
        $record.value = $property.Value
    }
    return [pscustomobject]$record
}

function Set-BootstrapObjectProperty($Object, [string]$Name, $Value) {
    if ($null -eq $Object -or [string]::IsNullOrWhiteSpace($Name)) { throw 'Bootstrap object property target is invalid' }
    if ($Object -is [System.Collections.IDictionary]) {
        $Object[$Name] = $Value
        return
    }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) {
        $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value
    } else {
        $property.Value = $Value
    }
}

function ConvertTo-BootstrapUtcDateTime($Value) {
    if ($null -eq $Value) { throw 'Bootstrap timestamp is missing' }
    if ($Value -is [DateTimeOffset]) { return $Value.UtcDateTime }
    if ($Value -is [DateTime]) { return $Value.ToUniversalTime() }
    return ([DateTime]::Parse(
            [string]$Value,
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::RoundtripKind
        )).ToUniversalTime()
}

function ConvertTo-BootstrapSha256Hex([string]$Value, [string]$Description = 'Bootstrap SHA-256') {
    if ([string]::IsNullOrWhiteSpace($Value) -or $Value -notmatch '^[0-9a-fA-F]{64}$') {
        throw "$Description must be a 64-character hexadecimal SHA-256 value"
    }
    return $Value.ToLowerInvariant()
}

function Assert-BootstrapJsonObject($Object, [string]$Description) {
    if ($null -eq $Object -or $Object -is [string] -or $Object -is [ValueType] -or
        (($Object -is [System.Collections.IEnumerable]) -and -not ($Object -is [System.Collections.IDictionary]))) {
        throw "$Description must be a JSON object"
    }
    return $Object
}

function Get-BootstrapJsonObjectArray($Object, [string]$Name, [string]$Description) {
    $property = Get-BootstrapObjectPropertyRecord $Object $Name
    if (-not $property.exists) { throw "$Description must be a JSON array" }
    $value = $property.value
    if ($null -eq $value -or $value -is [string] -or $value -is [System.Collections.IDictionary] -or
        -not ($value -is [System.Collections.IEnumerable])) {
        throw "$Description must be a JSON array"
    }
    # Deliberately enumerate here. Every caller captures through @(...), which
    # preserves both an empty JSON array and a one-element JSON array on PS 5.1.
    return $value
}

function Assert-BootstrapRequiredString($Value, [string]$Description, [int]$MaximumLength = 256) {
    if ($Value -isnot [string] -or [string]::IsNullOrWhiteSpace([string]$Value)) {
        throw "$Description must be a non-empty string"
    }
    $text = [string]$Value
    if ($text.Length -gt $MaximumLength -or $text -match '[\x00-\x1f\x7f]') {
        throw "$Description has an unsafe length or control character"
    }
    return $text
}

function ConvertTo-BootstrapBoundedInteger($Value, [string]$Description, [int]$Minimum, [int]$Maximum) {
    if ($Value -isnot [sbyte] -and $Value -isnot [byte] -and $Value -isnot [int16] -and
        $Value -isnot [uint16] -and $Value -isnot [int32] -and $Value -isnot [uint32] -and
        $Value -isnot [int64]) {
        throw "$Description must be an integer"
    }
    try { $number = [int64]$Value } catch { throw "$Description must be an integer" }
    if ($number -lt $Minimum -or $number -gt $Maximum) {
        throw "$Description must be between $Minimum and $Maximum"
    }
    return [int]$number
}

function Assert-BootstrapJsonBoolean($Value, [string]$Description) {
    if ($Value -isnot [bool]) { throw "$Description must be a Boolean" }
    return [bool]$Value
}

function Skip-BootstrapJsonDuplicateScanWhitespace([string]$Text, $Cursor) {
    while ($Cursor.Index -lt $Text.Length) {
        $code = [int][char]$Text[$Cursor.Index]
        if ($code -notin @(9, 10, 13, 32)) { break }
        $Cursor.Index++
    }
}

function Read-BootstrapJsonDuplicateScanString([string]$Text, $Cursor, [string]$Description) {
    if ($Cursor.Index -ge $Text.Length -or [int][char]$Text[$Cursor.Index] -ne 34) {
        throw "$Description has an invalid JSON object field"
    }
    $Cursor.Index++
    $builder = New-Object Text.StringBuilder
    while ($Cursor.Index -lt $Text.Length) {
        $character = $Text[$Cursor.Index]
        $Cursor.Index++
        $code = [int][char]$character
        if ($code -eq 34) { return $builder.ToString() }
        if ($code -lt 32) { throw "$Description has an invalid control character in a JSON string" }
        if ($code -ne 92) {
            [void]$builder.Append($character)
            continue
        }
        if ($Cursor.Index -ge $Text.Length) { throw "$Description has an unterminated JSON escape" }
        $escapeCode = [int][char]$Text[$Cursor.Index]
        $Cursor.Index++
        switch ($escapeCode) {
            34 { [void]$builder.Append([char]34); break }
            47 { [void]$builder.Append([char]47); break }
            92 { [void]$builder.Append([char]92); break }
            98 { [void]$builder.Append([char]8); break }
            102 { [void]$builder.Append([char]12); break }
            110 { [void]$builder.Append([char]10); break }
            114 { [void]$builder.Append([char]13); break }
            116 { [void]$builder.Append([char]9); break }
            117 {
                if ($Cursor.Index + 4 -gt $Text.Length) { throw "$Description has an incomplete JSON Unicode escape" }
                $hex = $Text.Substring($Cursor.Index, 4)
                if ($hex -notmatch '^[0-9A-Fa-f]{4}$') { throw "$Description has an invalid JSON Unicode escape" }
                [void]$builder.Append([char]([Convert]::ToInt32($hex, 16)))
                $Cursor.Index += 4
                break
            }
            default { throw "$Description has an invalid JSON escape" }
        }
    }
    throw "$Description has an unterminated JSON string"
}

function Read-BootstrapJsonDuplicateScanValue([string]$Text, $Cursor, [string]$Description, [int]$Depth) {
    if ($Depth -gt 64) { throw "$Description exceeds the maximum JSON nesting depth" }
    Skip-BootstrapJsonDuplicateScanWhitespace $Text $Cursor
    if ($Cursor.Index -ge $Text.Length) { throw "$Description has an incomplete JSON value" }
    $code = [int][char]$Text[$Cursor.Index]
    if ($code -eq 123) {
        Read-BootstrapJsonDuplicateScanObject $Text $Cursor $Description ($Depth + 1)
        return
    }
    if ($code -eq 91) {
        Read-BootstrapJsonDuplicateScanArray $Text $Cursor $Description ($Depth + 1)
        return
    }
    if ($code -eq 34) {
        [void](Read-BootstrapJsonDuplicateScanString $Text $Cursor $Description)
        return
    }
    $start = $Cursor.Index
    while ($Cursor.Index -lt $Text.Length) {
        $current = [int][char]$Text[$Cursor.Index]
        if ($current -in @(9, 10, 13, 32, 44, 93, 125)) { break }
        $Cursor.Index++
    }
    if ($Cursor.Index -eq $start) { throw "$Description has an invalid JSON value" }
}

function Read-BootstrapJsonDuplicateScanObject([string]$Text, $Cursor, [string]$Description, [int]$Depth) {
    if ($Cursor.Index -ge $Text.Length -or [int][char]$Text[$Cursor.Index] -ne 123) {
        throw "$Description has an invalid JSON object"
    }
    $Cursor.Index++
    Skip-BootstrapJsonDuplicateScanWhitespace $Text $Cursor
    if ($Cursor.Index -lt $Text.Length -and [int][char]$Text[$Cursor.Index] -eq 125) {
        $Cursor.Index++
        return
    }
    $fields = New-Object -TypeName 'System.Collections.Generic.HashSet[string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
    while ($true) {
        Skip-BootstrapJsonDuplicateScanWhitespace $Text $Cursor
        $field = Read-BootstrapJsonDuplicateScanString $Text $Cursor $Description
        if (-not $fields.Add($field)) { throw "$Description has a duplicate JSON field: $field" }
        Skip-BootstrapJsonDuplicateScanWhitespace $Text $Cursor
        if ($Cursor.Index -ge $Text.Length -or [int][char]$Text[$Cursor.Index] -ne 58) {
            throw "$Description has an invalid JSON object field separator"
        }
        $Cursor.Index++
        Read-BootstrapJsonDuplicateScanValue $Text $Cursor $Description $Depth
        Skip-BootstrapJsonDuplicateScanWhitespace $Text $Cursor
        if ($Cursor.Index -ge $Text.Length) { throw "$Description has an unterminated JSON object" }
        $separator = [int][char]$Text[$Cursor.Index]
        if ($separator -eq 125) {
            $Cursor.Index++
            return
        }
        if ($separator -ne 44) { throw "$Description has an invalid JSON object separator" }
        $Cursor.Index++
    }
}

function Read-BootstrapJsonDuplicateScanArray([string]$Text, $Cursor, [string]$Description, [int]$Depth) {
    if ($Cursor.Index -ge $Text.Length -or [int][char]$Text[$Cursor.Index] -ne 91) {
        throw "$Description has an invalid JSON array"
    }
    $Cursor.Index++
    Skip-BootstrapJsonDuplicateScanWhitespace $Text $Cursor
    if ($Cursor.Index -lt $Text.Length -and [int][char]$Text[$Cursor.Index] -eq 93) {
        $Cursor.Index++
        return
    }
    while ($true) {
        Read-BootstrapJsonDuplicateScanValue $Text $Cursor $Description $Depth
        Skip-BootstrapJsonDuplicateScanWhitespace $Text $Cursor
        if ($Cursor.Index -ge $Text.Length) { throw "$Description has an unterminated JSON array" }
        $separator = [int][char]$Text[$Cursor.Index]
        if ($separator -eq 93) {
            $Cursor.Index++
            return
        }
        if ($separator -ne 44) { throw "$Description has an invalid JSON array separator" }
        $Cursor.Index++
    }
}

function Assert-BootstrapJsonHasNoDuplicateObjectFields([string]$Text, [string]$Description) {
    if ($null -eq $Text) { throw "$Description is empty" }
    $cursor = [pscustomobject]@{ Index = 0 }
    Read-BootstrapJsonDuplicateScanValue $Text $cursor $Description 0
    Skip-BootstrapJsonDuplicateScanWhitespace $Text $cursor
    if ($cursor.Index -ne $Text.Length) { throw "$Description has trailing JSON content" }
}

function Write-BootstrapJson([string]$Path, $Value) {
    $parent = Split-Path -Parent ([IO.Path]::GetFullPath($Path))
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $temporary = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    $encoding = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($temporary, (ConvertTo-BootstrapJsonText $Value), $encoding)
    try {
        if (Test-Path -LiteralPath $Path -PathType Leaf) {
            Move-Item -LiteralPath $temporary -Destination $Path -Force -ErrorAction Stop
        } else {
            Move-Item -LiteralPath $temporary -Destination $Path -ErrorAction Stop
        }
    } catch {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue }
        throw
    }
}

function Write-BootstrapTextAtomic([string]$Path, [string]$Text) {
    $parent = Split-Path -Parent ([IO.Path]::GetFullPath($Path))
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $temporary = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    $encoding = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($temporary, $Text, $encoding)
    try {
        Move-Item -LiteralPath $temporary -Destination $Path -Force -ErrorAction Stop
    } catch {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue }
        throw
    }
}

function Get-BootstrapDefaultStateRoot {
    if (-not [string]::IsNullOrWhiteSpace($env:ProgramData)) {
        return Join-Path $env:ProgramData 'WindowsBootstrap'
    }
    $temporary = if ([string]::IsNullOrWhiteSpace($env:TEMP)) { [IO.Path]::GetTempPath() } else { $env:TEMP }
    return Join-Path $temporary 'WindowsBootstrap'
}

function Get-BootstrapScriptRoot {
    # Library lives in <repo>\windows-bootstrap\lib; return repository root.
    return (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
}

function Get-BootstrapRoot([string]$RepositoryRoot) {
    return Join-Path $RepositoryRoot 'windows-bootstrap'
}

function Test-BootstrapRunId([string]$RunId) {
    return -not [string]::IsNullOrWhiteSpace($RunId) -and $RunId -match '^[0-9a-fA-F]{32}$'
}

function Assert-BootstrapPlainPath([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'Bootstrap path is empty' }
    try { $full = [IO.Path]::GetFullPath($Path) } catch { throw "Invalid bootstrap path: $Path" }
    $cursor = $full
    while (-not [string]::IsNullOrWhiteSpace($cursor)) {
        $item = $null
        try { $item = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop } catch {
            if ([string]$_.CategoryInfo.Category -ne 'ObjectNotFound') {
                throw "Cannot inspect bootstrap path safely: $cursor ($($_.Exception.Message))"
            }
        }
        if ($null -ne $item -and (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)) {
            throw "Unsafe reparse path: $cursor"
        }
        $parent = [IO.Path]::GetDirectoryName($cursor)
        if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $cursor) { break }
        $cursor = $parent
    }
    return $full
}

function Ensure-BootstrapPlainDirectory([string]$Path) {
    $full = Assert-BootstrapPlainPath $Path
    if (Test-Path -LiteralPath $full) {
        if (-not (Test-Path -LiteralPath $full -PathType Container)) { throw "Bootstrap path is not a directory: $full" }
    } else {
        [IO.Directory]::CreateDirectory($full) | Out-Null
    }
    $full = Assert-BootstrapPlainPath $full
    if (-not (Test-Path -LiteralPath $full -PathType Container)) { throw "Bootstrap directory creation failed: $full" }
    return $full
}

function Assert-BootstrapPlainExistingFile([string]$Path, [string]$Purpose = 'Bootstrap file') {
    $full = Assert-BootstrapPlainPath $Path
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw "$Purpose is missing or is not a plain file: $full" }
    $item = Get-Item -LiteralPath $full -Force -ErrorAction Stop
    if ($item.PSIsContainer -or (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0)) {
        throw "$Purpose is not a plain file: $full"
    }
    return $full
}

function Test-BootstrapSafeRelativePath([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    $normalized = $Path -replace '/', '\'
    if ($normalized -match '(^\\|^[A-Za-z]:|[<>:"|?*\x00-\x1f]|(^|\\)\.\.?(\\|$))') { return $false }
    foreach ($segment in @($normalized -split '\\')) {
        if ([string]::IsNullOrWhiteSpace($segment) -or $segment -match '[. ]$' -or
            $segment -match '(?i)^(con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\..*)?$') {
            return $false
        }
    }
    return $true
}

function Get-BootstrapCurrentUserSid {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    if ($null -eq $identity -or $null -eq $identity.User -or [string]::IsNullOrWhiteSpace([string]$identity.User.Value)) {
        throw 'Current Windows user SID is unavailable'
    }
    return [string]$identity.User.Value
}

function Get-BootstrapUserPhaseStateRoot([string]$RunId, [string]$LocalAppData = '') {
    if (-not (Test-BootstrapRunId $RunId)) { throw "Invalid user-phase run ID: $RunId" }
    if ([string]::IsNullOrWhiteSpace($LocalAppData)) { $LocalAppData = $env:LOCALAPPDATA }
    if ([string]::IsNullOrWhiteSpace($LocalAppData)) { throw 'LOCALAPPDATA is required for the user bootstrap phase' }
    $base = Assert-BootstrapPlainPath $LocalAppData
    return Assert-BootstrapPlainPath (Join-Path (Join-Path (Join-Path $base 'WindowsBootstrap') 'UserPhase') $RunId.ToLowerInvariant())
}

function Get-BootstrapUserPhaseHandoffPath([string]$RunId, [string]$LocalAppData = '') {
    return Join-Path (Get-BootstrapUserPhaseStateRoot $RunId $LocalAppData) 'handoff.json'
}

function Get-BootstrapItemExecutionContext($Item) {
    $value = [string](Get-BootstrapObjectProperty $Item 'executionContext')
    if ([string]::IsNullOrWhiteSpace($value)) { return 'elevated' }
    return $value
}

function Get-BootstrapUserPhaseItems($Items) {
    return @($Items | Where-Object { (Get-BootstrapItemExecutionContext $_) -eq 'user' })
}

function Test-BootstrapWinGetUserScope([string[]]$InstallArguments) {
    $arguments = @($InstallArguments)
    $hasScope = $false
    for ($index = 0; $index -lt $arguments.Count; $index++) {
        if ([string]$arguments[$index] -ine '--scope') { continue }
        $hasScope = $true
        if ($index + 1 -ge $arguments.Count -or [string]$arguments[$index + 1] -ine 'user') { return $false }
    }
    return $hasScope
}

function Get-BootstrapPathAccessControl([string]$Path, [System.Security.AccessControl.AccessControlSections]$Sections) {
    $full = Assert-BootstrapPlainPath $Path
    $item = Get-Item -LiteralPath $full -Force -ErrorAction Stop
    try {
        # Windows PowerShell exposes these as instance methods. PowerShell 7
        # exposes them through FileSystemAclExtensions instead.
        if ($item -is [IO.DirectoryInfo]) {
            if ($null -ne $item.PSObject.Methods['GetAccessControl']) { return $item.GetAccessControl($Sections) }
            return [IO.FileSystemAclExtensions]::GetAccessControl([IO.DirectoryInfo]$item, $Sections)
        }
        if ($item -is [IO.FileInfo]) {
            if ($null -ne $item.PSObject.Methods['GetAccessControl']) { return $item.GetAccessControl($Sections) }
            return [IO.FileSystemAclExtensions]::GetAccessControl([IO.FileInfo]$item, $Sections)
        }
        throw "Bootstrap path is neither file nor directory: $full"
    } catch {
        throw "Cannot read bootstrap owner/DACL: $full ($($_.Exception.Message))"
    }
}

function Set-BootstrapPathAccessControl([string]$Path, $AccessControl) {
    $full = Assert-BootstrapPlainPath $Path
    $item = Get-Item -LiteralPath $full -Force -ErrorAction Stop
    try {
        if ($item -is [IO.DirectoryInfo]) {
            if ($null -ne $item.PSObject.Methods['SetAccessControl']) { $item.SetAccessControl($AccessControl); return }
            [IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]$item, [System.Security.AccessControl.DirectorySecurity]$AccessControl)
            return
        }
        if ($item -is [IO.FileInfo]) {
            if ($null -ne $item.PSObject.Methods['SetAccessControl']) { $item.SetAccessControl($AccessControl); return }
            [IO.FileSystemAclExtensions]::SetAccessControl([IO.FileInfo]$item, [System.Security.AccessControl.FileSecurity]$AccessControl)
            return
        }
        throw "Bootstrap path is neither file nor directory: $full"
    } catch {
        throw "Cannot set bootstrap DACL: $full ($($_.Exception.Message))"
    }
}

function Get-BootstrapPathOwnerSid([string]$Path) {
    $sections = [System.Security.AccessControl.AccessControlSections]::Owner
    $acl = Get-BootstrapPathAccessControl $Path $sections
    $owner = $acl.GetOwner([System.Security.Principal.SecurityIdentifier])
    if ($null -eq $owner -or [string]::IsNullOrWhiteSpace([string]$owner.Value)) {
        throw "Owner is unavailable for bootstrap path: $Path"
    }
    return [string]$owner.Value
}

function Test-BootstrapUserPhasePathSecurity([string]$Path, [string]$OwnerSid, [switch]$RequireProtectedDacl) {
    try {
        if ([string]::IsNullOrWhiteSpace($OwnerSid)) { return $false }
        $fullPath = Assert-BootstrapPlainPath $Path
        $sections = [System.Security.AccessControl.AccessControlSections]::Owner -bor [System.Security.AccessControl.AccessControlSections]::Access
        $acl = Get-BootstrapPathAccessControl $fullPath $sections
        $sidType = [System.Security.Principal.SecurityIdentifier]
        $owner = $acl.GetOwner($sidType)
        if ($null -eq $owner -or [string]$owner.Value -cne $OwnerSid) { return $false }
        if ($RequireProtectedDacl -and -not [bool]$acl.AreAccessRulesProtected) { return $false }
        $rules = @($acl.GetAccessRules($true, $true, $sidType))
        if ($rules.Count -eq 0) { return $false }
        $allowedSids = @($OwnerSid, 'S-1-5-18')
        $requiredSids = @{}
        $fullControl = [long][System.Security.AccessControl.FileSystemRights]::FullControl
        foreach ($rule in $rules) {
            $sid = [string]$rule.IdentityReference.Value
            if ($sid -notin $allowedSids) { return $false }
            if ($rule.AccessControlType -ne [System.Security.AccessControl.AccessControlType]::Allow) { return $false }
            if (([long]$rule.FileSystemRights -band $fullControl) -ne $fullControl) { return $false }
            $requiredSids[$sid] = $true
        }
        return $requiredSids.ContainsKey($OwnerSid) -and $requiredSids.ContainsKey('S-1-5-18')
    } catch {
        return $false
    }
}

function Protect-BootstrapUserPhasePath([string]$Path, [string]$OwnerSid, [switch]$Directory) {
    $fullPath = Assert-BootstrapPlainPath $Path
    $expectedType = if ($Directory) { 'directory' } else { 'file' }
    $exists = if ($Directory) {
        Test-Path -LiteralPath $fullPath -PathType Container
    } else {
        Test-Path -LiteralPath $fullPath -PathType Leaf
    }
    if (-not $exists) { throw "User phase $expectedType is missing: $fullPath" }
    # Medium-integrity user phase has no SeSecurityPrivilege. Request only the
    # owner and DACL sections; full descriptors can require SACL access.
    $sections = [System.Security.AccessControl.AccessControlSections]::Owner -bor [System.Security.AccessControl.AccessControlSections]::Access
    $acl = Get-BootstrapPathAccessControl $fullPath $sections
    $owner = $acl.GetOwner([System.Security.Principal.SecurityIdentifier])
    if ($null -eq $owner -or [string]$owner.Value -cne $OwnerSid) {
        throw "User phase $expectedType owner does not match current user: $fullPath"
    }
    $acl.SetAccessRuleProtection($true, $false)
    $sidType = [System.Security.Principal.SecurityIdentifier]
    foreach ($rule in @($acl.GetAccessRules($true, $true, $sidType))) {
        [void]$acl.RemoveAccessRuleAll($rule)
    }
    $inheritance = if ($Directory) {
        [System.Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [System.Security.AccessControl.InheritanceFlags]::ObjectInherit
    } else {
        [System.Security.AccessControl.InheritanceFlags]::None
    }
    $propagation = [System.Security.AccessControl.PropagationFlags]::None
    $allow = [System.Security.AccessControl.AccessControlType]::Allow
    $fullControl = [System.Security.AccessControl.FileSystemRights]::FullControl
    foreach ($sid in @($OwnerSid, 'S-1-5-18')) {
        $identity = New-Object -TypeName System.Security.Principal.SecurityIdentifier -ArgumentList $sid
        $rule = New-Object -TypeName System.Security.AccessControl.FileSystemAccessRule -ArgumentList @($identity, $fullControl, $inheritance, $propagation, $allow)
        [void]$acl.AddAccessRule($rule)
    }
    Set-BootstrapPathAccessControl $fullPath $acl
    if (-not (Test-BootstrapUserPhasePathSecurity $fullPath $OwnerSid -RequireProtectedDacl)) {
        throw "User phase $expectedType DACL does not match the required owner/SYSTEM policy: $fullPath"
    }
    return $fullPath
}

function Protect-BootstrapUserPhaseRoot([string]$Path, [string]$OwnerSid) {
    return Protect-BootstrapUserPhasePath $Path $OwnerSid -Directory
}

function Protect-BootstrapUserPhaseHandoff([string]$Path, [string]$OwnerSid) {
    return Protect-BootstrapUserPhasePath $Path $OwnerSid
}

function Get-BootstrapCanonicalObjectPropertyNames($Object, [string]$Description) {
    $names = @()
    if ($Object -is [System.Collections.IDictionary]) {
        $names = @($Object.Keys | ForEach-Object { [string]$_ })
    } else {
        $names = @($Object.PSObject.Properties | ForEach-Object { [string]$_.Name })
    }
    if ($names.Count -ne @($names | Select-Object -Unique).Count) { throw "$Description has duplicate property names" }
    $ordered = [string[]]$names
    [Array]::Sort($ordered, [StringComparer]::Ordinal)
    return @($ordered)
}

function ConvertTo-BootstrapCanonicalJsonString([string]$Value) {
    $builder = New-Object Text.StringBuilder
    [void]$builder.Append('"')
    foreach ($character in $Value.ToCharArray()) {
        $code = [int][char]$character
        switch ($code) {
            8 { [void]$builder.Append('\b'); break }
            9 { [void]$builder.Append('\t'); break }
            10 { [void]$builder.Append('\n'); break }
            12 { [void]$builder.Append('\f'); break }
            13 { [void]$builder.Append('\r'); break }
            34 { [void]$builder.Append('\"'); break }
            92 { [void]$builder.Append('\\'); break }
            default {
                if ($code -lt 32 -or $code -gt 126) {
                    [void]$builder.Append(('\u{0:x4}' -f $code))
                } else {
                    [void]$builder.Append($character)
                }
            }
        }
    }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function ConvertTo-BootstrapCanonicalJsonText($Value) {
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [string] -or $Value -is [char]) { return ConvertTo-BootstrapCanonicalJsonString ([string]$Value) }
    if ($Value -is [bool]) {
        if ([bool]$Value) { return 'true' }
        return 'false'
    }
    if ($Value -is [DateTime]) { return ConvertTo-BootstrapCanonicalJsonString ($Value.ToUniversalTime().ToString('o', [Globalization.CultureInfo]::InvariantCulture)) }
    if ($Value -is [DateTimeOffset]) { return ConvertTo-BootstrapCanonicalJsonString ($Value.ToUniversalTime().ToString('o', [Globalization.CultureInfo]::InvariantCulture)) }
    if ($Value -is [ValueType]) {
        if ($Value -is [double] -or $Value -is [single]) {
            if ([double]::IsNaN([double]$Value) -or [double]::IsInfinity([double]$Value)) { throw 'Bootstrap canonical JSON cannot encode non-finite numbers' }
        }
        return [Convert]::ToString($Value, [Globalization.CultureInfo]::InvariantCulture)
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $entries = @()
        foreach ($name in @(Get-BootstrapCanonicalObjectPropertyNames $Value 'Bootstrap canonical JSON object')) {
            $property = Get-BootstrapObjectPropertyRecord $Value $name
            $entries += ((ConvertTo-BootstrapCanonicalJsonString $name) + ':' + (ConvertTo-BootstrapCanonicalJsonText $property.value))
        }
        return '{' + ($entries -join ',') + '}'
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        $entries = @()
        foreach ($entry in $Value) { $entries += (ConvertTo-BootstrapCanonicalJsonText $entry) }
        return '[' + ($entries -join ',') + ']'
    }
    $entries = @()
    foreach ($name in @(Get-BootstrapCanonicalObjectPropertyNames $Value 'Bootstrap canonical JSON object')) {
        $property = Get-BootstrapObjectPropertyRecord $Value $name
        $entries += ((ConvertTo-BootstrapCanonicalJsonString $name) + ':' + (ConvertTo-BootstrapCanonicalJsonText $property.value))
    }
    return '{' + ($entries -join ',') + '}'
}

function ConvertTo-BootstrapCanonicalJsonValue($Value) {
    # Retained for callers that need a sorted object value. Hashing uses the
    # explicit serializer above so PS 5.1 and PS 7 do not choose formatting.
    if ($null -eq $Value -or $Value -is [string] -or $Value -is [ValueType]) { return $Value }
    if ($Value -is [System.Collections.IDictionary]) {
        $record = [ordered]@{}
        foreach ($name in @(Get-BootstrapCanonicalObjectPropertyNames $Value 'Bootstrap canonical JSON object')) {
            $property = Get-BootstrapObjectPropertyRecord $Value $name
            $record[$name] = ConvertTo-BootstrapCanonicalJsonValue $property.value
        }
        return [pscustomobject]$record
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        $values = @()
        foreach ($entry in $Value) { $values += ,(ConvertTo-BootstrapCanonicalJsonValue $entry) }
        return ,$values
    }
    $record = [ordered]@{}
    foreach ($name in @(Get-BootstrapCanonicalObjectPropertyNames $Value 'Bootstrap canonical JSON object')) {
        $property = Get-BootstrapObjectPropertyRecord $Value $name
        $record[$name] = ConvertTo-BootstrapCanonicalJsonValue $property.value
    }
    return [pscustomobject]$record
}

function Get-BootstrapUserPhaseManifestFingerprint($Items) {
    # This is carried by the user-phase handoff, but covers every selected
    # manifest item. The elevated child must reject a changed machine phase.
    $payload = [ordered]@{ format = 1; selectedItems = @($Items) }
    $bytes = [Text.Encoding]::UTF8.GetBytes((ConvertTo-BootstrapCanonicalJsonText $payload))
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return (([BitConverter]::ToString($sha.ComputeHash($bytes))) -replace '-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Test-BootstrapUserPhaseHandoffData($Handoff, [string]$RunId, [string]$OwnerSid, $Items, [string]$ExpectedProfile = '', [string]$ExpectedPackagePlanHash = '') {
    $invalid = {
        param([string]$Reason)
        return [pscustomobject]@{ valid = $false; reason = $Reason; results = @(); host = $null }
    }
    if (-not (Test-BootstrapRunId $RunId)) { return & $invalid 'requested run ID is invalid' }
    if ($null -eq $Handoff) { return & $invalid 'handoff JSON is missing' }
    if ([int](Get-BootstrapObjectProperty $Handoff 'format') -ne 1) { return & $invalid 'handoff format is unsupported' }
    if ([string](Get-BootstrapObjectProperty $Handoff 'kind') -cne 'windows-bootstrap-user-phase') { return & $invalid 'handoff kind is unsupported' }
    if ([string](Get-BootstrapObjectProperty $Handoff 'runId') -cne $RunId) { return & $invalid 'handoff run ID does not match' }
    if ([string](Get-BootstrapObjectProperty $Handoff 'ownerSid') -cne $OwnerSid) { return & $invalid 'handoff owner SID does not match current user' }
    $handoffHost = Get-BootstrapObjectProperty $Handoff 'host'
    if ($null -eq $handoffHost) { return & $invalid 'handoff normal-user host metadata is missing' }
    if ([string](Get-BootstrapObjectProperty $handoffHost 'UserSid') -cne $OwnerSid) { return & $invalid 'handoff normal-user host SID does not match current user' }
    if ([bool](Get-BootstrapObjectProperty $handoffHost 'IsAdministrator')) { return & $invalid 'handoff normal-user host is elevated' }
    if ([int](Get-BootstrapObjectProperty $handoffHost 'SessionId') -lt 1) { return & $invalid 'handoff normal-user host has no interactive desktop session' }
    if ([string](Get-BootstrapObjectProperty $handoffHost 'IntegritySid') -cne 'S-1-16-8192') {
        return & $invalid 'handoff normal-user host does not have medium integrity'
    }
    $manifestFingerprint = [string](Get-BootstrapObjectProperty $Handoff 'manifestFingerprint')
    if ($manifestFingerprint -notmatch '^[0-9a-fA-F]{64}$') { return & $invalid 'handoff manifest fingerprint is invalid' }
    if ($manifestFingerprint -cne (Get-BootstrapUserPhaseManifestFingerprint $Items)) {
        return & $invalid 'handoff manifest fingerprint does not match current selected items'
    }
    if (-not [string]::IsNullOrWhiteSpace($ExpectedPackagePlanHash)) {
        try {
            $expectedPlanHash = ConvertTo-BootstrapSha256Hex $ExpectedPackagePlanHash 'Expected bootstrap package-plan hash'
            $handoffPlanHash = ConvertTo-BootstrapSha256Hex ([string](Get-BootstrapObjectProperty $Handoff 'packagePlanHash')) 'User-phase handoff package-plan hash'
            if ($handoffPlanHash -cne $expectedPlanHash) { return & $invalid 'handoff package-plan hash does not match current selected plan' }
        } catch { return & $invalid 'handoff package-plan hash is invalid' }
    }
    $handoffProfile = [string](Get-BootstrapObjectProperty $Handoff 'profile')
    if ($handoffProfile -notin @('Base', 'Core', 'Optional', 'All', 'Extension')) { return & $invalid 'handoff profile is invalid' }
    if (-not [string]::IsNullOrWhiteSpace($ExpectedProfile) -and $handoffProfile -cne $ExpectedProfile) {
        return & $invalid 'handoff profile does not match current run'
    }
    try {
        $createdAt = ConvertTo-BootstrapUtcDateTime (Get-BootstrapObjectProperty $Handoff 'createdAt')
        $age = [DateTime]::UtcNow - $createdAt
        if ($age.TotalHours -gt 24 -or $age.TotalMinutes -lt -5) { return & $invalid 'handoff is stale or has a future timestamp' }
    } catch { return & $invalid 'handoff timestamp is invalid' }
    $expected = @{}
    foreach ($item in @(Get-BootstrapUserPhaseItems $Items)) {
        $name = [string](Get-BootstrapObjectProperty $item 'name')
        if ([string]::IsNullOrWhiteSpace($name)) { return & $invalid 'manifest user-phase item has no name' }
        $expected[$name] = $item
    }
    $received = @((Get-BootstrapObjectProperty $Handoff 'results'))
    if ($received.Count -ne $expected.Count) { return & $invalid 'handoff result count does not match manifest user-phase items' }
    $seen = @{}
    $allowedStatuses = @('completed', 'failed', 'failed_cleaned', 'failed_uncleaned', 'skipped', 'manual_required', 'recovery_required')
    foreach ($result in $received) {
        $name = [string](Get-BootstrapObjectProperty $result 'name')
        if (-not $expected.ContainsKey($name)) { return & $invalid "handoff contains unexpected item: $name" }
        if ($seen.ContainsKey($name)) { return & $invalid "handoff contains duplicate item: $name" }
        $seen[$name] = $true
        $item = $expected[$name]
        if ([string](Get-BootstrapObjectProperty $result 'mode') -cne [string](Get-BootstrapObjectProperty $item 'mode')) {
            return & $invalid "handoff mode does not match manifest for: $name"
        }
        if ([string](Get-BootstrapObjectProperty $result 'executionContext') -cne 'user') {
            return & $invalid "handoff execution context is invalid for: $name"
        }
        if ([string](Get-BootstrapItemExecutionContext $item) -cne 'user') {
            return & $invalid "handoff item is not a user-context item: $name"
        }
        if ([string](Get-BootstrapObjectProperty $item 'mode') -eq 'winget' -and
            [string](Get-BootstrapObjectProperty $result 'wingetId') -cne [string](Get-BootstrapObjectProperty $item 'wingetId')) {
            return & $invalid "handoff WinGet ID does not match manifest for: $name"
        }
        $resultStatus = [string](Get-BootstrapObjectProperty $result 'status')
        if ($resultStatus -notin $allowedStatuses) {
            return & $invalid "handoff status is invalid for: $name"
        }
        if ([string](Get-BootstrapObjectProperty $item 'mode') -eq 'portable-handoff' -and $resultStatus -eq 'completed') {
            $details = Get-BootstrapObjectProperty $result 'details'
            foreach ($field in @('portableAppsRoot', 'userPhaseRoot', 'launcherSha256', 'coreExecutableSha256')) {
                if ([string]::IsNullOrWhiteSpace([string](Get-BootstrapObjectProperty $details $field))) {
                    return & $invalid "portable handoff completion has no ${field}: $name"
                }
            }
            foreach ($field in @('launcherSha256', 'coreExecutableSha256')) {
                if ([string](Get-BootstrapObjectProperty $details $field) -notmatch '^[0-9a-fA-F]{64}$') {
                    return & $invalid "portable handoff completion has an invalid ${field}: $name"
                }
            }
        }
    }
    return [pscustomobject]@{ valid = $true; reason = ''; results = $received; host = $handoffHost }
}

function New-BootstrapState([string]$StateRoot, [string]$RunId, [string]$SelectedProfile, [bool]$DryRun) {
    return [ordered]@{
        format = 1
        runId = $RunId
        startedAt = [DateTime]::UtcNow.ToString('o')
        finishedAt = $null
        stateRoot = $StateRoot
        profile = $SelectedProfile
        dryRun = $DryRun
        phase = 'initialized'
        nextPhase = 'preflight'
        completedComponents = @()
        failedComponents = @()
        skippedComponents = @()
        manualComponents = @()
        recoveryComponents = @()
        requiresReboot = $false
        resumeTask = $null
        backups = @()
        createdPaths = @()
        ownedFiles = @()
        managedFiles = @()
        createdRegistryValues = @()
        installedPackages = @()
        installedDownloads = @()
        failedDownloads = @()
        installPolicy = $null
        cleanup = @()
        languageSnapshotBefore = $null
        executionOptions = @{}
        userPhase = $null
        packagePlan = $null
    }
}

function New-BootstrapReport([string]$StateRoot, [string]$RunId, [string]$SelectedProfile, [bool]$DryRun) {
    return [ordered]@{
        format = 1
        runId = $RunId
        startedAt = [DateTime]::UtcNow.ToString('o')
        finishedAt = $null
        stateRoot = $StateRoot
        profile = $SelectedProfile
        dryRun = $DryRun
        logPath = $null
        installPolicy = $null
        host = $null
        results = @()
        success = @()
        failed = @()
        failedCleaned = @()
        failedUncleaned = @()
        skipped = @()
        manualRequired = @()
        recoveryRequired = @()
        cleanup = @()
        requiresReboot = $false
        resumeTask = $null
        userPhase = $null
        packagePlan = $null
    }
}

function Ensure-BootstrapStateShape($State) {
    foreach ($name in @('completedComponents', 'failedComponents', 'skippedComponents', 'manualComponents', 'recoveryComponents', 'backups', 'createdPaths', 'ownedFiles', 'managedFiles', 'createdRegistryValues', 'installedPackages', 'installedDownloads', 'failedDownloads', 'cleanup')) {
        $property = $State.PSObject.Properties[$name]
        if ($null -eq $property) {
            $State | Add-Member -NotePropertyName $name -NotePropertyValue @()
        } elseif ($null -eq $property.Value) {
            $property.Value = @()
        }
    }
    foreach ($name in @('languageSnapshotBefore', 'requiresReboot', 'resumeTask', 'nextPhase', 'executionOptions', 'installPolicy', 'userPhase', 'packagePlan')) {
        if ($null -eq $State.PSObject.Properties[$name]) {
            $default = switch ($name) {
                'languageSnapshotBefore' { $null }
                'requiresReboot' { $false }
                'nextPhase' { 'preflight' }
                'executionOptions' { @{} }
                default { $null }
            }
            $State | Add-Member -NotePropertyName $name -NotePropertyValue $default
        }
    }
    return $State
}

function Ensure-BootstrapReportShape($Report) {
    foreach ($name in @('results', 'success', 'failed', 'failedCleaned', 'failedUncleaned', 'skipped', 'manualRequired', 'recoveryRequired', 'cleanup')) {
        $property = $Report.PSObject.Properties[$name]
        if ($null -eq $property) {
            $Report | Add-Member -NotePropertyName $name -NotePropertyValue @()
        } elseif ($null -eq $property.Value) {
            $property.Value = @()
        }
    }
    foreach ($name in @('host', 'finishedAt', 'requiresReboot', 'resumeTask', 'logPath', 'installPolicy', 'userPhase', 'packagePlan')) {
        if ($null -eq $Report.PSObject.Properties[$name]) {
            $default = if ($name -eq 'requiresReboot') { $false } else { $null }
            $Report | Add-Member -NotePropertyName $name -NotePropertyValue $default
        }
    }
    return $Report
}

function Save-BootstrapPriorRun([string]$Path, [string]$RunId) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return }
    $parent = Split-Path -Parent $Path
    $leaf = Split-Path -Leaf $Path
    $destination = Join-Path $parent ("$leaf.$RunId")
    if (Test-Path -LiteralPath $destination -PathType Leaf) {
        $destination = Join-Path $parent ("$leaf.$RunId.$([guid]::NewGuid().ToString('N'))")
    }
    Copy-Item -LiteralPath $Path -Destination $destination -ErrorAction Stop
}

function Get-BootstrapLatestResults($Results) {
    $latestByName = @{}
    foreach ($result in @($Results)) {
        $nameProperty = $result.PSObject.Properties['name']
        if ($null -eq $nameProperty -or [string]::IsNullOrWhiteSpace([string]$nameProperty.Value)) { continue }
        $latestByName[[string]$nameProperty.Value] = $result
    }
    return @($latestByName.Values)
}

function Get-BootstrapLatestResult($Context, [string]$Name) {
    $latest = $null
    foreach ($result in @($Context.Report.results)) {
        if ([string]$result.name -eq $Name) { $latest = $result }
    }
    return $latest
}

function New-BootstrapContext(
    [string]$StateRoot,
    [string]$SelectedProfile,
    [bool]$DryRun,
    [ValidateSet('Run', 'Resume', 'Verify', 'Report', 'Cleanup', 'UninstallOptional')]
    [string]$Operation,
    [string]$RepoRoot,
    [switch]$Force,
    [switch]$Quiet,
    [switch]$Silent,
    [string]$RunId
) {
    if ([string]::IsNullOrWhiteSpace($StateRoot)) { $StateRoot = Get-BootstrapDefaultStateRoot }
    if (-not [string]::IsNullOrWhiteSpace($RunId) -and -not (Test-BootstrapRunId $RunId)) {
        throw "Invalid Windows bootstrap run ID: $RunId"
    }
    $StateRoot = [IO.Path]::GetFullPath($StateRoot)
    $statePath = Join-Path $StateRoot 'state.json'
    $reportPath = Join-Path $StateRoot 'report.json'
    $logDirectory = Join-Path $StateRoot 'logs'
    $backupDirectory = Join-Path $StateRoot 'backups'
    $tempDirectory = Join-Path $StateRoot 'temp'
    $existingState = Read-BootstrapJson $statePath
    $existingReport = Read-BootstrapJson $reportPath
    $requiresExisting = $Operation -in @('Resume', 'Report', 'Cleanup')
    if ($requiresExisting -and $null -eq $existingState) {
        throw "No prior Windows bootstrap state found: $statePath"
    }
    if ($Operation -eq 'Report' -and $null -eq $existingReport) {
        throw "No prior Windows bootstrap report found: $reportPath"
    }

    $runId = if ([string]::IsNullOrWhiteSpace($RunId)) { [guid]::NewGuid().ToString('N') } else { $RunId.ToLowerInvariant() }
    $state = $null
    $report = $null
    if ($Operation -eq 'Run') {
        if ($null -ne $existingState) {
            $existingState = Ensure-BootstrapStateShape $existingState
            if ([string]$existingState.phase -ne 'completed' -and -not $Force -and -not $DryRun) {
                throw "Previous Windows bootstrap run is unfinished ($($existingState.phase)); use -Resume or inspect -Report before starting a new run"
            }
            if (-not $DryRun) {
                Save-BootstrapPriorRun $statePath ([string]$existingState.runId)
                if ($null -ne $existingReport) { Save-BootstrapPriorRun $reportPath ([string]$existingState.runId) }
            }
        }
        $state = New-BootstrapState $StateRoot $runId $SelectedProfile $DryRun
        $report = New-BootstrapReport $StateRoot $runId $SelectedProfile $DryRun
    } elseif ($null -ne $existingState) {
        $state = Ensure-BootstrapStateShape $existingState
        $runId = [string]$state.runId
        if ([string]::IsNullOrWhiteSpace($runId)) { throw "Prior Windows bootstrap state has no run ID: $statePath" }
        if (-not (Test-BootstrapRunId $runId)) { throw "Prior Windows bootstrap state has an invalid run ID: $statePath" }
        $runId = $runId.ToLowerInvariant()
        if (-not [string]::IsNullOrWhiteSpace($RunId) -and $runId -cne $RunId.ToLowerInvariant()) {
            throw "Requested run ID does not match prior Windows bootstrap state: $statePath"
        }
        if ([string]$state.profile) { $SelectedProfile = [string]$state.profile }
        if ($Operation -eq 'Resume' -and [bool]$state.dryRun) { throw 'Dry-run state has no resumable work; start a normal run instead' }
        if ($Operation -eq 'Resume' -and [string]$state.phase -eq 'completed' -and -not $Force) {
            throw 'Previous Windows bootstrap run is already completed; start a new run or use -Report/-Verify'
        }
        if ($null -ne $existingReport) {
            $report = Ensure-BootstrapReportShape $existingReport
        } else {
            $report = New-BootstrapReport $StateRoot $runId $SelectedProfile ([bool]$state.dryRun)
        }
    } else {
        # Verification may run without a prior installation. It records a
        # diagnostic report but does not imply that an installation completed.
        $state = New-BootstrapState $StateRoot $runId $SelectedProfile $DryRun
        $report = New-BootstrapReport $StateRoot $runId $SelectedProfile $DryRun
    }

    if (-not $DryRun -and $Operation -ne 'Report') {
        foreach ($directory in @($StateRoot, $logDirectory)) {
            if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
                New-Item -ItemType Directory -Path $directory -Force | Out-Null
            }
        }
        if ($Operation -in @('Run', 'Resume', 'Cleanup')) {
            foreach ($directory in @($backupDirectory, $tempDirectory)) {
                if (-not (Test-Path -LiteralPath $directory -PathType Container)) {
                    New-Item -ItemType Directory -Path $directory -Force | Out-Null
                }
            }
        }
    }

    $resolvedRepoRoot = if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
        Get-BootstrapScriptRoot
    } else {
        [IO.Path]::GetFullPath($RepoRoot)
    }
    $logPath = Join-Path $logDirectory 'bootstrap.log'
    if ($null -ne $report) {
        # Existing reports describe the original run. A read-only invocation
        # must describe itself as dry-run without persisting that change.
        if ($report -is [System.Collections.IDictionary]) {
            $report['dryRun'] = [bool]$DryRun
        } elseif ($null -ne $report.PSObject.Properties['dryRun']) {
            $report.dryRun = [bool]$DryRun
        } else {
            $report | Add-Member -NotePropertyName 'dryRun' -NotePropertyValue ([bool]$DryRun)
        }
        if ($report -is [System.Collections.IDictionary]) {
            $report['logPath'] = $logPath
        } elseif ($null -ne $report.PSObject.Properties['logPath']) {
            $report.logPath = $logPath
        } else {
            $report | Add-Member -NotePropertyName 'logPath' -NotePropertyValue $logPath
        }
    }
    return [pscustomobject]@{
        StateRoot = $StateRoot
        StatePath = $statePath
        ReportPath = $reportPath
        LogPath = $logPath
        BackupRoot = $backupDirectory
        TempRoot = $tempDirectory
        RepoRoot = $resolvedRepoRoot
        BootstrapRoot = Get-BootstrapRoot $resolvedRepoRoot
        RunId = $runId
        DryRun = $DryRun
        Operation = $Operation
        Quiet = [bool]$Quiet
        Silent = [bool]$Silent
        State = $state
        Report = $report
        Lock = $null
    }
}

function Write-BootstrapLog($Context, [string]$Message, [string]$Level = 'INFO') {
    $line = "{0} [{1}] {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'), $Level, $Message
    Write-Verbose $line
    if (-not $Context.DryRun) {
        try { Add-Content -LiteralPath $Context.LogPath -Value $line -Encoding UTF8 } catch { }
    }
}

function Write-BootstrapConsole($Context, [string]$Message) {
    if ([bool](Get-BootstrapObjectProperty $Context 'Quiet')) { return }
    if ([bool](Get-BootstrapObjectProperty $Context 'Silent')) { return }
    Write-Host $Message
}

function Format-BootstrapStepLine([int]$Index, [int]$Total, [string]$Name, [string]$Status, [double]$Seconds) {
    $counter = if ($Total -gt 0) { '[' + $Index + '/' + $Total + ']' } else { '[' + $Index + ']' }
    if ([string]::IsNullOrWhiteSpace($Status)) { return ($counter + ' ' + $Name + ' ...') }
    return ('{0} {1} - {2} ({3:n1}s)' -f $counter, $Name, $Status, $Seconds)
}

function Save-BootstrapContext($Context) {
    $terminalOperation = $Context.State.phase -eq 'completed' -or $Context.Operation -eq 'Verify'
    if ($terminalOperation) {
        $finishedAt = [DateTime]::UtcNow.ToString('o')
        if ([string]::IsNullOrWhiteSpace([string]$Context.State.finishedAt)) { $Context.State.finishedAt = $finishedAt }
        if ([string]::IsNullOrWhiteSpace([string]$Context.Report.finishedAt)) { $Context.Report.finishedAt = $finishedAt }
    }
    $Context.Report.requiresReboot = [bool]$Context.State.requiresReboot
    $Context.Report.resumeTask = $Context.State.resumeTask
    $Context.Report.userPhase = $Context.State.userPhase
    $Context.Report.packagePlan = $Context.State.packagePlan
    $latest = @(Get-BootstrapLatestResults $Context.Report.results)
    $Context.Report.success = @($latest | Where-Object { $_.status -eq 'completed' })
    $Context.Report.failed = @($latest | Where-Object { $_.status -eq 'failed' })
    $Context.Report.failedCleaned = @($latest | Where-Object { $_.status -eq 'failed_cleaned' })
    $Context.Report.failedUncleaned = @($latest | Where-Object { $_.status -eq 'failed_uncleaned' })
    $Context.Report.skipped = @($latest | Where-Object { $_.status -eq 'skipped' })
    $Context.Report.manualRequired = @($latest | Where-Object { $_.status -eq 'manual_required' })
    $Context.Report.recoveryRequired = @($latest | Where-Object { $_.status -eq 'recovery_required' })
    $Context.State.completedComponents = @($latest | Where-Object { $_.status -eq 'completed' } | ForEach-Object { [string]$_.name })
    $Context.State.failedComponents = @($latest | Where-Object { $_.status -in @('failed', 'failed_cleaned', 'failed_uncleaned') } | ForEach-Object { [string]$_.name })
    $Context.State.skippedComponents = @($latest | Where-Object { $_.status -eq 'skipped' } | ForEach-Object { [string]$_.name })
    $Context.State.manualComponents = @($latest | Where-Object { $_.status -eq 'manual_required' } | ForEach-Object { [string]$_.name })
    $Context.State.recoveryComponents = @($latest | Where-Object { $_.status -eq 'recovery_required' } | ForEach-Object { [string]$_.name })
    if (-not $Context.DryRun) {
        Write-BootstrapJson $Context.StatePath $Context.State
        Write-BootstrapJson $Context.ReportPath $Context.Report
    }
}

function Add-BootstrapResult($Context, [string]$Name, [string]$Profile, [string]$Status, [string]$Message, $Details) {
    $allowed = @('completed', 'failed', 'failed_cleaned', 'failed_uncleaned', 'skipped', 'manual_required', 'recovery_required')
    if ($Status -notin $allowed) { throw "Invalid bootstrap result status: $Status" }
    $result = [ordered]@{
        name = $Name
        profile = $Profile
        status = $Status
        message = $Message
        at = [DateTime]::UtcNow.ToString('o')
        details = $Details
    }
    $Context.Report.results = @($Context.Report.results) + [pscustomobject]$result
    switch ($Status) {
        'completed' { $Context.State.completedComponents = @($Context.State.completedComponents) + $Name }
        'failed' { $Context.State.failedComponents = @($Context.State.failedComponents) + $Name }
        'failed_cleaned' { $Context.State.failedComponents = @($Context.State.failedComponents) + $Name }
        'failed_uncleaned' { $Context.State.failedComponents = @($Context.State.failedComponents) + $Name }
        'skipped' { $Context.State.skippedComponents = @($Context.State.skippedComponents) + $Name }
        'manual_required' { $Context.State.manualComponents = @($Context.State.manualComponents) + $Name }
        'recovery_required' { $Context.State.recoveryComponents = @($Context.State.recoveryComponents) + $Name }
    }
    $level = if ($Status -in @('failed', 'failed_cleaned', 'failed_uncleaned', 'recovery_required')) { 'ERROR' } else { 'INFO' }
    Write-BootstrapLog $Context "$Name [$Status] $Message" $level
    Save-BootstrapContext $Context
    return [pscustomobject]$result
}

function Invoke-BootstrapStep($Context, [string]$Name, [string]$Profile, [scriptblock]$Action) {
    $Context | Add-Member -NotePropertyName ActiveComponent -NotePropertyValue $Name -Force
    try {
        $result = & $Action
        if ($null -eq $result) { return Add-BootstrapResult $Context $Name $Profile 'completed' '' $null }
        if ($null -eq $result.PSObject.Properties['status']) {
            return Add-BootstrapResult $Context $Name $Profile 'completed' ([string]$result) $null
        }
        return Add-BootstrapResult $Context $Name $Profile ([string]$result.status) ([string]$result.message) $result.details
    } catch {
        return Add-BootstrapResult $Context $Name $Profile 'failed_uncleaned' $_.Exception.Message $null
    } finally {
        $Context.PSObject.Properties.Remove('ActiveComponent')
    }
}

function Enter-BootstrapLock($Context) {
    if ($Context.DryRun) { return }
    $path = Join-Path $Context.StateRoot 'bootstrap.lock'
    try {
        $Context.Lock = [IO.File]::Open($path, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    } catch {
        throw "Windows bootstrap is already running or lock is unavailable: $path"
    }
}

function Exit-BootstrapLock($Context) {
    if ($null -ne $Context.Lock) {
        $Context.Lock.Dispose()
        $Context.Lock = $null
    }
}

function Test-BootstrapAdministrator {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Get-BootstrapTokenIntegritySid {
    try {
        $whoami = Join-Path $env:SystemRoot 'System32\whoami.exe'
        if (-not (Test-Path -LiteralPath $whoami -PathType Leaf)) { return '' }
        $output = (& $whoami /groups 2>$null | Out-String)
        $match = [regex]::Match($output, 'S-1-16-\d+')
        if ($match.Success) { return [string]$match.Value }
    } catch { }
    return ''
}

function Test-BootstrapElevationRequired([bool]$IsAdministrator, [string]$Operation, [bool]$NoElevate) {
    if ($IsAdministrator -or $NoElevate) { return $false }
    return [string]$Operation -in @('Run', 'Resume', 'Verify', 'Cleanup', 'UninstallOptional')
}

function Get-BootstrapElevatedChildParameters($BoundParameters, [string]$SnapshotPath = '', [string]$ApprovedPlan = '') {
    $parameters = @{}
    foreach ($name in @($BoundParameters.Keys)) { $parameters[$name] = $BoundParameters[$name] }
    # Never relay a normal-user writable external manifest into an elevated
    # process. Snapshot/hash values are replaced as one provenance-bound pair.
    foreach ($name in @('ExtensionManifest', 'PlanOnly', 'BootstrapPackagePlanPath', 'ApprovePlan')) {
        [void]$parameters.Remove($name)
    }
    if (-not [string]::IsNullOrWhiteSpace($SnapshotPath) -or -not [string]::IsNullOrWhiteSpace($ApprovedPlan)) {
        if ([string]::IsNullOrWhiteSpace($SnapshotPath)) { throw 'Bootstrap elevated package-plan snapshot path is missing' }
        $parameters['BootstrapPackagePlanPath'] = [IO.Path]::GetFullPath($SnapshotPath)
        $parameters['ApprovePlan'] = ConvertTo-BootstrapSha256Hex $ApprovedPlan 'Bootstrap elevated package-plan approval hash'
    }
    return $parameters
}

function Get-BootstrapElevatedArguments([string]$ScriptPath, $BoundParameters) {
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $ScriptPath))
    foreach ($name in @($BoundParameters.Keys)) {
        $value = $BoundParameters[$name]
        if ($value -is [System.Management.Automation.SwitchParameter]) {
            if ($value.IsPresent) { $arguments += ('-{0}' -f $name) }
            continue
        }
        # Array parameters must become repeated tokens; stringifying them would
        # collapse "a b" into one quoted argument and change the child's values.
        $elements = @($value)
        if ($elements.Count -eq 0) { continue }
        $emitted = $false
        foreach ($element in $elements) {
            if ($null -eq $element -or [string]::IsNullOrWhiteSpace([string]$element)) { continue }
            if (-not $emitted) { $arguments += ('-{0}' -f $name); $emitted = $true }
            $arguments += ('"{0}"' -f ([string]$element -replace '"', '\"'))
        }
    }
    return $arguments
}

function Get-BootstrapDriveFacts([string]$DeviceId) {
    $id = if ([string]::IsNullOrWhiteSpace($DeviceId)) { '' } else { $DeviceId.TrimEnd('\') }
    $disk = $null
    try { $disk = Get-CimInstance -ClassName Win32_LogicalDisk -Filter ("DeviceID='{0}'" -f $id) -ErrorAction Stop | Select-Object -First 1 } catch { }
    if ($null -eq $disk) { return [pscustomobject]@{ Exists = $false; DriveType = 0; FreeBytes = 0 } }
    return [pscustomobject]@{ Exists = $true; DriveType = [int]$disk.DriveType; FreeBytes = [long]$disk.FreeSpace }
}

function Test-BootstrapPreferSecondaryDrive([int]$DriveType, [long]$FreeBytes, [long]$MinimumFreeBytes) {
    # DriveType 3 is a local fixed disk; removable/network drives are never preferred.
    return ($DriveType -eq 3) -and ($FreeBytes -ge $MinimumFreeBytes)
}

function Get-BootstrapInstallPolicy([long]$MinimumFreeBytes = 10737418240) {
    $systemDrive = if ([string]::IsNullOrWhiteSpace($env:SystemDrive)) { 'C:' } else { $env:SystemDrive }
    $systemProgramFiles = if ([string]::IsNullOrWhiteSpace($env:ProgramFiles)) { ($systemDrive.TrimEnd('\') + '\Program Files') } else { $env:ProgramFiles }
    $facts = Get-BootstrapDriveFacts 'D:'
    $prefer = $facts.Exists -and (Test-BootstrapPreferSecondaryDrive $facts.DriveType $facts.FreeBytes $MinimumFreeBytes)
    return [pscustomobject]@{
        preferSecondaryDrive = [bool]$prefer
        preferredRoot = if ($prefer) { 'D:\Program Files' } else { $systemProgramFiles }
        fallbackRoot = $systemProgramFiles
        secondaryDrive = 'D:'
        secondaryDriveFreeBytes = [long]$facts.FreeBytes
        minimumFreeBytes = [long]$MinimumFreeBytes
    }
}

function Get-BootstrapItemInstallLocation($Item, $Context) {
    $template = [string](Get-BootstrapObjectProperty $Item 'installLocation')
    if ([string]::IsNullOrWhiteSpace($template)) { return '' }
    if ([string](Get-BootstrapObjectProperty $Item 'locationSupport') -eq 'none') { return '' }
    $policy = Get-BootstrapObjectProperty $Context 'InstallPolicy'
    if ($null -eq $policy) { return '' }
    if ([bool](Get-BootstrapObjectProperty $policy 'preferSecondaryDrive')) { return $template }
    $systemDrive = if ([string]::IsNullOrWhiteSpace($env:SystemDrive)) { 'C:' } else { $env:SystemDrive }
    return ($template -replace '^[A-Za-z]:', $systemDrive)
}

function Get-BootstrapDownloadInstallArguments($Item, $Context) {
    $arguments = @()
    foreach ($argument in @($Item.silentInstallArgs)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$argument)) { $arguments += [string]$argument }
    }
    $requestedLocation = Get-BootstrapItemInstallLocation $Item $Context
    if (-not [string]::IsNullOrWhiteSpace($requestedLocation)) {
        if ([string](Get-BootstrapObjectProperty $Item 'installerType') -ne 'nsis') {
            throw "Download install location requires an NSIS installer: $($Item.name)"
        }
        # NSIS requires /D= to be the final unquoted argument; the argument
        # converter keeps it raw even when the Program Files path has spaces.
        $arguments += "/D=$requestedLocation"
    }
    return [pscustomobject]@{ Arguments = [string[]]$arguments; RequestedLocation = $requestedLocation }
}

function Get-BootstrapInstalledLocation($Item, [string]$RequestedLocation) {
    $probe = [string](Get-BootstrapObjectProperty $Item 'locationProbe')
    if ([string]::IsNullOrWhiteSpace($probe)) { return '' }
    $systemDrive = if ([string]::IsNullOrWhiteSpace($env:SystemDrive)) { 'C:' } else { $env:SystemDrive }
    foreach ($candidate in @($RequestedLocation, ($RequestedLocation -replace '^[A-Za-z]:', $systemDrive))) {
        if ([string]::IsNullOrWhiteSpace($candidate)) { continue }
        if (Test-Path -LiteralPath (Join-Path $candidate $probe) -PathType Leaf) { return $candidate }
    }
    return ''
}

function Test-BootstrapWindows11([string]$ProductName, [string]$BuildNumber) {
    if ([string]::IsNullOrWhiteSpace($ProductName)) { return $false }
    if ($ProductName -match '(?i)\bServer\b') { return $false }
    # Windows 11 commonly retains a Windows 10 ProductName in registry.
    if ($ProductName -notmatch '(?i)Windows\s+1[01]') { return $false }
    $build = 0
    if (-not [int]::TryParse([string]$BuildNumber, [ref]$build)) { return $false }
    return $build -ge 22000
}

function Get-BootstrapHostInfo {
    $version = $null
    $product = ''
    $build = ''
    try {
        $version = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
        $product = [string]$version.ProductName
        $build = [string]$version.CurrentBuildNumber
    } catch { }
    $identity = $null
    $sessionId = $null
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $sessionId = (Get-Process -Id $PID -ErrorAction Stop).SessionId
    } catch { }
    $integrityLevel = Get-BootstrapTokenIntegritySid
    return [pscustomobject]@{
        Platform = [Environment]::OSVersion.Platform
        ProductName = $product
        Build = $build
        Is64BitOS = [Environment]::Is64BitOperatingSystem
        Is64BitProcess = [Environment]::Is64BitProcess
        PowerShell = [string]$PSVersionTable.PSVersion
        IsAdministrator = Test-BootstrapAdministrator
        UserName = if ($null -ne $identity) { [string]$identity.Name } else { '' }
        UserSid = if ($null -ne $identity -and $null -ne $identity.User) { [string]$identity.User.Value } else { '' }
        SessionId = $sessionId
        IntegritySid = $integrityLevel
    }
}

function Assert-BootstrapHost($Context) {
    $info = Get-BootstrapHostInfo
    $Context.Report.host = $info
    if ($info.Platform -ne [PlatformID]::Win32NT) { throw 'Windows 11 is required' }
    if (-not (Test-BootstrapWindows11 ([string]$info.ProductName) ([string]$info.Build))) {
        throw "Windows 11 build 22000 or later is required; detected $($info.ProductName) build $($info.Build)"
    }
    if (-not $info.Is64BitOS) { throw '64-bit Windows is required' }
    if (-not $info.Is64BitProcess) { throw '64-bit PowerShell process is required' }
    if (-not $info.IsAdministrator) { throw 'Administrator privileges are required' }
    return $info
}

function Get-BootstrapCommandPath([string]$Name) {
    $command = Get-Command $Name -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $command) { return $null }
    foreach ($propertyName in @('Path', 'Source', 'Definition')) {
        $property = $command.PSObject.Properties[$propertyName]
        if ($null -ne $property -and -not [string]::IsNullOrWhiteSpace([string]$property.Value)) {
            return [string]$property.Value
        }
    }
    return $null
}

function Get-BootstrapPwshPath {
    $candidates = @()
    if ($PSVersionTable.PSVersion.Major -ge 7 -and -not [string]::IsNullOrWhiteSpace($PSHOME)) {
        $candidates += (Join-Path $PSHOME 'pwsh.exe')
    }
    if (-not [string]::IsNullOrWhiteSpace(${env:ProgramFiles})) {
        $candidates += (Join-Path ${env:ProgramFiles} 'PowerShell\7\pwsh.exe')
    }
    if (-not [string]::IsNullOrWhiteSpace(${env:ProgramFiles(x86)})) {
        $candidates += (Join-Path ${env:ProgramFiles(x86)} 'PowerShell\7\pwsh.exe')
    }
    $command = Get-BootstrapCommandPath 'pwsh.exe'
    if ($command) { $candidates += $command }
    foreach ($candidate in $candidates) {
        if (-not [string]::IsNullOrWhiteSpace($candidate) -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return [IO.Path]::GetFullPath($candidate)
        }
    }
    return $null
}

function ConvertTo-BootstrapProcessArgument([string]$Argument) {
    if ($null -eq $Argument -or $Argument.Length -eq 0) { return '""' }
    # Quote only when required: NSIS and other installers do not recognize
    # switches such as "/S" when they arrive wrapped in literal quotes.
    # NSIS also requires /D=<path> to be the final argument with no quotes,
    # even when the path contains spaces.
    if ($Argument -match '^(?i)/D=') { return $Argument }
    if ($Argument -notmatch '[\s"]') { return $Argument }
    $escaped = [regex]::Replace([string]$Argument, '(\\*)"', '$1$1\\"')
    $escaped = [regex]::Replace($escaped, '(\\+)$', '$1$1')
    return '"' + $escaped + '"'
}

function Get-BootstrapProcessArgumentLine([string[]]$Arguments) {
    return (@($Arguments) | ForEach-Object { ConvertTo-BootstrapProcessArgument ([string]$_) }) -join ' '
}

function Stop-BootstrapProcessTree($Process) {
    if ($null -eq $Process) { return }
    $processId = $Process.Id
    try { if (-not $Process.HasExited) { $Process.Kill() } } catch { }
    try { & taskkill.exe /T /F /PID $processId 2>&1 | Out-Null } catch { }
}

function Copy-BootstrapStreamDelta([string]$Path, [int]$Position, [string]$LogPath, [bool]$Final = $false) {
    if ([string]::IsNullOrWhiteSpace($LogPath)) { return $Position }
    $text = ''
    try { $text = [IO.File]::ReadAllText($Path) } catch { return $Position }
    if ($text.Length -le $Position) { return $Position }
    $limit = $text.Length
    if (-not $Final) {
        $lastNewline = $text.LastIndexOf("`n")
        if ($lastNewline -lt 0) { return $Position }
        $limit = $lastNewline + 1
    }
    if ($limit -le $Position) { return $Position }
    $delta = $text.Substring($Position, $limit - $Position)
    foreach ($line in @($delta -split "`r?`n")) {
        $clean = ConvertTo-BootstrapSafeText $line
        if ([string]::IsNullOrWhiteSpace($clean)) { continue }
        try { Add-Content -LiteralPath $LogPath -Value $clean -Encoding UTF8 } catch { }
    }
    return $limit
}

function Invoke-BootstrapExternalStreaming([string]$FilePath, [string[]]$Arguments, [int]$TimeoutSeconds, [string]$LogPath) {
    # Redirect to temp files and tail them while the child runs, so long
    # installers (winget, Weasy/Dwall setup) leave a live trail in the log.
    $stdoutFile = [IO.Path]::GetTempFileName()
    $stderrFile = [IO.Path]::GetTempFileName()
    $argumentText = Get-BootstrapProcessArgumentLine $Arguments
    $process = $null
    try {
        $process = Start-Process -FilePath $FilePath -ArgumentList $argumentText -PassThru -NoNewWindow -RedirectStandardOutput $stdoutFile -RedirectStandardError $stderrFile -ErrorAction Stop
        $stdoutPosition = 0
        $stderrPosition = 0
        $timedOut = $false
        $deadline = if ($TimeoutSeconds -gt 0) { (Get-Date).AddSeconds($TimeoutSeconds) } else { $null }
        while (-not $process.HasExited) {
            $stdoutPosition = Copy-BootstrapStreamDelta $stdoutFile $stdoutPosition $LogPath
            $stderrPosition = Copy-BootstrapStreamDelta $stderrFile $stderrPosition $LogPath
            if ($null -ne $deadline -and (Get-Date) -gt $deadline) { $timedOut = $true; Stop-BootstrapProcessTree $process; break }
            Start-Sleep -Milliseconds 300
        }
        try { $process.WaitForExit() } catch { }
        $stdoutPosition = Copy-BootstrapStreamDelta $stdoutFile $stdoutPosition $LogPath $true
        $stderrPosition = Copy-BootstrapStreamDelta $stderrFile $stderrPosition $LogPath $true
        $stdout = ''
        $stderr = ''
        try { $stdout = [IO.File]::ReadAllText($stdoutFile) } catch { }
        try { $stderr = [IO.File]::ReadAllText($stderrFile) } catch { }
        $parts = @()
        if (-not [string]::IsNullOrEmpty($stdout)) { $parts += $stdout }
        if (-not [string]::IsNullOrEmpty($stderr)) { $parts += $stderr }
        $exitCode = if ($timedOut) { 124 } else { [int]$process.ExitCode }
        if ($timedOut) { $parts += "Timed out after $TimeoutSeconds seconds" }
        return [pscustomobject]@{ ExitCode = $exitCode; Output = (ConvertTo-BootstrapSafeText (($parts | ForEach-Object { [string]$_ }) -join [Environment]::NewLine)) }
    } finally {
        if ($null -ne $process) { $process.Dispose() }
        Remove-Item -LiteralPath $stdoutFile, $stderrFile -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-BootstrapExternal([string]$FilePath, [string[]]$Arguments, [int]$TimeoutSeconds = 0, [string]$LogPath = '') {
    # wsl.exe writes redirected streams as UTF-16LE. Direct invocation lets the
    # host shell decode those bytes with its native-command code page, producing
    # NUL padding or corrupted diagnostics. Use explicit stream encoding only
    # for WSL; retain normal PowerShell native invocation for other tools.
    # A positive TimeoutSeconds forces the redirected path so a stalled
    # installer can be killed instead of blocking the whole run.
    $isWsl = [IO.Path]::GetFileName($FilePath) -ieq 'wsl.exe'
    $streaming = (-not $isWsl) -and (-not [string]::IsNullOrWhiteSpace($LogPath))
    $useProcess = $isWsl -or $TimeoutSeconds -gt 0 -or $streaming
    if ($streaming) {
        return Invoke-BootstrapExternalStreaming $FilePath $Arguments $TimeoutSeconds $LogPath
    }
    if ($useProcess) {
        $startInfo = New-Object Diagnostics.ProcessStartInfo
        $startInfo.FileName = $FilePath
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $argumentList = $startInfo.PSObject.Properties['ArgumentList']
        $rawNsisLocation = @($Arguments | Where-Object { [string]$_ -match '^(?i)/D=' }).Count -gt 0
        if ($null -ne $argumentList -and -not $rawNsisLocation) {
            foreach ($argument in @($Arguments)) { [void]$startInfo.ArgumentList.Add([string]$argument) }
        } else {
            $startInfo.Arguments = Get-BootstrapProcessArgumentLine $Arguments
        }
        if ([IO.Path]::GetFileName($FilePath) -ieq 'wsl.exe') {
            $startInfo.StandardOutputEncoding = [Text.Encoding]::Unicode
            $startInfo.StandardErrorEncoding = [Text.Encoding]::Unicode
        }
        $process = New-Object Diagnostics.Process
        $process.StartInfo = $startInfo
        try {
            if (-not $process.Start()) { throw "Could not start external process: $FilePath" }
            $stdoutTask = $process.StandardOutput.ReadToEndAsync()
            $stderrTask = $process.StandardError.ReadToEndAsync()
            $timedOut = $false
            if ($TimeoutSeconds -gt 0) {
                if (-not $process.WaitForExit([int]($TimeoutSeconds * 1000))) {
                    $timedOut = $true
                    Stop-BootstrapProcessTree $process
                }
            } else {
                $process.WaitForExit()
            }
            $stdout = ''
            $stderr = ''
            try { $stdout = $stdoutTask.Result } catch { }
            try { $stderr = $stderrTask.Result } catch { }
            $parts = @()
            if (-not [string]::IsNullOrEmpty($stdout)) { $parts += $stdout }
            if (-not [string]::IsNullOrEmpty($stderr)) { $parts += $stderr }
            $exitCode = if ($timedOut) { 124 } else { [int]$process.ExitCode }
            if ($timedOut) { $parts += "Timed out after $TimeoutSeconds seconds" }
            return [pscustomobject]@{ ExitCode = $exitCode; Output = (ConvertTo-BootstrapSafeText ($parts -join [Environment]::NewLine)) }
        } finally {
            $process.Dispose()
        }
    }
    $output = @(& $FilePath @Arguments 2>&1 | ForEach-Object { [string]$_ })
    $exitCode = if ($null -eq $LASTEXITCODE) { 0 } else { [int]$LASTEXITCODE }
    return [pscustomobject]@{ ExitCode = $exitCode; Output = (ConvertTo-BootstrapSafeText ($output -join [Environment]::NewLine)) }
}

function Get-BootstrapOrdinalSortedStrings($Values) {
    $sorted = New-Object 'System.Collections.Generic.List[string]'
    foreach ($value in @($Values)) {
        $text = [string]$value
        $index = 0
        while ($index -lt $sorted.Count -and [StringComparer]::Ordinal.Compare($sorted[$index], $text) -le 0) {
            $index++
        }
        $sorted.Insert($index, $text)
    }
    foreach ($text in $sorted) { Write-Output $text }
}

function Sort-BootstrapExtensionManifestRecords($Records) {
    $byKey = @{}
    foreach ($record in @($Records)) {
        $id = [string](Get-BootstrapObjectProperty $record 'id')
        $path = [string](Get-BootstrapObjectProperty $record 'path')
        $key = $id + [char]0 + $path
        if ($byKey.ContainsKey($key)) { throw "Bootstrap extension manifest record is duplicated: $path" }
        $byKey[$key] = $record
    }
    foreach ($key in @(Get-BootstrapOrdinalSortedStrings @($byKey.Keys))) {
        Write-Output $byKey[$key]
    }
}

function Get-BootstrapProviderRegistry([string]$BootstrapRoot) {
    $path = Assert-BootstrapPlainExistingFile (Join-Path $BootstrapRoot 'providers\registry.json') 'Bootstrap provider registry'
    if ((Get-Item -LiteralPath $path -Force).Length -gt 262144) { throw "Bootstrap provider registry is too large: $path" }
    $registry = Read-BootstrapJson $path
    Assert-BootstrapJsonObject $registry 'Bootstrap provider registry' | Out-Null
    Assert-BootstrapAllowedObjectFields $registry @('format', 'providers') 'Bootstrap provider registry'
    if ((ConvertTo-BootstrapBoundedInteger (Get-BootstrapObjectProperty $registry 'format') 'Bootstrap provider registry format' 1 1) -ne 1) {
        throw "Invalid bootstrap provider registry: $path"
    }
    $declaredProviders = @(Get-BootstrapJsonObjectArray $registry 'providers' 'Bootstrap provider registry providers')
    if ($declaredProviders.Count -eq 0 -or $declaredProviders.Count -gt 16) { throw "Bootstrap provider registry has an invalid provider count: $path" }
    $providers = @{}
    foreach ($provider in $declaredProviders) {
        Assert-BootstrapJsonObject $provider 'Bootstrap provider registry item' | Out-Null
        Assert-BootstrapAllowedObjectFields $provider @('id', 'extensionAllowed', 'executionContexts') 'Bootstrap provider registry item'
        $id = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $provider 'id') 'Bootstrap provider ID' 64
        if ($id -cnotmatch '^[a-z][a-z0-9-]{0,63}$') { throw "Invalid bootstrap provider ID: $path" }
        if ($providers.ContainsKey($id)) { throw "Duplicate bootstrap provider ID: $id" }
        $extensionAllowed = Assert-BootstrapJsonBoolean (Get-BootstrapObjectProperty $provider 'extensionAllowed') "Bootstrap provider extensionAllowed for $id"
        $contexts = @(Get-BootstrapJsonObjectArray $provider 'executionContexts' "Bootstrap provider execution contexts for $id")
        if ($contexts.Count -eq 0 -or $contexts.Count -gt 2) { throw "Bootstrap provider has invalid execution contexts: $id" }
        $contextKeys = @{}
        foreach ($contextValue in $contexts) {
            $context = Assert-BootstrapRequiredString $contextValue "Bootstrap provider execution context for $id" 16
            if ($context -cnotin @('elevated', 'user') -or $contextKeys.ContainsKey($context)) {
                throw "Bootstrap provider has invalid execution contexts: $id"
            }
            $contextKeys[$context] = $true
        }
        $providers[$id] = [pscustomobject]@{
            id = $id
            extensionAllowed = $extensionAllowed
            executionContexts = @(Get-BootstrapOrdinalSortedStrings @($contextKeys.Keys))
        }
    }
    return $providers
}

function Assert-BootstrapExtensionProviderAvailability($Items, [string]$BootstrapRoot = '') {
    if ([string]::IsNullOrWhiteSpace($BootstrapRoot)) {
        $BootstrapRoot = Get-BootstrapRoot (Get-BootstrapScriptRoot)
    }
    $providers = Get-BootstrapProviderRegistry $BootstrapRoot
    foreach ($item in @($Items)) {
        $providerId = [string](Get-BootstrapObjectProperty $item 'provider')
        $context = [string](Get-BootstrapItemExecutionContext $item)
        if (-not $providers.ContainsKey($providerId) -or $providerId -cne [string]$providers[$providerId].id -or
            -not [bool]$providers[$providerId].extensionAllowed -or
            $context -cnotin @($providers[$providerId].executionContexts)) {
            throw "Bootstrap extension plan uses an unavailable provider/context: $providerId/$context"
        }
    }
}

function Get-BootstrapExtensionManifestPaths([string[]]$ExtensionManifest) {
    if (@($ExtensionManifest).Count -gt 16) { throw 'Bootstrap accepts at most 16 extension manifests per plan' }
    $paths = @()
    foreach ($candidate in @($ExtensionManifest)) {
        if ([string]::IsNullOrWhiteSpace([string]$candidate)) { continue }
        $full = Assert-BootstrapPlainExistingFile ([string]$candidate) 'Bootstrap extension manifest'
        if ([IO.Path]::GetExtension($full) -ine '.json') { throw "Bootstrap extension manifest must be JSON: $full" }
        if (@($paths | Where-Object { $_ -ieq $full }).Count -gt 0) { throw "Bootstrap extension manifest was supplied more than once: $full" }
        $paths += $full
    }
    return @(Get-BootstrapOrdinalSortedStrings $paths)
}

function Assert-BootstrapAllowedObjectFields($Object, [string[]]$Allowed, [string]$Description) {
    if ($null -eq $Object) { throw "$Description is missing" }
    $names = @()
    if ($Object -is [System.Collections.IDictionary]) {
        $names = @($Object.Keys | ForEach-Object { [string]$_ })
    } else {
        $names = @($Object.PSObject.Properties | ForEach-Object { [string]$_.Name })
    }
    $unexpected = @($names | Where-Object { $Allowed -cnotcontains $_ })
    if ($unexpected.Count -gt 0) {
        throw "$Description has unsupported field(s): $($unexpected -join ', ')"
    }
}

function Get-BootstrapInputTipExecutable([string]$WingetId = 'abgox.InputTip') {
    # Portable WinGet packages land under Packages\<id>_<source>\; locate the
    # single exe instead of hard-coding the source suffix.
    $packages = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    if (-not (Test-Path -LiteralPath $packages)) { return '' }
    $directory = @(Get-ChildItem -LiteralPath $packages -Directory -Filter "$WingetId`_*" -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($directory.Count -eq 0) { return '' }
    $exe = Join-Path $directory[0].FullName 'InputTip.exe'
    if (Test-Path -LiteralPath $exe -PathType Leaf) { return $exe }
    return ''
}

function Set-BootstrapInputTipIniValue([string]$Path, [string]$Key, [string]$Value) {
    # config.ini is a flat [Settings] file with quoted values. Rewrite only the
    # requested key so unrelated user settings survive.
    $quoted = '"{0}"' -f $Value
    $lines = New-Object Collections.Generic.List[string]
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        foreach ($line in [IO.File]::ReadAllLines($Path)) { [void]$lines.Add($line) }
    } else {
        [void]$lines.Add('[Settings]')
    }
    $replaced = $false
    for ($index = 0; $index -lt $lines.Count; $index++) {
        if ($lines[$index] -match "^\s*$([regex]::Escape($Key))\s*=") {
            $lines[$index] = "$Key=$quoted"
            $replaced = $true
        }
    }
    if (-not $replaced) {
        $section = $lines.IndexOf('[Settings]')
        if ($section -lt 0) { [void]$lines.Insert(0, '[Settings]'); $section = 0 }
        [void]$lines.Insert($section + 1, "$Key=$quoted")
    }
    Ensure-BootstrapPlainDirectory (Split-Path -Parent $Path) | Out-Null
    [IO.File]::WriteAllText($Path, (($lines -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding($false)))
}

function Install-BootstrapInputTipStartupShortcut([string]$Executable) {
    $startup = [Environment]::GetFolderPath('Startup')
    if ([string]::IsNullOrWhiteSpace($startup)) { throw 'Startup folder is unavailable' }
    $link = Join-Path $startup 'abgox.InputTip.lnk'
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($link)
    $shortcut.TargetPath = $Executable
    $shortcut.WorkingDirectory = Split-Path -Parent $Executable
    $shortcut.WindowStyle = 7
    $shortcut.Description = 'InputTip'
    $shortcut.Save()
    if (-not (Test-Path -LiteralPath $link -PathType Leaf)) { throw "InputTip startup shortcut was not created: $link" }
    return $link
}

function Set-BootstrapInputTipConfiguration($Context, $Item) {
    # InputTip stores cursorActive and launchAtStartup in data/config.ini next to
    # the portable exe, and applies cursor styles through SetSystemCursor rather
    # than the Cursors registry key. The app rewrites the file on exit, so it is
    # stopped first and restarted afterwards.
    $config = Get-BootstrapObjectProperty $Item 'inputTipConfig'
    if ($null -eq $config) { return [pscustomobject]@{ status = 'skipped'; message = 'No InputTip configuration requested'; details = $null } }
    if ($Context.DryRun) {
        return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: InputTip configuration not applied'; details = $null }
    }
    $exe = Get-BootstrapInputTipExecutable
    if ([string]::IsNullOrWhiteSpace($exe)) {
        return [pscustomobject]@{ status = 'manual_required'; message = 'InputTip.exe was not found in the WinGet package directory'; details = $null }
    }
    $directory = Split-Path -Parent $exe
    $ini = Join-Path (Join-Path $directory 'data') 'config.ini'
    $evidence = [ordered]@{ executable = $exe; config = $ini; startup = $null }
    foreach ($process in @(Get-Process -Name 'InputTip' -ErrorAction SilentlyContinue)) {
        try { $process | Stop-Process -Force -ErrorAction Stop } catch { }
    }
    Start-Sleep -Milliseconds 400
    # InputTip unpacks its updater into %TEMP% on every start with FileInstall's
    # overwrite flag. A leftover copy from an aborted run makes that call fail
    # during startup, which kills the process before any cursor work happens.
    $updater = Join-Path $env:TEMP 'abgox.InputTip.updater.exe'
    foreach ($stale in @($updater, "$updater.tmp")) {
        if (Test-Path -LiteralPath $stale) {
            try { Remove-Item -LiteralPath $stale -Force -ErrorAction Stop; $evidence.updaterCleared = $stale } catch { }
        }
    }
    $cursorActive = Get-BootstrapObjectProperty $config 'cursorActive'
    if ($null -ne $cursorActive -and [bool]$cursorActive) {
        Set-BootstrapInputTipIniValue $ini 'cursorActive' '1'
        $evidence.cursorActive = '1'
    }
    $startupMode = [string](Get-BootstrapObjectProperty $config 'launchAtStartup')
    if ($startupMode -eq 'startup-folder') {
        Set-BootstrapInputTipIniValue $ini 'launchAtStartup' '2'
        $evidence.startup = Install-BootstrapInputTipStartupShortcut $exe
    }
    # Start, then give the unpack and update check time to finish: a FileInstall
    # failure exits within the first second, so a short stable-run window is
    # enough to prove the process survived startup.
    Start-Process -FilePath $exe -WorkingDirectory $directory -ErrorAction Stop | Out-Null
    $running = $false
    for ($attempt = 0; $attempt -lt 8; $attempt++) {
        Start-Sleep -Milliseconds 500
        if (@(Get-Process -Name 'InputTip' -ErrorAction SilentlyContinue).Count -eq 0) { $running = $false; break }
        $running = $true
    }
    $evidence.running = $running
    if (-not $running) {
        return [pscustomobject]@{ status = 'manual_required'; message = 'InputTip configuration was written but the process did not stay running'; details = [pscustomobject]$evidence }
    }
    return [pscustomobject]@{ status = 'completed'; message = 'InputTip cursor styles and startup enabled'; details = [pscustomobject]$evidence }
}

function Get-BootstrapItemProvider($Item) {
    $provider = [string](Get-BootstrapObjectProperty $Item 'provider')
    if (-not [string]::IsNullOrWhiteSpace($provider)) { return $provider }
    return [string](Get-BootstrapObjectProperty $Item 'mode')
}

function Get-BootstrapPackageItemKey($Item) {
    $id = [string](Get-BootstrapObjectProperty $Item 'id')
    if (-not [string]::IsNullOrWhiteSpace($id)) { return $id }
    return ('builtin/{0}/{1}' -f (Get-BootstrapItemProvider $Item), [string](Get-BootstrapObjectProperty $Item 'name'))
}

function Assert-BootstrapUniquePackageItems($Items) {
    $all = @($Items)
    $emptyNames = @($all | Where-Object { [string]::IsNullOrWhiteSpace([string](Get-BootstrapObjectProperty $_ 'name')) })
    if ($emptyNames.Count -gt 0) { throw 'Bootstrap package plan contains an item without a name' }
    foreach ($field in @('name')) {
        $duplicates = @($all | Group-Object -Property $field | Where-Object { $_.Count -gt 1 })
        if ($duplicates.Count -gt 0) { throw "Bootstrap package plan contains duplicate $field values: $($duplicates.Name -join ', ')" }
    }
    $keys = @{}
    foreach ($item in $all) {
        $key = Get-BootstrapPackageItemKey $item
        if ($keys.ContainsKey($key)) { throw "Bootstrap package plan contains duplicate package key: $key" }
        $keys[$key] = $true
    }
    $wingetIds = @($all | Where-Object { -not [string]::IsNullOrWhiteSpace([string](Get-BootstrapObjectProperty $_ 'wingetId')) } | ForEach-Object { [string](Get-BootstrapObjectProperty $_ 'wingetId') })
    $duplicateWingetIds = @($wingetIds | Group-Object | Where-Object { $_.Count -gt 1 })
    if ($duplicateWingetIds.Count -gt 0) { throw "Bootstrap package plan contains duplicate WinGet IDs: $($duplicateWingetIds.Name -join ', ')" }
}

function Get-BootstrapPackagePlanRecord($Plan) {
    $items = @($Plan.items | ForEach-Object {
        [ordered]@{
            key = Get-BootstrapPackageItemKey $_
            name = [string](Get-BootstrapObjectProperty $_ 'name')
            provider = Get-BootstrapItemProvider $_
            executionContext = Get-BootstrapItemExecutionContext $_
            source = [string](Get-BootstrapObjectProperty $_ 'source')
            version = [string](Get-BootstrapObjectProperty $_ 'version')
            wingetId = [string](Get-BootstrapObjectProperty $_ 'wingetId')
        }
    })
    return [ordered]@{
        format = 1
        hash = [string]$Plan.hash
        extensionManifests = @($Plan.extensionManifests)
        itemCount = $items.Count
        items = $items
    }
}

function Get-BootstrapSha256FromBytes([byte[]]$Bytes) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return (([BitConverter]::ToString($sha.ComputeHash($Bytes))) -replace '-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Read-BootstrapExtensionManifestDocument([string]$Path) {
    $full = Assert-BootstrapPlainExistingFile $Path 'Bootstrap extension manifest'
    $length = (Get-Item -LiteralPath $full -Force -ErrorAction Stop).Length
    if ($length -le 0) { throw "Bootstrap extension manifest is empty: $full" }
    if ($length -gt 262144) { throw "Bootstrap extension manifest is too large: $full" }
    $bytes = [IO.File]::ReadAllBytes($full)
    if ($bytes.Length -eq 0) { throw "Bootstrap extension manifest is empty: $full" }
    if ($bytes.Length -gt 262144) { throw "Bootstrap extension manifest is too large: $full" }
    $offset = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $offset = 3 }
    try {
        $encoding = New-Object Text.UTF8Encoding($false, $true)
        $text = $encoding.GetString($bytes, $offset, $bytes.Length - $offset)
        Assert-BootstrapJsonHasNoDuplicateObjectFields $text "Bootstrap extension manifest: $full"
        $manifest = $text | ConvertFrom-Json -ErrorAction Stop
    } catch {
        throw "Bootstrap extension manifest is not valid UTF-8 JSON: $full ($($_.Exception.Message))"
    }
    return [pscustomobject]@{ path = $full; sha256 = Get-BootstrapSha256FromBytes $bytes; manifest = $manifest }
}

function Get-BootstrapExtensionManifestRecords($Items) {
    $records = @{}
    foreach ($item in @($Items)) {
        $path = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'extensionManifest') 'Bootstrap extension plan manifest path' 32767
        $extensionId = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'extensionId') 'Bootstrap extension plan extension ID' 64
        $sha256 = ConvertTo-BootstrapSha256Hex ([string](Get-BootstrapObjectProperty $item 'extensionManifestSha256')) 'Bootstrap extension plan manifest SHA-256'
        if ($records.ContainsKey($path)) {
            if ([string]$records[$path].sha256 -cne $sha256 -or [string]$records[$path].id -cne $extensionId) {
                throw "Bootstrap extension manifest changed while being parsed: $path"
            }
            continue
        }
        $records[$path] = [ordered]@{ id = $extensionId; path = $path; sha256 = $sha256 }
    }
    return @(Sort-BootstrapExtensionManifestRecords @($records.Values))
}

function Assert-BootstrapNormalizedExtensionItems($Items, $ExtensionManifests) {
    $manifestHashes = @{}
    $allItems = @($Items)
    if ($allItems.Count -eq 0 -or $allItems.Count -gt 256) { throw 'Bootstrap extension plan has an invalid item count' }
    foreach ($record in @($ExtensionManifests)) {
        Assert-BootstrapJsonObject $record 'Bootstrap extension plan manifest record' | Out-Null
        Assert-BootstrapAllowedObjectFields $record @('id', 'path', 'sha256') 'Bootstrap extension plan manifest record'
        $id = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $record 'id') 'Bootstrap extension plan manifest ID' 64
        $path = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $record 'path') 'Bootstrap extension plan manifest path' 32767
        $sha256 = ConvertTo-BootstrapSha256Hex ([string](Get-BootstrapObjectProperty $record 'sha256')) 'Bootstrap extension plan manifest SHA-256'
        if ($id -cnotmatch '^[a-z][a-z0-9-]{0,63}$') { throw 'Bootstrap extension plan has an invalid manifest ID' }
        if ($manifestHashes.ContainsKey($path)) { throw "Bootstrap extension plan has duplicate manifest records: $path" }
        $manifestHashes[$path] = [pscustomobject]@{ id = $id; sha256 = $sha256 }
    }
    if ($manifestHashes.Count -eq 0) { throw 'Bootstrap extension plan has no manifest provenance' }
    foreach ($item in $allItems) {
        Assert-BootstrapJsonObject $item 'Bootstrap extension plan item' | Out-Null
        $id = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'id') 'Bootstrap extension plan item ID' 129
        $extensionId = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'extensionId') 'Bootstrap extension plan extension ID' 64
        $path = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'extensionManifest') 'Bootstrap extension plan manifest path' 32767
        $manifestSha256 = ConvertTo-BootstrapSha256Hex ([string](Get-BootstrapObjectProperty $item 'extensionManifestSha256')) 'Bootstrap extension plan manifest SHA-256'
        $name = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'name') 'Bootstrap extension plan item name' 160
        $provider = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'provider') 'Bootstrap extension plan item provider' 64
        $itemExecutionContext = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'executionContext') 'Bootstrap extension plan execution context' 16
        $architecture = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'architecture') 'Bootstrap extension plan architecture' 16
        if ($id -cnotmatch '^[a-z][a-z0-9-]{0,63}/[a-z][a-z0-9-]{0,63}$' -or $extensionId -cnotmatch '^[a-z][a-z0-9-]{0,63}$' -or
            -not $manifestHashes.ContainsKey($path) -or $manifestSha256 -cne [string]$manifestHashes[$path].sha256 -or
            $extensionId -cne [string]$manifestHashes[$path].id) {
            throw "Bootstrap extension plan item has invalid identity/provenance: $name"
        }
        if ([string](Get-BootstrapObjectProperty $item 'mode') -cne $provider -or $itemExecutionContext -cnotin @('elevated', 'user') -or
            $architecture -cnotin @('x64', 'all')) {
            throw "Bootstrap extension plan item has invalid provider metadata: $name"
        }
        switch ($provider) {
            'winget' {
                Assert-BootstrapAllowedObjectFields $item @('id', 'extensionId', 'extensionManifest', 'extensionManifestSha256', 'name', 'provider', 'mode', 'version', 'architecture', 'executionContext', 'source', 'checksum', 'silentInstallArgs', 'uninstallCommand', 'verification', 'cleanupMode', 'wingetId', 'wingetSource', 'installTimeoutSeconds') 'Bootstrap extension WinGet plan item'
                $wingetId = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'wingetId') "Bootstrap extension WinGet ID for $name" 128
                $wingetSource = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'wingetSource') "Bootstrap extension WinGet source for $name" 16
                if ($wingetId -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$' -or $wingetSource -notin @('winget', 'msstore') -or
                    [string](Get-BootstrapObjectProperty $item 'version') -cne 'winget-latest-stable' -or
                    [string](Get-BootstrapObjectProperty $item 'source') -cne "$wingetSource`:$wingetId" -or
                    [string](Get-BootstrapObjectProperty $item 'checksum') -cne 'winget-source-signed' -or
                    [string](Get-BootstrapObjectProperty $item 'cleanupMode') -cne 'winget-uninstall-if-new') {
                    throw "Bootstrap extension WinGet plan item has an invalid source contract: $name"
                }
                $scope = if ($itemExecutionContext -eq 'user') { 'user' } else { 'machine' }
                $expectedInstall = @('--silent', '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity', '--scope', $scope)
                if (@(Get-BootstrapObjectProperty $item 'silentInstallArgs').Count -ne $expectedInstall.Count -or
                    (@(Get-BootstrapObjectProperty $item 'silentInstallArgs') -join "`n") -cne ($expectedInstall -join "`n")) {
                    throw "Bootstrap extension WinGet plan item has unsafe install arguments: $name"
                }
                $timeout = ConvertTo-BootstrapBoundedInteger (Get-BootstrapObjectProperty $item 'installTimeoutSeconds') "Bootstrap extension WinGet timeout for $name" 1 900
                $uninstall = Assert-BootstrapJsonObject (Get-BootstrapObjectProperty $item 'uninstallCommand') "Bootstrap extension WinGet cleanup contract for $name"
                $verification = Assert-BootstrapJsonObject (Get-BootstrapObjectProperty $item 'verification') "Bootstrap extension WinGet verification contract for $name"
                Assert-BootstrapAllowedObjectFields $uninstall @('type', 'args') "Bootstrap extension WinGet cleanup contract for $name"
                Assert-BootstrapAllowedObjectFields $verification @('type', 'command', 'expected') "Bootstrap extension WinGet verification contract for $name"
                $uninstallArgs = @(Get-BootstrapJsonObjectArray $uninstall 'args' "Bootstrap extension WinGet cleanup arguments for $name")
                if (@($uninstallArgs | Where-Object { $_ -isnot [string] }).Count -gt 0 -or
                    [string](Get-BootstrapObjectProperty $uninstall 'type') -cne 'winget' -or
                    ($uninstallArgs -join "`n") -cne (@('uninstall', '--id', '{wingetId}', '--exact', '--silent', '--accept-source-agreements', '--disable-interactivity') -join "`n") -or
                    [string](Get-BootstrapObjectProperty $verification 'type') -cne 'winget-list' -or
                    [string](Get-BootstrapObjectProperty $verification 'command') -cne $wingetId -or
                    [string](Get-BootstrapObjectProperty $verification 'expected') -cne 'installed in winget list') {
                    throw "Bootstrap extension WinGet plan item has an invalid cleanup/verification contract: $name"
                }
            }
            'manual' {
                Assert-BootstrapAllowedObjectFields $item @('id', 'extensionId', 'extensionManifest', 'extensionManifestSha256', 'name', 'provider', 'mode', 'version', 'architecture', 'executionContext', 'source', 'checksum', 'silentInstallArgs', 'uninstallCommand', 'verification', 'cleanupMode', 'reason') 'Bootstrap extension manual plan item'
                $reason = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'reason') "Bootstrap extension manual reason for $name" 1024
                $uninstall = Assert-BootstrapJsonObject (Get-BootstrapObjectProperty $item 'uninstallCommand') "Bootstrap extension manual cleanup contract for $name"
                $verification = Assert-BootstrapJsonObject (Get-BootstrapObjectProperty $item 'verification') "Bootstrap extension manual verification contract for $name"
                Assert-BootstrapAllowedObjectFields $uninstall @('type', 'args') "Bootstrap extension manual cleanup contract for $name"
                Assert-BootstrapAllowedObjectFields $verification @('type') "Bootstrap extension manual verification contract for $name"
                $installArgs = @(Get-BootstrapJsonObjectArray $item 'silentInstallArgs' "Bootstrap extension manual install arguments for $name")
                $uninstallArgs = @(Get-BootstrapJsonObjectArray $uninstall 'args' "Bootstrap extension manual cleanup arguments for $name")
                if ($itemExecutionContext -ne 'elevated' -or [string](Get-BootstrapObjectProperty $item 'version') -cne 'manual-review' -or
                    [string](Get-BootstrapObjectProperty $item 'source') -cnotmatch '^manual:[a-z0-9][a-z0-9._/-]{0,191}$' -or
                    [string](Get-BootstrapObjectProperty $item 'checksum') -cne 'manual-review' -or
                    [string](Get-BootstrapObjectProperty $item 'cleanupMode') -cne 'manual' -or
                    $installArgs.Count -ne 0 -or $uninstallArgs.Count -ne 0 -or
                    [string](Get-BootstrapObjectProperty $uninstall 'type') -cne 'manual' -or
                    [string](Get-BootstrapObjectProperty $verification 'type') -cne 'manual') {
                    throw "Bootstrap extension manual plan item has an invalid contract: $name"
                }
            }
            default { throw "Bootstrap extension plan uses an unavailable provider: $provider" }
        }
    }
    Assert-BootstrapExtensionProviderAvailability $Items
    Assert-BootstrapUniquePackageItems $Items
}

function Get-BootstrapExtensionManifestItems([string[]]$ExtensionManifest, [string]$BootstrapRoot) {
    $paths = @(Get-BootstrapExtensionManifestPaths $ExtensionManifest)
    if ($paths.Count -eq 0) { return @() }
    $providers = Get-BootstrapProviderRegistry $BootstrapRoot
    $items = @()
    $extensionIds = @{}
    $extensionItemIds = @{}
    foreach ($path in $paths) {
        $document = Read-BootstrapExtensionManifestDocument $path
        $manifest = $document.manifest
        Assert-BootstrapJsonObject $manifest "Bootstrap extension manifest: $path" | Out-Null
        Assert-BootstrapAllowedObjectFields $manifest @('format', 'id', 'items') 'Bootstrap extension manifest'
        if ((ConvertTo-BootstrapBoundedInteger (Get-BootstrapObjectProperty $manifest 'format') "Bootstrap extension manifest format: $path" 2 2) -ne 2) {
            throw "Bootstrap extension manifest format must be 2: $path"
        }
        $extensionId = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $manifest 'id') "Bootstrap extension manifest ID: $path" 64
        if ($extensionId -cnotmatch '^[a-z][a-z0-9-]{0,63}$') { throw "Bootstrap extension manifest has an invalid id: $path" }
        if ($extensionIds.ContainsKey($extensionId)) { throw "Bootstrap extension manifests reuse id '$extensionId': $path" }
        $extensionIds[$extensionId] = $true
        $declaredItems = @(Get-BootstrapJsonObjectArray $manifest 'items' "Bootstrap extension manifest items: $path")
        if ($declaredItems.Count -eq 0 -or $declaredItems.Count -gt 64) { throw "Bootstrap extension manifest has an invalid item count: $path" }
        foreach ($item in $declaredItems) {
            if ($items.Count -ge 256) { throw 'Bootstrap extension package plan exceeds 256 items' }
            Assert-BootstrapJsonObject $item 'Bootstrap extension manifest item' | Out-Null
            $providerId = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'provider') 'Bootstrap extension item provider' 64
            if (-not $providers.ContainsKey($providerId) -or $providerId -cne [string]$providers[$providerId].id -or
                -not [bool]$providers[$providerId].extensionAllowed) {
                throw "Bootstrap extension item uses an unavailable provider '$providerId'"
            }
            switch ($providerId) {
                'winget' { Assert-BootstrapAllowedObjectFields $item @('id', 'name', 'provider', 'version', 'architecture', 'executionContext', 'source', 'wingetId', 'wingetSource', 'install') 'Bootstrap extension WinGet item' }
                'manual' { Assert-BootstrapAllowedObjectFields $item @('id', 'name', 'provider', 'version', 'architecture', 'executionContext', 'source', 'checksum', 'reason') 'Bootstrap extension manual item' }
                default { throw "Bootstrap extension item uses an unavailable provider '$providerId'" }
            }
            $itemId = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'id') 'Bootstrap extension item ID' 64
            if ($extensionItemIds.ContainsKey($itemId)) { throw "Bootstrap extension manifests reuse item id '$itemId': $path" }
            $extensionItemIds[$itemId] = $true
            $name = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'name') 'Bootstrap extension item name' 160
            if ($itemId -cnotmatch '^[a-z][a-z0-9-]{0,63}$') { throw "Bootstrap extension item has an invalid id: $path" }
            $itemExecutionContext = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'executionContext') "Bootstrap extension execution context for $name" 16
            if ($itemExecutionContext -cnotin @($providers[$providerId].executionContexts)) {
                throw "Bootstrap extension item has an unsupported execution context for provider '$providerId': $name"
            }
            $version = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'version') "Bootstrap extension version for $name" 64
            $source = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'source') "Bootstrap extension source for $name" 256
            $architecture = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'architecture') "Bootstrap extension architecture for $name" 16
            if ($architecture -cnotin @('x64', 'all')) { throw "Bootstrap extension item has an unsupported architecture: $name" }
            $normalized = [ordered]@{
                id = "$extensionId/$itemId"
                extensionId = $extensionId
                extensionManifest = $document.path
                extensionManifestSha256 = $document.sha256
                name = $name
                provider = $providerId
                mode = $providerId
                version = $version
                architecture = $architecture
                executionContext = $itemExecutionContext
                source = $source
                checksum = [string](Get-BootstrapObjectProperty $item 'checksum')
                silentInstallArgs = @()
                uninstallCommand = [ordered]@{ type = 'manual'; args = @() }
                verification = [ordered]@{ type = 'manual' }
                cleanupMode = 'manual'
            }
            if ($normalized.architecture -cnotin @('x64', 'all')) { throw "Bootstrap extension item has an unsupported architecture: $name" }
            switch ($providerId) {
                'winget' {
                    if ($version -cne 'winget-latest-stable') { throw "Bootstrap extension WinGet item must use version=winget-latest-stable: $name" }
                    $wingetId = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'wingetId') "Bootstrap extension WinGet ID for $name" 128
                    if ($wingetId -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$') { throw "Bootstrap extension WinGet item has an invalid package ID: $name" }
                    $wingetSource = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'wingetSource') "Bootstrap extension WinGet source for $name" 16
                    if ($wingetSource -cnotin @('winget', 'msstore')) { throw "Bootstrap extension WinGet item has an invalid source: $name" }
                    if ($source -cne "$wingetSource`:$wingetId") { throw "Bootstrap extension WinGet source must match provider and package ID: $name" }
                    $install = Assert-BootstrapJsonObject (Get-BootstrapObjectProperty $item 'install') "Bootstrap extension WinGet install contract for $name"
                    Assert-BootstrapAllowedObjectFields $install @('scope', 'silent', 'timeoutSeconds') "Bootstrap extension WinGet install contract for $name"
                    $scope = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $install 'scope') "Bootstrap extension WinGet install scope for $name" 16
                    if ($scope -cnotin @('machine', 'user')) { throw "Bootstrap extension WinGet item has an invalid install scope: $name" }
                    if ($itemExecutionContext -eq 'user' -and $scope -ne 'user') { throw "Bootstrap extension user WinGet item requires scope=user: $name" }
                    if ($itemExecutionContext -eq 'elevated' -and $scope -ne 'machine') { throw "Bootstrap extension elevated WinGet item requires scope=machine: $name" }
                    if (-not (Assert-BootstrapJsonBoolean (Get-BootstrapObjectProperty $install 'silent') "Bootstrap extension WinGet silent contract for $name")) { throw "Bootstrap extension WinGet item must require a silent install: $name" }
                    $timeout = ConvertTo-BootstrapBoundedInteger (Get-BootstrapObjectProperty $install 'timeoutSeconds') "Bootstrap extension WinGet timeout for $name" 1 900
                    $normalized.wingetId = $wingetId
                    $normalized.wingetSource = $wingetSource
                    $normalized.silentInstallArgs = @('--silent', '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity', '--scope', $scope)
                    $normalized.uninstallCommand = [ordered]@{ type = 'winget'; args = @('uninstall', '--id', '{wingetId}', '--exact', '--silent', '--accept-source-agreements', '--disable-interactivity') }
                    $normalized.checksum = 'winget-source-signed'
                    $normalized.verification = [ordered]@{ type = 'winget-list'; command = $wingetId; expected = 'installed in winget list' }
                    $normalized.cleanupMode = 'winget-uninstall-if-new'
                    $normalized.installTimeoutSeconds = [int]$timeout
                }
                'manual' {
                    if ($version -cne 'manual-review') { throw "Bootstrap extension manual item must use version=manual-review: $name" }
                    $normalized['reason'] = Assert-BootstrapRequiredString (Get-BootstrapObjectProperty $item 'reason') "Bootstrap extension manual reason for $name" 1024
                    if ($itemExecutionContext -ne 'elevated') { throw "Bootstrap extension manual item must use elevated context: $name" }
                    if ($source -cnotmatch '^manual:[a-z0-9][a-z0-9._/-]{0,191}$') { throw "Bootstrap extension manual item must use a manual source: $name" }
                    if ($normalized.checksum -ne 'manual-review') { throw "Bootstrap extension manual item must use checksum=manual-review: $name" }
                }
            }
            $items += [pscustomobject]$normalized
        }
    }
    Assert-BootstrapNormalizedExtensionItems $items (Get-BootstrapExtensionManifestRecords $items)
    return $items
}

function Test-BootstrapExtensionPackageItem($Item) {
    return -not [string]::IsNullOrWhiteSpace([string](Get-BootstrapObjectProperty $Item 'extensionManifest'))
}

function Get-BootstrapCanonicalValueSha256($Value) {
    $json = ConvertTo-BootstrapCanonicalJsonText $Value
    return Get-BootstrapSha256FromBytes ([Text.Encoding]::UTF8.GetBytes($json))
}

function Get-BootstrapPackagePlanApprovalItem($Item) {
    $record = [ordered]@{
        key = Get-BootstrapPackageItemKey $Item
        name = [string](Get-BootstrapObjectProperty $Item 'name')
        provider = Get-BootstrapItemProvider $Item
        executionContext = Get-BootstrapItemExecutionContext $Item
        source = [string](Get-BootstrapObjectProperty $Item 'source')
        version = [string](Get-BootstrapObjectProperty $Item 'version')
        architecture = [string](Get-BootstrapObjectProperty $Item 'architecture')
    }
    if (Test-BootstrapExtensionPackageItem $Item) {
        $record.extensionId = [string](Get-BootstrapObjectProperty $Item 'extensionId')
        $record.extensionManifestSha256 = ConvertTo-BootstrapSha256Hex ([string](Get-BootstrapObjectProperty $Item 'extensionManifestSha256')) 'Bootstrap extension manifest SHA-256'
    }
    if ([string](Get-BootstrapItemProvider $Item) -eq 'winget') {
        $record.wingetId = [string](Get-BootstrapObjectProperty $Item 'wingetId')
        $record.wingetSource = [string](Get-BootstrapObjectProperty $Item 'wingetSource')
        $record.installTimeoutSeconds = Get-BootstrapObjectProperty $Item 'installTimeoutSeconds'
        $record.cleanupMode = [string](Get-BootstrapObjectProperty $Item 'cleanupMode')
    }
    if ([string](Get-BootstrapItemProvider $Item) -eq 'manual') {
        $record.reason = [string](Get-BootstrapObjectProperty $Item 'reason')
    }
    return [pscustomobject]$record
}

function Get-BootstrapPackagePlanApprovalManifestRecord($Record) {
    return [pscustomobject][ordered]@{
        id = [string](Get-BootstrapObjectProperty $Record 'id')
        path = [string](Get-BootstrapObjectProperty $Record 'path')
        sha256 = ConvertTo-BootstrapSha256Hex ([string](Get-BootstrapObjectProperty $Record 'sha256')) 'Bootstrap extension manifest SHA-256'
    }
}

function Get-BootstrapPackagePlan($Items, $ExtensionManifests) {
    $allItems = @($Items | Where-Object { $null -ne $_ })
    $records = @($ExtensionManifests | Where-Object { $null -ne $_ })
    $extensionItems = @($allItems | Where-Object { Test-BootstrapExtensionPackageItem $_ })
    if ($records.Count -gt 0) {
        if ($extensionItems.Count -eq 0) { throw 'Bootstrap package plan has extension provenance but no extension items' }
        Assert-BootstrapNormalizedExtensionItems $extensionItems $records
    } elseif ($extensionItems.Count -gt 0) {
        throw 'Bootstrap package plan has extension items without manifest provenance'
    }
    Assert-BootstrapUniquePackageItems $allItems
    $approvalRecords = @(Sort-BootstrapExtensionManifestRecords @($records | ForEach-Object { Get-BootstrapPackagePlanApprovalManifestRecord $_ }))
    $approvalItems = @($allItems | ForEach-Object { Get-BootstrapPackagePlanApprovalItem $_ })
    $payload = [ordered]@{ format = 1; extensionManifests = $approvalRecords; items = $approvalItems }
    $hash = Get-BootstrapCanonicalValueSha256 $payload
    return [pscustomobject]@{ format = 1; hash = $hash; extensionManifests = $records; items = $allItems }
}

function Assert-BootstrapPackagePlanSnapshotShape($Snapshot, [string]$Path) {
    Assert-BootstrapJsonObject $Snapshot 'Bootstrap package-plan snapshot' | Out-Null
    Assert-BootstrapAllowedObjectFields $Snapshot @('format', 'kind', 'runId', 'ownerSid', 'createdAt', 'profile', 'approvedPlan', 'plan') 'Bootstrap package-plan snapshot'
    if ((ConvertTo-BootstrapBoundedInteger (Get-BootstrapObjectProperty $Snapshot 'format') 'Bootstrap package-plan snapshot format' 1 1) -ne 1 -or
        [string](Get-BootstrapObjectProperty $Snapshot 'kind') -cne 'windows-bootstrap-package-plan') {
        throw "Bootstrap package-plan snapshot format is invalid: $Path"
    }
    $plan = Get-BootstrapObjectProperty $Snapshot 'plan'
    Assert-BootstrapJsonObject $plan 'Bootstrap package-plan snapshot plan' | Out-Null
    Assert-BootstrapAllowedObjectFields $plan @('format', 'hash', 'extensionManifests', 'items') 'Bootstrap package-plan snapshot plan'
    if ((ConvertTo-BootstrapBoundedInteger (Get-BootstrapObjectProperty $plan 'format') 'Bootstrap package-plan snapshot plan format' 1 1) -ne 1) {
        throw "Bootstrap package-plan snapshot plan is invalid: $Path"
    }
    Get-BootstrapJsonObjectArray $plan 'extensionManifests' 'Bootstrap package-plan snapshot extension manifests' | Out-Null
    Get-BootstrapJsonObjectArray $plan 'items' 'Bootstrap package-plan snapshot items' | Out-Null
    return $plan
}

function Write-BootstrapPackagePlanSnapshot([string]$RunId, [string]$Profile, $Plan, [string]$ApprovedPlan) {
    if (-not (Test-BootstrapRunId $RunId)) { throw "Invalid bootstrap package-plan run ID: $RunId" }
    if ($Profile -cne 'Extension') { throw 'Bootstrap package-plan snapshots are only valid for Profile Extension' }
    $normalizedApproval = ConvertTo-BootstrapSha256Hex $ApprovedPlan 'Bootstrap package-plan approval hash'
    $reconstructed = Get-BootstrapPackagePlan @($Plan.items) @($Plan.extensionManifests)
    if (@($reconstructed.items | Where-Object { -not (Test-BootstrapExtensionPackageItem $_) }).Count -gt 0 -or
        -not (Test-BootstrapApprovedPackagePlan $normalizedApproval $reconstructed)) {
        throw 'Bootstrap package plan approval does not match the planned extension hash'
    }
    $ownerSid = Get-BootstrapCurrentUserSid
    $root = Ensure-BootstrapPlainDirectory (Get-BootstrapUserPhaseStateRoot $RunId)
    Protect-BootstrapUserPhaseRoot $root $ownerSid | Out-Null
    if (-not (Test-BootstrapUserPhasePathSecurity $root $ownerSid -RequireProtectedDacl)) {
        throw "Bootstrap package-plan root owner or DACL does not match the required policy: $root"
    }
    $path = Assert-BootstrapPlainPath (Join-Path $root 'package-plan.json')
    $snapshot = [ordered]@{
        format = 1
        kind = 'windows-bootstrap-package-plan'
        runId = $RunId.ToLowerInvariant()
        ownerSid = $ownerSid
        createdAt = [DateTime]::UtcNow.ToString('o')
        profile = $Profile
        approvedPlan = $normalizedApproval
        plan = [ordered]@{
            format = [int]$reconstructed.format
            hash = [string]$reconstructed.hash
            extensionManifests = @($reconstructed.extensionManifests)
            items = @($reconstructed.items)
        }
    }
    Write-BootstrapJson $path $snapshot
    Protect-BootstrapUserPhaseHandoff $path $ownerSid | Out-Null
    if (-not (Test-BootstrapUserPhasePathSecurity $path $ownerSid -RequireProtectedDacl)) {
        throw "Bootstrap package-plan snapshot owner or DACL does not match the required policy: $path"
    }
    $verified = Read-BootstrapPackagePlanSnapshot $path $RunId $Profile $normalizedApproval @()
    if ([string]$verified.hash -cne [string]$reconstructed.hash) { throw "Bootstrap package-plan snapshot verification failed: $path" }
    return $path
}

function Read-BootstrapPackagePlanSnapshot([string]$Path, [string]$RunId, [string]$ExpectedProfile, [string]$ApprovedPlan, $ExpectedBuiltInItems) {
    if (-not (Test-BootstrapRunId $RunId)) { throw "Invalid bootstrap package-plan run ID: $RunId" }
    if ($ExpectedProfile -cne 'Extension') { throw 'Bootstrap package-plan snapshots are only valid for Profile Extension' }
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'Bootstrap package-plan snapshot path is missing' }
    $normalizedApproval = ConvertTo-BootstrapSha256Hex $ApprovedPlan 'Bootstrap package-plan approval hash'
    $ownerSid = Get-BootstrapCurrentUserSid
    $expectedRoot = Get-BootstrapUserPhaseStateRoot $RunId
    $expectedPath = Join-Path $expectedRoot 'package-plan.json'
    $fullPath = Assert-BootstrapPlainExistingFile $Path 'Bootstrap package-plan snapshot'
    if ([IO.Path]::GetFullPath($fullPath) -ine [IO.Path]::GetFullPath($expectedPath)) {
        throw "Bootstrap package-plan snapshot path is not current-run user-phase storage: $fullPath"
    }
    if (-not (Test-BootstrapUserPhasePathSecurity $expectedRoot $ownerSid -RequireProtectedDacl) -or
        -not (Test-BootstrapUserPhasePathSecurity $fullPath $ownerSid -RequireProtectedDacl)) {
        throw "Bootstrap package-plan snapshot root, owner, or DACL does not match the required policy: $fullPath"
    }
    $snapshotLength = (Get-Item -LiteralPath $fullPath -Force -ErrorAction Stop).Length
    if ($snapshotLength -le 0 -or $snapshotLength -gt 16777216) {
        throw "Bootstrap package-plan snapshot has an invalid size: $fullPath"
    }
    $snapshot = Read-BootstrapJson $fullPath
    $storedPlan = Assert-BootstrapPackagePlanSnapshotShape $snapshot $fullPath
    $snapshotRunId = [string](Get-BootstrapObjectProperty $snapshot 'runId')
    $snapshotOwnerSid = [string](Get-BootstrapObjectProperty $snapshot 'ownerSid')
    $snapshotProfile = [string](Get-BootstrapObjectProperty $snapshot 'profile')
    if ($snapshotRunId -cne $RunId.ToLowerInvariant() -or $snapshotOwnerSid -cne $ownerSid -or $snapshotProfile -cne $ExpectedProfile) {
        throw "Bootstrap package-plan snapshot provenance does not match current run: $fullPath"
    }
    $snapshotApproval = ConvertTo-BootstrapSha256Hex ([string](Get-BootstrapObjectProperty $snapshot 'approvedPlan')) 'Bootstrap package-plan snapshot approval hash'
    if ($snapshotApproval -cne $normalizedApproval) { throw "Bootstrap package-plan snapshot approval does not match invocation: $fullPath" }
    try {
        $createdAt = ConvertTo-BootstrapUtcDateTime (Get-BootstrapObjectProperty $snapshot 'createdAt')
        $age = [DateTime]::UtcNow - $createdAt
        if ($age.TotalHours -gt 24 -or $age.TotalMinutes -lt -5) { throw 'snapshot is stale or has a future timestamp' }
    } catch { throw "Bootstrap package-plan snapshot timestamp is invalid: $($_.Exception.Message)" }
    $storedHash = ConvertTo-BootstrapSha256Hex ([string](Get-BootstrapObjectProperty $storedPlan 'hash')) 'Bootstrap package-plan snapshot plan hash'
    $storedItems = @(Get-BootstrapJsonObjectArray $storedPlan 'items' 'Bootstrap package-plan snapshot items')
    $extensionItems = @($storedItems | Where-Object { Test-BootstrapExtensionPackageItem $_ })
    $storedBuiltIns = @($storedItems | Where-Object { -not (Test-BootstrapExtensionPackageItem $_) })
    if ($extensionItems.Count -eq 0) { throw "Bootstrap package-plan snapshot has no extension items: $fullPath" }
    if ((Get-BootstrapCanonicalValueSha256 $storedBuiltIns) -cne (Get-BootstrapCanonicalValueSha256 @($ExpectedBuiltInItems))) {
        throw "Bootstrap package-plan snapshot built-in items do not match current selected manifests: $fullPath"
    }
    $manifestRecords = @(Get-BootstrapJsonObjectArray $storedPlan 'extensionManifests' 'Bootstrap package-plan snapshot extension manifests')
    $reconstructed = Get-BootstrapPackagePlan (@($ExpectedBuiltInItems) + $extensionItems) $manifestRecords
    if ($storedHash -cne [string]$reconstructed.hash -or -not (Test-BootstrapApprovedPackagePlan $normalizedApproval $reconstructed)) {
        throw "Bootstrap package-plan snapshot hash does not match its approved plan: $fullPath"
    }
    return $reconstructed
}

function Test-BootstrapApprovedPackagePlan([string]$ApprovedPlan, $Plan) {
    try {
        if ($null -eq $Plan) { return $false }
        $approved = ConvertTo-BootstrapSha256Hex $ApprovedPlan 'Bootstrap package-plan approval hash'
        $planned = ConvertTo-BootstrapSha256Hex ([string](Get-BootstrapObjectProperty $Plan 'hash')) 'Bootstrap package-plan hash'
        return $approved -ceq $planned
    } catch {
        return $false
    }
}

function Get-BootstrapExtensionResumePlanReference($State, [string]$SnapshotPath = '', [string]$ApprovedPlan = '') {
    if ($null -eq $State) { throw 'Bootstrap extension Resume has no persisted state' }
    $storedPlan = Get-BootstrapObjectProperty $State 'packagePlan'
    $storedPath = [string](Get-BootstrapObjectProperty $storedPlan 'snapshotPath')
    if ([string]::IsNullOrWhiteSpace($storedPath)) {
        throw 'Bootstrap extension Resume state has no protected package-plan snapshot path'
    }
    $storedApproval = ConvertTo-BootstrapSha256Hex ([string](Get-BootstrapObjectProperty $storedPlan 'hash')) 'Bootstrap extension Resume package-plan hash'
    try { $storedFullPath = [IO.Path]::GetFullPath($storedPath) } catch {
        throw "Bootstrap extension Resume state has an invalid package-plan snapshot path: $storedPath"
    }
    if (-not [string]::IsNullOrWhiteSpace($SnapshotPath)) {
        try { $requestedFullPath = [IO.Path]::GetFullPath($SnapshotPath) } catch {
            throw "Bootstrap extension Resume received an invalid package-plan snapshot path: $SnapshotPath"
        }
        if ($requestedFullPath -ine $storedFullPath) {
            throw 'Bootstrap extension Resume snapshot path does not match persisted state'
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($ApprovedPlan) -and
        (ConvertTo-BootstrapSha256Hex $ApprovedPlan 'Bootstrap extension Resume approval hash') -cne $storedApproval) {
        throw 'Bootstrap extension Resume approval hash does not match persisted state'
    }
    return [pscustomobject]@{ snapshotPath = $storedFullPath; approvePlan = $storedApproval }
}

function Get-BootstrapManifestItems([string]$ManifestDirectory, [string[]]$Files) {
    $items = @()
    $required = @('version', 'architecture', 'silentInstallArgs', 'uninstallCommand', 'source', 'checksum', 'verification')
    foreach ($file in $Files) {
        $path = Join-Path $ManifestDirectory $file
        $manifest = Read-BootstrapJson $path
        if ($null -eq $manifest -or $manifest.format -ne 1) { throw "Invalid bootstrap package manifest: $path" }
        foreach ($item in @($manifest.items)) {
            if ([string]::IsNullOrWhiteSpace([string]$item.name)) { throw "Package manifest item has no name: $path" }
            if ([string]::IsNullOrWhiteSpace([string]$item.mode)) { throw "Package manifest item has no mode: $($item.name)" }
            foreach ($field in $required) {
                if ($null -eq $item.PSObject.Properties[$field]) { throw "Package manifest item is missing '$field': $($item.name)" }
            }
            if ([string]$item.architecture -notin @('x64', 'all')) { throw "Unsupported package architecture for $($item.name): $($item.architecture)" }
            if ([string]::IsNullOrWhiteSpace([string]$item.version)) { throw "Package manifest item has no version policy: $($item.name)" }
            if ([string]::IsNullOrWhiteSpace([string]$item.source)) { throw "Package manifest item has no source: $($item.name)" }
            if ([string]::IsNullOrWhiteSpace([string]$item.checksum)) { throw "Package manifest item has no checksum/verification policy: $($item.name)" }
            if ($item.silentInstallArgs -is [string] -or $null -eq $item.silentInstallArgs) { throw "Package manifest item has invalid silentInstallArgs: $($item.name)" }
            if ($null -eq $item.uninstallCommand -or $item.uninstallCommand -is [string] -or [string]::IsNullOrWhiteSpace([string]$item.uninstallCommand.type)) { throw "Package manifest item has invalid uninstallCommand: $($item.name)" }
            if ($null -eq $item.uninstallCommand.args) { throw "Package manifest item uninstallCommand has no args: $($item.name)" }
            if ($null -eq $item.verification -or $item.verification -is [string] -or [string]::IsNullOrWhiteSpace([string]$item.verification.type)) { throw "Package manifest item has no verification metadata: $($item.name)" }
            if ($item.mode -eq 'winget' -and [string]::IsNullOrWhiteSpace([string]$item.wingetId)) { throw "WinGet item has no package ID: $($item.name)" }
            if ($item.mode -eq 'winget' -and $null -ne $item.PSObject.Properties['wingetSource'] -and [string]$item.wingetSource -notin @('winget', 'msstore')) { throw "Unsupported WinGet source for $($item.name): $($item.wingetSource)" }
            $itemExecutionContext = Get-BootstrapItemExecutionContext $item
            if ($itemExecutionContext -notin @('elevated', 'user')) { throw "Unsupported execution context for $($item.name): $itemExecutionContext" }
            if ($itemExecutionContext -eq 'user' -and [string]$item.mode -eq 'winget' -and
                -not (Test-BootstrapWinGetUserScope -InstallArguments @($item.silentInstallArgs))) {
                throw "User-context WinGet item requires --scope user: $($item.name)"
            }
            if ($item.mode -eq 'manual' -and [string]::IsNullOrWhiteSpace([string](Get-BootstrapObjectProperty $item 'reason'))) { throw "Manual item has no reason: $($item.name)" }
            if ($item.mode -eq 'appinstaller') {
                $feedUri = [string](Get-BootstrapObjectProperty $item 'uri')
                if ([string]::IsNullOrWhiteSpace($feedUri) -or $feedUri -notmatch '(?i)^https://') { throw "AppInstaller item has no HTTPS uri: $($item.name)" }
                if ([string]::IsNullOrWhiteSpace([string](Get-BootstrapObjectProperty $item 'packageName'))) { throw "AppInstaller item has no packageName: $($item.name)" }
                if ([string]::IsNullOrWhiteSpace([string](Get-BootstrapObjectProperty $item 'publisher'))) { throw "AppInstaller item has no publisher: $($item.name)" }
                # The feed decides the download and switches; arbitrary extra
                # arguments would bypass that contract.
                if (@($item.silentInstallArgs).Count -ne 0) { throw "AppInstaller item must not declare installer arguments: $($item.name)" }
            }
            $locationSupport = [string](Get-BootstrapObjectProperty $item 'locationSupport')
            if (-not [string]::IsNullOrWhiteSpace($locationSupport) -and $locationSupport -notin @('inno', 'msi', 'nsis', 'exe', 'portable', 'none')) { throw "Unsupported install location type for $($item.name): $locationSupport" }
            $installVolume = [string](Get-BootstrapObjectProperty $item 'installVolume')
            if (-not [string]::IsNullOrWhiteSpace($installVolume)) {
                if ([string]$item.mode -ne 'appinstaller') { throw "installVolume is only supported for AppInstaller items: $($item.name)" }
                if ($installVolume -notmatch '^[A-Za-z]:\\WindowsApps$') { throw "AppInstaller installVolume must use a Drive:\WindowsApps path: $($item.name)" }
            }
            if ([string]$item.mode -eq 'download' -and -not [string]::IsNullOrWhiteSpace([string](Get-BootstrapObjectProperty $item 'installLocation'))) {
                if ([string](Get-BootstrapObjectProperty $item 'installerType') -ne 'nsis' -or $locationSupport -ne 'nsis' -or [string]::IsNullOrWhiteSpace([string](Get-BootstrapObjectProperty $item 'locationProbe'))) {
                    throw "Download installLocation requires an NSIS installer, locationSupport 'nsis', and locationProbe: $($item.name)"
                }
            }
            if ($item.mode -eq 'download') {
                $downloadUrl = [string](Get-BootstrapObjectProperty $item 'url')
                if ([string]::IsNullOrWhiteSpace($downloadUrl) -or $downloadUrl -notmatch '(?i)^https://') { throw "Download item has no HTTPS url: $($item.name)" }
                if ([string]$item.checksum -notmatch '(?i)^sha256:[0-9a-f]{64}$') { throw "Download item needs a sha256 checksum: $($item.name)" }
                if ([string]$item.uninstallCommand.type -ne 'registry-uninstall') { throw "Download item needs a registry-uninstall contract: $($item.name)" }
                if ([string]$item.verification.type -ne 'uninstall-registry' -or [string]::IsNullOrWhiteSpace([string]$item.verification.command)) { throw "Download item needs an uninstall-registry verification target: $($item.name)" }
            }
            if ($item.mode -eq 'portable-handoff') {
                $downloadUrl = [string](Get-BootstrapObjectProperty $item 'url')
                if ($itemExecutionContext -ne 'user') { throw "Portable handoff must use the user execution context: $($item.name)" }
                if ([string]::IsNullOrWhiteSpace($downloadUrl) -or $downloadUrl -notmatch '(?i)^https://') { throw "Portable handoff has no HTTPS url: $($item.name)" }
                if ([string]$item.checksum -notmatch '(?i)^sha256:[0-9a-f]{64}$') { throw "Portable handoff needs a sha256 checksum: $($item.name)" }
                if (@($item.silentInstallArgs).Count -ne 0) { throw "Portable handoff must not declare unattended installer arguments: $($item.name)" }
                if ([string]$item.uninstallCommand.type -ne 'manual') { throw "Portable handoff has an invalid uninstall contract: $($item.name)" }
                if ([string]::IsNullOrWhiteSpace([string](Get-BootstrapObjectProperty $item 'reason'))) { throw "Portable handoff has no interactive-boundary reason: $($item.name)" }
                if ([string]$item.verification.type -ne 'portable-layout' -or
                    -not (Test-BootstrapSafeRelativePath ([string](Get-BootstrapObjectProperty $item.verification 'launcher'))) -or
                    -not (Test-BootstrapSafeRelativePath ([string](Get-BootstrapObjectProperty $item.verification 'coreExecutable'))) -or
                    -not (Test-BootstrapSafeRelativePath ([string](Get-BootstrapObjectProperty $item 'portableDirectory')))) {
                    throw "Portable handoff has an invalid layout contract: $($item.name)"
                }
            }
            $items += $item
        }
    }
    return $items
}

function Get-BootstrapOptionalItems([string]$ManifestDirectory) {
    return @(Get-BootstrapManifestItems $ManifestDirectory @('optional.json'))
}

function Resolve-BootstrapOptionalSelection([string[]]$Requested, $Items, [bool]$SelectAll, [bool]$SelectNone) {
    # Selection accepts item names or WinGet IDs, case-insensitively. An empty
    # request means "no explicit selection" and is distinct from the keywords.
    $all = @($Items | Where-Object { $null -ne $_ })
    if ($SelectAll -and $SelectNone) { throw 'Choose either -SelectAll or -SelectNone, not both' }
    if ($SelectAll) { return @($all) }
    if ($SelectNone) { return @() }
    $tokens = @($Requested |
        Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } |
        ForEach-Object { ([string]$_) -split ',' } |
        ForEach-Object { $_.Trim() } |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($tokens.Count -eq 0) { return @() }
    $selected = New-Object Collections.Generic.List[object]
    foreach ($token in $tokens) {
        if ($token -in @('all', '*')) { return @($all) }
        if ($token -in @('none', '-')) { return @() }
        $match = @($all | Where-Object {
            [string](Get-BootstrapObjectProperty $_ 'name') -ieq $token -or
            [string](Get-BootstrapObjectProperty $_ 'wingetId') -ieq $token
        })
        if ($match.Count -eq 0) { throw "Unknown optional package selection: $token" }
        if ($match.Count -gt 1) { throw "Ambiguous optional package selection: $token" }
        if (-not ($selected | Where-Object { (Get-BootstrapPackageItemKey $_) -eq (Get-BootstrapPackageItemKey $match[0]) })) {
            [void]$selected.Add($match[0])
        }
    }
    return $selected.ToArray()
}

function Show-BootstrapOptionalSelectionMenu($Items) {
    # Interactive fallback only. Redirected input returns the default (nothing
    # selected) so an unattended run never blocks waiting for a keypress.
    $all = @($Items)
    if ($all.Count -eq 0) { return @() }
    if ([Console]::IsInputRedirected) { return @() }
    Write-Host ''
    Write-Host 'Optional packages:'
    for ($index = 0; $index -lt $all.Count; $index++) {
        $item = $all[$index]
        $id = [string](Get-BootstrapObjectProperty $item 'wingetId')
        $label = if ([string]::IsNullOrWhiteSpace($id)) { [string]$item.name } else { '{0} ({1})' -f $item.name, $id }
        Write-Host ("  [{0,2}] {1}" -f ($index + 1), $label)
    }
    Write-Host ''
    Write-Host 'Enter numbers separated by commas, "all", or press Enter for none.'
    $answer = Read-Host 'Selection'
    if ([string]::IsNullOrWhiteSpace($answer)) { return @() }
    if ($answer.Trim() -in @('all', 'a', '*')) { return @($all) }
    $chosen = New-Object Collections.Generic.List[object]
    foreach ($piece in @($answer -split '[,\s]+' | Where-Object { $_ })) {
        $number = 0
        if (-not [int]::TryParse($piece, [ref]$number)) { throw "Invalid optional selection entry: $piece" }
        if ($number -lt 1 -or $number -gt $all.Count) { throw "Optional selection out of range: $piece" }
        $item = $all[$number - 1]
        if (-not ($chosen | Where-Object { (Get-BootstrapPackageItemKey $_) -eq (Get-BootstrapPackageItemKey $item) })) {
            [void]$chosen.Add($item)
        }
    }
    return $chosen.ToArray()
}

function Invoke-BootstrapWingetUninstall($Context, $Item, [string]$Winget) {
    $wingetId = [string](Get-BootstrapObjectProperty $Item 'wingetId')
    if ([string]::IsNullOrWhiteSpace($wingetId)) {
        return [pscustomobject]@{ status = 'manual_required'; message = 'WinGet package ID is missing'; details = $Item }
    }
    if ($Context.DryRun) {
        return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: WinGet uninstall not executed'; details = @{ id = $wingetId; dryRun = $true } }
    }
    if ($null -eq $Winget) {
        return [pscustomobject]@{ status = 'failed_uncleaned'; message = 'winget.exe is unavailable'; details = $Item }
    }
    if (-not (Test-BootstrapWingetInstalled $Winget $wingetId)) {
        return [pscustomobject]@{ status = 'skipped'; message = 'Package is not installed'; details = @{ id = $wingetId } }
    }
    $itemContext = Get-BootstrapItemExecutionContext $Item
    if ($itemContext -eq 'user' -and (Test-BootstrapAdministrator)) {
        # User-scope WinGet registrations live in the user's own index. An
        # elevated token resolves a different WinGet context and fails with an
        # APPINSTALLER_CLI_ERROR_* code even though the package is installed.
        return [pscustomobject]@{
            status = 'manual_required'
            message = "User-scoped package must be uninstalled from a normal-user terminal: winget uninstall --id $wingetId --exact --scope user"
            details = @{ id = $wingetId; executionContext = $itemContext }
        }
    }
    $uninstall = Get-BootstrapObjectProperty $Item 'uninstallCommand'
    $arguments = @()
    $type = if ($null -ne $uninstall) { [string](Get-BootstrapObjectProperty $uninstall 'type') } else { 'winget' }
    if ($type -eq 'winget' -or [string]::IsNullOrWhiteSpace($type)) {
        foreach ($argument in @(Get-BootstrapObjectProperty $uninstall 'args')) {
            if (-not [string]::IsNullOrWhiteSpace([string]$argument)) {
                $arguments += ([string]$argument -replace '\{wingetId\}', $wingetId)
            }
        }
        if ($arguments.Count -eq 0) {
            $arguments = @('uninstall', '--id', $wingetId, '--exact', '--silent', '--accept-source-agreements', '--disable-interactivity')
        }
    } else {
        return [pscustomobject]@{ status = 'manual_required'; message = "Uninstall contract '$type' is not automated"; details = @{ id = $wingetId } }
    }
    $result = Invoke-BootstrapExternal $Winget $arguments -TimeoutSeconds 300 -LogPath $Context.LogPath
    Write-BootstrapLog $Context ("winget uninstall ${wingetId}: $($result.Output)")
    if ($result.ExitCode -eq 0) {
        for ($attempt = 0; $attempt -lt 10; $attempt++) {
            if (-not (Test-BootstrapWingetInstalled $Winget $wingetId)) {
                return [pscustomobject]@{ status = 'completed'; message = 'Uninstalled and verified'; details = @{ id = $wingetId; output = $result.Output } }
            }
            Start-Sleep -Seconds 1
        }
    }
    return [pscustomobject]@{ status = 'failed_uncleaned'; message = "WinGet uninstall failed (exit $($result.ExitCode))"; details = @{ id = $wingetId; output = $result.Output; executionContext = $context } }
}

function Test-BootstrapWingetListOutput([string]$Output, [string]$Id) {
    if ([string]::IsNullOrWhiteSpace($Output) -or [string]::IsNullOrWhiteSpace($Id)) { return $false }
    $pattern = '(^|\s)' + [regex]::Escape($Id) + '(\s|$)'
    foreach ($line in @($Output -split "`r?`n")) {
        if ($line -match $pattern) { return $true }
    }
    return $false
}

function Test-BootstrapWingetInstalled([string]$Winget, [string]$Id) {
    $result = Invoke-BootstrapExternal $Winget @('list', '--id', $Id, '--exact', '--accept-source-agreements', '--disable-interactivity')
    if ($result.ExitCode -eq 0 -and (Test-BootstrapWingetListOutput $result.Output $Id)) { return $true }
    # ARP/index state can transiently make the exact-ID query report nothing even
    # though the package is installed. Fall back to the full installed list.
    $all = Invoke-BootstrapExternal $Winget @('list', '--accept-source-agreements', '--disable-interactivity')
    return ($all.ExitCode -eq 0 -and (Test-BootstrapWingetListOutput $all.Output $Id))
}

function Get-BootstrapWingetSource($Item) {
    $property = $Item.PSObject.Properties['wingetSource']
    if ($null -ne $property -and -not [string]::IsNullOrWhiteSpace([string]$property.Value)) { return [string]$property.Value }
    $source = [string]$Item.source
    if ($source -match '(?i)^msstore:') { return 'msstore' }
    return 'winget'
}

function Invoke-BootstrapWingetInstall($Context, $Item, [string]$Winget) {
    if ([string]$Item.mode -eq 'manual') {
        return [pscustomobject]@{ status = 'manual_required'; message = [string]$Item.reason; details = $Item }
    }
    if ([string]$Item.mode -ne 'winget') {
        return [pscustomobject]@{ status = 'skipped'; message = 'Package has no supported unattended source'; details = $Item }
    }
    if ([string]::IsNullOrWhiteSpace([string]$Item.wingetId)) {
        return [pscustomobject]@{ status = 'manual_required'; message = 'WinGet package ID is missing'; details = $Item }
    }
    if ($Context.DryRun) {
        return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: WinGet discovery/install not executed'; details = @{ id = $Item.wingetId; dryRun = $true } }
    }
    if ($null -eq $Winget) {
        return [pscustomobject]@{ status = 'failed_uncleaned'; message = 'winget.exe is unavailable'; details = $Item }
    }
    $before = Test-BootstrapWingetInstalled $Winget ([string]$Item.wingetId)
    if ($before) {
        $already = [pscustomobject]@{ status = 'completed'; message = 'Already installed'; details = @{ id = $Item.wingetId; before = $true; installed = $false } }
        # A portable app that is already present still needs its managed
        # configuration applied, otherwise a rerun silently leaves it disabled.
        if ($null -ne (Get-BootstrapObjectProperty $Item 'inputTipConfig')) {
            $configured = Set-BootstrapInputTipConfiguration $Context $Item
            $already.details = @{ id = $Item.wingetId; before = $true; installed = $false; configuration = $configured }
            if ([string]$configured.status -ne 'completed') {
                return [pscustomobject]@{ status = [string]$configured.status; message = [string]$configured.message; details = $configured.details }
            }
            $already.message = 'Already installed; configuration applied'
        }
        return $already
    }
    $args = @('install', '--id', [string]$Item.wingetId, '--exact', '--source', (Get-BootstrapWingetSource $Item))
    foreach ($argument in @($Item.silentInstallArgs)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$argument)) { $args += [string]$argument }
    }
    $requestedLocation = Get-BootstrapItemInstallLocation $Item $Context
    if (-not [string]::IsNullOrWhiteSpace($requestedLocation)) { $args += @('--location', $requestedLocation) }
    $installTimeout = Get-BootstrapObjectProperty $Item 'installTimeoutSeconds'
    if ($null -eq $installTimeout -or [int]$installTimeout -lt 1 -or [int]$installTimeout -gt 900) { $installTimeout = 900 }
    $result = Invoke-BootstrapExternal $Winget $args -TimeoutSeconds ([int]$installTimeout) -LogPath $Context.LogPath
    Write-BootstrapLog $Context ("winget $($Item.wingetId): $($result.Output)")
    if ($result.ExitCode -eq 0 -and (Test-BootstrapWingetInstalled $Winget ([string]$Item.wingetId))) {
        $Context.State.installedPackages = @($Context.State.installedPackages) + [pscustomobject]@{ id = $Item.wingetId; name = $Item.name; before = $false; at = [DateTime]::UtcNow.ToString('o') }
        Save-BootstrapContext $Context
        $details = @{ id = $Item.wingetId; before = $false; output = $result.Output }
        if (-not [string]::IsNullOrWhiteSpace($requestedLocation)) {
            $details.attemptedLocation = $requestedLocation
            $actualLocation = Get-BootstrapInstalledLocation $Item $requestedLocation
            if (-not [string]::IsNullOrWhiteSpace($actualLocation)) { $details.actualLocation = $actualLocation }
        }
        if ($null -ne (Get-BootstrapObjectProperty $Item 'inputTipConfig')) {
            $configured = Set-BootstrapInputTipConfiguration $Context $Item
            $details.configuration = $configured
            if ([string]$configured.status -ne 'completed') {
                return [pscustomobject]@{ status = [string]$configured.status; message = [string]$configured.message; details = $details }
            }
        }
        return [pscustomobject]@{ status = 'completed'; message = 'Installed and verified'; details = $details }
    }
    $cleanup = 'not attempted'
    if ([string]$Item.cleanupMode -eq 'winget-uninstall-if-new' -and (Test-BootstrapWingetInstalled $Winget ([string]$Item.wingetId))) {
        $uninstall = $Item.uninstallCommand
        if ($null -eq $uninstall -or $uninstall -is [string]) {
            $removeArgs = @('uninstall', '--id', [string]$Item.wingetId, '--exact', '--silent', '--accept-source-agreements', '--disable-interactivity')
        } else {
            $removeArgs = @()
            foreach ($argument in @($uninstall.args)) {
                if (-not [string]::IsNullOrWhiteSpace([string]$argument)) { $removeArgs += ([string]$argument -replace '\{wingetId\}', [string]$Item.wingetId) }
            }
        }
        $remove = Invoke-BootstrapExternal $Winget $removeArgs -TimeoutSeconds 300 -LogPath $Context.LogPath
        $cleanup = if ($remove.ExitCode -eq 0 -and -not (Test-BootstrapWingetInstalled $Winget ([string]$Item.wingetId))) { 'removed' } else { 'incomplete' }
        $Context.State.cleanup = @($Context.State.cleanup) + [pscustomobject]@{ name = $Item.name; action = 'winget-uninstall'; status = $cleanup }
        Save-BootstrapContext $Context
    }
    $status = if ($cleanup -eq 'removed') { 'failed_cleaned' } else { 'failed_uncleaned' }
    return [pscustomobject]@{ status = $status; message = "WinGet install failed (exit $($result.ExitCode)); cleanup=$cleanup"; details = @{ id = $Item.wingetId; output = $result.Output; cleanup = $cleanup } }
}

function Get-BootstrapPathDigest([string]$Path) {
    $bytes = [Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($Path).ToLowerInvariant())
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return (([BitConverter]::ToString($sha.ComputeHash($bytes))) -replace '-', '').Substring(0, 16).ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Backup-BootstrapFile($Context, [string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $fullPath = [IO.Path]::GetFullPath($Path)
    $existing = @($Context.State.backups | Where-Object { $_.source -ieq $fullPath })
    if ($existing.Count -gt 0) {
        $entry = $existing[0]
        if (-not (Test-BootstrapPathWithinRoot ([string]$entry.backup) $Context.BackupRoot)) {
            throw "Bootstrap backup is outside backup root: $($entry.backup)"
        }
        if (-not (Test-Path -LiteralPath ([string]$entry.backup) -PathType Leaf) -or
            (Get-BootstrapFileSha256 ([string]$entry.backup)) -ne [string]$entry.sha256) {
            throw "Bootstrap backup is missing or changed: $($entry.backup)"
        }
        $changed = $false
        if ($Context.PSObject.Properties['ActiveComponent']) {
            if ($null -eq $entry.PSObject.Properties['usedBy']) {
                $entry | Add-Member -NotePropertyName usedBy -NotePropertyValue @()
                $changed = $true
            }
            if ([string]$Context.ActiveComponent -notin @($entry.usedBy)) {
                $entry.usedBy = @($entry.usedBy) + [string]$Context.ActiveComponent
                $changed = $true
            }
        }
        if ($changed) { Save-BootstrapContext $Context }
        return [string]$existing[0].backup
    }
    $name = ('{0}.{1}.{2}.bak' -f [IO.Path]::GetFileName($fullPath), $Context.RunId, (Get-BootstrapPathDigest $fullPath))
    $destination = Join-Path $Context.BackupRoot $name
    Copy-Item -LiteralPath $fullPath -Destination $destination -ErrorAction Stop
    $usedBy = @()
    if ($Context.PSObject.Properties['ActiveComponent']) { $usedBy = @([string]$Context.ActiveComponent) }
    $entry = [pscustomobject]@{
        source = $fullPath
        backup = $destination
        sha256 = Get-BootstrapFileSha256 $fullPath
        kind = 'preflight'
        usedBy = $usedBy
        at = [DateTime]::UtcNow.ToString('o')
    }
    $Context.State.backups = @($Context.State.backups) + $entry
    Save-BootstrapContext $Context
    return $destination
}

function Get-BootstrapSmartAppControlState {
    # VerifiedAndReputablePolicyState: 0 = off, 1 = enforce, 2 = evaluation.
    # Microsoft documents this value plus `CiTool -r` as the supported way to
    # change Smart App Control outside the Settings UI.
    $path = 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy'
    try {
        if (-not (Test-Path -LiteralPath $path)) { return [pscustomobject]@{ present = $false; value = $null; state = 'unknown' } }
        $property = (Get-ItemProperty -Path $path -ErrorAction Stop).PSObject.Properties['VerifiedAndReputablePolicyState']
        if ($null -eq $property) { return [pscustomobject]@{ present = $false; value = $null; state = 'unknown' } }
        $value = [int]$property.Value
        $state = switch ($value) { 0 { 'off' } 1 { 'enforced' } 2 { 'evaluation' } default { 'unknown' } }
        return [pscustomobject]@{ present = $true; value = $value; state = $state }
    } catch {
        return [pscustomobject]@{ present = $false; value = $null; state = 'unknown' }
    }
}

function Disable-BootstrapSmartAppControl($Context) {
    if ($Context.DryRun) {
        return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: Smart App Control not changed'; details = $null }
    }
    $path = 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy'
    $before = Get-BootstrapSmartAppControlState
    if (-not $before.present) {
        return [pscustomobject]@{ status = 'skipped'; message = 'Smart App Control state is unavailable'; details = $before }
    }
    if ($before.state -eq 'off') {
        return [pscustomobject]@{ status = 'completed'; message = 'Smart App Control is already off'; details = $before }
    }
    if (-not (Test-BootstrapAdministrator)) {
        return [pscustomobject]@{ status = 'manual_required'; message = 'Disabling Smart App Control requires administrator rights'; details = $before }
    }
    $evidence = [ordered]@{ previousValue = $before.value; previousState = $before.state; value = $before.value; state = $before.state }
    try {
        Set-ItemProperty -Path $path -Name VerifiedAndReputablePolicyState -Value 0 -Type DWord -ErrorAction Stop
        $evidence.value = 0
        $citool = Join-Path $env:SystemRoot 'System32\CiTool.exe'
        if (Test-Path -LiteralPath $citool) {
            $refresh = Invoke-BootstrapExternal $citool @('-r') -LogPath $Context.LogPath
            $evidence.ciToolExitCode = $refresh.ExitCode
            if ($refresh.ExitCode -ne 0) { $evidence.ciToolOutput = $refresh.Output }
        } else {
            $evidence.ciToolExitCode = $null
            $evidence.ciToolOutput = 'CiTool.exe is unavailable; the change applies after the next restart'
        }
        $after = Get-BootstrapSmartAppControlState
        $evidence.state = $after.state
        if ($after.state -eq 'off') {
            return [pscustomobject]@{ status = 'completed'; message = 'Smart App Control disabled'; details = [pscustomobject]$evidence }
        }
        return [pscustomobject]@{ status = 'manual_required'; message = "Smart App Control registry value was set to 0 but still reports '$($after.state)'"; details = [pscustomobject]$evidence }
    } catch {
        return [pscustomobject]@{ status = 'failed_uncleaned'; message = "Smart App Control could not be disabled: $($_.Exception.Message)"; details = [pscustomobject]$evidence }
    }
}

function Update-BootstrapManagedBlock($Context, [string]$Path, [string]$Block) {
    $start = '# >>> my-windows-config >>>'
    $end = '# <<< my-windows-config <<<'
    $wasPresent = Test-Path -LiteralPath $Path -PathType Leaf
    $old = ''
    if ($wasPresent) {
        $raw = Get-Content -LiteralPath $Path -Raw
        if ($null -ne $raw) { $old = [string]$raw }
    }
    $hasStart = $old.Contains($start)
    $hasEnd = $old.Contains($end)
    if ($hasStart -xor $hasEnd) { throw "PowerShell profile has an incomplete managed block: $Path" }
    if ($Context.DryRun) { return [pscustomobject]@{ status = 'skipped'; message = "Dry run: profile not changed: $Path"; details = @{ path = $Path } } }
    $managed = $start + [Environment]::NewLine + $Block.Trim() + [Environment]::NewLine + $end
    if ($hasStart) {
        $pattern = [regex]::Escape($start) + '.*?' + [regex]::Escape($end)
        $new = [regex]::Replace($old, $pattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $managed }, [Text.RegularExpressions.RegexOptions]::Singleline)
    } elseif ([string]::IsNullOrWhiteSpace($old)) {
        $new = $managed + [Environment]::NewLine
    } else {
        $new = $old.TrimEnd() + [Environment]::NewLine + [Environment]::NewLine + $managed + [Environment]::NewLine
    }
    if ($new -ceq $old) {
        return [pscustomobject]@{ status = 'completed'; message = "Managed block already current: $Path"; details = @{ path = $Path; changed = $false } }
    }
    $backup = $null
    if ($wasPresent) { $backup = Backup-BootstrapFile $Context $Path }
    Write-BootstrapTextAtomic $Path $new
    $managedHash = Get-BootstrapFileSha256 $Path
    if (-not $wasPresent) {
        $Context.State.createdPaths = @($Context.State.createdPaths) + $Path
        $Context.State.ownedFiles = @($Context.State.ownedFiles) + [pscustomobject]@{ path = [IO.Path]::GetFullPath($Path); sha256 = $managedHash; kind = 'profile-created'; component = [string]$Context.ActiveComponent }
    } else {
        $Context.State.managedFiles = @($Context.State.managedFiles) + [pscustomobject]@{ path = [IO.Path]::GetFullPath($Path); sha256 = $managedHash; backup = $backup; kind = 'profile-managed'; component = [string]$Context.ActiveComponent }
    }
    Save-BootstrapContext $Context
    return [pscustomobject]@{ status = 'completed'; message = "Managed block updated: $Path"; details = @{ path = $Path; changed = $true } }
}

function Remove-BootstrapResumeTask([string]$TaskName) {
    if (Get-Command Unregister-ScheduledTask -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    } else {
        & schtasks.exe /Delete /TN $TaskName /F 2>$null | Out-Null
    }
}

function Get-BootstrapResumeArguments($Context, [string]$ScriptPath) {
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $ScriptPath), '-Resume', '-StateRoot', ('"{0}"' -f $Context.StateRoot), '-Profile', [string]$Context.State.profile)
    $options = $Context.State.executionOptions
    if ($null -ne $options) {
        if ([bool](Get-BootstrapObjectProperty $options 'skipRime')) { $arguments += '-SkipRime' }
        if ([bool](Get-BootstrapObjectProperty $options 'noOptional')) { $arguments += '-NoOptional' }
        if ([bool](Get-BootstrapObjectProperty $options 'noNetworkCheck')) { $arguments += '-NoNetworkCheck' }
    }
    if ([string]$Context.State.profile -eq 'Extension') {
        # Resume only inherits the state-recorded protected snapshot/hash pair;
        # executionOptions are mutable run options, not package provenance.
        $reference = Get-BootstrapExtensionResumePlanReference $Context.State
        $arguments += @('-BootstrapPackagePlanPath', ('"{0}"' -f $reference.snapshotPath), '-ApprovePlan', ('"{0}"' -f $reference.approvePlan))
    }
    return ($arguments -join ' ')
}

function Register-BootstrapResumeTask($Context, [string]$ScriptPath, [string]$TaskName) {
    if ($Context.DryRun) {
        return [pscustomobject]@{ status = 'skipped'; message = "Dry run: resume task not created ($TaskName)"; details = @{ task = $TaskName } }
    }
    $pwsh = Get-BootstrapPwshPath
    $engine = if ($pwsh) { $pwsh } else { (Get-BootstrapCommandPath 'powershell.exe') }
    if (-not $engine) { return [pscustomobject]@{ status = 'manual_required'; message = 'No PowerShell host available to create resume task'; details = $null } }
    $arguments = Get-BootstrapResumeArguments $Context $ScriptPath
    try {
        if (Get-Command Register-ScheduledTask -ErrorAction SilentlyContinue) {
            $action = New-ScheduledTaskAction -Execute $engine -Argument $arguments
            $trigger = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
            # Resume from a normal user token. The entry point then runs any
            # user-context items before requesting one UAC elevation.
            $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
            Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Force | Out-Null
        } else {
            & schtasks.exe /Create /TN $TaskName /SC ONLOGON /TR "`"$engine`" $arguments" /RL LIMITED /F | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "schtasks failed with exit code $LASTEXITCODE" }
        }
        $Context.State.resumeTask = $TaskName
        $Context.State.requiresReboot = $true
        Save-BootstrapContext $Context
        return [pscustomobject]@{ status = 'completed'; message = "Resume task created: $TaskName"; details = @{ task = $TaskName } }
    } catch {
        return [pscustomobject]@{ status = 'manual_required'; message = "Could not create resume task: $($_.Exception.Message)"; details = @{ task = $TaskName } }
    }
}

function ConvertFrom-BootstrapWslOutput([string]$Text) {
    if ($null -eq $Text) { return '' }
    # wsl.exe emits UTF-16-style NUL padding when stdout is redirected.
    return ([string]$Text).Replace(([string][char]0), [string]::Empty).Replace(([string][char]0xFEFF), [string]::Empty)
}

function Test-BootstrapVirtualizationSupport {
    # WSL 2 needs firmware virtualization plus the VirtualMachinePlatform
    # feature. Both are outside an unattended installer's reach, so report them
    # as an explicit manual boundary instead of a generic failure.
    #
    # VirtualizationFirmwareEnabled reports False once a hypervisor owns the CPU
    # (Hyper-V/VBS), which is the normal state on an encrypted or Virtualization
    # Based Security host. Treating that flag alone as "go enable VT-x in BIOS"
    # wrongly refuses WSL on a machine where virtualization already works, so a
    # present hypervisor counts as evidence that it is available.
    $firmware = $null
    $hypervisor = $false
    try {
        $cpu = @(Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop)
        if ($cpu.Count -gt 0) {
            $property = $cpu[0].PSObject.Properties['VirtualizationFirmwareEnabled']
            if ($null -ne $property) { $firmware = [bool]$property.Value }
        }
    } catch { }
    try {
        $hypervisor = [bool](Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop).HypervisorPresent
    } catch { }
    if ($hypervisor) { $firmware = $true }
    # Get-WindowsOptionalFeature depends on the DISM PowerShell module, which is
    # broken with "Class not registered" on some hosts. Ask dism.exe instead and
    # keep the value unknown only when both paths fail.
    $feature = $null
    try {
        $state = Get-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -ErrorAction Stop
        $feature = ([string]$state.State -eq 'Enabled')
    } catch {
        try {
            $dism = Join-Path $env:SystemRoot 'System32\dism.exe'
            if (Test-Path -LiteralPath $dism) {
                $output = & $dism /online /get-features /format:table 2>&1 | Out-String
                if ($output -match '(?im)^\s*VirtualMachinePlatform\s*\|\s*(\w+)') {
                    $feature = ($matches[1] -eq 'Enabled')
                }
            }
        } catch { }
    }
    $ready = (($null -eq $firmware -or $firmware) -and ($null -eq $feature -or $feature))
    return [pscustomobject]@{
        ready = $ready
        firmwareVirtualization = $firmware
        virtualMachinePlatform = $feature
    }
}

function Get-BootstrapWslBlockerMessage($Support) {
    $reasons = @()
    if ($null -ne $Support -and $Support.firmwareVirtualization -eq $false) {
        $reasons += 'firmware virtualization is disabled (enable VT-x/AMD-V in BIOS/UEFI)'
    }
    if ($null -ne $Support -and $Support.virtualMachinePlatform -eq $false) {
        $reasons += 'the VirtualMachinePlatform optional feature is not enabled'
    }
    if ($reasons.Count -eq 0) { return $null }
    return 'WSL 2 cannot start: ' + ($reasons -join '; ') + '. Enable them (a restart is required) and rerun the WSL step.'
}

function Test-BootstrapWsl([string]$Distro = 'Ubuntu-24.04') {
    $wsl = Get-BootstrapCommandPath 'wsl.exe'
    if (-not $wsl) {
        return [pscustomobject]@{ available = $false; distro = $false; distroName = $null; version2 = $false; message = 'wsl.exe unavailable' }
    }
    $list = Invoke-BootstrapExternal $wsl @('--list', '--quiet')
    $listOutput = ConvertFrom-BootstrapWslOutput $list.Output
    $distroMatches = @($listOutput -split "`r?`n" | ForEach-Object { $_.Trim(' ', "`t") } | Where-Object { $_ -match '(?i)^Ubuntu(?:-[0-9]{2}\.[0-9]{2})?$' } | Select-Object -First 1)
    $distroName = if ($distroMatches.Count -gt 0) { [string]$distroMatches[0] } else { $null }
    $verbose = Invoke-BootstrapExternal $wsl @('--list', '--verbose')
    $verboseOutput = ConvertFrom-BootstrapWslOutput $verbose.Output
    $version2 = $false
    if (-not [string]::IsNullOrWhiteSpace([string]$distroName)) {
        $escaped = [regex]::Escape([string]$distroName)
        $version2 = $verboseOutput -match "(?im)^\s*\*?\s*$escaped\s+\S+\s+2\s*$"
    }
    return [pscustomobject]@{
        available = ($list.ExitCode -eq 0 -and $verbose.ExitCode -eq 0)
        distro = -not [string]::IsNullOrWhiteSpace([string]$distroName)
        distroName = $distroName
        version2 = $version2
        message = ($verboseOutput.Trim())
    }
}

function Install-BootstrapWsl($Context, [string]$ScriptPath, [switch]$NoReboot) {
    if ($Context.DryRun) {
        return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: WSL discovery/installation not executed'; details = $null }
    }
    $wsl = Get-BootstrapCommandPath 'wsl.exe'
    if (-not $wsl) { return [pscustomobject]@{ status = 'failed_uncleaned'; message = 'wsl.exe is unavailable'; details = $null } }
    $before = Test-BootstrapWsl
    if ($before.distro -and $before.version2) {
        return [pscustomobject]@{ status = 'completed'; message = 'WSL 2 Ubuntu is already ready'; details = $before }
    }
    $blocker = Get-BootstrapWslBlockerMessage (Test-BootstrapVirtualizationSupport)
    if ($null -ne $blocker) {
        return [pscustomobject]@{ status = 'manual_required'; message = $blocker; details = $before }
    }
    $result = Invoke-BootstrapExternal $wsl @('--install', '--distribution', 'Ubuntu-24.04', '--no-launch')
    Write-BootstrapLog $Context ("wsl install: $($result.Output)")
    $rebootText = $result.Output -match '(?i)restart|reboot|é‡æ–°å¯åŠ¨' -or $result.ExitCode -eq 3010
    if ($rebootText) {
        $taskName = 'WindowsBootstrap-Resume-' + $Context.RunId
        $resume = Register-BootstrapResumeTask $Context $ScriptPath $taskName
        if ($resume.status -eq 'completed') {
            $Context.State.nextPhase = 'wsl-verify'
            $Context.State.phase = 'awaiting-reboot'
            Save-BootstrapContext $Context
            if (-not $NoReboot) {
                Restart-Computer -Force
                return [pscustomobject]@{ status = 'skipped'; message = 'Restart initiated for WSL setup; resume task will verify WSL after logon'; details = @{ rebootPending = $true; task = $taskName } }
            }
            return [pscustomobject]@{ status = 'manual_required'; message = 'WSL requires restart; resume task is registered for the next interactive logon'; details = @{ rebootPending = $true; task = $taskName; output = $result.Output } }
        }
        return [pscustomobject]@{ status = 'manual_required'; message = 'WSL requires restart, but the resume task could not be created'; details = @{ output = $result.Output; resume = $resume } }
    }
    if ($result.ExitCode -ne 0) {
        return [pscustomobject]@{ status = 'failed_uncleaned'; message = "WSL install failed with exit code $($result.ExitCode)"; details = @{ output = $result.Output } }
    }
    $setDefault = Invoke-BootstrapExternal $wsl @('--set-default-version', '2')
    if ($setDefault.ExitCode -ne 0) {
        return [pscustomobject]@{ status = 'failed_uncleaned'; message = 'WSL default version could not be set to 2'; details = @{ output = $setDefault.Output } }
    }
    $after = Test-BootstrapWsl
    if (-not $after.distro) { return [pscustomobject]@{ status = 'manual_required'; message = 'WSL installed but Ubuntu distribution is not visible yet'; details = $after } }
    if (-not $after.version2) {
        $setVersion = Invoke-BootstrapExternal $wsl @('--set-version', [string]$after.distroName, '2')
        if ($setVersion.ExitCode -ne 0) {
            $blocker = Get-BootstrapWslBlockerMessage (Test-BootstrapVirtualizationSupport)
            $message = if ($null -ne $blocker) { $blocker } else { 'Ubuntu could not be converted to WSL 2' }
            return [pscustomobject]@{ status = 'failed_uncleaned'; message = $message; details = @{ output = $setVersion.Output } }
        }
    }
    return [pscustomobject]@{ status = 'completed'; message = 'WSL 2 Ubuntu verified'; details = (Test-BootstrapWsl) }
}

function Get-BootstrapPowerShellPolicyRegistryPath([ValidateSet('5.1', '7')][string]$Version = '5.1') {
    # RemoteSigned is sufficient for the managed profile block and still blocks
    # downloaded unsigned scripts. CurrentUser scope needs no elevation.
    if ($Version -eq '5.1') { return 'HKCU:\Software\Microsoft\PowerShell\1\ShellIds\Microsoft.PowerShell' }
    return 'HKCU:\Software\Microsoft\PowerShell\1\ShellIds\Microsoft.PowerShell_7'
}

function Test-BootstrapExecutionPolicyPermissive([string]$Path) {
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return $false }
        $value = [string](Get-ItemProperty -Path $Path -Name ExecutionPolicy -ErrorAction Stop).ExecutionPolicy
        return $value -in @('RemoteSigned', 'Unrestricted', 'Bypass')
    } catch { return $false }
}

function Enable-BootstrapPowerShellExecutionPolicy($Context) {
    # Windows PowerShell 5.1 defaults to Restricted, so the managed profile block
    # cannot load and every 5.1 session reports "running scripts is disabled".
    # Fix the CurrentUser scope only; never touch MachinePolicy/UserPolicy, which
    # belong to an administrator or domain GPO.
    $results = @()
    foreach ($version in @('5.1', '7')) {
        $path = Get-BootstrapPowerShellPolicyRegistryPath $version
        if (Test-BootstrapExecutionPolicyPermissive $path) {
            $results += [pscustomobject]@{ version = $version; status = 'completed'; message = 'Execution policy already permissive'; previous = $null }
            continue
        }
        if ($Context.DryRun) {
            $results += [pscustomobject]@{ version = $version; status = 'skipped'; message = 'Dry run: execution policy not changed'; previous = $null }
            continue
        }
        $previous = $null
        try {
            if (Test-Path -LiteralPath $path) {
                $property = (Get-ItemProperty -Path $path -ErrorAction Stop).PSObject.Properties['ExecutionPolicy']
                if ($null -ne $property) { $previous = [string]$property.Value }
            }
        } catch { }
        try {
            if (-not (Test-Path -LiteralPath $path)) { New-Item -Path $path -Force | Out-Null }
            Set-ItemProperty -Path $path -Name ExecutionPolicy -Value 'RemoteSigned' -Type String -ErrorAction Stop
            $results += [pscustomobject]@{ version = $version; status = 'completed'; message = 'Execution policy set to RemoteSigned (CurrentUser)'; previous = $previous }
        } catch {
            $results += [pscustomobject]@{ version = $version; status = 'manual_required'; message = "Execution policy could not be set: $($_.Exception.Message)"; previous = $previous }
        }
    }
    $bad = @($results | Where-Object { $_.status -notin @('completed', 'skipped') })
    if ($bad.Count -gt 0) {
        return [pscustomobject]@{ status = 'manual_required'; message = 'PowerShell execution policy needs manual review'; details = $results }
    }
    if ($Context.DryRun) { return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: execution policy unchanged'; details = $results } }
    return [pscustomobject]@{ status = 'completed'; message = 'PowerShell execution policy allows the managed profile'; details = $results }
}

function Get-BootstrapWindowsTerminalSettingsPath {
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'),
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json')
    )
    foreach ($path in $candidates) {
        if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
    }
    return ''
}

function Select-BootstrapPowerShell7ProfileGuid([string]$SettingsJson) {
    # Prefer an explicit PowerShell 7 profile, then fall back to the stable
    # Windows Terminal GUID for the PowerShell 7 dynamic profile.
    $settings = $SettingsJson | ConvertFrom-Json
    foreach ($profile in @(Get-BootstrapObjectProperty (Get-BootstrapObjectProperty $settings 'profiles') 'list')) {
        if ($null -eq $profile) { continue }
        $command = [string](Get-BootstrapObjectProperty $profile 'commandline')
        if ($command -match '(?i)pwsh\.exe') { return [string](Get-BootstrapObjectProperty $profile 'guid') }
    }
    $known = '{574e775e-4f2a-5b96-ac1e-a2962a402336}'
    foreach ($profile in @(Get-BootstrapObjectProperty (Get-BootstrapObjectProperty $settings 'profiles') 'list')) {
        if ($null -eq $profile) { continue }
        if ([string](Get-BootstrapObjectProperty $profile 'guid') -ieq $known) { return $known }
    }
    return ''
}

function Get-BootstrapTerminalFontFace {
    # The pinned Nerd Fonts archive registers abbreviated families
    # (JetBrainsMono NF / NFM / NFP), while other builds use the long
    # "JetBrainsMono Nerd Font Mono" name. Probe the installed families instead
    # of hard-coding one, otherwise Windows Terminal reports a missing font.
    $preferred = @(
        'JetBrainsMono NFM',
        'JetBrainsMono Nerd Font Mono',
        'JetBrainsMono NF',
        'JetBrainsMono Nerd Font'
    )
    try {
        Add-Type -AssemblyName System.Drawing -ErrorAction Stop
        $families = @((New-Object System.Drawing.Text.InstalledFontCollection).Families | ForEach-Object { $_.Name })
        foreach ($name in $preferred) {
            if ($name -in $families) { return $name }
        }
        $fallback = @($families | Where-Object { $_ -like 'JetBrainsMono*' } | Select-Object -First 1)
        if ($fallback.Count -gt 0) { return [string]$fallback[0] }
    } catch { }
    return 'Cascadia Mono'
}

function Set-BootstrapWindowsTerminalTheme($Context) {
    # Merges the repository's terminal appearance into settings.json. Parsing and
    # re-emitting the whole document preserves unknown keys; Windows Terminal
    # accepts reformatted JSON, and the original file is backed up first.
    $path = Get-BootstrapWindowsTerminalSettingsPath
    if ([string]::IsNullOrWhiteSpace($path)) {
        return [pscustomobject]@{ status = 'skipped'; message = 'Windows Terminal settings are not present'; details = $null }
    }
    $settings = $null
    try { $settings = (Get-Content -LiteralPath $path -Raw) | ConvertFrom-Json }
    catch {
        return [pscustomobject]@{ status = 'manual_required'; message = "Windows Terminal settings are not plain JSON (comments?); appearance not changed: $($_.Exception.Message)"; details = @{ path = $path } }
    }
    if ($null -eq $settings -or $null -eq $settings.PSObject.Properties['profiles']) {
        return [pscustomobject]@{ status = 'manual_required'; message = 'Windows Terminal settings have no profiles section; appearance not changed'; details = @{ path = $path } }
    }

    $schemeName = 'Catppuccin Mocha'
    $scheme = [ordered]@{
        name = $schemeName
        background = '#1E1E2E'; foreground = '#CDD6F4'
        cursorColor = '#F5E0DC'; selectionBackground = '#585B70'
        black = '#45475A'; red = '#F38BA8'; green = '#A6E3A1'; yellow = '#F9E2AF'
        blue = '#89B4FA'; purple = '#F5C2E7'; cyan = '#94E2D5'; white = '#BAC2DE'
        brightBlack = '#585B70'; brightRed = '#F38BA8'; brightGreen = '#A6E3A1'; brightYellow = '#F9E2AF'
        brightBlue = '#89B4FA'; brightPurple = '#F5C2E7'; brightCyan = '#94E2D5'; brightWhite = '#A6ADC8'
    }
    # StrictMode makes a missing property a terminating error, so every optional
    # section is read through the safe accessor.
    $schemes = @(Get-BootstrapObjectProperty $settings 'schemes' | Where-Object { $null -ne $_ })
    $existing = @($schemes | Where-Object { [string](Get-BootstrapObjectProperty $_ 'name') -eq $schemeName })
    $schemesChanged = $false
    if ($existing.Count -eq 0) {
        $schemes = @($schemes) + [pscustomobject]$scheme
        $schemesChanged = $true
    }
    $settings | Add-Member -NotePropertyName schemes -NotePropertyValue $schemes -Force

    $profiles = Get-BootstrapObjectProperty $settings 'profiles'
    $defaults = Get-BootstrapObjectProperty $profiles 'defaults'
    if ($null -eq $defaults) {
        $defaults = New-Object psobject
        $profiles | Add-Member -NotePropertyName defaults -NotePropertyValue $defaults -Force
    }
    # Managed appearance keys, taken from the reference workstation config.
    $managed = [ordered]@{
        colorScheme = $schemeName
        cursorShape = 'filledBox'
        'experimental.retroTerminalEffect' = $false
        intenseTextStyle = 'all'
        opacity = 80
        padding = '8'
        useAcrylic = $true
    }
    $font = [ordered]@{
        builtinGlyphs = $true; cellHeight = '1.2'; colorGlyphs = $true
        face = (Get-BootstrapTerminalFontFace); size = 10; weight = 'extra-black'
    }
    $changed = @()
    foreach ($key in $managed.Keys) {
        $current = Get-BootstrapObjectProperty $defaults $key
        if (($null -eq $current) -or ([string]$current -cne [string]$managed[$key])) {
            $defaults | Add-Member -NotePropertyName $key -NotePropertyValue $managed[$key] -Force
            $changed += $key
        }
    }
    $currentFont = Get-BootstrapObjectProperty $defaults 'font'
    foreach ($key in $font.Keys) {
        $current = if ($null -ne $currentFont) { Get-BootstrapObjectProperty $currentFont $key } else { $null }
        if (($null -eq $current) -or ([string]$current -cne [string]$font[$key])) { $changed += "font.$key" }
    }
    $defaults | Add-Member -NotePropertyName font -NotePropertyValue ([pscustomobject]$font) -Force

    if ($Context.DryRun) {
        return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: Windows Terminal appearance not changed'; details = @{ path = $path; changed = $changed; schemesChanged = $schemesChanged } }
    }
    if ($changed.Count -eq 0 -and -not $schemesChanged) {
        return [pscustomobject]@{ status = 'completed'; message = 'Windows Terminal appearance already current'; details = @{ path = $path; changed = @() } }
    }
    $backup = Backup-BootstrapFile $Context $path
    $json = $settings | ConvertTo-Json -Depth 32
    Write-BootstrapTextAtomic $path $json
    $Context.State.managedFiles = @($Context.State.managedFiles) + [pscustomobject]@{ path = [IO.Path]::GetFullPath($path); sha256 = (Get-BootstrapFileSha256 $path); backup = $backup; kind = 'terminal-theme'; component = [string]$Context.ActiveComponent }
    Save-BootstrapContext $Context
    return [pscustomobject]@{ status = 'completed'; message = "Windows Terminal appearance set ($schemeName)"; details = @{ path = $path; changed = $changed; schemesChanged = $schemesChanged; scheme = $schemeName } }
}

function Set-BootstrapWindowsTerminalDefaultProfile($Context, [string]$Guid) {
    if ([string]::IsNullOrWhiteSpace($Guid)) {
        return [pscustomobject]@{ status = 'manual_required'; message = 'A PowerShell 7 profile GUID could not be resolved'; details = $null }
    }
    $path = Get-BootstrapWindowsTerminalSettingsPath
    if ([string]::IsNullOrWhiteSpace($path)) {
        return [pscustomobject]@{ status = 'skipped'; message = 'Windows Terminal settings are not present'; details = $null }
    }
    $raw = Get-Content -LiteralPath $path -Raw
    $current = ([regex]::Match($raw, '"defaultProfile"\s*:\s*"([^"]+)"')).Groups[1].Value
    if ($current -ieq $Guid) {
        return [pscustomobject]@{ status = 'completed'; message = 'Windows Terminal already defaults to PowerShell 7'; details = @{ path = $path; defaultProfile = $current } }
    }
    if ($Context.DryRun) {
        return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: Windows Terminal default profile not changed'; details = @{ path = $path; defaultProfile = $current } }
    }
    $backup = Backup-BootstrapFile $Context $path
    # Rewrite only the one property so comments, keybindings and every profile
    # entry survive untouched.
    $updated = [regex]::Replace($raw, '("defaultProfile"\s*:\s*")[^"]+(")', { param($m) $m.Groups[1].Value + $Guid + $m.Groups[2].Value }, 'None')
    Write-BootstrapTextAtomic $path $updated
    $Context.State.managedFiles = @($Context.State.managedFiles) + [pscustomobject]@{ path = [IO.Path]::GetFullPath($path); sha256 = (Get-BootstrapFileSha256 $path); backup = $backup; kind = 'terminal-default'; component = [string]$Context.ActiveComponent }
    Save-BootstrapContext $Context
    return [pscustomobject]@{ status = 'completed'; message = 'Windows Terminal default profile set to PowerShell 7'; details = @{ path = $path; defaultProfile = $Guid; previous = $current } }
}

function Get-BootstrapProfilePaths {
    $documents = [Environment]::GetFolderPath('MyDocuments')
    if ([string]::IsNullOrWhiteSpace($documents)) { $documents = Join-Path $HOME 'Documents' }
    return @(
        (Join-Path $documents 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1'),
        (Join-Path $documents 'PowerShell\Microsoft.PowerShell_profile.ps1')
    )
}

function Backup-BootstrapUserFiles($Context) {
    if ($Context.DryRun) {
        return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: user configuration was not copied'; details = $null }
    }
    $paths = @(Get-BootstrapProfilePaths)
    $backed = @()
    foreach ($path in $paths) {
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            $backed += Backup-BootstrapFile $Context $path
        }
    }
    return [pscustomobject]@{ status = 'completed'; message = "Captured $($backed.Count) existing user configuration backup(s)"; details = @{ paths = $backed } }
}

function Get-BootstrapProfileBlock([string]$BootstrapRoot) {
    $path = Join-Path $BootstrapRoot 'config\powershell\profile.ps1'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "PowerShell profile template missing: $path" }
    return Get-Content -LiteralPath $path -Raw
}

function Install-BootstrapPowerShellConfig($Context) {
    $block = Get-BootstrapProfileBlock $Context.BootstrapRoot
    $results = @()
    foreach ($path in (Get-BootstrapProfilePaths)) {
        $results += Update-BootstrapManagedBlock $Context $path $block
    }
    $policy = Enable-BootstrapPowerShellExecutionPolicy $Context
    $terminal = $null
    $terminalFont = $null
    $settingsPath = Get-BootstrapWindowsTerminalSettingsPath
    if (-not [string]::IsNullOrWhiteSpace($settingsPath)) {
        $raw = Get-Content -LiteralPath $settingsPath -Raw
        $defaultGuid = Select-BootstrapPowerShell7ProfileGuid $raw
        $terminalFont = Set-BootstrapWindowsTerminalTheme $Context
        $terminal = Set-BootstrapWindowsTerminalDefaultProfile $Context $defaultGuid
    }
    $details = [pscustomobject]@{ profiles = $results; executionPolicy = $policy; terminal = $terminal; terminalFont = $terminalFont }
    $needsReview = @($results | Where-Object { $_.status -eq 'manual_required' -or $_.status -like 'failed*' }).Count -gt 0 -or
        [string]$policy.status -eq 'manual_required' -or
        [string]$terminal.status -eq 'manual_required' -or
        [string]$terminalFont.status -eq 'manual_required'
    if ($needsReview) {
        return [pscustomobject]@{ status = 'manual_required'; message = 'One or more PowerShell settings need review'; details = $details }
    }
    if ($Context.DryRun) { return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: PowerShell settings unchanged'; details = $details } }
    return [pscustomobject]@{ status = 'completed'; message = 'PowerShell profiles, execution policy and terminal default updated'; details = $details }
}

function Get-BootstrapFontManifest([string]$BootstrapRoot) {
    $path = Join-Path $BootstrapRoot 'packages\fonts.json'
    $manifest = Read-BootstrapJson $path
    if ($null -eq $manifest -or $manifest.format -ne 1) { throw "Invalid font manifest: $path" }
    foreach ($field in @('version', 'architecture', 'url', 'sha256', 'filePattern', 'source', 'checksum', 'verification')) {
        if ($null -eq $manifest.PSObject.Properties[$field] -or [string]::IsNullOrWhiteSpace([string]$manifest.$field)) { throw "Font manifest is missing '$field': $path" }
    }
    if ([string]$manifest.architecture -notin @('all', 'x64')) { throw "Unsupported font architecture: $($manifest.architecture)" }
    if ([string]$manifest.sha256 -notmatch '^[0-9a-fA-F]{64}$') { throw "Font manifest SHA-256 is invalid: $path" }
    if ($null -eq $manifest.verification.type) { throw "Font manifest verification type is missing: $path" }
    return $manifest
}

function Get-BootstrapFileSha256([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return (([BitConverter]::ToString($sha.ComputeHash($stream))) -replace '-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
        $stream.Dispose()
    }
}

function Install-BootstrapFonts($Context) {
    $manifest = Get-BootstrapFontManifest $Context.BootstrapRoot
    $cache = Join-Path $Context.StateRoot 'downloads'
    $archive = Join-Path $cache ([IO.Path]::GetFileName(([Uri]$manifest.url).AbsolutePath))
    if ($Context.DryRun) { return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: font download/install not executed'; details = $manifest } }
    if (-not (Test-Path -LiteralPath $cache -PathType Container)) { New-Item -ItemType Directory -Path $cache -Force | Out-Null }
    if (-not (Test-Path -LiteralPath $archive -PathType Leaf)) {
        Invoke-WebRequest -Uri ([string]$manifest.url) -OutFile "$archive.download" -UseBasicParsing -ErrorAction Stop
        $hash = Get-BootstrapFileSha256 "$archive.download"
        if ($hash -ne ([string]$manifest.sha256).ToLowerInvariant()) { throw "Font archive SHA-256 mismatch: $hash" }
        Move-Item -LiteralPath "$archive.download" -Destination $archive -Force
    } elseif ((Get-BootstrapFileSha256 $archive) -ne ([string]$manifest.sha256).ToLowerInvariant()) {
        throw "Cached font archive SHA-256 mismatch: $archive"
    }
    $extract = Join-Path $Context.TempRoot ('font-' + $Context.RunId)
    if (Test-Path -LiteralPath $extract) { Remove-Item -LiteralPath $extract -Recurse -Force }
    Expand-Archive -LiteralPath $archive -DestinationPath $extract -Force
    $fontRoot = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
    if (-not (Test-Path -LiteralPath $fontRoot -PathType Container)) { New-Item -ItemType Directory -Path $fontRoot -Force | Out-Null }
    $fontKey = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
    if (-not (Test-Path -LiteralPath $fontKey)) { New-Item -Path $fontKey -Force | Out-Null }
    $installed = @()
    $files = @(Get-ChildItem -LiteralPath $extract -Recurse -File | Where-Object { $_.Name -match [string]$manifest.filePattern })
    if ($files.Count -eq 0) { throw 'JetBrains Mono Nerd Font archive contains no selected TTF files' }
    foreach ($file in $files) {
        $destination = Join-Path $fontRoot $file.Name
        if (Test-Path -LiteralPath $destination -PathType Leaf) {
            if ((Get-BootstrapFileSha256 $destination) -ne (Get-BootstrapFileSha256 $file.FullName)) {
                return [pscustomobject]@{ status = 'manual_required'; message = "Existing font differs; preserved: $destination"; details = @{ path = $destination } }
            }
        } else {
            Copy-Item -LiteralPath $file.FullName -Destination $destination -Force -ErrorAction Stop
            $Context.State.createdPaths = @($Context.State.createdPaths) + $destination
            $Context.State.ownedFiles = @($Context.State.ownedFiles) + [pscustomobject]@{ path = [IO.Path]::GetFullPath($destination); sha256 = Get-BootstrapFileSha256 $destination; kind = 'font-file'; component = [string]$Context.ActiveComponent }
        }
        $display = [IO.Path]::GetFileNameWithoutExtension($file.Name)
        $registrationPath = [IO.Path]::GetFullPath($destination)
        $property = Get-BootstrapRegistryValue $fontKey $display
        if ($null -eq $property) {
            # Per-user fonts must be registered with the absolute file path.
            # A bare filename is only valid under HKLM, where Windows resolves it
            # against C:\Windows\Fonts; in HKCU it leaves the font unloadable.
            New-ItemProperty -Path $fontKey -Name $display -Value $registrationPath -PropertyType String -Force | Out-Null
            $Context.State.createdRegistryValues = @($Context.State.createdRegistryValues) + [pscustomobject]@{ path = $fontKey; name = $display; value = $registrationPath; kind = 'font-registration'; component = [string]$Context.ActiveComponent }
        } elseif ([string]$property -ine $registrationPath) {
            $isLegacyBareName = ([string]$property -notmatch '^[A-Za-z]:') -and ([string]$property -ieq $file.Name)
            if (-not $isLegacyBareName) {
                return [pscustomobject]@{ status = 'manual_required'; message = "Existing font registration differs: $display"; details = @{ path = $fontKey; value = $property } }
            }
            # Repair the bare filename an earlier installer version wrote.
            Set-ItemProperty -Path $fontKey -Name $display -Value $registrationPath -Type String -ErrorAction Stop
            $Context.State.managedRegistryValues = @($Context.State.managedRegistryValues) + [pscustomobject]@{ path = $fontKey; name = $display; value = $registrationPath; previous = [string]$property; kind = 'font-registration-repair'; component = [string]$Context.ActiveComponent }
        }
        $installed += $file.Name
    }
    # Make the fonts usable in the current session without a logoff; the
    # persistent cache is rebuilt from the registry on the next boot.
    try {
        if (-not ('BootstrapFontResource' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class BootstrapFontResource {
    [DllImport("gdi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern int AddFontResourceW(string path);
}
'@ -ErrorAction Stop
        }
        foreach ($name in $installed) {
            [void][BootstrapFontResource]::AddFontResourceW((Join-Path $fontRoot $name))
        }
    } catch { }
    Save-BootstrapContext $Context
    return [pscustomobject]@{ status = 'completed'; message = "Installed/verified $($installed.Count) JetBrains Mono Nerd Font files"; details = @{ files = $installed; directory = $fontRoot } }
}

function ConvertFrom-BootstrapCommandLine([string]$CommandLine) {
    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return [pscustomobject]@{ Executable = $null; Arguments = @() } }
    $text = $CommandLine.Trim()
    $executable = $text
    $rest = ''
    if ($text.StartsWith('"')) {
        $end = $text.IndexOf('"', 1)
        if ($end -lt 1) { return [pscustomobject]@{ Executable = $null; Arguments = @() } }
        $executable = $text.Substring(1, $end - 1)
        $rest = $text.Substring($end + 1).Trim()
    } else {
        $space = $text.IndexOf(' ')
        if ($space -ge 0) {
            $executable = $text.Substring(0, $space)
            $rest = $text.Substring($space + 1).Trim()
        }
    }
    $arguments = if ([string]::IsNullOrWhiteSpace($rest)) { @() } else { @($rest -split '\s+') }
    return [pscustomobject]@{ Executable = $executable; Arguments = $arguments }
}

function Get-BootstrapUninstallEntry([string]$DisplayName) {
    if ([string]::IsNullOrWhiteSpace($DisplayName)) { return $null }
    $keys = @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($item in @(Get-ItemProperty $keys -ErrorAction SilentlyContinue)) {
        $nameProperty = $item.PSObject.Properties['DisplayName']
        if ($null -eq $nameProperty -or [string]$nameProperty.Value -ine $DisplayName) { continue }
        return [pscustomobject]@{
            DisplayName = [string]$nameProperty.Value
            DisplayVersion = [string](Get-BootstrapObjectProperty $item 'DisplayVersion')
            Publisher = [string](Get-BootstrapObjectProperty $item 'Publisher')
            InstallLocation = [string](Get-BootstrapObjectProperty $item 'InstallLocation')
            UninstallString = [string](Get-BootstrapObjectProperty $item 'UninstallString')
            QuietUninstallString = [string](Get-BootstrapObjectProperty $item 'QuietUninstallString')
        }
    }
    return $null
}

function Uninstall-BootstrapDownloadedApp($Context, $Item) {
    $displayName = [string]$Item.verification.command
    $entry = Get-BootstrapUninstallEntry $displayName
    if ($null -eq $entry) { return [pscustomobject]@{ status = 'absent'; message = "No uninstall entry for $displayName"; details = $null } }
    $command = if (-not [string]::IsNullOrWhiteSpace($entry.QuietUninstallString)) { $entry.QuietUninstallString } else { $entry.UninstallString }
    $parsed = ConvertFrom-BootstrapCommandLine $command
    if ([string]::IsNullOrWhiteSpace($parsed.Executable) -or -not (Test-Path -LiteralPath $parsed.Executable -PathType Leaf)) {
        return [pscustomobject]@{ status = 'failed'; message = "Uninstaller is unavailable for $displayName"; details = $entry }
    }
    $arguments = @($parsed.Arguments)
    foreach ($argument in @($Item.uninstallCommand.args)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$argument) -and -not ($arguments -contains [string]$argument)) { $arguments += [string]$argument }
    }
    $result = Invoke-BootstrapExternal $parsed.Executable $arguments -TimeoutSeconds 300 -LogPath $Context.LogPath
    Start-Sleep -Seconds 3
    if ($null -ne (Get-BootstrapUninstallEntry $displayName)) {
        return [pscustomobject]@{ status = 'failed'; message = "Uninstall did not remove $displayName (exit $($result.ExitCode))"; details = @{ output = $result.Output; entry = $entry } }
    }
    return [pscustomobject]@{ status = 'removed'; message = "Uninstalled $displayName"; details = @{ output = $result.Output } }
}

function Test-BootstrapDownloadCompletion($Result) {
    $details = Get-BootstrapObjectProperty $Result 'details'
    $displayName = [string](Get-BootstrapObjectProperty $details 'displayName')
    if ([string]::IsNullOrWhiteSpace($displayName)) { return $false }
    return ($null -ne (Get-BootstrapUninstallEntry $displayName))
}

function Install-BootstrapDownloadApp($Context, $Item) {
    $displayName = [string]$Item.verification.command
    if ([string]::IsNullOrWhiteSpace($displayName)) { return [pscustomobject]@{ status = 'manual_required'; message = 'Download item has no verification display name'; details = $Item } }
    $existing = Get-BootstrapUninstallEntry $displayName
    if ($null -ne $existing) {
        return [pscustomobject]@{ status = 'completed'; message = 'Already installed'; details = @{ displayName = $displayName; before = $true; installed = $false; version = $existing.DisplayVersion } }
    }
    if ($Context.DryRun) { return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: installer download not executed'; details = @{ url = [string]$Item.url; dryRun = $true } } }
    if ([string]$Item.checksum -notmatch '(?i)^sha256:([0-9a-f]{64})$') {
        return [pscustomobject]@{ status = 'failed_uncleaned'; message = "Invalid checksum policy: $($Item.checksum)"; details = $Item }
    }
    $expected = $Matches[1].ToLowerInvariant()
    $uri = [Uri]([string]$Item.url)
    $folder = Join-Path (Join-Path $Context.StateRoot 'downloads') ([string]$Item.name -replace '[^A-Za-z0-9._-]', '_')
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
    $file = Join-Path $folder ([IO.Path]::GetFileName($uri.AbsolutePath))
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        Invoke-WebRequest -Uri $uri.AbsoluteUri -OutFile "$file.download" -UseBasicParsing -ErrorAction Stop
        $hash = Get-BootstrapFileSha256 "$file.download"
        if ($hash -ne $expected) {
            Remove-Item -LiteralPath "$file.download" -Force -ErrorAction SilentlyContinue
            return [pscustomobject]@{ status = 'failed_uncleaned'; message = "Installer SHA-256 mismatch: $hash"; details = @{ url = $uri.AbsoluteUri; expected = $expected; actual = $hash } }
        }
        Move-Item -LiteralPath "$file.download" -Destination $file -Force
    } elseif ((Get-BootstrapFileSha256 $file) -ne $expected) {
        return [pscustomobject]@{ status = 'failed_uncleaned'; message = "Cached installer SHA-256 mismatch: $file"; details = @{ url = $uri.AbsoluteUri; expected = $expected } }
    }
    $installArguments = Get-BootstrapDownloadInstallArguments $Item $Context
    $result = Invoke-BootstrapExternal $file $installArguments.Arguments -TimeoutSeconds 900 -LogPath $Context.LogPath
    # Tauri/NSIS registration can land slightly after the installer process
    # exits; poll instead of relying on a single fixed sleep.
    $entry = $null
    for ($attempt = 0; $attempt -lt 30; $attempt++) {
        Start-Sleep -Seconds 2
        $entry = Get-BootstrapUninstallEntry $displayName
        if ($null -ne $entry) { break }
    }
    $details = [ordered]@{
        displayName = $displayName
        url = $uri.AbsoluteUri
        sha256 = $expected
        installer = $file
        output = $result.Output
        installed = ($null -ne $entry)
    }
    if ($null -ne $entry) {
        $details.version = $entry.DisplayVersion
        $details.installLocation = $entry.InstallLocation
        if (-not [string]::IsNullOrWhiteSpace($installArguments.RequestedLocation)) {
            $details.attemptedLocation = $installArguments.RequestedLocation
            $actualLocation = Get-BootstrapInstalledLocation $Item $installArguments.RequestedLocation
            if (-not [string]::IsNullOrWhiteSpace($actualLocation)) { $details.actualLocation = $actualLocation }
        }
        $Context.State.installedDownloads = @($Context.State.installedDownloads) + [pscustomobject]@{ name = $Item.name; displayName = $displayName; at = [DateTime]::UtcNow.ToString('o') }
        Save-BootstrapContext $Context
        return [pscustomobject]@{ status = 'completed'; message = "Installed and verified: $($entry.DisplayVersion)"; details = [pscustomobject]$details }
    }
    $cleanup = 'not attempted'
    if ([string]$Item.cleanupMode -eq 'download-uninstall-if-new') {
        $removal = Uninstall-BootstrapDownloadedApp $Context $Item
        $cleanup = [string]$removal.status
        $Context.State.cleanup = @($Context.State.cleanup) + [pscustomobject]@{ name = $Item.name; action = 'download-uninstall'; status = $cleanup }
    }
    $status = if ($cleanup -eq 'removed') { 'failed_cleaned' } else { 'failed_uncleaned' }
    if ($status -eq 'failed_uncleaned') {
        $Context.State.failedDownloads = @($Context.State.failedDownloads) + [pscustomobject]@{ name = [string]$Item.name; displayName = $displayName; uninstallArgs = @($Item.uninstallCommand.args) }
    }
    Save-BootstrapContext $Context
    return [pscustomobject]@{ status = $status; message = "Installer failed (exit $($result.ExitCode)); cleanup=$cleanup"; details = [pscustomobject]$details }
}

function Assert-BootstrapAppInstallerUri([string]$Uri) {
    if ([string]::IsNullOrWhiteSpace($Uri)) { throw 'AppInstaller URI is missing' }
    if ($Uri -notmatch '(?i)^https://') { throw "AppInstaller URI must use HTTPS: $Uri" }
    try { return [Uri]$Uri } catch { throw "AppInstaller URI is invalid: $Uri" }
}

function Test-BootstrapAppInstallerManifest($Manifest, $Item) {
    # Rolling AppInstaller feeds carry no stable SHA-256, so the trust decision
    # is: same-origin HTTPS, exact package identity, expected architecture, and a
    # publisher DN that contains the pinned organization. The DN is matched as a
    # substring because certificate authorities reorder RDN segments.
    if ($null -eq $Manifest -or $null -eq $Manifest.PSObject.Properties['AppInstaller']) {
        throw 'AppInstaller manifest has no AppInstaller root element'
    }
    $root = $Manifest.AppInstaller
    $main = $root.MainPackage
    if ($null -eq $main) { throw 'AppInstaller manifest has no MainPackage element' }
    $expectedName = [string](Get-BootstrapObjectProperty $Item 'packageName')
    $expectedPublisher = [string](Get-BootstrapObjectProperty $Item 'publisher')
    $expectedArchitecture = [string](Get-BootstrapObjectProperty $Item 'architecture')
    if ([string]::IsNullOrWhiteSpace($expectedName)) { throw 'AppInstaller item has no packageName' }
    if ([string]::IsNullOrWhiteSpace($expectedPublisher)) { throw 'AppInstaller item has no publisher' }
    $actualName = [string]$main.Name
    if ($actualName -cne $expectedName) { throw "AppInstaller package name mismatch: expected $expectedName, got $actualName" }
    $actualArchitecture = [string]$main.ProcessorArchitecture
    if (-not [string]::IsNullOrWhiteSpace($expectedArchitecture) -and $expectedArchitecture -ne 'all' -and $actualArchitecture -ine $expectedArchitecture) {
        throw "AppInstaller architecture mismatch: expected $expectedArchitecture, got $actualArchitecture"
    }
    $actualPublisher = [string]$main.Publisher
    if ($actualPublisher.IndexOf($expectedPublisher, [StringComparison]::OrdinalIgnoreCase) -lt 0) {
        throw "AppInstaller publisher is not the pinned organization: $actualPublisher"
    }
    $packageUri = Assert-BootstrapAppInstallerUri ([string]$main.Uri)
    $feedUri = Assert-BootstrapAppInstallerUri ([string](Get-BootstrapObjectProperty $Item 'uri'))
    if ($packageUri.Host -ine $feedUri.Host -or $packageUri.Scheme -ine $feedUri.Scheme) {
        throw "AppInstaller package URL is not same-origin with the feed: $($packageUri.AbsoluteUri)"
    }
    $mainVersion = [string]$main.Version
    if ($mainVersion -notmatch '^\d+\.\d+\.\d+(\.\d+)?$') { throw "AppInstaller package version is invalid: $mainVersion" }
    $dependencies = @()
    $dependencyNode = Get-BootstrapObjectProperty $root 'Dependencies'
    $dependencyPackages = Get-BootstrapObjectProperty $dependencyNode 'Package'
    if ($null -ne $dependencyPackages) {
        foreach ($dependency in @($dependencyPackages)) {
            $dependencyUri = [string]$dependency.Uri
            if ([string]::IsNullOrWhiteSpace($dependencyUri)) { continue }
            $resolved = Assert-BootstrapAppInstallerUri $dependencyUri
            if ($resolved.Host -ine $feedUri.Host) { throw "AppInstaller dependency is not same-origin: $dependencyUri" }
            $dependencies += [pscustomobject]@{ name = [string]$dependency.Name; version = [string]$dependency.Version; uri = $resolved.AbsoluteUri }
        }
    }
    return [pscustomobject]@{
        packageName = $actualName
        version = $mainVersion
        architecture = $actualArchitecture
        publisher = $actualPublisher
        packageUri = $packageUri.AbsoluteUri
        dependencies = $dependencies
    }
}

function Save-BootstrapAppInstallerPackage($Context, $Item, [string]$Uri, [string]$Kind = 'package') {
    # Each download lands in a per-item cache directory; the leaf name is
    # validated so a crafted feed cannot escape the directory.
    $name = ([string](Get-BootstrapObjectProperty $Item 'name') -replace '[^A-Za-z0-9._-]', '_')
    if ([string]::IsNullOrWhiteSpace($name)) { throw 'AppInstaller item has no safe name' }
    $folder = Assert-BootstrapPlainPath (Join-Path (Join-Path $Context.StateRoot 'downloads') $name)
    $folder = Ensure-BootstrapPlainDirectory $folder
    $leaf = [IO.Path]::GetFileName((Assert-BootstrapAppInstallerUri $Uri).AbsolutePath)
    if ([string]::IsNullOrWhiteSpace($leaf) -or $leaf -notmatch '^[A-Za-z0-9._-]+$') {
        throw "AppInstaller $Kind has an unsafe file name: $Uri"
    }
    $file = Assert-BootstrapPlainPath (Join-Path $folder $leaf)
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        Invoke-WebRequest -Uri $Uri -OutFile "$file.download" -UseBasicParsing -ErrorAction Stop
        Move-Item -LiteralPath "$file.download" -Destination $file -Force
    }
    return [pscustomobject]@{ path = $file; sha256 = (Get-BootstrapFileSha256 $file); uri = $Uri }
}

function Assert-BootstrapMsixSignature([string]$Path, [string]$ExpectedSubject) {
    $signature = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
    if ([string]$signature.Status -ne 'Valid') { throw "AppInstaller package signature is not valid: $($signature.Status)" }
    $subject = ''
    if ($null -ne $signature.SignerCertificate) { $subject = [string]$signature.SignerCertificate.Subject }
    if ([string]::IsNullOrWhiteSpace($subject)) { throw 'AppInstaller package signer certificate is missing' }
    if ($subject.IndexOf($ExpectedSubject, [StringComparison]::OrdinalIgnoreCase) -lt 0) {
        throw "AppInstaller package signer is not the pinned publisher: $subject"
    }
    return [pscustomobject]@{ status = 'Valid'; subject = $subject }
}

function Get-BootstrapInstalledAppxPackage([string]$Name) {
    if (-not (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) { return $null }
    $package = Get-AppxPackage -Name $Name -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $package) { return $null }
    return [pscustomobject]@{
        Name = [string]$package.Name
        Version = [string]$package.Version
        Publisher = [string]$package.Publisher
        InstallLocation = [string](Get-BootstrapObjectProperty $package 'InstallLocation')
    }
}

function Get-BootstrapAppxVolumePath($Item, $Context) {
    $template = [string](Get-BootstrapObjectProperty $Item 'installVolume')
    if ([string]::IsNullOrWhiteSpace($template)) { return '' }
    $policy = Get-BootstrapObjectProperty $Context 'InstallPolicy'
    if ($null -eq $policy -or -not [bool](Get-BootstrapObjectProperty $policy 'preferSecondaryDrive')) { return '' }
    return $template
}

function Resolve-BootstrapAppxVolume([string]$StorePath) {
    $existing = @(Get-AppxVolume -ErrorAction Stop | Where-Object {
        [string](Get-BootstrapObjectProperty $_ 'PackageStorePath') -ieq $StorePath
    } | Select-Object -First 1)
    if ($existing.Count -gt 0) { return $existing[0] }
    return (Add-AppxVolume -Path $StorePath -ErrorAction Stop)
}

function Install-BootstrapAppInstallerApp($Context, $Item) {
    $packageName = [string](Get-BootstrapObjectProperty $Item 'packageName')
    if ([string]::IsNullOrWhiteSpace($packageName)) {
        return [pscustomobject]@{ status = 'manual_required'; message = 'AppInstaller item has no packageName'; details = $Item }
    }
    $expectedPublisher = [string](Get-BootstrapObjectProperty $Item 'publisher')
    $existing = Get-BootstrapInstalledAppxPackage $packageName
    if ($null -ne $existing) {
        # Same semantics as the WinGet provider: never upgrade or move an
        # existing package behind the user.
        return [pscustomobject]@{ status = 'completed'; message = 'Already installed'; details = @{ packageName = $packageName; version = $existing.Version; before = $true; installed = $false; installLocation = [string](Get-BootstrapObjectProperty $existing 'InstallLocation') } }
    }
    if ($Context.DryRun) {
        return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: AppInstaller package not downloaded'; details = @{ packageName = $packageName; dryRun = $true } }
    }
    $feedUri = [string](Get-BootstrapObjectProperty $Item 'uri')
    try {
        $feed = Assert-BootstrapAppInstallerUri $feedUri
        $raw = (Invoke-WebRequest -Uri $feed.AbsoluteUri -UseBasicParsing -ErrorAction Stop).Content
        if ($raw -is [byte[]]) { $raw = [Text.Encoding]::UTF8.GetString($raw) }
        $manifest = [xml]$raw
        $resolved = Test-BootstrapAppInstallerManifest $manifest $Item
    } catch {
        return [pscustomobject]@{ status = 'failed_uncleaned'; message = "AppInstaller feed rejected: $($_.Exception.Message)"; details = @{ uri = $feedUri } }
    }
    $details = [ordered]@{
        packageName = $resolved.packageName
        version = $resolved.version
        architecture = $resolved.architecture
        publisher = $resolved.publisher
        packageUri = $resolved.packageUri
    }
    try {
        $package = Save-BootstrapAppInstallerPackage $Context $Item $resolved.packageUri 'package'
        $details.packagePath = $package.path
        $details.packageSha256 = $package.sha256
        $signature = Assert-BootstrapMsixSignature $package.path $expectedPublisher
        $details.signature = $signature.status
        $details.signer = $signature.subject
    } catch {
        return [pscustomobject]@{ status = 'failed_uncleaned'; message = "AppInstaller package rejected: $($_.Exception.Message)"; details = [pscustomobject]$details }
    }
    $volume = $null
    $volumePath = Get-BootstrapAppxVolumePath $Item $Context
    if (-not [string]::IsNullOrWhiteSpace($volumePath)) {
        $details.attemptedLocation = $volumePath
        try {
            $volume = Resolve-BootstrapAppxVolume $volumePath
        } catch {
            return [pscustomobject]@{ status = 'failed_uncleaned'; message = "AppInstaller volume could not be prepared ($volumePath): $($_.Exception.Message)"; details = [pscustomobject]$details }
        }
    }
    # Dependencies are framework packages signed by their own publisher
    # (Microsoft.VCLibs by Microsoft, for example), so they are validated by
    # signature validity only - never against the app's pinned publisher.
    $dependencyPaths = @()
    foreach ($dependency in @($resolved.dependencies)) {
        try {
            $saved = Save-BootstrapAppInstallerPackage $Context $Item $dependency.uri 'dependency'
            $dependencySignature = Get-AuthenticodeSignature -LiteralPath $saved.path -ErrorAction Stop
            if ([string]$dependencySignature.Status -ne 'Valid') {
                throw "dependency signature is not valid: $($dependencySignature.Status)"
            }
            $dependencyPaths += $saved.path
            if ($null -eq (Get-BootstrapInstalledAppxPackage $dependency.name)) {
                Add-AppxPackage -Path $saved.path -ErrorAction Stop
            }
        } catch {
            return [pscustomobject]@{ status = 'failed_uncleaned'; message = "AppInstaller dependency failed ($($dependency.name)): $($_.Exception.Message)"; details = [pscustomobject]$details }
        }
    }
    $addArguments = @{
        Path = $package.path
        ForceApplicationShutdown = $true
        ErrorAction = 'Stop'
    }
    if ($dependencyPaths.Count -gt 0) { $addArguments['DependencyPath'] = $dependencyPaths }
    if ($null -ne $volume) { $addArguments['Volume'] = $volume }
    try {
        # ForceApplicationShutdown lets the deployment close the apps that hold
        # the shared framework; without it MSIX fails with 0x80073D02 and lists
        # those apps. It only closes the blocking apps, not the whole session.
        Add-AppxPackage @addArguments
    } catch {
        $reason = $_.Exception.Message
        if ($reason -match '0x80073D02') {
            return [pscustomobject]@{
                status = 'manual_required'
                message = 'Dia could not be installed because apps holding the shared framework are in use; close Microsoft Store apps (Widgets, Phone Link, Raycast, …) and rerun. ' + $reason
                details = [pscustomobject]$details
            }
        }
        return [pscustomobject]@{ status = 'failed_uncleaned'; message = "Add-AppxPackage failed: $reason"; details = [pscustomobject]$details }
    }
    $installed = Get-BootstrapInstalledAppxPackage $packageName
    if ($null -eq $installed) {
        return [pscustomobject]@{ status = 'failed_uncleaned'; message = 'AppInstaller package installed but Get-AppxPackage does not report it'; details = [pscustomobject]$details }
    }
    $details.installedVersion = $installed.Version
    $details.installedAt = [DateTime]::UtcNow.ToString('o')
    if (-not [string]::IsNullOrWhiteSpace([string]$installed.InstallLocation)) {
        $details.actualLocation = [string]$installed.InstallLocation
    }
    $Context.State.installedDownloads = @($Context.State.installedDownloads) + [pscustomobject]@{ name = [string]$Item.name; packageName = $packageName; version = $installed.Version; sha256 = $package.sha256; at = $details.installedAt }
    Save-BootstrapContext $Context
    return [pscustomobject]@{ status = 'completed'; message = "Installed and verified: $($installed.Version)"; details = [pscustomobject]$details }
}

function Get-BootstrapPortableHandoffArchivePath([string]$StateRoot, $Item, [switch]$EnsureDirectory) {
    $uri = [Uri]([string](Get-BootstrapObjectProperty $Item 'url'))
    $leaf = [IO.Path]::GetFileName($uri.AbsolutePath)
    if ([string]::IsNullOrWhiteSpace($leaf) -or $leaf -notmatch '^[A-Za-z0-9._-]+$') {
        throw "Portable handoff URL has an unsafe archive name: $($uri.AbsoluteUri)"
    }
    $name = ([string](Get-BootstrapObjectProperty $Item 'name') -replace '[^A-Za-z0-9._-]', '_')
    if ([string]::IsNullOrWhiteSpace($name)) { throw 'Portable handoff item has no safe name' }
    $root = Assert-BootstrapPlainPath (Join-Path (Join-Path $StateRoot 'downloads') $name)
    if ($EnsureDirectory) { $root = Ensure-BootstrapPlainDirectory $root }
    return Assert-BootstrapPlainPath (Join-Path $root $leaf)
}

function Get-BootstrapPortableHandoffTarget($Item, [string]$PortableAppsRoot) {
    if ([string]::IsNullOrWhiteSpace($PortableAppsRoot)) { return '' }
    $directory = [string](Get-BootstrapObjectProperty $Item 'portableDirectory')
    if (-not (Test-BootstrapSafeRelativePath $directory)) { throw "Portable handoff directory is unsafe: $directory" }
    $root = Assert-BootstrapPlainPath $PortableAppsRoot
    if (Test-Path -LiteralPath $root -PathType Leaf) { throw "PortableApps root is not a directory: $root" }
    $target = Assert-BootstrapPlainPath (Join-Path $root ($directory -replace '/', '\\'))
    if (-not (Test-BootstrapPathWithinRoot $target $root)) { throw "Portable handoff target escapes the selected root: $target" }
    return $target
}

function Get-BootstrapPortableHandoffLayout($Item, [string]$PortableAppsRoot) {
    $target = Get-BootstrapPortableHandoffTarget $Item $PortableAppsRoot
    if ([string]::IsNullOrWhiteSpace($target)) {
        return [pscustomobject]@{ valid = $false; reason = 'PortableApps root was not supplied'; target = ''; launcher = ''; coreExecutable = '' }
    }
    $launcherRelative = [string](Get-BootstrapObjectProperty (Get-BootstrapObjectProperty $Item 'verification') 'launcher')
    $coreRelative = [string](Get-BootstrapObjectProperty (Get-BootstrapObjectProperty $Item 'verification') 'coreExecutable')
    $launcher = Assert-BootstrapPlainPath (Join-Path $target ($launcherRelative -replace '/', [string][IO.Path]::DirectorySeparatorChar))
    $core = Assert-BootstrapPlainPath (Join-Path $target ($coreRelative -replace '/', [string][IO.Path]::DirectorySeparatorChar))
    if (-not (Test-Path -LiteralPath $target -PathType Container)) {
        return [pscustomobject]@{ valid = $false; reason = 'Selected PortableApps application directory is absent'; target = $target; launcher = $launcher; coreExecutable = $core }
    }
    if (-not (Test-Path -LiteralPath $launcher -PathType Leaf)) {
        return [pscustomobject]@{ valid = $false; reason = 'PortableApps launcher is absent'; target = $target; launcher = $launcher; coreExecutable = $core }
    }
    if (-not (Test-Path -LiteralPath $core -PathType Leaf)) {
        return [pscustomobject]@{ valid = $false; reason = 'PotPlayer core executable is absent'; target = $target; launcher = $launcher; coreExecutable = $core }
    }
    try {
        $launcher = Assert-BootstrapPlainExistingFile $launcher 'PortableApps launcher'
        $core = Assert-BootstrapPlainExistingFile $core 'PotPlayer core executable'
    } catch {
        return [pscustomobject]@{ valid = $false; reason = $_.Exception.Message; target = $target; launcher = $launcher; coreExecutable = $core }
    }
    return [pscustomobject]@{
        valid = $true
        reason = ''
        target = $target
        launcher = $launcher
        coreExecutable = $core
        launcherSha256 = Get-BootstrapFileSha256 $launcher
        coreExecutableSha256 = Get-BootstrapFileSha256 $core
    }
}

function Get-BootstrapAuthenticodeInfo([string]$Path) {
    try {
        $signature = Get-AuthenticodeSignature -FilePath $Path -ErrorAction Stop
        $subject = if ($null -ne $signature.SignerCertificate) { [string]$signature.SignerCertificate.Subject } else { '' }
        $thumbprint = if ($null -ne $signature.SignerCertificate) { [string]$signature.SignerCertificate.Thumbprint } else { '' }
        return [pscustomobject]@{ status = [string]$signature.Status; subject = $subject; thumbprint = $thumbprint }
    } catch {
        return [pscustomobject]@{ status = 'unavailable'; subject = ''; thumbprint = ''; error = $_.Exception.Message }
    }
}

function Test-BootstrapPortableHandoffCompletion($Context, $Item, $Result) {
    $details = Get-BootstrapObjectProperty $Result 'details'
    $portableAppsRoot = [string](Get-BootstrapObjectProperty $details 'portableAppsRoot')
    $userPhaseRoot = [string](Get-BootstrapObjectProperty $details 'userPhaseRoot')
    if ([string]::IsNullOrWhiteSpace($portableAppsRoot) -or [string]::IsNullOrWhiteSpace($userPhaseRoot)) { return $false }
    try {
        $expectedRoot = Get-BootstrapUserPhaseStateRoot $Context.RunId
        if ([IO.Path]::GetFullPath($userPhaseRoot) -ine [IO.Path]::GetFullPath($expectedRoot)) { return $false }
        $archive = Get-BootstrapPortableHandoffArchivePath $userPhaseRoot $Item
        $archive = Assert-BootstrapPlainExistingFile $archive 'PortableApps archive'
        $expected = ([string](Get-BootstrapObjectProperty $Item 'checksum') -replace '(?i)^sha256:', '').ToLowerInvariant()
        if ((Get-BootstrapFileSha256 $archive) -ne $expected) { return $false }
        $layout = Get-BootstrapPortableHandoffLayout $Item $portableAppsRoot
        if (-not [bool]$layout.valid) { return $false }
        foreach ($field in @('launcherSha256', 'coreExecutableSha256')) {
            $recorded = [string](Get-BootstrapObjectProperty $details $field)
            $live = [string](Get-BootstrapObjectProperty $layout $field)
            if ([string]::IsNullOrWhiteSpace($recorded) -or $recorded -notmatch '^[0-9a-f]{64}$' -or $recorded -cne $live) { return $false }
        }
        return $true
    } catch { return $false }
}

function Install-BootstrapPortableHandoff($Context, $Item, [string]$PortableAppsRoot, [switch]$Launch, [switch]$Confirm) {
    if ($Context.DryRun) {
        return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: PortableApps download and interactive handoff not executed'; details = @{ url = [string]$Item.url; dryRun = $true } }
    }
    if ([string]$Item.checksum -notmatch '(?i)^sha256:([0-9a-f]{64})$') {
        return [pscustomobject]@{ status = 'failed_uncleaned'; message = "Invalid PortableApps checksum policy: $($Item.checksum)"; details = $Item }
    }
    $expected = $Matches[1].ToLowerInvariant()
    $uri = [Uri]([string]$Item.url)
    $archive = Get-BootstrapPortableHandoffArchivePath $Context.StateRoot $Item -EnsureDirectory
    if (-not (Test-Path -LiteralPath $archive -PathType Leaf)) {
        $temporary = "$archive.download"
        try {
            Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
            Invoke-WebRequest -Uri $uri.AbsoluteUri -OutFile $temporary -UseBasicParsing -TimeoutSec 900 -ErrorAction Stop
            $actual = Get-BootstrapFileSha256 $temporary
            if ($actual -ne $expected) {
                Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
                return [pscustomobject]@{ status = 'failed_cleaned'; message = "PortableApps archive SHA-256 mismatch: $actual"; details = @{ url = $uri.AbsoluteUri; expected = $expected; actual = $actual } }
            }
            Move-Item -LiteralPath $temporary -Destination $archive -Force -ErrorAction Stop
        } catch {
            Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
            return [pscustomobject]@{ status = 'failed_cleaned'; message = "PortableApps download failed: $($_.Exception.Message)"; details = @{ url = $uri.AbsoluteUri; archive = $archive } }
        }
    }
    $archive = Assert-BootstrapPlainExistingFile $archive 'PortableApps archive'
    $actual = Get-BootstrapFileSha256 $archive
    if ($actual -ne $expected) {
        Remove-Item -LiteralPath $archive -Force -ErrorAction SilentlyContinue
        return [pscustomobject]@{ status = 'failed_cleaned'; message = "Cached PortableApps archive SHA-256 mismatch: $actual"; details = @{ archive = $archive; expected = $expected; actual = $actual } }
    }
    $signature = Get-BootstrapAuthenticodeInfo $archive
    $layout = Get-BootstrapPortableHandoffLayout $Item $PortableAppsRoot
    $details = [ordered]@{
        url = $uri.AbsoluteUri
        archive = $archive
        sha256 = $expected
        signature = $signature
        portableAppsRoot = $PortableAppsRoot
        userPhaseRoot = $Context.StateRoot
        launcherSha256 = [string](Get-BootstrapObjectProperty $layout 'launcherSha256')
        coreExecutableSha256 = [string](Get-BootstrapObjectProperty $layout 'coreExecutableSha256')
        layout = $layout
    }
    if ($layout.valid -and $Confirm) {
        return [pscustomobject]@{ status = 'completed'; message = 'Interactive PortableApps deployment explicitly confirmed; launcher and core executable verified'; details = [pscustomobject]$details }
    }
    if ($layout.valid) {
        return [pscustomobject]@{ status = 'manual_required'; message = 'PortableApps layout exists, but user confirmation is required before recording interactive deployment as complete'; details = [pscustomobject]$details }
    }
    if ($Launch) {
        if ([string]::IsNullOrWhiteSpace($PortableAppsRoot)) {
            return [pscustomobject]@{ status = 'manual_required'; message = 'PortableApps archive verified; select -PortableAppsRoot before explicitly launching its interactive installer'; details = [pscustomobject]$details }
        }
        if ([string]$signature.status -in @('HashMismatch', 'NotTrusted', 'UnknownError')) {
            return [pscustomobject]@{ status = 'manual_required'; message = "PortableApps archive hash is verified, but Authenticode status '$($signature.status)' blocks automatic launch; inspect it manually"; details = [pscustomobject]$details }
        }
        try {
            $process = Start-Process -FilePath $archive -PassThru -ErrorAction Stop
            $details.launchPid = [int]$process.Id
            return [pscustomobject]@{ status = 'manual_required'; message = 'Verified PortableApps installer launched interactively; choose the requested destination, then rerun with -ConfirmPortableHandoff to verify the layout'; details = [pscustomobject]$details }
        } catch {
            return [pscustomobject]@{ status = 'manual_required'; message = "PortableApps archive verified but interactive launch failed: $($_.Exception.Message)"; details = [pscustomobject]$details }
        }
    }
    return [pscustomobject]@{ status = 'manual_required'; message = 'PortableApps archive downloaded and SHA-256 verified; inspect it and explicitly launch the interactive installer when ready' ; details = [pscustomobject]$details }
}

function Get-BootstrapRimeConfigCompatibility([string]$TargetRoot) {
    $configDirectory = Join-Path $env:LOCALAPPDATA 'config-rime'
    $configPath = Join-Path $configDirectory 'rime.json'
    $registryPath = 'HKCU:\Software\Rime\Weasel'
    $details = [ordered]@{
        configPath = $configPath
        targetRoot = $TargetRoot
        configuredRoot = $null
        selector = $null
        conflicts = @()
    }
    $conflicts = New-Object Collections.Generic.List[string]
    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        try {
            $config = Read-BootstrapJson $configPath
            $formatProperty = $config.PSObject.Properties['format']
            $managerProperty = $config.PSObject.Properties['manager']
            $rootProperty = $config.PSObject.Properties['root']
            if ($null -eq $formatProperty -or $formatProperty.Value -ne 1 -or
                $null -eq $managerProperty -or [string]$managerProperty.Value -cne 'config-rime') {
                [void]$conflicts.Add("canonical config is not a managed config-rime file: $configPath")
            } elseif ($null -eq $rootProperty -or [string]::IsNullOrWhiteSpace([string]$rootProperty.Value)) {
                [void]$conflicts.Add("canonical config has no root: $configPath")
            } else {
                $configuredRoot = [string]$rootProperty.Value
                $details.configuredRoot = $configuredRoot
                if ([IO.Path]::GetFullPath($configuredRoot) -ine [IO.Path]::GetFullPath($TargetRoot)) {
                    [void]$conflicts.Add("canonical config points elsewhere: $configuredRoot")
                }
            }
        } catch {
            [void]$conflicts.Add("canonical config is unreadable: $configPath")
        }
    }
    $selectorSnapshot = $null
    try {
        $selectorSnapshot = Get-BootstrapRegistryValueSnapshot $registryPath 'RimeUserDir'
    } catch {
        [void]$conflicts.Add("RimeUserDir cannot be read: $registryPath")
        $selectorSnapshot = [pscustomobject]@{ Exists = $false; Value = $null }
    }
    if ($selectorSnapshot.Exists) {
        $selectorValue = [string]$selectorSnapshot.Value
        $details.selector = $selectorValue
        if ([string]::IsNullOrWhiteSpace($selectorValue)) {
            [void]$conflicts.Add('RimeUserDir exists but is empty')
        } else {
            try {
                $selectorFull = [IO.Path]::GetFullPath($selectorValue)
                if ([IO.Path]::GetFileName($selectorFull) -ine 'RimeConfig') {
                    [void]$conflicts.Add("RimeUserDir is not a RimeConfig selector: $selectorValue")
                } elseif ([IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($selectorFull)) -ine [IO.Path]::GetFullPath($TargetRoot)) {
                    [void]$conflicts.Add("RimeUserDir points elsewhere: $selectorValue")
                }
            } catch {
                [void]$conflicts.Add("RimeUserDir is not a valid local path: $selectorValue")
            }
        }
    }
    $details.conflicts = @($conflicts)
    if ($conflicts.Count -gt 0) {
        return [pscustomobject]@{
            compatible = $false
            message = 'Existing RIME configuration points to another root; preserved it for manual review'
            details = [pscustomobject]$details
        }
    }
    return [pscustomobject]@{
        compatible = $true
        message = 'Existing RIME configuration is compatible with bootstrap root'
        details = [pscustomobject]$details
    }
}

function Invoke-BootstrapRime($Context, [switch]$SkipRime) {
    if ($SkipRime) { return [pscustomobject]@{ status = 'skipped'; message = 'RIME component disabled by parameter'; details = $null } }
    $script = Join-Path $Context.RepoRoot 'windows\install.ps1'
    if (-not (Test-Path -LiteralPath $script -PathType Leaf)) { return [pscustomobject]@{ status = 'failed_uncleaned'; message = "RIME installer missing: $script"; details = $null } }
    if ($Context.DryRun) { return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: RIME installer not executed'; details = @{ script = $script } } }
    $pwsh = Get-BootstrapPwshPath
    if (-not $pwsh) { return [pscustomobject]@{ status = 'manual_required'; message = 'PowerShell 7 is required for the RIME installer'; details = $null } }
    $rimeRoot = Join-Path $env:LOCALAPPDATA 'RimeProfiles'
    $configCheck = Get-BootstrapRimeConfigCompatibility $rimeRoot
    if (-not $configCheck.compatible) {
        return [pscustomobject]@{ status = 'manual_required'; message = [string]$configCheck.message; details = $configCheck.details }
    }
    $cache = Join-Path $Context.StateRoot 'downloads\rime'
    $reportPath = Join-Path $rimeRoot 'install-report.json'
    $beforeHash = $null
    $beforeWrite = [DateTime]::MinValue
    if (Test-Path -LiteralPath $reportPath -PathType Leaf) {
        $beforeHash = Get-BootstrapFileSha256 $reportPath
        $beforeWrite = (Get-Item -LiteralPath $reportPath -Force).LastWriteTimeUtc
    }
    $startedAt = [DateTime]::UtcNow
    # -Profiles is omitted deliberately: `pwsh -File` binds only the first token of
    # a multi-value parameter (a comma-joined "ice,mint,moqi" fails ValidateSet),
    # and windows/install.ps1 already defaults to all three profiles.
    $args = @('-NoProfile','-File',$script,'-InitialProfile','mint','-DeployMode','Quiet','-RimeRoot',$rimeRoot,'-CacheDirectory',$cache,'-NoRaycast','-PassThru')
    $result = Invoke-BootstrapExternal $pwsh $args -LogPath $Context.LogPath
    Write-BootstrapLog $Context ("RIME: $($result.Output)")
    $reportHash = $null
    $report = $null
    if (Test-Path -LiteralPath $reportPath -PathType Leaf) {
        $reportHash = Get-BootstrapFileSha256 $reportPath
        try { $report = Read-BootstrapJson $reportPath } catch { }
    }
    $reportWrite = if (Test-Path -LiteralPath $reportPath -PathType Leaf) { (Get-Item -LiteralPath $reportPath -Force).LastWriteTimeUtc } else { [DateTime]::MinValue }
    $reportStartedAt = [DateTime]::MinValue
    if ($null -ne $report -and $null -ne $report.PSObject.Properties['startedAt']) {
        try { $reportStartedAt = ConvertTo-BootstrapUtcDateTime $report.startedAt } catch { }
    }
    $details = [ordered]@{
        output = $result.Output
        root = $rimeRoot
        reportSha256 = $reportHash
        invocationStartedAtUtc = $startedAt.ToUniversalTime().ToString('o')
        reportWriteTimeUtc = $reportWrite.ToUniversalTime().ToString('o')
        reportStartedAtUtc = $reportStartedAt.ToString('o')
        fresh = $false
    }
    if ($result.ExitCode -ne 0) { return [pscustomobject]@{ status = 'failed_uncleaned'; message = "Mint RIME installer failed with exit code $($result.ExitCode)"; details = [pscustomobject]$details } }
    $freshWindowStart = $startedAt.AddSeconds(-2)
    $fresh = (Test-Path -LiteralPath $reportPath -PathType Leaf) -and
        ($reportWrite -ge $freshWindowStart) -and
        ($reportStartedAt -ge $startedAt) -and
        (-not $beforeHash -or $reportWrite -gt $beforeWrite) -and
        ($null -eq $beforeHash -or $reportHash -ne $beforeHash) -and
        ($null -ne $report) -and
        ($null -ne $report.PSObject.Properties['root']) -and
        ([IO.Path]::GetFullPath([string]$report.root) -ieq [IO.Path]::GetFullPath($rimeRoot))
    $details.fresh = [bool]$fresh
    if (-not $fresh) { return [pscustomobject]@{ status = 'failed_uncleaned'; message = 'RIME installer returned success without a fresh readable install-report.json written during this invocation'; details = [pscustomobject]$details } }
    $completedProfiles = @($report.Results |
        Where-Object { [string]$_.Profile -in @('ice', 'mint', 'moqi') -and [string]$_.Status -eq 'completed' } |
        ForEach-Object { [string]$_.Profile })
    $missingProfiles = @(@('ice', 'mint', 'moqi') | Where-Object { $_ -notin $completedProfiles })
    if ($missingProfiles.Count -gt 0) {
        return [pscustomobject]@{ status = 'failed_uncleaned'; message = "RIME report is missing completed profiles: $($missingProfiles -join ', ')"; details = [pscustomobject]$details }
    }
    return [pscustomobject]@{ status = 'completed'; message = 'RIME profiles (ice, mint, moqi) installed; input-method registration follows'; details = [pscustomobject]$details }
}

function Get-BootstrapLanguageSnapshot {
    $command = Get-Command Get-WinUserLanguageList -ErrorAction SilentlyContinue
    if (-not $command) { return $null }
    $list = @(Get-WinUserLanguageList)
    return @($list | ForEach-Object {
        $tags = @([string]$_.LanguageTag -split '[\s,]+' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        [pscustomobject]@{
            LanguageTag = [string]$_.LanguageTag
            # Windows can merge several tags into one entry ("en-US zh-Hans-CN"),
            # so callers must match a single tag, not the joined string.
            LanguageTags = $tags
            InputMethodTips = @($_.InputMethodTips)
        }
    })
}

function Test-BootstrapLanguageTagPresent($Snapshot, [string]$Pattern) {
    # An entry holds one or more space/comma separated tags; match any of them.
    foreach ($entry in @($Snapshot)) {
        if ($null -eq $entry) { continue }
        $tags = @(Get-BootstrapObjectProperty $entry 'LanguageTags' |
            Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
        if ($tags.Count -eq 0) {
            # Older snapshots (and hand-built callers) only carry LanguageTag.
            $tags = @(([string](Get-BootstrapObjectProperty $entry 'LanguageTag')) -split '[\s,]+' |
                Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        }
        foreach ($tag in $tags) {
            if ([string]$tag -match $Pattern) { return $true }
        }
    }
    return $false
}

function Configure-BootstrapMintInputMethod($Context) {
    if ($Context.DryRun) {
        return [pscustomobject]@{ status = 'skipped'; message = 'Dry run: current-user input method discovery/configuration not executed'; details = $null }
    }
    $getList = Get-Command Get-WinUserLanguageList -ErrorAction SilentlyContinue
    $setDefault = Get-Command Set-WinDefaultInputMethodOverride -ErrorAction SilentlyContinue
    if (-not $getList -or -not $setDefault) {
        return [pscustomobject]@{ status = 'manual_required'; message = 'Windows language cmdlets unavailable; configure Mint RIME in current-user language settings'; details = $null }
    }
    $before = Get-BootstrapLanguageSnapshot
    $Context.State.languageSnapshotBefore = $before
    Save-BootstrapContext $Context
    $rimeTip = $null
    $expectedTip = '0804:E0210804'
    $hasChinese = Test-BootstrapLanguageTagPresent $before '(?i)^zh'
    # Weasel registers as a GUID-keyed TIP ("0804:{A3F4CDED-...}{...}"), while
    # some builds expose the flat "0804:E02xxxxx0804" form. Accept both: match a
    # zh-Hans tip that is not the Microsoft Pinyin IME.
    $rimeEntry = @($before | ForEach-Object {
        foreach ($tip in @($_.InputMethodTips)) {
            $value = [string]$tip
            if ($value -match '(?i)^0804:E02\d+0804$') { [pscustomobject]@{ Tip = $value } }
            elseif ($value -match '(?i)^0804:\{A3F4CDED-B1E9-41EE-9CA6-7B4D0DE6CB0A\}') { [pscustomobject]@{ Tip = $value } }
        }
    } | Select-Object -First 1)
    if ($rimeEntry.Count -gt 0) { $rimeTip = [string]$rimeEntry[0].Tip }
    $hasRime = -not [string]::IsNullOrWhiteSpace($rimeTip)
    if (-not $hasRime) { $rimeTip = $expectedTip }
    if (-not $hasChinese) {
        return [pscustomobject]@{ status = 'manual_required'; message = 'Chinese language is not present; preserved existing language list and did not add one automatically'; details = @{ before = $before } }
    }
    if (-not $hasRime) {
        return [pscustomobject]@{ status = 'manual_required'; message = 'Mint/Weasel input tip is not registered; preserved existing input methods'; details = @{ before = $before; expectedTip = $rimeTip } }
    }
    Set-WinDefaultInputMethodOverride -InputTip $rimeTip -ErrorAction Stop
    $after = Get-BootstrapLanguageSnapshot
    if (-not (Test-BootstrapLanguageTagPresent $after '(?i)^en')) { return [pscustomobject]@{ status = 'manual_required'; message = 'Mint became available, but no English language entry was found; no existing entry was removed'; details = @{ after = $after } } }
    return [pscustomobject]@{ status = 'completed'; message = 'Mint/Weasel set as default Chinese input method; English entry preserved'; details = @{ inputTip = $rimeTip; before = $before; after = $after } }
}

function Get-BootstrapVerification($Context, $Items = @()) {
    if ($Context.DryRun) { return @() }
    $selectedItems = @($Items | Where-Object { $null -ne $_ })
    if ([string]$Context.State.profile -eq 'Extension') {
        $checks = @()
        foreach ($item in $selectedItems) {
            if (-not (Test-BootstrapExtensionPackageItem $item)) { continue }
            $result = Get-BootstrapLatestResult $Context ([string]$item.name)
            if ($null -eq $result) { continue }
            if ([string]$item.mode -eq 'winget' -and [string]$result.status -eq 'completed') {
                $ok = Test-BootstrapComponentStillComplete $Context $item
                $checks += [pscustomobject]@{
                    name = "component:$($item.name)"
                    ok = [bool]$ok
                    detail = if ($ok) { 'live WinGet completion check passed' } else { 'live WinGet completion check failed' }
                }
            }
        }
        return $checks
    }
    $checks = @()
    foreach ($entry in @(
        @{ Name = 'git'; Command = 'git.exe' },
        @{ Name = 'powershell7'; Command = 'pwsh.exe' },
        @{ Name = 'terminal'; Command = 'wt.exe' }
    )) {
        $checks += [pscustomobject]@{ name = $entry.Name; ok = ($null -ne (Get-BootstrapCommandPath $entry.Command)); detail = $entry.Command }
    }
    $wsl = Test-BootstrapWsl
    $checks += [pscustomobject]@{ name = 'wsl'; ok = $wsl.available -and $wsl.distro -and $wsl.version2; detail = $wsl.message }
    foreach ($path in (Get-BootstrapProfilePaths)) {
        $checks += [pscustomobject]@{ name = 'profile'; ok = ((Test-Path -LiteralPath $path -PathType Leaf) -and ((Get-Content -LiteralPath $path -Raw) -match '# >>> my-windows-config >>>')); detail = $path }
    }
    # A completed component result is only trustworthy when its live state still
    # matches. Missing results are skipped for fresh -Verify diagnostics.
    foreach ($item in @(
        [pscustomobject]@{ name = 'JetBrains Mono Nerd Font'; mode = 'font' },
        [pscustomobject]@{ name = 'Mint RIME'; mode = 'rime' },
        [pscustomobject]@{ name = 'Mint input method default'; mode = 'input-method' },
        [pscustomobject]@{ name = 'PowerShell profiles'; mode = 'powershell-profile' }
    )) {
        $result = Get-BootstrapLatestResult $Context ([string]$item.name)
        if ($null -eq $result) { continue }
        $ok = Test-BootstrapComponentStillComplete $Context $item
        $checks += [pscustomobject]@{
            name = "component:$($item.name)"
            ok = [bool]$ok
            detail = if ($ok) { 'live completion check passed' } else { "live completion check failed for recorded status $($result.status)" }
        }
    }
    return $checks
}

function Test-BootstrapPathWithinRoot([string]$Path, [string]$Root) {
    try {
        $full = [IO.Path]::GetFullPath($Path)
        $rootFull = [IO.Path]::GetFullPath($Root)
        if ($rootFull.Length -gt 1) { $rootFull = $rootFull.TrimEnd([char[]]@('\', '/')) }
        return $full.Equals($rootFull, [StringComparison]::OrdinalIgnoreCase) -or
            $full.StartsWith($rootFull + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)
    } catch {
        return $false
    }
}

function Test-BootstrapOwnedCleanupPath([string]$Path) {
    $roots = @()
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) { $roots += $env:LOCALAPPDATA }
    $documents = [Environment]::GetFolderPath('MyDocuments')
    if (-not [string]::IsNullOrWhiteSpace($documents)) { $roots += $documents }
    foreach ($root in $roots) {
        if (Test-BootstrapPathWithinRoot $Path ([string]$root)) { return $true }
    }
    return $false
}

function Test-BootstrapComponentNeedsCleanup($Context, [string]$Component) {
    if ([string]::IsNullOrWhiteSpace($Component)) { return $false }
    $result = Get-BootstrapLatestResult $Context $Component
    if ($null -eq $result) { return $false }
    return [string]$result.status -in @('failed', 'failed_cleaned', 'failed_uncleaned', 'recovery_required')
}

function Test-BootstrapPowerShellProfileCompletion($Context) {
    $block = Get-BootstrapProfileBlock $Context.BootstrapRoot
    $start = '# >>> my-windows-config >>>'
    $end = '# <<< my-windows-config <<<'
    $expected = $start + [Environment]::NewLine + $block.Trim() + [Environment]::NewLine + $end
    foreach ($path in (Get-BootstrapProfilePaths)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
        $text = Get-Content -LiteralPath $path -Raw
        $match = [regex]::Match($text, [regex]::Escape($start) + '.*?' + [regex]::Escape($end), [Text.RegularExpressions.RegexOptions]::Singleline)
        if (-not $match.Success -or $match.Value.TrimEnd() -cne $expected.TrimEnd()) { return $false }
    }
    return $true
}

function Test-BootstrapFontCompletion($Context, $Result) {
    $details = Get-BootstrapObjectProperty $Result 'details'
    $files = @((Get-BootstrapObjectProperty $details 'files'))
    $directory = [string](Get-BootstrapObjectProperty $details 'directory')
    if ([string]::IsNullOrWhiteSpace($directory) -or $files.Count -eq 0) { return $false }
    $fontKey = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
    if (-not (Test-Path -LiteralPath $fontKey)) { return $false }
    foreach ($name in $files) {
        $path = Join-Path $directory ([IO.Path]::GetFileName([string]$name))
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
        $display = [IO.Path]::GetFileNameWithoutExtension([string]$name)
        $property = Get-BootstrapRegistryValue $fontKey $display
        try {
            if ([IO.Path]::GetFullPath([string]$property) -ine [IO.Path]::GetFullPath($path)) { return $false }
        } catch { return $false }
    }
    return $true
}

function Test-BootstrapInputMethodCompletion($Result) {
    $details = Get-BootstrapObjectProperty $Result 'details'
    $inputTip = [string](Get-BootstrapObjectProperty $details 'inputTip')
    if ([string]::IsNullOrWhiteSpace($inputTip)) { return $false }
    try {
        $current = Get-BootstrapLanguageSnapshot
        if ($null -eq $current) { return $false }
        $hasTip = @($current | ForEach-Object {
            foreach ($tip in @($_.InputMethodTips)) {
                if ([string]$tip -ieq $inputTip) { $_ }
            }
        }).Count -gt 0
        $hasEnglish = Test-BootstrapLanguageTagPresent $current '(?i)^en'
        if (-not $hasTip -or -not $hasEnglish) { return $false }
        $getDefault = Get-Command Get-WinDefaultInputMethodOverride -ErrorAction SilentlyContinue
        if ($null -ne $getDefault) {
            $default = Get-WinDefaultInputMethodOverride -ErrorAction Stop
            $defaultProperty = $default.PSObject.Properties['InputTip']
            if ($null -ne $defaultProperty -and [string]$defaultProperty.Value -ine $inputTip) { return $false }
        }
        return $true
    } catch { return $false }
}

function Test-BootstrapRimeCompletion($Result) {
    if ([string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) { return $false }
    $root = Join-Path $env:LOCALAPPDATA 'RimeProfiles'
    $reportPath = Join-Path $root 'install-report.json'
    if (-not (Test-Path -LiteralPath $reportPath -PathType Leaf)) { return $false }
    try {
        $details = Get-BootstrapObjectProperty $Result 'details'
        foreach ($field in @('root', 'reportSha256', 'invocationStartedAtUtc', 'reportWriteTimeUtc', 'reportStartedAtUtc', 'fresh')) {
            if ($null -eq (Get-BootstrapObjectProperty $details $field)) { return $false }
        }
        if (-not [bool](Get-BootstrapObjectProperty $details 'fresh')) { return $false }
        $resultRoot = [string](Get-BootstrapObjectProperty $details 'root')
        if ([string]::IsNullOrWhiteSpace($resultRoot) -or [IO.Path]::GetFullPath($resultRoot) -ine [IO.Path]::GetFullPath($root)) { return $false }
        $resultHash = [string](Get-BootstrapObjectProperty $details 'reportSha256')
        if ([string]::IsNullOrWhiteSpace($resultHash) -or $resultHash -notmatch '^[0-9a-fA-F]{64}$') { return $false }
        $invocationStartedAt = ConvertTo-BootstrapUtcDateTime (Get-BootstrapObjectProperty $details 'invocationStartedAtUtc')
        $recordedWrite = ConvertTo-BootstrapUtcDateTime (Get-BootstrapObjectProperty $details 'reportWriteTimeUtc')
        $recordedReportStartedAt = ConvertTo-BootstrapUtcDateTime (Get-BootstrapObjectProperty $details 'reportStartedAtUtc')
        $currentWrite = (Get-Item -LiteralPath $reportPath -Force).LastWriteTimeUtc
        if ($currentWrite -lt $invocationStartedAt.AddSeconds(-2) -or $currentWrite -lt $recordedWrite) { return $false }
        $report = Read-BootstrapJson $reportPath
        $reportStartedAt = ConvertTo-BootstrapUtcDateTime $report.startedAt
        if ($reportStartedAt -lt $invocationStartedAt -or $reportStartedAt -lt $recordedReportStartedAt) { return $false }
        if ($null -eq $report.PSObject.Properties['root'] -or [IO.Path]::GetFullPath([string]$report.root) -ine [IO.Path]::GetFullPath($root)) { return $false }
        $completedProfiles = @($report.Results |
            Where-Object { [string]$_.Profile -in @('ice', 'mint', 'moqi') -and [string]$_.Status -eq 'completed' } |
            ForEach-Object { [string]$_.Profile })
        # Every requested profile must be completed; one missing scheme is a gap,
        # not a success.
        foreach ($required in @('ice', 'mint', 'moqi')) {
            if ($required -notin $completedProfiles) { return $false }
        }
        return (Get-BootstrapFileSha256 $reportPath) -eq $resultHash.ToLowerInvariant()
    } catch { return $false }
}

function Test-BootstrapComponentStillComplete($Context, $Item) {
    if ($Context.DryRun) { return $false }
    try {
        $name = [string]$Item.name
        $result = Get-BootstrapLatestResult $Context $name
        if ($null -eq $result -or [string]$result.status -ne 'completed') { return $false }
        switch ([string]$Item.mode) {
            'winget' {
                $winget = Get-BootstrapCommandPath 'winget.exe'
                return ($null -ne $winget -and (Test-BootstrapWingetInstalled $winget ([string]$Item.wingetId)))
            }
            'wsl' {
                $check = Test-BootstrapWsl
                return ($check.available -and $check.distro -and $check.version2)
            }
            'font' { return (Test-BootstrapFontCompletion $Context $result) }
            'download' { return (Test-BootstrapDownloadCompletion $result) }
            'appinstaller' { return ($null -ne (Get-BootstrapInstalledAppxPackage ([string](Get-BootstrapObjectProperty $Item 'packageName')))) }
            'portable-handoff' { return (Test-BootstrapPortableHandoffCompletion $Context $Item $result) }
            'powershell-profile' { return (Test-BootstrapPowerShellProfileCompletion $Context) }
            'rime' { return (Test-BootstrapRimeCompletion $result) }
            'input-method' { return (Test-BootstrapInputMethodCompletion $result) }
            default { return $false }
        }
    } catch {
        Write-BootstrapLog $Context "Live completion check failed for $($Item.name): $($_.Exception.Message)" 'WARN'
        return $false
    }
}

function Invoke-BootstrapCleanup($Context) {
    if ($Context.DryRun) {
        return @([pscustomobject]@{ status = 'skipped'; reason = 'dry run: cleanup not executed' })
    }
    $outcomes = @()
    foreach ($entry in @($Context.State.ownedFiles)) {
        if (-not (Test-BootstrapComponentNeedsCleanup $Context ([string]$entry.component))) { continue }
        if ([string]::IsNullOrWhiteSpace([string]$entry.path)) { continue }
        $full = [IO.Path]::GetFullPath([string]$entry.path)
        if (-not (Test-BootstrapOwnedCleanupPath $full)) {
            $outcomes += [pscustomobject]@{ path = $full; status = 'refused'; reason = 'outside owned cleanup roots' }
            continue
        }
        try {
            if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
                $outcomes += [pscustomobject]@{ path = $full; status = 'absent' }
            } elseif ((Get-BootstrapFileSha256 $full) -ne [string]$entry.sha256) {
                $outcomes += [pscustomobject]@{ path = $full; status = 'preserved'; reason = 'file changed after bootstrap created it' }
            } else {
                Remove-Item -LiteralPath $full -Force -ErrorAction Stop
                $outcomes += [pscustomobject]@{ path = $full; status = 'removed' }
            }
        } catch {
            $outcomes += [pscustomobject]@{ path = $full; status = 'failed'; reason = $_.Exception.Message }
        }
    }
    foreach ($entry in @($Context.State.createdRegistryValues)) {
        if (-not (Test-BootstrapComponentNeedsCleanup $Context ([string]$entry.component)) ) { continue }
        if ([string]$entry.path -ine 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts') {
            $outcomes += [pscustomobject]@{ path = "$($entry.path)::$($entry.name)"; status = 'refused'; reason = 'registry path is outside bootstrap-owned font registrations' }
            continue
        }
        try {
            if (-not (Test-Path -LiteralPath ([string]$entry.path) -PathType Container)) {
                $outcomes += [pscustomobject]@{ path = "$($entry.path)::$($entry.name)"; status = 'absent' }
                continue
            }
            $property = (Get-ItemProperty -Path ([string]$entry.path) -Name ([string]$entry.name) -ErrorAction SilentlyContinue).PSObject.Properties[[string]$entry.name]
            if ($null -eq $property) {
                $outcomes += [pscustomobject]@{ path = "$($entry.path)::$($entry.name)"; status = 'absent' }
            } elseif ([string]$property.Value -ne [string]$entry.value) {
                $outcomes += [pscustomobject]@{ path = "$($entry.path)::$($entry.name)"; status = 'preserved'; reason = 'registry value changed after bootstrap created it' }
            } else {
                Remove-ItemProperty -Path ([string]$entry.path) -Name ([string]$entry.name) -ErrorAction Stop
                $outcomes += [pscustomobject]@{ path = "$($entry.path)::$($entry.name)"; status = 'removed' }
            }
        } catch {
            $outcomes += [pscustomobject]@{ path = "$($entry.path)::$($entry.name)"; status = 'failed'; reason = $_.Exception.Message }
        }
    }
    foreach ($entry in @($Context.State.failedDownloads)) {
        if (-not (Test-BootstrapComponentNeedsCleanup $Context ([string]$entry.name))) { continue }
        $synthetic = [pscustomobject]@{
            verification = [pscustomobject]@{ command = [string]$entry.displayName }
            uninstallCommand = [pscustomobject]@{ args = @($entry.uninstallArgs) }
        }
        $outcome = Uninstall-BootstrapDownloadedApp $Context $synthetic
        $outcomes += [pscustomobject]@{ path = [string]$entry.displayName; status = $outcome.status; reason = $outcome.message }
    }
    $restoredSources = @()
    $managedLatest = @{}
    $managedSources = @{}
    foreach ($entry in @($Context.State.managedFiles)) {
        $key = [string]$entry.path
        if (-not [string]::IsNullOrWhiteSpace($key)) {
            $fullKey = [IO.Path]::GetFullPath($key).ToLowerInvariant()
            $managedLatest[$fullKey] = $entry
            $managedSources[$fullKey] = $true
        }
    }
    foreach ($entry in @($managedLatest.Values)) {
        if (-not (Test-BootstrapComponentNeedsCleanup $Context ([string]$entry.component))) { continue }
        $source = [string]$entry.path
        $copy = [string]$entry.backup
        if ([string]::IsNullOrWhiteSpace($source) -or [string]::IsNullOrWhiteSpace($copy)) {
            $outcomes += [pscustomobject]@{ path = $source; status = 'preserved'; reason = 'managed profile backup is unavailable' }
            continue
        }
        $full = [IO.Path]::GetFullPath($source)
        if (-not (Test-BootstrapOwnedCleanupPath $full)) {
            $outcomes += [pscustomobject]@{ path = $full; status = 'refused'; reason = 'outside owned cleanup roots' }
            continue
        }
        if (-not (Test-BootstrapPathWithinRoot $copy $Context.BackupRoot)) {
            $outcomes += [pscustomobject]@{ path = $full; status = 'refused'; reason = 'managed profile backup is outside bootstrap backup root' }
            continue
        }
        $copy = [IO.Path]::GetFullPath($copy)
        try {
            $backupEntry = @($Context.State.backups | Where-Object {
                [string]$_.backup -ieq $copy -and [string]$_.source -ieq $full
            } | Select-Object -First 1)
            if ($backupEntry.Count -eq 0 -or -not (Test-Path -LiteralPath $copy -PathType Leaf) -or
                (Get-BootstrapFileSha256 $copy) -ne [string]$backupEntry[0].sha256) {
                $outcomes += [pscustomobject]@{ path = $full; status = 'preserved'; reason = 'managed profile backup is missing or changed' }
                continue
            }
            if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
                $parent = Split-Path -Parent $full
                if (-not (Test-Path -LiteralPath $parent -PathType Container)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
                Copy-Item -LiteralPath $copy -Destination $full -ErrorAction Stop
                $restoredSources += $full
                $outcomes += [pscustomobject]@{ path = $full; status = 'restored' }
            } elseif ((Get-BootstrapFileSha256 $full) -ne [string]$entry.sha256) {
                $outcomes += [pscustomobject]@{ path = $full; status = 'preserved'; reason = 'managed profile changed after bootstrap update' }
            } else {
                Copy-Item -LiteralPath $copy -Destination $full -Force -ErrorAction Stop
                $restoredSources += $full
                $outcomes += [pscustomobject]@{ path = $full; status = 'restored' }
            }
        } catch {
            $outcomes += [pscustomobject]@{ path = $full; status = 'failed'; reason = $_.Exception.Message }
        }
    }
    foreach ($backup in @($Context.State.backups)) {
        $usedBy = @()
        if ($null -ne $backup.PSObject.Properties['usedBy']) { $usedBy = @($backup.usedBy) }
        $needsCleanup = @($usedBy | Where-Object { Test-BootstrapComponentNeedsCleanup $Context ([string]$_) }).Count -gt 0
        if (-not $needsCleanup) { continue }
        $source = [string]$backup.source
        $copy = [string]$backup.backup
        if ([string]::IsNullOrWhiteSpace($source) -or [string]::IsNullOrWhiteSpace($copy)) { continue }
        $fullSource = [IO.Path]::GetFullPath($source)
        # A source tracked by managedFiles has a newer, component-specific
        # fingerprint. Never let an older generic backup record restore it when
        # managed cleanup intentionally preserved or skipped the latest write.
        if ($managedSources.ContainsKey($fullSource.ToLowerInvariant())) { continue }
        if (-not (Test-BootstrapOwnedCleanupPath $fullSource)) {
            $outcomes += [pscustomobject]@{ path = $fullSource; status = 'refused'; reason = 'outside owned cleanup roots' }
            continue
        }
        if (-not (Test-BootstrapPathWithinRoot $copy $Context.BackupRoot)) {
            $outcomes += [pscustomobject]@{ path = $fullSource; status = 'refused'; reason = 'backup outside bootstrap backup root' }
            continue
        }
        $copy = [IO.Path]::GetFullPath($copy)
        if ($restoredSources -contains $fullSource) { continue }
        try {
            $parent = Split-Path -Parent $fullSource
            if (-not (Test-Path -LiteralPath $copy -PathType Leaf) -or
                (Get-BootstrapFileSha256 $copy) -ne [string]$backup.sha256) {
                $outcomes += [pscustomobject]@{ path = $source; status = 'preserved'; reason = 'backup unavailable or changed' }
            } elseif (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
                if (-not (Test-Path -LiteralPath $parent -PathType Container)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
                Copy-Item -LiteralPath $copy -Destination $source -ErrorAction Stop
                $outcomes += [pscustomobject]@{ path = $source; status = 'restored' }
            } elseif ((Get-BootstrapFileSha256 $source) -eq [string]$backup.sha256) {
                $outcomes += [pscustomobject]@{ path = $source; status = 'unchanged' }
            } else {
                $outcomes += [pscustomobject]@{ path = $source; status = 'preserved'; reason = 'file changed after bootstrap update' }
            }
        } catch {
            $outcomes += [pscustomobject]@{ path = $source; status = 'failed'; reason = $_.Exception.Message }
        }
    }
    $Context.State.cleanup = @($Context.State.cleanup) + $outcomes
    Save-BootstrapContext $Context
    return $outcomes
}
