# Installs Clean Caches for the current user. No administrator rights needed.
#   install.cmd              install or update
#   install.cmd -Uninstall   remove it again

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

$uninstall = $false
$pause = $true
foreach ($option in $args) {
    switch -Regex ([string]$option) {
        '^--?uninstall\z' { $uninstall = $true; break }
        '^--?no-?pause\z' { $pause = $false; break }
        default { Write-Host "Unknown option: $option"; exit 2 }
    }
}

if ([Environment]::OSVersion.Platform -ne 'Win32NT') {
    Write-Host 'This installs the Windows version. On Linux, run install.sh.'
    exit 1
}
if (-not $env:LOCALAPPDATA) {
    Write-Host 'LOCALAPPDATA is not set, so there is no place to install to.'
    exit 1
}

$target = Join-Path $env:LOCALAPPDATA 'Programs\clean-caches'
$menu = Join-Path ([Environment]::GetFolderPath('Programs')) 'Clean Caches'
$files = [ordered]@{
    'clean-caches.ps1' = 'clean-caches.ps1'
    'clean-caches.cmd' = 'clean-caches.cmd'
    'clean-caches.ico' = 'assets\clean-caches.ico'
    'LICENSE'          = 'LICENSE'
}
$shortcuts = [ordered]@{
    'Clean Cache & Temp Files'            = ''
    'Clean Cache Preview (No Deleting)'   = '--dry-run'
    'Clean Cache Without Admin Rights'    = '--no-system'
    'Clean Cache Deep (Shader Caches Too)' = '--deep'
}

function Remove-IfEmpty([string]$Folder) {
    if ([IO.Directory]::Exists($Folder) -and -not [IO.Directory]::GetFileSystemEntries($Folder).Count) {
        [IO.Directory]::Delete($Folder)
    }
}

if ($uninstall) {
    foreach ($name in $files.Keys) { [IO.File]::Delete($target + '\' + $name) }
    foreach ($name in $shortcuts.Keys) { [IO.File]::Delete($menu + '\' + $name + '.lnk') }
    Remove-IfEmpty $target
    Remove-IfEmpty $menu
    Write-Host 'Clean Caches was removed.'
} else {
    $null = [IO.Directory]::CreateDirectory($target)
    $null = [IO.Directory]::CreateDirectory($menu)
    foreach ($name in $files.Keys) {
        [IO.File]::Copy($PSScriptRoot + '\' + $files[$name], $target + '\' + $name, $true)
        # Without this, Windows warns about a downloaded file at every start.
        Unblock-File -LiteralPath ($target + '\' + $name)
    }
    $shell = New-Object -ComObject WScript.Shell
    foreach ($name in $shortcuts.Keys) {
        $link = $shell.CreateShortcut($menu + '\' + $name + '.lnk')
        $link.TargetPath = $target + '\clean-caches.cmd'
        $link.Arguments = $shortcuts[$name]
        $link.WorkingDirectory = $target
        $link.IconLocation = $target + '\clean-caches.ico,0'
        $link.Description = 'Frees space held by caches that apps rebuild'
        $link.Save()
    }
    Write-Host "Installed $target\clean-caches.cmd and added Clean Caches to the Start menu."
}

if ($pause -and [Environment]::UserInteractive -and -not [Console]::IsInputRedirected) {
    $null = Read-Host 'Press Enter to close'
}
exit 0
