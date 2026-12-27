# Mac Magic installer. One line, no administrator needed:
#   irm https://raw.githubusercontent.com/Nanichowdary04/mac-magic/main/install.ps1 | iex
# Remove again: run Uninstall.cmd in the MacMagic folder of your user folder.
param([switch]$Uninstall, [switch]$Settings)
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
$repo = 'Nanichowdary04/mac-magic'
# Not in AppData: some desktop apps get a private copy of that, which Windows would not see at the next sign-in.
$folder = Join-Path $env:USERPROFILE 'MacMagic'; $before = Join-Path $folder 'before.json'; $done = Join-Path $folder 'settings.done'
$tools = [ordered]@{ AppGrid = 'App Grid'; WindowMagic = 'Window Magic' }

Add-Type -Namespace MacMagic -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool PostThreadMessageW(int thread, int msg, IntPtr w, IntPtr l);
[DllImport("user32.dll", EntryPoint = "SystemParametersInfoW")] public static extern bool Read(int what, int n, out int v, int save);
[DllImport("user32.dll", EntryPoint = "SystemParametersInfoW")] public static extern bool Write(int what, int n, IntPtr v, int save);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessageTimeoutW(IntPtr h, int msg, IntPtr w, string l, int flags, int ms, out IntPtr r);
'@

# Asks the tools to quit, so they put hidden windows and the taskbar back. Only what does not react is ended.
function Stop-Tools {
    $all = @(Get-CimInstance Win32_Process | Where-Object { $_.ProcessId -ne $PID -and (
        ($_.Name -eq 'wscript.exe' -and $_.CommandLine -match 'start\.js" (AppGrid|WindowMagic)') -or $_.Name -in 'AppGrid.exe', 'WindowMagic.exe' -or
        ($_.Name -eq 'powershell.exe' -and $_.CommandLine -match '\\(AppGrid|WindowMagic)\.ps1"')) })
    $all | Where-Object Name -eq 'wscript.exe' | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    $rest = @($all | Where-Object Name -ne 'wscript.exe' | ForEach-Object { Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue })
    if (Test-Path $folder) { foreach ($t in $tools.Keys) { Set-Content (Join-Path $folder "$t.quit") '' } }   # tells start.js that this is on purpose
    foreach ($p in $rest) { foreach ($t in $p.Threads) { $null = [MacMagic.Win]::PostThreadMessageW($t.Id, 0x12, [IntPtr]::Zero, [IntPtr]::Zero) } }
    foreach ($p in $rest) { if (-not $p.WaitForExit(5000)) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } }
}

# The Windows settings the look depends on. The old values are kept in before.json for the uninstaller.
function Set-Look([switch]$Back) {
    $cv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion'
    $want = @(
        @("$cv\Explorer\Advanced", 'ShowTaskViewButton', 0), @("$cv\Explorer\Advanced", 'TaskbarAl', 1), @("$cv\Search", 'SearchboxTaskbarMode', 0),
        @("$cv\Themes\Personalize", 'SystemUsesLightTheme', 0), @("$cv\Themes\Personalize", 'AppsUseLightTheme', 0), @("$cv\Themes\Personalize", 'EnableTransparency', 1))
    if ($Back) {
        if (-not (Test-Path $before)) { return }
        $old = Get-Content $before -Raw | ConvertFrom-Json; $motion = $old.Motion
        foreach ($v in $old.Values) { if ($null -eq $v.Value) { Remove-ItemProperty $v.Key $v.Name -ErrorAction SilentlyContinue } else { Set-ItemProperty $v.Key $v.Name ([int]$v.Value) } }
    } else {
        $motion = 0; $null = [MacMagic.Win]::Read(0x1042, 0, [ref]$motion, 0)
        if (-not (Test-Path $before)) {
            @{ Motion = $motion; Values = @($want | ForEach-Object { @{ Key = $_[0]; Name = $_[1]; Value = (Get-ItemProperty $_[0] -ErrorAction SilentlyContinue).($_[1]) } }) } | ConvertTo-Json -Depth 4 | Set-Content $before -Encoding utf8
        }
        foreach ($w in $want) { if (-not (Test-Path $w[0])) { $null = New-Item $w[0] -Force }; Set-ItemProperty $w[0] $w[1] $w[2] -Type DWord }
        $motion = 1   # Windows' "Animation effects": the opening animation respects it
    }
    $null = [MacMagic.Win]::Write(0x1043, 0, [IntPtr][int]$motion, 3)
    foreach ($what in 'TraySettings', 'ImmersiveColorSet') { $r = [IntPtr]::Zero; $null = [MacMagic.Win]::SendMessageTimeoutW([IntPtr]0xffff, 0x1A, [IntPtr]::Zero, $what, 2, 1000, [ref]$r) }
}

