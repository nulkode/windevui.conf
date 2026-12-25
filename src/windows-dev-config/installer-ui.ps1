<#
.SYNOPSIS
  windevui.conf -- Visual Studio Installer-style WinUI 3 Fluent GUI for Windows Developer Config.

.DESCRIPTION
  Uses WPF-UI 3.0.5 (single standalone Wpf.Ui.dll, zero transitive dependencies) so genuine
  WinUI 3 Fluent controls (FluentWindow, Mica backdrop, TitleBar, TextBox, Button, InfoBar,
  Badge, styled CheckBox/RadioButton/ComboBox/TabControl/ScrollBar) work out of the box on BOTH
  a fresh Windows 11 install (Windows PowerShell 5.1 / .NET Framework 4.8) and PowerShell 7+.

  All brand logos are authentic official SVGs loaded from assets\icons-wpf.xaml.
  Covers 100% of microsoft/WindowsDeveloperConfig granularly without modifying upstream files.
#>

[CmdletBinding()]
param(
    [string] $ConfigFile,
    [ValidateSet('Full', 'Uninstall')] [string] $Action = 'Full',
    [switch] $Silent,
    [switch] $Mock
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

# The launcher owns a separate console. Preserve fatal diagnostics before it exits,
# even if the failure occurs before WPF or the normal installer logs are available.
trap {
    $fatal = $_
    $details = @(
        ('windevui.conf failed: ' + $fatal.ToString())
        $fatal.Exception.ToString()
        if ($fatal.InvocationInfo) { $fatal.InvocationInfo.PositionMessage }
        $fatal.ScriptStackTrace
    ) -join [Environment]::NewLine

    [Console]::Error.WriteLine($details)
    try {
        $logDir = [IO.Path]::Combine($env:LOCALAPPDATA, 'windevui.conf', 'logs')
        $null = [IO.Directory]::CreateDirectory($logDir)
        $logName = 'installer-fatal-{0}-{1}.txt' -f [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmssfff'), $PID
        $logPath = [IO.Path]::Combine($logDir, $logName)
        [IO.File]::WriteAllText($logPath, $details)
        [Console]::Error.WriteLine("Error log: $logPath")
    } catch {
        [Console]::Error.WriteLine("Unable to save the error log: $($_.Exception.Message)")
    }

    if (-not $Silent -and -not [Console]::IsInputRedirected) {
        [Console]::WriteLine('Press Enter to close this window.')
        $null = [Console]::ReadLine()
    }
    break
}

$ScriptDir            = $PSScriptRoot
$DevConfigScript      = Join-Path $ScriptDir 'dev-config.ps1'
$DefaultSelectionPath = Join-Path $ScriptDir 'windevui-selection.json'
$IconsXamlPath        = Join-Path $ScriptDir 'assets\icons-wpf.xaml'

if (-not (Test-Path -LiteralPath $DevConfigScript)) {
    throw "dev-config.ps1 not found next to installer-ui.ps1 ($DevConfigScript)."
}

function Format-ProcessArgument {
    param([Parameter(Mandatory)] [AllowEmptyString()] [string] $Value)
    if ($Value -eq '') { return '""' }
    if ($Value -notmatch '[\s"]') { return $Value }
    $escaped = $Value -replace '(\\*)"', '$1$1\"'
    $escaped = $escaped -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}

function Get-RealPwshPath {
    # Reuse the running PowerShell 7 installation, including Microsoft Store builds.
    if ($PSVersionTable.PSEdition -eq 'Core' -and $PSVersionTable.PSVersion.Major -ge 7) {
        $currentExe = Join-Path $PSHOME 'pwsh.exe'
        if (Test-Path -LiteralPath $currentExe -PathType Leaf) { return $currentExe }
    }

    $candidates = @()
    $cmd = Get-Command 'pwsh.exe' -CommandType Application -ErrorAction SilentlyContinue
    if ($cmd) { $candidates += $cmd.Source }
    if ($env:ProgramFiles) {
        $candidates += (Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe')
    }
    foreach ($p in ($candidates | Select-Object -Unique)) {
        if ($p -and (Test-Path -LiteralPath $p -PathType Leaf)) {
            $item = Get-Item -LiteralPath $p -ErrorAction SilentlyContinue
            # Skip 0-byte WindowsApps Store execution aliases.
            if ($item -and $item.Length -gt 0) {
                return $item.FullName
            }
        }
    }
    return $null
}

# Keep in sync with the standalone setup-gui.ps1 launcher.
# Windows PowerShell must not inherit PowerShell 7's module search paths
# when started through Start-Process (PowerShell/PowerShell#27774).
function Start-WindevuiPowerShell {
    param(
        [Parameter(Mandatory)] [string] $FilePath,
        [Parameter(Mandatory)] [string] $ArgumentList,
        [Parameter(Mandatory)] [string] $WorkingDirectory,
        [switch] $PassThru
    )

    $resetModulePath = $PSVersionTable.PSEdition -eq 'Core' -and
        [System.IO.Path]::GetFileName($FilePath) -ieq 'powershell.exe'
    $originalModulePath = $env:PSModulePath
    try {
        if ($resetModulePath) {
            Remove-Item Env:\PSModulePath -ErrorAction SilentlyContinue
        }
        Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -WorkingDirectory $WorkingDirectory -PassThru:$PassThru
    } finally {
        if ($resetModulePath) {
            $env:PSModulePath = $originalModulePath
        }
    }
}

function Get-PersistentLogsDir {
    $dir = Join-Path $env:LOCALAPPDATA 'windevui.conf\logs'
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    return $dir
}

function Sync-DevConfigLogsToArchive {
    $logsDir = Get-PersistentLogsDir
    $liveLog = Join-Path $ScriptDir 'custom-log.txt'
    if (Test-Path -LiteralPath $liveLog -PathType Leaf) {
        $item = Get-Item -LiteralPath $liveLog -ErrorAction SilentlyContinue
        if ($item -and $item.Length -gt 0) {
            $stamp = $item.LastWriteTime.ToString('yyyyMMdd-HHmmss')
            $archived = Join-Path $logsDir "custom-log-$stamp.txt"
            if (-not (Test-Path -LiteralPath $archived)) {
                Copy-Item -LiteralPath $liveLog -Destination $archived -Force -ErrorAction SilentlyContinue
            }
            Copy-Item -LiteralPath $liveLog -Destination (Join-Path $logsDir 'latest.txt') -Force -ErrorAction SilentlyContinue
            return $liveLog
        }
    }
    $latestArchived = Get-ChildItem -LiteralPath $logsDir -Filter '*.txt' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($latestArchived) { return $latestArchived.FullName }
    return $null
}

function Invoke-DevConfigCustomRun {
    param(
        [Parameter(Mandatory)] [string] $SelectionPath,
        [ValidateSet('Full', 'Uninstall')] [string] $RunAction = 'Full'
    )
    if ($SelectionPath -ne $DefaultSelectionPath) {
        Copy-Item -LiteralPath $SelectionPath -Destination $DefaultSelectionPath -Force
    }
    # Preserve any prior run's log in %LOCALAPPDATA%\windevui.conf\logs before starting a new run.
    $null = Sync-DevConfigLogsToArchive
    $winPs = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $shellExe = if ($RunAction -eq 'Uninstall') {
        $winPs
    } else {
        $pwsh = Get-RealPwshPath
        if ($pwsh) { $pwsh } else { $winPs }
    }
    $rawArgs = @(
        '-NoProfile'
        '-ExecutionPolicy', 'Bypass'
        '-File', $DevConfigScript
        '-Workload', 'custom'
        '-Action', $RunAction
        '-AllowUnsigned'
    )
    $argString = ($rawArgs | ForEach-Object { Format-ProcessArgument $_ }) -join ' '
    $prevEnvOverride = $env:WINDEVUI_CONFIG_PATH
    try {
        Remove-Item Env:\WINDEVUI_CONFIG_PATH -ErrorAction SilentlyContinue
        $proc = Start-WindevuiPowerShell -FilePath $shellExe -ArgumentList $argString -WorkingDirectory $ScriptDir -PassThru
    } finally {
        if ($null -ne $prevEnvOverride) { $env:WINDEVUI_CONFIG_PATH = $prevEnvOverride }
    }
    if ($proc) {
        # Cache handle early so Windows PowerShell 5.1 can reliably inspect ExitCode after exit.
        try { $null = $proc.Handle } catch {}
    }
    return $proc
}

function Test-DevConfigMutexHeld {
    $mutex = $null
    try {
        $mutex = [System.Threading.Mutex]::OpenExisting('Global\WindowsDevConfigSetup')
        $acquired = $false
        try {
            $acquired = $mutex.WaitOne(0)
        } catch [System.Threading.AbandonedMutexException] {
            $acquired = $true
        }
        if ($acquired) {
            try { $mutex.ReleaseMutex() } catch {}
            return $false
        }
        return $true
    } catch [System.UnauthorizedAccessException] {
        # An elevated worker owns the Global mutex; non-elevated callers cannot open it, which proves it is active.
        return $true
    } catch [System.Threading.WaitHandleCannotBeOpenedException] {
        return $false
    } catch {
        return $false
    } finally {
        if ($mutex) { $mutex.Dispose() }
    }
}

if ($Silent) {
    $cfg = if ($ConfigFile) { $ConfigFile } else { $DefaultSelectionPath }
    if (-not (Test-Path -LiteralPath $cfg)) {
        throw "Config file not found: $cfg"
    }
    $proc = Invoke-DevConfigCustomRun -SelectionPath $cfg -RunAction $Action
    if (-not $proc) { exit 1 }
    $proc.WaitForExit()
    exit $proc.ExitCode
}

# WPF requires an STA thread; relaunch in STA if needed (with safely quoted paths).
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA) {
    $selfExe = (Get-Process -Id $PID).Path
    $rawArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Action', $Action)
    if ($ConfigFile) { $rawArgs += @('-ConfigFile', $ConfigFile) }
    if ($Mock) { $rawArgs += '-Mock' }
    $argString = ($rawArgs | ForEach-Object { Format-ProcessArgument $_ }) -join ' '
    Start-WindevuiPowerShell -FilePath $selfExe -ArgumentList $argString -WorkingDirectory $ScriptDir
    exit 0
}

# ---------------------------------------------------------------------------
# Bootstrap single-DLL WPF-UI 3.0.5 (MIT, zero transitive dependencies)
# Works identically on fresh Windows 11 (PS 5.1 / .NET 4.8) and PowerShell 7+
# ---------------------------------------------------------------------------
function Initialize-WpfUiLibrary {
    $version = '3.0.5'
    $nupkgUrl = "https://api.nuget.org/v3-flatcontainer/wpf-ui/$version/wpf-ui.$version.nupkg"
    $expectedSha256 = '7ED904F4D64D6762BD0D12CD54C6E0293F9B1BFC4A468A6C8388D920626C94D7'
    $tfm = if ($PSVersionTable.PSEdition -eq 'Core') { 'net8.0-windows7.0' } else { 'net472' }

    $cacheDir = Join-Path $env:LOCALAPPDATA "windevui.conf\lib\wpf-ui-$version\$tfm"
    $dllPath  = Join-Path $cacheDir 'Wpf.Ui.dll'

    if (-not (Test-Path -LiteralPath $dllPath -PathType Leaf)) {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
        $tmpPkg = Join-Path $env:TEMP ("wpf-ui-$version-" + [guid]::NewGuid().ToString('N') + '.zip')
        try {
            Write-Host "Downloading WPF-UI $version (5.4 MB, cached once for WinUI 3 Fluent UI)..." -ForegroundColor Cyan
            $ProgressPreference = 'SilentlyContinue'
            Invoke-WebRequest -Uri $nupkgUrl -OutFile $tmpPkg -UseBasicParsing -TimeoutSec 120
            $actualHash = (Get-FileHash -LiteralPath $tmpPkg -Algorithm SHA256).Hash
            if ($actualHash -ne $expectedSha256) {
                throw "WPF-UI package hash mismatch (expected $expectedSha256, got $actualHash)."
            }
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $zip = [System.IO.Compression.ZipFile]::OpenRead($tmpPkg)
            try {
                $entryPath = "lib/$tfm/Wpf.Ui.dll"
                $entry = $zip.GetEntry($entryPath)
                if (-not $entry) {
                    throw "Entry '$entryPath' not found inside WPF-UI $version package."
                }
                [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $dllPath, $true)
            } finally {
                $zip.Dispose()
            }
        } finally {
            Remove-Item -LiteralPath $tmpPkg -Force -ErrorAction SilentlyContinue
        }
    }

    try { Unblock-File -LiteralPath $dllPath -ErrorAction SilentlyContinue } catch {}
    Add-Type -LiteralPath $dllPath
}

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms

Initialize-WpfUiLibrary

# Guarded process-wide Application singleton so ComboBox popups, ToolTips, ContextMenus,
# ScrollBars, and dialogs inherit WPF-UI's WinUI 3 Dark theme cleanly across repeated runs.
if (-not [System.Windows.Application]::Current) {
    $app = [System.Windows.Application]::new()
    $app.ShutdownMode = [System.Windows.ShutdownMode]::OnExplicitShutdown
}
$appResources = [System.Windows.Application]::Current.Resources
$hasWpfUiDict = $false
foreach ($md in $appResources.MergedDictionaries) {
    if ($md -is [Wpf.Ui.Markup.ControlsDictionary]) { $hasWpfUiDict = $true; break }
}
if (-not $hasWpfUiDict) {
    $themesDict = [Wpf.Ui.Markup.ThemesDictionary]::new()
    $themesDict.Theme = [Wpf.Ui.Appearance.ApplicationTheme]::Dark
    $controlsDict = [Wpf.Ui.Markup.ControlsDictionary]::new()
    $appResources.MergedDictionaries.Add($themesDict)
    $appResources.MergedDictionaries.Add($controlsDict)
}
[Wpf.Ui.Appearance.ApplicationThemeManager]::Apply(
    [Wpf.Ui.Appearance.ApplicationTheme]::Dark,
    [Wpf.Ui.Controls.WindowBackdropType]::Mica,
    $true
)

# Load authentic official SVG vector resources generated verbatim from upstream brand SVGs.
$IconsDict = $null
if (Test-Path -LiteralPath $IconsXamlPath -PathType Leaf) {
    $iconXml = [System.IO.File]::ReadAllText($IconsXamlPath, [System.Text.Encoding]::ASCII)
    $iconReader = New-Object System.Xml.XmlNodeReader ([xml]$iconXml)
    $IconsDict = [System.Windows.Markup.XamlReader]::Load($iconReader)
    $appResources.MergedDictionaries.Add($IconsDict)
}

function Write-Utf8NoBom {
    param(
        [Parameter(Mandatory)] [string] $Path,
        [Parameter(Mandatory)] [string] $Content
    )
    [System.IO.File]::WriteAllText($Path, $Content, [System.Text.UTF8Encoding]::new($false))
}

. (Join-Path $ScriptDir 'steps\_windevui-compat.ps1')
$Script:HostContext = Get-WindevuiHostContext
$Script:ImportCompatibilityNotice = ''

# ---------------------------------------------------------------------------
# Catalog metadata (100% Microsoft WindowsDeveloperConfig + Community Extras)
# Note: Package order here determines install order (VCRedist before UV, large IDEs last).
# ---------------------------------------------------------------------------
$Catalog = @{
    Packages = @(
        # Terminals & Shell
        @{ Id = 'Terminal';            Name = 'Windows Terminal';               Group = 'Terminals & Shell'; Desc = 'Microsoft.WindowsTerminal: Modern tabbed terminal';                    Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'IntelligentTerminal'; Name = 'Intelligent Terminal';           Group = 'Terminals & Shell'; Desc = 'Microsoft.IntelligentTerminal: Experimental AI-integrated terminal';   Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'PowerShell';          Name = 'PowerShell 7';                   Group = 'Terminals & Shell'; Desc = 'Microsoft.PowerShell: Cross-platform PowerShell 7';                    Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'Coreutils';           Name = 'Coreutils for Windows';          Group = 'Terminals & Shell'; Desc = 'Microsoft.Coreutils: Native UNIX commands (ls, grep, cat, find...)';   Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'OhMyPosh';            Name = 'Oh My Posh';                     Group = 'Terminals & Shell'; Desc = 'JanDeDobbeleer.OhMyPosh: Prompt theme engine';                         Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'PowerToys';           Name = 'Microsoft PowerToys';            Group = 'Terminals & Shell'; Desc = 'Microsoft.PowerToys: FancyZones, Command Palette, Color Picker...';    Default = $true;  MsFull = $true;  MsStd = $true; Large = $true }
        @{ Id = 'VCRedist';            Name = 'Visual C++ Redistributable';     Group = 'Terminals & Shell'; Desc = 'Microsoft.VCRedist.2015+ (x64/ARM64): Native C/C++ runtime';           Default = $true;  MsFull = $true;  MsStd = $true; KeepOnUninstall = $true }

        # Git, Cloud & CLIs
        @{ Id = 'Git';                 Name = 'Git';                            Group = 'Git, Cloud & CLIs'; Desc = 'Git.Git: Distributed version control';                                 Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'GitHubCLI';           Name = 'GitHub CLI (gh)';                Group = 'Git, Cloud & CLIs'; Desc = 'GitHub.cli: Official GitHub command-line tool';                        Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'AzureCLI';            Name = 'Azure CLI (az)';                 Group = 'Git, Cloud & CLIs'; Desc = 'Microsoft.AzureCLI: Manage Azure resources from CLI';                  Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'GitHubCopilot';       Name = 'GitHub Copilot CLI';             Group = 'Git, Cloud & CLIs'; Desc = 'GitHub.Copilot: GitHub Copilot in the terminal';                       Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'winappCli';           Name = 'Windows App CLI (winapp)';       Group = 'Git, Cloud & CLIs'; Desc = 'Microsoft.WinAppCli: Build & package WinUI / MSIX apps from CLI';      Default = $false; MsFull = $true;  MsStd = $true }

        # Runtimes & SDKs
        @{ Id = 'Python';              Name = 'Python 3.14 (pymanager)';        Group = 'Runtimes & SDKs';   Desc = 'Python.PythonInstallManager + Python 3.14 runtime on PATH';              Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'UV';                  Name = 'uv (Python package manager)';    Group = 'Runtimes & SDKs';   Desc = 'astral-sh.uv: Ultra-fast Rust Python package & venv manager';          Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'nvmForNode';          Name = 'nvm for Windows';                Group = 'Runtimes & SDKs';   Desc = 'CoreyButler.NVMforWindows: Manage multiple Node.js versions';          Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'NodeJS';              Name = 'Node.js LTS';                    Group = 'Runtimes & SDKs';   Desc = 'OpenJS.NodeJS.LTS: Standalone Node.js LTS runtime';                    Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'DotnetSdk';           Name = '.NET SDK 10';                    Group = 'Runtimes & SDKs';   Desc = 'Microsoft.DotNet.SDK.10: C#, F#, ASP.NET & WinUI SDK';                 Default = $false; MsFull = $true;  MsStd = $true; Large = $true }
        @{ Id = 'Go';                  Name = 'Go';                             Group = 'Runtimes & SDKs';   Desc = 'GoLang.Go: Go programming language toolchain';                         Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'Rustup';              Name = 'Rustup';                         Group = 'Runtimes & SDKs';   Desc = 'Rustlang.Rustup: Rust toolchain installer (rustc, cargo)';             Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'Java';                Name = 'OpenJDK 25 LTS (Microsoft)';     Group = 'Runtimes & SDKs';   Desc = 'Microsoft.OpenJDK.25: Java 25 LTS JDK';                                Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'Php';                 Name = 'PHP 8.5';                        Group = 'Runtimes & SDKs';   Desc = 'PHP.PHP.8.5: PHP runtime & CLI';                                       Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'Sqlcmd';              Name = 'sqlcmd';                         Group = 'Runtimes & SDKs';   Desc = 'Microsoft.Sqlcmd: SQL Server command-line utility';                    Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'SQLServerDeveloper';  Name = 'SQL Server 2025 Developer';      Group = 'Runtimes & SDKs';   Desc = 'Microsoft.SQLServer.2025.Developer: Local SQL Server engine';          Default = $false; MsFull = $false; MsStd = $false; Large = $true }

        # Editors & IDEs (kept last so quick packages finish first)
        @{ Id = 'VSCode';                Name = 'Visual Studio Code';             Group = 'Editors & IDEs';  Desc = 'Microsoft.VisualStudioCode: Lightweight extensible code editor';       Default = $true;  MsFull = $true;  MsStd = $true; Large = $true }
        @{ Id = 'SSMS';                  Name = 'SQL Server Management Studio 22'; Group = 'Editors & IDEs'; Desc = 'Microsoft.SQLServerManagementStudio.22: SQL Server GUI IDE';           Default = $false; MsFull = $false; MsStd = $false; Large = $true }
        @{ Id = 'VisualStudioCommunity'; Name = 'Visual Studio Community 2026';   Group = 'Editors & IDEs';  Desc = 'Microsoft.VisualStudio.Community: Full IDE + VS Installer (multi-GB)'; Default = $false; MsFull = $false; MsStd = $false; Large = $true }
    )

    # Community Runtimes & SDKs + AI Coding Agents (kept in ExtraPackages for custom.ps1 routing)
    ExtraPackages = @(
        @{ Id = 'Bun';        Name = 'Bun';          Group = 'Runtimes & SDKs';  Badge = 'Installer'; Desc = 'Official Bun Windows installer (bun.sh/install.ps1): JS/TS runtime & bundler'; Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'Flutter';    Name = 'Flutter SDK';  Group = 'Runtimes & SDKs';  Badge = 'Archive';   Desc = 'Official Google Flutter stable SDK (%LOCALAPPDATA%\flutter + PATH)';             Default = $false; MsFull = $false; MsStd = $false; Large = $true }
        @{ Id = 'Codex';      Name = 'Codex CLI';    Group = 'AI Coding Agents'; Badge = 'WinGet';    Desc = 'OpenAI.Codex: OpenAI coding agent CLI for the terminal';                         Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'OpenCode';   Name = 'OpenCode CLI'; Group = 'AI Coding Agents'; Badge = 'WinGet';    Desc = 'Anomaly.OpenCode: Open-source multi-provider AI coding agent CLI';               Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'T3Code';     Name = 'T3 Code';      Group = 'AI Coding Agents'; Badge = 'WinGet';    Desc = 'T3Tools.T3Code: Multi-agent coding desktop app & orchestrator';                  Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'Cursor';     Name = 'Cursor';       Group = 'AI Coding Agents'; Badge = 'WinGet';    Desc = 'Anysphere.Cursor: AI-first code editor built on VS Code';                        Default = $false; MsFull = $false; MsStd = $false; Large = $true }
        @{ Id = 'ClaudeCode'; Name = 'Claude Code';  Group = 'AI Coding Agents'; Badge = 'WinGet';    Desc = 'Anthropic.ClaudeCode: Anthropic agentic coding CLI in your terminal';            Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'Zed';        Name = 'Zed';          Group = 'Editors & IDEs';   Badge = 'WinGet';    Desc = 'ZedIndustries.Zed: High-performance Rust code editor';                            Default = $false; MsFull = $false; MsStd = $false }
    )

    VisualStudioComponents = @(
        @{ Id = 'Microsoft.VisualStudio.Workload.ManagedDesktop';               Name = 'VS Workload: .NET Desktop Development';          Desc = 'WinForms, WPF & .NET desktop tooling in Visual Studio Community 2026'; Default = $false }
        @{ Id = 'Microsoft.VisualStudio.Workload.Universal';                    Name = 'VS Workload: WinUI / Windows App Development';   Desc = 'Universal / WinUI 3 application development workload';                 Default = $false }
        @{ Id = 'Microsoft.VisualStudio.Component.WindowsAppSdkSupport.CSharp'; Name = 'VS Component: Windows App SDK (C#)';             Desc = 'C# templates & tooling for WinUI 3';                                   Default = $false }
        @{ Id = 'Microsoft.VisualStudio.Workload.NativeDesktop';                Name = 'VS Workload: Desktop development with C++';      Desc = 'C++ desktop workload (required by Rust MSVC linker & Flutter desktop)'; Default = $false }
        @{ Id = 'MSVC_ARCH_AUTO';                                               Name = 'VS Component: MSVC Build Tools (x64/ARM64)';     Desc = 'Architecture-matched MSVC C++ compiler & linker';                      Default = $false }
        @{ Id = 'Microsoft.VisualStudio.Component.Windows11SDK.26100';          Name = 'VS Component: Windows 11 SDK (26100)';           Desc = 'Windows 11 native headers & libraries';                                Default = $false }
    )

    VSCodeExtensions = @(
        @{ Id = 'ms-vscode.powershell';                  Name = 'VS Code: PowerShell';            Desc = 'Official PowerShell language support & debugging';      Default = $false }
        @{ Id = 'pspester.pester-test';                  Name = 'VS Code: Pester Tests';          Desc = 'Pester test runner integration for PowerShell';         Default = $false }
        @{ Id = 'ms-mssql.sql-database-projects-vscode'; Name = 'VS Code: SQL Database Projects'; Desc = 'SQL Server Database Projects extension';                Default = $false }
        @{ Id = 'Dart-Code.dart-code';                   Name = 'VS Code: Dart';                  Desc = 'Official Dart language support for VS Code';            Default = $false; IsExtra = $true }
        @{ Id = 'Dart-Code.flutter';                     Name = 'VS Code: Flutter';               Desc = 'Official Flutter support & debugging for VS Code';      Default = $false; IsExtra = $true }
    )

    DevExtras = @(
        @{ Id = 'TypeScriptCompiler'; Name = 'Global TypeScript Compiler (tsc)'; Desc = 'Installs typescript globally via npm';                      Default = $false }
        @{ Id = 'RustToolchain';      Name = 'Rust Stable Toolchain';            Desc = 'Runs rustup default stable after installing rustup';        Default = $false }
        @{ Id = 'PSScriptAnalyzer';   Name = 'PSScriptAnalyzer Settings';        Desc = 'Configures PowerShell script analyzer defaults in VS Code'; Default = $false }
    )

    SystemTweaks = @(
        @{ Id = 'LongPaths';     Name = 'Enable Win32 Long Paths';     Scope = 'HKLM'; Desc = 'Removes the 260-character file path limit (LongPathsEnabled=1)';       Default = $true;  MsFull = $true; MsStd = $true }
        @{ Id = 'Sudo';          Name = 'Enable Sudo (Inline Mode)';   Scope = 'HKLM'; Desc = 'Run elevated commands inline inside the same terminal (Enabled=3)';     Default = $true;  MsFull = $true; MsStd = $false }
        @{ Id = 'DeveloperMode'; Name = 'Enable Developer Mode';       Scope = 'HKLM'; Desc = 'Unprivileged symlinks, app sideloading & dev features';                 Default = $true;  MsFull = $true; MsStd = $false }
        @{ Id = 'RemoteDesktop'; Name = 'Enable Remote Desktop (RDP)'; Scope = 'HKLM'; Desc = 'Sets fDenyTSConnections=0 (firewall rule stays unchanged)';             Default = $false; MsFull = $true; MsStd = $false }
    )

    ExplorerTweaks = @(
        @{ Id = 'ShowFileExtensions'; Name = 'Show file extensions';                  Scope = 'HKCU'; Desc = 'Always show known file extensions (HideFileExt=0)';           Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'ShowHiddenFiles';    Name = 'Show hidden files and folders';         Scope = 'HKCU'; Desc = 'Display hidden items in File Explorer (Hidden=1)';            Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'FullPathTitlebar';   Name = 'Show full path in title bar';           Scope = 'HKCU'; Desc = 'Display full directory path in Explorer title bar';           Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'OpenThisPC';         Name = 'Open File Explorer to This PC';         Scope = 'HKCU'; Desc = 'Launch Explorer to This PC instead of Home (LaunchTo=1)';     Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'FrequentFolders';    Name = 'Hide frequent folders in Quick Access'; Scope = 'HKCU'; Desc = 'Sets ShowFrequent=0';                                         Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'FrequentFiles';      Name = 'Hide recent files in Quick Access';     Scope = 'HKCU'; Desc = 'Sets ShowRecent=0';                                           Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'RecommendedFiles';   Name = 'Hide cloud / recommended files';        Scope = 'HKCU'; Desc = 'Sets ShowCloudFilesInQuickAccess=0';                          Default = $true; MsFull = $true; MsStd = $false }
        @{ Id = 'TipsOff';            Name = 'Disable OneDrive / sync provider tips'; Scope = 'HKCU'; Desc = 'Sets ShowSyncProviderNotifications=0';                        Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'DetailsContainer';   Name = 'Configure Explorer Details pane';       Scope = 'HKCU'; Desc = 'Sets DetailsContainer binary state';                          Default = $true; MsFull = $true; MsStd = $true }
    )

    ExplorerExtras = @(
        @{ Id = 'ClassicContextMenu'; Name = 'Classic Windows 10 right-click context menu'; Scope = 'HKCU'; Desc = 'Restores full right-click menu without clicking "Show more options" (CLSID {86ca1aa0-...})'; Default = $true; MsFull = $false; MsStd = $false }
    )

    TaskbarTweaks = @(
        @{ Id = 'EndTask';                   Name = '"End Task" on taskbar right-click';    Scope = 'HKCU';   Desc = 'Adds quick End Task option to taskbar context menu';                  Default = $true;  MsFull = $true; MsStd = $true }
        @{ Id = 'StartRecommendations';      Name = 'Disable Start menu recommendations';   Scope = 'HKCU';   Desc = 'Turns off promoted/Iris recommendations in Start';                    Default = $true;  MsFull = $true; MsStd = $true }
        @{ Id = 'StartAccountNotifications'; Name = 'Disable Start account notifications';  Scope = 'HKCU';   Desc = 'Hides Microsoft account badges/nag prompts in Start';                 Default = $true;  MsFull = $true; MsStd = $true }
        @{ Id = 'BluetoothOff';              Name = 'Hide Bluetooth tray icon';             Scope = 'HKCU';   Desc = 'Removes Bluetooth icon from the notification area';                   Default = $true;  MsFull = $true; MsStd = $false }
        @{ Id = 'WebSearchOff';              Name = 'Disable web search in Start/Search';   Scope = 'Policy'; Desc = 'Stops Bing web results in Windows Search box';                        Default = $true;  MsFull = $true; MsStd = $false }
        @{ Id = 'SearchHighlightOff';        Name = 'Disable Search highlights';            Scope = 'HKCU';   Desc = 'Turns off daily illustrations/highlights in the search box';          Default = $true;  MsFull = $true; MsStd = $false }
        @{ Id = 'WidgetServiceOff';          Name = 'Disable Windows Widgets';              Scope = 'Policy'; Desc = 'Turns off Widgets / News & Interests via OS policy';                  Default = $true;  MsFull = $true; MsStd = $false }
        @{ Id = 'DoNotDisturb';              Name = 'Global Do Not Disturb (all toasts off)'; Scope = 'HKCU'; Desc = 'Disables ALL Windows toast notifications globally until re-enabled'; Default = $false; MsFull = $true; MsStd = $false }
    )

    EdgeTweaks = @(
        @{ Id = 'EdgeNewTab'; Name = 'Blank Edge new tab page (about:blank)'; Scope = 'Policy'; Desc = 'Sets Edge policy NewTabPageLocation=about:blank'; Default = $false; MsFull = $true; MsStd = $false }
        @{ Id = 'EdgeOOBE';   Name = 'Skip Edge first-run experience';        Scope = 'Policy'; Desc = 'Sets Edge policy HideFirstRunExperience=1';       Default = $false; MsFull = $true; MsStd = $false }
    )

    Fonts = @(
        @{ Id = 'CascadiaFonts';       Name = 'Install Cascadia Code & Mono Nerd Fonts'; Scope = 'HKLM'; Desc = 'Installs CascadiaCodeNF.ttf & CascadiaMonoNF.ttf (v2407.24) system-wide'; Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'CascadiaDefaultFont'; Name = 'Set Cascadia Mono NF as Terminal font';   Scope = 'HKCU'; Desc = 'Schedules RunOnce update for Windows Terminal on next sign-in';             Default = $true; MsFull = $true; MsStd = $true }
    )

    Terminal = @(
        @{ Id = 'DarkTheme';         Name = 'Enable Dark Mode (Apps & System)';             Scope = 'HKCU'; Desc = 'Sets AppsUseLightTheme=0 and SystemUsesLightTheme=0';     Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'Ps7DefaultProfile'; Name = 'Set PowerShell 7 as default Terminal profile'; Scope = 'JSON'; Desc = 'Updates Windows Terminal settings.json (backs up .bak)'; Default = $true; MsFull = $true; MsStd = $true }
    )

    PowerShellProfile = @(
        @{ Id = 'OhMyPoshProfile'; Name = 'Configure Oh My Posh + UTF-8 in $PROFILE'; Scope = 'PS7'; Desc = 'Initializes Oh My Posh in Terminal/non-elevated PS7 sessions + UTF-8 I/O'; Default = $true; MsFull = $true; MsStd = $true }
    )

    Copilot = @(
        @{ Id = 'GitHubCopilotProfile'; Name = 'Add GitHub Copilot profile to Windows Terminal'; Scope = 'JSON'; Desc = 'Creates a Windows Terminal fragment launching Copilot CLI'; Default = $false; MsFull = $true; MsStd = $true }
        @{ Id = 'WinUITemplates';       Name = 'Install WinUI dotnet-new templates';             Scope = 'CLI';  Desc = 'Installs Microsoft.WindowsAppSDK.WinUI.CSharp.Templates';   Default = $false; MsFull = $true; MsStd = $false }
        @{ Id = 'WinSkillsMarketplace'; Name = 'Register win-dev-skills Copilot marketplace';    Scope = 'CLI';  Desc = 'Adds microsoft/win-dev-skills to GitHub Copilot CLI';       Default = $false; MsFull = $true; MsStd = $true }
        @{ Id = 'WinUIPlugin';          Name = 'Install WinUI Copilot plugin';                   Scope = 'CLI';  Desc = 'Installs winui@win-dev-skills plugin in Copilot CLI';       Default = $false; MsFull = $true; MsStd = $true }
    )

    Wsl = @(
        @{ Id = 'WslComponents'; Name = 'Install WSL platform components'; Scope = 'HKLM'; Desc = 'Enables VirtualMachinePlatform & WSL features (may require 1 reboot)';  Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'WslUbuntu';     Name = 'Install Ubuntu distribution';     Scope = 'WSL';  Desc = 'Installs default Ubuntu distro and suppresses its first-run welcome';  Default = $true; MsFull = $true; MsStd = $true }
    )

    AiScenarios = @(
        @{ Id = 'local-ai';  Name = 'Local AI (Auto GPU + PyTorch)'; Desc = 'Detects GPU, installs matching PyTorch + Triton + optional runtime'; Logo = 'Logo_LocalAI' }
        @{ Id = 'pytorch';   Name = 'PyTorch (Standalone Venv)';     Desc = 'Contained PyTorch for CUDA, ROCm, Intel XPU, or CPU';                Logo = 'Logo_PyTorch' }
        @{ Id = 'cuda';      Name = 'NVIDIA CUDA Toolkit';           Desc = 'CUDA Toolkit + MSVC with compiled GPU kernel smoke test';            Logo = 'Logo_Cuda' }
        @{ Id = 'rocm';      Name = 'AMD ROCm / HIP SDK';            Desc = 'AMD ROCm Core SDK + hipcc for supported AMD GPUs';                   Logo = 'Logo_Rocm' }
        @{ Id = 'intel-ai';  Name = 'Intel AI (OpenVINO)';           Desc = 'Intel OpenVINO for CPU/GPU/NPU inference';                           Logo = 'Logo_IntelAI' }
        @{ Id = 'ollama';    Name = 'Ollama';                        Desc = 'Local LLM runtime + qwen3:0.6b verification model';                  Logo = 'Logo_Ollama' }
        @{ Id = 'llama.cpp'; Name = 'llama.cpp';                     Desc = 'Hardware-matched llama.cpp (CUDA/ROCm/Vulkan/SYCL/CPU)';             Logo = 'Logo_LlamaCpp' }
        @{ Id = 'foundry';   Name = 'Foundry Local (Windows ML)';    Desc = 'Microsoft Foundry Local runtime (Windows 11 24H2+)';                 Logo = 'Logo_Foundry' }
    )
}

# Workload cards (Visual Studio Installer style) using ONLY real official brand SVG resources
$WorkloadCards = @(
    # Core Workstation
    @{
        Id = 'wl_base'; Group = 'Core Workstation'; Name = 'Base Dev Essentials'; Logo = 'Logo_Windows11'
        Desc = 'Windows Terminal, PowerShell 7, Git, GitHub CLI, Coreutils, Oh My Posh & PowerToys.'
        Default = $true
        Packages = @('Terminal', 'PowerShell', 'Git', 'GitHubCLI', 'Coreutils', 'OhMyPosh', 'PowerToys', 'VCRedist')
    }
    @{
        Id = 'wl_wsl'; Group = 'Core Workstation'; Name = 'WSL + Ubuntu'; Logo = 'Logo_Ubuntu'
        Desc = 'Windows Subsystem for Linux platform, Ubuntu distro, and automatic reboot/resume.'
        Default = $true
        Wsl = @('WslComponents', 'WslUbuntu')
    }
    @{
        Id = 'wl_wsl_comfort'; Group = 'Core Workstation'; Name = 'WSL Comfort Shell'; Logo = 'Logo_Starship'
        Desc = 'Ubuntu shell setup: zsh/bash, Starship prompt, fzf/rg/fd/bat/eza/zoxide, Homebrew & Terminal theme.'
        Default = $false
        EnableWslComfort = $true
        Wsl = @('WslComponents', 'WslUbuntu')
    }
    @{
        Id = 'wl_vscode'; Group = 'Core Workstation'; Name = 'Visual Studio Code'; Logo = 'Logo_VSCode'
        Desc = 'Lightweight, extensible code editor.'
        Default = $true
        Packages = @('VSCode')
    }
    @{
        Id = 'wl_zed'; Group = 'Core Workstation'; Name = 'Zed'; Logo = 'Logo_Zed'; IsExtra = $true
        Desc = 'High-performance Rust code editor.'
        Default = $false
        ExtraPackages = @('Zed')
    }

    # Languages & Runtimes (Microsoft Upstream)
    @{
        Id = 'wl_python'; Group = 'Languages & Runtimes'; Name = 'Python 3.14 + uv'; Logo = 'Logo_Python'
        Desc = 'Python Install Manager, Python 3.14 runtime on PATH, VC++ Redistributable, and uv.'
        Default = $false
        Packages = @('Python', 'UV', 'VCRedist')
    }
    @{
        Id = 'wl_typescript'; Group = 'Languages & Runtimes'; Name = 'nvm + TypeScript'; Logo = 'Logo_TypeScript'; IsExtra = $true
        Desc = 'nvm for Windows (manage Node.js versions) and global TypeScript (tsc) compiler.'
        Default = $false
        Packages = @('nvmForNode')
        DevExtras = @('TypeScriptCompiler')
    }
    @{
        Id = 'wl_dotnet'; Group = 'Languages & Runtimes'; Name = '.NET 10'; Logo = 'Logo_DotNet'
        Desc = 'Cross-platform .NET 10 SDK with Developer Mode enabled.'
        Default = $false
        Packages = @('DotnetSdk')
        SystemTweaks = @('DeveloperMode')
    }
    @{
        Id = 'wl_go'; Group = 'Languages & Runtimes'; Name = 'Go'; Logo = 'Logo_Go'
        Desc = 'Official Go compiler, standard library, and CLI toolchain.'
        Default = $false
        Packages = @('Go')
    }
    @{
        Id = 'wl_rust'; Group = 'Languages & Runtimes'; Name = 'Rust (MSVC)'; Logo = 'Logo_Rust'
        Desc = 'Rustup, stable toolchain, and Visual Studio Community C++ / MSVC linker + Windows 11 SDK.'
        Default = $false
        Packages = @('Rustup', 'VisualStudioCommunity')
        VisualStudioComponents = @('Microsoft.VisualStudio.Workload.NativeDesktop', 'MSVC_ARCH_AUTO', 'Microsoft.VisualStudio.Component.Windows11SDK.26100')
        DevExtras = @('RustToolchain')
    }
    @{
        Id = 'wl_java'; Group = 'Languages & Runtimes'; Name = 'Java (OpenJDK 25 LTS)'; Logo = 'Logo_Java'
        Desc = 'Microsoft Build of OpenJDK 25 LTS.'
        Default = $false
        Packages = @('Java')
    }
    @{
        Id = 'wl_php'; Group = 'Languages & Runtimes'; Name = 'PHP 8.5'; Logo = 'Logo_Php'
        Desc = 'PHP 8.5 runtime & CLI plus Visual C++ Redistributable.'
        Default = $false
        Packages = @('Php', 'VCRedist')
    }
    @{
        Id = 'wl_powershell'; Group = 'Languages & Runtimes'; Name = 'PowerShell Development'; Logo = 'Logo_PowerShell'
        Desc = 'PowerShell 7, VS Code, PowerShell & Pester extensions, and PSScriptAnalyzer settings.'
        Default = $false
        Packages = @('PowerShell', 'VSCode')
        VSCodeExtensions = @('ms-vscode.powershell', 'pspester.pester-test')
        DevExtras = @('PSScriptAnalyzer')
    }
    @{
        Id = 'wl_sql'; Group = 'Languages & Runtimes'; Name = 'SQL Developer'; Logo = 'Logo_Sql'
        Desc = 'SQL Server 2025 Developer, sqlcmd, SSMS 22, VS Code, and SQL Database Projects extension.'
        Default = $false
        Packages = @('SQLServerDeveloper', 'Sqlcmd', 'SSMS', 'VSCode')
        VSCodeExtensions = @('ms-mssql.sql-database-projects-vscode')
    }

    # AI Coding Agents (Community / Opt-in Native WinGet)
    @{
        Id = 'wl_codex'; Group = 'AI Coding Agents'; Name = 'Codex CLI'; Logo = 'Logo_Codex'; IsExtra = $true
        Desc = 'OpenAI terminal coding agent CLI.'
        Default = $false
        ExtraPackages = @('Codex')
    }
    @{
        Id = 'wl_opencode'; Group = 'AI Coding Agents'; Name = 'OpenCode CLI'; Logo = 'Logo_OpenCode'; IsExtra = $true
        Desc = 'Open-source AI coding agent CLI.'
        Default = $false
        ExtraPackages = @('OpenCode')
    }
    @{
        Id = 'wl_t3code'; Group = 'AI Coding Agents'; Name = 'T3 Code'; Logo = 'Logo_T3Code'; IsExtra = $true
        Desc = 'Multi-agent coding desktop app.'
        Default = $false
        ExtraPackages = @('T3Code')
    }
    @{
        Id = 'wl_cursor'; Group = 'AI Coding Agents'; Name = 'Cursor'; Logo = 'Logo_Cursor'; IsExtra = $true
        Desc = 'AI-first code editor built on VS Code.'
        Default = $false
        ExtraPackages = @('Cursor')
    }
    @{
        Id = 'wl_claude_code'; Group = 'AI Coding Agents'; Name = 'Claude Code'; Logo = 'Logo_ClaudeCode'; IsExtra = $true
        Desc = 'Anthropic agentic coding CLI.'
        Default = $false
        ExtraPackages = @('ClaudeCode')
    }

    # Windows Desktop
    @{
        Id = 'wl_winui'; Group = 'Windows Desktop'; Name = 'WinUI 3 Desktop'; Logo = 'Logo_WinUI'
        Desc = 'Developer Mode, .NET 10, WinAppCLI, Visual Studio Community 2026 (WinUI) & dotnet templates.'
        Default = $false
        Packages = @('DotnetSdk', 'winappCli', 'VisualStudioCommunity')
        VisualStudioComponents = @('Microsoft.VisualStudio.Workload.ManagedDesktop', 'Microsoft.VisualStudio.Workload.Universal', 'Microsoft.VisualStudio.Component.WindowsAppSdkSupport.CSharp')
        SystemTweaks = @('DeveloperMode')
        Copilot = @('WinUITemplates')
    }
    @{
        Id = 'wl_winforms'; Group = 'Windows Desktop'; Name = 'WinForms Desktop'; Logo = 'Logo_VisualStudio'
        Desc = 'Developer Mode, .NET 10, and Visual Studio Community 2026 with .NET desktop workload.'
        Default = $false
        Packages = @('DotnetSdk', 'VisualStudioCommunity')
        VisualStudioComponents = @('Microsoft.VisualStudio.Workload.ManagedDesktop')
        SystemTweaks = @('DeveloperMode')
    }
    @{
        Id = 'wl_winappcli'; Group = 'Windows Desktop'; Name = 'WinAppCLI (No VS)'; Logo = 'Logo_WinAppCLI'
        Desc = 'Lightweight Windows app CLI + .NET 10 + Developer Mode without Visual Studio.'
        Default = $false
        Packages = @('DotnetSdk', 'winappCli')
        SystemTweaks = @('DeveloperMode')
    }

    # Community Languages & Runtimes
    @{
        Id = 'wl_bun'; Group = 'Languages & Runtimes'; Name = 'Bun'; Logo = 'Logo_Bun'; IsExtra = $true
        Desc = 'Fast JavaScript/TypeScript runtime, bundler, and package manager.'
        Default = $false
        ExtraPackages = @('Bun')
    }
    @{
        Id = 'wl_flutter'; Group = 'Languages & Runtimes'; Name = 'Flutter SDK'; Logo = 'Logo_Flutter'; IsExtra = $true
        Desc = 'Official Google Flutter stable SDK (%LOCALAPPDATA%\flutter) plus Dart & Flutter VS Code extensions.'
        Default = $false
        ExtraPackages = @('Flutter')
        VSCodeExtensions = @('Dart-Code.dart-code', 'Dart-Code.flutter')
    }
)

# ---------------------------------------------------------------------------
# Main FluentWindow XAML (100% genuine WPF-UI 3.0.5 WinUI 3 controls)
# ---------------------------------------------------------------------------
[xml]$MainXaml = @'
<ui:FluentWindow
    xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
    xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
    xmlns:ui="http://schemas.lepo.co/wpfui/2022/xaml"
    Title="windevui.conf - Windows Developer Environment Installer"
    Width="1240" Height="820" MinWidth="980" MinHeight="640"
    WindowStartupLocation="CenterScreen"
    ExtendsContentIntoTitleBar="True"
    WindowBackdropType="Mica"
    WindowCornerPreference="Round">

    <ui:FluentWindow.Resources>
        <Style TargetType="{x:Type TabItem}">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="{DynamicResource TextFillColorSecondaryBrush}"/>
            <Setter Property="FontSize" Value="14"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="14,8"/>
            <Setter Property="Margin" Value="0,0,4,0"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type TabItem}">
                        <Border x:Name="TabRoot"
                                Cursor="Hand"
                                Background="{TemplateBinding Background}"
                                CornerRadius="4"
                                Padding="{TemplateBinding Padding}"
                                Margin="{TemplateBinding Margin}">
                            <Grid>
                                <ContentPresenter ContentSource="Header"
                                                  HorizontalAlignment="Center"
                                                  VerticalAlignment="Center"
                                                  Margin="0,0,0,4"/>
                                <Border x:Name="ActiveIndicator"
                                        Height="3"
                                        CornerRadius="1.5"
                                        VerticalAlignment="Bottom"
                                        HorizontalAlignment="Stretch"
                                        Background="{DynamicResource AccentFillColorDefaultBrush}"
                                        Visibility="Collapsed"/>
                            </Grid>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="TabRoot" Property="Background" Value="{DynamicResource SubtleFillColorSecondaryBrush}"/>
                                <Setter Property="Foreground" Value="{DynamicResource TextFillColorPrimaryBrush}"/>
                            </Trigger>
                            <Trigger Property="IsSelected" Value="True">
                                <Setter Property="Foreground" Value="{DynamicResource TextFillColorPrimaryBrush}"/>
                                <Setter TargetName="ActiveIndicator" Property="Visibility" Value="Visible"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </ui:FluentWindow.Resources>

    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Native WinUI 3 Integrated TitleBar -->
        <ui:TitleBar x:Name="AppTitleBar" Grid.Row="0" Title="windevui.conf - Windows Developer Environment Installer" Height="36"/>

        <!-- Top Toolbar: Brand + Presets + Import/Export -->
        <Border Grid.Row="1" Padding="20,10,20,12"
                BorderBrush="{DynamicResource CardStrokeColorDefaultBrush}" BorderThickness="0,0,0,1">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>

                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <Border Width="36" Height="36" CornerRadius="8" Margin="0,0,12,0"
                            Background="{DynamicResource CardBackgroundFillColorDefaultBrush}"
                            BorderBrush="{DynamicResource CardStrokeColorDefaultBrush}" BorderThickness="1">
                        <Image x:Name="HeaderLogo" Width="24" Height="24" Stretch="Uniform"
                               RenderOptions.BitmapScalingMode="HighQuality"/>
                    </Border>
                    <StackPanel VerticalAlignment="Center">
                        <TextBlock Text="windevui.conf" FontSize="20" FontWeight="SemiBold"
                                   Foreground="{DynamicResource TextFillColorPrimaryBrush}"/>
                        <TextBlock Text="Visual Windows 11 developer environment configurator"
                                   FontSize="12" Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                    </StackPanel>
                </StackPanel>

                <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                    <TextBlock Text="Preset:" VerticalAlignment="Center" Margin="0,0,8,0"
                               Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                    <ComboBox x:Name="PresetCombo" Width="210" Margin="0,0,8,0">
                        <ComboBoxItem Content="Curated Full (Default)" IsSelected="True"/>
                        <ComboBoxItem Content="Full Workstation"/>
                        <ComboBoxItem Content="Standard Workstation"/>
                        <ComboBoxItem Content="Windows Tweaks Only"/>
                        <ComboBoxItem Content="Clear All"/>
                        <ComboBoxItem Content="Custom" IsEnabled="False"/>
                    </ComboBox>
                    <ui:Button x:Name="ImportBtn" Content="Import JSON" Appearance="Secondary" Margin="0,0,8,0">
                        <ui:Button.Icon>
                            <ui:SymbolIcon Symbol="FolderOpen24"/>
                        </ui:Button.Icon>
                    </ui:Button>
                    <ui:Button x:Name="ExportBtn" Content="Export JSON" Appearance="Secondary">
                        <ui:Button.Icon>
                            <ui:SymbolIcon Symbol="Save24"/>
                        </ui:Button.Icon>
                    </ui:Button>
                </StackPanel>
            </Grid>
        </Border>

        <!-- Main Workspace: Tabs (Left) + Summary Sidebar (Right) -->
        <Grid x:Name="ConfigWorkspace" Grid.Row="2">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="330"/>
            </Grid.ColumnDefinitions>

            <TabControl x:Name="MainTabs" Grid.Column="0" Margin="16,12,12,12">
                <TabItem Header="Workloads">
                    <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"
                                  Padding="4,12,14,12">
                        <StackPanel>
                            <!-- Classic Installer-Style License Area -->
                            <Border x:Name="DisclaimerBanner"
                                    CornerRadius="8" Padding="14,10" Margin="0,0,10,6"
                                    Background="{DynamicResource CardBackgroundFillColorDefaultBrush}"
                                    BorderBrush="{DynamicResource CardStrokeColorDefaultBrush}" BorderThickness="1">
                                <StackPanel>
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="*"/>
                                            <ColumnDefinition Width="Auto"/>
                                        </Grid.ColumnDefinitions>

                                        <StackPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center">
                                            <TextBlock Text="License" FontSize="13" FontWeight="SemiBold"
                                                       VerticalAlignment="Center"
                                                       Foreground="{DynamicResource TextFillColorPrimaryBrush}"/>
                                            <Border CornerRadius="4" Padding="6,1" Margin="8,0,0,0" VerticalAlignment="Center"
                                                    Background="{DynamicResource SubtleFillColorSecondaryBrush}"
                                                    BorderBrush="{DynamicResource ControlStrokeColorDefaultBrush}" BorderThickness="1">
                                                <TextBlock Text="MIT License" FontSize="11"
                                                           Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                                            </Border>
                                        </StackPanel>

                                        <ui:Button x:Name="DismissDisclaimerBtn" Grid.Column="1"
                                                   Appearance="Transparent" Padding="6,4"
                                                   VerticalAlignment="Center" ToolTip="Hide license">
                                            <ui:Button.Icon>
                                                <ui:SymbolIcon Symbol="Dismiss16"/>
                                            </ui:Button.Icon>
                                        </ui:Button>
                                    </Grid>

                                    <Border CornerRadius="6" Margin="0,8,0,6"
                                            Background="{DynamicResource LayerFillColorDefaultBrush}"
                                            BorderBrush="{DynamicResource CardStrokeColorDefaultBrush}" BorderThickness="1">
                                        <TextBox x:Name="LicenseTextBox"
                                                 Height="120"
                                                 FontFamily="Cascadia Mono, Consolas, Courier New"
                                                 FontSize="11"
                                                 IsReadOnly="True"
                                                 TextWrapping="Wrap"
                                                 VerticalScrollBarVisibility="Auto"
                                                 HorizontalScrollBarVisibility="Disabled"
                                                 Background="Transparent"
                                                 BorderThickness="0"
                                                 Padding="10,8"
                                                 Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                                    </Border>

                                    <TextBlock FontSize="11" TextWrapping="Wrap"
                                               Foreground="{DynamicResource TextFillColorTertiaryBrush}"
                                               Text="windevui.conf is an independent open-source project built on microsoft/WindowsDeveloperConfig; not affiliated with Microsoft or listed vendors. All logos and trademarks belong to their respective owners."/>
                                </StackPanel>
                            </Border>

                            <StackPanel x:Name="WorkloadsHost"/>
                        </StackPanel>
                    </ScrollViewer>
                </TabItem>

                <TabItem Header="Individual Components">
                    <Grid Margin="4,12,8,8">
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                        </Grid.RowDefinitions>

                        <ui:TextBox x:Name="ComponentSearchBox" Grid.Row="0" Margin="0,0,6,12"
                                    PlaceholderText="Search components (e.g. Bun, Flutter, Python, Visual Studio, Rust, SQL)..."
                                    ClearButtonEnabled="True">
                            <ui:TextBox.Icon>
                                <ui:SymbolIcon Symbol="Search24"/>
                            </ui:TextBox.Icon>
                        </ui:TextBox>

                        <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"
                                      Padding="0,2,10,12">
                            <StackPanel x:Name="ComponentsHost"/>
                        </ScrollViewer>
                    </Grid>
                </TabItem>

                <TabItem Header="Windows Settings">
                    <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"
                                  Padding="4,12,14,12">
                        <StackPanel x:Name="WindowsSettingsHost"/>
                    </ScrollViewer>
                </TabItem>

                <TabItem Header="Terminal &amp; WSL">
                    <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"
                                  Padding="4,12,14,12">
                        <StackPanel x:Name="TerminalWslHost"/>
                    </ScrollViewer>
                </TabItem>
            </TabControl>

            <!-- Right Installation Summary Panel -->
            <Border Grid.Column="1" Padding="16"
                    Background="{DynamicResource LayerFillColorDefaultBrush}"
                    BorderBrush="{DynamicResource CardStrokeColorDefaultBrush}" BorderThickness="1,0,0,0">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <StackPanel Grid.Row="0">
                        <TextBlock Text="Installation Summary" FontSize="16" FontWeight="SemiBold" Margin="0,0,0,10"
                                   Foreground="{DynamicResource TextFillColorPrimaryBrush}"/>
                        <Border CornerRadius="8" Padding="12,10" Margin="0,0,0,10"
                                Background="{DynamicResource CardBackgroundFillColorDefaultBrush}"
                                BorderBrush="{DynamicResource CardStrokeColorDefaultBrush}" BorderThickness="1">
                            <Grid>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="*"/>
                                </Grid.ColumnDefinitions>
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                </Grid.RowDefinitions>
                                <StackPanel Grid.Row="0" Grid.Column="0" Margin="0,0,0,8">
                                    <TextBlock x:Name="StatPackages" Text="0" FontSize="20" FontWeight="SemiBold" Foreground="{DynamicResource TextFillColorPrimaryBrush}"/>
                                    <TextBlock Text="Packages &amp; SDKs" FontSize="12" Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                                </StackPanel>
                                <StackPanel Grid.Row="0" Grid.Column="1" Margin="0,0,0,8">
                                    <TextBlock x:Name="StatTweaks" Text="0" FontSize="20" FontWeight="SemiBold" Foreground="{DynamicResource TextFillColorPrimaryBrush}"/>
                                    <TextBlock Text="Windows Tweaks" FontSize="12" Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                                </StackPanel>
                                <StackPanel Grid.Row="1" Grid.Column="0">
                                    <TextBlock x:Name="StatTermWsl" Text="0" FontSize="20" FontWeight="SemiBold" Foreground="{DynamicResource TextFillColorPrimaryBrush}"/>
                                    <TextBlock Text="Terminal &amp; WSL" FontSize="12" Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                                </StackPanel>
                                <StackPanel Grid.Row="1" Grid.Column="1">
                                    <TextBlock x:Name="StatAi" Text="0" FontSize="20" FontWeight="SemiBold" Foreground="{DynamicResource TextFillColorPrimaryBrush}"/>
                                    <TextBlock Text="AI Workloads" FontSize="12" Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                                </StackPanel>
                            </Grid>
                        </Border>
                    </StackPanel>

                    <!-- Dynamic InfoBars -->
                    <StackPanel x:Name="NoticesHost" Grid.Row="1" Margin="0,0,0,6"/>

                    <!-- Selected Items List -->
                    <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                        <StackPanel x:Name="SummaryListHost"/>
                    </ScrollViewer>

                    <!-- Action Mode Selector -->
                    <Border Grid.Row="3" CornerRadius="8" Padding="12,10" Margin="0,10,0,0"
                            Background="{DynamicResource CardBackgroundFillColorDefaultBrush}"
                            BorderBrush="{DynamicResource CardStrokeColorDefaultBrush}" BorderThickness="1">
                        <StackPanel>
                            <TextBlock Text="Action Mode" FontSize="12" FontWeight="SemiBold" Margin="0,0,0,6"
                                       Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                            <StackPanel Orientation="Horizontal">
                                <RadioButton x:Name="ModeInstallRadio" Content="Install / Modify" IsChecked="True" Margin="0,0,14,0"/>
                                <RadioButton x:Name="ModeUninstallRadio" Content="Uninstall / Reset"/>
                            </StackPanel>
                        </StackPanel>
                    </Border>
                </Grid>
            </Border>
        </Grid>

        <!-- In-UI Installation Progress Workspace (Real Mode + Mock Mode) -->
        <Grid x:Name="ProgressWorkspace" Grid.Row="2" Visibility="Collapsed" Margin="20,14,20,14">
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
            </Grid.RowDefinitions>

            <!-- Progress Header Card -->
            <Border Grid.Row="0" CornerRadius="8" Padding="18,16" Margin="0,0,0,14"
                    Background="{DynamicResource CardBackgroundFillColorDefaultBrush}"
                    BorderBrush="{DynamicResource CardStrokeColorDefaultBrush}" BorderThickness="1">
                <StackPanel>
                    <Grid>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="Auto"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>

                        <Border x:Name="ProgressHeaderIconHost" Grid.Column="0" Width="40" Height="40" CornerRadius="8"
                                Margin="0,0,14,0" VerticalAlignment="Center"
                                Background="{DynamicResource ControlFillColorSecondaryBrush}"
                                BorderBrush="{DynamicResource CardStrokeColorDefaultBrush}" BorderThickness="1"/>

                        <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="0,0,16,0">
                            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                <TextBlock x:Name="ProgressTitleText"
                                           Text="Installing your developer environment..."
                                           FontSize="18" FontWeight="SemiBold"
                                           Foreground="{DynamicResource TextFillColorPrimaryBrush}"/>
                                <Border x:Name="ProgressMockBadge" Visibility="Collapsed"
                                        CornerRadius="4" Padding="8,2" Margin="10,0,0,0" VerticalAlignment="Center"
                                        Background="{DynamicResource SystemFillColorCautionBackgroundBrush}"
                                        BorderBrush="{DynamicResource ControlStrokeColorDefaultBrush}" BorderThickness="1">
                                    <TextBlock Text="Mock Mode" FontSize="11" FontWeight="SemiBold"
                                               Foreground="{DynamicResource SystemFillColorCautionBrush}"/>
                                </Border>
                            </StackPanel>
                            <TextBlock x:Name="ProgressSubtitleText"
                                       Text="Preparing..."
                                       FontSize="13" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"
                                       Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                        </StackPanel>

                        <StackPanel Grid.Column="2" VerticalAlignment="Center" HorizontalAlignment="Right">
                            <TextBlock x:Name="ProgressPercentText" Text="" FontSize="20" FontWeight="SemiBold"
                                       HorizontalAlignment="Right"
                                       Foreground="{DynamicResource TextFillColorPrimaryBrush}"/>
                            <TextBlock x:Name="ProgressTallyText" Text="Starting..." FontSize="12"
                                       HorizontalAlignment="Right"
                                       Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                        </StackPanel>
                    </Grid>

                    <ProgressBar x:Name="OverallProgressBar" Height="6" Margin="0,14,0,0"
                                 Minimum="0" Maximum="100" Value="0" IsIndeterminate="True"/>

                    <ui:InfoBar x:Name="ProgressInfoBar" Margin="0,12,0,0" IsOpen="False" IsClosable="False"
                                Visibility="Collapsed"/>
                </StackPanel>
            </Border>

            <!-- Phase Checklist (Left) + Live Output Log (Right) -->
            <Grid Grid.Row="1">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="360"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>

                <!-- Left: Phase Checklist Card -->
                <Border Grid.Column="0" CornerRadius="8" Margin="0,0,14,0"
                        Background="{DynamicResource CardBackgroundFillColorDefaultBrush}"
                        BorderBrush="{DynamicResource CardStrokeColorDefaultBrush}" BorderThickness="1">
                    <Grid>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                        </Grid.RowDefinitions>

                        <Border Grid.Row="0" Padding="14,10"
                                BorderBrush="{DynamicResource CardStrokeColorDefaultBrush}" BorderThickness="0,0,0,1">
                            <Grid>
                                <TextBlock Text="Phases" FontSize="13" FontWeight="SemiBold" VerticalAlignment="Center"
                                           Foreground="{DynamicResource TextFillColorPrimaryBrush}"/>
                                <TextBlock x:Name="ProgressPhaseCountText" Text="0 / 0" FontSize="12"
                                           HorizontalAlignment="Right" VerticalAlignment="Center"
                                           Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                            </Grid>
                        </Border>

                        <ScrollViewer x:Name="PhaseListScrollViewer" Grid.Row="1"
                                      VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"
                                      Padding="10,10,10,10">
                            <StackPanel x:Name="PhaseChecklistHost"/>
                        </ScrollViewer>
                    </Grid>
                </Border>

                <!-- Right: Live Output Card -->
                <Border Grid.Column="1" CornerRadius="8"
                        Background="{DynamicResource CardBackgroundFillColorDefaultBrush}"
                        BorderBrush="{DynamicResource CardStrokeColorDefaultBrush}" BorderThickness="1">
                    <Grid>
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                        </Grid.RowDefinitions>

                        <Border Grid.Row="0" Padding="14,8"
                                BorderBrush="{DynamicResource CardStrokeColorDefaultBrush}" BorderThickness="0,0,0,1">
                            <Grid>
                                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                                    <TextBlock Text="Live Output" FontSize="13" FontWeight="SemiBold"
                                               VerticalAlignment="Center"
                                               Foreground="{DynamicResource TextFillColorPrimaryBrush}"/>
                                    <TextBlock x:Name="LogLineCountText" Text="" FontSize="12"
                                               Margin="10,0,0,0" VerticalAlignment="Center"
                                               Foreground="{DynamicResource TextFillColorTertiaryBrush}"/>
                                </StackPanel>
                                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                                    <ui:Button x:Name="CopyLogBtn" Content="Copy" Appearance="Secondary"
                                               Padding="10,4" Margin="0,0,8,0" FontSize="12">
                                        <ui:Button.Icon>
                                            <ui:SymbolIcon Symbol="Copy16"/>
                                        </ui:Button.Icon>
                                    </ui:Button>
                                    <ui:Button x:Name="OpenLogFileBtn" Content="Open Log File" Appearance="Secondary"
                                               Padding="10,4" FontSize="12">
                                        <ui:Button.Icon>
                                            <ui:SymbolIcon Symbol="DocumentText16"/>
                                        </ui:Button.Icon>
                                    </ui:Button>
                                </StackPanel>
                            </Grid>
                        </Border>

                        <Border Grid.Row="1" CornerRadius="0,0,8,8"
                                Background="{DynamicResource LayerFillColorDefaultBrush}">
                            <TextBox x:Name="LiveLogTextBox"
                                     FontFamily="Cascadia Mono, Consolas, Courier New"
                                     FontSize="12"
                                     IsReadOnly="True"
                                     AcceptsReturn="True"
                                     TextWrapping="Wrap"
                                     VerticalScrollBarVisibility="Auto"
                                     HorizontalScrollBarVisibility="Disabled"
                                     Background="Transparent"
                                     BorderThickness="0"
                                     Padding="12,10"
                                     Foreground="{DynamicResource TextFillColorPrimaryBrush}"/>
                        </Border>
                    </Grid>
                </Border>
            </Grid>
        </Grid>

        <!-- Bottom Action Bar -->
        <Border Grid.Row="3" Padding="20,12"
                BorderBrush="{DynamicResource CardStrokeColorDefaultBrush}" BorderThickness="0,1,0,0">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0" Orientation="Vertical" VerticalAlignment="Center">
                    <TextBlock x:Name="FooterStatus" VerticalAlignment="Center" FontSize="12"
                               Foreground="{DynamicResource TextFillColorSecondaryBrush}"
                               Text="Ready."/>
                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="0,4,0,0">
                        <Image x:Name="FooterLegendMsIcon" Width="13" Height="13" Stretch="Uniform"
                               VerticalAlignment="Center" Margin="0,0,5,0"
                               RenderOptions.BitmapScalingMode="HighQuality"/>
                        <TextBlock Text="Official component from microsoft/WindowsDeveloperConfig" FontSize="11"
                                   VerticalAlignment="Center"
                                   Foreground="{DynamicResource TextFillColorTertiaryBrush}"/>
                        <TextBlock Text="&#xB7;" FontSize="11" VerticalAlignment="Center" Margin="8,0"
                                   Foreground="{DynamicResource TextFillColorTertiaryBrush}"/>
                        <ui:SymbolIcon Symbol="PeopleCommunity16" FontSize="14" VerticalAlignment="Center"
                                       Margin="0,0,5,0"
                                       Foreground="{DynamicResource TextFillColorTertiaryBrush}"/>
                        <TextBlock Text="Community component of windevui.conf" FontSize="11"
                                   VerticalAlignment="Center"
                                   Foreground="{DynamicResource TextFillColorTertiaryBrush}"/>
                    </StackPanel>
                </StackPanel>
                <StackPanel Grid.Column="1" Orientation="Horizontal">
                    <ui:Button x:Name="LogsBtn" Content="Open Logs" Appearance="Secondary" Margin="0,0,10,0">
                        <ui:Button.Icon>
                            <ui:SymbolIcon Symbol="DocumentText24"/>
                        </ui:Button.Icon>
                    </ui:Button>
                    <ui:Button x:Name="CancelMockBtn" Content="Cancel Mock" Appearance="Secondary"
                               Margin="0,0,10,0" Visibility="Collapsed">
                        <ui:Button.Icon>
                            <ui:SymbolIcon Symbol="Dismiss20"/>
                        </ui:Button.Icon>
                    </ui:Button>
                    <ui:Button x:Name="BackToConfigBtn" Content="Back to Configuration" Appearance="Secondary"
                               Margin="0,0,10,0" Visibility="Collapsed">
                        <ui:Button.Icon>
                            <ui:SymbolIcon Symbol="ArrowLeft20"/>
                        </ui:Button.Icon>
                    </ui:Button>
                    <ui:Button x:Name="CloseProgressBtn" Content="Close" Appearance="Primary"
                               MinWidth="112" Visibility="Collapsed"/>
                    <ui:Button x:Name="CancelBtn" Content="Cancel" Appearance="Secondary" Margin="0,0,10,0" MinWidth="92"/>
                    <ui:Button x:Name="InstallBtn" Content="Continue" Appearance="Primary" MinWidth="136">
                        <ui:Button.Icon>
                            <ui:SymbolIcon x:Name="InstallBtnIcon" Symbol="ArrowRight24"/>
                        </ui:Button.Icon>
                    </ui:Button>
                </StackPanel>
            </Grid>
        </Border>
    </Grid>
</ui:FluentWindow>
'@

$reader = New-Object System.Xml.XmlNodeReader $MainXaml
$Window = [System.Windows.Markup.XamlReader]::Load($reader)

# Grab named controls
$HeaderLogo             = $Window.FindName('HeaderLogo')
$PresetCombo            = $Window.FindName('PresetCombo')
$ImportBtn              = $Window.FindName('ImportBtn')
$ExportBtn              = $Window.FindName('ExportBtn')
$ConfigWorkspace        = $Window.FindName('ConfigWorkspace')
$MainTabs               = $Window.FindName('MainTabs')
$ProgressWorkspace      = $Window.FindName('ProgressWorkspace')
$ProgressHeaderIconHost = $Window.FindName('ProgressHeaderIconHost')
$ProgressTitleText      = $Window.FindName('ProgressTitleText')
$ProgressMockBadge      = $Window.FindName('ProgressMockBadge')
$ProgressSubtitleText   = $Window.FindName('ProgressSubtitleText')
$ProgressPercentText    = $Window.FindName('ProgressPercentText')
$ProgressTallyText      = $Window.FindName('ProgressTallyText')
$OverallProgressBar     = $Window.FindName('OverallProgressBar')
$ProgressInfoBar        = $Window.FindName('ProgressInfoBar')
$ProgressPhaseCountText = $Window.FindName('ProgressPhaseCountText')
$PhaseListScrollViewer  = $Window.FindName('PhaseListScrollViewer')
$PhaseChecklistHost     = $Window.FindName('PhaseChecklistHost')
$LogLineCountText       = $Window.FindName('LogLineCountText')
$CopyLogBtn             = $Window.FindName('CopyLogBtn')
$OpenLogFileBtn         = $Window.FindName('OpenLogFileBtn')
$LiveLogTextBox         = $Window.FindName('LiveLogTextBox')
$DisclaimerBanner       = $Window.FindName('DisclaimerBanner')
$DismissDisclaimerBtn   = $Window.FindName('DismissDisclaimerBtn')
$LicenseTextBox         = $Window.FindName('LicenseTextBox')
$WorkloadsHost          = $Window.FindName('WorkloadsHost')
$ComponentsHost         = $Window.FindName('ComponentsHost')
$ComponentSearchBox     = $Window.FindName('ComponentSearchBox')
$WindowsSettingsHost    = $Window.FindName('WindowsSettingsHost')
$TerminalWslHost        = $Window.FindName('TerminalWslHost')
$SummaryListHost        = $Window.FindName('SummaryListHost')
$NoticesHost            = $Window.FindName('NoticesHost')
$StatPackages           = $Window.FindName('StatPackages')
$StatTweaks             = $Window.FindName('StatTweaks')
$StatTermWsl            = $Window.FindName('StatTermWsl')
$StatAi                 = $Window.FindName('StatAi')
$ModeInstallRadio       = $Window.FindName('ModeInstallRadio')
$ModeUninstallRadio     = $Window.FindName('ModeUninstallRadio')
$FooterStatus           = $Window.FindName('FooterStatus')
$FooterLegendMsIcon     = $Window.FindName('FooterLegendMsIcon')
$LogsBtn                = $Window.FindName('LogsBtn')
$CancelMockBtn          = $Window.FindName('CancelMockBtn')
$BackToConfigBtn        = $Window.FindName('BackToConfigBtn')
$CloseProgressBtn       = $Window.FindName('CloseProgressBtn')
$CancelBtn              = $Window.FindName('CancelBtn')
$InstallBtn             = $Window.FindName('InstallBtn')
$InstallBtnIcon         = $Window.FindName('InstallBtnIcon')

if ($IconsDict -and $IconsDict.Contains('Logo_WinDevUI')) {
    $winDevLogo = $IconsDict['Logo_WinDevUI']
    $HeaderLogo.Source = $winDevLogo
    try {
        $iconVisual = New-Object System.Windows.Media.DrawingVisual
        $iconCtx = $iconVisual.RenderOpen()
        try {
            $iconCtx.DrawImage($winDevLogo, (New-Object System.Windows.Rect(0, 0, 64, 64)))
        } finally {
            $iconCtx.Close()
        }
        $iconBmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap(64, 64, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
        $iconBmp.Render($iconVisual)
        $iconBmp.Freeze()
        $Window.Icon = $iconBmp
    } catch {}
}
if ($IconsDict -and $IconsDict.Contains('Logo_Microsoft') -and $FooterLegendMsIcon) {
    $FooterLegendMsIcon.Source = $IconsDict['Logo_Microsoft']
}
if ($LicenseTextBox) {
    $LicenseTextBox.Text = @'
MIT License

Copyright (c) Microsoft Corporation.
Copyright (c) 2026 nulkode and windevui.conf contributors.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
'@
}

# Registries of checkboxes by Category -> Id -> CheckBox
$CheckBoxes = @{
    Packages               = @{}
    ExtraPackages          = @{}
    VisualStudioComponents = @{}
    VSCodeExtensions       = @{}
    DevExtras              = @{}
    SystemTweaks           = @{}
    ExplorerTweaks         = @{}
    ExplorerExtras         = @{}
    TaskbarTweaks          = @{}
    EdgeTweaks             = @{}
    Fonts                  = @{}
    Terminal               = @{}
    PowerShellProfile      = @{}
    Copilot                = @{}
    Wsl                    = @{}
    AiScenarios            = @{}
}
$WorkloadCheckBoxes  = @{}
$WorkloadCardBorders = @{}
$AiCardBorders       = @{}
$SearchSections      = @()

$Script:PowerToysAotCheckBox = $null
$Script:WslComfortCheckBox   = $null
$Script:WslComfortSubPanel   = $null
$Script:WslComfortShellCombo = $null
$Script:WslComfortSubChecks  = @{}
$Script:AiBackendCombo       = $null
$Script:AiRuntimeCombo       = $null
$Script:AiTritonCheck        = $null
$Script:SuppressSync         = $false
$Script:SuppressPresetEvent  = $false

function Get-BrushResource {
    param([string] $Key, [string] $FallbackHex)
    $res = $Window.TryFindResource($Key)
    if ($res -is [System.Windows.Media.Brush]) { return $res }
    return (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($FallbackHex)))
}

# PS 5.1 safe SymbolRegular helper (direct [Wpf.Ui.Controls.SymbolRegular]::... fails on PS 5.1 due to ReOrder20/Reorder20).
function New-FluentSymbolIcon {
    param(
        [Parameter(Mandatory)] [string] $SymbolName,
        [double] $FontSize = 16,
        [string] $ForegroundResource = 'TextFillColorPrimaryBrush',
        [bool] $Filled = $false
    )
    $sym = [System.Enum]::Parse([Wpf.Ui.Controls.SymbolRegular], $SymbolName)
    $icon = [Wpf.Ui.Controls.SymbolIcon]::new($sym, $FontSize, $Filled)
    $icon.VerticalAlignment = 'Center'
    $icon.HorizontalAlignment = 'Center'
    if ($ForegroundResource) {
        $icon.SetResourceReference([Wpf.Ui.Controls.SymbolIcon]::ForegroundProperty, $ForegroundResource)
    }
    return $icon
}

function New-FluentProgressSpinner {
    param(
        [double] $Size = 16,
        [string] $ForegroundResource = 'AccentFillColorDefaultBrush'
    )
    try {
        $ring = [Wpf.Ui.Controls.ProgressRing]::new()
        $ring.Width = $Size
        $ring.Height = $Size
        $ring.IsIndeterminate = $true
        $ring.VerticalAlignment = 'Center'
        $ring.HorizontalAlignment = 'Center'
        if ($ForegroundResource) {
            $ring.SetResourceReference([Wpf.Ui.Controls.ProgressRing]::ForegroundProperty, $ForegroundResource)
        }
        return $ring
    } catch {
        return (New-FluentSymbolIcon -SymbolName 'ArrowSync16' -FontSize $Size -ForegroundResource $ForegroundResource)
    }
}

function Test-ClickInsideControlType {
    param($SourceObj, [type] $TargetType)
    $cur = $SourceObj
    while ($null -ne $cur) {
        if ($TargetType.IsAssignableFrom($cur.GetType())) { return $true }
        if ($cur -is [System.Windows.Media.Visual] -or $cur -is [System.Windows.Media.Media3D.Visual3D]) {
            $cur = [System.Windows.Media.VisualTreeHelper]::GetParent($cur)
        } elseif ($cur -is [System.Windows.FrameworkContentElement]) {
            $cur = $cur.Parent
        } else {
            break
        }
    }
    return $false
}

function New-OfficialLogoTile {
    param([Parameter(Mandatory)] [string] $ResourceKey)
    $tile = New-Object System.Windows.Controls.Border
    $tile.Width = 40
    $tile.Height = 40
    $tile.CornerRadius = [System.Windows.CornerRadius]::new(8)
    $tile.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'ControlFillColorSecondaryBrush')
    $tile.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'CardStrokeColorDefaultBrush')
    $tile.BorderThickness = [System.Windows.Thickness]::new(1)
    $tile.VerticalAlignment = 'Top'

    $img = New-Object System.Windows.Controls.Image
    $img.Width = 24
    $img.Height = 24
    $img.Stretch = 'Uniform'
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, [System.Windows.Media.BitmapScalingMode]::HighQuality)
    if ($IconsDict -and $IconsDict.Contains($ResourceKey)) {
        $img.Source = $IconsDict[$ResourceKey]
    }
    $tile.Child = $img
    return $tile
}

