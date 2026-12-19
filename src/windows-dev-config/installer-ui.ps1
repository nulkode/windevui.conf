<#
.SYNOPSIS
  windevui.conf -- Visual Studio Installer-style WinUI 3 Fluent GUI for Windows Developer Config.

.DESCRIPTION
  Zero-dependency WPF installer UI styled with Windows 11 Fluent Design (native .NET 9+ Fluent
  theme when running on PowerShell 7.5+, plus DWM dark title bar / Mica backdrop and Fluent XAML
  fallback styling). Covers 100% of microsoft/WindowsDeveloperConfig granularly without modifying
  upstream scripts.

  Saves selections to windevui-selection.json and invokes dev-config.ps1 -Workload custom -AllowUnsigned.
#>

[CmdletBinding()]
param(
    [string] $ConfigFile,
    [ValidateSet('Full', 'Uninstall')] [string] $Action = 'Full',
    [switch] $Silent
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$ScriptDir = $PSScriptRoot
$DevConfigScript = Join-Path $ScriptDir 'dev-config.ps1'
$DefaultSelectionPath = Join-Path $ScriptDir 'windevui-selection.json'

if (-not (Test-Path -LiteralPath $DevConfigScript)) {
    throw "dev-config.ps1 not found next to installer-ui.ps1 ($DevConfigScript)."
}

function Invoke-DevConfigCustomRun {
    param(
        [Parameter(Mandatory)] [string] $SelectionPath,
        [ValidateSet('Full', 'Uninstall')] [string] $RunAction = 'Full'
    )
    if ($SelectionPath -ne $DefaultSelectionPath) {
        Copy-Item -LiteralPath $SelectionPath -Destination $DefaultSelectionPath -Force
    }
    $pwshCmd = Get-Command 'pwsh.exe' -ErrorAction SilentlyContinue
    $shellExe = if ($pwshCmd) { $pwshCmd.Source } else { Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' }
    $argList = @(
        '-NoProfile'
        '-ExecutionPolicy', 'Bypass'
        '-File', $DevConfigScript
        '-Workload', 'custom'
        '-Action', $RunAction
        '-AllowUnsigned'
    )
    Start-Process -FilePath $shellExe -ArgumentList $argList -WorkingDirectory $ScriptDir
}

if ($Silent) {
    $cfg = if ($ConfigFile) { $ConfigFile } else { $DefaultSelectionPath }
    if (-not (Test-Path -LiteralPath $cfg)) {
        throw "Config file not found: $cfg"
    }
    Invoke-DevConfigCustomRun -SelectionPath $cfg -RunAction $Action
    exit 0
}

# WPF requires an STA thread; relaunch in STA if needed.
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA) {
    $selfExe = (Get-Process -Id $PID).Path
    $relaunchArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath)
    if ($ConfigFile) { $relaunchArgs += @('-ConfigFile', $ConfigFile) }
    if ($Action) { $relaunchArgs += @('-Action', $Action) }
    Start-Process -FilePath $selfExe -ArgumentList $relaunchArgs
    exit 0
}

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms

# Native Windows 11 DWM dark title bar, Mica backdrop, and rounded corners.
if (-not ('WinDevUiDwm' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class WinDevUiDwm
{
    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    public static void ApplyWin11FluentChrome(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) return;
        int dark = 1;
        DwmSetWindowAttribute(hwnd, 20, ref dark, sizeof(int)); // DWMWA_USE_IMMERSIVE_DARK_MODE
        int corners = 2;
        DwmSetWindowAttribute(hwnd, 33, ref corners, sizeof(int)); // DWMWA_WINDOW_CORNER_PREFERENCE (Round)
        int mica = 2;
        DwmSetWindowAttribute(hwnd, 38, ref mica, sizeof(int)); // DWMWA_SYSTEMBACKDROP_TYPE (MainWindow / Mica)
    }
}
'@
}

# ---------------------------------------------------------------------------
# Catalog metadata (100% coverage of microsoft/WindowsDeveloperConfig + extras)
# ---------------------------------------------------------------------------

