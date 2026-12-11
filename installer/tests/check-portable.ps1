# Real portable downloads and native command launchers on a Windows CI runner.
# Does not register PATH, edit profiles, or launch a GUI.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$PlaygroundRoot = Join-Path $PSScriptRoot '..\.ci-portable'
$PlaygroundRoot = [IO.Path]::GetFullPath($PlaygroundRoot)
$installRoot = Join-Path $PlaygroundRoot 'install'
$binDirectory = Join-Path $PlaygroundRoot 'bin'
$configDirectory = Join-Path $PlaygroundRoot 'config'
$cacheDirectory = Join-Path $PlaygroundRoot 'cache'
$msysRoot = Join-Path $installRoot 'msys2'
$headers = @{ 'User-Agent' = 'terminal-setup-test'; 'Accept' = 'application/vnd.github+json' }
$Interactive = $false
$OnlyCodex = $false
$selectedTools = @()
$PackageDirectory = ''
$Offline = $false
. (Join-Path $PSScriptRoot '..\lib\packages.ps1')
if ($env:GITHUB_TOKEN) { $headers.Authorization = 'Bearer ' + $env:GITHUB_TOKEN }
$previousUserPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$savedEnvironment = @{}
$names = @('PD_PWSH_EXE', 'PD_COPILOT_EXE', 'PD_CODE_EXE', 'PD_NOTEPAD_EXE')
foreach ($name in $names) { $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
try {
    $parseErrors = $null
    $tokens = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot '..\install.ps1'), [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw ($parseErrors | Out-String) }
    foreach ($name in @('Invoke-Checked', 'Get-GitHubRelease', 'Save-Asset', 'Find-InstalledTool',
        'Get-PDCommandGroup', 'Get-PDManagedPathEntries', 'Install-ZipTool',
        'Write-WindowsLaunchers', 'Configure-Btop', 'Install-Msys2', 'Test-PDSelected')) {
        $function = $ast.Find({ param($node)
            $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true)
        Invoke-Expression $function.Extent.Text
    }
    $script:launcherGroups = @{}
    foreach ($line in [IO.File]::ReadAllLines((Join-Path $PSScriptRoot '..\lib\bin-layout.tsv'))) {
        if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith('#')) { continue }
        $parts = $line.Split([char]9, 2)
        $script:launcherGroups[$parts[0]] = $parts[1]
    }
    foreach ($directory in @($installRoot, $binDirectory, $configDirectory, $cacheDirectory,
        (Join-Path $PlaygroundRoot 'tmp'), (Join-Path $PlaygroundRoot 'state'))) {
        [IO.Directory]::CreateDirectory($directory) | Out-Null
    }
    . (Join-Path $PSScriptRoot '..\lib\portable.ps1')
    Install-PortableWindowsTools
    $btop = Install-ZipTool -Repo 'aristocratos/btop4win' -Pattern '^btop4win-x64\.zip$' -Name 'btop' -Executable 'btop4win.exe'
    Configure-Btop -Executable $btop
    $manifest = @(
        "copilot`t$env:PD_COPILOT_EXE", "code`t$env:PD_CODE_EXE",
        "notepad++`t$env:PD_NOTEPAD_EXE", "pwsh`t$env:PD_PWSH_EXE", "btop`t$btop"
    )
    [IO.File]::WriteAllLines((Join-Path $PlaygroundRoot 'state\windows-commands.tsv'), $manifest)
    Write-WindowsLaunchers
    foreach ($launcher in @('copilot\copilot.cmd', 'code\code.cmd', 'btop\btop.cmd')) {
        Invoke-Checked -Program (Join-Path $binDirectory $launcher) -Arguments @('--version')
    }
    Invoke-Checked -Program (Join-Path $binDirectory 'pwsh\pwsh.cmd') -Arguments @('-NoProfile', '-Command', '$PSVersionTable.PSVersion.ToString()')
    $notepadLauncher = [IO.File]::ReadAllText((Join-Path $binDirectory 'notepad++\notepad++.cmd'))
    if (-not $notepadLauncher.Contains('-multiInst -settingsDir="%PD_ROOT%\config\notepad++"')) {
        throw 'Notepad++ launcher did not isolate its settings and instance.'
    }
    $codeLauncher = [IO.File]::ReadAllText((Join-Path $binDirectory 'code\code.cmd'))
    if (-not $codeLauncher.Contains('set "VSCODE_PORTABLE=%PD_ROOT%\config\vscode"')) { throw 'VS Code portable data is not relocatable.' }
    if ([Environment]::GetEnvironmentVariable('Path', 'User') -cne $previousUserPath) { throw 'Portable installs changed persistent PATH.' }
    Write-Host 'Native portable tools and their launchers passed.'
} finally {
    foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process') }
    if ([Environment]::GetEnvironmentVariable('Path', 'User') -cne $previousUserPath) {
        [Environment]::SetEnvironmentVariable('Path', $previousUserPath, 'User')
    }
}