function New-SourceOriginIcon {
    param(
        [bool] $IsCommunity = $false,
        [string] $VerticalAlign = 'Center',
        [string] $HorizontalAlign = 'Right'
    )
    if ($IsCommunity) {
        $commSym = [System.Enum]::Parse([Wpf.Ui.Controls.SymbolRegular], 'PeopleCommunity16')
        $icon = [Wpf.Ui.Controls.SymbolIcon]::new($commSym)
        $icon.FontSize = 15
        $icon.VerticalAlignment = $VerticalAlign
        $icon.HorizontalAlignment = $HorizontalAlign
        $icon.ToolTip = 'Community component of windevui.conf'
        $icon.SetResourceReference([Wpf.Ui.Controls.SymbolIcon]::ForegroundProperty, 'TextFillColorTertiaryBrush')
        return $icon
    }
    $img = New-Object System.Windows.Controls.Image
    $img.Width = 15
    $img.Height = 15
    $img.Stretch = 'Uniform'
    $img.VerticalAlignment = $VerticalAlign
    $img.HorizontalAlignment = $HorizontalAlign
    $img.ToolTip = 'Official component from microsoft/WindowsDeveloperConfig'
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, [System.Windows.Media.BitmapScalingMode]::HighQuality)
    if ($IconsDict -and $IconsDict.Contains('Logo_Microsoft')) {
        $img.Source = $IconsDict['Logo_Microsoft']
    }
    return $img
}

