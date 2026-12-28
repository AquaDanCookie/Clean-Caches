# Runs the Windows version against a fake profile full of decoys and checks
# that exactly the expected files are gone. The test itself needs PowerShell 7;
# -Shell picks the PowerShell that runs the cleaner.
#
# It empties the real Recycle Bin and cleans the real Windows temp folder, so
# it only runs on a throwaway GitHub runner.
param(
    [ValidateSet('powershell', 'pwsh')][string]$Shell = 'powershell',
    [string]$Folder = (Split-Path $PSScriptRoot)
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'This test deletes files. It only runs in GitHub Actions.' }

$Folder = (Resolve-Path -LiteralPath $Folder).Path
$Script = Join-Path $Folder 'clean-caches.ps1'
$Base = Join-Path $env:RUNNER_TEMP ('cc-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$script:Failures = 0

function Check([string]$What, [bool]$Ok) {
    if ($Ok) { Write-Host "ok    $What" } else { Write-Host "FAIL  $What" -ForegroundColor Red; $script:Failures++ }
}

# The \\?\ prefix lets the fixtures use long paths and names ending in a dot.
function Add-File([string]$Path, [int]$AgeDays = 0) {
    $long = '\\?\' + $Path
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($long))
    [IO.File]::WriteAllBytes($long, (New-Object byte[] 6000))
    if ($AgeDays) { Set-Age $long $AgeDays }
}

function Set-Age([string]$Path, [int]$Days) {
    $then = [DateTime]::UtcNow.AddDays(-$Days)
    $item = if ([IO.Directory]::Exists($Path)) { [IO.DirectoryInfo]$Path } else { [IO.FileInfo]$Path }
    $item.CreationTimeUtc = $then
    $item.LastWriteTimeUtc = $then
}

# /j junction, /d folder symlink, /h hard link, empty for a file symlink.
function New-Link([string]$Kind, [string]$Path, [string]$Target) {
    $words = @('/d', '/c', 'mklink') + @($Kind | Where-Object { $_ }) + @($Path, $Target)
    & cmd @words | Out-Null
    if ($LASTEXITCODE) { throw "mklink $Kind failed for $Path" }
}

function Get-Files([string]$Root) {
    $options = [IO.EnumerationOptions]@{ RecurseSubdirectories = $true; AttributesToSkip = 'ReparsePoint'; IgnoreInaccessible = $false }
    $prefix = '\\?\' + $Root + '\'
    [IO.Directory]::GetFiles($prefix, '*', $options) | ForEach-Object { $_.Substring($prefix.Length) } | Sort-Object
}