$Catalog = @{
    Packages = @(
        # Core & Terminals
        @{ Id = 'Terminal';            Name = 'Windows Terminal';            Group = 'Terminals & Shell';  Desc = 'Microsoft.WindowsTerminal -- Modern tabbed terminal';                    Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'IntelligentTerminal'; Name = 'Intelligent Terminal';        Group = 'Terminals & Shell';  Desc = 'Microsoft.IntelligentTerminal -- Experimental AI-integrated terminal';   Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'PowerShell';          Name = 'PowerShell 7';                Group = 'Terminals & Shell';  Desc = 'Microsoft.PowerShell -- Cross-platform PowerShell 7';                    Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'Coreutils';           Name = 'Coreutils for Windows';       Group = 'Terminals & Shell';  Desc = 'Microsoft.Coreutils -- Native UNIX commands (ls, grep, cat, find...)';   Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'OhMyPosh';            Name = 'Oh My Posh';                  Group = 'Terminals & Shell';  Desc = 'JanDeDobbeleer.OhMyPosh -- Prompt theme engine';                         Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'PowerToys';           Name = 'Microsoft PowerToys';         Group = 'Terminals & Shell';  Desc = 'Microsoft.PowerToys -- FancyZones, Command Palette, Color Picker...';    Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'VCRedist';            Name = 'Visual C++ Redistributable';  Group = 'Terminals & Shell';  Desc = 'Microsoft.VCRedist.2015+ (x64/ARM64) -- Native C/C++ runtime';           Default = $true;  MsFull = $true;  MsStd = $true }

        # Git, Cloud & CLIs
        @{ Id = 'Git';                 Name = 'Git';                         Group = 'Git, Cloud & CLIs';  Desc = 'Git.Git -- Distributed version control';                                 Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'GitHubCLI';           Name = 'GitHub CLI (gh)';             Group = 'Git, Cloud & CLIs';  Desc = 'GitHub.cli -- Official GitHub command-line tool';                        Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'AzureCLI';            Name = 'Azure CLI (az)';              Group = 'Git, Cloud & CLIs';  Desc = 'Microsoft.AzureCLI -- Manage Azure resources from CLI';                  Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'GitHubCopilot';       Name = 'GitHub Copilot CLI';          Group = 'Git, Cloud & CLIs';  Desc = 'GitHub.Copilot -- GitHub Copilot in the terminal';                       Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'winappCli';           Name = 'Windows App CLI (winapp)';    Group = 'Git, Cloud & CLIs';  Desc = 'Microsoft.WinAppCli -- Build & package WinUI / MSIX apps from CLI';      Default = $false; MsFull = $true;  MsStd = $true }

        # Editors & IDEs
        @{ Id = 'VSCode';              Name = 'Visual Studio Code';          Group = 'Editors & IDEs';     Desc = 'Microsoft.VisualStudioCode -- Lightweight extensible code editor';       Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'VisualStudioCommunity'; Name = 'Visual Studio Community 2026'; Group = 'Editors & IDEs';  Desc = 'Microsoft.VisualStudio.Community -- Full IDE + VS Installer (multi-GB)'; Default = $false; MsFull = $false; MsStd = $false; Large = $true }
        @{ Id = 'SSMS';                Name = 'SQL Server Management Studio 22'; Group = 'Editors & IDEs'; Desc = 'Microsoft.SQLServerManagementStudio.22 -- SQL Server GUI IDE';           Default = $false; MsFull = $false; MsStd = $false; Large = $true }

        # Runtimes & Package Managers
        @{ Id = 'Python';              Name = 'Python 3.14 (pymanager)';     Group = 'Runtimes & SDKs';    Desc = 'Python.PythonInstallManager + Python 3.14 runtime on PATH';              Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'UV';                  Name = 'uv (Python package manager)'; Group = 'Runtimes & SDKs';    Desc = 'astral-sh.uv -- Ultra-fast Rust Python package & venv manager';          Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'nvmForNode';          Name = 'nvm for Windows';             Group = 'Runtimes & SDKs';    Desc = 'CoreyButler.NVMforWindows -- Manage multiple Node.js versions';          Default = $true;  MsFull = $true;  MsStd = $true }
        @{ Id = 'NodeJS';              Name = 'Node.js LTS';                 Group = 'Runtimes & SDKs';    Desc = 'OpenJS.NodeJS.LTS -- Standalone Node.js LTS runtime';                    Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'DotnetSdk';           Name = '.NET SDK 10';                 Group = 'Runtimes & SDKs';    Desc = 'Microsoft.DotNet.SDK.10 -- C#, F#, ASP.NET & WinUI SDK';                 Default = $false; MsFull = $true;  MsStd = $true }
        @{ Id = 'Go';                  Name = 'Go';                          Group = 'Runtimes & SDKs';    Desc = 'GoLang.Go -- Go programming language toolchain';                         Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'Rustup';              Name = 'Rustup';                      Group = 'Runtimes & SDKs';    Desc = 'Rustlang.Rustup -- Rust toolchain installer (rustc, cargo)';             Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'Java';                Name = 'OpenJDK 25 LTS (Microsoft)';  Group = 'Runtimes & SDKs';    Desc = 'Microsoft.OpenJDK.25 -- Java 25 LTS JDK';                                Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'Php';                 Name = 'PHP 8.5';                     Group = 'Runtimes & SDKs';    Desc = 'PHP.PHP.8.5 -- PHP runtime & CLI';                                       Default = $false; MsFull = $false; MsStd = $false }
        @{ Id = 'SQLServerDeveloper';  Name = 'SQL Server 2025 Developer';   Group = 'Runtimes & SDKs';    Desc = 'Microsoft.SQLServer.2025.Developer -- Local SQL Server engine';          Default = $false; MsFull = $false; MsStd = $false; Large = $true }
        @{ Id = 'Sqlcmd';              Name = 'sqlcmd';                      Group = 'Runtimes & SDKs';    Desc = 'Microsoft.Sqlcmd -- SQL Server command-line utility';                    Default = $false; MsFull = $false; MsStd = $false }
    )

    ExtraPackages = @(
        @{ Id = 'Bun';                    Name = 'Bun';                               Group = 'Runtimes & SDKs'; Desc = 'Oven-sh.Bun -- Fast all-in-one JavaScript/TypeScript runtime & bundler'; Default = $true;  MsFull = $false; MsStd = $false }
        @{ Id = 'VisualStudioBuildTools'; Name = 'Visual Studio Installer & Build Tools'; Group = 'Editors & IDEs'; Desc = 'Microsoft.VisualStudio.2022.BuildTools -- Lightweight VS Installer without full IDE'; Default = $false; MsFull = $false; MsStd = $false; Large = $true }
    )

    VisualStudioComponents = @(
        @{ Id = 'Microsoft.VisualStudio.Workload.ManagedDesktop';            Name = 'VS Workload: .NET Desktop Development';          Desc = 'WinForms, WPF & .NET desktop tooling in Visual Studio'; Default = $false }
        @{ Id = 'Microsoft.VisualStudio.Workload.Universal';                 Name = 'VS Workload: WinUI / Windows App Development';   Desc = 'Universal / WinUI 3 application development workload';  Default = $false }
        @{ Id = 'Microsoft.VisualStudio.Component.WindowsAppSdkSupport.CSharp'; Name = 'VS Component: Windows App SDK (C#)';          Desc = 'C# templates & tooling for WinUI 3';                    Default = $false }
        @{ Id = 'Microsoft.VisualStudio.Workload.NativeDesktop';             Name = 'VS Workload: Desktop development with C++';      Desc = 'C++ desktop workload (needed by Rust MSVC linker)';     Default = $false }
        @{ Id = 'MSVC_ARCH_AUTO';                                            Name = 'VS Component: MSVC Build Tools (x64/ARM64)';     Desc = 'Architecture-matched MSVC C++ compiler & linker';       Default = $false }
        @{ Id = 'Microsoft.VisualStudio.Component.Windows11SDK.26100';       Name = 'VS Component: Windows 11 SDK (26100)';           Desc = 'Windows 11 native headers & libraries';                 Default = $false }
    )

    VSCodeExtensions = @(
        @{ Id = 'ms-vscode.powershell';                 Name = 'VS Code: PowerShell';            Desc = 'Official PowerShell language support & debugging';      Default = $false }
        @{ Id = 'pspester.pester-test';                 Name = 'VS Code: Pester Tests';          Desc = 'Pester test runner integration for PowerShell';         Default = $false }
        @{ Id = 'ms-mssql.sql-database-projects-vscode'; Name = 'VS Code: SQL Database Projects'; Desc = 'SQL Server Database Projects extension';               Default = $false }
    )

    DevExtras = @(
        @{ Id = 'TypeScriptCompiler'; Name = 'Global TypeScript Compiler (tsc)'; Desc = 'Installs typescript globally via npm';                         Default = $false }
        @{ Id = 'RustToolchain';      Name = 'Rust Stable Toolchain';            Desc = 'Runs rustup default stable after installing rustup';           Default = $false }
        @{ Id = 'PSScriptAnalyzer';   Name = 'PSScriptAnalyzer Settings';        Desc = 'Configures PowerShell script analyzer defaults in VS Code';    Default = $false }
    )

    SystemTweaks = @(
        @{ Id = 'LongPaths';     Name = 'Enable Win32 Long Paths';       Scope = 'HKLM'; Desc = 'Removes the 260-character file path limit (LongPathsEnabled=1)';         Default = $true;  MsFull = $true; MsStd = $true }
        @{ Id = 'Sudo';          Name = 'Enable Sudo (Inline Mode)';     Scope = 'HKLM'; Desc = 'Run elevated commands inline inside the same terminal (Enabled=3)';       Default = $true;  MsFull = $true; MsStd = $false }
        @{ Id = 'DeveloperMode'; Name = 'Enable Developer Mode';         Scope = 'HKLM'; Desc = 'Unprivileged symlinks, app sideloading & dev features';                   Default = $true;  MsFull = $true; MsStd = $false }
        @{ Id = 'RemoteDesktop'; Name = 'Enable Remote Desktop (RDP)';   Scope = 'HKLM'; Desc = 'Sets fDenyTSConnections=0 (firewall rule stays unchanged)';               Default = $false; MsFull = $true; MsStd = $false }
    )

    ExplorerTweaks = @(
        @{ Id = 'ShowFileExtensions'; Name = 'Show file extensions';                     Scope = 'HKCU'; Desc = 'Always show known file extensions (HideFileExt=0)';               Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'ShowHiddenFiles';    Name = 'Show hidden files and folders';            Scope = 'HKCU'; Desc = 'Display hidden items in File Explorer (Hidden=1)';                Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'FullPathTitlebar';   Name = 'Show full path in title bar';              Scope = 'HKCU'; Desc = 'Display full directory path in Explorer title bar';               Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'OpenThisPC';         Name = 'Open File Explorer to This PC';            Scope = 'HKCU'; Desc = 'Launch Explorer to This PC instead of Home (LaunchTo=1)';         Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'FrequentFolders';    Name = 'Hide frequent folders in Quick Access';    Scope = 'HKCU'; Desc = 'Sets ShowFrequent=0';                                             Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'FrequentFiles';      Name = 'Hide recent files in Quick Access';        Scope = 'HKCU'; Desc = 'Sets ShowRecent=0';                                               Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'RecommendedFiles';   Name = 'Hide cloud / recommended files';           Scope = 'HKCU'; Desc = 'Sets ShowCloudFilesInQuickAccess=0';                              Default = $true; MsFull = $true; MsStd = $false }
        @{ Id = 'TipsOff';            Name = 'Disable OneDrive / sync provider tips';    Scope = 'HKCU'; Desc = 'Sets ShowSyncProviderNotifications=0';                            Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'DetailsContainer';   Name = 'Configure Explorer Details pane';          Scope = 'HKCU'; Desc = 'Sets DetailsContainer binary state';                              Default = $true; MsFull = $true; MsStd = $true }
    )

    ExplorerExtras = @(
        @{ Id = 'ClassicContextMenu'; Name = 'Classic Windows 10 right-click menu';      Scope = 'HKCU'; Desc = 'Restores full context menu without clicking "Show more options"'; Default = $true; MsFull = $false; MsStd = $false }
    )

    TaskbarTweaks = @(
        @{ Id = 'EndTask';                   Name = '"End Task" on taskbar right-click';  Scope = 'HKCU';   Desc = 'Adds quick End Task option to taskbar context menu';                  Default = $true;  MsFull = $true; MsStd = $true }
        @{ Id = 'StartRecommendations';      Name = 'Disable Start menu recommendations'; Scope = 'HKCU';   Desc = 'Turns off promoted/Iris recommendations in Start';                    Default = $true;  MsFull = $true; MsStd = $true }
        @{ Id = 'StartAccountNotifications'; Name = 'Disable Start account notifications';Scope = 'HKCU';   Desc = 'Hides Microsoft account badges/nag prompts in Start';                 Default = $true;  MsFull = $true; MsStd = $true }
        @{ Id = 'BluetoothOff';              Name = 'Hide Bluetooth tray icon';           Scope = 'HKCU';   Desc = 'Removes Bluetooth icon from the notification area';                   Default = $true;  MsFull = $true; MsStd = $false }
        @{ Id = 'WebSearchOff';              Name = 'Disable web search in Start/Search'; Scope = 'Policy'; Desc = 'Stops Bing web results in Windows Search box';                        Default = $true;  MsFull = $true; MsStd = $false }
        @{ Id = 'SearchHighlightOff';        Name = 'Disable Search highlights';          Scope = 'HKCU';   Desc = 'Turns off daily illustrations/highlights in the search box';          Default = $true;  MsFull = $true; MsStd = $false }
        @{ Id = 'WidgetServiceOff';          Name = 'Disable Windows Widgets';            Scope = 'Policy'; Desc = 'Turns off Widgets / News & Interests via OS policy';                  Default = $true;  MsFull = $true; MsStd = $false }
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
        @{ Id = 'DarkTheme';         Name = 'Enable Dark Mode (Apps & System)';            Scope = 'HKCU'; Desc = 'Sets AppsUseLightTheme=0 and SystemUsesLightTheme=0';      Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'Ps7DefaultProfile'; Name = 'Set PowerShell 7 as default Terminal profile'; Scope = 'JSON'; Desc = 'Updates Windows Terminal settings.json (backs up .bak)';  Default = $true; MsFull = $true; MsStd = $true }
    )

    PowerShellProfile = @(
        @{ Id = 'OhMyPoshProfile'; Name = 'Configure Oh My Posh + UTF-8 in $PROFILE'; Scope = 'PS7'; Desc = 'Initializes Oh My Posh in Terminal/non-elevated PS7 sessions + UTF-8 I/O'; Default = $true; MsFull = $true; MsStd = $true }
    )

    Copilot = @(
        @{ Id = 'GitHubCopilotProfile'; Name = 'Add GitHub Copilot profile to Windows Terminal'; Scope = 'JSON'; Desc = 'Creates a Windows Terminal fragment launching Copilot CLI';    Default = $false; MsFull = $true; MsStd = $true }
        @{ Id = 'WinUITemplates';       Name = 'Install WinUI dotnet-new templates';             Scope = 'CLI';  Desc = 'Installs Microsoft.WindowsAppSDK.WinUI.CSharp.Templates';      Default = $false; MsFull = $true; MsStd = $false }
        @{ Id = 'WinSkillsMarketplace'; Name = 'Register win-dev-skills Copilot marketplace';    Scope = 'CLI';  Desc = 'Adds microsoft/win-dev-skills to GitHub Copilot CLI';          Default = $false; MsFull = $true; MsStd = $true }
        @{ Id = 'WinUIPlugin';          Name = 'Install WinUI Copilot plugin';                   Scope = 'CLI';  Desc = 'Installs winui@win-dev-skills plugin in Copilot CLI';          Default = $false; MsFull = $true; MsStd = $true }
    )

    Wsl = @(
        @{ Id = 'WslComponents'; Name = 'Install WSL platform components'; Scope = 'HKLM'; Desc = 'Enables VirtualMachinePlatform & WSL features (may require 1 reboot)'; Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'WslUbuntu';     Name = 'Install Ubuntu distribution';     Scope = 'WSL';  Desc = 'Installs default Ubuntu distro without launching OOBE';                 Default = $true; MsFull = $true; MsStd = $true }
        @{ Id = 'WslFirstRun';   Name = 'Suppress WSL first-run welcome';  Scope = 'HKCU'; Desc = 'Sets HKCU\...\Lxss\OOBEComplete=1';                                     Default = $true; MsFull = $true; MsStd = $true }
    )

    AiScenarios = @(
        @{ Id = 'local-ai';  Name = 'Local AI (Auto GPU + PyTorch)'; Group = 'Local AI & GPU'; Desc = 'Detects GPU, installs matching PyTorch + Triton + optional runtime'; Accent = '#C084FC'; Logo = 'LocalAI' }
        @{ Id = 'pytorch';   Name = 'PyTorch (Standalone Venv)';     Group = 'Local AI & GPU'; Desc = 'Contained PyTorch for CUDA, ROCm, Intel XPU, or CPU';               Accent = '#EE4C2C'; Logo = 'PyTorch' }
        @{ Id = 'cuda';      Name = 'NVIDIA CUDA Toolkit';           Group = 'Local AI & GPU'; Desc = 'CUDA Toolkit + MSVC with compiled GPU kernel smoke test';           Accent = '#76B900'; Logo = 'Cuda' }
        @{ Id = 'rocm';      Name = 'AMD ROCm / HIP SDK';            Group = 'Local AI & GPU'; Desc = 'AMD ROCm Core SDK + hipcc for supported AMD GPUs';                  Accent = '#ED1C24'; Logo = 'Rocm' }
        @{ Id = 'intel-ai';  Name = 'Intel AI (OpenVINO)';           Group = 'Local AI & GPU'; Desc = 'Intel OpenVINO for CPU/GPU/NPU inference';                          Accent = '#0071C5'; Logo = 'IntelAI' }
        @{ Id = 'ollama';    Name = 'Ollama';                        Group = 'Local AI & GPU'; Desc = 'Local LLM runtime + qwen3:0.6b verification model';                 Accent = '#E5E7EB'; Logo = 'Ollama' }
        @{ Id = 'llama.cpp'; Name = 'llama.cpp';                     Group = 'Local AI & GPU'; Desc = 'Hardware-matched llama.cpp (CUDA/ROCm/Vulkan/SYCL/CPU)';            Accent = '#F59E0B'; Logo = 'LlamaCpp' }
        @{ Id = 'foundry';   Name = 'Foundry Local (Windows ML)';    Group = 'Local AI & GPU'; Desc = 'Microsoft Foundry Local runtime (Windows 11 24H2+)';                Accent = '#38BDF8'; Logo = 'Foundry' }
    )
}