function New-SectionHeader {
    param([string] $Title, [string] $Subtitle = '')
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = [System.Windows.Thickness]::new(0, 14, 0, 8)
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = $Title
    $tb.FontSize = 14
    $tb.FontWeight = 'SemiBold'
    $tb.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorPrimaryBrush')
    $sp.Children.Add($tb) | Out-Null
    if ($Subtitle) {
        $sub = New-Object System.Windows.Controls.TextBlock
        $sub.Text = $Subtitle
        $sub.FontSize = 12
        $sub.TextWrapping = 'Wrap'
        $sub.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')
        $sp.Children.Add($sub) | Out-Null
    }
    return $sp
}

function New-MetadataPill {
    param(
        [string] $Text,
        [ValidateSet('Neutral', 'Elevated', 'Caution')] [string] $Tone = 'Neutral'
    )
    $pill = New-Object System.Windows.Controls.Border
    $pill.CornerRadius = [System.Windows.CornerRadius]::new(4)
    $pill.BorderThickness = [System.Windows.Thickness]::new(1)
    $pill.Padding = [System.Windows.Thickness]::new(8, 2, 8, 2)
    $pill.VerticalAlignment = 'Center'
    $pill.Margin = [System.Windows.Thickness]::new(10, 0, 0, 0)
    $pill.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'ControlStrokeColorDefaultBrush')

    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = $Text
    $tb.FontSize = 12

    switch ($Tone) {
        'Caution' {
            $pill.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'SystemFillColorCautionBackgroundBrush')
            $tb.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SystemFillColorCautionBrush')
        }
        'Elevated' {
            $pill.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'ControlFillColorSecondaryBrush')
            $tb.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorPrimaryBrush')
        }
        default {
            $pill.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'SubtleFillColorSecondaryBrush')
            $tb.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')
        }
    }
    $pill.Child = $tb
    return $pill
}

