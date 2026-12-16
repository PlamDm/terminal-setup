# Managed by terminal-setup native-only activation.

$env:PD_PLAYGROUND_ROOT = [IO.Path]::GetFullPath($PSScriptRoot)

function global:yazi {
    if (-not $env:PD_PLAYGROUND_ROOT) {
        throw 'terminal-setup: activate the managed tools before using the Yazi shell integration.'
    }

    $temporaryDirectory = Join-Path $env:PD_PLAYGROUND_ROOT 'tmp'
    [IO.Directory]::CreateDirectory($temporaryDirectory) | Out-Null
    $cwdFile = Join-Path $temporaryDirectory ('yazi-cwd-' + [Guid]::NewGuid().ToString('N') + '.txt')
    $previousCwdFile = $env:PD_YAZI_CWD_FILE
    $exitCode = 0
    try {
        $env:PD_YAZI_CWD_FILE = $cwdFile
        & (Join-Path $env:PD_PLAYGROUND_ROOT 'bin\yazi\yazi.cmd') @args
        $exitCode = $LASTEXITCODE
        if (Test-Path -LiteralPath $cwdFile -PathType Leaf) {
            $selectedDirectory = [IO.File]::ReadAllText($cwdFile).Trim()
            if ($selectedDirectory) {
                Set-Location -LiteralPath $selectedDirectory
            }
        }
    } finally {
        if (Test-Path -LiteralPath $cwdFile -PathType Leaf) {
            Remove-Item -LiteralPath $cwdFile -Force
        }
        $env:PD_YAZI_CWD_FILE = $previousCwdFile
    }
    $global:LASTEXITCODE = $exitCode
}
