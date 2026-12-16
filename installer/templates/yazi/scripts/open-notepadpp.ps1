#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0, ValueFromRemainingArguments = $true)]
    [ValidateNotNullOrEmpty()]
    [string[]] $Paths
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$maximumDirectPathLength = 250
$personalToolsRoot = $env:PD_PLAYGROUND_ROOT
if ([string]::IsNullOrWhiteSpace($personalToolsRoot)) {
    throw 'The managed personal-tools root is missing from this Yazi launcher.'
}
$personalToolsRoot = [IO.Path]::GetFullPath($personalToolsRoot)
$notepadLauncher = Join-Path $personalToolsRoot 'bin\notepad++\notepad++.cmd'
if (-not (Test-Path -LiteralPath $notepadLauncher -PathType Leaf)) {
    $externalNotepad = $null
    foreach ($commandName in @('notepad++.exe', 'notepad++', 'notepad++.cmd')) {
        $externalCommand = Get-Command -Name $commandName -CommandType Application `
            -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($externalCommand) {
            $externalNotepad = $externalCommand.Source
            break
        }
    }
    if (-not $externalNotepad) {
        foreach ($directory in @(
            [Environment]::GetEnvironmentVariable('ProgramFiles'),
            [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
        ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) {
            $candidate = Join-Path $directory 'Notepad++\notepad++.exe'
            if (Test-Path -LiteralPath $candidate -PathType Leaf) {
                $externalNotepad = $candidate
                break
            }
        }
    }
    if (-not $externalNotepad) {
        throw "The managed or installed Notepad++ executable could not be found: $notepadLauncher"
    }

    $externalPaths = [Collections.Generic.List[string]]::new()
    foreach ($selectedPath in $Paths) {
        $path = [string]$selectedPath
        if (-not [IO.Path]::IsPathRooted($path)) {
            $path = [IO.Path]::GetFullPath($path)
        }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "The selected path is not a file: $path"
        }
        $externalPaths.Add($path)
    }
    if ($externalPaths.Count -eq 0) {
        throw 'Yazi did not pass any selected files to the Notepad++ opener.'
    }
    & $externalNotepad @externalPaths
    if ($LASTEXITCODE -ne 0) {
        throw "Notepad++ exited with code $LASTEXITCODE."
    }
    return
}
$launcherText = [IO.File]::ReadAllText($notepadLauncher)
$launcherPattern = '(?m)^"(?<exe>%PD_ROOT%\\install\\notepad\+\+\\[^"]+\\notepad\+\+\.exe)"\s+-multiInst\s+-settingsDir="%PD_ROOT%\\config\\notepad\+\+"'
$launcherMatch = [regex]::Match($launcherText, $launcherPattern)
if (-not $launcherMatch.Success) {
    throw "Could not resolve the managed Notepad++ executable from $notepadLauncher"
}
$notepadExecutable = $launcherMatch.Groups['exe'].Value.Replace('%PD_ROOT%', $personalToolsRoot)
if (-not (Test-Path -LiteralPath $notepadExecutable -PathType Leaf)) {
    throw "The managed Notepad++ executable was not found: $notepadExecutable"
}
$settingsDirectory = Join-Path $personalToolsRoot 'config\notepad++'
if (-not (Test-Path -LiteralPath $settingsDirectory -PathType Container)) {
    throw "The managed Notepad++ settings directory was not found: $settingsDirectory"
}
$temporaryDirectory = $env:TEMP
if ([string]::IsNullOrWhiteSpace($temporaryDirectory)) {
    throw 'The Windows temporary directory is missing.'
}
$temporaryDirectory = [IO.Path]::GetFullPath($temporaryDirectory)
[IO.Directory]::CreateDirectory($temporaryDirectory) | Out-Null

$resolvedPaths = [Collections.Generic.List[string]]::new()
$junctions = [Collections.Generic.List[string]]::new()
$junctionsByParent = @{}
$usesJunction = $false

try {
    foreach ($selectedPath in $Paths) {
        $path = [string]$selectedPath
        if ($path.StartsWith('\\?\UNC\', [StringComparison]::OrdinalIgnoreCase)) {
            $path = '\\' + $path.Substring(8)
        } elseif ($path.StartsWith('\\?\', [StringComparison]::OrdinalIgnoreCase)) {
            $path = $path.Substring(4)
        }
        if (-not [IO.Path]::IsPathRooted($path)) {
            $path = [IO.Path]::GetFullPath($path)
        }

        if ($path.Length -le $maximumDirectPathLength) {
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
                throw "The selected path is not a file: $path"
            }
            $resolvedPaths.Add($path)
            continue
        }

        $separatorIndex = $path.LastIndexOf('\')
        if ($separatorIndex -lt 1 -or $separatorIndex -eq ($path.Length - 1)) {
            throw "Could not split the selected long path into a directory and file name: $path"
        }
        $parent = $path.Substring(0, $separatorIndex)
        if ($separatorIndex -eq 2 -and $path[1] -eq ':') {
            $parent = $path.Substring(0, 3)
        }
        $fileName = $path.Substring($separatorIndex + 1)
        $parentKey = $parent.TrimEnd([char[]]'\/')
        if (-not $junctionsByParent.ContainsKey($parentKey)) {
            $junctionName = 'npp-' + [Guid]::NewGuid().ToString('N').Substring(0, 12)
            $junctionPath = Join-Path $temporaryDirectory $junctionName
            if ($junctionPath.Length -ge $maximumDirectPathLength) {
                throw 'The temporary directory path is too long to create a safe Notepad++ alias.'
            }
            New-Item -ItemType Junction -Path $junctionPath -Target $parent -ErrorAction Stop | Out-Null
            $junctions.Add($junctionPath)
            $junctionsByParent[$parentKey] = $junctionPath
        }

        $aliasPath = Join-Path $junctionsByParent[$parentKey] $fileName
        if ($aliasPath.Length -gt $maximumDirectPathLength) {
            throw "The selected path is still too long after shortening its directory. Shorten the file name: $path"
        }
        if (-not (Test-Path -LiteralPath $aliasPath -PathType Leaf)) {
            throw "The selected file could not be resolved through a temporary short path: $path"
        }
        $usesJunction = $true
        $resolvedPaths.Add($aliasPath)
    }

    if ($resolvedPaths.Count -eq 0) {
        throw 'Yazi did not pass any selected files to the Notepad++ opener.'
    }

    $arguments = [Collections.Generic.List[string]]::new()
    $arguments.Add('-multiInst')
    $arguments.Add('-settingsDir=' + $settingsDirectory)
    if ($usesJunction) {
        $arguments.Add('-nosession')
    }
    foreach ($path in $resolvedPaths) {
        $arguments.Add($path)
    }

    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $notepadExecutable
    $startInfo.UseShellExecute = $false
    $startInfo.Arguments = ($arguments | ForEach-Object { '"' + $_ + '"' }) -join ' '
    $process = [Diagnostics.Process]::Start($startInfo)
    if ($null -eq $process) {
        throw 'Could not start the managed Notepad++ executable.'
    }
    $process.WaitForExit()
    if ($process.ExitCode -ne 0) {
        throw "Notepad++ exited with code $($process.ExitCode)."
    }
} catch {
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show(
        $_.Exception.Message,
        'Notepad++',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error
    ) | Out-Null
    throw
} finally {
    foreach ($junctionPath in $junctions) {
        $removeInfo = [Diagnostics.ProcessStartInfo]::new()
        $removeInfo.FileName = $env:ComSpec
        $removeInfo.UseShellExecute = $false
        $removeInfo.Arguments = '/d /c rmdir "' + $junctionPath + '"'
        $removeProcess = [Diagnostics.Process]::Start($removeInfo)
        if ($null -eq $removeProcess) {
            throw "Could not remove the temporary Notepad++ path alias: $junctionPath"
        }
        $removeProcess.WaitForExit()
        if ($removeProcess.ExitCode -ne 0) {
            throw "Could not remove the temporary Notepad++ path alias: $junctionPath"
        }
    }
}
