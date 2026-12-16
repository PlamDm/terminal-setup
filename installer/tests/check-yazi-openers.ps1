#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$source = [IO.File]::ReadAllText((Join-Path $repository 'yazi\yazi.toml'))
$template = [IO.File]::ReadAllText((Join-Path $repository 'templates\yazi\yazi.toml'))
$installerShell = [IO.File]::ReadAllText((Join-Path $repository 'install.sh'))
$environment = [IO.File]::ReadAllText((Join-Path $repository 'lib\environment.sh'))
$installer = [IO.File]::ReadAllText((Join-Path $repository 'install.ps1'))
$configHelper = [IO.File]::ReadAllText((Join-Path $repository 'set-yazi-config-home.cmd'))
foreach ($config in @($source, $template)) {
    foreach ($required in @(
        'notepadpp',
        'notepadpp_dir',
        'notepadpp_dir = [',
        'explorer',
        'compare_selected',
        'hexview',
        'wireshark',
        'hxd',
        'renesas_flash_programmer',
        'jflash',
        'arxml_visualizer',
        'fzf_search',
        'rsgit',
        'rsgit_dir',
        'rsgit_dir = [',
        'run = ''rustifiedgit.cmd --path %d1'', block = true, desc = "rsgit", for = "windows"',
        'run = ''rustifiedgit.cmd --path %s1'', block = true, desc = "rsgit", for = "windows"',
        'rsgit-fh',
        'rsgit-fh = [',
        'run = ''rsgit-fh-yazi.cmd "%s1"''',
        'run = ''notepadpp-yazi.cmd %s'', orphan = true, desc = "Notepad++", for = "windows"',
        'run = ''notepad++.cmd'', orphan = true, desc = "Notepad++", for = "windows"',
        'run = ''copilot-yazi.cmd __YAZI_CWD__ %d'', block = true, desc = "Copilot", for = "windows"',
        'copilot',
        'brave_pdf',
        'run = ''"%ProgramFiles%\BraveSoftware\Brave-Browser\Application\brave.exe" --single-argument "%s1"'', orphan = true, desc = "BravePDF", for = "windows"',
        'psexe',
        'wezterm.cmd cli spawn --cwd "%d1" -- cmd.exe /d /c pwsh.cmd -NoLogo -NoExit -File "%s1"',
        'url = "*.{ps1,PS1}"',
        '{ url = "*.{ps1,PS1}", use = [ "psexe",',
        'mime = "folder/*"',
        'mime = "text/*"',
        'open_offset = [0, 1, 80, 24]',
        'ya emit plugin fzf'
    )) {
        if (-not $config.Contains($required)) { throw "Missing Yazi menu configuration: $required" }
    }
    if ($config -match '(?i)\bnvim(?:\.exe)?\b') {
        throw 'Neovim should not be listed as a Yazi opener.'
    }
    $openSectionStart = $config.IndexOf('[open]')
    $openSectionEnd = $config.IndexOf('[pick]', $openSectionStart)
    if ($openSectionStart -lt 0 -or $openSectionEnd -lt 0) {
        throw 'The Yazi open rules are missing.'
    }
    $openSection = $config.Substring($openSectionStart, $openSectionEnd - $openSectionStart)
    $openRules = @($openSection -split "`r?`n" | Where-Object { $_ -match '^\s*\{ (url|mime) = ' })
    if ($openRules.Count -eq 0) { throw 'The Yazi open rules are missing.' }
    $folderRule = $openRules | Where-Object { $_.Contains('mime = "folder/*"') } | Select-Object -First 1
    if (-not $folderRule -or
        -not $folderRule.Contains('"rsgit_dir"') -or
        -not $folderRule.Contains('"notepadpp_dir"') -or
        -not $folderRule.Contains('"rsgit-fh"') -or
        $folderRule.Contains('"rsgit"')) {
        throw 'The Yazi folder rule must use the selected-directory RustifiedGit opener.'
    }
    if ($folderRule.Contains('"notepadpp"')) {
        throw 'The file-specific Notepad++ opener should not be offered for directories.'
    }
    $textRule = $openRules | Where-Object { $_.Contains('mime = "text/*"') } | Select-Object -First 1
    if (-not $textRule -or -not $textRule.Contains('"notepadpp"')) {
        throw 'The Notepad++ opener is missing from the Yazi text-file rule.'
    }
    foreach ($rule in $openRules) {
        if (-not $rule.Contains('"rsgit-fh"')) {
            throw "The file-history opener is missing from an open rule: $rule"
        }
        if (-not $rule.Contains('mime = "folder/*"') -and -not $rule.Contains('"rsgit"')) {
            throw "The file-based RustifiedGit opener is missing from an open rule: $rule"
        }
    }
    if ($config.Contains('gitui')) { throw 'GitUI should not be listed in the Yazi menu.' }
    if ($config.Contains('C:\MTC\d_t')) {
        throw 'The portable Yazi template contains a hard-coded d_t path.'
    }
}
if ($source -cne $template) { throw 'The Yazi source and template configurations differ.' }
$notepadppRunner = [IO.File]::ReadAllText((Join-Path $repository 'templates\yazi\scripts\open-notepadpp.ps1'))
foreach ($required in @(
    '$maximumDirectPathLength = 250',
    'New-Item -ItemType Junction',
    '$arguments.Add(''-nosession'')',
    '$process.WaitForExit()',
    'rmdir',
    'Shorten the file name'
)) {
    if (-not $notepadppRunner.Contains($required)) {
        throw "The Yazi Notepad++ helper is missing long-path handling: $required"
    }
}
$copilotRunner = [IO.File]::ReadAllText((Join-Path $repository 'templates\yazi\scripts\run-copilot.ps1'))
if (-not $copilotRunner.Contains("'bin\copilot\copilot.cmd'")) {
    throw 'The Yazi Copilot helper does not target the managed Copilot launcher.'
}
foreach ($required in @(
    'templates\yazi\scripts\open-copilot-tab.ps1',
    'templates\yazi\scripts\open-notepadpp.ps1',
    'templates\yazi\scripts\open-rsgit-file-history.ps1',
    'templates\yazi\scripts\rsgit-warm-commit-graph.ps1',
    'templates\yazi\scripts\run-copilot.ps1',
    'templates\yazi\plugins\compare-menu.yazi\main.lua'
)) {
    if (-not (Test-Path -LiteralPath (Join-Path $repository $required) -PathType Leaf)) {
        throw "The Yazi menu dependency is missing: $required"
    }
}
foreach ($required in @(
    'yazi() {',
    '--cwd-file',
    'command yazi "$@" --cwd-file "$pd_yazi_cwd_file"',
    'yazi-config-home.txt'
)) {
    if (-not $environment.Contains($required)) {
        throw "The generated shell environment is missing Yazi integration: $required"
    }
}
$emptyCwdGuard = $environment.IndexOf('if [ -n "$pd_yazi_native_cwd" ]; then')
$cwdPathConversion = $environment.IndexOf('cygpath -u "$pd_yazi_native_cwd"')
if ($emptyCwdGuard -lt 0 -or $emptyCwdGuard -gt $cwdPathConversion) {
    throw 'The generated shell environment may pass an empty Yazi cwd to cygpath.'
}
foreach ($required in @(
    'copilot-yazi.cmd',
    'notepadpp-yazi.cmd',
    'rsgit-fh-yazi.cmd',
    'open-notepadpp.ps1',
    'open-rsgit-file-history.ps1',
    'Write-YaziIntegrationLaunchers',
    'set-yazi-config-home.cmd',
    'PD_YAZI_CWD_FILE'
)) {
    if (-not $installer.Contains($required)) {
        throw "The Windows installer is missing Yazi integration: $required"
    }
}
if (-not $configHelper.Contains('configure-paths.ps1')) {
    throw 'The Windows Yazi launcher does not invoke the config-path selector.'
}
$installScript = '$PD_ROOT/config/yazi/scripts/open-rsgit-file-history.ps1'
if (-not $installerShell.Contains($installScript)) {
    throw 'The installer does not preserve the file-history helper in the managed Yazi config.'
}
$installScript = '$PD_ROOT/config/yazi/scripts/open-notepadpp.ps1'
if (-not $installerShell.Contains($installScript)) {
    throw 'The installer does not preserve the Notepad++ helper in the managed Yazi config.'
}
if (-not $installerShell.Contains('rsgit-warm-commit-graph.ps1')) {
    throw 'The installer does not copy the background commit-graph worker into the managed tools bin.'
}

