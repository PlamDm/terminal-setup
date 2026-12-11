#requires -Version 5.1
param([string] $ActivationFile, [string] $ExpectedDirectoriesBase64, [string] $PathDepth = '1')
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$separator = [IO.Path]::PathSeparator
$originalProcessPath = $env:PATH
$originalUserPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$originalPathDepth = $env:PD_PLAYGROUND_PATH_DEPTH
try {
    $existing = 'existing-one' + $separator + 'existing-two'
    $expectedDirectoriesJson = [Text.Encoding]::UTF8.GetString(
        [Convert]::FromBase64String($ExpectedDirectoriesBase64))
    $expectedDirectories = @()
    foreach ($directory in (ConvertFrom-Json -InputObject $expectedDirectoriesJson)) {
        $directory = [string] $directory
        if ($separator -eq ';') { $directory = [IO.Path]::GetFullPath($directory) }
        $expectedDirectories += $directory
    }
    $expectedPath = $expectedDirectories -join $separator
    $env:PD_PLAYGROUND_PATH_DEPTH = $PathDepth
    $env:PATH = $expectedPath + $separator + $existing + $separator + $expectedPath
    . $ActivationFile
    . $ActivationFile
    if ($env:PATH -cne ($existing + $separator + $expectedPath)) {
        throw "Extra activation did not preserve existing priority or remove duplicate entries. Actual PATH: $env:PATH"
    }
    if ([Environment]::GetEnvironmentVariable('Path', 'User') -cne $originalUserPath) {
        throw 'Extra activation changed the persistent user PATH.'
    }
} finally {
    $env:PATH = $originalProcessPath
    $env:PD_PLAYGROUND_PATH_DEPTH = $originalPathDepth
}
Write-Host 'PowerShell manual activation passed.'