function New-ItemRow {
    param(
        [string] $Category,
        [string] $Id,
        [string] $Title,
        [string] $Description,
        [string] $BadgeText = '',
        [ValidateSet('Neutral', 'Elevated', 'Caution')] [string] $BadgeTone = 'Neutral',
        [bool] $Checked = $false,
        [bool] $IsCommunity = $false
    )
    $compat = if ($Category -and $Id) {
        Get-WindevuiItemCompatibility -Category $Category -Id $Id -HostContext $Script:HostContext
    } else {
        [pscustomobject]@{ Compatible = $true; Reason = ''; ShortReason = '' }
    }
    $isCompatible = [bool]$compat.Compatible

    $border = New-Object System.Windows.Controls.Border
    $border.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
    $border.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'CardStrokeColorDefaultBrush')
    $border.BorderThickness = [System.Windows.Thickness]::new(1)
    $border.CornerRadius = [System.Windows.CornerRadius]::new(8)
    $border.Padding = [System.Windows.Thickness]::new(12, 10, 12, 10)
    $border.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
    $border.Cursor = if ($isCompatible) { 'Hand' } else { 'Arrow' }
    if (-not $isCompatible) {
        $border.Opacity = 0.55
        $border.ToolTip = $compat.Reason
    }

    $grid = New-Object System.Windows.Controls.Grid
    $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = [System.Windows.GridLength]::Auto
    $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
    $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = [System.Windows.GridLength]::Auto
    $grid.ColumnDefinitions.Add($c0)
    $grid.ColumnDefinitions.Add($c1)
    $grid.ColumnDefinitions.Add($c2)

    # Native WPF-UI CheckBox with zero content (text lives in the Star column so TextWrapping always works).
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.IsChecked = ($isCompatible -and $Checked)
    $cb.IsEnabled = $isCompatible
    $cb.MinWidth = 0
    $cb.VerticalAlignment = 'Center'
    $cb.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
    [System.Windows.Controls.Grid]::SetColumn($cb, 0)
    $grid.Children.Add($cb) | Out-Null

    $textStack = New-Object System.Windows.Controls.StackPanel
    $textStack.VerticalAlignment = 'Center'
    $t1 = New-Object System.Windows.Controls.TextBlock
    $t1.Text = $Title
    $t1.FontSize = 14
    $t1.FontWeight = 'SemiBold'
    $t1.TextWrapping = 'Wrap'
    $t1.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorPrimaryBrush')
    $t2 = New-Object System.Windows.Controls.TextBlock
    $t2.Text = if ($isCompatible) { $Description } else { "$Description (Unavailable on this PC: $($compat.Reason))" }
    $t2.FontSize = 12
    $t2.TextWrapping = 'Wrap'
    $t2.Margin = [System.Windows.Thickness]::new(0, 2, 0, 0)
    $t2.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')
    $textStack.Children.Add($t1) | Out-Null
    $textStack.Children.Add($t2) | Out-Null
    [System.Windows.Controls.Grid]::SetColumn($textStack, 1)
    $grid.Children.Add($textStack) | Out-Null

    $metaStack = New-Object System.Windows.Controls.StackPanel
    $metaStack.Orientation = 'Horizontal'
    $metaStack.VerticalAlignment = 'Center'
    $originIcon = New-SourceOriginIcon -IsCommunity $IsCommunity -VerticalAlign 'Center' -HorizontalAlign 'Center'
    $originIcon.Margin = [System.Windows.Thickness]::new(10, 0, 0, 0)
    $metaStack.Children.Add($originIcon) | Out-Null
    if (-not $isCompatible -and $compat.ShortReason) {
        $compatPill = New-MetadataPill -Text ("Requires " + $compat.ShortReason) -Tone 'Caution'
        $metaStack.Children.Add($compatPill) | Out-Null
    }
    if ($BadgeText) {
        $pill = New-MetadataPill -Text $BadgeText -Tone $BadgeTone
        $metaStack.Children.Add($pill) | Out-Null
    }
    [System.Windows.Controls.Grid]::SetColumn($metaStack, 2)
    $grid.Children.Add($metaStack) | Out-Null

    $border.Child = $grid
    $border.Tag = $cb

    $border.Add_MouseEnter({
        param($s, $e)
        if ($s.Tag.IsEnabled) {
            $s.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorSecondaryBrush')
        }
    })
    $border.Add_MouseLeave({
        param($s, $e)
        if ($s.Tag.IsEnabled) {
            $s.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
        }
    })
    $border.Add_MouseLeftButtonUp({
        param($s, $e)
        if (Test-ClickInsideControlType -SourceObj $e.OriginalSource -TargetType ([System.Windows.Controls.CheckBox])) { return }
        if ($s.Tag.IsEnabled) {
            $s.Tag.IsChecked = -not [bool]$s.Tag.IsChecked
        }
    })

    if ($Category -and $Id) {
        $CheckBoxes[$Category][$Id] = $cb
    }

    $cb.Add_Checked({ On-ComponentToggled })
    $cb.Add_Unchecked({ On-ComponentToggled })

    return [pscustomobject]@{
        Border   = $border
        CheckBox = $cb
        Search   = "$Title $Description $Id $BadgeText $($compat.ShortReason)".ToLowerInvariant()
    }
}

# ---------------------------------------------------------------------------
# Tab 1: Workloads (Visual Studio Installer-style cards with official SVGs)
# ---------------------------------------------------------------------------
$workloadGroups = @(
    @{ Name = 'Core Workstation';     Sub = 'Essential developer tools, WSL environment, and code editors' }
    @{ Name = 'AI Coding Agents';     Sub = 'Agentic coding CLIs and AI-native editors' }
    @{ Name = 'Languages & Runtimes'; Sub = 'Language toolchains, SDKs, and compilers' }
    @{ Name = 'Windows Desktop';      Sub = 'WinUI 3, WinForms, and WinAppCLI workloads' }
)

foreach ($grp in $workloadGroups) {
    $WorkloadsHost.Children.Add((New-SectionHeader -Title $grp.Name -Subtitle $grp.Sub)) | Out-Null
    $wrap = New-Object System.Windows.Controls.WrapPanel
    $wrap.Orientation = 'Horizontal'

    foreach ($wl in ($WorkloadCards | Where-Object { $_.Group -eq $grp.Name })) {
        $wlCompat = Get-WindevuiItemCompatibility -Category 'WorkloadCard' -Id $wl.Id -HostContext $Script:HostContext
        $wlCompatible = [bool]$wlCompat.Compatible

        $card = New-Object System.Windows.Controls.Border
        $card.Width = 272
        $card.MinHeight = 114
        $card.Margin = [System.Windows.Thickness]::new(0, 0, 10, 10)
        $card.Padding = [System.Windows.Thickness]::new(12)
        $card.CornerRadius = [System.Windows.CornerRadius]::new(8)
        $card.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
        $card.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'CardStrokeColorDefaultBrush')
        $card.BorderThickness = [System.Windows.Thickness]::new(1)
        $card.Cursor = if ($wlCompatible) { 'Hand' } else { 'Arrow' }
        if (-not $wlCompatible) {
            $card.Opacity = 0.55
            $card.ToolTip = $wlCompat.Reason
        }
        $card.Add_MouseEnter({
            param($s, $e)
            if ($s.Tag.IsEnabled -and -not [bool]$s.Tag.IsChecked) {
                $s.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorSecondaryBrush')
            }
        })
        $card.Add_MouseLeave({
            param($s, $e)
            if ($s.Tag.IsEnabled -and -not [bool]$s.Tag.IsChecked) {
                $s.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
            }
        })

        $dock = New-Object System.Windows.Controls.Grid
        $colLogo = New-Object System.Windows.Controls.ColumnDefinition; $colLogo.Width = [System.Windows.GridLength]::Auto
        $colInfo = New-Object System.Windows.Controls.ColumnDefinition; $colInfo.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
        $colChk  = New-Object System.Windows.Controls.ColumnDefinition; $colChk.Width = [System.Windows.GridLength]::Auto
        $dock.ColumnDefinitions.Add($colLogo)
        $dock.ColumnDefinitions.Add($colInfo)
        $dock.ColumnDefinitions.Add($colChk)

        $logoTile = New-OfficialLogoTile -ResourceKey $wl.Logo
        $logoTile.Margin = [System.Windows.Thickness]::new(0, 0, 12, 0)
        [System.Windows.Controls.Grid]::SetColumn($logoTile, 0)
        $dock.Children.Add($logoTile) | Out-Null

        $info = New-Object System.Windows.Controls.StackPanel
        $nameTb = New-Object System.Windows.Controls.TextBlock
        $nameTb.Text = $wl.Name
        $nameTb.FontWeight = 'SemiBold'
        $nameTb.FontSize = 14
        $nameTb.TextWrapping = 'Wrap'
        $nameTb.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorPrimaryBrush')

        $descTb = New-Object System.Windows.Controls.TextBlock
        $descTb.Text = if ($wlCompatible) { $wl.Desc } else { "$($wl.Desc) (Requires $($wlCompat.ShortReason))" }
        $descTb.FontSize = 12
        $descTb.TextWrapping = 'Wrap'
        $descTb.Margin = [System.Windows.Thickness]::new(0, 4, 0, 0)
        $descTb.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')

        $info.Children.Add($nameTb) | Out-Null
        $info.Children.Add($descTb) | Out-Null
        [System.Windows.Controls.Grid]::SetColumn($info, 1)
        $dock.Children.Add($info) | Out-Null

        $rightCol = New-Object System.Windows.Controls.Grid
        $rightCol.Margin = [System.Windows.Thickness]::new(6, 0, 0, 0)

        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.IsChecked = ($wlCompatible -and [bool]$wl.Default)
        $cb.IsEnabled = $wlCompatible
        $cb.MinWidth = 0
        $cb.VerticalAlignment = 'Top'
        $cb.HorizontalAlignment = 'Right'
        $cb.Tag = $wl
        $rightCol.Children.Add($cb) | Out-Null

        $originIcon = New-SourceOriginIcon -IsCommunity ([bool]$wl['IsExtra']) -VerticalAlign 'Bottom' -HorizontalAlign 'Right'
        $rightCol.Children.Add($originIcon) | Out-Null

        [System.Windows.Controls.Grid]::SetColumn($rightCol, 2)
        $dock.Children.Add($rightCol) | Out-Null

        $card.Child = $dock
        $card.Tag = $cb
        $WorkloadCheckBoxes[$wl.Id] = $cb
        $WorkloadCardBorders[$wl.Id] = $card

        $card.Add_MouseLeftButtonUp({
            param($s, $e)
            if (Test-ClickInsideControlType -SourceObj $e.OriginalSource -TargetType ([System.Windows.Controls.CheckBox])) { return }
            if ($s.Tag.IsEnabled) {
                $s.Tag.IsChecked = -not [bool]$s.Tag.IsChecked
            }
        })

        $cb.Add_Checked({
            param($s, $e)
            Sync-WorkloadCard -Workload $s.Tag -IsChecked $true
        })
        $cb.Add_Unchecked({
            param($s, $e)
            Sync-WorkloadCard -Workload $s.Tag -IsChecked $false
        })

        $wrap.Children.Add($card) | Out-Null
    }
    $WorkloadsHost.Children.Add($wrap) | Out-Null
}

# Local AI & GPU Tooling section in Tab 1
$WorkloadsHost.Children.Add((New-SectionHeader -Title 'Local AI & GPU Tooling' -Subtitle 'Hardware-detected PyTorch, GPU SDKs, and local LLM runtimes')) | Out-Null

$aiOptsBar = New-Object System.Windows.Controls.Border
$aiOptsBar.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
$aiOptsBar.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'CardStrokeColorDefaultBrush')
$aiOptsBar.BorderThickness = [System.Windows.Thickness]::new(1)
$aiOptsBar.CornerRadius = [System.Windows.CornerRadius]::new(8)
$aiOptsBar.Padding = [System.Windows.Thickness]::new(12, 8, 12, 8)
$aiOptsBar.Margin = [System.Windows.Thickness]::new(0, 0, 10, 10)

$aiOptsWrap = New-Object System.Windows.Controls.WrapPanel
$aiOptsWrap.Orientation = 'Horizontal'
$aiOptsWrap.VerticalAlignment = 'Center'

$lblBack = New-Object System.Windows.Controls.TextBlock
$lblBack.Text = 'AI Backend:'
$lblBack.VerticalAlignment = 'Center'
$lblBack.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$lblBack.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')

$Script:AiBackendCombo = New-Object System.Windows.Controls.ComboBox
$Script:AiBackendCombo.Width = 105
$Script:AiBackendCombo.Margin = [System.Windows.Thickness]::new(0, 0, 18, 0)
@('Auto', 'CUDA', 'ROCm', 'XPU', 'CPU') | Where-Object {
    (Get-WindevuiItemCompatibility -Category 'AiBackend' -Id $_ -HostContext $Script:HostContext).Compatible
} | ForEach-Object { $Script:AiBackendCombo.Items.Add($_) | Out-Null }
$Script:AiBackendCombo.SelectedIndex = 0

$lblRt = New-Object System.Windows.Controls.TextBlock
$lblRt.Text = 'Local AI Runtime:'
$lblRt.VerticalAlignment = 'Center'
$lblRt.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$lblRt.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')

$Script:AiRuntimeCombo = New-Object System.Windows.Controls.ComboBox
$Script:AiRuntimeCombo.Width = 120
$Script:AiRuntimeCombo.Margin = [System.Windows.Thickness]::new(0, 0, 18, 0)
@('None', 'Ollama', 'LlamaCpp', 'Foundry') | Where-Object {
    (Get-WindevuiItemCompatibility -Category 'AiRuntime' -Id $_ -HostContext $Script:HostContext).Compatible
} | ForEach-Object { $Script:AiRuntimeCombo.Items.Add($_) | Out-Null }
$Script:AiRuntimeCombo.SelectedIndex = 0

$Script:AiTritonCheck = New-Object System.Windows.Controls.CheckBox
$Script:AiTritonCheck.Content = 'Require Triton'
$Script:AiTritonCheck.VerticalAlignment = 'Center'
$Script:AiTritonCheck.IsChecked = $false

$aiOptsWrap.Children.Add($lblBack) | Out-Null
$aiOptsWrap.Children.Add($Script:AiBackendCombo) | Out-Null
$aiOptsWrap.Children.Add($lblRt) | Out-Null
$aiOptsWrap.Children.Add($Script:AiRuntimeCombo) | Out-Null
$aiOptsWrap.Children.Add($Script:AiTritonCheck) | Out-Null
$aiOptsBar.Child = $aiOptsWrap
$WorkloadsHost.Children.Add($aiOptsBar) | Out-Null

$aiWrap = New-Object System.Windows.Controls.WrapPanel
$aiWrap.Orientation = 'Horizontal'
foreach ($ai in $Catalog.AiScenarios) {
    $aiCompat = Get-WindevuiItemCompatibility -Category 'AiScenarios' -Id $ai.Id -HostContext $Script:HostContext
    $aiCompatible = [bool]$aiCompat.Compatible

    $card = New-Object System.Windows.Controls.Border
    $card.Width = 272
    $card.MinHeight = 98
    $card.Margin = [System.Windows.Thickness]::new(0, 0, 10, 10)
    $card.Padding = [System.Windows.Thickness]::new(12)
    $card.CornerRadius = [System.Windows.CornerRadius]::new(8)
    $card.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
    $card.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'CardStrokeColorDefaultBrush')
    $card.BorderThickness = [System.Windows.Thickness]::new(1)
    $card.Cursor = if ($aiCompatible) { 'Hand' } else { 'Arrow' }
    if (-not $aiCompatible) {
        $card.Opacity = 0.55
        $card.ToolTip = $aiCompat.Reason
    }
    $card.Add_MouseEnter({
        param($s, $e)
        if ($s.Tag.IsEnabled -and -not [bool]$s.Tag.IsChecked) {
            $s.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorSecondaryBrush')
        }
    })
    $card.Add_MouseLeave({
        param($s, $e)
        if ($s.Tag.IsEnabled -and -not [bool]$s.Tag.IsChecked) {
            $s.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
        }
    })

    $dock = New-Object System.Windows.Controls.Grid
    $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = [System.Windows.GridLength]::Auto
    $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
    $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = [System.Windows.GridLength]::Auto
    $dock.ColumnDefinitions.Add($c0); $dock.ColumnDefinitions.Add($c1); $dock.ColumnDefinitions.Add($c2)

    $logoTile = New-OfficialLogoTile -ResourceKey $ai.Logo
    $logoTile.Margin = [System.Windows.Thickness]::new(0, 0, 12, 0)
    [System.Windows.Controls.Grid]::SetColumn($logoTile, 0)
    $dock.Children.Add($logoTile) | Out-Null

    $info = New-Object System.Windows.Controls.StackPanel
    $nTb = New-Object System.Windows.Controls.TextBlock
    $nTb.Text = $ai.Name
    $nTb.FontWeight = 'SemiBold'
    $nTb.FontSize = 14
    $nTb.TextWrapping = 'Wrap'
    $nTb.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorPrimaryBrush')

    $dTb = New-Object System.Windows.Controls.TextBlock
    $dTb.Text = if ($aiCompatible) { $ai.Desc } else { "$($ai.Desc) (Unavailable on this PC: Requires $($aiCompat.ShortReason))" }
    $dTb.FontSize = 12
    $dTb.TextWrapping = 'Wrap'
    $dTb.Margin = [System.Windows.Thickness]::new(0, 3, 0, 0)
    $dTb.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')

    $info.Children.Add($nTb) | Out-Null
    $info.Children.Add($dTb) | Out-Null
    [System.Windows.Controls.Grid]::SetColumn($info, 1)
    $dock.Children.Add($info) | Out-Null

    $rightCol = New-Object System.Windows.Controls.Grid
    $rightCol.Margin = [System.Windows.Thickness]::new(6, 0, 0, 0)

    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.IsChecked = $false
    $cb.IsEnabled = $aiCompatible
    $cb.MinWidth = 0
    $cb.VerticalAlignment = 'Top'
    $cb.HorizontalAlignment = 'Right'
    $rightCol.Children.Add($cb) | Out-Null

    $originIcon = New-SourceOriginIcon -IsCommunity $false -VerticalAlign 'Bottom' -HorizontalAlign 'Right'
    $rightCol.Children.Add($originIcon) | Out-Null

    [System.Windows.Controls.Grid]::SetColumn($rightCol, 2)
    $dock.Children.Add($rightCol) | Out-Null

    $card.Child = $dock
    $card.Tag = $cb
    $CheckBoxes.AiScenarios[$ai.Id] = $cb
    $AiCardBorders[$ai.Id] = $card

    $card.Add_MouseLeftButtonUp({
        param($s, $e)
        if (Test-ClickInsideControlType -SourceObj $e.OriginalSource -TargetType ([System.Windows.Controls.CheckBox])) { return }
        if ($s.Tag.IsEnabled) {
            $s.Tag.IsChecked = -not [bool]$s.Tag.IsChecked
        }
    })
    $cb.Add_Checked({ On-ComponentToggled })
    $cb.Add_Unchecked({ On-ComponentToggled })

    $aiWrap.Children.Add($card) | Out-Null
}
$WorkloadsHost.Children.Add($aiWrap) | Out-Null

# ---------------------------------------------------------------------------
# Tab 2: Individual Components (Searchable, with collapsible empty headers)
# ---------------------------------------------------------------------------
function Add-SearchableSection {
    param(
        [string] $Title,
        [string] $Subtitle,
        [object[]] $Rows
    )
    $hdr = New-SectionHeader -Title $Title -Subtitle $Subtitle
    $ComponentsHost.Children.Add($hdr) | Out-Null
    foreach ($r in $Rows) {
        $ComponentsHost.Children.Add($r.Border) | Out-Null
    }
    $Script:SearchSections += [pscustomobject]@{ Header = $hdr; Rows = $Rows }
}

foreach ($grp in @('Terminals & Shell', 'Git, Cloud & CLIs', 'Runtimes & SDKs', 'AI Coding Agents', 'Editors & IDEs')) {
    $rows = @()
    foreach ($pkg in ($Catalog.Packages | Where-Object { $_.Group -eq $grp })) {
        $bText = if ($pkg['Large']) { 'WinGet - Large' } else { 'WinGet' }
        $bTone = if ($pkg['Large']) { 'Caution' } else { 'Neutral' }
        $rows += New-ItemRow -Category 'Packages' -Id $pkg.Id -Title $pkg.Name -Description $pkg.Desc -BadgeText $bText -BadgeTone $bTone -Checked $pkg.Default
    }
    foreach ($ep in ($Catalog.ExtraPackages | Where-Object { $_.Group -eq $grp })) {
        $baseBadge = if ($ep['Badge']) { $ep['Badge'] } else { 'Installer' }
        $bText = if ($ep['Large']) { "$baseBadge - Large" } else { $baseBadge }
        $bTone = if ($ep['Large']) { 'Caution' } else { 'Neutral' }
        $rows += New-ItemRow -Category 'ExtraPackages' -Id $ep.Id -Title $ep.Name -Description $ep.Desc -BadgeText $bText -BadgeTone $bTone -Checked $ep.Default -IsCommunity $true
    }
    Add-SearchableSection -Title $grp -Subtitle '' -Rows $rows
}

$vsRows = @()
foreach ($vs in $Catalog.VisualStudioComponents) {
    $vsRows += New-ItemRow -Category 'VisualStudioComponents' -Id $vs.Id -Title $vs.Name -Description $vs.Desc -BadgeText 'VS Installer' -BadgeTone 'Neutral' -Checked $vs.Default
}
Add-SearchableSection -Title 'Visual Studio Community Workloads & Components' -Subtitle 'Added via Visual Studio Installer to Visual Studio Community 2026' -Rows $vsRows

