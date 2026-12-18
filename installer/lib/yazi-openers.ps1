function Test-PDYaziExecutableAvailable {
    param(
        [string[]] $CommandNames = @(),
        [string[]] $Paths = @()
    )
    foreach ($path in $Paths) {
        if (-not [string]::IsNullOrWhiteSpace($path) -and
            (Test-Path -LiteralPath $path -PathType Leaf)) {
            return $true
        }
    }
    foreach ($name in $CommandNames) {
        if (Get-Command -Name $name -CommandType Application -ErrorAction SilentlyContinue |
            Select-Object -First 1) {
            return $true
        }
    }
    return $false
}

function Get-PDYaziAvailableOpeners {
    param(
        [Parameter(Mandatory)][string] $PlaygroundRoot,
        [string] $DevToolsRoot
    )
    $PlaygroundRoot = [IO.Path]::GetFullPath($PlaygroundRoot)
    if ([string]::IsNullOrWhiteSpace($DevToolsRoot)) {
        $devToolsRootSetting = Join-Path $PlaygroundRoot 'config\path\devtools-root.txt'
        if (Test-Path -LiteralPath $devToolsRootSetting -PathType Leaf) {
            $DevToolsRoot = [IO.File]::ReadAllText($devToolsRootSetting).Trim()
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($DevToolsRoot)) {
        $DevToolsRoot = [IO.Path]::GetFullPath($DevToolsRoot)
    }

    $binDirectory = Join-Path $PlaygroundRoot 'bin'
    $configYazi = Join-Path $PlaygroundRoot 'config\yazi'
    $programFiles = @(
        [Environment]::GetEnvironmentVariable('ProgramFiles'),
        [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique
    $available = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($name in @('open', 'play', 'extract', 'reveal')) { [void]$available.Add($name) }

    $notepadLauncher = Join-Path $binDirectory 'notepad++\notepad++.cmd'
    $notepadScript = Join-Path $configYazi 'scripts\open-notepadpp.ps1'
    $notepadPaths = @($notepadLauncher)
    foreach ($directory in $programFiles) {
        $notepadPaths += Join-Path $directory 'Notepad++\notepad++.exe'
    }
    $notepadAvailable = Test-PDYaziExecutableAvailable `
        -CommandNames @('notepad++.exe', 'notepad++', 'notepad++.cmd') -Paths $notepadPaths
    if ($notepadAvailable -and (Test-Path -LiteralPath $notepadScript -PathType Leaf)) {
        foreach ($name in @('edit', 'notepadpp')) { [void]$available.Add($name) }
    }
    if (Test-PDYaziExecutableAvailable -CommandNames @('notepad++.cmd') `
        -Paths @($notepadLauncher)) {
        [void]$available.Add('notepadpp_dir')
    }

    $vscodeScript = Join-Path $configYazi 'scripts\open-vscode.ps1'
    $vscodePaths = @((Join-Path $binDirectory 'vs_code\Code.exe'))
    $localApplicationData = [Environment]::GetFolderPath('LocalApplicationData')
    if (-not [string]::IsNullOrWhiteSpace($localApplicationData)) {
        $vscodePaths += Join-Path $localApplicationData 'Programs\Microsoft VS Code\Code.exe'
    }
    foreach ($directory in $programFiles) {
        $vscodePaths += Join-Path $directory 'Microsoft VS Code\Code.exe'
    }
    if ((Test-Path -LiteralPath $vscodeScript -PathType Leaf) -and
        (Test-PDYaziExecutableAvailable -CommandNames @('code', 'code.cmd', 'code.exe') `
            -Paths $vscodePaths)) {
        [void]$available.Add('vscode')
    }

    if (Test-PDYaziExecutableAvailable -CommandNames @('explorer.exe') `
        -Paths @((Join-Path $env:SystemRoot 'explorer.exe'))) {
        [void]$available.Add('explorer')
    }

    $comparePlugin = Join-Path $configYazi 'plugins\compare-menu.yazi\main.lua'
    $bcomparePaths = @()
    if (-not [string]::IsNullOrWhiteSpace($DevToolsRoot)) {
        $bcomparePaths += Join-Path $DevToolsRoot 'bin\BC4\BCompare.exe'
    }
    if ((Test-Path -LiteralPath $comparePlugin -PathType Leaf) -and
        (Test-PDYaziExecutableAvailable -CommandNames @('BCompare.exe') -Paths $bcomparePaths)) {
        [void]$available.Add('compare_selected')
    }

    $hexViewPaths = @()
    $arxmlPaths = @()
    if (-not [string]::IsNullOrWhiteSpace($DevToolsRoot)) {
        $hexViewPaths += Join-Path $DevToolsRoot 'bin\zc_odx_creator\HexView\Application\hexview.exe'
        $arxmlPaths += Join-Path $DevToolsRoot 'bin\ArxmlVisualiser\bin\ARXML Visualizer.exe'
    }
    if (Test-PDYaziExecutableAvailable -CommandNames @('HexView.exe') -Paths $hexViewPaths) {
        [void]$available.Add('hexview')
    }
    if (Test-PDYaziExecutableAvailable -CommandNames @('ARXML Visualizer.exe') -Paths $arxmlPaths) {
        [void]$available.Add('arxml_visualizer')
    }

    $wiresharkPaths = @()
    $hxdPaths = @()
    $jflashPaths = @()
    $renesasPaths = @()
    foreach ($directory in $programFiles) {
        $wiresharkPaths += Join-Path $directory 'Wireshark\Wireshark.exe'
        $hxdPaths += Join-Path $directory 'HxD\HxD.exe'

        $seggerRoot = Join-Path $directory 'SEGGER'
        if (Test-Path -LiteralPath $seggerRoot -PathType Container) {
            foreach ($installDirectory in Get-ChildItem -LiteralPath $seggerRoot -Directory -Filter 'JLink_*') {
                $jflashPaths += Join-Path $installDirectory.FullName 'JFlash.exe'
            }
        }

        $renesasRoot = Join-Path $directory 'Renesas Electronics\Programming Tools'
        if (Test-Path -LiteralPath $renesasRoot -PathType Container) {
            foreach ($installDirectory in Get-ChildItem -LiteralPath $renesasRoot -Directory `
                -Filter 'Renesas Flash Programmer V*') {
                $renesasPaths += Join-Path $installDirectory.FullName 'RFPV3.exe'
            }
        }
    }
    if (Test-PDYaziExecutableAvailable -CommandNames @('Wireshark.exe') -Paths $wiresharkPaths) {
        [void]$available.Add('wireshark')
    }
    if (Test-PDYaziExecutableAvailable -CommandNames @('HxD.exe') -Paths $hxdPaths) {
        [void]$available.Add('hxd')
    }
    if (Test-PDYaziExecutableAvailable -CommandNames @('JFlash.exe') -Paths $jflashPaths) {
        [void]$available.Add('jflash')
    }
    if (Test-PDYaziExecutableAvailable -CommandNames @('RFPV3.exe') -Paths $renesasPaths) {
        [void]$available.Add('renesas_flash_programmer')
    }

    $fzfPlugin = Join-Path $configYazi 'plugins\fzf.yazi\main.lua'
    if ((Test-Path -LiteralPath $fzfPlugin -PathType Leaf) -and
        (Test-PDYaziExecutableAvailable -CommandNames @('fzf.exe', 'fzf') `
            -Paths @((Join-Path $binDirectory 'fzf\fzf.cmd')))) {
        [void]$available.Add('fzf_search')
    }

    $gitPaths = @((Join-Path $binDirectory 'git\git.cmd'))
    if (-not [string]::IsNullOrWhiteSpace($DevToolsRoot)) {
        $gitPaths += Join-Path $DevToolsRoot 'bin\PortableGit\cmd\git.exe'
    }
    $gitAvailable = Test-PDYaziExecutableAvailable -CommandNames @('git.exe', 'git') -Paths $gitPaths
    if ($gitAvailable) {
        [void]$available.Add('git_difftool')
        [void]$available.Add('git_difftool_staged')
    }

    $rustifiedGit = Test-PDYaziExecutableAvailable -CommandNames @('rustifiedgit.cmd', 'rustifiedgit') `
        -Paths @((Join-Path $binDirectory 'rustifiedgit\rustifiedgit.cmd'))
    if ($rustifiedGit) {
        [void]$available.Add('rsgit')
        [void]$available.Add('rsgit_dir')
        $historyScript = Join-Path $configYazi 'scripts\open-rsgit-file-history.ps1'
        if ((Test-Path -LiteralPath $historyScript -PathType Leaf) -and
            $gitAvailable) {
            [void]$available.Add('rsgit-fh')
        }
    }

    $weztermLauncher = Join-Path $binDirectory 'wezterm\wezterm.cmd'
    $minttyExecutable = Join-Path $PlaygroundRoot 'install\msys2\usr\bin\mintty.exe'
    $minttyAvailable = Test-PDYaziExecutableAvailable `
        -CommandNames @('mintty.exe', 'mintty.cmd') -Paths @($minttyExecutable)
    $copilotLauncher = Join-Path $binDirectory 'copilot\copilot.cmd'
    $copilotScript = Join-Path $configYazi 'scripts\open-copilot-tab.ps1'
    $copilotRunner = Join-Path $configYazi 'scripts\run-copilot.ps1'
    if (((Test-Path -LiteralPath $weztermLauncher -PathType Leaf) -or $minttyAvailable) -and
        (Test-Path -LiteralPath $copilotLauncher -PathType Leaf) -and
        (Test-Path -LiteralPath $copilotScript -PathType Leaf) -and
        (Test-Path -LiteralPath $copilotRunner -PathType Leaf)) {
        [void]$available.Add('copilot')
    }

    $powershellLauncher = Join-Path $binDirectory 'pwsh\pwsh.cmd'
    if ((Test-Path -LiteralPath $weztermLauncher -PathType Leaf) -and
        (Test-Path -LiteralPath $powershellLauncher -PathType Leaf)) {
        [void]$available.Add('psexe')
    }

    $nativeProgramFiles = [Environment]::GetEnvironmentVariable('ProgramFiles')
    if (-not [string]::IsNullOrWhiteSpace($nativeProgramFiles)) {
        $bravePath = Join-Path $nativeProgramFiles 'BraveSoftware\Brave-Browser\Application\brave.exe'
        if (Test-Path -LiteralPath $bravePath -PathType Leaf) {
            [void]$available.Add('brave_pdf')
        }
    }

    return @($available | Sort-Object)
}

function Get-PDYaziFilteredConfig {
    param(
        [Parameter(Mandatory)][string] $Content,
        [Parameter(Mandatory)][string[]] $AvailableOpeners
    )
    $managedOpeners = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($name in @(
        'edit', 'notepadpp', 'notepadpp_dir', 'explorer', 'vscode', 'compare_selected',
        'hexview', 'wireshark', 'hxd', 'renesas_flash_programmer', 'jflash',
        'arxml_visualizer', 'fzf_search', 'rsgit', 'rsgit_dir', 'rsgit-fh',
        'git_difftool', 'git_difftool_staged', 'copilot', 'brave_pdf', 'psexe'
    )) {
        [void]$managedOpeners.Add($name)
    }
    $available = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($name in $AvailableOpeners) { [void]$available.Add($name) }

    $newline = if ($Content.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = [regex]::Split($Content, "`r?`n")
    $filteredLines = [Collections.Generic.List[string]]::new()
    $section = ''
    $skipOpener = $false
    foreach ($line in $lines) {
        if ($line -match '^\s*\[(?<name>[^\]]+)\]\s*$') {
            $section = $Matches.name.ToLowerInvariant()
            $skipOpener = $false
            $filteredLines.Add($line)
            continue
        }
        if ($skipOpener) {
            if ($line -match '^\s*\]\s*,?\s*(?:#.*)?$') { $skipOpener = $false }
            continue
        }
        if ($section -eq 'opener' -and $line -match '^\s*(?<name>[A-Za-z0-9_-]+)\s*=\s*\[') {
            $name = $Matches.name
            if ($managedOpeners.Contains($name) -and -not $available.Contains($name)) {
                $arrayStart = $line.IndexOf('[')
                $arrayEnd = $line.IndexOf(']', $arrayStart + 1)
                if ($arrayEnd -lt 0) { $skipOpener = $true }
                continue
            }
        }
        if ($section -eq 'open') {
            $use = [regex]::Match($line, '\buse\s*=\s*\[(?<items>[^\]]*)\]')
            if ($use.Success) {
                $names = [Collections.Generic.List[string]]::new()
                foreach ($match in [regex]::Matches($use.Groups['items'].Value, '"(?<name>[^"]+)"')) {
                    $name = $match.Groups['name'].Value
                    if (-not $managedOpeners.Contains($name) -or $available.Contains($name)) {
                        $names.Add($name)
                    }
                }
                $items = if ($names.Count -gt 0) { ' "' + ($names -join '", "') + '" ' } else { ' ' }
                $replacement = 'use = [' + $items + ']'
                $line = $line.Substring(0, $use.Index) + $replacement +
                    $line.Substring($use.Index + $use.Length)
            }
        }
        $filteredLines.Add($line)
    }

    $filtered = $filteredLines -join $newline
    if ($available.Contains('vscode')) {
        $filtered = $filtered.Replace('run = "code %s"', "run = 'vscode-yazi.cmd %s'")
    }
    return $filtered
}

function Get-PDYaziManagedOpenersBlock {
    param([Parameter(Mandatory)][string] $Content)
    $startMatches = [regex]::Matches($Content, '(?m)^# BEGIN terminal-setup managed openers\r?$')
    $endMatches = [regex]::Matches($Content, '(?m)^# END terminal-setup managed openers\r?$')
    if ($startMatches.Count -eq 0 -and $endMatches.Count -eq 0) { return $null }
    if ($startMatches.Count -ne 1 -or $endMatches.Count -ne 1 -or
        $endMatches[0].Index -lt $startMatches[0].Index) {
        throw 'The Yazi config has incomplete or duplicate terminal-setup opener markers.'
    }
    $end = $endMatches[0].Index + $endMatches[0].Length
    if ($end -lt $Content.Length -and $Content[$end] -eq "`n") { $end++ }
    return [pscustomobject]@{
        Start = $startMatches[0].Index
        Length = $end - $startMatches[0].Index
        Text = $Content.Substring($startMatches[0].Index, $end - $startMatches[0].Index)
    }
}

function Update-PDYaziOpenersConfig {
    param(
        [Parameter(Mandatory)][string] $ConfigPath,
        [Parameter(Mandatory)][string] $TemplatePath,
        [Parameter(Mandatory)][string[]] $AvailableOpeners
    )
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        throw "The Yazi config to update was not found: $ConfigPath"
    }
    if (-not (Test-Path -LiteralPath $TemplatePath -PathType Leaf)) {
        throw "The Yazi opener template was not found: $TemplatePath"
    }

    $template = [IO.File]::ReadAllText($TemplatePath)
    $current = [IO.File]::ReadAllText($ConfigPath)
    $filteredTemplate = Get-PDYaziFilteredConfig -Content $template -AvailableOpeners $AvailableOpeners
    $templateBlock = Get-PDYaziManagedOpenersBlock -Content $filteredTemplate
    if (-not $templateBlock) { throw "The Yazi opener template has no managed opener block: $TemplatePath" }

    $currentBlock = Get-PDYaziManagedOpenersBlock -Content $current
    if ($currentBlock) {
        $updated = $current.Substring(0, $currentBlock.Start) + $templateBlock.Text +
            $current.Substring($currentBlock.Start + $currentBlock.Length)
    } else {
        $templateWithoutMarkers = [regex]::Replace(
            $template,
            '(?m)^# (?:BEGIN|END) terminal-setup managed openers\r?\n',
            ''
        )
        $legacyTemplate = $templateWithoutMarkers.Replace(
            "run = 'vscode-yazi.cmd %s'",
            'run = "code %s"'
        )
        $normalize = {
            param([string] $Value)
            return $Value.Replace("`r`n", "`n").Replace("`r", "`n")
        }
        if ((& $normalize $current) -ceq (& $normalize $templateWithoutMarkers) -or
            (& $normalize $current) -ceq (& $normalize $legacyTemplate)) {
            $updated = $filteredTemplate
        } else {
            $updated = Get-PDYaziFilteredConfig -Content $current -AvailableOpeners $AvailableOpeners
        }
    }

    if ($updated -cne $current) {
        [IO.File]::WriteAllText($ConfigPath, $updated, [Text.UTF8Encoding]::new($false))
        return $true
    }
    return $false
}

function Ensure-PDYaziCopyBashPathBinding {
    param([Parameter(Mandatory)][string] $KeymapPath)
    if (-not (Test-Path -LiteralPath $KeymapPath -PathType Leaf)) {
        throw "The Yazi keymap to update was not found: $KeymapPath"
    }
    $content = [IO.File]::ReadAllText($KeymapPath)
    if ($content.Contains('run = "plugin copy-bash-path"')) { return $false }
    if ($content -match '(?m)^\s*on\s*=\s*\[\s*"c"\s*,\s*"b"\s*\]\s*$') {
        Write-Warning "The Yazi c-b key is already assigned; the Bash-path copy binding was not added to $KeymapPath."
        return $false
    }

    $binding = @'
[[mgr.prepend_keymap]]
on = ["c", "b"]
run = "plugin copy-bash-path"
desc = "Copy Bash path"
'@
    $newline = if ($content.Contains("`r`n")) { "`r`n" } else { "`n" }
    if (-not $content.EndsWith("`n") -and -not $content.EndsWith("`r")) {
        $content += $newline
    }
    $content += $newline + [regex]::Replace($binding, "`r?`n", $newline) + $newline
    [IO.File]::WriteAllText($KeymapPath, $content, [Text.UTF8Encoding]::new($false))
    return $true
}

function Ensure-PDYaziGitPluginConfiguration {
    param([Parameter(Mandatory)][string] $ConfigDirectory)
    $fetchersPath = Join-Path $ConfigDirectory 'yazi.toml'
    $initPath = Join-Path $ConfigDirectory 'init.lua'
    foreach ($path in @($fetchersPath, $initPath)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "The Yazi Git plugin configuration file was not found: $path"
        }
    }

    $fetcherBlock = @'
# BEGIN terminal-setup managed git fetchers
[[plugin.prepend_fetchers]]
url = "*"
run = "git"
group = "git"

[[plugin.prepend_fetchers]]
url = "*/"
run = "git"
group = "git"
# END terminal-setup managed git fetchers
'@
    $content = [IO.File]::ReadAllText($fetchersPath)
    $newline = if ($content.Contains("`r`n")) { "`r`n" } else { "`n" }
    $fetcherBlock = [regex]::Replace($fetcherBlock, "`r?`n", $newline)
    $fetcherPattern = '(?ms)^# BEGIN terminal-setup managed git fetchers\r?\n.*?^# END terminal-setup managed git fetchers\r?\n?'
    $managedFetchers = [regex]::Match($content, $fetcherPattern)
    if ($managedFetchers.Success) {
        $updated = $content.Substring(0, $managedFetchers.Index) + $fetcherBlock + $newline +
            $content.Substring($managedFetchers.Index + $managedFetchers.Length)
    } elseif ($content -notmatch '(?m)^\s*run\s*=\s*["'']git["'']\s*$') {
        if (-not $content.EndsWith("`n") -and -not $content.EndsWith("`r")) { $content += $newline }
        $updated = $content + $newline + $fetcherBlock + $newline
    } else {
        $updated = $content
    }
    $fetchersChanged = $updated -cne $content
    if ($fetchersChanged) {
        [IO.File]::WriteAllText($fetchersPath, $updated, [Text.UTF8Encoding]::new($false))
    }

    $initContent = [IO.File]::ReadAllText($initPath)
    $initBlock = @'
-- BEGIN terminal-setup managed git plugin
require("git"):setup {
  order = 1500,
}
-- END terminal-setup managed git plugin
'@
    $initNewline = if ($initContent.Contains("`r`n")) { "`r`n" } else { "`n" }
    $initBlock = [regex]::Replace($initBlock, "`r?`n", $initNewline)
    $initPattern = '(?ms)^-- BEGIN terminal-setup managed git plugin\r?\n.*?^-- END terminal-setup managed git plugin\r?\n?'
    $managedInit = [regex]::Match($initContent, $initPattern)
    if ($managedInit.Success) {
        $updatedInit = $initContent.Substring(0, $managedInit.Index) + $initBlock + $initNewline +
            $initContent.Substring($managedInit.Index + $managedInit.Length)
    } elseif ($initContent -notmatch 'require\(["'']git["'']\)') {
        if (-not $initContent.EndsWith("`n") -and -not $initContent.EndsWith("`r")) {
            $initContent += $initNewline
        }
        $updatedInit = $initContent + $initNewline + $initBlock + $initNewline
    } else {
        $updatedInit = $initContent
    }
    $initChanged = $updatedInit -cne $initContent
    if ($initChanged) {
        [IO.File]::WriteAllText($initPath, $updatedInit, [Text.UTF8Encoding]::new($false))
    }
    return ($fetchersChanged -or $initChanged)
}

function Ensure-PDYaziGitPlugin {
    param(
        [Parameter(Mandatory)][string] $ConfigDirectory,
        [Parameter(Mandatory)][string] $YaExecutable,
        [Parameter(Mandatory)][string] $CacheDirectory,
        [Parameter(Mandatory)][string] $StateDirectory,
        [switch] $Offline
    )
    $pluginDirectory = Join-Path $ConfigDirectory 'plugins\git.yazi'
    $pluginMain = Join-Path $pluginDirectory 'main.lua'
    if (Test-Path -LiteralPath $pluginMain -PathType Leaf) { return $false }
    if (Test-Path -LiteralPath $pluginDirectory) {
        throw "The Yazi Git plugin directory exists but is incomplete; refusing to overwrite it: $pluginDirectory"
    }
    if ($Offline) {
        throw "The Yazi Git plugin is missing and cannot be installed in offline mode: $pluginMain"
    }
    if (-not (Test-Path -LiteralPath $YaExecutable -PathType Leaf)) {
        throw "The Yazi package manager is missing: $YaExecutable"
    }

    $environmentNames = @('YAZI_CONFIG_HOME', 'YAZI_CACHE_HOME', 'YAZI_STATE_HOME')
    $previousEnvironment = @{}
    foreach ($name in $environmentNames) {
        $previousEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
    }
    $previousLocation = (Get-Location).Path
    try {
        [IO.Directory]::CreateDirectory($CacheDirectory) | Out-Null
        [IO.Directory]::CreateDirectory($StateDirectory) | Out-Null
        $env:YAZI_CONFIG_HOME = $ConfigDirectory
        $env:YAZI_CACHE_HOME = $CacheDirectory
        $env:YAZI_STATE_HOME = $StateDirectory
        Set-Location -LiteralPath $ConfigDirectory
        & $YaExecutable pkg add yazi-rs/plugins:git
        if ($LASTEXITCODE -ne 0) {
            throw "The Yazi Git plugin installation failed with exit code $LASTEXITCODE."
        }
    } finally {
        Set-Location -LiteralPath $previousLocation
        foreach ($name in $environmentNames) {
            [Environment]::SetEnvironmentVariable($name, $previousEnvironment[$name], 'Process')
        }
    }
    if (-not (Test-Path -LiteralPath $pluginMain -PathType Leaf)) {
        throw "The Yazi Git plugin package did not provide its entry point: $pluginMain"
    }
    return $true
}

function Ensure-PDYaziGitSymlinkSupport {
    param(
        [Parameter(Mandatory)][string] $ConfigDirectory,
        [Parameter(Mandatory)][string] $TemporaryDirectory,
        [string[]] $GitExecutables = @()
    )
    $pluginMain = Join-Path $ConfigDirectory 'plugins\git.yazi\main.lua'
    if (-not (Test-Path -LiteralPath $pluginMain -PathType Leaf)) {
        throw "The Yazi Git plugin entry point was not found: $pluginMain"
    }
    if ([IO.File]::ReadAllText($pluginMain).Contains('-- BEGIN terminal-setup symlink-aware Git status')) {
        return $false
    }

    $gitCommand = Get-Command git -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    $gitExecutable = if ($gitCommand) { $gitCommand.Source } else { $null }
    if (-not $gitExecutable) {
        foreach ($candidate in $GitExecutables) {
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                $gitExecutable = $candidate
                break
            }
        }
    }
    if (-not $gitExecutable) {
        Write-Warning 'Skipping the Yazi symlink-status patch because Git is not available during installation.'
        return $false
    }
    $patchFile = Join-Path $PSScriptRoot '..\templates\yazi\patches\git-symlink-status.patch'
    if (-not (Test-Path -LiteralPath $patchFile -PathType Leaf)) {
        throw "The Yazi symlink-status patch is missing: $patchFile"
    }

    [IO.Directory]::CreateDirectory($TemporaryDirectory) | Out-Null
    $workDirectory = Join-Path $TemporaryDirectory ('yazi-git-patch-' + [Guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($workDirectory) | Out-Null
    try {
        Copy-Item -LiteralPath $pluginMain -Destination (Join-Path $workDirectory 'main.lua')
        & $gitExecutable -C $workDirectory init --quiet
        if ($LASTEXITCODE -ne 0) {
            throw "Could not initialize the Yazi patch worktree; git exited with code $LASTEXITCODE."
        }
        & $gitExecutable -C $workDirectory config core.autocrlf false
        if ($LASTEXITCODE -ne 0) {
            throw "Could not configure the Yazi patch worktree; git exited with code $LASTEXITCODE."
        }
        & $gitExecutable -C $workDirectory add -- main.lua
        if ($LASTEXITCODE -ne 0) {
            throw "Could not prepare the Yazi plugin for patching; git exited with code $LASTEXITCODE."
        }
        $applyCheckOutput = @(& $gitExecutable -C $workDirectory apply --check $patchFile 2>&1)
        $applyCheckExitCode = $LASTEXITCODE
        if ($applyCheckExitCode -ne 0) {
            $details = ($applyCheckOutput | ForEach-Object { $_.ToString() }) -join [Environment]::NewLine
            throw "The Yazi symlink-status patch does not match the installed plugin: $pluginMain`n$details"
        }
        & $gitExecutable -C $workDirectory apply $patchFile
        if ($LASTEXITCODE -ne 0) {
            throw "Could not apply the Yazi symlink-status patch; git exited with code $LASTEXITCODE."
        }
        $patchedMain = Join-Path $workDirectory 'main.lua'
        if (-not [IO.File]::ReadAllText($patchedMain).Contains('-- BEGIN terminal-setup symlink-aware Git status')) {
            throw 'The Yazi symlink-status patch did not add its marker.'
        }

        $pluginItem = Get-Item -LiteralPath $pluginMain -Force
        if ($pluginItem.IsReadOnly) {
            Set-ItemProperty -LiteralPath $pluginMain -Name IsReadOnly -Value $false
        }
        try {
            [IO.File]::Copy($patchedMain, $pluginMain, $true)
        } finally {
            if ($pluginItem.IsReadOnly) {
                Set-ItemProperty -LiteralPath $pluginMain -Name IsReadOnly -Value $true
            }
        }
    } finally {
        Remove-Item -LiteralPath $workDirectory -Recurse -Force
    }
    return $true
}

function Ensure-PDYaziWhatchangedPluginConfiguration {
    param([Parameter(Mandatory)][string] $ConfigDirectory)
    $previewersPath = Join-Path $ConfigDirectory 'yazi.toml'
    $initPath = Join-Path $ConfigDirectory 'init.lua'
    $keymapPath = Join-Path $ConfigDirectory 'keymap.toml'
    $pluginMainPath = Join-Path $ConfigDirectory 'plugins\whatchanged.yazi\main.lua'
    foreach ($path in @($previewersPath, $initPath, $keymapPath, $pluginMainPath)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "The Yazi whatchanged plugin dependency was not found: $path"
        }
    }

    $previewerBlock = @'
# BEGIN terminal-setup managed whatchanged previewers
[[plugin.prepend_previewers]]
url = "search://*"
run = "whatchanged"

[[plugin.prepend_previewers]]
url = "search://*/"
run = "whatchanged"
# END terminal-setup managed whatchanged previewers
'@
    $previewerContent = [IO.File]::ReadAllText($previewersPath)
    $previewerNewline = if ($previewerContent.Contains("`r`n")) { "`r`n" } else { "`n" }
    $previewerBlock = [regex]::Replace($previewerBlock, "`r?`n", $previewerNewline)
    $previewerPattern = '(?ms)^# BEGIN terminal-setup managed whatchanged previewers\r?\n.*?^# END terminal-setup managed whatchanged previewers\r?\n?'
    $managedPreviewers = [regex]::Match($previewerContent, $previewerPattern)
    if ($managedPreviewers.Success) {
        $updatedPreviewers = $previewerContent.Substring(0, $managedPreviewers.Index) + $previewerBlock +
            $previewerNewline + $previewerContent.Substring($managedPreviewers.Index + $managedPreviewers.Length)
    } elseif ($previewerContent -notmatch '(?m)^\s*run\s*=\s*["'']whatchanged["'']\s*$') {
        $updatedPreviewers = $previewerBlock + $previewerNewline + $previewerContent
    } else {
        $updatedPreviewers = $previewerContent
    }
    $previewersChanged = $updatedPreviewers -cne $previewerContent
    if ($previewersChanged) {
        [IO.File]::WriteAllText($previewersPath, $updatedPreviewers, [Text.UTF8Encoding]::new($false))
    }

    $initContent = [IO.File]::ReadAllText($initPath)
    $initBlock = @'
-- BEGIN terminal-setup managed whatchanged plugin
require("whatchanged"):setup()
-- END terminal-setup managed whatchanged plugin
'@
    $initNewline = if ($initContent.Contains("`r`n")) { "`r`n" } else { "`n" }
    $initBlock = [regex]::Replace($initBlock, "`r?`n", $initNewline)
    $initPattern = '(?ms)^-- BEGIN terminal-setup managed whatchanged plugin\r?\n.*?^-- END terminal-setup managed whatchanged plugin\r?\n?'
    $managedInit = [regex]::Match($initContent, $initPattern)
    if ($managedInit.Success) {
        $updatedInit = $initContent.Substring(0, $managedInit.Index) + $initBlock +
            $initNewline + $initContent.Substring($managedInit.Index + $managedInit.Length)
    } elseif ($initContent -notmatch 'require\(["'']whatchanged["'']\)\s*:\s*setup') {
        if (-not $initContent.EndsWith("`n") -and -not $initContent.EndsWith("`r")) {
            $initContent += $initNewline
        }
        $updatedInit = $initContent + $initNewline + $initBlock + $initNewline
    } else {
        $updatedInit = $initContent
    }
    $initChanged = $updatedInit -cne $initContent
    if ($initChanged) {
        [IO.File]::WriteAllText($initPath, $updatedInit, [Text.UTF8Encoding]::new($false))
    }

    $keymapContent = [IO.File]::ReadAllText($keymapPath)
    $keymapBlock = @'
# BEGIN terminal-setup managed whatchanged keymaps
[[mgr.prepend_keymap]]
on = [ "<A-g>", "a" ]
run = "plugin whatchanged"
desc = "Toggle git changes"

[[mgr.prepend_keymap]]
on = [ "<A-g>", "r" ]
run = "plugin whatchanged refresh"
desc = "Refresh git changes"

[[mgr.prepend_keymap]]
on = [ "<A-g>", "v" ]
run = "plugin whatchanged preview"
desc = "Toggle diff / file content"

[[mgr.prepend_keymap]]
on = [ "<A-g>", "s" ]
run = "plugin whatchanged staged"
desc = "Show staged changes"

[[mgr.prepend_keymap]]
on = [ "<A-g>", "w" ]
run = "plugin whatchanged unstaged"
desc = "Show unstaged changes"
# END terminal-setup managed whatchanged keymaps
'@
    $keymapNewline = if ($keymapContent.Contains("`r`n")) { "`r`n" } else { "`n" }
    $keymapBlock = [regex]::Replace($keymapBlock, "`r?`n", $keymapNewline)
    $keymapPattern = '(?ms)^# BEGIN terminal-setup managed whatchanged keymaps\r?\n.*?^# END terminal-setup managed whatchanged keymaps\r?\n?'
    $managedKeymaps = [regex]::Match($keymapContent, $keymapPattern)
    if ($managedKeymaps.Success) {
        $updatedKeymap = $keymapContent.Substring(0, $managedKeymaps.Index) + $keymapBlock +
            $keymapNewline + $keymapContent.Substring($managedKeymaps.Index + $managedKeymaps.Length)
    } elseif ($keymapContent -match '(?m)^\s*run\s*=\s*["'']plugin whatchanged(?:\s|["''])') {
        $updatedKeymap = $keymapContent
    } elseif ($keymapContent -match '(?m)^\s*on\s*=\s*(?:\[[^\r\n]*["'']<A-g>["''][^\r\n]*\]|["'']<A-g>["''])') {
        Write-Warning "The Yazi Alt+g key is already assigned; whatchanged bindings were not added to $keymapPath."
        $updatedKeymap = $keymapContent
    } else {
        if ($keymapContent.Length -eq 0) {
            $updatedKeymap = $keymapBlock + $keymapNewline
        } else {
            if (-not $keymapContent.EndsWith("`n") -and -not $keymapContent.EndsWith("`r")) {
                $keymapContent += $keymapNewline
            }
            $updatedKeymap = $keymapContent + $keymapNewline + $keymapBlock + $keymapNewline
        }
    }
    $keymapsChanged = $updatedKeymap -cne $keymapContent
    if ($keymapsChanged) {
        [IO.File]::WriteAllText($keymapPath, $updatedKeymap, [Text.UTF8Encoding]::new($false))
    }
    return ($previewersChanged -or $initChanged -or $keymapsChanged)
}
