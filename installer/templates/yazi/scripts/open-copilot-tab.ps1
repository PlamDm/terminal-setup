$ErrorActionPreference = 'Stop'

$arguments = @($args)
$workingDirectoryMarker = '__YAZI_CWD__'
$workingDirectoryMarkerIndex = [Array]::IndexOf($arguments, $workingDirectoryMarker)
if ($workingDirectoryMarkerIndex -lt 0 -or ($workingDirectoryMarkerIndex + 1) -ge $arguments.Count) {
    throw 'Yazi did not pass its current working directory to the Copilot launcher.'
}

$workingDirectory = [string]$arguments[$workingDirectoryMarkerIndex + 1]
$workingDirectoryItem = Get-Item -LiteralPath $workingDirectory
if (-not $workingDirectoryItem.PSIsContainer) {
    throw "Yazi working directory is not a directory: $workingDirectory"
}
$weztermPane = $env:WEZTERM_PANE
$useWezTerm = -not [string]::IsNullOrWhiteSpace($weztermPane)
$isMintty = -not [string]::IsNullOrWhiteSpace($env:MINTTY_PID) -or
    -not [string]::IsNullOrWhiteSpace($env:MINTTY_VERSION)
if (-not $useWezTerm -and -not $isMintty) {
    throw 'Terminal context is missing; launch Yazi from WezTerm or Mintty to open Copilot in a new tab.'
}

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
$weztermExecutable = Join-Path $personalToolsRoot 'bin\wezterm\wezterm.cmd'
$minttyExecutable = Join-Path $personalToolsRoot 'install\msys2\usr\bin\mintty.exe'
if (-not $useWezTerm) {
    $minttyCommand = Get-Command -Name @('mintty.exe', 'mintty.cmd') `
        -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($null -ne $minttyCommand) {
        $minttyExecutable = $minttyCommand.Source
    }
}
$powershellExecutable = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$copilotScript = Join-Path $PSScriptRoot 'run-copilot.ps1'
foreach ($path in @($powershellExecutable, $copilotScript)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Required executable or script was not found: $path"
    }
}
if ($useWezTerm -and -not (Test-Path -LiteralPath $weztermExecutable -PathType Leaf)) {
    throw "Required executable or script was not found: $weztermExecutable"
}
if (-not $useWezTerm -and -not (Test-Path -LiteralPath $minttyExecutable -PathType Leaf)) {
    throw 'Mintty was not found; launch Yazi from an installation that exposes mintty.exe.'
}

$copilotArguments = @(
    $powershellExecutable
    '-NoLogo'
    '-NoProfile'
    '-ExecutionPolicy'
    'Bypass'
    '-File'
    $copilotScript
)
if ($useWezTerm) {
    $terminalExecutable = $weztermExecutable
    $terminalName = 'WezTerm'
    $spawnArguments = @(
        'cli'
        'spawn'
        '--pane-id'
        $weztermPane
        '--cwd'
        $workingDirectoryItem.FullName
        '--'
    ) + $copilotArguments
} else {
    $terminalExecutable = $minttyExecutable
    $terminalName = 'Mintty'
    $spawnArguments = @(
        '--tabbar'
        '--dir'
        $workingDirectoryItem.FullName
        '--exec'
    ) + $copilotArguments
}
$originalPath = $env:PATH
$terminalExitCode = 1
try {
    $env:PATH = Get-ExternalPath -Root $personalToolsRoot -PathValue $originalPath
    & $terminalExecutable @spawnArguments | Out-Null
    $terminalExitCode = $LASTEXITCODE
} finally {
    $env:PATH = $originalPath
}
if ($terminalExitCode -ne 0) {
    throw "$terminalName could not open the Copilot tab (exit code $terminalExitCode)."
}
