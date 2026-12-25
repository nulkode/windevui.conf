<div align="center">

<img src="site/logo.svg" alt="windevui.conf logo" width="48" height="48" />

# windevui.conf

Visual Windows 11 developer environment configurator built on [microsoft/WindowsDeveloperConfig](https://github.com/microsoft/WindowsDeveloperConfig).

![windevui.conf main workloads view](doc/screenshots/workloads-hero.png)

</div>

## Quick Start

Run from any PowerShell window on a fresh Windows 11 PC (Windows PowerShell 5.1 or PowerShell 7):

```powershell
irm https://github.com/nulkode/windevui.conf/raw/main/setup.ps1 | iex
```

<details>
<summary>Other ways to run (local clone, unattended JSON)</summary>

From a local clone:

```powershell
.\setup.ps1
```

Unattended run with an exported config:

```powershell
.\src\windows-dev-config\installer-ui.ps1 -ConfigFile .\my-config.json -Silent
```

</details>

## Features

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="doc/screenshots/workloads-languages.png" alt="Languages and Runtimes" />
      <br />
      <strong>Languages &amp; Runtimes</strong><br />
      Python + uv, Node/nvm + TypeScript, Bun, .NET 10, Go, Rust, Java, PHP, PowerShell, SQL, and Flutter.
    </td>
    <td width="50%" valign="top">
      <img src="doc/screenshots/workloads-local-ai.png" alt="Local AI and GPU Tooling" />
      <br />
      <strong>Local AI &amp; GPU Tooling</strong><br />
      Hardware-detected PyTorch, CUDA, ROCm, Intel OpenVINO, Ollama, llama.cpp, and Foundry Local.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="doc/screenshots/windows-settings.png" alt="Windows Settings" />
      <br />
      <strong>Windows Settings</strong><br />
      Toggle Developer Mode, inline Sudo, Long Paths, File Explorer defaults, classic context menu, and taskbar policies individually.
    </td>
    <td width="50%" valign="top">
      <img src="doc/screenshots/terminal-wsl.png" alt="Terminal and WSL" />
      <br />
      <strong>Terminal &amp; WSL</strong><br />
      Dark Mode, PowerShell 7 default profile, Cascadia Nerd Fonts, Oh My Posh, WSL + Ubuntu, and WSL Comfort Shell.
    </td>
  </tr>
</table>

## Highlights

- **Native WinUI 3 Fluent UI**: runs on fresh Windows 11 with zero prerequisites, downloading and caching the standalone MIT-licensed [WPF-UI 3.0.5](https://github.com/lepoco/wpfui) DLL from NuGet with SHA-256 verification.
- **Core tools and AI coding agents**: includes Microsoft's base dev stack plus VS Code, Zed, Cursor, Claude Code, Codex CLI, OpenCode CLI, and T3 Code.
- **Granular control**: searchable Individual Components tab with two-way sync to workload cards, plus per-setting Windows and Terminal toggles.
- **Presets, JSON configs, and uninstall**: pick a preset, import or export `.json` setups for new machines, and install, modify, or uninstall cleanly.
- **Clean upstream architecture**: built as an additive layer over `microsoft/WindowsDeveloperConfig` without modifying upstream scripts.

## Credits & License

- Built on [microsoft/WindowsDeveloperConfig](https://github.com/microsoft/WindowsDeveloperConfig) (MIT License).
- UI powered by [WPF-UI](https://github.com/lepoco/wpfui) (MIT License).
- Official brand SVG attributions: [src/windows-dev-config/assets/icons/ATTRIBUTIONS.md](src/windows-dev-config/assets/icons/ATTRIBUTIONS.md).

Licensed under the [MIT License](LICENSE). `windevui.conf` is an independent open-source project and is not affiliated with Microsoft or any listed vendor.