# Workload cards (Visual Studio Installer style)
$WorkloadCards = @(
    # Core Workstation
    @{
        Id = 'wl_base'; Group = 'Core Workstation'; Name = 'Base Dev Essentials'; Accent = '#60CDFF'; Logo = 'BaseDev'
        Desc = 'Windows Terminal, PowerShell 7, Git, GitHub CLI, VS Code, Coreutils, Oh My Posh & PowerToys.'
        Default = $true
        Packages = @('Terminal', 'PowerShell', 'Git', 'GitHubCLI', 'VSCode', 'Coreutils', 'OhMyPosh', 'PowerToys', 'VCRedist')
    }
    @{
        Id = 'wl_wsl'; Group = 'Core Workstation'; Name = 'WSL + Ubuntu'; Accent = '#E95420'; Logo = 'Ubuntu'
        Desc = 'Windows Subsystem for Linux platform, Ubuntu distro, and automatic reboot/resume.'
        Default = $true
        Wsl = @('WslComponents', 'WslUbuntu', 'WslFirstRun')
    }
    @{
        Id = 'wl_wsl_comfort'; Group = 'Core Workstation'; Name = 'WSL Comfort Shell'; Accent = '#2DD4BF'; Logo = 'ComfortShell'
        Desc = 'Polished Ubuntu shell: zsh/bash, Starship prompt, fzf/rg/fd/bat/eza/zoxide, Homebrew & Terminal theme.'
        Default = $false
        EnableWslComfort = $true
        Wsl = @('WslComponents', 'WslUbuntu', 'WslFirstRun')
    }

    # Languages & Runtimes
    @{
        Id = 'wl_js_bun'; Group = 'Languages & Runtimes'; Name = 'JavaScript / TypeScript + Bun'; Accent = '#F59E0B'; Logo = 'BunJS'
        Desc = 'Bun runtime & bundler + nvm for Windows (Node.js LTS & global tsc also available individually).'
        Default = $true
        Packages = @('nvmForNode')
        ExtraPackages = @('Bun')
    }
    @{
        Id = 'wl_python'; Group = 'Languages & Runtimes'; Name = 'Python 3.14 + uv'; Accent = '#3776AB'; Logo = 'Python'
        Desc = 'Python Install Manager, Python 3.14 runtime on PATH, VC++ Redistributable, and uv.'
        Default = $true
        Packages = @('Python', 'UV', 'VCRedist')
    }
    @{
        Id = 'wl_dotnet'; Group = 'Languages & Runtimes'; Name = '.NET 10'; Accent = '#7C3AED'; Logo = 'DotNet'
        Desc = 'Cross-platform .NET 10 SDK with Developer Mode enabled.'
        Default = $false
        Packages = @('DotnetSdk')
        SystemTweaks = @('DeveloperMode')
    }
    @{
        Id = 'wl_go'; Group = 'Languages & Runtimes'; Name = 'Go'; Accent = '#00ADD8'; Logo = 'Go'
        Desc = 'Official Go compiler, standard library, and CLI toolchain.'
        Default = $false
        Packages = @('Go')
    }
    @{
        Id = 'wl_rust'; Group = 'Languages & Runtimes'; Name = 'Rust (MSVC)'; Accent = '#EA580C'; Logo = 'Rust'
        Desc = 'Rustup, stable toolchain, and Visual Studio Community C++ / MSVC linker + Windows 11 SDK.'
        Default = $false
        Packages = @('Rustup', 'VisualStudioCommunity')
        VisualStudioComponents = @('Microsoft.VisualStudio.Workload.NativeDesktop', 'MSVC_ARCH_AUTO', 'Microsoft.VisualStudio.Component.Windows11SDK.26100')
        DevExtras = @('RustToolchain')
    }
    @{
        Id = 'wl_java'; Group = 'Languages & Runtimes'; Name = 'Java (OpenJDK 25 LTS)'; Accent = '#E11D48'; Logo = 'Java'
        Desc = 'Microsoft Build of OpenJDK 25 LTS.'
        Default = $false
        Packages = @('Java')
    }
    @{
        Id = 'wl_php'; Group = 'Languages & Runtimes'; Name = 'PHP 8.5'; Accent = '#818CF8'; Logo = 'Php'
        Desc = 'PHP 8.5 runtime & CLI plus Visual C++ Redistributable.'
        Default = $false
        Packages = @('Php', 'VCRedist')
    }
    @{
        Id = 'wl_powershell'; Group = 'Languages & Runtimes'; Name = 'PowerShell Development'; Accent = '#3B82F6'; Logo = 'PowerShell'
        Desc = 'PowerShell 7, VS Code, PowerShell & Pester extensions, and PSScriptAnalyzer settings.'
        Default = $false
        Packages = @('PowerShell', 'VSCode')
        VSCodeExtensions = @('ms-vscode.powershell', 'pspester.pester-test')
        DevExtras = @('PSScriptAnalyzer')
    }
    @{
        Id = 'wl_sql'; Group = 'Languages & Runtimes'; Name = 'SQL Developer'; Accent = '#DC2626'; Logo = 'Sql'
        Desc = 'SQL Server 2025 Developer, sqlcmd, SSMS 22, VS Code, and SQL Database Projects extension.'
        Default = $false
        Packages = @('SQLServerDeveloper', 'Sqlcmd', 'SSMS', 'VSCode')
        VSCodeExtensions = @('ms-mssql.sql-database-projects-vscode')
    }

    # Windows Desktop & Visual Studio
    @{
        Id = 'wl_winui'; Group = 'Windows Desktop & Visual Studio'; Name = 'WinUI 3 Desktop'; Accent = '#0078D4'; Logo = 'WinUI'
        Desc = 'Developer Mode, .NET 10, WinAppCLI, Visual Studio Community 2026 (WinUI) & dotnet templates.'
        Default = $false
        Packages = @('DotnetSdk', 'winappCli', 'VisualStudioCommunity')
        VisualStudioComponents = @('Microsoft.VisualStudio.Workload.ManagedDesktop', 'Microsoft.VisualStudio.Workload.Universal', 'Microsoft.VisualStudio.Component.WindowsAppSdkSupport.CSharp')
        SystemTweaks = @('DeveloperMode')
        Copilot = @('WinUITemplates')
    }
    @{
        Id = 'wl_winforms'; Group = 'Windows Desktop & Visual Studio'; Name = 'WinForms Desktop'; Accent = '#0EA5E9'; Logo = 'WinForms'
        Desc = 'Developer Mode, .NET 10, and Visual Studio Community 2026 with .NET desktop workload.'
        Default = $false
        Packages = @('DotnetSdk', 'VisualStudioCommunity')
        VisualStudioComponents = @('Microsoft.VisualStudio.Workload.ManagedDesktop')
        SystemTweaks = @('DeveloperMode')
    }
    @{
        Id = 'wl_winappcli'; Group = 'Windows Desktop & Visual Studio'; Name = 'WinAppCLI (No VS)'; Accent = '#38BDF8'; Logo = 'WinAppCLI'
        Desc = 'Lightweight Windows app CLI + .NET 10 + Developer Mode without Visual Studio.'
        Default = $false
        Packages = @('DotnetSdk', 'winappCli')
        SystemTweaks = @('DeveloperMode')
    }
    @{
        Id = 'wl_vs_installer'; Group = 'Windows Desktop & Visual Studio'; Name = 'Visual Studio Installer & Build Tools'; Accent = '#A78BFA'; Logo = 'VisualStudio'
        Desc = 'Installs the standalone Visual Studio Installer & Build Tools without the full IDE.'
        Default = $false
        ExtraPackages = @('VisualStudioBuildTools')
    }
)

