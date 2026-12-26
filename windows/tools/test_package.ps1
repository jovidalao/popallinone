# Disposable hosted Windows runners only. Never replace a developer's installed app or file handlers.
param([Parameter(Mandatory)][ValidateSet("x64", "arm64")] [string]$Arch)
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:LOCALAPPDATA "PopAllInOne.Windows"
$classes = "HKCU:\Software\Classes"
$scheme = "$classes\popallinone"
$plugin = "$classes\PopAllInOne.Plugin"
if ($env:RUNNER_ENVIRONMENT -ne "github-hosted" -or (Test-Path $root) -or
    (Test-Path $scheme) -or (Test-Path $plugin) -or (Test-Path "$classes\.paio") -or
    (Get-Process PopAllInOne -ErrorAction SilentlyContinue)) { throw "Expected a clean CI runner" }

function Invoke-Checked($File, $Arguments) {
    $p = Start-Process -FilePath $File -ArgumentList $Arguments -PassThru
    if (!$p.WaitForExit(90000) -or $p.ExitCode -ne 0) { throw "Failed $File $Arguments ($($p.ExitCode))" }
}

$env:POPALLINONE_HOME = Join-Path $env:RUNNER_TEMP ([guid]::NewGuid().ToString())
New-Item -ItemType Directory $env:POPALLINONE_HOME | Out-Null
'{"hasCompletedOnboarding":true,"agentAccessEnabled":true,"agentCapabilities":["plugins"],"appLanguage":"en"}' |
    Set-Content (Join-Path $env:POPALLINONE_HOME "settings.json") -Encoding utf8NoBOM
$setup = Get-Item "$PSScriptRoot\..\artifacts\packages\win-$Arch\*\*Setup.exe"
Invoke-Checked $setup.FullName '--silent'
$folder = Join-Path $root "current"
$app = Join-Path $folder "PopAllInOne.exe"
foreach ($key in @($scheme, $plugin)) {
    if ((Get-Item "$key\shell\open\command").GetValue("") -ne ('"' + $app + '" "%1"')) { throw "Missing handler $key" }
}
if ((Get-Item "$classes\.paio").GetValue("") -ne "PopAllInOne.Plugin") { throw "Missing association" }
$main = Start-Process -FilePath $app -ArgumentList '--quiet' -PassThru
try {
    Start-Sleep 3
    if ($main.HasExited) { throw "App quit on launch" }
    & "$folder\popagent.exe" plugin_list
    if ($LASTEXITCODE) { throw "The packaged helper could not talk to the running app" }
    & "$folder\popagent.exe" plugin_check "source=@$PSScriptRoot\..\..\Plugins\slugify.paio"
    if ($LASTEXITCODE) { throw "The packaged Swift judge could not read a plugin" }
    Invoke-Checked $app 'popallinone://settings?tab=plugins'
    for ($i = 0; $i -lt 40 -and !$main.MainWindowHandle; $i++) { Start-Sleep -Milliseconds 250; $main.Refresh() }
    if (!$main.MainWindowHandle -or $main.HasExited) { throw "Second launch did not open settings in the original process" }
    Write-Host "Running $Arch packaged app, helpers and single instance OK"
} finally {
    if (!$main.HasExited) { $main.Kill(); $main.WaitForExit() }
    Invoke-Checked "$root\Update.exe" '--silent uninstall'
}
if ((Test-Path $scheme) -or (Test-Path $plugin) -or (Test-Path $app) -or
    (Get-Item "$classes\.paio" -ErrorAction SilentlyContinue)?.GetValue("")) { throw "Uninstall left app or handlers behind" }
Write-Host "Uninstall OK"
