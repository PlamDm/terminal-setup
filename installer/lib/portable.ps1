# Native portable applications: no global installers or machine PATH changes.
function Copy-PDDirectoryIfMissing {
    param([string] $Source, [string] $Destination)
    if (Test-Path -LiteralPath $Destination) { return }
    if (Test-Path -LiteralPath $Source -PathType Container) {
        Copy-Item -LiteralPath $Source -Destination $Destination -Recurse
    } else {
        [IO.Directory]::CreateDirectory($Destination) | Out-Null
    }
}

function Read-PDVSCodeExtensionManifest {
    param([string] $Path, [switch] $Vsix)
    if (-not $Vsix) { return [IO.File]::ReadAllText($Path) | ConvertFrom-Json }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $entry = $archive.GetEntry('extension/package.json')
        if (-not $entry) { throw "VS Code extension package has no manifest: $Path" }
        $reader = New-Object IO.StreamReader($entry.Open())
        try { return $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
    } finally { $archive.Dispose() }
}

function Install-PDVSCode {
    $package = Get-PDPackage 'vscode'
    $vsCodeDirectory = Join-Path $binDirectory 'vs_code'
    if (-not (Test-Path -LiteralPath $vsCodeDirectory)) {
        $legacyDirectory = Join-Path (Join-Path $installRoot 'vscode') $package.Version
        $legacyRecord = Join-Path $legacyDirectory '.terminal-package.json'
        if (Test-Path -LiteralPath $legacyRecord -PathType Leaf) {
            $legacy = Get-Content -LiteralPath $legacyRecord -Raw | ConvertFrom-Json
            $legacyExecutable = Join-Path $legacyDirectory $legacy.executable
            $legacyIsVerified = $legacy.id -ceq 'vscode' -and
                $legacy.version -ceq $package.Version -and
                $legacy.sha256 -ceq $package.Sha256 -and
                $legacy.executable -ceq 'Code.exe' -and
                (Test-Path -LiteralPath $legacyExecutable -PathType Leaf) -and
                (Get-FileHash -LiteralPath $legacyExecutable).Hash -ieq $legacy.executableSha256
            $legacyCodeIsRunning = $false
            if ($legacyIsVerified) {
                $legacyCodeIsRunning = @(
                    Get-Process -Name Code -ErrorAction SilentlyContinue | Where-Object {
                        -not $_.Path -or [IO.Path]::GetFullPath($_.Path).Equals(
                            [IO.Path]::GetFullPath($legacyExecutable), [StringComparison]::OrdinalIgnoreCase
                        )
                    }
                ).Count -gt 0
            }
            if ($legacyIsVerified -and -not $legacyCodeIsRunning) {
                [IO.Directory]::CreateDirectory((Split-Path -Parent $vsCodeDirectory)) | Out-Null
                Move-Item -LiteralPath $legacyDirectory -Destination $vsCodeDirectory
            } elseif ($legacyIsVerified) {
                Write-Warning "Preserving the existing VS Code installation at $legacyDirectory because it may be running; installing a separate portable copy."
            } else {
                Write-Warning "Preserving the existing VS Code installation at $legacyDirectory; it does not match the current package lock."
            }
        }
    }

    $executable = Install-PDArchive -Id vscode -Name 'vscode' -Executable 'Code.exe' `
        -DestinationDirectory $vsCodeDirectory
    $dataDirectory = Join-Path $vsCodeDirectory 'data'
    $userDataDirectory = Join-Path $dataDirectory 'user-data'
    $extensionsDirectory = Join-Path $dataDirectory 'extensions'
    $legacyUserData = Join-Path $configDirectory 'vscode\user-data'
    $legacyExtensions = Join-Path $configDirectory 'vscode\extensions'
    $templateUserData = Join-Path $PSScriptRoot '..\templates\vscode\user-data'
    [IO.Directory]::CreateDirectory($dataDirectory) | Out-Null
    $userDataSource = if (Test-Path -LiteralPath $legacyUserData -PathType Container) {
        $legacyUserData
    } else { $templateUserData }
    Copy-PDDirectoryIfMissing -Source $userDataSource -Destination $userDataDirectory
    Copy-PDDirectoryIfMissing -Source $legacyExtensions -Destination $extensionsDirectory

    $settingsPath = Join-Path $userDataDirectory 'User\settings.json'
    if (-not (Test-Path -LiteralPath $settingsPath -PathType Leaf)) {
        $templateSettings = Join-Path $templateUserData 'User\settings.json'
        if (Test-Path -LiteralPath $templateSettings -PathType Leaf) {
            [IO.Directory]::CreateDirectory((Split-Path -Parent $settingsPath)) | Out-Null
            Copy-Item -LiteralPath $templateSettings -Destination $settingsPath
        }
    }
    if (Test-Path -LiteralPath $settingsPath -PathType Leaf) {
        $settings = [IO.File]::ReadAllText($settingsPath)
        $legacyPrefix = (Join-Path $legacyUserData 'User').TrimEnd('\', '/') + '\'
        $portablePrefix = (Join-Path $userDataDirectory 'User').TrimEnd('\', '/') + '\'
        $match = [regex]::Match($settings, '"clangd\.path"\s*:\s*"(?<path>[^"]+)"')
        if ($match.Success) {
            $storedPath = $match.Groups['path'].Value.Replace('\\', '\').Replace('/', '\')
            if ($storedPath.StartsWith($legacyPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                $portableClangdPath = ($portablePrefix + $storedPath.Substring($legacyPrefix.Length)).Replace('\', '\\')
                $start = $match.Groups['path'].Index
                $settings = $settings.Substring(0, $start) + $portableClangdPath +
                    $settings.Substring($start + $match.Groups['path'].Length)
                [IO.File]::WriteAllText($settingsPath, $settings, [Text.UTF8Encoding]::new($false))
            }
        }
    }
    $cli = Join-Path $vsCodeDirectory 'bin\code.cmd'
    if (-not (Test-Path -LiteralPath $cli -PathType Leaf)) {
        throw "The VS Code package is missing its command-line helper: $cli"
    }
    Invoke-Checked -Program $cli -Arguments @('--version')

    foreach ($extensionPackageId in @('vscode-taskexplorer', 'vscode-clangd')) {
        $extensionPackage = Get-PDPackage $extensionPackageId
        $extensionId = $extensionPackage.Executable
        $installedExtension = Join-Path $extensionsDirectory ($extensionId + '-' + $extensionPackage.Version)
        $installedManifest = Join-Path $installedExtension 'package.json'
        if (Test-Path -LiteralPath $installedExtension) {
            if (-not (Test-Path -LiteralPath $installedManifest -PathType Leaf)) {
                throw "Existing VS Code extension is incomplete: $installedExtension"
            }
            $installed = Read-PDVSCodeExtensionManifest -Path $installedManifest
            if (($installed.publisher + '.' + $installed.name) -cne $extensionId -or
                $installed.version -cne $extensionPackage.Version) {
                throw "Existing VS Code extension does not match its pinned package: $installedExtension"
            }
            continue
        }

        $vsix = Save-PDLockedFile -Url $extensionPackage.Url -Sha256 $extensionPackage.Sha256
        $metadata = Read-PDVSCodeExtensionManifest -Path $vsix -Vsix
        if (($metadata.publisher + '.' + $metadata.name) -cne $extensionId -or
            $metadata.version -cne $extensionPackage.Version) {
            throw "VS Code extension package identity does not match its lock: $extensionPackageId"
        }
        $installVsix = Join-Path (Join-Path $PlaygroundRoot 'tmp') (
            'vscode-extension-' + [Guid]::NewGuid().ToString('N') + '.vsix'
        )
        try {
            Copy-Item -LiteralPath $vsix -Destination $installVsix
            Invoke-Checked -Program $cli -Arguments @(
                '--user-data-dir', $userDataDirectory,
                '--extensions-dir', $extensionsDirectory,
                '--install-extension', $installVsix,
                '--force'
            )
        } finally {
            if (Test-Path -LiteralPath $installVsix -PathType Leaf) {
                Remove-Item -LiteralPath $installVsix -Force
            }
        }
        if (-not (Test-Path -LiteralPath $installedManifest -PathType Leaf)) {
            throw "VS Code did not install the requested extension: $extensionId"
        }
        $installed = Read-PDVSCodeExtensionManifest -Path $installedManifest
        if (($installed.publisher + '.' + $installed.name) -cne $extensionId -or
            $installed.version -cne $extensionPackage.Version) {
            throw "Installed VS Code extension does not match its pinned package: $extensionId"
        }
    }

    Write-Host "[playground] VS Code installed at $vsCodeDirectory with portable user data and extensions."
}

function Install-PortableWindowsTools {
    if (Test-PDSelected 'yazi') {
        $env:PD_YAZI_EXE = Install-PDArchive -Id yazi -Name yazi -Executable 'yazi.exe'
        $env:PD_YA_EXE = Join-Path (Split-Path -Parent $env:PD_YAZI_EXE) 'ya.exe'
        if (-not (Test-Path -LiteralPath $env:PD_YA_EXE -PathType Leaf)) {
            throw "The locked Yazi package is missing its companion executable: $env:PD_YA_EXE"
        }
        Invoke-Checked -Program $env:PD_YAZI_EXE -Arguments @('--version')
        Invoke-Checked -Program $env:PD_YA_EXE -Arguments @('--version')
    }
    if (Test-PDSelected 'fzf') {
        $env:PD_FZF_EXE = Install-PDArchive -Id fzf -Name fzf -Executable 'fzf.exe'
        Invoke-Checked -Program $env:PD_FZF_EXE -Arguments @('--version')
    }
    if (Test-PDSelected 'rustifiedgit') {
        $env:PD_RUSTIFIEDGIT_EXE = Install-PDArchive -Id rustifiedgit -Name rustifiedgit -Executable 'rustifiedgit.exe'
        Invoke-Checked -Program $env:PD_RUSTIFIEDGIT_EXE -Arguments @('--version')
    }
    if (Test-PDSelected 'copilot') {
        $env:PD_COPILOT_EXE = Install-ZipTool -Repo 'github/copilot-cli' -Pattern '^copilot-win32-x64\.zip$' -Name 'copilot' -Executable 'copilot.exe'
    }
    if (Test-PDSelected 'pwsh') {
        $env:PD_PWSH_EXE = Install-ZipTool -Repo 'PowerShell/PowerShell' -Pattern '^PowerShell-.*-win-x64\.zip$' -Name 'powershell' -Executable 'pwsh.exe'
    }
    if (Test-PDSelected 'notepadpp') {
        $env:PD_NOTEPAD_EXE = Install-ZipTool -Repo 'notepad-plus-plus/notepad-plus-plus' -Pattern '^npp\..*\.portable\.x64\.zip$' -Name 'notepad++' -Executable 'notepad++.exe'
        $notepadDirectory = Split-Path -Parent $env:PD_NOTEPAD_EXE
        $localConfig = Join-Path $notepadDirectory 'doLocalConf.xml'
        if (-not (Test-Path -LiteralPath $localConfig)) { [IO.File]::WriteAllText($localConfig, '') }
    }

    if (Test-PDSelected 'vscode') {
        Install-PDVSCode
    }

    if (Test-PDSelected 'wezterm') {
        $fontDirectory = Join-Path $installRoot 'fonts'
        if (-not (Test-Path -LiteralPath (Join-Path $fontDirectory '.installed'))) {
            $release = Get-GitHubRelease -Repo 'ryanoasis/nerd-fonts'
            $asset = $release.assets | Where-Object { $_.name -eq 'JetBrainsMono.zip' } | Select-Object -First 1
            if (-not $asset) { throw 'JetBrainsMono Nerd Font archive was not found.' }
            $archive = Save-Asset -Asset $asset -Release $release
            [IO.Directory]::CreateDirectory($fontDirectory) | Out-Null
            Expand-Archive -LiteralPath $archive -DestinationPath $fontDirectory -Force
            [IO.File]::WriteAllText((Join-Path $fontDirectory '.installed'), '')
        }
    }
}