# ---------------------------------------------------------------------------
# Crisp inline XAML vector logos (no external files, DPI-independent)
# ---------------------------------------------------------------------------
function New-VectorLogoElement {
    param(
        [Parameter(Mandatory)] [string] $LogoKey,
        [string] $Accent = '#60CDFF'
    )

    $badgeXaml = switch ($LogoKey) {
        'BaseDev' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Path Data="M3,5 C3,3.9 3.9,3 5,3 L19,3 C20.1,3 21,3.9 21,5 L21,19 C21,20.1 20.1,21 19,21 L5,21 C3.9,21 3,20.1 3,19 Z" Stroke="#60CDFF" StrokeThickness="1.8" Fill="Transparent"/>' +
            '<Path Data="M7,9 L10.5,12 L7,15" Stroke="#60CDFF" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>' +
            '<Path Data="M12.5,15 L17,15" Stroke="#FFFFFF" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>' +
            '</Canvas></Viewbox>'
        }
        'Ubuntu' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Ellipse Canvas.Left="5" Canvas.Top="5" Width="14" Height="14" Stroke="#E95420" StrokeThickness="2.2"/>' +
            '<Ellipse Canvas.Left="10" Canvas.Top="1.5" Width="4" Height="4" Fill="#E95420"/>' +
            '<Ellipse Canvas.Left="2.5" Canvas.Top="14.5" Width="4" Height="4" Fill="#E95420"/>' +
            '<Ellipse Canvas.Left="17.5" Canvas.Top="14.5" Width="4" Height="4" Fill="#E95420"/>' +
            '</Canvas></Viewbox>'
        }
        'ComfortShell' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Path Data="M12,2 L14.5,9.5 L22,12 L14.5,14.5 L12,22 L9.5,14.5 L2,12 L9.5,9.5 Z" Fill="#2DD4BF"/>' +
            '</Canvas></Viewbox>'
        }
        'BunJS' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Ellipse Canvas.Left="2" Canvas.Top="4" Width="20" Height="16" Fill="#FBF0DF" Stroke="#F59E0B" StrokeThickness="1.5"/>' +
            '<Ellipse Canvas.Left="7.5" Canvas.Top="10" Width="2.5" Height="2.5" Fill="#1F2937"/>' +
            '<Ellipse Canvas.Left="14" Canvas.Top="10" Width="2.5" Height="2.5" Fill="#1F2937"/>' +
            '<Path Data="M10.5,13.5 Q12,15 13.5,13.5" Stroke="#F472B6" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>' +
            '</Canvas></Viewbox>'
        }
        'Python' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Path Data="M11.8,2 C7.5,2 7.8,3.9 7.8,3.9 L7.8,6.5 L12,6.5 L12,7.3 L6.2,7.3 C6.2,7.3 3,6.9 3,11.6 C3,16.3 5.8,16 5.8,16 L7.4,16 L7.4,13.8 C7.4,13.8 7.3,11 10.2,11 L14.2,11 C14.2,11 16.5,11 16.5,8.7 L16.5,4.4 C16.5,4.4 16.8,2 11.8,2 Z" Fill="#3776AB"/>' +
            '<Path Data="M12.2,22 C16.5,22 16.2,20.1 16.2,20.1 L16.2,17.5 L12,17.5 L12,16.7 L17.8,16.7 C17.8,16.7 21,17.1 21,12.4 C21,7.7 18.2,8 18.2,8 L16.6,8 L16.6,10.2 C16.6,10.2 16.7,13 13.8,13 L9.8,13 C9.8,13 7.5,13 7.5,15.3 L7.5,19.6 C7.5,19.6 7.2,22 12.2,22 Z" Fill="#FFD43B"/>' +
            '</Canvas></Viewbox>'
        }
        'DotNet' {
            '<TextBlock Text=".NET" FontFamily="Segoe UI Variable Display, Segoe UI" FontWeight="Bold" FontSize="11" Foreground="#C4B5FD" VerticalAlignment="Center" HorizontalAlignment="Center"/>'
        }
        'Go' {
            '<TextBlock Text="GO" FontFamily="Segoe UI Variable Display, Segoe UI" FontWeight="Bold" FontSize="13" Foreground="#00ADD8" VerticalAlignment="Center" HorizontalAlignment="Center"/>'
        }
        'Rust' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Ellipse Canvas.Left="5" Canvas.Top="5" Width="14" Height="14" Stroke="#F97316" StrokeThickness="2.4"/>' +
            '<Path Data="M12,1 L12,4 M12,20 L12,23 M1,12 L4,12 M20,12 L23,12 M4.2,4.2 L6.4,6.4 M17.6,17.6 L19.8,19.8 M19.8,4.2 L17.6,6.4 M6.4,17.6 L4.2,19.8" Stroke="#F97316" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>' +
            '<TextBlock Canvas.Left="8.5" Canvas.Top="5.5" Text="R" FontWeight="Bold" FontSize="10" Foreground="#FFFFFF"/>' +
            '</Canvas></Viewbox>'
        }
        'Java' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Path Data="M5,10 L17,10 L16,17 C15.8,18.7 14.3,20 12.5,20 L9.5,20 C7.7,20 6.2,18.7 6,17 Z" Stroke="#FB7185" StrokeThickness="1.8" Fill="Transparent"/>' +
            '<Path Data="M17,11.5 L19,11.5 C20.1,11.5 21,12.4 21,13.5 C21,14.6 20.1,15.5 19,15.5 L16.4,15.5" Stroke="#FB7185" StrokeThickness="1.8" Fill="Transparent"/>' +
            '<Path Data="M9,7 Q10,5 9,3 M13,7 Q14,5 13,3" Stroke="#F59E0B" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>' +
            '</Canvas></Viewbox>'
        }
        'Php' {
            '<TextBlock Text="php" FontFamily="Segoe UI Variable Display, Segoe UI" FontWeight="Bold" FontSize="12" Foreground="#A5B4FC" VerticalAlignment="Center" HorizontalAlignment="Center"/>'
        }
        'PowerShell' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Path Data="M5,4 L21,4 L19,20 L3,20 Z" Fill="#2563EB"/>' +
            '<Path Data="M8,9 L12.5,12 L8,15 M13.5,15 L17,15" Stroke="#FFFFFF" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>' +
            '</Canvas></Viewbox>'
        }
        'Sql' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Ellipse Canvas.Left="4" Canvas.Top="3" Width="16" Height="5" Stroke="#F87171" StrokeThickness="1.8"/>' +
            '<Path Data="M4,5.5 L4,18.5 C4,20 7.6,21 12,21 C16.4,21 20,20 20,18.5 L20,5.5" Stroke="#F87171" StrokeThickness="1.8" Fill="Transparent"/>' +
            '<Path Data="M4,12 C4,13.5 7.6,14.5 12,14.5 C16.4,14.5 20,13.5 20,12" Stroke="#F87171" StrokeThickness="1.6" Fill="Transparent"/>' +
            '</Canvas></Viewbox>'
        }
        'WinUI' {
            '<Viewbox Width="20" Height="20"><Canvas Width="24" Height="24">' +
            '<Rectangle Canvas.Left="2" Canvas.Top="2" Width="9" Height="9" RadiusX="1.5" RadiusY="1.5" Fill="#60CDFF"/>' +
            '<Rectangle Canvas.Left="13" Canvas.Top="2" Width="9" Height="9" RadiusX="1.5" RadiusY="1.5" Fill="#38BDF8"/>' +
            '<Rectangle Canvas.Left="2" Canvas.Top="13" Width="9" Height="9" RadiusX="1.5" RadiusY="1.5" Fill="#0EA5E9"/>' +
            '<Rectangle Canvas.Left="13" Canvas.Top="13" Width="9" Height="9" RadiusX="1.5" RadiusY="1.5" Fill="#0284C7"/>' +
            '</Canvas></Viewbox>'
        }
        'WinForms' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Rectangle Canvas.Left="3" Canvas.Top="4" Width="18" Height="16" RadiusX="2" RadiusY="2" Stroke="#38BDF8" StrokeThickness="1.8"/>' +
            '<Line X1="3" Y1="9" X2="21" Y2="9" Stroke="#38BDF8" StrokeThickness="1.6"/>' +
            '<Rectangle Canvas.Left="6" Canvas.Top="12" Width="5" Height="5" RadiusX="1" RadiusY="1" Fill="#38BDF8"/>' +
            '<Line X1="13" Y1="13.5" X2="18" Y2="13.5" Stroke="#94A3B8" StrokeThickness="1.6"/>' +
            '<Line X1="13" Y1="16" X2="17" Y2="16" Stroke="#94A3B8" StrokeThickness="1.6"/>' +
            '</Canvas></Viewbox>'
        }
        'WinAppCLI' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Rectangle Canvas.Left="2" Canvas.Top="3" Width="8" Height="8" RadiusX="1" RadiusY="1" Fill="#38BDF8"/>' +
            '<Rectangle Canvas.Left="12" Canvas.Top="3" Width="8" Height="8" RadiusX="1" RadiusY="1" Fill="#0284C7"/>' +
            '<Path Data="M4,15 L8,18 L4,21 M10,21 L18,21" Stroke="#FFFFFF" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>' +
            '</Canvas></Viewbox>'
        }
        'VisualStudio' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Path Data="M17,2 L22,4.5 L22,19.5 L17,22 L8.5,14.5 L4,18 L2,16.5 L2,7.5 L4,6 L8.5,9.5 Z" Stroke="#A78BFA" StrokeThickness="1.8" Fill="#4C1D95" StrokeLineJoin="Round"/>' +
            '<Path Data="M17,7.5 L11.5,12 L17,16.5 Z" Fill="#202020"/>' +
            '</Canvas></Viewbox>'
        }
        'PyTorch' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Path Data="M16.5,7.5 C19.5,10.5 19.5,15.5 16.5,18.5 C13.5,21.5 8.5,21.5 5.5,18.5 C2.5,15.5 2.5,10.5 5.5,7.5 L11,2" Stroke="#EE4C2C" StrokeThickness="2.2" Fill="Transparent" StrokeStartLineCap="Round"/>' +
            '<Ellipse Canvas.Left="13.2" Canvas.Top="4.2" Width="3" Height="3" Fill="#EE4C2C"/>' +
            '</Canvas></Viewbox>'
        }
        'Cuda' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Rectangle Canvas.Left="6" Canvas.Top="6" Width="12" Height="12" RadiusX="2" RadiusY="2" Stroke="#76B900" StrokeThickness="2"/>' +
            '<Path Data="M9,2 L9,6 M15,2 L15,6 M9,18 L9,22 M15,18 L15,22 M2,9 L6,9 M2,15 L6,15 M18,9 L22,9 M18,15 L22,15" Stroke="#76B900" StrokeThickness="1.8" StrokeStartLineCap="Round"/>' +
            '<Rectangle Canvas.Left="9.5" Canvas.Top="9.5" Width="5" Height="5" Fill="#76B900"/>' +
            '</Canvas></Viewbox>'
        }
        'Rocm' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Path Data="M4,4 L20,4 L20,20 L15,15 L15,9 L9,9 Z" Fill="#ED1C24"/>' +
            '<Path Data="M4,13 L9,13 L9,15 L11,15 L11,20 L4,20 Z" Fill="#EF4444"/>' +
            '</Canvas></Viewbox>'
        }
        'IntelAI' {
            '<TextBlock Text="AI" FontFamily="Segoe UI Variable Display, Segoe UI" FontWeight="Bold" FontSize="13" Foreground="#38BDF8" VerticalAlignment="Center" HorizontalAlignment="Center"/>'
        }
        'Ollama' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Ellipse Canvas.Left="4" Canvas.Top="6" Width="16" Height="14" Stroke="#E5E7EB" StrokeThickness="1.8"/>' +
            '<Path Data="M8,7 L7,2 L10.5,6 M16,7 L17,2 L13.5,6" Stroke="#E5E7EB" StrokeThickness="1.8" StrokeLineJoin="Round"/>' +
            '<Ellipse Canvas.Left="8.5" Canvas.Top="11.5" Width="2" Height="2" Fill="#E5E7EB"/>' +
            '<Ellipse Canvas.Left="13.5" Canvas.Top="11.5" Width="2" Height="2" Fill="#E5E7EB"/>' +
            '</Canvas></Viewbox>'
        }
        'LlamaCpp' {
            '<TextBlock Text="GGUF" FontFamily="Segoe UI Variable Display, Segoe UI" FontWeight="Bold" FontSize="9" Foreground="#F59E0B" VerticalAlignment="Center" HorizontalAlignment="Center"/>'
        }
        'Foundry' {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Path Data="M12,2 L21,7 L21,17 L12,22 L3,17 L3,7 Z" Stroke="#38BDF8" StrokeThickness="1.8" Fill="Transparent" StrokeLineJoin="Round"/>' +
            '<Path Data="M12,22 L12,12 M12,12 L21,7 M12,12 L3,7" Stroke="#38BDF8" StrokeThickness="1.6"/>' +
            '</Canvas></Viewbox>'
        }
        default {
            '<Viewbox Width="22" Height="22"><Canvas Width="24" Height="24">' +
            '<Path Data="M12,2 L14.5,9 L21.5,11.5 L14.5,14 L12,21 L9.5,14 L2.5,11.5 L9.5,9 Z" Fill="#C084FC"/>' +
            '</Canvas></Viewbox>'
        }
    }

    $wrapperXaml = @"
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Width="38" Height="38" CornerRadius="8" Background="#1F242B" BorderBrush="$Accent" BorderThickness="1" VerticalAlignment="Top">
    $badgeXaml
</Border>
"@
    return [System.Windows.Markup.XamlReader]::Parse($wrapperXaml)
}

