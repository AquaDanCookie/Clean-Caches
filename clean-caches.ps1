# clean-caches: narrated cache cleaner for Windows 10 and 11
#
# Removes only files that applications rebuild or download again on their own.
# Runs in Windows PowerShell 5.1 and PowerShell 7. The Linux version is the
# bash script named clean-caches.
#
# Arguments are read from $args because a param() block would let PowerShell
# drop a mistyped --dry-run without an error. Unknown options stop the script.

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

$Usage = @'
clean-caches: narrated cache cleaner for Windows 10 and 11

Removes only files that applications rebuild or download again on their own.
Documents, downloads, settings and installed programs are never touched.

Usage:
  clean-caches               clean your caches, then offer the Windows steps
  clean-caches -DryRun       show what would be removed, delete nothing
  clean-caches -NoSystem     never ask for administrator rights
  clean-caches -SystemOnly   only the steps that need administrator rights
                             (Windows temp files, update downloads, crash dumps)
  clean-caches -Deep         also clear GPU shader caches and a few caches that
                             are slow to rebuild; the next game, build or app
                             launch is slower while they come back
  clean-caches -NoPause      do not wait for Enter at the end

The Linux spellings work too: --dry-run, --no-system, --system-only, --deep,
--no-pause, -n, --help.
'@

if ([Environment]::OSVersion.Platform -ne 'Win32NT') {
    Write-Host 'This is the Windows version. On Linux, run the clean-caches script instead.'
    exit 1
}

$ScriptPath = $PSCommandPath
$DryRun = $false
$NoPause = $false
$NoSystem = $false
$SystemOnly = $false
$Deep = $false
$WorkerPipe = ''

# powershell -File silently drops a last argument that ends in a colon, so
# "-DryRun:" would arrive here as a run without any options.
foreach ($word in [Environment]::GetCommandLineArgs()) {
    if ($word -match '^-.*:\z') { Write-Host "Unknown option: $word (try --help)"; exit 2 }
}

for ($i = 0; $i -lt $args.Count; $i++) {
    $option = [string]$args[$i]
    $name = ''
    if ($option -match '^--?([A-Za-z?][A-Za-z-]*)\z') { $name = $Matches[1].Replace('-', '') }
    switch ($name) {
        { $_ -in 'dryrun', 'n' } { $DryRun = $true; break }
        'nopause' { $NoPause = $true; break }
        'nosystem' { $NoSystem = $true; break }
        'systemonly' { $SystemOnly = $true; break }
        'deep' { $Deep = $true; break }
        { $_ -in 'help', 'h', '?' } { Write-Host $Usage; exit 0 }
        'systemworker' {
            # Internal: how the script starts its own elevated half.
            $i++
            if ($i -lt $args.Count) { $WorkerPipe = [string]$args[$i] }
            if ($WorkerPipe -notmatch '^clean-caches-[0-9a-f]{32}\z') { exit 2 }
            break
        }
        default { Write-Host "Unknown option: $option (try --help)"; exit 2 }
    }
}

if ($NoSystem -and $SystemOnly) {
    Write-Host '-NoSystem and -SystemOnly contradict each other.' -ForegroundColor Red
    exit 2
}

