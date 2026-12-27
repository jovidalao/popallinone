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
$packages = "$PSScriptRoot\..\artifacts\packages\win-$Arch"
$setup = Get-Item "$packages\*-preview.1\*Setup.exe"
Invoke-Checked $setup.FullName '--silent'
$folder = Join-Path $root "current"
$app = Join-Path $folder "PopAllInOne.exe"
foreach ($key in @($scheme, $plugin)) {
    if ((Get-Item "$key\shell\open\command").GetValue("") -ne ('"' + $app + '" "%1"')) { throw "Missing handler $key" }
}
if ((Get-Item "$classes\.paio").GetValue("") -ne "PopAllInOne.Plugin") { throw "Missing association" }
# First-launch check: a completely missing POPALLINONE_HOME directory must start cleanly and show the welcome guide.
$coldHome = Join-Path $env:RUNNER_TEMP ([guid]::NewGuid().ToString())
$savedHome = $env:POPALLINONE_HOME
$env:POPALLINONE_HOME = $coldHome
$cold = Start-Process -FilePath $app -PassThru
try {
    for ($i = 0; $i -lt 40 -and $cold.MainWindowHandle -eq [IntPtr]::Zero -and !$cold.HasExited; $i++) { Start-Sleep -Milliseconds 250; $cold.Refresh() }
    if ($cold.HasExited -or $cold.MainWindowHandle -eq [IntPtr]::Zero) { throw "First launch with a non-existent POPALLINONE_HOME did not open the welcome guide" }
    if (Test-Path (Join-Path $coldHome "errors.log")) { throw ("First launch logged an error: " + (Get-Content (Join-Path $coldHome "errors.log") -Raw)) }
    Write-Host "First launch on brand-new home directory OK"
} finally {
    if (!$cold.HasExited) { $cold.Kill(); $cold.WaitForExit() }
    $env:POPALLINONE_HOME = $savedHome
    Remove-Item -Recurse -Force $coldHome -ErrorAction SilentlyContinue
}
$main = Start-Process -FilePath $app -ArgumentList '--quiet' -PassThru
try {
    Start-Sleep 3
    if ($main.HasExited) { throw "App quit on launch" }
    & "$folder\popagent.exe" plugin_list
    if ($LASTEXITCODE) { throw "The packaged helper could not talk to the running app" }
    & "$folder\popagent.exe" plugin_check "source=@$PSScriptRoot\..\..\Plugins\slugify.paio"
    if ($LASTEXITCODE) { throw "The packaged Swift judge could not read a plugin" }
    Invoke-Checked $app 'popallinone://settings?tab=plugins'
    for ($i = 0; $i -lt 40 -and $main.MainWindowHandle -eq [IntPtr]::Zero; $i++) { Start-Sleep -Milliseconds 250; $main.Refresh() }
    if ($main.MainWindowHandle -eq [IntPtr]::Zero -or $main.HasExited) { throw "Second launch did not open settings in the original process" }
    Write-Host "Running $Arch packaged app, helpers and single instance OK"
    $main.Kill()
    $main.WaitForExit()
    $settings = Join-Path $env:POPALLINONE_HOME "settings.json"
    $before = (Get-FileHash $settings).Hash
    $update = Get-Item "$packages\*-preview.2\*-full.nupkg"
    $staged = Join-Path "$root\packages" $update.Name
    Copy-Item $update.FullName $staged
    Invoke-Checked "$root\Update.exe" ('--silent apply --norestart --package "' + $staged + '"')
    $deps = Get-Content "$folder\PopAllInOne.deps.json" -Raw | ConvertFrom-Json -AsHashtable
    if (!(@($deps.libraries.Keys) -match '^PopAllInOne/.+-preview\.2$')) { throw "New version was not activated" }
    if ((Get-FileHash $settings).Hash -ne $before) { throw "Upgrade changed the user's settings" }
    $main = Start-Process -FilePath $app -ArgumentList '--quiet' -PassThru
    Start-Sleep 3
    if ($main.HasExited) { throw "Updated app did not stay open" }
    $query = '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"plugin_list","arguments":{}}}'
    $reply = $query | & "$folder\popagent.exe" mcp | ConvertFrom-Json
    if ($LASTEXITCODE -or !$reply.result.content -or $reply.result.isError) { throw "MCP could not reconnect after update" }
    Write-Host "Offline upgrade, settings preservation and MCP OK"
} finally {
    if (!$main.HasExited) { $main.Kill(); $main.WaitForExit() }
    Invoke-Checked "$root\Update.exe" '--silent uninstall'
}
if ((Test-Path $scheme) -or (Test-Path $plugin) -or (Test-Path $app) -or
    (Get-Item "$classes\.paio" -ErrorAction SilentlyContinue)?.GetValue("")) { throw "Uninstall left app or handlers behind" }
Write-Host "Uninstall OK"
