#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string] $FilePath
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$selectedItem = Get-Item -LiteralPath $FilePath
$gitWorkingDirectory = if ($selectedItem.PSIsContainer) {
    $selectedItem.FullName
} else {
    $selectedItem.DirectoryName
}

$personalToolsRoot = $env:PD_PLAYGROUND_ROOT
if ([string]::IsNullOrWhiteSpace($personalToolsRoot)) {
    throw 'The managed personal-tools root is missing from this Yazi launcher.'
}
$personalToolsRoot = [IO.Path]::GetFullPath($personalToolsRoot)
$gitLauncher = Join-Path $personalToolsRoot 'bin\git\git.cmd'
$rustifiedGitLauncher = Join-Path $personalToolsRoot 'bin\rustifiedgit\rustifiedgit.cmd'
foreach ($launcher in @($gitLauncher, $rustifiedGitLauncher)) {
    if (-not (Test-Path -LiteralPath $launcher -PathType Leaf)) {
        throw "The managed command launcher was not found: $launcher"
    }
}

$gitMetadata = @(
    & $gitLauncher -C $gitWorkingDirectory rev-parse `
        --show-toplevel `
        --show-prefix `
        --git-path objects/info/commit-graph `
        --git-path objects/info/commit-graphs/commit-graph-chain
)
$gitExitCode = $LASTEXITCODE
if ($gitExitCode -ne 0) {
    throw "Could not find a Git working tree for the selected item: $FilePath"
}
$gitMetadata = @($gitMetadata)
if ($gitMetadata.Count -ne 4) {
    throw "Git returned incomplete repository metadata for the selected item: $FilePath"
}
$repositoryRoot = [IO.Path]::GetFullPath([string] $gitMetadata[0])
$relativeDirectory = [string] $gitMetadata[1]
$commitGraphPaths = @(
    foreach ($gitPath in @($gitMetadata[2], $gitMetadata[3])) {
        $gitPath = [string] $gitPath
        if (-not [IO.Path]::IsPathRooted($gitPath)) {
            $gitPath = Join-Path $gitWorkingDirectory $gitPath
        }
        [IO.Path]::GetFullPath($gitPath)
    }
)
$relativeHistoryPath = [string] $relativeDirectory
if (-not $selectedItem.PSIsContainer) {
    $relativeHistoryPath += $selectedItem.Name
}
$relativeHistoryPath = $relativeHistoryPath.Replace('\', '/')

if (-not ($commitGraphPaths | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })) {
    $warmupScript = Join-Path $personalToolsRoot 'bin\rustifiedgit\rsgit-warm-commit-graph.ps1'
    if (-not (Test-Path -LiteralPath $warmupScript -PathType Leaf)) {
        Write-Warning "RustifiedGit background cache worker is missing: $warmupScript"
    } else {
        $warmupEnvironmentNames = @(
            'PD_RSGIT_REPOSITORY_ROOT',
            'PD_RSGIT_COMMIT_GRAPH_PATH',
            'PD_RSGIT_COMMIT_GRAPH_CHAIN_PATH',
            'PD_RSGIT_HELPER_PID'
        )
        $savedWarmupEnvironment = @{}
        foreach ($name in $warmupEnvironmentNames) {
            $savedWarmupEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
        }
        try {
            [Environment]::SetEnvironmentVariable('PD_RSGIT_REPOSITORY_ROOT', $repositoryRoot, 'Process')
            [Environment]::SetEnvironmentVariable('PD_RSGIT_COMMIT_GRAPH_PATH', $commitGraphPaths[0], 'Process')
            [Environment]::SetEnvironmentVariable('PD_RSGIT_COMMIT_GRAPH_CHAIN_PATH', $commitGraphPaths[1], 'Process')
            [Environment]::SetEnvironmentVariable('PD_RSGIT_HELPER_PID', [string] $PID, 'Process')
            $warmupArguments = @(
                '-NoLogo',
                '-NoProfile',
                '-ExecutionPolicy',
                'Bypass',
                '-File',
                ('"{0}"' -f $warmupScript)
            )
            Start-Process `
                -FilePath (Join-Path $PSHOME 'powershell.exe') `
                -ArgumentList $warmupArguments `
                -WindowStyle Hidden `
                -ErrorAction Stop | Out-Null
        } catch [System.ComponentModel.Win32Exception] {
            Write-Warning "Could not start RustifiedGit background cache worker: $($_.Exception.Message)"
        } catch [System.InvalidOperationException] {
            Write-Warning "Could not start RustifiedGit background cache worker: $($_.Exception.Message)"
        } finally {
            foreach ($name in $warmupEnvironmentNames) {
                [Environment]::SetEnvironmentVariable($name, $savedWarmupEnvironment[$name], 'Process')
            }
        }
    }
}

if ([string]::IsNullOrWhiteSpace($relativeHistoryPath)) {
    & $rustifiedGitLauncher --path $gitWorkingDirectory
} else {
    & $rustifiedGitLauncher --path $gitWorkingDirectory --filter $relativeHistoryPath
}
$rustifiedGitExitCode = $LASTEXITCODE
if ($rustifiedGitExitCode -ne 0) {
    throw "RustifiedGit file history exited with code $rustifiedGitExitCode."
}
