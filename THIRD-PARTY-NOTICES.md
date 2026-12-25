# Third-Party Notices & Legal Disclaimers

## Non-Affiliation & Trademark Notice

**`windevui.conf` is an independent, non-commercial open-source project.** It is **not** affiliated with, sponsored by, endorsed by, or officially connected with Microsoft Corporation or any of the third-party tool, SDK, or AI vendor projects listed in the installer.

All product names, logos, icons, and trademarks (including Microsoft, Windows, Visual Studio, VS Code, Foundry Local, Claude, OpenAI, Codex, OpenCode, T3 Code, Cursor, Zed, and all other listed tools) are the property of their respective owners. They are used in `windevui.conf` strictly for factual, descriptive (nominative) identification of the software packages that the user may choose to install or configure.

If you are a trademark holder and would like a brand icon removed or replaced, please open an issue at <https://github.com/nulkode/windevui.conf/issues>.

## No Warranty & Use at Your Own Risk

This software is provided **"AS IS"**, without warranty of any kind, express or implied (see [LICENSE](./LICENSE)). Running `windevui.conf` executes elevated PowerShell scripts, modifies Windows registry and system settings, and downloads/installs third-party software packages subject to their own respective license terms. Review your selections and back up important data before proceeding.

---

## Upstream & Runtime Components

### 1. Microsoft Windows Developer Config
- **Source:** <https://github.com/microsoft/WindowsDeveloperConfig>
- **License:** MIT License
- **Copyright:** `Copyright (c) Microsoft Corporation.`
- **Notes:** `windevui.conf` is built on top of `microsoft/WindowsDeveloperConfig` and preserves its MIT license and copyright notice in [LICENSE](./LICENSE).

### 2. WPF-UI (`Wpf.Ui.dll` v3.0.5)
- **Source:** <https://github.com/lepoco/wpfui> (downloaded at runtime from NuGet with SHA-256 verification)
- **License:** MIT License
- **Copyright:** `Copyright (c) 2021-2024 Leszek Pomianowski and WPF UI Contributors.`

### 3. Official Brand SVG Icons
All brand SVG icons in [`src/windows-dev-config/assets/icons/`](./src/windows-dev-config/assets/icons/) and their WPF conversions in [`src/windows-dev-config/assets/icons-wpf.xaml`](./src/windows-dev-config/assets/icons-wpf.xaml) are individually attributed with upstream URLs and licenses in [`src/windows-dev-config/assets/icons/ATTRIBUTIONS.md`](./src/windows-dev-config/assets/icons/ATTRIBUTIONS.md).

Notable trademark-specific assets:
- **Foundry Local (`foundry-local-transparent.svg`):** From `microsoft/Foundry-Local`; Microsoft trademarks/logos are not covered by MIT and are used solely for factual identification.
- **OpenCode (`opencode.svg`):** From `opencode.ai/brand`; Anomaly / OpenCode brand asset used solely for factual identification.
- **T3 Code (`t3code.svg`):** From `pingdotgg/t3code`; code is MIT, branding is governed by T3 Tools, Inc.'s `TRADEMARK.md` (used solely for factual identification of the installable tool; no affiliation or endorsement implied).
