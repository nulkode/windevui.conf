<#
.SYNOPSIS
  Shared host compatibility rules for windevui.conf (UI, presets, imported JSON, and custom workload).

.DESCRIPTION
  Evaluates Windows build, client/server installation type, and CPU architecture rules
  against the current host (or an injected host context for regression tests).
  Compatible with Windows PowerShell 5.1 and PowerShell 7+ under Set-StrictMode -Version Latest.
#>

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Get-WindevuiObjectProperty {
    param(
        [AllowNull()] $Object,
        [Parameter(Mandatory)] [string] $Name,
        $Default = $null
    )
    if ($null -eq $Object) {
        return $Default
    }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) {
            return $Object[$Name]
        }
        return $Default
    }
    $prop = $Object.PSObject.Properties[$Name]
    if ($prop) {
        return $prop.Value
    }
    return $Default
}

function Get-WindevuiHostContext {
    param(
        [Nullable[int]] $OSBuild = $null,
        [string] $Architecture = '',
        [Nullable[bool]] $IsClient = $null
    )

    $resolvedBuild = if ($null -ne $OSBuild) {
        [int]$OSBuild
    } else {
        [int][System.Environment]::OSVersion.Version.Build
    }

    $resolvedArch = $Architecture
    if ([string]::IsNullOrWhiteSpace($resolvedArch)) {
        try {
            $resolvedArch = [string](Get-ItemPropertyValue -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' -Name 'PROCESSOR_ARCHITECTURE' -ErrorAction Stop)
        } catch {
            $resolvedArch = [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITECTURE', 'Machine')
            if ([string]::IsNullOrWhiteSpace($resolvedArch)) {
                $resolvedArch = [string]$env:PROCESSOR_ARCHITECTURE
            }
        }
    }
    $resolvedArch = if ([string]::IsNullOrWhiteSpace($resolvedArch)) { 'AMD64' } else { $resolvedArch.Trim().ToUpperInvariant() }
    if ($resolvedArch -eq 'X64') {
        $resolvedArch = 'AMD64'
    }

    $resolvedIsClient = if ($null -ne $IsClient) {
        [bool]$IsClient
    } else {
        $clientFlag = $true
        try {
            $installType = [string](Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name 'InstallationType' -ErrorAction Stop)
            if (-not [string]::IsNullOrWhiteSpace($installType)) {
                $clientFlag = ($installType -eq 'Client')
            }
        } catch {
            $clientFlag = $true
        }
        $clientFlag
    }

    return [pscustomobject]@{
        OSBuild      = $resolvedBuild
        Architecture = $resolvedArch
        IsClient     = $resolvedIsClient
    }
}

function Get-WindevuiCompatibilityRules {
    return @{
        'SystemTweaks:Sudo' = @{
            MinBuild    = 26100
            ShortReason = 'Win 11 24H2+'
            Reason      = 'Windows Sudo (inline mode) requires Windows 11 24H2 (build 26100) or later.'
        }
        'ExplorerExtras:ClassicContextMenu' = @{
            MinBuild    = 22000
            ShortReason = 'Win 11+'
            Reason      = 'Classic Windows 10 context menu only applies to Windows 11 (build 22000) or later.'
        }
        'AiScenarios:foundry' = @{
            MinBuild    = 26100
            ShortReason = 'Win 11 24H2+'
            Reason      = 'Foundry Local requires Windows 11 24H2 (build 26100) or later.'
        }
        'AiScenarios:rocm' = @{
            Architectures = @('AMD64')
            ShortReason   = 'x64 only'
            Reason        = 'AMD ROCm Core SDK does not publish native Windows ARM64 packages.'
        }
        'AiScenarios:intel-ai' = @{
            Architectures = @('AMD64')
            ShortReason   = 'x64 only'
            Reason        = 'Intel OpenVINO / oneAPI does not publish native Windows ARM64 packages.'
        }
        'AiScenarios:cuda' = @{
            Arm64MinBuild = 22000
            ShortReason   = 'Win 11+ (ARM64)'
            Reason        = 'CUDA Developer Preview for Windows ARM64 requires Windows 11 (build 22000) or later.'
        }
        'AiRuntime:Foundry' = @{
            MinBuild    = 26100
            ShortReason = 'Win 11 24H2+'
            Reason      = 'Foundry Local runtime requires Windows 11 24H2 (build 26100) or later.'
        }
        'AiBackend:ROCm' = @{
            Architectures = @('AMD64')
            ShortReason   = 'x64 only'
            Reason        = 'ROCm backend requires Windows x64.'
        }
        'AiBackend:XPU' = @{
            Architectures = @('AMD64')
            ShortReason   = 'x64 only'
            Reason        = 'Intel XPU backend requires Windows x64.'
        }
        'WorkloadCard:wl_winui' = @{
            ClientMinBuild = 22000
            ServerMinBuild = 17763
            ShortReason    = 'Win 11+'
            Reason         = 'WinUI 3 Desktop workload requires Windows 11 (build 22000) or Windows Server 2019 (build 17763) or later.'
        }
        'WorkloadCard:wl_winforms' = @{
            ClientMinBuild = 22000
            ServerMinBuild = 17763
            ShortReason    = 'Win 11+'
            Reason         = 'WinForms Desktop workload requires Windows 11 (build 22000) or Windows Server 2019 (build 17763) or later.'
        }
        'WorkloadCard:wl_winappcli' = @{
            MinBuild    = 17763
            ShortReason = 'Win 10 1809+'
            Reason      = 'WinAppCLI workload requires Windows 10 1809 (build 17763) or later.'
        }
    }
}

function Get-WindevuiItemCompatibility {
    param(
        [Parameter(Mandatory)] [string] $Category,
        [Parameter(Mandatory)] [string] $Id,
        $HostContext = $null
    )

    if ($null -eq $HostContext) {
        $HostContext = Get-WindevuiHostContext
    }

    $rules = Get-WindevuiCompatibilityRules
    $key = "${Category}:${Id}"
    if (-not $rules.ContainsKey($key)) {
        return [pscustomobject]@{
            Compatible  = $true
            Reason      = ''
            ShortReason = ''
        }
    }

    $rule = $rules[$key]
    if ($rule.ContainsKey('MinBuild') -and $HostContext.OSBuild -lt [int]$rule['MinBuild']) {
        return [pscustomobject]@{
            Compatible  = $false
            Reason      = [string]$rule['Reason']
            ShortReason = [string]$rule['ShortReason']
        }
    }
    if ($rule.ContainsKey('ClientMinBuild') -or $rule.ContainsKey('ServerMinBuild')) {
        $requiredBuild = if ($HostContext.IsClient) {
            if ($rule.ContainsKey('ClientMinBuild')) { [int]$rule['ClientMinBuild'] } else { 0 }
        } else {
            if ($rule.ContainsKey('ServerMinBuild')) { [int]$rule['ServerMinBuild'] } else { 0 }
        }
        if ($requiredBuild -gt 0 -and $HostContext.OSBuild -lt $requiredBuild) {
            return [pscustomobject]@{
                Compatible  = $false
                Reason      = [string]$rule['Reason']
                ShortReason = [string]$rule['ShortReason']
            }
        }
    }
    if ($rule.ContainsKey('Architectures') -and ($rule['Architectures'] -notcontains $HostContext.Architecture)) {
        return [pscustomobject]@{
            Compatible  = $false
            Reason      = [string]$rule['Reason']
            ShortReason = [string]$rule['ShortReason']
        }
    }
    if ($rule.ContainsKey('Arm64MinBuild') -and $HostContext.Architecture -eq 'ARM64' -and $HostContext.OSBuild -lt [int]$rule['Arm64MinBuild']) {
        return [pscustomobject]@{
            Compatible  = $false
            Reason      = [string]$rule['Reason']
            ShortReason = [string]$rule['ShortReason']
        }
    }

    return [pscustomobject]@{
        Compatible  = $true
        Reason      = ''
        ShortReason = ''
    }
}

function Resolve-WindevuiCompatibleSelection {
    param(
        [Parameter(Mandatory)] $Selection,
        [ValidateSet('Full', 'Uninstall')] [string] $Action = 'Full',
        $HostContext = $null
    )

    if ($null -eq $HostContext) {
        $HostContext = Get-WindevuiHostContext
    }

    $arrayCategories = @(
        'Packages', 'ExtraPackages', 'VisualStudioComponents', 'VSCodeExtensions', 'DevExtras',
        'SystemTweaks', 'ExplorerTweaks', 'ExplorerExtras', 'TaskbarTweaks', 'EdgeTweaks',
        'Fonts', 'Terminal', 'PowerShellProfile', 'Copilot', 'Wsl'
    )

    $excluded = @()
    $filtered = [ordered]@{}

    $schemaVersion = Get-WindevuiObjectProperty -Object $Selection -Name 'SchemaVersion' -Default 2
    $filtered['SchemaVersion'] = $schemaVersion

    foreach ($cat in $arrayCategories) {
        $raw = Get-WindevuiObjectProperty -Object $Selection -Name $cat -Default @()
        $kept = @()
        foreach ($item in @($raw)) {
            if ($null -eq $item) { continue }
            $id = [string]$item
            if ([string]::IsNullOrWhiteSpace($id)) { continue }
            $compat = Get-WindevuiItemCompatibility -Category $cat -Id $id -HostContext $HostContext
            if (-not $compat.Compatible) {
                $excluded += [pscustomobject]@{
                    Category    = $cat
                    Id          = $id
                    Reason      = $compat.Reason
                    ShortReason = $compat.ShortReason
                }
                continue
            }
            $kept += $id
        }
        $filtered[$cat] = @($kept)
    }

    $filtered['PowerToysAotOff']  = [bool](Get-WindevuiObjectProperty -Object $Selection -Name 'PowerToysAotOff' -Default $true)
    $filtered['EnableWslComfort'] = [bool](Get-WindevuiObjectProperty -Object $Selection -Name 'EnableWslComfort' -Default $false)

    $wcoRaw = Get-WindevuiObjectProperty -Object $Selection -Name 'WslComfortOptions' -Default $null
    $wcoOut = [ordered]@{}
    if ($null -ne $wcoRaw) {
        if ($wcoRaw -is [System.Collections.IDictionary]) {
            foreach ($k in $wcoRaw.Keys) { $wcoOut[[string]$k] = $wcoRaw[$k] }
        } else {
            foreach ($p in $wcoRaw.PSObject.Properties) { $wcoOut[$p.Name] = $p.Value }
        }
    }
    $filtered['WslComfortOptions'] = $wcoOut

    $rawAi = Get-WindevuiObjectProperty -Object $Selection -Name 'AiScenarios' -Default @()
    $keptAi = @()
    foreach ($entry in @($rawAi)) {
        if ($null -eq $entry) { continue }
        $aiId = [string](Get-WindevuiObjectProperty -Object $entry -Name 'Id' -Default '')
        if ([string]::IsNullOrWhiteSpace($aiId)) { continue }

        $compat = Get-WindevuiItemCompatibility -Category 'AiScenarios' -Id $aiId -HostContext $HostContext
        if (-not $compat.Compatible) {
            $excluded += [pscustomobject]@{
                Category    = 'AiScenarios'
                Id          = $aiId
                Reason      = $compat.Reason
                ShortReason = $compat.ShortReason
            }
            continue
        }

        $copy = [ordered]@{}
        if ($entry -is [System.Collections.IDictionary]) {
            foreach ($k in $entry.Keys) { $copy[[string]$k] = $entry[$k] }
        } else {
            foreach ($p in $entry.PSObject.Properties) { $copy[$p.Name] = $p.Value }
        }

        if ($copy.Contains('Backend') -and -not [string]::IsNullOrWhiteSpace([string]$copy['Backend'])) {
            $backend = [string]$copy['Backend']
            $backendCompat = Get-WindevuiItemCompatibility -Category 'AiBackend' -Id $backend -HostContext $HostContext
            if (-not $backendCompat.Compatible) {
                $excluded += [pscustomobject]@{
                    Category    = 'AiBackend'
                    Id          = $backend
                    Reason      = $backendCompat.Reason
                    ShortReason = $backendCompat.ShortReason
                }
                $copy['Backend'] = 'Auto'
            }
        }

        if ($copy.Contains('Runtime') -and -not [string]::IsNullOrWhiteSpace([string]$copy['Runtime'])) {
            $runtime = [string]$copy['Runtime']
            $runtimeCompat = Get-WindevuiItemCompatibility -Category 'AiRuntime' -Id $runtime -HostContext $HostContext
            if (-not $runtimeCompat.Compatible) {
                $excluded += [pscustomobject]@{
                    Category    = 'AiRuntime'
                    Id          = $runtime
                    Reason      = $runtimeCompat.Reason
                    ShortReason = $runtimeCompat.ShortReason
                }
                $copy['Runtime'] = 'None'
            }
        }

        $keptAi += [pscustomobject]$copy
    }
    $filtered['AiScenarios'] = @($keptAi)

    return [pscustomobject]@{
        Selection   = $filtered
        Excluded    = @($excluded)
        HostContext = $HostContext
    }
}
