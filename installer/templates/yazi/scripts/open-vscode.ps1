#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]] $Paths
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$personalToolsRoot = $env:PD_PLAYGROUND_ROOT
if ([string]::IsNullOrWhiteSpace($personalToolsRoot)) {
    throw 'The managed personal-tools root is missing from this Yazi launcher.'
}
$managedCode = Join-Path $personalToolsRoot 'bin\vs_code\Code.exe'
if (Test-Path -LiteralPath $managedCode -PathType Leaf) {
    $executable = $managedCode
} else {
    $codeCommand = Get-Command -Name 'code' -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($codeCommand) {
        $executable = $codeCommand.Source
    } else {
        $codePaths = [Collections.Generic.List[string]]::new()
        $localApplicationData = [Environment]::GetFolderPath('LocalApplicationData')
        if (-not [string]::IsNullOrWhiteSpace($localApplicationData)) {
            $codePaths.Add((Join-Path $localApplicationData 'Programs\Microsoft VS Code\Code.exe'))
        }
        foreach ($directory in @(
            [Environment]::GetEnvironmentVariable('ProgramFiles'),
            [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
        ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) {
            $codePaths.Add((Join-Path $directory 'Microsoft VS Code\Code.exe'))
        }
        $executable = $codePaths |
            Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
            Select-Object -First 1
        if (-not $executable) {
            throw 'VS Code is not available in the managed installation, on PATH, or in a standard install location.'
        }
    }
}
if ($Paths.Count -eq 0) {
    throw 'Yazi did not pass a file or folder to the VS Code opener.'
}

& $executable @Paths
if ($LASTEXITCODE -ne 0) {
    throw "VS Code failed with exit code $LASTEXITCODE."
}
