#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
. (Join-Path $repository 'lib\packages.ps1')
$base = Join-Path ([IO.Path]::GetTempPath()) ('package-manager-' + [Guid]::NewGuid().ToString('N'))
$PlaygroundRoot = Join-Path $base 'original'
$installRoot = Join-Path $PlaygroundRoot 'install'
$cacheDirectory = Join-Path $PlaygroundRoot 'cache'
$configDirectory = Join-Path $PlaygroundRoot 'config'
$binDirectory = Join-Path $PlaygroundRoot 'bin'
$msysRoot = Join-Path $installRoot 'msys2'
$launcherMsysRoot = $msysRoot
$Profile = ''
$DevToolsRoot = $null
$PackageDirectory = Join-Path $base 'bundle'
$Offline = $true
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$envNames = @('TEMP', 'TMP', 'HOME', 'XDG_CONFIG_HOME', 'GIT_CONFIG_GLOBAL', 'PD_PWSH_EXE', 'PD_DEVTOOLS_ROOT', 'PD_DEVTOOLS_HOME', 'PD_GHS_COMPDB_ROOT', 'PATH')
$saved = @{}
foreach ($name in $envNames) { $saved[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
function Assert([bool] $Condition, [string] $Message) { if (-not $Condition) { throw $Message } }
function Assert-Failure([scriptblock] $Action, [string] $Message) {
    $failed = $false
    try { & $Action } catch { $failed = $true }
    Assert $failed $Message
}
$yaziPackage = Get-PDPackage 'yazi'
$fzfPackage = Get-PDPackage 'fzf'
$rustifiedGitPackage = Get-PDPackage 'rustifiedgit'
$vscodePackage = Get-PDPackage 'vscode'
$taskExplorerPackage = Get-PDPackage 'vscode-taskexplorer'
$clangdPackage = Get-PDPackage 'vscode-clangd'
Assert ($yaziPackage.Version -ceq 'v26.9.1' -and $yaziPackage.Archive -ceq 'zip' -and
    $yaziPackage.Executable -ceq 'yazi.exe') 'The pinned prebuilt Yazi package is incorrect.'
Assert ($fzfPackage.Version -ceq 'v0.75.0' -and $fzfPackage.Archive -ceq 'zip' -and
    $fzfPackage.Executable -ceq 'fzf.exe') 'The pinned prebuilt fzf package is incorrect.'
Assert ($rustifiedGitPackage.Version -ceq 'v0.1.3' -and $rustifiedGitPackage.Archive -ceq 'raw' -and
    $rustifiedGitPackage.Executable -ceq 'rustifiedgit.exe') 'The pinned prebuilt RustifiedGit package is incorrect.'
Assert ($vscodePackage.Version -ceq '1.146.0' -and $vscodePackage.Executable -ceq 'Code.exe') `
    'The pinned VS Code application package is incorrect.'
Assert ($taskExplorerPackage.Version -ceq '3.2.1' -and $taskExplorerPackage.Archive -ceq 'vsix' -and
    $taskExplorerPackage.Executable -ceq 'spmeesseman.vscode-taskexplorer') `
    'The pinned Task Explorer extension package is incorrect.'
Assert ($clangdPackage.Version -ceq '0.6.0' -and $clangdPackage.Archive -ceq 'vsix' -and
    $clangdPackage.Executable -ceq 'llvm-vs-code-extensions.vscode-clangd') `
    'The pinned clangd extension package is incorrect.'
function Invoke-WebRequest { throw 'Offline tests must not make network requests.' }
try {
    foreach ($directory in @($cacheDirectory, $PackageDirectory, $binDirectory, (Join-Path $PlaygroundRoot 'tmp'), (Join-Path $PlaygroundRoot 'state'))) {
        [IO.Directory]::CreateDirectory($directory) | Out-Null
    }
    $env:TEMP = Join-Path $PlaygroundRoot 'tmp'; $env:TMP = $env:TEMP
    $env:PATH = Join-Path $env:SystemRoot 'System32'
    $yaziConfigDirectory = Join-Path $configDirectory 'yazi'
    [IO.Directory]::CreateDirectory($yaziConfigDirectory) | Out-Null
    [IO.File]::WriteAllText((Join-Path $yaziConfigDirectory 'yazi.toml'), '')
    Copy-Item -LiteralPath (Join-Path $repository 'set-yazi-config-home.cmd') `
        -Destination (Join-Path $PlaygroundRoot 'set-yazi-config-home.cmd')
    $fixture = Join-Path $base 'fixture.exe'
    Add-Type -OutputAssembly $fixture -OutputType ConsoleApplication -TypeDefinition @'
using System;
public class PackageFixture {
    public static void Main() {
        Console.WriteLine("config=" + Environment.GetEnvironmentVariable("XDG_CONFIG_HOME"));
        Console.WriteLine("home=" + Environment.GetEnvironmentVariable("HOME"));
        Console.WriteLine("gitConfig=" + Environment.GetEnvironmentVariable("GIT_CONFIG_GLOBAL"));
        Console.WriteLine("path=" + Environment.GetEnvironmentVariable("PATH"));
    }
}
'@
    $zip = Join-Path $base 'fixture.zip'
    Compress-Archive -LiteralPath $fixture -DestinationPath $zip
    $sha = (Get-FileHash -LiteralPath $zip).Hash.ToLowerInvariant()
    $url = 'https://example.invalid/fixture.zip'
    $bundleFile = Join-Path $PackageDirectory ($sha + '-fixture.zip')
    Copy-Item -LiteralPath $zip -Destination $bundleFile
    Save-PDLockedFiles @([pscustomobject]@{Url=$url; Sha256=$sha})
    $cached = Save-PDLockedFile $url $sha
    Assert ((Get-FileHash -LiteralPath $cached).Hash -ieq $sha) 'Local bundle was not verified.'
    [IO.File]::WriteAllText($cached, 'corrupt cache')
    Assert-Failure { Save-PDLockedFile $url $sha } 'Corrupt cache was silently reused.'
    Remove-Item -LiteralPath $cached
    [IO.File]::WriteAllText($bundleFile, 'corrupt bundle')
    Assert-Failure { Save-PDLockedFile $url $sha } 'Corrupt offline bundle was accepted.'
    Remove-Item -LiteralPath $bundleFile
    Assert-Failure { Save-PDLockedFile $url $sha } 'Missing offline archive succeeded.'
    Copy-Item -LiteralPath $zip -Destination $bundleFile
    $script:fixturePackage = [pscustomobject]@{ Id='fixture'; Version='1'; Sha256=$sha; Url=$url; Archive='zip' }
    function Get-PDPackage { param([string] $Id); return $script:fixturePackage }
    $target = Install-PDArchive fixture fixture fixture.exe
    Assert ((Test-Path -LiteralPath $target)) 'Verified archive did not install.'
    Assert ((Install-PDArchive fixture fixture fixture.exe) -ceq $target) 'Repeat install changed the active executable.'
    $directDestination = Join-Path $PlaygroundRoot 'bin\vs_code'
    $directTarget = Install-PDArchive fixture fixture fixture.exe -DestinationDirectory $directDestination
    Assert ($directTarget -ceq (Join-Path $directDestination 'fixture.exe')) `
        'The verified portable package did not install into its explicit managed directory.'
    Assert ((Install-PDArchive fixture fixture fixture.exe -DestinationDirectory $directDestination) -ceq $directTarget) `
        'Repeat direct-directory install changed the executable.'
    Assert-Failure {
        Install-PDArchive fixture fixture fixture.exe -DestinationDirectory (Join-Path $base 'outside-root')
    } 'A direct package destination outside the managed root was accepted.'
    $rawSource = Join-Path $base 'fixture-raw.exe'
    [IO.File]::WriteAllText($rawSource, 'direct executable')
    $rawSha = (Get-FileHash -LiteralPath $rawSource).Hash.ToLowerInvariant()
    $rawUrl = 'https://example.invalid/fixture-raw.exe'
    $rawBundle = Join-Path $PackageDirectory ($rawSha + '-fixture-raw.exe')
    Copy-Item -LiteralPath $rawSource -Destination $rawBundle
    $script:fixturePackage = [pscustomobject]@{
        Id = 'fixture'; Version = 'raw-1'; Sha256 = $rawSha; Url = $rawUrl
        Archive = 'raw'; Executable = 'fixture-raw.exe'; Repository = 'fixture'
    }
    $rawTarget = Install-PDArchive fixture fixture-raw fixture-raw.exe
    Assert ((Get-FileHash -LiteralPath $rawTarget).Hash -ieq $rawSha) 'A locked raw executable was not verified and installed.'
    Assert ((Install-PDArchive fixture fixture-raw fixture-raw.exe) -ceq $rawTarget) `
        'Repeat raw executable install changed the active path.'
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $repository 'install.ps1'), [ref]$null, [ref]$null)
    $findDefinition = $ast.Find({ param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Find-InstalledTool'
    }, $true)
    Set-Item Function:Find-InstalledTool $findDefinition.Body.GetScriptBlock()
    $definition = $ast.Find({ param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Write-WindowsLaunchers'
    }, $true)
    Set-Item Function:Write-WindowsLaunchers $definition.Body.GetScriptBlock()
    $groupDefinition = $ast.Find({ param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-PDCommandGroup'
    }, $true)
    Set-Item Function:Get-PDCommandGroup $groupDefinition.Body.GetScriptBlock()
    $pathEntriesDefinition = $ast.Find({ param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-PDManagedPathEntries'
    }, $true)
    Set-Item Function:Get-PDManagedPathEntries $pathEntriesDefinition.Body.GetScriptBlock()
    $selectedDefinition = $ast.Find({ param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Test-PDSelected'
    }, $true)
    Set-Item Function:Test-PDSelected $selectedDefinition.Body.GetScriptBlock()
    $msysDefinition = $ast.Find({ param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Test-Msys2Installation'
    }, $true)
    Set-Item Function:Test-Msys2Installation $msysDefinition.Body.GetScriptBlock()
    $Interactive = $false
    $OnlyCodex = $false
    $selectedTools = @('yazi', 'fzf', 'rustifiedgit', 'git')
    $runtimeMsysPackages = @(Get-PDMsys2Packages)
    Assert (@($runtimeMsysPackages | Where-Object { $_.Feature -eq 'yazi' }).Count -eq 0) `
        'The default Windows Yazi selection includes optional MSYS2 helper packages.'
    Assert (@($runtimeMsysPackages | Where-Object { $_.Feature -eq 'git' }).Count -gt 0) `
        'The portable Windows tools lost their locked Git runtime dependency.'
    Assert (@($runtimeMsysPackages | Where-Object { $_.Feature -in @('fzf', 'rustifiedgit') }).Count -eq 0) `
        'Prebuilt fzf or RustifiedGit still selects MSYS2 packages.'
    Assert (@($runtimeMsysPackages | Where-Object {
        $_.Name -in @(
            'mingw-w64-ucrt-x86_64-rust',
            'mingw-w64-ucrt-x86_64-gcc',
            'mingw-w64-ucrt-x86_64-cmake',
            'mingw-w64-ucrt-x86_64-pkgconf',
            'mingw-w64-ucrt-x86_64-binutils',
            'mingw-w64-ucrt-x86_64-headers'
        )
    }).Count -eq 0) 'The portable Windows runtime still includes compiler packages.'
    $yaziHelperPackages = @(Get-PDMsys2Packages -WithYaziHelpers)
    Assert (@($yaziHelperPackages | Where-Object { $_.Feature -eq 'yazi' }).Count -gt 0) `
        'The opt-in Yazi helper package closure is missing.'
    Assert (@($yaziHelperPackages | Where-Object {
        $_.Name -in @(
            'mingw-w64-ucrt-x86_64-rust',
            'mingw-w64-ucrt-x86_64-gcc',
            'mingw-w64-ucrt-x86_64-cmake',
            'mingw-w64-ucrt-x86_64-pkgconf',
            'mingw-w64-ucrt-x86_64-binutils',
            'mingw-w64-ucrt-x86_64-headers'
        )
    }).Count -eq 0) 'The optional Yazi helper selection includes a compiler toolchain.'
    $devMsysPackages = @(Get-PDMsys2Packages -IncludeRustifiedGitDev)
    Assert (@($devMsysPackages | Where-Object { $_.Feature -eq 'rustifiedgit' }).Count -gt 0) `
        'RustifiedGit development lost its locked MSYS2 build prerequisites.'
    if ([IO.Path]::PathSeparator -eq ';') {
        foreach ($group in @('code', 'vs_code')) {
            [IO.Directory]::CreateDirectory((Join-Path $binDirectory $group)) | Out-Null
        }
        $managedPaths = @(Get-PDManagedPathEntries)
        Assert (-not ($managedPaths -match '\\bin\\(code|vs_code)$')) `
            'VS Code folders were included in the managed PATH.'
        $env:PD_GHS_COMPDB_ROOT = $null
        $managedPaths = @(Get-PDManagedPathEntries)
        Assert (-not ($managedPaths -match 'ghs-compdb')) 'The installer added an unconfigured external tool path.'
        $ghsCompdbRoot = Join-Path $base 'ghs-compdb'
        [IO.Directory]::CreateDirectory($ghsCompdbRoot) | Out-Null
        $env:PD_GHS_COMPDB_ROOT = $ghsCompdbRoot
        $managedPaths = @(Get-PDManagedPathEntries)
        Assert ($managedPaths -contains $ghsCompdbRoot) 'The configured external tool path was omitted.'
        $env:PD_GHS_COMPDB_ROOT = Join-Path $base 'missing-ghs-compdb'
        Assert-Failure { Get-PDManagedPathEntries } 'A missing external tool path was accepted.'
        $env:PD_GHS_COMPDB_ROOT = $null
    }
    $script:launcherGroups = @{}
    foreach ($line in [IO.File]::ReadAllLines((Join-Path $repository 'lib\bin-layout.tsv'))) {
        if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith('#')) { continue }
        $parts = $line.Split([char]9, 2)
        $script:launcherGroups[$parts[0]] = $parts[1]
    }
    $devtoolsRoot = Join-Path $base 'd_t'
    $devtoolsHome = Join-Path $devtoolsRoot 'pdamyan'
    $devtoolsGitBin = Join-Path $devtoolsRoot 'bin\PortableGit\cmd'
    $programFiles = Join-Path $base 'program-files'
    $programFilesX86 = Join-Path $base 'program-files-x86'
    $yaziExternalApps = @(
        [pscustomobject]@{ Name = 'BCompare.exe'; Path = (Join-Path $devtoolsRoot 'bin\BC4\BCompare.exe') },
        [pscustomobject]@{ Name = 'HexView.exe'; Path = (Join-Path $devtoolsRoot 'bin\zc_odx_creator\HexView\Application\hexview.exe') },
        [pscustomobject]@{ Name = 'ARXML Visualizer.exe'; Path = (Join-Path $devtoolsRoot 'bin\ArxmlVisualiser\bin\ARXML Visualizer.exe') },
        [pscustomobject]@{ Name = 'Wireshark.exe'; Path = (Join-Path $programFiles 'Wireshark\Wireshark.exe') },
        [pscustomobject]@{ Name = 'HxD.exe'; Path = (Join-Path $programFiles 'HxD\HxD.exe') },
        [pscustomobject]@{ Name = 'JFlash.exe'; Path = (Join-Path $programFiles 'SEGGER\JLink_V966\JFlash.exe') },
        [pscustomobject]@{ Name = 'RFPV3.exe'; Path = (Join-Path $programFilesX86 'Renesas Electronics\Programming Tools\Renesas Flash Programmer V3.17\RFPV3.exe') }
    )
    foreach ($app in $yaziExternalApps) {
        [IO.Directory]::CreateDirectory((Split-Path -Parent $app.Path)) | Out-Null
        [IO.File]::WriteAllText($app.Path, 'fixture')
    }
    [IO.Directory]::CreateDirectory($devtoolsHome) | Out-Null
    $devtoolsGitConfig = Join-Path $devtoolsHome '.gitconfig'
    [IO.File]::WriteAllText($devtoolsGitConfig, "[user]`n    email = fixture@example.invalid`n")
    [IO.Directory]::CreateDirectory($devtoolsGitBin) | Out-Null
    [IO.File]::WriteAllText((Join-Path $devtoolsGitBin 'git.exe'), 'fixture')
    [IO.Directory]::CreateDirectory((Join-Path $PlaygroundRoot 'config\path')) | Out-Null
    [IO.File]::WriteAllText((Join-Path $PlaygroundRoot 'config\path\devtools-root.txt'), $devtoolsRoot)
    [IO.File]::WriteAllText((Join-Path $PlaygroundRoot 'config\path\devtools-home.txt'), $devtoolsHome)
    [IO.File]::WriteAllText((Join-Path $PlaygroundRoot 'state\windows-commands.tsv'),
        "btop`tinstall\fixture\1\fixture.exe`ngit`tinstall\fixture\1\fixture.exe`nrustifiedgit`tinstall\fixture\1\fixture.exe`nyazi`tinstall\fixture\1\fixture.exe`n")
    [IO.Directory]::CreateDirectory($binDirectory) | Out-Null
    [IO.File]::WriteAllText((Join-Path $binDirectory 'git.cmd'), @'
@echo off
setlocal
for %%I in ("%~dp0..") do set "PD_ROOT=%%~fI"
set "PD_PLAYGROUND_ROOT=%PD_ROOT%"
'@)
    $env:HOME = 'caller-home'; $env:XDG_CONFIG_HOME = 'caller-config'; $env:GIT_CONFIG_GLOBAL = 'caller-gitconfig'
    $env:PD_DEVTOOLS_ROOT = $null; $env:PD_DEVTOOLS_HOME = $null
    Write-WindowsLaunchers
    Assert (-not (Test-Path -LiteralPath (Join-Path $binDirectory 'git.cmd'))) `
        'The legacy flat Git launcher was not moved into its tool folder.'
    $moved = Join-Path $base 'moved'
    Move-Item -LiteralPath $PlaygroundRoot -Destination $moved
    $env:TEMP = Join-Path $moved 'tmp'; $env:TMP = $env:TEMP
    $env:PD_DEVTOOLS_ROOT = $null
    $env:PATH = Join-Path $env:SystemRoot 'System32'
    $yaziLauncher = Join-Path $moved 'bin\yazi\yazi.cmd'
    # cmd.exe resets ProgramFiles when it starts, so set the fixture roots in the launcher process.
    $yaziCommand = 'set "ProgramFiles=' + $programFiles + '"&set "ProgramFiles(x86)=' + $programFilesX86 + '"&call "' + $yaziLauncher + '" --version'
    $yaziOutput = @(& (Join-Path $env:SystemRoot 'System32\cmd.exe') /d /c $yaziCommand)
    Assert ($LASTEXITCODE -eq 0) 'Relocated Yazi launcher could not execute.'
    $yaziPathLine = $yaziOutput | Where-Object { $_.StartsWith('path=') } | Select-Object -First 1
    Assert (-not [string]::IsNullOrWhiteSpace($yaziPathLine)) 'Yazi launcher did not expose its configured PATH.'
    $yaziPath = $yaziPathLine.Substring('path='.Length)
    $env:PATH = $yaziPath
    $whereExecutable = Join-Path $env:SystemRoot 'System32\where.exe'
    foreach ($app in $yaziExternalApps) {
        $resolved = @(& $whereExecutable $app.Name)
        Assert ($LASTEXITCODE -eq 0) "Yazi PATH did not resolve $($app.Name)."
        Assert (@($resolved | Where-Object {
            [string]::Equals($_.Trim(), $app.Path, [StringComparison]::OrdinalIgnoreCase)
        }).Count -gt 0) "Yazi PATH resolved $($app.Name) outside its configured install directory. Expected '$($app.Path)', got '$($resolved -join ', ')'."
    }
    $env:PATH = Join-Path $env:SystemRoot 'System32'
    $output = & (Join-Path $moved 'bin\btop\btop.cmd')
    Assert ($LASTEXITCODE -eq 0) 'Relocated launcher could not execute.'
    $launcherOutput = $output -join "`n"
    Assert ($launcherOutput.IndexOf("config=$moved\config", [StringComparison]::OrdinalIgnoreCase) -ge 0) 'Relocated launcher used the old configuration root.'
    Assert ($launcherOutput.IndexOf("home=$moved\state\home", [StringComparison]::OrdinalIgnoreCase) -ge 0) 'Child HOME escaped the relocated folder.'
    $output = & (Join-Path $moved 'bin\git\git.cmd')
    Assert (($output -join "`n").Contains('home=caller-home') -and
        ($output -join "`n").Contains('config=caller-config') -and
        ($output -join "`n").Contains('gitConfig=caller-gitconfig')) 'Direct Git changed caller configuration discovery.'
    $output = & (Join-Path $moved 'bin\rustifiedgit\rustifiedgit.cmd')
    Assert ($LASTEXITCODE -eq 0) 'RustifiedGit launcher could not execute.'
    Assert (($output -join "`n").Contains("path=$devtoolsGitBin;")) `
        'RustifiedGit did not prioritize the configured Windows Git executable.'
    Assert (($output -join "`n").Contains("home=$devtoolsHome")) `
        'RustifiedGit did not use the configured d_t home.'
    Assert (($output -join "`n").Contains("gitConfig=$devtoolsGitConfig")) `
        'RustifiedGit did not use the configured d_t Git config.'
    $inheritedDevtoolsHome = Join-Path $base 'inherited-home'
    [IO.Directory]::CreateDirectory($inheritedDevtoolsHome) | Out-Null
    $inheritedGitConfig = Join-Path $inheritedDevtoolsHome '.gitconfig'
    [IO.File]::WriteAllText($inheritedGitConfig, "[user]`n    email = inherited@example.invalid`n")
    $env:PD_DEVTOOLS_HOME = $inheritedDevtoolsHome
    $output = & (Join-Path $moved 'bin\rustifiedgit\rustifiedgit.cmd')
    Assert ($LASTEXITCODE -eq 0) 'RustifiedGit launcher failed with an inherited d_t home.'
    Assert (($output -join "`n").Contains("home=$inheritedDevtoolsHome")) `
        'RustifiedGit did not honor the inherited d_t home.'
    Assert (($output -join "`n").Contains("gitConfig=$inheritedGitConfig")) `
        'RustifiedGit did not use the inherited d_t Git config.'
    $env:PD_DEVTOOLS_HOME = $null
    $PlaygroundRoot = $moved
    $installRoot = Join-Path $moved 'install'
    $binDirectory = Join-Path $moved 'bin'
    $configDirectory = Join-Path $moved 'config'
    $cacheDirectory = Join-Path $moved 'cache'
    $msysRoot = Join-Path $installRoot 'msys2'
    $launcherMsysRoot = $msysRoot
    $manifest = Join-Path $moved 'state\windows-commands.tsv'
    $copilot = Join-Path $moved 'install\copilot\v1\copilot.exe'
    $pwsh = Join-Path $moved 'install\powershell\v1\pwsh.exe'
    foreach ($path in @($copilot, $pwsh)) {
        [IO.Directory]::CreateDirectory((Split-Path -Parent $path)) | Out-Null
        [IO.File]::WriteAllText($path, 'fixture')
    }
    [IO.File]::WriteAllText($manifest,
        "copilot`tinstall\copilot\v1\copilot.exe`npwsh`tinstall\powershell\v1\pwsh.exe`n")
    $env:PD_PWSH_EXE = $null
    Write-WindowsLaunchers
    $copilotLauncher = [IO.File]::ReadAllText((Join-Path $binDirectory 'copilot\copilot.cmd'))
    $pwshDirectory = (Split-Path -Parent $pwsh).Replace($moved, '%PD_ROOT%')
    Assert ($copilotLauncher.Contains('set "PATH=' + $pwshDirectory + ';%PATH%"')) `
        'The Copilot launcher did not resolve PowerShell from the relocated managed installation.'
    [IO.File]::WriteAllText($manifest, "../escape`tinstall\fixture\1\fixture.exe`n")
    Assert-Failure { Write-WindowsLaunchers } 'Unsafe command name escaped the launcher directory.'
    [IO.File]::WriteAllText($manifest, "btop`tC:\Windows\System32\cmd.exe`n")
    Assert-Failure { Write-WindowsLaunchers } 'External command target was silently accepted.'
    $definition = $ast.Find({ param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Configure-Btop'
    }, $true)
    Set-Item Function:Configure-Btop $definition.Body.GetScriptBlock()
    function Invoke-Checked {
        param([string] $Program, [string[]] $Arguments)
        & $Program @Arguments | Out-Null
        if ($LASTEXITCODE) { throw 'Fixture command failed.' }
    }
    [IO.Directory]::CreateDirectory((Join-Path $configDirectory 'btop')) | Out-Null
    $central = Join-Path $configDirectory 'btop\btop.conf'
    $bundled = Join-Path (Split-Path -Parent (Join-Path $moved 'install\fixture\1\fixture.exe')) 'btop.conf'
    [IO.File]::WriteAllText($central, 'copied configuration')
    [IO.File]::WriteAllText($bundled, 'copied configuration')
    Configure-Btop (Join-Path $moved 'install\fixture\1\fixture.exe')
    Configure-Btop (Join-Path $moved 'install\fixture\1\fixture.exe')
    [IO.File]::WriteAllText($central, 'user customization')
    Assert ([IO.File]::ReadAllText($bundled) -ceq 'user customization') 'Copied btop configurations were not relinked.'
    Remove-Item -LiteralPath $bundled
    [IO.File]::WriteAllText($bundled, 'divergent customization')
    Assert-Failure { Configure-Btop (Join-Path $moved 'install\fixture\1\fixture.exe') } 'Divergent btop configurations were overwritten.'
    $partial = Join-Path $moved 'tmp\async-fixture'
    Copy-Item -LiteralPath $zip -Destination $partial
    $completion = New-Object 'System.Threading.Tasks.TaskCompletionSource[object]'
    $completion.SetResult($null)
    $output = @(Complete-PDLockedDownload ([pscustomobject]@{
        Task=$completion.Task; Started=[DateTime]::UtcNow; Partial=$partial
        Destination=(Join-Path $moved 'cache\async-fixture'); Sha256=$sha; Url=$url
    }))
    Assert ($output.Count -eq 0) 'Concurrent downloader leaked task results into build source paths.'
    $failedCompletion = New-Object 'System.Threading.Tasks.TaskCompletionSource[object]'
    $failedCompletion.SetException([InvalidOperationException]::new('fixture network failure'))
    $failureMessage = ''
    try {
        Complete-PDLockedDownload ([pscustomobject]@{
            Task=$failedCompletion.Task; Started=[DateTime]::UtcNow
            Partial=(Join-Path $moved 'tmp\failed-async-fixture')
            Destination=(Join-Path $moved 'cache\failed-async-fixture'); Sha256=$sha; Url=$url
        })
    } catch { $failureMessage = $_.Exception.Message }
    Assert ($failureMessage.Contains('fixture network failure')) 'The concurrent downloader hid the underlying network error.'
    $badZip = Join-Path $base 'traversal.zip'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::Open($badZip, [IO.Compression.ZipArchiveMode]::Create)
    try { $entry = $archive.CreateEntry('../escape.txt'); $stream = $entry.Open(); $stream.Dispose() }
    finally { $archive.Dispose() }
    Assert-Failure { Expand-PDLockedArchive $badZip zip (Join-Path $base 'unsafe') } 'Archive traversal was accepted.'
    Assert (-not (Test-Path -LiteralPath (Join-Path $base 'escape.txt'))) 'Archive wrote outside staging.'
    Assert ([Environment]::GetEnvironmentVariable('Path', 'User') -ceq $userPath) 'Package installation modified persistent PATH.'
    Write-Host 'Verified offline packages, failures, reruns and relocated native launchers passed.'
} finally {
    foreach ($name in $envNames) { [Environment]::SetEnvironmentVariable($name, $saved[$name], 'Process') }
    if (Test-Path -LiteralPath $base) { Remove-Item -LiteralPath $base -Recurse -Force }
}
