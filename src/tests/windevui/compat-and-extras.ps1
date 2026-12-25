<#
.SYNOPSIS
  Regression tests for windevui.conf host compatibility rules, custom workload filtering,
  and custom-extras WinGet install/upgrade + 0x8A15007D unelevated fallback.

.DESCRIPTION
  Runs without modifying the machine or launching WPF. Compatible with both
  Windows PowerShell 5.1 and PowerShell 7+.
#>

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot     = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$wdcDir       = Join-Path $repoRoot 'src\windows-dev-config'
$stepsDir     = Join-Path $wdcDir 'steps'
$customScript = Join-Path $wdcDir 'workloads\custom.ps1'

. (Join-Path $stepsDir '_retry.ps1')
. (Join-Path $stepsDir '_step-runner.ps1')
. (Join-Path $stepsDir '_winget.ps1')
. (Join-Path $stepsDir '_windevui-compat.ps1')
. (Join-Path $stepsDir 'custom-extras.ps1')

$passed = 0
$failed = 0

function Assert {
    param([bool] $Condition, [string] $Message)
    if (-not $Condition) { throw $Message }
}

function Expect-Failure {
    param([scriptblock] $Action)
    try {
        & $Action
    } catch {
        return $_
    }
    throw 'Expected an error, but the operation succeeded.'
}

function Check {
    param([string] $Name, [scriptblock] $Action)
    try {
        & $Action
        Write-Host "PASS  $Name" -ForegroundColor Green
        $script:passed++
    } catch {
        Write-Host "FAIL  ${Name}: $($_.Exception.Message)" -ForegroundColor Red
        $script:failed++
    }
}

# ---------------------------------------------------------------------------
# 1. Host compatibility matrix tests
# ---------------------------------------------------------------------------
Check 'Windows 11 22H2 (22621 x64) marks Sudo and Foundry incompatible' {
    $ctx = Get-WindevuiHostContext -OSBuild 22621 -Architecture 'AMD64' -IsClient $true
    Assert (-not (Get-WindevuiItemCompatibility -Category 'SystemTweaks' -Id 'Sudo' -HostContext $ctx).Compatible) 'Sudo must require 24H2.'
    Assert (-not (Get-WindevuiItemCompatibility -Category 'AiScenarios' -Id 'foundry' -HostContext $ctx).Compatible) 'Foundry must require 24H2.'
    Assert (-not (Get-WindevuiItemCompatibility -Category 'AiRuntime' -Id 'Foundry' -HostContext $ctx).Compatible) 'Foundry runtime must require 24H2.'
    Assert (Get-WindevuiItemCompatibility -Category 'SystemTweaks' -Id 'LongPaths' -HostContext $ctx).Compatible 'LongPaths must be compatible.'
    Assert (Get-WindevuiItemCompatibility -Category 'ExplorerExtras' -Id 'ClassicContextMenu' -HostContext $ctx).Compatible 'ClassicContextMenu must be compatible on Win11 22H2.'
    Assert (Get-WindevuiItemCompatibility -Category 'WorkloadCard' -Id 'wl_winui' -HostContext $ctx).Compatible 'WinUI card must be compatible on Win11 22H2.'
}

Check 'Windows 11 24H2 (26100 x64) allows Sudo, Foundry, ROCm, and Intel AI' {
    $ctx = Get-WindevuiHostContext -OSBuild 26100 -Architecture 'AMD64' -IsClient $true
    Assert (Get-WindevuiItemCompatibility -Category 'SystemTweaks' -Id 'Sudo' -HostContext $ctx).Compatible 'Sudo must be compatible on 24H2.'
    Assert (Get-WindevuiItemCompatibility -Category 'AiScenarios' -Id 'foundry' -HostContext $ctx).Compatible 'Foundry must be compatible on 24H2.'
    Assert (Get-WindevuiItemCompatibility -Category 'AiScenarios' -Id 'rocm' -HostContext $ctx).Compatible 'ROCm must be compatible on x64.'
    Assert (Get-WindevuiItemCompatibility -Category 'AiScenarios' -Id 'intel-ai' -HostContext $ctx).Compatible 'Intel AI must be compatible on x64.'
}

