#requires -Version 5.1
[CmdletBinding()]
param(
    [string] $WorkDirectory,
    [string] $Msys2Root
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if (-not $PSBoundParameters.ContainsKey('WorkDirectory')) {
    $WorkDirectory = Join-Path (Split-Path -Parent $PSScriptRoot) '.ci-playground\lock-tmp'
}
$repository = Split-Path -Parent $PSScriptRoot
$output = Join-Path $repository 'packages'
[IO.Directory]::CreateDirectory($WorkDirectory) | Out-Null
[IO.Directory]::CreateDirectory($output) | Out-Null
$lines = New-Object 'System.Collections.Generic.List[string]'
$lines.Add('# id	platform	version	sha256	url	archive	executable	repository')
function Add-Artifact {
    param([string] $Id, [string] $Platform, [string] $Repo, [string] $Tag,
        [string] $AssetName, [string] $Archive, [string] $Executable)
    $url = "https://github.com/$Repo/releases/download/$Tag/$AssetName"
    $file = Join-Path $WorkDirectory $AssetName
    if (-not (Test-Path -LiteralPath $file)) { Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $file }
    $sha = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant()
    $lines.Add((@($Id, $Platform, $Tag, $sha, $url, $Archive, $Executable, $Repo) -join "`t"))
}
function Add-VSCodeExtensionArtifact {
    param([string] $Id, [string] $Publisher, [string] $Name, [string] $Version)
    $extensionId = $Publisher + '.' + $Name
    $url = "https://marketplace.visualstudio.com/_apis/public/gallery/publishers/$Publisher/vsextensions/$Name/$Version/vspackage"
    $file = Join-Path $WorkDirectory "$Id.vsix"
    if (-not (Test-Path -LiteralPath $file)) { Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $file }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($file)
    try {
        $entry = $archive.GetEntry('extension/package.json')
        if (-not $entry) { throw "Marketplace package has no extension manifest: $Id" }
        $reader = New-Object IO.StreamReader($entry.Open())
        try { $metadata = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
        if (($metadata.publisher + '.' + $metadata.name) -cne $extensionId -or $metadata.version -cne $Version) {
            throw "Marketplace package identity does not match the reviewed pin: $Id"
        }
    } finally { $archive.Dispose() }
    $sha = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant()
    $lines.Add((@($Id, 'windows-x64', $Version, $sha, $url, 'vsix', $extensionId, 'visualstudio-marketplace') -join "`t"))
}
Add-Artifact msys2 windows-x64 msys2/msys2-installer 2026-09-27 msys2-base-x86_64-20260927.sfx.exe sfx usr/bin/bash.exe
Add-Artifact pwsh windows-x64 PowerShell/PowerShell v7.6.10 PowerShell-7.6.10-win-x64.zip zip pwsh.exe
Add-Artifact btop windows-x64 aristocratos/btop4win v1.0.5 btop4win-x64.zip zip btop4win.exe
Add-Artifact fzf windows-x64 junegunn/fzf v0.75.0 fzf-0.75.0-windows_amd64.zip zip fzf.exe
Add-Artifact yazi windows-x64 sxyazi/yazi v26.9.1 yazi-x86_64-pc-windows-msvc.zip zip yazi.exe
Add-Artifact rustifiedgit windows-x64 PlamDm/RustifiedGit v0.1.3 rustifiedgit.exe raw rustifiedgit.exe
Add-Artifact notepadpp windows-x64 notepad-plus-plus/notepad-plus-plus v8.9.8.1 npp.8.9.8.1.portable.x64.zip zip notepad++.exe
Add-Artifact font all ryanoasis/nerd-fonts v3.5.1 JetBrainsMono.zip zip '*.ttf'
Add-Artifact wezterm windows-x64 wezterm/wezterm 20240203-110809-5046fc22 WezTerm-windows-20240203-110809-5046fc22.zip zip wezterm.exe
Add-Artifact wezterm macos-x64 wezterm/wezterm 20240203-110809-5046fc22 WezTerm-macos-20240203-110809-5046fc22.zip zip WezTerm.app/Contents/MacOS/wezterm
Add-Artifact wezterm macos-arm64 wezterm/wezterm 20240203-110809-5046fc22 WezTerm-macos-20240203-110809-5046fc22.zip zip WezTerm.app/Contents/MacOS/wezterm
Add-Artifact wezterm linux-x64 wezterm/wezterm 20240203-110809-5046fc22 WezTerm-20240203-110809-5046fc22-Ubuntu20.04.AppImage appimage usr/bin/wezterm
foreach ($platform in @('windows-x64', 'linux-x64', 'linux-arm64', 'macos-x64', 'macos-arm64')) {
    $parts = $platform.Split('-')
    $os = switch ($parts[0]) { windows { 'win32' }; macos { 'darwin' }; linux { 'linux' } }
    $arch = $parts[1]
    $archive = if ($os -eq 'win32') { 'zip' } else { 'tar.gz' }
    Add-Artifact copilot $platform github/copilot-cli v1.0.109 "copilot-$os-$arch.$archive" $archive $(if ($os -eq 'win32') { 'copilot.exe' } else { 'copilot' })
    $target = switch ($platform) {
        windows-x64 { 'x86_64-pc-windows-msvc.exe.zip' }
        linux-x64 { 'x86_64-unknown-linux-musl.tar.gz' }
        linux-arm64 { 'aarch64-unknown-linux-musl.tar.gz' }
        macos-x64 { 'x86_64-apple-darwin.tar.gz' }
        macos-arm64 { 'aarch64-apple-darwin.tar.gz' }
    }
    Add-Artifact codex $platform openai/codex rust-v0.167.1 "codex-$target" $archive $(if ($os -eq 'win32') { 'codex-x86_64-pc-windows-msvc.exe' } else { "codex-$($target -replace '\.tar\.gz$','')" })
    if ($platform -ne 'windows-x64') {
        $subdir = switch ($platform) { linux-x64 { 'linux-64' }; linux-arm64 { 'linux-aarch64' }; macos-x64 { 'osx-64' }; macos-arm64 { 'osx-arm64' } }
        Add-Artifact micromamba $platform mamba-org/micromamba-releases 2.10.0-0 "micromamba-$subdir.tar.bz2" tar.bz2 bin/micromamba
    }
    $codePlatform = if ($platform -eq 'macos-x64') { 'darwin' } elseif ($platform -eq 'windows-x64') { 'win32-x64-archive' } else { "$os-$arch" }
    $metadata = Invoke-RestMethod -Uri "https://update.code.visualstudio.com/api/update/$codePlatform/stable/latest"
    if ($metadata.productVersion -ne '1.146.0') { throw 'VS Code release changed; review and update the explicit version before regenerating locks.' }
    if ($metadata.version -notmatch '^[a-f0-9]{40}$' -or $metadata.sha256hash -notmatch '^[a-f0-9]{64}$') { throw 'Invalid VS Code release metadata' }
    $codeArchive = if ($parts[0] -eq 'linux') { 'tar.gz' } else { 'zip' }
    $codeExecutable = switch ($parts[0]) { windows { 'Code.exe' }; macos { 'Visual Studio Code.app/Contents/Resources/app/bin/code' }; linux { 'bin/code' } }
    $lines.Add((@('vscode', $platform, '1.146.0', $metadata.sha256hash, $metadata.url, $codeArchive, $codeExecutable, 'microsoft/vscode') -join "`t"))
}
Add-VSCodeExtensionArtifact vscode-taskexplorer spmeesseman vscode-taskexplorer 3.2.1
Add-VSCodeExtensionArtifact vscode-clangd llvm-vs-code-extensions vscode-clangd 0.6.0
[IO.File]::WriteAllLines((Join-Path $output 'artifacts.tsv'), $lines, [Text.Encoding]::ASCII)
if ($Msys2Root) {
    $groups = @{
        tmux = @('tmux')
        git = @('git')
        rustifiedgit = @('git', 'mingw-w64-ucrt-x86_64-rust', 'mingw-w64-ucrt-x86_64-gcc', 'mingw-w64-ucrt-x86_64-cmake', 'mingw-w64-ucrt-x86_64-pkgconf')
        yazi = @('git', 'file',
            'mingw-w64-ucrt-x86_64-ffmpeg', 'mingw-w64-ucrt-x86_64-7zip', 'mingw-w64-ucrt-x86_64-jq', 'mingw-w64-ucrt-x86_64-poppler',
            'mingw-w64-ucrt-x86_64-fd', 'mingw-w64-ucrt-x86_64-ripgrep', 'mingw-w64-ucrt-x86_64-zoxide', 'mingw-w64-ucrt-x86_64-resvg', 'mingw-w64-ucrt-x86_64-imagemagick')
    }
    $msysLines = New-Object 'System.Collections.Generic.List[string]'
    $msysLines.Add('# feature	name	version	filename	sha256	url	signature')
    $previousPath = $env:PATH
    try {
        $env:PATH = (Join-Path $Msys2Root 'usr\bin') + ';' + (Join-Path $env:SystemRoot 'System32')
        foreach ($feature in @('tmux', 'git', 'rustifiedgit', 'yazi')) {
            $resolved = & (Join-Path $Msys2Root 'usr\bin\pacman.exe') -Sp --needed --print-format '%n|%v|%f|%h|%l' @($groups[$feature])
            if ($LASTEXITCODE) { throw "Dependency resolution failed for $feature" }
            foreach ($line in $resolved) {
                $parts = $line.Split('|')
                if ($parts.Count -ne 5 -or $parts[3] -notmatch '^[a-f0-9]{64}$') { throw "Invalid pacman lock record: $line" }
                $parts[4] = $parts[4].Replace('https://mirror.msys2.org/', 'https://repo.msys2.org/')
                $database = if ($parts[0].StartsWith('mingw-w64-ucrt-')) { 'ucrt64.db' } else { 'msys.db' }
                $description = & (Join-Path $env:SystemRoot 'System32\tar.exe') -xOf `
                    (Join-Path $Msys2Root ('var\lib\pacman\sync\' + $database)) ($parts[0] + '-' + $parts[1] + '/desc')
                if ($LASTEXITCODE) { throw "Cannot read signature metadata for $($parts[0])" }
                $text = $description -join "`n"
                $signature = if ($text -match '%PGPSIG%\n([A-Za-z0-9+/=]+)') { $Matches[1] } else { '' }
                $record = @($feature) + $parts
                if ($signature) { $record += $signature }
                $msysLines.Add(($record -join "`t"))
            }
        }
    } finally { $env:PATH = $previousPath }
    [IO.File]::WriteAllLines((Join-Path $output 'msys2.windows-x64.tsv'), $msysLines, [Text.Encoding]::ASCII)
}
Write-Host 'Locks generated. Review versions, hashes, dependency snapshots and support policy before committing.'
