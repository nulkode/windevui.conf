# Contributing to windevui.conf

Thanks for your interest in contributing to **windevui.conf**!

`windevui.conf` is an independent, non-commercial open-source project built on top of [`microsoft/WindowsDeveloperConfig`](https://github.com/microsoft/WindowsDeveloperConfig). It is not affiliated with or endorsed by Microsoft Corporation.

## Reporting Bugs & Feature Requests

- **UI, presets, community extras, or `windevui.conf`-specific issues:** Open an issue at <https://github.com/nulkode/windevui.conf/issues>. Include your Windows build (`winver`), PowerShell version (`$PSVersionTable.PSVersion`), and the relevant log from `%LOCALAPPDATA%\windevui.conf\logs\`.
- **Upstream `WindowsDeveloperConfig` workload issues:** If an issue reproduces in upstream Microsoft scripts directly, consider reporting it upstream at <https://github.com/microsoft/WindowsDeveloperConfig/issues>.

## Pull Requests

1. Fork <https://github.com/nulkode/windevui.conf> and create a feature branch from `main`.
2. Keep upstream Microsoft files under `src/` unmodified whenever possible so upstream merges stay conflict-free. Additive `windevui.conf` files live under:
   - `src/windows-dev-config/installer-ui.ps1`
   - `src/windows-dev-config/setup-gui.ps1`
   - `src/windows-dev-config/workloads/custom.ps1`
   - `src/windows-dev-config/steps/custom-extras.ps1`
   - `src/windows-dev-config/assets/icons/` & `src/windows-dev-config/assets/icons-wpf.xaml`
3. If you add a brand icon, use an official upstream SVG and document its source and license in [`src/windows-dev-config/assets/icons/ATTRIBUTIONS.md`](./src/windows-dev-config/assets/icons/ATTRIBUTIONS.md).
4. Test your PowerShell changes in both Windows PowerShell 5.1 and PowerShell 7+ where applicable.

## License

By contributing to `windevui.conf`, you agree that your contributions will be licensed under the repository's [MIT License](./LICENSE).
