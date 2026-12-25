#requires -Version 5.1
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:TestRoot = Join-Path ([IO.Path]::GetTempPath()) ('windows-bootstrap-tests-' + [guid]::NewGuid().ToString('N'))
$script:RepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:Passed = 0
$script:Failed = 0

New-Item -ItemType Directory -Path $script:TestRoot -Force | Out-Null
. (Join-Path $script:RepoRoot 'windows-bootstrap\lib\Bootstrap.Core.ps1')

# Cleanup tests use a temporary root, not a real user profile path.
function Test-BootstrapOwnedCleanupPath([string]$Path) {
    return $true
}

function Assert-Test([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Assert-Equal($Actual, $Expected, [string]$Message) {
    if ($Actual -cne $Expected) { throw "$Message (actual='$Actual', expected='$Expected')" }
}

function Invoke-TestCase([string]$Name, [scriptblock]$Body) {
    try {
        & $Body
        $script:Passed++
        Write-Host "PASS: $Name"
    } catch {
        $script:Failed++
        Write-Host "FAIL: $Name :: $($_.Exception.Message)"
    }
}

function New-TestContext([string]$Name) {
    $root = Join-Path $script:TestRoot $Name
    $stateRoot = Join-Path $root 'state'
    $backupRoot = Join-Path $stateRoot 'backups'
    $tempRoot = Join-Path $stateRoot 'temp'
    New-Item -ItemType Directory -Path $backupRoot, $tempRoot -Force | Out-Null
    $runId = [guid]::NewGuid().ToString('N')
    $state = New-BootstrapState $stateRoot $runId 'Core' $false
    $report = New-BootstrapReport $stateRoot $runId 'Core' $false
    $logPath = Join-Path $stateRoot 'bootstrap.log'
    $report.logPath = $logPath
    return [pscustomobject]@{
        StateRoot = $stateRoot
        StatePath = Join-Path $stateRoot 'state.json'
        ReportPath = Join-Path $stateRoot 'report.json'
        LogPath = $logPath
        BackupRoot = $backupRoot
        TempRoot = $tempRoot
        RepoRoot = $script:RepoRoot
        BootstrapRoot = Join-Path $script:RepoRoot 'windows-bootstrap'
        RunId = $runId
        DryRun = $false
        Operation = 'Run'
        Quiet = $false
        Silent = $false
        State = $state
        Report = $report
        Lock = $null
    }
}

function Test-Throws([scriptblock]$Action) {
    try {
        & $Action
        return $false
    } catch {
        return $true
    }
}

function New-TestExtensionWingetItem(
    [string]$Id,
    [string]$Name,
    [ValidateSet('elevated', 'user')][string]$ItemContext = 'elevated',
    [string]$WingetId = 'Contoso.ExtensionFixture'
) {
    $scope = if ($ItemContext -eq 'user') { 'user' } else { 'machine' }
    return [ordered]@{
        id = $Id
        name = $Name
        provider = 'winget'
        version = 'winget-latest-stable'
        architecture = 'x64'
        executionContext = $ItemContext
        source = "winget:$WingetId"
        wingetId = $WingetId
        wingetSource = 'winget'
        install = [ordered]@{ scope = $scope; silent = $true; timeoutSeconds = 120 }
    }
}

function New-TestExtensionManualItem([string]$Id, [string]$Name, [string]$Reason = 'Requires a visible vendor workflow') {
    return [ordered]@{
        id = $Id
        name = $Name
        provider = 'manual'
        version = 'manual-review'
        architecture = 'x64'
        executionContext = 'elevated'
        source = "manual:fixture/$Id"
        checksum = 'manual-review'
        reason = $Reason
    }
}

function Write-TestExtensionManifest(
    [string]$Directory,
    [string]$ExtensionId,
    $Items,
    [string]$FileName = 'extension.json',
    [switch]$Utf8Bom
) {
    New-Item -ItemType Directory -Path $Directory -Force | Out-Null
    $path = Join-Path $Directory $FileName
    $document = [ordered]@{ format = 2; id = $ExtensionId; items = @($Items) }
    if ($Utf8Bom) {
        $encoding = New-Object Text.UTF8Encoding($true)
        [IO.File]::WriteAllText($path, (ConvertTo-BootstrapJsonText $document), $encoding)
    } else {
        Write-BootstrapJson $path $document
    }
    return $path
}

function Get-TestExtensionPlan([string[]]$Paths) {
    $bootstrapRoot = Join-Path $script:RepoRoot 'windows-bootstrap'
    $items = @(Get-BootstrapExtensionManifestItems $Paths $bootstrapRoot)
    return Get-BootstrapPackagePlan $items (Get-BootstrapExtensionManifestRecords $items)
}

function Invoke-TestBootstrapEntry([string[]]$Arguments) {
    $engine = ''
    try { $engine = [string](Get-Process -Id $PID -ErrorAction Stop).Path } catch { }
    if ([string]::IsNullOrWhiteSpace($engine)) {
        $candidate = if ($PSVersionTable.PSVersion.Major -ge 7) { 'pwsh.exe' } else { 'powershell.exe' }
        $engine = Join-Path $PSHOME $candidate
    }
    $scriptPath = Join-Path $script:RepoRoot 'windows-bootstrap\install.ps1'
    $startInfo = New-Object Diagnostics.ProcessStartInfo
    $startInfo.FileName = $engine
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.Arguments = (@('-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $scriptPath) + @($Arguments) |
        ForEach-Object { ConvertTo-BootstrapProcessArgument ([string]$_) }) -join ' '
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $startInfo
    try {
        if (-not $process.Start()) { throw 'Could not start the bootstrap entry test process' }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        return [pscustomobject]@{
            exitCode = [int]$process.ExitCode
            output = @($stdoutTask.Result, $stderrTask.Result | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join [Environment]::NewLine
        }
    } finally {
        $process.Dispose()
    }
}

try {
    Invoke-TestCase 'atomic JSON write and replacement' {
        $path = Join-Path $script:TestRoot 'atomic.json'
        Write-BootstrapJson $path ([ordered]@{ value = 'first' })
        Write-BootstrapJson $path ([ordered]@{ value = 'second' })
        $value = (Read-BootstrapJson $path).value
        Assert-Equal $value 'second' 'atomic JSON replacement failed'
        Assert-Test (@(Get-ChildItem -LiteralPath $script:TestRoot -Filter 'atomic.json.*.tmp' -ErrorAction SilentlyContinue).Count -eq 0) 'temporary JSON file remains'
    }

    Invoke-TestCase 'manifest fingerprint is stable and binds machine items' {
        $user = [pscustomobject]@{ name = 'Spotify'; mode = 'winget'; wingetId = 'Spotify.Spotify'; executionContext = 'user'; silentInstallArgs = @('--scope', 'user') }
        $machine = [pscustomobject]@{ name = 'Git'; mode = 'winget'; wingetId = 'Git.Git'; executionContext = 'elevated'; silentInstallArgs = @('--scope', 'machine') }
        $first = Get-BootstrapUserPhaseManifestFingerprint @($user, $machine)
        $second = Get-BootstrapUserPhaseManifestFingerprint @($user, $machine)
        Assert-Equal $first $second 'manifest fingerprint is not stable'
        $changedMachine = [pscustomobject]@{ name = 'Git'; mode = 'winget'; wingetId = 'Git.Git'; executionContext = 'elevated'; silentInstallArgs = @('--scope', 'user') }
        Assert-Test ($first -ne (Get-BootstrapUserPhaseManifestFingerprint @($user, $changedMachine))) 'manifest fingerprint did not bind machine item details'
    }

    Invoke-TestCase 'user phase handoff DACL is owner/SYSTEM-only and idempotent' {
        if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
        $root = Join-Path $script:TestRoot 'handoff-acl'
        $ownerSid = Get-BootstrapCurrentUserSid
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        Protect-BootstrapUserPhaseRoot $root $ownerSid | Out-Null
        Protect-BootstrapUserPhaseRoot $root $ownerSid | Out-Null
        $handoff = Join-Path $root 'handoff.json'
        Write-BootstrapJson $handoff ([ordered]@{ format = 1 })
        Protect-BootstrapUserPhaseHandoff $handoff $ownerSid | Out-Null
        Protect-BootstrapUserPhaseHandoff $handoff $ownerSid | Out-Null
        Assert-Test (Test-BootstrapUserPhasePathSecurity $root $ownerSid -RequireProtectedDacl) 'protected user phase root was rejected'
        Assert-Test (Test-BootstrapUserPhasePathSecurity $handoff $ownerSid -RequireProtectedDacl) 'protected handoff DACL was rejected'
        $acl = Get-Acl -LiteralPath $handoff
        Assert-Test $acl.AreAccessRulesProtected 'handoff DACL stayed inherited'
    }

    Invoke-TestCase 'manifest metadata contract' {
        $items = @(Get-BootstrapManifestItems (Join-Path $script:RepoRoot 'windows-bootstrap\packages') @('base.json', 'core.json', 'optional.json'))
        Assert-Test ($items.Count -eq 45) 'unexpected manifest item count'
        Assert-Test (@($items | Where-Object { $_.mode -eq 'download' }).Count -gt 0) 'download item missing'
        Assert-Test (@($items | Where-Object { $_.mode -eq 'portable-handoff' }).Count -eq 1) 'portable handoff item missing'
        Assert-Test (@($items | Where-Object { $_.mode -eq 'winget' -and $_.architecture -eq 'x64' }).Count -gt 0) 'x64 WinGet metadata missing'
        $font = Get-BootstrapFontManifest (Join-Path $script:RepoRoot 'windows-bootstrap')
        Assert-Equal $font.sha256 'fab782a66f7d3019da64f6572db9fc5d3a4bcb19f9fa13e2d8a62e3693d6396e' 'font checksum changed'
    }

    Invoke-TestCase 'extension manifest schema is restrictive and supports singleton arrays' {
        $directory = Join-Path $script:TestRoot 'extension-schema'
        $unicodeReason = 'Caf' + [char]0x00E9 + ' vendor workflow'
        $manual = New-TestExtensionManualItem 'manual-review' 'Manual review' $unicodeReason
        $items = @(
            (New-TestExtensionWingetItem -Id 'machine-cli' -Name 'Machine CLI' -ItemContext elevated -WingetId 'Contoso.MachineCli'),
            (New-TestExtensionWingetItem -Id 'user-cli' -Name 'User CLI' -ItemContext user -WingetId 'Contoso.UserCli'),
            $manual
        )
        $path = Write-TestExtensionManifest $directory 'fixture-tools' $items 'valid.json' -Utf8Bom
        $parsed = @(Get-BootstrapExtensionManifestItems @($path) (Join-Path $script:RepoRoot 'windows-bootstrap'))
        Assert-Test ($parsed.Count -eq 3) 'valid extension items were not parsed'
        Assert-Equal ([string]@($parsed | Where-Object { $_.id -eq 'fixture-tools/manual-review' })[0].reason) $unicodeReason 'UTF-8 BOM/non-ASCII manual reason changed'
        Assert-Equal (Get-BootstrapItemExecutionContext @($parsed | Where-Object { $_.id -eq 'fixture-tools/user-cli' })[0]) 'user' 'user WinGet context was not retained'
        $registry = Get-BootstrapProviderRegistry (Join-Path $script:RepoRoot 'windows-bootstrap')
        Assert-Test (@($registry['manual'].executionContexts).Count -eq 1) 'singleton provider execution-context array was not retained'
        Assert-Equal ([string]@($registry['manual'].executionContexts)[0]) 'elevated' 'manual provider context changed'

        $unsafe = New-TestExtensionWingetItem -Id 'unsafe-command' -Name 'Unsafe command' -WingetId 'Contoso.UnsafeCommand'
        $unsafe['installCommand'] = 'Start-Process calc.exe'
        $unsafePath = Write-TestExtensionManifest $directory 'unsafe-command' @($unsafe) 'unsafe-command.json'
        Assert-Test (Test-Throws { @(Get-BootstrapExtensionManifestItems @($unsafePath) (Join-Path $script:RepoRoot 'windows-bootstrap')) | Out-Null }) 'extension installCommand was accepted'

        $duplicateFieldPath = Join-Path $directory 'duplicate-field.json'
        $duplicateFieldJson = '{"format":2,"id":"duplicate-field","items":[{"id":"duplicate-item","id":"other-item","name":"Duplicate field","provider":"manual","version":"manual-review","architecture":"x64","executionContext":"elevated","source":"manual:fixture/duplicate","checksum":"manual-review","reason":"Requires manual review"}]}'
        [IO.File]::WriteAllText($duplicateFieldPath, $duplicateFieldJson, (New-Object Text.UTF8Encoding($false)))
        Assert-Test (Test-Throws { @(Get-BootstrapExtensionManifestItems @($duplicateFieldPath) (Join-Path $script:RepoRoot 'windows-bootstrap')) | Out-Null }) 'extension JSON with duplicate fields was accepted'

        $escapedDuplicateFieldPath = Join-Path $directory 'escaped-duplicate-field.json'
        $escapedDuplicateFieldJson = '{"format":2,"id":"escaped-duplicate-field","items":[{"id":"escaped-item","\u0069d":"other-item","name":"Escaped duplicate field","provider":"manual","version":"manual-review","architecture":"x64","executionContext":"elevated","source":"manual:fixture/escaped-duplicate","checksum":"manual-review","reason":"Requires manual review"}]}'
        [IO.File]::WriteAllText($escapedDuplicateFieldPath, $escapedDuplicateFieldJson, (New-Object Text.UTF8Encoding($false)))
        Assert-Test (Test-Throws { @(Get-BootstrapExtensionManifestItems @($escapedDuplicateFieldPath) (Join-Path $script:RepoRoot 'windows-bootstrap')) | Out-Null }) 'extension JSON with escaped duplicate fields was accepted'

        $unknown = New-TestExtensionWingetItem -Id 'unknown-provider' -Name 'Unknown provider' -WingetId 'Contoso.UnknownProvider'
        $unknown['provider'] = 'download'
        $unknownPath = Write-TestExtensionManifest $directory 'unknown-provider' @($unknown) 'unknown-provider.json'
        Assert-Test (Test-Throws { @(Get-BootstrapExtensionManifestItems @($unknownPath) (Join-Path $script:RepoRoot 'windows-bootstrap')) | Out-Null }) 'unknown extension provider was accepted'

        $badSource = New-TestExtensionWingetItem -Id 'bad-source' -Name 'Bad source' -WingetId 'Contoso.BadSource'
        $badSource['source'] = 'winget:Contoso.OtherSource'
        $badSourcePath = Write-TestExtensionManifest $directory 'bad-source' @($badSource) 'bad-source.json'
        Assert-Test (Test-Throws { @(Get-BootstrapExtensionManifestItems @($badSourcePath) (Join-Path $script:RepoRoot 'windows-bootstrap')) | Out-Null }) 'WinGet source/ID mismatch was accepted'

        $badScope = New-TestExtensionWingetItem -Id 'bad-scope' -Name 'Bad scope' -ItemContext user -WingetId 'Contoso.BadScope'
        $badScope.install.scope = 'machine'
        $badScopePath = Write-TestExtensionManifest $directory 'bad-scope' @($badScope) 'bad-scope.json'
        Assert-Test (Test-Throws { @(Get-BootstrapExtensionManifestItems @($badScopePath) (Join-Path $script:RepoRoot 'windows-bootstrap')) | Out-Null }) 'user WinGet item with machine scope was accepted'

        $firstDuplicatePath = Write-TestExtensionManifest $directory 'duplicate-one' @((New-TestExtensionManualItem 'same-item' 'First duplicate')) 'duplicate-one.json'
        $secondDuplicatePath = Write-TestExtensionManifest $directory 'duplicate-two' @((New-TestExtensionManualItem 'same-item' 'Second duplicate')) 'duplicate-two.json'
        Assert-Test (Test-Throws { @(Get-BootstrapExtensionManifestItems @($firstDuplicatePath, $secondDuplicatePath) (Join-Path $script:RepoRoot 'windows-bootstrap')) | Out-Null }) 'duplicate extension item IDs were accepted'

        $duplicateWingetPath = Write-TestExtensionManifest $directory 'duplicate-winget' @(
            (New-TestExtensionWingetItem -Id 'first' -Name 'First package' -WingetId 'Contoso.Duplicate'),
            (New-TestExtensionWingetItem -Id 'second' -Name 'Second package' -WingetId 'Contoso.Duplicate')
        ) 'duplicate-winget.json'
        Assert-Test (Test-Throws { @(Get-BootstrapExtensionManifestItems @($duplicateWingetPath) (Join-Path $script:RepoRoot 'windows-bootstrap')) | Out-Null }) 'duplicate extension WinGet IDs were accepted'

        $tooManyPaths = @()
        foreach ($index in 1..17) { $tooManyPaths += (Join-Path $directory ("limit-$index.json")) }
        Assert-Test (Test-Throws { Get-BootstrapExtensionManifestPaths ([string[]]$tooManyPaths) | Out-Null }) 'more than 16 extension manifests were accepted'

        $tooManyItems = @()
        foreach ($index in 1..65) {
            $tooManyItems += New-TestExtensionManualItem ("item-$index") ("Manual $index")
        }
        $tooManyItemsPath = Write-TestExtensionManifest $directory 'too-many-items' $tooManyItems 'too-many-items.json'
        Assert-Test (Test-Throws { @(Get-BootstrapExtensionManifestItems @($tooManyItemsPath) (Join-Path $script:RepoRoot 'windows-bootstrap')) | Out-Null }) 'more than 64 items in an extension manifest were accepted'

        $oversizedPath = Join-Path $directory 'oversized.json'
        [IO.File]::WriteAllBytes($oversizedPath, (New-Object byte[] 262145))
        Assert-Test (Test-Throws { @(Get-BootstrapExtensionManifestItems @($oversizedPath) (Join-Path $script:RepoRoot 'windows-bootstrap')) | Out-Null }) 'an extension manifest over 256 KiB was accepted'

        $globalPaths = @()
        foreach ($manifestIndex in 1..5) {
            $globalItems = @()
            foreach ($itemIndex in 1..64) {
                $globalItems += New-TestExtensionManualItem ("global-$manifestIndex-$itemIndex") ("Global manual $manifestIndex-$itemIndex")
            }
            $globalPaths += Write-TestExtensionManifest $directory ("global-$manifestIndex") $globalItems ("global-$manifestIndex.json")
        }
        Assert-Test (Test-Throws { @(Get-BootstrapExtensionManifestItems $globalPaths (Join-Path $script:RepoRoot 'windows-bootstrap')) | Out-Null }) 'more than 256 total extension items were accepted'
    }

    Invoke-TestCase 'extension snapshot binds approval and rejects manifest or snapshot tampering' {
        if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
        $previousLocalAppData = $env:LOCALAPPDATA
        $localAppData = Join-Path $script:TestRoot 'extension-snapshot-localappdata'
        $directory = Join-Path $script:TestRoot 'extension-snapshot-manifest'
        New-Item -ItemType Directory -Path $localAppData -Force | Out-Null
        $env:LOCALAPPDATA = $localAppData
        try {
            $path = Write-TestExtensionManifest $directory 'snapshot-tools' @(
                (New-TestExtensionWingetItem -Id 'snapshot-cli' -Name 'Snapshot CLI' -WingetId 'Contoso.SnapshotCli'),
                (New-TestExtensionManualItem 'snapshot-manual' 'Snapshot manual')
            )
            $plan = Get-TestExtensionPlan @($path)
            $runId = [guid]::NewGuid().ToString('N')
            $snapshotPath = Write-BootstrapPackagePlanSnapshot $runId 'Extension' $plan $plan.hash
            $loaded = Read-BootstrapPackagePlanSnapshot $snapshotPath $runId 'Extension' $plan.hash @()
            Assert-Equal $loaded.hash $plan.hash 'protected snapshot did not reconstruct the approved plan'
            Assert-Test (Test-BootstrapUserPhasePathSecurity $snapshotPath (Get-BootstrapCurrentUserSid) -RequireProtectedDacl) 'snapshot DACL was not protected'

            $mutated = New-TestExtensionManualItem 'snapshot-manual' 'Snapshot manual' 'Changed raw manifest after approval'
            $ignoredManifestPath = Write-TestExtensionManifest $directory 'snapshot-tools' @(
                (New-TestExtensionWingetItem -Id 'snapshot-cli' -Name 'Snapshot CLI' -WingetId 'Contoso.SnapshotCli'),
                $mutated
            )
            $reloaded = Read-BootstrapPackagePlanSnapshot $snapshotPath $runId 'Extension' $plan.hash @()
            Assert-Equal $reloaded.hash $plan.hash 'snapshot reader reloaded a changed raw extension manifest'

            $snapshot = Read-BootstrapJson $snapshotPath
            $snapshot.plan.items[0].wingetId = 'Contoso.Tampered'
            Write-BootstrapJson $snapshotPath $snapshot
            Protect-BootstrapUserPhaseHandoff $snapshotPath (Get-BootstrapCurrentUserSid) | Out-Null
            Assert-Test (Test-Throws { Read-BootstrapPackagePlanSnapshot $snapshotPath $runId 'Extension' $plan.hash @() | Out-Null }) 'tampered snapshot was accepted'
        } finally {
            $env:LOCALAPPDATA = $previousLocalAppData
        }
    }

    Invoke-TestCase 'extension entry PlanOnly and DryRun leave no state before approval' {
        if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
        $previousLocalAppData = $env:LOCALAPPDATA
        $localAppData = Join-Path $script:TestRoot 'extension-entry-localappdata'
        $directory = Join-Path $script:TestRoot 'extension-entry-manifest'
        $planOnlyStateRoot = Join-Path $script:TestRoot 'extension-entry-planonly-state'
        $dryRunStateRoot = Join-Path $script:TestRoot 'extension-entry-dryrun-state'
        $unapprovedStateRoot = Join-Path $script:TestRoot 'extension-entry-unapproved-state'
        New-Item -ItemType Directory -Path $localAppData -Force | Out-Null
        $env:LOCALAPPDATA = $localAppData
        try {
            $path = Write-TestExtensionManifest $directory 'entry-tools' @(
                (New-TestExtensionWingetItem -Id 'entry-cli' -Name 'Entry CLI' -WingetId 'Contoso.EntryCli'),
                (New-TestExtensionManualItem 'entry-manual' 'Entry manual')
            )
            $expectedPlan = Get-TestExtensionPlan @($path)
            $planOnly = Invoke-TestBootstrapEntry @(
                '-Profile', 'Extension', '-ExtensionManifest', $path,
                '-StateRoot', $planOnlyStateRoot, '-PlanOnly'
            )
            Assert-Equal $planOnly.exitCode 0 "PlanOnly failed: $($planOnly.output)"
            $display = $planOnly.output | ConvertFrom-Json
            Assert-Equal ([string]$display.hash) ([string]$expectedPlan.hash) 'PlanOnly returned the wrong extension plan hash'
            Assert-Test (-not (Test-Path -LiteralPath $planOnlyStateRoot)) 'PlanOnly created state'

            $dryRun = Invoke-TestBootstrapEntry @(
                '-Profile', 'Extension', '-ExtensionManifest', $path,
                '-StateRoot', $dryRunStateRoot, '-DryRun', '-PassThru', '-Quiet', '-NoProgress'
            )
            Assert-Equal $dryRun.exitCode 0 "Extension DryRun failed: $($dryRun.output)"
            $report = $dryRun.output | ConvertFrom-Json
            Assert-Test ([bool]$report.dryRun) 'extension DryRun did not return a dry-run report'
            Assert-Test (@($report.results | Where-Object { $_.name -eq 'Entry CLI' -and $_.status -eq 'skipped' }).Count -eq 1) 'extension DryRun did not skip the WinGet item'
            Assert-Test (-not (Test-Path -LiteralPath $dryRunStateRoot)) 'extension DryRun created state/report/log/lock/cache'
            Assert-Test (-not (Test-Path -LiteralPath (Join-Path $localAppData 'WindowsBootstrap'))) 'extension DryRun created user-phase storage'

            $unapproved = Invoke-TestBootstrapEntry @(
                '-Profile', 'Extension', '-ExtensionManifest', $path,
                '-StateRoot', $unapprovedStateRoot, '-NoElevate', '-Quiet', '-NoProgress'
            )
            Assert-Test ($unapproved.exitCode -ne 0) 'unapproved extension execution succeeded'
            Assert-Test ($unapproved.output -match '(?i)ApprovePlan|protected BootstrapPackagePlanPath') 'unapproved extension did not fail at the approval/snapshot boundary'
            Assert-Test (-not (Test-Path -LiteralPath $unapprovedStateRoot)) 'unapproved extension created machine state before rejection'

            $invalid = New-TestExtensionWingetItem -Id 'entry-invalid' -Name 'Entry invalid' -WingetId 'Contoso.EntryInvalid'
            $invalid['installCommand'] = 'Start-Process calc.exe'
            $invalidPath = Write-TestExtensionManifest $directory 'entry-invalid' @($invalid) 'entry-invalid.json'
            $invalidStateRoot = Join-Path $script:TestRoot 'extension-entry-invalid-state'
            $invalidResult = Invoke-TestBootstrapEntry @(
                '-Profile', 'Extension', '-ExtensionManifest', $invalidPath,
                '-StateRoot', $invalidStateRoot, '-DryRun', '-PassThru', '-Quiet', '-NoProgress'
            )
            Assert-Test ($invalidResult.exitCode -ne 0) 'invalid extension schema succeeded through the entrypoint'
            Assert-Test ($invalidResult.output -match '(?i)unsupported field|installCommand') 'invalid extension schema did not fail at parsing'
            Assert-Test (-not (Test-Path -LiteralPath $invalidStateRoot)) 'invalid extension schema created machine state before rejection'
        } finally {
            $env:LOCALAPPDATA = $previousLocalAppData
        }
    }

    Invoke-TestCase 'persisted Extension Verify and Cleanup use protected provenance' {
        if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
        $previousLocalAppData = $env:LOCALAPPDATA
        $localAppData = Join-Path $script:TestRoot 'extension-persisted-localappdata'
        $directory = Join-Path $script:TestRoot 'extension-persisted-manifest'
        $stateRoot = Join-Path $script:TestRoot 'extension-persisted-state'
        New-Item -ItemType Directory -Path $localAppData, $stateRoot -Force | Out-Null
        $env:LOCALAPPDATA = $localAppData
        try {
            $path = Write-TestExtensionManifest $directory 'persisted-tools' @(
                (New-TestExtensionManualItem 'persisted-manual' 'Persisted manual')
            )
            $plan = Get-TestExtensionPlan @($path)
            $runId = [guid]::NewGuid().ToString('N')
            $snapshotPath = Write-BootstrapPackagePlanSnapshot $runId 'Extension' $plan $plan.hash
            $state = New-BootstrapState $stateRoot $runId 'Extension' $false
            $state.packagePlan = Get-BootstrapPackagePlanRecord $plan
            $state.packagePlan.snapshotPath = $snapshotPath
            $statePath = Join-Path $stateRoot 'state.json'
            Write-BootstrapJson $statePath $state
            $stateHash = Get-BootstrapFileSha256 $statePath

            $verify = Invoke-TestBootstrapEntry @(
                '-Verify', '-DryRun', '-StateRoot', $stateRoot,
                '-PassThru', '-Quiet', '-NoProgress'
            )
            Assert-Equal $verify.exitCode 0 "persisted Extension Verify dry-run failed: $($verify.output)"
            $verifyReport = $verify.output | ConvertFrom-Json
            Assert-Equal ([string]$verifyReport.profile) 'Extension' 'Verify did not derive Extension profile from persisted state'
            Assert-Test ([bool]$verifyReport.dryRun) 'Verify did not remain dry-run'

            $cleanup = Invoke-TestBootstrapEntry @(
                '-CleanupFailed', '-DryRun', '-StateRoot', $stateRoot,
                '-PassThru', '-Quiet', '-NoProgress'
            )
            Assert-Equal $cleanup.exitCode 0 "persisted Extension Cleanup dry-run failed: $($cleanup.output)"
            $cleanupReport = $cleanup.output | ConvertFrom-Json
            Assert-Equal ([string]$cleanupReport.profile) 'Extension' 'Cleanup did not derive Extension profile from persisted state'
            Assert-Test ([bool]$cleanupReport.dryRun) 'Cleanup did not remain dry-run'
            Assert-Equal (Get-BootstrapFileSha256 $statePath) $stateHash 'persisted Extension dry-run mutated state'
            Assert-Test (-not (Test-Path -LiteralPath (Join-Path $stateRoot 'report.json'))) 'persisted Extension dry-run created a report'
            Assert-Test (-not (Test-Path -LiteralPath (Join-Path $stateRoot 'bootstrap.lock'))) 'persisted Extension dry-run created a lock'

            $substituted = Invoke-TestBootstrapEntry @(
                '-Verify', '-DryRun', '-StateRoot', $stateRoot,
                '-BootstrapPackagePlanPath', (Join-Path $localAppData 'other-plan.json'),
                '-PassThru', '-Quiet', '-NoProgress'
            )
            Assert-Test ($substituted.exitCode -ne 0) 'persisted Extension Verify accepted a substituted snapshot path'
            Assert-Test ($substituted.output -match '(?i)snapshot path does not match persisted\s+state') "substituted snapshot path failed for the wrong reason: $($substituted.output)"
            Assert-Equal (Get-BootstrapFileSha256 $statePath) $stateHash 'substituted persisted Verify mutated state'

            $rawResume = Invoke-TestBootstrapEntry @(
                '-Resume', '-DryRun', '-StateRoot', $stateRoot,
                '-ExtensionManifest', $path, '-PassThru', '-Quiet', '-NoProgress'
            )
            Assert-Test ($rawResume.exitCode -ne 0) 'Resume accepted a raw ExtensionManifest'
            Assert-Test ($rawResume.output -match '(?i)only Run, PlanOnly, and DryRun may read ExtensionManifest') 'raw Resume failed for the wrong provenance boundary'
            Assert-Equal (Get-BootstrapFileSha256 $statePath) $stateHash 'raw Resume mutated state'
        } finally {
            $env:LOCALAPPDATA = $previousLocalAppData
        }
    }

    Invoke-TestCase 'extension plan canonical hash preserves arrays and manifest order' {
        $singleArray = [pscustomobject]@{ items = @('one') }
        Assert-Equal (ConvertTo-BootstrapCanonicalJsonText $singleArray) '{"items":["one"]}' 'canonical JSON collapsed a singleton array'
        Assert-Test ((Get-BootstrapCanonicalValueSha256 $singleArray) -ne (Get-BootstrapCanonicalValueSha256 ([pscustomobject]@{ items = 'one' }))) 'canonical hash did not distinguish scalar from singleton array'
        $left = [pscustomobject][ordered]@{ z = 2; a = 1 }
        $right = [pscustomobject][ordered]@{ a = 1; z = 2 }
        Assert-Equal (Get-BootstrapCanonicalValueSha256 $left) (Get-BootstrapCanonicalValueSha256 $right) 'canonical object hash depends on property insertion order'

        $directory = Join-Path $script:TestRoot 'extension-order'
        $zetaPath = Write-TestExtensionManifest $directory 'zeta' @((New-TestExtensionManualItem 'manual-z' 'Zeta manual')) 'zeta.json'
        $alphaPath = Write-TestExtensionManifest $directory 'alpha' @((New-TestExtensionManualItem 'manual-a' 'Alpha manual')) 'alpha.json'
        $first = Get-TestExtensionPlan @($zetaPath, $alphaPath)
        $second = Get-TestExtensionPlan @($alphaPath, $zetaPath)
        Assert-Equal $first.hash $second.hash 'package-plan hash depends on ExtensionManifest argument order'
        Assert-Equal ([string]$first.extensionManifests[0].id) 'alpha' 'extension manifests were not ordinal-sorted'
    }

    Invoke-TestCase 'winget installed-list matching tolerates exact-query misses' {
        $row = "PyCharm 2026.1.1 JetBrains.PyCharm 2026.1.1 2026.2.3 winget"
        Assert-Test (Test-BootstrapWingetListOutput $row 'JetBrains.PyCharm') 'installed row with the exact id token was not matched'
        Assert-Test (-not (Test-BootstrapWingetListOutput "PyCharm Community JetBrains.PyCharm.Community 1.0 winget" 'JetBrains.PyCharm')) 'prefix-colliding id was accepted'
        Assert-Test (-not (Test-BootstrapWingetListOutput 'No installed package found matching input criteria.' 'JetBrains.PyCharm')) 'not-found text was accepted as an installed row'
        Assert-Test (-not (Test-BootstrapWingetListOutput '' 'JetBrains.PyCharm')) 'empty output was accepted'
        Assert-Test (-not (Test-BootstrapWingetListOutput $row '')) 'empty id was accepted'
    }

    Invoke-TestCase 'winget source resolves msstore override and defaults to winget' {
        Assert-Test ((Get-BootstrapWingetSource ([pscustomobject]@{ source = 'winget:Example.Package' })) -eq 'winget') 'winget source prefix did not default to winget'
        Assert-Test ((Get-BootstrapWingetSource ([pscustomobject]@{ source = 'msstore:9PFXXSHC64H3' })) -eq 'msstore') 'msstore source prefix was not honored'
        Assert-Test ((Get-BootstrapWingetSource ([pscustomobject]@{ source = 'winget:Example.Package'; wingetSource = 'msstore' })) -eq 'msstore') 'explicit wingetSource override did not win'
    }

    Invoke-TestCase 'manifest requires a pinned HTTPS url and sha256 for download mode' {
        $directory = Join-Path $script:TestRoot 'bad-download'
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
        $item = [ordered]@{
            name = 'Broken download'
            mode = 'download'
            version = '1.0'
            architecture = 'x64'
            url = 'http://example.com/setup.exe'
            silentInstallArgs = @('/S')
            uninstallCommand = [ordered]@{ type = 'registry-uninstall'; args = @('/S') }
            source = 'download:http://example.com/setup.exe'
            checksum = 'sha256:nothex'
            verification = [ordered]@{ type = 'uninstall-registry'; command = 'Broken App' }
        }
        Write-BootstrapJson (Join-Path $directory 'bad.json') ([ordered]@{ format = 1; items = @($item) })
        $threw = $false
        try { @(Get-BootstrapManifestItems $directory @('bad.json')) | Out-Null } catch { $threw = $true }
        Assert-Test $threw 'download item with an insecure url and invalid checksum was accepted'
    }

    Invoke-TestCase 'uninstall command parsing handles quoted and unquoted paths' {
        $quoted = ConvertFrom-BootstrapCommandLine '"C:\Program Files\App\uninstall.exe" /S'
        Assert-Equal $quoted.Executable 'C:\Program Files\App\uninstall.exe' 'quoted executable parsed'
        Assert-Test ($quoted.Arguments -contains '/S') 'quoted arguments parsed'
        $plain = ConvertFrom-BootstrapCommandLine 'uninstall.exe /S'
        Assert-Equal $plain.Executable 'uninstall.exe' 'plain executable parsed'
        Assert-Test ($plain.Arguments -contains '/S') 'plain arguments parsed'
        $empty = ConvertFrom-BootstrapCommandLine ''
        Assert-Test ($null -eq $empty.Executable) 'empty command line should not parse an executable'
    }

    Invoke-TestCase 'download completion requires a display name' {
        Assert-Test (-not (Test-BootstrapDownloadCompletion ([pscustomobject]@{ details = $null }))) 'missing display name should not be complete'
        Assert-Test (-not (Test-BootstrapDownloadCompletion ([pscustomobject]@{ details = [pscustomobject]@{ displayName = '' } }))) 'empty display name should not be complete'
    }

    Invoke-TestCase 'elevation policy covers mutating operations only' {
        Assert-Test (Test-BootstrapElevationRequired $false 'Run' $false) 'Run should require elevation'
        Assert-Test (Test-BootstrapElevationRequired $false 'Resume' $false) 'Resume should require elevation'
        Assert-Test (Test-BootstrapElevationRequired $false 'Verify' $false) 'Verify should require elevation'
        Assert-Test (Test-BootstrapElevationRequired $false 'Cleanup' $false) 'Cleanup should require elevation'
        Assert-Test (-not (Test-BootstrapElevationRequired $false 'DryRun' $false)) 'DryRun should not require elevation'
        Assert-Test (-not (Test-BootstrapElevationRequired $false 'Report' $false)) 'Report should not require elevation'
        Assert-Test (-not (Test-BootstrapElevationRequired $true 'Run' $false)) 'elevated sessions should not re-elevate'
        Assert-Test (-not (Test-BootstrapElevationRequired $false 'Run' $true)) 'NoElevate should suppress elevation'
    }

    Invoke-TestCase 'step progress lines report counter, status, and duration' {
        $started = Format-BootstrapStepLine 3 14 'Mint RIME' '' 0
        Assert-Test ($started -match '^\[3/14\] Mint RIME \.\.\.$') "unexpected start line: $started"
        $finished = Format-BootstrapStepLine 3 14 'Mint RIME' 'completed' 12.34
        Assert-Test ($finished -match '^\[3/14\] Mint RIME - completed \(12\.\ds\)$') "unexpected finish line: $finished"
    }

    Invoke-TestCase 'context report records the per-run log path' {
        $context = New-TestContext 'log-path'
        Assert-Test (-not [string]::IsNullOrWhiteSpace([string]$context.Report.logPath)) 'report logPath missing'
        Assert-Equal ([string]$context.Report.logPath) ([string]$context.LogPath) 'report logPath does not match the context log'
        $constructedRoot = Join-Path $script:TestRoot 'constructed-log-path'
        $constructed = New-BootstrapContext $constructedRoot 'Core' $false 'Run' $script:RepoRoot
        Assert-Equal ([string](Get-BootstrapObjectProperty $constructed.Report 'logPath')) ([string]$constructed.LogPath) 'constructed report logPath does not match the context log'
    }

    Invoke-TestCase 'external output streams into the log file' {
        if ([Environment]::OSVersion.Platform -eq 'Win32NT') {
            $log = Join-Path $script:TestRoot 'stream.log'
            $result = Invoke-BootstrapExternal 'powershell.exe' @('-NoProfile', '-Command', '1..3 | ForEach-Object { ''line'' + $_; Start-Sleep -Milliseconds 150 }') -TimeoutSeconds 60 -LogPath $log
            Assert-Test ($result.ExitCode -eq 0) "streaming run exit code was $($result.ExitCode)"
            $text = if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Raw } else { '' }
            Assert-Test ($text -match 'line1' -and $text -match 'line3') 'streamed log is missing child output'
            Assert-Test ($result.Output -match 'line3') 'captured output is missing child output'
        }
    }

    Invoke-TestCase 'install policy prefers a fixed secondary drive with enough free space' {
        Assert-Test (Test-BootstrapPreferSecondaryDrive 3 214748364800 10737418240) 'fixed drive with space should be preferred'
        Assert-Test (-not (Test-BootstrapPreferSecondaryDrive 2 214748364800 10737418240)) 'removable drive must not be preferred'
        Assert-Test (-not (Test-BootstrapPreferSecondaryDrive 3 1073741824 10737418240)) 'low-space drive must not be preferred'
    }

    Invoke-TestCase 'install location follows the drive policy' {
        $item = [pscustomobject]@{ installLocation = 'D:\Program Files\Git'; locationSupport = 'inno' }
        $prefer = [pscustomobject]@{ preferSecondaryDrive = $true }
        $fallback = [pscustomobject]@{ preferSecondaryDrive = $false }
        Assert-Equal (Get-BootstrapItemInstallLocation $item ([pscustomobject]@{ InstallPolicy = $prefer })) 'D:\Program Files\Git' 'preferred location mismatch'
        $systemDrive = if ([string]::IsNullOrWhiteSpace($env:SystemDrive)) { 'C:' } else { $env:SystemDrive }
        Assert-Equal (Get-BootstrapItemInstallLocation $item ([pscustomobject]@{ InstallPolicy = $fallback })) ($systemDrive + '\Program Files\Git') 'fallback location mismatch'
        $none = [pscustomobject]@{ installLocation = 'D:\Program Files\Git'; locationSupport = 'none' }
        Assert-Equal (Get-BootstrapItemInstallLocation $none ([pscustomobject]@{ InstallPolicy = $prefer })) '' 'locationSupport none must disable --location'
    }

    Invoke-TestCase 'download install arguments append NSIS /D and follow drive policy' {
        $item = [pscustomobject]@{
            name = 'dwall'
            mode = 'download'
            installerType = 'nsis'
            locationSupport = 'nsis'
            installLocation = 'D:\Program Files\dwall'
            locationProbe = 'Dwall Settings.exe'
            silentInstallArgs = @('/S')
        }
        $prefer = [pscustomobject]@{ preferSecondaryDrive = $true }
        $fallback = [pscustomobject]@{ preferSecondaryDrive = $false }
        $preferred = Get-BootstrapDownloadInstallArguments $item ([pscustomobject]@{ InstallPolicy = $prefer })
        Assert-Equal (($preferred.Arguments -join '|')) '/S|/D=D:\Program Files\dwall' 'NSIS /D argument missing or not last'
        Assert-Equal ([string]$preferred.RequestedLocation) 'D:\Program Files\dwall' 'preferred download location mismatch'
        $systemDrive = if ([string]::IsNullOrWhiteSpace($env:SystemDrive)) { 'C:' } else { $env:SystemDrive }
        $fallbackResult = Get-BootstrapDownloadInstallArguments $item ([pscustomobject]@{ InstallPolicy = $fallback })
        Assert-Equal (($fallbackResult.Arguments -join '|')) ('/S|/D=' + $systemDrive + '\Program Files\dwall') 'fallback download location mismatch'
    }

    Invoke-TestCase 'dwall and Dia Browser target the D: drive' {
        $items = @(Get-BootstrapManifestItems (Join-Path $script:RepoRoot 'windows-bootstrap\packages') @('optional.json'))
        $dwall = @($items | Where-Object { $_.name -eq 'dwall' })[0]
        Assert-Equal ([string]$dwall.installLocation) 'D:\Program Files\dwall' 'dwall installLocation missing'
        Assert-Equal ([string]$dwall.locationSupport) 'nsis' 'dwall locationSupport missing'
        Assert-Equal ([string]$dwall.locationProbe) 'Dwall Settings.exe' 'dwall locationProbe missing'
        Assert-Test (@($dwall.silentInstallArgs) -contains '/S') 'dwall silent switch missing'
        $dia = @($items | Where-Object { $_.name -eq 'Dia Browser' })[0]
        Assert-Equal ([string]$dia.installVolume) 'D:\WindowsApps' 'Dia Browser installVolume missing'
    }

    Invoke-TestCase 'AppInstaller package volume resolves and reuses the D: volume' {
        $item = [pscustomobject]@{ name = 'Dia Browser'; installVolume = 'D:\WindowsApps' }
        $prefer = [pscustomobject]@{ preferSecondaryDrive = $true }
        $fallback = [pscustomobject]@{ preferSecondaryDrive = $false }
        Assert-Equal (Get-BootstrapAppxVolumePath $item ([pscustomobject]@{ InstallPolicy = $prefer })) 'D:\WindowsApps' 'preferred Appx volume path mismatch'
        Assert-Equal (Get-BootstrapAppxVolumePath $item ([pscustomobject]@{ InstallPolicy = $fallback })) '' 'fallback Appx volume path must be empty'

        $existingGet = Get-Command Get-AppxVolume -CommandType Function -ErrorAction SilentlyContinue | Select-Object -First 1
        $existingAdd = Get-Command Add-AppxVolume -CommandType Function -ErrorAction SilentlyContinue | Select-Object -First 1
        try {
            function Get-AppxVolume { return @([pscustomobject]@{ PackageStorePath = 'D:\WindowsApps'; MountPoint = 'D:' }) }
            function Add-AppxVolume { throw 'Add-AppxVolume must not be called when the volume exists' }
            $existing = Resolve-BootstrapAppxVolume 'D:\WindowsApps'
            Assert-Equal ([string]$existing.PackageStorePath) 'D:\WindowsApps' 'existing Appx volume was not reused'

            function Get-AppxVolume { return @() }
            function Add-AppxVolume {
                param([string]$Path)
                return [pscustomobject]@{ PackageStorePath = $Path; MountPoint = 'D:' }
            }
            $added = Resolve-BootstrapAppxVolume 'D:\WindowsApps'
            Assert-Equal ([string]$added.PackageStorePath) 'D:\WindowsApps' 'new Appx volume was not returned'
        } finally {
            Remove-Item Function:\Get-AppxVolume -ErrorAction SilentlyContinue
            Remove-Item Function:\Add-AppxVolume -ErrorAction SilentlyContinue
            if ($null -ne $existingGet) { Set-Item Function:\Get-AppxVolume -Value $existingGet.ScriptBlock }
            if ($null -ne $existingAdd) { Set-Item Function:\Add-AppxVolume -Value $existingAdd.ScriptBlock }
        }
    }

    Invoke-TestCase 'Git manifest carries a location preference' {
        $items = @(Get-BootstrapManifestItems (Join-Path $script:RepoRoot 'windows-bootstrap\packages') @('base.json'))
        $git = @($items | Where-Object { $_.name -eq 'Git' })[0]
        Assert-Equal ([string]$git.installLocation) 'D:\Program Files\Git' 'Git installLocation missing'
        Assert-Equal ([string]$git.locationProbe) 'cmd\git.exe' 'Git locationProbe missing'
        Assert-Equal ([string]$git.locationSupport) 'inno' 'Git locationSupport missing'
        Assert-Test ($git.silentInstallArgs -contains '--scope') 'Git --scope missing'
        Assert-Test ($git.silentInstallArgs -contains 'machine') 'Git machine scope value missing'
    }

    Invoke-TestCase 'VS Code manifest carries a D: location preference' {
        $items = @(Get-BootstrapManifestItems (Join-Path $script:RepoRoot 'windows-bootstrap\packages') @('optional.json'))
        $code = @($items | Where-Object { $_.name -eq 'Visual Studio Code' })[0]
        Assert-Equal ([string]$code.wingetId) 'Microsoft.VisualStudioCode' 'VS Code winget ID missing'
        Assert-Equal ([string]$code.installLocation) 'D:\Program Files\Microsoft VS Code' 'VS Code installLocation missing'
        Assert-Equal ([string]$code.locationProbe) 'Code.exe' 'VS Code locationProbe missing'
        Assert-Test ($code.silentInstallArgs -contains '--scope') 'VS Code --scope missing'
        Assert-Test ($code.silentInstallArgs -contains 'machine') 'VS Code machine scope value missing'
    }

    Invoke-TestCase 'PyCharm manifest carries a D: location preference' {
        $items = @(Get-BootstrapManifestItems (Join-Path $script:RepoRoot 'windows-bootstrap\packages') @('optional.json'))
        $pycharm = @($items | Where-Object { $_.name -eq 'PyCharm Community Edition' })[0]
        Assert-Equal ([string]$pycharm.wingetId) 'JetBrains.PyCharm.Community' 'PyCharm winget ID missing'
        Assert-Equal ([string]$pycharm.installLocation) 'D:\Program Files\JetBrains\PyCharm Community Edition' 'PyCharm installLocation missing'
        Assert-Equal ([string]$pycharm.locationProbe) 'bin\pycharm64.exe' 'PyCharm locationProbe missing'
        Assert-Equal ([string]$pycharm.locationSupport) 'nsis' 'PyCharm locationSupport missing'
        Assert-Test ($pycharm.silentInstallArgs -contains '--scope') 'PyCharm --scope missing'
        Assert-Test ($pycharm.silentInstallArgs -contains 'machine') 'PyCharm machine scope value missing'
    }

    Invoke-TestCase 'requested Windows software contracts are present' {
        $items = @(Get-BootstrapManifestItems (Join-Path $script:RepoRoot 'windows-bootstrap\packages') @('optional.json'))
        foreach ($id in @('Mozilla.Firefox', 'Microsoft.Edge', 'Google.Chrome', 'Python.Python.3.14', 'OpenJS.NodeJS.LTS', 'GitHub.cli', 'abgox.InputTip', '7zip.7zip', 'zufuliu.notepad4', 'SumatraPDF.SumatraPDF', 'LiErHeXun.Quicker', 'PixPin.PixPin', 'Daum.PotPlayer', 'Spotify.Spotify')) {
            Assert-Test (@($items | Where-Object { [string](Get-BootstrapObjectProperty $_ 'wingetId') -eq $id }).Count -eq 1) "requested package missing: $id"
        }
        $spotify = @($items | Where-Object { [string](Get-BootstrapObjectProperty $_ 'wingetId') -eq 'Spotify.Spotify' })[0]
        Assert-Equal ([string]$spotify.mode) 'winget' 'Spotify must use WinGet in the normal-user phase'
        Assert-Equal (Get-BootstrapItemExecutionContext $spotify) 'user' 'Spotify execution context must be user'
        Assert-Test (Test-BootstrapWinGetUserScope -InstallArguments @($spotify.silentInstallArgs)) 'Spotify must have an ordered --scope user contract'
        Assert-Test (-not (Test-BootstrapWinGetUserScope -InstallArguments @('--scope', 'machine', 'user'))) 'misordered/machine WinGet scope was accepted'
        $potPlayer = @($items | Where-Object { [string](Get-BootstrapObjectProperty $_ 'wingetId') -eq 'Daum.PotPlayer' })[0]
        Assert-Equal ([string]$potPlayer.mode) 'portable-handoff' 'PotPlayer must use controlled PortableApps handoff'
        Assert-Equal (Get-BootstrapItemExecutionContext $potPlayer) 'user' 'PotPlayer execution context must be user'
        Assert-Equal ([string]$potPlayer.checksum) 'sha256:9c6b0364be94af7bbd117dd05df7485dfd965ee8785e44af6a0129c745f21913' 'PotPlayer PortableApps hash changed'
        Assert-Equal ([string]$potPlayer.verification.launcher) 'PotPlayerPortable.exe' 'PotPlayer launcher contract missing'
        Assert-Equal ([string]$potPlayer.verification.coreExecutable) 'App\PotPlayer\PotPlayerMini64.exe' 'PotPlayer core executable contract missing'
    }

    Invoke-TestCase 'Dia Browser uses the signature-verified AppInstaller mode' {
        $items = @(Get-BootstrapManifestItems (Join-Path $script:RepoRoot 'windows-bootstrap\packages') @('optional.json'))
        $dia = @($items | Where-Object { $_.name -eq 'Dia Browser' })[0]
        Assert-Test ($null -ne $dia) 'Dia Browser manifest item missing'
        Assert-Equal ([string]$dia.mode) 'appinstaller' 'Dia Browser must use the AppInstaller provider'
        Assert-Equal ([string]$dia.uri) 'https://releases.diabrowser.com/windows/release/Dia.x64.appinstaller' 'Dia Browser feed URI changed'
        Assert-Equal ([string]$dia.packageName) 'TheBrowserCompany.Dia' 'Dia Browser package identity changed'
        Assert-Test ([string]$dia.publisher -match '^CN=') 'Dia Browser pinned publisher is not a CN'
        Assert-Test (@($dia.silentInstallArgs).Count -eq 0) 'AppInstaller item must not declare installer arguments'
        Assert-Equal ([string]$dia.verification.type) 'appx-package' 'Dia Browser package verification metadata missing'
        Assert-Equal ([string]$dia.installVolume) 'D:\WindowsApps' 'Dia Browser must target the D: Appx volume'
        Assert-Test (-not (Test-BootstrapElevationRequired $true 'Run' $false)) 'elevated Run must not relaunch'
    }

    Invoke-TestCase 'AppInstaller manifest validation pins identity architecture and publisher' {
        function New-ManifestXml([string]$Name, [string]$Arch, [string]$Publisher, [string]$Uri) {
            return [xml]("<AppInstaller Version=`"1.0`"><MainPackage Name=`"$Name`" Version=`"1.9.0.292`" Publisher=`"$Publisher`" ProcessorArchitecture=`"$Arch`" Uri=`"$Uri`" /></AppInstaller>")
        }
        $item = [pscustomobject]@{
            name = 'Dia Browser'; architecture = 'x64'
            packageName = 'TheBrowserCompany.Dia'
            publisher = 'CN=THE BROWSER COMPANY OF NEW YORK INC.'
            uri = 'https://releases.diabrowser.com/windows/release/Dia.x64.appinstaller'
        }
        $good = New-ManifestXml 'TheBrowserCompany.Dia' 'x64' 'Eahello@thebrowser.company, CN=THE BROWSER COMPANY OF NEW YORK INC., O=THE BROWSER COMPANY OF NEW YORK INC.' 'https://releases.diabrowser.com/windows/release/1.9.0.292/Dia.x64.msix'
        $resolved = Test-BootstrapAppInstallerManifest $good $item
        Assert-Equal ([string]$resolved.packageName) 'TheBrowserCompany.Dia' 'valid manifest was rejected'
        Assert-Equal ([string]$resolved.version) '1.9.0.292' 'resolved version is wrong'
        # Publisher DN order changes between CAs; substring matching must survive it.
        $reordered = New-ManifestXml 'TheBrowserCompany.Dia' 'x64' 'CN=THE BROWSER COMPANY OF NEW YORK INC., O=THE BROWSER COMPANY OF NEW YORK INC.' 'https://releases.diabrowser.com/windows/release/1.9.0.292/Dia.x64.msix'
        Assert-Test ($null -ne (Test-BootstrapAppInstallerManifest $reordered $item)) 'reordered publisher DN was rejected'

        Test-Throws { Test-BootstrapAppInstallerManifest (New-ManifestXml 'Evil.Co' 'x64' 'Eahello@thebrowser.company, CN=THE BROWSER COMPANY OF NEW YORK INC.' 'https://releases.diabrowser.com/x.msix') $item }
        Test-Throws { Test-BootstrapAppInstallerManifest (New-ManifestXml 'TheBrowserCompany.Dia' 'arm64' 'Eahello@thebrowser.company, CN=THE BROWSER COMPANY OF NEW YORK INC.' 'https://releases.diabrowser.com/x.msix') $item }
        Test-Throws { Test-BootstrapAppInstallerManifest (New-ManifestXml 'TheBrowserCompany.Dia' 'x64' 'CN=Somebody Else' 'https://releases.diabrowser.com/x.msix') $item }
        Test-Throws { Test-BootstrapAppInstallerManifest (New-ManifestXml 'TheBrowserCompany.Dia' 'x64' 'Eahello@thebrowser.company, CN=THE BROWSER COMPANY OF NEW YORK INC.' 'https://evil.example/x.msix') $item }
        Test-Throws { Test-BootstrapAppInstallerManifest (New-ManifestXml 'TheBrowserCompany.Dia' 'x64' 'Eahello@thebrowser.company, CN=THE BROWSER COMPANY OF NEW YORK INC.' 'http://releases.diabrowser.com/x.msix') $item }
        Test-Throws { Assert-BootstrapAppInstallerUri 'http://example.test/x.msix' }
    }

    Invoke-TestCase 'AppInstaller rejects an unsigned package' {
        $directory = Join-Path $script:TestRoot 'appinstaller-signature'
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
        $path = Join-Path $directory 'Dia.x64.msix'
        [IO.File]::WriteAllText($path, 'not a real package')
        $signatureBody = $null
        $existingSignature = Get-Command Get-AuthenticodeSignature -CommandType Function -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $existingSignature) { $signatureBody = $existingSignature.ScriptBlock }
        try {
            function Get-AuthenticodeSignature { param([string]$LiteralPath) return [pscustomobject]@{ Status = 'NotSigned'; SignerCertificate = $null } }
            Test-Throws { Assert-BootstrapMsixSignature $path 'CN=THE BROWSER COMPANY OF NEW YORK INC.' }
            function Get-AuthenticodeSignature { param([string]$LiteralPath) return [pscustomobject]@{ Status = 'HashMismatch'; SignerCertificate = [pscustomobject]@{ Subject = 'CN=THE BROWSER COMPANY OF NEW YORK INC.' } } }
            Test-Throws { Assert-BootstrapMsixSignature $path 'CN=THE BROWSER COMPANY OF NEW YORK INC.' }
            function Get-AuthenticodeSignature { param([string]$LiteralPath) return [pscustomobject]@{ Status = 'Valid'; SignerCertificate = [pscustomobject]@{ Subject = 'CN=Somebody Else' } } }
            Test-Throws { Assert-BootstrapMsixSignature $path 'CN=THE BROWSER COMPANY OF NEW YORK INC.' }
            function Get-AuthenticodeSignature { param([string]$LiteralPath) return [pscustomobject]@{ Status = 'Valid'; SignerCertificate = [pscustomobject]@{ Subject = 'CN=THE BROWSER COMPANY OF NEW YORK INC., O=THE BROWSER COMPANY OF NEW YORK INC.' } } }
            $ok = Assert-BootstrapMsixSignature $path 'CN=THE BROWSER COMPANY OF NEW YORK INC.'
            Assert-Equal ([string]$ok.status) 'Valid' 'valid signature was rejected'
        } finally {
            if ($null -ne $signatureBody) { Set-Item Function:\Get-AuthenticodeSignature -Value $signatureBody }
            else { Remove-Item Function:\Get-AuthenticodeSignature -ErrorAction SilentlyContinue }
        }
    }

    Invoke-TestCase 'AppInstaller does not install when the feed is rejected' {
        $core = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\lib\Bootstrap.Core.ps1'))
        # Rejection must happen before any Add-AppxPackage call.
        $rejectIndex = $core.IndexOf('AppInstaller feed rejected')
        $addIndex = $core.IndexOf('Add-AppxPackage @addArguments')
        Assert-Test ($rejectIndex -ge 0 -and $addIndex -gt $rejectIndex) 'feed rejection must precede installation'
        $signatureIndex = $core.IndexOf('AppInstaller package rejected')
        Assert-Test ($signatureIndex -gt 0 -and $addIndex -gt $signatureIndex) 'signature failure must precede installation'
        Assert-Test ($core -match 'Already installed') 'installed packages must not be reinstalled'
        Assert-Test ($core -notmatch '(?s)Install-BootstrapAppInstallerApp.*Remove-AppxPackage') 'AppInstaller must not uninstall anything'
        # Framework dependencies (Microsoft.VCLibs) are signed by their own
        # publisher, so they must not be checked against the app's pinned CN.
        $start = $core.IndexOf('function Install-BootstrapAppInstallerApp')
        $end = $core.IndexOf('function Get-BootstrapPortableHandoffArchivePath')
        $body = $core.Substring($start, $end - $start)
        $dependencyBlock = $body.Substring($body.IndexOf('$dependencyPaths = @()'))
        $dependencyBlock = $dependencyBlock.Substring(0, $dependencyBlock.IndexOf('Add-AppxPackage @addArguments'))
        Assert-Test ($dependencyBlock -notmatch 'Assert-BootstrapMsixSignature') 'dependency must not be pinned to the app publisher'
        Assert-Test ($body -match "\`$addArguments\['Volume'\] = \`$volume") 'AppInstaller main install must pass the resolved package volume'
    }

    Invoke-TestCase 'AppInstaller dry run performs no download' {
        $core = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\lib\Bootstrap.Core.ps1'))
        $start = $core.IndexOf('function Install-BootstrapAppInstallerApp')
        $end = $core.IndexOf('function Get-BootstrapPortableHandoffArchivePath')
        Assert-Test ($start -ge 0 -and $end -gt $start) 'AppInstaller installer body is not delimited'
        $body = $core.Substring($start, $end - $start)
        $dryIndex = $body.IndexOf("Dry run: AppInstaller package not downloaded")
        $downloadIndex = $body.IndexOf('Save-BootstrapAppInstallerPackage')
        Assert-Test ($dryIndex -ge 0 -and $downloadIndex -gt $dryIndex) 'Dry run must return before any download'
    }

    Invoke-TestCase 'InputTip is a normal-user portable WinGet item' {
        $items = @(Get-BootstrapManifestItems (Join-Path $script:RepoRoot 'windows-bootstrap\packages') @('optional.json'))
        $inputTip = @($items | Where-Object { [string](Get-BootstrapObjectProperty $_ 'wingetId') -eq 'abgox.InputTip' })[0]
        Assert-Test ($null -ne $inputTip) 'InputTip package missing'
        Assert-Equal ([string]$inputTip.mode) 'winget' 'InputTip must use WinGet'
        Assert-Equal (Get-BootstrapItemExecutionContext $inputTip) 'user' 'InputTip must run in the normal-user phase'
        Assert-Test (Test-BootstrapWinGetUserScope -InstallArguments @($inputTip.silentInstallArgs)) 'InputTip must declare --scope user'
        Assert-Equal ([string]$inputTip.cleanupMode) 'winget-uninstall-if-new' 'InputTip cleanup mode changed'
    }

    Invoke-TestCase 'optional selection accepts names, IDs, all, and none' {
        $items = @(Get-BootstrapOptionalItems (Join-Path $script:RepoRoot 'windows-bootstrap\packages'))
        Assert-Test ($items.Count -gt 0) 'optional manifest is empty'
        $byName = @(Resolve-BootstrapOptionalSelection @('Node.js LTS') $items $false $false)
        Assert-Test ($byName.Count -eq 1 -and $byName[0].name -eq 'Node.js LTS') 'name selection failed'
        $byId = @(Resolve-BootstrapOptionalSelection @('GitHub.cli') $items $false $false)
        Assert-Test ($byId.Count -eq 1 -and $byId[0].name -eq 'GitHub CLI') 'WinGet ID selection failed'
        $both = @(Resolve-BootstrapOptionalSelection @('Node.js LTS', 'GitHub.cli') $items $false $false)
        Assert-Test ($both.Count -eq 2) 'multi selection failed'
        $duplicate = @(Resolve-BootstrapOptionalSelection @('Node.js LTS', 'OpenJS.NodeJS.LTS') $items $false $false)
        Assert-Test ($duplicate.Count -eq 1) 'duplicate selection was not collapsed'
        $all = @(Resolve-BootstrapOptionalSelection @() $items $true $false)
        Assert-Test ($all.Count -eq $items.Count) 'select-all did not return every item'
        $none = @(Resolve-BootstrapOptionalSelection @() $items $false $true)
        Assert-Test ($none.Count -eq 0) 'select-none returned items'
        $keyword = @(Resolve-BootstrapOptionalSelection @('all') $items $false $false)
        Assert-Test ($keyword.Count -eq $items.Count) 'all keyword ignored'
        $empty = @(Resolve-BootstrapOptionalSelection @() $items $false $false)
        Assert-Test ($empty.Count -eq 0) 'empty request must select nothing'
        Test-Throws { Resolve-BootstrapOptionalSelection @('Nope') $items $false $false }
        Test-Throws { Resolve-BootstrapOptionalSelection @() $items $true $true }
    }

    Invoke-TestCase 'optional selection filters the package plan and changes its hash' {
        $dir = Join-Path $script:RepoRoot 'windows-bootstrap\packages'
        $allOptional = @(Get-BootstrapOptionalItems $dir)
        $selected = @(Resolve-BootstrapOptionalSelection @('GitHub.cli') $allOptional $false $false)
        $selectedKeys = @($selected | ForEach-Object { Get-BootstrapPackageItemKey $_ })
        $unselectedKeys = @($allOptional | ForEach-Object { Get-BootstrapPackageItemKey $_ } | Where-Object { $_ -notin $selectedKeys })
        $builtIn = @(Get-BootstrapManifestItems $dir @('base.json', 'core.json', 'optional.json'))
        $filtered = @($builtIn | Where-Object { (Get-BootstrapPackageItemKey $_) -notin $unselectedKeys })
        Assert-Test ($filtered.Count -eq 10) 'filtered plan has an unexpected size'
        Assert-Test (@($filtered | Where-Object { $_.name -eq 'GitHub CLI' }).Count -eq 1) 'selected item missing from plan'
        Assert-Test (@($filtered | Where-Object { $_.name -eq 'Node.js LTS' }).Count -eq 0) 'unselected item remained in plan'
        Assert-Test (@($filtered | Where-Object { $_.name -eq 'Git' }).Count -eq 1) 'base item was dropped by optional filtering'
        $fullHash = (Get-BootstrapPackagePlan $builtIn @()).hash
        $filteredHash = (Get-BootstrapPackagePlan $filtered @()).hash
        Assert-Test ($fullHash -ne $filteredHash) 'optional filtering did not change the plan hash'
    }

    Invoke-TestCase 'WinGet uninstall tolerates delayed ARP removal' {
        $core = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\lib\Bootstrap.Core.ps1'))
        $start = $core.IndexOf('function Invoke-BootstrapWingetUninstall')
        $end = $core.IndexOf('function Test-BootstrapWingetListOutput')
        Assert-Test ($start -ge 0 -and $end -gt $start) 'uninstall function is not delimited'
        $body = $core.Substring($start, $end - $start)
        Assert-Test ($body -match 'for \(\$attempt = 0; \$attempt -lt 10; \$attempt\+\+\)') 'uninstall verification must poll for delayed ARP removal'
        Assert-Test ($body.IndexOf('Test-BootstrapWingetInstalled') -lt $body.IndexOf('Start-Sleep -Seconds 1')) 'uninstall must check before sleeping'
    }

    Invoke-TestCase 'optional uninstall is a separate operation' {
        $scriptText = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\install.ps1'))
        Assert-Test ($scriptText -match 'if \(\$UninstallOptional\)') 'uninstall operation is not wired'
        Assert-Test ($scriptText -match "\`$requested \+= 'UninstallOptional'") 'uninstall is not an exclusive operation'
        Assert-Test (Test-BootstrapElevationRequired $false 'UninstallOptional' $false) 'uninstall must request elevation'
        Assert-Test (-not (Test-BootstrapElevationRequired $true 'UninstallOptional' $false)) 'elevated uninstall requested elevation again'
        Assert-Test ($scriptText.Contains('$uninstallNeedsElevation -and (Test-BootstrapElevationRequired $isAdministrator')) 'uninstall elevation must honor an existing administrator token'
    }

    Invoke-TestCase 'Node.js and GitHub CLI contracts use machine scope' {
        $items = @(Get-BootstrapManifestItems (Join-Path $script:RepoRoot 'windows-bootstrap\packages') @('optional.json'))
        foreach ($expected in @(
            [pscustomobject]@{ Name = 'Node.js LTS'; Id = 'OpenJS.NodeJS.LTS' },
            [pscustomobject]@{ Name = 'GitHub CLI'; Id = 'GitHub.cli' }
        )) {
            $item = @($items | Where-Object { [string](Get-BootstrapObjectProperty $_ 'wingetId') -eq $expected.Id })[0]
            Assert-Test ($null -ne $item) "package missing: $($expected.Id)"
            Assert-Equal ([string]$item.name) $expected.Name 'package name mismatch'
            Assert-Equal ([string]$item.mode) 'winget' 'package must use WinGet'
            Assert-Test ($item.silentInstallArgs -contains '--scope') 'machine package is missing --scope'
            Assert-Test ($item.silentInstallArgs -contains 'machine') 'machine package is missing the machine scope value'
            Assert-Test (-not (Test-BootstrapWinGetUserScope -InstallArguments @($item.silentInstallArgs))) 'machine package must not declare user scope'
        }
    }

    Invoke-TestCase 'Thunderbird, Zen Browser, and GitHub CLI carry D: location preferences' {
        $items = @(Get-BootstrapManifestItems (Join-Path $script:RepoRoot 'windows-bootstrap\packages') @('optional.json'))
        foreach ($expected in @(
            [pscustomobject]@{ Name = 'Thunderbird'; Id = 'Mozilla.Thunderbird'; Location = 'D:\Program Files\Mozilla Thunderbird'; Support = 'nsis'; Probe = 'thunderbird.exe' },
            [pscustomobject]@{ Name = 'Zen Browser'; Id = 'Zen-Team.Zen-Browser'; Location = 'D:\Program Files\Zen Browser'; Support = 'nsis'; Probe = 'zen.exe' },
            [pscustomobject]@{ Name = 'GitHub CLI'; Id = 'GitHub.cli'; Location = 'D:\Program Files\GitHub CLI'; Support = 'msi'; Probe = 'gh.exe' }
        )) {
            $item = @($items | Where-Object { [string](Get-BootstrapObjectProperty $_ 'wingetId') -eq $expected.Id })[0]
            Assert-Test ($null -ne $item) "package missing: $($expected.Id)"
            Assert-Equal ([string]$item.installLocation) $expected.Location 'installLocation changed'
            Assert-Equal ([string]$item.locationSupport) $expected.Support 'locationSupport changed'
            Assert-Equal ([string]$item.locationProbe) $expected.Probe 'locationProbe changed'
        }
    }

    Invoke-TestCase 'CLI agent tools are machine-scoped WinGet items' {
        $items = @(Get-BootstrapManifestItems (Join-Path $script:RepoRoot 'windows-bootstrap\packages') @('optional.json'))
        foreach ($expected in @(
            [pscustomobject]@{ Name = 'Codex CLI'; Id = 'OpenAI.Codex'; Location = 'D:\Program Files\Codex CLI'; Probe = 'codex-x86_64-pc-windows-msvc.exe' },
            [pscustomobject]@{ Name = 'Claude Code'; Id = 'Anthropic.ClaudeCode'; Location = 'D:\Program Files\Claude Code'; Probe = 'claude.exe' },
            [pscustomobject]@{ Name = 'OpenCode CLI'; Id = 'Anomaly.OpenCode'; Location = 'D:\Program Files\OpenCode CLI'; Probe = 'opencode.exe' },
            [pscustomobject]@{ Name = 'Pi CLI'; Id = 'EarendilWorks.pi'; Location = 'D:\Program Files\Pi CLI'; Probe = 'pi.exe' },
            [pscustomobject]@{ Name = 'oh-my-pi'; Id = 'can1357.oh-my-pi'; Location = 'D:\Program Files\oh-my-pi'; Probe = 'omp.exe' }
        )) {
            $item = @($items | Where-Object { [string](Get-BootstrapObjectProperty $_ 'wingetId') -eq $expected.Id })[0]
            Assert-Test ($null -ne $item) "package missing: $($expected.Id)"
            Assert-Equal ([string]$item.name) $expected.Name 'package name mismatch'
            Assert-Equal ([string]$item.mode) 'winget' 'package must use WinGet'
            Assert-Equal (Get-BootstrapItemExecutionContext $item) 'elevated' 'CLI package must use the machine phase'
            Assert-Test ($item.silentInstallArgs -contains '--scope') 'machine package is missing --scope'
            Assert-Test ($item.silentInstallArgs -contains 'machine') 'machine package is missing the machine scope value'
            Assert-Test (-not (Test-BootstrapWinGetUserScope -InstallArguments @($item.silentInstallArgs))) 'CLI package must not declare user scope'
            Assert-Equal ([string]$item.installLocation) $expected.Location 'CLI package installLocation changed'
            Assert-Equal ([string]$item.locationSupport) 'portable' 'CLI package locationSupport changed'
            Assert-Equal ([string]$item.locationProbe) $expected.Probe 'CLI package locationProbe changed'
            Assert-Equal ([string]$item.cleanupMode) 'winget-uninstall-if-new' 'CLI package cleanup mode changed'
        }
    }

    Invoke-TestCase 'portable and executable location metadata are accepted' {
        $items = @(Get-BootstrapManifestItems (Join-Path $script:RepoRoot 'windows-bootstrap\packages') @('optional.json'))
        $notepad = @($items | Where-Object { $_.name -eq 'Notepad4' })[0]
        $sumatra = @($items | Where-Object { $_.name -eq 'SumatraPDF' })[0]
        Assert-Equal ([string]$notepad.locationSupport) 'portable' 'Notepad4 portable locationSupport missing'
        Assert-Equal ([string]$sumatra.locationSupport) 'exe' 'SumatraPDF executable locationSupport missing'
        Assert-Equal ([string]$notepad.homepage) 'https://github.com/zufuliu/notepad4' 'Notepad4 upstream missing'
        Assert-Equal ([string]$sumatra.homepage) 'https://github.com/sumatrapdfreader/sumatrapdf' 'SumatraPDF upstream missing'
    }

    Invoke-TestCase 'user execution and portable handoff contracts are constrained' {
        $directory = Join-Path $script:TestRoot 'user-context-contract'
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
        $item = [ordered]@{
            name = 'Broken user WinGet package'
            mode = 'winget'
            wingetId = 'Broken.User.Package'
            version = '1.0'
            architecture = 'x64'
            executionContext = 'user'
            silentInstallArgs = @('--silent')
            uninstallCommand = [ordered]@{ type = 'winget'; args = @() }
            source = 'winget:Broken.User.Package'
            checksum = 'winget-source-signed'
            verification = [ordered]@{ type = 'winget-list'; command = 'Broken.User.Package' }
        }
        Write-BootstrapJson (Join-Path $directory 'user.json') ([ordered]@{ format = 1; items = @($item) })
        $missingScope = $false
        try { @(Get-BootstrapManifestItems $directory @('user.json')) | Out-Null } catch { $missingScope = $true }
        Assert-Test $missingScope 'user-context WinGet item without --scope user was accepted'
        $item.mode = 'portable-handoff'
        $item.wingetId = 'Broken.Portable'
        $item.silentInstallArgs = @()
        $item.uninstallCommand = [ordered]@{ type = 'manual'; args = @() }
        $item.url = 'https://example.com/PotPlayerPortable.paf.exe'
        $item.checksum = 'sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
        $item.verification = [ordered]@{ type = 'portable-layout'; launcher = '..\unsafe.exe'; coreExecutable = 'App\PotPlayer\PotPlayerMini64.exe' }
        $item.portableDirectory = 'PotPlayerPortable'
        Write-BootstrapJson (Join-Path $directory 'user.json') ([ordered]@{ format = 1; items = @($item) })
        $unsafeLayout = $false
        try { @(Get-BootstrapManifestItems $directory @('user.json')) | Out-Null } catch { $unsafeLayout = $true }
        Assert-Test $unsafeLayout 'portable handoff with traversal layout was accepted'
    }

    Invoke-TestCase 'manual items require a reason and location type is constrained' {
        $directory = Join-Path $script:TestRoot 'manual-contract'
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
        $item = [ordered]@{
            name = 'Manual package'
            mode = 'manual'
            version = 'manual-review'
            architecture = 'x64'
            silentInstallArgs = @()
            uninstallCommand = [ordered]@{ type = 'manual'; args = @() }
            source = 'manual:test'
            checksum = 'manual-review'
            verification = [ordered]@{ type = 'manual' }
            cleanupMode = 'manual'
        }
        Write-BootstrapJson (Join-Path $directory 'manual.json') ([ordered]@{ format = 1; items = @($item) })
        $missingReason = $false
        try { @(Get-BootstrapManifestItems $directory @('manual.json')) | Out-Null } catch { $missingReason = $true }
        Assert-Test $missingReason 'manual item without a reason was accepted'
        $item.reason = 'Requires an interactive session'
        $item.locationSupport = 'unknown-installer'
        Write-BootstrapJson (Join-Path $directory 'manual.json') ([ordered]@{ format = 1; items = @($item) })
        $unknownLocation = $false
        try { @(Get-BootstrapManifestItems $directory @('manual.json')) | Out-Null } catch { $unknownLocation = $true }
        Assert-Test $unknownLocation 'unsupported install location type was accepted'
    }

    Invoke-TestCase 'user phase handoff rejects stale, foreign, and extra results' {
        $runId = '0123456789abcdef0123456789abcdef'
        $items = @([pscustomobject]@{ name = 'Spotify'; mode = 'winget'; wingetId = 'Spotify.Spotify'; executionContext = 'user' })
        $handoff = [pscustomobject]@{
            format = 1
            kind = 'windows-bootstrap-user-phase'
            runId = $runId
            ownerSid = 'S-1-5-21-1-2-3-1001'
            createdAt = [DateTime]::UtcNow.ToString('o')
            profile = 'Optional'
            host = [pscustomobject]@{ UserSid = 'S-1-5-21-1-2-3-1001'; IsAdministrator = $false; SessionId = 1; IntegritySid = 'S-1-16-8192' }
            manifestFingerprint = Get-BootstrapUserPhaseManifestFingerprint $items
            results = @([pscustomobject]@{ name = 'Spotify'; mode = 'winget'; executionContext = 'user'; wingetId = 'Spotify.Spotify'; status = 'completed' })
        }
        Assert-Test (Test-BootstrapUserPhaseHandoffData $handoff $runId 'S-1-5-21-1-2-3-1001' $items 'Optional').valid 'valid user phase handoff was rejected'
        Assert-Equal ([string](Test-BootstrapUserPhaseHandoffData $handoff $runId 'S-1-5-21-1-2-3-1001' $items 'Optional').host.IntegritySid) 'S-1-16-8192' 'valid handoff did not retain normal-user host metadata'
        $handoff.profile = 'Core'
        Assert-Test (-not (Test-BootstrapUserPhaseHandoffData $handoff $runId 'S-1-5-21-1-2-3-1001' $items 'Optional').valid) 'cross-profile user phase handoff was accepted'
        $handoff.profile = 'Optional'
        $handoff.host.IntegritySid = 'S-1-16-12288'
        Assert-Test (-not (Test-BootstrapUserPhaseHandoffData $handoff $runId 'S-1-5-21-1-2-3-1001' $items).valid) 'elevated normal-user handoff was accepted'
        $handoff.host.IntegritySid = 'S-1-16-8192'
        $handoff.host.SessionId = 0
        Assert-Test (-not (Test-BootstrapUserPhaseHandoffData $handoff $runId 'S-1-5-21-1-2-3-1001' $items).valid) 'session-zero normal-user handoff was accepted'
        $handoff.host.SessionId = 1
        $handoff.results[0].executionContext = 'elevated'
        Assert-Test (-not (Test-BootstrapUserPhaseHandoffData $handoff $runId 'S-1-5-21-1-2-3-1001' $items 'Optional').valid) 'wrong user phase execution context was accepted'
        $handoff.results[0].executionContext = 'user'
        $handoff.ownerSid = 'S-1-5-21-foreign'
        Assert-Test (-not (Test-BootstrapUserPhaseHandoffData $handoff $runId 'S-1-5-21-1-2-3-1001' $items).valid) 'foreign user phase handoff was accepted'
        $handoff.ownerSid = 'S-1-5-21-1-2-3-1001'
        $handoff.createdAt = [DateTime]::UtcNow.AddHours(-25).ToString('o')
        Assert-Test (-not (Test-BootstrapUserPhaseHandoffData $handoff $runId 'S-1-5-21-1-2-3-1001' $items).valid) 'stale user phase handoff was accepted'
        $handoff.createdAt = [DateTime]::UtcNow.ToString('o')
        $handoff.manifestFingerprint = ('a' * 64)
        Assert-Test (-not (Test-BootstrapUserPhaseHandoffData $handoff $runId 'S-1-5-21-1-2-3-1001' $items).valid) 'user phase handoff with foreign manifest fingerprint was accepted'
        $handoff.manifestFingerprint = Get-BootstrapUserPhaseManifestFingerprint $items
        $expandedItems = @($items) + [pscustomobject]@{ name = 'Machine item'; mode = 'winget'; wingetId = 'Machine.Package'; executionContext = 'elevated' }
        Assert-Test (-not (Test-BootstrapUserPhaseHandoffData $handoff $runId 'S-1-5-21-1-2-3-1001' $expandedItems).valid) 'user phase handoff was accepted after machine-phase manifest changed'
        $handoff.results = @($handoff.results) + [pscustomobject]@{ name = 'Injected'; mode = 'winget'; wingetId = 'Injected.Package'; status = 'completed' }
        Assert-Test (-not (Test-BootstrapUserPhaseHandoffData $handoff $runId 'S-1-5-21-1-2-3-1001' $items).valid) 'user phase handoff with injected item was accepted'
    }

    Invoke-TestCase 'extension user-phase handoff binds the protected package plan hash' {
        $runId = '0123456789abcdef0123456789abcdef'
        $ownerSid = 'S-1-5-21-1-2-3-1001'
        $planHash = (('c' * 64) -join '')
        $items = @([pscustomobject]@{
            id = 'extension-tools/user-cli'
            name = 'Extension user CLI'
            mode = 'winget'
            provider = 'winget'
            wingetId = 'Contoso.ExtensionUserCli'
            executionContext = 'user'
            extensionManifest = 'C:\\fixture\\tools.json'
        })
        $handoff = [pscustomobject]@{
            format = 1
            kind = 'windows-bootstrap-user-phase'
            runId = $runId
            ownerSid = $ownerSid
            createdAt = [DateTime]::UtcNow.ToString('o')
            profile = 'Extension'
            host = [pscustomobject]@{ UserSid = $ownerSid; IsAdministrator = $false; SessionId = 1; IntegritySid = 'S-1-16-8192' }
            manifestFingerprint = Get-BootstrapUserPhaseManifestFingerprint $items
            packagePlanHash = $planHash
            results = @([pscustomobject]@{
                name = 'Extension user CLI'
                mode = 'winget'
                executionContext = 'user'
                wingetId = 'Contoso.ExtensionUserCli'
                status = 'completed'
            })
        }
        Assert-Test (Test-BootstrapUserPhaseHandoffData $handoff $runId $ownerSid $items 'Extension' $planHash).valid 'extension handoff with matching plan hash was rejected'
        $handoff.packagePlanHash = (('d' * 64) -join '')
        Assert-Test (-not (Test-BootstrapUserPhaseHandoffData $handoff $runId $ownerSid $items 'Extension' $planHash).valid) 'extension handoff with a changed plan hash was accepted'
        $handoff.PSObject.Properties.Remove('packagePlanHash')
        Assert-Test (-not (Test-BootstrapUserPhaseHandoffData $handoff $runId $ownerSid $items 'Extension' $planHash).valid) 'extension handoff without a plan hash was accepted'
    }

    Invoke-TestCase 'run IDs are constrained and survive explicit context construction' {
        Assert-Test (Test-BootstrapRunId '0123456789abcdef0123456789abcdef') 'valid run ID rejected'
        Assert-Test (-not (Test-BootstrapRunId '../bad')) 'unsafe run ID accepted'
        $root = Join-Path $script:TestRoot 'explicit-run-id'
        $context = New-BootstrapContext $root 'Core' $true 'Run' $script:RepoRoot -RunId '0123456789abcdef0123456789abcdef'
        Assert-Equal $context.RunId '0123456789abcdef0123456789abcdef' 'explicit run ID was not retained'
    }

    Invoke-TestCase 'elevated relaunch keeps the script path and bound parameters' {
        $bound = @{
            StateRoot = 'D:\state root'
            SkipRime = [System.Management.Automation.SwitchParameter]::new($true)
            DryRun = [System.Management.Automation.SwitchParameter]::new($false)
        }
        $arguments = @(Get-BootstrapElevatedArguments 'D:\repo\windows-bootstrap\install.ps1' $bound)
        Assert-Test ($arguments -contains '-NoProfile') 'profile flag missing'
        Assert-Test ($arguments -contains '-ExecutionPolicy') 'execution policy flag missing'
        Assert-Test ($arguments -contains 'Bypass') 'bypass value missing'
        Assert-Test ($arguments -contains '-File') 'file flag missing'
        Assert-Test ($arguments -contains '"D:\repo\windows-bootstrap\install.ps1"') 'script path missing'
        Assert-Test ($arguments -contains '-StateRoot') 'StateRoot name missing'
        Assert-Test ($arguments -contains '"D:\state root"') 'StateRoot value not quoted'
        Assert-Test ($arguments -contains '-SkipRime') 'enabled switch missing'
        Assert-Test (-not ($arguments -contains '-DryRun')) 'disabled switch should be dropped'
        $bound.BootstrapRunId = '0123456789abcdef0123456789abcdef'
        $bound.BootstrapUserPhaseHandoff = [System.Management.Automation.SwitchParameter]::new($true)
        $arguments = @(Get-BootstrapElevatedArguments 'D:\repo\windows-bootstrap\install.ps1' $bound)
        Assert-Test ($arguments -contains '-BootstrapRunId') 'user-phase run ID name missing'
        Assert-Test ($arguments -contains '"0123456789abcdef0123456789abcdef"') 'user-phase run ID value missing'
        Assert-Test ($arguments -contains '-BootstrapUserPhaseHandoff') 'user-phase handoff marker missing'
    }

    Invoke-TestCase 'external process timeout is enforced and reported' {
        if ([Environment]::OSVersion.Platform -eq 'Win32NT') {
            $started = Get-Date
            $result = Invoke-BootstrapExternal (Join-Path $env:SystemRoot 'System32\ping.exe') @('-n', '30', '127.0.0.1') -TimeoutSeconds 2
            $elapsed = ((Get-Date) - $started).TotalSeconds
            Assert-Test ($result.ExitCode -eq 124) "timeout exit code was $($result.ExitCode)"
            Assert-Test ($elapsed -lt 20) "timeout did not return promptly: $elapsed seconds"
            Assert-Test ($result.Output -match 'Timed out') 'timeout note missing from output'
        }
    }

    Invoke-TestCase 'process argument quoting only quotes when required' {
        Assert-Equal (ConvertTo-BootstrapProcessArgument '/S') '/S' 'silent switch must stay unquoted'
        Assert-Equal (ConvertTo-BootstrapProcessArgument 'Git.Git') 'Git.Git' 'plain argument must stay unquoted'
        Assert-Equal (ConvertTo-BootstrapProcessArgument 'C:\Program Files\App') '"C:\Program Files\App"' 'argument with spaces must be quoted'
        Assert-Equal (ConvertTo-BootstrapProcessArgument '/D=D:\Program Files\dwall') '/D=D:\Program Files\dwall' 'NSIS /D path must stay unquoted'
        Assert-Equal (ConvertTo-BootstrapProcessArgument '') '""' 'empty argument must be quoted'
        Assert-Equal (Get-BootstrapProcessArgumentLine @('/S', '/D=D:\Program Files\dwall')) '/S /D=D:\Program Files\dwall' 'NSIS argument line was quoted'
    }

    Invoke-TestCase 'Windows 11 detection accepts registry Windows 10 label by build' {
        Assert-Test (Test-BootstrapWindows11 'Windows 10 Pro' '26200') 'Windows 11 build with legacy ProductName was rejected'
        Assert-Test (-not (Test-BootstrapWindows11 'Windows Server 2025' '26200')) 'Windows Server was accepted as Windows 11'
        Assert-Test (-not (Test-BootstrapWindows11 'Windows 10 Pro' '19045')) 'Windows 10 build was accepted as Windows 11'
    }

    Invoke-TestCase 'manifest rejects incomplete install contract' {
        $directory = Join-Path $script:TestRoot 'bad-manifest'
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
        $manifest = [ordered]@{
            format = 1
            items = @([ordered]@{
                name = 'Broken package'
                mode = 'winget'
                wingetId = 'Broken.Package'
                version = '1.0'
                architecture = 'x64'
                silentInstallArgs = @()
                uninstallCommand = [ordered]@{ type = 'winget'; args = @() }
                source = 'test'
                checksum = 'test'
                verification = [ordered]@{}
            })
        }
        Write-BootstrapJson (Join-Path $directory 'bad.json') $manifest
        $threw = $false
        try { @(Get-BootstrapManifestItems $directory @('bad.json')) | Out-Null } catch { $threw = $true }
        Assert-Test $threw 'manifest with incomplete verification contract was accepted'
    }

    Invoke-TestCase 'backup reference cannot escape bootstrap backup root' {
        $context = New-TestContext 'backup-traversal'
        $source = Join-Path $context.StateRoot 'source.txt'
        $outside = Join-Path $script:TestRoot 'outside-backup.txt'
        [IO.File]::WriteAllText($source, 'source')
        [IO.File]::WriteAllText($outside, 'outside')
        $context.State.backups = @([pscustomobject]@{
            source = [IO.Path]::GetFullPath($source)
            backup = [IO.Path]::GetFullPath($outside)
            sha256 = Get-BootstrapFileSha256 $outside
            usedBy = @('component')
        })
        $context | Add-Member -NotePropertyName ActiveComponent -NotePropertyValue 'component' -Force
        $threw = $false
        try { Backup-BootstrapFile $context $source | Out-Null } catch { $threw = $true }
        Assert-Test $threw 'backup outside bootstrap root was accepted'
    }

    Invoke-TestCase 'dry-run WinGet step does not resolve or invoke host command' {
        $context = New-TestContext 'dry-run-winget'
        $context.DryRun = $true
        $item = [pscustomobject]@{ name = 'Test package'; mode = 'winget'; wingetId = 'Test.Package'; silentInstallArgs = @() }
        $result = Invoke-BootstrapWingetInstall $context $item $null
        Assert-Equal $result.status 'skipped' 'dry-run WinGet step did not skip'
    }

    Invoke-TestCase 'safe external output removes ANSI and control characters' {
        $escape = [string][char]27
        $safe = ConvertTo-BootstrapSafeText ($escape + '[31mred' + $escape + '[0m' + [char]0 + ' text')
        Assert-Equal $safe 'red text' 'ANSI/control output was not sanitized'
        $json = ConvertTo-BootstrapJsonText ([ordered]@{ output = $escape + '[31mred' })
        $parsed = $json | ConvertFrom-Json
        Assert-Equal $parsed.output '[31mred' 'serialized sanitized output is not parseable'
    }

    Invoke-TestCase 'missing registry value is safe under StrictMode' {
        $existingFunction = Get-Command Get-ItemProperty -CommandType Function -ErrorAction SilentlyContinue | Select-Object -First 1
        try {
            function Get-ItemProperty {
                param([string]$Path, [string]$Name, [string]$ErrorAction)
                return [pscustomobject]@{ Existing = 'value' }
            }
            Assert-Equal (Get-BootstrapRegistryValue 'HKCU:\Test' 'Missing') $null 'missing registry value did not return null'
            Assert-Equal (Get-BootstrapRegistryValue 'HKCU:\Test' 'Existing') 'value' 'existing registry value was not returned'
        } finally {
            Remove-Item Function:\Get-ItemProperty -ErrorAction SilentlyContinue
            if ($null -ne $existingFunction) {
                Set-Item Function:\Get-ItemProperty -Value $existingFunction.ScriptBlock
            }
        }
    }

    Invoke-TestCase 'font completion accepts in-memory and persisted result details' {
        $fontRoot = Join-Path $script:TestRoot 'font-live'
        New-Item -ItemType Directory -Path $fontRoot -Force | Out-Null
        $fontName = 'JetBrainsMonoNerdFont-Regular.ttf'
        [IO.File]::WriteAllText((Join-Path $fontRoot $fontName), 'font')
        $fontKey = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
        $registryBody = (Get-Command Get-BootstrapRegistryValue -CommandType Function).ScriptBlock
        $testPathCommand = Get-Command Test-Path -CommandType Function -ErrorAction SilentlyContinue | Select-Object -First 1
        $testPathBody = if ($null -ne $testPathCommand) { $testPathCommand.ScriptBlock } else { $null }
        try {
            function Get-BootstrapRegistryValue([string]$Path, [string]$Name) {
                if ($Path -eq 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts' -and $Name -eq 'JetBrainsMonoNerdFont-Regular') {
                    # Per-user fonts are registered with an absolute path; a bare
                    # filename leaves the font unloadable.
                    return (Join-Path $fontRoot 'JetBrainsMonoNerdFont-Regular.ttf')
                }
                return $null
            }
            function Test-Path {
                param([string]$LiteralPath, [string]$PathType)
                if ($LiteralPath -eq 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts') { return $true }
                if ($PathType -eq 'Leaf') { return [IO.File]::Exists($LiteralPath) }
                if ($PathType -eq 'Container') { return [IO.Directory]::Exists($LiteralPath) }
                return [IO.File]::Exists($LiteralPath) -or [IO.Directory]::Exists($LiteralPath)
            }
            $hashtableResult = [pscustomobject]@{ details = @{ directory = $fontRoot; files = @($fontName) } }
            $objectResult = [pscustomobject]@{ details = [pscustomobject]@{ directory = $fontRoot; files = @($fontName) } }
            Assert-Test (Test-BootstrapFontCompletion $null $hashtableResult) 'in-memory Hashtable font result was rejected'
            Assert-Test (Test-BootstrapFontCompletion $null $objectResult) 'persisted object font result was rejected'
        } finally {
            Set-Item Function:\Get-BootstrapRegistryValue -Value $registryBody
            Remove-Item Function:\Test-Path -ErrorAction SilentlyContinue
            if ($null -ne $testPathBody) { Set-Item Function:\Test-Path -Value $testPathBody }
        }
    }

    Invoke-TestCase 'RIME config conflict is manual and non-destructive' {
        $previousLocalAppData = $env:LOCALAPPDATA
        $localAppData = Join-Path $script:TestRoot 'rime-conflict-localappdata'
        New-Item -ItemType Directory -Path (Join-Path $localAppData 'config-rime') -Force | Out-Null
        $env:LOCALAPPDATA = $localAppData
        $configPath = Join-Path $localAppData 'config-rime\rime.json'
        Write-BootstrapJson $configPath ([ordered]@{ format = 1; root = 'C:\\Users\\tester\\AppData\\Local\\RimeAcceptance'; manager = 'config-rime' })
        $getRegistrySnapshotBody = (Get-Command Get-BootstrapRegistryValueSnapshot -CommandType Function).ScriptBlock
        try {
            function Get-BootstrapRegistryValueSnapshot([string]$Path, [string]$Name) {
                if ($Name -eq 'RimeUserDir') {
                    return [pscustomobject]@{ Exists = $true; Value = 'C:\\Users\\tester\\AppData\\Local\\RimeAcceptance\\RimeConfig' }
                }
                return [pscustomobject]@{ Exists = $false; Value = $null }
            }
            $result = Get-BootstrapRimeConfigCompatibility 'C:\\Users\\tester\\AppData\\Local\\RimeProfiles'
            Assert-Test (-not $result.compatible) 'conflicting RIME config was accepted'
            Assert-Test (@($result.details.conflicts).Count -ge 1) 'RIME conflict details were not recorded'
        } finally {
            Set-Item Function:\Get-BootstrapRegistryValueSnapshot -Value $getRegistrySnapshotBody
            $env:LOCALAPPDATA = $previousLocalAppData
        }
    }

    Invoke-TestCase 'empty RIME selector is fail-closed' {
        $previousLocalAppData = $env:LOCALAPPDATA
        $localAppData = Join-Path $script:TestRoot 'rime-empty-selector-localappdata'
        New-Item -ItemType Directory -Path (Join-Path $localAppData 'config-rime') -Force | Out-Null
        $env:LOCALAPPDATA = $localAppData
        $snapshotBody = (Get-Command Get-BootstrapRegistryValueSnapshot -CommandType Function).ScriptBlock
        try {
            function Get-BootstrapRegistryValueSnapshot([string]$Path, [string]$Name) {
                if ($Name -eq 'RimeUserDir') {
                    return [pscustomobject]@{ Exists = $true; Value = '' }
                }
                return [pscustomobject]@{ Exists = $false; Value = $null }
            }
            $result = Get-BootstrapRimeConfigCompatibility 'C:\\Users\\tester\\AppData\\Local\\RimeProfiles'
            Assert-Test (-not $result.compatible) 'empty RIME selector was accepted'
            Assert-Test (@($result.details.conflicts | Where-Object { $_ -match 'empty' }).Count -eq 1) 'empty selector conflict was not recorded'
        } finally {
            Set-Item Function:\Get-BootstrapRegistryValueSnapshot -Value $snapshotBody
            $env:LOCALAPPDATA = $previousLocalAppData
        }
    }

    Invoke-TestCase 'Verify operation records finishedAt without completing state' {
        $context = New-TestContext 'verify-finished-at'
        $context.Operation = 'Verify'
        $context.State.phase = 'initialized'
        Save-BootstrapContext $context
        Assert-Test (-not [string]::IsNullOrWhiteSpace([string]$context.State.finishedAt)) 'Verify did not record state finishedAt'
        Assert-Test (-not [string]::IsNullOrWhiteSpace([string]$context.Report.finishedAt)) 'Verify did not record report finishedAt'
        Assert-Equal $context.State.phase 'initialized' 'Verify changed state phase'
    }

    Invoke-TestCase 'cleanup root boundary distinguishes sibling paths' {
        $root = Join-Path $script:TestRoot 'owned-root'
        $child = Join-Path $root 'child.txt'
        $sibling = Join-Path $script:TestRoot 'owned-root-other.txt'
        Assert-Test (Test-BootstrapPathWithinRoot $child $root) 'child path rejected inside root'
        Assert-Test (-not (Test-BootstrapPathWithinRoot $sibling $root)) 'sibling path accepted inside root'
    }

    Invoke-TestCase 'empty existing profile is backed up and restored on component failure' {
        $context = New-TestContext 'empty-profile'
        $profile = Join-Path $context.StateRoot 'profile.ps1'
        [IO.File]::WriteAllText($profile, '')
        $context | Add-Member -NotePropertyName ActiveComponent -NotePropertyValue 'PowerShell profiles' -Force
        $update = Update-BootstrapManagedBlock $context $profile '# managed content'
        Assert-Equal $update.status 'completed' 'profile update failed'
        $entry = @($context.State.managedFiles | Select-Object -First 1)[0]
        Assert-Test (Test-Path -LiteralPath $entry.backup -PathType Leaf) 'empty profile backup missing'
        Assert-Equal ([IO.FileInfo]$entry.backup).Length 0 'empty profile backup is not empty'
        Add-BootstrapResult $context 'PowerShell profiles' 'core' 'failed_uncleaned' 'simulated failure' $null | Out-Null
        Invoke-BootstrapCleanup $context | Out-Null
        Assert-Test (Test-Path -LiteralPath $profile -PathType Leaf) 'profile was not restored'
        Assert-Equal ([IO.File]::ReadAllText($profile)) '' 'empty profile content was not restored'
    }

    Invoke-TestCase 'changed managed profile is preserved during cleanup' {
        $context = New-TestContext 'changed-profile'
        $profile = Join-Path $context.StateRoot 'profile.ps1'
        [IO.File]::WriteAllText($profile, "user content`r`n")
        $context | Add-Member -NotePropertyName ActiveComponent -NotePropertyValue 'PowerShell profiles' -Force
        Update-BootstrapManagedBlock $context $profile '# managed content' | Out-Null
        [IO.File]::WriteAllText($profile, "user changed content`r`n")
        Add-BootstrapResult $context 'PowerShell profiles' 'core' 'failed_uncleaned' 'simulated failure' $null | Out-Null
        Invoke-BootstrapCleanup $context | Out-Null
        Assert-Equal ([IO.File]::ReadAllText($profile) -replace "`r`n", "`n") "user changed content`n" 'user-modified profile was overwritten'
    }

    Invoke-TestCase 'new owned profile is removed only after fingerprint match' {
        $context = New-TestContext 'created-profile'
        $profile = Join-Path $context.StateRoot 'new-profile.ps1'
        $context | Add-Member -NotePropertyName ActiveComponent -NotePropertyValue 'PowerShell profiles' -Force
        Update-BootstrapManagedBlock $context $profile '# managed content' | Out-Null
        Assert-Test (Test-Path -LiteralPath $profile -PathType Leaf) 'new profile was not created'
        Add-BootstrapResult $context 'PowerShell profiles' 'core' 'failed_uncleaned' 'simulated failure' $null | Out-Null
        Invoke-BootstrapCleanup $context | Out-Null
        Assert-Test (-not (Test-Path -LiteralPath $profile -PathType Leaf)) 'owned profile was not removed'
    }

    Invoke-TestCase 'managed profile cleanup never falls back to unrelated backup' {
        $context = New-TestContext 'managed-backup-linkage'
        $profile = Join-Path $context.StateRoot 'profile.ps1'
        [IO.File]::WriteAllText($profile, "original`r`n")
        $context | Add-Member -NotePropertyName ActiveComponent -NotePropertyValue 'PowerShell profiles' -Force
        Update-BootstrapManagedBlock $context $profile '# managed content' | Out-Null
        $managed = @($context.State.managedFiles | Select-Object -Last 1)[0]
        $fallback = Join-Path $context.BackupRoot 'unrelated-fallback.bak'
        [IO.File]::WriteAllText($fallback, "stale fallback`r`n")
        $context.State.backups = @($context.State.backups) + [pscustomobject]@{
            source = [IO.Path]::GetFullPath($profile)
            backup = [IO.Path]::GetFullPath($fallback)
            sha256 = Get-BootstrapFileSha256 $fallback
            kind = 'unrelated'
            usedBy = @('other component')
        }
        Remove-Item -LiteralPath $managed.backup -Force
        Remove-Item -LiteralPath $profile -Force
        Add-BootstrapResult $context 'PowerShell profiles' 'core' 'failed_uncleaned' 'simulated failure' $null | Out-Null
        Add-BootstrapResult $context 'other component' 'core' 'failed_uncleaned' 'simulated failure' $null | Out-Null
        Invoke-BootstrapCleanup $context | Out-Null
        Assert-Test (-not (Test-Path -LiteralPath $profile -PathType Leaf)) 'unrelated backup restored over managed cleanup refusal'
    }

    Invoke-TestCase 'successful component is excluded from failed cleanup' {
        $context = New-TestContext 'successful-profile'
        $profile = Join-Path $context.StateRoot 'profile.ps1'
        $context | Add-Member -NotePropertyName ActiveComponent -NotePropertyValue 'PowerShell profiles' -Force
        Update-BootstrapManagedBlock $context $profile '# managed content' | Out-Null
        Add-BootstrapResult $context 'PowerShell profiles' 'core' 'completed' 'ok' $null | Out-Null
        Invoke-BootstrapCleanup $context | Out-Null
        Assert-Test (Test-Path -LiteralPath $profile -PathType Leaf) 'successful component was cleaned'
    }

    Invoke-TestCase 'latest result recomputes state classifications' {
        $context = New-TestContext 'result-state'
        Add-BootstrapResult $context 'component' 'core' 'completed' 'first' $null | Out-Null
        Add-BootstrapResult $context 'component' 'core' 'failed_uncleaned' 'second' $null | Out-Null
        Assert-Test ($context.State.completedComponents -notcontains 'component') 'stale completed state remained after failure'
        Assert-Test ($context.State.failedComponents -contains 'component') 'failed state missing'
        Add-BootstrapResult $context 'component' 'core' 'completed' 'third' $null | Out-Null
        Assert-Test ($context.State.completedComponents -contains 'component') 'latest completed state missing'
        Assert-Test ($context.State.failedComponents -notcontains 'component') 'stale failed state remained after completion'
    }

    Invoke-TestCase 'resume arguments preserve execution options' {
        $context = New-TestContext 'resume-options'
        $context.State.executionOptions = [ordered]@{ skipRime = $true; noOptional = $true; noNetworkCheck = $true }
        $arguments = Get-BootstrapResumeArguments $context 'C:\repo\windows-bootstrap\install.ps1'
        Assert-Test ($arguments -match '(?i)-Resume') 'resume switch missing'
        Assert-Test ($arguments -match '(?i)-SkipRime') 'SkipRime option missing'
        Assert-Test ($arguments -match '(?i)-NoOptional') 'NoOptional option missing'
        Assert-Test ($arguments -match '(?i)-NoNetworkCheck') 'NoNetworkCheck option missing'
    }

    Invoke-TestCase 'UAC child and Extension resume only carry protected plan provenance' {
        $approval = (('a' * 64) -join '')
        $bound = @{
            Profile = 'Extension'
            ExtensionManifest = @('C:\users\owner\tools.json')
            PlanOnly = [System.Management.Automation.SwitchParameter]::new($true)
            BootstrapPackagePlanPath = 'C:\attacker\plan.json'
            ApprovePlan = 'b' * 64
            StateRoot = 'C:\state'
        }
        $child = Get-BootstrapElevatedChildParameters $bound 'C:\Users\owner\AppData\Local\WindowsBootstrap\UserPhase\0123456789abcdef0123456789abcdef\package-plan.json' $approval
        Assert-Test (-not $child.ContainsKey('ExtensionManifest')) 'UAC child retained raw ExtensionManifest'
        Assert-Test (-not $child.ContainsKey('PlanOnly')) 'UAC child retained PlanOnly'
        Assert-Equal ([string]$child.BootstrapPackagePlanPath) 'C:\Users\owner\AppData\Local\WindowsBootstrap\UserPhase\0123456789abcdef0123456789abcdef\package-plan.json' 'UAC child snapshot path was not replaced'
        Assert-Equal ([string]$child.ApprovePlan) $approval 'UAC child approval was not replaced'

        $context = New-TestContext 'extension-resume-options'
        $context.State.profile = 'Extension'
        $context.State.packagePlan = [ordered]@{
            hash = $approval
            snapshotPath = 'C:\Users\owner\AppData\Local\WindowsBootstrap\UserPhase\0123456789abcdef0123456789abcdef\package-plan.json'
        }
        $context.State.executionOptions = [ordered]@{
            bootstrapPackagePlanPath = 'C:\attacker\plan.json'
            approvedPlan = (('b' * 64) -join '')
        }
        $arguments = Get-BootstrapResumeArguments $context 'C:\repo\windows-bootstrap\install.ps1'
        Assert-Test ($arguments -match [regex]::Escape($context.State.packagePlan.snapshotPath)) 'Resume did not use state snapshot path'
        Assert-Test ($arguments -match $approval) 'Resume did not use state approval hash'
        Assert-Test ($arguments -notmatch 'C:\\attacker\\plan\.json') 'Resume used mutable executionOptions snapshot path'
        Assert-Test (Test-Throws { Get-BootstrapExtensionResumePlanReference $context.State 'C:\other\plan.json' $approval | Out-Null }) 'Resume accepted substituted snapshot path'
        Assert-Test (Test-Throws { Get-BootstrapExtensionResumePlanReference $context.State $context.State.packagePlan.snapshotPath (('b' * 64) -join '') | Out-Null }) 'Resume accepted substituted approval hash'
    }

    Invoke-TestCase 'persisted Extension state rejects missing or substituted provenance' {
        $approval = (('e' * 64) -join '')
        $state = New-BootstrapState 'C:\state' '0123456789abcdef0123456789abcdef' 'Extension' $false
        $state.packagePlan = [ordered]@{
            hash = $approval
            snapshotPath = 'C:\Users\owner\AppData\Local\WindowsBootstrap\UserPhase\0123456789abcdef0123456789abcdef\package-plan.json'
        }
        $reference = Get-BootstrapExtensionResumePlanReference $state
        Assert-Equal ([string]$reference.approvePlan) $approval 'persisted Extension approval hash changed'
        Assert-Test (Test-Throws { Get-BootstrapExtensionResumePlanReference $state 'C:\other\package-plan.json' '' | Out-Null }) 'persisted Extension state accepted a substituted path'
        $state.packagePlan = [ordered]@{ hash = $approval }
        Assert-Test (Test-Throws { Get-BootstrapExtensionResumePlanReference $state | Out-Null }) 'persisted Extension state accepted a missing snapshot path'
        $state.packagePlan = [ordered]@{
            hash = 'not-a-sha256'
            snapshotPath = 'C:\Users\owner\AppData\Local\WindowsBootstrap\UserPhase\0123456789abcdef0123456789abcdef\package-plan.json'
        }
        Assert-Test (Test-Throws { Get-BootstrapExtensionResumePlanReference $state | Out-Null }) 'persisted Extension state accepted an invalid approval hash'
    }

    Invoke-TestCase 'dry-run context writes no state or lock files' {
        $root = Join-Path $script:TestRoot 'dry-run'
        $context = New-BootstrapContext $root 'Core' $true 'Run' $script:RepoRoot
        Save-BootstrapContext $context
        Assert-Test (-not (Test-Path -LiteralPath $root)) 'dry-run created state root'
        Assert-Test ($context.Report.dryRun) 'dry-run report flag missing'
    }

    Invoke-TestCase 'fresh Verify context can persist diagnostic state' {
        $root = Join-Path $script:TestRoot 'fresh-verify'
        $context = New-BootstrapContext $root 'Core' $false 'Verify' $script:RepoRoot
        $context.Report.host = [pscustomobject]@{ diagnostic = $true }
        Add-BootstrapResult $context 'diagnostic' 'core' 'manual_required' 'verification-only test' $null | Out-Null
        Save-BootstrapContext $context
        Assert-Test (Test-Path -LiteralPath $context.StatePath -PathType Leaf) 'fresh Verify state was not persisted'
        Assert-Test (Test-Path -LiteralPath $context.ReportPath -PathType Leaf) 'fresh Verify report was not persisted'
        Assert-Equal ([string](Read-BootstrapJson $context.StatePath).phase) 'initialized' 'fresh Verify changed installation phase'
    }

    Invoke-TestCase 'Smart App Control detection maps documented registry states' {
        $state = Get-BootstrapSmartAppControlState
        Assert-Test ($state.PSObject.Properties['state'] -and $state.PSObject.Properties['value']) 'SAC state shape is incomplete'
        Assert-Test ($state.state -in @('off', 'enforced', 'evaluation', 'unknown')) "unexpected SAC state: $($state.state)"
        $scriptText = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\lib\Bootstrap.Core.ps1'))
        Assert-Test ($scriptText -match 'VerifiedAndReputablePolicyState') 'SAC registry value is not read'
        Assert-Test ($scriptText -match "1 \{ 'enforced' \}" -and $scriptText -match "2 \{ 'evaluation' \}") 'SAC value mapping is incomplete'
        Assert-Test ($scriptText -match 'CiTool\.exe') 'SAC policy refresh does not use CiTool'
    }

    Invoke-TestCase 'Smart App Control is only changed on explicit opt-in' {
        $scriptText = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\install.ps1'))
        Assert-Test ($scriptText -match '\$DisableSmartAppControl') 'opt-in switch is missing'
        $optIn = $scriptText.IndexOf('if ($DisableSmartAppControl)')
        $guard = $scriptText.IndexOf("`$smartAppControl.state -in @('enforced', 'evaluation')")
        Assert-Test ($optIn -ge 0 -and $guard -ge 0 -and $optIn -gt $guard) 'opt-in must be nested inside the enforced/evaluation guard'
        $core = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\lib\Bootstrap.Core.ps1'))
        Assert-Test ($core -match 'previousValue') 'previous SAC value is not recorded for the report'
        Assert-Test ($core -match "state -eq 'off'") 'already-off hosts must short-circuit'
    }

    Invoke-TestCase 'InputTip configuration rewrites only managed INI keys' {
        $dir = Join-Path $script:TestRoot 'inputtip-ini'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $ini = Join-Path $dir 'config.ini'
        [IO.File]::WriteAllText($ini, "[Settings]`r`nversion-exe=`"3.6.12`"`r`nlanguage=`"zh-CN`"`r`ncursorActive=`"0`"`r`n")
        Set-BootstrapInputTipIniValue $ini 'cursorActive' '1'
        $text = [IO.File]::ReadAllText($ini)
        Assert-Test ($text -match 'cursorActive="1"') 'cursorActive was not enabled'
        Assert-Test ($text -match 'language="zh-CN"') 'unrelated setting was dropped'
        Assert-Test ($text -match 'version-exe="3.6.12"') 'version key was dropped'
        Set-BootstrapInputTipIniValue $ini 'launchAtStartup' '2'
        $text = [IO.File]::ReadAllText($ini)
        Assert-Test ($text -match 'launchAtStartup="2"') 'missing key was not inserted'
        Assert-Test (([regex]::Matches($text, 'cursorActive=')).Count -eq 1) 'key was duplicated'
        $section = $text.IndexOf('[Settings]')
        $startup = $text.IndexOf('launchAtStartup=')
        Assert-Test ($startup -gt $section) 'inserted key landed outside [Settings]'
    }

    Invoke-TestCase 'InputTip startup clears a stale unpacked updater' {
        $core = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\lib\Bootstrap.Core.ps1'))
        Assert-Test ($core -match 'abgox\.InputTip\.updater\.exe') 'stale updater path is not handled'
        Assert-Test ($core -match 'updaterCleared') 'stale updater cleanup is not reported'
        $cleanup = $core.IndexOf('updaterCleared = $stale')
        $launch = $core.IndexOf('Start-Process -FilePath $exe')
        Assert-Test ($cleanup -ge 0 -and $launch -gt $cleanup) 'updater cleanup must run before the process is started'
        # A FileInstall failure exits almost immediately, so survival must be
        # sampled over a window rather than checked once.
        Assert-Test ($core -match 'for \(\$attempt = 0; \$attempt -lt 8') 'process survival is not sampled over a window'
    }

    Invoke-TestCase 'InputTip manifest declares cursor and startup intent' {
        $items = @(Get-BootstrapManifestItems (Join-Path $script:RepoRoot 'windows-bootstrap\packages') @('optional.json'))
        $inputTip = @($items | Where-Object { [string](Get-BootstrapObjectProperty $_ 'wingetId') -eq 'abgox.InputTip' })[0]
        $config = Get-BootstrapObjectProperty $inputTip 'inputTipConfig'
        Assert-Test ($null -ne $config) 'InputTip manifest has no configuration intent'
        Assert-Test ([bool](Get-BootstrapObjectProperty $config 'cursorActive')) 'cursor styles are not requested'
        Assert-Equal ([string](Get-BootstrapObjectProperty $config 'launchAtStartup')) 'startup-folder' 'startup mode changed'
    }

    Invoke-TestCase 'virtualization detection trusts a running hypervisor' {
        # VirtualizationFirmwareEnabled flips to False once Hyper-V/VBS owns the
        # CPU, so treating it alone as "enable VT-x in BIOS" rejects hosts where
        # WSL already works. The check must consult HypervisorPresent and fall
        # back to dism.exe when the DISM PowerShell module is broken.
        $core = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\lib\Bootstrap.Core.ps1'))
        Assert-Test ($core -match 'HypervisorPresent') 'hypervisor presence is not consulted'
        Assert-Test ($core -match 'if \(\$hypervisor\) \{ \$firmware = \$true \}') 'hypervisor does not override the firmware flag'
        Assert-Test ($core -match 'dism\.exe') 'no fallback for a broken Get-WindowsOptionalFeature'
        Assert-Test ($core -match 'VirtualMachinePlatform\\s\*\\\|') 'dism fallback does not parse the feature row'
        $support = Test-BootstrapVirtualizationSupport
        Assert-Test ($support.PSObject.Properties['ready'] -and $support.PSObject.Properties['firmwareVirtualization']) 'virtualization result shape is incomplete'
        if ([bool](Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).HypervisorPresent) {
            Assert-Test ([bool]$support.firmwareVirtualization) 'hypervisor host reported firmware virtualization as unavailable'
            Assert-Test ($null -eq (Get-BootstrapWslBlockerMessage $support)) 'working hypervisor host was reported as blocked'
        }
    }

    Invoke-TestCase 'RIME installs ice, mint and moqi and omits -Profiles' {
        $core = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\lib\Bootstrap.Core.ps1'))
        # `pwsh -File` binds only the first token of a multi-value parameter, and
        # a comma-joined value fails the installer's ValidateSet, so the provider
        # must rely on the script default (all three profiles).
        Assert-Test ($core -notmatch "-Profiles','mint'") 'provider still hardcodes a single profile'
        Assert-Test ($core -match "windows\\install\.ps1") 'RIME installer path changed'
        $install = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows\install.ps1'))
        Assert-Test ($install -match "\[string\[\]\]\`$Profiles = @\('ice', 'mint', 'moqi'\)") 'installer default is not all three profiles'
        $items = @(Get-BootstrapManifestItems (Join-Path $script:RepoRoot 'windows-bootstrap\packages') @('core.json'))
        $rime = @($items | Where-Object { $_.mode -eq 'rime' })[0]
        Assert-Test (-not (@($rime.silentInstallArgs) -contains '-Profiles')) 'manifest must not pass a multi-value -Profiles'
        Assert-Equal ([string]$rime.verification.expected) 'ice, mint and moqi completed (installer default), selector and RimeUserDir verified' 'verification expectation changed'
    }

    Invoke-TestCase 'execution policy repair uses CurrentUser scope only' {
        $core = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\lib\Bootstrap.Core.ps1'))
        Assert-Test ($core -match "Microsoft\.PowerShell_7") 'PowerShell 7 policy key is not handled'
        Assert-Test ($core -match "Value 'RemoteSigned'") 'RemoteSigned is not written'
        Assert-Test ($core -notmatch "Set-ItemProperty[^\r\n]*Property 'ExecutionPolicy'[^\r\n]*Machine") 'installer must not write a machine policy'
        Assert-Test ($core -match 'MachinePolicy|UserPolicy') 'GPO scopes are not documented as untouched'
        Assert-Test (Test-BootstrapExecutionPolicyPermissive (Get-BootstrapPowerShellPolicyRegistryPath '5.1')) 'current policy does not read back as permissive'
    }

    Invoke-TestCase 'PowerShell profile block never fails on optional cosmetics' {
        $template = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\config\powershell\profile.ps1'))
        Assert-Test ($template -match 'ContainsKey\(''PredictionSource''\)') 'PredictionSource is not feature-detected'
        Assert-Test ($template -match '(?s)try \{.*Set-PSReadLineOption') 'PSReadLine calls are not guarded by try/catch'
        # Windows PowerShell 5.1 ships a PSReadLine without -PredictionSource, and
        # that binding error is not suppressible with -ErrorAction.
        $firstLine = ($template -split "`r?`n")[0]
        Assert-Equal $firstLine '#requires -Version 5.1' 'profile template must stay 5.1-compatible'
    }


    Invoke-TestCase 'Windows Terminal default profile targets PowerShell 7' {
        $core = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\lib\Bootstrap.Core.ps1'))
        Assert-Test ($core -match 'defaultProfile') 'terminal default profile is not managed'
        Assert-Test ($core -match 'pwsh\\\.exe') 'PowerShell 7 profile detection is missing'
        Assert-Test ($core -match '574e775e-4f2a-5b96-ac1e-a2962a402336') 'PowerShell 7 profile GUID fallback is missing'
        Assert-Test ($core -match 'Write-BootstrapTextAtomic') 'terminal settings are not written atomically'
        Assert-Test ($core -match 'Get-BootstrapFileSha256') 'terminal settings change is not fingerprinted'
    }

    Invoke-TestCase 'Windows Terminal font is managed without corrupting other keys' {
        $core = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\lib\Bootstrap.Core.ps1'))
        Assert-Test ($core -match 'Set-BootstrapWindowsTerminalTheme') 'terminal theme setter is missing'
        Assert-Test ($core -match 'JetBrainsMono Nerd Font Mono') 'font face is not the installed Nerd Font'
        Assert-Test ($core -match 'ConvertFrom-Json') 'resulting settings are not validated as JSON'
        Assert-Test ($core -match 'terminalFont') 'font result is not reported'
        Assert-Test ($core -match 'profiles\.list|profiles') 'profiles section is not preserved'
    }


    Invoke-TestCase 'Windows Terminal theme merges Catppuccin Mocha without dropping keys' {
        $core = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\lib\Bootstrap.Core.ps1'))
        Assert-Test ($core -match 'Set-BootstrapWindowsTerminalTheme') 'terminal theme setter is missing'
        Assert-Test ($core -match 'Catppuccin Mocha') 'purple scheme is not managed'
        Assert-Test ($core -match '#1E1E2E') 'scheme background is missing'
        Assert-Test ($core -match 'JetBrainsMono Nerd Font Mono') 'font face is not the reference config'
        Assert-Test ($core -match 'ConvertFrom-Json') 'settings are not parsed before merging'
        Assert-Test ($core -match 'already current') 'theme application is not idempotent'
        Assert-Test ($core -notmatch 'Set-BootstrapWindowsTerminalFont') 'obsolete font-only setter still exists'
    }


    Invoke-TestCase 'language snapshot matches tags inside a merged entry' {
        # Windows returns one entry whose LanguageTag is "en-US zh-Hans-CN"; a
        # ^zh match against the joined string fails, which made the input-method
        # step report "Chinese language is not present" on a Chinese host.
        $snapshot = @([pscustomobject]@{
            LanguageTag = 'en-US zh-Hans-CN'
            LanguageTags = @([string]'en-US zh-Hans-CN' -split '[\s,]+' | Where-Object { $_ })
            InputMethodTips = @('0409:00000409', '0804:{A3F4CDED-B1E9-41EE-9CA6-7B4D0DE6CB0A}{3D02CAB6-2B8E-4781-BA20-1C9267529467}')
        })
        Assert-Test (Test-BootstrapLanguageTagPresent $snapshot '(?i)^zh') 'merged Chinese tag was not detected'
        Assert-Test (Test-BootstrapLanguageTagPresent $snapshot '(?i)^en') 'merged English tag was not detected'
        Assert-Test (-not (Test-BootstrapLanguageTagPresent $snapshot '(?i)^ja')) 'absent language was reported present'
        # Entries without the pre-split helper must still work.
        $legacy = @([pscustomobject]@{ LanguageTag = 'zh-Hans-CN'; InputMethodTips = @() })
        Assert-Test (Test-BootstrapLanguageTagPresent $legacy '(?i)^zh') 'single-tag entry was not detected'
        Assert-Test (-not (Test-BootstrapLanguageTagPresent @() '(?i)^zh')) 'empty snapshot reported a match'
        # Weasel registers a GUID-keyed TIP, not the flat 0804:E0210804 form.
        $core = [IO.File]::ReadAllText((Join-Path $script:RepoRoot 'windows-bootstrap\lib\Bootstrap.Core.ps1'))
        Assert-Test ($core -match 'A3F4CDED-B1E9-41EE-9CA6-7B4D0DE6CB0A') 'Weasel GUID TIP form is not recognized'
    }

    Invoke-TestCase 'WSL blocker explains disabled virtualization' {
        $firmwareOff = Get-BootstrapWslBlockerMessage ([pscustomobject]@{ ready = $false; firmwareVirtualization = $false; virtualMachinePlatform = $true })
        Assert-Test ($firmwareOff -match 'firmware virtualization') 'firmware blocker not reported'
        Assert-Test ($firmwareOff -match 'BIOS') 'firmware blocker lacks an actionable remedy'
        $featureOff = Get-BootstrapWslBlockerMessage ([pscustomobject]@{ ready = $false; firmwareVirtualization = $true; virtualMachinePlatform = $false })
        Assert-Test ($featureOff -match 'VirtualMachinePlatform') 'feature blocker not reported'
        $both = Get-BootstrapWslBlockerMessage ([pscustomobject]@{ ready = $false; firmwareVirtualization = $false; virtualMachinePlatform = $false })
        Assert-Test ($both -match 'firmware virtualization' -and $both -match 'VirtualMachinePlatform') 'combined blocker incomplete'
        $ready = Get-BootstrapWslBlockerMessage ([pscustomobject]@{ ready = $true; firmwareVirtualization = $true; virtualMachinePlatform = $true })
        Assert-Test ($null -eq $ready) 'ready host reported as blocked'
        $unknown = Get-BootstrapWslBlockerMessage ([pscustomobject]@{ ready = $true; firmwareVirtualization = $null; virtualMachinePlatform = $null })
        Assert-Test ($null -eq $unknown) 'unknown host reported as blocked'
    }

    Invoke-TestCase 'WSL verification handles no matching distro' {
        $getCommandBody = (Get-Command Get-BootstrapCommandPath -CommandType Function).ScriptBlock
        $externalBody = (Get-Command Invoke-BootstrapExternal -CommandType Function).ScriptBlock
        try {
            function Get-BootstrapCommandPath([string]$Name) { return 'wsl.exe' }
            function Invoke-BootstrapExternal([string]$FilePath, [string[]]$Arguments) {
                $output = if (@($Arguments) -contains '--verbose') { '  NAME                   STATE           VERSION' } else { '' }
                return [pscustomobject]@{ ExitCode = 0; Output = $output }
            }
            $check = Test-BootstrapWsl
            Assert-Test (-not $check.distro) 'empty WSL list was treated as installed distro'
            Assert-Test (-not $check.version2) 'empty WSL list was treated as WSL 2'
            Assert-Equal $check.distroName $null 'empty WSL list returned a phantom distro name'
        } finally {
            Set-Item -Path Function:\Get-BootstrapCommandPath -Value $getCommandBody
            Set-Item -Path Function:\Invoke-BootstrapExternal -Value $externalBody
        }
    }

    Invoke-TestCase 'WSL verification removes redirected UTF-16 NUL padding' {
        $getCommandBody = (Get-Command Get-BootstrapCommandPath -CommandType Function).ScriptBlock
        $externalBody = (Get-Command Invoke-BootstrapExternal -CommandType Function).ScriptBlock
        try {
            function Get-BootstrapCommandPath([string]$Name) { return 'wsl.exe' }
            function Invoke-BootstrapExternal([string]$FilePath, [string[]]$Arguments) {
                $plain = if (@($Arguments) -contains '--verbose') {
                    "  NAME                   STATE           VERSION`r`n* Ubuntu-24.04           Running         2"
                } else {
                    'Ubuntu-24.04'
                }
                $output = ($plain.ToCharArray() | ForEach-Object { "$_$([char]0)" }) -join ''
                return [pscustomobject]@{ ExitCode = 0; Output = $output }
            }
            $check = Test-BootstrapWsl
            Assert-Test $check.distro 'NUL-padded WSL list did not detect Ubuntu'
            Assert-Test $check.version2 'NUL-padded WSL verbose output did not detect version 2'
            Assert-Equal $check.distroName 'Ubuntu-24.04' 'NUL-padded WSL list returned wrong distro'
        } finally {
            Set-Item -Path Function:\Get-BootstrapCommandPath -Value $getCommandBody
            Set-Item -Path Function:\Invoke-BootstrapExternal -Value $externalBody
        }
    }

    Invoke-TestCase 'stale completion record is not trusted without live check' {
        $context = New-TestContext 'stale-completion'
        $context.Report.results = @([pscustomobject]@{ name = 'PowerShell profiles'; status = 'completed'; at = [DateTime]::UtcNow.ToString('o'); details = $null })
        $item = [pscustomobject]@{ name = 'PowerShell profiles'; mode = 'powershell-profile' }
        function Test-BootstrapPowerShellProfileCompletion($IgnoredContext) { return $script:LiveCompletion }
        $context.DryRun = $true
        $script:LiveCompletion = $true
        Assert-Test (-not (Test-BootstrapComponentStillComplete $context $item)) 'dry-run performed live completion probe'
        $context.DryRun = $false
        $script:LiveCompletion = $false
        Assert-Test (-not (Test-BootstrapComponentStillComplete $context $item)) 'stale completion was trusted'
        $script:LiveCompletion = $true
        Assert-Test (Test-BootstrapComponentStillComplete $context $item) 'valid live completion was rejected'
    }

    Invoke-TestCase 'RIME completion requires report written during invocation' {
        $previousLocalAppData = $env:LOCALAPPDATA
        $localAppData = Join-Path $script:TestRoot 'rime-localappdata'
        New-Item -ItemType Directory -Path $localAppData -Force | Out-Null
        $env:LOCALAPPDATA = $localAppData
        try {
            $root = Join-Path $localAppData 'RimeProfiles'
            New-Item -ItemType Directory -Path $root -Force | Out-Null
            $reportPath = Join-Path $root 'install-report.json'
            $staleStarted = [DateTime]::UtcNow.AddMinutes(-10)
            Write-BootstrapJson $reportPath ([ordered]@{
                    format = 1
                    root = $root
                    startedAt = $staleStarted.ToString('o')
                    Results = @([ordered]@{ Profile = 'mint'; Status = 'completed' })
                })
            $staleInvocation = [DateTime]::UtcNow
            $staleWrite = (Get-Item -LiteralPath $reportPath -Force).LastWriteTimeUtc
            $staleHash = Get-BootstrapFileSha256 $reportPath
            $staleResult = [pscustomobject]@{ details = [pscustomobject]@{
                    root = $root
                    reportSha256 = $staleHash
                    invocationStartedAtUtc = $staleInvocation.ToString('o')
                    reportWriteTimeUtc = $staleWrite.ToString('o')
                    reportStartedAtUtc = $staleStarted.ToString('o')
                    fresh = $true
                } }
            Assert-Test (-not (Test-BootstrapRimeCompletion $staleResult)) 'stale RIME report was accepted as resumable'

            $freshStarted = [DateTime]::UtcNow
            Write-BootstrapJson $reportPath ([ordered]@{
                    format = 1
                    root = $root
                    startedAt = $freshStarted.ToString('o')
                    Results = @(
                        [ordered]@{ Profile = 'ice'; Status = 'completed' },
                        [ordered]@{ Profile = 'mint'; Status = 'completed' },
                        [ordered]@{ Profile = 'moqi'; Status = 'completed' }
                    )
                })
            $freshWrite = (Get-Item -LiteralPath $reportPath -Force).LastWriteTimeUtc
            $freshHash = Get-BootstrapFileSha256 $reportPath
            $freshResult = [pscustomobject]@{ details = [pscustomobject]@{
                    root = $root
                    reportSha256 = $freshHash
                    invocationStartedAtUtc = $freshStarted.ToString('o')
                    reportWriteTimeUtc = $freshWrite.ToString('o')
                    reportStartedAtUtc = $freshStarted.ToString('o')
                    fresh = $true
                } }
            Assert-Test (Test-BootstrapRimeCompletion $freshResult) 'fresh RIME report was rejected'

            # A report missing one requested scheme is an incomplete run, not a success.
            Write-BootstrapJson $reportPath ([ordered]@{
                    format = 1
                    root = $root
                    startedAt = $freshStarted.ToString('o')
                    Results = @(
                        [ordered]@{ Profile = 'ice'; Status = 'completed' },
                        [ordered]@{ Profile = 'mint'; Status = 'completed' }
                    )
                })
            $partialHash = Get-BootstrapFileSha256 $reportPath
            $partialResult = [pscustomobject]@{ details = [pscustomobject]@{
                    root = $root
                    reportSha256 = $partialHash
                    invocationStartedAtUtc = $freshStarted.ToString('o')
                    reportWriteTimeUtc = (Get-Item -LiteralPath $reportPath -Force).LastWriteTimeUtc.ToString('o')
                    reportStartedAtUtc = $freshStarted.ToString('o')
                    fresh = $true
                } }
            Assert-Test (-not (Test-BootstrapRimeCompletion $partialResult)) 'report with a missing scheme was accepted'
        } finally {
            $env:LOCALAPPDATA = $previousLocalAppData
        }
    }

    Invoke-TestCase 'root bootstrap.ps1 forwards arguments and exit code on Windows' {
        $fakeRoot = Join-Path $script:TestRoot 'root-bootstrap-ps1'
        $windowsBootstrap = Join-Path $fakeRoot 'windows-bootstrap'
        New-Item -ItemType Directory -Path $windowsBootstrap -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:RepoRoot 'bootstrap.ps1') -Destination (Join-Path $fakeRoot 'bootstrap.ps1')
        $outPath = Join-Path $fakeRoot 'captured.txt'
        Set-Content -LiteralPath (Join-Path $windowsBootstrap 'install.ps1') -Encoding ASCII -Value @'
param([string]$Profile, [switch]$DryRun, [Parameter(ValueFromRemainingArguments = $true)][string[]]$Rest)
$text = 'Profile=' + $Profile + '|DryRun=' + $DryRun + '|Rest=' + ($Rest -join ',')
Set-Content -LiteralPath $env:FAKE_ROOT_BOOTSTRAP_OUT -Value $text
exit [int]$env:FAKE_ROOT_BOOTSTRAP_EXIT
'@
        $hostExe = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
        $env:FAKE_ROOT_BOOTSTRAP_OUT = $outPath
        $env:FAKE_ROOT_BOOTSTRAP_EXIT = '7'
        try {
            & $hostExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $fakeRoot 'bootstrap.ps1') -Profile Core -DryRun 'extra value' | Out-Null
            $code = $LASTEXITCODE
        } finally {
            Remove-Item -Path Env:FAKE_ROOT_BOOTSTRAP_OUT -ErrorAction SilentlyContinue
            Remove-Item -Path Env:FAKE_ROOT_BOOTSTRAP_EXIT -ErrorAction SilentlyContinue
        }
        Assert-Equal $code 7 'bootstrap.ps1 did not propagate the child exit code'
        $captured = (Get-Content -LiteralPath $outPath -Raw).Trim()
        Assert-Equal $captured 'Profile=Core|DryRun=True|Rest=extra value' 'bootstrap.ps1 did not forward arguments'
    }

    Invoke-TestCase 'root bootstrap.cmd forwards arguments and exit code' {
        $fakeRoot = Join-Path $script:TestRoot 'root-bootstrap-cmd'
        $windowsBootstrap = Join-Path $fakeRoot 'windows-bootstrap'
        New-Item -ItemType Directory -Path $windowsBootstrap -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:RepoRoot 'bootstrap.cmd') -Destination (Join-Path $fakeRoot 'bootstrap.cmd')
        $outPath = Join-Path $fakeRoot 'captured.txt'
        Set-Content -LiteralPath (Join-Path $windowsBootstrap 'install.ps1') -Encoding ASCII -Value @'
param([string]$Profile, [switch]$DryRun, [Parameter(ValueFromRemainingArguments = $true)][string[]]$Rest)
$text = 'Profile=' + $Profile + '|DryRun=' + $DryRun + '|Rest=' + ($Rest -join ',')
Set-Content -LiteralPath $env:FAKE_ROOT_BOOTSTRAP_OUT -Value $text
exit [int]$env:FAKE_ROOT_BOOTSTRAP_EXIT
'@
        $env:FAKE_ROOT_BOOTSTRAP_OUT = $outPath
        $env:FAKE_ROOT_BOOTSTRAP_EXIT = '5'
        try {
            & (Join-Path $fakeRoot 'bootstrap.cmd') -Profile Core -DryRun | Out-Null
            $code = $LASTEXITCODE
        } finally {
            Remove-Item -Path Env:FAKE_ROOT_BOOTSTRAP_OUT -ErrorAction SilentlyContinue
            Remove-Item -Path Env:FAKE_ROOT_BOOTSTRAP_EXIT -ErrorAction SilentlyContinue
        }
        Assert-Equal $code 5 'bootstrap.cmd did not propagate the child exit code'
        $captured = (Get-Content -LiteralPath $outPath -Raw).Trim()
        Assert-Equal $captured 'Profile=Core|DryRun=True|Rest=' 'bootstrap.cmd did not forward arguments'
    }

    Write-Host "Tests: $script:Passed passed, $script:Failed failed"
    if ($script:Failed -gt 0) { exit 1 }
    exit 0
} finally {
    if (Test-Path -LiteralPath $script:TestRoot) {
        Remove-Item -LiteralPath $script:TestRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
