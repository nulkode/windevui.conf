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
    # Let new processes pick up the removal immediately and refresh this session.
    if (-not ('DevConfigEnvironmentBroadcast' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class DevConfigEnvironmentBroadcast
{
    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern IntPtr SendMessageTimeout(
        IntPtr hWnd, uint msg, UIntPtr wParam, string lParam, uint flags, uint timeout, out UIntPtr result);
}
'@
    }
    $result = [UIntPtr]::Zero
    [void][DevConfigEnvironmentBroadcast]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$result)
    Update-DevConfigSessionPath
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

function Test-CustomBunManagedInstalled {
    $bunBin = Get-CustomBunBinDir
    $bunExe = Join-Path $bunBin 'bun.exe'
    if ((Test-Path -LiteralPath $bunExe -PathType Leaf) -and (Test-DevConfigUserPathEntry -Directory $bunBin)) {
        return $true
    }
    return $false
}

function Test-CustomBunInstalled {
    if (Test-CustomBunManagedInstalled) { return $true }
    # Another bun installation also counts, but a stale copy under our managed
    # folder only counts once that folder is actually on PATH.
    $managedPrefix = (Get-CustomBunBinDir).TrimEnd('\') + '\'
    foreach ($cmd in @(Get-Command 'bun.exe' -CommandType Application -ErrorAction SilentlyContinue)) {
        if ($cmd.Source -and -not $cmd.Source.StartsWith($managedPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Test-CustomBunRemoved {
    return (-not (Test-Path -LiteralPath (Get-CustomBunDir))) -and
        (-not (Test-DevConfigUserPathEntry -Directory (Get-CustomBunBinDir)))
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
    Update-DevConfigSessionPath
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

function Test-CustomFlutterManagedInstalled {
    $flutterBin = Get-CustomFlutterBinDir
    $flutterBat = Join-Path $flutterBin 'flutter.bat'
    if ((Test-Path -LiteralPath $flutterBat -PathType Leaf) -and (Test-DevConfigUserPathEntry -Directory $flutterBin)) {
        return $true
    }
    return $false
}

function Test-CustomFlutterInstalled {
    if (Test-CustomFlutterManagedInstalled) { return $true }
    $managedPrefix = (Get-CustomFlutterBinDir).TrimEnd('\') + '\'
    foreach ($cmd in @(Get-Command 'flutter.bat' -CommandType Application -ErrorAction SilentlyContinue)) {
        if ($cmd.Source -and -not $cmd.Source.StartsWith($managedPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Test-CustomFlutterRemoved {
    return (-not (Test-Path -LiteralPath (Get-CustomFlutterRoot))) -and
        (-not (Test-DevConfigUserPathEntry -Directory (Get-CustomFlutterBinDir)))
}

function Install-CustomFlutter {
    $feedUrl = 'https://storage.googleapis.com/flutter_infra_release/releases/releases_windows.json'
    Write-Host '  Querying official Google Flutter Windows release feed...' -ForegroundColor DarkGray
    $previousProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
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
            Invoke-DevConfigWebRequest -Parameters @{ Uri = $zipUrl; OutFile = $zipPath; TimeoutSec = 1800 }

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

            # Keep an existing SDK until the replacement is safely in place so a
            # failed update never leaves the machine without Flutter.
            $backupRoot = Join-Path (Split-Path -Parent $destRoot) ("flutter.previous-" + [guid]::NewGuid().ToString('N'))
            $stashed = $false
            try {
                if (Test-Path -LiteralPath $destRoot) {
                    Move-Item -LiteralPath $destRoot -Destination $backupRoot -ErrorAction Stop
                    $stashed = $true
                }
                try {
                    Move-Item -LiteralPath $extractedFlutter -Destination $destRoot -ErrorAction Stop
                } catch {
                    if ($stashed -and (Test-Path -LiteralPath $backupRoot) -and -not (Test-Path -LiteralPath $destRoot)) {
                        Move-Item -LiteralPath $backupRoot -Destination $destRoot -ErrorAction SilentlyContinue
                        $stashed = $false
                    }
                    throw
                }
                if ($stashed) {
                    Remove-Item -LiteralPath $backupRoot -Recurse -Force -ErrorAction SilentlyContinue
                    $stashed = $false
                }
            } finally {
                # If the new SDK is in place, don't leave a backup copy behind.
                if ($stashed -and (Test-Path -LiteralPath $destRoot) -and (Test-Path -LiteralPath $backupRoot)) {
                    Remove-Item -LiteralPath $backupRoot -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
            Add-DevConfigUserPathEntry -Directory (Get-CustomFlutterBinDir)
            Update-DevConfigSessionPath
        } finally {
            Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    } finally {
        $ProgressPreference = $previousProgress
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

function Test-CustomClassicContextMenuRemoved {
    return (-not (Test-Path -LiteralPath $Script:CustomClassicContextMenuRegRoot))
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
# Helpers for NVM, WSL Comfort Shell & Local AI scenarios
# ---------------------------------------------------------------------------
function Get-CustomRepoSrcRoot {
    # steps\ -> windows-dev-config\ -> src\
    $wdcDir = Split-Path -Parent $PSScriptRoot
    return (Split-Path -Parent $wdcDir)
}

function Get-CustomSignature {
    param([Parameter(Mandatory)] [string] $Text)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text))
    } finally {
        $sha.Dispose()
    }
    return (([BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant())
}

function Get-CustomCompletionStampPath {
    param([Parameter(Mandatory)] [string] $Name)
    $dir = Join-Path $env:LOCALAPPDATA 'windevui.conf\completed'
    $safe = $Name -replace '[^a-zA-Z0-9._-]', '_'
    return (Join-Path $dir "$safe.done")
}

function Set-CustomCompletionStamp {
    param(
        [Parameter(Mandatory)] [string] $Name,
        [string] $Signature = ''
    )
    $stamp = Get-CustomCompletionStampPath -Name $Name
    $dir = Split-Path -Parent $stamp
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $text = if ($Signature) { "$Signature`n$(Get-Date -Format 'o')" } else { Get-Date -Format 'o' }
    [System.IO.File]::WriteAllText($stamp, $text, [System.Text.UTF8Encoding]::new($false))
}

function Test-CustomCompletionStamp {
    param(
        [Parameter(Mandatory)] [string] $Name,
        [string] $Signature = ''
    )
    $stamp = Get-CustomCompletionStampPath -Name $Name
    if (-not (Test-Path -LiteralPath $stamp -PathType Leaf)) { return $false }
    if (-not $Signature) { return $true }
    try {
        $lines = [System.IO.File]::ReadAllLines($stamp)
        return ($lines.Count -gt 0 -and ([string]$lines[0]).Trim() -eq $Signature)
    } catch {
        return $false
    }
}

function Get-CustomNvmExe {
    Update-DevConfigSessionPath
    $nvmCmd = Get-Command 'nvm.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($nvmCmd) { return $nvmCmd.Source }
    $candidates = @(
        (Join-Path $env:APPDATA 'nvm\nvm.exe'),
        (Join-Path $env:LOCALAPPDATA 'nvm\nvm.exe'),
        (Join-Path $env:ProgramFiles 'nvm\nvm.exe')
    )
    return ($candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | Select-Object -First 1)
}

function Test-CustomNvmNodeLts {
    $nvmExe = Get-CustomNvmExe
    if (-not $nvmExe) { return $false }
    try {
        $result = Invoke-DevConfigNativeCommand -FilePath $nvmExe -Arguments @('current') -TimeoutSeconds 60
    } catch {
        return $false
    }
    if ($null -eq $result -or $result.ExitCode -ne 0) { return $false }
    $lines = @(([string]$result.Output) -split '\r?\n' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $activeVersion = @($lines | Where-Object { $_ -match '^v?\d+(\.\d+)+$' }) | Select-Object -First 1
    if (-not $activeVersion) { return $false }
    $npm = Get-Command 'npm.cmd' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    return ($null -ne $npm)
}

function Install-CustomNvmNodeLts {
    $nvmExe = Get-CustomNvmExe
    if (-not $nvmExe) {
        throw 'nvm.exe not found on PATH after installing nvm for Windows.'
    }
    $r1 = Invoke-DevConfigNativeCommand -FilePath $nvmExe -Arguments @('install', 'lts') -TimeoutSeconds 600
    if ($r1.ExitCode -ne 0) {
        Write-Host $r1.Output
        throw "nvm install lts failed with exit code $($r1.ExitCode)."
    }
    $r2 = Invoke-DevConfigNativeCommand -FilePath $nvmExe -Arguments @('use', 'lts') -TimeoutSeconds 120
    if ($r2.ExitCode -ne 0) {
        Write-Host $r2.Output
        throw "nvm use lts failed with exit code $($r2.ExitCode)."
    }
    Update-DevConfigSessionPath
}

function Get-CustomWslDistros {
    if (-not (Get-Command 'wsl.exe' -CommandType Application -ErrorAction SilentlyContinue)) {
        return @()
    }
    $previousUtf8 = [Environment]::GetEnvironmentVariable('WSL_UTF8', 'Process')
    try {
        [Environment]::SetEnvironmentVariable('WSL_UTF8', '1', 'Process')
        $result = Invoke-DevConfigNativeCommand -FilePath 'wsl.exe' -Arguments @('--list', '--quiet') -TimeoutSeconds 60
        if ($null -eq $result -or $result.ExitCode -ne 0) { return @() }
        return @(([string]$result.Output) -split '\r?\n' |
            ForEach-Object { ($_ -replace "`0", '').Trim() } |
            Where-Object { $_ })
    } catch {
        return @()
    } finally {
        [Environment]::SetEnvironmentVariable('WSL_UTF8', $previousUtf8, 'Process')
    }
}

function Get-CustomWslComfortDistro {
    param([hashtable] $Options = @{})
    $wanted = if ($Options -and $Options.ContainsKey('Distro') -and $Options['Distro']) { [string]$Options['Distro'] } else { '' }
    $distros = @(Get-CustomWslDistros)
    if ($wanted) {
        if ($wanted -notlike 'Ubuntu*') { return $null }
        if ($distros -contains $wanted) { return $wanted }
        return $null
    }
    return ($distros | Where-Object { $_ -like 'Ubuntu*' } | Select-Object -First 1)
}

function Get-CustomWslComfortSignature {
    param([hashtable] $Options = @{})
    $parts = foreach ($key in @('Distro', 'Shell', 'NoPrompt', 'NoTools', 'NoBrew', 'NoShims')) {
        $value = if ($Options -and $Options.ContainsKey($key)) { $Options[$key] } else { $null }
        if ($value -is [bool]) { $value = [string]$value }
        "$key=$([string]$value)"
    }
    return (Get-CustomSignature -Text (@($parts) -join '|'))
}

function Get-CustomWslComfortFragmentFiles {
    $fragmentsDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\ComfortShell'
    if (-not (Test-Path -LiteralPath $fragmentsDir)) { return @() }
    return @(Get-ChildItem -LiteralPath $fragmentsDir -Filter 'comfort-shell-*.fragment.json' -File -ErrorAction SilentlyContinue)
}

function Get-CustomWslComfortFontRegistryMatches {
    $regPath = 'HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts'
    $props = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
    if (-not $props) { return @() }
    $names = @()
    foreach ($prop in $props.PSObject.Properties) {
        if ($prop.Name -in @('PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider')) { continue }
        $value = [string]$prop.Value
        if ($value -like '*\CascadiaCodeNF.ttf' -or $value -like '*\CascadiaMonoNF.ttf') {
            $names += $prop.Name
        }
    }
    return $names
}

function Test-CustomWslComfortState {
    param([hashtable] $Options = @{})
    $distro = Get-CustomWslComfortDistro -Options $Options
    if (-not $distro) { return $false }

    $shell = if ($Options -and $Options.ContainsKey('Shell') -and [string]$Options['Shell'] -eq 'bash') { 'bash' } else { 'zsh' }
    $rcName = if ($shell -eq 'bash') { '.bashrc' } else { '.zshrc' }
    # Keep the probe free of double quotes so Windows PowerShell 5.1 passes it as one argument.
    $probe = "if grep -qs '# >>> comfort-shell >>>' ~/$rcName /etc/skel/$rcName; then echo COMFORT_SHELL_OK; fi"

    $previousUtf8 = [Environment]::GetEnvironmentVariable('WSL_UTF8', 'Process')
    try {
        [Environment]::SetEnvironmentVariable('WSL_UTF8', '1', 'Process')
        $probeResult = Invoke-DevConfigNativeCommand -FilePath 'wsl.exe' `
            -Arguments @('-d', $distro, '--', 'bash', '--noprofile', '--norc', '-c', $probe) -TimeoutSeconds 120
    } catch {
        return $false
    } finally {
        [Environment]::SetEnvironmentVariable('WSL_UTF8', $previousUtf8, 'Process')
    }
    if ($null -eq $probeResult -or $probeResult.ExitCode -ne 0) { return $false }
    if ((([string]$probeResult.Output) -replace "`0", '') -notmatch 'COMFORT_SHELL_OK') { return $false }

    $slug = (($distro -replace '[^a-zA-Z0-9]+', '-').Trim('-')).ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($slug)) { $slug = 'default' }
    $fragmentFile = Join-Path (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\ComfortShell') "comfort-shell-$slug.fragment.json"
    if (-not (Test-Path -LiteralPath $fragmentFile -PathType Leaf)) { return $false }
    try {
        $fragment = Get-Content -LiteralPath $fragmentFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $matchingProfile = @($fragment.profiles | Where-Object {
            $_.PSObject.Properties['commandline'] -and [string]$_.commandline -eq "wsl.exe -d $distro"
        })
        if ($matchingProfile.Count -eq 0) { return $false }
    } catch {
        return $false
    }

    $fontsDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
    $regValueNames = @()
    $props = Get-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts' -ErrorAction SilentlyContinue
    if ($props) {
        $regValueNames = @($props.PSObject.Properties |
            Where-Object { $_.Name -notin @('PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider') } |
            ForEach-Object { [string]$_.Value })
    }
    foreach ($fontFile in @('CascadiaCodeNF.ttf', 'CascadiaMonoNF.ttf')) {
        if (-not (Test-Path -LiteralPath (Join-Path $fontsDir $fontFile) -PathType Leaf)) { return $false }
        if (@($regValueNames | Where-Object { $_ -like "*$fontFile" }).Count -eq 0) { return $false }
    }
    return $true
}

function Remove-CustomWslComfort {
    foreach ($fragment in @(Get-CustomWslComfortFragmentFiles)) {
        Remove-Item -LiteralPath $fragment.FullName -Force -ErrorAction SilentlyContinue
    }
    $fragmentsDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\ComfortShell'
    if ((Test-Path -LiteralPath $fragmentsDir) -and
        @(Get-ChildItem -LiteralPath $fragmentsDir -Force -ErrorAction SilentlyContinue).Count -eq 0) {
        Remove-Item -LiteralPath $fragmentsDir -Force -ErrorAction SilentlyContinue
    }
    foreach ($settingsPath in @(
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'),
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json'),
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminalCanary_8wekyb3d8bbwe\LocalState\settings.json'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\settings.json')
    )) {
        if (Test-Path -LiteralPath $settingsPath) {
            try { (Get-Item -LiteralPath $settingsPath).LastWriteTime = Get-Date } catch {}
        }
    }

    $regPath = 'HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts'
    foreach ($name in @(Get-CustomWslComfortFontRegistryMatches)) {
        Remove-ItemProperty -Path $regPath -Name $name -ErrorAction SilentlyContinue
    }
    $fontsDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
    foreach ($fontFile in @('CascadiaCodeNF.ttf', 'CascadiaMonoNF.ttf')) {
        $path = Join-Path $fontsDir $fontFile
        if (Test-Path -LiteralPath $path) {
            Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        }
    }
    Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce' -Name 'ComfortShellResume' -ErrorAction SilentlyContinue
    $stamp = Get-CustomCompletionStampPath -Name 'wsl-comfort'
    if (Test-Path -LiteralPath $stamp) {
        Remove-Item -LiteralPath $stamp -Force -ErrorAction SilentlyContinue
    }
}

function Test-CustomWslComfortRemoved {
    if (@(Get-CustomWslComfortFragmentFiles).Count -gt 0) { return $false }
    if (@(Get-CustomWslComfortFontRegistryMatches).Count -gt 0) { return $false }
    $fontsDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
    foreach ($fontFile in @('CascadiaCodeNF.ttf', 'CascadiaMonoNF.ttf')) {
        if (Test-Path -LiteralPath (Join-Path $fontsDir $fontFile)) { return $false }
    }
    if (Test-Path -LiteralPath (Get-CustomCompletionStampPath -Name 'wsl-comfort')) { return $false }
    $runOnce = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce' -ErrorAction SilentlyContinue
    if ($runOnce -and $runOnce.PSObject.Properties['ComfortShellResume']) { return $false }
    return $true
}

function Get-CustomAiScenarioSignature {
    param([Parameter(Mandatory)] [hashtable] $Item)
    $parts = @("id=$([string]$Item['Id'])")
    foreach ($key in @('Backend', 'Runtime', 'RequireTriton')) {
        $value = if ($Item.ContainsKey($key)) { $Item[$key] } else { $null }
        if ($value -is [bool]) { $value = [string]$value }
        $parts += "$key=$([string]$value)"
    }
    return (Get-CustomSignature -Text ($parts -join '|'))
}

$Script:CustomWingetInitialized = $false
# APPINSTALLER_CLI_ERROR_ADMIN_CONTEXT_ACTION_PROHIBITED (0x8A15007D):
# WinGet 1.29+ blocks elevated processes from modifying user-scope/portable installs.
$Script:CustomWingetAdminProhibited = -1978335107
$Script:CustomWingetPackages = @(
    @{ Name = 'ClaudeCode'; DisplayName = 'Claude Code';  Id = 'Anthropic.ClaudeCode'; Large = $false }
    @{ Name = 'Codex';      DisplayName = 'Codex CLI';    Id = 'OpenAI.Codex';         Large = $false }
    @{ Name = 'OpenCode';   DisplayName = 'OpenCode CLI'; Id = 'Anomaly.OpenCode';     Large = $false }
    @{ Name = 'T3Code';     DisplayName = 'T3 Code';      Id = 'T3Tools.T3Code';       Large = $false }
    @{ Name = 'Cursor';     DisplayName = 'Cursor';       Id = 'Anysphere.Cursor';     Large = $true  }
    @{ Name = 'Zed';        DisplayName = 'Zed';          Id = 'ZedIndustries.Zed';    Large = $false }
)

function Initialize-CustomWinget {
    if ($Script:CustomWingetInitialized) { return }
    Initialize-DevConfigWinGet
    try {
        Confirm-DevConfigWinGetReady
    } catch {
        if (-not $Script:DevConfigWingetSourceFailure) { throw }
        Write-Host "  $Script:DevConfigWingetSourceFailure" -ForegroundColor Yellow
    }
    $Script:CustomWingetInitialized = $true
}

function Test-CustomWingetAdminProhibitedException {
    param(
        [AllowNull()] [Exception] $Exception
    )
    $current = $Exception
    while ($null -ne $current) {
        if ($current.HResult -eq $Script:CustomWingetAdminProhibited) {
            return $true
        }
        $current = $current.InnerException
    }
    return $false
}

function Invoke-CustomWingetElevatedOperation {
    param(
        [Parameter(Mandatory)] [string] $Id,
        [Parameter(Mandatory)] [ValidateSet('install', 'upgrade')] [string] $Operation
    )

    Invoke-DevConfigRetry -Name "winget $Operation $Id" -ShouldRetry {
        param($Failure)
        (-not $Script:DevConfigWingetSourceFailure) -and
            (-not (Test-CustomWingetAdminProhibitedException -Exception $Failure.Exception))
    } -ScriptBlock {
        Invoke-DevConfigWingetSourceOperation -Name "winget $Operation $Id" -ScriptBlock {
            if ($Script:DevConfigWinGetMode -eq 'Cli') {
                $arguments = if ($Operation -eq 'upgrade') {
                    Get-DevConfigWingetUpgradeArguments -Id $Id -DisableInteractivity
                } else {
                    Get-DevConfigWingetInstallArguments -Id $Id -DisableInteractivity
                }
                $r = Invoke-DevConfigWingetCli -Arguments $arguments
                if ($r.ExitCode -ne 0 -and $r.ExitCode -ne $Script:DevConfigWingetNoUpgrade) {
                    throw [Runtime.InteropServices.COMException]::new("winget $Operation $Id failed with exit code $($r.ExitCode)", $r.ExitCode)
                }
                return
            }

            $result = if ($Operation -eq 'upgrade') {
                Update-WinGetPackage -Id $Id -Source winget -Mode Silent -MatchOption EqualsCaseInsensitive -ErrorAction Stop
            } else {
                Install-WinGetPackage -Id $Id -Source winget -Mode Silent -MatchOption EqualsCaseInsensitive -ErrorAction Stop
            }
            if (-not $result.Succeeded() -and $result.Status -ne 'NoApplicableUpgrade') {
                throw [InvalidOperationException]::new("winget $Operation $Id failed: $($result.ErrorMessage())", $result.ExtendedErrorCode)
            }
        }
    }
}

function Get-CustomWingetExePath {
    $wingetCmd = Get-Command 'winget.exe' -CommandType Application -ErrorAction Stop | Select-Object -First 1
    return $wingetCmd.Source
}

function Invoke-CustomWingetUnelevatedOperation {
    param(
        [Parameter(Mandatory)] [string] $Id,
        [Parameter(Mandatory)] [ValidateSet('install', 'upgrade')] [string] $Operation
    )

    $wingetExe = Get-CustomWingetExePath
    $arguments = if ($Operation -eq 'upgrade') {
        Get-DevConfigWingetUpgradeArguments -Id $Id -DisableInteractivity
    } else {
        Get-DevConfigWingetInstallArguments -Id $Id -DisableInteractivity
    }

    Invoke-DevConfigWingetSourceOperation -Name "unelevated winget $Operation $Id" -ScriptBlock {
        $result = Invoke-DevConfigUnelevatedCommand -FilePath $wingetExe -Arguments $arguments -TimeoutSeconds 1800
        if ($null -eq $result.ExitCode -or ($result.ExitCode -ne 0 -and $result.ExitCode -ne $Script:DevConfigWingetNoUpgrade)) {
            $detail = ([string]$result.Output).Trim()
            $message = if ($detail) {
                "unelevated winget $Operation $Id failed with exit code $($result.ExitCode): $detail"
            } else {
                "unelevated winget $Operation $Id failed with exit code $($result.ExitCode)"
            }
            $code = if ($null -ne $result.ExitCode) { [int]$result.ExitCode } else { 1 }
            throw [Runtime.InteropServices.COMException]::new($message, $code)
        }
    }
}

function Ensure-CustomWingetPackage {
    param(
        [Parameter(Mandatory)] [string] $Id,
        [switch] $Large
    )

    Initialize-CustomWinget
    $state = Get-DevConfigWingetPackageState -Id $Id
    if ($state.State -eq 'Current') {
        return
    }

    $operation = switch ($state.State) {
        'UpgradeAvailable' { 'upgrade' }
        'Absent'           { 'install' }
        default            { throw "Unknown WinGet package state '$($state.State)' for '$Id'." }
    }

    if ($Large) {
        Write-Host '  (Large download -- several quiet minutes here are normal.)' -ForegroundColor DarkGray
    }

    try {
        Invoke-CustomWingetElevatedOperation -Id $Id -Operation $operation
    } catch {
        if ((Test-CustomWingetAdminProhibitedException -Exception $_.Exception) -and (Test-DevConfigIsAdmin)) {
            Write-Host "  WinGet prohibits elevated $operation for $Id (0x8A15007D); retrying in non-elevated user context..." -ForegroundColor Yellow
            Invoke-CustomWingetUnelevatedOperation -Id $Id -Operation $operation
        } else {
            throw
        }
    }

    Wait-DevConfigWingetPackageSettled -Id $Id
    Update-DevConfigSessionPath
}

function Invoke-CustomExtrasPhase {
    param(
        [hashtable] $WslComfortOptions = @{},
        [hashtable[]] $AiScenarios = @()
    )

    if ($Script:DevConfigAction -eq 'Uninstall') {
        $steps = @(
            New-DevConfigStep -Name 'Bun' -Description 'Uninstall Bun (~/.bun and PATH)' -BestEffort `
                -Check { Test-CustomBunRemoved } `
                -Apply { Uninstall-CustomBun }
            New-DevConfigStep -Name 'Flutter' -Description 'Uninstall Flutter SDK (%LOCALAPPDATA%\flutter and PATH)' -BestEffort `
                -Check { Test-CustomFlutterRemoved } `
                -Apply { Uninstall-CustomFlutter }
            foreach ($pkg in $Script:CustomWingetPackages) {
                New-DevConfigStep -Name $pkg.Name -Description "Uninstall $($pkg.DisplayName) ($($pkg.Id))" -BestEffort `
                    -Check { param($Id) Invoke-DevConfigPackageCleanup -Ids @($Id) -CheckOnly } `
                    -Apply { param($Id) Invoke-DevConfigPackageCleanup -Ids @($Id) } `
                    -ArgumentList @($pkg.Id)
            }
            New-DevConfigStep -Name 'ClassicContextMenu' -Description 'Restore Windows 11 modern right-click context menu' -BestEffort `
                -Check { Test-CustomClassicContextMenuRemoved } `
                -Apply { Remove-CustomClassicContextMenu }
            New-DevConfigStep -Name 'WslComfortShell' -Description 'Remove WSL Comfort Shell Terminal profile, fonts, and resume entry' -BestEffort `
                -Check { Test-CustomWslComfortRemoved } `
                -Apply { Remove-CustomWslComfort }
        )
        Invoke-DevConfigSteps -Steps $steps
        return
    }

    $wslComfortSignature = Get-CustomWslComfortSignature -Options $WslComfortOptions
    $steps = @(
        New-DevConfigStep -Name 'Bun' -Description 'Install Bun via official installer (https://bun.sh/install.ps1)' -BestEffort `
            -Check { Test-CustomBunInstalled } `
            -Apply { Install-CustomBun }
        New-DevConfigStep -Name 'Flutter' -Description 'Install latest stable Flutter SDK from Google releases' -BestEffort `
            -Check { Test-CustomFlutterInstalled } `
            -Apply { Install-CustomFlutter }
        foreach ($pkg in $Script:CustomWingetPackages) {
            New-DevConfigStep -Name $pkg.Name -Description "winget install $($pkg.Id)" -BestEffort `
                -Check {
                    param($Id)
                    Initialize-CustomWinget
                    Test-DevConfigWingetPackageInstalled -Id $Id
                } `
                -Apply {
                    param($Id, $Large)
                    Ensure-CustomWingetPackage -Id $Id -Large:$Large
                } `
                -ArgumentList @($pkg.Id, [bool]$pkg.Large)
        }
        New-DevConfigStep -Name 'ClassicContextMenu' -Description 'Enable classic Windows 10 right-click context menu' -BestEffort `
            -Check { Test-CustomClassicContextMenu } `
            -Apply { Set-CustomClassicContextMenu }
        New-DevConfigStep -Name 'WslComfortShell' -Description 'Configure WSL Comfort Shell (zsh/bash, Starship, CLI tools)' -BestEffort `
            -Check {
                param($Opts, $Signature)
                if (-not (Test-CustomCompletionStamp -Name 'wsl-comfort' -Signature $Signature)) { return $false }
                return (Test-CustomWslComfortState -Options $Opts)
            } `
            -Apply {
                param($Opts, $Signature)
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
                if (-not (Test-CustomWslComfortState -Options $Opts)) {
                    throw 'WSL Comfort setup did not complete. WSL may need a reboot or distro setup may have stopped; run setup again.'
                }
                Set-CustomCompletionStamp -Name 'wsl-comfort' -Signature $Signature
            } `
            -ArgumentList @($WslComfortOptions, $wslComfortSignature)

        New-DevConfigStep -Name 'NvmNodeLts' -Description 'Install & activate Node.js LTS via nvm' `
            -Check { Test-CustomNvmNodeLts } `
            -Apply { Install-CustomNvmNodeLts }
    )

    foreach ($scenario in $AiScenarios) {
        if (-not $scenario -or -not $scenario['Id']) { continue }
        $scenarioId = [string]$scenario['Id']
        $stepName = "Ai_$($scenarioId -replace '[^a-zA-Z0-9]', '_')"
        $stampName = "ai-$scenarioId"
        $scenarioSignature = Get-CustomAiScenarioSignature -Item $scenario
        $steps += New-DevConfigStep -Name $stepName -Description "Install AI workload: $scenarioId" -BestEffort `
            -Check {
                param($Item, $Stamp, $Signature)
                Test-CustomCompletionStamp -Name $Stamp -Signature $Signature
            } `
            -Apply {
                param($Item, $Stamp, $Signature)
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
                Set-CustomCompletionStamp -Name $Stamp -Signature $Signature
            } `
            -ArgumentList @($scenario, $stampName, $scenarioSignature)
    }

    Invoke-DevConfigSteps -Steps $steps
}