# ---------------------------------------------------------------------------
# Main Window XAML (WinUI 3 Fluent Dark styling, zero external dependencies)
# ---------------------------------------------------------------------------
[xml]$MainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="windevui.conf — Windows Developer Config Installer"
        Width="1220" Height="800" MinWidth="980" MinHeight="640"
        WindowStartupLocation="CenterScreen"
        Background="#202020" Foreground="#FFFFFF"
        FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13">
    <Window.Resources>
        <SolidColorBrush x:Key="BgBase" Color="#202020"/>
        <SolidColorBrush x:Key="BgCard" Color="#2B2B2B"/>
        <SolidColorBrush x:Key="BgCardHover" Color="#323232"/>
        <SolidColorBrush x:Key="BgPanel" Color="#252525"/>
        <SolidColorBrush x:Key="BorderSubtle" Color="#3A3A3A"/>
        <SolidColorBrush x:Key="AccentBrush" Color="#60CDFF"/>
        <SolidColorBrush x:Key="AccentHover" Color="#7DD8FF"/>
        <SolidColorBrush x:Key="DangerBrush" Color="#E85D5D"/>
        <SolidColorBrush x:Key="TextSecondary" Color="#A6A6A6"/>

        <Style TargetType="Button" x:Key="FluentSecondaryBtn">
            <Setter Property="Background" Value="#323232"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="BorderBrush" Value="#454545"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="14,7"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="5" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#3D3D3D"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#282828"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="Button" x:Key="FluentPrimaryBtn">
            <Setter Property="Background" Value="#60CDFF"/>
            <Setter Property="Foreground" Value="#0A0A0A"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="22,8"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="5" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#7DD8FF"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#48B8EC"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="TabControl">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="BorderThickness" Value="0"/>
        </Style>

        <Style TargetType="TabItem">
            <Setter Property="Foreground" Value="#A6A6A6"/>
            <Setter Property="FontSize" Value="13.5"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="14,9"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TabItem">
                        <Grid Margin="0,0,4,0">
                            <Border x:Name="Bd" Background="Transparent" CornerRadius="5" Padding="{TemplateBinding Padding}">
                                <ContentPresenter ContentSource="Header" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                            </Border>
                            <Border x:Name="Indicator" Height="3" CornerRadius="1.5" Background="#60CDFF"
                                    VerticalAlignment="Bottom" Margin="12,0" Visibility="Collapsed"/>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#2D2D2D"/>
                                <Setter Property="Foreground" Value="#FFFFFF"/>
                            </Trigger>
                            <Trigger Property="IsSelected" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#2D2D2D"/>
                                <Setter TargetName="Indicator" Property="Visibility" Value="Visible"/>
                                <Setter Property="Foreground" Value="#FFFFFF"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="CheckBox" x:Key="FluentCheckBox">
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="#1F1F1F"
                                    BorderBrush="#666666" BorderThickness="1.4" VerticalAlignment="Top" Margin="0,2,10,0">
                                <Path x:Name="CheckMark" Data="M3.5,8.5 L7,12 L14,4.5" Stroke="#0A0A0A"
                                      StrokeThickness="2.1" StrokeStartLineCap="Round" StrokeEndLineCap="Round"
                                      StrokeLineJoin="Round" Visibility="Collapsed"/>
                            </Border>
                            <ContentPresenter VerticalAlignment="Center"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Box" Property="BorderBrush" Value="#60CDFF"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="Box" Property="Background" Value="#60CDFF"/>
                                <Setter TargetName="Box" Property="BorderBrush" Value="#60CDFF"/>
                                <Setter TargetName="CheckMark" Property="Visibility" Value="Visible"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="TextBox" x:Key="FluentTextBox">
            <Setter Property="Background" Value="#2B2B2B"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="CaretBrush" Value="#60CDFF"/>
            <Setter Property="BorderBrush" Value="#454545"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="10,7"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TextBox">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="5">
                            <ScrollViewer x:Name="PART_ContentHost" Margin="2"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsKeyboardFocused" Value="True">
                                <Setter TargetName="Bd" Property="BorderBrush" Value="#60CDFF"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="ComboBox" x:Key="FluentComboBox">
            <Setter Property="Background" Value="#323232"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="BorderBrush" Value="#454545"/>
            <Setter Property="Padding" Value="10,6"/>
        </Style>
    </Window.Resources>

    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Header Bar -->
        <Border Grid.Row="0" Background="#1C1C1C" BorderBrush="#323232" BorderThickness="0,0,0,1" Padding="20,14">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <Border Width="38" Height="38" CornerRadius="8" Background="#1E293B" BorderBrush="#60CDFF" BorderThickness="1" Margin="0,0,14,0">
                        <Viewbox Width="20" Height="20">
                            <Canvas Width="24" Height="24">
                                <Rectangle Canvas.Left="2" Canvas.Top="2" Width="9" Height="9" RadiusX="1.5" RadiusY="1.5" Fill="#60CDFF"/>
                                <Rectangle Canvas.Left="13" Canvas.Top="2" Width="9" Height="9" RadiusX="1.5" RadiusY="1.5" Fill="#38BDF8"/>
                                <Rectangle Canvas.Left="2" Canvas.Top="13" Width="9" Height="9" RadiusX="1.5" RadiusY="1.5" Fill="#0EA5E9"/>
                                <Rectangle Canvas.Left="13" Canvas.Top="13" Width="9" Height="9" RadiusX="1.5" RadiusY="1.5" Fill="#0284C7"/>
                            </Canvas>
                        </Viewbox>
                    </Border>
                    <StackPanel VerticalAlignment="Center">
                        <TextBlock Text="windevui.conf" FontFamily="Segoe UI Variable Display, Segoe UI" FontSize="20" FontWeight="SemiBold" Foreground="#FFFFFF"/>
                        <TextBlock Text="Visual Studio Installer-style configurator for Microsoft Windows Developer Config" FontSize="12" Foreground="#A6A6A6"/>
                    </StackPanel>
                </StackPanel>

                <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                    <TextBlock Text="Preset:" VerticalAlignment="Center" Foreground="#A6A6A6" Margin="0,0,8,0"/>
                    <ComboBox x:Name="PresetCombo" Width="195" Margin="0,0,10,0" VerticalContentAlignment="Center"
                              Background="#2B2B2B" Foreground="#0A0A0A" FontWeight="SemiBold">
                        <ComboBoxItem Content="Curated Full (Default)" IsSelected="True"/>
                        <ComboBoxItem Content="Microsoft Full"/>
                        <ComboBoxItem Content="Microsoft Standard"/>
                        <ComboBoxItem Content="Windows Tweaks Only"/>
                        <ComboBoxItem Content="Clear All"/>
                    </ComboBox>
                    <Button x:Name="ImportBtn" Content="Import JSON" Style="{StaticResource FluentSecondaryBtn}" Margin="0,0,8,0"/>
                    <Button x:Name="ExportBtn" Content="Export JSON" Style="{StaticResource FluentSecondaryBtn}"/>
                </StackPanel>
            </Grid>
        </Border>

        <!-- Main Body: Tabs on Left + Summary Panel on Right -->
        <Grid Grid.Row="1">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="320"/>
            </Grid.ColumnDefinitions>

            <!-- Left Tabs -->
            <TabControl x:Name="MainTabs" Grid.Column="0" Margin="16,12,12,12">
                <TabItem Header="Workloads">
                    <ScrollViewer VerticalScrollBarVisibility="Auto" Padding="4,10,12,12">
                        <StackPanel x:Name="WorkloadsHost"/>
                    </ScrollViewer>
                </TabItem>

                <TabItem Header="Individual Components">
                    <Grid Margin="4,10,8,8">
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                        </Grid.RowDefinitions>
                        <Grid Grid.Row="0" Margin="0,0,0,10">
                            <TextBox x:Name="ComponentSearchBox" Style="{StaticResource FluentTextBox}" ToolTip="Filter packages, extensions, or VS workloads"/>
                            <TextBlock x:Name="SearchPlaceholder" Text="Search components (e.g. Bun, Python, Visual Studio, Rust, SQL)..."
                                       Foreground="#7A7A7A" Margin="12,8,0,0" IsHitTestVisible="False"/>
                        </Grid>
                        <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Padding="0,0,8,8">
                            <StackPanel x:Name="ComponentsHost"/>
                        </ScrollViewer>
                    </Grid>
                </TabItem>

                <TabItem Header="Windows Settings">
                    <ScrollViewer VerticalScrollBarVisibility="Auto" Padding="4,10,12,12">
                        <StackPanel x:Name="WindowsSettingsHost"/>
                    </ScrollViewer>
                </TabItem>

                <TabItem Header="Terminal &amp; WSL">
                    <ScrollViewer VerticalScrollBarVisibility="Auto" Padding="4,10,12,12">
                        <StackPanel x:Name="TerminalWslHost"/>
                    </ScrollViewer>
                </TabItem>
            </TabControl>

            <!-- Right Summary Panel -->
            <Border Grid.Column="1" Background="#252525" BorderBrush="#323232" BorderThickness="1,0,0,0" Padding="18,16">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <StackPanel Grid.Row="0">
                        <TextBlock Text="Installation Summary" FontFamily="Segoe UI Variable Display, Segoe UI" FontSize="16" FontWeight="SemiBold" Margin="0,0,0,10"/>
                        <Border Background="#2D2D2D" CornerRadius="6" BorderBrush="#3B3B3B" BorderThickness="1" Padding="12,10" Margin="0,0,0,10">
                            <Grid>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="*"/>
                                </Grid.ColumnDefinitions>
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                </Grid.RowDefinitions>
                                <StackPanel Grid.Row="0" Grid.Column="0" Margin="0,0,0,6">
                                    <TextBlock x:Name="StatPackages" Text="0" FontSize="18" FontWeight="Bold" Foreground="#60CDFF"/>
                                    <TextBlock Text="Packages &amp; SDKs" FontSize="11" Foreground="#A6A6A6"/>
                                </StackPanel>
                                <StackPanel Grid.Row="0" Grid.Column="1" Margin="0,0,0,6">
                                    <TextBlock x:Name="StatTweaks" Text="0" FontSize="18" FontWeight="Bold" Foreground="#4ADE80"/>
                                    <TextBlock Text="Windows Tweaks" FontSize="11" Foreground="#A6A6A6"/>
                                </StackPanel>
                                <StackPanel Grid.Row="1" Grid.Column="0">
                                    <TextBlock x:Name="StatTermWsl" Text="0" FontSize="18" FontWeight="Bold" Foreground="#FBBF24"/>
                                    <TextBlock Text="Terminal &amp; WSL" FontSize="11" Foreground="#A6A6A6"/>
                                </StackPanel>
                                <StackPanel Grid.Row="1" Grid.Column="1">
                                    <TextBlock x:Name="StatAi" Text="0" FontSize="18" FontWeight="Bold" Foreground="#C084FC"/>
                                    <TextBlock Text="AI Workloads" FontSize="11" Foreground="#A6A6A6"/>
                                </StackPanel>
                            </Grid>
                        </Border>
                    </StackPanel>

                    <!-- Dynamic Notices -->
                    <StackPanel x:Name="NoticesHost" Grid.Row="1" Margin="0,0,0,8"/>

                    <!-- Selected Items Tree -->
                    <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto">
                        <StackPanel x:Name="SummaryListHost"/>
                    </ScrollViewer>

                    <!-- Action Mode -->
                    <Border Grid.Row="3" Background="#2B2B2B" CornerRadius="6" BorderBrush="#3A3A3A" BorderThickness="1" Padding="10" Margin="0,10,0,0">
                        <StackPanel>
                            <TextBlock Text="Action Mode" FontSize="11.5" FontWeight="SemiBold" Foreground="#A6A6A6" Margin="0,0,0,6"/>
                            <StackPanel Orientation="Horizontal">
                                <RadioButton x:Name="ModeInstallRadio" Content="Install / Modify" Foreground="#FFFFFF" IsChecked="True" Margin="0,0,16,0" Cursor="Hand"/>
                                <RadioButton x:Name="ModeUninstallRadio" Content="Uninstall / Reset" Foreground="#FCA5A5" Cursor="Hand"/>
                            </StackPanel>
                        </StackPanel>
                    </Border>
                </Grid>
            </Border>
        </Grid>

        <!-- Bottom Action Bar -->
        <Border Grid.Row="2" Background="#1C1C1C" BorderBrush="#323232" BorderThickness="0,1,0,0" Padding="20,12">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <TextBlock x:Name="FooterStatus" Text="Ready -- zero upstream files modified. Selection will be saved to windevui-selection.json."
                           VerticalAlignment="Center" Foreground="#A6A6A6" FontSize="12"/>
                <StackPanel Grid.Column="1" Orientation="Horizontal">
                    <Button x:Name="CancelBtn" Content="Cancel" Style="{StaticResource FluentSecondaryBtn}" Margin="0,0,10,0"/>
                    <Button x:Name="InstallBtn" Content="Install" Style="{StaticResource FluentPrimaryBtn}" MinWidth="130"/>
                </StackPanel>
            </Grid>
        </Border>
    </Grid>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader $MainXaml
$Window = [System.Windows.Markup.XamlReader]::Load($reader)

# Apply native .NET 9+ WPF Fluent Dark theme when available (zero dependencies).
try {
    $themeProp = $Window.GetType().GetProperty('ThemeMode')
    if ($themeProp) {
        $darkMode = [System.Windows.ThemeMode]::Dark
        $themeProp.SetValue($Window, $darkMode, $null)
    }
} catch {}

$Window.Add_SourceInitialized({
    $helper = New-Object System.Windows.Interop.WindowInteropHelper $Window
    [WinDevUiDwm]::ApplyWin11FluentChrome($helper.Handle)
})

# Grab named controls
$PresetCombo         = $Window.FindName('PresetCombo')
$ImportBtn           = $Window.FindName('ImportBtn')
$ExportBtn           = $Window.FindName('ExportBtn')
$WorkloadsHost       = $Window.FindName('WorkloadsHost')
$ComponentsHost      = $Window.FindName('ComponentsHost')
$ComponentSearchBox  = $Window.FindName('ComponentSearchBox')
$SearchPlaceholder   = $Window.FindName('SearchPlaceholder')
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
$CancelBtn           = $Window.FindName('CancelBtn')
$InstallBtn          = $Window.FindName('InstallBtn')

$FluentCheckStyle = $Window.Resources['FluentCheckBox']

# Registries of checkboxes by category:Key -> CheckBox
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
$WorkloadCheckBoxes = @{}
$WorkloadCardBorders = @{}
$SearchableRows = @()

$Script:PowerToysAotCheckBox = $null
$Script:WslComfortCheckBox = $null
$Script:WslComfortShellCombo = $null
$Script:WslComfortSubChecks = @{}
$Script:AiBackendCombo = $null
$Script:AiRuntimeCombo = $null
$Script:AiTritonCheck = $null
$Script:SuppressSync = $false

function New-SectionHeader {
    param([string] $Title, [string] $Subtitle = '')
    $sp = New-Object System.Windows.Controls.StackPanel
    $sp.Margin = [System.Windows.Thickness]::new(0, 12, 0, 8)
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = $Title
    $tb.FontSize = 15
    $tb.FontWeight = 'SemiBold'
    $tb.Foreground = [System.Windows.Media.Brushes]::White
    $sp.Children.Add($tb) | Out-Null
    if ($Subtitle) {
        $sub = New-Object System.Windows.Controls.TextBlock
        $sub.Text = $Subtitle
        $sub.FontSize = 11.5
        $sub.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#9E9E9E')))
        $sp.Children.Add($sub) | Out-Null
    }
    return $sp
}

