# Real portable downloads and native command launchers on a Windows CI runner.
# Use -VSCodeFixtureOnly to run the offline VS Code fixture without downloads.
[CmdletBinding()]
param([switch] $VSCodeFixtureOnly)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$repository = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$PlaygroundRoot = Join-Path $PSScriptRoot '..\.ci-portable'
$PlaygroundRoot = [IO.Path]::GetFullPath($PlaygroundRoot)
$installRoot = Join-Path $PlaygroundRoot 'install'
$binDirectory = Join-Path $PlaygroundRoot 'bin'
$configDirectory = Join-Path $PlaygroundRoot 'config'
$cacheDirectory = Join-Path $PlaygroundRoot 'cache'
$msysRoot = Join-Path $installRoot 'msys2'
$launcherMsysRoot = $msysRoot
$headers = @{ 'User-Agent' = 'terminal-setup-test'; 'Accept' = 'application/vnd.github+json' }
$Interactive = $false
$OnlyCodex = $false
$selectedTools = @('copilot', 'notepadpp')
$PackageDirectory = ''
$Offline = $false
. (Join-Path $PSScriptRoot '..\lib\packages.ps1')
if ($env:GITHUB_TOKEN) { $headers.Authorization = 'Bearer ' + $env:GITHUB_TOKEN }
$previousUserPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$savedEnvironment = @{}
$names = @(
    'PD_PWSH_EXE', 'PD_COPILOT_EXE', 'PD_NOTEPAD_EXE', 'VSCODE_PORTABLE', 'PD_CODE_EXE',
    'PD_FZF_EXE', 'PD_BTOP_EXE', 'PD_YAZI_EXE', 'PD_YA_EXE', 'PD_RUSTIFIEDGIT_EXE', 'PD_WEZTERM_EXE'
)
foreach ($name in $names) { $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
try {
    $parseErrors = $null
    $tokens = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot '..\install.ps1'), [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw ($parseErrors | Out-String) }
    foreach ($name in @('Invoke-Checked', 'Get-GitHubRelease', 'Save-Asset', 'Find-InstalledTool',
        'Get-PDCommandGroup', 'Get-PDManagedPathEntries', 'Install-ZipTool',
        'Write-WindowsLaunchers', 'Write-PDNativeWindowsCommandManifest', 'Write-PDNativeBashActivation',
        'Write-PDNativePowerShellActivation',
        'Copy-PDWindowsNativeConfiguration', 'Copy-PDWindowsMissingTree', 'Copy-PDWindowsRuntimeHelpers',
        'Write-YaziIntegrationLaunchers', 'Configure-Btop', 'Install-Msys2', 'Test-Msys2Installation',
        'Test-PDSelected')) {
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
    . (Join-Path $PSScriptRoot '..\lib\portable.ps1')
    if (-not $VSCodeFixtureOnly) {
        foreach ($directory in @($installRoot, $binDirectory, $configDirectory, $cacheDirectory,
            (Join-Path $PlaygroundRoot 'tmp'), (Join-Path $PlaygroundRoot 'state'))) {
            [IO.Directory]::CreateDirectory($directory) | Out-Null
        }
        Install-PortableWindowsTools
        $btop = Install-ZipTool -Repo 'aristocratos/btop4win' -Pattern '^btop4win-x64\.zip$' -Name 'btop' -Executable 'btop4win.exe'
        Configure-Btop -Executable $btop
        $manifest = @(
            "copilot`t$env:PD_COPILOT_EXE",
            "notepad++`t$env:PD_NOTEPAD_EXE", "pwsh`t$env:PD_PWSH_EXE", "btop`t$btop"
        )
        [IO.File]::WriteAllLines((Join-Path $PlaygroundRoot 'state\windows-commands.tsv'), $manifest)
        Write-WindowsLaunchers
        foreach ($launcher in @('copilot\copilot.cmd', 'btop\btop.cmd')) {
            Invoke-Checked -Program (Join-Path $binDirectory $launcher) -Arguments @('--version')
        }
        Invoke-Checked -Program (Join-Path $binDirectory 'pwsh\pwsh.cmd') -Arguments @('-NoProfile', '-Command', '$PSVersionTable.PSVersion.ToString()')
        $notepadLauncher = [IO.File]::ReadAllText((Join-Path $binDirectory 'notepad++\notepad++.cmd'))
        if (-not $notepadLauncher.Contains('-multiInst -settingsDir="%PD_ROOT%\config\notepad++"')) {
            throw 'Notepad++ launcher did not isolate its settings and instance.'
        }
        if ([Environment]::GetEnvironmentVariable('Path', 'User') -cne $previousUserPath) { throw 'Portable installs changed persistent PATH.' }
    }

    $templateSettingsPath = Join-Path $PSScriptRoot '..\templates\vscode\user-data\User\settings.json'
    $templateSettings = [IO.File]::ReadAllText($templateSettingsPath) | ConvertFrom-Json
    $terminalProfiles = $templateSettings.PSObject.Properties['terminal.integrated.profiles.windows'].Value
    $msysProfile = $terminalProfiles.PSObject.Properties['MSYS2 (devtools)'].Value
    $copilotSettings = $templateSettings.PSObject.Properties['github.copilot.advanced'].Value
    $enterpriseUris = $templateSettings.PSObject.Properties['github-enterprise.uris'].Value
    if ($templateSettings.PSObject.Properties['workbench.colorTheme'].Value -cne 'Default High Contrast' -or
        $enterpriseUris.Count -ne 1 -or $enterpriseUris[0] -cne 'https://mercedes-benz.ghe.com/' -or
        $copilotSettings.authProvider -cne 'github-enterprise' -or
        $msysProfile.path -cne '${env:DEVTOOLS_INSTALL_DIR}\bin\MSYS2Portable\App\msys64\usr\bin\bash.exe' -or
        $msysProfile.args.Count -ne 1 -or $msysProfile.args[0] -cne '-li' -or
        $msysProfile.icon -cne 'terminal-bash' -or
        $msysProfile.env.HOME -cne '${env:DEVTOOLS_INSTALL_DIR}\${env:USERNAME}' -or
        $msysProfile.env.devtoolsbindir -cne '${env:DEVTOOLS_INSTALL_DIR}\bin\' -or
        $msysProfile.env.devtoolscache -cne '${env:DEVTOOLS_INSTALL_DIR}\.cache\' -or
        $msysProfile.env.cmd_launcherdir -cne '${env:DEVTOOLS_INSTALL_DIR}\bin\cmd_launcher' -or
        $msysProfile.env.DEVTOOLS_CONSOLE_DIRECTORY_TO_OPEN -cne '${workspaceFolder}' -or
        $templateSettings.PSObject.Properties['clangd.path'].Value -cne '@PD_VSCODE_CLANGD_PATH@') {
        throw 'Portable VS Code settings template is missing requested defaults.'
    }

    $vsCodeFixtureRoot = Join-Path ([IO.Path]::GetTempPath()) ('terminal-portable-vscode-' + [Guid]::NewGuid().ToString('N'))
    $script:originalGetPDPackage = (Get-Command Get-PDPackage).ScriptBlock
    $originalGetPDPackage = $script:originalGetPDPackage
    $script:originalInvokeChecked = (Get-Command Invoke-Checked).ScriptBlock
    $originalInvokeChecked = $script:originalInvokeChecked
    $originalGetProcessCommand = Get-Command Get-Process
    $originalPackageDirectory = $PackageDirectory
    $originalOffline = $Offline
    $originalPath = $env:PATH
    $originalVscodePortable = $env:VSCODE_PORTABLE
    $originalCodeExe = $env:PD_CODE_EXE
    $script:vsCodeFixturePackages = @{}
    $script:vsCodeInstallCalls = [Collections.Generic.List[object]]::new()
    function Get-PDPackage {
        param([string] $Id, [string] $Platform = 'windows-x64')
        if ($script:vsCodeFixturePackages.ContainsKey($Id)) {
            return $script:vsCodeFixturePackages[$Id]
        }
        return & $script:originalGetPDPackage -Id $Id -Platform $Platform
    }
    function Invoke-Checked {
        param([string] $Program, [string[]] $Arguments)
        if ([IO.Path]::GetFileName($Program) -ine 'code.cmd') {
            throw 'VS Code installer invoked the GUI executable instead of its CLI helper.'
        }
        $script:vsCodeInstallCalls.Add([pscustomobject]@{ Program = $Program; Arguments = $Arguments })
        $extensionIndex = [Array]::IndexOf($Arguments, '--install-extension')
        if ($extensionIndex -lt 0) { return }
        $vsix = $Arguments[$extensionIndex + 1]
        if ([IO.Path]::GetExtension($vsix) -ine '.vsix' -or
            -not (Test-Path -LiteralPath $vsix -PathType Leaf)) {
            throw 'VS Code extension installation did not receive a staged .vsix file.'
        }
        $userDataIndex = [Array]::IndexOf($Arguments, '--user-data-dir')
        $extensionsIndex = [Array]::IndexOf($Arguments, '--extensions-dir')
        if ($userDataIndex -lt 0 -or $extensionsIndex -lt 0) {
            throw 'VS Code extension installation omitted portable data directories.'
        }
        $manifest = Read-PDVSCodeExtensionManifest -Path $vsix -Vsix
        $destination = Join-Path $Arguments[$extensionsIndex + 1] `
            ($manifest.publisher + '.' + $manifest.name + '-' + $manifest.version)
        [IO.Directory]::CreateDirectory($destination) | Out-Null
        [IO.File]::WriteAllText(
            (Join-Path $destination 'package.json'),
            ($manifest | ConvertTo-Json -Depth 20),
            [Text.UTF8Encoding]::new($false)
        )
    }
    function Get-Process {
        [CmdletBinding()]
        param([string] $Name)
        if ($Name -cne 'Code') { return }
        [pscustomobject]@{ Path = $script:vsCodeLegacyProcessPath }
    }
    try {
        $PlaygroundRoot = Join-Path $vsCodeFixtureRoot 'output'
        $installRoot = Join-Path $PlaygroundRoot 'install'
        $binDirectory = Join-Path $PlaygroundRoot 'bin'
        $configDirectory = Join-Path $PlaygroundRoot 'config'
        $cacheDirectory = Join-Path $PlaygroundRoot 'cache'
        $PackageDirectory = Join-Path $vsCodeFixtureRoot 'bundle'
        $Offline = $true
        $selectedTools = @('vscode')
        foreach ($directory in @($installRoot, $binDirectory, $configDirectory, $cacheDirectory,
            $PackageDirectory, (Join-Path $PlaygroundRoot 'tmp'))) {
            [IO.Directory]::CreateDirectory($directory) | Out-Null
        }

        $codePayload = Join-Path $vsCodeFixtureRoot 'code-payload'
        [IO.Directory]::CreateDirectory($codePayload) | Out-Null
        [IO.File]::WriteAllText((Join-Path $codePayload 'Code.exe'), 'VS Code fixture')
        $codeCli = Join-Path $codePayload 'bin\code.cmd'
        [IO.Directory]::CreateDirectory((Split-Path -Parent $codeCli)) | Out-Null
        [IO.File]::WriteAllText($codeCli, 'VS Code CLI fixture')
        $codeArchive = Join-Path $vsCodeFixtureRoot 'vscode-fixture.zip'
        Compress-Archive -Path (Join-Path $codePayload '*') -DestinationPath $codeArchive
        $codeHash = (Get-FileHash -LiteralPath $codeArchive -Algorithm SHA256).Hash.ToLowerInvariant()
        $codeUrl = 'https://example.invalid/vscode-fixture.zip'
        Copy-Item -LiteralPath $codeArchive -Destination (Join-Path $PackageDirectory ($codeHash + '-vscode-fixture.zip'))
        $script:vsCodeFixturePackages.vscode = [pscustomobject]@{
            Id = 'vscode'; Version = 'fixture-1'; Sha256 = $codeHash; Url = $codeUrl
            Archive = 'zip'; Executable = 'Code.exe'; Repository = 'fixture'
        }
        $legacyCodeDirectory = Join-Path $installRoot 'vscode\fixture-1'
        [IO.Directory]::CreateDirectory($legacyCodeDirectory) | Out-Null
        $legacyCodeExecutable = Join-Path $legacyCodeDirectory 'Code.exe'
        [IO.File]::WriteAllText($legacyCodeExecutable, 'running legacy VS Code fixture')
        $legacyExecutableHash = (Get-FileHash -LiteralPath $legacyCodeExecutable -Algorithm SHA256).Hash
        [IO.File]::WriteAllText(
            (Join-Path $legacyCodeDirectory '.terminal-package.json'),
            (@{
                id = 'vscode'; version = 'fixture-1'; sha256 = $codeHash
                executable = 'Code.exe'; executableSha256 = $legacyExecutableHash
            } | ConvertTo-Json)
        )
        $script:vsCodeLegacyProcessPath = $legacyCodeExecutable

        Add-Type -AssemblyName System.IO.Compression.FileSystem
        foreach ($extension in @(
            [pscustomobject]@{ Id = 'vscode-taskexplorer'; Publisher = 'spmeesseman'; Name = 'vscode-taskexplorer'; Version = '3.2.1' },
            [pscustomobject]@{ Id = 'vscode-clangd'; Publisher = 'llvm-vs-code-extensions'; Name = 'vscode-clangd'; Version = '0.6.0' }
        )) {
            $extensionSource = Join-Path $vsCodeFixtureRoot ($extension.Id + '-source')
            $extensionDirectory = Join-Path $extensionSource 'extension'
            [IO.Directory]::CreateDirectory($extensionDirectory) | Out-Null
            $extensionManifest = @{
                publisher = $extension.Publisher; name = $extension.Name; version = $extension.Version
            }
            [IO.File]::WriteAllText(
                (Join-Path $extensionDirectory 'package.json'),
                ($extensionManifest | ConvertTo-Json),
                [Text.UTF8Encoding]::new($false)
            )
            $extensionZip = Join-Path $vsCodeFixtureRoot ($extension.Id + '.zip')
            $extensionArchive = [IO.Compression.ZipFile]::Open(
                $extensionZip, [IO.Compression.ZipArchiveMode]::Create
            )
            try {
                [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                    $extensionArchive, (Join-Path $extensionDirectory 'package.json'), 'extension/package.json'
                ) | Out-Null
            } finally { $extensionArchive.Dispose() }
            $vsix = Join-Path $vsCodeFixtureRoot ($extension.Id + '.vsix')
            Copy-Item -LiteralPath $extensionZip -Destination $vsix
            $sha = (Get-FileHash -LiteralPath $vsix -Algorithm SHA256).Hash.ToLowerInvariant()
            $url = 'https://example.invalid/vspackage'
            Copy-Item -LiteralPath $vsix -Destination (Join-Path $PackageDirectory ($sha + '-vspackage'))
            $script:vsCodeFixturePackages[$extension.Id] = [pscustomobject]@{
                Id = $extension.Id; Version = $extension.Version; Sha256 = $sha
                Url = $url; Archive = 'vsix'; Executable = ($extension.Publisher + '.' + $extension.Name)
                Repository = 'visualstudio-marketplace'
            }
        }

        $legacyUserData = Join-Path $configDirectory 'vscode\user-data'
        $legacyExtensions = Join-Path $configDirectory 'vscode\extensions'
        $legacySettings = Join-Path $legacyUserData 'User\settings.json'
        $legacyClangd = Join-Path $vsCodeFixtureRoot 'previous-install\personal-tools\bin\vs_code\data\user-data\User\globalStorage\llvm-vs-code-extensions.vscode-clangd\install\23.1.0\clangd_23.1.0\bin\clangd.exe'
        [IO.Directory]::CreateDirectory((Split-Path -Parent $legacySettings)) | Out-Null
        [IO.Directory]::CreateDirectory((Split-Path -Parent $legacyClangd)) | Out-Null
        [IO.File]::WriteAllText($legacyClangd, 'clangd fixture')
        $legacyClangdJson = $legacyClangd.Replace('\', '\\')
        [IO.File]::WriteAllText($legacySettings, ('{"custom.setting":"keep","clangd.path":"' + $legacyClangdJson + '"}'))
        foreach ($extension in @(
            [pscustomobject]@{ Publisher = 'llvm-vs-code-extensions'; Name = 'vscode-clangd'; Version = '0.6.0' },
            [pscustomobject]@{ Publisher = 'foxundermoon'; Name = 'shell-format'; Version = '7.2.8' }
        )) {
            $extensionId = $extension.Publisher + '.' + $extension.Name
            $installedDirectory = Join-Path $legacyExtensions ($extensionId + '-' + $extension.Version)
            [IO.Directory]::CreateDirectory($installedDirectory) | Out-Null
            [IO.File]::WriteAllText(
                (Join-Path $installedDirectory 'package.json'),
                (@{ publisher = $extension.Publisher; name = $extension.Name; version = $extension.Version } | ConvertTo-Json)
            )
        }

        Install-PortableWindowsTools
        $vsCodeDirectory = Join-Path $binDirectory 'vs_code'
        $vsCodeExecutable = Join-Path $vsCodeDirectory 'Code.exe'
        if (-not (Test-Path -LiteralPath $legacyCodeExecutable -PathType Leaf)) {
            throw 'The existing VS Code installation was moved while it had a running process.'
        }
        $portableUserData = Join-Path $vsCodeDirectory 'data\user-data'
        $portableExtensions = Join-Path $vsCodeDirectory 'data\extensions'
        if (-not (Test-Path -LiteralPath $vsCodeExecutable -PathType Leaf)) {
            throw 'VS Code was not installed directly under bin\vs_code.'
        }
        foreach ($extension in @(
            'spmeesseman.vscode-taskexplorer-3.2.1',
            'llvm-vs-code-extensions.vscode-clangd-0.6.0',
            'foxundermoon.shell-format-7.2.8'
        )) {
            if (-not (Test-Path -LiteralPath (Join-Path $portableExtensions $extension) -PathType Container)) {
                throw "Portable VS Code extension data is missing: $extension"
            }
        }
        $portableSettings = [IO.File]::ReadAllText((Join-Path $portableUserData 'User\settings.json'))
        $portableClangdPath = (Join-Path $portableUserData 'User\globalStorage\llvm-vs-code-extensions.vscode-clangd\install\23.1.0\clangd_23.1.0\bin\clangd.exe').Replace('\', '\\')
        if (-not $portableSettings.Contains('"custom.setting":"keep"') -or
            -not $portableSettings.Contains('"clangd.path":"' + $portableClangdPath + '"')) {
            throw 'VS Code user settings were not preserved and generated from the portable install path.'
        }
        if (([IO.File]::ReadAllText($legacySettings)) -cne ('{"custom.setting":"keep","clangd.path":"' + $legacyClangdJson + '"}')) {
            throw 'The pre-existing VS Code settings were modified instead of copied.'
        }
        if (Test-Path -LiteralPath (Join-Path $binDirectory 'code\code.cmd')) {
            throw 'VS Code generated a PATH launcher.'
        }
        $msysRoot = Join-Path $installRoot 'msys2'
        $launcherMsysRoot = $msysRoot
        $stateDirectory = Join-Path $PlaygroundRoot 'state'
        [IO.Directory]::CreateDirectory($stateDirectory) | Out-Null
        [IO.File]::WriteAllText((Join-Path $stateDirectory 'windows-commands.tsv'), '')
        Write-WindowsLaunchers
        if (Test-Path -LiteralPath (Join-Path $binDirectory 'code\code.cmd')) {
            throw 'Windows launcher generation exposed VS Code through bin\code.'
        }
        if ([Environment]::GetEnvironmentVariable('Path', 'Process') -cne $originalPath -or
            [Environment]::GetEnvironmentVariable('VSCODE_PORTABLE', 'Process') -cne $originalVscodePortable -or
            [Environment]::GetEnvironmentVariable('PD_CODE_EXE', 'Process') -cne $originalCodeExe) {
            throw 'VS Code modified PATH or a process environment setting.'
        }
        $managedPaths = @(Get-PDManagedPathEntries)
        if ($managedPaths -contains $vsCodeDirectory -or $managedPaths -contains (Join-Path $binDirectory 'code')) {
            throw 'VS Code directories were added to managed PATH entries.'
        }
        $windowsCommands = [IO.File]::ReadAllText((Join-Path $stateDirectory 'windows-commands.tsv'))
        if ($windowsCommands -match '(?m)^code\t') {
            throw 'VS Code was added to the managed command manifest.'
        }
        $extensionCalls = @($script:vsCodeInstallCalls | Where-Object {
            $_.Arguments -contains '--install-extension'
        })
        if ($extensionCalls.Count -ne 1 -or
            -not $extensionCalls[0].Arguments.Contains('--user-data-dir') -or
            -not $extensionCalls[0].Arguments.Contains('--extensions-dir')) {
            throw 'VS Code did not install only the missing default extension into portable data.'
        }

        $nativeEnvironmentNames = @(
            'PD_FZF_EXE', 'PD_BTOP_EXE', 'PD_YAZI_EXE', 'PD_YA_EXE',
            'PD_RUSTIFIEDGIT_EXE', 'PD_WEZTERM_EXE', 'PD_GHS_COMPDB_ROOT',
            'PD_PLAYGROUND_PATH_DEPTH'
        )
        $nativeEnvironment = @{}
        foreach ($name in $nativeEnvironmentNames) {
            $nativeEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
        }
        try {
            $fzf = Join-Path $installRoot 'fzf\fixture\fzf.exe'
            $btop = Join-Path $installRoot 'btop\fixture\btop4win.exe'
            $yazi = Join-Path $installRoot 'yazi\fixture\yazi.exe'
            $ya = Join-Path $installRoot 'yazi\fixture\ya.exe'
            $rustifiedGit = Join-Path $installRoot 'rustifiedgit\fixture\rustifiedgit.exe'
            $wezterm = Join-Path $installRoot 'wezterm\fixture\wezterm.exe'
            $weztermGui = Join-Path $installRoot 'wezterm\fixture\wezterm-gui.exe'
            $notepad = Join-Path $installRoot 'notepad++\fixture\notepad++.exe'
            foreach ($path in @($fzf, $btop, $yazi, $ya, $rustifiedGit, $wezterm, $weztermGui, $notepad)) {
                [IO.Directory]::CreateDirectory((Split-Path -Parent $path)) | Out-Null
                [IO.File]::WriteAllText($path, 'native fixture')
            }
            $externalMsysRoot = Join-Path $vsCodeFixtureRoot 'external-msys'
            $externalCommands = @(
                (Join-Path $externalMsysRoot 'usr\bin\bash.exe'),
                (Join-Path $externalMsysRoot 'usr\bin\git.exe'),
                (Join-Path $externalMsysRoot 'ucrt64\bin\fd.exe')
            )
            foreach ($path in $externalCommands) {
                [IO.Directory]::CreateDirectory((Split-Path -Parent $path)) | Out-Null
                [IO.File]::WriteAllText($path, 'external MSYS fixture')
            }
            [IO.Directory]::CreateDirectory((Join-Path $binDirectory 'code')) | Out-Null
            [IO.File]::WriteAllText(
                (Join-Path $binDirectory 'code\code.cmd'),
                "@echo off`r`nrem Managed by terminal-setup.`r`n"
            )
            [IO.File]::WriteAllLines((Join-Path $stateDirectory 'windows-commands.tsv'), @(
                "bash`t$($externalCommands[0])",
                "git`t$($externalCommands[1])",
                "fd`t$($externalCommands[2])",
                "code`tinstall/vscode/Code.exe",
                "notepad++`tinstall/notepad++/fixture/notepad++.exe"
            ))
            $env:PD_FZF_EXE = $fzf
            $env:PD_BTOP_EXE = $btop
            $env:PD_YAZI_EXE = $yazi
            $env:PD_YA_EXE = $ya
            $env:PD_RUSTIFIEDGIT_EXE = $rustifiedGit
            $env:PD_WEZTERM_EXE = $wezterm
            $env:PD_GHS_COMPDB_ROOT = $null
            $selectedTools = @('fzf', 'btop', 'yazi', 'rustifiedgit', 'wezterm')
            $yaziConfig = Join-Path $configDirectory 'yazi\yazi.toml'
            [IO.Directory]::CreateDirectory((Split-Path -Parent $yaziConfig)) | Out-Null
            [IO.File]::WriteAllText($yaziConfig, 'preserve user yazi config')
            Copy-PDWindowsNativeConfiguration -InstallerRoot $repository
            Copy-PDWindowsRuntimeHelpers -InstallerRoot $repository
            if ([IO.File]::ReadAllText($yaziConfig) -cne 'preserve user yazi config') {
                throw 'Native-only setup overwrote an existing Yazi configuration.'
            }
            $nativeWezTermConfig = Join-Path $configDirectory 'wezterm\wezterm-native.lua'
            if (-not (Test-Path -LiteralPath $nativeWezTermConfig -PathType Leaf)) {
                throw 'Native-only setup did not seed the WezTerm no-MSYS2 configuration.'
            }
            Write-PDNativeWindowsCommandManifest -NoMsys2 -Msys2Roots @($msysRoot, $externalMsysRoot)
            $nativeManifest = [IO.File]::ReadAllText((Join-Path $stateDirectory 'windows-commands.tsv'))
            if (-not (Test-Path -LiteralPath $notepad -PathType Leaf)) {
                throw "The preserved native command fixture is missing: $notepad"
            }
            if ($nativeManifest -match '(?m)^code\t' -or
                -not $nativeManifest.Contains("fzf`t") -or
                -not $nativeManifest.Contains("btop`t") -or
                -not $nativeManifest.Contains("yazi`t") -or
                -not $nativeManifest.Contains("ya`t") -or
                -not $nativeManifest.Contains("rustifiedgit`t") -or
                -not $nativeManifest.Contains("wezterm`t") -or
                -not $nativeManifest.Contains("notepad++`t") -or
                $nativeManifest -match '(?m)^(bash|git|fd)\t' -or
                $nativeManifest.Contains('external-msys')) {
                throw ('The native-only manifest did not retain standalone tools and exclude MSYS2 commands: ' +
                    $nativeManifest)
            }
            if (Test-Path -LiteralPath (Join-Path $binDirectory 'code\code.cmd')) {
                throw 'The obsolete managed Code launcher was not removed.'
            }
            if (Test-Path -LiteralPath $msysRoot) {
                throw 'The native-only fixture unexpectedly created an MSYS2 runtime.'
            }
            Write-WindowsLaunchers -NoMsys2
            Write-YaziIntegrationLaunchers
            $psexeLauncher = Join-Path $binDirectory 'wezterm\psexe-yazi.cmd'
            if (-not (Test-Path -LiteralPath $psexeLauncher -PathType Leaf) -or
                -not [IO.File]::ReadAllText($psexeLauncher).Contains('open-psexe-tab.ps1')) {
                throw 'Native-only setup did not create the Yazi PowerShell-tab launcher.'
            }
            $nativeActivation = Join-Path $PlaygroundRoot 'activate-native.sh'
            Write-PDNativeBashActivation -TemplatePath (Join-Path $repository 'lib\native-activate.sh')
            if (-not (Test-Path -LiteralPath $nativeActivation -PathType Leaf) -or
                -not [IO.File]::ReadAllText($nativeActivation).Contains(
                    '# Managed by terminal-setup native-only activation.')) {
                throw 'Native-only setup did not create its sourceable Bash activation.'
            }
            $nativePowerShellActivation = Join-Path $PlaygroundRoot 'activate-native.ps1'
            Write-PDNativePowerShellActivation -TemplatePath (Join-Path $repository 'lib\native-activate.ps1')
            if (-not (Test-Path -LiteralPath $nativePowerShellActivation -PathType Leaf) -or
                -not [IO.File]::ReadAllText($nativePowerShellActivation).Contains('function global:yazi')) {
                throw 'Native-only setup did not create its sourceable PowerShell Yazi integration.'
            }
            $yaziLauncher = Join-Path $binDirectory 'yazi\yazi.cmd'
            $selectedDirectory = Join-Path $PlaygroundRoot 'state\selected-yazi-directory'
            [IO.Directory]::CreateDirectory($selectedDirectory) | Out-Null
            [IO.File]::WriteAllText(
                $yaziLauncher,
                "@echo off`r`nif defined PD_TEST_YAZI_OUTPUT >""%PD_YAZI_CWD_FILE%"" echo %PD_TEST_YAZI_OUTPUT%`r`nexit /b 0`r`n"
            )
            $previousRoot = $env:PD_PLAYGROUND_ROOT
            $previousOutput = $env:PD_TEST_YAZI_OUTPUT
            $previousYaziCwdFile = $env:PD_YAZI_CWD_FILE
            $originalLocation = Get-Location
            try {
                $env:PD_TEST_YAZI_OUTPUT = $selectedDirectory
                . $nativePowerShellActivation
                Set-Location -LiteralPath $PlaygroundRoot
                yazi
                if ((Get-Location).Path -cne $selectedDirectory) {
                    throw 'Native PowerShell Yazi activation did not change to Yazi final directory.'
                }
                if ($env:PD_YAZI_CWD_FILE -cne $previousYaziCwdFile) {
                    throw 'Native PowerShell Yazi activation did not restore PD_YAZI_CWD_FILE.'
                }
            } finally {
                Set-Location -LiteralPath $originalLocation.Path
                $env:PD_PLAYGROUND_ROOT = $previousRoot
                $env:PD_TEST_YAZI_OUTPUT = $previousOutput
                $env:PD_YAZI_CWD_FILE = $previousYaziCwdFile
            }
            foreach ($launcher in @(
                'fzf\fzf.cmd', 'btop\btop.cmd', 'yazi\yazi.cmd',
                'yazi\ya.cmd', 'rustifiedgit\rustifiedgit.cmd', 'wezterm\wezterm.cmd'
            )) {
                $launcherText = [IO.File]::ReadAllText((Join-Path $binDirectory $launcher))
                if ($launcherText.Contains('PD_MSYS2_ROOT') -or $launcherText.Contains('MSYSTEM=')) {
                    throw "The native-only launcher contains MSYS2 settings: $launcher"
                }
            }
            $rustifiedGitLauncher = [IO.File]::ReadAllText((Join-Path $binDirectory 'rustifiedgit\rustifiedgit.cmd'))
            if (-not $rustifiedGitLauncher.Contains('if not defined HOME set "HOME=%USERPROFILE%"') -or
                $rustifiedGitLauncher.Contains('configured d_t home is unavailable')) {
                throw 'The native RustifiedGit launcher still requires private or configured d_t MSYS2.'
            }
            $weztermLauncher = [IO.File]::ReadAllText((Join-Path $binDirectory 'wezterm\wezterm.cmd'))
            if (-not $weztermLauncher.Contains('PD_NO_PRIVATE_MSYS2=1') -or
                -not $weztermLauncher.Contains('wezterm-native.lua')) {
                throw 'The native WezTerm launcher did not select the no-MSYS2 config.'
            }
            $bashCommand = Get-Command bash -ErrorAction SilentlyContinue
            if ($bashCommand -and $bashCommand.Path) {
                & $bashCommand.Path -n $nativeActivation
                if ($LASTEXITCODE -ne 0) { throw 'The generated native Bash activation failed syntax validation.' }
                $bashPlatform = & $bashCommand.Path --noprofile --norc -c 'uname -s' 2>&1
                if ($LASTEXITCODE -eq 0 -and ($bashPlatform -join "`n") -match '(?i)(MSYS|MINGW|CYGWIN)') {
                    $activationProbe = '. "$1" || exit $?; type yazi >/dev/null 2>&1 && type rustifiedgit >/dev/null 2>&1 && type wezterm >/dev/null 2>&1'
                    & $bashCommand.Path --noprofile --norc -c $activationProbe bash $nativeActivation
                    if ($LASTEXITCODE -ne 0) {
                        throw 'Sourcing activate-native.sh did not expose the selected native tools.'
                    }
                }
            }
        } finally {
            foreach ($name in $nativeEnvironmentNames) {
                [Environment]::SetEnvironmentVariable($name, $nativeEnvironment[$name], 'Process')
            }
        }
    } finally {
        Set-Item Function:Get-PDPackage -Value $originalGetPDPackage
        Set-Item Function:Invoke-Checked -Value $originalInvokeChecked
        if ($originalGetProcessCommand.CommandType -eq 'Function') {
            Set-Item Function:Get-Process -Value $originalGetProcessCommand.ScriptBlock
        } else {
            Remove-Item Function:Get-Process -ErrorAction SilentlyContinue
        }
        $PackageDirectory = $originalPackageDirectory
        $Offline = $originalOffline
        $env:PATH = $originalPath
        $env:VSCODE_PORTABLE = $originalVscodePortable
        $env:PD_CODE_EXE = $originalCodeExe
        if (Test-Path -LiteralPath $vsCodeFixtureRoot) { Remove-Item -LiteralPath $vsCodeFixtureRoot -Recurse -Force }
        $PlaygroundRoot = Join-Path $PSScriptRoot '..\.ci-portable'
        $PlaygroundRoot = [IO.Path]::GetFullPath($PlaygroundRoot)
        $installRoot = Join-Path $PlaygroundRoot 'install'
        $binDirectory = Join-Path $PlaygroundRoot 'bin'
        $configDirectory = Join-Path $PlaygroundRoot 'config'
        $cacheDirectory = Join-Path $PlaygroundRoot 'cache'
    }
    if ($VSCodeFixtureOnly) {
        Write-Host 'Offline portable VS Code fixture passed.'
    } else {
        Write-Host 'Native portable tools and their launchers passed.'
    }
} finally {
    foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process') }
    if ([Environment]::GetEnvironmentVariable('Path', 'User') -cne $previousUserPath) {
        [Environment]::SetEnvironmentVariable('Path', $previousUserPath, 'User')
    }
}
