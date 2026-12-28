$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    Write-Output 'Skipping Windows bootstrap tests: Windows only.'
    exit 0
}

$repo = Split-Path -Parent $PSScriptRoot
$root = Join-Path ([IO.Path]::GetTempPath()) ("windows-bootstrap-" + [Guid]::NewGuid().ToString('N'))
$originalPath = $env:Path

function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function Render([string]$Path, [string]$Data) {
    $result = & chezmoi --config (Join-Path $root 'chezmoi.toml') --source $repo `
        execute-template --override-data $Data --file (Join-Path $repo $Path)
    if ($LASTEXITCODE -ne 0) { throw "Could not render $Path" }
    return ($result -join "`n")
}

function Assert-Parses([string]$Text, [string]$Name) {
    $tokens = $null
    $errors = $null
    [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errors) | Out-Null
    Assert ($errors.Count -eq 0) "$Name has PowerShell syntax errors: $errors"
}

function Run-Azure([string]$Text, [bool]$Available, [bool]$Installed, [bool]$Blocked = $false) {
    $script:azureAvailable = $Available
    $script:azureInstalled = $Installed
    $script:azureBlocked = $Blocked
    $script:azureCalls = @()
    function Get-Command {
        param([string]$Name, $CommandType, $ErrorAction)
        if ($Name -eq 'az' -and $script:azureAvailable) {
            return @([PSCustomObject]@{ Source = 'az' }, [PSCustomObject]@{ Source = 'unexpected-az' })
        }
    }
    function az {
        $script:azureCalls += ($args -join ' ')
        if ($script:azureBlocked) { throw 'Access denied' }
        if ($args[1] -eq 'show' -and -not $script:azureInstalled) {
            $global:LASTEXITCODE = 1
        } else {
            $global:LASTEXITCODE = 0
        }
    }
    & ([ScriptBlock]::Create($Text))
}

try {
    New-Item -ItemType Directory -Force -Path $root | Out-Null
    $work = '{"work":true,"light":false}'
    $personal = '{"work":false,"light":false}'
    $light = '{"work":true,"light":true}'
    $azure = Render 'home\.chezmoiscripts\run_after_azure-extensions.ps1.tmpl' $work
    Assert-Parses $azure 'Azure extension script'
    Assert ($azure -match 'azure-devops') 'Work configuration did not select the Azure DevOps extension.'
    Assert (-not (Render 'home\.chezmoiscripts\run_after_azure-extensions.ps1.tmpl' $personal).Trim()) `
        'Personal configuration should not manage Azure extensions.'
    Assert (-not (Render 'home\.chezmoiscripts\run_after_azure-extensions.ps1.tmpl' $light).Trim()) `
        'Light configuration should not manage Azure extensions.'
    Run-Azure $azure $false $false
    Assert ($script:azureCalls.Count -eq 0) 'Missing Azure CLI should be skipped.'
    Run-Azure $azure $true $false
    Assert (($script:azureCalls -join '|') -eq 'extension show --name azure-devops|extension add --name azure-devops') `
        'A missing Azure DevOps extension should be installed.'
    Run-Azure $azure $true $true
    Assert (($script:azureCalls -join '|') -eq 'extension show --name azure-devops') `
        'An installed Azure DevOps extension should not be reinstalled.'
    Run-Azure $azure $true $false $true
    Assert (($script:azureCalls -join '|') -eq 'extension show --name azure-devops') `
        'An unavailable Azure CLI should be skipped without stopping apply.'

    $install = Render 'home\.chezmoiscripts\run_onchange_after_install-pkgs.ps1.tmpl' $work
    Assert-Parses $install 'Windows installer'
    Assert-Parses (Render 'home\.chezmoiscripts\run_onchange_after_install-pkgs.ps1.tmpl' $personal) 'Personal Windows installer'
    Assert-Parses (Render 'home\.chezmoiscripts\run_onchange_after_install-pkgs.ps1.tmpl' $light) 'Light Windows installer'
    Assert ($install -notmatch 'Microsoft\.AzureCLI') 'Windows setup must not install machine-scoped Azure CLI.'
    Assert ($install -match '& \$npm install -g --prefix "\$env:APPDATA\\npm"') `
        'npm global tools must be installed in the user profile.'

    $testHome = Join-Path $root 'home'
    $testAppData = Join-Path $root 'appdata'
    $localBin = Join-Path $testHome '.local\bin'
    $npmBin = Join-Path $testAppData 'npm'
    $pythonBin = Join-Path $testAppData 'uv\python\cpython-3.13-windows-x86_64-none'
    New-Item -ItemType Directory -Force -Path $localBin, $npmBin, $pythonBin | Out-Null

    $profile = Get-Content -Raw -LiteralPath (Join-Path $repo 'home\dot_config\powershell\profile.ps1')
    Assert-Parses $profile 'PowerShell profile'
    $start = $profile.IndexOf('function Add-ToPath')
    $end = $profile.IndexOf('# 3. PSReadLine')
    Assert ($start -ge 0 -and $end -gt $start) 'Could not isolate profile PATH setup.'
    $pathSetup = $profile.Substring($start, $end - $start).Replace('$HOME', '$testHome').Replace('$env:APPDATA', '$testAppData')
    $env:Path = "$npmBin;$localBin;$npmBin"
    & ([ScriptBlock]::Create($pathSetup))
    & ([ScriptBlock]::Create($pathSetup))
    $parts = @($env:Path -split ';')
    foreach ($path in @($localBin, $npmBin, $pythonBin)) {
        Assert (@($parts | Where-Object { $_ -eq $path }).Count -eq 1) "PATH must contain $path exactly once."
    }
    Assert ($parts[0] -eq $pythonBin) 'The uv Python interpreter should precede Windows app aliases.'

    $boundary = $install.IndexOf("if (-not (Test-Command 'winget'))")
    Assert ($boundary -gt 0) 'Could not isolate installer PATH setup.'
    $testUserPath = Join-Path $root 'user-bin'
    $testMachinePath = Join-Path $root 'machine-bin'
    $bootstrap = $install.Substring(0, $boundary).Replace('$HOME', '$testHome').Replace('$env:APPDATA', '$testAppData').
        Replace("[Environment]::GetEnvironmentVariable('Path', 'User')", '$testUserPath').
        Replace("[Environment]::GetEnvironmentVariable('Path', 'Machine')", '$testMachinePath')
    $transientBin = Join-Path $root 'transient-copilot-bin'
    New-Item -ItemType Directory -Force -Path $transientBin | Out-Null
    Set-Content -LiteralPath (Join-Path $transientBin 'transient-tool.cmd') -Value '@exit /b 0'
    $env:Path = $transientBin
    . ([ScriptBlock]::Create($bootstrap))
    Assert ($env:Path -eq "$localBin;$npmBin;$testUserPath;$testMachinePath") `
        'Installer must use normal user and machine paths, not the invoking process PATH.'
    Assert (-not (Test-Command 'transient-tool')) 'A tool found only on the invoking process PATH must not be detected.'

    Write-Output 'Windows bootstrap tests passed.'
}
finally {
    $env:Path = $originalPath
    if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force }
}