$testRoot = Join-Path $env:TEMP ('yazi-rsgit-fh-' + [Guid]::NewGuid().ToString('N'))
$testBin = Join-Path $testRoot 'bin'
$repoRoot = Join-Path $testRoot 'repo'
$fileDirectory = Join-Path $repoRoot 'src'
$selectedFile = Join-Path $fileDirectory 'selected file.txt'
$gitArgumentsFile = Join-Path $testRoot 'git-args.txt'
$rustifiedGitArgumentsFile = Join-Path $testRoot 'rustifiedgit-args.txt'
$weztermArgumentsFile = Join-Path $testRoot 'wezterm-args.txt'
$copilotArgumentsFile = Join-Path $testRoot 'copilot-args.txt'
$commitGraphPath = Join-Path $testRoot 'objects\info\commit-graph'
$commitGraphChainPath = Join-Path $testRoot 'objects\info\commit-graphs\commit-graph-chain'
$warmupMarker = Join-Path $testRoot 'warmup-launched.txt'
$environmentNames = @(
    'PD_PLAYGROUND_ROOT',
    'PATH',
    'WEZTERM_PANE',
    'YAZI_TEST_GIT_ARGS',
    'YAZI_TEST_RUSTIFIEDGIT_ARGS',
    'YAZI_TEST_WEZTERM_ARGS',
    'YAZI_TEST_COPILOT_ARGS',
    'YAZI_TEST_PATH_PREFIX',
    'YAZI_TEST_REPO_ROOT',
    'YAZI_TEST_COMMIT_GRAPH_PATH',
    'YAZI_TEST_COMMIT_GRAPH_CHAIN_PATH',
    'YAZI_TEST_WARMUP_MARKER'
)
$savedEnvironment = @{}
foreach ($name in $environmentNames) {
    $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}