$extRows = @()
foreach ($ext in $Catalog.VSCodeExtensions) {
    $extRows += New-ItemRow -Category 'VSCodeExtensions' -Id $ext.Id -Title $ext.Name -Description $ext.Desc -BadgeText 'VS Code' -BadgeTone 'Neutral' -Checked $ext.Default -IsCommunity ([bool]$ext['IsExtra'])
}
foreach ($de in $Catalog.DevExtras) {
    $extRows += New-ItemRow -Category 'DevExtras' -Id $de.Id -Title $de.Name -Description $de.Desc -BadgeText 'CLI' -BadgeTone 'Neutral' -Checked $de.Default
}
Add-SearchableSection -Title 'VS Code Extensions & Language Extras' -Subtitle '' -Rows $extRows

$NoSearchResultsText = New-Object System.Windows.Controls.TextBlock
$NoSearchResultsText.Text = 'No components match your search.'
$NoSearchResultsText.FontSize = 14
$NoSearchResultsText.Margin = [System.Windows.Thickness]::new(4, 16, 0, 0)
$NoSearchResultsText.Visibility = 'Collapsed'
$NoSearchResultsText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')
$ComponentsHost.Children.Add($NoSearchResultsText) | Out-Null

$ComponentSearchBox.Add_TextChanged({
    $q = $ComponentSearchBox.Text.Trim().ToLowerInvariant()
    $anyVisible = $false
    foreach ($sec in $Script:SearchSections) {
        $secVisible = $false
        foreach ($r in $sec.Rows) {
            $match = (-not $q) -or $r.Search.Contains($q)
            $r.Border.Visibility = if ($match) { 'Visible' } else { 'Collapsed' }
            if ($match) { $secVisible = $true; $anyVisible = $true }
        }
        $sec.Header.Visibility = if ($secVisible) { 'Visible' } else { 'Collapsed' }
    }
    $NoSearchResultsText.Visibility = if ($anyVisible) { 'Collapsed' } else { 'Visible' }
})

# ---------------------------------------------------------------------------
# Tab 3: Windows Settings
# ---------------------------------------------------------------------------
$WindowsSettingsHost.Children.Add((New-SectionHeader -Title 'System Settings (HKLM)' -Subtitle 'Machine-wide developer capabilities requiring Administrator rights')) | Out-Null
foreach ($t in $Catalog.SystemTweaks) {
    $row = New-ItemRow -Category 'SystemTweaks' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeTone 'Elevated' -Checked $t.Default
    $WindowsSettingsHost.Children.Add($row.Border) | Out-Null
}

$WindowsSettingsHost.Children.Add((New-SectionHeader -Title 'File Explorer (HKCU)' -Subtitle 'Developer-friendly Windows 11 Explorer defaults')) | Out-Null
foreach ($t in $Catalog.ExplorerTweaks) {
    $row = New-ItemRow -Category 'ExplorerTweaks' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeTone 'Neutral' -Checked $t.Default
    $WindowsSettingsHost.Children.Add($row.Border) | Out-Null
}
foreach ($t in $Catalog.ExplorerExtras) {
    $row = New-ItemRow -Category 'ExplorerExtras' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeTone 'Neutral' -Checked $t.Default -IsCommunity $true
    $WindowsSettingsHost.Children.Add($row.Border) | Out-Null
}

$WindowsSettingsHost.Children.Add((New-SectionHeader -Title 'Taskbar, Start, Search & Notifications')) | Out-Null
foreach ($t in $Catalog.TaskbarTweaks) {
    $tone = if ($t.Scope -eq 'Policy') { 'Caution' } else { 'Neutral' }
    $row = New-ItemRow -Category 'TaskbarTweaks' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeTone $tone -Checked $t.Default
    $WindowsSettingsHost.Children.Add($row.Border) | Out-Null
}
$ptRow = New-ItemRow -Category '' -Id '' -Title 'Disable PowerToys Always-on-Top notifications' -Description 'Sets HKCU\...\Notifications\Settings\Microsoft.PowerToysWin32\Enabled=0 (applies when PowerToys is selected)' -BadgeText 'HKCU' -BadgeTone 'Neutral' -Checked $true
$Script:PowerToysAotCheckBox = $ptRow.CheckBox
$WindowsSettingsHost.Children.Add($ptRow.Border) | Out-Null

$WindowsSettingsHost.Children.Add((New-SectionHeader -Title 'Microsoft Edge Policies (HKLM\Policies)' -Subtitle 'Note: Enabling Edge policies causes Edge to display "Managed by your organization"')) | Out-Null
foreach ($t in $Catalog.EdgeTweaks) {
    $row = New-ItemRow -Category 'EdgeTweaks' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeTone 'Caution' -Checked $t.Default
    $WindowsSettingsHost.Children.Add($row.Border) | Out-Null
}

# ---------------------------------------------------------------------------
# Tab 4: Terminal & WSL
# ---------------------------------------------------------------------------
$TerminalWslHost.Children.Add((New-SectionHeader -Title 'Personalization & Windows Terminal')) | Out-Null
foreach ($t in $Catalog.Terminal) {
    $row = New-ItemRow -Category 'Terminal' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeTone 'Neutral' -Checked $t.Default
    $TerminalWslHost.Children.Add($row.Border) | Out-Null
}
foreach ($t in $Catalog.Fonts) {
    $tone = if ($t.Scope -eq 'HKLM') { 'Elevated' } else { 'Neutral' }
    $row = New-ItemRow -Category 'Fonts' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeTone $tone -Checked $t.Default
    $TerminalWslHost.Children.Add($row.Border) | Out-Null
}
foreach ($t in $Catalog.PowerShellProfile) {
    $row = New-ItemRow -Category 'PowerShellProfile' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeTone 'Neutral' -Checked $t.Default
    $TerminalWslHost.Children.Add($row.Border) | Out-Null
}

$TerminalWslHost.Children.Add((New-SectionHeader -Title 'GitHub Copilot & WinUI Extras')) | Out-Null
foreach ($t in $Catalog.Copilot) {
    $row = New-ItemRow -Category 'Copilot' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeTone 'Neutral' -Checked $t.Default
    $TerminalWslHost.Children.Add($row.Border) | Out-Null
}

$TerminalWslHost.Children.Add((New-SectionHeader -Title 'WSL + Ubuntu')) | Out-Null
foreach ($t in $Catalog.Wsl) {
    $row = New-ItemRow -Category 'Wsl' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeTone 'Neutral' -Checked $t.Default
    $TerminalWslHost.Children.Add($row.Border) | Out-Null
}

$TerminalWslHost.Children.Add((New-SectionHeader -Title 'WSL Comfort Shell (Optional)' -Subtitle 'Runs src\wsl-comfort\install.ps1 inside Ubuntu after WSL is ready')) | Out-Null
$wcRow = New-ItemRow -Category '' -Id '' -Title 'Enable WSL Comfort Shell' -Description 'Installs zsh/bash, Starship prompt, modern CLI tools, Homebrew, clipboard shims & themed Terminal profile' -BadgeText 'WSL' -BadgeTone 'Neutral' -Checked $false
$Script:WslComfortCheckBox = $wcRow.CheckBox
$TerminalWslHost.Children.Add($wcRow.Border) | Out-Null

$wcSubPanel = New-Object System.Windows.Controls.Border
$wcSubPanel.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
$wcSubPanel.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'CardStrokeColorDefaultBrush')
$wcSubPanel.BorderThickness = [System.Windows.Thickness]::new(1)
$wcSubPanel.CornerRadius = [System.Windows.CornerRadius]::new(8)
$wcSubPanel.Padding = [System.Windows.Thickness]::new(14, 10, 14, 10)
$wcSubPanel.Margin = [System.Windows.Thickness]::new(24, 0, 0, 10)
$wcSubPanel.IsEnabled = $false
$Script:WslComfortSubPanel = $wcSubPanel

$wcSubStack = New-Object System.Windows.Controls.StackPanel
$shellRow = New-Object System.Windows.Controls.StackPanel
$shellRow.Orientation = 'Horizontal'
$shellRow.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
$shLbl = New-Object System.Windows.Controls.TextBlock
$shLbl.Text = 'Login shell:'
$shLbl.VerticalAlignment = 'Center'
$shLbl.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$shLbl.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')

$Script:WslComfortShellCombo = New-Object System.Windows.Controls.ComboBox
$Script:WslComfortShellCombo.Width = 110
@('zsh', 'bash') | ForEach-Object { $Script:WslComfortShellCombo.Items.Add($_) | Out-Null }
$Script:WslComfortShellCombo.SelectedIndex = 0
$shellRow.Children.Add($shLbl) | Out-Null
$shellRow.Children.Add($Script:WslComfortShellCombo) | Out-Null
$wcSubStack.Children.Add($shellRow) | Out-Null

# Only options supported natively by comfort-shell-bootstrap.sh (--no-prompt, --no-tools, --no-brew, --no-shims)
$wcOptsDef = @(
    @{ Key = 'Prompt';   Label = 'Install Starship prompt' }
    @{ Key = 'Tools';    Label = 'Install modern CLI tools (fzf, rg, fd, bat, eza, zoxide, jq, btop, tmux)' }
    @{ Key = 'Homebrew'; Label = 'Install Homebrew + gh, direnv, zoxide' }
    @{ Key = 'Shims';    Label = 'Install Windows clipboard & open shims (pbcopy, pbpaste, open)' }
)
foreach ($opt in $wcOptsDef) {
    $ocb = New-Object System.Windows.Controls.CheckBox
    $ocb.Content = $opt.Label
    $ocb.IsChecked = $true
    $ocb.Margin = [System.Windows.Thickness]::new(0, 0, 0, 5)
    $Script:WslComfortSubChecks[$opt.Key] = $ocb
    $wcSubStack.Children.Add($ocb) | Out-Null
}
$wcSubPanel.Child = $wcSubStack
$TerminalWslHost.Children.Add($wcSubPanel) | Out-Null

# ---------------------------------------------------------------------------
# Two-Way Sync, Shared-Component Protection & Summary Helpers
# ---------------------------------------------------------------------------
function Update-CardHighlights {
    $accentRes = $Window.TryFindResource('AccentFillColorDefaultBrush')
    $selectedBg = $null
    if ($accentRes -is [System.Windows.Media.SolidColorBrush]) {
        $c = $accentRes.Color
        $selectedBg = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromArgb(26, $c.R, $c.G, $c.B))
        $selectedBg.Freeze()
    }

    foreach ($wl in $WorkloadCards) {
        $cb = $WorkloadCheckBoxes[$wl.Id]
        $bd = $WorkloadCardBorders[$wl.Id]
        if ([bool]$cb.IsChecked) {
            $bd.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'AccentFillColorDefaultBrush')
            $bd.BorderThickness = [System.Windows.Thickness]::new(2)
            if ($selectedBg) { $bd.Background = $selectedBg }
            else { $bd.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorSecondaryBrush') }
        } else {
            $bd.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'CardStrokeColorDefaultBrush')
            $bd.BorderThickness = [System.Windows.Thickness]::new(1)
            $bd.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
        }
    }

    foreach ($ai in $Catalog.AiScenarios) {
        $cb = $CheckBoxes.AiScenarios[$ai.Id]
        $bd = $AiCardBorders[$ai.Id]
        if ([bool]$cb.IsChecked) {
            $bd.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'AccentFillColorDefaultBrush')
            $bd.BorderThickness = [System.Windows.Thickness]::new(2)
            if ($selectedBg) { $bd.Background = $selectedBg }
            else { $bd.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorSecondaryBrush') }
        } else {
            $bd.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'CardStrokeColorDefaultBrush')
            $bd.BorderThickness = [System.Windows.Thickness]::new(1)
            $bd.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
        }
    }
}

function Sync-WorkloadCardsFromComponents {
    $Script:SuppressSync = $true
    try {
        foreach ($wl in $WorkloadCards) {
            if (-not $WorkloadCheckBoxes[$wl.Id].IsEnabled) {
                $WorkloadCheckBoxes[$wl.Id].IsChecked = $false
                continue
            }
            $allOn = $true
            $hasAny = $false
            foreach ($cat in @('Packages', 'ExtraPackages', 'VisualStudioComponents', 'VSCodeExtensions', 'DevExtras', 'SystemTweaks', 'Copilot', 'Wsl')) {
                if ($wl.ContainsKey($cat)) {
                    foreach ($id in $wl[$cat]) {
                        $hasAny = $true
                        if ($CheckBoxes[$cat].ContainsKey($id) -and (-not $CheckBoxes[$cat][$id].IsEnabled -or -not [bool]$CheckBoxes[$cat][$id].IsChecked)) {
                            $allOn = $false
                        }
                    }
                }
            }
            if ($wl.ContainsKey('EnableWslComfort') -and $wl.EnableWslComfort) {
                $hasAny = $true
                if (-not [bool]$Script:WslComfortCheckBox.IsChecked) { $allOn = $false }
            }
            $WorkloadCheckBoxes[$wl.Id].IsChecked = ($hasAny -and $allOn)
        }
    } finally {
        $Script:SuppressSync = $false
    }
}

function Test-ComponentNeededByOtherCheckedWorkload {
    param([string] $ExcludeWorkloadId, [string] $Category, [string] $ItemId)
    foreach ($other in $WorkloadCards) {
        if ($other.Id -eq $ExcludeWorkloadId) { continue }
        if (-not [bool]$WorkloadCheckBoxes[$other.Id].IsChecked) { continue }
        if ($other.ContainsKey($Category) -and ($other[$Category] -contains $ItemId)) {
            return $true
        }
    }
    return $false
}

function Set-PresetComboToCustom {
    $Script:SuppressPresetEvent = $true
    try {
        # Index 5 is the "Custom" item so user can re-pick any real preset later.
        $PresetCombo.SelectedIndex = 5
    } finally {
        $Script:SuppressPresetEvent = $false
    }
}

function Sync-WorkloadCard {
    param($Workload, [bool] $IsChecked)
    if ($Script:SuppressSync) { return }
    $Script:SuppressSync = $true
    try {
        foreach ($cat in @('Packages', 'ExtraPackages', 'VisualStudioComponents', 'VSCodeExtensions', 'DevExtras', 'SystemTweaks', 'Copilot', 'Wsl')) {
            if ($Workload.ContainsKey($cat)) {
                foreach ($id in $Workload[$cat]) {
                    if (-not $CheckBoxes[$cat].ContainsKey($id)) { continue }
                    if ($IsChecked) {
                        if ($CheckBoxes[$cat][$id].IsEnabled) {
                            $CheckBoxes[$cat][$id].IsChecked = $true
                        }
                    } elseif (-not (Test-ComponentNeededByOtherCheckedWorkload -ExcludeWorkloadId $Workload.Id -Category $cat -ItemId $id)) {
                        $CheckBoxes[$cat][$id].IsChecked = $false
                    }
                }
            }
        }
        if ($Workload.ContainsKey('EnableWslComfort') -and $Workload.EnableWslComfort) {
            $Script:WslComfortCheckBox.IsChecked = $IsChecked
        }
    } finally {
        $Script:SuppressSync = $false
    }
    Sync-WorkloadCardsFromComponents
    Set-PresetComboToCustom
    Update-DependentSubControls
    Update-CardHighlights
    Update-SummaryPanel
}

function Update-DependentSubControls {
    $Script:WslComfortSubPanel.IsEnabled = [bool]$Script:WslComfortCheckBox.IsChecked
    $Script:PowerToysAotCheckBox.IsEnabled = [bool]$CheckBoxes.Packages['PowerToys'].IsChecked
}

function On-ComponentToggled {
    if ($Script:SuppressSync) { return }
    # If WSL Comfort Shell is enabled manually in Tab 4 during Install, ensure WSL + Ubuntu are checked too.
    # Never auto-check WSL/Ubuntu in Uninstall mode — doing so would schedule Ubuntu removal and delete distro data.
    if ((-not [bool]$ModeUninstallRadio.IsChecked) -and [bool]$Script:WslComfortCheckBox.IsChecked) {
        $Script:SuppressSync = $true
        try {
            $CheckBoxes.Wsl['WslComponents'].IsChecked = $true
            $CheckBoxes.Wsl['WslUbuntu'].IsChecked = $true
        } finally {
            $Script:SuppressSync = $false
        }
    }
    Sync-WorkloadCardsFromComponents
    Set-PresetComboToCustom
    Update-DependentSubControls
    Update-CardHighlights
    Update-SummaryPanel
}

function Get-CurrentSelectionObject {
    # Iterate $Catalog[$Cat] in deterministic catalog order (never unordered hashtable .Keys).
    $getOrderedChecked = {
        param([string] $Cat)
        @($Catalog[$Cat] | Where-Object { $CheckBoxes[$Cat][$_.Id].IsEnabled -and [bool]$CheckBoxes[$Cat][$_.Id].IsChecked } | ForEach-Object { $_.Id })
    }

    $aiSelected = @()
    foreach ($ai in $Catalog.AiScenarios) {
        if ($CheckBoxes.AiScenarios[$ai.Id].IsEnabled -and [bool]$CheckBoxes.AiScenarios[$ai.Id].IsChecked) {
            $aiSelected += [ordered]@{
                Id            = $ai.Id
                Backend       = [string]$Script:AiBackendCombo.SelectedItem
                Runtime       = [string]$Script:AiRuntimeCombo.SelectedItem
                RequireTriton = [bool]$Script:AiTritonCheck.IsChecked
            }
        }
    }

    return [ordered]@{
        SchemaVersion          = 2
        Packages               = @(& $getOrderedChecked 'Packages')
        ExtraPackages          = @(& $getOrderedChecked 'ExtraPackages')
        VisualStudioComponents = @(& $getOrderedChecked 'VisualStudioComponents')
        VSCodeExtensions       = @(& $getOrderedChecked 'VSCodeExtensions')
        DevExtras              = @(& $getOrderedChecked 'DevExtras')
        SystemTweaks           = @(& $getOrderedChecked 'SystemTweaks')
        ExplorerTweaks         = @(& $getOrderedChecked 'ExplorerTweaks')
        ExplorerExtras         = @(& $getOrderedChecked 'ExplorerExtras')
        TaskbarTweaks          = @(& $getOrderedChecked 'TaskbarTweaks')
        PowerToysAotOff        = [bool]$Script:PowerToysAotCheckBox.IsChecked
        EdgeTweaks             = @(& $getOrderedChecked 'EdgeTweaks')
        Fonts                  = @(& $getOrderedChecked 'Fonts')
        Terminal               = @(& $getOrderedChecked 'Terminal')
        PowerShellProfile      = @(& $getOrderedChecked 'PowerShellProfile')
        Copilot                = @(& $getOrderedChecked 'Copilot')
        Wsl                    = @(& $getOrderedChecked 'Wsl')
        EnableWslComfort       = [bool]$Script:WslComfortCheckBox.IsChecked
        WslComfortOptions      = [ordered]@{
            Shell    = [string]$Script:WslComfortShellCombo.SelectedItem
            NoPrompt = -not [bool]$Script:WslComfortSubChecks['Prompt'].IsChecked
            NoTools  = -not [bool]$Script:WslComfortSubChecks['Tools'].IsChecked
            NoBrew   = -not [bool]$Script:WslComfortSubChecks['Homebrew'].IsChecked
            NoShims  = -not [bool]$Script:WslComfortSubChecks['Shims'].IsChecked
        }
        AiScenarios            = $aiSelected
    }
}

function Apply-SelectionObject {
    param($Obj)
    $compatAction = if ([bool]$ModeUninstallRadio.IsChecked) { 'Uninstall' } else { 'Full' }
    $resolved = Resolve-WindevuiCompatibleSelection -Selection $Obj -Action $compatAction -HostContext $Script:HostContext
    $cleanSel = $resolved.Selection
    $excluded = @($resolved.Excluded)

    if ($excluded.Count -gt 0) {
        $skippedList = @($excluded | ForEach-Object { "$($_.Id) ($($_.ShortReason))" } | Select-Object -Unique) -join ', '
        $Script:ImportCompatibilityNotice = "Imported config omitted unsupported options for this Windows host (build $($Script:HostContext.OSBuild), $($Script:HostContext.Architecture)): $skippedList."
    } else {
        $Script:ImportCompatibilityNotice = ''
    }

    $Script:SuppressSync = $true
    try {
        foreach ($cat in $CheckBoxes.Keys) {
            if ($cat -eq 'AiScenarios') {
                $aiIds = @()
                $firstAi = $null
                $rawAi = Get-WindevuiObjectProperty -Object $cleanSel -Name 'AiScenarios' -Default @()
                foreach ($entry in @($rawAi)) {
                    $entryId = [string](Get-WindevuiObjectProperty -Object $entry -Name 'Id' -Default '')
                    if ($entryId) {
                        $aiIds += $entryId
                        if (-not $firstAi) { $firstAi = $entry }
                    }
                }
                foreach ($k in $CheckBoxes.AiScenarios.Keys) {
                    $cb = $CheckBoxes.AiScenarios[$k]
                    $cb.IsChecked = ($cb.IsEnabled -and ($aiIds -contains $k))
                }
                # Restore AI backend/runtime/triton options from sanitized imported config
                $firstBackend = [string](Get-WindevuiObjectProperty -Object $firstAi -Name 'Backend' -Default '')
                $firstRuntime = [string](Get-WindevuiObjectProperty -Object $firstAi -Name 'Runtime' -Default '')
                $firstTriton  = [bool](Get-WindevuiObjectProperty -Object $firstAi -Name 'RequireTriton' -Default $false)
                $Script:AiBackendCombo.SelectedItem = if ($firstBackend -and $Script:AiBackendCombo.Items.Contains($firstBackend)) { $firstBackend } else { 'Auto' }
                $Script:AiRuntimeCombo.SelectedItem = if ($firstRuntime -and $Script:AiRuntimeCombo.Items.Contains($firstRuntime)) { $firstRuntime } else { 'None' }
                $Script:AiTritonCheck.IsChecked     = $firstTriton
                continue
            }
            $vals = @(Get-WindevuiObjectProperty -Object $cleanSel -Name $cat -Default @())
            foreach ($k in $CheckBoxes[$cat].Keys) {
                $cb = $CheckBoxes[$cat][$k]
                $cb.IsChecked = ($cb.IsEnabled -and ($vals -contains $k))
            }
        }

        $Script:PowerToysAotCheckBox.IsChecked = [bool](Get-WindevuiObjectProperty -Object $cleanSel -Name 'PowerToysAotOff' -Default $true)
        $Script:WslComfortCheckBox.IsChecked   = [bool](Get-WindevuiObjectProperty -Object $cleanSel -Name 'EnableWslComfort' -Default $false)

        # Restore WSL Comfort Shell sub-options
        $wco = Get-WindevuiObjectProperty -Object $cleanSel -Name 'WslComfortOptions' -Default $null
        $wcoShell = [string](Get-WindevuiObjectProperty -Object $wco -Name 'Shell' -Default '')
        $Script:WslComfortShellCombo.SelectedItem = if ($wcoShell -and $Script:WslComfortShellCombo.Items.Contains($wcoShell)) { $wcoShell } else { 'zsh' }
        $noPrompt = Get-WindevuiObjectProperty -Object $wco -Name 'NoPrompt' -Default $null
        if ($null -eq $noPrompt) { $noPrompt = Get-WindevuiObjectProperty -Object $wco -Name 'NoStarship' -Default $false }
        $noTools = Get-WindevuiObjectProperty -Object $wco -Name 'NoTools' -Default $null
        if ($null -eq $noTools) { $noTools = Get-WindevuiObjectProperty -Object $wco -Name 'NoCliTools' -Default $false }
        $noBrew  = [bool](Get-WindevuiObjectProperty -Object $wco -Name 'NoBrew' -Default $false)
        $noShims = [bool](Get-WindevuiObjectProperty -Object $wco -Name 'NoShims' -Default $false)
        $Script:WslComfortSubChecks['Prompt'].IsChecked   = -not [bool]$noPrompt
        $Script:WslComfortSubChecks['Tools'].IsChecked    = -not [bool]$noTools
        $Script:WslComfortSubChecks['Homebrew'].IsChecked = -not $noBrew
        $Script:WslComfortSubChecks['Shims'].IsChecked    = -not $noShims
    } finally {
        $Script:SuppressSync = $false
    }
    Sync-WorkloadCardsFromComponents
    Set-PresetComboToCustom
    Update-DependentSubControls
    Update-CardHighlights
    Update-SummaryPanel
}

function Apply-Preset {
    param([string] $PresetName)
    if ($PresetName -eq 'Custom') { return }
    $Script:ImportCompatibilityNotice = ''
    $Script:SuppressSync = $true
    try {
        foreach ($cat in $CheckBoxes.Keys) {
            if ($cat -eq 'AiScenarios') {
                foreach ($k in $CheckBoxes.AiScenarios.Keys) { $CheckBoxes.AiScenarios[$k].IsChecked = $false }
                continue
            }
            foreach ($item in $Catalog[$cat]) {
                $val = switch ($PresetName) {
                    'Curated Full (Default)' { [bool]$item.Default }
                    'Full Workstation'       { if ($item.ContainsKey('MsFull')) { [bool]$item.MsFull } else { $false } }
                    'Standard Workstation'   { if ($item.ContainsKey('MsStd'))  { [bool]$item.MsStd }  else { $false } }
                    'Windows Tweaks Only'    {
                        if ($cat -in @('SystemTweaks', 'ExplorerTweaks', 'ExplorerExtras', 'TaskbarTweaks')) { [bool]$item.Default }
                        elseif ($cat -eq 'Terminal' -and $item.Id -eq 'DarkTheme') { $true }
                        else { $false }
                    }
                    default { $false }
                }
                $cb = $CheckBoxes[$cat][$item.Id]
                $cb.IsChecked = ($cb.IsEnabled -and $val)
            }
        }
        $Script:PowerToysAotCheckBox.IsChecked = ($PresetName -in @('Curated Full (Default)', 'Full Workstation', 'Standard Workstation'))
        $Script:WslComfortCheckBox.IsChecked = $false
        $Script:WslComfortShellCombo.SelectedIndex = 0
        foreach ($k in $Script:WslComfortSubChecks.Keys) { $Script:WslComfortSubChecks[$k].IsChecked = $true }
        $Script:AiBackendCombo.SelectedIndex = 0
        $Script:AiRuntimeCombo.SelectedIndex = 0
        $Script:AiTritonCheck.IsChecked = $false
    } finally {
        $Script:SuppressSync = $false
    }
    Sync-WorkloadCardsFromComponents
    Update-DependentSubControls
    Update-CardHighlights
    Update-SummaryPanel
}

