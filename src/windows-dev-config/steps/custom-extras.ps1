<#
.SYNOPSIS
  Additional opt-in steps for windevui.conf (Bun, Visual Studio Build Tools,
  Classic Windows 10 Context Menu, WSL Comfort Shell, and Local AI scenarios)
  without modifying any upstream Microsoft step files.
#>

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$Script:CustomClassicContextMenuKey = 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32'
$Script:CustomClassicContextMenuRoot = 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}'

function Test-CustomClassicContextMenu {
    if (-not (Test-Path -LiteralPath $Script:CustomClassicContextMenuKey)) {
        return $false
    }
    try {
        $val = Get-ItemPropertyValue -LiteralPath $Script:CustomClassicContextMenuKey -Name '(default)' -ErrorAction Stop
        return ($val -eq '')
    } catch {
        return $false
    }
}

function Set-CustomClassicContextMenu {
    New-Item -Path $Script:CustomClassicContextMenuKey -Force | Out-Null
    Set-ItemProperty -LiteralPath $Script:CustomClassicContextMenuKey -Name '(default)' -Value ''
}

function Remove-CustomClassicContextMenu {
    if (Test-Path -LiteralPath $Script:CustomClassicContextMenuRoot) {
        Remove-Item -LiteralPath $Script:CustomClassicContextMenuRoot -Recurse -Force
    }
}

function Get-CustomRepoSrcRoot {
    # steps\ -> windows-dev-config\ -> src\
    $wdcDir = Split-Path -Parent $PSScriptRoot
    $parent = Split-Path -Parent $wdcDir
    return $parent
}

