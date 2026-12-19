<#
.SYNOPSIS
  Launcher for windevui.conf (works both from a local clone and via irm | iex).

.EXAMPLE
  # One-liner on any Windows 11 machine:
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

# Resolve local installer-ui.ps1 when running from a clone.
$localUi = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'installer-ui.ps1' } else { $null }

if (-not $localUi -or -not (Test-Path -LiteralPath $localUi)) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $installBase = Join-Path $env:LOCALAPPDATA 'windevui.conf'
    $zipPath = Join-Path $env:TEMP "windevui-$Ref.zip"
    $extractTmp = Join-Path $env:TEMP ("windevui-extract-" + [guid]::NewGuid().ToString('N'))

    Write-Host "Downloading windevui.conf ($Repo @ $Ref)..." -ForegroundColor Cyan
    $zipUrl = "https://github.com/$Repo/archive/refs/heads/$Ref.zip"
    Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing

    Expand-Archive -Path $zipPath -DestinationPath $extractTmp -Force
    $topDir = Get-ChildItem -LiteralPath $extractTmp -Directory | Select-Object -First 1
    if (-not $topDir) {
        throw 'Downloaded archive did not contain a repository folder.'
    }

    if (Test-Path -LiteralPath $installBase) {
        Remove-Item -LiteralPath $installBase -Recurse -Force
    }
    New-Item -ItemType Directory -Path $installBase -Force | Out-Null
    Copy-Item -Path (Join-Path $topDir.FullName 'src') -Destination $installBase -Recurse -Force

    Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $extractTmp -Recurse -Force -ErrorAction SilentlyContinue

    $localUi = Join-Path $installBase 'src\windows-dev-config\installer-ui.ps1'
}

if (-not (Test-Path -LiteralPath $localUi)) {
    throw "Could not locate installer-ui.ps1 at '$localUi'."
}

$pwshCmd = Get-Command 'pwsh.exe' -ErrorAction SilentlyContinue
$shellExe = if ($pwshCmd) { $pwshCmd.Source } else { Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe' }

$argsList = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $localUi, '-Action', $Action)
if ($ConfigFile) { $argsList += @('-ConfigFile', $ConfigFile) }
if ($Silent)     { $argsList += '-Silent' }

Write-Host 'Launching windevui.conf...' -ForegroundColor Cyan
Start-Process -FilePath $shellExe -ArgumentList $argsList -WorkingDirectory (Split-Path -Parent $localUi)