function New-ItemRow {
    param(
        [string] $Category,
        [string] $Id,
        [string] $Title,
        [string] $Description,
        [string] $Badge = '',
        [bool] $Checked = $false
    )
    $border = New-Object System.Windows.Controls.Border
    $border.Background = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#2B2B2B')))
    $border.BorderBrush = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#383838')))
    $border.BorderThickness = [System.Windows.Thickness]::new(1)
    $border.CornerRadius = [System.Windows.CornerRadius]::new(6)
    $border.Padding = [System.Windows.Thickness]::new(12, 9, 12, 9)
    $border.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)

    $grid = New-Object System.Windows.Controls.Grid
    $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
    $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = [System.Windows.GridLength]::Auto
    $grid.ColumnDefinitions.Add($c1)
    $grid.ColumnDefinitions.Add($c2)

    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Style = $FluentCheckStyle
    $cb.IsChecked = $Checked

    $textStack = New-Object System.Windows.Controls.StackPanel
    $t1 = New-Object System.Windows.Controls.TextBlock
    $t1.Text = $Title
    $t1.FontWeight = 'SemiBold'
    $t1.Foreground = [System.Windows.Media.Brushes]::White
    $t2 = New-Object System.Windows.Controls.TextBlock
    $t2.Text = $Description
    $t2.FontSize = 11.5
    $t2.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#A6A6A6')))
    $t2.TextWrapping = 'Wrap'
    $textStack.Children.Add($t1) | Out-Null
    $textStack.Children.Add($t2) | Out-Null
    $cb.Content = $textStack

    [System.Windows.Controls.Grid]::SetColumn($cb, 0)
    $grid.Children.Add($cb) | Out-Null

    if ($Badge) {
        $pill = New-Object System.Windows.Controls.Border
        $pill.Background = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#1E293B')))
        $pill.BorderBrush = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#334155')))
        $pill.BorderThickness = [System.Windows.Thickness]::new(1)
        $pill.CornerRadius = [System.Windows.CornerRadius]::new(4)
        $pill.Padding = [System.Windows.Thickness]::new(7, 2, 7, 2)
        $pill.VerticalAlignment = 'Center'
        $pill.Margin = [System.Windows.Thickness]::new(10, 0, 0, 0)
        $pt = New-Object System.Windows.Controls.TextBlock
        $pt.Text = $Badge
        $pt.FontSize = 10.5
        $pt.FontWeight = 'SemiBold'
        $pt.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#93C5FD')))
        $pill.Child = $pt
        [System.Windows.Controls.Grid]::SetColumn($pill, 1)
        $grid.Children.Add($pill) | Out-Null
    }

    $border.Child = $grid

    if ($Category -and $Id) {
        $CheckBoxes[$Category][$Id] = $cb
    }

    $cb.Add_Checked({ Update-SummaryPanel })
    $cb.Add_Unchecked({ Update-SummaryPanel })

    return [pscustomobject]@{
        Border   = $border
        CheckBox = $cb
        Search   = "$Title $Description $Id $Badge".ToLowerInvariant()
    }
}