function New-FluentInfoBar {
    param(
        [string] $Message,
        [Wpf.Ui.Controls.InfoBarSeverity] $Severity = [Wpf.Ui.Controls.InfoBarSeverity]::Warning
    )
    $bar = [Wpf.Ui.Controls.InfoBar]::new()
    $bar.IsOpen = $true
    $bar.IsClosable = $false
    $bar.Severity = $Severity
    $bar.Message = $Message
    $bar.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
    return $bar
}

function Update-SummaryPanel {
    if ($Script:SuppressSync) { return }
    $sel = Get-CurrentSelectionObject
    $isUninstall = [bool]$ModeUninstallRadio.IsChecked

    $pkgCount  = $sel.Packages.Count + $sel.ExtraPackages.Count + $sel.VisualStudioComponents.Count + $sel.VSCodeExtensions.Count + $sel.DevExtras.Count
    $twkCount  = $sel.SystemTweaks.Count + $sel.ExplorerTweaks.Count + $sel.ExplorerExtras.Count + $sel.TaskbarTweaks.Count + $sel.EdgeTweaks.Count
    $termCount = $sel.Fonts.Count + $sel.Terminal.Count + $sel.PowerShellProfile.Count + $sel.Copilot.Count + $sel.Wsl.Count + $(if ($sel.EnableWslComfort) { 1 } else { 0 })
    $aiCount   = $sel.AiScenarios.Count

    foreach ($pair in @(
        @($StatPackages, $pkgCount),
        @($StatTweaks,   $twkCount),
        @($StatTermWsl,  $termCount),
        @($StatAi,       $aiCount)
    )) {
        $pair[0].Text = [string]$pair[1]
        $fgKey = if ($pair[1] -gt 0) { 'TextFillColorPrimaryBrush' } else { 'TextFillColorTertiaryBrush' }
        $pair[0].SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, $fgKey)
    }

    $NoticesHost.Children.Clear()
    if ($Script:ImportCompatibilityNotice) {
        $NoticesHost.Children.Add((New-FluentInfoBar -Message $Script:ImportCompatibilityNotice -Severity ([Wpf.Ui.Controls.InfoBarSeverity]::Informational))) | Out-Null
    }
    if ($isUninstall) {
        $NoticesHost.Children.Add((New-FluentInfoBar -Message 'Uninstall mode removes selected tools and resets selected settings. Selecting WSL permanently deletes Ubuntu data.' -Severity ([Wpf.Ui.Controls.InfoBarSeverity]::Error))) | Out-Null
    } else {
        if ($sel.Wsl.Count -gt 0) {
            $NoticesHost.Children.Add((New-FluentInfoBar -Message 'WSL selected: 1 automatic reboot may occur. Setup resumes automatically after sign-in.')) | Out-Null
        }
        if ($sel.Packages -contains 'VisualStudioCommunity') {
            $NoticesHost.Children.Add((New-FluentInfoBar -Message 'Visual Studio selected: multi-GB download. Close Visual Studio before running.')) | Out-Null
        }
        if ($sel.VisualStudioComponents.Count -gt 0 -and -not ($sel.Packages -contains 'VisualStudioCommunity')) {
            $NoticesHost.Children.Add((New-FluentInfoBar -Message 'VS workloads require Visual Studio Community 2026 to be installed or selected.')) | Out-Null
        }
        if ($sel.EdgeTweaks.Count -gt 0) {
            $NoticesHost.Children.Add((New-FluentInfoBar -Message 'Edge policies selected: Edge will display "Managed by your organization".')) | Out-Null
        }
    }

    $SummaryListHost.Children.Clear()
    $sections = @(
        @{ Title = 'Packages';        Items = @($sel.Packages + $sel.ExtraPackages) }
        @{ Title = 'VS & Extensions'; Items = @($sel.VisualStudioComponents + $sel.VSCodeExtensions + $sel.DevExtras) }
        @{ Title = 'Windows Tweaks';  Items = @($sel.SystemTweaks + $sel.ExplorerTweaks + $sel.ExplorerExtras + $sel.TaskbarTweaks + $sel.EdgeTweaks) }
        @{ Title = 'Terminal & WSL';  Items = @($sel.Fonts + $sel.Terminal + $sel.PowerShellProfile + $sel.Copilot + $sel.Wsl + $(if ($sel.EnableWslComfort) { @('WslComfortShell') } else { @() })) }
        @{ Title = 'AI Workloads';    Items = @($sel.AiScenarios | ForEach-Object { $_.Id }) }
    )
    foreach ($sec in $sections) {
        if ($sec.Items.Count -eq 0) { continue }
        $hdr = New-Object System.Windows.Controls.TextBlock
        $hdr.Text = "$($sec.Title) ($($sec.Items.Count))"
        $hdr.FontWeight = 'SemiBold'
        $hdr.FontSize = 12
        $hdr.Margin = [System.Windows.Thickness]::new(0, 6, 0, 2)
        $hdr.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'AccentTextFillColorPrimaryBrush')
        $SummaryListHost.Children.Add($hdr) | Out-Null

        $body = New-Object System.Windows.Controls.TextBlock
        $body.Text = ($sec.Items -join ', ')
        $body.FontSize = 12
        $body.TextWrapping = 'Wrap'
        $body.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')
        $SummaryListHost.Children.Add($body) | Out-Null
    }

    $mockSuffix = if ($Mock) { ' [Mock Mode]' } else { '' }
    $tabCount = if ($MainTabs) { $MainTabs.Items.Count } else { 0 }
    $tabIndex = if ($MainTabs -and $MainTabs.SelectedIndex -ge 0) { $MainTabs.SelectedIndex } else { 0 }
    $isFinalTab = ($tabCount -le 1) -or ($tabIndex -ge ($tabCount - 1))

    if ($isUninstall) {
        $removablePkgs = @($sel.Packages | Where-Object { $_ -notin @('Terminal', 'VCRedist') })
        $actionableCount = $removablePkgs.Count + $sel.ExtraPackages.Count + $twkCount +
            $sel.Terminal.Count + $sel.PowerShellProfile.Count + $sel.Copilot.Count + $sel.Wsl.Count
        if ($isFinalTab) {
            $InstallBtn.Content = 'Uninstall'
            $InstallBtn.Appearance = [Wpf.Ui.Controls.ControlAppearance]::Danger
            if ($InstallBtnIcon) {
                $InstallBtnIcon.Symbol = [System.Enum]::Parse([Wpf.Ui.Controls.SymbolRegular], 'Delete24')
            }
            $InstallBtn.IsEnabled = ($actionableCount -gt 0)
            $FooterStatus.Text = "$actionableCount uninstallable/resettable items selected. Ready to uninstall.$mockSuffix"
        } else {
            $nextTabHeader = [string]$MainTabs.Items[$tabIndex + 1].Header
            $InstallBtn.Content = 'Continue'
            $InstallBtn.Appearance = [Wpf.Ui.Controls.ControlAppearance]::Primary
            if ($InstallBtnIcon) {
                $InstallBtnIcon.Symbol = [System.Enum]::Parse([Wpf.Ui.Controls.SymbolRegular], 'ArrowRight24')
            }
            $InstallBtn.IsEnabled = $true
            $FooterStatus.Text = "$actionableCount uninstallable/resettable items selected. Step $($tabIndex + 1) of $tabCount - click Continue for $nextTabHeader.$mockSuffix"
        }
    } else {
        $total = $pkgCount + $twkCount + $termCount + $aiCount
        if ($isFinalTab) {
            $InstallBtn.Content = 'Install'
            $InstallBtn.Appearance = [Wpf.Ui.Controls.ControlAppearance]::Primary
            if ($InstallBtnIcon) {
                $InstallBtnIcon.Symbol = [System.Enum]::Parse([Wpf.Ui.Controls.SymbolRegular], 'ArrowDownload24')
            }
            $InstallBtn.IsEnabled = ($total -gt 0)
            $FooterStatus.Text = "$total items selected. Ready to install.$mockSuffix"
        } else {
            $nextTabHeader = [string]$MainTabs.Items[$tabIndex + 1].Header
            $InstallBtn.Content = 'Continue'
            $InstallBtn.Appearance = [Wpf.Ui.Controls.ControlAppearance]::Primary
            if ($InstallBtnIcon) {
                $InstallBtnIcon.Symbol = [System.Enum]::Parse([Wpf.Ui.Controls.SymbolRegular], 'ArrowRight24')
            }
            $InstallBtn.IsEnabled = $true
            $FooterStatus.Text = "$total items selected. Step $($tabIndex + 1) of $tabCount - click Continue for $nextTabHeader.$mockSuffix"
        }
    }
}

# ---------------------------------------------------------------------------
# In-UI Installation Progress View (Shared Engine for Real Mode & Mock Mode)
# ---------------------------------------------------------------------------
$Script:ProgressState = @{
    InProgressView      = $false
    IsRunning           = $false
    IsMock              = $false
    RunAction           = 'Full'
    StartedAtUtc        = [DateTime]::UtcNow
    WorkerStarted       = $false
    MutexObserved       = $false
    MutexReleasedTicks  = 0
    LauncherProcess     = $null
    LauncherExitedAtUtc = $null
    LiveLogPath         = (Join-Path $ScriptDir 'custom-log.txt')
    PreLogExisted       = $false
    PreLogWriteUtc      = [DateTime]::MinValue
    PreLogLength        = [int64]-1
    LogStarted          = $false
    LogByteOffset       = [int64]0
    PartialLine         = ''
    Phases              = @()
    ActivePhaseIndex    = -1
    TotalPhases         = 0
    DoneCount           = 0
    AlreadyOkCount      = 0
    WarnedCount         = 0
    LogLineCount        = 0
    LastPercent         = 0
    CompletionSeen      = $false
    CompletionResult    = ''
    CompletionSeenAtUtc = $null
    RebootPending       = $false
    WaitingHintShown    = $false
    MockQueue           = $null
    Timer               = $null
}
$Script:ForceCloseWindow = $false

# Build lookup of friendly names from $Catalog for realistic step labels in Mock Mode.
$Script:CatalogNameMap = @{}
foreach ($catKey in $Catalog.Keys) {
    foreach ($item in $Catalog[$catKey]) {
        if ($item.ContainsKey('Id') -and $item.ContainsKey('Name')) {
            $Script:CatalogNameMap[[string]$item.Id] = [string]$item.Name
        }
    }
}

function Get-CatalogStepLabel {
    param([string] $Id, [string] $Action = 'Full')
    $friendly = if ($Script:CatalogNameMap.ContainsKey($Id)) { $Script:CatalogNameMap[$Id] } else { $Id }
    if ($Action -eq 'Uninstall') { return "Removing / resetting $friendly" }
    return "Applying $friendly"
}

function Get-PlannedPhasesFromSelection {
    param(
        [Parameter(Mandatory)] $Selection,
        [ValidateSet('Full', 'Uninstall')] [string] $RunAction = 'Full'
    )

    $Selection = (Resolve-WindevuiCompatibleSelection -Selection $Selection -Action $RunAction -HostContext $Script:HostContext).Selection

    $packages         = @($Selection.Packages)
    $extraPackages    = @($Selection.ExtraPackages)
    $vsComponents     = @($Selection.VisualStudioComponents)
    $vscodeExtensions = @($Selection.VSCodeExtensions)
    $devExtras        = @($Selection.DevExtras)
    $systemTweaks     = @($Selection.SystemTweaks)
    $explorerTweaks   = @($Selection.ExplorerTweaks)
    $explorerExtras   = @($Selection.ExplorerExtras)
    $taskbarTweaks    = @($Selection.TaskbarTweaks)
    $edgeTweaks       = @($Selection.EdgeTweaks)
    $fontSteps        = @($Selection.Fonts)
    $terminalSteps    = @($Selection.Terminal)
    $profileSteps     = @($Selection.PowerShellProfile)
    $copilotSteps     = @($Selection.Copilot)
    $wslSteps         = @($Selection.Wsl)
    $aiScenarios      = @($Selection.AiScenarios)
    $enableWslComfort = [bool]$Selection.EnableWslComfort

    $phases = @()

    if ($RunAction -ne 'Uninstall') {
        $phases += [pscustomobject]@{
            Title     = 'Getting ready'
            File      = 'prerequisites.ps1'
            Uninstall = $false
            Steps     = @(
                @{ Name = 'CheckAdmin';      Desc = 'Verify Administrator privileges'; AlreadyOk = $true }
                @{ Name = 'WinGet';          Desc = 'Check WinGet package manager';    AlreadyOk = $true }
                @{ Name = 'ExecutionPolicy'; Desc = 'Verify PowerShell prerequisites'; AlreadyOk = $true }
            )
        }
    }

    $uninstallablePackages = @($packages | Where-Object { $_ -notin @('Terminal', 'VCRedist') })
    if (($RunAction -ne 'Uninstall' -and $packages.Count -gt 0) -or ($RunAction -eq 'Uninstall' -and $uninstallablePackages.Count -gt 0)) {
        $pkgList = if ($RunAction -eq 'Uninstall') { $uninstallablePackages } else { $packages }
        $pkgStepObjs = @($pkgList | ForEach-Object { @{ Name = $_; Desc = (Get-CatalogStepLabel -Id $_ -Action $RunAction); AlreadyOk = $false } })
        $phases += [pscustomobject]@{
            Title     = 'Packages'
            File      = 'packages.ps1'
            Uninstall = $true
            Steps     = $pkgStepObjs
        }
    }

    $customPreSteps = @($extraPackages) + @($explorerExtras)
    if ($RunAction -ne 'Uninstall' -and ($devExtras -contains 'TypeScriptCompiler') -and ($packages -contains 'nvmForNode') -and ($packages -notcontains 'NodeJS')) {
        $customPreSteps += 'NvmNodeLts'
    }
    if ($customPreSteps.Count -gt 0) {
        $phases += [pscustomobject]@{
            Title     = 'Community extras & tweaks'
            File      = 'custom-extras.ps1'
            Uninstall = $true
            Steps     = @($customPreSteps | ForEach-Object { @{ Name = $_; Desc = (Get-CatalogStepLabel -Id $_ -Action $RunAction); AlreadyOk = $false } })
        }
    }

    if ($RunAction -ne 'Uninstall' -and $vsComponents.Count -gt 0) {
        $phases += [pscustomobject]@{
            Title     = 'Visual Studio workloads'
            File      = 'visual-studio.ps1'
            Uninstall = $false
            Steps     = @($vsComponents | ForEach-Object { @{ Name = $_; Desc = (Get-CatalogStepLabel -Id $_ -Action $RunAction); AlreadyOk = $false } })
        }
    }

    if ($RunAction -ne 'Uninstall') {
        if ($devExtras -contains 'TypeScriptCompiler') {
            $phases += [pscustomobject]@{
                Title     = 'TypeScript compiler'
                File      = 'typescript.ps1'
                Uninstall = $false
                Steps     = @(@{ Name = 'TypeScriptCompiler'; Desc = 'Install global TypeScript compiler (tsc)'; AlreadyOk = $false })
            }
        }
        if ($devExtras -contains 'RustToolchain') {
            $phases += [pscustomobject]@{
                Title     = 'Rust toolchain'
                File      = 'rust-toolchain.ps1'
                Uninstall = $false
                Steps     = @(@{ Name = 'RustToolchain'; Desc = 'Configure Rust stable toolchain via rustup'; AlreadyOk = $false })
            }
        }
        if ($vscodeExtensions.Count -gt 0) {
            $phases += [pscustomobject]@{
                Title     = 'VS Code extensions'
                File      = 'vscode-extensions.ps1'
                Uninstall = $false
                Steps     = @($vscodeExtensions | ForEach-Object { @{ Name = $_; Desc = (Get-CatalogStepLabel -Id $_ -Action $RunAction); AlreadyOk = $false } })
            }
        }
        if ($devExtras -contains 'PSScriptAnalyzer') {
            $phases += [pscustomobject]@{
                Title     = 'PSScriptAnalyzer settings'
                File      = 'powershell-analyzer.ps1'
                Uninstall = $false
                Steps     = @(@{ Name = 'PSScriptAnalyzer'; Desc = 'Configure PSScriptAnalyzer settings in VS Code'; AlreadyOk = $false })
            }
        }
    }

    if ($systemTweaks.Count -gt 0) {
        $phases += [pscustomobject]@{
            Title     = 'System settings'
            File      = 'registry-system.ps1'
            Uninstall = $true
            Steps     = @($systemTweaks | ForEach-Object { @{ Name = $(if ($RunAction -eq 'Uninstall') { "${_}Reset" } else { $_ }); Desc = (Get-CatalogStepLabel -Id $_ -Action $RunAction); AlreadyOk = $false } })
        }
    }

    if ($explorerTweaks.Count -gt 0) {
        $phases += [pscustomobject]@{
            Title     = 'File Explorer tweaks'
            File      = 'registry-explorer.ps1'
            Uninstall = $true
            Steps     = @($explorerTweaks | ForEach-Object { @{ Name = $(if ($RunAction -eq 'Uninstall') { "${_}Reset" } else { $_ }); Desc = (Get-CatalogStepLabel -Id $_ -Action $RunAction); AlreadyOk = $false } })
        }
    }

    if ($taskbarTweaks.Count -gt 0) {
        $phases += [pscustomobject]@{
            Title     = 'Taskbar, search & start tweaks'
            File      = 'registry-taskbar-search.ps1'
            Uninstall = $true
            Steps     = @($taskbarTweaks | ForEach-Object { @{ Name = $(if ($RunAction -eq 'Uninstall') { "${_}Reset" } else { $_ }); Desc = (Get-CatalogStepLabel -Id $_ -Action $RunAction); AlreadyOk = $false } })
        }
    }

    if ($edgeTweaks.Count -gt 0) {
        $phases += [pscustomobject]@{
            Title     = 'Microsoft Edge policies'
            File      = 'edge.ps1'
            Uninstall = $true
            Steps     = @($edgeTweaks | ForEach-Object { @{ Name = $(if ($RunAction -eq 'Uninstall') { "${_}Reset" } else { $_ }); Desc = (Get-CatalogStepLabel -Id $_ -Action $RunAction); AlreadyOk = $false } })
        }
    }

    if ($RunAction -ne 'Uninstall' -and $fontSteps.Count -gt 0) {
        $phases += [pscustomobject]@{
            Title     = 'Fonts'
            File      = 'fonts.ps1'
            Uninstall = $false
            Steps     = @($fontSteps | ForEach-Object { @{ Name = $_; Desc = (Get-CatalogStepLabel -Id $_ -Action $RunAction); AlreadyOk = $false } })
        }
    }

    if ($terminalSteps.Count -gt 0) {
        $phases += [pscustomobject]@{
            Title     = 'Theme & Windows Terminal'
            File      = 'terminal.ps1'
            Uninstall = $true
            Steps     = @($terminalSteps | ForEach-Object { @{ Name = $_; Desc = (Get-CatalogStepLabel -Id $_ -Action $RunAction); AlreadyOk = $false } })
        }
    }

    if ($profileSteps.Count -gt 0) {
        $phases += [pscustomobject]@{
            Title     = 'PowerShell profile'
            File      = 'powershell-profile.ps1'
            Uninstall = $true
            Steps     = @($profileSteps | ForEach-Object { @{ Name = $(if ($RunAction -eq 'Uninstall') { 'OhMyPoshProfileCleanup' } else { $_ }); Desc = (Get-CatalogStepLabel -Id $_ -Action $RunAction); AlreadyOk = $false } })
        }
    }

    if ($copilotSteps.Count -gt 0) {
        $phases += [pscustomobject]@{
            Title     = 'GitHub Copilot & WinUI extras'
            File      = 'copilot.ps1'
            Uninstall = $true
            Steps     = @($copilotSteps | ForEach-Object { @{ Name = $_; Desc = (Get-CatalogStepLabel -Id $_ -Action $RunAction); AlreadyOk = $false } })
        }
    }

    if ($RunAction -ne 'Uninstall' -and $aiScenarios.Count -gt 0) {
        $aiStepObjs = @($aiScenarios | ForEach-Object {
            $id = [string]$_.Id
            @{ Name = "Ai_$($id -replace '[^a-zA-Z0-9]', '_')"; Desc = "Install AI workload: $id"; AlreadyOk = $false }
        })
        $phases += [pscustomobject]@{
            Title     = 'Local AI & GPU workloads'
            File      = 'custom-extras.ps1'
            Uninstall = $false
            Steps     = $aiStepObjs
        }
    }

    if ($wslSteps.Count -gt 0) {
        $wslStepObjs = @(if ($RunAction -eq 'Uninstall') {
            $mapped = @()
            if ($wslSteps -contains 'WslUbuntu') {
                $mapped += @{ Name = 'WslUbuntuCleanup'; Desc = 'Unregister Ubuntu distro and permanently delete its data'; AlreadyOk = $false }
            }
            if ($wslSteps -contains 'WslComponents') {
                $mapped += @{ Name = 'WslComponentsCleanup'; Desc = 'Uninstall WSL platform package'; AlreadyOk = $false }
            }
            $mapped
        } else {
            @($wslSteps | Where-Object { $_ -in @('WslComponents', 'WslUbuntu') } | ForEach-Object {
                @{ Name = $_; Desc = (Get-CatalogStepLabel -Id $_ -Action $RunAction); AlreadyOk = $false }
            })
        })
        if ($wslStepObjs.Count -gt 0) {
            $phases += [pscustomobject]@{
                Title     = 'WSL + Ubuntu'
                File      = 'wsl.ps1'
                Uninstall = $true
                Steps     = $wslStepObjs
            }
        }
    }

    if ($enableWslComfort) {
        $wcDesc = if ($RunAction -eq 'Uninstall') { 'Remove WSL Comfort Shell Terminal profile, fonts, and resume entry' } else { 'Configure WSL Comfort Shell (Starship, CLI tools)' }
        $phases += [pscustomobject]@{
            Title     = 'WSL Comfort Shell'
            File      = 'custom-extras.ps1'
            Uninstall = $true
            Steps     = @(@{ Name = 'WslComfortShell'; Desc = $wcDesc; AlreadyOk = $false })
        }
    }

    if ($RunAction -eq 'Uninstall') {
        $phases = @($phases | Where-Object { $_.Uninstall })
        $phases = @($phases | Where-Object { $_.File -notin @('packages.ps1', 'terminal.ps1') }) +
            @($phases | Where-Object { $_.File -eq 'packages.ps1' }) +
            @($phases | Where-Object { $_.File -eq 'terminal.ps1' })
    }

    return @($phases)
}

function New-PhaseChecklistRow {
    param(
        [int] $Index,
        [string] $Title,
        [int] $PlannedStepCount = 1
    )

    $rowBorder = New-Object System.Windows.Controls.Border
    $rowBorder.CornerRadius = [System.Windows.CornerRadius]::new(6)
    $rowBorder.Padding = [System.Windows.Thickness]::new(10, 8, 10, 8)
    $rowBorder.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
    $rowBorder.BorderThickness = [System.Windows.Thickness]::new(1)
    $rowBorder.Background = [System.Windows.Media.Brushes]::Transparent
    $rowBorder.BorderBrush = [System.Windows.Media.Brushes]::Transparent

    $grid = New-Object System.Windows.Controls.Grid
    $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = [System.Windows.GridLength]::new(28)
    $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
    $grid.ColumnDefinitions.Add($c0)
    $grid.ColumnDefinitions.Add($c1)

    $iconHost = New-Object System.Windows.Controls.Grid
    $iconHost.Width = 20
    $iconHost.Height = 20
    $iconHost.VerticalAlignment = 'Center'
    $iconHost.HorizontalAlignment = 'Left'
    [System.Windows.Controls.Grid]::SetColumn($iconHost, 0)
    $grid.Children.Add($iconHost) | Out-Null

    $stack = New-Object System.Windows.Controls.StackPanel
    $stack.VerticalAlignment = 'Center'

    $titleTb = New-Object System.Windows.Controls.TextBlock
    $titleTb.Text = $Title
    $titleTb.FontSize = 13
    $titleTb.FontWeight = 'Normal'
    $titleTb.TextTrimming = 'CharacterEllipsis'
    $titleTb.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')

    $detailTb = New-Object System.Windows.Controls.TextBlock
    $detailTb.Text = 'Pending'
    $detailTb.FontSize = 11
    $detailTb.Margin = [System.Windows.Thickness]::new(0, 2, 0, 0)
    $detailTb.TextTrimming = 'CharacterEllipsis'
    $detailTb.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorTertiaryBrush')

    $stack.Children.Add($titleTb) | Out-Null
    $stack.Children.Add($detailTb) | Out-Null
    [System.Windows.Controls.Grid]::SetColumn($stack, 1)
    $grid.Children.Add($stack) | Out-Null

    $rowBorder.Child = $grid

    $item = [pscustomobject]@{
        Index            = $Index
        Title            = $Title
        PlannedStepCount = [Math]::Max(1, $PlannedStepCount)
        StepsCompleted   = 0
        State            = 'Pending'
        HasWarning       = $false
        RowBorder        = $rowBorder
        IconHost         = $iconHost
        TitleText        = $titleTb
        DetailText       = $detailTb
    }

    Set-PhaseRowState -PhaseItem $item -State 'Pending' -Detail 'Pending'
    return $item
}