try {
    [IO.Directory]::CreateDirectory($testBin) | Out-Null
    [IO.Directory]::CreateDirectory($fileDirectory) | Out-Null
    [IO.File]::WriteAllText($selectedFile, '')
    $gitLauncherDirectory = Join-Path $testBin 'git'
    $rustifiedGitLauncherDirectory = Join-Path $testBin 'rustifiedgit'
    $weztermLauncherDirectory = Join-Path $testBin 'wezterm'
    $copilotLauncherDirectory = Join-Path $testBin 'copilot'
    [IO.Directory]::CreateDirectory($gitLauncherDirectory) | Out-Null
    [IO.Directory]::CreateDirectory($rustifiedGitLauncherDirectory) | Out-Null
    [IO.Directory]::CreateDirectory($weztermLauncherDirectory) | Out-Null
    [IO.Directory]::CreateDirectory($copilotLauncherDirectory) | Out-Null
    $managedPathEntries = [Collections.Generic.List[string]]::new()
    $managedPathPrefix = ''
    for ($index = 0; $managedPathPrefix.Length -lt 2200; $index++) {
        $managedPathEntries.Add((Join-Path $testBin ('managed-' + $index.ToString('D3'))))
        $managedPathPrefix = $managedPathEntries -join ';'
    }
    $externalPathEntries = [Collections.Generic.List[string]]::new()
    $externalPathEntries.Add((Join-Path $env:SystemRoot 'System32'))
    $externalPath = $externalPathEntries -join ';'
    for ($index = 0; $externalPath.Length -lt 5500; $index++) {
        $externalPathEntries.Add((Join-Path $testRoot ('external-' + $index.ToString('D3'))))
        $externalPath = $externalPathEntries -join ';'
    }
    $testPath = $managedPathPrefix + ';' + $externalPath
    if ($testPath.Length -ge 8191) {
        throw 'The Yazi PATH-overflow fixture must remain below cmd.exe''s command-line limit.'
    }
    $gitStub = @(
        '@echo off',
        '>"%YAZI_TEST_GIT_ARGS%" echo %*',
        'echo %YAZI_TEST_REPO_ROOT%',
        'if /I "%~2"=="%YAZI_TEST_REPO_ROOT%" (echo.) else echo src/',
        'echo %YAZI_TEST_COMMIT_GRAPH_PATH%',
        'echo %YAZI_TEST_COMMIT_GRAPH_CHAIN_PATH%',
        'exit /b 0'
    ) -join [Environment]::NewLine
    $rustifiedGitStub = @(
        '@echo off',
        '>"%YAZI_TEST_RUSTIFIEDGIT_ARGS%" echo %*',
        'exit /b 0'
    ) -join [Environment]::NewLine
    $weztermStub = @(
        '@echo off',
        'set "PATH=%YAZI_TEST_PATH_PREFIX%;%PATH%"',
        '>"%YAZI_TEST_WEZTERM_ARGS%" echo %*',
        'exit /b 0'
    ) -join [Environment]::NewLine
    $copilotStub = @(
        '@echo off',
        'set "PATH=%YAZI_TEST_PATH_PREFIX%;%PATH%"',
        '>"%YAZI_TEST_COPILOT_ARGS%" echo %*',
        'exit /b 0'
    ) -join [Environment]::NewLine
    [IO.File]::WriteAllText((Join-Path $gitLauncherDirectory 'git.cmd'), $gitStub, [Text.Encoding]::ASCII)
    [IO.File]::WriteAllText((Join-Path $rustifiedGitLauncherDirectory 'rustifiedgit.cmd'), $rustifiedGitStub, [Text.Encoding]::ASCII)
    [IO.File]::WriteAllText((Join-Path $weztermLauncherDirectory 'wezterm.cmd'), $weztermStub, [Text.Encoding]::ASCII)
    [IO.File]::WriteAllText((Join-Path $copilotLauncherDirectory 'copilot.cmd'), $copilotStub, [Text.Encoding]::ASCII)
    $env:PD_PLAYGROUND_ROOT = $testRoot
    $env:WEZTERM_PANE = '4242'
    $env:YAZI_TEST_GIT_ARGS = $gitArgumentsFile
    $env:YAZI_TEST_RUSTIFIEDGIT_ARGS = $rustifiedGitArgumentsFile
    $env:YAZI_TEST_WEZTERM_ARGS = $weztermArgumentsFile
    $env:YAZI_TEST_COPILOT_ARGS = $copilotArgumentsFile
    $env:YAZI_TEST_PATH_PREFIX = $managedPathPrefix
    $env:PATH = $testPath
    $env:YAZI_TEST_REPO_ROOT = $repoRoot
    $env:YAZI_TEST_COMMIT_GRAPH_PATH = $commitGraphPath
    $env:YAZI_TEST_COMMIT_GRAPH_CHAIN_PATH = $commitGraphChainPath
    $env:YAZI_TEST_WARMUP_MARKER = $warmupMarker
    [IO.Directory]::CreateDirectory((Split-Path -Parent $commitGraphPath)) | Out-Null
    [IO.File]::WriteAllText($commitGraphPath, 'existing cache')

    $yaziWorkingDirectory = Join-Path $testRoot 'Yazi working directory'
    [IO.Directory]::CreateDirectory($yaziWorkingDirectory) | Out-Null
    & (Join-Path $repository 'templates\yazi\scripts\open-copilot-tab.ps1') '__YAZI_CWD__' $yaziWorkingDirectory
    if ($LASTEXITCODE -ne 0) { throw 'The Yazi Copilot tab helper failed its launch test.' }
    if ($env:PATH -cne $testPath) { throw 'The Yazi Copilot tab helper did not restore PATH after spawning WezTerm.' }
    $weztermArguments = [IO.File]::ReadAllText($weztermArgumentsFile)
    if (-not $weztermArguments.Contains('--pane-id 4242') -or
        -not $weztermArguments.Contains($yaziWorkingDirectory)) {
        throw 'The Yazi Copilot tab helper did not preserve its pane ID and working directory.'
    }

    $windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $env:PATH = $testPath
    & $windowsPowerShell -NoLogo -NoProfile -ExecutionPolicy Bypass `
        -File (Join-Path $repository 'templates\yazi\scripts\run-copilot.ps1') '--version'
    if ($LASTEXITCODE -ne 0) { throw 'The Yazi Copilot runner failed its launch test.' }
    $copilotArguments = [IO.File]::ReadAllText($copilotArgumentsFile)
    if (-not $copilotArguments.Contains('--version')) {
        throw 'The Yazi Copilot runner did not forward its arguments to the managed launcher.'
    }
    $env:PATH = $savedEnvironment['PATH']

    & (Join-Path $repository 'templates\yazi\scripts\open-rsgit-file-history.ps1') $selectedFile
    if ($LASTEXITCODE -ne 0) { throw 'The Yazi file-history helper failed its launch test.' }

    $gitArguments = [IO.File]::ReadAllText($gitArgumentsFile)
    if (-not $gitArguments.Contains($fileDirectory) -or -not $gitArguments.Contains('--show-prefix')) {
        throw 'The file-history helper did not determine the selected file path from Git.'
    }
    $rustifiedGitArguments = [IO.File]::ReadAllText($rustifiedGitArgumentsFile)
    $filterPosition = $rustifiedGitArguments.IndexOf('--filter')
    if ($filterPosition -lt 0) { throw 'The file-history helper did not pass a RustifiedGit history filter.' }
    $filterPath = $rustifiedGitArguments.Substring($filterPosition + '--filter'.Length).Trim().Trim('"')
    if ($filterPath -cne 'src/selected file.txt') {
        throw "The file-history helper passed an invalid repository-relative filter: $filterPath"
    }
    if (-not $rustifiedGitArguments.Contains($fileDirectory)) {
        throw 'The file-history helper did not pass the selected file directory to RustifiedGit.'
    }

    & (Join-Path $repository 'templates\yazi\scripts\open-rsgit-file-history.ps1') $fileDirectory
    if ($LASTEXITCODE -ne 0) { throw 'The Yazi folder-history helper failed its launch test.' }
    $gitArguments = [IO.File]::ReadAllText($gitArgumentsFile)
    if (-not $gitArguments.Contains($fileDirectory) -or -not $gitArguments.Contains('--show-prefix')) {
        throw 'The folder-history helper did not determine the selected folder path from Git.'
    }
    $rustifiedGitArguments = [IO.File]::ReadAllText($rustifiedGitArgumentsFile)
    $filterPosition = $rustifiedGitArguments.IndexOf('--filter')
    if ($filterPosition -lt 0) { throw 'The folder-history helper did not pass a RustifiedGit history filter.' }
    $filterPath = $rustifiedGitArguments.Substring($filterPosition + '--filter'.Length).Trim().Trim('"')
    if ($filterPath -cne 'src/') {
        throw "The folder-history helper passed an invalid repository-relative filter: $filterPath"
    }
    if (-not $rustifiedGitArguments.Contains($fileDirectory)) {
        throw 'The folder-history helper did not pass the selected folder to RustifiedGit.'
    }

    & (Join-Path $repository 'templates\yazi\scripts\open-rsgit-file-history.ps1') $repoRoot
    if ($LASTEXITCODE -ne 0) { throw 'The Yazi repository-root history helper failed its launch test.' }
    $rustifiedGitArguments = [IO.File]::ReadAllText($rustifiedGitArgumentsFile)
    if (-not $rustifiedGitArguments.Contains('--path') -or $rustifiedGitArguments.Contains('--filter')) {
        throw 'The repository-root history helper should open the full repository without an empty filter.'
    }

    Remove-Item -LiteralPath $commitGraphPath -Force
    $warmupStub = '[IO.File]::WriteAllText($env:YAZI_TEST_WARMUP_MARKER, $env:PD_RSGIT_REPOSITORY_ROOT)'
    [IO.File]::WriteAllText((Join-Path $rustifiedGitLauncherDirectory 'rsgit-warm-commit-graph.ps1'), $warmupStub)
    & (Join-Path $repository 'templates\yazi\scripts\open-rsgit-file-history.ps1') $selectedFile
    if ($LASTEXITCODE -ne 0) { throw 'The file-history helper failed while scheduling the background cache worker.' }
    $deadline = [DateTime]::UtcNow.AddSeconds(5)
    while (-not (Test-Path -LiteralPath $warmupMarker -PathType Leaf) -and [DateTime]::UtcNow -lt $deadline) {
        Start-Sleep -Milliseconds 50
    }
    if (-not (Test-Path -LiteralPath $warmupMarker -PathType Leaf)) {
        throw 'The file-history helper did not start the background cache worker.'
    }
    if ([IO.File]::ReadAllText($warmupMarker) -cne $repoRoot) {
        throw 'The background cache worker received the wrong repository root.'
    }
    Start-Sleep -Milliseconds 100
} finally {
    foreach ($name in $environmentNames) {
        [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process')
    }
    if (Test-Path -LiteralPath $testRoot) { Remove-Item -LiteralPath $testRoot -Recurse -Force }
}
Write-Host 'Yazi integration fixtures passed.'
