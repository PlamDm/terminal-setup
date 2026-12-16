[CmdletBinding()]
param(
    [string] $WorkspaceDirectory,
    [string] $ProjectRootDirectory,
    [string] $PersonalToolsScriptsDirectory,
    [string] $ParserPath,
    [string[]] $Variants,
    [Alias('Workspaces')]
    [string[]] $WorkspaceNames
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function ConvertTo-PowerShellLiteral {
    param([Parameter(Mandatory)][string] $Value)
    "'" + $Value.Replace("'", "''") + "'"
}

function ConvertTo-MsysPath {
    param([Parameter(Mandatory)][string] $Value)
    $fullPath = [IO.Path]::GetFullPath($Value)
    if ($fullPath -notmatch '^[A-Za-z]:\\') {
        throw "The path cannot be passed to d_t Bash: $Value"
    }
    '/' + $fullPath.Substring(0, 1).ToLowerInvariant() +
        $fullPath.Substring(2).Replace('\', '/')
}

function ConvertTo-BashLiteral {
    param([Parameter(Mandatory)][string] $Value)
    "'" + $Value.Replace("'", "'\''") + "'"
}

function Resolve-Selections {
    param(
        [Parameter(Mandatory)][string] $Prompt,
        [Parameter(Mandatory)][string[]] $AvailableValues,
        [string[]] $RequestedValues
    )

    $hasRequestedValues = $null -ne $RequestedValues -and $RequestedValues.Length -gt 0
    while ($true) {
        if ($hasRequestedValues) {
            $values = $RequestedValues
        } else {
            $selectionText = Read-Host "$Prompt ($($AvailableValues -join ', '); comma-separated, or 'all')"
            if ([string]::IsNullOrWhiteSpace($selectionText)) {
                Write-Warning "Select at least one $Prompt."
                continue
            }
            $values = @($selectionText)
        }

        $tokens = [Collections.Generic.List[string]]::new()
        foreach ($value in $values) {
            foreach ($token in ($value -split '[,;]')) {
                $trimmedToken = $token.Trim()
                if (-not [string]::IsNullOrWhiteSpace($trimmedToken)) {
                    $tokens.Add($trimmedToken)
                }
            }
        }
        if ($tokens.Count -eq 1 -and $tokens[0] -ieq 'all') {
            return $AvailableValues
        }

        $selected = [Collections.Generic.List[string]]::new()
        $invalid = [Collections.Generic.List[string]]::new()
        foreach ($token in $tokens) {
            $match = $null
            foreach ($availableValue in $AvailableValues) {
                if ([string]::Equals($availableValue, $token, [StringComparison]::OrdinalIgnoreCase)) {
                    $match = $availableValue
                    break
                }
            }
            if ($null -eq $match) {
                $invalid.Add($token)
                continue
            }
            if (-not $selected.Contains($match)) {
                $selected.Add($match)
            }
        }

        if ($invalid.Count -gt 0 -or $selected.Count -eq 0) {
            $message = if ($invalid.Count -gt 0) {
                "Invalid $Prompt selection(s): $($invalid -join ', '). Choose from $($AvailableValues -join ', '), or 'all'."
            } else {
                "Select at least one $Prompt."
            }
            if ($hasRequestedValues) {
                throw $message
            }
            Write-Warning $message
            continue
        }

        return $selected.ToArray()
    }
}

function Get-VariantRootCandidates {
    param(
        [Parameter(Mandatory)][string] $RootDirectory,
        [Parameter(Mandatory)][string] $Series
    )

    $rootPattern = "*zc_$Series"
    $versionedRootPattern = "*zc_${Series}_*"
    $projectPattern = "ZC_$($Series.ToUpperInvariant())_C0_*"
    @(
        Get-ChildItem -LiteralPath $RootDirectory -Directory |
            Where-Object {
                if ($_.Name -like $rootPattern -or $_.Name -like $versionedRootPattern) {
                    return $true
                }
                $matchingProject = Get-ChildItem -LiteralPath $_.FullName -Directory |
                    Where-Object { $_.Name -like $projectPattern } |
                    Select-Object -First 1
                $null -ne $matchingProject
            }
    )
}

function Select-VariantRootCandidates {
    param(
        [Parameter(Mandatory)][string] $Series,
        [Parameter(Mandatory)][System.IO.DirectoryInfo[]] $Candidates
    )

    if ($Candidates.Count -eq 1) {
        return $Candidates[0]
    }

    Write-Host "Matching project roots for variant '$Series':"
    $availableNumbers = [Collections.Generic.List[string]]::new()
    for ($index = 0; $index -lt $Candidates.Count; $index++) {
        $number = [string]($index + 1)
        $availableNumbers.Add($number)
        Write-Host "  $number. $($Candidates[$index].Name)"
    }

    $selectedNumbers = Resolve-Selections `
        -Prompt "Root number(s) for variant '$Series'" `
        -AvailableValues $availableNumbers.ToArray()
    foreach ($selectedNumber in $selectedNumbers) {
        $Candidates[[int]$selectedNumber - 1]
    }
}

function Get-MissingVariantRoots {
    param(
        [Parameter(Mandatory)][string] $RootDirectory,
        [Parameter(Mandatory)][string[]] $Series
    )

    foreach ($seriesName in $Series) {
        $variantCandidates = @(Get-VariantRootCandidates -RootDirectory $RootDirectory -Series $seriesName)
        if ($variantCandidates.Count -eq 0) {
            "No project root for variant '$seriesName' under '$RootDirectory' (root name 'zc_$seriesName' or 'zc_${seriesName}_*', or child project 'ZC_$($seriesName.ToUpperInvariant())_C0_*')"
        }
    }
}

if ([string]::IsNullOrWhiteSpace($WorkspaceDirectory)) {
    if (-not [string]::IsNullOrWhiteSpace($env:PT_WORKSPACE_DIRECTORY)) {
        $WorkspaceDirectory = $env:PT_WORKSPACE_DIRECTORY
    } else {
        $WorkspaceDirectory = $PSScriptRoot
        $ancestor = Get-Item -LiteralPath $PSScriptRoot
        while ($ancestor) {
            $candidate = Join-Path $ancestor.FullName 'vs_code_workspaces'
            if (Test-Path -LiteralPath $candidate -PathType Container) {
                $WorkspaceDirectory = $candidate
                break
            }
            $ancestor = $ancestor.Parent
        }
    }
}
$WorkspaceDirectory = [IO.Path]::GetFullPath($WorkspaceDirectory)
$availableVariants = @('p', 'r', 'f', 'd')
$selectedVariants = @(Resolve-Selections -Prompt 'Variants' -AvailableValues $availableVariants -RequestedValues $Variants)
if ([string]::IsNullOrWhiteSpace($ProjectRootDirectory) -and
    -not [string]::IsNullOrWhiteSpace($env:PT_PROJECT_ROOT_DIRECTORY)) {
    $ProjectRootDirectory = $env:PT_PROJECT_ROOT_DIRECTORY
}
$defaultProjectRootDirectory = Split-Path -Parent $WorkspaceDirectory
$selectedVariantPatterns = @(
    foreach ($series in $selectedVariants) {
        "root names 'zc_$series' or 'zc_${series}_*', or roots containing 'ZC_$($series.ToUpperInvariant())_C0_*' projects"
    }
)
if ([string]::IsNullOrWhiteSpace($ProjectRootDirectory)) {
    $rootPrompt = "Parent directory containing $($selectedVariantPatterns -join ', ') [$defaultProjectRootDirectory]"
    while ($true) {
        $enteredRoot = Read-Host $rootPrompt
        $candidateRoot = if ([string]::IsNullOrWhiteSpace($enteredRoot)) {
            $defaultProjectRootDirectory
        } else {
            $enteredRoot
        }
        if (-not (Test-Path -LiteralPath $candidateRoot -PathType Container)) {
            Write-Warning "Directory not found: $candidateRoot"
            continue
        }
        $candidateRoot = [IO.Path]::GetFullPath($candidateRoot)
        $missingRoots = @(Get-MissingVariantRoots -RootDirectory $candidateRoot -Series $selectedVariants)
        if ($missingRoots.Count -gt 0) {
            Write-Warning "Selected variant directories are missing: $($missingRoots -join ', ')"
            continue
        }
        $ProjectRootDirectory = $candidateRoot
        break
    }
} else {
    $ProjectRootDirectory = [IO.Path]::GetFullPath($ProjectRootDirectory)
    if (-not (Test-Path -LiteralPath $ProjectRootDirectory -PathType Container)) {
        throw "Project root directory is missing: $ProjectRootDirectory"
    }
    $missingRoots = @(Get-MissingVariantRoots -RootDirectory $ProjectRootDirectory -Series $selectedVariants)
    if ($missingRoots.Count -gt 0) {
        throw "Selected variant directories are missing: $($missingRoots -join ', ')"
    }
}
$selectedVariantRoots = [Collections.Generic.List[object]]::new()
foreach ($series in $selectedVariants) {
    $variantCandidates = @(Get-VariantRootCandidates -RootDirectory $ProjectRootDirectory -Series $series)
    if ($variantCandidates.Count -eq 0) {
        throw "No directory matching '*zc_$series*' under '$ProjectRootDirectory'."
    }
    $selectedCandidates = @(
        Select-VariantRootCandidates -Series $series -Candidates $variantCandidates
    )
    foreach ($candidate in $selectedCandidates) {
        $addRootNameSuffix = $variantCandidates.Count -gt 1 -or
            -not [string]::Equals($candidate.Name, "zc_$series", [StringComparison]::OrdinalIgnoreCase)
        $selectedVariantRoots.Add([pscustomobject]@{
            Series = $series
            Directory = $candidate
            AddRootNameSuffix = $addRootNameSuffix
            IsUnifiedRoot = [string]::Equals(
                $candidate.Name,
                'ZC_Unified',
                [StringComparison]::OrdinalIgnoreCase
            )
        })
    }
}
if ([string]::IsNullOrWhiteSpace($PersonalToolsScriptsDirectory)) {
    if (-not [string]::IsNullOrWhiteSpace($env:PT_PERSONAL_TOOLS_SCRIPTS_DIRECTORY)) {
        $PersonalToolsScriptsDirectory = $env:PT_PERSONAL_TOOLS_SCRIPTS_DIRECTORY
    } else {
        $scriptCandidates = @((Split-Path -Parent $PSScriptRoot))
        $terminalSetupRoot = Join-Path $ProjectRootDirectory 'playground\cloned\terminal-setup'
        $scriptCandidates += @(
            (Join-Path $terminalSetupRoot 'output\scripts'),
            (Join-Path $terminalSetupRoot 'personal-tools\scripts')
        )
        $PersonalToolsScriptsDirectory = $scriptCandidates |
            Where-Object {
                (Test-Path -LiteralPath (Join-Path $_ 'pt') -PathType Leaf) -and
                    (Test-Path -LiteralPath (Join-Path $_ 'pt.commands.tsv') -PathType Leaf)
            } |
            Select-Object -First 1
        if ([string]::IsNullOrWhiteSpace($PersonalToolsScriptsDirectory)) {
            $PersonalToolsScriptsDirectory = $scriptCandidates[0]
        }
    }
}
$PersonalToolsScriptsDirectory = [IO.Path]::GetFullPath($PersonalToolsScriptsDirectory)
$bundledParserPath = Join-Path (Join-Path $PersonalToolsScriptsDirectory 'compdb') 'pt_ghs_compdb.py'
if ([string]::IsNullOrWhiteSpace($ParserPath)) {
    if (-not [string]::IsNullOrWhiteSpace($env:PT_PARSER_PATH)) {
        $ParserPath = $env:PT_PARSER_PATH
    } else {
        $ParserPath = $bundledParserPath
    }
}
$ParserPath = [IO.Path]::GetFullPath($ParserPath)
if (-not (Test-Path -LiteralPath $ParserPath -PathType Leaf)) {
    if (Test-Path -LiteralPath $bundledParserPath -PathType Leaf) {
        Write-Warning "Configured GHS compile database parser is missing; using bundled parser: $bundledParserPath"
        $ParserPath = [IO.Path]::GetFullPath($bundledParserPath)
    } else {
        throw "The GHS compile database parser is missing: $ParserPath"
    }
}
$initScriptPath = Join-Path (Join-Path $PersonalToolsScriptsDirectory 'init') 'pt_init.cmd'
$resetScriptPath = Join-Path (Join-Path $PersonalToolsScriptsDirectory 'reset') 'pt_reset.sh'
$hasRepoInit = Test-Path -LiteralPath $initScriptPath -PathType Leaf
$hasRepoReset = Test-Path -LiteralPath $resetScriptPath -PathType Leaf
$ptCommandCatalogPath = Join-Path $PersonalToolsScriptsDirectory 'pt.commands.tsv'
$hasPtDispatcher = (Test-Path -LiteralPath (Join-Path $PersonalToolsScriptsDirectory 'pt') -PathType Leaf) -and
    (Test-Path -LiteralPath $ptCommandCatalogPath -PathType Leaf)
$ptCommandOptions = @()
if ($hasPtDispatcher) {
    foreach ($line in Get-Content -LiteralPath $ptCommandCatalogPath) {
        $fields = $line -split "`t", 4
        if ($fields.Count -ne 4 -or
            [string]::IsNullOrWhiteSpace($fields[0]) -or
            $fields[0].StartsWith('#')) {
            continue
        }
        $commandId = $fields[0].Trim()
        $commandRunner = $fields[2].Trim()
        $commandTarget = $fields[3].Trim()
        if ($commandRunner -ne 'builtin' -and
            -not (Test-Path -LiteralPath (Join-Path $PersonalToolsScriptsDirectory $commandTarget) -PathType Leaf)) {
            continue
        }
        if ($ptCommandOptions -notcontains $commandId) {
            $ptCommandOptions += $commandId
        }
    }
    if ($ptCommandOptions.Count -eq 0) {
        throw "No runnable Personal Tools commands were found in $ptCommandCatalogPath."
    }
} else {
    if ($hasRepoInit) { $ptCommandOptions += 'repo-init' }
    if ($hasRepoReset) { $ptCommandOptions += 'repo-reset' }
    $ptCommandOptions += @('ghs-cc', 'clangd-cc', 'full-cc')
}
$ptCommandInput = [ordered]@{
    id = 'ptCommand'
    type = 'pickString'
    description = 'Personal Tools command'
    options = $ptCommandOptions
}
if ($ptCommandOptions -contains 'pt_init_common') {
    $ptCommandInput.default = 'pt_init_common'
} elseif ($ptCommandOptions -contains 'pt_init') {
    $ptCommandInput.default = 'pt_init'
} elseif ($hasRepoInit) {
    $ptCommandInput.default = 'repo-init'
}
$resetScriptMsysPath = '/' + $resetScriptPath.Substring(0, 1).ToLowerInvariant() + $resetScriptPath.Substring(2).Replace('\', '/')
$initScriptPathLiteral = ConvertTo-PowerShellLiteral $initScriptPath
$resetScriptMsysPathLiteral = ConvertTo-PowerShellLiteral $resetScriptMsysPath
$commonFolders = @('Shared', 'Dependencies', 'Build', 'Scripts', 'Testing', 'bazel-out')
$definitions = @(
    @{
        ProjectSuffix = 'Appl'
        WorkspaceSuffix = 'appl'
        RelatedProjects = @('Hsm')
        Folders = @('{prefix}Appl', 'SIP_Appl', '{prefix}Hsm')
    },
    @{
        ProjectSuffix = 'Bm'
        WorkspaceSuffix = 'bm'
        RelatedProjects = @()
        Folders = @('{prefix}Bm')
    },
    @{
        ProjectSuffix = 'Fbl'
        WorkspaceSuffix = 'fbl'
        RelatedProjects = @()
        Folders = @('{prefix}Fbl', 'SIP_Fbl')
    },
    @{
        ProjectSuffix = 'Fbl_Upd'
        WorkspaceSuffix = 'fbl_upd'
        RelatedProjects = @('Fbl', 'Bm', 'Hsm')
        Folders = @('{prefix}Fbl_Upd', '{prefix}Fbl', '{prefix}Bm', '{prefix}Hsm', 'SIP_Fbl')
    },
    @{
        ProjectSuffix = 'Hsm'
        WorkspaceSuffix = 'hsm'
        RelatedProjects = @()
        Folders = @('{prefix}Hsm', 'SIP_Hsm')
    },
    @{
        ProjectSuffix = 'Hsm_Upd'
        WorkspaceSuffix = 'hsm_upd'
        RelatedProjects = @('Hsm')
        Folders = @('{prefix}Hsm_Upd', '{prefix}Hsm', 'SIP_Hsm')
    }
)
$availableWorkspaceNames = @($definitions | ForEach-Object { $_.WorkspaceSuffix })
$selectedWorkspaceNames = @(
    Resolve-Selections `
        -Prompt 'Workspaces to create for each selected variant' `
        -AvailableValues $availableWorkspaceNames `
        -RequestedValues $WorkspaceNames
)
$selectedDefinitions = @(
    foreach ($definition in $definitions) {
        if ($selectedWorkspaceNames -contains $definition.WorkspaceSuffix) {
            $definition
        }
    }
)
$projectSearchFolderAliases = @{
    Appl = @('Appl', 'APPL_hex', 'Astree_Appl_Stubs', 'RL_78_Appl')
    Bm = @('Bm')
    Fbl = @('Fbl', 'FBL_hex', 'RL_78_Fbl')
    Fbl_Upd = @('Fbl_Upd', 'fbl_upd', 'FindFblUpdaterGenPayload')
    Hsm = @('Hsm', 'HSM_hex', 'HSMEnDecryptionKey', 'HSMSignatureKeyPair')
    Hsm_Upd = @('HsmUpd', 'Hsm_Upd', 'hsm_upd')
}
# Keep GenData searchable for configuration tracing, but ignore caches, DaVinci LOBS, and Bazel workspaces.
$workspaceExcludePatterns = @(
    '**/.cache',
    '**/.cache/**',
    '**/*Cache',
    '**/*Cache/**',
    '**/lobs',
    '**/lobs/**',
    '**/bazel_wsp',
    '**/bazel_wsp/**'
)

$workspaces = [Collections.Generic.List[object]]::new()
foreach ($variantRootSelection in $selectedVariantRoots) {
    $series = $variantRootSelection.Series
    $projectRoot = $variantRootSelection.Directory.FullName
    $prefix = "ZC_$($series.ToUpperInvariant())_C0_"
    $variantWorkspaceDirectory = Join-Path $WorkspaceDirectory "zc_$series"
    $workspaceRootSuffix = if ($variantRootSelection.AddRootNameSuffix) {
        "_$($variantRootSelection.Directory.Name)"
    } else {
        ''
    }
    $databaseRootDirectory = Join-Path (Join-Path $WorkspaceDirectory 'compile_commands') $series
    if ($variantRootSelection.AddRootNameSuffix) {
        $databaseRootDirectory = Join-Path $databaseRootDirectory $variantRootSelection.Directory.Name
    }
    $workspaceDirectoryForUri = [IO.Path]::GetFullPath($variantWorkspaceDirectory).TrimEnd('\') + '\'
    $workspaceDirectoryUri = [Uri]$workspaceDirectoryForUri
    $projectRootUri = [Uri][IO.Path]::GetFullPath($projectRoot)
    $relativeProjectRoot = [Uri]::UnescapeDataString(
        $workspaceDirectoryUri.MakeRelativeUri($projectRootUri).ToString()
    ).Replace('/', '\')

    foreach ($definition in $selectedDefinitions) {
        $project = $prefix + $definition.ProjectSuffix
        $relativeFolders = @(
            foreach ($folder in $definition.Folders) {
                $folder.Replace('{prefix}', $prefix)
            }
        ) + $commonFolders
        $seenFolders = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $folders = [Collections.Generic.List[object]]::new()
        foreach ($relativeFolder in $relativeFolders) {
            if (-not $seenFolders.Add($relativeFolder)) { continue }
            $folderPath = Join-Path $projectRoot $relativeFolder
            if (-not (Test-Path -LiteralPath $folderPath -PathType Container)) {
                if ($commonFolders -contains $relativeFolder -and
                    ($variantRootSelection.IsUnifiedRoot -or $relativeFolder -eq 'bazel-out')) {
                    continue
                }
                throw "Workspace dependency is missing: $folderPath"
            }
            $folderName = if ($relativeFolder -eq $project) {
                $relativeFolder
            } elseif ($relativeFolder.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                "$relativeFolder dependency"
            } else {
                $relativeFolder
            }
            $folders.Add([ordered]@{
                name = $folderName
                path = Join-Path $relativeProjectRoot $relativeFolder
            })
        }

        $workspaceSuffix = $definition.WorkspaceSuffix.Replace('{prefix}', $prefix)
        $workspaceName = "${series}_$workspaceSuffix$workspaceRootSuffix"
        $databaseStore = Join-Path $databaseRootDirectory $project
        $compileCommands = Join-Path $databaseStore 'compile_commands_clangd.json'
        $clangdDirectory = Join-Path $databaseStore 'clangd'
        [IO.Directory]::CreateDirectory($clangdDirectory) | Out-Null
        $clangdDirectoryUri = [Uri][IO.Path]::GetFullPath($clangdDirectory)
        $relativeClangdDirectory = [Uri]::UnescapeDataString(
            $workspaceDirectoryUri.MakeRelativeUri($clangdDirectoryUri).ToString()
        ).TrimEnd('/').Replace('/', '\')
        $folders.Add([ordered]@{
            name = 'clangd compile_commands'
            path = $relativeClangdDirectory
        })
        $seriesRoot = [IO.Path]::GetFullPath($projectRoot)
        $zcTaskOptions = [ordered]@{
            cwd = $seriesRoot
            shell = [ordered]@{
                executable = '${env:DEVTOOLS_INSTALL_DIR}\bin\MSYS2Portable\App\msys64\usr\bin\bash.exe'
                args = @('-li', '-c')
            }
            env = [ordered]@{
                HOME = '${env:DEVTOOLS_INSTALL_DIR}\${env:USERNAME}'
                devtoolsbindir = '${env:DEVTOOLS_INSTALL_DIR}\bin\'
                devtoolscache = '${env:DEVTOOLS_INSTALL_DIR}\.cache\'
                cmd_launcherdir = '${env:DEVTOOLS_INSTALL_DIR}\bin\cmd_launcher'
                DEVTOOLS_CONSOLE_DIRECTORY_TO_OPEN = $seriesRoot
            }
        }
        $refreshScriptPath = Join-Path $WorkspaceDirectory 'refresh-clangd-databases.ps1'
        $ghsCcCommandLiteral = ConvertTo-PowerShellLiteral (
            "zc bazel $($definition.ProjectSuffix.ToLowerInvariant()) refresh-cc-json"
        )
        $refreshScriptPathLiteral = ConvertTo-PowerShellLiteral $refreshScriptPath
        $seriesLiteral = ConvertTo-PowerShellLiteral $series
        $projectSuffixLiteral = ConvertTo-PowerShellLiteral $definition.ProjectSuffix
        $projectRootDirectoryLiteral = ConvertTo-PowerShellLiteral $ProjectRootDirectory
        $variantRootDirectoryLiteral = ConvertTo-PowerShellLiteral $projectRoot
        $seriesRootLiteral = ConvertTo-PowerShellLiteral $seriesRoot
        $parserPathLiteral = ConvertTo-PowerShellLiteral $ParserPath
        $personalToolsDispatchCommand = @"
`$ErrorActionPreference = 'Stop'
`$selectedCommand = '`${input:ptCommand}'
switch (`$selectedCommand) {
    'repo-init' {
        & cmd.exe /d /c $initScriptPathLiteral
    }
    'repo-reset' {
        & bash $resetScriptMsysPathLiteral --keep-ignored
    }
    'ghs-cc' {
        if ([string]::IsNullOrWhiteSpace(`$env:DEVTOOLS_INSTALL_DIR)) {
            throw 'DEVTOOLS_INSTALL_DIR is required for ghs-cc.'
        }
        `$env:HOME = Join-Path `$env:DEVTOOLS_INSTALL_DIR `$env:USERNAME
        `$env:devtoolsbindir = "`$env:DEVTOOLS_INSTALL_DIR\bin\"
        `$env:devtoolscache = "`$env:DEVTOOLS_INSTALL_DIR\.cache\"
        `$env:cmd_launcherdir = Join-Path `$env:DEVTOOLS_INSTALL_DIR 'bin\cmd_launcher'
        `$env:DEVTOOLS_CONSOLE_DIRECTORY_TO_OPEN = $seriesRootLiteral
        `$bashPath = Join-Path `$env:DEVTOOLS_INSTALL_DIR 'bin\MSYS2Portable\App\msys64\usr\bin\bash.exe'
        & `$bashPath -li -c $ghsCcCommandLiteral
        if (`$LASTEXITCODE -ne 0) { exit `$LASTEXITCODE }
    }
    'clangd-cc' {
        if ([string]::IsNullOrWhiteSpace(`$env:DEVTOOLS_INSTALL_DIR)) {
            throw 'DEVTOOLS_INSTALL_DIR is required for clangd-cc.'
        }
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $refreshScriptPathLiteral -RequireExisting -Series $seriesLiteral -Projects $projectSuffixLiteral -ProjectRootDirectory $projectRootDirectoryLiteral -VariantRootDirectory $variantRootDirectoryLiteral -ParserPath $parserPathLiteral
        if (`$LASTEXITCODE -ne 0) { exit `$LASTEXITCODE }
    }
    'full-cc' {
        if ([string]::IsNullOrWhiteSpace(`$env:DEVTOOLS_INSTALL_DIR)) {
            throw 'DEVTOOLS_INSTALL_DIR is required for full-cc.'
        }
        `$env:HOME = Join-Path `$env:DEVTOOLS_INSTALL_DIR `$env:USERNAME
        `$env:devtoolsbindir = "`$env:DEVTOOLS_INSTALL_DIR\bin\"
        `$env:devtoolscache = "`$env:DEVTOOLS_INSTALL_DIR\.cache\"
        `$env:cmd_launcherdir = Join-Path `$env:DEVTOOLS_INSTALL_DIR 'bin\cmd_launcher'
        `$env:DEVTOOLS_CONSOLE_DIRECTORY_TO_OPEN = $seriesRootLiteral
        `$bashPath = Join-Path `$env:DEVTOOLS_INSTALL_DIR 'bin\MSYS2Portable\App\msys64\usr\bin\bash.exe'
        & `$bashPath -li -c $ghsCcCommandLiteral
        if (`$LASTEXITCODE -ne 0) { exit `$LASTEXITCODE }
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $refreshScriptPathLiteral -RequireExisting -Series $seriesLiteral -Projects $projectSuffixLiteral -ProjectRootDirectory $projectRootDirectoryLiteral -VariantRootDirectory $variantRootDirectoryLiteral -ParserPath $parserPathLiteral
        if (`$LASTEXITCODE -ne 0) { exit `$LASTEXITCODE }
    }
    default { throw 'Unknown personal tools command.' }
}
if (`$LASTEXITCODE -ne 0) { exit `$LASTEXITCODE }
"@
        $personalToolsTaskOptions = [ordered]@{
            cwd = $seriesRoot
        }
        if ($hasPtDispatcher) {
            $personalToolsTaskOptions['shell'] = $zcTaskOptions.shell
            $personalToolsTaskOptions['env'] = [ordered]@{}
            foreach ($environmentName in $zcTaskOptions.env.Keys) {
                $personalToolsTaskOptions['env'][$environmentName] = $zcTaskOptions.env[$environmentName]
            }
            $personalToolsTaskOptions['env']['PT_SERIES'] = $series
            $personalToolsTaskOptions['env']['PT_PROJECT_SUFFIX'] = $definition.ProjectSuffix
            $personalToolsTaskOptions['env']['PT_PROJECT_ROOT_DIRECTORY'] = $ProjectRootDirectory
            $personalToolsTaskOptions['env']['PT_VARIANT_ROOT_DIRECTORY'] = $projectRoot
            $personalToolsTaskOptions['env']['PT_WORKSPACE_DIRECTORY'] = $WorkspaceDirectory
            $personalToolsTaskOptions['env']['PT_PERSONAL_TOOLS_SCRIPTS_DIRECTORY'] = $PersonalToolsScriptsDirectory
            $personalToolsTaskOptions['env']['PT_PARSER_PATH'] = $ParserPath
            $scriptsDirectoryLiteral = ConvertTo-BashLiteral (ConvertTo-MsysPath $PersonalToolsScriptsDirectory)
            $personalToolsTaskCommand = 'export PATH=' + $scriptsDirectoryLiteral +
                ':$PATH; pt ''${input:ptCommand}'''
            $personalToolsTask = [ordered]@{
                label = 'pt'
                type = 'shell'
                command = $personalToolsTaskCommand
                options = $personalToolsTaskOptions
                detail = 'Select a Personal Tools script or workspace command.'
                problemMatcher = @()
                presentation = [ordered]@{
                    reveal = 'always'
                    panel = 'dedicated'
                    focus = $true
                }
            }
        } else {
            $personalToolsTask = [ordered]@{
                label = 'pt'
                type = 'process'
                command = 'powershell.exe'
                args = @(
                    '-NoLogo',
                    '-NoProfile',
                    '-ExecutionPolicy',
                    'Bypass',
                    '-Command',
                    $personalToolsDispatchCommand
                )
                options = $personalToolsTaskOptions
                detail = 'Select a Personal Tools command.'
                problemMatcher = @()
                presentation = [ordered]@{
                    reveal = 'always'
                    panel = 'dedicated'
                    focus = $true
                }
            }
        }
        $filesExclude = [ordered]@{
            '**/external' = $true
            '**/external/**' = $true
        }
        $searchExclude = [ordered]@{
            '**/external' = $true
            '**/external/**' = $true
        }
        $watcherExclude = [ordered]@{
            '**/external/**' = $true
        }
        foreach ($excludePattern in $workspaceExcludePatterns) {
            $filesExclude[$excludePattern] = $true
            $searchExclude[$excludePattern] = $true
            $watcherExclude[$excludePattern] = $true
        }
        foreach ($otherSeries in @('p', 'r', 'f', 'd')) {
            if ($otherSeries -eq $series) { continue }
            $seriesPattern = "**/ZC_$($otherSeries.ToUpperInvariant())_C0_*"
            $filesExclude[$seriesPattern] = $true
            $searchExclude[$seriesPattern] = $true
            $watcherExclude[$seriesPattern] = $true
        }
        $allowedProjects = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $allowedProjects.Add($definition.ProjectSuffix) | Out-Null
        foreach ($relatedProject in $definition.RelatedProjects) {
            $allowedProjects.Add($relatedProject) | Out-Null
        }
        foreach ($otherDefinition in $definitions) {
            if ($allowedProjects.Contains($otherDefinition.ProjectSuffix)) { continue }
            foreach ($folderAlias in $projectSearchFolderAliases[$otherDefinition.ProjectSuffix]) {
                $folderPattern = "**/$folderAlias"
                $filesExclude[$folderPattern] = $true
                $filesExclude["$folderPattern/**"] = $true
                $searchExclude[$folderPattern] = $true
                $searchExclude["$folderPattern/**"] = $true
                $watcherExclude[$folderPattern] = $true
                $watcherExclude["$folderPattern/**"] = $true
            }
            $otherProjectFolder = $prefix + $otherDefinition.ProjectSuffix
            $otherProjectPattern = "**/$otherProjectFolder"
            $filesExclude[$otherProjectPattern] = $true
            $filesExclude["$otherProjectPattern/**"] = $true
            $searchExclude[$otherProjectPattern] = $true
            $searchExclude["$otherProjectPattern/**"] = $true
            $watcherExclude[$otherProjectPattern] = $true
            $watcherExclude["$otherProjectPattern/**"] = $true
        }
        $settings = [ordered]@{
            'C_Cpp.default.compileCommands' = $compileCommands
            'C_Cpp.intelliSenseEngine' = 'disabled'
            'clangd.arguments' = @(
                '--background-index',
                "--compile-commands-dir=$clangdDirectory"
            )
            'files.exclude' = $filesExclude
            'files.watcherExclude' = $watcherExclude
            'search.exclude' = $searchExclude
        }
        $workspace = [ordered]@{
            folders = $folders.ToArray()
            settings = $settings
            extensions = [ordered]@{
                recommendations = @('llvm-vs-code-extensions.vscode-clangd')
            }
            tasks = [ordered]@{
                version = '2.0.0'
                tasks = @(
                    [ordered]@{
                        label = 'ZC Bazel'
                        type = 'shell'
                        command = 'zc bazel ${input:bazelTarget} ${input:bazelAction}'
                        options = $zcTaskOptions
                        group = [ordered]@{
                            kind = 'build'
                            isDefault = $true
                        }
                        detail = 'Build, generate, clean, or refresh Bazel targets.'
                        problemMatcher = @()
                        presentation = [ordered]@{
                            reveal = 'always'
                            panel = 'shared'
                            clear = $true
                        }
                    },
                    [ordered]@{
                        label = 'ZC CMake'
                        type = 'shell'
                        command = 'zc cmake ${input:cmakeTarget} ${input:cmakeAction}'
                        options = $zcTaskOptions
                        group = 'build'
                        detail = 'Legacy CMake build task.'
                        problemMatcher = @()
                        presentation = [ordered]@{
                            reveal = 'always'
                            panel = 'shared'
                            clear = $true
                        }
                    },
                    $personalToolsTask
                )
                inputs = @(
                    [ordered]@{
                        id = 'bazelTarget'
                        type = 'pickString'
                        description = 'Bazel target'
                        options = @('all', 'appl', 'bm', 'flashdrv', 'fbl', 'fbl_upd', 'hsm', 'hsm_upd')
                        default = $definition.ProjectSuffix.ToLowerInvariant()
                    },
                    [ordered]@{
                        id = 'bazelAction'
                        type = 'pickString'
                        description = 'Bazel action'
                        options = @('generate-full', 'generate-inc', 'build', 'build-all', 'clean', 'gazelle', 'refresh-cc-json')
                        default = 'build'
                    },
                    [ordered]@{
                        id = 'cmakeTarget'
                        type = 'pickString'
                        description = 'CMake target'
                        options = @('all', 'appl', 'appl_vtt', 'bm', 'clb', 'elc', 'fbl', 'fbl_upd', 'flashdrv', 'hsm', 'hsm_upd', 'stndby', 'aamb')
                        default = $definition.ProjectSuffix.ToLowerInvariant()
                    },
                    [ordered]@{
                        id = 'cmakeAction'
                        type = 'pickString'
                        description = 'CMake action'
                        options = @('build', 'preset', 'generate', 'extract', 'vinci', 'clean', 'purge', 'flash', 'all')
                        default = 'build'
                    },
                    $ptCommandInput
                )
            }
        }
        $workspaces.Add([pscustomobject]@{
            Path = Join-Path $variantWorkspaceDirectory "$workspaceName.code-workspace"
            Content = $workspace
        })
    }
}

[IO.Directory]::CreateDirectory($WorkspaceDirectory) | Out-Null
foreach ($workspace in $workspaces) {
    [IO.Directory]::CreateDirectory((Split-Path -Parent $workspace.Path)) | Out-Null
    $json = $workspace.Content | ConvertTo-Json -Depth 10
    [IO.File]::WriteAllText(
        $workspace.Path,
        $json + [Environment]::NewLine,
        [Text.UTF8Encoding]::new($false)
    )
}
$legacyWorkspaceNames = foreach ($series in $selectedVariants) {
    foreach ($definition in $selectedDefinitions) {
        "zc_${series}_$($definition.WorkspaceSuffix).code-workspace"
    }
}
foreach ($legacyWorkspaceName in $legacyWorkspaceNames) {
    $legacyWorkspacePath = Join-Path $WorkspaceDirectory $legacyWorkspaceName
    if (Test-Path -LiteralPath $legacyWorkspacePath -PathType Leaf) {
        Remove-Item -LiteralPath $legacyWorkspacePath -Force
    }
}
Write-Host "Generated $($workspaces.Count) workspaces under $WorkspaceDirectory."
