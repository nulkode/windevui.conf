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
    [switch] $Silent
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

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
    Start-Process -FilePath $shellExe -ArgumentList $argString -WorkingDirectory $ScriptDir
}

if ($Silent) {
    $cfg = if ($ConfigFile) { $ConfigFile } else { $DefaultSelectionPath }
    if (-not (Test-Path -LiteralPath $cfg)) {
        throw "Config file not found: $cfg"
    }
    Invoke-DevConfigCustomRun -SelectionPath $cfg -RunAction $Action
    exit 0
}

# WPF requires an STA thread; relaunch in STA if needed (with safely quoted paths).
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA) {
    $selfExe = (Get-Process -Id $PID).Path
    $rawArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Action', $Action)
    if ($ConfigFile) { $rawArgs += @('-ConfigFile', $ConfigFile) }
    $argString = ($rawArgs | ForEach-Object { Format-ProcessArgument $_ }) -join ' '
    Start-Process -FilePath $selfExe -ArgumentList $argString -WorkingDirectory $ScriptDir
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

# ---------------------------------------------------------------------------
# Catalog metadata (100% Microsoft WindowsDeveloperConfig + Community Extras)
# Note: Package order here determines install order (VCRedist before UV, large IDEs last).
# ---------------------------------------------------------------------------
$Catalog = @{
    Packages = @(
        # Terminals & Shell
        @{ Id = 'Terminal';            Name = 'Windows Terminal';               Group = 'Terminals & Shell'; Desc = 'Microsoft.WindowsTerminal -- Modern tabbed terminal';                    Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'IntelligentTerminal'; Name = 'Intelligent Terminal';           Group = 'Terminals & Shell'; Desc = 'Microsoft.IntelligentTerminal -- Experimental AI-integrated terminal';   Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'PowerShell';          Name = 'PowerShell 7';                   Group = 'Terminals & Shell'; Desc = 'Microsoft.PowerShell -- Cross-platform PowerShell 7';                    Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'Coreutils';           Name = 'Coreutils for Windows';          Group = 'Terminals & Shell'; Desc = 'Microsoft.Coreutils -- Native UNIX commands (ls, grep, cat, find...)';   Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'OhMyPosh';            Name = 'Oh My Posh';                     Group = 'Terminals & Shell'; Desc = 'JanDeDobbeleer.OhMyPosh -- Prompt theme engine';                         Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'PowerToys';           Name = 'Microsoft PowerToys';            Group = 'Terminals & Shell'; Desc = 'Microsoft.PowerToys -- FancyZones, Command Palette, Color Picker...';    Default = $true;  MsFull = $true;  MsStd = $true; Large = $true }
        @{ Id = 'VCRedist';            Name = 'Visual C++ Redistributable';     Group = 'Terminals & Shell'; Desc = 'Microsoft.VCRedist.2015+ (x64/ARM64) -- Native C/C++ runtime';           Default = $true;  MsFull = $true;  MsStd = $true; KeepOnUninstall = $true }

        # Git, Cloud & CLIs
        @{ Id = 'Git';                 Name = 'Git';                            Group = 'Git, Cloud & CLIs'; Desc = 'Git.Git -- Distributed version control';                                 Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'GitHubCLI';           Name = 'GitHub CLI (gh)';                Group = 'Git, Cloud & CLIs'; Desc = 'GitHub.cli -- Official GitHub command-line tool';                        Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'AzureCLI';            Name = 'Azure CLI (az)';                 Group = 'Git, Cloud & CLIs'; Desc = 'Microsoft.AzureCLI -- Manage Azure resources from CLI';                  Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'GitHubCopilot';       Name = 'GitHub Copilot CLI';             Group = 'Git, Cloud & CLIs'; Desc = 'GitHub.Copilot -- GitHub Copilot in the terminal';                       Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'winappCli';           Name = 'Windows App CLI (winapp)';       Group = 'Git, Cloud & CLIs'; Desc = 'Microsoft.WinAppCli -- Build & package WinUI / MSIX apps from CLI';      Default = $false; MsFull = $true;  MsStd = $true }

        # Runtimes & SDKs
        @{ Id = 'Python';              Name = 'Python 3.14 (pymanager)';        Group = 'Runtimes & SDKs';   Desc = 'Python.PythonInstallManager + Python 3.14 runtime on PATH';              Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'UV';                  Name = 'uv (Python package manager)';    Group = 'Runtimes & SDKs';   Desc = 'astral-sh.uv -- Ultra-fast Rust Python package & venv manager';          Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'nvmForNode';          Name = 'nvm for Windows';                Group = 'Runtimes & SDKs';   Desc = 'CoreyButler.NVMforWindows -- Manage multiple Node.js versions';          Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'NodeJS';              Name = 'Node.js LTS';                    Group = 'Runtimes & SDKs';   Desc = 'OpenJS.NodeJS.LTS -- Standalone Node.js LTS runtime';                    Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'DotnetSdk';           Name = '.NET SDK 10';                    Group = 'Runtimes & SDKs';   Desc = 'Microsoft.DotNet.SDK.10 -- C#, F#, ASP.NET & WinUI SDK';                 Default = $false; MsFull = $true;  MsStd = $true; Large = $true }
        @{ Id = 'Go';                  Name = 'Go';                             Group = 'Runtimes & SDKs';   Desc = 'GoLang.Go -- Go programming language toolchain';                         Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'Rustup';              Name = 'Rustup';                         Group = 'Runtimes & SDKs';   Desc = 'Rustlang.Rustup -- Rust toolchain installer (rustc, cargo)';             Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'Java';                Name = 'OpenJDK 25 LTS (Microsoft)';     Group = 'Runtimes & SDKs';   Desc = 'Microsoft.OpenJDK.25 -- Java 25 LTS JDK';                                Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'Php';                 Name = 'PHP 8.5';                        Group = 'Runtimes & SDKs';   Desc = 'PHP.PHP.8.5 -- PHP runtime & CLI';                                       Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'Sqlcmd';              Name = 'sqlcmd';                         Group = 'Runtimes & SDKs';   Desc = 'Microsoft.Sqlcmd -- SQL Server command-line utility';                    Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'SQLServerDeveloper';  Name = 'SQL Server 2025 Developer';      Group = 'Runtimes & SDKs';   Desc = 'Microsoft.SQLServer.2025.Developer -- Local SQL Server engine';          Default = $false; MsFull = $false; MsStd = $false; Large = $true }

        # Editors & IDEs (kept last so quick packages finish first)
        @{ Id = 'VSCode';                Name = 'Visual Studio Code';             Group = 'Editors & IDEs';  Desc = 'Microsoft.VisualStudioCode -- Lightweight extensible code editor';       Default = $true;  MsFull = $true;  MsStd = $true; Large = $true }
        @{ Id = 'SSMS';                  Name = 'SQL Server Management Studio 22'; Group = 'Editors & IDEs'; Desc = 'Microsoft.SQLServerManagementStudio.22 -- SQL Server GUI IDE';           Default = $false; MsFull = $false; MsStd = $false; Large = $true }
        @{ Id = 'VisualStudioCommunity'; Name = 'Visual Studio Community 2026';   Group = 'Editors & IDEs';  Desc = 'Microsoft.VisualStudio.Community -- Full IDE + VS Installer (multi-GB)'; Default = $false; MsFull = $false; MsStd = $false; Large = $true }
    )

    # Community Extras (strictly separate from Microsoft upstream packages)
    ExtraPackages = @(
        @{ Id = 'Bun';     Name = 'Bun';         Group = 'Community Extras (Not in Upstream)'; Desc = 'Official Bun Windows installer (bun.sh/install.ps1) -- JS/TS runtime & bundler'; Default = $true;  MsFull = $false; MsStd = $false }
        @{ Id = 'Flutter'; Name = 'Flutter SDK'; Group = 'Community Extras (Not in Upstream)'; Desc = 'Official Google Flutter stable SDK (%LOCALAPPDATA%\flutter + PATH)';             Default = $false; MsFull = $false; MsStd = $false; Large = $true }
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
        @{ Id = 'Dart-Code.dart-code';                   Name = 'VS Code: Dart (Extra)';          Desc = 'Official Dart language support for VS Code';            Default = $false }
        @{ Id = 'Dart-Code.flutter';                     Name = 'VS Code: Flutter (Extra)';       Desc = 'Official Flutter support & debugging for VS Code';      Default = $false }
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
        @{ Id = 'ClassicContextMenu'; Name = 'Classic Windows 10 right-click context menu'; Scope = 'Extra'; Desc = 'Restores full right-click menu without clicking "Show more options" (CLSID {86ca1aa0-...})'; Default = $true; MsFull = $false; MsStd = $false }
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
        Desc = 'Windows Terminal, PowerShell 7, Git, GitHub CLI, VS Code, Coreutils, Oh My Posh & PowerToys.'
        Default = $true
        Packages = @('Terminal', 'PowerShell', 'Git', 'GitHubCLI', 'VSCode', 'Coreutils', 'OhMyPosh', 'PowerToys', 'VCRedist')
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

    # Languages & Runtimes (Microsoft Upstream)
    @{
        Id = 'wl_python'; Group = 'Languages & Runtimes'; Name = 'Python 3.14 + uv'; Logo = 'Logo_Python'
        Desc = 'Python Install Manager, Python 3.14 runtime on PATH, VC++ Redistributable, and uv.'
        Default = $true
        Packages = @('Python', 'UV', 'VCRedist')
    }
    @{
        Id = 'wl_typescript'; Group = 'Languages & Runtimes'; Name = 'Node.js LTS + TypeScript'; Logo = 'Logo_VSCode'
        Desc = 'Upstream TypeScript workload: Node.js LTS + global tsc compiler.'
        Default = $false
        Packages = @('NodeJS')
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

    # Windows Desktop (Microsoft Upstream)
    @{
        Id = 'wl_winui'; Group = 'Windows Desktop (Microsoft Upstream)'; Name = 'WinUI 3 Desktop'; Logo = 'Logo_WinUI'
        Desc = 'Developer Mode, .NET 10, WinAppCLI, Visual Studio Community 2026 (WinUI) & dotnet templates.'
        Default = $false
        Packages = @('DotnetSdk', 'winappCli', 'VisualStudioCommunity')
        VisualStudioComponents = @('Microsoft.VisualStudio.Workload.ManagedDesktop', 'Microsoft.VisualStudio.Workload.Universal', 'Microsoft.VisualStudio.Component.WindowsAppSdkSupport.CSharp')
        SystemTweaks = @('DeveloperMode')
        Copilot = @('WinUITemplates')
    }
    @{
        Id = 'wl_winforms'; Group = 'Windows Desktop (Microsoft Upstream)'; Name = 'WinForms Desktop'; Logo = 'Logo_VisualStudio'
        Desc = 'Developer Mode, .NET 10, and Visual Studio Community 2026 with .NET desktop workload.'
        Default = $false
        Packages = @('DotnetSdk', 'VisualStudioCommunity')
        VisualStudioComponents = @('Microsoft.VisualStudio.Workload.ManagedDesktop')
        SystemTweaks = @('DeveloperMode')
    }
    @{
        Id = 'wl_winappcli'; Group = 'Windows Desktop (Microsoft Upstream)'; Name = 'WinAppCLI (No VS)'; Logo = 'Logo_WinAppCLI'
        Desc = 'Lightweight Windows app CLI + .NET 10 + Developer Mode without Visual Studio.'
        Default = $false
        Packages = @('DotnetSdk', 'winappCli')
        SystemTweaks = @('DeveloperMode')
    }

    # Community Extras (Strictly Separate from Upstream)
    @{
        Id = 'wl_bun_nvm'; Group = 'Community Extras (Not in Upstream)'; Name = 'Bun + nvm for Windows'; Logo = 'Logo_Bun'; IsExtra = $true
        Desc = 'Bun JS/TS runtime & bundler plus nvm for Windows (manage Node versions on demand).'
        Default = $true
        Packages = @('nvmForNode')
        ExtraPackages = @('Bun')
    }
    @{
        Id = 'wl_flutter'; Group = 'Community Extras (Not in Upstream)'; Name = 'Flutter SDK'; Logo = 'Logo_Flutter'; IsExtra = $true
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
    Title="windevui.conf - Windows Developer Config Installer"
    Width="1240" Height="820" MinWidth="980" MinHeight="640"
    WindowStartupLocation="CenterScreen"
    ExtendsContentIntoTitleBar="True"
    WindowBackdropType="Mica"
    WindowCornerPreference="Round">

    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Native WinUI 3 Integrated TitleBar -->
        <ui:TitleBar x:Name="AppTitleBar" Grid.Row="0" Title="windevui.conf - Windows Developer Config Installer" Height="36"/>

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
                        <Image x:Name="HeaderLogo" Width="20" Height="20" Stretch="Uniform"
                               RenderOptions.BitmapScalingMode="HighQuality"/>
                    </Border>
                    <StackPanel VerticalAlignment="Center">
                        <TextBlock Text="windevui.conf" FontSize="19" FontWeight="SemiBold"
                                   Foreground="{DynamicResource TextFillColorPrimaryBrush}"/>
                        <TextBlock Text="Granular Visual Studio Installer-style configurator for microsoft/WindowsDeveloperConfig"
                                   FontSize="12" Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                    </StackPanel>
                </StackPanel>

                <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                    <TextBlock Text="Preset:" VerticalAlignment="Center" Margin="0,0,8,0"
                               Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                    <ComboBox x:Name="PresetCombo" Width="210" Margin="0,0,8,0">
                        <ComboBoxItem Content="Curated Full (Default)" IsSelected="True"/>
                        <ComboBoxItem Content="Microsoft Full"/>
                        <ComboBoxItem Content="Microsoft Standard"/>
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
        <Grid Grid.Row="2">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="330"/>
            </Grid.ColumnDefinitions>

            <TabControl x:Name="MainTabs" Grid.Column="0" Margin="16,12,12,12">
                <TabItem Header="Workloads">
                    <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"
                                  Padding="4,12,14,12">
                        <StackPanel x:Name="WorkloadsHost"/>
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
                                    <TextBlock x:Name="StatPackages" Text="0" FontSize="20" FontWeight="Bold" Foreground="#60CDFF"/>
                                    <TextBlock Text="Packages &amp; SDKs" FontSize="11.5" Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                                </StackPanel>
                                <StackPanel Grid.Row="0" Grid.Column="1" Margin="0,0,0,8">
                                    <TextBlock x:Name="StatTweaks" Text="0" FontSize="20" FontWeight="Bold" Foreground="#4ADE80"/>
                                    <TextBlock Text="Windows Tweaks" FontSize="11.5" Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                                </StackPanel>
                                <StackPanel Grid.Row="1" Grid.Column="0">
                                    <TextBlock x:Name="StatTermWsl" Text="0" FontSize="20" FontWeight="Bold" Foreground="#FBBF24"/>
                                    <TextBlock Text="Terminal &amp; WSL" FontSize="11.5" Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
                                </StackPanel>
                                <StackPanel Grid.Row="1" Grid.Column="1">
                                    <TextBlock x:Name="StatAi" Text="0" FontSize="20" FontWeight="Bold" Foreground="#C084FC"/>
                                    <TextBlock Text="AI Workloads" FontSize="11.5" Foreground="{DynamicResource TextFillColorSecondaryBrush}"/>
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

        <!-- Bottom Action Bar -->
        <Border Grid.Row="3" Padding="20,12"
                BorderBrush="{DynamicResource CardStrokeColorDefaultBrush}" BorderThickness="0,1,0,0">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <TextBlock x:Name="FooterStatus" VerticalAlignment="Center" FontSize="12"
                           Foreground="{DynamicResource TextFillColorSecondaryBrush}"
                           Text="Ready -- zero upstream files modified."/>
                <StackPanel Grid.Column="1" Orientation="Horizontal">
                    <ui:Button x:Name="LogsBtn" Content="Open Logs" Appearance="Secondary" Margin="0,0,10,0">
                        <ui:Button.Icon>
                            <ui:SymbolIcon Symbol="DocumentText24"/>
                        </ui:Button.Icon>
                    </ui:Button>
                    <ui:Button x:Name="CancelBtn" Content="Cancel" Appearance="Secondary" Margin="0,0,10,0" MinWidth="92"/>
                    <ui:Button x:Name="InstallBtn" Content="Install" Appearance="Primary" MinWidth="136">
                        <ui:Button.Icon>
                            <ui:SymbolIcon Symbol="ArrowDownload24"/>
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
$HeaderLogo          = $Window.FindName('HeaderLogo')
$PresetCombo         = $Window.FindName('PresetCombo')
$ImportBtn           = $Window.FindName('ImportBtn')
$ExportBtn           = $Window.FindName('ExportBtn')
$WorkloadsHost       = $Window.FindName('WorkloadsHost')
$ComponentsHost      = $Window.FindName('ComponentsHost')
$ComponentSearchBox  = $Window.FindName('ComponentSearchBox')
$WindowsSettingsHost = $Window.FindName('WindowsSettingsHost')
$TerminalWslHost     = $Window.FindName('TerminalWslHost')
$SummaryListHost     = $Window.FindName('SummaryListHost')
$NoticesHost         = $Window.FindName('NoticesHost')
$StatPackages        = $Window.FindName('StatPackages')
$StatTweaks          = $Window.FindName('StatTweaks')
$StatTermWsl         = $Window.FindName('StatTermWsl')
$StatAi              = $Window.FindName('StatAi')
$ModeInstallRadio    = $Window.FindName('ModeInstallRadio')
$ModeUninstallRadio  = $Window.FindName('ModeUninstallRadio')
$FooterStatus        = $Window.FindName('FooterStatus')
$LogsBtn             = $Window.FindName('LogsBtn')
$CancelBtn           = $Window.FindName('CancelBtn')
$InstallBtn          = $Window.FindName('InstallBtn')

if ($IconsDict -and $IconsDict.Contains('Logo_Windows11')) {
    $HeaderLogo.Source = $IconsDict['Logo_Windows11']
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
    $tile.Background = Get-BrushResource 'ControlFillColorSecondaryBrush' '#2A2A2A'
    $tile.BorderBrush = Get-BrushResource 'CardStrokeColorDefaultBrush' '#3D3D3D'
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

function New-SectionHeader {
    param([string] $Title, [string] $Subtitle = '')
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = [System.Windows.Thickness]::new(0, 14, 0, 8)
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = $Title
    $tb.FontSize = 15
    $tb.FontWeight = 'SemiBold'
    $tb.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorPrimaryBrush')
    $sp.Children.Add($tb) | Out-Null
    if ($Subtitle) {
        $sub = New-Object System.Windows.Controls.TextBlock
        $sub.Text = $Subtitle
        $sub.FontSize = 11.5
        $sub.TextWrapping = 'Wrap'
        $sub.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')
        $sp.Children.Add($sub) | Out-Null
    }
    return $sp
}

function New-FluentBadge {
    param(
        [string] $Text,
        [Wpf.Ui.Controls.ControlAppearance] $Appearance = [Wpf.Ui.Controls.ControlAppearance]::Secondary
    )
    $badge = [Wpf.Ui.Controls.Badge]::new()
    $badge.Content = $Text
    $badge.Appearance = $Appearance
    $badge.VerticalAlignment = 'Center'
    $badge.Margin = [System.Windows.Thickness]::new(10, 0, 0, 0)
    return $badge
}

function New-ItemRow {
    param(
        [string] $Category,
        [string] $Id,
        [string] $Title,
        [string] $Description,
        [string] $BadgeText = '',
        [Wpf.Ui.Controls.ControlAppearance] $BadgeAppearance = [Wpf.Ui.Controls.ControlAppearance]::Secondary,
        [bool] $Checked = $false
    )
    $border = New-Object System.Windows.Controls.Border
    $border.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
    $border.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'CardStrokeColorDefaultBrush')
    $border.BorderThickness = [System.Windows.Thickness]::new(1)
    $border.CornerRadius = [System.Windows.CornerRadius]::new(6)
    $border.Padding = [System.Windows.Thickness]::new(12, 10, 12, 10)
    $border.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
    $border.Cursor = 'Hand'

    $grid = New-Object System.Windows.Controls.Grid
    $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = [System.Windows.GridLength]::Auto
    $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
    $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = [System.Windows.GridLength]::Auto
    $grid.ColumnDefinitions.Add($c0)
    $grid.ColumnDefinitions.Add($c1)
    $grid.ColumnDefinitions.Add($c2)

    # Native WPF-UI CheckBox with zero content (text lives in the Star column so TextWrapping always works).
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.IsChecked = $Checked
    $cb.MinWidth = 0
    $cb.VerticalAlignment = 'Center'
    $cb.Margin = [System.Windows.Thickness]::new(0, 0, 10, 0)
    [System.Windows.Controls.Grid]::SetColumn($cb, 0)
    $grid.Children.Add($cb) | Out-Null

    $textStack = New-Object System.Windows.Controls.StackPanel
    $textStack.VerticalAlignment = 'Center'
    $t1 = New-Object System.Windows.Controls.TextBlock
    $t1.Text = $Title
    $t1.FontWeight = 'SemiBold'
    $t1.TextWrapping = 'Wrap'
    $t1.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorPrimaryBrush')
    $t2 = New-Object System.Windows.Controls.TextBlock
    $t2.Text = $Description
    $t2.FontSize = 11.5
    $t2.TextWrapping = 'Wrap'
    $t2.Margin = [System.Windows.Thickness]::new(0, 2, 0, 0)
    $t2.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')
    $textStack.Children.Add($t1) | Out-Null
    $textStack.Children.Add($t2) | Out-Null
    [System.Windows.Controls.Grid]::SetColumn($textStack, 1)
    $grid.Children.Add($textStack) | Out-Null

    if ($BadgeText) {
        $pill = New-FluentBadge -Text $BadgeText -Appearance $BadgeAppearance
        [System.Windows.Controls.Grid]::SetColumn($pill, 2)
        $grid.Children.Add($pill) | Out-Null
    }

    $border.Child = $grid
    $border.Tag = $cb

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
        Search   = "$Title $Description $Id $BadgeText".ToLowerInvariant()
    }
}

# ---------------------------------------------------------------------------
# Tab 1: Workloads (Visual Studio Installer-style cards with official SVGs)
# ---------------------------------------------------------------------------
$workloadGroups = @(
    @{ Name = 'Core Workstation';                     Sub = 'Essential developer tools and WSL environment' }
    @{ Name = 'Languages & Runtimes';                 Sub = 'Official Microsoft Windows Developer Config language toolchains' }
    @{ Name = 'Windows Desktop (Microsoft Upstream)'; Sub = 'WinUI 3, WinForms, and WinAppCLI workloads' }
    @{ Name = 'Community Extras (Not in Upstream)';   Sub = 'Opt-in additions kept separate in steps\custom-extras.ps1' }
)

foreach ($grp in $workloadGroups) {
    $WorkloadsHost.Children.Add((New-SectionHeader -Title $grp.Name -Subtitle $grp.Sub)) | Out-Null
    $wrap = New-Object System.Windows.Controls.WrapPanel
    $wrap.Orientation = 'Horizontal'

    foreach ($wl in ($WorkloadCards | Where-Object { $_.Group -eq $grp.Name })) {
        $card = New-Object System.Windows.Controls.Border
        $card.Width = 272
        $card.MinHeight = 114
        $card.Margin = [System.Windows.Thickness]::new(0, 0, 10, 10)
        $card.Padding = [System.Windows.Thickness]::new(12)
        $card.CornerRadius = [System.Windows.CornerRadius]::new(8)
        $card.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
        $card.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'CardStrokeColorDefaultBrush')
        $card.BorderThickness = [System.Windows.Thickness]::new(1.5)
        $card.Cursor = 'Hand'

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
        $nameTb.FontSize = 13.5
        $nameTb.TextWrapping = 'Wrap'
        $nameTb.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorPrimaryBrush')

        $descTb = New-Object System.Windows.Controls.TextBlock
        $descTb.Text = $wl.Desc
        $descTb.FontSize = 11.2
        $descTb.TextWrapping = 'Wrap'
        $descTb.Margin = [System.Windows.Thickness]::new(0, 4, 0, 0)
        $descTb.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')

        $info.Children.Add($nameTb) | Out-Null
        $info.Children.Add($descTb) | Out-Null
        [System.Windows.Controls.Grid]::SetColumn($info, 1)
        $dock.Children.Add($info) | Out-Null

        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.IsChecked = [bool]$wl.Default
        $cb.MinWidth = 0
        $cb.VerticalAlignment = 'Top'
        $cb.Margin = [System.Windows.Thickness]::new(6, 0, 0, 0)
        $cb.Tag = $wl
        [System.Windows.Controls.Grid]::SetColumn($cb, 2)
        $dock.Children.Add($cb) | Out-Null

        $card.Child = $dock
        $card.Tag = $cb
        $WorkloadCheckBoxes[$wl.Id] = $cb
        $WorkloadCardBorders[$wl.Id] = $card

        $card.Add_MouseLeftButtonUp({
            param($s, $e)
            if (Test-ClickInsideControlType -SourceObj $e.OriginalSource -TargetType ([System.Windows.Controls.CheckBox])) { return }
            $s.Tag.IsChecked = -not [bool]$s.Tag.IsChecked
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
$WorkloadsHost.Children.Add((New-SectionHeader -Title 'Local AI & GPU Tooling' -Subtitle 'Hardware-detected PyTorch, GPU SDKs, and local LLM runtimes (from src\Workloads\)')) | Out-Null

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
@('Auto', 'CUDA', 'ROCm', 'XPU', 'CPU') | ForEach-Object { $Script:AiBackendCombo.Items.Add($_) | Out-Null }
$Script:AiBackendCombo.SelectedIndex = 0

$lblRt = New-Object System.Windows.Controls.TextBlock
$lblRt.Text = 'Local AI Runtime:'
$lblRt.VerticalAlignment = 'Center'
$lblRt.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$lblRt.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')

$Script:AiRuntimeCombo = New-Object System.Windows.Controls.ComboBox
$Script:AiRuntimeCombo.Width = 120
$Script:AiRuntimeCombo.Margin = [System.Windows.Thickness]::new(0, 0, 18, 0)
@('None', 'Ollama', 'LlamaCpp', 'Foundry') | ForEach-Object { $Script:AiRuntimeCombo.Items.Add($_) | Out-Null }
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
    $card = New-Object System.Windows.Controls.Border
    $card.Width = 272
    $card.MinHeight = 98
    $card.Margin = [System.Windows.Thickness]::new(0, 0, 10, 10)
    $card.Padding = [System.Windows.Thickness]::new(12)
    $card.CornerRadius = [System.Windows.CornerRadius]::new(8)
    $card.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
    $card.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'CardStrokeColorDefaultBrush')
    $card.BorderThickness = [System.Windows.Thickness]::new(1.5)
    $card.Cursor = 'Hand'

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
    $nTb.FontSize = 13
    $nTb.TextWrapping = 'Wrap'
    $nTb.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorPrimaryBrush')

    $dTb = New-Object System.Windows.Controls.TextBlock
    $dTb.Text = $ai.Desc
    $dTb.FontSize = 11
    $dTb.TextWrapping = 'Wrap'
    $dTb.Margin = [System.Windows.Thickness]::new(0, 3, 0, 0)
    $dTb.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')

    $info.Children.Add($nTb) | Out-Null
    $info.Children.Add($dTb) | Out-Null
    [System.Windows.Controls.Grid]::SetColumn($info, 1)
    $dock.Children.Add($info) | Out-Null

    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.IsChecked = $false
    $cb.MinWidth = 0
    $cb.VerticalAlignment = 'Top'
    $cb.Margin = [System.Windows.Thickness]::new(6, 0, 0, 0)
    [System.Windows.Controls.Grid]::SetColumn($cb, 2)
    $dock.Children.Add($cb) | Out-Null

    $card.Child = $dock
    $card.Tag = $cb
    $CheckBoxes.AiScenarios[$ai.Id] = $cb
    $AiCardBorders[$ai.Id] = $card

    $card.Add_MouseLeftButtonUp({
        param($s, $e)
        if (Test-ClickInsideControlType -SourceObj $e.OriginalSource -TargetType ([System.Windows.Controls.CheckBox])) { return }
        $s.Tag.IsChecked = -not [bool]$s.Tag.IsChecked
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

foreach ($grp in @('Terminals & Shell', 'Git, Cloud & CLIs', 'Runtimes & SDKs', 'Editors & IDEs')) {
    $rows = @()
    foreach ($pkg in ($Catalog.Packages | Where-Object { $_.Group -eq $grp })) {
        $bText = if ($pkg['Large']) { 'WinGet - Large' } else { 'WinGet' }
        $bApp  = if ($pkg['Large']) { [Wpf.Ui.Controls.ControlAppearance]::Caution } else { [Wpf.Ui.Controls.ControlAppearance]::Info }
        $rows += New-ItemRow -Category 'Packages' -Id $pkg.Id -Title $pkg.Name -Description $pkg.Desc -BadgeText $bText -BadgeAppearance $bApp -Checked $pkg.Default
    }
    Add-SearchableSection -Title $grp -Subtitle '' -Rows $rows
}

$extraRows = @()
foreach ($ep in $Catalog.ExtraPackages) {
    $bText = if ($ep['Large']) { 'Extra - Large' } else { 'Extra' }
    $extraRows += New-ItemRow -Category 'ExtraPackages' -Id $ep.Id -Title $ep.Name -Description $ep.Desc -BadgeText $bText -BadgeAppearance ([Wpf.Ui.Controls.ControlAppearance]::Caution) -Checked $ep.Default
}
Add-SearchableSection -Title 'Community Extras (Not in Upstream)' -Subtitle 'Managed separately in steps\custom-extras.ps1' -Rows $extraRows

$vsRows = @()
foreach ($vs in $Catalog.VisualStudioComponents) {
    $vsRows += New-ItemRow -Category 'VisualStudioComponents' -Id $vs.Id -Title $vs.Name -Description $vs.Desc -BadgeText 'VS Installer' -BadgeAppearance ([Wpf.Ui.Controls.ControlAppearance]::Secondary) -Checked $vs.Default
}
Add-SearchableSection -Title 'Visual Studio Community Workloads & Components' -Subtitle 'Added via Visual Studio Installer to Visual Studio Community 2026' -Rows $vsRows

$extRows = @()
foreach ($ext in $Catalog.VSCodeExtensions) {
    $extRows += New-ItemRow -Category 'VSCodeExtensions' -Id $ext.Id -Title $ext.Name -Description $ext.Desc -BadgeText 'VS Code' -BadgeAppearance ([Wpf.Ui.Controls.ControlAppearance]::Info) -Checked $ext.Default
}
foreach ($de in $Catalog.DevExtras) {
    $extRows += New-ItemRow -Category 'DevExtras' -Id $de.Id -Title $de.Name -Description $de.Desc -BadgeText 'CLI' -BadgeAppearance ([Wpf.Ui.Controls.ControlAppearance]::Secondary) -Checked $de.Default
}
Add-SearchableSection -Title 'VS Code Extensions & Language Extras' -Subtitle '' -Rows $extRows

$NoSearchResultsText = New-Object System.Windows.Controls.TextBlock
$NoSearchResultsText.Text = 'No components match your search.'
$NoSearchResultsText.FontSize = 13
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
    $row = New-ItemRow -Category 'SystemTweaks' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeAppearance ([Wpf.Ui.Controls.ControlAppearance]::Info) -Checked $t.Default
    $WindowsSettingsHost.Children.Add($row.Border) | Out-Null
}

$WindowsSettingsHost.Children.Add((New-SectionHeader -Title 'File Explorer (HKCU)' -Subtitle 'Developer-friendly Windows 11 Explorer defaults')) | Out-Null
foreach ($t in $Catalog.ExplorerTweaks) {
    $row = New-ItemRow -Category 'ExplorerTweaks' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeAppearance ([Wpf.Ui.Controls.ControlAppearance]::Secondary) -Checked $t.Default
    $WindowsSettingsHost.Children.Add($row.Border) | Out-Null
}

$WindowsSettingsHost.Children.Add((New-SectionHeader -Title 'Community Extra Tweaks (Not in Upstream)' -Subtitle 'Managed separately in steps\custom-extras.ps1')) | Out-Null
foreach ($t in $Catalog.ExplorerExtras) {
    $row = New-ItemRow -Category 'ExplorerExtras' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText 'Extra' -BadgeAppearance ([Wpf.Ui.Controls.ControlAppearance]::Caution) -Checked $t.Default
    $WindowsSettingsHost.Children.Add($row.Border) | Out-Null
}

$WindowsSettingsHost.Children.Add((New-SectionHeader -Title 'Taskbar, Start, Search & Notifications')) | Out-Null
foreach ($t in $Catalog.TaskbarTweaks) {
    $app = if ($t.Scope -eq 'Policy') { [Wpf.Ui.Controls.ControlAppearance]::Caution } else { [Wpf.Ui.Controls.ControlAppearance]::Secondary }
    $row = New-ItemRow -Category 'TaskbarTweaks' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeAppearance $app -Checked $t.Default
    $WindowsSettingsHost.Children.Add($row.Border) | Out-Null
}
$ptRow = New-ItemRow -Category '' -Id '' -Title 'Disable PowerToys Always-on-Top notifications' -Description 'Sets HKCU\...\Notifications\Settings\Microsoft.PowerToysWin32\Enabled=0 (applies when PowerToys is selected)' -BadgeText 'HKCU' -BadgeAppearance ([Wpf.Ui.Controls.ControlAppearance]::Secondary) -Checked $true
$Script:PowerToysAotCheckBox = $ptRow.CheckBox
$WindowsSettingsHost.Children.Add($ptRow.Border) | Out-Null

$WindowsSettingsHost.Children.Add((New-SectionHeader -Title 'Microsoft Edge Policies (HKLM\Policies)' -Subtitle 'Note: Enabling Edge policies causes Edge to display "Managed by your organization"')) | Out-Null
foreach ($t in $Catalog.EdgeTweaks) {
    $row = New-ItemRow -Category 'EdgeTweaks' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeAppearance ([Wpf.Ui.Controls.ControlAppearance]::Caution) -Checked $t.Default
    $WindowsSettingsHost.Children.Add($row.Border) | Out-Null
}

# ---------------------------------------------------------------------------
# Tab 4: Terminal & WSL
# ---------------------------------------------------------------------------
$TerminalWslHost.Children.Add((New-SectionHeader -Title 'Personalization & Windows Terminal')) | Out-Null
foreach ($t in $Catalog.Terminal) {
    $row = New-ItemRow -Category 'Terminal' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeAppearance ([Wpf.Ui.Controls.ControlAppearance]::Secondary) -Checked $t.Default
    $TerminalWslHost.Children.Add($row.Border) | Out-Null
}
foreach ($t in $Catalog.Fonts) {
    $row = New-ItemRow -Category 'Fonts' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeAppearance ([Wpf.Ui.Controls.ControlAppearance]::Info) -Checked $t.Default
    $TerminalWslHost.Children.Add($row.Border) | Out-Null
}
foreach ($t in $Catalog.PowerShellProfile) {
    $row = New-ItemRow -Category 'PowerShellProfile' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeAppearance ([Wpf.Ui.Controls.ControlAppearance]::Info) -Checked $t.Default
    $TerminalWslHost.Children.Add($row.Border) | Out-Null
}

$TerminalWslHost.Children.Add((New-SectionHeader -Title 'GitHub Copilot & WinUI Extras')) | Out-Null
foreach ($t in $Catalog.Copilot) {
    $row = New-ItemRow -Category 'Copilot' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeAppearance ([Wpf.Ui.Controls.ControlAppearance]::Secondary) -Checked $t.Default
    $TerminalWslHost.Children.Add($row.Border) | Out-Null
}

$TerminalWslHost.Children.Add((New-SectionHeader -Title 'WSL + Ubuntu')) | Out-Null
foreach ($t in $Catalog.Wsl) {
    $row = New-ItemRow -Category 'Wsl' -Id $t.Id -Title $t.Name -Description $t.Desc -BadgeText $t.Scope -BadgeAppearance ([Wpf.Ui.Controls.ControlAppearance]::Info) -Checked $t.Default
    $TerminalWslHost.Children.Add($row.Border) | Out-Null
}

$TerminalWslHost.Children.Add((New-SectionHeader -Title 'WSL Comfort Shell (Optional)' -Subtitle 'Runs src\wsl-comfort\install.ps1 inside Ubuntu after WSL is ready')) | Out-Null
$wcRow = New-ItemRow -Category '' -Id '' -Title 'Enable WSL Comfort Shell' -Description 'Installs zsh/bash, Starship prompt, modern CLI tools, Homebrew, clipboard shims & themed Terminal profile' -BadgeText 'WSL' -BadgeAppearance ([Wpf.Ui.Controls.ControlAppearance]::Info) -Checked $false
$Script:WslComfortCheckBox = $wcRow.CheckBox
$TerminalWslHost.Children.Add($wcRow.Border) | Out-Null

$wcSubPanel = New-Object System.Windows.Controls.Border
$wcSubPanel.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
$wcSubPanel.SetResourceReference([System.Windows.Controls.Border]::BorderBrushProperty, 'CardStrokeColorDefaultBrush')
$wcSubPanel.BorderThickness = [System.Windows.Thickness]::new(1)
$wcSubPanel.CornerRadius = [System.Windows.CornerRadius]::new(6)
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
    $accentBrush  = Get-BrushResource 'AccentFillColorDefaultBrush' '#60CDFF'
    $defaultBorder = Get-BrushResource 'CardStrokeColorDefaultBrush' '#3A3A3A'
    $selectedBg   = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#2460CDFF'))

    foreach ($wl in $WorkloadCards) {
        $cb = $WorkloadCheckBoxes[$wl.Id]
        $bd = $WorkloadCardBorders[$wl.Id]
        if ([bool]$cb.IsChecked) {
            $bd.BorderBrush = $accentBrush
            $bd.Background  = $selectedBg
        } else {
            $bd.BorderBrush = $defaultBorder
            $bd.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
        }
    }

    foreach ($ai in $Catalog.AiScenarios) {
        $cb = $CheckBoxes.AiScenarios[$ai.Id]
        $bd = $AiCardBorders[$ai.Id]
        if ([bool]$cb.IsChecked) {
            $bd.BorderBrush = $accentBrush
            $bd.Background  = $selectedBg
        } else {
            $bd.BorderBrush = $defaultBorder
            $bd.SetResourceReference([System.Windows.Controls.Border]::BackgroundProperty, 'CardBackgroundFillColorDefaultBrush')
        }
    }
}

function Sync-WorkloadCardsFromComponents {
    $Script:SuppressSync = $true
    try {
        foreach ($wl in $WorkloadCards) {
            $allOn = $true
            $hasAny = $false
            foreach ($cat in @('Packages', 'ExtraPackages', 'VisualStudioComponents', 'VSCodeExtensions', 'DevExtras', 'SystemTweaks', 'Copilot', 'Wsl')) {
                if ($wl.ContainsKey($cat)) {
                    foreach ($id in $wl[$cat]) {
                        $hasAny = $true
                        if ($CheckBoxes[$cat].ContainsKey($id) -and -not [bool]$CheckBoxes[$cat][$id].IsChecked) {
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
                        $CheckBoxes[$cat][$id].IsChecked = $true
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
    # If WSL Comfort Shell is enabled manually in Tab 4, ensure WSL + Ubuntu are checked too.
    if ([bool]$Script:WslComfortCheckBox.IsChecked) {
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
        @($Catalog[$Cat] | Where-Object { [bool]$CheckBoxes[$Cat][$_.Id].IsChecked } | ForEach-Object { $_.Id })
    }

    $aiSelected = @()
    foreach ($ai in $Catalog.AiScenarios) {
        if ([bool]$CheckBoxes.AiScenarios[$ai.Id].IsChecked) {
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
    $Script:SuppressSync = $true
    try {
        foreach ($cat in $CheckBoxes.Keys) {
            if ($cat -eq 'AiScenarios') {
                $aiIds = @()
                $firstAi = $null
                if ($Obj.PSObject.Properties['AiScenarios'] -and $Obj.AiScenarios) {
                    foreach ($entry in @($Obj.AiScenarios)) {
                        if ($entry -and $entry.PSObject.Properties['Id'] -and $entry.Id) {
                            $aiIds += [string]$entry.Id
                            if (-not $firstAi) { $firstAi = $entry }
                        }
                    }
                }
                foreach ($k in $CheckBoxes.AiScenarios.Keys) {
                    $CheckBoxes.AiScenarios[$k].IsChecked = ($aiIds -contains $k)
                }
                # Restore AI backend/runtime/triton options from imported config
                $Script:AiBackendCombo.SelectedItem = if ($firstAi -and $firstAi.PSObject.Properties['Backend'] -and $Script:AiBackendCombo.Items.Contains([string]$firstAi.Backend)) { [string]$firstAi.Backend } else { 'Auto' }
                $Script:AiRuntimeCombo.SelectedItem = if ($firstAi -and $firstAi.PSObject.Properties['Runtime'] -and $Script:AiRuntimeCombo.Items.Contains([string]$firstAi.Runtime)) { [string]$firstAi.Runtime } else { 'None' }
                $Script:AiTritonCheck.IsChecked     = if ($firstAi -and $firstAi.PSObject.Properties['RequireTriton']) { [bool]$firstAi.RequireTriton } else { $false }
                continue
            }
            $vals = @()
            if ($Obj.PSObject.Properties[$cat] -and $Obj.$cat) { $vals = @($Obj.$cat) }
            foreach ($k in $CheckBoxes[$cat].Keys) {
                $CheckBoxes[$cat][$k].IsChecked = ($vals -contains $k)
            }
        }

        $Script:PowerToysAotCheckBox.IsChecked = if ($Obj.PSObject.Properties['PowerToysAotOff']) { [bool]$Obj.PowerToysAotOff } else { $true }
        $Script:WslComfortCheckBox.IsChecked   = if ($Obj.PSObject.Properties['EnableWslComfort']) { [bool]$Obj.EnableWslComfort } else { $false }

        # Restore WSL Comfort Shell sub-options
        $wco = if ($Obj.PSObject.Properties['WslComfortOptions'] -and $Obj.WslComfortOptions) { $Obj.WslComfortOptions } else { $null }
        $Script:WslComfortShellCombo.SelectedItem = if ($wco -and $wco.PSObject.Properties['Shell'] -and $Script:WslComfortShellCombo.Items.Contains([string]$wco.Shell)) { [string]$wco.Shell } else { 'zsh' }
        $Script:WslComfortSubChecks['Prompt'].IsChecked   = if ($wco -and $wco.PSObject.Properties['NoPrompt']) { -not [bool]$wco.NoPrompt } elseif ($wco -and $wco.PSObject.Properties['NoStarship']) { -not [bool]$wco.NoStarship } else { $true }
        $Script:WslComfortSubChecks['Tools'].IsChecked    = if ($wco -and $wco.PSObject.Properties['NoTools']) { -not [bool]$wco.NoTools } elseif ($wco -and $wco.PSObject.Properties['NoCliTools']) { -not [bool]$wco.NoCliTools } else { $true }
        $Script:WslComfortSubChecks['Homebrew'].IsChecked = if ($wco -and $wco.PSObject.Properties['NoBrew']) { -not [bool]$wco.NoBrew } else { $true }
        $Script:WslComfortSubChecks['Shims'].IsChecked    = if ($wco -and $wco.PSObject.Properties['NoShims']) { -not [bool]$wco.NoShims } else { $true }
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
                    'Microsoft Full'         { if ($item.ContainsKey('MsFull')) { [bool]$item.MsFull } else { $false } }
                    'Microsoft Standard'     { if ($item.ContainsKey('MsStd'))  { [bool]$item.MsStd }  else { $false } }
                    'Windows Tweaks Only'    {
                        if ($cat -in @('SystemTweaks', 'ExplorerTweaks', 'ExplorerExtras', 'TaskbarTweaks')) { [bool]$item.Default }
                        elseif ($cat -eq 'Terminal' -and $item.Id -eq 'DarkTheme') { $true }
                        else { $false }
                    }
                    default { $false }
                }
                $CheckBoxes[$cat][$item.Id].IsChecked = $val
            }
        }
        $Script:PowerToysAotCheckBox.IsChecked = ($PresetName -in @('Curated Full (Default)', 'Microsoft Full', 'Microsoft Standard'))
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

    $StatPackages.Text = [string]$pkgCount
    $StatTweaks.Text   = [string]$twkCount
    $StatTermWsl.Text  = [string]$termCount
    $StatAi.Text       = [string]$aiCount

    $NoticesHost.Children.Clear()
    if ($isUninstall) {
        $NoticesHost.Children.Add((New-FluentInfoBar -Message 'Uninstall mode removes selected tools and resets selected settings. Selecting WSL permanently deletes Ubuntu data.' -Severity ([Wpf.Ui.Controls.InfoBarSeverity]::Error))) | Out-Null
        $InstallBtn.Content = 'Uninstall'
        $InstallBtn.Appearance = [Wpf.Ui.Controls.ControlAppearance]::Danger
    } else {
        $InstallBtn.Content = 'Install'
        $InstallBtn.Appearance = [Wpf.Ui.Controls.ControlAppearance]::Primary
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
        $hdr.FontSize = 11.5
        $hdr.Margin = [System.Windows.Thickness]::new(0, 6, 0, 2)
        $hdr.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'AccentTextFillColorPrimaryBrush')
        $SummaryListHost.Children.Add($hdr) | Out-Null

        $body = New-Object System.Windows.Controls.TextBlock
        $body.Text = ($sec.Items -join ', ')
        $body.FontSize = 11
        $body.TextWrapping = 'Wrap'
        $body.SetResourceReference([System.Windows.Controls.TextBlock]::ForegroundProperty, 'TextFillColorSecondaryBrush')
        $SummaryListHost.Children.Add($body) | Out-Null
    }

    if ($isUninstall) {
        $removablePkgs = @($sel.Packages | Where-Object { $_ -notin @('Terminal', 'VCRedist') })
        $actionableCount = $removablePkgs.Count + $sel.ExtraPackages.Count + $twkCount +
            $sel.Terminal.Count + $sel.PowerShellProfile.Count + $sel.Copilot.Count + $sel.Wsl.Count
        $InstallBtn.IsEnabled = ($actionableCount -gt 0)
        $FooterStatus.Text = "$actionableCount uninstallable/resettable items selected (dev-config.ps1 -Workload custom -Action Uninstall)."
    } else {
        $total = $pkgCount + $twkCount + $termCount + $aiCount
        $InstallBtn.IsEnabled = ($total -gt 0)
        $FooterStatus.Text = "$total items selected. Ready to apply via dev-config.ps1 -Workload custom."
    }
}

# Wire events
$PresetCombo.Add_SelectionChanged({
    if ($Script:SuppressPresetEvent) { return }
    if ($PresetCombo.SelectedItem) {
        Apply-Preset -PresetName ([string]$PresetCombo.SelectedItem.Content)
    }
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
            [System.Windows.MessageBox]::Show("Could not load JSON config:`n$($_.Exception.Message)", 'windevui.conf', 'OK', 'Error') | Out-Null
        }
    }
})

$LogsBtn.Add_Click({
    $latestLog = Sync-DevConfigLogsToArchive
    $logsDir = Get-PersistentLogsDir
    if ($latestLog -and (Test-Path -LiteralPath $latestLog -PathType Leaf)) {
        Start-Process -FilePath 'notepad.exe' -ArgumentList (Format-ProcessArgument $latestLog)
        $FooterStatus.Text = "Opened log: $latestLog (archived in $logsDir)"
    } else {
        Start-Process -FilePath 'explorer.exe' -ArgumentList (Format-ProcessArgument $logsDir)
        $FooterStatus.Text = "No run logs yet. Logs will be saved in $logsDir"
    }
})

$CancelBtn.Add_Click({ $Window.Close() })

$InstallBtn.Add_Click({
    $sel = Get-CurrentSelectionObject
    $runAction = if ([bool]$ModeUninstallRadio.IsChecked) { 'Uninstall' } else { 'Full' }

    if ($runAction -eq 'Uninstall') {
        $confirm = [System.Windows.MessageBox]::Show(
            "You are about to uninstall selected tools and reset selected Windows settings.`nIf WSL + Ubuntu is selected, Ubuntu and all its files will be permanently deleted.`n`nContinue?",
            'Confirm Uninstall - windevui.conf',
            'YesNo',
            'Warning'
        )
        if ($confirm -ne [System.Windows.MessageBoxResult]::Yes) { return }
    }

    Write-Utf8NoBom -Path $DefaultSelectionPath -Content ($sel | ConvertTo-Json -Depth 6)
    Invoke-DevConfigCustomRun -SelectionPath $DefaultSelectionPath -RunAction $runAction
    $Window.Close()
})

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
