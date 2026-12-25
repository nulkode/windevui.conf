# Security Policy

`windevui.conf` is an independent open-source project and is **not affiliated with Microsoft Corporation**.

## Reporting a Vulnerability

- **For `windevui.conf` code (GUI, custom workload, community extras, landing page):** Please report security concerns via [GitHub Security Advisories](https://github.com/nulkode/windevui.conf/security/advisories/new) on `nulkode/windevui.conf` (or open an issue if it is a non-sensitive bug). Reports are handled on a best-effort basis.
- **For upstream `microsoft/WindowsDeveloperConfig` scripts:** Please follow Microsoft's security reporting guidance at [https://aka.ms/SECURITY.md](https://aka.ms/SECURITY.md).

## Running Elevated Scripts Safely

`windevui.conf` executes PowerShell scripts with elevated privileges, modifies Windows settings, and downloads/installs third-party packages. Always inspect scripts before running `irm ... | iex` and review your selected workloads and settings before applying changes.
