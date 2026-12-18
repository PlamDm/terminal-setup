param(
    [Parameter(Mandatory)][string] $WorkingDirectory,
    [Parameter(Mandatory)][string] $ScriptPath
)

$ErrorActionPreference = 'Stop'
$workingDirectoryItem = Get-Item -LiteralPath $WorkingDirectory
if (-not $workingDirectoryItem.PSIsContainer) {
    throw "Yazi working directory is not a directory: $WorkingDirectory"
}
$scriptItem = Get-Item -LiteralPath $ScriptPath
if ($scriptItem.PSIsContainer) {
    throw "The selected PowerShell script is not a file: $ScriptPath"
}

$playgroundRoot = $env:PD_PLAYGROUND_ROOT
if ([string]::IsNullOrWhiteSpace($playgroundRoot)) {
    throw 'The managed playground root is missing from this Yazi launcher.'
}
$playgroundRoot = [IO.Path]::GetFullPath($playgroundRoot)
$weztermPane = $env:WEZTERM_PANE
if ([string]::IsNullOrWhiteSpace($weztermPane)) {
    throw 'Terminal context is missing; launch Yazi from WezTerm to run a PowerShell script in a new tab.'
}

$weztermExecutable = Join-Path $playgroundRoot 'bin\wezterm\wezterm.cmd'
$powershellLauncher = Join-Path $playgroundRoot 'bin\pwsh\pwsh.cmd'
$yaziConfig = $env:YAZI_CONFIG_HOME
if ([string]::IsNullOrWhiteSpace($yaziConfig)) {
    $yaziConfig = Join-Path $playgroundRoot 'config\yazi'
}
$scriptRunner = Join-Path $yaziConfig 'scripts\run-psexe.ps1'
foreach ($path in @($weztermExecutable, $powershellLauncher)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Required launcher was not found: $path"
    }
}
if (-not (Test-Path -LiteralPath $scriptRunner -PathType Leaf)) {
    throw "Required PowerShell runner was not found: $scriptRunner"
}

function Get-ExternalPath {
    param([string] $Root, [string] $PathValue)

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

$commandLine = '"{0}" -NoLogo -NoExit -File "{1}" "{2}"' -f `
    $powershellLauncher, $scriptRunner, $scriptItem.FullName
$spawnArguments = @(
    'cli'
    'spawn'
    '--pane-id'
    $weztermPane
    '--cwd'
    $workingDirectoryItem.FullName
    '--'
    'cmd.exe'
    '/d'
    '/c'
    $commandLine
)
$originalPath = $env:PATH
$terminalExitCode = 1
try {
    $env:PATH = Get-ExternalPath -Root $playgroundRoot -PathValue $originalPath
    & $weztermExecutable @spawnArguments | Out-Null
    $terminalExitCode = $LASTEXITCODE
} finally {
    $env:PATH = $originalPath
}
if ($terminalExitCode -ne 0) {
    throw "WezTerm could not open the PowerShell script tab (exit code $terminalExitCode)."
}
