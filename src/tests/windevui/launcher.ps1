<#
.SYNOPSIS
  Windows-only launcher regression test. Run with both powershell.exe and pwsh.exe:
  .\src\tests\windevui\launcher.ps1

  Exercises the real launch functions without downloading WPF or running setup.
#>
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$sourceDir = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) 'windows-dev-config'
$windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$testDir = Join-Path $env:TEMP ('windevui-launch-test-' + [guid]::NewGuid().ToString('N'))
$originalModulePath = $env:PSModulePath

try {
    $null = New-Item -ItemType Directory -Path $testDir
    $probePath = Join-Path $testDir 'probe.ps1'
    $resultPath = Join-Path $testDir 'result.txt'
    $probe = @'
param([string] $ResultPath)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop') { throw 'Expected Windows PowerShell.' }
$hash = Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256
[IO.File]::WriteAllLines($ResultPath, [string[]]@($hash.Hash, $env:PSModulePath))
'@
    [IO.File]::WriteAllText($probePath, $probe)
    # A unique sentinel proves that the child does not inherit the Core module path.
    $env:PSModulePath = "$testDir;$originalModulePath"
    $expectedParentPath = $env:PSModulePath

    foreach ($case in @(
        @{ File = 'setup-gui.ps1'; Resolver = 'Get-RealPwshExe' }
        @{ File = 'installer-ui.ps1'; Resolver = 'Get-RealPwshPath' }
    )) {
        $tokens = $null
        $parseErrors = $null
        $source = Join-Path $sourceDir $case.File
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($source, [ref]$tokens, [ref]$parseErrors)
        if ($parseErrors.Count -gt 0) { throw "Parse errors in $source : $parseErrors" }

        # Load just the real process helpers; never execute the installer itself.
        foreach ($name in @($case.Resolver, 'Start-WindevuiPowerShell')) {
            $definition = $ast.Find({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
            }, $true)
            if (-not $definition) { throw "Missing $name in $source" }
            . ([scriptblock]::Create($definition.Extent.Text))
        }

        if ($PSVersionTable.PSEdition -eq 'Core') {
            $currentExe = Join-Path $PSHOME 'pwsh.exe'
            if (Test-Path -LiteralPath $currentExe -PathType Leaf) {
                if ((& $case.Resolver) -ne $currentExe) {
                    throw "$($case.File) did not reuse the active PowerShell 7 installation."
                }
            }
        }

        Remove-Item -LiteralPath $resultPath -Force -ErrorAction SilentlyContinue
        $arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" -ResultPath "{1}"' -f $probePath, $resultPath
        $proc = Start-WindevuiPowerShell -FilePath $windowsPowerShell -ArgumentList $arguments -WorkingDirectory $testDir -PassThru
        try {
            $null = $proc.Handle
            if (-not $proc.WaitForExit(30000)) {
                $proc.Kill()
                throw "Windows PowerShell probe timed out for $($case.File)."
            }
            if ($proc.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $resultPath)) {
                throw "Windows PowerShell failed to run Get-FileHash for $($case.File)."
            }
        } finally {
            $proc.Dispose()
        }
        $output = [IO.File]::ReadAllLines($resultPath)
        if ($output[0] -notmatch '^[0-9A-Fa-f]{64}$') { throw 'Invalid SHA-256 result.' }
        $inheritedSentinel = ($output[1] -split ';') -contains $testDir
        if ($PSVersionTable.PSEdition -eq 'Core' -and $inheritedSentinel) {
            throw "$($case.File) leaked Core PSModulePath into Windows PowerShell."
        }
        if ($PSVersionTable.PSEdition -eq 'Desktop' -and -not $inheritedSentinel) {
            throw "$($case.File) unexpectedly reset an existing Desktop PSModulePath."
        }
        if ($env:PSModulePath -cne $expectedParentPath) {
            throw "$($case.File) changed the parent PSModulePath."
        }

        # The parent's module path must also survive a synchronous launch failure.
        $failed = $false
        try {
            Start-WindevuiPowerShell -FilePath (Join-Path $testDir 'missing\powershell.exe') -ArgumentList '-NoProfile' -WorkingDirectory $testDir
        } catch {
            $failed = $true
        }
        if (-not $failed -or $env:PSModulePath -cne $expectedParentPath) {
            throw "$($case.File) did not restore the parent environment on launch failure."
        }
        Write-Host "PASS: $($case.File)" -ForegroundColor Green
    }
} finally {
    $env:PSModulePath = $originalModulePath
    Remove-Item -LiteralPath $testDir -Recurse -Force -ErrorAction SilentlyContinue
}