function Set-PhaseRowState {
    param(
        [Parameter(Mandatory)] $PhaseItem,
        [ValidateSet('Pending', 'Active', 'Completed', 'Warning', 'Paused', 'Error')] [string] $State,
        [string] $Detail = ''
    )

    $stateChanged = ($PhaseItem.State -ne $State) -or ($PhaseItem.IconHost.Children.Count -eq 0)
    $PhaseItem.State = $State

    if ($stateChanged) {
        $PhaseItem.IconHost.Children.Clear()
        switch ($State) {
            'Pending' {
                $PhaseItem.IconHost.Children.Add((New-FluentSymbolIcon -SymbolName 'Circle16' -FontSize 14 -ForegroundResource 'TextFillColorTertiaryBrush')) | Out-Null
                $PhaseItem.RowBorder.Background = [System.Windows.Media.Brushes]::Transparent
                $PhaseItem.RowBorder.BorderBrush = [System.Windows.Media.Brushes]::Transparent
                $PhaseItem.TitleText.FontWeight = 'Normal'
                $PhaseItem.TitleText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')
                $PhaseItem.DetailText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorTertiaryBrush')
            }
            'Active' {
                $PhaseItem.IconHost.Children.Add((New-FluentProgressSpinner -Size 16 -ForegroundResource 'AccentFillColorDefaultBrush')) | Out-Null
                $PhaseItem.RowBorder.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorSecondaryBrush')
                $PhaseItem.RowBorder.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'AccentFillColorDefaultBrush')
                $PhaseItem.TitleText.FontWeight = 'SemiBold'
                $PhaseItem.TitleText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorPrimaryBrush')
                $PhaseItem.DetailText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')
                try { $PhaseItem.RowBorder.BringIntoView() } catch {}
            }
            'Completed' {
                $PhaseItem.IconHost.Children.Add((New-FluentSymbolIcon -SymbolName 'CheckmarkCircle20' -FontSize 18 -ForegroundResource 'SystemFillColorSuccessBrush' -Filled $true)) | Out-Null
                $PhaseItem.RowBorder.Background = [System.Windows.Media.Brushes]::Transparent
                $PhaseItem.RowBorder.BorderBrush = [System.Windows.Media.Brushes]::Transparent
                $PhaseItem.TitleText.FontWeight = 'SemiBold'
                $PhaseItem.TitleText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorPrimaryBrush')
                $PhaseItem.DetailText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')
            }
            'Paused' {
                $PhaseItem.IconHost.Children.Add((New-FluentSymbolIcon -SymbolName 'Clock20' -FontSize 18 -ForegroundResource 'SystemFillColorCautionBrush' -Filled $true)) | Out-Null
                $PhaseItem.RowBorder.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'SystemFillColorCautionBackgroundBrush')
                $PhaseItem.RowBorder.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'CardStrokeColorDefaultBrush')
                $PhaseItem.TitleText.FontWeight = 'SemiBold'
                $PhaseItem.TitleText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorPrimaryBrush')
                $PhaseItem.DetailText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SystemFillColorCautionBrush')
            }
            'Warning' {
                $PhaseItem.IconHost.Children.Add((New-FluentSymbolIcon -SymbolName 'Warning20' -FontSize 18 -ForegroundResource 'SystemFillColorCautionBrush' -Filled $true)) | Out-Null
                $PhaseItem.RowBorder.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'SystemFillColorCautionBackgroundBrush')
                $PhaseItem.RowBorder.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'CardStrokeColorDefaultBrush')
                $PhaseItem.TitleText.FontWeight = 'SemiBold'
                $PhaseItem.TitleText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorPrimaryBrush')
                $PhaseItem.DetailText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SystemFillColorCautionBrush')
            }
            'Error' {
                $PhaseItem.IconHost.Children.Add((New-FluentSymbolIcon -SymbolName 'ErrorCircle20' -FontSize 18 -ForegroundResource 'SystemFillColorCriticalBrush' -Filled $true)) | Out-Null
                $PhaseItem.RowBorder.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'SystemFillColorCriticalBackgroundBrush')
                $PhaseItem.RowBorder.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'SystemFillColorCriticalBrush')
                $PhaseItem.TitleText.FontWeight = 'SemiBold'
                $PhaseItem.TitleText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorPrimaryBrush')
                $PhaseItem.DetailText.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'SystemFillColorCriticalBrush')
            }
        }
    }

    if ($Detail) {
        $PhaseItem.DetailText.Text = $Detail
    }
}

function Set-ProgressHeaderVisual {
    param(
        [ValidateSet('Waiting', 'Running', 'Success', 'Warning', 'Error', 'Reboot', 'Cancelled')] [string] $State,
        [string] $Title = '',
        [string] $Subtitle = '',
        [string] $InfoMessage = '',
        [Wpf.Ui.Controls.InfoBarSeverity] $InfoSeverity = [Wpf.Ui.Controls.InfoBarSeverity]::Informational
    )

    if ($Title) { $ProgressTitleText.Text = $Title }
    if ($Subtitle) { $ProgressSubtitleText.Text = $Subtitle }

    switch ($State) {
        'Waiting' {
            $ProgressHeaderIconHost.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'ControlFillColorSecondaryBrush')
            $ProgressHeaderIconHost.Child = New-FluentProgressSpinner -Size 20 -ForegroundResource 'AccentFillColorDefaultBrush'
        }
        'Running' {
            $ProgressHeaderIconHost.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'ControlFillColorSecondaryBrush')
            $ProgressHeaderIconHost.Child = New-FluentProgressSpinner -Size 20 -ForegroundResource 'AccentFillColorDefaultBrush'
        }
        'Success' {
            $ProgressHeaderIconHost.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'SystemFillColorSuccessBackgroundBrush')
            $ProgressHeaderIconHost.Child = New-FluentSymbolIcon -SymbolName 'CheckmarkCircle24' -FontSize 22 -ForegroundResource 'SystemFillColorSuccessBrush' -Filled $true
        }
        'Warning' {
            $ProgressHeaderIconHost.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'SystemFillColorCautionBackgroundBrush')
            $ProgressHeaderIconHost.Child = New-FluentSymbolIcon -SymbolName 'Warning24' -FontSize 22 -ForegroundResource 'SystemFillColorCautionBrush' -Filled $true
        }
        'Reboot' {
            $ProgressHeaderIconHost.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'SystemFillColorCautionBackgroundBrush')
            $ProgressHeaderIconHost.Child = New-FluentSymbolIcon -SymbolName 'Clock24' -FontSize 22 -ForegroundResource 'SystemFillColorCautionBrush' -Filled $true
        }
        'Error' {
            $ProgressHeaderIconHost.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'SystemFillColorCriticalBackgroundBrush')
            $ProgressHeaderIconHost.Child = New-FluentSymbolIcon -SymbolName 'ErrorCircle24' -FontSize 22 -ForegroundResource 'SystemFillColorCriticalBrush' -Filled $true
        }
        'Cancelled' {
            $ProgressHeaderIconHost.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'ControlFillColorSecondaryBrush')
            $ProgressHeaderIconHost.Child = New-FluentSymbolIcon -SymbolName 'DismissCircle24' -FontSize 22 -ForegroundResource 'TextFillColorSecondaryBrush'
        }
    }

    if ($InfoMessage) {
        $ProgressInfoBar.Severity = $InfoSeverity
        $ProgressInfoBar.Message = $InfoMessage
        $ProgressInfoBar.IsOpen = $true
        $ProgressInfoBar.Visibility = 'Visible'
    } else {
        $ProgressInfoBar.IsOpen = $false
        $ProgressInfoBar.Visibility = 'Collapsed'
    }
}

function Append-LiveLogLines {
    param([string[]] $Lines)
    if (-not $Lines -or $Lines.Count -eq 0) { return }
    $sb = New-Object System.Text.StringBuilder
    foreach ($ln in $Lines) {
        [void]$sb.AppendLine($ln)
    }
    $LiveLogTextBox.AppendText($sb.ToString())
    $LiveLogTextBox.CaretIndex = $LiveLogTextBox.Text.Length
    $LiveLogTextBox.ScrollToEnd()
    $Script:ProgressState.LogLineCount += $Lines.Count
    $LogLineCountText.Text = "$($Script:ProgressState.LogLineCount) lines"
}

function Update-ProgressMetrics {
    $st = $Script:ProgressState
    $total = [Math]::Max($st.TotalPhases, @($st.Phases).Count)
    $completedPhases = @($st.Phases | Where-Object { $_.State -in @('Completed', 'Warning') }).Count

    $ProgressPhaseCountText.Text = "$completedPhases / $total"

    $tallyParts = @()
    if ($st.DoneCount -gt 0) { $tallyParts += "$($st.DoneCount) changed" }
    if ($st.AlreadyOkCount -gt 0) { $tallyParts += "$($st.AlreadyOkCount) up to date" }
    if ($st.WarnedCount -gt 0) { $tallyParts += "$($st.WarnedCount) flagged" }
    if ($tallyParts.Count -gt 0) {
        $ProgressTallyText.Text = ($tallyParts -join '  |  ')
    } elseif ($st.WorkerStarted) {
        $ProgressTallyText.Text = 'Running...'
    } else {
        $ProgressTallyText.Text = 'Waiting...'
    }

    if ($st.CompletionSeen -and $st.CompletionResult -in @('Success', 'Warning')) {
        $OverallProgressBar.IsIndeterminate = $false
        $OverallProgressBar.Value = 100
        $st.LastPercent = 100
        $ProgressPercentText.Text = '100%'
        return
    }

    if ($st.ActivePhaseIndex -ge 0 -and $total -gt 0) {
        $OverallProgressBar.IsIndeterminate = $false
        $activeItem = if ($st.ActivePhaseIndex -lt @($st.Phases).Count) { $st.Phases[$st.ActivePhaseIndex] } else { $null }
        $basePct = ($st.ActivePhaseIndex / [double]$total) * 100.0
        $slice = 100.0 / [double]$total
        $stepFraction = 0.08
        if ($activeItem -and $activeItem.StepsCompleted -gt 0) {
            $denom = [double]($activeItem.PlannedStepCount + 1)
            $stepFraction = [Math]::Min(0.90, ($activeItem.StepsCompleted / $denom))
        }
        $computed = [int][Math]::Round($basePct + ($slice * $stepFraction))
        $pct = [Math]::Max($st.LastPercent, [Math]::Min(99, $computed))
        $st.LastPercent = $pct
        $OverallProgressBar.Value = $pct
        $ProgressPercentText.Text = "$pct%"
    }
}

function Process-ProgressLogLine {
    param([AllowEmptyString()] [string] $Line)

    $st = $Script:ProgressState
    $trimmed = $Line.Trim()
    if (-not $trimmed) { return }

    # Ignore PowerShell transcript banner metadata for status updates (still shown in Live Output).
    if ($trimmed -match '^\*{10,}$' -or
        $trimmed -match '^(Windows )?PowerShell transcript (start|end)$' -or
        $trimmed -match '^(Start time|End time|Username|RunAs User|Configuration Name|Machine|Host Application|Process ID|PSVersion|PSEdition|PSCompatibleVersions|BuildVersion|CLRVersion|WSManStackVersion|PSRemotingProtocolVersion|SerializationVersion):') {
        return
    }

    if (-not $st.WorkerStarted) {
        $st.WorkerStarted = $true
        $BackToConfigBtn.IsEnabled = $false
        $opTitle = if ($st.RunAction -eq 'Uninstall') { 'Uninstalling selected items...' } else { 'Installing your developer environment...' }
        Set-ProgressHeaderVisual -State 'Running' -Title $opTitle -Subtitle 'Setup started: initializing phases...'
    }

    # 1. Phase header: "Phase 2/8 -- Packages"
    if ($trimmed -match '^Phase\s+(\d+)/(\d+)\s+--\s+(.+)$') {
        $idx1  = [int]$Matches[1]
        $total = [int]$Matches[2]
        $title = $Matches[3].Trim()
        $idx0  = $idx1 - 1

        $st.TotalPhases = [Math]::Max($total, $idx1)

        # Ensure checklist has enough rows if runtime phase count exceeds pre-planned list.
        while (@($st.Phases).Count -lt $idx1) {
            $newIdx = @($st.Phases).Count
            $newTitle = if ($newIdx -eq $idx0) { $title } else { "Phase $($newIdx + 1)" }
            $newRow = New-PhaseChecklistRow -Index $newIdx -Title $newTitle -PlannedStepCount 1
            $st.Phases += $newRow
            $PhaseChecklistHost.Children.Add($newRow.RowBorder) | Out-Null
        }

        # Complete all prior phases that are still Pending or Active.
        for ($i = 0; $i -lt $idx0; $i++) {
            $prev = $st.Phases[$i]
            if ($prev.State -in @('Pending', 'Active')) {
                $finalPrevState = if ($prev.HasWarning) { 'Warning' } else { 'Completed' }
                $finalPrevDetail = if ($prev.HasWarning) { 'Completed with warnings' } elseif ($prev.StepsCompleted -gt 0) { "Completed ($($prev.StepsCompleted) steps)" } else { 'Completed' }
                Set-PhaseRowState -PhaseItem $prev -State $finalPrevState -Detail $finalPrevDetail
            }
        }

        $curr = $st.Phases[$idx0]
        if ($curr.Title -ne $title) {
            $curr.Title = $title
            $curr.TitleText.Text = $title
        }
        $st.ActivePhaseIndex = $idx0
        Set-PhaseRowState -PhaseItem $curr -State 'Active' -Detail 'Starting...'
        $ProgressSubtitleText.Text = "Phase $idx1/$total`: $title"
        $FooterStatus.Text = "Phase $idx1/$total`: $title$(if ($st.IsMock) { ' [Mock Mode]' } else { '' })"
        Update-ProgressMetrics
        return
    }

    $activePhase = if ($st.ActivePhaseIndex -ge 0 -and $st.ActivePhaseIndex -lt @($st.Phases).Count) { $st.Phases[$st.ActivePhaseIndex] } else { $null }

    # 2. Checking existing state
    if ($trimmed -match "^Checking what's already set up") {
        if ($activePhase) { Set-PhaseRowState -PhaseItem $activePhase -State 'Active' -Detail 'Checking existing state...' }
        return
    }

    # 3. Step starting: "-> Install Git..."
    if ($Line -match '^\s*->\s+(.+?)(?:\.\.\.)?\s*$') {
        $stepDesc = $Matches[1].Trim()
        if ($activePhase) {
            Set-PhaseRowState -PhaseItem $activePhase -State 'Active' -Detail $stepDesc
            $ProgressSubtitleText.Text = "Phase $($st.ActivePhaseIndex + 1)/$($st.TotalPhases): $($activePhase.Title) - $stepDesc"
        } else {
            $ProgressSubtitleText.Text = $stepDesc
        }
        Update-ProgressMetrics
        return
    }

    # 4. Step flagged / warning: "! StepName flagged"
    if ($Line -match '^\s*!\s+(.+?)\s+flagged\s*$') {
        $stepName = $Matches[1].Trim()
        $st.WarnedCount++
        if ($activePhase) {
            $activePhase.HasWarning = $true
            $activePhase.StepsCompleted++
            Set-PhaseRowState -PhaseItem $activePhase -State 'Active' -Detail "Flagged: $stepName"
        }
        Update-ProgressMetrics
        return
    }

    # 5. Step already OK: "✓ StepName already OK"
    if ($Line -match '^\s*(?:\u2713|[^\w\s!])\s+(.+?)\s+already OK\s*$') {
        $stepName = $Matches[1].Trim()
        $st.AlreadyOkCount++
        if ($activePhase) {
            $activePhase.StepsCompleted++
            Set-PhaseRowState -PhaseItem $activePhase -State 'Active' -Detail "$stepName`: already up to date"
        }
        Update-ProgressMetrics
        return
    }

    # 6. Step done: "✓ StepName done"
    if ($Line -match '^\s*(?:\u2713|[^\w\s!])\s+(.+?)\s+done\s*$') {
        $stepName = $Matches[1].Trim()
        $st.DoneCount++
        if ($activePhase) {
            $activePhase.StepsCompleted++
            Set-PhaseRowState -PhaseItem $activePhase -State 'Active' -Detail "$stepName`: done"
        }
        Update-ProgressMetrics
        return
    }

    # 7. Resumed silent-skip summary
    if ($trimmed -match '^Re-checked\s+(\d+)\s+earlier steps') {
        $st.AlreadyOkCount += [int]$Matches[1]
        Update-ProgressMetrics
        return
    }

    # 8. Long-running heartbeat: "still working -- 2m so far"
    if ($trimmed -match '^still working -- (.+)$') {
        if ($activePhase) {
            Set-PhaseRowState -PhaseItem $activePhase -State 'Active' -Detail "Working ($($Matches[1]))..."
        }
        return
    }

    # 9. WSL reboot notice
    if ($trimmed -match 'WSL needs a restart to finish|Restart when convenient -- setup carries on') {
        $st.RebootPending = $true
        $ProgressInfoBar.Severity = [Wpf.Ui.Controls.InfoBarSeverity]::Warning
        $ProgressInfoBar.Message = 'WSL requires a reboot to finish enabling platform components. Setup will resume automatically after you sign back in.'
        $ProgressInfoBar.IsOpen = $true
        $ProgressInfoBar.Visibility = 'Visible'
        if ($activePhase) {
            Set-PhaseRowState -PhaseItem $activePhase -State 'Paused' -Detail 'Reboot required to finish WSL setup'
        }
        return
    }

    # 10. Authoritative final tally: "12 changed, 4 already up to date, 1 flagged"
    if ($trimmed -match '^(\d+)\s+changed,\s+(\d+)\s+already up to date(?:,\s+(\d+)\s+flagged)?') {
        $st.DoneCount = [int]$Matches[1]
        $st.AlreadyOkCount = [int]$Matches[2]
        $st.WarnedCount = if ($Matches[3]) { [int]$Matches[3] } else { 0 }
        if ($st.CompletionSeen -and $st.CompletionResult -ne 'Error') {
            $st.CompletionResult = if ($st.WarnedCount -gt 0) { 'Warning' } else { 'Success' }
        }
        Update-ProgressMetrics
        return
    }

    # 11. Completion banner: "windevui.conf setup complete." / "windevui.conf cleanup complete."
    if ($trimmed -match '^.+\s+(?:setup|cleanup)\s+complete\.$') {
        $st.CompletionSeen = $true
        $st.CompletionSeenAtUtc = [DateTime]::UtcNow
        $st.CompletionResult = if ($st.WarnedCount -gt 0) { 'Warning' } else { 'Success' }
        foreach ($p in $st.Phases) {
            if ($p.State -in @('Pending', 'Active')) {
                $fState = if ($p.HasWarning) { 'Warning' } else { 'Completed' }
                $fDetail = if ($p.HasWarning) { 'Completed with warnings' } elseif ($p.StepsCompleted -gt 0) { "Completed ($($p.StepsCompleted) steps)" } else { 'Completed' }
                Set-PhaseRowState -PhaseItem $p -State $fState -Detail $fDetail
            }
        }
        Update-ProgressMetrics
        return
    }

    # 12. Stopped early / error banner: "windevui.conf setup stopped early."
    if ($trimmed -match '^.+\s+(?:setup|cleanup)\s+stopped early\.$') {
        $st.CompletionSeen = $true
        $st.CompletionSeenAtUtc = [DateTime]::UtcNow
        $st.CompletionResult = 'Error'
        if ($activePhase) {
            Set-PhaseRowState -PhaseItem $activePhase -State 'Error' -Detail 'Stopped early: see Live Output'
        }
        Update-ProgressMetrics
        return
    }
}

function Read-NewLiveLogLines {
    param([switch] $DrainAll)
    $st = $Script:ProgressState
    $path = $st.LiveLogPath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return @() }

    $item = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
    if (-not $item) { return @() }

    if (-not $st.LogStarted) {
        $isFresh = $false
        if (-not $st.PreLogExisted) {
            $isFresh = $true
        } elseif ($item.LastWriteTimeUtc -gt $st.PreLogWriteUtc -or $item.Length -lt $st.PreLogLength) {
            $isFresh = $true
        }
        if (-not $isFresh) { return @() }
        $st.LogStarted = $true
        $st.LogByteOffset = [int64]0
        $st.PartialLine = ''
        $st.Utf8Decoder = [System.Text.UTF8Encoding]::new($false).GetDecoder()
    }

    if (-not $st.ContainsKey('Utf8Decoder') -or $null -eq $st.Utf8Decoder) {
        $st.Utf8Decoder = [System.Text.UTF8Encoding]::new($false).GetDecoder()
    }

    $lines = @()
    $fs = $null
    try {
        $share = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
        $fs = [System.IO.FileStream]::new($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $share)
        if ($fs.Length -lt $st.LogByteOffset) {
            # Log was truncated/overwritten by a fresh transcript start.
            $st.LogByteOffset = [int64]0
            $st.PartialLine = ''
            $st.Utf8Decoder = [System.Text.UTF8Encoding]::new($false).GetDecoder()
        }

        do {
            $available = $fs.Length - $st.LogByteOffset
            if ($available -le 0) { break }

            # Cap single read chunk to 512 KB so UI thread remains responsive unless draining to EOF.
            $toRead = [int][Math]::Min($available, 524288L)
            $buf = New-Object byte[] $toRead
            [void]$fs.Seek($st.LogByteOffset, [System.IO.SeekOrigin]::Begin)
            $bytesRead = $fs.Read($buf, 0, $toRead)
            if ($bytesRead -le 0) { break }

            $wasStart = ($st.LogByteOffset -eq 0)
            $st.LogByteOffset += $bytesRead

            $charCount = $st.Utf8Decoder.GetCharCount($buf, 0, $bytesRead)
            $chars = New-Object char[] $charCount
            [void]$st.Utf8Decoder.GetChars($buf, 0, $bytesRead, $chars, 0)
            $chunk = -join $chars
            if ($wasStart -and $chunk.Length -gt 0 -and $chunk[0] -eq [char]0xFEFF) {
                $chunk = $chunk.Substring(1)
            }

            $combined = $st.PartialLine + $chunk
            $parts = $combined.Split([char]"`n")
            if ($combined.EndsWith("`n")) {
                $st.PartialLine = ''
                $limit = $parts.Length - 1
            } else {
                $st.PartialLine = $parts[$parts.Length - 1]
                $limit = $parts.Length - 1
            }

            for ($i = 0; $i -lt $limit; $i++) {
                $lines += $parts[$i].TrimEnd([char]"`r")
            }
        } while ($DrainAll -and ($fs.Length -gt $st.LogByteOffset))
    } catch {
        # Transient file contention; next 300ms tick will retry cleanly.
        return @()
    } finally {
        if ($fs) { $fs.Dispose() }
    }

    return $lines
}

function Stop-ProgressTimer {
    if ($Script:ProgressState.Timer) {
        try { $Script:ProgressState.Timer.Stop() } catch {}
        $Script:ProgressState.Timer = $null
    }
}

function Complete-ProgressRun {
    param(
        [ValidateSet('Success', 'Warning', 'Error', 'Reboot', 'Cancelled')] [string] $Outcome,
        [string] $CustomMessage = ''
    )

    $st = $Script:ProgressState
    Stop-ProgressTimer

    # Flush any final buffered partial line into Live Output + parser.
    if ($st.PartialLine) {
        $rem = $st.PartialLine.TrimEnd([char]"`r")
        $st.PartialLine = ''
        if ($rem) {
            Append-LiveLogLines -Lines @($rem)
            Process-ProgressLogLine -Line $rem
        }
    }

    $st.IsRunning = $false
    $isUninstall = ($st.RunAction -eq 'Uninstall')
    $noun = if ($isUninstall) { 'Uninstall' } else { 'Installation' }
    $mockNote = if ($st.IsMock) { ' (Mock Mode: no changes were made)' } else { '' }

    # Re-evaluate Warning if final tally caught flagged items.
    if ($Outcome -eq 'Success' -and $st.WarnedCount -gt 0) {
        $Outcome = 'Warning'
    }

    if (-not $st.IsMock) {
        $null = Sync-DevConfigLogsToArchive
    }

    $OverallProgressBar.IsIndeterminate = $false
    switch ($Outcome) {
        'Success' {
            $OverallProgressBar.Value = 100
            $st.LastPercent = 100
            $ProgressPercentText.Text = '100%'
            foreach ($p in $st.Phases) {
                if ($p.State -in @('Pending', 'Active')) {
                    Set-PhaseRowState -PhaseItem $p -State 'Completed' -Detail 'Completed'
                }
            }
            Set-ProgressHeaderVisual -State 'Success' `
                -Title "$noun complete" `
                -Subtitle "All selected phases finished cleanly$mockNote."
            $FooterStatus.Text = "$noun complete$mockNote."
        }
        'Warning' {
            $OverallProgressBar.Value = 100
            $st.LastPercent = 100
            $ProgressPercentText.Text = '100%'
            foreach ($p in $st.Phases) {
                if ($p.State -in @('Pending', 'Active')) {
                    $fState = if ($p.HasWarning) { 'Warning' } else { 'Completed' }
                    Set-PhaseRowState -PhaseItem $p -State $fState -Detail $(if ($p.HasWarning) { 'Completed with warnings' } else { 'Completed' })
                }
            }
            $warnMsg = if ($CustomMessage) { $CustomMessage } else { "$($st.WarnedCount) step(s) were flagged or skipped. Re-running setup retries only flagged items." }
            Set-ProgressHeaderVisual -State 'Warning' `
                -Title "$noun completed with warnings" `
                -Subtitle "Finished with $($st.WarnedCount) flagged item(s)$mockNote." `
                -InfoMessage $warnMsg -InfoSeverity ([Wpf.Ui.Controls.InfoBarSeverity]::Warning)
            $FooterStatus.Text = "$noun completed with warnings$mockNote."
        }
        'Reboot' {
            $msg = if ($CustomMessage) { $CustomMessage } else { 'A system restart is required to finish enabling WSL. Setup will resume automatically after you sign back in.' }
            Set-ProgressHeaderVisual -State 'Reboot' `
                -Title 'Restart required to continue' `
                -Subtitle 'Waiting for reboot to resume WSL + Ubuntu setup.' `
                -InfoMessage $msg -InfoSeverity ([Wpf.Ui.Controls.InfoBarSeverity]::Warning)
            $FooterStatus.Text = 'Restart required: setup will resume after sign-in.'
        }
        'Cancelled' {
            $msg = if ($CustomMessage) { $CustomMessage } else { 'Administrator approval (UAC) was cancelled or the launcher closed before setup started. Nothing was changed.' }
            Set-ProgressHeaderVisual -State 'Cancelled' `
                -Title "$noun did not start" `
                -Subtitle 'Cancelled before setup began.' `
                -InfoMessage $msg -InfoSeverity ([Wpf.Ui.Controls.InfoBarSeverity]::Informational)
            $FooterStatus.Text = 'Setup did not start.'
        }
        'Error' {
            if ($st.ActivePhaseIndex -ge 0 -and $st.ActivePhaseIndex -lt @($st.Phases).Count) {
                $ap = $st.Phases[$st.ActivePhaseIndex]
                if ($ap.State -eq 'Active') {
                    Set-PhaseRowState -PhaseItem $ap -State 'Error' -Detail 'Stopped early: see Live Output'
                }
            }
            $msg = if ($CustomMessage) { $CustomMessage } else { 'Setup stopped early. Nothing already applied was undone. Review Live Output or Open Logs, then run again to pick up where it left off.' }
            Set-ProgressHeaderVisual -State 'Error' `
                -Title "$noun stopped early" `
                -Subtitle 'Review Live Output for error details.' `
                -InfoMessage $msg -InfoSeverity ([Wpf.Ui.Controls.InfoBarSeverity]::Error)
            $FooterStatus.Text = "$noun stopped early. Review logs for details."
        }
    }

    Update-ProgressMetrics

    # Update footer buttons to finished state
    $CancelMockBtn.Visibility = 'Collapsed'
    $BackToConfigBtn.Visibility = 'Visible'
    $BackToConfigBtn.IsEnabled = $true
    $CloseProgressBtn.Visibility = 'Visible'
    $CloseProgressBtn.IsEnabled = $true
    $CloseProgressBtn.Appearance = [Wpf.Ui.Controls.ControlAppearance]::Primary
}