# Runs Set-Look as a scheduled task, outside any app's private copy of the registry (see $folder).
function Invoke-Look([string]$More) {
    if (Test-Path $done) { Remove-Item $done }
    $run = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\conhost.exe" -Argument "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$folder\install.ps1`" -Settings $More"
    $null = Register-ScheduledTask 'Mac Magic settings' -Action $run -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries) -Force
    Start-ScheduledTask 'Mac Magic settings'
    for ($i = 0; $i -lt 60 -and -not (Test-Path $done); $i++) { Start-Sleep -Milliseconds 500 }
    Unregister-ScheduledTask 'Mac Magic settings' -Confirm:$false
    $said = if (Test-Path $done) { "$(Get-Content $done -Raw)".Trim() } else { 'no answer' }
    if ($said -ne 'ok') { Write-Warning "Windows settings were not changed: $said" }
}

if ($Settings) {
    try { Set-Look -Back:$Uninstall; 'ok' | Set-Content $done } catch { "$_" | Set-Content $done }
    return
}

if ($Uninstall) {
    Write-Host 'Removing Mac Magic...'
    foreach ($name in $tools.Values) { Get-ScheduledTask $name -ErrorAction SilentlyContinue | Unregister-ScheduledTask -Confirm:$false }
    Stop-Tools
    if (Test-Path "$folder\install.ps1") { Invoke-Look '-Uninstall' }
    foreach ($f in 'AppGrid.*', 'WindowMagic.*', 'start.js', 'before.json', 'settings.done', 'install.ps1', 'Uninstall.cmd') { Remove-Item (Join-Path $folder $f) -Force -ErrorAction SilentlyContinue }
    if ((Test-Path $folder) -and -not (Get-ChildItem $folder -Force)) { Remove-Item $folder -ErrorAction SilentlyContinue }
    Write-Host 'Mac Magic is removed and your Windows settings are back.' -ForegroundColor Green
    return
}

if ([Environment]::OSVersion.Version.Build -lt 22000) { throw 'Mac Magic needs Windows 11.' }
if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') { throw 'Windows blocks scripts on this PC (Smart App Control or a company rule), so Mac Magic cannot run here.' }

$files = 'AppGrid.ps1', 'WindowMagic.ps1', 'start.js', 'install.ps1', 'Uninstall.cmd'
$from = $PSScriptRoot; $temp = $null
if (-not $from -or @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $from $_)) })) {
    Write-Host 'Downloading...'
    $temp = Join-Path ([IO.Path]::GetTempPath()) ('MacMagic-' + [guid]::NewGuid()); $null = New-Item $temp -ItemType Directory
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest "https://github.com/$repo/archive/refs/heads/main.zip" -OutFile "$temp\main.zip" -UseBasicParsing
    Expand-Archive "$temp\main.zip" $temp; $from = (Get-ChildItem $temp -Directory | Select-Object -First 1).FullName
}

Stop-Tools
$null = New-Item $folder -ItemType Directory -Force
if ($from.TrimEnd('\') -ne $folder) { foreach ($f in $files) { Copy-Item -LiteralPath (Join-Path $from $f) $folder -Force } }
Get-ChildItem $folder -File | Unblock-File
if ($temp) { Remove-Item $temp -Recurse -Force }

Write-Host 'Building for this PC (about a minute)...'
$builds = foreach ($t in $tools.Keys) {
    $p = Start-Process powershell.exe "-NoProfile -STA -ExecutionPolicy Bypass -File `"$folder\$t.ps1`" -Test" -WindowStyle Hidden -PassThru -RedirectStandardOutput "$folder\$t.checks.txt" -RedirectStandardError "$folder\$t.errors.txt"
    $null = $p.Handle; [pscustomobject]@{ Tool = $t; Run = $p }   # reading Handle keeps the exit code
}
foreach ($b in $builds) {
    if (-not $b.Run.WaitForExit(240000)) { Stop-Process -Id $b.Run.Id -Force }
    if (-not (Test-Path "$folder\$($b.Tool).exe")) { throw "$($b.Tool) could not be built. An antivirus may have stopped it. Details: $folder\$($b.Tool).errors.txt" }
    Select-String 'FAIL' "$folder\$($b.Tool).checks.txt" | ForEach-Object { Write-Warning "$($b.Tool): $($_.Line)" }
}

Write-Host 'Setting up Windows...'
Invoke-Look
$me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
Remove-Item "$folder\*.quit" -ErrorAction SilentlyContinue
foreach ($t in $tools.Keys) {
    # The program itself first, as that is the quickest after signing in. start.js only steps in when it does not run.
    $run = (New-ScheduledTaskAction -Execute "$folder\$t.exe" -Argument 'task'), (New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\wscript.exe" -Argument "//B //E:JScript `"$folder\start.js`" $t after")
    $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -Priority 4
    $null = Register-ScheduledTask $tools[$t] -Action $run -Trigger (New-ScheduledTaskTrigger -AtLogOn -User $me) -Settings $set -Description "Starts $($tools[$t]) when you sign in." -Force
    Start-ScheduledTask $tools[$t]
}
Start-Sleep 5
$missing = @($tools.Keys | Where-Object { -not (Get-Process $_ -ErrorAction SilentlyContinue) })
if ($missing) { throw "Not running: $($missing -join ', '). See the .log files in $folder" }
Write-Host 'Done. Mac Magic is running and starts by itself when you sign in.' -ForegroundColor Green
Write-Host "To remove it: double-click Uninstall.cmd in $folder"
