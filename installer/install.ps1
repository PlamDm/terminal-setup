#requires -Version 5.1
<#
.SYNOPSIS
Install portable terminal tools under output.

.DESCRIPTION
Windows installations use the interactive installer by default. VS Code and
its user data/extensions live under output\bin\vs_code and are not added to PATH
or environment variables.

.PARAMETER Help
Print the installer options.

.PARAMETER Interactive
Choose the installation root, tools and MSYS2 setup interactively. This is the
default for regular installations.

.PARAMETER OnlyCodex
Limit the interactive tool menu to Codex.

.PARAMETER WithYaziHelpers
Install optional Yazi preview and search packages with MSYS2.

.EXAMPLE
.\install.ps1 -Help

.EXAMPLE
.\install.ps1
#>
[CmdletBinding()]
param(
    [Alias('h')]
    [switch] $Help,
    [switch] $DryRun,
    [switch] $Interactive,
    [switch] $OnlyCodex,
    [switch] $NoActivate,
    [switch] $Activate,
    [switch] $UseExistingMsys2,
    [switch] $Msys2ReadOnly,
    [string] $Profile,
    [string] $PackageDirectory,
    [switch] $Offline,
    [switch] $DownloadOnly,
    [switch] $RustifiedGitDev,
    [switch] $WithYaziHelpers,
    [ValidatePattern('^[A-Za-z]:[\\/][A-Za-z0-9._\\/-]+$')]
    [string] $Msys2Root,
    [string] $Msys2SearchPath,
    [string] $DevToolsRoot,
    [string] $PlaygroundRoot
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if ($Help) {
    @'
Usage: install.ps1 [options]

Windows installations use interactive menus by default to choose the install
root, tools and MSYS2 setup. Native-only WezTerm can still create the d_t
console launcher; that launcher uses d_t's separate MSYS2 installation.

  -Interactive            Explicitly request the interactive menus (default).
  -OnlyCodex              Limit the interactive tool menu to Codex.
  -PlaygroundRoot DIR     Set the initial installation root.
  -WithYaziHelpers        Install optional Yazi preview/search packages.
  -RustifiedGitDev        Prepare the RustifiedGit development environment.
  -PackageDirectory DIR   Use verified packages from a local bundle.
  -Offline                Never download missing packages.
  -Msys2Root DIR          Reuse an existing MSYS2 installation.
  -Msys2SearchPath DIR    Search below a folder for an MSYS2 installation.
  -UseExistingMsys2       Find and reuse an existing MSYS2 installation.
  -Msys2ReadOnly          Reuse installed MSYS2 packages without modifying them.
  -DryRun                 Preview selections without changing files.
  -Activate               Opt into persistent PATH registration.
  -NoActivate             Leave persistent PATH and profiles unchanged.
  -Help, -h               Show this help.
'@ | Write-Output
    exit 0
}
$inheritedSelectionMode = [Environment]::GetEnvironmentVariable('PD_SELECTION_MODE', 'Process')
$inheritedSelectedTools = [Environment]::GetEnvironmentVariable('PD_SELECTED_TOOLS', 'Process')
$hasInheritedSelection = -not $Interactive -and $inheritedSelectionMode -eq 'explicit' -and
    -not [string]::IsNullOrWhiteSpace($inheritedSelectedTools)
if (-not $Interactive -and -not $hasInheritedSelection -and -not $DownloadOnly) {
    $Interactive = $true
}
if (-not $Interactive -and -not $DryRun -and -not $DownloadOnly -and -not $hasInheritedSelection) {
    throw 'Run the Windows installer with -Interactive; noninteractive installations are no longer supported.'
}
if (-not $PSBoundParameters.ContainsKey('PlaygroundRoot')) {
    $PlaygroundRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'output'
}
if ($PlaygroundRoot -notmatch '^[A-Za-z]:[\\/][A-Za-z0-9._\\/-]+$') {
    throw 'PlaygroundRoot must be a Windows path without spaces or special characters.'
}
$PlaygroundRoot = [IO.Path]::GetFullPath($PlaygroundRoot).TrimEnd('\', '/')
if ($PlaygroundRoot -eq [IO.Path]::GetPathRoot($PlaygroundRoot).TrimEnd('\', '/') -or
    $PlaygroundRoot -eq [Environment]::GetFolderPath('UserProfile').TrimEnd('\', '/')) {
    throw 'Choose a dedicated installation folder, not a drive root or your user profile.'
}
if ($Activate -and $NoActivate) { throw 'Choose either -Activate or -NoActivate.' }
if ($DownloadOnly -and $Interactive) {
    throw 'The Windows interactive installer does not support -DownloadOnly.'
}
if ($RustifiedGitDev -and $OnlyCodex) { throw 'RustifiedGit development cannot be combined with -OnlyCodex.' }
if ($RustifiedGitDev -and $DownloadOnly) { throw 'RustifiedGit development requires a source checkout and cannot use -DownloadOnly.' }
$NoActivate = -not $Activate
$installRoot = Join-Path $PlaygroundRoot 'install'
$binDirectory = Join-Path $PlaygroundRoot 'bin'
$configDirectory = Join-Path $PlaygroundRoot 'config'
$cacheDirectory = Join-Path $PlaygroundRoot 'cache'
$msysRoot = Join-Path $installRoot 'msys2'
$headers = @{ 'User-Agent' = 'terminal-setup'; 'Accept' = 'application/vnd.github+json' }
$selectedTools = if ($hasInheritedSelection) {
    @($inheritedSelectedTools.Split(',') | Where-Object { $_ })
} else {
    @()
}
if ($RustifiedGitDev -and -not $hasInheritedSelection -and -not $Interactive) {
    $selectedTools = @('git')
} elseif ($RustifiedGitDev -and $selectedTools -notcontains 'git') {
    $selectedTools += 'git'
}
if (-not $hasInheritedSelection -and -not $Interactive -and
    -not $OnlyCodex -and -not $RustifiedGitDev) {
    $selectedTools = @('yazi', 'fzf', 'btop', 'rustifiedgit', 'vscode')
}
. (Join-Path $PSScriptRoot 'lib\interactive.ps1')
. (Join-Path $PSScriptRoot 'lib\packages.ps1')
. (Join-Path $PSScriptRoot 'lib\yazi-openers.ps1')
if ($Profile -and $Profile -ine 'dt-shell') {
    throw "Unknown install profile '$Profile'. Supported profiles: dt-shell."
}
if ($DevToolsRoot -and $Profile -ine 'dt-shell') {
    throw '-DevToolsRoot can only be used with -Profile dt-shell.'
}
if ($Profile -ieq 'dt-shell') {
    if ($OnlyCodex -or $RustifiedGitDev -or $Activate) {
        throw '-Profile dt-shell cannot be combined with -OnlyCodex, -RustifiedGitDev or -Activate.'
    }
    if ($WithYaziHelpers) {
        throw '-WithYaziHelpers cannot be combined with -Profile dt-shell because the selected d_t MSYS2 runtime is read-only.'
    }
    if ($Msys2SearchPath -or $UseExistingMsys2) {
        throw '-Profile dt-shell selects a specific read-only MSYS2 root; do not combine it with -Msys2SearchPath or -UseExistingMsys2.'
    }
    if (-not $hasInheritedSelection) {
        $selectedTools = @('yazi', 'fzf', 'btop', 'rustifiedgit', 'vscode')
    }
    if (-not $DevToolsRoot) {
        $devToolsRootSetting = Join-Path $configDirectory 'path\devtools-root.txt'
        if (Test-Path -LiteralPath $devToolsRootSetting -PathType Leaf) {
            $DevToolsRoot = [IO.File]::ReadAllText($devToolsRootSetting).Trim()
        } else {
            $DevToolsRoot = 'C:\MTC\d_t'
        }
    }
    if (-not (Test-PDInstallPath -Path $DevToolsRoot)) {
        throw 'The dt-shell profile requires a d_t root without spaces or special characters.'
    }
    $DevToolsRoot = [IO.Path]::GetFullPath($DevToolsRoot).TrimEnd('\', '/')
    $DevToolsHome = Join-Path $DevToolsRoot $env:USERNAME
    $profileMsysRoot = Join-Path $DevToolsRoot 'bin\MSYS2Portable\App\msys64'
    if ($Msys2Root -and -not [IO.Path]::GetFullPath($Msys2Root).TrimEnd('\', '/').Equals(
        [IO.Path]::GetFullPath($profileMsysRoot).TrimEnd('\', '/'),
        [StringComparison]::OrdinalIgnoreCase
    )) {
        throw '-Profile dt-shell uses the MSYS2 installation under DevToolsRoot; pass a matching -Msys2Root.'
    }
    $Msys2Root = $profileMsysRoot
    $msysRoot = $profileMsysRoot
    $Msys2ReadOnly = $true
}
$launcherGroups = @{}
$binLayoutPath = Join-Path $PSScriptRoot 'lib\bin-layout.tsv'
foreach ($line in [IO.File]::ReadAllLines($binLayoutPath)) {
    if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith('#')) { continue }
    $parts = $line.Split([char]9, 2)
    if ($parts.Count -ne 2 -or $parts[0] -notmatch '^[A-Za-z0-9+_-]+$' -or
        $parts[1] -notmatch '^[A-Za-z0-9+_-]+$' -or $launcherGroups.ContainsKey($parts[0])) {
        throw "Invalid or duplicate bin layout entry in $binLayoutPath."
    }
    $launcherGroups[$parts[0]] = $parts[1]
}
function Get-PDCommandGroup {
    param([string] $Name)
    if (-not $launcherGroups.ContainsKey($Name)) {
        throw "No tool directory is defined for command '$Name'."
    }
    return $launcherGroups[$Name]
}
foreach ($tool in $selectedTools) {
    if ($tool -notin @((Get-PDInteractiveCatalog -Platform windows).Id)) { throw "Unknown Windows tool selection: $tool" }
}

function Invoke-Checked {
    param([string] $Program, [string[]] $Arguments)
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed with exit code $LASTEXITCODE." }
}
function Test-PDSelected {
    param([string] $Id)
    if ($OnlyCodex) { return $Id -eq 'codex' }
    if (-not $Interactive -and $selectedTools.Count -eq 0) { return $true }
    if ($Id -eq 'pwsh' -and $selectedTools -contains 'copilot') { return $true }
    return $selectedTools -contains $Id
}
function Test-PDVSCodeOnlySelection {
    param([string[]] $SelectedTools, [switch] $OnlyCodex, [string] $Profile)
    return -not $OnlyCodex -and $Profile -ine 'dt-shell' -and
        $SelectedTools.Count -eq 1 -and $SelectedTools[0] -ceq 'vscode'
}
function Test-PDNeedsMsys2 {
    param(
        [string[]] $SelectedTools,
        [switch] $OnlyCodex,
        [string] $Profile,
        [switch] $WithYaziHelpers
    )
    if ($Profile -ieq 'dt-shell') { return $true }
    if ($OnlyCodex) { return $false }
    if ($WithYaziHelpers -and $SelectedTools -contains 'yazi') { return $true }
    return @($SelectedTools | Where-Object {
        $_ -in @('bash', 'git')
    }).Count -gt 0
}
function Remove-PDMSYS2DependentTools {
    param([string[]] $SelectedTools)
    $msysTools = @('bash', 'git')
    return [pscustomobject]@{
        SelectedTools = @($SelectedTools | Where-Object { $_ -notin $msysTools })
        SkippedTools = @($SelectedTools | Where-Object { $_ -in $msysTools })
    }
}
function Copy-PDWindowsRuntimeHelpers {
    param([string] $InstallerRoot = $PSScriptRoot)
    foreach ($file in @('configure-paths.ps1', 'set-yazi-config-home.cmd')) {
        $source = Join-Path $InstallerRoot $file
        $destination = Join-Path $PlaygroundRoot $file
        if (-not (Test-Path -LiteralPath $destination)) {
            Copy-Item -LiteralPath $source -Destination $destination
        }
    }
}
function Resolve-PDSelectedTools {
    param([string[]] $SelectedTools, [switch] $RustifiedGitDev)
    $resolved = @($SelectedTools)
    if ($resolved -contains 'copilot' -and $resolved -notcontains 'pwsh') {
        $resolved += 'pwsh'
    }
    if ($RustifiedGitDev -and $resolved -notcontains 'git') {
        $resolved += 'git'
    }
    return $resolved
}
function Add-PDPrivateMsys2Dependencies {
    param([string[]] $SelectedTools, [switch] $DtShellProfile)
    $resolved = @($SelectedTools)
    if (-not $DtShellProfile -and
        ($resolved -contains 'yazi' -or $resolved -contains 'rustifiedgit') -and
        $resolved -notcontains 'git') {
        $resolved += 'git'
    }
    return $resolved
}
function Copy-PDWindowsMissingTree {
    param([string] $SourceRoot, [string] $DestinationRoot)
    if (-not (Test-Path -LiteralPath $SourceRoot -PathType Container)) {
        throw "The native Windows template directory is missing: $SourceRoot"
    }
    $sourcePrefix = [IO.Path]::GetFullPath($SourceRoot).TrimEnd('\', '/') + '\'
    foreach ($file in Get-ChildItem -LiteralPath $SourceRoot -File -Recurse) {
        $relative = $file.FullName.Substring($sourcePrefix.Length)
        $destination = Join-Path $DestinationRoot $relative
        if (Test-Path -LiteralPath $destination) { continue }
        [IO.Directory]::CreateDirectory((Split-Path -Parent $destination)) | Out-Null
        Copy-Item -LiteralPath $file.FullName -Destination $destination
    }
}
function Copy-PDWindowsNativeConfiguration {
    param([Parameter(Mandatory)][string] $InstallerRoot)
    $templateRoot = Join-Path $PlaygroundRoot 'templates'
    $configRoot = Join-Path $PlaygroundRoot 'config'
    foreach ($item in @(
        [pscustomobject]@{ Source = 'wezterm.lua'; Relative = 'wezterm\wezterm.lua' },
        [pscustomobject]@{ Source = 'yazi\init.lua'; Relative = 'yazi\init.lua' },
        [pscustomobject]@{ Source = 'yazi\theme.toml'; Relative = 'yazi\theme.toml' },
        [pscustomobject]@{ Source = 'yazi\yazi.toml'; Relative = 'yazi\yazi.toml' },
        [pscustomobject]@{ Source = 'yazi\keymap.toml'; Relative = 'yazi\keymap.toml' }
    )) {
        $source = Join-Path $InstallerRoot $item.Source
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
            throw "A native Windows configuration source is missing: $source"
        }
        $destination = Join-Path $templateRoot $item.Relative
        if (-not (Test-Path -LiteralPath $destination)) {
            [IO.Directory]::CreateDirectory((Split-Path -Parent $destination)) | Out-Null
            Copy-Item -LiteralPath $source -Destination $destination
        }
    }
    Copy-PDWindowsMissingTree -SourceRoot (Join-Path $InstallerRoot 'templates') `
        -DestinationRoot $templateRoot
    Copy-PDWindowsMissingTree -SourceRoot $templateRoot -DestinationRoot $configRoot
    $layoutSource = Join-Path $InstallerRoot 'lib\bin-layout.tsv'
    if (-not (Test-Path -LiteralPath $layoutSource -PathType Leaf)) {
        throw "The native command layout is missing: $layoutSource"
    }
    $stateDirectory = Join-Path $PlaygroundRoot 'state'
    $layoutDestination = Join-Path $stateDirectory 'bin-layout.tsv'
    if (-not (Test-Path -LiteralPath $layoutDestination)) {
        [IO.Directory]::CreateDirectory($stateDirectory) | Out-Null
        Copy-Item -LiteralPath $layoutSource -Destination $layoutDestination
    }
}
function Get-GitHubRelease {
    param([string] $Repo, [switch] $StableMsys2)
    $id = switch ($Repo) {
        msys2/msys2-installer { 'msys2' }
        wezterm/wezterm { 'wezterm' }
        aristocratos/btop4win { 'btop' }
        github/copilot-cli { 'copilot' }
        PowerShell/PowerShell { 'pwsh' }
        notepad-plus-plus/notepad-plus-plus { 'notepadpp' }
        ryanoasis/nerd-fonts { 'font' }
        default { throw "No reviewed release is locked for $Repo." }
    }
    $package = Get-PDPackage $id
    return [pscustomobject]@{ tag_name = $package.Version; assets = @([pscustomobject]@{
        name = [IO.Path]::GetFileName(([Uri]$package.Url).AbsolutePath)
        digest = 'sha256:' + $package.Sha256; browser_download_url = $package.Url
    }) }
}
function Save-Asset {
    param([object] $Asset, [object] $Release)
    $expected = $null
    if ($Asset.digest -match '^sha256:([a-fA-F0-9]{64})$') {
        $expected = $Matches[1]
    } else {
        $checksumAsset = $Release.assets | Where-Object { $_.name -eq ($Asset.name + '.sha256') } | Select-Object -First 1
        if ($checksumAsset) {
            $checksumResponse = Invoke-WebRequest -UseBasicParsing -Uri $checksumAsset.browser_download_url
            $checksumText = if ($checksumResponse.Content -is [byte[]]) {
                [Text.Encoding]::UTF8.GetString($checksumResponse.Content)
            } else {
                [string]$checksumResponse.Content
            }
            if ($checksumText -match '\b([a-fA-F0-9]{64})\b') { $expected = $Matches[1] }
        }
    }
    if (-not $expected) { throw "No published SHA-256 was found for $($Asset.name)." }
    return (Save-PDLockedFile -Url $Asset.browser_download_url -Sha256 $expected.ToLowerInvariant())
}
function Find-InstalledTool {
    param([string] $Name, [string] $Executable)
    $directory = Join-Path $installRoot $Name
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) { return $null }
    $found = @(Get-ChildItem -LiteralPath $directory -Recurse -File -Filter $Executable)
    if ($found.Count -eq 0) { return $null }
    if ($found.Count -eq 1) { return $found[0].FullName }
    $manifest = Join-Path $PlaygroundRoot 'state\windows-commands.tsv'
    if (Test-Path -LiteralPath $manifest -PathType Leaf) {
        $targets = @([IO.File]::ReadAllLines($manifest) | ForEach-Object {
            $parts = $_.Split([char]9, 2)
            if ($parts.Count -eq 2) {
                if ([IO.Path]::IsPathRooted($parts[1])) { [IO.Path]::GetFullPath($parts[1]) }
                else { [IO.Path]::GetFullPath((Join-Path $PlaygroundRoot $parts[1])) }
            }
        })
        $active = @($found | Where-Object { $targets -icontains $_.FullName })
        if ($active.Count -eq 1) { return $active[0].FullName }
    }
    throw "Multiple installed versions of $Name were found, but no unique active version is recorded in $manifest. No version was changed."
}
function Install-ZipTool {
    param([string] $Repo, [string] $Pattern, [string] $Name, [string] $Executable)
    $installed = Find-InstalledTool -Name $Name -Executable $Executable
    if ($installed) {
        Write-Host "[playground] Keeping installed $Name at $installed."
        return $installed
    }
    $release = Get-GitHubRelease -Repo $Repo
    $asset = $release.assets | Where-Object { $_.name -match $Pattern } | Select-Object -First 1
    if (-not $asset) { throw "No suitable $Name archive exists in $Repo." }
    $destination = Join-Path (Join-Path $installRoot $Name) $release.tag_name
    if (Test-Path -LiteralPath $destination) { throw "Incomplete installation at $destination. No existing directory was overwritten." }
    $archive = Save-Asset -Asset $asset -Release $release
    $staging = Join-Path (Join-Path $PlaygroundRoot 'tmp') ('package-' + [Guid]::NewGuid().ToString('N'))
    try {
        Expand-PDLockedArchive -File $archive -Archive zip -Destination $staging
        $found = @(Get-ChildItem -LiteralPath $staging -Recurse -File -Filter $Executable)
        if ($found.Count -ne 1) { throw "Expected one $Executable in $Name." }
        $relative = $found[0].FullName.Substring($staging.Length + 1)
        [IO.Directory]::CreateDirectory((Split-Path -Parent $destination)) | Out-Null
        Move-Item -LiteralPath $staging -Destination $destination
        return (Join-Path $destination $relative)
    } finally {
        if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
    }
}
function Install-Msys2 {
    $bashPath = Join-Path $msysRoot 'usr\bin\bash.exe'
    if (Test-Path -LiteralPath $bashPath) {
        if (-not (Test-Path -LiteralPath (Join-Path $msysRoot 'usr\bin\pacman.exe')) -or
            -not (Test-Path -LiteralPath (Join-Path $msysRoot 'usr\bin\cygpath.exe'))) {
            throw "$msysRoot does not contain a valid MSYS2 installation."
        }
        return
    }
    $release = Get-GitHubRelease -Repo 'msys2/msys2-installer' -StableMsys2
    $asset = $release.assets | Where-Object { $_.name -match '^msys2-base-x86_64-.*\.sfx\.exe$' } | Select-Object -First 1
    if (-not $asset) { throw 'No stable x64 MSYS2 base archive was found.' }
    $archive = Save-Asset -Asset $asset -Release $release
    $staging = Join-Path (Join-Path $PlaygroundRoot 'tmp') ('msys2-' + [Guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($staging) | Out-Null
    try {
        $process = Start-Process -FilePath $archive -ArgumentList @('-y', ('-o' + $staging)) -PassThru -Wait
        if ($process.ExitCode -ne 0) { throw "MSYS2 archive extraction failed with exit code $($process.ExitCode)." }
        Move-Item -LiteralPath (Join-Path $staging 'msys64') -Destination $msysRoot
    } finally { Remove-Item -LiteralPath $staging -Recurse -Force }
    if (-not (Test-Path -LiteralPath $bashPath)) { throw "MSYS2 archive did not create $bashPath." }
}
function Test-Msys2Installation {
    param([string] $Path)
    foreach ($relativePath in @('usr\bin\bash.exe', 'usr\bin\pacman.exe', 'usr\bin\cygpath.exe')) {
        if (-not (Test-Path -LiteralPath (Join-Path $Path $relativePath) -PathType Leaf)) { return $false }
    }
    return $true
}
function Find-Msys2UnderPath {
    param([string] $Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        throw "The MSYS2 search folder does not exist: $Path"
    }
    $searchRoot = [IO.Path]::GetFullPath($Path)
    if (Test-Msys2Installation -Path $searchRoot) { return $searchRoot.TrimEnd('\', '/') }
    foreach ($match in (Get-ChildItem -LiteralPath $searchRoot -Directory `
        -Filter 'msys64' -Recurse -Force -ErrorAction SilentlyContinue)) {
        if (Test-Msys2Installation -Path $match.FullName) {
            return [IO.Path]::GetFullPath($match.FullName).TrimEnd('\', '/')
        }
    }
    return $null
}
function Find-SystemMsys2 {
    param([switch] $SearchFixedDrives)
    $candidates = @()
    if ($env:MSYS2_ROOT) { $candidates += $env:MSYS2_ROOT }
    if ($env:SystemDrive) { $candidates += (Join-Path $env:SystemDrive 'msys64') }
    if ($env:USERPROFILE) {
        foreach ($relativePath in @(
            'msys64', 'tools\msys64', 'scoop\apps\msys2\current',
            'scoop\apps\msys64\current'
        )) {
            $candidates += (Join-Path $env:USERPROFILE $relativePath)
        }
    }

    # MSYS2 has no reliable registry entry, so check its conventional folders
    # on each fixed drive as well as executable locations already on PATH.
    foreach ($drive in [IO.DriveInfo]::GetDrives()) {
        if ($drive.DriveType -ne [IO.DriveType]::Fixed) { continue }
        foreach ($relativePath in @(
            'msys64', 'msys2', 'tools\msys64', 'tools\msys2',
            'dev\msys64', 'apps\msys64'
        )) {
            $candidates += (Join-Path $drive.RootDirectory.FullName $relativePath)
        }
    }
    foreach ($commandName in @('pacman.exe', 'bash.exe', 'cygpath.exe')) {
        foreach ($command in @(Get-Command $commandName -All -ErrorAction SilentlyContinue)) {
            $commandPath = $null
            $pathProperty = $command.PSObject.Properties['Path']
            $sourceProperty = $command.PSObject.Properties['Source']
            if ($pathProperty -and $pathProperty.Value) { $commandPath = $pathProperty.Value }
            elseif ($sourceProperty -and $sourceProperty.Value) { $commandPath = $sourceProperty.Value }
            if ($commandPath) {
                $candidates += (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $commandPath)))
            }
        }
    }
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Msys2Installation -Path $candidate)) {
            return [IO.Path]::GetFullPath($candidate).TrimEnd('\', '/')
        }
    }
    if ($SearchFixedDrives) {
        Write-Host '[playground] Searching fixed drives for an MSYS2 installation...'
        foreach ($drive in [IO.DriveInfo]::GetDrives()) {
            if ($drive.DriveType -ne [IO.DriveType]::Fixed) { continue }
            foreach ($match in (Get-ChildItem -LiteralPath $drive.RootDirectory.FullName -Directory `
                -Filter 'msys64' -Recurse -Force -ErrorAction SilentlyContinue)) {
                if (Test-Msys2Installation -Path $match.FullName) {
                    return [IO.Path]::GetFullPath($match.FullName).TrimEnd('\', '/')
                }
            }
        }
    }
    return $null
}
function Assert-PDPlaygroundOutsideMsys2 {
    param([string] $PlaygroundRoot, [string] $Msys2Root)
    $normalizedPlaygroundRoot = [IO.Path]::GetFullPath($PlaygroundRoot).TrimEnd('\', '/')
    $normalizedMsys2Root = [IO.Path]::GetFullPath($Msys2Root).TrimEnd('\', '/')
    $msys2Prefix = $normalizedMsys2Root + '\'
    if ($normalizedPlaygroundRoot.Equals($normalizedMsys2Root, [StringComparison]::OrdinalIgnoreCase) -or
        $normalizedPlaygroundRoot.StartsWith($msys2Prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'PlaygroundRoot must be outside the existing MSYS2 installation.'
    }
}

function Select-Msys2Root {
    param([string] $DefaultRoot, [switch] $UsePrivateRoot)
    if ($Msys2Root) {
        if (-not (Test-Msys2Installation -Path $Msys2Root)) {
            throw "The requested MSYS2 root does not contain bash, pacman and cygpath: $Msys2Root"
        }
        return [pscustomobject]@{
            Root = [IO.Path]::GetFullPath($Msys2Root).TrimEnd('\', '/')
            PreserveInstalled = $true
        }
    }
    $searchPathParameter = Get-Variable -Name Msys2SearchPath -ValueOnly -Scope 1 -ErrorAction SilentlyContinue
    if ($searchPathParameter) {
        $searchResult = Find-Msys2UnderPath -Path $searchPathParameter
        if (-not $searchResult) {
            throw "No valid MSYS2 installation was found under $searchPathParameter."
        }
        Write-Host "[playground] Reusing MSYS2 found at $searchResult."
        return [pscustomobject]@{ Root = $searchResult; PreserveInstalled = $true }
    }
    if ($UsePrivateRoot) {
        return [pscustomobject]@{
            Root = $DefaultRoot
            PreserveInstalled = (Test-Msys2Installation -Path $DefaultRoot)
        }
    }
    if (-not $UseExistingMsys2) {
        return [pscustomobject]@{ Root = $DefaultRoot; PreserveInstalled = (Test-Msys2Installation -Path $DefaultRoot) }
    }
    $detectedRoot = Find-SystemMsys2 -SearchFixedDrives
    if ($UseExistingMsys2) {
        if (-not $detectedRoot) {
            throw 'No existing MSYS2 installation was found on the fixed drives. Run without -UseExistingMsys2 to install a private copy.'
        }
        Write-Host "[playground] Reusing system MSYS2 at $detectedRoot."
        return [pscustomobject]@{ Root = $detectedRoot; PreserveInstalled = $true }
    }
    return [pscustomobject]@{
        Root = $DefaultRoot
        PreserveInstalled = (Test-Msys2Installation -Path $DefaultRoot)
    }
}
function ConvertTo-Msys2Path {
    param([string] $Path)
    $converted = & (Join-Path $msysRoot 'usr\bin\cygpath.exe') -u -U $Path
    if ($LASTEXITCODE -ne 0) { throw "Could not translate path for MSYS2: $Path" }
    $converted = $converted.Trim()
    if ($converted -eq '/') {
        # A generated launcher may run under a different MSYS root.
        $native = [IO.Path]::GetFullPath($Path)
        return '/proc/cygdrive/' + $native.Substring(0, 1).ToLowerInvariant() + $native.Substring(2).Replace('\', '/')
    }
    return $converted
}
function Initialize-Msys2 {
    param(
        [bool] $PreserveInstalled,
        [bool] $ReadOnly = $false,
        [bool] $RustifiedGitDev = $false,
        [bool] $WithYaziHelpers = $false
    )
    $bash = Join-Path $msysRoot 'usr\bin\bash.exe'
    $env:PD_MSYS2_PRESERVE_INSTALLED = if ($PreserveInstalled) { '1' } else { '0' }
    $env:PD_MSYS2_READ_ONLY = if ($ReadOnly) { '1' } else { '0' }
    $env:PATH = "$msysRoot\ucrt64\bin;$msysRoot\mingw64\bin;$msysRoot\usr\bin;$env:PATH"
    $env:BASH_ENV = $null
    $homeDirectory = Join-Path $PlaygroundRoot 'state\msys2-home'
    [IO.Directory]::CreateDirectory($homeDirectory) | Out-Null
    $env:HOME = ConvertTo-Msys2Path -Path $homeDirectory
    $env:PD_USER_HOME = ConvertTo-Msys2Path -Path ([Environment]::GetFolderPath('UserProfile'))
    $env:TMPDIR = ConvertTo-Msys2Path -Path (Join-Path $PlaygroundRoot 'tmp')
    if ($PreserveInstalled -and $ReadOnly) {
        Write-Host '[playground] Reusing MSYS2 read-only; selected unavailable tools will fail explicitly.'
    } elseif ($PreserveInstalled) {
        Install-PDLockedMsys2Packages -IncludeRustifiedGitDev:$RustifiedGitDev -WithYaziHelpers:$WithYaziHelpers
    } else {
        Invoke-Checked -Program $bash -Arguments @('--noprofile', '--norc', '-c',
            '/usr/bin/pacman-key --init && /usr/bin/pacman-key --populate msys2; result=$?; GNUPGHOME=/etc/pacman.d/gnupg /usr/bin/gpgconf --kill all; exit $result')
        Install-PDLockedMsys2Packages -IncludeRustifiedGitDev:$RustifiedGitDev -WithYaziHelpers:$WithYaziHelpers
    }
    $env:PD_MSYS2_PACKAGES_READY = '1'
}
function Install-Codex {
    $codexHome = Join-Path $configDirectory 'codex'
    $codexBin = Join-Path $installRoot 'codex\bin'
    if (Test-Path -LiteralPath (Join-Path $codexBin 'codex.exe') -PathType Leaf) {
        Write-Host '[playground] Keeping installed Codex CLI.'
        return
    }
    [IO.Directory]::CreateDirectory($codexHome) | Out-Null
    $executable = Install-PDArchive -Id codex -Name codex -Executable 'codex-x86_64-pc-windows-msvc.exe'
    [IO.Directory]::CreateDirectory($codexBin) | Out-Null
    Copy-Item -LiteralPath $executable -Destination (Join-Path $codexBin 'codex.exe')
    if (-not (Test-Path -LiteralPath (Join-Path $codexBin 'codex.exe'))) {
        throw 'The Codex installer did not create codex.exe.'
    }
}
function Configure-Btop {
    param([string] $Executable)
    $toolDirectory = Split-Path -Parent $Executable
    $centralDirectory = Join-Path $configDirectory 'btop'
    [IO.Directory]::CreateDirectory($centralDirectory) | Out-Null
    $central = Join-Path $centralDirectory 'btop.conf'
    $bundled = Join-Path $toolDirectory 'btop.conf'
    if ((Test-Path -LiteralPath $central -PathType Leaf) -and
        (Test-Path -LiteralPath $bundled -PathType Leaf)) {
        if ((Get-FileHash -LiteralPath $central).Hash -cne (Get-FileHash -LiteralPath $bundled).Hash) {
            throw "btop configurations differ: $central and $bundled. Reconcile them explicitly; neither was overwritten."
        }
        if (-not ('PdFileIdentity' -as [type])) {
            Add-Type @'
using System;
using System.IO;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class PdFileIdentity {
    [StructLayout(LayoutKind.Sequential)]
    private struct Identity { public ulong Volume, Low, High; }
    [DllImport("kernel32.dll", SetLastError=true)]
    private static extern bool GetFileInformationByHandleEx(
        SafeFileHandle handle, int infoClass, out Identity info, uint size);
    private static Identity Read(string path) {
        using (var file = File.Open(path, FileMode.Open, FileAccess.Read,
            FileShare.ReadWrite | FileShare.Delete)) {
            Identity info;
            if (!GetFileInformationByHandleEx(file.SafeFileHandle, 18, out info,
                (uint)Marshal.SizeOf(typeof(Identity)))) throw new Win32Exception();
            return info;
        }
    }
    public static bool Same(string left, string right) {
        var a = Read(left); var b = Read(right);
        return a.Volume == b.Volume && a.Low == b.Low && a.High == b.High;
    }
}
'@
        }
        if ([PdFileIdentity]::Same($central, $bundled)) {
            Invoke-Checked -Program $Executable -Arguments @('--version')
            return
        }
    }
    if (-not (Test-Path -LiteralPath $central)) {
        if (Test-Path -LiteralPath $bundled) {
            Copy-Item -LiteralPath $bundled -Destination $central
        } else {
            [IO.File]::WriteAllText($central, '')
        }
    }
    # btop4win requires a co-located config; a hard link keeps it editable in config/.
    $link = Join-Path $toolDirectory ('btop-link-' + [Guid]::NewGuid().ToString('N') + '.tmp')
    try {
        New-Item -ItemType HardLink -Path $link -Target $central | Out-Null
        if (Test-Path -LiteralPath $bundled) { [IO.File]::Replace($link, $bundled, [NullString]::Value) }
        else { Move-Item -LiteralPath $link -Destination $bundled }
    } finally {
        if (Test-Path -LiteralPath $link) { Remove-Item -LiteralPath $link -Force }
    }
    # The portable release links its C++ runtime statically.
    Invoke-Checked -Program $Executable -Arguments @('--version')
}
function Write-PDNativeWindowsCommandManifest {
    param([switch] $NoMsys2, [string[]] $Msys2Roots = @())
    $targets = [ordered]@{}
    if (Test-PDSelected 'btop') { $targets['btop'] = $env:PD_BTOP_EXE }
    if (Test-PDSelected 'fzf') { $targets['fzf'] = $env:PD_FZF_EXE }
    if (Test-PDSelected 'yazi') {
        $targets['yazi'] = $env:PD_YAZI_EXE
        $targets['ya'] = $env:PD_YA_EXE
    }
    if (Test-PDSelected 'rustifiedgit') { $targets['rustifiedgit'] = $env:PD_RUSTIFIEDGIT_EXE }
    if (Test-PDSelected 'wezterm') { $targets['wezterm'] = $env:PD_WEZTERM_EXE }
    if (Test-PDSelected 'copilot') { $targets['copilot'] = $env:PD_COPILOT_EXE }
    if (Test-PDSelected 'pwsh') { $targets['pwsh'] = $env:PD_PWSH_EXE }
    if (Test-PDSelected 'notepadpp') { $targets['notepad++'] = $env:PD_NOTEPAD_EXE }
    if (Test-PDSelected 'codex') { $targets['codex'] = Join-Path $installRoot 'codex\bin\codex.exe' }

    $stateDirectory = Join-Path $PlaygroundRoot 'state'
    $manifest = Join-Path $stateDirectory 'windows-commands.tsv'
    $replacedCommands = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    [void]$replacedCommands.Add('code')
    foreach ($name in $targets.Keys) { [void]$replacedCommands.Add($name) }
    $effectiveMsysRoots = [Collections.Generic.List[string]]::new()
    if ($NoMsys2) {
        foreach ($name in @('bash', 'git', 'tmux')) { [void]$replacedCommands.Add($name) }
        foreach ($root in $Msys2Roots) {
            if (-not [string]::IsNullOrWhiteSpace($root)) {
                $effectiveMsysRoots.Add([IO.Path]::GetFullPath($root))
            }
        }
        $configuredMsys2File = Join-Path $configDirectory 'path\msys2-root.txt'
        if (Test-Path -LiteralPath $configuredMsys2File -PathType Leaf) {
            $configuredMsysRoot = [IO.File]::ReadAllText($configuredMsys2File).Trim()
            if ($configuredMsysRoot) {
                if (-not [IO.Path]::IsPathRooted($configuredMsysRoot)) {
                    $configuredMsysRoot = Join-Path $PlaygroundRoot $configuredMsysRoot
                }
                $effectiveMsysRoots.Add([IO.Path]::GetFullPath($configuredMsysRoot))
            }
        }
    }
    $lines = [Collections.Generic.List[string]]::new()
    if (Test-Path -LiteralPath $manifest -PathType Leaf) {
        foreach ($line in [IO.File]::ReadAllLines($manifest)) {
            $parts = $line.Split([char]9, 2)
            if ($parts.Count -eq 2 -and $replacedCommands.Contains($parts[0])) { continue }
            if ($NoMsys2 -and $parts.Count -eq 2) {
                $targetPath = $parts[1].Replace('/', '\')
                if (-not [IO.Path]::IsPathRooted($targetPath)) {
                    $targetPath = Join-Path $PlaygroundRoot $targetPath
                }
                $targetPath = [IO.Path]::GetFullPath($targetPath)
                $insideMsys2 = $false
                foreach ($root in $effectiveMsysRoots) {
                    $rootPrefix = $root.TrimEnd('\', '/') + '\'
                    if ($targetPath.StartsWith($rootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                        $insideMsys2 = $true
                        break
                    }
                }
                if ($insideMsys2) { continue }
            }
            $lines.Add($line)
        }
    }

    $rootPrefix = [IO.Path]::GetFullPath($PlaygroundRoot).TrimEnd('\', '/') + '\'
    foreach ($name in $targets.Keys) {
        $target = [string]$targets[$name]
        if (-not $target -or -not (Test-Path -LiteralPath $target -PathType Leaf)) {
            throw "The selected native tool has no installed executable: $name"
        }
        $target = [IO.Path]::GetFullPath($target)
        if ($target.StartsWith($rootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
            $target = $target.Substring($rootPrefix.Length).Replace('\', '/')
        }
        $lines.Add($name + "`t" + $target)
    }
    [IO.Directory]::CreateDirectory($stateDirectory) | Out-Null
    [IO.File]::WriteAllLines($manifest, $lines.ToArray(), [Text.Encoding]::ASCII)

    foreach ($relative in @('bin\code\code.cmd', 'bin\code.cmd', 'bin\code\code', 'bin\code')) {
        $path = Join-Path $PlaygroundRoot $relative
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        $content = [IO.File]::ReadAllText($path)
        if ($content.Contains('rem Managed by terminal-setup.') -or
            $content.Contains('# Managed playground launcher.')) {
            Remove-Item -LiteralPath $path -Force
        }
    }
}

function Write-PDNativeBashActivation {
    param([Parameter(Mandatory)][string] $TemplatePath)
    if (-not (Test-Path -LiteralPath $TemplatePath -PathType Leaf)) {
        throw "The native Bash activation template is missing: $TemplatePath"
    }
    $selectedCommands = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($name in @('btop', 'fzf', 'copilot', 'pwsh', 'notepad++', 'codex')) {
        if (Test-PDSelected $name) { [void]$selectedCommands.Add($name) }
    }
    if (Test-PDSelected 'yazi') {
        [void]$selectedCommands.Add('yazi')
        [void]$selectedCommands.Add('ya')
    }
    if (Test-PDSelected 'rustifiedgit') { [void]$selectedCommands.Add('rustifiedgit') }
    if (Test-PDSelected 'wezterm') { [void]$selectedCommands.Add('wezterm') }
    $windowsManifest = Join-Path $PlaygroundRoot 'state\windows-commands.tsv'
    if (-not (Test-Path -LiteralPath $windowsManifest -PathType Leaf)) {
        throw "The native Windows command manifest is missing: $windowsManifest"
    }
    $nativeCommands = [Collections.Generic.List[string]]::new()
    $foundCommands = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($line in [IO.File]::ReadAllLines($windowsManifest)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $parts = $line.Split([char]9, 2)
        if ($parts.Count -eq 2 -and $selectedCommands.Contains($parts[0])) {
            $nativeCommands.Add($line)
            [void]$foundCommands.Add($parts[0])
        }
    }
    foreach ($name in $selectedCommands) {
        if (-not $foundCommands.Contains($name)) {
            throw "The selected native command is missing from the Windows manifest: $name"
        }
    }
    $stateDirectory = Join-Path $PlaygroundRoot 'state'
    [IO.Directory]::CreateDirectory($stateDirectory) | Out-Null
    [IO.File]::WriteAllLines(
        (Join-Path $stateDirectory 'native-commands.tsv'),
        $nativeCommands.ToArray(),
        [Text.Encoding]::ASCII
    )
    $destination = Join-Path $PlaygroundRoot 'activate-native.sh'
    if (Test-Path -LiteralPath $destination -PathType Leaf) {
        $existing = [IO.File]::ReadAllText($destination)
        if (-not $existing.Contains('# Managed by terminal-setup native-only activation.')) {
            throw "Refusing to overwrite an unmanaged native activation script: $destination"
        }
    } elseif (Test-Path -LiteralPath $destination) {
        throw "Cannot create a native activation script; a directory exists at $destination."
    }
    Copy-Item -LiteralPath $TemplatePath -Destination $destination -Force
}

function Write-PDNativePowerShellActivation {
    param([Parameter(Mandatory)][string] $TemplatePath)
    if (-not (Test-PDSelected 'yazi')) { return }
    if (-not (Test-Path -LiteralPath $TemplatePath -PathType Leaf)) {
        throw "The native PowerShell activation template is missing: $TemplatePath"
    }
    $destination = Join-Path $PlaygroundRoot 'activate-native.ps1'
    if (Test-Path -LiteralPath $destination -PathType Leaf) {
        $existing = [IO.File]::ReadAllText($destination)
        if (-not $existing.Contains('# Managed by terminal-setup native-only activation.')) {
            throw "Refusing to overwrite an unmanaged native activation script: $destination"
        }
    } elseif (Test-Path -LiteralPath $destination) {
        throw "Cannot create a native PowerShell activation script; a directory exists at $destination."
    }
    Copy-Item -LiteralPath $TemplatePath -Destination $destination -Force
}

function Write-WindowsLaunchers {
    param([switch] $NoMsys2)
    $manifest = Join-Path $PlaygroundRoot 'state\windows-commands.tsv'
    $commandLines = [IO.File]::ReadAllLines($manifest)
    foreach ($line in $commandLines) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $parts = $line.Split([char]9, 2)
        if ($parts.Count -ne 2 -or $parts[0] -notmatch '^[A-Za-z0-9+_-]+$') {
            throw 'Invalid Windows command manifest entry; no launcher was written for it.'
        }
        [IO.Directory]::CreateDirectory((Join-Path $binDirectory (Get-PDCommandGroup $parts[0]))) | Out-Null
    }
    $managedPathEntries = @(Get-PDManagedPathEntries)
    if ($NoMsys2) {
        $launcherGroupPaths = @($commandLines | ForEach-Object {
            if ([string]::IsNullOrWhiteSpace($_)) { return }
            $parts = $_.Split([char]9, 2)
            if ($parts.Count -eq 2) { Join-Path $binDirectory (Get-PDCommandGroup $parts[0]) }
        } | Sort-Object -Unique)
    } else {
        $launcherGroupPaths = @($launcherGroups.Values | Where-Object {
            $_ -notin @('code', 'vs_code')
        } | Sort-Object -Unique | ForEach-Object { Join-Path $binDirectory $_ })
    }
    $launcherMsysAvailable = -not $NoMsys2 -and (Test-Msys2Installation -Path $launcherMsysRoot)
    $msystem = if (Test-Path -LiteralPath (Join-Path $launcherMsysRoot 'ucrt64\bin')) {
        'UCRT64'
    } elseif (Test-Path -LiteralPath (Join-Path $launcherMsysRoot 'mingw64\bin')) {
        'MINGW64'
    } else { 'MSYS2' }
    $launcherMsysPaths = if ($launcherMsysAvailable) {
        @(
            (Join-Path $launcherMsysRoot 'ucrt64\bin'),
            (Join-Path $launcherMsysRoot 'mingw64\bin'),
            (Join-Path $launcherMsysRoot 'usr\bin')
        )
    } else { @() }
    $launcherSearchPath = (@($managedPathEntries + $launcherGroupPaths + $launcherMsysPaths |
        Select-Object -Unique) -join ';')
    $hasWezTerm = @($commandLines | ForEach-Object {
        $parts = $_.Split([char]9, 2)
        if ($parts.Count -eq 2 -and $parts[0] -ceq 'wezterm') { $_ }
    }).Count -gt 0
    if ($hasWezTerm) {
        $legacyLauncher = Join-Path $binDirectory 'wezterm.cmd'
        $nestedLauncher = Join-Path $binDirectory 'wezterm\wezterm.cmd'
        if (Test-Path -LiteralPath $legacyLauncher) {
            if (-not (Test-Path -LiteralPath $legacyLauncher -PathType Leaf)) {
                throw "A directory blocks the managed WezTerm launcher migration: $legacyLauncher"
            }
            $legacyContent = [IO.File]::ReadAllText($legacyLauncher)
            $isManagedLauncher = $legacyContent.Contains('rem Managed by terminal-setup.') -or
                ($legacyContent.Contains('set "PD_PLAYGROUND_ROOT=%PD_ROOT%"') -and
                    $legacyContent.Contains('--config-file "%PD_ROOT%\config\wezterm\wezterm.lua"'))
            if (-not $isManagedLauncher) {
                throw "Refusing to migrate an unmanaged WezTerm launcher: $legacyLauncher"
            }
            if (Test-Path -LiteralPath $nestedLauncher) {
                throw "Both legacy and grouped WezTerm launchers exist; no file was changed: $nestedLauncher"
            }
            [IO.Directory]::CreateDirectory((Split-Path -Parent $nestedLauncher)) | Out-Null
            Move-Item -LiteralPath $legacyLauncher -Destination $nestedLauncher
        }
    }
    foreach ($line in $commandLines) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $parts = $line.Split([char]9, 2)
        if ($parts.Count -ne 2 -or $parts[0] -notmatch '^[A-Za-z0-9+_-]+$' -or $parts[1] -match '[%"\r\n]') {
            throw 'Invalid Windows command manifest entry; no launcher was written for it.'
        }
        $name = $parts[0]
        $target = $parts[1].Replace('/', '\')
        if (-not [IO.Path]::IsPathRooted($target)) { $target = Join-Path $PlaygroundRoot $target }
        $target = [IO.Path]::GetFullPath($target)
        $allowedRootPaths = @($PlaygroundRoot, $msysRoot, $launcherMsysRoot)
        if ($Profile -ieq 'dt-shell') { $allowedRootPaths += $DevToolsRoot }
        $allowedRoots = @($allowedRootPaths | ForEach-Object {
            [IO.Path]::GetFullPath($_).TrimEnd('\') + '\'
        })
        $targetInsideAllowedRoot = @($allowedRoots | Where-Object {
            $target.StartsWith($_, [StringComparison]::OrdinalIgnoreCase)
        }).Count -gt 0
        if (-not $targetInsideAllowedRoot) {
            throw "Windows command target escapes the managed root/configured MSYS2: $target"
        }
        $launcherGroup = Get-PDCommandGroup $name
        $launcherDirectory = Join-Path $binDirectory $launcherGroup
        $launcherFile = Join-Path $launcherDirectory ($name + '.cmd')
        $legacyLauncher = Join-Path $binDirectory ($name + '.cmd')
        $migratedLauncher = $false
        if (-not [IO.Path]::GetFullPath($legacyLauncher).Equals(
            [IO.Path]::GetFullPath($launcherFile), [StringComparison]::OrdinalIgnoreCase
        ) -and (Test-Path -LiteralPath $legacyLauncher)) {
            if (-not (Test-Path -LiteralPath $legacyLauncher -PathType Leaf)) {
                throw "A directory blocks the managed launcher migration: $legacyLauncher"
            }
            $legacyContent = [IO.File]::ReadAllText($legacyLauncher)
            $isManagedLauncher = $legacyContent.Contains('rem Managed by terminal-setup.') -or
                ($legacyContent.Contains('for %%I in ("%~dp0..") do set "PD_ROOT=%%~fI"') -and
                    $legacyContent.Contains('set "PD_PLAYGROUND_ROOT=%PD_ROOT%"'))
            if (-not $isManagedLauncher) {
                throw "Refusing to migrate an unmanaged launcher: $legacyLauncher"
            }
            if (Test-Path -LiteralPath $launcherFile) {
                throw "Both legacy and grouped launchers exist; no file was changed: $launcherFile"
            }
            [IO.Directory]::CreateDirectory($launcherDirectory) | Out-Null
            Move-Item -LiteralPath $legacyLauncher -Destination $launcherFile
            $migratedLauncher = $true
        }
        if (Test-Path -LiteralPath $launcherFile) {
            if (-not (Test-Path -LiteralPath $launcherFile -PathType Leaf)) {
                throw "A directory blocks the managed launcher: $launcherFile"
            }
            if (-not $migratedLauncher -and
                -not [IO.File]::ReadAllText($launcherFile).Contains('rem Managed by terminal-setup.')) {
                throw "Refusing to overwrite an existing user launcher: $launcherFile"
            }
        }
        $lines = @('@echo off', 'setlocal')
        if ($launcherMsysAvailable) {
            $lines += @(
                ('set "MSYSTEM=' + $msystem + '"'),
                'set "CHERE_INVOKING=1"',
                'set "MSYS2_PATH_TYPE=inherit"',
                ('set "PD_MSYS2_ROOT=' + $launcherMsysRoot + '"')
            )
        }
        $lines += @(
            'set "PD_PLAYGROUND_ROOT=%PD_ROOT%"',
            ('set "PATH=' + $launcherSearchPath + ';%PATH%"'),
            ('set "XDG_CONFIG_HOME=' + $configDirectory + '"'),
            ('set "XDG_CACHE_HOME=' + $cacheDirectory + '"'),
            ('set "XDG_DATA_HOME=' + $PlaygroundRoot + '\state\data"'),
            ('set "XDG_STATE_HOME=' + $PlaygroundRoot + '\state"'),
            ('set "TEMP=' + $PlaygroundRoot + '\tmp"'),
            ('set "TMP=' + $PlaygroundRoot + '\tmp"'),
            ('set "_ZO_DATA_DIR=' + $PlaygroundRoot + '\state\zoxide"'),
            ('set "HOME=' + $PlaygroundRoot + '\state\home"')
        )
        if ($name -eq 'rustifiedgit') {
            if ($NoMsys2) {
                $lines = @($lines | Where-Object { $_ -notmatch '^set "HOME=' })
                $lines += @(
                    'if not defined HOME set "HOME=%USERPROFILE%"',
                    'if not defined GIT_CONFIG_GLOBAL if exist "%USERPROFILE%\.gitconfig" set "GIT_CONFIG_GLOBAL=%USERPROFILE%\.gitconfig"'
                )
            } else {
                $lines += @(
                    'if not defined PD_DEVTOOLS_ROOT if exist "%PD_ROOT%\config\path\devtools-root.txt" for /f "usebackq delims=" %%I in ("%PD_ROOT%\config\path\devtools-root.txt") do set "PD_DEVTOOLS_ROOT=%%I"',
                    'if not defined PD_DEVTOOLS_HOME if exist "%PD_ROOT%\config\path\devtools-home.txt" for /f "usebackq delims=" %%I in ("%PD_ROOT%\config\path\devtools-home.txt") do set "PD_DEVTOOLS_HOME=%%I"',
                    'if not defined PD_DEVTOOLS_HOME echo terminal-setup: configured d_t home is unavailable for RustifiedGit. 1>&2',
                    'if not defined PD_DEVTOOLS_HOME exit /b 1',
                    'if not exist "%PD_DEVTOOLS_HOME%\.gitconfig" echo terminal-setup: Git config is missing from the configured d_t home. 1>&2',
                    'if not exist "%PD_DEVTOOLS_HOME%\.gitconfig" exit /b 1',
                    'set "HOME=%PD_DEVTOOLS_HOME%"',
                    'set "GIT_CONFIG_GLOBAL=%PD_DEVTOOLS_HOME%\.gitconfig"',
                    'if defined PD_DEVTOOLS_ROOT if exist "%PD_DEVTOOLS_ROOT%\bin\PortableGit\cmd\git.exe" set "PATH=%PD_DEVTOOLS_ROOT%\bin\PortableGit\cmd;%PATH%"'
                )
            }
        }
        if ($name -eq 'git') {
            $lines = @($lines | Where-Object { $_ -notmatch '^set "(HOME|XDG_CONFIG_HOME)=' })
        }
        $extra = ''
        $guiTarget = $null
        switch ($name) {
            'codex' { $lines += 'set "CODEX_HOME=' + $configDirectory + '\codex"' }
            'copilot' {
                $lines += 'set "COPILOT_HOME=' + $configDirectory + '\copilot"'
                $lines += 'set "COPILOT_CACHE_HOME=' + $cacheDirectory + '\copilot"'
                $lines += 'set "COPILOT_AUTO_UPDATE=false"'
                $powerShellExecutable = [Environment]::GetEnvironmentVariable('PD_PWSH_EXE', 'Process')
                if (-not $powerShellExecutable) {
                    $powerShellExecutable = Find-InstalledTool -Name 'powershell' -Executable 'pwsh.exe'
                }
                if (-not $powerShellExecutable) { throw 'The Copilot launcher requires the managed PowerShell 7 executable.' }
                $lines += 'set "PATH=' + (Split-Path -Parent $powerShellExecutable) + ';%PATH%"'
            }
            'notepad++' { $extra = '-multiInst -settingsDir="' + $configDirectory + '\notepad++" ' }
            'yazi' {
                $lines += 'call "%PD_ROOT%\set-yazi-config-home.cmd"'
                $lines += 'if errorlevel 1 exit /b 1'
                $lines += @(
                    'if not defined PD_DEVTOOLS_ROOT if exist "%PD_ROOT%\config\path\devtools-root.txt" for /f "usebackq delims=" %%I in ("%PD_ROOT%\config\path\devtools-root.txt") do set "PD_DEVTOOLS_ROOT=%%I"',
                    'if defined PD_DEVTOOLS_ROOT if exist "%PD_DEVTOOLS_ROOT%\bin\BC4\BCompare.exe" set "PATH=%PD_DEVTOOLS_ROOT%\bin\BC4;%PATH%"',
                    'if defined PD_DEVTOOLS_ROOT if exist "%PD_DEVTOOLS_ROOT%\bin\zc_odx_creator\HexView\Application\hexview.exe" set "PATH=%PD_DEVTOOLS_ROOT%\bin\zc_odx_creator\HexView\Application;%PATH%"',
                    'if defined PD_DEVTOOLS_ROOT if exist "%PD_DEVTOOLS_ROOT%\bin\ArxmlVisualiser\bin\ARXML Visualizer.exe" set "PATH=%PD_DEVTOOLS_ROOT%\bin\ArxmlVisualiser\bin;%PATH%"',
                    'if exist "%ProgramFiles%\Wireshark\Wireshark.exe" set "PATH=%ProgramFiles%\Wireshark;%PATH%"',
                    'if exist "%ProgramFiles(x86)%\Wireshark\Wireshark.exe" set "PATH=%ProgramFiles(x86)%\Wireshark;%PATH%"',
                    'if exist "%ProgramFiles%\HxD\HxD.exe" set "PATH=%ProgramFiles%\HxD;%PATH%"',
                    'if exist "%ProgramFiles(x86)%\HxD\HxD.exe" set "PATH=%ProgramFiles(x86)%\HxD;%PATH%"',
                    'for /d %%I in ("%ProgramFiles%\SEGGER\JLink_*") do if exist "%%~fI\JFlash.exe" set "PATH=%%~fI;%PATH%"',
                    'for /d %%I in ("%ProgramFiles(x86)%\SEGGER\JLink_*") do if exist "%%~fI\JFlash.exe" set "PATH=%%~fI;%PATH%"',
                    'for /d %%I in ("%ProgramFiles%\Renesas Electronics\Programming Tools\Renesas Flash Programmer V*") do if exist "%%~fI\RFPV3.exe" set "PATH=%%~fI;%PATH%"',
                    'for /d %%I in ("%ProgramFiles(x86)%\Renesas Electronics\Programming Tools\Renesas Flash Programmer V*") do if exist "%%~fI\RFPV3.exe" set "PATH=%%~fI;%PATH%"'
                )
                $lines += 'set "YAZI_CACHE_HOME=' + $cacheDirectory + '\yazi"'
                $lines += 'set "YAZI_STATE_HOME=' + $PlaygroundRoot + '\state\yazi"'
                $lines += 'set "XDG_RUNTIME_DIR=' + $PlaygroundRoot + '\tmp"'
                if (-not $NoMsys2 -and
                    (Test-Path -LiteralPath (Join-Path $launcherMsysRoot 'usr\bin\file.exe') -PathType Leaf)) {
                    $lines += 'set "YAZI_FILE_ONE=' + $launcherMsysRoot + '\usr\bin\file.exe"'
                }
            }
            'ya' {
                $lines += 'call "%PD_ROOT%\set-yazi-config-home.cmd"'
                $lines += 'if errorlevel 1 exit /b 1'
                $lines += 'set "YAZI_CACHE_HOME=' + $cacheDirectory + '\yazi"'
                $lines += 'set "YAZI_STATE_HOME=' + $PlaygroundRoot + '\state\yazi"'
                $lines += 'set "XDG_RUNTIME_DIR=' + $PlaygroundRoot + '\tmp"'
            }
            'bash' {
                $lines += 'set "BASH_ENV=' + $configDirectory + '\bash\bashrc"'
                $extra = '--rcfile "' + $configDirectory + '\bash\bashrc" '
            }
            'rustifiedgit' { $extra = '--use-config-dir "' + $configDirectory + '\rustifiedgit" ' }
            'wezterm' {
                if ($NoMsys2) { $lines += 'set "PD_NO_PRIVATE_MSYS2=1"' }
                if ($NoMsys2) { $lines += 'set "PD_NO_PRIVATE_MSYS2=1"' }
                $guiTarget = Join-Path (Split-Path -Parent $target) 'wezterm-gui.exe'
                if (-not (Test-Path -LiteralPath $guiTarget -PathType Leaf)) {
                    throw "The managed WezTerm GUI executable is missing: $guiTarget"
                }
                $configName = if ($NoMsys2) { 'wezterm-native.lua' } else { 'wezterm.lua' }
                $extra = '--config-file "' + $configDirectory + '\wezterm\' + $configName + '" '
            }
        }
        if ($name -eq 'yazi') {
            $lines += @(
                'if defined PD_YAZI_CWD_FILE goto terminal_setup_yazi_cwd_file_provided',
                'set "PD_YAZI_CWD_FILE=%PD_ROOT%\tmp\yazi-cwd-%RANDOM%-%RANDOM%.txt"',
                ('"' + $target + '" ' + $extra + '%* --cwd-file "%PD_YAZI_CWD_FILE%"'),
                'set "PD_YAZI_EXIT=%ERRORLEVEL%"',
                'set "PD_YAZI_NEW_CWD="',
                'if exist "%PD_YAZI_CWD_FILE%" for /f "usebackq delims=" %%I in ("%PD_YAZI_CWD_FILE%") do set "PD_YAZI_NEW_CWD=%%I"',
                'if defined PD_YAZI_NEW_CWD cd /d "%PD_YAZI_NEW_CWD%"',
                'if exist "%PD_YAZI_CWD_FILE%" del "%PD_YAZI_CWD_FILE%" >nul 2>nul',
                'exit /b %PD_YAZI_EXIT%',
                ':terminal_setup_yazi_cwd_file_provided',
                ('"' + $target + '" ' + $extra + '%* --cwd-file "%PD_YAZI_CWD_FILE%"'),
                'exit /b %ERRORLEVEL%'
            )
        } elseif ($name -eq 'wezterm') {
            $lines += @(
                'if not "%~1"=="" goto terminal_setup_wezterm_foreground',
                ('start "" "' + $guiTarget + '" ' + $extra),
                'exit /b %errorlevel%',
                ':terminal_setup_wezterm_foreground',
                ('"' + $target + '" ' + $extra + '%*'),
                'exit /b %errorlevel%'
            )
        } else {
            $lines += '"' + $target + '" ' + $extra + '%*'
            $lines += 'exit /b %errorlevel%'
        }
        $lines = @($lines | ForEach-Object { $_.Replace($PlaygroundRoot.TrimEnd('\'), '%PD_ROOT%') })
        [IO.Directory]::CreateDirectory($launcherDirectory) | Out-Null
        $rootLine = 'for %%I in ("%~dp0..\..") do set "PD_ROOT=%%~fI"'
        $launcherHeader = @('@echo off', 'rem Managed by terminal-setup.', 'setlocal', $rootLine)
        $lines = $launcherHeader + $lines
        [IO.File]::WriteAllText(
            $launcherFile,
            ($lines -join [Environment]::NewLine) + [Environment]::NewLine,
            [Text.UTF8Encoding]::new($false)
        )
    }
}

function Write-YaziIntegrationLaunchers {
    foreach ($item in @(
        @{ Name = 'fzf-yazi.cmd'; Command = 'fzf-yazi'; Script = 'open-with-fzf.ps1' },
        @{ Name = 'notepadpp-yazi.cmd'; Command = 'notepad++'; Script = 'open-notepadpp.ps1' },
        @{ Name = 'rsgit-fh-yazi.cmd'; Command = 'rsgit-fh-yazi'; Script = 'open-rsgit-file-history.ps1' },
        @{ Name = 'vscode-yazi.cmd'; Command = 'yazi'; Script = 'open-vscode.ps1' },
        @{ Name = 'psexe-yazi.cmd'; Command = 'wezterm'; Script = 'open-psexe-tab.ps1' },
        @{ Name = 'copilot-yazi.cmd'; Command = 'copilot-yazi'; Script = 'open-copilot-tab.ps1' },
        @{ Name = 'copilot-yazi-bash.cmd'; Command = 'copilot-yazi-bash'; Script = 'open-copilot-bash.ps1' }
    )) {
        $launcherDirectory = Join-Path $binDirectory (Get-PDCommandGroup $item.Command)
        $path = Join-Path $launcherDirectory $item.Name
        $legacyPath = Join-Path $binDirectory $item.Name
        if (Test-Path -LiteralPath $legacyPath) {
            if (-not (Test-Path -LiteralPath $legacyPath -PathType Leaf) -or
                -not [IO.File]::ReadAllText($legacyPath).Contains('rem Managed by terminal-setup.')) {
                throw "Refusing to migrate an unmanaged Yazi launcher: $legacyPath"
            }
            if (Test-Path -LiteralPath $path) {
                throw "Both legacy and grouped Yazi launchers exist; no file was changed: $path"
            }
            [IO.Directory]::CreateDirectory($launcherDirectory) | Out-Null
            Move-Item -LiteralPath $legacyPath -Destination $path
        }
        [IO.Directory]::CreateDirectory($launcherDirectory) | Out-Null
        $content = @(
            '@echo off',
            'rem Managed by terminal-setup.',
            'setlocal',
            'for %%I in ("%~dp0..\..") do set "PD_ROOT=%%~fI"',
            'set "PD_PLAYGROUND_ROOT=%PD_ROOT%"',
            'call "%PD_ROOT%\set-yazi-config-home.cmd"',
            'if errorlevel 1 exit /b 1',
            ('set "PD_YAZI_SCRIPT=%YAZI_CONFIG_HOME%\scripts\' + $item.Script + '"'),
            'if not exist "%PD_YAZI_SCRIPT%" (echo terminal-setup: Yazi helper script is missing: "%PD_YAZI_SCRIPT%" 1>&2 & exit /b 1)',
            '"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%PD_YAZI_SCRIPT%" %*',
            'exit /b %errorlevel%'
        )
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            if (-not [IO.File]::ReadAllText($path).Contains('rem Managed by terminal-setup.')) {
                throw "Refusing to overwrite an existing user launcher: $path"
            }
        } elseif (Test-Path -LiteralPath $path) {
            throw "Cannot create a managed launcher; a directory exists at $path."
        }
        [IO.File]::WriteAllText(
            $path,
            ($content -join [Environment]::NewLine) + [Environment]::NewLine,
            [Text.UTF8Encoding]::new($false)
        )
    }
}
function Update-PDYaziMenu {
    if (-not (Test-PDSelected 'yazi')) { return }
    $configYazi = Join-Path $configDirectory 'yazi'
    $templateRoot = Join-Path $PSScriptRoot 'templates\yazi'
    $pluginSource = Join-Path $templateRoot 'plugins\copy-bash-path.yazi'
    $pluginDestination = Join-Path $configYazi 'plugins\copy-bash-path.yazi'
    if (-not (Test-Path -LiteralPath $pluginSource -PathType Container)) {
        throw "The Yazi Bash-path plugin is missing: $pluginSource"
    }
    if (-not (Test-Path -LiteralPath $pluginDestination)) {
        [IO.Directory]::CreateDirectory((Split-Path -Parent $pluginDestination)) | Out-Null
        Copy-Item -LiteralPath $pluginSource -Destination $pluginDestination -Recurse
    }
    $fzfPluginSource = Join-Path $templateRoot 'plugins\fzf.yazi'
    $fzfPluginMainSource = Join-Path $fzfPluginSource 'main.lua'
    $fzfPluginDestination = Join-Path $configYazi 'plugins\fzf.yazi'
    $fzfPluginMainDestination = Join-Path $fzfPluginDestination 'main.lua'
    if (-not (Test-Path -LiteralPath $fzfPluginMainSource -PathType Leaf)) {
        throw "The Yazi fzf plugin is missing: $fzfPluginMainSource"
    }
    if (-not (Test-Path -LiteralPath $fzfPluginDestination)) {
        [IO.Directory]::CreateDirectory((Split-Path -Parent $fzfPluginDestination)) | Out-Null
        Copy-Item -LiteralPath $fzfPluginSource -Destination $fzfPluginDestination -Recurse
    } else {
        $fzfPluginDestinationItem = Get-Item -LiteralPath $fzfPluginDestination -Force
        if ($fzfPluginDestinationItem.PSIsContainer -and
            -not ($fzfPluginDestinationItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
            -not (Test-Path -LiteralPath $fzfPluginMainDestination)) {
            [IO.File]::Copy($fzfPluginMainSource, $fzfPluginMainDestination)
        }
    }
    $whatchangedPluginSource = Join-Path $templateRoot 'plugins\whatchanged.yazi'
    $whatchangedPluginMainSource = Join-Path $whatchangedPluginSource 'main.lua'
    $whatchangedPluginLicenseSource = Join-Path $whatchangedPluginSource 'LICENSE'
    $whatchangedPluginDestination = Join-Path $configYazi 'plugins\whatchanged.yazi'
    $whatchangedPluginMainDestination = Join-Path $whatchangedPluginDestination 'main.lua'
    $whatchangedPluginLicenseDestination = Join-Path $whatchangedPluginDestination 'LICENSE'
    foreach ($path in @($whatchangedPluginMainSource, $whatchangedPluginLicenseSource)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "The Yazi whatchanged plugin source is missing: $path"
        }
    }
    if (-not (Test-Path -LiteralPath $whatchangedPluginDestination)) {
        [IO.Directory]::CreateDirectory((Split-Path -Parent $whatchangedPluginDestination)) | Out-Null
        Copy-Item -LiteralPath $whatchangedPluginSource -Destination $whatchangedPluginDestination -Recurse
    } else {
        $whatchangedPluginDestinationItem = Get-Item -LiteralPath $whatchangedPluginDestination -Force
        if ($whatchangedPluginDestinationItem.PSIsContainer -and
            -not ($whatchangedPluginDestinationItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            if (-not (Test-Path -LiteralPath $whatchangedPluginMainDestination)) {
                [IO.File]::Copy($whatchangedPluginMainSource, $whatchangedPluginMainDestination)
            }
            if (-not (Test-Path -LiteralPath $whatchangedPluginLicenseDestination)) {
                [IO.File]::Copy($whatchangedPluginLicenseSource, $whatchangedPluginLicenseDestination)
            }
        }
    }
    if (-not (Test-Path -LiteralPath $whatchangedPluginMainDestination -PathType Leaf)) {
        throw "The Yazi whatchanged plugin is unavailable: $whatchangedPluginMainDestination"
    }
    [void](Ensure-PDYaziCopyBashPathBinding -KeymapPath (Join-Path $configYazi 'keymap.toml'))
    $availableOpeners = @(Get-PDYaziAvailableOpeners -PlaygroundRoot $PlaygroundRoot -DevToolsRoot $DevToolsRoot)
    $configPath = Join-Path $configYazi 'yazi.toml'
    $templatePath = Join-Path $templateRoot 'yazi.toml'
    [void](Update-PDYaziOpenersConfig -ConfigPath $configPath -TemplatePath $templatePath `
        -AvailableOpeners $availableOpeners)
    [void](Ensure-PDYaziGitPlugin -ConfigDirectory $configYazi -YaExecutable $env:PD_YA_EXE `
        -CacheDirectory (Join-Path $PlaygroundRoot 'cache\yazi') `
        -StateDirectory (Join-Path $PlaygroundRoot 'state\yazi') -Offline:$Offline)
    $gitExecutables = @(
        (Join-Path $PlaygroundRoot 'bin\git\git.cmd'),
        (Join-Path $msysRoot 'usr\bin\git.exe'),
        (Join-Path $launcherMsysRoot 'usr\bin\git.exe')
    )
    if (-not [string]::IsNullOrWhiteSpace($DevToolsRoot)) {
        $gitExecutables += Join-Path $DevToolsRoot 'bin\PortableGit\cmd\git.exe'
    }
    [void](Ensure-PDYaziGitSymlinkSupport -ConfigDirectory $configYazi `
        -TemporaryDirectory (Join-Path $PlaygroundRoot 'tmp') -GitExecutables $gitExecutables)
    [void](Ensure-PDYaziGitPluginConfiguration -ConfigDirectory $configYazi)
    [void](Ensure-PDYaziWhatchangedPluginConfiguration -ConfigDirectory $configYazi)
    Write-Host '[playground] Updated the Yazi Enter menu for the installed tools.'
}
function Update-WezTermMsys2Config {
    $configPath = Join-Path $configDirectory 'wezterm\wezterm.lua'
    if (-not (Test-Path -LiteralPath $configPath)) { return }
    $content = [IO.File]::ReadAllText($configPath)
    $oldBashPath = "root .. '/install/msys2/usr/bin/bash.exe'"
    if (-not $content.Contains($oldBashPath)) { return }
    $helper = @'
local msys2_root = os.getenv('PD_MSYS2_ROOT')
if not msys2_root then
  local path_file = io.open(root .. '/config/path/msys2-root.txt', 'r')
  if path_file then
    msys2_root = path_file:read('*a'):match('^%s*(.-)%s*$')
    path_file:close()
  end
end
msys2_root = (msys2_root or (root .. '/install/msys2')):gsub('\\', '/')
'@
    $content = [regex]::Replace($content, '(?m)^(local root = .*)$', ('$1' + [Environment]::NewLine + $helper))
    $content = $content.Replace($oldBashPath, "msys2_root .. '/usr/bin/bash.exe'")
    $content = $content.Replace("root .. '/install/msys2/ucrt64/bin;'", "msys2_root .. '/ucrt64/bin;'")
    $content = $content.Replace("root .. '/install/msys2/usr/bin;'", "msys2_root .. '/usr/bin;'")
    [IO.File]::WriteAllText($configPath, $content, [Text.UTF8Encoding]::new($false))
}
function Get-PDManagedPathEntries {
    $depthText = if ([string]::IsNullOrWhiteSpace($env:PD_PLAYGROUND_PATH_DEPTH)) {
        '1'
    } else { $env:PD_PLAYGROUND_PATH_DEPTH }
    $depth = 0
    if ($depthText -notmatch '^\d+$' -or
        -not [int]::TryParse($depthText, [ref]$depth)) {
        throw 'terminal-setup: PD_PLAYGROUND_PATH_DEPTH must be a non-negative integer.'
    }

    $paths = [Collections.Generic.List[string]]::new()
    $paths.Add($binDirectory)
    $searchRoots = @()
    $scriptsDirectory = Join-Path $PlaygroundRoot 'scripts'
    if (Test-Path -LiteralPath $scriptsDirectory -PathType Container) {
        $paths.Add($scriptsDirectory)
        $searchRoots += $scriptsDirectory
    }
    $searchRoots += $binDirectory
    foreach ($searchRoot in $searchRoots) {
        $frontier = @($searchRoot)
        for ($level = 1; $level -le $depth; $level++) {
            $children = @(
                $frontier |
                    ForEach-Object { Get-ChildItem -LiteralPath $_ -Directory -Force } |
                    Where-Object {
                        $_.Name -notin @('__pycache__', 'code', 'vs_code') -and
                            -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)
                    } |
                    Sort-Object -Property FullName
            )
            foreach ($child in $children) { $paths.Add($child.FullName) }
            $frontier = @($children | ForEach-Object { $_.FullName })
        }
    }
    if ([IO.Path]::PathSeparator -eq ';' -and
        -not [string]::IsNullOrWhiteSpace($env:PD_GHS_COMPDB_ROOT)) {
        if (-not [IO.Path]::IsPathRooted($env:PD_GHS_COMPDB_ROOT)) {
            throw 'PD_GHS_COMPDB_ROOT must be an absolute path.'
        }
        $ghsCompdbRoot = [IO.Path]::GetFullPath($env:PD_GHS_COMPDB_ROOT)
        if (-not (Test-Path -LiteralPath $ghsCompdbRoot -PathType Container)) {
            throw "PD_GHS_COMPDB_ROOT is not an existing directory: $ghsCompdbRoot"
        }
        $paths.Add($ghsCompdbRoot)
    }
    return $paths.ToArray()
}

function Test-PDManagedPathEntry {
    param([string] $Entry, [string[]] $ManagedEntries)
    if ([string]::IsNullOrWhiteSpace($Entry)) { return $false }
    $normalizedEntry = $Entry.Replace('/', '\').TrimEnd([char[]]'\/')
    foreach ($managedEntry in $ManagedEntries) {
        $normalizedManagedEntry = $managedEntry.Replace('/', '\').TrimEnd([char[]]'\/')
        if ([string]::Equals($normalizedEntry, $normalizedManagedEntry, [StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Register-WindowsPath {
    $managedEntries = @(Get-PDManagedPathEntries)
    $previous = [Environment]::GetEnvironmentVariable('Path', 'User')
    $backup = Join-Path $PlaygroundRoot 'config\path\windows-user-path.before.txt'
    if (-not (Test-Path -LiteralPath $backup)) { [IO.File]::WriteAllText($backup, [string]$previous) }
    $entries = @($previous -split ';' | Where-Object {
        $_ -and -not (Test-PDManagedPathEntry $_ $managedEntries)
    })
    [Environment]::SetEnvironmentVariable('Path', (@($managedEntries) + $entries -join ';'), 'User')
    $env:Path = (@($managedEntries) + @($env:Path -split ';' | Where-Object {
        $_ -and -not (Test-PDManagedPathEntry $_ $managedEntries)
    }) -join ';')
    if (-not ('PdPlaygroundEnvironment' -as [type])) {
        Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class PdPlaygroundEnvironment {
  [DllImport("user32.dll", SetLastError=true, CharSet=CharSet.Auto)]
  public static extern IntPtr SendMessageTimeout(
    IntPtr hWnd, uint message, UIntPtr wParam, string lParam,
    uint flags, uint timeout, out UIntPtr result);
}
'@
    }
    $result = [UIntPtr]::Zero
    [PdPlaygroundEnvironment]::SendMessageTimeout(
        [IntPtr]0xffff, 0x1a, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$result
    ) | Out-Null
}
$selectedTools = @(Resolve-PDSelectedTools -SelectedTools $selectedTools `
    -RustifiedGitDev:$RustifiedGitDev)
$vscodeOnlyInstall = Test-PDVSCodeOnlySelection -SelectedTools $selectedTools `
    -OnlyCodex:$OnlyCodex -Profile $Profile
$noMsys2Install = -not (Test-PDNeedsMsys2 -SelectedTools $selectedTools `
    -OnlyCodex:$OnlyCodex -Profile $Profile -WithYaziHelpers:$WithYaziHelpers)
if (-not $noMsys2Install) {
    $selectedTools = @(Add-PDPrivateMsys2Dependencies -SelectedTools $selectedTools `
        -DtShellProfile:($Profile -ieq 'dt-shell'))
}
if ($DryRun) {
    Write-Host "[playground] Preview only; root: $PlaygroundRoot"
    $plan = @((Get-PDInteractiveCatalog -Platform windows) | Where-Object { Test-PDSelected $_.Id })
    if ($Interactive) { Write-Host '[playground] Tools will be selected interactively.' }
    else { Write-Host ('[playground] Selected tools and dependencies: ' + ($plan.Id -join ', ')) }
    if ($Profile -ieq 'dt-shell') {
        Write-Host "[playground] Reuse d_t MSYS2 read-only at $msysRoot."
        Write-Host '[playground] Leave d_t startup files unchanged; source activate-dt.sh manually.'
    } elseif ($Interactive) {
        Write-Host '[playground] MSYS2 is only needed for Bash, Git, optional Yazi helpers, or RustifiedGit development.'
    } elseif ($noMsys2Install) {
        Write-Host '[playground] Skip MSYS2; the selected Windows tools do not require its runtime.'
    } else {
        Write-Host "[playground] Use private MSYS2 in $msysRoot unless reuse is explicitly requested."
    }
    Write-Host '[playground] Install locked tools from verified local archives; no custom certificates.'
    if ($RustifiedGitDev) {
        Write-Host "[playground] Clone RustifiedGit into $(Join-Path $PlaygroundRoot 'src\RustifiedGit') and prepare its development toolchain."
    }
    if (Test-PDSelected yazi) {
        Write-Host '[playground] Install the pinned prebuilt Yazi release; on Windows its cache/state use Windows AppData.'
        if ($WithYaziHelpers) {
            Write-Host '[playground] Install optional MSYS2 preview/search helpers; the compiler toolchain remains excluded.'
        } else {
            Write-Host '[playground] Skip the large optional MSYS2 Yazi preview/search helper packages.'
        }
    }
    if (Test-PDSelected rustifiedgit) {
        Write-Host '[playground] Install the pinned RustifiedGit release executable.'
    }
    if (Test-PDSelected vscode) {
        Write-Host "[playground] Install VS Code with portable user data/extensions under $(Join-Path $binDirectory 'vs_code'); it is not added to PATH or environment variables."
        Write-Host '[playground] Default extensions: Task Explorer and clangd.'
    }
    if ($DownloadOnly) {
        Write-Host "[playground] Verify an offline bundle in $cacheDirectory without installing tools or profiles."
        exit 0
    }
    if ($vscodeOnlyInstall) {
        Write-Host '[playground] Leave PATH, profiles, environment variables, and shell launchers unchanged.'
    } elseif ($noMsys2Install) {
        Write-Host "[playground] Create native CMD launchers in $binDirectory and activate-native.sh in $PlaygroundRoot; skip private MSYS2."
        if ($NoActivate) {
            Write-Host '[playground] Leave Windows PATH unchanged; source activate-native.sh from another Bash terminal.'
        } else {
            Write-Host '[playground] Register native CMD launchers on Windows user PATH; activate-native.sh is also available for Bash.'
        }
    } elseif ($NoActivate) {
        Write-Host "[playground] Create CMD and Bash launchers in $binDirectory."
        Write-Host '[playground] Leave profiles and persistent PATH unchanged; generate manual activation files.'
    } else {
        Write-Host "[playground] Create CMD and Bash launchers in $binDirectory."
        Write-Host '[playground] Persist the Windows user PATH and broadcast the environment change.'
    }
    exit 0
}
if ($DownloadOnly) {
    foreach ($directory in @($cacheDirectory, (Join-Path $PlaygroundRoot 'tmp'))) { [IO.Directory]::CreateDirectory($directory) | Out-Null }
    $ids = @()
    if (-not $noMsys2Install -and $Profile -ine 'dt-shell') { $ids += 'msys2' }
    foreach ($id in @('wezterm', 'btop', 'copilot', 'pwsh', 'notepadpp', 'codex', 'yazi', 'fzf', 'rustifiedgit', 'vscode')) {
        if (Test-PDSelected $id) { $ids += $id }
    }
    if (Test-PDSelected vscode) { $ids += 'vscode-taskexplorer', 'vscode-clangd' }
    if (Test-PDSelected wezterm) { $ids += 'font' }
    $downloads = @()
    foreach ($id in $ids) { $package = Get-PDPackage $id; $downloads += [pscustomobject]@{Url = $package.Url; Sha256 = $package.Sha256} }
    if (-not $Msys2ReadOnly -and -not $noMsys2Install) {
        $downloads += @(Get-PDMsys2Packages -IncludeRustifiedGitDev:$RustifiedGitDev `
            -WithYaziHelpers:$WithYaziHelpers | Sort-Object Name -Unique)
    }
    Save-PDLockedFiles $downloads
    Write-Host "[playground] Verified offline bundle is ready in $cacheDirectory. No tools or profiles were installed."
    exit 0
}
if ($env:OS -ne 'Windows_NT' -or -not [Environment]::Is64BitOperatingSystem -or
    [Environment]::OSVersion.Version.Major -lt 10 -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
    throw 'This bootstrap supports x64 Windows 10/11 from 64-bit PowerShell. On macOS/Linux use install.sh.'
}
if ($Interactive) {
    $selectedRoot = Show-PDInstallDirectoryPicker -InitialPath $PlaygroundRoot
    if (-not $selectedRoot) {
        Write-Host '[playground] Installation cancelled.'
        exit 0
    }
    if (-not (Test-PDInstallPath -Path $selectedRoot)) {
        throw 'Choose a playground path containing only letters, digits, dot, underscore, hyphen or slash, with no spaces.'
    }
    $PlaygroundRoot = [IO.Path]::GetFullPath($selectedRoot).TrimEnd('\', '/')
    $installRoot = Join-Path $PlaygroundRoot 'install'
    $binDirectory = Join-Path $PlaygroundRoot 'bin'
    $configDirectory = Join-Path $PlaygroundRoot 'config'
    $cacheDirectory = Join-Path $PlaygroundRoot 'cache'
    $msysRoot = Join-Path $installRoot 'msys2'
}
if ($Interactive) {
    $toolSelectionMsysRoot = if ($Msys2Root) { $Msys2Root } else { $msysRoot }
    $menuInitialSelection = if ($Profile -ieq 'dt-shell') { $selectedTools } else { @() }
    $selection = Show-PDToolSelectionMenu -PlaygroundRoot $PlaygroundRoot -MsysRoot $toolSelectionMsysRoot `
        -Msys2ReadOnly $Msys2ReadOnly -OnlyCodex:$OnlyCodex `
        -InitialSelection $menuInitialSelection -RustifiedGitDev:$RustifiedGitDev
    if ($null -eq $selection) {
        Write-Host '[playground] Installation cancelled.'
        exit 0
    }
    $selectedTools = @($selection)
    if ($selectedTools.Count -eq 0) {
        Write-Host '[playground] No tools selected; nothing was installed.'
        exit 0
    }
}
if ($Profile -ieq 'dt-shell' -and -not $DryRun -and -not $DownloadOnly -and
    $selectedTools -contains 'rustifiedgit' -and
    -not (Test-Path -LiteralPath (Join-Path $DevToolsHome '.gitconfig') -PathType Leaf)) {
    throw "The d_t RustifiedGit launcher requires a Git config at $(Join-Path $DevToolsHome '.gitconfig')."
}
$selectedTools = @(Resolve-PDSelectedTools -SelectedTools $selectedTools `
    -RustifiedGitDev:$RustifiedGitDev)
$vscodeOnlyInstall = Test-PDVSCodeOnlySelection -SelectedTools $selectedTools `
    -OnlyCodex:$OnlyCodex -Profile $Profile
$noMsys2Install = -not (Test-PDNeedsMsys2 -SelectedTools $selectedTools `
    -OnlyCodex:$OnlyCodex -Profile $Profile -WithYaziHelpers:$WithYaziHelpers)
if (-not $noMsys2Install) {
    $selectedTools = @(Add-PDPrivateMsys2Dependencies -SelectedTools $selectedTools `
        -DtShellProfile:($Profile -ieq 'dt-shell'))
}
$launcherMsysRoot = $msysRoot
if (-not $noMsys2Install) {
    $installPrivateMsys2 = $false
    if ($Interactive -and -not ($Msys2Root -or $Msys2SearchPath -or $UseExistingMsys2)) {
        $msys2ChoiceComplete = $false
        while (-not $msys2ChoiceComplete) {
            $msys2Choice = Show-PDMSYS2ChoiceMenu -PrivateRoot $msysRoot `
                -AllowInstall:(-not $Msys2ReadOnly) -AllowSkip
            if (-not $msys2Choice) {
                Write-Host '[playground] Installation cancelled.'
                exit 0
            }
            switch ($msys2Choice) {
                private {
                    $installPrivateMsys2 = $true
                    $msys2ChoiceComplete = $true
                }
                skip {
                    $selectionAfterSkip = Remove-PDMSYS2DependentTools -SelectedTools $selectedTools
                    $selectedTools = @($selectionAfterSkip.SelectedTools)
                    if (-not $selectedTools.Count) {
                        Write-Host '[playground] MSYS2-dependent tools were skipped; no native tools remain selected.'
                        exit 0
                    }
                    if ($WithYaziHelpers -and $selectedTools -contains 'yazi') {
                        Write-Host '[playground] Skip optional MSYS2 Yazi helpers; native Yazi remains selected.'
                    }
                    $WithYaziHelpers = $false
                    if ($RustifiedGitDev) {
                        Write-Host '[playground] RustifiedGit development was skipped with its MSYS2 dependencies.'
                        $RustifiedGitDev = $false
                    }
                    $selectedTools = @(Resolve-PDSelectedTools -SelectedTools $selectedTools `
                        -RustifiedGitDev:$false)
                    $noMsys2Install = -not (Test-PDNeedsMsys2 -SelectedTools $selectedTools `
                        -OnlyCodex:$OnlyCodex -Profile '' -WithYaziHelpers:$false)
                    if (-not $noMsys2Install) {
                        throw 'Skipping MSYS2 still leaves a selected tool that requires it.'
                    }
                    $vscodeOnlyInstall = Test-PDVSCodeOnlySelection -SelectedTools $selectedTools `
                        -OnlyCodex:$OnlyCodex -Profile ''
                    if ($selectionAfterSkip.SkippedTools.Count) {
                        Write-Host ('[playground] Skip MSYS2-dependent tools: ' +
                            ($selectionAfterSkip.SkippedTools -join ', '))
                    }
                    $msys2ChoiceComplete = $true
                }
                search {
                    $searchStart = if ($env:SystemDrive) { $env:SystemDrive + '\' } else { [Environment]::GetFolderPath('UserProfile') }
                    $searchPath = Show-PDInstallDirectoryPicker -InitialPath $searchStart -SearchForMsys2
                    if (-not $searchPath) { continue }
                    $searchResult = Find-Msys2UnderPath -Path $searchPath
                    if ($searchResult) {
                        $Msys2Root = $searchResult
                        $msys2ChoiceComplete = $true
                    } else {
                        Write-Host "[playground] No MSYS2 installation was found under $searchPath. Choose another folder or use a private installation."
                    }
                }
            }
        }
    }
}
if (-not $noMsys2Install) {
    $msys2 = Select-Msys2Root -DefaultRoot $msysRoot -UsePrivateRoot:$installPrivateMsys2
    $msysRoot = $msys2.Root
    $launcherMsysRoot = $msysRoot
    if ($Profile -ieq 'dt-shell') {
        $configuredMsys2Path = Join-Path $configDirectory 'path\msys2-root.txt'
        if (Test-Path -LiteralPath $configuredMsys2Path -PathType Leaf) {
            $configuredMsysRoot = [IO.File]::ReadAllText($configuredMsys2Path).Trim()
            if ($configuredMsysRoot -and -not [IO.Path]::IsPathRooted($configuredMsysRoot)) {
                $configuredMsysRoot = Join-Path $PlaygroundRoot $configuredMsysRoot
            }
            if ($configuredMsysRoot -and (Test-Msys2Installation -Path $configuredMsysRoot)) {
                $launcherMsysRoot = [IO.Path]::GetFullPath($configuredMsysRoot).TrimEnd('\', '/')
            }
        }
    }
    if ($Msys2ReadOnly -and -not $msys2.PreserveInstalled) {
        throw '-Msys2ReadOnly requires an existing MSYS2 installation.'
    }
    if ($msysRoot -match '\s') { throw 'MSYS2 must be installed in a path without whitespace.' }
    if ($msys2.PreserveInstalled) {
        Assert-PDPlaygroundOutsideMsys2 -PlaygroundRoot $PlaygroundRoot -Msys2Root $msysRoot
    }
    if ($Interactive -and $msys2.PreserveInstalled -and -not $Msys2ReadOnly -and -not $OnlyCodex) {
        $answer = Read-PDConsoleLine 'Use existing MSYS2 packages as-is and skip unavailable tools? [Y/n] '
        if ($answer -notmatch '^(?i:n|no)$') { $Msys2ReadOnly = $true }
    }
}
foreach ($directory in @($installRoot, $binDirectory, $configDirectory, $cacheDirectory, (Join-Path $PlaygroundRoot 'tmp'))) {
    [IO.Directory]::CreateDirectory($directory) | Out-Null
}
if (-not $noMsys2Install) {
    Copy-PDWindowsRuntimeHelpers -InstallerRoot $PSScriptRoot
    [IO.Directory]::CreateDirectory((Join-Path $configDirectory 'path')) | Out-Null
    $msysConfigRoot = if ($launcherMsysRoot.StartsWith($PlaygroundRoot.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
        $launcherMsysRoot.Substring($PlaygroundRoot.TrimEnd('\').Length + 1).Replace('\', '/')
    } else { $launcherMsysRoot }
    [IO.File]::WriteAllText((Join-Path $configDirectory 'path\msys2-root.txt'), $msysConfigRoot + [Environment]::NewLine)
}
$environmentNames = @('MSYSTEM', 'CHERE_INVOKING', 'MSYS2_PATH_TYPE', 'PD_MSYS2_READY', 'PD_MSYS2_PACKAGES_READY', 'PD_MSYS2_PRESERVE_INSTALLED', 'PD_MSYS2_READ_ONLY', 'PD_SELECTION_MODE', 'PD_SELECTED_TOOLS', 'PD_YAZI_HELPERS', 'PD_RUSTIFIEDGIT_DEV', 'PD_PROFILE', 'PD_DEVTOOLS_ROOT', 'PD_DEVTOOLS_HOME', 'PD_WEZTERM_EXE', 'PD_BTOP_EXE', 'PD_FZF_EXE', 'PD_YAZI_EXE', 'PD_YA_EXE', 'PD_RUSTIFIEDGIT_EXE', 'PD_COPILOT_EXE', 'PD_NOTEPAD_EXE', 'PD_PWSH_EXE', 'TEMP', 'TMP', 'TMPDIR', 'HOME', 'PD_USER_HOME', 'BASH_ENV', 'PATH')
$savedEnvironment = @{}
foreach ($name in $environmentNames) { $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
try {
    if ($noMsys2Install) {
        Write-Host '[playground] Skip MSYS2 installation and Bash shell setup for the selected native tools.'
        if (-not $vscodeOnlyInstall) {
            Copy-PDWindowsRuntimeHelpers -InstallerRoot $PSScriptRoot
            Copy-PDWindowsNativeConfiguration -InstallerRoot $PSScriptRoot
            if (Test-PDSelected 'wezterm') {
                $env:PD_WEZTERM_EXE = Install-ZipTool -Repo 'wezterm/wezterm' `
                    -Pattern '^WezTerm-windows-.*\.zip$' -Name 'wezterm' -Executable 'wezterm.exe'
            }
            if (Test-PDSelected 'btop') {
                $env:PD_BTOP_EXE = Install-ZipTool -Repo 'aristocratos/btop4win' `
                    -Pattern '^btop4win-x64\.zip$' -Name 'btop' -Executable 'btop4win.exe'
                Configure-Btop -Executable $env:PD_BTOP_EXE
            }
        }
        . (Join-Path $PSScriptRoot 'lib\portable.ps1')
        Install-PortableWindowsTools
        if (Test-PDSelected 'codex') { Install-Codex }
        if (-not $vscodeOnlyInstall) {
            Write-PDNativeWindowsCommandManifest -NoMsys2 `
                -Msys2Roots @($msysRoot, $launcherMsysRoot, $Msys2Root)
            Write-WindowsLaunchers -NoMsys2
            if (Test-PDSelected 'yazi') {
                Write-YaziIntegrationLaunchers
                Update-PDYaziMenu
            }
            Write-PDNativeBashActivation -TemplatePath (Join-Path $PSScriptRoot 'lib\native-activate.sh')
            Write-PDNativePowerShellActivation -TemplatePath (Join-Path $PSScriptRoot 'lib\native-activate.ps1')
        }
    } else {
        $env:MSYSTEM = if (Test-Path -LiteralPath (Join-Path $msysRoot 'ucrt64\bin')) {
            'UCRT64'
        } elseif (Test-Path -LiteralPath (Join-Path $msysRoot 'mingw64\bin')) {
            'MINGW64'
        } else { 'MSYS2' }
        $env:CHERE_INVOKING = '1'
        $env:MSYS2_PATH_TYPE = 'inherit'
        $env:PD_MSYS2_READY = '1'
        $env:PD_SELECTION_MODE = if ($Interactive -or $selectedTools.Count) { 'explicit' } else { 'all' }
        $env:PD_SELECTED_TOOLS = $selectedTools -join ','
        $env:PD_YAZI_HELPERS = if ($WithYaziHelpers) { '1' } else { '0' }
        $env:PD_RUSTIFIEDGIT_DEV = if ($RustifiedGitDev) { '1' } else { '0' }
        $env:PD_PROFILE = if ($Profile) { $Profile.ToLowerInvariant() } else { '' }
        if ($Profile -ieq 'dt-shell') {
            $env:PD_DEVTOOLS_ROOT = $DevToolsRoot
            $env:PD_DEVTOOLS_HOME = $DevToolsHome
        }
        $env:TEMP = Join-Path $PlaygroundRoot 'tmp'
        $env:TMP = $env:TEMP
        Install-Msys2
        if ($Profile -ieq 'dt-shell') {
            $devToolsPathDirectory = Join-Path $configDirectory 'path'
            [IO.Directory]::CreateDirectory($devToolsPathDirectory) | Out-Null
            [IO.File]::WriteAllText(
                (Join-Path $devToolsPathDirectory 'devtools-root.txt'),
                $DevToolsRoot + [Environment]::NewLine,
                [Text.UTF8Encoding]::new($false)
            )
            [IO.File]::WriteAllText(
                (Join-Path $devToolsPathDirectory 'devtools-home.txt'),
                $DevToolsHome + [Environment]::NewLine,
                [Text.UTF8Encoding]::new($false)
            )
        }
        $bash = Join-Path $msysRoot 'usr\bin\bash.exe'
        Initialize-Msys2 -PreserveInstalled $msys2.PreserveInstalled -ReadOnly $Msys2ReadOnly `
            -RustifiedGitDev:$RustifiedGitDev -WithYaziHelpers:$WithYaziHelpers
        if (Test-PDSelected 'wezterm') {
            $env:PD_WEZTERM_EXE = Install-ZipTool -Repo 'wezterm/wezterm' -Pattern '^WezTerm-windows-.*\.zip$' -Name 'wezterm' -Executable 'wezterm.exe'
        }
        if (Test-PDSelected 'btop') {
            $env:PD_BTOP_EXE = Install-ZipTool -Repo 'aristocratos/btop4win' -Pattern '^btop4win-x64\.zip$' -Name 'btop' -Executable 'btop4win.exe'
            Configure-Btop -Executable $env:PD_BTOP_EXE
        }
        if ((Test-PDSelected 'copilot') -or (Test-PDSelected 'pwsh') -or
            (Test-PDSelected 'notepadpp') -or (Test-PDSelected 'vscode') -or
            (Test-PDSelected 'wezterm') -or (Test-PDSelected 'yazi') -or
            (Test-PDSelected 'fzf') -or (Test-PDSelected 'rustifiedgit')) {
            . (Join-Path $PSScriptRoot 'lib\portable.ps1')
            Install-PortableWindowsTools
        }
        if (Test-PDSelected 'codex') { Install-Codex }
        $unixRoot = ConvertTo-Msys2Path -Path $PlaygroundRoot
        $unixMsysRoot = ConvertTo-Msys2Path -Path $msysRoot
        $unixScript = ConvertTo-Msys2Path -Path (Join-Path $PSScriptRoot 'install.sh')
        $arguments = @('--noprofile', '--norc')
        $arguments += @($unixScript, '--root', $unixRoot, '--msys2-root', $unixMsysRoot)
        if ($OnlyCodex) { $arguments += '--only-codex' }
        if ($Msys2ReadOnly) { $arguments += '--msys2-read-only' }
        if ($RustifiedGitDev) { $arguments += '--rustifiedgit-dev' }
        if ($Offline) { $arguments += '--offline' }
        if ($NoActivate) { $arguments += '--no-activate' } else { $arguments += '--activate' }
        Invoke-Checked -Program $bash -Arguments $arguments
        if (Test-PDSelected 'wezterm') { Update-WezTermMsys2Config }
        Write-WindowsLaunchers
        Write-YaziIntegrationLaunchers
        Update-PDYaziMenu
    }
} finally {
    foreach ($name in $environmentNames) {
        [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process')
    }
}
if (-not $NoActivate -and -not $vscodeOnlyInstall) { Register-WindowsPath }
if (Test-PDSelected 'wezterm') {
    $consoleSetup = Join-Path $PSScriptRoot 'configure-devtools-console.ps1'
    if (-not (Test-Path -LiteralPath $consoleSetup -PathType Leaf)) {
        throw "The d_t console setup script is missing: $consoleSetup"
    }
    & $consoleSetup -PlaygroundRoot $PlaygroundRoot -NoPrivateMsys2:$noMsys2Install
}
if ($vscodeOnlyInstall) {
    Write-Host "[playground] Ready. Launch VS Code directly from $(Join-Path $binDirectory 'vs_code\Code.exe'). No MSYS2 or PATH changes were made."
} elseif ($noMsys2Install) {
    $activationPath = $PlaygroundRoot.Replace('\', '/') + '/activate-native.sh'
    if ($NoActivate) {
        Write-Host '[playground] Ready. No private MSYS2 or Windows PATH changes were made.'
    } else {
        Write-Host '[playground] Ready. No private MSYS2 or profile changes were made; Windows PATH was registered by request.'
    }
    Write-Host ('[playground] Source this from your external Bash terminal: . "' + $activationPath + '"')
    if (Test-PDSelected 'yazi') {
        $powerShellActivationPath = Join-Path $PlaygroundRoot 'activate-native.ps1'
        Write-Host ('[playground] Source this from PowerShell to enable Yazi directory tracking: . "' + $powerShellActivationPath + '"')
    }
} elseif ($Profile -ieq 'dt-shell') {
    $activationPath = $PlaygroundRoot.Replace('\', '/') + '/activate-dt.sh'
    Write-Host ('[playground] Source this from d_t Bash (or add it to d_t .bashrc): . "' + $activationPath + '"')
} elseif ($NoActivate) {
    Write-Host ('[playground] Ready. Load extra tools in PowerShell with: . "' + $configDirectory + '\shell\env-extra.ps1"')
} else {
    Write-Host "[playground] Ready. Restart existing terminals/apps to inherit $binDirectory and managed script directories."
}