function Invoke-Cleaner([string]$Profile, [string[]]$Options, [switch]$ThroughCmd) {
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.RedirectStandardInput = $true
    if ($Profile) {
        $start.Environment['USERPROFILE'] = $Profile
        $start.Environment['LOCALAPPDATA'] = "$Profile\AppData\Local"
        $start.Environment['APPDATA'] = "$Profile\AppData\Roaming"
        $start.Environment['TEMP'] = "$Profile\AppData\Local\Temp"
        $start.Environment['TMP'] = "$Profile\AppData\Local\Temp"
    }
    # A PowerShell 7 parent hands its module path to 5.1, which breaks it.
    $null = $start.Environment.Remove('PSModulePath')
    if ($ThroughCmd) {
        $start.FileName = Join-Path $Folder 'clean-caches.cmd'
    } else {
        $start.FileName = (Get-Command $Shell).Source
        foreach ($word in '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $Script) { $start.ArgumentList.Add($word) }
    }
    foreach ($option in $Options) { $start.ArgumentList.Add($option) }
    $process = [Diagnostics.Process]::Start($start)
    $process.StandardInput.Close()
    $errors = $process.StandardError.ReadToEndAsync()
    $text = $process.StandardOutput.ReadToEnd() + $errors.Result
    $process.WaitForExit()
    Write-Host "----- $($Options -join ' ')`n$text-----"
    [pscustomobject]@{ Text = $text; Code = $process.ExitCode }
}

$Local = 'AppData\Local'
$Roaming = 'AppData\Roaming'
$Chrome = "$Local\Google\Chrome\User Data"
$LongName = (1..12 | ForEach-Object { "long folder name number $_ [x]" }) -join '\'

# Gone after a normal run.
$Normal = @(
    "$Chrome\Default\Cache\Cache_Data\data_0"
    "$Chrome\Default\Cache\Cache_Data\f [1] (copy).bin"
    "$Chrome\Default\Code Cache\js\index"
    "$Chrome\Default\GPUCache\data_1"
    "$Chrome\Profile 1\Cache\Cache_Data\data_0"
    "$Local\Microsoft\Edge\User Data\Default\Cache\x"
    "$Local\BraveSoftware\Brave-Browser\User Data\Default\Cache\x"
    "$Local\Vivaldi\User Data\Default\Code Cache\x"
    "$Local\Opera Software\Opera Stable\Default\Cache\x"
    "$Roaming\Opera Software\Opera GX Stable\GPUCache\x"
    "$Local\Mozilla\Firefox\Profiles\ab12.default-release\cache2\entries\00FF"
    "$Local\librewolf\Profiles\cd34.default\startupCache\s.bin"
    "$Local\Microsoft\Windows\Explorer\thumbcache_96.db"
    "$Local\Microsoft\Windows\Explorer\iconcache_16.db"
    "$Local\IconCache.db"
    "$Local\Spotify\Data\aa\song.file"
    "$Local\Packages\SpotifyAB.SpotifyMusic_zpdnekdrzrea0\LocalCache\Spotify\Data\bb"
    "$Roaming\vlc\art\artistalbum\[a]\cover.jpg"
    "$Roaming\discord\Cache\Cache_Data\x"
    "$Roaming\Microsoft\Teams\Code Cache\x"
    "$Local\Packages\MSTeams_8wekyb3d8bbwe\LocalCache\Microsoft\MSTeams\EBWebView\WV2Profile_tfw\Cache\x"
    "$Local\npm-cache\_cacache\content-v2\blob"
    "$Local\npm-cache\_cacache\read-only.bin"
    "$Local\npm-cache\_cacache\ends with a dot."
    "$Local\npm-cache\_cacache\na$([char]0xEF)ve $([char]0x2603).txt"
    "$Local\npm-cache\_cacache\$LongName\deep.txt"
    "$Local\pnpm-cache\metadata\x"
    "$Local\Yarn\Cache\v6\x"
    "$Local\node-gyp\Cache\20\x"
    "$Local\go-build\00\x"
    "$Local\uv\cache\archive\only-here"
    "$Local\uv\cache\archive\linked"
    "$Local\deno\gen\x"
    "$Local\electron\Cache\x.zip"
    "$Local\Cypress\Cache\13\x"
    '.cargo\registry\cache\index\a.crate'
    '.cargo\registry\src\index\a\lib.rs'
    '.cargo\git\checkouts\b\x'
    '.bun\install\cache\x'
    'scoop\cache\app#1.0#x.zip'
    "$Local\Temp\chocolatey\app\setup.exe"
    "$Local\Temp\WinGet\app\setup.exe"
    "$Local\Steam\htmlcache\Default\Cache\x"
    "$Local\Temp\old file [1].tmp"
    "$Local\Temp\old folder\sub\x.tmp"
    "$Local\CrashDumps\app.old.dmp"
    "$Local\Microsoft\Windows\WER\ReportArchive\AppCrash_old\Report.wer"
)

# Gone only with -Deep, or once Slack is closed.
$DeepOnly = @(
    "$Local\D3DSCache\ab\x"
    "$Local\NVIDIA\DXCache\x.nvph"
    "$Local\NVIDIA Corporation\NV_Cache\x"
    'AppData\LocalLow\NVIDIA\PerDriverVersion\DXCache\x'
    "$Local\AMD\DxCache\x.parc"
    'AppData\LocalLow\Intel\ShaderCache\x'
    '.gradle\caches\modules-2\x.jar'
    "$Local\ms-playwright\chromium-1\x"
)
$SlackCache = "$Roaming\Slack\Cache\Cache_Data\x"

$Keep = @(
    'Documents\letter.docx', 'Documents\[draft] notes.txt', 'Desktop\todo.txt', 'Downloads\setup.exe'
    'Documents\Vault\secret.txt', 'Documents\Pip store\wheel.whl', 'Documents\Nuget\v3-cache\x', 'Documents\project\linked'
    "$Chrome\Default\Login Data", "$Chrome\Default\Network\Cookies", "$Chrome\Default\History", "$Chrome\Default\Bookmarks"
    "$Chrome\Default\Local Storage\leveldb\1.log", "$Chrome\Default\Service Worker\CacheStorage\x", "$Chrome\Local State"
    "$Chrome\Default\IndexedDB\site\Cache\x", "$Chrome\Backup\Cache\x"
    "$Roaming\Mozilla\Firefox\Profiles\ab12.default-release\logins.json"
    "$Roaming\Mozilla\Firefox\Profiles\ab12.default-release\cache2\not-the-local-one"
    "$Local\Mozilla\Firefox\Profiles\ab12.default-release\safebrowsing\x"
    "$Local\Microsoft\Windows\Explorer\ExplorerStartupLog.etl"
    "$Local\Spotify\Storage\offline.file", "$Roaming\Spotify\prefs", "$Roaming\vlc\vlcrc"
    "$Roaming\discord\Local Storage\leveldb\1.log", "$Roaming\discord\settings.json", "$Roaming\Slack\Cookies"
    "$Local\npm-cache\_logs\x.log", "$Local\npm-cache\_cacache\locked\open.bin"
    "$Local\deno\location_data\h\local_storage", "$Local\pnpm\store\v3\x", "$Local\Yarn\Berry\cache\x.zip"
    '.cargo\bin\tool.exe', '.cargo\credentials.toml', '.bun\bin\bun.exe', '.nuget\packages\x\1.0\x.nupkg'
    '.gradle\gradle.properties', '.ssh\id_ed25519', 'scoop\apps\app\current\app.exe'
    "$Local\Steam\htmlcache\Default\Cookies", "$Local\Steam\local.vdf"
    "$Local\Temp\new file.tmp", "$Local\Temp\mixed folder\old.tmp", "$Local\Temp\mixed folder\new.tmp"
    "$Local\Temp\open folder\old.tmp", "$Local\Temp\open folder\locked.tmp", "$Local\Temp\shared.tmp"
    "$Local\CrashDumps\app.new.dmp", "$Local\Microsoft\Windows\WER\ReportArchive\AppCrash_new\Report.wer"
    "$Local\Microsoft\Windows\WER\ERC\x"
)

function New-Profile([string]$Name) {
    $root = "$Base\$Name"
    foreach ($file in $Normal + $DeepOnly + $SlackCache + $Keep) {
        if ($file -notlike '*\linked') { Add-File "$root\$file" }
    }
    Add-File "$root\Documents\project\linked"
    $null = [IO.Directory]::CreateDirectory("$root\$Local\uv\cache\archive")
    New-Link '/h' "$root\$Local\uv\cache\archive\linked" "$root\Documents\project\linked"

    $links = @(
        @('/j', "$Chrome\Default\Cache\junction", 'Documents\Vault'),
        @('/d', "$Local\npm-cache\_cacache\folder link", 'Documents\Vault'),
        @('', "$Local\npm-cache\_cacache\file link", 'Documents\letter.docx'),
        @('/j', "$Local\pip\Cache", 'Documents\Pip store'),
        @('/j', "$Local\NuGet", 'Documents\Nuget')
    )
    foreach ($link in $links) {
        $path = "$root\$($link[1])"
        $null = [IO.Directory]::CreateDirectory((Split-Path $path))
        New-Link $link[0] $path "$root\$($link[2])"
        if (-not (Get-Item -LiteralPath $path -Force).LinkType) { throw "no link at $path" }
    }

    [IO.File]::SetAttributes("$root\$Local\npm-cache\_cacache\read-only.bin", 'ReadOnly')
    $aged = @("$Local\Temp\old file [1].tmp", "$Local\Temp\old folder\sub\x.tmp", "$Local\Temp\old folder\sub", "$Local\Temp\old folder",
        "$Local\Temp\mixed folder\old.tmp", "$Local\Temp\open folder\old.tmp", "$Local\Temp\open folder\locked.tmp",
        "$Local\Temp\open folder", "$Local\Temp\shared.tmp", "$Local\CrashDumps\app.old.dmp",
        "$Local\Microsoft\Windows\WER\ReportArchive\AppCrash_old\Report.wer", "$Local\Microsoft\Windows\WER\ReportArchive\AppCrash_old")
    foreach ($path in $aged) { Set-Age "$root\$path" 30 }
    $root
}

function Compare-Removed([string]$What, [string[]]$Before, [string[]]$After, [string[]]$Expected) {
    $gone = @($Before | Where-Object { $_ -notin $After })
    $extra = @($gone | Where-Object { $_ -notin $Expected })
    $missed = @($Expected | Where-Object { $_ -notin $gone })
    foreach ($path in $extra | Select-Object -First 8) { Write-Host "  should have stayed: $path" }
    foreach ($path in $missed | Select-Object -First 8) { Write-Host "  should be gone:     $path" }
    Check "$What ($($gone.Count) files removed, $($Expected.Count) expected)" (-not $extra.Count -and -not $missed.Count)
}

function Get-BinCount {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $count = 0
    foreach ($drive in [IO.DriveInfo]::GetDrives() | Where-Object IsReady) {
        $bin = $drive.Name + '$Recycle.Bin\' + $sid
        if (Test-Path -LiteralPath $bin) { $count += @([IO.Directory]::GetFileSystemEntries($bin, '$R*')).Count }
    }
    $count
}

$locks = @()
$slack = $null
try {
    Write-Host "Testing $Script in $((Get-Command $Shell).Source)"

    $root = New-Profile 'Test User [1]'
    $locks = @(
        [IO.File]::Open("$root\$Local\npm-cache\_cacache\locked\open.bin", 'Open', 'Read', 'None')
        [IO.File]::Open("$root\$Local\Temp\open folder\locked.tmp", 'Open', 'Read', 'None')
        [IO.File]::Open("$root\$Local\Temp\shared.tmp", 'Open', 'Read', 'ReadWrite, Delete')
    )
    Copy-Item "$env:SystemRoot\System32\PING.EXE" "$Base\slack.exe"
    $slack = Start-Process "$Base\slack.exe" '-n 3000 127.0.0.1' -PassThru -WindowStyle Hidden

    Add-File "$Base\deleted by hand.txt"
    Add-Type -AssemblyName Microsoft.VisualBasic
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile("$Base\deleted by hand.txt", 'OnlyErrorDialogs', 'SendToRecycleBin')
    $binBefore = Get-BinCount
    Check 'a file is in the Recycle Bin' ($binBefore -gt 0)
    $before = @(Get-Files $root)
    $missingFixture = @($Normal + $DeepOnly + $SlackCache + $Keep | Where-Object { $_ -notin $before })
    Check 'every fixture exists' (-not $missingFixture.Count)

    foreach ($bad in '--dry-rum', '-DryRun:', '--dry-run:', '-DryRun: -NoPause', '-DryRun:true', 'DryRun', '-WhatIf', '-') {
        $run = Invoke-Cleaner $root ($bad -split ' ')
        Check "unknown option $bad stops the script" ($run.Code -ne 0)
    }
    $run = Invoke-Cleaner $root '--no-system', '-SystemOnly'
    Check 'contradicting options stop the script' ($run.Code -eq 2)
    $run = Invoke-Cleaner $root '--help'
    Check 'help prints and exits' ($run.Code -eq 0 -and $run.Text -match '-NoSystem')
    Compare-Removed 'refused runs remove nothing' $before (Get-Files $root) @()

    foreach ($options in @('--dry-run', '--no-system', '--no-pause'), @('-DryRun', '-Deep', '-NoSystem', '-NoPause')) {
        $run = Invoke-Cleaner $root $options
        Check "dry run $options exits cleanly" ($run.Code -eq 0 -and $run.Text -match 'Nothing was deleted' -and $run.Text -notmatch 'reported problems')
        Compare-Removed "dry run $options removes nothing" $before (Get-Files $root) @()
    }
    Check 'dry run keeps the Recycle Bin' ((Get-BinCount) -eq $binBefore)
    $run = Invoke-Cleaner $root '--dry-run', '--no-system', '--no-pause' -ThroughCmd
    Check 'the .cmd launcher passes its options on' ($run.Code -eq 0 -and $run.Text -match 'Nothing was deleted')
    Compare-Removed 'dry run through .cmd removes nothing' $before (Get-Files $root) @()

    $run = Invoke-Cleaner $root '-NoSystem', '-NoPause'
    $after = @(Get-Files $root)
    Check 'normal run exits cleanly' ($run.Code -eq 0 -and $run.Text -notmatch 'reported problems')
    Compare-Removed 'normal run' $before $after $Normal
    Check 'normal run empties the Recycle Bin' ((Get-BinCount) -eq 0)
    Check 'normal run has 10 steps' ($run.Text -match '\[10/10\]')
    Check 'open Slack is reported' ($run.Text -match 'Slack is open, so its')
    Check 'skipped files are counted' ($run.Text -match 'npm: freed .*skipped 1 in use')
    Check 'a linked cache folder is reported' ($run.Text -match 'pip: .* is a link to another place')
    Check 'links inside a cache are removed' (-not (Get-Item -LiteralPath "$root\$Chrome\Default\Cache\junction" -Force -ErrorAction Ignore) -and
        -not (Get-Item -LiteralPath "$root\$Local\npm-cache\_cacache\folder link" -Force -ErrorAction Ignore) -and
        -not (Get-Item -LiteralPath "$root\$Local\npm-cache\_cacache\file link" -Force -ErrorAction Ignore))
    Check 'a linked cache folder stays a link' ((Get-Item -LiteralPath "$root\$Local\pip\Cache" -Force).LinkType -eq 'Junction')
    $log = Get-Content -LiteralPath "$root\$Local\clean-caches\last-run.log" -Raw
    Check 'the log holds the last run' ($log -match 'Reclaimed by this run' -and $log -notmatch 'DRY RUN')

    $slack.Kill(); $slack.WaitForExit(); $slack = $null
    $run = Invoke-Cleaner $root '--deep', '--no-system', '--no-pause'
    Check 'deep run exits cleanly' ($run.Code -eq 0 -and $run.Text -match '\[11/11\]')
    Compare-Removed 'deep run' $before (Get-Files $root) ($Normal + $DeepOnly + $SlackCache)

    foreach ($lock in $locks) { $lock.Dispose() }
    $locks = @()

    # A fresh profile whose LOCALAPPDATA is itself behind a junction still works.
    $second = New-Profile 'second'
    $before = @(Get-Files $second)
    New-Link '/j' "$Base\moved" $second
    $run = Invoke-Cleaner "$Base\moved" '-NoSystem', '-NoPause', '-Deep'
    $unlocked = "$Local\npm-cache\_cacache\locked\open.bin", "$Local\Temp\open folder\old.tmp", "$Local\Temp\open folder\locked.tmp", "$Local\Temp\shared.tmp"
    Compare-Removed 'deep run in a moved profile, nothing open' $before (Get-Files $second) ($Normal + $DeepOnly + $SlackCache + $unlocked)

    $run = Invoke-Cleaner 'C:\' '-NoSystem', '-NoPause'
    Check 'an unusable profile path stops the script' ($run.Code -eq 1)

    # The runner account is an administrator, so these steps run without UAC.
    $windows = $env:SystemRoot
    $stamp = 'cc-test-' + [guid]::NewGuid().ToString('N').Substring(0, 6)
    $wer = "$env:ProgramData\Microsoft\Windows\WER\ReportArchive"
    $old = @("$windows\Temp\$stamp old\x.tmp", "$windows\Minidump\$stamp-old.dmp", "$wer\$stamp-old\Report.wer")
    $new = @("$windows\Temp\$stamp new\x.tmp", "$windows\Minidump\$stamp-new.dmp", "$wer\$stamp-new\Report.wer",
        "$windows\Prefetch\$stamp.pf", "$windows\SoftwareDistribution\DataStore\$stamp", "$windows\Logs\$stamp.log")
    $download = "$windows\SoftwareDistribution\Download\$stamp\x.cab"
    foreach ($file in $old) { Add-File $file 30 }
    foreach ($file in $new + $download) { Add-File $file }
    foreach ($file in "$windows\Prefetch\$stamp.pf", "$windows\Logs\$stamp.log") { Set-Age $file 30 }
    foreach ($dir in "$windows\Temp\$stamp old", "$wer\$stamp-old") { Set-Age $dir 30 }

    $run = Invoke-Cleaner $root '-SystemOnly', '-DryRun', '-NoPause'
    Check 'system dry run keeps every file' (-not @($old + $new + $download | Where-Object { -not [IO.File]::Exists($_) }).Count)
    $running = @(Get-Service wuauserv, bits | Where-Object Status -eq 'Running' | ForEach-Object Name)
    $run = Invoke-Cleaner $root '-SystemOnly', '-NoPause'
    Check 'system run exits cleanly' ($run.Code -eq 0 -and $run.Text -match '\[3/3\]' -and $run.Text -notmatch 'reported problems')
    Check 'old system files are gone' (-not @($old | Where-Object { [IO.File]::Exists($_) }).Count)
    Check 'new and unrelated system files stay' (-not @($new | Where-Object { -not [IO.File]::Exists($_) }).Count)
    if ($run.Text -match 'Update downloads: an update') {
        Check 'update downloads stay while an update is pending' ([IO.File]::Exists($download))
    } else {
        Check 'update downloads are gone' (-not [IO.File]::Exists($download))
    }
    $stoppedNow = @($running | Where-Object { (Get-Service $_).Status -notin 'Running', 'StartPending' })
    Check 'update services run again' (-not $stoppedNow.Count)

    & (Get-Command $Shell).Source -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\windows-worker.ps1" $Script
    Check 'administrator prompt and worker' ($LASTEXITCODE -eq 0)

    # install.ps1 takes the Start menu folder from Windows, not from a variable.
    $env:LOCALAPPDATA = "$root\$Local"
    & "$Folder\install.cmd" -NoPause
    $menu = Join-Path ([Environment]::GetFolderPath('Programs')) 'Clean Caches'
    $links = @(Get-ChildItem -LiteralPath $menu -Filter *.lnk)
    $target = (New-Object -ComObject WScript.Shell).CreateShortcut("$menu\Clean Cache Preview (No Deleting).lnk")
    Check 'install adds four shortcuts' ($links.Count -eq 4)
    Check 'the preview shortcut starts a dry run' ($target.Arguments -eq '--dry-run' -and (Test-Path -LiteralPath $target.TargetPath))
    $text = & $target.TargetPath --help | Out-String
    Check 'the installed copy starts' ($LASTEXITCODE -eq 0 -and $text -match 'Usage:')
    & "$Folder\install.cmd" --uninstall --no-pause
    Check 'uninstall removes the program and shortcuts' (-not (Test-Path -LiteralPath $menu) -and -not (Test-Path -LiteralPath "$root\$Local\Programs\clean-caches"))
} finally {
    foreach ($lock in $locks) { $lock.Dispose() }
    if ($slack) { $slack.Kill() }
}

if ($script:Failures) { Write-Host "$($script:Failures) check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'All checks passed'
exit 0
