# detect-env.ps1 -- one-time environment probe, writes env.json and prints a summary.
#
# Usage: powershell -File detect-env.ps1
#        powershell -File detect-env.ps1 -ProjectRoot "C:\path\to\your-project"
#
# Probes common build toolchains (Visual Studio, .NET, Vulkan, LLVM, Python,
# Git), free disk space and hostname. Missing items are recorded as null --
# never guessed. Re-run it whenever the toolchain changes; afterwards
# env.json is the source of truth.

param(
    [string]$ProjectRoot = ""   # your project directory (used as default cwd by agent-run.ps1)
)

$ErrorActionPreference = "Continue"
$AgentDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$EnvFile  = Join-Path $AgentDir "env.json"

function Get-CommandOutput {
    param([string]$Exe, [string[]]$Args)
    try {
        $out = & $Exe @Args 2>$null
        if ($LASTEXITCODE -ne 0) { return $null }
        return ($out | Out-String).Trim()
    } catch { return $null }
}

function Find-FirstExisting {
    param([string[]]$Paths)
    foreach ($p in $Paths) { if ($p -and (Test-Path $p)) { return $p } }
    return $null
}

$envData = [ordered]@{}

# --- Visual Studio: vswhere.exe (ships with the VS installer) --------------
$vswhere = Find-FirstExisting @(
    "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe",
    "$env:ProgramFiles\Microsoft Visual Studio\Installer\vswhere.exe")
$vsPath = $null; $msvcVersion = $null; $sdkVersion = $null
if ($vswhere) {
    $vsPath = Get-CommandOutput -Exe $vswhere -Args @("-latest", "-property", "installationPath")
    if ($vsPath) {
        $msvcDir = Join-Path $vsPath "VC\Tools\MSVC"
        if (Test-Path $msvcDir) {
            $msvcVersion = (Get-ChildItem $msvcDir -Directory |
                Sort-Object Name -Descending | Select-Object -First 1).Name
        }
        $sdkDir = "${env:ProgramFiles(x86)}\Windows Kits\10\Include"
        if (Test-Path $sdkDir) {
            $sdkVersion = (Get-ChildItem $sdkDir -Directory |
                Sort-Object Name -Descending | Select-Object -First 1).Name
        }
    }
}
$envData["vs"] = @{ installation_path = $vsPath; msvc_version = $msvcVersion;
                    windows_sdk = $sdkVersion }

# --- .NET SDK ---------------------------------------------------------------
$dotnetSdks = Get-CommandOutput -Exe "dotnet" -Args @("--list-sdks")
$envData["dotnet_sdks"] = if ($dotnetSdks) { @($dotnetSdks -split "`n" | ForEach-Object { $_.Trim() }) } else { $null }

# --- Vulkan SDK: env var -> registry -> default install dir ------------------
$vulkanSdk = $env:VULKAN_SDK
if (-not $vulkanSdk) {
    $vulkanSdk = Find-FirstExisting @("C:\VulkanSDK")
    if ($vulkanSdk) {
        $vulkanSdk = (Get-ChildItem $vulkanSdk -Directory |
            Sort-Object Name -Descending | Select-Object -First 1).FullName
    }
}
$envData["vulkan_sdk"] = $vulkanSdk

# --- LLVM --------------------------------------------------------------------
$clangVersion = Get-CommandOutput -Exe "clang" -Args @("--version")
if ($clangVersion) { $clangVersion = ($clangVersion -split "`n")[0].Trim() }
$envData["llvm_clang"] = $clangVersion

# --- Python / Git --------------------------------------------------------------
$pyVersion = Get-CommandOutput -Exe "py" -Args @("--version")
if (-not $pyVersion) { $pyVersion = Get-CommandOutput -Exe "python" -Args @("--version") }
$envData["python"] = $pyVersion
$envData["git"] = Get-CommandOutput -Exe "git" -Args @("--version")

# --- Project root ---------------------------------------------------------------
$envData["project_root"] = if ($ProjectRoot -and (Test-Path $ProjectRoot)) { $ProjectRoot } else { $null }

# --- Disk / host ------------------------------------------------------------------
$drives = @{}
foreach ($d in (Get-PSDrive -PSProvider FileSystem)) {
    $drives[$d.Name] = [math]::Round($d.Free / 1GB, 1)
}
$envData["disk_free_gb"] = $drives
$envData["hostname"] = $env:COMPUTERNAME
$envData["detected_at"] = (Get-Date).ToString("yyyy-MM-ddTHH:mm:sszzz")

($envData | ConvertTo-Json -Depth 4) | Out-File -FilePath $EnvFile -Encoding utf8

Write-Host "================ environment summary ================"
Write-Host "Visual Studio: $(if ($vsPath) { "$vsPath (MSVC $msvcVersion, SDK $sdkVersion)" } else { 'not found' })"
Write-Host ".NET SDK:      $(if ($envData['dotnet_sdks']) { ($envData['dotnet_sdks'] -join '; ') } else { 'not found' })"
Write-Host "Vulkan SDK:    $(if ($vulkanSdk) { $vulkanSdk } else { 'not found' })"
Write-Host "LLVM/clang:    $(if ($clangVersion) { $clangVersion } else { 'not found' })"
Write-Host "Python:        $(if ($pyVersion) { $pyVersion } else { 'not found' })"
Write-Host "Git:           $(if ($envData['git']) { $envData['git'] } else { 'not found' })"
Write-Host "Project root:  $(if ($envData['project_root']) { $envData['project_root'] } else { 'not set (pass -ProjectRoot)' })"
Write-Host "Disk free GB:  $(($drives.GetEnumerator() | ForEach-Object { "$($_.Key): $($_.Value)" }) -join ', ')"
Write-Host "Written to $EnvFile -- review it once; edit env.json directly to fix mistakes."