Check 'Windows 11 24H2 ARM64 excludes x64-only AI scenarios and backends' {
    $ctx = Get-WindevuiHostContext -OSBuild 26100 -Architecture 'ARM64' -IsClient $true
    Assert (-not (Get-WindevuiItemCompatibility -Category 'AiScenarios' -Id 'rocm' -HostContext $ctx).Compatible) 'ROCm must be excluded on ARM64.'
    Assert (-not (Get-WindevuiItemCompatibility -Category 'AiScenarios' -Id 'intel-ai' -HostContext $ctx).Compatible) 'Intel AI must be excluded on ARM64.'
    Assert (-not (Get-WindevuiItemCompatibility -Category 'AiBackend' -Id 'ROCm' -HostContext $ctx).Compatible) 'ROCm backend must be excluded on ARM64.'
    Assert (-not (Get-WindevuiItemCompatibility -Category 'AiBackend' -Id 'XPU' -HostContext $ctx).Compatible) 'XPU backend must be excluded on ARM64.'
    Assert (Get-WindevuiItemCompatibility -Category 'AiScenarios' -Id 'cuda' -HostContext $ctx).Compatible 'CUDA must be compatible on Win11 ARM64.'
    Assert (Get-WindevuiItemCompatibility -Category 'SystemTweaks' -Id 'Sudo' -HostContext $ctx).Compatible 'Sudo must be compatible on 24H2 ARM64.'
}

Check 'Windows 10 (19045 Client) and Windows Server 2022 (20348) enforce Win11/Server boundaries' {
    $win10 = Get-WindevuiHostContext -OSBuild 19045 -Architecture 'AMD64' -IsClient $true
    Assert (-not (Get-WindevuiItemCompatibility -Category 'ExplorerExtras' -Id 'ClassicContextMenu' -HostContext $win10).Compatible) 'ClassicContextMenu is Win11 only.'
    Assert (-not (Get-WindevuiItemCompatibility -Category 'WorkloadCard' -Id 'wl_winui' -HostContext $win10).Compatible) 'WinUI client requires Win11.'
    Assert (Get-WindevuiItemCompatibility -Category 'WorkloadCard' -Id 'wl_winappcli' -HostContext $win10).Compatible 'WinAppCLI works on Win10 1809+.'

    $win10Arm = Get-WindevuiHostContext -OSBuild 19045 -Architecture 'ARM64' -IsClient $true
    Assert (-not (Get-WindevuiItemCompatibility -Category 'AiScenarios' -Id 'cuda' -HostContext $win10Arm).Compatible) 'CUDA ARM64 requires Win11.'

    $server2022 = Get-WindevuiHostContext -OSBuild 20348 -Architecture 'AMD64' -IsClient $false
    Assert (Get-WindevuiItemCompatibility -Category 'WorkloadCard' -Id 'wl_winui' -HostContext $server2022).Compatible 'WinUI works on Server 2019+.'
    Assert (-not (Get-WindevuiItemCompatibility -Category 'SystemTweaks' -Id 'Sudo' -HostContext $server2022).Compatible) 'Sudo requires build 26100+.'
}

Check 'Resolve-WindevuiCompatibleSelection sanitizes imported JSON arrays and AI sub-options' {
    $ctx = Get-WindevuiHostContext -OSBuild 22621 -Architecture 'ARM64' -IsClient $true
    $imported = @'
{
  "SchemaVersion": 2,
  "Packages": ["Git"],
  "SystemTweaks": ["LongPaths", "Sudo", "DeveloperMode"],
  "AiScenarios": [
    { "Id": "foundry", "Backend": "Auto", "Runtime": "Foundry", "RequireTriton": false },
    { "Id": "local-ai", "Backend": "ROCm", "Runtime": "Foundry", "RequireTriton": false }
  ]
}
'@ | ConvertFrom-Json

    $res = Resolve-WindevuiCompatibleSelection -Selection $imported -Action Full -HostContext $ctx
    Assert ((@($res.Selection.SystemTweaks) -join ',') -eq 'LongPaths,DeveloperMode') 'Sudo must be stripped.'
    Assert (@($res.Selection.AiScenarios).Count -eq 1) 'Only local-ai should remain.'
    Assert ($res.Selection.AiScenarios[0].Id -eq 'local-ai') 'Remaining AI scenario must be local-ai.'
    Assert ($res.Selection.AiScenarios[0].Backend -eq 'Auto') 'Unsupported ROCm backend must fall back to Auto.'
    Assert ($res.Selection.AiScenarios[0].Runtime -eq 'None') 'Unsupported Foundry runtime must fall back to None.'
    Assert (@($res.Excluded).Count -eq 4) "Expected 4 excluded entries, got $(@($res.Excluded).Count)."
}

