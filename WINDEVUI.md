# windevui.conf

A zero-dependency, Visual Studio Installer–style **WinUI 3 Fluent** visual configurator for [`microsoft/WindowsDeveloperConfig`](https://github.com/microsoft/WindowsDeveloperConfig) — built with **zero modifications to upstream Microsoft files** so rebasing or merging upstream stays conflict-free.

## Quick Start

### One-liner (PowerShell)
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

## What's Included

- **100% Granular Coverage of `WindowsDeveloperConfig`:**
  - **Workloads tab**: Visual Studio Installer–style cards with inline vector logos for Core Workstation, Languages & Runtimes (JS/TS + Bun, Python 3.14 + uv, .NET 10, Go, Rust, Java, PHP, PowerShell, SQL Developer), Windows Desktop & Visual Studio (WinUI 3, WinForms, WinAppCLI, Visual Studio Installer & Build Tools), WSL + Ubuntu / WSL Comfort Shell, and all Local AI & GPU workloads (Local AI, PyTorch, CUDA, ROCm, Intel AI, Ollama, llama.cpp, Foundry Local).
  - **Individual Components tab**: Searchable checklist for every WinGet package, Visual Studio workload, VS Code extension, and CLI extra.
  - **Windows Settings tab**: Every single `HKLM`/`HKCU`/Policy registry tweak toggleable individually, plus **Classic Windows 10 Context Menu**.
  - **Terminal & WSL tab**: Cascadia Nerd Fonts, Dark Mode, Windows Terminal default profile, Oh My Posh `$PROFILE`, GitHub Copilot extras, WSL + Ubuntu, and granular WSL Comfort Shell options.
- **Presets & Portable Configs**: Switch between *Curated Full (Default)*, *Microsoft Full*, *Microsoft Standard*, *Windows Tweaks Only*, or *Clear All*, and Import/Export `.json` configs.
- **Native Upstream Engine**: Uses `dev-config.ps1 -Workload custom -AllowUnsigned` under the hood — inheriting UAC elevation, idempotent check/apply/verify, logging, WSL automatic reboot/resume, and `-Action Uninstall`.

## Architecture (Zero Upstream Diff)

Only 4 additive files are introduced:
- [`src/windows-dev-config/installer-ui.ps1`](src/windows-dev-config/installer-ui.ps1) — WinUI 3 Fluent WPF UI (native .NET 9+ Fluent Dark theme + Win11 DWM Mica/dark title bar, zero external DLLs).
- [`src/windows-dev-config/workloads/custom.ps1`](src/windows-dev-config/workloads/custom.ps1) — Dynamic workload reading `windevui-selection.json` and calling Microsoft's upstream step files with granular `Steps` filtering.
- [`src/windows-dev-config/steps/custom-extras.ps1`](src/windows-dev-config/steps/custom-extras.ps1) — Opt-in extras not in upstream (`Bun`, `VisualStudioBuildTools`, `ClassicContextMenu`, `WslComfortShell`, and `LocalAiScenarios`).
- [`src/windows-dev-config/setup-gui.ps1`](src/windows-dev-config/setup-gui.ps1) — One-liner & local launcher.