# ---------------------------------------------------------------------------
# Build Tab 1: Workloads (Visual Studio Installer-style cards with logos)
# ---------------------------------------------------------------------------
$workloadGroups = @('Core Workstation', 'Languages & Runtimes', 'Windows Desktop & Visual Studio')
foreach ($grp in $workloadGroups) {
    $WorkloadsHost.Children.Add((New-SectionHeader -Title $grp)) | Out-Null
    $wrap = New-Object System.Windows.Controls.WrapPanel
    $wrap.Orientation = 'Horizontal'

    foreach ($wl in ($WorkloadCards | Where-Object { $_.Group -eq $grp })) {
        $card = New-Object System.Windows.Controls.Border
        $card.Width = 266
        $card.MinHeight = 112
        $card.Margin = [System.Windows.Thickness]::new(0, 0, 10, 10)
        $card.Padding = [System.Windows.Thickness]::new(12)
        $card.CornerRadius = [System.Windows.CornerRadius]::new(8)
        $card.Background = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#2B2B2B')))
        $card.BorderBrush = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#3A3A3A')))
        $card.BorderThickness = [System.Windows.Thickness]::new(1.5)
        $card.Cursor = 'Hand'

        $dock = New-Object System.Windows.Controls.Grid
        $colLogo = New-Object System.Windows.Controls.ColumnDefinition; $colLogo.Width = [System.Windows.GridLength]::Auto
        $colInfo = New-Object System.Windows.Controls.ColumnDefinition; $colInfo.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
        $colChk  = New-Object System.Windows.Controls.ColumnDefinition; $colChk.Width = [System.Windows.GridLength]::Auto
        $dock.ColumnDefinitions.Add($colLogo)
        $dock.ColumnDefinitions.Add($colInfo)
        $dock.ColumnDefinitions.Add($colChk)

        $logoEl = New-VectorLogoElement -LogoKey $wl.Logo -Accent $wl.Accent
        $logoEl.Margin = [System.Windows.Thickness]::new(0, 0, 12, 0)
        [System.Windows.Controls.Grid]::SetColumn($logoEl, 0)
        $dock.Children.Add($logoEl) | Out-Null

        $info = New-Object System.Windows.Controls.StackPanel
        $nameTb = New-Object System.Windows.Controls.TextBlock
        $nameTb.Text = $wl.Name
        $nameTb.FontWeight = 'SemiBold'
        $nameTb.FontSize = 13.5
        $nameTb.Foreground = [System.Windows.Media.Brushes]::White
        $nameTb.TextWrapping = 'Wrap'
        $descTb = New-Object System.Windows.Controls.TextBlock
        $descTb.Text = $wl.Desc
        $descTb.FontSize = 11.2
        $descTb.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#A6A6A6')))
        $descTb.TextWrapping = 'Wrap'
        $descTb.Margin = [System.Windows.Thickness]::new(0, 4, 0, 0)
        $info.Children.Add($nameTb) | Out-Null
        $info.Children.Add($descTb) | Out-Null
        [System.Windows.Controls.Grid]::SetColumn($info, 1)
        $dock.Children.Add($info) | Out-Null

        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $FluentCheckStyle
        $cb.IsChecked = [bool]$wl.Default
        $cb.VerticalAlignment = 'Top'
        $cb.Margin = [System.Windows.Thickness]::new(6, 0, -8, 0)
        $cb.Tag = $wl
        [System.Windows.Controls.Grid]::SetColumn($cb, 2)
        $dock.Children.Add($cb) | Out-Null

        $card.Child = $dock
        $card.Tag = $cb
        $WorkloadCheckBoxes[$wl.Id] = $cb
        $WorkloadCardBorders[$wl.Id] = $card

        $card.Add_MouseLeftButtonUp({
            param($s, $e)
            if ($e.OriginalSource -is [System.Windows.Controls.CheckBox]) { return }
            $targetCb = $s.Tag
            $targetCb.IsChecked = -not [bool]$targetCb.IsChecked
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
$WorkloadsHost.Children.Add((New-SectionHeader -Title 'Local AI & GPU Tooling' -Subtitle 'Hardware-detected PyTorch, GPU SDKs, and local LLM runtimes (from Workloads/)')) | Out-Null

$aiOptsBar = New-Object System.Windows.Controls.Border
$aiOptsBar.Background = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#27272A')))
$aiOptsBar.BorderBrush = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#3F3F46')))
$aiOptsBar.BorderThickness = [System.Windows.Thickness]::new(1)
$aiOptsBar.CornerRadius = [System.Windows.CornerRadius]::new(6)
$aiOptsBar.Padding = [System.Windows.Thickness]::new(12, 8, 12, 8)
$aiOptsBar.Margin = [System.Windows.Thickness]::new(0, 0, 10, 10)
$aiOptsStack = New-Object System.Windows.Controls.StackPanel
$aiOptsStack.Orientation = 'Horizontal'

$lblBack = New-Object System.Windows.Controls.TextBlock; $lblBack.Text = 'AI Backend:'; $lblBack.VerticalAlignment = 'Center'; $lblBack.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#A6A6A6'))); $lblBack.Margin = [System.Windows.Thickness]::new(0,0,6,0)
$Script:AiBackendCombo = New-Object System.Windows.Controls.ComboBox; $Script:AiBackendCombo.Width = 95; $Script:AiBackendCombo.Margin = [System.Windows.Thickness]::new(0,0,16,0); $Script:AiBackendCombo.Foreground = [System.Windows.Media.Brushes]::Black
@('Auto', 'CUDA', 'ROCm', 'XPU', 'CPU') | ForEach-Object { $Script:AiBackendCombo.Items.Add($_) | Out-Null }
$Script:AiBackendCombo.SelectedIndex = 0

$lblRt = New-Object System.Windows.Controls.TextBlock; $lblRt.Text = 'Local AI Runtime:'; $lblRt.VerticalAlignment = 'Center'; $lblRt.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#A6A6A6'))); $lblRt.Margin = [System.Windows.Thickness]::new(0,0,6,0)
$Script:AiRuntimeCombo = New-Object System.Windows.Controls.ComboBox; $Script:AiRuntimeCombo.Width = 110; $Script:AiRuntimeCombo.Margin = [System.Windows.Thickness]::new(0,0,16,0); $Script:AiRuntimeCombo.Foreground = [System.Windows.Media.Brushes]::Black
@('None', 'Ollama', 'LlamaCpp', 'Foundry') | ForEach-Object { $Script:AiRuntimeCombo.Items.Add($_) | Out-Null }
$Script:AiRuntimeCombo.SelectedIndex = 0

$Script:AiTritonCheck = New-Object System.Windows.Controls.CheckBox; $Script:AiTritonCheck.Style = $FluentCheckStyle; $Script:AiTritonCheck.Content = 'Require Triton'; $Script:AiTritonCheck.IsChecked = $false

$aiOptsStack.Children.Add($lblBack) | Out-Null
$aiOptsStack.Children.Add($Script:AiBackendCombo) | Out-Null
$aiOptsStack.Children.Add($lblRt) | Out-Null
$aiOptsStack.Children.Add($Script:AiRuntimeCombo) | Out-Null
$aiOptsStack.Children.Add($Script:AiTritonCheck) | Out-Null
$aiOptsBar.Child = $aiOptsStack
$WorkloadsHost.Children.Add($aiOptsBar) | Out-Null

$aiWrap = New-Object System.Windows.Controls.WrapPanel
$aiWrap.Orientation = 'Horizontal'
foreach ($ai in $Catalog.AiScenarios) {
    $card = New-Object System.Windows.Controls.Border
    $card.Width = 266
    $card.MinHeight = 96
    $card.Margin = [System.Windows.Thickness]::new(0, 0, 10, 10)
    $card.Padding = [System.Windows.Thickness]::new(12)
    $card.CornerRadius = [System.Windows.CornerRadius]::new(8)
    $card.Background = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#2B2B2B')))
    $card.BorderBrush = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#3A3A3A')))
    $card.BorderThickness = [System.Windows.Thickness]::new(1.5)
    $card.Cursor = 'Hand'

    $dock = New-Object System.Windows.Controls.Grid
    $c0 = New-Object System.Windows.Controls.ColumnDefinition; $c0.Width = [System.Windows.GridLength]::Auto
    $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
    $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = [System.Windows.GridLength]::Auto
    $dock.ColumnDefinitions.Add($c0); $dock.ColumnDefinitions.Add($c1); $dock.ColumnDefinitions.Add($c2)

    $logoEl = New-VectorLogoElement -LogoKey $ai.Logo -Accent $ai.Accent
    $logoEl.Margin = [System.Windows.Thickness]::new(0, 0, 12, 0)
    [System.Windows.Controls.Grid]::SetColumn($logoEl, 0)
    $dock.Children.Add($logoEl) | Out-Null

    $info = New-Object System.Windows.Controls.StackPanel
    $nTb = New-Object System.Windows.Controls.TextBlock; $nTb.Text = $ai.Name; $nTb.FontWeight = 'SemiBold'; $nTb.FontSize = 13; $nTb.Foreground = [System.Windows.Media.Brushes]::White; $nTb.TextWrapping = 'Wrap'
    $dTb = New-Object System.Windows.Controls.TextBlock; $dTb.Text = $ai.Desc; $dTb.FontSize = 11; $dTb.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#A6A6A6'))); $dTb.TextWrapping = 'Wrap'; $dTb.Margin = [System.Windows.Thickness]::new(0, 3, 0, 0)
    $info.Children.Add($nTb) | Out-Null; $info.Children.Add($dTb) | Out-Null
    [System.Windows.Controls.Grid]::SetColumn($info, 1)
    $dock.Children.Add($info) | Out-Null

    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Style = $FluentCheckStyle
    $cb.IsChecked = $false
    $cb.VerticalAlignment = 'Top'
    $cb.Margin = [System.Windows.Thickness]::new(6, 0, -8, 0)
    [System.Windows.Controls.Grid]::SetColumn($cb, 2)
    $dock.Children.Add($cb) | Out-Null

    $card.Child = $dock
    $card.Tag = $cb
    $CheckBoxes.AiScenarios[$ai.Id] = $cb

    $card.Add_MouseLeftButtonUp({
        param($s, $e)
        if ($e.OriginalSource -is [System.Windows.Controls.CheckBox]) { return }
        $s.Tag.IsChecked = -not [bool]$s.Tag.IsChecked
    })
    $cb.Add_Checked({ Update-SummaryPanel })
    $cb.Add_Unchecked({ Update-SummaryPanel })

    $aiWrap.Children.Add($card) | Out-Null
}
$WorkloadsHost.Children.Add($aiWrap) | Out-Null

# ---------------------------------------------------------------------------
# Build Tab 2: Individual Components (Searchable)
# ---------------------------------------------------------------------------
$allPackageGroups = @('Terminals & Shell', 'Git, Cloud & CLIs', 'Editors & IDEs', 'Runtimes & SDKs')
foreach ($grp in $allPackageGroups) {
    $ComponentsHost.Children.Add((New-SectionHeader -Title $grp)) | Out-Null
    foreach ($pkg in ($Catalog.Packages | Where-Object { $_.Group -eq $grp })) {
        $badge = if ($pkg['Large']) { 'WinGet · Large' } else { 'WinGet' }
        $row = New-ItemRow -Category 'Packages' -Id $pkg.Id -Title $pkg.Name -Description $pkg.Desc -Badge $badge -Checked $pkg.Default
        $ComponentsHost.Children.Add($row.Border) | Out-Null
        $SearchableRows += $row
    }
    foreach ($ep in ($Catalog.ExtraPackages | Where-Object { $_.Group -eq $grp })) {
        $badge = if ($ep['Large']) { 'Extra · Large' } else { 'Extra' }
        $row = New-ItemRow -Category 'ExtraPackages' -Id $ep.Id -Title $ep.Name -Description $ep.Desc -Badge $badge -Checked $ep.Default
        $ComponentsHost.Children.Add($row.Border) | Out-Null
        $SearchableRows += $row
    }
}

$ComponentsHost.Children.Add((New-SectionHeader -Title 'Visual Studio Community Workloads & Components' -Subtitle 'Added via Visual Studio Installer when Visual Studio Community 2026 is installed')) | Out-Null
foreach ($vs in $Catalog.VisualStudioComponents) {
    $row = New-ItemRow -Category 'VisualStudioComponents' -Id $vs.Id -Title $vs.Name -Description $vs.Desc -Badge 'VS Installer' -Checked $vs.Default
    $ComponentsHost.Children.Add($row.Border) | Out-Null
    $SearchableRows += $row
}

$ComponentsHost.Children.Add((New-SectionHeader -Title 'VS Code Extensions & Language Extras')) | Out-Null
foreach ($ext in $Catalog.VSCodeExtensions) {
    $row = New-ItemRow -Category 'VSCodeExtensions' -Id $ext.Id -Title $ext.Name -Description $ext.Desc -Badge 'VS Code' -Checked $ext.Default
    $ComponentsHost.Children.Add($row.Border) | Out-Null
    $SearchableRows += $row
}
foreach ($de in $Catalog.DevExtras) {
    $row = New-ItemRow -Category 'DevExtras' -Id $de.Id -Title $de.Name -Description $de.Desc -Badge 'CLI' -Checked $de.Default
    $ComponentsHost.Children.Add($row.Border) | Out-Null
    $SearchableRows += $row
}

$ComponentSearchBox.Add_TextChanged({
    $q = $ComponentSearchBox.Text.Trim().ToLowerInvariant()
    $SearchPlaceholder.Visibility = if ($q) { 'Collapsed' } else { 'Visible' }
    foreach ($r in $SearchableRows) {
        $r.Border.Visibility = if (-not $q -or $r.Search.Contains($q)) { 'Visible' } else { 'Collapsed' }
    }
})

# ---------------------------------------------------------------------------
# Build Tab 3: Windows Settings
# ---------------------------------------------------------------------------
$WindowsSettingsHost.Children.Add((New-SectionHeader -Title 'System Settings (HKLM)' -Subtitle 'Machine-wide developer capabilities requiring Administrator rights')) | Out-Null
foreach ($t in $Catalog.SystemTweaks) {
    $row = New-ItemRow -Category 'SystemTweaks' -Id $t.Id -Title $t.Name -Description $t.Desc -Badge $t.Scope -Checked $t.Default
    $WindowsSettingsHost.Children.Add($row.Border) | Out-Null
}

$WindowsSettingsHost.Children.Add((New-SectionHeader -Title 'File Explorer (HKCU)' -Subtitle 'Developer-friendly Explorer defaults and classic right-click menu')) | Out-Null
foreach ($t in $Catalog.ExplorerTweaks) {
    $row = New-ItemRow -Category 'ExplorerTweaks' -Id $t.Id -Title $t.Name -Description $t.Desc -Badge $t.Scope -Checked $t.Default
    $WindowsSettingsHost.Children.Add($row.Border) | Out-Null
}
foreach ($t in $Catalog.ExplorerExtras) {
    $row = New-ItemRow -Category 'ExplorerExtras' -Id $t.Id -Title $t.Name -Description $t.Desc -Badge "$($t.Scope) · Extra" -Checked $t.Default
    $WindowsSettingsHost.Children.Add($row.Border) | Out-Null
}

$WindowsSettingsHost.Children.Add((New-SectionHeader -Title 'Taskbar, Start, Search & Notifications')) | Out-Null
foreach ($t in $Catalog.TaskbarTweaks) {
    $row = New-ItemRow -Category 'TaskbarTweaks' -Id $t.Id -Title $t.Name -Description $t.Desc -Badge $t.Scope -Checked $t.Default
    $WindowsSettingsHost.Children.Add($row.Border) | Out-Null
}
$ptRow = New-ItemRow -Category '' -Id '' -Title 'Disable PowerToys Always-on-Top notifications' -Description 'Sets HKCU\...\Notifications\Settings\Microsoft.PowerToysWin32\Enabled=0 (when PowerToys is selected)' -Badge 'HKCU' -Checked $true
$Script:PowerToysAotCheckBox = $ptRow.CheckBox
$WindowsSettingsHost.Children.Add($ptRow.Border) | Out-Null

$WindowsSettingsHost.Children.Add((New-SectionHeader -Title 'Microsoft Edge Policies (HKLM\Policies)' -Subtitle 'Note: Setting Edge policies causes Edge to display "Managed by your organization"')) | Out-Null
foreach ($t in $Catalog.EdgeTweaks) {
    $row = New-ItemRow -Category 'EdgeTweaks' -Id $t.Id -Title $t.Name -Description $t.Desc -Badge $t.Scope -Checked $t.Default
    $WindowsSettingsHost.Children.Add($row.Border) | Out-Null
}

# ---------------------------------------------------------------------------
# Build Tab 4: Terminal & WSL
# ---------------------------------------------------------------------------
$TerminalWslHost.Children.Add((New-SectionHeader -Title 'Personalization & Windows Terminal')) | Out-Null
foreach ($t in $Catalog.Terminal) {
    $row = New-ItemRow -Category 'Terminal' -Id $t.Id -Title $t.Name -Description $t.Desc -Badge $t.Scope -Checked $t.Default
    $TerminalWslHost.Children.Add($row.Border) | Out-Null
}
foreach ($t in $Catalog.Fonts) {
    $row = New-ItemRow -Category 'Fonts' -Id $t.Id -Title $t.Name -Description $t.Desc -Badge $t.Scope -Checked $t.Default
    $TerminalWslHost.Children.Add($row.Border) | Out-Null
}
foreach ($t in $Catalog.PowerShellProfile) {
    $row = New-ItemRow -Category 'PowerShellProfile' -Id $t.Id -Title $t.Name -Description $t.Desc -Badge $t.Scope -Checked $t.Default
    $TerminalWslHost.Children.Add($row.Border) | Out-Null
}

$TerminalWslHost.Children.Add((New-SectionHeader -Title 'GitHub Copilot & WinUI Extras')) | Out-Null
foreach ($t in $Catalog.Copilot) {
    $row = New-ItemRow -Category 'Copilot' -Id $t.Id -Title $t.Name -Description $t.Desc -Badge $t.Scope -Checked $t.Default
    $TerminalWslHost.Children.Add($row.Border) | Out-Null
}

$TerminalWslHost.Children.Add((New-SectionHeader -Title 'WSL + Ubuntu')) | Out-Null
foreach ($t in $Catalog.Wsl) {
    $row = New-ItemRow -Category 'Wsl' -Id $t.Id -Title $t.Name -Description $t.Desc -Badge $t.Scope -Checked $t.Default
    $TerminalWslHost.Children.Add($row.Border) | Out-Null
}

$TerminalWslHost.Children.Add((New-SectionHeader -Title 'WSL Comfort Shell (Optional)' -Subtitle 'Runs src/wsl-comfort/install.ps1 inside Ubuntu after WSL is ready')) | Out-Null
$wcRow = New-ItemRow -Category '' -Id '' -Title 'Enable WSL Comfort Shell' -Description 'Installs zsh/bash, Starship prompt, modern CLI tools, Homebrew, clipboard shims & themed Terminal profile' -Badge 'WSL' -Checked $false
$Script:WslComfortCheckBox = $wcRow.CheckBox
$TerminalWslHost.Children.Add($wcRow.Border) | Out-Null

$wcSubPanel = New-Object System.Windows.Controls.Border
$wcSubPanel.Background = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#27272A')))
$wcSubPanel.BorderBrush = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#3A3A3A')))
$wcSubPanel.BorderThickness = [System.Windows.Thickness]::new(1)
$wcSubPanel.CornerRadius = [System.Windows.CornerRadius]::new(6)
$wcSubPanel.Padding = [System.Windows.Thickness]::new(14, 10, 14, 10)
$wcSubPanel.Margin = [System.Windows.Thickness]::new(24, 0, 0, 10)

$wcSubStack = New-Object System.Windows.Controls.StackPanel
$shellRow = New-Object System.Windows.Controls.StackPanel; $shellRow.Orientation = 'Horizontal'; $shellRow.Margin = [System.Windows.Thickness]::new(0, 0, 0, 8)
$shLbl = New-Object System.Windows.Controls.TextBlock; $shLbl.Text = 'Login shell:'; $shLbl.VerticalAlignment = 'Center'; $shLbl.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#A6A6A6'))); $shLbl.Margin = [System.Windows.Thickness]::new(0, 0, 8, 0)
$Script:WslComfortShellCombo = New-Object System.Windows.Controls.ComboBox; $Script:WslComfortShellCombo.Width = 100; $Script:WslComfortShellCombo.Foreground = [System.Windows.Media.Brushes]::Black
@('zsh', 'bash') | ForEach-Object { $Script:WslComfortShellCombo.Items.Add($_) | Out-Null }
$Script:WslComfortShellCombo.SelectedIndex = 0
$shellRow.Children.Add($shLbl) | Out-Null; $shellRow.Children.Add($Script:WslComfortShellCombo) | Out-Null
$wcSubStack.Children.Add($shellRow) | Out-Null

$wcOptsDef = @(
    @{ Key = 'Starship';    Label = 'Install Starship prompt' }
    @{ Key = 'CliTools';    Label = 'Install modern CLI tools (fzf, rg, fd, bat, eza, zoxide, jq, btop, tmux)' }
    @{ Key = 'Homebrew';    Label = 'Install Homebrew + gh, direnv, zoxide' }
    @{ Key = 'Shims';       Label = 'Install Windows clipboard & open shims (pbcopy, pbpaste, open)' }
    @{ Key = 'GitDefaults'; Label = 'Apply Git defaults (defaultBranch=main, autocrlf=input)' }
)
foreach ($opt in $wcOptsDef) {
    $ocb = New-Object System.Windows.Controls.CheckBox
    $ocb.Style = $FluentCheckStyle
    $ocb.Content = $opt.Label
    $ocb.IsChecked = $true
    $ocb.Margin = [System.Windows.Thickness]::new(0, 0, 0, 5)
    $Script:WslComfortSubChecks[$opt.Key] = $ocb
    $wcSubStack.Children.Add($ocb) | Out-Null
}
$wcSubPanel.Child = $wcSubStack
$TerminalWslHost.Children.Add($wcSubPanel) | Out-Null

# ---------------------------------------------------------------------------
# Sync & State Helpers
# ---------------------------------------------------------------------------
function Update-CardHighlights {
    foreach ($wl in $WorkloadCards) {
        $cb = $WorkloadCheckBoxes[$wl.Id]
        $bd = $WorkloadCardBorders[$wl.Id]
        if ([bool]$cb.IsChecked) {
            $bd.BorderBrush = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#60CDFF')))
            $bd.Background  = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#27313D')))
        } else {
            $bd.BorderBrush = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#3A3A3A')))
            $bd.Background  = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#2B2B2B')))
        }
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
                    if ($CheckBoxes[$cat].ContainsKey($id)) {
                        $CheckBoxes[$cat][$id].IsChecked = $IsChecked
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
    Update-CardHighlights
    Update-SummaryPanel
}

function Get-CurrentSelectionObject {
    $getChecked = {
        param([string] $Cat)
        @($CheckBoxes[$Cat].Keys | Where-Object { [bool]$CheckBoxes[$Cat][$_].IsChecked })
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
        SchemaVersion          = 1
        Packages               = @(& $getChecked 'Packages')
        ExtraPackages          = @(& $getChecked 'ExtraPackages')
        VisualStudioComponents = @(& $getChecked 'VisualStudioComponents')
        VSCodeExtensions       = @(& $getChecked 'VSCodeExtensions')
        DevExtras              = @(& $getChecked 'DevExtras')
        SystemTweaks           = @(& $getChecked 'SystemTweaks')
        ExplorerTweaks         = @(& $getChecked 'ExplorerTweaks')
        ExplorerExtras         = @(& $getChecked 'ExplorerExtras')
        TaskbarTweaks          = @(& $getChecked 'TaskbarTweaks')
        PowerToysAotOff        = [bool]$Script:PowerToysAotCheckBox.IsChecked
        EdgeTweaks             = @(& $getChecked 'EdgeTweaks')
        Fonts                  = @(& $getChecked 'Fonts')
        Terminal               = @(& $getChecked 'Terminal')
        PowerShellProfile      = @(& $getChecked 'PowerShellProfile')
        Copilot                = @(& $getChecked 'Copilot')
        Wsl                    = @(& $getChecked 'Wsl')
        EnableWslComfort       = [bool]$Script:WslComfortCheckBox.IsChecked
        WslComfortOptions      = [ordered]@{
            Shell         = [string]$Script:WslComfortShellCombo.SelectedItem
            NoStarship    = -not [bool]$Script:WslComfortSubChecks['Starship'].IsChecked
            NoCliTools    = -not [bool]$Script:WslComfortSubChecks['CliTools'].IsChecked
            NoBrew        = -not [bool]$Script:WslComfortSubChecks['Homebrew'].IsChecked
            NoShims       = -not [bool]$Script:WslComfortSubChecks['Shims'].IsChecked
            NoGitDefaults = -not [bool]$Script:WslComfortSubChecks['GitDefaults'].IsChecked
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
                if ($Obj.PSObject.Properties['AiScenarios'] -and $Obj.AiScenarios) {
                    $aiIds = @($Obj.AiScenarios | ForEach-Object { $_.Id })
                }
                foreach ($k in $CheckBoxes.AiScenarios.Keys) {
                    $CheckBoxes.AiScenarios[$k].IsChecked = ($aiIds -contains $k)
                }
                continue
            }
            $vals = @()
            if ($Obj.PSObject.Properties[$cat] -and $Obj.$cat) { $vals = @($Obj.$cat) }
            foreach ($k in $CheckBoxes[$cat].Keys) {
                $CheckBoxes[$cat][$k].IsChecked = ($vals -contains $k)
            }
        }
        if ($Obj.PSObject.Properties['PowerToysAotOff']) { $Script:PowerToysAotCheckBox.IsChecked = [bool]$Obj.PowerToysAotOff }
        if ($Obj.PSObject.Properties['EnableWslComfort']) { $Script:WslComfortCheckBox.IsChecked = [bool]$Obj.EnableWslComfort }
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
    Update-CardHighlights
    Update-SummaryPanel
}

function Apply-Preset {
    param([string] $PresetName)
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

        foreach ($wl in $WorkloadCards) {
            $WorkloadCheckBoxes[$wl.Id].IsChecked = switch ($PresetName) {
                'Curated Full (Default)' { [bool]$wl.Default }
                'Microsoft Full'         { $wl.Id -in @('wl_base', 'wl_wsl', 'wl_python', 'wl_dotnet') }
                'Microsoft Standard'     { $wl.Id -in @('wl_base', 'wl_wsl', 'wl_python', 'wl_dotnet') }
                default                  { $false }
            }
        }
    } finally {
        $Script:SuppressSync = $false
    }
    Update-CardHighlights
    Update-SummaryPanel
}

function New-NoticeBanner {
    param([string] $Text, [string] $Bg = '#3B2F1E', [string] $Border = '#A16207', [string] $Fg = '#FDE68A')
    $b = New-Object System.Windows.Controls.Border
    $b.Background = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($Bg)))
    $b.BorderBrush = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($Border)))
    $b.BorderThickness = [System.Windows.Thickness]::new(1)
    $b.CornerRadius = [System.Windows.CornerRadius]::new(5)
    $b.Padding = [System.Windows.Thickness]::new(9, 6, 9, 6)
    $b.Margin = [System.Windows.Thickness]::new(0, 0, 0, 6)
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $Text
    $t.FontSize = 11
    $t.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString($Fg)))
    $t.TextWrapping = 'Wrap'
    $b.Child = $t
    return $b
}

