<#
.SYNOPSIS
  Community/Extra opt-in steps for windevui.conf (Bun, Flutter,
  Classic Windows 10 Context Menu, WSL Comfort Shell, and Local AI scenarios) kept completely
  separate from Microsoft's upstream step files.
#>

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$Script:CustomClassicContextMenuRegPath = 'HKCU\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32'
$Script:CustomClassicContextMenuRegRoot = 'HKCU\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}'
$Script:CustomClassicContextMenuPsKey   = 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32'

function Remove-CustomUserPathEntry {
    param([Parameter(Mandatory)] [string] $Directory)
    $target = $Directory.TrimEnd('\')
    $current = Get-DevConfigUserPathValue
    if (-not $current.Value) { return }
    $expand = $current.Kind -eq [Microsoft.Win32.RegistryValueKind]::ExpandString
    $kept = @()
    $changed = $false
    foreach ($entry in ($current.Value -split ';')) {
        if (-not $entry) { continue }
        $resolved = if ($expand) { [Environment]::ExpandEnvironmentVariables($entry) } else { $entry }
        if ($resolved.TrimEnd('\') -eq $target) {
            $changed = $true
            continue
        }
        $kept += $entry
    }
    if (-not $changed) { return }
    $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
    try {
        $key.SetValue('Path', ($kept -join ';'), $current.Kind)
    } finally {
        $key.Dispose()
    }
}

# ---------------------------------------------------------------------------
# Bun (official Windows installer: https://bun.sh/install.ps1)
# Avoids Oven-sh.Bun WinGet portable-zip issues and properly adds .bun\bin to PATH.
# ---------------------------------------------------------------------------
function Get-CustomBunDir {
    return (Join-Path $env:USERPROFILE '.bun')
}

function Get-CustomBunBinDir {
    return (Join-Path (Get-CustomBunDir) 'bin')
}

function Test-CustomBunInstalled {
    $bunExe = Join-Path (Get-CustomBunBinDir) 'bun.exe'
    if ((Test-Path -LiteralPath $bunExe -PathType Leaf) -and (Test-DevConfigUserPathEntry -Directory (Get-CustomBunBinDir))) {
        return $true
    }
    $cmd = Get-Command 'bun.exe' -CommandType Application -ErrorAction SilentlyContinue
    return ($null -ne $cmd)
}

function Install-CustomBun {
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $installCmd = "[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12; Invoke-RestMethod 'https://bun.sh/install.ps1' | Invoke-Expression"
    Write-Host '  Running official Bun installer (https://bun.sh/install.ps1)...' -ForegroundColor DarkGray
    $result = Invoke-DevConfigNativeCommand -FilePath $psExe -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $installCmd) -TimeoutSeconds 600
    if ($result.ExitCode -ne 0) {
        Write-Host $result.Output
        throw "Official Bun installer failed with exit code $($result.ExitCode)."
    }
    $bunBin = Get-CustomBunBinDir
    $bunExe = Join-Path $bunBin 'bun.exe'
    if (-not (Test-Path -LiteralPath $bunExe -PathType Leaf)) {
        Write-Host $result.Output
        throw "Bun installer finished, but '$bunExe' was not found."
    }
    Add-DevConfigUserPathEntry -Directory $bunBin
}

function Uninstall-CustomBun {
    $bunDir = Get-CustomBunDir
    $bunBin = Get-CustomBunBinDir
    if (Test-Path -LiteralPath $bunDir) {
        Remove-Item -LiteralPath $bunDir -Recurse -Force
    }
    Remove-CustomUserPathEntry -Directory $bunBin
    # Also clean up WinGet Oven-sh.Bun if previously installed that way.
    try {
        if (-not (Invoke-DevConfigPackageCleanup -Ids @('Oven-sh.Bun') -CheckOnly)) {
            Invoke-DevConfigPackageCleanup -Ids @('Oven-sh.Bun') | Out-Null
        }
    } catch {}
}

# ---------------------------------------------------------------------------
# Flutter SDK (official Google releases_windows.json feed -- not in WinGet)
# Installs latest stable Flutter into %LOCALAPPDATA%\flutter and adds bin to PATH.
# ---------------------------------------------------------------------------
function Get-CustomFlutterRoot {
    return (Join-Path $env:LOCALAPPDATA 'flutter')
}

function Get-CustomFlutterBinDir {
    return (Join-Path (Get-CustomFlutterRoot) 'bin')
}

function Test-CustomFlutterInstalled {
    $flutterBat = Join-Path (Get-CustomFlutterBinDir) 'flutter.bat'
    if ((Test-Path -LiteralPath $flutterBat -PathType Leaf) -and (Test-DevConfigUserPathEntry -Directory (Get-CustomFlutterBinDir))) {
        return $true
    }
    $cmd = Get-Command 'flutter.bat' -CommandType Application -ErrorAction SilentlyContinue
    return ($null -ne $cmd)
}

function Install-CustomFlutter {
    $feedUrl = 'https://storage.googleapis.com/flutter_infra_release/releases/releases_windows.json'
    Write-Host '  Querying official Google Flutter Windows release feed...' -ForegroundColor DarkGray
    $ProgressPreference = 'SilentlyContinue'
    $feed = Invoke-RestMethod -Uri $feedUrl -UseBasicParsing -TimeoutSec 60
    $stableHash = [string]$feed.current_release.stable
    $release = @($feed.releases | Where-Object { $_.hash -eq $stableHash }) | Select-Object -First 1
    if (-not $release) {
        throw "Could not resolve stable Flutter Windows release from $feedUrl."
    }

    $zipUrl = "$($feed.base_url)/$($release.archive)"
    $expectedHash = [string]$release.sha256
    $zipPath = Join-Path $env:TEMP ("flutter-$($release.version)-" + [guid]::NewGuid().ToString('N') + '.zip')
    $stageDir = Join-Path $env:TEMP ("flutter-extract-" + [guid]::NewGuid().ToString('N'))
    $destRoot = Get-CustomFlutterRoot

    try {
        Write-Host "  Downloading Flutter $($release.version) (large download -- several quiet minutes are normal)..." -ForegroundColor DarkGray
        Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing -TimeoutSec 1800

        if ($expectedHash) {
            $actualHash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash
            if ($actualHash.ToLowerInvariant() -ne $expectedHash.ToLowerInvariant()) {
                throw "Flutter archive SHA-256 mismatch (expected $expectedHash, got $actualHash)."
            }
        }

        Write-Host "  Extracting Flutter SDK to $destRoot..." -ForegroundColor DarkGray
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $stageDir)

        $extractedFlutter = Join-Path $stageDir 'flutter'
        if (-not (Test-Path -LiteralPath (Join-Path $extractedFlutter 'bin\flutter.bat') -PathType Leaf)) {
            throw "Extracted Flutter archive did not contain 'flutter\bin\flutter.bat'."
        }

        if (Test-Path -LiteralPath $destRoot) {
            Remove-Item -LiteralPath $destRoot -Recurse -Force
        }
        Move-Item -LiteralPath $extractedFlutter -Destination $destRoot
        Add-DevConfigUserPathEntry -Directory (Get-CustomFlutterBinDir)
    } finally {
        Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Uninstall-CustomFlutter {
    $destRoot = Get-CustomFlutterRoot
    if (Test-Path -LiteralPath $destRoot) {
        Remove-Item -LiteralPath $destRoot -Recurse -Force
    }
    Remove-CustomUserPathEntry -Directory (Get-CustomFlutterBinDir)
}

# ---------------------------------------------------------------------------
# Classic Windows 10 Context Menu (via canonical reg.exe + Explorer restart)
# ---------------------------------------------------------------------------
function Test-CustomClassicContextMenu {
    if (-not (Test-Path -LiteralPath $Script:CustomClassicContextMenuPsKey)) {
        return $false
    }
    try {
        $key = Get-Item -LiteralPath $Script:CustomClassicContextMenuPsKey -ErrorAction Stop
        $val = $key.GetValue('')
        return ($null -ne $val -and [string]$val -eq '')
    } catch {
        return $false
    }
}

function Restart-CustomExplorer {
    try {
        Write-Host '  Restarting Windows Explorer to apply classic context menu immediately...' -ForegroundColor DarkGray
        Stop-Process -Name 'explorer' -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 900
        if (-not (Get-Process -Name 'explorer' -ErrorAction SilentlyContinue)) {
            Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe')
        }
    } catch {
        Write-Verbose "Could not restart Explorer: $($_.Exception.Message)"
    }
}

function Set-CustomClassicContextMenu {
    $regExe = Join-Path $env:SystemRoot 'System32\reg.exe'
    $result = Invoke-DevConfigNativeCommand -FilePath $regExe -Arguments @('add', $Script:CustomClassicContextMenuRegPath, '/f', '/ve')
    if ($result.ExitCode -ne 0) {
        throw "reg.exe failed to enable classic context menu (exit code $($result.ExitCode)): $($result.Output)"
    }
    Restart-CustomExplorer
}

function Remove-CustomClassicContextMenu {
    $regExe = Join-Path $env:SystemRoot 'System32\reg.exe'
    $result = Invoke-DevConfigNativeCommand -FilePath $regExe -Arguments @('delete', $Script:CustomClassicContextMenuRegRoot, '/f')
    if ($result.ExitCode -ne 0 -and (Test-Path -LiteralPath $Script:CustomClassicContextMenuPsKey)) {
        throw "reg.exe failed to restore Windows 11 context menu (exit code $($result.ExitCode)): $($result.Output)"
    }
    Restart-CustomExplorer
}

# ---------------------------------------------------------------------------
# Helpers for WSL Comfort Shell & Local AI scenarios
# ---------------------------------------------------------------------------
function Get-CustomRepoSrcRoot {
    # steps\ -> windows-dev-config\ -> src\
    $wdcDir = Split-Path -Parent $PSScriptRoot
    return (Split-Path -Parent $wdcDir)
}

function Get-CustomCompletionStampPath {
    param([Parameter(Mandatory)] [string] $Name)
    $dir = Join-Path $env:LOCALAPPDATA 'windevui.conf\completed'
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $safe = $Name -replace '[^a-zA-Z0-9._-]', '_'
    return (Join-Path $dir "$safe.done")
}

function Set-CustomCompletionStamp {
    param([Parameter(Mandatory)] [string] $Name)
    $stamp = Get-CustomCompletionStampPath -Name $Name
    [System.IO.File]::WriteAllText($stamp, (Get-Date -Format 'o'), [System.Text.UTF8Encoding]::new($false))
}

function Test-CustomCompletionStamp {
    param([Parameter(Mandatory)] [string] $Name)
    $stamp = Get-CustomCompletionStampPath -Name $Name
    return (Test-Path -LiteralPath $stamp)
}

function Invoke-CustomExtrasPhase {
    param(
        [hashtable] $WslComfortOptions = @{},
        [hashtable[]] $AiScenarios = @()
    )

    if ($Script:DevConfigAction -eq 'Uninstall') {
        $steps = @(
            New-DevConfigStep -Name 'Bun' -Description 'Uninstall Bun (~/.bun and PATH)' -BestEffort `
                -Check { -not (Test-CustomBunInstalled) } `
                -Apply { Uninstall-CustomBun }
            New-DevConfigStep -Name 'Flutter' -Description 'Uninstall Flutter SDK (%LOCALAPPDATA%\flutter and PATH)' -BestEffort `
                -Check { -not (Test-CustomFlutterInstalled) } `
                -Apply { Uninstall-CustomFlutter }
            New-DevConfigStep -Name 'ClassicContextMenu' -Description 'Restore Windows 11 modern right-click context menu' -BestEffort `
                -Check { -not (Test-CustomClassicContextMenu) } `
                -Apply { Remove-CustomClassicContextMenu }
        )
        Invoke-DevConfigSteps -Steps $steps
        return
    }

    $steps = @(
        New-DevConfigStep -Name 'Bun' -Description 'Install Bun via official installer (https://bun.sh/install.ps1)' -BestEffort `
            -Check { Test-CustomBunInstalled } `
            -Apply { Install-CustomBun }
        New-DevConfigStep -Name 'Flutter' -Description 'Install latest stable Flutter SDK from Google releases' -BestEffort `
            -Check { Test-CustomFlutterInstalled } `
            -Apply { Install-CustomFlutter }
        New-DevConfigStep -Name 'ClassicContextMenu' -Description 'Enable classic Windows 10 right-click context menu' -BestEffort `
            -Check { Test-CustomClassicContextMenu } `
            -Apply { Set-CustomClassicContextMenu }
        New-DevConfigStep -Name 'WslComfortShell' -Description 'Configure WSL Comfort Shell (zsh/bash, Starship, CLI tools)' -BestEffort `
            -Check { Test-CustomCompletionStamp -Name 'wsl-comfort' } `
            -Apply {
                param($Opts)
                $srcRoot = Get-CustomRepoSrcRoot
                $installer = Join-Path $srcRoot 'wsl-comfort\install.ps1'
                if (-not (Test-Path -LiteralPath $installer)) {
                    throw "WSL Comfort installer not found at $installer. Run from a full clone or setup-gui.ps1."
                }
                $invokeParams = @{ NonInteractive = $true }
                if ($Opts -and $Opts['Distro']) { $invokeParams['Distro'] = [string]$Opts['Distro'] }
                # Exact supported flags in src/wsl-comfort/comfort-shell-bootstrap.sh:
                #   --shell=zsh|bash, --no-prompt, --no-tools, --no-brew, --no-shims
                $bootstrapArgs = @()
                if ($Opts -and $Opts['Shell'])    { $bootstrapArgs += "--shell=$($Opts['Shell'])" }
                if ($Opts -and $Opts['NoPrompt']) { $bootstrapArgs += '--no-prompt' }
                if ($Opts -and $Opts['NoTools'])  { $bootstrapArgs += '--no-tools' }
                if ($Opts -and $Opts['NoBrew'])   { $bootstrapArgs += '--no-brew' }
                if ($Opts -and $Opts['NoShims'])  { $bootstrapArgs += '--no-shims' }
                if ($bootstrapArgs.Count -gt 0) { $invokeParams['BootstrapArgs'] = $bootstrapArgs }
                & $installer @invokeParams
                Set-CustomCompletionStamp -Name 'wsl-comfort'
            } `
            -ArgumentList @($WslComfortOptions)
    )

    foreach ($scenario in $AiScenarios) {
        if (-not $scenario -or -not $scenario['Id']) { continue }
        $scenarioId = [string]$scenario['Id']
        $stepName = "Ai_$($scenarioId -replace '[^a-zA-Z0-9]', '_')"
        $stampName = "ai-$scenarioId"
        $steps += New-DevConfigStep -Name $stepName -Description "Install AI workload: $scenarioId" -BestEffort `
            -Check {
                param($Item, $Stamp)
                Test-CustomCompletionStamp -Name $Stamp
            } `
            -Apply {
                param($Item, $Stamp)
                $srcRoot = Get-CustomRepoSrcRoot
                $id = [string]$Item['Id']
                $installer = Join-Path $srcRoot "Workloads\$id\install.ps1"
                if (-not (Test-Path -LiteralPath $installer)) {
                    throw "AI workload installer not found at $installer. Run from a full clone or setup-gui.ps1."
                }
                $invokeParams = @{}
                if ($Item['Backend'] -and $id -in @('local-ai', 'pytorch', 'llama.cpp')) {
                    $backend = [string]$Item['Backend']
                    # llama.cpp accepts SYCL instead of XPU for Intel GPU.
                    if ($id -eq 'llama.cpp' -and $backend -eq 'XPU') {
                        $backend = 'SYCL'
                    }
                    $invokeParams['Backend'] = $backend
                }
                if ($Item['Runtime'] -and $Item['Runtime'] -ne 'None' -and $id -eq 'local-ai') {
                    $invokeParams['Runtime'] = [string]$Item['Runtime']
                }
                if ($Item['RequireTriton'] -and $id -in @('local-ai', 'pytorch')) {
                    $invokeParams['RequireTriton'] = $true
                }
                & $installer @invokeParams
                Set-CustomCompletionStamp -Name $Stamp
            } `
            -ArgumentList @($scenario, $stampName)
    }

    Invoke-DevConfigSteps -Steps $steps
}