function Invoke-CustomExtrasPhase {
    param(
        [hashtable] $WslComfortOptions = @{},
        [hashtable[]] $AiScenarios = @()
    )

    if ($Script:DevConfigAction -eq 'Uninstall') {
        $steps = @(
            New-DevConfigStep -Name 'Bun' -Description 'Uninstall Bun (Oven-sh.Bun)' -BestEffort `
                -Check { Invoke-DevConfigPackageCleanup -Ids @('Oven-sh.Bun') -CheckOnly } `
                -Apply { Invoke-DevConfigPackageCleanup -Ids @('Oven-sh.Bun') }
            New-DevConfigStep -Name 'VisualStudioBuildTools' -Description 'Uninstall Visual Studio Build Tools' -BestEffort `
                -Check { Invoke-DevConfigPackageCleanup -Ids @('Microsoft.VisualStudio.2022.BuildTools') -CheckOnly } `
                -Apply { Invoke-DevConfigPackageCleanup -Ids @('Microsoft.VisualStudio.2022.BuildTools') }
            New-DevConfigStep -Name 'ClassicContextMenu' -Description 'Restore Windows 11 modern right-click context menu' -BestEffort `
                -Check { -not (Test-Path -LiteralPath $Script:CustomClassicContextMenuRoot) } `
                -Apply { Remove-CustomClassicContextMenu }
        )
        Invoke-DevConfigSteps -Steps $steps
        return
    }

    $needsWinget = (-not $Script:DevConfigPhaseSteps) -or
        ($Script:DevConfigPhaseSteps -contains 'Bun') -or
        ($Script:DevConfigPhaseSteps -contains 'VisualStudioBuildTools')

    if ($needsWinget) {
        if (-not $Script:DevConfigResumed) {
            Show-DevConfigPhaseHeader
        }
        Initialize-DevConfigWinGet
        try {
            Confirm-DevConfigWinGetReady
        } catch {
            if (-not $Script:DevConfigWingetSourceFailure) { throw }
            Write-Host "  $Script:DevConfigWingetSourceFailure" -ForegroundColor Yellow
        }
    }

    $steps = @(
        New-DevConfigStep -Name 'Bun' -Description 'winget install Oven-sh.Bun' -BestEffort `
            -Check { Test-DevConfigWingetPackageInstalled -Id 'Oven-sh.Bun' } `
            -Apply {
                Install-DevConfigWingetPackage -Id 'Oven-sh.Bun'
                Wait-DevConfigWingetPackageSettled -Id 'Oven-sh.Bun'
            }
        New-DevConfigStep -Name 'VisualStudioBuildTools' -Description 'winget install Microsoft.VisualStudio.2022.BuildTools (Visual Studio Installer + Build Tools)' -BestEffort `
            -Check { Test-DevConfigWingetPackageInstalled -Id 'Microsoft.VisualStudio.2022.BuildTools' -AnyVersion } `
            -Apply {
                Write-Host '  (Large download -- several quiet minutes here are normal.)' -ForegroundColor DarkGray
                Install-DevConfigWingetPackage -Id 'Microsoft.VisualStudio.2022.BuildTools'
                Wait-DevConfigWingetPackageSettled -Id 'Microsoft.VisualStudio.2022.BuildTools' -AnyVersion
            }
        New-DevConfigStep -Name 'ClassicContextMenu' -Description 'Enable classic Windows 10 right-click context menu' -BestEffort `
            -Check { Test-CustomClassicContextMenu } `
            -Apply { Set-CustomClassicContextMenu }
        New-DevConfigStep -Name 'WslComfortShell' -Description 'Configure WSL Comfort Shell (zsh/bash, Starship, CLI tools)' -BestEffort `
            -Check { $false } `
            -Apply {
                param($Opts)
                $srcRoot = Get-CustomRepoSrcRoot
                $installer = Join-Path $srcRoot 'wsl-comfort\install.ps1'
                if (-not (Test-Path -LiteralPath $installer)) {
                    throw "WSL Comfort installer not found at $installer. Run from a full clone of the repository."
                }
                $invokeParams = @{ NonInteractive = $true }
                if ($Opts -and $Opts['Distro']) { $invokeParams['Distro'] = [string]$Opts['Distro'] }
                $bootstrapArgs = @()
                if ($Opts -and $Opts['Shell']) { $bootstrapArgs += "--shell=$($Opts['Shell'])" }
                if ($Opts -and $Opts['NoStarship']) { $bootstrapArgs += '--no-starship' }
                if ($Opts -and $Opts['NoCliTools']) { $bootstrapArgs += '--no-cli-tools' }
                if ($Opts -and $Opts['NoBrew']) { $bootstrapArgs += '--no-brew' }
                if ($Opts -and $Opts['NoShims']) { $bootstrapArgs += '--no-shims' }
                if ($Opts -and $Opts['NoGitDefaults']) { $bootstrapArgs += '--no-git-defaults' }
                if ($bootstrapArgs.Count -gt 0) { $invokeParams['BootstrapArgs'] = $bootstrapArgs }
                & $installer @invokeParams
            } `
            -ArgumentList @($WslComfortOptions)
    )

    foreach ($scenario in $AiScenarios) {
        $scenarioId = [string]$scenario['Id']
        $stepName = "Ai_$($scenarioId -replace '[^a-zA-Z0-9]', '_')"
        $steps += New-DevConfigStep -Name $stepName -Description "Install AI workload: $scenarioId" -BestEffort `
            -Check { $false } `
            -Apply {
                param($Item)
                $srcRoot = Get-CustomRepoSrcRoot
                $id = [string]$Item['Id']
                $installer = Join-Path $srcRoot "Workloads\$id\install.ps1"
                if (-not (Test-Path -LiteralPath $installer)) {
                    throw "AI workload installer not found at $installer. Run from a full clone of the repository."
                }
                $invokeParams = @{}
                if ($Item['Backend'] -and $id -in @('local-ai', 'pytorch', 'llama.cpp')) {
                    $invokeParams['Backend'] = [string]$Item['Backend']
                }
                if ($Item['Runtime'] -and $Item['Runtime'] -ne 'None' -and $id -eq 'local-ai') {
                    $invokeParams['Runtime'] = [string]$Item['Runtime']
                }
                if ($Item['RequireTriton'] -and $id -in @('local-ai', 'pytorch')) {
                    $invokeParams['RequireTriton'] = $true
                }
                & $installer @invokeParams
            } `
            -ArgumentList @($scenario)
    }

    Invoke-DevConfigSteps -Steps $steps
}
