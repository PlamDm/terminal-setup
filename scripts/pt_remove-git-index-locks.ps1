[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter()]
    [string] $Path = (Get-Location).Path
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$rootPath = [IO.Path]::GetFullPath($Path)
if (-not (Test-Path -LiteralPath $rootPath -PathType Container)) {
    throw "Search path is not a directory: $rootPath"
}

$gitDirectories = @(
    Get-ChildItem -LiteralPath $rootPath -Directory -Filter '.git' -Force -Recurse -ErrorAction Stop
)
if ((Split-Path -Leaf $rootPath) -ieq '.git') {
    $gitDirectories = @((Get-Item -LiteralPath $rootPath -Force)) + $gitDirectories
}

$lockFiles = @(
    foreach ($gitDirectory in $gitDirectories) {
        Get-ChildItem -LiteralPath $gitDirectory.FullName -File -Filter 'index.lock' -Force -Recurse -ErrorAction Stop
    }
) | Sort-Object -Property FullName -Unique

foreach ($lockFile in $lockFiles) {
    if ($PSCmdlet.ShouldProcess($lockFile.FullName, 'Remove Git index lock')) {
        Remove-Item -LiteralPath $lockFile.FullName -Force -ErrorAction Stop
        Write-Output "Removed $($lockFile.FullName)"
    }
}
