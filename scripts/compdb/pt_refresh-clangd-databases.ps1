[CmdletBinding()]
param(
    [ValidateSet(
        'p',
        'r',
        'f',
        'd'
    )]
    [string[]] $Series = @('p', 'r', 'f', 'd'),
    [ValidateSet(
        'Appl',
        'Bm',
        'Fbl',
        'Fbl_Upd',
        'Hsm',
        'Hsm_Upd'
    )]
    [string[]] $Projects = @('Appl', 'Bm', 'Fbl', 'Fbl_Upd', 'Hsm', 'Hsm_Upd'),
    # Accept the previous task argument while open VS Code windows reload.
    [switch] $ConvertExistingOnly,
    [switch] $RequireExisting,
    [string] $WorkspaceDirectory,
    [string] $ProjectRootDirectory,
    [string] $VariantRootDirectory,
    [string] $ClangPath,
    [string] $ParserPath
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not $PSBoundParameters.ContainsKey('Series') -and
    -not [string]::IsNullOrWhiteSpace($env:PT_SERIES)) {
    if ($env:PT_SERIES -notin @('p', 'r', 'f', 'd')) {
        throw "Invalid workspace variant in PT_SERIES: $env:PT_SERIES"
    }
    $Series = @($env:PT_SERIES)
}
if (-not $PSBoundParameters.ContainsKey('Projects') -and
    -not [string]::IsNullOrWhiteSpace($env:PT_PROJECT_SUFFIX)) {
    if ($env:PT_PROJECT_SUFFIX -notin @('Appl', 'Bm', 'Fbl', 'Fbl_Upd', 'Hsm', 'Hsm_Upd')) {
        throw "Invalid workspace project in PT_PROJECT_SUFFIX: $env:PT_PROJECT_SUFFIX"
    }
    $Projects = @($env:PT_PROJECT_SUFFIX)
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
if ([string]::IsNullOrWhiteSpace($ProjectRootDirectory)) {
    if (-not [string]::IsNullOrWhiteSpace($env:PT_PROJECT_ROOT_DIRECTORY)) {
        $ProjectRootDirectory = $env:PT_PROJECT_ROOT_DIRECTORY
    } else {
        $ProjectRootDirectory = Split-Path -Parent $WorkspaceDirectory
    }
}
$ProjectRootDirectory = [IO.Path]::GetFullPath($ProjectRootDirectory)
$bundledParserPath = Join-Path $PSScriptRoot 'pt_ghs_compdb.py'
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
    for ($index = 0; $index -lt $Candidates.Count; $index++) {
        Write-Host "  $($index + 1). $($Candidates[$index].Name)"
    }

    while ($true) {
        $selectionText = Read-Host "Root number(s) for variant '$Series' (comma-separated, or 'all')"
        if ([string]::IsNullOrWhiteSpace($selectionText)) {
            Write-Warning 'Select at least one project root.'
            continue
        }
        if ($selectionText.Trim() -ieq 'all') {
            return $Candidates
        }

        $selectedIndices = [Collections.Generic.List[int]]::new()
        $invalidTokens = [Collections.Generic.List[string]]::new()
        foreach ($token in ($selectionText -split '[,;]')) {
            $number = 0
            $trimmedToken = $token.Trim()
            if (-not [int]::TryParse($trimmedToken, [ref]$number) -or
                $number -lt 1 -or $number -gt $Candidates.Count) {
                $invalidTokens.Add($trimmedToken)
                continue
            }
            if (-not $selectedIndices.Contains($number)) {
                $selectedIndices.Add($number)
            }
        }
        if ($invalidTokens.Count -gt 0 -or $selectedIndices.Count -eq 0) {
            if ($invalidTokens.Count -gt 0) {
                Write-Warning "Invalid project root selection(s): $($invalidTokens -join ', '). Choose from 1 to $($Candidates.Count), or 'all'."
            } else {
                Write-Warning 'Select at least one project root.'
            }
            continue
        }

        foreach ($number in $selectedIndices) {
            $Candidates[$number - 1]
        }
        return
    }
}

$python = Get-Command python.exe -ErrorAction Stop
if ([string]::IsNullOrWhiteSpace($ClangPath)) {
    $clangCommand = Get-Command clang.exe -ErrorAction SilentlyContinue
    if ($clangCommand) {
        $ClangPath = $clangCommand.Source
    } elseif ($env:DEVTOOLS_INSTALL_DIR) {
        $managedClang = Join-Path $env:DEVTOOLS_INSTALL_DIR 'bin\MSYS2Portable\App\msys64\mingw64\bin\clang.exe'
        if (Test-Path -LiteralPath $managedClang -PathType Leaf) {
            $ClangPath = $managedClang
        }
    }
}
if ([string]::IsNullOrWhiteSpace($ClangPath) -or
    -not (Test-Path -LiteralPath $ClangPath -PathType Leaf)) {
    throw 'Clang driver was not found. Put clang.exe on PATH or set DEVTOOLS_INSTALL_DIR.'
}
$ClangPath = [IO.Path]::GetFullPath($ClangPath)