function Update-SummaryPanel {
    if ($Script:SuppressSync) { return }
    $sel = Get-CurrentSelectionObject

    $pkgCount  = $sel.Packages.Count + $sel.ExtraPackages.Count + $sel.VisualStudioComponents.Count + $sel.VSCodeExtensions.Count + $sel.DevExtras.Count
    $twkCount  = $sel.SystemTweaks.Count + $sel.ExplorerTweaks.Count + $sel.ExplorerExtras.Count + $sel.TaskbarTweaks.Count + $sel.EdgeTweaks.Count
    $termCount = $sel.Fonts.Count + $sel.Terminal.Count + $sel.PowerShellProfile.Count + $sel.Copilot.Count + $sel.Wsl.Count + $(if ($sel.EnableWslComfort) { 1 } else { 0 })
    $aiCount   = $sel.AiScenarios.Count

    $StatPackages.Text = [string]$pkgCount
    $StatTweaks.Text   = [string]$twkCount
    $StatTermWsl.Text  = [string]$termCount
    $StatAi.Text       = [string]$aiCount

    $NoticesHost.Children.Clear()
    $isUninstall = [bool]$ModeUninstallRadio.IsChecked
    if ($isUninstall) {
        $NoticesHost.Children.Add((New-NoticeBanner -Text 'Uninstall mode: Selected tools will be removed and settings reset. If WSL is checked, Ubuntu data is permanently deleted.' -Bg '#3F1D1D' -Border '#DC2626' -Fg '#FECACA')) | Out-Null
        $InstallBtn.Content = 'Uninstall'
        $InstallBtn.Background = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#E85D5D')))
        $InstallBtn.Foreground = [System.Windows.Media.Brushes]::White
    } else {
        $InstallBtn.Content = 'Install'
        $InstallBtn.Background = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#60CDFF')))
        $InstallBtn.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#0A0A0A')))
        if ($sel.Wsl.Count -gt 0) {
            $NoticesHost.Children.Add((New-NoticeBanner -Text 'WSL selected: 1 automatic reboot may occur. Setup resumes automatically after sign-in.')) | Out-Null
        }
        if (($sel.Packages -contains 'VisualStudioCommunity') -or ($sel.ExtraPackages -contains 'VisualStudioBuildTools')) {
            $NoticesHost.Children.Add((New-NoticeBanner -Text 'Visual Studio selected: multi-GB download; close Visual Studio before running.')) | Out-Null
        }
        if ($sel.EdgeTweaks.Count -gt 0) {
            $NoticesHost.Children.Add((New-NoticeBanner -Text 'Edge policies selected: Edge will show "Managed by your organization".')) | Out-Null
        }
    }

    $SummaryListHost.Children.Clear()
    $sections = @(
        @{ Title = 'Packages';         Items = @($sel.Packages + $sel.ExtraPackages) }
        @{ Title = 'VS / Extensions';  Items = @($sel.VisualStudioComponents + $sel.VSCodeExtensions + $sel.DevExtras) }
        @{ Title = 'Windows Tweaks';   Items = @($sel.SystemTweaks + $sel.ExplorerTweaks + $sel.ExplorerExtras + $sel.TaskbarTweaks + $sel.EdgeTweaks) }
        @{ Title = 'Terminal & WSL';   Items = @($sel.Fonts + $sel.Terminal + $sel.PowerShellProfile + $sel.Copilot + $sel.Wsl + $(if ($sel.EnableWslComfort) { @('WslComfortShell') } else { @() })) }
        @{ Title = 'AI Workloads';     Items = @($sel.AiScenarios | ForEach-Object { $_.Id }) }
    )
    foreach ($sec in $sections) {
        if ($sec.Items.Count -eq 0) { continue }
        $hdr = New-Object System.Windows.Controls.TextBlock
        $hdr.Text = "$($sec.Title) ($($sec.Items.Count))"
        $hdr.FontWeight = 'SemiBold'
        $hdr.FontSize = 11.5
        $hdr.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#60CDFF')))
        $hdr.Margin = [System.Windows.Thickness]::new(0, 6, 0, 2)
        $SummaryListHost.Children.Add($hdr) | Out-Null

        $body = New-Object System.Windows.Controls.TextBlock
        $body.Text = ($sec.Items -join ', ')
        $body.FontSize = 11
        $body.Foreground = (New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.ColorConverter]::ConvertFromString('#BDBDBD')))
        $body.TextWrapping = 'Wrap'
        $SummaryListHost.Children.Add($body) | Out-Null
    }

    $total = $pkgCount + $twkCount + $termCount + $aiCount
    $InstallBtn.IsEnabled = ($total -gt 0)
    $FooterStatus.Text = "$total total items selected. Ready to apply via dev-config.ps1 -Workload custom."
}

# Wire events
$PresetCombo.Add_SelectionChanged({
    if ($PresetCombo.SelectedItem) {
        Apply-Preset -PresetName ([string]$PresetCombo.SelectedItem.Content)
    }
})

$ModeInstallRadio.Add_Checked({ Update-SummaryPanel })
$ModeUninstallRadio.Add_Checked({ Update-SummaryPanel })
$Script:WslComfortCheckBox.Add_Checked({ Update-SummaryPanel })
$Script:WslComfortCheckBox.Add_Unchecked({ Update-SummaryPanel })

$ExportBtn.Add_Click({
    $dlg = New-Object System.Windows.Forms.SaveFileDialog
    $dlg.Filter = 'JSON Config (*.json)|*.json'
    $dlg.FileName = 'windevui-selection.json'
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        (Get-CurrentSelectionObject | ConvertTo-Json -Depth 6) | Set-Content -LiteralPath $dlg.FileName -Encoding UTF8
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

$CancelBtn.Add_Click({ $Window.Close() })

$InstallBtn.Add_Click({
    $sel = Get-CurrentSelectionObject
    $runAction = if ([bool]$ModeUninstallRadio.IsChecked) { 'Uninstall' } else { 'Full' }

    if ($runAction -eq 'Uninstall') {
        $confirm = [System.Windows.MessageBox]::Show(
            "You are about to uninstall selected tools and reset selected Windows settings.`nIf WSL + Ubuntu is selected, Ubuntu and all its files will be permanently deleted.`n`nContinue?",
            'Confirm Uninstall — windevui.conf',
            'YesNo',
            'Warning'
        )
        if ($confirm -ne [System.Windows.MessageBoxResult]::Yes) { return }
    }

    ($sel | ConvertTo-Json -Depth 6) | Set-Content -LiteralPath $DefaultSelectionPath -Encoding UTF8
    Invoke-DevConfigCustomRun -SelectionPath $DefaultSelectionPath -RunAction $runAction
    $Window.Close()
})

# Initialize state
if ($ConfigFile -and (Test-Path -LiteralPath $ConfigFile)) {
    $loaded = Get-Content -LiteralPath $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
    Apply-SelectionObject -Obj $loaded
} else {
    Update-CardHighlights
    Update-SummaryPanel
}

if ($Action -eq 'Uninstall') {
    $ModeUninstallRadio.IsChecked = $true
}

[void]$Window.ShowDialog()
