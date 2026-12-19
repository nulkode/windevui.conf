# windevui.conf

A Visual Studio Installer-style **WinUI 3 Fluent** visual configurator for [`microsoft/WindowsDeveloperConfig`](https://github.com/microsoft/WindowsDeveloperConfig) -- built with **zero modifications to upstream Microsoft files** so pulling upstream stays conflict-free.

## Quick Start

### One-liner (works on a fresh Windows 11 PC in Windows PowerShell 5.1 or PowerShell 7)
```powershell
irm https://raw.githubusercontent.com/nulkode/windevui.conf/main/src/windows-dev-config/setup-gui.ps1 | iex
```

### From a local clone
```powershell
.\src\windows-dev-config\setup-gui.ps1
```

### Unattended / Silent run with an exported config
```powershell
.\src\windows-dev-config\installer-ui.ps1 -ConfigFile .\my-config.json -Silent
```

## Highlights

- **Genuine WinUI 3 Fluent UI on fresh Windows 11 (PS 5.1 & PS 7+)**: Automatically downloads and caches the single standalone [`WPF-UI 3.0.5`](https://github.com/lepoco/wpfui) DLL (MIT, SHA-256 verified, zero transitive dependencies) from NuGet -- giving real `FluentWindow`, Mica backdrop, integrated `TitleBar`, `TextBox` with search icon & clear button, `InfoBar`, `Badge`, and styled `CheckBox`/`RadioButton`/`ComboBox`/`TabControl`/`ScrollBar`.
- **Authentic Official Brand SVGs**: All 27 workload & tool logos in [`src/windows-dev-config/assets/icons/`](src/windows-dev-config/assets/icons/) are genuine upstream brand SVGs (Devicon, Simple Icons, Microsoft WindowsAppSDK, Foundry Local, llama.cpp, .NET Brand, etc.) mechanically converted into WPF `DrawingImage` resources ([`ATTRIBUTIONS.md`](src/windows-dev-config/assets/icons/ATTRIBUTIONS.md)).
- **100% Granular Coverage of `WindowsDeveloperConfig`**:
  - **Workloads**: Core Workstation, all upstream Languages & Runtimes, Windows Desktop (WinUI 3, WinForms, WinAppCLI), WSL + Ubuntu & WSL Comfort Shell, all Local AI & GPU workloads (Local AI, PyTorch, CUDA, ROCm, Intel AI, Ollama, llama.cpp, Foundry Local), plus clearly separated **Community Extras** (**Bun**, **Flutter SDK**, **Visual Studio Installer & Build Tools**).
  - **Individual Components**: Searchable checklist with live two-way sync back to Workload cards and shared-component protection.
  - **Windows Settings**: Every `HKLM`/`HKCU`/Policy tweak toggleable individually, plus **Classic Windows 10 right-click context menu** in Community Extra Tweaks.
  - **Terminal & WSL**: Cascadia Nerd Fonts, Dark Mode, PowerShell 7 profile, GitHub Copilot extras, WSL + Ubuntu, and WSL Comfort Shell options.
- **Presets, Portable Configs & Granular Uninstall**: Switch between *Curated Full (Default)*, *Microsoft Full*, *Microsoft Standard*, *Windows Tweaks Only*, or *Clear All*, Import/Export `.json`, and run Install/Modify or Uninstall/Reset via upstream `dev-config.ps1 -Workload custom -AllowUnsigned`.

## Architecture (Zero Upstream Diff)

Additive files only:
- `src/windows-dev-config/installer-ui.ps1` -- WinUI 3 Fluent WPF UI (`WPF-UI 3.0.5`)
- `src/windows-dev-config/workloads/custom.ps1` -- Dynamic workload orchestrating upstream Microsoft steps with granular Install & Uninstall step mapping
- `src/windows-dev-config/steps/custom-extras.ps1` -- Strictly separated Community Extras (`Bun`, `Flutter`, `VisualStudioBuildTools`, `ClassicContextMenu`, `WslComfortShell`, `AiScenarios`)
- `src/windows-dev-config/setup-gui.ps1` -- One-liner & local launcher
- `src/windows-dev-config/assets/icons/` + `assets/icons-wpf.xaml` -- Authentic official brand SVGs and WPF resource dictionary