# Every file is opened first and deleted through that handle, after Windows has
# confirmed the handle's real path. A junction swapped in halfway through can
# therefore not redirect a delete. Remove-Item -Recurse has no such check, and
# in PowerShell 5.1 it can follow junctions and stops at long paths.
$NativeSource = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace CleanCaches
{
    public sealed class Tally
    {
        public string State = "ok"; // ok, missing, link or denied
        public long Freed;
        public long Left;
        public int Removed;
        public int Skipped;
        public int Recent;
        public int Shared;
    }

    public static class Disk
    {
        const uint DeleteAccess = 0x00010000;
        const uint ReadAttributes = 0x80;
        const uint OpenExisting = 3;
        const uint BackupSemantics = 0x02000000;
        const uint OpenReparsePoint = 0x00200000;
        const uint ShareAll = 7;
        const uint DirectoryFlag = 0x10;
        const uint ReparseFlag = 0x400;
        const int MaxDepth = 400;

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct FindData
        {
            public uint Attributes;
            public uint CreatedLow, CreatedHigh;
            public uint AccessedLow, AccessedHigh;
            public uint WrittenLow, WrittenHigh;
            public uint SizeHigh, SizeLow;
            public uint Reserved0, Reserved1;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string ShortName;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct StandardInfo
        {
            public long AllocationSize;
            public long EndOfFile;
            public uint Links;
            public byte DeletePending;
            public byte IsDirectory;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct HandleInfo
        {
            public uint Attributes;
            public uint CreatedLow, CreatedHigh;
            public uint AccessedLow, AccessedHigh;
            public uint WrittenLow, WrittenHigh;
            public uint Volume;
            public uint SizeHigh, SizeLow;
            public uint Links;
            public uint IndexHigh, IndexLow;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
        static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
        static extern uint GetFinalPathNameByHandleW(SafeFileHandle handle, StringBuilder path, uint size, uint flags);

        [DllImport("kernel32.dll", SetLastError = true, ExactSpelling = true)]
        static extern bool GetFileInformationByHandle(SafeFileHandle handle, out HandleInfo info);

        [DllImport("kernel32.dll", SetLastError = true, ExactSpelling = true)]
        static extern bool GetFileInformationByHandleEx(SafeFileHandle handle, int kind, out StandardInfo info, uint size);

        [DllImport("kernel32.dll", SetLastError = true, ExactSpelling = true)]
        static extern bool SetFileInformationByHandle(SafeFileHandle handle, int kind, ref uint info, uint size);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
        static extern IntPtr FindFirstFileExW(string pattern, int level, out FindData data, int search, IntPtr filter, uint flags);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
        static extern bool FindNextFileW(IntPtr find, out FindData data);

        [DllImport("kernel32.dll", ExactSpelling = true)]
        static extern bool FindClose(IntPtr find);

        sealed class Entry
        {
            public string Name;
            public uint Attributes;
            public long Newest;
            public long Size;
            public bool IsDirectory { get { return (Attributes & DirectoryFlag) != 0; } }
            public bool IsLink { get { return (Attributes & ReparseFlag) != 0; } }
        }

        sealed class Run
        {
            public Tally Tally = new Tally();
            public bool DryRun;
            public Dictionary<string, uint> Links = new Dictionary<string, uint>();
        }

        enum Age { Old, Recent, Busy }

        static string Long(string path)
        {
            if (path.StartsWith(@"\\?\", StringComparison.Ordinal)) return path;
            if (path.StartsWith(@"\\", StringComparison.Ordinal)) return @"\\?\UNC\" + path.Substring(2);
            return @"\\?\" + path;
        }

        static bool Same(string a, string b)
        {
            return a != null && b != null && string.Equals(a, b, StringComparison.OrdinalIgnoreCase);
        }

        static SafeFileHandle Open(string path, uint access, uint share, bool followLinks)
        {
            return CreateFileW(Long(path), access, share, IntPtr.Zero, OpenExisting,
                BackupSemantics | (followLinks ? 0 : OpenReparsePoint), IntPtr.Zero);
        }

        // Device form (\Device\HarddiskVolume3\...), which also works on drives
        // without a letter.
        static string RealPath(SafeFileHandle handle)
        {
            StringBuilder text = new StringBuilder(1024);
            uint length = GetFinalPathNameByHandleW(handle, text, (uint)text.Capacity, 2);
            if (length > text.Capacity)
            {
                text = new StringBuilder((int)length + 1);
                length = GetFinalPathNameByHandleW(handle, text, (uint)text.Capacity, 2);
            }
            return length == 0 || length > text.Capacity ? null : text.ToString().TrimEnd('\\');
        }

        static string Resolve(string path, out int error)
        {
            using (SafeFileHandle handle = Open(path, ReadAttributes, ShareAll, true))
            {
                error = handle.IsInvalid ? Marshal.GetLastWin32Error() : 0;
                return handle.IsInvalid ? null : RealPath(handle);
            }
        }

        public static string Resolve(string path)
        {
            int error;
            return Resolve(path, out error);
        }

        static long Join(uint high, uint low) { return ((long)high << 32) | low; }

        static List<Entry> List(string directory)
        {
            FindData data;
            IntPtr find = FindFirstFileExW(Long(directory) + @"\*", 1, out data, 0, IntPtr.Zero, 2);
            if (find == new IntPtr(-1)) return Marshal.GetLastWin32Error() == 2 ? new List<Entry>() : null;
            List<Entry> entries = new List<Entry>();
            try
            {
                do
                {
                    if (data.Name == "." || data.Name == "..") continue;
                    Entry entry = new Entry();
                    entry.Name = data.Name;
                    entry.Attributes = data.Attributes;
                    entry.Size = Join(data.SizeHigh, data.SizeLow);
                    entry.Newest = Math.Max(Join(data.CreatedHigh, data.CreatedLow), Join(data.WrittenHigh, data.WrittenLow));
                    entries.Add(entry);
                } while (FindNextFileW(find, out data));
            }
            finally { FindClose(find); }
            return entries;
        }

        static bool IsRealDirectory(string path, string real)
        {
            using (SafeFileHandle handle = Open(path, ReadAttributes, ShareAll, false))
            {
                HandleInfo info;
                return !handle.IsInvalid && Same(RealPath(handle), real)
                    && GetFileInformationByHandle(handle, out info)
                    && (info.Attributes & DirectoryFlag) != 0 && (info.Attributes & ReparseFlag) == 0;
            }
        }

        // Zero sharing makes the open fail while any program has the file open.
        static bool IsUnused(string path)
        {
            using (SafeFileHandle handle = Open(path, DeleteAccess | ReadAttributes, 0, false))
                return !handle.IsInvalid;
        }

        static Age AgeOf(string path, Entry entry, long cutoff, int depth)
        {
            if (entry.Newest > cutoff) return Age.Recent;
            if (entry.IsLink) return Age.Old;
            if (!entry.IsDirectory) return IsUnused(path) ? Age.Old : Age.Busy;
            List<Entry> children = depth < MaxDepth ? List(path) : null;
            if (children == null) return Age.Busy;
            foreach (Entry child in children)
            {
                Age age = AgeOf(path + "\\" + child.Name, child, cutoff, depth + 1);
                if (age != Age.Old) return age;
            }
            return Age.Old;
        }

        static bool Remove(string path, string real, Entry entry, int depth, Run run)
        {
            if (entry.IsDirectory && !entry.IsLink)
            {
                List<Entry> children = depth < MaxDepth && IsRealDirectory(path, real) ? List(path) : null;
                if (children == null) { run.Tally.Skipped++; return false; }
                bool emptied = true;
                foreach (Entry child in children)
                    emptied &= Remove(path + "\\" + child.Name, real + "\\" + child.Name, child, depth + 1, run);
                if (!emptied) return false;
            }
            bool done = run.DryRun ? Count(path, entry, run) : Delete(path, real, entry, run.Tally);
            if (done) run.Tally.Removed++;
            else { run.Tally.Skipped++; run.Tally.Left += entry.Size; }
            return done;
        }

        static bool Delete(string path, string real, Entry entry, Tally tally)
        {
            using (SafeFileHandle handle = Open(path, DeleteAccess | ReadAttributes, entry.IsDirectory ? ShareAll : 0, false))
            {
                StandardInfo info;
                if (handle.IsInvalid || !Same(RealPath(handle), real)) return false;
                if (!GetFileInformationByHandleEx(handle, 1, out info, (uint)Marshal.SizeOf(typeof(StandardInfo)))) return false;
                if (!MarkDeleted(handle)) return false;
                if (entry.IsDirectory) return true;
                // Space comes back only when the last hard link goes.
                if (info.Links <= 1) tally.Freed += info.AllocationSize; else tally.Shared++;
                return true;
            }
        }

        static bool MarkDeleted(SafeFileHandle handle)
        {
            uint flags = 0x13; // delete, POSIX semantics, ignore the read-only attribute
            if (SetFileInformationByHandle(handle, 21, ref flags, 4)) return true;
            int error = Marshal.GetLastWin32Error();
            if (error != 1 && error != 50 && error != 87) return false;
            // Windows 10 before 1809, and drives that are not NTFS.
            uint delete = 1;
            return SetFileInformationByHandle(handle, 4, ref delete, 4);
        }

        static bool Count(string path, Entry entry, Run run)
        {
            if (entry.IsDirectory) return true;
            using (SafeFileHandle handle = Open(path, ReadAttributes, ShareAll, false))
            {
                StandardInfo info;
                if (handle.IsInvalid) return false;
                if (!GetFileInformationByHandleEx(handle, 1, out info, (uint)Marshal.SizeOf(typeof(StandardInfo)))) return false;
                if (info.Links > 1)
                {
                    HandleInfo id;
                    if (!GetFileInformationByHandle(handle, out id)) return false;
                    string key = id.Volume + ":" + id.IndexHigh + ":" + id.IndexLow;
                    uint seen;
                    run.Links.TryGetValue(key, out seen);
                    run.Links[key] = ++seen;
                    if (seen < info.Links) { run.Tally.Shared++; return true; }
                }
                run.Tally.Freed += info.AllocationSize;
                return true;
            }
        }

        // Empties root\relative and keeps the folder itself, so its permissions
        // survive. With minAgeDays, an item goes only if everything in it is
        // that old and no program has any of it open.
        public static Tally Clean(string root, string relative, int minAgeDays, bool dryRun)
        {
            Run run = new Run();
            run.DryRun = dryRun;
            Tally tally = run.Tally;
            string path = root.TrimEnd('\\') + "\\" + relative;
            int error;
            string real = Resolve(path, out error);
            if (real == null)
            {
                tally.State = error == 2 || error == 3 ? "missing" : "denied";
                return tally;
            }
            string rootReal = Resolve(root.TrimEnd('\\') + "\\");
            if (rootReal == null || !Same(real, rootReal + "\\" + relative))
            {
                tally.State = "link";
                return tally;
            }

            List<Entry> entries;
            if (IsRealDirectory(path, real)) entries = List(path);
            else
            {
                int slash = path.LastIndexOf('\\');
                string name = path.Substring(slash + 1);
                path = path.Substring(0, slash);
                real = real.Substring(0, real.LastIndexOf('\\'));
                entries = List(path);
                if (entries != null) entries.RemoveAll(delegate(Entry e) { return e.IsDirectory || !Same(e.Name, name); });
            }
            if (entries == null) { tally.State = "denied"; return tally; }

            long cutoff = DateTime.UtcNow.AddDays(-minAgeDays).ToFileTimeUtc();
            foreach (Entry entry in entries)
            {
                string child = path + "\\" + entry.Name;
                if (minAgeDays > 0)
                {
                    Age age = AgeOf(child, entry, cutoff, 0);
                    if (age == Age.Recent) { tally.Recent++; continue; }
                    if (age == Age.Busy) { tally.Skipped++; tally.Left += entry.Size; continue; }
                }
                Remove(child, real + "\\" + entry.Name, entry, 0, run);
            }
            return tally;
        }

        public static long Measure(string root, string relative)
        {
            return Clean(root, relative, 0, true).Freed;
        }
    }
}
'@

if (-not ('CleanCaches.Disk' -as [type])) {
    try {
        Add-Type -TypeDefinition $NativeSource -Language CSharp
    } catch {
        Write-Host 'PowerShell could not load the delete helper, so nothing was cleaned:' -ForegroundColor Red
        Write-Host $_.Exception.Message
        exit 1
    }
}

$script:Step = 0
$script:TotalSteps = 0
$script:FreedBytes = [long]0
$script:HadError = $false
$script:Missing = @()
$script:Processes = $null
$script:LogWriter = $null
$script:PipeWriter = $null

$Rule = [string][char]0x2500 * 62
$Tick = [string][char]0x221A
$Dot = [string][char]0xB7

# The whole cleaner may only touch paths that match one of these from start to
# end. The first word stands for a root folder, see Get-Roots.
$ChromiumLeaf = '(Cache|Code Cache|GPUCache)'
$ChromiumProfile = '(Default|Guest Profile|Profile [^\\]+)'
$AllowedPaths = @(
    'Local\\Microsoft\\Windows\\Explorer\\(thumbcache|iconcache)_[^\\]+\.db'
    'Local\\IconCache\.db'
    "Local\\(Microsoft\\Edge|Google\\Chrome|Chromium|BraveSoftware\\Brave-Browser|Vivaldi)\\User Data\\$ChromiumProfile\\$ChromiumLeaf"
    "(Local|Roaming)\\Opera Software\\Opera (GX )?Stable\\($ChromiumProfile\\)?$ChromiumLeaf"
    'Local\\(Mozilla\\Firefox|librewolf)\\Profiles\\[^\\]+\\(cache2|startupCache)'
    'Local\\Packages\\Mozilla\.Firefox_n80bbvh6b1yt2\\LocalCache\\Local\\Mozilla\\Firefox\\Profiles\\[^\\]+\\(cache2|startupCache)'
    'Local\\(Packages\\SpotifyAB\.SpotifyMusic_zpdnekdrzrea0\\LocalCache\\)?Spotify\\Data'
    "Local\\(Packages\\SpotifyAB\.SpotifyMusic_zpdnekdrzrea0\\LocalCache\\)?Spotify\\(Browser|Default)\\$ChromiumLeaf"
    'Roaming\\vlc\\art'
    "Roaming\\(discord|discordptb|discordcanary|Slack|Microsoft\\Teams)\\$ChromiumLeaf"
    "Local\\Packages\\91750D7E\.Slack_8she8kybcnzg4\\LocalCache\\Roaming\\Slack\\$ChromiumLeaf"
    "Local\\Packages\\MSTeams_8wekyb3d8bbwe\\LocalCache\\Microsoft\\MSTeams\\EBWebView\\(Default|WV2Profile_[^\\]+)\\$ChromiumLeaf"
    'Local\\npm-cache\\(_cacache|_npx)'
    'Local\\(pnpm-cache|go-build|zig|electron\\Cache|electron-builder\\Cache|Cypress\\Cache)'
    'Local\\(Yarn\\Cache|node-gyp\\Cache|pip\\Cache|uv\\cache|NuGet\\v3-cache)'
    'Local\\deno\\(deps|remote|gen|npm|registries)'
    'Home\\\.bun\\install\\cache'
    'Home\\\.cargo\\(registry\\cache|registry\\src|git\\checkouts)'
    'Home\\(scoop\\cache|\.chocolatey\\http-cache)'
    'Local\\Temp(\\(chocolatey|WinGet))?'
    "Local\\Steam\\htmlcache\\(Default\\)?$ChromiumLeaf"
    'Local\\CrashDumps'
    'Local\\Microsoft\\Windows\\WER\\(ReportArchive|ReportQueue)'
    'Local\\(D3DSCache|NVIDIA\\DXCache|NVIDIA\\GLCache|NVIDIA Corporation\\NV_Cache)'
    'Local\\AMD\\(DxCache|DxcCache|GLCache|VkCache)'
    'LocalLow\\(NVIDIA\\PerDriverVersion\\DXCache|Intel\\ShaderCache)'
    'Local\\(ms-playwright|lm-studio-updater)'
    'Home\\\.gradle\\caches'
    'Windows\\(Temp|Minidump|MEMORY\.DMP|SoftwareDistribution\\Download)'
    'ProgramData\\Microsoft\\Windows\\WER\\(ReportArchive|ReportQueue)'
)

$DeepCaches = @(
    @{ Label = 'DirectX shaders'; Specs = @('Local\D3DSCache') }
    @{ Label = 'NVIDIA shaders'; Specs = @('Local\NVIDIA\DXCache', 'Local\NVIDIA\GLCache',
            'Local\NVIDIA Corporation\NV_Cache', 'LocalLow\NVIDIA\PerDriverVersion\DXCache') }
    @{ Label = 'AMD shaders'; Specs = @('Local\AMD\DxCache', 'Local\AMD\DxcCache', 'Local\AMD\GLCache', 'Local\AMD\VkCache') }
    @{ Label = 'Intel shaders'; Specs = @('LocalLow\Intel\ShaderCache') }
    @{ Label = 'Gradle'; Specs = @('Home\.gradle\caches'); Process = @('gradle'); CommandLine = 'gradle' }
    @{ Label = 'Playwright browsers'; Specs = @('Local\ms-playwright'); CommandLine = 'ms-playwright' }
    @{ Label = 'LM Studio updater'; Specs = @('Local\lm-studio-updater'); Process = @('LM Studio') }
)

function Get-UserFolder([string]$Name) {
    $value = [Environment]::GetEnvironmentVariable($Name)
    if (-not $value -or $value -notmatch '^([A-Za-z]:\\|\\\\[^\\?.])') { return $null }
    $full = [IO.Path]::GetFullPath($value).TrimEnd('\')
    # A drive root here would turn Local\Temp into C:\Temp.
    if ([IO.Path]::GetPathRoot($full).TrimEnd('\') -eq $full) { return $null }
    if (-not [IO.Directory]::Exists($full)) { return $null }
    $full
}

function Get-Roots([bool]$WithUser) {
    # GetFolderPath asks Windows, so a changed variable cannot move the folders
    # that the elevated steps work in.
    $found = @{
        Windows     = [Environment]::GetFolderPath('Windows')
        ProgramData = [Environment]::GetFolderPath('CommonApplicationData')
    }
    if ($WithUser) {
        $found.Local = Get-UserFolder 'LOCALAPPDATA'
        $found.Roaming = Get-UserFolder 'APPDATA'
        $found.Home = Get-UserFolder 'USERPROFILE'
        if ($found.Home) { $found.LocalLow = $found.Home + '\AppData\LocalLow' }
    }
    $found
}

function Format-Size([double]$Bytes) {
    $culture = [Globalization.CultureInfo]::InvariantCulture
    foreach ($unit in 'B', 'KB', 'MB', 'GB') {
        if ($Bytes -lt 1024 -or $unit -eq 'GB') {
            $format = if ($unit -eq 'B') { '0' } else { '0.0' }
            return $Bytes.ToString($format, $culture) + " $unit"
        }
        $Bytes /= 1024
    }
}

# Takes text and colour in pairs, and logs the line without the colours.
function Write-Screen {
    $plain = ''
    for ($n = 0; $n -lt $args.Count; $n += 2) {
        $plain += $args[$n]
        if ($args[$n + 1]) { Write-Host $args[$n] -NoNewline -ForegroundColor $args[$n + 1] }
        else { Write-Host $args[$n] -NoNewline }
    }
    Write-Host ''
    if ($script:LogWriter) { $script:LogWriter.WriteLine($plain) }
}

function Show-Record([string]$Kind, [string]$Text, [string]$More) {
    switch ($Kind) {
        'banner' {
            $script:Step++
            Write-Screen '' ''
            Write-Screen $Rule 'DarkGray'
            Write-Screen " [$($script:Step)/$($script:TotalSteps)] " 'Cyan' $Text 'White'
            if ($More) { Write-Screen " $More" 'DarkGray' }
            Write-Screen $Rule 'DarkGray'
        }
        'note' { Write-Screen "   $Dot " 'DarkGray' $Text '' }
        'good' { Write-Screen "   $Tick " 'Green' $Text '' }
        'warn' { Write-Screen '   ! ' 'Yellow' $Text '' }
        'fail' { Write-Screen '   x ' 'Red' $Text ''; $script:HadError = $true }
        'freed' { $script:FreedBytes += [long]$Text }
    }
}

# The elevated half has no window of its own. It sends these records to the
# script that started it.
function Write-Record([string]$Kind, [string]$Text, [string]$More = '') {
    if ($script:PipeWriter) {
        $script:PipeWriter.WriteLine((($Kind, $Text, $More) -replace '[\x00-\x1f]', ' ') -join "`t")
    } else {
        Show-Record $Kind $Text $More
    }
}

function Write-Missing {
    if ($script:Missing.Count) { Write-Record 'note' ('not present: ' + ($script:Missing -join ', ')) }
    $script:Missing = @()
}

function Show-Banner([string]$Title, [string]$Subtitle) {
    Write-Missing
    $script:Processes = $null
    Write-Record 'banner' $Title $Subtitle
}

function Test-Allowed([string]$Path) {
    if ($Path -match '(^|\\)\.{1,2}(\\|\z)' -or $Path -match '[/*?]') { return $false }
    foreach ($allowed in $AllowedPaths) {
        if ($Path -match "^(?:$allowed)\z") { return $true }
    }
    $false
}

# Turns 'Local\Vivaldi\User Data\Profile *\Cache' into the paths that exist.
# The first word stays as it is.
function Expand-Spec([string]$Spec) {
    $key, $rest = $Spec -split '\\', 2
    $root = $Roots[$key]
    if (-not $root) { return }
    $found = @('')
    foreach ($part in $rest -split '\\') {
        $next = @()
        foreach ($base in $found) {
            $folder = $root + $base
            if ($part.Contains('*')) {
                try {
                    foreach ($hit in [IO.Directory]::GetFileSystemEntries($folder, $part)) {
                        $next += $base + '\' + [IO.Path]::GetFileName($hit)
                    }
                } catch { Write-Debug "cannot list $folder" }
            } elseif ([IO.Directory]::Exists("$folder\$part") -or [IO.File]::Exists("$folder\$part")) {
                $next += "$base\$part"
            }
        }
        $found = $next
    }
    foreach ($relative in $found) { $key + $relative }
}

function Measure-Spec([string]$Spec) {
    $sum = [long]0
    foreach ($path in @(Expand-Spec $Spec)) {
        $key, $relative = $path -split '\\', 2
        $sum += [CleanCaches.Disk]::Measure($Roots[$key], $relative)
    }
    $sum
}

# True when the app may be running, and also when the process list is unreadable.
function Test-AppOpen([string[]]$Names, [string]$CommandLine) {
    if (-not $Names -and -not $CommandLine) { return $false }
    if ($null -eq $script:Processes) {
        try {
            $script:Processes = @(Get-CimInstance Win32_Process -Property Name, CommandLine, ProcessId)
        } catch {
            Write-Record 'warn' 'could not read the list of running programs, so caches that need the check are skipped'
            $script:Processes = @()
        }
    }
    if (-not $script:Processes.Count) { return $true }
    foreach ($process in $script:Processes) {
        if ($process.ProcessId -eq $PID) { continue }
        if ($Names -and [IO.Path]::GetFileNameWithoutExtension($process.Name) -in $Names) { return $true }
        if ($CommandLine -and $process.CommandLine -match $CommandLine) { return $true }
    }
    $false
}

# Empties cache folders and reports one line per app. -Process and -CommandLine
# name the programs that must be closed first: an open app holds these files,
# and deleting them under it can corrupt its cache index.
function Clear-App {
    param(
        [string]$Label, [string[]]$Specs, [string[]]$Process = @(),
        [string]$CommandLine = '', [int]$OlderThan = 0
    )
    $paths = @($Specs | ForEach-Object { Expand-Spec $_ })
    if (-not $paths.Count) { $script:Missing += $Label; return }

    if (Test-AppOpen $Process $CommandLine) {
        $size = [long]0
        foreach ($path in $paths) { $size += Measure-Spec $path }
        if ($size) { Write-Record 'warn' "$Label is open, so its $(Format-Size $size) was skipped. Close it and run again." }
        else { Write-Record 'note' "${Label}: already empty" }
        return
    }

    $freed = [long]0; $left = [long]0; $removed = 0; $skipped = 0; $recent = 0; $shared = 0; $cleaned = $false
    foreach ($path in $paths) {
        if (-not (Test-Allowed $path)) {
            Write-Record 'fail' "refusing to delete $path (not on the cache list)"
            continue
        }
        $key, $relative = $path -split '\\', 2
        $tally = [CleanCaches.Disk]::Clean($Roots[$key], $relative, $OlderThan, $DryRun)
        if ($tally.State -eq 'link') {
            Write-Record 'warn' "${Label}: $relative is a link to another place, so it was left alone"
        } elseif ($tally.State -eq 'denied') {
            Write-Record 'note' "${Label}: Windows does not let this account look inside"
        } elseif ($tally.State -eq 'ok') {
            $cleaned = $true
            $freed += $tally.Freed; $left += $tally.Left; $removed += $tally.Removed
            $skipped += $tally.Skipped; $recent += $tally.Recent; $shared += $tally.Shared
        }
    }
    if (-not $cleaned) { return }
    Write-Record 'freed' $freed

    $tail = ''
    if ($skipped) { $tail = ", skipped $skipped in use or protected" }
    if ($skipped -and $left) { $tail += " ($(Format-Size $left))" }
    if ($freed) {
        if ($DryRun) { Write-Record 'note' "${Label}: would free $(Format-Size $freed)$tail" }
        else { Write-Record 'good' "${Label}: freed $(Format-Size $freed)$tail" }
    } elseif ($shared) {
        Write-Record 'note' "${Label}: its files are shared with other folders, so this frees nothing$tail"
    } elseif ($skipped) {
        Write-Record 'warn' "${Label}: nothing freed$tail"
    } elseif ($recent) {
        Write-Record 'note' "${Label}: nothing older than $OlderThan days"
    } elseif ($removed) {
        Write-Record 'note' "${Label}: only empty files and folders"
    } else {
        Write-Record 'note' "${Label}: already empty"
    }
}

function Get-ChromiumSpecs([string[]]$Folders) {
    foreach ($folder in $Folders) {
        foreach ($leaf in 'Cache', 'Code Cache', 'GPUCache') { "$folder\$leaf" }
    }
}

function Get-RecycleBins {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    foreach ($drive in [IO.DriveInfo]::GetDrives()) {
        if ($drive.DriveType -notin 'Fixed', 'Removable' -or -not $drive.IsReady) { continue }
        $folder = '$Recycle.Bin\' + $sid
        if (-not [IO.Directory]::Exists($drive.Name + $folder)) { continue }
        @{
            Items = [IO.Directory]::GetFileSystemEntries($drive.Name + $folder, '$R*').Count
            Size  = [CleanCaches.Disk]::Measure($drive.Name, $folder)
        }
    }
}

function Step-RecycleBin {
    Show-Banner 'Recycle Bin' 'Deleted files on every drive. Emptying it is permanent.'
    $items = 0; $size = [long]0
    foreach ($bin in @(Get-RecycleBins)) { $items += $bin.Items; $size += $bin.Size }
    if (-not $items) { Write-Record 'note' 'already empty'; return }
    if ($DryRun) {
        Write-Record 'note' "would free $(Format-Size $size) in $items item(s)"
        Write-Record 'freed' $size
        return
    }
    Clear-RecycleBin -Force -ErrorAction SilentlyContinue
    $itemsLeft = 0; $sizeLeft = [long]0
    foreach ($bin in @(Get-RecycleBins)) { $itemsLeft += $bin.Items; $sizeLeft += $bin.Size }
    $freed = [Math]::Max([long]0, $size - $sizeLeft)
    Write-Record 'freed' $freed
    if ($itemsLeft) { Write-Record 'warn' "freed $(Format-Size $freed), Windows kept $itemsLeft item(s)" }
    else { Write-Record 'good' "emptied, freed $(Format-Size $freed)" }
}

function Step-Thumbnails {
    Show-Banner 'Thumbnail and icon cache' 'Regenerated by Explorer. Files it has open are skipped.'
    Clear-App 'Thumbnails' @('Local\Microsoft\Windows\Explorer\thumbcache_*.db')
    Clear-App 'Icons' @('Local\Microsoft\Windows\Explorer\iconcache_*.db', 'Local\IconCache.db')
}

function Step-Browsers {
    Show-Banner 'Browser caches' 'Web page data only. Profiles, logins and site storage are not touched.'
    $browsers = @(
        @('Edge', 'msedge', 'Microsoft\Edge'), @('Chrome', 'chrome', 'Google\Chrome'),
        @('Chromium', 'chrome', 'Chromium'), @('Brave', 'brave', 'BraveSoftware\Brave-Browser'),
        @('Vivaldi', 'vivaldi', 'Vivaldi')
    )
    foreach ($browser in $browsers) {
        $data = "Local\$($browser[2])\User Data"
        Clear-App $browser[0] -Process $browser[1] -Specs (Get-ChromiumSpecs "$data\Default", "$data\Profile *", "$data\Guest Profile")
    }
    $folders = foreach ($root in 'Local', 'Roaming') {
        foreach ($edition in 'Opera Stable', 'Opera GX Stable') {
            $data = "$root\Opera Software\$edition"
            $data, "$data\Default", "$data\Profile *"
        }
    }
    Clear-App 'Opera' -Process 'opera' -Specs (Get-ChromiumSpecs $folders)
    $store = 'Local\Packages\Mozilla.Firefox_n80bbvh6b1yt2\LocalCache\Local\Mozilla\Firefox\Profiles\*'
    Clear-App 'Firefox' -Process 'firefox' -Specs @(
        'Local\Mozilla\Firefox\Profiles\*\cache2', 'Local\Mozilla\Firefox\Profiles\*\startupCache',
        "$store\cache2", "$store\startupCache")
    Clear-App 'LibreWolf' -Process 'librewolf' -Specs @(
        'Local\librewolf\Profiles\*\cache2', 'Local\librewolf\Profiles\*\startupCache')
}

function Step-Media {
    Show-Banner 'Media app caches' "Spotify's web and song caches, VLC cover art"
    # Offline downloads live in Spotify\Storage, which is not on the list.
    $specs = foreach ($base in 'Local\Spotify', 'Local\Packages\SpotifyAB.SpotifyMusic_zpdnekdrzrea0\LocalCache\Spotify') {
        "$base\Data"
        Get-ChromiumSpecs "$base\Browser", "$base\Default"
    }
    Clear-App 'Spotify' -Process 'Spotify' -Specs $specs
    Clear-App 'VLC' -Process 'vlc' -Specs @('Roaming\vlc\art')
}

function Step-Chat {
    Show-Banner 'Chat app caches' 'Images and web data, fetched again when you scroll. You stay signed in.'
    Clear-App 'Discord' -Process 'Discord', 'DiscordPTB', 'DiscordCanary' -Specs (
        Get-ChromiumSpecs 'Roaming\discord', 'Roaming\discordptb', 'Roaming\discordcanary')
    Clear-App 'Slack' -Process 'slack' -Specs (
        Get-ChromiumSpecs 'Roaming\Slack', 'Local\Packages\91750D7E.Slack_8she8kybcnzg4\LocalCache\Roaming\Slack')
    $view = 'Local\Packages\MSTeams_8wekyb3d8bbwe\LocalCache\Microsoft\MSTeams\EBWebView'
    Clear-App 'Teams' -Process 'Teams', 'ms-teams' -Specs (
        Get-ChromiumSpecs 'Roaming\Microsoft\Teams', "$view\Default", "$view\WV2Profile_*")
}

function Step-Developer {
    Show-Banner 'Developer caches' 'Package downloads and build output, re-fetched on the next install or build'
    Clear-App 'npm' @('Local\npm-cache\_cacache') -CommandLine 'np[mx]-cli\.js'
    # npx runs tools, MCP servers included, straight out of this folder.
    Clear-App 'npx tools' @('Local\npm-cache\_npx') -CommandLine 'np[mx]-cli\.js|\\_npx\\'
    Clear-App 'pnpm' @('Local\pnpm-cache') -Process 'pnpm' -CommandLine 'pnpm\.c?js'
    Clear-App 'Yarn' @('Local\Yarn\Cache') -CommandLine 'yarn\.c?js'
    Clear-App 'node-gyp' @('Local\node-gyp\Cache') -CommandLine 'node-gyp'
    Clear-App 'pip' @('Local\pip\Cache') -Process 'pip', 'pip3' -CommandLine '-m\s+pip(\s|$)'
    Clear-App 'uv' @('Local\uv\cache') -Process 'uv', 'uvx'
    Clear-App 'Go' @('Local\go-build') -Process 'go'
    Clear-App 'Cargo' -Process 'cargo', 'rustc' -Specs @(
        'Home\.cargo\registry\cache', 'Home\.cargo\registry\src', 'Home\.cargo\git\checkouts')
    Clear-App 'NuGet' @('Local\NuGet\v3-cache') -Process 'nuget', 'dotnet', 'MSBuild'
    Clear-App 'Bun' @('Home\.bun\install\cache') -Process 'bun'
    # Scripts keep their own data in deno\location_data, so not all of deno goes.
    Clear-App 'Deno' -Process 'deno' -Specs @(
        'Local\deno\deps', 'Local\deno\remote', 'Local\deno\gen', 'Local\deno\npm', 'Local\deno\registries')
    Clear-App 'Zig' @('Local\zig') -Process 'zig'
    Clear-App 'Electron' @('Local\electron\Cache', 'Local\electron-builder\Cache') -CommandLine 'electron-builder'
    Clear-App 'Cypress' @('Local\Cypress\Cache') -Process 'Cypress'
}

function Step-PackageManagers {
    Show-Banner 'Package manager downloads' 'Installers that Scoop, Chocolatey and winget already used'
    Clear-App 'Scoop' @('Home\scoop\cache') -CommandLine 'scoop\.ps1'
    Clear-App 'Chocolatey' @('Local\Temp\chocolatey', 'Home\.chocolatey\http-cache') -Process 'choco'
    Clear-App 'winget' @('Local\Temp\WinGet') -Process 'winget', 'WindowsPackageManagerServer'
}

function Step-Steam {
    Show-Banner 'Steam web cache' 'Store and overlay pages. Games and downloads are not touched.'
    Clear-App 'Steam' -Process 'steam', 'steamwebhelper' -Specs (
        Get-ChromiumSpecs 'Local\Steam\htmlcache', 'Local\Steam\htmlcache\Default')
}

function Step-UserTemp {
    Show-Banner 'Temporary files older than 3 days' 'A folder stays if anything in it is newer or open'
    $standard = [CleanCaches.Disk]::Resolve($Roots.Local + '\Temp')
    $current = if ($env:TEMP) { [CleanCaches.Disk]::Resolve($env:TEMP) }
    if ($standard -and $current -and -not "$current\".StartsWith("$standard\", [StringComparison]::OrdinalIgnoreCase)) {
        Write-Record 'note' "TEMP points to $env:TEMP, which this script leaves alone"
    }
    Clear-App 'Temporary files' @('Local\Temp') -OlderThan 3
}

function Step-UserCrashes {
    Show-Banner 'Crash reports older than 7 days' 'Dumps and error reports from your own programs'
    Clear-App 'Crash dumps' @('Local\CrashDumps') -OlderThan 7
    Clear-App 'Error reports' -OlderThan 7 -Specs @(
        'Local\Microsoft\Windows\WER\ReportArchive', 'Local\Microsoft\Windows\WER\ReportQueue')
}

function Step-Deep {
    Show-Banner 'Deep clean: GPU shaders and slow-to-rebuild caches' 'Expect a slower first launch afterwards'
    foreach ($cache in $DeepCaches) { Clear-App @cache }
    Write-Record 'note' 'games may stutter briefly while shaders recompile, and Playwright'
    Write-Record 'note' "needs 'npx playwright install' before its next run"
}

function Step-WindowsTemp {
    Show-Banner 'Windows temporary files older than 7 days' 'A folder stays if anything in it is newer or open'
    Clear-App 'Windows temp' @('Windows\Temp') -OlderThan 7
}

function Get-DeliverySize {
    $sum = [long]0
    foreach ($item in @(Get-DeliveryOptimizationStatus -WarningAction SilentlyContinue)) {
        if ($item.PSObject.Properties['FileSizeInCache']) { $sum += [long]$item.FileSizeInCache }
    }
    $sum
}

function Clear-DeliveryOptimization {
    if (-not (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue)) {
        Write-Record 'note' 'Delivery Optimization: not available on this Windows'
        return
    }
    try {
        $before = Get-DeliverySize
        if (-not $before) { Write-Record 'note' 'Delivery Optimization: already empty'; return }
        if ($DryRun) {
            Write-Record 'note' "Delivery Optimization: would free up to $(Format-Size $before)"
            Write-Record 'freed' $before
            return
        }
        $null = Delete-DeliveryOptimizationCache -Force
        $freed = [Math]::Max([long]0, $before - (Get-DeliverySize))
        Write-Record 'freed' $freed
        Write-Record 'good' "Delivery Optimization: freed $(Format-Size $freed)"
    } catch {
        Write-Record 'note' "Delivery Optimization: skipped, $($_.Exception.Message)"
    }
}

function Test-UpdatePending {
    $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
    foreach ($key in $keys) { if (Test-Path -LiteralPath $key) { return $true } }
    $false
}

function Clear-UpdateDownloads {
    $specs = @('Windows\SoftwareDistribution\Download')
    if (Test-UpdatePending) {
        Write-Record 'warn' 'Update downloads: an update is waiting for a restart, so they were left alone'
        return
    }
    if (Test-AppOpen 'TiWorker', 'wusa', 'SetupHost' '') {
        Write-Record 'warn' 'Update downloads: an update is being installed, so they were left alone'
        return
    }
    if ($DryRun) { Clear-App 'Update downloads' $specs; return }

    $stopped = @()
    try {
        foreach ($name in 'wuauserv', 'bits') {
            $service = Get-Service -Name $name -ErrorAction SilentlyContinue
            if (-not $service -or $service.Status -eq 'Stopped') { continue }
            $stopped += $name
            Stop-Service -Name $name -NoWait -WarningAction SilentlyContinue
            $service.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(30))
        }
        Clear-App 'Update downloads' $specs
    } catch {
        Write-Record 'warn' "Update downloads: Windows Update could not be paused, so they were left alone"
    } finally {
        foreach ($name in $stopped) {
            try { Start-Service -Name $name -WarningAction SilentlyContinue }
            catch { Write-Record 'fail' "the $name service did not start again; Windows starts it at the next restart" }
        }
    }
}

function Step-WindowsUpdate {
    Show-Banner 'Windows Update downloads' 'Fetched again if an update still needs them'
    Clear-DeliveryOptimization
    Clear-UpdateDownloads
}

function Step-SystemCrashes {
    Show-Banner 'System crash dumps older than 7 days' 'Blue screen dumps and system error reports'
    Clear-App 'Crash dumps' @('Windows\Minidump', 'Windows\MEMORY.DMP') -OlderThan 7
    Clear-App 'Error reports' -OlderThan 7 -Specs @(
        'ProgramData\Microsoft\Windows\WER\ReportArchive', 'ProgramData\Microsoft\Windows\WER\ReportQueue')
}

$UserSteps = @('Step-RecycleBin', 'Step-Thumbnails', 'Step-Browsers', 'Step-Media', 'Step-Chat', 'Step-Developer',
    'Step-PackageManagers', 'Step-Steam', 'Step-UserTemp', 'Step-UserCrashes')
if ($Deep) { $UserSteps += 'Step-Deep' }
$SystemSteps = @('Step-WindowsTemp', 'Step-WindowsUpdate', 'Step-SystemCrashes')

function Invoke-Steps([string[]]$Names) {
    foreach ($name in $Names) {
        try { & $name } catch { Write-Record 'fail' "this step stopped early: $($_.Exception.Message)" }
    }
    Write-Missing
}

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal $identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-Interactive {
    if (-not [Environment]::UserInteractive) { return $false }
    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return $false }
    -not ([Environment]::GetCommandLineArgs() -match '^[-/]noni')
}

# Decides once how the system steps run: here, worker (elevated copy) or skip.
function Get-SystemMode {
    if ($NoSystem) { return 'skip' }
    if (Test-Administrator) { return 'here' }
    if ($DryRun) {
        Write-Record 'note' 'dry run: the real run would ask for administrator rights for the Windows steps'
        return 'here'
    }
    if (-not (Test-Interactive)) {
        Write-Record 'warn' 'nobody is here to answer a prompt, so the Windows steps are skipped'
        return 'skip'
    }
    Write-Screen '' ''
    Write-Screen 'Three steps need administrator rights: Windows temp files, update downloads' 'DarkGray'
    Write-Screen 'and system crash dumps. Windows asks you once to confirm.' 'DarkGray'
    $reply = Read-Host '   Ask Windows now? [Y/n]'
    if ($reply -match '^\s*n') {
        Write-Record 'warn' "skipped. Run 'clean-caches -SystemOnly' when ready."
        return 'skip'
    }
    'worker'
}

function Start-Worker([string]$PipeName) {
    $shell = [Environment]::GetFolderPath('System') + '\WindowsPowerShell\v1.0\powershell.exe'
    $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -SystemWorker {1}' -f $ScriptPath, $PipeName
    Start-Process -FilePath $shell -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden -PassThru
}

# Runs the system steps in one elevated copy of this script and shows its
# records as they arrive. Returns whether the steps ran.
function Invoke-Worker {
    $name = 'clean-caches-' + [Guid]::NewGuid().ToString('N')
    $pipe = New-Object IO.Pipes.NamedPipeServerStream($name, [IO.Pipes.PipeDirection]::In, 1,
        [IO.Pipes.PipeTransmissionMode]::Byte, [IO.Pipes.PipeOptions]::Asynchronous)
    try {
        try { $worker = Start-Worker $name } catch {
            Write-Record 'warn' 'administrator rights were refused. Your own caches will still be cleaned.'
            return $false
        }
        $wait = $pipe.BeginWaitForConnection($null, $null)
        while (-not $wait.AsyncWaitHandle.WaitOne(500)) {
            if ($worker.HasExited) {
                Write-Record 'fail' 'the administrator part closed before it could start'
                return $false
            }
        }
        $pipe.EndWaitForConnection($wait)
        $reader = New-Object IO.StreamReader($pipe)
        $finished = $false
        while ($null -ne ($line = $reader.ReadLine())) {
            $kind, $text, $more = $line -split "`t", 3
            if ($kind -eq 'done') { $finished = $true; continue }
            Show-Record $kind $text $more
        }
        if (-not $finished) { Write-Record 'fail' 'the administrator part stopped early' }
        $true
    } finally {
        $pipe.Dispose()
    }
}

# Big caches this script leaves alone, so they are not a mystery when the disk
# fills up.
function Write-LargeCaches {
    $rows = foreach ($spec in 'Home\.cache\*', 'Home\.nuget\packages', 'Home\.m2\repository', 'Local\pnpm\store',
        'Local\Yarn\Berry', 'Local\Spotify\Storage') {
        foreach ($path in @(Expand-Spec $spec)) {
            $size = Measure-Spec $path
            if ($size -ge 500MB) {
                $key, $relative = $path -split '\\', 2
                [pscustomobject]@{ Size = $size; Path = $Roots[$key] + '\' + $relative }
            }
        }
    }
    if (-not $rows) { return }
    Write-Screen '' ''
    Write-Screen '   Large caches this script does not clear:' 'DarkGray'
    foreach ($row in $rows | Sort-Object Size -Descending) {
        Write-Screen ('    {0,9}  {1}' -f (Format-Size $row.Size), $row.Path) ''
    }
    Write-Screen '   Check which app owns one before deleting it by hand.' 'DarkGray'
}

function Get-FreeSpace {
    try { (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($Roots.Local))).AvailableFreeSpace } catch { 0 }
}

if ($WorkerPipe) {
    if (-not (Test-Administrator)) { exit 1 }
    $Roots = Get-Roots $false
    $client = New-Object IO.Pipes.NamedPipeClientStream('.', $WorkerPipe, [IO.Pipes.PipeDirection]::Out)
    $client.Connect(10000)
    $script:PipeWriter = New-Object IO.StreamWriter($client)
    $script:PipeWriter.AutoFlush = $true
    Invoke-Steps $SystemSteps
    Write-Record 'done' ''
    $script:PipeWriter.Dispose()
    exit 0
}

$Roots = Get-Roots $true
foreach ($name in 'Local', 'Roaming', 'Home') {
    if (-not $Roots[$name]) {
        Write-Host 'LOCALAPPDATA, APPDATA or USERPROFILE does not point to a usable folder, so nothing was cleaned.' -ForegroundColor Red
        exit 1
    }
}

# Two runs at once would race on the same folders and share one log.
$mutex = $null
try {
    $mutex = New-Object Threading.Mutex($false, 'Local\clean-caches')
    $free = $mutex.WaitOne(0)
} catch [Threading.AbandonedMutexException] {
    $free = $true
} catch [UnauthorizedAccessException] {
    $free = $false
}
if (-not $free) {
    Write-Host 'Another cleanup is already running, so this one is exiting.' -ForegroundColor Yellow
    exit 1
}

$interactive = Test-Interactive
try {
    $logPath = $Roots.Local + '\clean-caches\last-run.log'
    try {
        $null = [IO.Directory]::CreateDirectory($Roots.Local + '\clean-caches')
        $script:LogWriter = New-Object IO.StreamWriter($logPath, $false)
        $script:LogWriter.AutoFlush = $true
    } catch {
        $script:LogWriter = $null
    }

    if ($interactive) { Clear-Host }
    Write-Screen $Rule 'DarkGray'
    Write-Screen ' Cache & Temporary File Cleanup' 'Green'
    Write-Screen ' Frees disk space. Everything removed here is rebuilt or re-downloaded by its app.' 'DarkGray'
    Write-Screen $Rule 'DarkGray'
    Write-Screen (' ' + (Get-Date -Format 'yyyy-MM-dd HH:mm')) 'DarkGray'
    $freeBefore = Get-FreeSpace
    Write-Record 'note' "Free space: $(Format-Size $freeBefore)"
    if ($DryRun) {
        Write-Screen '' ''
        Write-Screen 'DRY RUN: nothing will be deleted.' 'Yellow'
    }

    $mode = Get-SystemMode
    if ($mode -ne 'skip') { $script:TotalSteps += $SystemSteps.Count }
    if (-not $SystemOnly) { $script:TotalSteps += $UserSteps.Count }

    # The system steps come first so that the Windows prompt appears right away.
    $systemDone = $mode -eq 'here'
    if ($mode -eq 'here') { Invoke-Steps $SystemSteps }
    if ($mode -eq 'worker') {
        $systemDone = Invoke-Worker
        if (-not $systemDone) { $script:TotalSteps -= $SystemSteps.Count }
    }
    if (-not $SystemOnly) { Invoke-Steps $UserSteps }

    Write-Screen '' ''
    Write-Screen $Rule 'DarkGray'
    Write-Screen ' Done' 'Green'
    Write-Screen $Rule 'DarkGray'
    if ($DryRun) {
        Write-Screen '   Would reclaim:  ' '' (Format-Size $script:FreedBytes) 'Green'
    } else {
        Write-Screen '   Reclaimed by this run:  ' '' (Format-Size $script:FreedBytes) 'Green'
        Write-Screen "   Free space: $(Format-Size $freeBefore) -> $(Format-Size (Get-FreeSpace))" ''
    }
    if (-not $systemDone -and -not $NoSystem) {
        Write-Screen '' ''
        Write-Screen "   The Windows steps were skipped. Run 'clean-caches -SystemOnly' to clear" 'DarkGray'
        Write-Screen '   Windows temp files, update downloads and system crash dumps.' 'DarkGray'
    }
    if (-not $SystemOnly) {
        if (-not $Deep) {
            $deepSize = [long]0
            foreach ($cache in $DeepCaches) { foreach ($spec in $cache.Specs) { $deepSize += Measure-Spec $spec } }
            if ($deepSize) {
                Write-Screen '' ''
                Write-Screen "   Left for -Deep: $(Format-Size $deepSize) of GPU shader caches and slow-to-rebuild caches." 'DarkGray'
                Write-Screen '   Clearing them makes the next game, build or app launch slower.' 'DarkGray'
            }
        }
        Write-LargeCaches
    }
    if ($DryRun) {
        Write-Screen '' ''
        Write-Screen 'This was a dry run. Nothing was deleted.' 'Yellow'
    }
    if ($script:HadError) {
        Write-Screen '' ''
        Write-Screen 'Some steps reported problems (see above). Nothing outside the cache list was touched.' 'Yellow'
    }
    if ($script:LogWriter) {
        Write-Screen '' ''
        Write-Screen "   Full log: $logPath" 'DarkGray'
    }
} finally {
    if ($script:LogWriter) { $script:LogWriter.Dispose() }
    $mutex.ReleaseMutex()
    $mutex.Dispose()
}

if ($interactive -and -not $NoPause) {
    Write-Host ''
    $null = Read-Host 'Press Enter to close'
}
exit 0
