<#
.SYNOPSIS
    Compiles SSL-TLS-CERT-Tool.ps1 to SSL-TLS-CERT-Tool.exe with PS2EXE.
    The version is read from $AppVersion in the script.
#>

$source = Join-Path $PSScriptRoot 'SSL-TLS-CERT-Tool.ps1'
$target = Join-Path $PSScriptRoot 'SSL-TLS-CERT-Tool.exe'

if (-not (Get-Module -ListAvailable ps2exe)) {
    Install-Module ps2exe -Scope CurrentUser -Force
}
Import-Module ps2exe

$script = Get-Content $source -Raw
$version = [regex]::Match($script, "\`$AppVersion\s*=\s*'([\d.]+)'").Groups[1].Value
if (-not $version) { throw "`$AppVersion not found in $source" }
$author = [regex]::Match($script, "\`$AppAuthor\s*=\s*'([^']+)'").Groups[1].Value
if (-not $author) { throw "`$AppAuthor not found in $source" }

$params = @{
    inputFile   = $source
    outputFile  = $target
    noConsole   = $true
    STA         = $true
    DPIAware    = $true
    title       = 'SSL/TLS - CERT-Tool'
    description = 'SSL/TLS - CERT-Tool'
    company     = $author
    product     = 'SSL/TLS - CERT-Tool'
    version     = $version
    iconFile    = Join-Path $PSScriptRoot 'logo.ico'
}
Invoke-ps2exe @params
