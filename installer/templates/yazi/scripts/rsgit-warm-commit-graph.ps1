#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$personalToolsRoot = $env:PD_PLAYGROUND_ROOT
$repositoryRoot = $env:PD_RSGIT_REPOSITORY_ROOT
$commitGraphPath = $env:PD_RSGIT_COMMIT_GRAPH_PATH
$commitGraphChainPath = $env:PD_RSGIT_COMMIT_GRAPH_CHAIN_PATH
$helperProcessIdText = $env:PD_RSGIT_HELPER_PID
$gitLauncher = $null
$mutex = $null
$ownsMutex = $false
$logDirectory = $null
$logPath = $null
$buildOutput = @()
$workerError = $null

try {
    if ([string]::IsNullOrWhiteSpace($personalToolsRoot) -or
        [string]::IsNullOrWhiteSpace($repositoryRoot) -or
        [string]::IsNullOrWhiteSpace($commitGraphPath) -or
        [string]::IsNullOrWhiteSpace($commitGraphChainPath)) {
        throw 'RustifiedGit background cache worker is missing its launch context.'
    }
    $personalToolsRoot = [IO.Path]::GetFullPath($personalToolsRoot)
    $repositoryRoot = [IO.Path]::GetFullPath($repositoryRoot)
    $commitGraphPath = [IO.Path]::GetFullPath($commitGraphPath)
    $commitGraphChainPath = [IO.Path]::GetFullPath($commitGraphChainPath)
    $gitLauncher = Join-Path $personalToolsRoot 'bin\git\git.cmd'
    if (-not (Test-Path -LiteralPath $gitLauncher -PathType Leaf)) {
        throw "The managed Git launcher was not found: $gitLauncher"
    }
    $helperProcessId = 0
    if (-not [int]::TryParse($helperProcessIdText, [ref] $helperProcessId) -or $helperProcessId -le 0) {
        throw 'RustifiedGit background cache worker received an invalid launcher process ID.'
    }

    $logDirectory = Join-Path $personalToolsRoot 'state\rsgit-commit-graph'
    [IO.Directory]::CreateDirectory($logDirectory) | Out-Null
    $logPath = Join-Path $logDirectory 'warmup-error.log'
    $hashProvider = [Security.Cryptography.SHA256]::Create()
    try {
        $hashBytes = $hashProvider.ComputeHash([Text.Encoding]::UTF8.GetBytes($commitGraphPath.ToLowerInvariant()))
    } finally {
        $hashProvider.Dispose()
    }
    $repositoryHash = ([BitConverter]::ToString($hashBytes)).Replace('-', '')
    $logPath = Join-Path $logDirectory ($repositoryHash + '.log')
    $mutexName = 'Local\TerminalSetup-RsgitCommitGraph-' + $repositoryHash
    $mutex = [System.Threading.Mutex]::new($false, $mutexName)
    try {
        $ownsMutex = $mutex.WaitOne(0)
    } catch [System.Threading.AbandonedMutexException] {
        $ownsMutex = $true
    }
    if (-not $ownsMutex) { return }

    Start-Sleep -Seconds 5
    if (-not (Get-Process -Id $helperProcessId -ErrorAction SilentlyContinue)) { return }
    if ((Test-Path -LiteralPath $commitGraphPath -PathType Leaf) -or
        (Test-Path -LiteralPath $commitGraphChainPath -PathType Leaf)) {
        if (Test-Path -LiteralPath $logPath -PathType Leaf) {
            Remove-Item -LiteralPath $logPath -Force
        }
        return
    }

    $null = & $gitLauncher -C $repositoryRoot rev-parse --verify HEAD 2>$null
    $headExitCode = $LASTEXITCODE
    if ($headExitCode -ne 0) { return }

    $buildOutput = @(& $gitLauncher -C $repositoryRoot commit-graph write --reachable 2>&1)
    $buildExitCode = $LASTEXITCODE
    if ($buildExitCode -ne 0) {
        $details = ($buildOutput | ForEach-Object { [string] $_ }) -join [Environment]::NewLine
        throw "Git commit-graph write --reachable exited with code $buildExitCode. $details"
    }
    if (Test-Path -LiteralPath $logPath -PathType Leaf) {
        Remove-Item -LiteralPath $logPath -Force
    }
} catch {
    $workerError = $_
    if (-not $logPath -and -not [string]::IsNullOrWhiteSpace($personalToolsRoot)) {
        $logDirectory = Join-Path $personalToolsRoot 'state\rsgit-commit-graph'
        $logPath = Join-Path $logDirectory 'warmup-error.log'
    }
    if ($logPath) {
        [IO.Directory]::CreateDirectory($logDirectory) | Out-Null
        $message = '[{0:u}] Failed to warm the Git commit-graph for {1}: {2}' -f `
            [DateTimeOffset]::Now, $repositoryRoot, $workerError.ToString()
        if ($buildOutput.Count -gt 0) {
            $message += [Environment]::NewLine + (($buildOutput | ForEach-Object { [string] $_ }) -join [Environment]::NewLine)
        }
        [IO.File]::AppendAllText($logPath, $message + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
    }
} finally {
    if ($ownsMutex -and $mutex) {
        $mutex.ReleaseMutex()
    }
    if ($mutex) {
        $mutex.Dispose()
    }
}

if ($workerError) { exit 1 }
