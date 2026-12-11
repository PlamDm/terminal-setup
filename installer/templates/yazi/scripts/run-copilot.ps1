$ErrorActionPreference = 'Stop'

$personalToolsRoot = $env:PD_PLAYGROUND_ROOT
if ([string]::IsNullOrWhiteSpace($personalToolsRoot)) {
    throw 'The managed personal-tools root is missing from this Yazi launcher.'
}
$personalToolsRoot = [IO.Path]::GetFullPath($personalToolsRoot)
function Get-ExternalPath {
    param([string]$Root, [string]$PathValue)

    $separator = [IO.Path]::PathSeparator
    $managedRoots = @(
        (Join-Path $Root 'bin'),
        (Join-Path $Root 'install\msys2'),
        (Join-Path $Root 'install\powershell')
    ) | ForEach-Object { [IO.Path]::GetFullPath($_).TrimEnd([char[]]'\/') }
    $externalEntries = [Collections.Generic.List[string]]::new()
    foreach ($entry in ($PathValue -split [regex]::Escape([string]$separator))) {
        if ([string]::IsNullOrWhiteSpace($entry)) { continue }
        $normalizedEntry = $entry.Trim().Trim('"').Replace('/', '\').TrimEnd([char[]]'\/')
        $isManaged = $false
        foreach ($managedRoot in $managedRoots) {
            if ($normalizedEntry.Equals($managedRoot, [StringComparison]::OrdinalIgnoreCase) -or
                $normalizedEntry.StartsWith($managedRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
                $isManaged = $true
                break
            }
        }
        if (-not $isManaged) { $externalEntries.Add($entry) }
    }
    return $externalEntries -join [string]$separator
}
$copilotLauncher = Join-Path $personalToolsRoot 'bin\copilot\copilot.cmd'
if (-not (Test-Path -LiteralPath $copilotLauncher -PathType Leaf)) {
    throw "The managed Copilot launcher was not found: $copilotLauncher"
}

$originalPath = $env:PATH
$copilotExitCode = 1
try {
    $env:PATH = Get-ExternalPath -Root $personalToolsRoot -PathValue $originalPath
    & $copilotLauncher @args
    $copilotExitCode = $LASTEXITCODE
} finally {
    $env:PATH = $originalPath
}
exit $copilotExitCode