if ([string]::IsNullOrWhiteSpace($VariantRootDirectory) -and
    -not [string]::IsNullOrWhiteSpace($env:PT_VARIANT_ROOT_DIRECTORY)) {
    $VariantRootDirectory = $env:PT_VARIANT_ROOT_DIRECTORY
}
if (-not [string]::IsNullOrWhiteSpace($VariantRootDirectory) -and @($Series).Count -ne 1) {
    throw '-VariantRootDirectory can only be used with a single -Series value.'
}
$variantRootSelections = [Collections.Generic.List[object]]::new()
foreach ($seriesId in $Series) {
    $variantCandidates = @(Get-VariantRootCandidates -RootDirectory $ProjectRootDirectory -Series $seriesId)
    if ($variantCandidates.Count -eq 0) {
        throw "No directory matching '*zc_$seriesId*' under '$ProjectRootDirectory'."
    }

    if ([string]::IsNullOrWhiteSpace($VariantRootDirectory)) {
        $selectedCandidates = @(Select-VariantRootCandidates -Series $seriesId -Candidates $variantCandidates)
    } else {
        $variantRootPath = [IO.Path]::GetFullPath($VariantRootDirectory)
        $selectedCandidates = @(
            $variantCandidates | Where-Object {
                [string]::Equals(
                    [IO.Path]::GetFullPath($_.FullName),
                    $variantRootPath,
                    [StringComparison]::OrdinalIgnoreCase
                )
            }
        )
        if ($selectedCandidates.Count -ne 1) {
            throw "Variant root is not a matching child directory for series '$seriesId': $VariantRootDirectory"
        }
    }

    foreach ($candidate in $selectedCandidates) {
        $addRootNameSuffix = $variantCandidates.Count -gt 1 -or
            -not [string]::Equals($candidate.Name, "zc_$seriesId", [StringComparison]::OrdinalIgnoreCase)
        $variantRootSelections.Add([pscustomobject]@{
            Series = $seriesId
            Directory = $candidate
            AddRootNameSuffix = $addRootNameSuffix
        })
    }
}

$savedPythonHome = [Environment]::GetEnvironmentVariable('PYTHONHOME', 'Process')
$savedPythonPath = [Environment]::GetEnvironmentVariable('PYTHONPATH', 'Process')
foreach ($variantRootSelection in $variantRootSelections) {
    $seriesId = $variantRootSelection.Series
    $ProjectRoot = [IO.Path]::GetFullPath($variantRootSelection.Directory.FullName)
    $databaseRootDirectory = Join-Path (Join-Path $WorkspaceDirectory 'compile_commands') $seriesId
    if ($variantRootSelection.AddRootNameSuffix) {
        $databaseRootDirectory = Join-Path $databaseRootDirectory $variantRootSelection.Directory.Name
    }
    foreach ($projectSuffix in $Projects) {
        $project = "ZC_$($seriesId.ToUpperInvariant())_C0_$projectSuffix"
        $projectDirectory = Join-Path $ProjectRoot $project
        $database = Join-Path $projectDirectory 'compile_commands.json'
        if (-not (Test-Path -LiteralPath $projectDirectory -PathType Container)) {
            throw "Project directory is missing: $projectDirectory"
        }

        if (-not (Test-Path -LiteralPath $database -PathType Leaf)) {
            if ($RequireExisting) {
                throw "Raw GHS database is missing for $project. Run its separate ZC compile-command task first: $database"
            }
            Write-Warning "Skipping $project; no compile_commands.json exists yet."
            continue
        }
        $databaseStore = Join-Path $databaseRootDirectory $project
        $convertedDatabase = Join-Path $databaseStore 'compile_commands_clangd.json'
        $clangdDirectory = Join-Path $databaseStore 'clangd'
        Write-Host "[clangd] Converting $project"
        try {
            [Environment]::SetEnvironmentVariable('PYTHONHOME', $null, 'Process')
            [Environment]::SetEnvironmentVariable('PYTHONPATH', $null, 'Process')
            & $python.Source $ParserPath $database --compiler $ClangPath `
                --output $convertedDatabase --clangd-directory $clangdDirectory
        } finally {
            [Environment]::SetEnvironmentVariable('PYTHONHOME', $savedPythonHome, 'Process')
            [Environment]::SetEnvironmentVariable('PYTHONPATH', $savedPythonPath, 'Process')
        }
        if ($LASTEXITCODE -ne 0) {
            throw "GHS compile database conversion failed for $project (exit code $LASTEXITCODE)."
        }
    }
}
