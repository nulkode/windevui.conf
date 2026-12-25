<#
.SYNOPSIS
  Entry point for windevui.conf.

.EXAMPLE
  irm https://github.com/nulkode/windevui.conf/raw/main/setup.ps1 | iex
#>

$ErrorActionPreference = 'Stop'

$localLauncher = if ($PSScriptRoot) {
    Join-Path $PSScriptRoot 'src\windows-dev-config\setup-gui.ps1'
} else {
    $null
}

if ($localLauncher -and (Test-Path -LiteralPath $localLauncher -PathType Leaf)) {
    & $localLauncher @args
    return
}

[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$script = Invoke-RestMethod -Uri 'https://raw.githubusercontent.com/nulkode/windevui.conf/main/src/windows-dev-config/setup-gui.ps1' -UseBasicParsing
& ([scriptblock]::Create($script)) @args