function Show-ProgressWorkspace {
    param(
        [Parameter(Mandatory)] $Selection,
        [ValidateSet('Full', 'Uninstall')] [string] $RunAction = 'Full',
        [bool] $IsMockRun = $false
    )

    Stop-ProgressTimer

    $planned = @(Get-PlannedPhasesFromSelection -Selection $Selection -RunAction $RunAction)

    # Reset progress state
    $st = $Script:ProgressState
    $st.InProgressView      = $true
    $st.IsRunning           = $true
    $st.IsMock              = $IsMockRun
    $st.RunAction           = $RunAction
    $st.StartedAtUtc        = [DateTime]::UtcNow
    $st.WorkerStarted       = $false
    $st.MutexObserved       = $false
    $st.MutexReleasedTicks  = 0
    $st.LauncherProcess     = $null
    $st.LauncherExitedAtUtc = $null
    $st.LogStarted          = $false
    $st.LogByteOffset       = [int64]0
    $st.PartialLine         = ''
    $st.Phases              = @()
    $st.ActivePhaseIndex    = -1
    $st.TotalPhases         = $planned.Count
    $st.DoneCount           = 0
    $st.AlreadyOkCount      = 0
    $st.WarnedCount         = 0
    $st.LogLineCount        = 0
    $st.LastPercent         = 0
    $st.CompletionSeen      = $false
    $st.CompletionResult    = ''
    $st.CompletionSeenAtUtc = $null
    $st.RebootPending       = $false
    $st.WaitingHintShown    = $false
    $st.MockQueue           = $null

    # Populate Phase Checklist
    $PhaseChecklistHost.Children.Clear()
    for ($i = 0; $i -lt $planned.Count; $i++) {
        $p = $planned[$i]
        $row = New-PhaseChecklistRow -Index $i -Title $p.Title -PlannedStepCount @($p.Steps).Count
        $st.Phases += $row
        $PhaseChecklistHost.Children.Add($row.RowBorder) | Out-Null
    }

    # Reset Live Output & header
    $LiveLogTextBox.Clear()
    $LogLineCountText.Text = '0 lines'
    $ProgressPercentText.Text = ''
    $ProgressTallyText.Text = if ($IsMockRun) { 'Simulating...' } else { 'Waiting for UAC...' }
    $ProgressPhaseCountText.Text = "0 / $($planned.Count)"
    $OverallProgressBar.IsIndeterminate = $true
    $OverallProgressBar.Value = 0
    $ProgressMockBadge.Visibility = if ($IsMockRun) { 'Visible' } else { 'Collapsed' }

    $titleText = if ($RunAction -eq 'Uninstall') { 'Uninstalling selected items...' } else { 'Installing your developer environment...' }
    $subText   = if ($IsMockRun) { 'Starting simulated run...' } else { 'Waiting for Administrator approval (UAC)...' }
    Set-ProgressHeaderVisual -State 'Waiting' -Title $titleText -Subtitle $subText

    # Transition workspaces & disable config toolbar controls
    $ConfigWorkspace.Visibility = 'Collapsed'
    $ProgressWorkspace.Visibility = 'Visible'
    $PresetCombo.IsEnabled = $false
    $ImportBtn.IsEnabled = $false
    $ExportBtn.IsEnabled = $false

    # Swap footer controls for running state
    $CancelBtn.Visibility = 'Collapsed'
    $InstallBtn.Visibility = 'Collapsed'
    $BackToConfigBtn.Visibility = 'Visible'
    $BackToConfigBtn.IsEnabled = $false

    if ($IsMockRun) {
        $CancelMockBtn.Visibility = 'Visible'
        $CancelMockBtn.IsEnabled = $true
        $CloseProgressBtn.Visibility = 'Visible'
        $CloseProgressBtn.IsEnabled = $false
        $CloseProgressBtn.Appearance = [Wpf.Ui.Controls.ControlAppearance]::Secondary
        $FooterStatus.Text = 'Running simulated setup [Mock Mode]...'
    } else {
        $CancelMockBtn.Visibility = 'Collapsed'
        $CloseProgressBtn.Visibility = 'Visible'
        $CloseProgressBtn.IsEnabled = $true
        $CloseProgressBtn.Appearance = [Wpf.Ui.Controls.ControlAppearance]::Secondary
        $FooterStatus.Text = 'Waiting for Administrator approval (UAC)...'
    }

    return $planned
}

function Show-ConfigWorkspace {
    Stop-ProgressTimer
    $Script:ProgressState.InProgressView = $false
    $Script:ProgressState.IsRunning = $false

    $ProgressWorkspace.Visibility = 'Collapsed'
    $ConfigWorkspace.Visibility = 'Visible'

    $PresetCombo.IsEnabled = $true
    $ImportBtn.IsEnabled = $true
    $ExportBtn.IsEnabled = $true

    $CancelMockBtn.Visibility = 'Collapsed'
    $BackToConfigBtn.Visibility = 'Collapsed'
    $CloseProgressBtn.Visibility = 'Collapsed'
    $CancelBtn.Visibility = 'Visible'
    $InstallBtn.Visibility = 'Visible'

    Update-SummaryPanel
}

function Start-MockProgressRun {
    param(
        [Parameter(Mandatory)] $Selection,
        [ValidateSet('Full', 'Uninstall')] [string] $RunAction = 'Full'
    )

    $planned = @(Show-ProgressWorkspace -Selection $Selection -RunAction $RunAction -IsMockRun $true)

    $queue = New-Object 'System.Collections.Generic.Queue[string]'
    $op = if ($RunAction -eq 'Uninstall') { 'cleanup' } else { 'setup' }
    $chk = [char]0x2713
    $queue.Enqueue("windevui.conf $op ($RunAction): $($planned.Count) phases [Mock Mode]")

    $mockDone = 0
    $mockOk = 0
    $phaseIdx = 0
    foreach ($p in $planned) {
        $phaseIdx++
        $queue.Enqueue('')
        $queue.Enqueue("Phase $phaseIdx/$($planned.Count) -- $($p.Title)")
        $queue.Enqueue("  Checking what's already set up...")
        foreach ($step in @($p.Steps)) {
            $label = ([string]$step.Name).PadRight(22)
            if ($step.ContainsKey('AlreadyOk') -and $step.AlreadyOk) {
                $mockOk++
                $queue.Enqueue("  $chk $label already OK")
            } else {
                $mockDone++
                $queue.Enqueue("  -> $($step.Desc)...")
                $queue.Enqueue("  $chk $label done")
            }
        }
    }

    $queue.Enqueue('')
    $queue.Enqueue("windevui.conf $op complete.")
    $queue.Enqueue("  $mockDone changed, $mockOk already up to date")
    $queue.Enqueue('  Mock Mode finished: no system changes were made.')

    $Script:ProgressState.MockQueue = $queue

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(260)
    $timer.Add_Tick({
        $st = $Script:ProgressState
        if (-not $st.IsRunning -or -not $st.MockQueue) {
            Stop-ProgressTimer
            return
        }
        if ($st.MockQueue.Count -gt 0) {
            $nextLine = $st.MockQueue.Dequeue()
            Append-LiveLogLines -Lines @($nextLine)
            Process-ProgressLogLine -Line $nextLine
        }
        if ($st.MockQueue.Count -eq 0) {
            $outcome = if ($st.CompletionResult) { $st.CompletionResult } else { 'Success' }
            Complete-ProgressRun -Outcome $outcome
        }
    })
    $Script:ProgressState.Timer = $timer
    $timer.Start()
}

function Start-RealProgressRun {
    param(
        [Parameter(Mandatory)] $Selection,
        [ValidateSet('Full', 'Uninstall')] [string] $RunAction = 'Full'
    )

    if (Test-DevConfigMutexHeld) {
        try {
            $mb = [Wpf.Ui.Controls.MessageBox]::new()
            $mb.Title = 'Setup Already Running - windevui.conf'
            $mb.Content = 'Another Windows Developer Config setup is already running on this machine. Wait for it to finish before starting a new run.'
            $mb.CloseButtonText = 'OK'
            $mb.Owner = $Window
            $mb.ShowDialogAsync().GetAwaiter().GetResult() | Out-Null
        } catch {
            [System.Windows.MessageBox]::Show('Another Windows Developer Config setup is already running on this machine.', 'windevui.conf', 'OK', 'Warning') | Out-Null
        }
        return
    }

    # 1. Persist selection JSON and archive any prior run log before launching dev-config.ps1.
    Write-Utf8NoBom -Path $DefaultSelectionPath -Content ($Selection | ConvertTo-Json -Depth 6)
    $null = Sync-DevConfigLogsToArchive

    # 2. Remove stale custom-log.txt (already archived) and snapshot metadata so we only tail the fresh run.
    $liveLogPath = Join-Path $ScriptDir 'custom-log.txt'
    if (Test-Path -LiteralPath $liveLogPath -PathType Leaf) {
        Remove-Item -LiteralPath $liveLogPath -Force -ErrorAction SilentlyContinue
    }
    $preExisted = Test-Path -LiteralPath $liveLogPath -PathType Leaf
    $preWriteUtc = [DateTime]::MinValue
    $preLength = [int64]-1
    if ($preExisted) {
        $preItem = Get-Item -LiteralPath $liveLogPath -ErrorAction SilentlyContinue
        if ($preItem) {
            $preWriteUtc = $preItem.LastWriteTimeUtc
            $preLength = $preItem.Length
        }
    }

    # 3. Transition UI into Progress View.
    $null = Show-ProgressWorkspace -Selection $Selection -RunAction $RunAction -IsMockRun $false
    $Script:ProgressState.LiveLogPath   = $liveLogPath
    $Script:ProgressState.PreLogExisted = $preExisted
    $Script:ProgressState.PreLogWriteUtc = $preWriteUtc
    $Script:ProgressState.PreLogLength  = $preLength

    # 4. Launch dev-config.ps1 (handles UAC elevation, pwsh relaunch, and WSL reboot-resume).
    try {
        $proc = Invoke-DevConfigCustomRun -SelectionPath $DefaultSelectionPath -RunAction $RunAction
        $Script:ProgressState.LauncherProcess = $proc
    } catch {
        Append-LiveLogLines -Lines @("Failed to launch dev-config.ps1: $($_.Exception.Message)")
        Complete-ProgressRun -Outcome 'Error' -CustomMessage "Could not launch dev-config.ps1: $($_.Exception.Message)"
        return
    }

    # 5. Start 300ms DispatcherTimer to track mutex + safely tail custom-log.txt.
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(300)
    $timer.Add_Tick({
        $st = $Script:ProgressState
        if (-not $st.IsRunning) {
            Stop-ProgressTimer
            return
        }

        $nowUtc = [DateTime]::UtcNow
        $mutexHeld = Test-DevConfigMutexHeld
        if ($mutexHeld) {
            $st.MutexObserved = $true
            $st.MutexReleasedTicks = 0
            if (-not $st.WorkerStarted) {
                $st.WorkerStarted = $true
                $BackToConfigBtn.IsEnabled = $false
                $opTitle = if ($st.RunAction -eq 'Uninstall') { 'Uninstalling selected items...' } else { 'Installing your developer environment...' }
                Set-ProgressHeaderVisual -State 'Running' -Title $opTitle -Subtitle 'Elevated worker started: initializing log...'
            }
        } elseif ($st.MutexObserved) {
            $st.MutexReleasedTicks++
        }

        # Read and parse newly appended lines from custom-log.txt without locking the file.
        $newLines = @(Read-NewLiveLogLines)
        if ($newLines.Count -gt 0) {
            Append-LiveLogLines -Lines $newLines
            foreach ($ln in $newLines) {
                Process-ProgressLogLine -Line $ln
            }
        }

        # Check launcher exit status (e.g. UAC cancelled or pre-flight error).
        $launcherExited = $false
        $launcherExitCode = $null
        if ($st.LauncherProcess) {
            try {
                if ($st.LauncherProcess.HasExited) {
                    $launcherExited = $true
                    if (-not $st.LauncherExitedAtUtc) { $st.LauncherExitedAtUtc = $nowUtc }
                    try { $launcherExitCode = $st.LauncherProcess.ExitCode } catch {}
                }
            } catch {}
        }

        # Case A: Waiting for UAC / worker start.
        if (-not $st.WorkerStarted) {
            $elapsedSec = [int][Math]::Floor(($nowUtc - $st.StartedAtUtc).TotalSeconds)
            if ($launcherExited) {
                $sinceExit = ($nowUtc - $st.LauncherExitedAtUtc).TotalSeconds
                if ($sinceExit -ge 1.8) {
                    if ($null -ne $launcherExitCode -and $launcherExitCode -ne 0) {
                        Complete-ProgressRun -Outcome 'Cancelled' -CustomMessage 'Administrator approval (UAC) was declined or setup exited before starting. Nothing was changed.'
                    } else {
                        Complete-ProgressRun -Outcome 'Cancelled' -CustomMessage 'The setup launcher closed before the elevated worker started. Check the console window or try again.'
                    }
                    return
                }
            } else {
                $ProgressSubtitleText.Text = "Waiting for Administrator approval (UAC)... (${elapsedSec}s)"
                $FooterStatus.Text = "Waiting for Administrator approval (UAC)... (${elapsedSec}s)"
                if ($elapsedSec -ge 15 -and -not $st.WaitingHintShown) {
                    $st.WaitingHintShown = $true
                    $ProgressInfoBar.Severity = [Wpf.Ui.Controls.InfoBarSeverity]::Informational
                    $ProgressInfoBar.Message = 'Accept the Windows UAC prompt to begin. If you declined UAC, press any key in the console window or click Back to Configuration.'
                    $ProgressInfoBar.IsOpen = $true
                    $ProgressInfoBar.Visibility = 'Visible'
                    $BackToConfigBtn.IsEnabled = $true
                }
            }
            return
        }

        # Case B: Completion banner seen -- allow short drain for final summary lines or mutex release.
        if ($st.CompletionSeen) {
            $sinceComplete = ($nowUtc - $st.CompletionSeenAtUtc).TotalSeconds
            $doneDraining = ($st.MutexObserved -and $st.MutexReleasedTicks -ge 1) -or ($sinceComplete -ge 1.8)
            if ($doneDraining) {
                $finalChunk = @(Read-NewLiveLogLines -DrainAll)
                if ($finalChunk.Count -gt 0) {
                    Append-LiveLogLines -Lines $finalChunk
                    foreach ($ln in $finalChunk) { Process-ProgressLogLine -Line $ln }
                }
                $outcome = if ($st.RebootPending) { 'Reboot' } elseif ($st.CompletionResult) { $st.CompletionResult } else { 'Success' }
                Complete-ProgressRun -Outcome $outcome
                return
            }
        }

        # Case C: Worker mutex released (or launcher exited) without seeing completion banner (e.g. reboot or closed console).
        if ($st.MutexObserved -and $st.MutexReleasedTicks -ge 3) {
            $finalChunk = @(Read-NewLiveLogLines)
            if ($finalChunk.Count -gt 0) {
                Append-LiveLogLines -Lines $finalChunk
                foreach ($ln in $finalChunk) { Process-ProgressLogLine -Line $ln }
            }
            if ($st.RebootPending) {
                Complete-ProgressRun -Outcome 'Reboot'
            } elseif ($st.CompletionSeen) {
                Complete-ProgressRun -Outcome $(if ($st.CompletionResult) { $st.CompletionResult } else { 'Success' })
            } else {
                Complete-ProgressRun -Outcome 'Error' -CustomMessage 'The setup process exited before reporting completion. Review Live Output or Open Logs for details.'
            }
        }
    })
    $Script:ProgressState.Timer = $timer
    $timer.Start()
}

# Wire events
$PresetCombo.Add_SelectionChanged({
    if ($Script:SuppressPresetEvent) { return }
    if ($PresetCombo.SelectedItem) {
        Apply-Preset -PresetName ([string]$PresetCombo.SelectedItem.Content)
    }
})

$MainTabs.Add_SelectionChanged({
    param($s, $e)
    if ($e.OriginalSource -ne $MainTabs) { return }
    Update-SummaryPanel
})

$ModeInstallRadio.Add_Checked({ Update-SummaryPanel })
$ModeUninstallRadio.Add_Checked({ Update-SummaryPanel })
$Script:WslComfortCheckBox.Add_Checked({ On-ComponentToggled })
$Script:WslComfortCheckBox.Add_Unchecked({ On-ComponentToggled })

$ExportBtn.Add_Click({
    $dlg = New-Object System.Windows.Forms.SaveFileDialog
    $dlg.Filter = 'JSON Config (*.json)|*.json'
    $dlg.FileName = 'windevui-selection.json'
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        Write-Utf8NoBom -Path $dlg.FileName -Content (Get-CurrentSelectionObject | ConvertTo-Json -Depth 6)
        $FooterStatus.Text = "Exported config to $($dlg.FileName)"
    }
})

$ImportBtn.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'JSON Config (*.json)|*.json'
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        try {
            $loaded = Get-Content -LiteralPath $dlg.FileName -Raw -Encoding UTF8 | ConvertFrom-Json
            Apply-SelectionObject -Obj $loaded
            $FooterStatus.Text = "Imported config from $($dlg.FileName)"
        } catch {
            try {
                $mb = [Wpf.Ui.Controls.MessageBox]::new()
                $mb.Title = 'windevui.conf'
                $mb.Content = "Could not load JSON config:`n$($_.Exception.Message)"
                $mb.CloseButtonText = 'OK'
                $mb.Owner = $Window
                $mb.ShowDialogAsync().GetAwaiter().GetResult() | Out-Null
            } catch {
                [System.Windows.MessageBox]::Show("Could not load JSON config:`n$($_.Exception.Message)", 'windevui.conf', 'OK', 'Error') | Out-Null
            }
        }
    }
})

function Open-DevConfigLogAction {
    if ($Script:ProgressState.InProgressView -and $Script:ProgressState.IsMock) {
        $FooterStatus.Text = 'Mock Mode does not write a log file to disk. Use Copy to copy simulated output.'
        return
    }
    $latestLog = Sync-DevConfigLogsToArchive
    $logsDir = Get-PersistentLogsDir
    if ($latestLog -and (Test-Path -LiteralPath $latestLog -PathType Leaf)) {
        Start-Process -FilePath 'notepad.exe' -ArgumentList (Format-ProcessArgument $latestLog)
        $FooterStatus.Text = "Opened log: $latestLog (archived in $logsDir)"
    } else {
        Start-Process -FilePath 'explorer.exe' -ArgumentList (Format-ProcessArgument $logsDir)
        $FooterStatus.Text = "No run logs yet. Logs will be saved in $logsDir"
    }
}

$LogsBtn.Add_Click({ Open-DevConfigLogAction })
$OpenLogFileBtn.Add_Click({ Open-DevConfigLogAction })

$CopyLogBtn.Add_Click({
    try {
        if ($LiveLogTextBox.Text) {
            [System.Windows.Clipboard]::SetText($LiveLogTextBox.Text)
            $FooterStatus.Text = 'Copied live output to clipboard.'
        } else {
            $FooterStatus.Text = 'No output to copy yet.'
        }
    } catch {
        $FooterStatus.Text = "Could not copy to clipboard: $($_.Exception.Message)"
    }
})

$CancelMockBtn.Add_Click({
    Show-ConfigWorkspace
    $FooterStatus.Text = 'Mock run cancelled. Ready.'
})

$BackToConfigBtn.Add_Click({
    Show-ConfigWorkspace
})

function Confirm-CloseWhileRunning {
    $confirmed = $false
    try {
        $mb = [Wpf.Ui.Controls.MessageBox]::new()
        $mb.Title = 'Setup Still Running - windevui.conf'
        $mb.Content = "Setup is currently running in the elevated PowerShell window.`nClosing this window only closes the progress monitor; the background setup will continue running.`n`nClose this window anyway?"
        $mb.PrimaryButtonText = 'Close Monitor'
        $mb.CloseButtonText = 'Stay Open'
        $mb.Owner = $Window
        $res = $mb.ShowDialogAsync().GetAwaiter().GetResult()
        $confirmed = ($res -eq [Wpf.Ui.Controls.MessageBoxResult]::Primary)
    } catch {
        $res = [System.Windows.MessageBox]::Show(
            "Setup is currently running in the elevated PowerShell window. Closing this window will not stop it.`n`nClose this window anyway?",
            'Setup Still Running - windevui.conf',
            'YesNo',
            'Warning'
        )
        $confirmed = ($res -eq [System.Windows.MessageBoxResult]::Yes)
    }
    return $confirmed
}

$CloseProgressBtn.Add_Click({
    if ($Script:ProgressState.IsRunning -and -not $Script:ProgressState.IsMock) {
        if (-not (Confirm-CloseWhileRunning)) { return }
        $Script:ForceCloseWindow = $true
    }
    $Window.Close()
})

$CancelBtn.Add_Click({ $Window.Close() })

if ($DismissDisclaimerBtn -and $DisclaimerBanner) {
    $DismissDisclaimerBtn.Add_Click({
        $DisclaimerBanner.Visibility = 'Collapsed'
    })
}

$Window.Add_Closing({
    param($s, $e)
    if ($Script:ProgressState.IsRunning -and -not $Script:ProgressState.IsMock -and -not $Script:ForceCloseWindow) {
        if (-not (Confirm-CloseWhileRunning)) {
            $e.Cancel = $true
            return
        }
    }
    Stop-ProgressTimer
})

$Window.Add_Closed({
    Stop-ProgressTimer
})

$InstallBtn.Add_Click({
    if ($MainTabs -and $MainTabs.Items.Count -gt 0 -and $MainTabs.SelectedIndex -lt ($MainTabs.Items.Count - 1)) {
        $MainTabs.SelectedIndex = $MainTabs.SelectedIndex + 1
        return
    }

    $sel = Get-CurrentSelectionObject
    $runAction = if ([bool]$ModeUninstallRadio.IsChecked) { 'Uninstall' } else { 'Full' }

    if ($runAction -eq 'Uninstall') {
        $confirmed = $false
        try {
            $mb = [Wpf.Ui.Controls.MessageBox]::new()
            $mb.Title = 'Confirm Uninstall - windevui.conf'
            $mb.Content = "You are about to uninstall selected tools and reset selected Windows settings.`nIf WSL + Ubuntu is selected, Ubuntu and all its files will be permanently deleted.`n`nContinue?"
            $mb.PrimaryButtonText = 'Uninstall'
            $mb.PrimaryButtonAppearance = [Wpf.Ui.Controls.ControlAppearance]::Danger
            $mb.CloseButtonText = 'Cancel'
            $mb.Owner = $Window
            $res = $mb.ShowDialogAsync().GetAwaiter().GetResult()
            $confirmed = ($res -eq [Wpf.Ui.Controls.MessageBoxResult]::Primary)
        } catch {
            $confirm = [System.Windows.MessageBox]::Show(
                "You are about to uninstall selected tools and reset selected Windows settings.`nIf WSL + Ubuntu is selected, Ubuntu and all its files will be permanently deleted.`n`nContinue?",
                'Confirm Uninstall - windevui.conf',
                'YesNo',
                'Warning'
            )
            $confirmed = ($confirm -eq [System.Windows.MessageBoxResult]::Yes)
        }
        if (-not $confirmed) { return }
    }

    if ($Mock) {
        Start-MockProgressRun -Selection $sel -RunAction $runAction
        return
    }

    Start-RealProgressRun -Selection $sel -RunAction $runAction
})

if ($Mock) {
    $Window.Title = "$($Window.Title) [Mock Mode]"
    $tb = $Window.FindName('AppTitleBar')
    if ($tb) { $tb.Title = $Window.Title }
}

# Initialize state
if ($ConfigFile -and (Test-Path -LiteralPath $ConfigFile)) {
    $loaded = Get-Content -LiteralPath $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
    Apply-SelectionObject -Obj $loaded
} else {
    Sync-WorkloadCardsFromComponents
    Update-DependentSubControls
    Update-CardHighlights
    Update-SummaryPanel
}

if ($Action -eq 'Uninstall') {
    $ModeUninstallRadio.IsChecked = $true
}

[void]$Window.ShowDialog()
