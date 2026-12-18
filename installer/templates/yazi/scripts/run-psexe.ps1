param([Parameter(Mandatory)][string] $ScriptPath)

$ErrorActionPreference = 'Stop'
$scriptItem = Get-Item -LiteralPath $ScriptPath
if ($scriptItem.PSIsContainer) {
    throw "The selected PowerShell script is not a file: $ScriptPath"
}

$childPowerShell = Join-Path $PSHOME 'pwsh.exe'
if (-not (Test-Path -LiteralPath $childPowerShell -PathType Leaf)) {
    throw "The PowerShell executable was not found: $childPowerShell"
}

& $childPowerShell -NoLogo -File $scriptItem.FullName
$scriptExitCode = $LASTEXITCODE
if ($scriptExitCode -eq 0) {
    Write-Host 'The selected PowerShell script exited with code 0.'
} else {
    Write-Warning "The selected PowerShell script exited with code $scriptExitCode."
}