# ---------------------------------------------------------------------------
# 2. workloads/custom.ps1 integration tests with synthetic selection JSON
# ---------------------------------------------------------------------------
$tempDir = Join-Path ([IO.Path]::GetTempPath()) ("windevui-test-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
$prevConfigOverride = $env:WINDEVUI_CONFIG_PATH

try {
    Check 'custom.ps1 excludes Sudo on Win11 22H2 and records a summary note' {
        $jsonPath = Join-Path $tempDir 'sel-22h2.json'
        @'
{
  "SchemaVersion": 2,
  "Packages": ["Git"],
  "SystemTweaks": ["LongPaths", "Sudo", "DeveloperMode"]
}
'@ | Set-Content -LiteralPath $jsonPath -Encoding UTF8
        $env:WINDEVUI_CONFIG_PATH = $jsonPath

        $ctx22h2 = Get-WindevuiHostContext -OSBuild 22621 -Architecture 'AMD64' -IsClient $true
        $def = & $customScript -Action Full -HostContext $ctx22h2
        $sysPhase = @($def.Phases | Where-Object { $_.File -eq 'registry-system.ps1' })
        Assert ($sysPhase.Count -eq 1) 'System settings phase must still exist for LongPaths and DeveloperMode.'
        Assert ((@($sysPhase[0].Steps) -join ',') -eq 'LongPaths,DeveloperMode') 'Sudo must not be requested on build 22621.'
        Assert (@($def.Notes | Where-Object { $_ -match 'Sudo' }).Count -gt 0) 'Notes must mention skipped Sudo.'
    }

    Check 'custom.ps1 omits registry-system.ps1 completely when only Sudo is selected on 22H2' {
        $jsonPath = Join-Path $tempDir 'sel-sudo-only-with-git.json'
        @'
{
  "SchemaVersion": 2,
  "Packages": ["Git"],
  "SystemTweaks": ["Sudo"]
}
'@ | Set-Content -LiteralPath $jsonPath -Encoding UTF8
        $env:WINDEVUI_CONFIG_PATH = $jsonPath

        $ctx22h2 = Get-WindevuiHostContext -OSBuild 22621 -Architecture 'AMD64' -IsClient $true
        $def = & $customScript -Action Full -HostContext $ctx22h2
        $sysPhase = @($def.Phases | Where-Object { $_.File -eq 'registry-system.ps1' })
        Assert ($sysPhase.Count -eq 0) 'Empty registry-system phase must be omitted.'
    }

    Check 'custom.ps1 throws clearly when every selected item is incompatible with the host' {
        $jsonPath = Join-Path $tempDir 'sel-only-sudo.json'
        @'
{
  "SchemaVersion": 2,
  "SystemTweaks": ["Sudo"]
}
'@ | Set-Content -LiteralPath $jsonPath -Encoding UTF8
        $env:WINDEVUI_CONFIG_PATH = $jsonPath

        $ctx22h2 = Get-WindevuiHostContext -OSBuild 22621 -Architecture 'AMD64' -IsClient $true
        $err = Expect-Failure { & $customScript -Action Full -HostContext $ctx22h2 }
        Assert ($err.Exception.Message -match 'Sudo') 'Failure message must explain that Sudo was skipped as incompatible.'
    }

    Check 'custom.ps1 keeps Sudo on Windows 11 24H2 (build 26100)' {
        $jsonPath = Join-Path $tempDir 'sel-24h2.json'
        @'
{
  "SchemaVersion": 2,
  "SystemTweaks": ["LongPaths", "Sudo"]
}
'@ | Set-Content -LiteralPath $jsonPath -Encoding UTF8
        $env:WINDEVUI_CONFIG_PATH = $jsonPath

        $ctx24h2 = Get-WindevuiHostContext -OSBuild 26100 -Architecture 'AMD64' -IsClient $true
        $def = & $customScript -Action Full -HostContext $ctx24h2
        $sysPhase = @($def.Phases | Where-Object { $_.File -eq 'registry-system.ps1' })
        Assert ($sysPhase.Count -eq 1) 'System settings phase must exist.'
        Assert ((@($sysPhase[0].Steps) -join ',') -eq 'LongPaths,Sudo') 'Sudo must be included on build 26100.'
    }

    Check 'custom.ps1 Uninstall on 22H2 omits SudoReset so no phantom key is written' {
        $jsonPath = Join-Path $tempDir 'sel-uninstall-22h2.json'
        @'
{
  "SchemaVersion": 2,
  "SystemTweaks": ["LongPaths", "Sudo"]
}
'@ | Set-Content -LiteralPath $jsonPath -Encoding UTF8
        $env:WINDEVUI_CONFIG_PATH = $jsonPath

        $ctx22h2 = Get-WindevuiHostContext -OSBuild 22621 -Architecture 'AMD64' -IsClient $true
        $def = & $customScript -Action Uninstall -HostContext $ctx22h2
        $sysPhase = @($def.Phases | Where-Object { $_.File -eq 'registry-system.ps1' })
        Assert ($sysPhase.Count -eq 1) 'System settings phase must exist for LongPathsReset.'
        Assert ((@($sysPhase[0].Steps) -join ',') -eq 'LongPathsReset') 'SudoReset must be omitted on build 22621.'
    }
} finally {
    if ($null -ne $prevConfigOverride) {
        $env:WINDEVUI_CONFIG_PATH = $prevConfigOverride
    } else {
        Remove-Item Env:\WINDEVUI_CONFIG_PATH -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------------------
# 3. custom-extras.ps1 WinGet ensure + 0x8A15007D unelevated fallback tests
# ---------------------------------------------------------------------------
function Reset-WingetMockState {
    param([string] $Mode = 'Module')
    $Script:DevConfigWinGetMode = $Mode
    $Script:DevConfigWingetSourceFailure = $null
    $Script:CustomWingetInitialized = $true
    $Script:MockCalls = @()
    $Script:MockDelays = @()
    $Script:MockStateQueue = [Collections.Generic.Queue[object]]::new()
    $Script:MockElevatedQueue = [Collections.Generic.Queue[object]]::new()
    $Script:MockUnelevatedQueue = [Collections.Generic.Queue[object]]::new()
    $Script:MockIsAdmin = $true
    $Script:MockSettledIds = @()
    $Script:MockPathRefreshes = 0
}

function New-MockModuleResult {
    param([string] $Status = 'Ok', [int] $Code = 0)
    $result = [pscustomobject]@{
        Status            = $Status
        ExtendedErrorCode = [Runtime.InteropServices.COMException]::new("Code $Code", $Code)
    }
    $result | Add-Member ScriptMethod Succeeded { $this.Status -eq 'Ok' }
    $result | Add-Member ScriptMethod ErrorMessage { "InstallStatus '$($this.Status)' ExtendedError '$($this.ExtendedErrorCode.HResult)'" }
    return $result
}

function Start-Sleep { param($Seconds) $Script:MockDelays += $Seconds }
function Test-DevConfigIsAdmin { return $Script:MockIsAdmin }
function Update-DevConfigSessionPath { $Script:MockPathRefreshes++ }
function Wait-DevConfigWingetPackageSettled { param([string] $Id) $Script:MockSettledIds += $Id }
function Get-DevConfigWingetPackageState {
    param([string] $Id)
    $Script:MockCalls += "state:$Id"
    return $Script:MockStateQueue.Dequeue()
}
function Install-WinGetPackage {
    param($Id, $Source, $Mode, $MatchOption, $ErrorAction)
    $Script:MockCalls += "module-install:$Id"
    return $Script:MockElevatedQueue.Dequeue()
}
function Update-WinGetPackage {
    param($Id, $Source, $Mode, $MatchOption, $ErrorAction)
    $Script:MockCalls += "module-upgrade:$Id"
    return $Script:MockElevatedQueue.Dequeue()
}
function Invoke-DevConfigWingetCli {
    param([string[]] $Arguments)
    $Script:MockCalls += "cli:$($Arguments -join ' ')"
    return $Script:MockElevatedQueue.Dequeue()
}
function Invoke-DevConfigUnelevatedCommand {
    param([string] $FilePath, [string[]] $Arguments, [int] $TimeoutSeconds)
    $Script:MockCalls += "unelevated:$($Arguments -join ' ')"
    return $Script:MockUnelevatedQueue.Dequeue()
}
function Get-CustomWingetExePath {
    return 'C:\Windows\System32\winget.exe'
}

Check 'Ensure-CustomWingetPackage is a no-op when package is already Current' {
    Reset-WingetMockState 'Module'
    $Script:MockStateQueue.Enqueue([pscustomobject]@{ State = 'Current'; Package = $null })
    Ensure-CustomWingetPackage -Id 'Anysphere.Cursor'
    Assert (($Script:MockCalls -join '|') -eq 'state:Anysphere.Cursor') 'Current package must not install or upgrade.'
    Assert ($Script:MockSettledIds.Count -eq 0) 'Current package must not wait for settlement.'
}

foreach ($mode in @('Module', 'Cli')) {
    Check "$mode mode upgrades existing outdated package instead of reinstalling" {
        Reset-WingetMockState $mode
        $Script:MockStateQueue.Enqueue([pscustomobject]@{ State = 'UpgradeAvailable'; Package = $null })
        if ($mode -eq 'Module') {
            $Script:MockElevatedQueue.Enqueue((New-MockModuleResult 'Ok' 0))
        } else {
            $Script:MockElevatedQueue.Enqueue([pscustomobject]@{ ExitCode = 0; Output = '' })
        }
        Ensure-CustomWingetPackage -Id 'Anysphere.Cursor'
        $expectedCall = if ($mode -eq 'Module') { 'module-upgrade:Anysphere.Cursor' } else { 'cli:upgrade --id Anysphere.Cursor --exact --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity' }
        Assert ($Script:MockCalls[1] -eq $expectedCall) "Expected '$expectedCall', got '$($Script:MockCalls[1])'."
        Assert ($Script:MockSettledIds -contains 'Anysphere.Cursor') 'Upgraded package must settle.'
        Assert ($Script:MockPathRefreshes -eq 1) 'Session PATH must refresh.'
    }

    Check "$mode mode falls back unelevated immediately on 0x8A15007D without pointless elevated retries" {
        Reset-WingetMockState $mode
        $Script:MockStateQueue.Enqueue([pscustomobject]@{ State = 'Absent'; Package = $null })
        if ($mode -eq 'Module') {
            $Script:MockElevatedQueue.Enqueue((New-MockModuleResult 'InternalError' -1978335107))
        } else {
            $Script:MockElevatedQueue.Enqueue([pscustomobject]@{ ExitCode = -1978335107; Output = '' })
        }
        $Script:MockUnelevatedQueue.Enqueue([pscustomobject]@{ ExitCode = 0; Output = 'Successfully installed' })

        Ensure-CustomWingetPackage -Id 'Anthropic.ClaudeCode'
        Assert ($Script:MockDelays.Count -eq 0) '0x8A15007D must not sleep or retry elevated.'
        Assert ($Script:MockCalls.Count -eq 3) "Expected 3 calls (state, elevated, unelevated), got $($Script:MockCalls.Count)."
        Assert ($Script:MockCalls[2] -match '^unelevated:install --id Anthropic\.ClaudeCode ') 'Unelevated fallback must run winget install.'
        Assert ($Script:MockSettledIds -contains 'Anthropic.ClaudeCode') 'Unelevated install must still verify settlement.'
    }
}

Check '0x8A15007D during upgrade falls back to unelevated winget upgrade' {
    Reset-WingetMockState 'Module'
    $Script:MockStateQueue.Enqueue([pscustomobject]@{ State = 'UpgradeAvailable'; Package = $null })
    $Script:MockElevatedQueue.Enqueue((New-MockModuleResult 'InternalError' -1978335107))
    $Script:MockUnelevatedQueue.Enqueue([pscustomobject]@{ ExitCode = 0; Output = '' })

    Ensure-CustomWingetPackage -Id 'OpenAI.Codex'
    Assert ($Script:MockDelays.Count -eq 0) '0x8A15007D upgrade must not retry elevated.'
    Assert ($Script:MockCalls[2] -match '^unelevated:upgrade --id OpenAI\.Codex ') 'Unelevated fallback must preserve upgrade operation.'
}

Check 'Unelevated fallback surfaces real errors instead of masking them' {
    Reset-WingetMockState 'Module'
    $Script:MockStateQueue.Enqueue([pscustomobject]@{ State = 'Absent'; Package = $null })
    $Script:MockElevatedQueue.Enqueue((New-MockModuleResult 'InternalError' -1978335107))
    $Script:MockUnelevatedQueue.Enqueue([pscustomobject]@{ ExitCode = 1603; Output = 'Fatal installer error' })

    $err = Expect-Failure { Ensure-CustomWingetPackage -Id 'Anomaly.OpenCode' }
    Assert ($err.Exception.Message -match '1603') 'Real unelevated error exit code must surface.'
    Assert ($Script:MockSettledIds.Count -eq 0) 'Failed unelevated install must not settle.'
}

Check 'Non-0x8A15007D installer failures keep normal retries and do not trigger unelevated fallback' {
    Reset-WingetMockState 'Module'
    $Script:MockStateQueue.Enqueue([pscustomobject]@{ State = 'Absent'; Package = $null })
    foreach ($attempt in 1..3) {
        $Script:MockElevatedQueue.Enqueue((New-MockModuleResult 'InstallError' -1))
    }

    $null = Expect-Failure { Ensure-CustomWingetPackage -Id 'ZedIndustries.Zed' }
    Assert (($Script:MockDelays -join ',') -eq '5,10') 'Transient installer failures must retain normal backoff.'
    Assert (@($Script:MockCalls | Where-Object { $_ -like 'unelevated:*' }).Count -eq 0) 'Unrelated errors must not run unelevated.'
}

Write-Host "Results: $passed passed, $failed failed"
if ($failed -gt 0) { exit 1 }
