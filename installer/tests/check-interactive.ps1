#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
. (Join-Path $repository 'lib\interactive.ps1')

function Assert {
    param([bool] $Condition, [string] $Message)
    if (-not $Condition) { throw $Message }
}

$originalInput = [Console]::In
try {
    [Console]::SetIn([IO.StringReader]::new("read-from-console`n"))
    Assert ((Read-PDConsoleLine '') -ceq 'read-from-console') 'The interactive prompt did not read console input.'
    [Console]::SetIn([IO.StringReader]::new(''))
    $inputFailed = $false
    try { Read-PDConsoleLine '' | Out-Null } catch { $inputFailed = $true }
    Assert $inputFailed 'The interactive prompt silently accepted end-of-input.'
} finally {
    [Console]::SetIn($originalInput)
}

$windowsTools = @(Get-PDInteractiveCatalog -Platform 'windows')
$unixTools = @(Get-PDInteractiveCatalog -Platform 'linux')
Assert (@($windowsTools | Where-Object { $_.Id -eq 'notepadpp' }).Count -eq 1) 'Notepad++ is missing from the Windows menu.'
Assert (@($windowsTools | Where-Object { $_.Id -in @('tmux', 'pwsh') }).Count -eq 0) 'Removed tools remain in the Windows menu.'
Assert (@($unixTools | Where-Object { $_.Id -in @('notepadpp', 'tmux', 'pwsh') }).Count -eq 0) 'Removed or Windows-only tools leaked into the Unix menu.'
Assert (@($unixTools | Where-Object { $_.Id -eq 'yazi' }).Count -eq 1) 'Yazi is missing from the Unix menu.'
Assert (Test-PDInstallPath -Path 'D:\my-tools') 'A valid playground path was rejected.'
Assert (Test-PDInstallPath -Path 'D:\Users\j.doe\my-tools') 'A path containing periods was rejected.'
Assert (-not (Test-PDInstallPath -Path 'D:\my tools')) 'A path containing spaces was accepted.'
Assert (-not (Test-PDInstallPath -Path 'D:\')) 'A drive root was accepted as the playground.'

$powerShellPath = (Get-Process -Id $PID).Path
$previousErrorActionPreference = $ErrorActionPreference
try {
    $ErrorActionPreference = 'Continue'
    foreach ($removedTool in @('tmux', 'pwsh')) {
        $removedToolOutput = & $powerShellPath -NoProfile -ExecutionPolicy Bypass `
            -File (Join-Path $repository 'install.ps1') -DryRun -Tools $removedTool 2>&1
        Assert ($LASTEXITCODE -ne 0 -and
            ($removedToolOutput -join "`n").Contains("Unknown Windows tool selection: $removedTool")) `
            "$removedTool is still accepted as a Windows tool selection."
    }
} finally {
    $ErrorActionPreference = $previousErrorActionPreference
}
$helpOutput = & $powerShellPath -NoProfile -ExecutionPolicy Bypass `
    -File (Join-Path $repository 'install.ps1') -Help 2>&1
Assert ($LASTEXITCODE -eq 0) 'The PowerShell installer help command failed.'
$helpText = $helpOutput -join "`n"
foreach ($required in @('Usage: install.ps1 -Interactive [options]', '-Interactive            Required', '-WithYaziHelpers', '-Help, -h')) {
    Assert ($helpText.Contains($required)) "The PowerShell installer help omitted $required."
}
$previousErrorActionPreference = $ErrorActionPreference
try {
    $ErrorActionPreference = 'Continue'
    $noninteractiveOutput = & $powerShellPath -NoProfile -ExecutionPolicy Bypass `
        -File (Join-Path $repository 'install.ps1') -Tools wezterm 2>&1
    $noninteractiveExitCode = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $previousErrorActionPreference
}
Assert ($noninteractiveExitCode -ne 0 -and
    ($noninteractiveOutput -join "`n").Contains('noninteractive installations are no longer supported')) `
    'The Windows installer accepted a noninteractive installation.'
$previousErrorActionPreference = $ErrorActionPreference
try {
    $ErrorActionPreference = 'Continue'
    $onlyCodexOutput = & $powerShellPath -NoProfile -ExecutionPolicy Bypass `
        -File (Join-Path $repository 'install.ps1') -Interactive -OnlyCodex 2>&1
    $onlyCodexExitCode = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $previousErrorActionPreference
}
Assert ($onlyCodexExitCode -ne 0 -and
    ($onlyCodexOutput -join "`n").Contains('Select Codex from the interactive tool menu')) `
    'The Codex-only shortcut bypassed the interactive tool menu.'
$defaultPreview = & $powerShellPath -NoProfile -ExecutionPolicy Bypass `
    -File (Join-Path $repository 'install.ps1') -DryRun 2>&1
Assert ($LASTEXITCODE -eq 0) 'The installer default-root dry run failed.'
$expectedRoot = Join-Path (Split-Path -Parent $repository) 'output'
Assert (($defaultPreview -join "`n").Contains("Preview only; root: $expectedRoot")) `
    'The Windows install root does not default to the repository output folder.'
$defaultPlan = $defaultPreview -join "`n"
$expectedDefaultTools = @('yazi', 'fzf', 'btop', 'rustifiedgit', 'vscode')
$missingDefaultTools = @($expectedDefaultTools | Where-Object { -not $defaultPlan.Contains($_) })
Assert ($defaultPlan.Contains('Selected tools and dependencies:') -and
    $missingDefaultTools.Count -eq 0) `
    'The Windows default does not select the standalone native tools.'
Assert ($defaultPlan.Contains('Skip MSYS2')) `
    'The Windows default does not explain that its selected tools do not require MSYS2.'
Assert ($defaultPlan.Contains('Skip the large optional MSYS2 Yazi preview/search helper packages.')) `
    'The Windows default does not explain that optional Yazi helpers are skipped.'
$vscodePreview = & $powerShellPath -NoProfile -ExecutionPolicy Bypass `
    -File (Join-Path $repository 'install.ps1') -DryRun -Tools vscode 2>&1
Assert ($LASTEXITCODE -eq 0) 'The VS Code-only dry run failed.'
$vscodePlan = $vscodePreview -join "`n"
Assert ($vscodePlan.Contains('Selected tools and dependencies: vscode') -and
    $vscodePlan.Contains('Skip MSYS2') -and
    $vscodePlan.Contains('PATH, profiles, environment variables, and shell launchers unchanged') -and
    -not $vscodePlan.Contains('Use private MSYS2')) `
    'The VS Code-only install did not skip MSYS2 and shell activation.'
$nativePreview = & $powerShellPath -NoProfile -ExecutionPolicy Bypass `
    -File (Join-Path $repository 'install.ps1') -DryRun -Tools yazi,rustifiedgit,wezterm,fzf,btop,notepadpp 2>&1
Assert ($LASTEXITCODE -eq 0 -and ($nativePreview -join "`n").Contains('Skip MSYS2')) `
    'Native-only tool selections did not skip MSYS2.'
$devPreview = & $powerShellPath -NoProfile -ExecutionPolicy Bypass `
    -File (Join-Path $repository 'install.ps1') -DryRun -RustifiedGitDev 2>&1
Assert ($LASTEXITCODE -eq 0) 'The RustifiedGit development dry run failed.'
Assert (($devPreview -join "`n").Contains('Selected tools and dependencies: git')) `
    'RustifiedGit development did not select Git without selecting runtime tools.'
Assert (($devPreview -join "`n").Contains((Join-Path $expectedRoot 'src\RustifiedGit'))) `
    'RustifiedGit development preview omitted the clone destination.'
$runtimePreview = & $powerShellPath -NoProfile -ExecutionPolicy Bypass `
    -File (Join-Path $repository 'install.ps1') -DryRun -Tools rustifiedgit 2>&1
Assert ($LASTEXITCODE -eq 0) 'The RustifiedGit runtime dry run failed.'
$runtimePlan = $runtimePreview -join "`n"
Assert ($runtimePlan.Contains('rustifiedgit') -and $runtimePlan.Contains('Skip MSYS2') -and
    -not $runtimePlan.Contains('Selected tools and dependencies: rustifiedgit, git')) `
    'The standalone RustifiedGit runtime unexpectedly requires private MSYS2 or managed Git.'
$dtPreview = & $powerShellPath -NoProfile -ExecutionPolicy Bypass `
    -File (Join-Path $repository 'install.ps1') -DryRun -Profile dt-shell `
    -PlaygroundRoot $expectedRoot -DevToolsRoot 'C:\MTC\d_t' 2>&1
Assert ($LASTEXITCODE -eq 0) 'The d_t-shell profile dry run failed.'
$dtPlan = $dtPreview -join "`n"
Assert ($dtPlan.Contains('Selected tools and dependencies: fzf, yazi, rustifiedgit, btop, vscode')) `
    'The d_t-shell profile selected the wrong default tools.'
Assert ($dtPlan.Contains('Reuse d_t MSYS2 read-only')) `
    'The d_t-shell profile did not select read-only MSYS2 reuse.'
$interactivePreview = & $powerShellPath -NoProfile -ExecutionPolicy Bypass `
    -File (Join-Path $repository 'install.ps1') -DryRun -Interactive 2>&1
Assert ($LASTEXITCODE -eq 0 -and
    ($interactivePreview -join "`n").Contains('MSYS2 is only needed for Bash, Git, optional Yazi helpers')) `
    'The interactive preview does not explain which selections require MSYS2.'
$dtOverride = & $powerShellPath -NoProfile -ExecutionPolicy Bypass `
    -File (Join-Path $repository 'install.ps1') -DryRun -Profile dt-shell `
    -Tools yazi,fzf -PlaygroundRoot $expectedRoot -DevToolsRoot 'C:\MTC\d_t' 2>&1
Assert ($LASTEXITCODE -eq 0 -and ($dtOverride -join "`n").Contains('Selected tools and dependencies: fzf, yazi')) `
    'The d_t-shell profile did not allow an explicit tool override.'
$previousErrorActionPreference = $ErrorActionPreference
try {
    $ErrorActionPreference = 'Continue'
    $dtHelpers = & $powerShellPath -NoProfile -ExecutionPolicy Bypass `
        -File (Join-Path $repository 'install.ps1') -DryRun -Profile dt-shell `
        -WithYaziHelpers -PlaygroundRoot $expectedRoot -DevToolsRoot 'C:\MTC\d_t' 2>&1
    $dtHelpersExitCode = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $previousErrorActionPreference
}
Assert ($dtHelpersExitCode -ne 0 -and ($dtHelpers -join "`n").Contains('d_t MSYS2 runtime is read-only')) `
    'The d_t-shell profile accepted a request to modify read-only MSYS2.'
$previousErrorActionPreference = $ErrorActionPreference
try {
    $ErrorActionPreference = 'Continue'
    $downloadOnlyPreview = & $powerShellPath -NoProfile -ExecutionPolicy Bypass `
        -File (Join-Path $repository 'install.ps1') -DryRun -DownloadOnly -Tools rustifiedgit 2>&1
    $downloadOnlyExitCode = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $previousErrorActionPreference
}
Assert ($downloadOnlyExitCode -eq 0 -and
    ($downloadOnlyPreview -join "`n").Contains('Verify an offline bundle')) `
    'The pinned RustifiedGit release was rejected in a locked download-only bundle.'
$previousErrorActionPreference = $ErrorActionPreference
try {
    $ErrorActionPreference = 'Continue'
    $invalidRootPreview = & $powerShellPath -NoProfile -ExecutionPolicy Bypass `
        -File (Join-Path $repository 'install.ps1') -DryRun -PlaygroundRoot 'C:\invalid path' 2>&1
    $invalidRootExitCode = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $previousErrorActionPreference
}
Assert ($invalidRootExitCode -ne 0) 'The installer accepted a playground path containing spaces.'

$ast = [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $repository 'install.ps1'), [ref]$null, [ref]$null)
$installerText = [IO.File]::ReadAllText((Join-Path $repository 'install.ps1'))
$toolMenuIndex = $installerText.IndexOf('Show-PDToolSelectionMenu', [StringComparison]::Ordinal)
$msysMenuIndex = $installerText.IndexOf('Show-PDMSYS2ChoiceMenu', [StringComparison]::Ordinal)
Assert ($toolMenuIndex -ge 0 -and $msysMenuIndex -gt $toolMenuIndex) `
    'The interactive MSYS2 prompt appears before the tool selection.'
Assert ($installerText.Contains('-AllowSkip')) `
    'The interactive MSYS2 prompt does not offer a skip choice.'
$msysMenuAst = [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $repository 'lib\interactive.ps1'), [ref]$null, [ref]$null)
$msysMenuFunction = $msysMenuAst.Find({ param($node)
    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and
        $node.Name -eq 'Show-PDMSYS2ChoiceMenu'
}, $true)
Assert ($msysMenuFunction.Extent.Text.Contains("Id = 'skip'")) `
    'The MSYS2 menu does not include a Skip choice.'
Assert ($msysMenuFunction.Extent.Text.Contains("S { if (`$AllowSkip) { return 'skip' } }")) `
    'The MSYS2 menu does not expose the S-key Skip shortcut.'
Assert ($msysMenuFunction.Extent.Text.Contains("S { if (`$AllowSkip) { return 'skip' } }")) `
    'The MSYS2 menu does not provide the S-key Skip shortcut.'
foreach ($name in @(
    'Test-PDSelected', 'Resolve-PDSelectedTools', 'Test-PDVSCodeOnlySelection',
    'Test-PDNeedsMsys2', 'Remove-PDMSYS2DependentTools', 'Add-PDPrivateMsys2Dependencies'
)) {
    $definition = $ast.Find({ param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    }, $true)
    Set-Item -Path "Function:$name" -Value $definition.Body.GetScriptBlock()
}
$Interactive = $true
$OnlyCodex = $false
$selectedTools = @(Resolve-PDSelectedTools -SelectedTools @('copilot'))
Assert ($selectedTools -contains 'pwsh') 'The Copilot selection did not include its PowerShell launcher dependency.'
$selectedTools = @(Resolve-PDSelectedTools -SelectedTools @('copilot') -RustifiedGitDev)
Assert ($selectedTools -contains 'git' -and $selectedTools -contains 'pwsh') `
    'RustifiedGit development did not include Git in the resolved selection.'
Assert (Test-PDSelected 'copilot') 'The selected Copilot feature was not enabled.'
Assert (Test-PDSelected 'pwsh') 'Copilot did not select its PowerShell 7 dependency.'
Assert (-not (Test-PDSelected 'vscode')) 'An unselected tool was enabled.'
$selectedTools = @(Resolve-PDSelectedTools -SelectedTools @('rustifiedgit'))
Assert ($selectedTools -contains 'rustifiedgit' -and $selectedTools -notcontains 'git') `
    'Standalone RustifiedGit incorrectly selected managed Git.'
$selectedTools = @(Add-PDPrivateMsys2Dependencies -SelectedTools @('rustifiedgit'))
Assert ($selectedTools -contains 'rustifiedgit' -and $selectedTools -contains 'git') `
    'A private MSYS2 install did not include Git for RustifiedGit.'
$selectedTools = @(Add-PDPrivateMsys2Dependencies -SelectedTools @('rustifiedgit') -DtShellProfile)
Assert ($selectedTools -contains 'rustifiedgit' -and $selectedTools -notcontains 'git') `
    'The d_t-shell profile unnecessarily selected a private Git package.'
Assert (-not (Test-PDRequiredTool -Id 'bash')) `
    'Bash is locked on in the interactive menu even when the user does not need MSYS2.'
Assert (Test-PDRequiredTool -Id 'git' -RustifiedGitDev) `
    'Git is not locked on for RustifiedGit development.'
$selectedTools = @('vscode')
Assert (Test-PDSelected 'vscode') 'The selected VS Code feature was not enabled.'
Assert (-not (Test-PDSelected 'pwsh')) 'PowerShell 7 was installed without selection or a dependent feature.'
Assert (Test-PDVSCodeOnlySelection -SelectedTools @('vscode')) `
    'The VS Code-only selection was not recognized.'
Assert (-not (Test-PDVSCodeOnlySelection -SelectedTools @('vscode', 'yazi'))) `
    'A selection with Yazi was incorrectly recognized as VS Code-only.'
Assert (-not (Test-PDVSCodeOnlySelection -SelectedTools @('vscode') -Profile 'dt-shell')) `
    'The d_t profile incorrectly skipped its read-only MSYS2 integration.'
$nativeTools = @(
    'vscode', 'fzf', 'btop', 'copilot', 'pwsh', 'notepadpp', 'codex',
    'yazi', 'rustifiedgit', 'wezterm'
)
Assert (-not (Test-PDNeedsMsys2 -SelectedTools $nativeTools)) `
    'Native Windows tools incorrectly required MSYS2.'
Assert (Test-PDNeedsMsys2 -SelectedTools @('yazi') -WithYaziHelpers) `
    'Yazi helper packages did not require MSYS2.'
Assert (Test-PDNeedsMsys2 -SelectedTools @('bash')) `
    'Bash did not request MSYS2.'
Assert (Test-PDNeedsMsys2 -SelectedTools @('git')) `
    'Managed Git did not request MSYS2.'
Assert (Test-PDNeedsMsys2 -SelectedTools @('vscode') -Profile 'dt-shell') `
    'The d_t profile did not preserve its MSYS2 requirement.'
$skipSelection = Remove-PDMSYS2DependentTools -SelectedTools @(
    'bash', 'git', 'yazi', 'rustifiedgit', 'wezterm', 'vscode', 'fzf'
)
Assert ((($skipSelection.SelectedTools -join ',') -ceq 'yazi,rustifiedgit,wezterm,vscode,fzf') -and
    (($skipSelection.SkippedTools -join ',') -ceq 'bash,git')) `
    'Skipping MSYS2 did not retain standalone tools while omitting only runtime-dependent selections.'

$root = Join-Path ([IO.Path]::GetTempPath()) ('terminal-interactive-' + [Guid]::NewGuid().ToString('N'))
$externalMsys = Join-Path ([IO.Path]::GetTempPath()) ('terminal-external-msys-' + [Guid]::NewGuid().ToString('N'))
try {
    $managedMsys = Join-Path $root 'install\msys2'
    $copilot = Join-Path $root 'install\copilot\v1\copilot.exe'
    $fzf = Join-Path $root 'install\fzf\v0.75.0\fzf.exe'
    $code = Join-Path $root 'bin\vs_code\Code.exe'
    $git = Join-Path $managedMsys 'usr\bin\git.exe'
    $cargo = Join-Path $managedMsys 'ucrt64\bin\cargo.exe'
    $rustc = Join-Path $managedMsys 'ucrt64\bin\rustc.exe'
    $yazi = Join-Path $root 'install\yazi\v26.9.1\yazi.exe'
    $rustifiedGit = Join-Path $root 'install\rustifiedgit\v0.1.3\rustifiedgit.exe'
    $externalFzf = Join-Path $externalMsys 'mingw64\bin\fzf.exe'
    foreach ($path in @($copilot, $git, $cargo, $rustc, $fzf, $code, $yazi, $rustifiedGit, $externalFzf)) {
        [IO.Directory]::CreateDirectory((Split-Path -Parent $path)) | Out-Null
        [IO.File]::WriteAllText($path, 'fixture')
    }
    $status = Get-PDToolStatus -Id 'copilot' -PlaygroundRoot $root -MsysRoot $externalMsys
    Assert $status.Managed 'A tool under the playground was not marked as managed.'
    $status = Get-PDToolStatus -Id 'git' -PlaygroundRoot $root -MsysRoot $managedMsys
    Assert $status.Managed 'A private MSYS2 package was not marked as managed.'
    $status = Get-PDToolStatus -Id 'fzf' -PlaygroundRoot $root -MsysRoot $externalMsys
    Assert $status.Managed 'A prebuilt FZF executable was not marked as managed.'
    $status = Get-PDToolStatus -Id 'yazi' -PlaygroundRoot $root -MsysRoot $externalMsys
    Assert $status.Managed 'A prebuilt Yazi executable was not marked as managed.'
    $status = Get-PDToolStatus -Id 'rustifiedgit' -PlaygroundRoot $root -MsysRoot $externalMsys
    Assert $status.Managed 'A prebuilt RustifiedGit executable was not marked as managed.'
    $status = Get-PDToolStatus -Id 'vscode' -PlaygroundRoot $root -MsysRoot $externalMsys
    Assert $status.Managed 'VS Code under bin\vs_code was not marked as managed.'
} finally {
    if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
    if (Test-Path -LiteralPath $externalMsys) { Remove-Item -LiteralPath $externalMsys -Recurse -Force }
}

Write-Host 'Interactive catalog, selection dependencies and installation status passed.'
