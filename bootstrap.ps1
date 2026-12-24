#requires -Version 5.1
# Root entry point: detect the current OS and dispatch to the matching installer.

$ErrorActionPreference = 'Stop'

$isWindowsPlatform = $true
$isMacPlatform = $false
$isLinuxPlatform = $false
if ($PSVersionTable.PSEdition -eq 'Core') {
    $isWindowsPlatform = [bool]$IsWindows
    $isMacPlatform = [bool]$IsMacOS
    $isLinuxPlatform = [bool]$IsLinux
}

if ($isWindowsPlatform) {
    $target = Join-Path $PSScriptRoot 'windows-bootstrap\install.ps1'
    if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
        [Console]::Error.WriteLine("Missing Windows bootstrap script: $target")
        exit 2
    }
    $hostName = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }
    $hostExe = Join-Path $PSHOME $hostName
    if (-not (Test-Path -LiteralPath $hostExe -PathType Leaf)) {
        [Console]::Error.WriteLine("PowerShell host not found: $hostExe")
        exit 127
    }
    & $hostExe -NoProfile -ExecutionPolicy Bypass -File $target @args
    exit $LASTEXITCODE
}

if ($isMacPlatform -or $isLinuxPlatform) {
    $target = if ($isMacPlatform) {
        Join-Path $PSScriptRoot 'install.sh'
    } else {
        Join-Path (Join-Path $PSScriptRoot 'linux') 'install.sh'
    }
    if (-not (Test-Path -LiteralPath $target -PathType Leaf)) {
        [Console]::Error.WriteLine("Missing installer script: $target")
        exit 2
    }
    $bash = Get-Command bash -ErrorAction SilentlyContinue
    if ($null -eq $bash) {
        [Console]::Error.WriteLine('bash is required to run the Unix installer.')
        exit 127
    }
    & $bash.Source $target @args
    exit $LASTEXITCODE
}

[Console]::Error.WriteLine('Unsupported platform for bootstrap.ps1.')
exit 2
