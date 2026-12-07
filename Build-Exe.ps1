<#
.SYNOPSIS
    Compiles TLS-CERT-Tool.ps1 to TLS-CERT-Tool.exe with PS2EXE.
    The version is read from $AppVersion in the script.
#>

$source = Join-Path $PSScriptRoot 'TLS-CERT-Tool.ps1'
$target = Join-Path $PSScriptRoot 'TLS-CERT-Tool.exe'

# Pinned to the reviewed version so the build does not pick up an unknown gallery release
$ps2exeVersion = '1.0.18'
if (-not (Get-Module -ListAvailable ps2exe | Where-Object Version -eq $ps2exeVersion)) {
    Install-Module ps2exe -RequiredVersion $ps2exeVersion -Scope CurrentUser -Force
}
Import-Module ps2exe -RequiredVersion $ps2exeVersion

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
    title       = 'TLS-CERT-Tool'
    description = 'TLS-CERT-Tool'
    company     = $author
    product     = 'TLS-CERT-Tool'
    version     = $version
    iconFile    = Join-Path $PSScriptRoot 'logo.ico'
}
Invoke-ps2exe @params
