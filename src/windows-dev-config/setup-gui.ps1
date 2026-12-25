<#
.SYNOPSIS
  Launcher for windevui.conf (works both from a local clone and via irm | iex).

.EXAMPLE
  # One-liner on any fresh Windows 11 machine (works in Windows PowerShell 5.1 or PowerShell 7):
  irm https://raw.githubusercontent.com/nulkode/windevui.conf/main/src/windows-dev-config/setup-gui.ps1 | iex

.EXAMPLE
  # From a local clone:
  .\src\windows-dev-config\setup-gui.ps1
#>

[CmdletBinding()]
param(
    [string] $Repo = 'nulkode/windevui.conf',
    [string] $Ref = 'main',
    [string] $ConfigFile,
    [ValidateSet('Full', 'Uninstall')] [string] $Action = 'Full',
    [switch] $Silent
)

$ErrorActionPreference = 'Stop'

function Format-LauncherArgument {
    param([Parameter(Mandatory)] [AllowEmptyString()] [string] $Value)
    if ($Value -eq '') { return '""' }
    if ($Value -notmatch '[\s"]') { return $Value }
    $escaped = $Value -replace '(\\*)"', '$1$1\"'
    $escaped = $escaped -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}

function Get-RealPwshExe {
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
            if ($item -and $item.Length -gt 0) { return $item.FullName }
        }
    }
    return $null
}

# Keep this launcher self-contained: it is also executed directly via irm | iex.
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

# Resolve local installer-ui.ps1 when running from a clone.
$localUi = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'installer-ui.ps1' } else { $null }

if (-not $localUi -or -not (Test-Path -LiteralPath $localUi)) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $installBase = Join-Path $env:LOCALAPPDATA 'windevui.conf'
    $srcDest     = Join-Path $installBase 'src'
    $savedSel    = Join-Path $srcDest 'windows-dev-config\windevui-selection.json'
    $selBackup   = $null
    if (Test-Path -LiteralPath $savedSel -PathType Leaf) {
        $selBackup = [System.IO.File]::ReadAllText($savedSel, [System.Text.Encoding]::UTF8)
    }

    $zipPath    = Join-Path $env:TEMP ("windevui-$Ref-" + [guid]::NewGuid().ToString('N') + '.zip')
    $extractTmp = Join-Path $env:TEMP ("windevui-extract-" + [guid]::NewGuid().ToString('N'))

    Write-Host "Downloading windevui.conf ($Repo @ $Ref)..." -ForegroundColor Cyan
    $zipUrl = "https://github.com/$Repo/archive/refs/heads/$Ref.zip"
    try {
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing -TimeoutSec 120
        Expand-Archive -LiteralPath $zipPath -DestinationPath $extractTmp -Force
        $topDir = Get-ChildItem -LiteralPath $extractTmp -Directory | Select-Object -First 1
        if (-not $topDir) {
            throw 'Downloaded archive did not contain a repository folder.'
        }

        New-Item -ItemType Directory -Path $installBase -Force | Out-Null
        # Archive any existing run logs before refreshing src\ so logs are never lost.
        $wdcOld = Join-Path $srcDest 'windows-dev-config'
        if (Test-Path -LiteralPath $wdcOld) {
            $logsDir = Join-Path $installBase 'logs'
            $oldLogs = @(Get-ChildItem -LiteralPath $wdcOld -Filter '*-log.txt' -File -ErrorAction SilentlyContinue)
            if ($oldLogs.Count -gt 0) {
                New-Item -ItemType Directory -Path $logsDir -Force | Out-Null
                foreach ($logFile in $oldLogs) {
                    $stamp = $logFile.LastWriteTime.ToString('yyyyMMdd-HHmmss')
                    $destName = "$($logFile.BaseName)-$stamp.txt"
                    Copy-Item -LiteralPath $logFile.FullName -Destination (Join-Path $logsDir $destName) -Force -ErrorAction SilentlyContinue
                    Copy-Item -LiteralPath $logFile.FullName -Destination (Join-Path $logsDir 'latest.txt') -Force -ErrorAction SilentlyContinue
                }
            }
        }
        # Replace only src\, preserving cached lib\, logs\, and completion stamps.
        # Guard against overwriting an active setup worker's scripts/selection/log.
        $workerActive = $false
        $setupMutex = $null
        try {
            $setupMutex = [System.Threading.Mutex]::OpenExisting('Global\WindowsDevConfigSetup')
            $acquired = $false
            try { $acquired = $setupMutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $acquired = $true }
            if ($acquired) {
                try { $setupMutex.ReleaseMutex() } catch {}
            } else {
                $workerActive = $true
            }
        } catch [System.UnauthorizedAccessException] {
            $workerActive = $true
        } catch {
            $workerActive = $false
        } finally {
            if ($setupMutex) { $setupMutex.Dispose() }
        }

        if ($workerActive -and (Test-Path -LiteralPath (Join-Path $srcDest 'windows-dev-config\installer-ui.ps1'))) {
            Write-Host 'A setup run is currently in progress; keeping active local files and attaching UI...' -ForegroundColor Yellow
        } else {
            if (Test-Path -LiteralPath $srcDest) {
                Remove-Item -LiteralPath $srcDest -Recurse -Force
            }
            Copy-Item -LiteralPath (Join-Path $topDir.FullName 'src') -Destination $installBase -Recurse -Force

            if ($null -ne $selBackup) {
                [System.IO.File]::WriteAllText($savedSel, $selBackup, [System.Text.UTF8Encoding]::new($false))
            }
        }
    } finally {
        Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $extractTmp -Recurse -Force -ErrorAction SilentlyContinue
    }

    $localUi = Join-Path $srcDest 'windows-dev-config\installer-ui.ps1'
}

if (-not (Test-Path -LiteralPath $localUi)) {
    throw "Could not locate installer-ui.ps1 at '$localUi'."
}

$pwsh = Get-RealPwshExe
$shellExe = if ($pwsh) { $pwsh } else { Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' }

$rawArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $localUi, '-Action', $Action)
if ($ConfigFile) { $rawArgs += @('-ConfigFile', $ConfigFile) }
if ($Silent)     { $rawArgs += '-Silent' }

$argString = ($rawArgs | ForEach-Object { Format-LauncherArgument $_ }) -join ' '

Write-Host 'Launching windevui.conf...' -ForegroundColor Cyan
Start-WindevuiPowerShell -FilePath $shellExe -ArgumentList $argString -WorkingDirectory (Split-Path -Parent $localUi)
