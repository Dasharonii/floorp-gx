<#
.SYNOPSIS
    Applies the Floorp GX icon to the Floorp shortcuts (Desktop, Start menu, taskbar pin).

.DESCRIPTION
    Floorp 12.17+ can pick its own browser icon in Settings > Appearance > Browser icon, but
    that picker only knows the icons that are bundled with the browser. A userChrome theme
    cannot add an entry to it, so the GX artwork has to be attached to the Windows shortcuts
    directly.

    This script points every Floorp shortcut it finds at chrome\icons\Floorp-GX-favicon.ico
    (multi-size: 16/24/32/48/64/128/256). The icon is copied into the active Floorp profile
    first, so the shortcuts keep working even when the theme folder moves or is deleted.

    The original icon of every shortcut it touches is saved to a state file, so -Undo restores
    the previous state exactly.

    Windows keeps its own icon cache, so a changed icon can take a refresh of Explorer to show
    up. The script prints the commands for that at the end.

.PARAMETER IconPath
    The .ico file to apply. Defaults to the copy shipped with the theme.

.PARAMETER TargetIconPath
    Where the .ico is placed. Defaults to <profile>\chrome\icons\Floorp-GX-favicon.ico, so it
    sits next to the rest of the theme inside the profile.

.PARAMETER BrowserPath
    Path to floorp.exe, or to the folder it lives in. Auto-detected when omitted.

.PARAMETER ProfilePath
    The Floorp profile folder. Auto-detected when omitted.

.PARAMETER ShortcutFolder
    Extra folders to scan for .lnk files. The usual Desktop, Start menu and taskbar pin
    folders are always scanned.

.PARAMETER IncludeUnresolved
    Also touch shortcuts whose target cannot be resolved but whose name contains "Floorp"
    (launcher scripts, for example).

.PARAMETER NoCopy
    Use the icon where it is instead of copying it into the profile.

.PARAMETER StatePath
    Where the backup of the previous icon settings is stored.

.PARAMETER Undo
    Restore the original icon of every shortcut recorded in the state file.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\Set-FloorpGxIcon.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\Set-FloorpGxIcon.ps1 -Undo
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $IconPath,
    [string] $TargetIconPath,
    [string] $BrowserPath,
    [string] $ProfilePath,
    [string[]] $ShortcutFolder = @(),
    [switch] $IncludeUnresolved,
    [switch] $NoCopy,
    [string] $StatePath,
    [switch] $Undo
)

$ErrorActionPreference = 'Stop'

$ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $IconPath) {
    $IconPath = Join-Path $ScriptRoot '..\chrome\icons\Floorp-GX-favicon.ico'
}
if (-not $StatePath) {
    $StatePath = Join-Path $env:LOCALAPPDATA 'Floorp-GX\icon-state.json'
}

function Write-Step { param([string] $Message) Write-Host $Message -ForegroundColor Cyan }
function Write-Ok   { param([string] $Message) Write-Host $Message -ForegroundColor Green }
function Write-Warn { param([string] $Message) Write-Host $Message -ForegroundColor Yellow }

function Resolve-FilePath {
    param([string] $Path)

    $resolved = Resolve-Path -LiteralPath $Path -ErrorAction SilentlyContinue
    if (-not $resolved) { return $null }
    if ($resolved -is [System.Management.Automation.PathInfo]) { return $resolved.ProviderPath }
    return [string]$resolved
}

function Resolve-FloorpExecutable {
    param([string] $Hint)

    $candidates = New-Object System.Collections.Generic.List[string]
    if ($Hint) { $candidates.Add($Hint) }

    $running = Get-Process -Name 'floorp' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($running) {
        try { $candidates.Add($running.Path) } catch { }
    }

    $candidates.Add((Join-Path $env:LOCALAPPDATA 'Ablaze Floorp\floorp.exe'))
    $candidates.Add((Join-Path $env:LOCALAPPDATA 'Floorp\floorp.exe'))
    $candidates.Add((Join-Path $env:ProgramFiles 'Floorp\floorp.exe'))
    $candidates.Add((Join-Path ${env:ProgramFiles(x86)} 'Floorp\floorp.exe'))

    foreach ($key in @(
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\floorp.exe',
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\floorp.exe')) {
        if (Test-Path $key) {
            $value = (Get-ItemProperty $key -ErrorAction SilentlyContinue).'(default)'
            if ($value) { $candidates.Add($value) }
        }
    }

    foreach ($candidate in $candidates) {
        if (-not $candidate) { continue }
        $path = $candidate
        if (Test-Path -LiteralPath $path -PathType Container) {
            $path = Join-Path $path 'floorp.exe'
        }
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            return (Resolve-FilePath -Path $path)
        }
    }

    return $null
}

function Resolve-FloorpProfile {
    param([string] $Hint)

    if ($Hint) {
        $resolved = Resolve-FilePath -Path $Hint
        if ($resolved) { return $resolved }
    }

    # A running Floorp with an explicit -profile wins.
    $whatIf = $WhatIfPreference
    $WhatIfPreference = $false
    try {
        $processes = Get-CimInstance Win32_Process -Filter "Name='floorp.exe'" -ErrorAction SilentlyContinue
    }
    finally {
        $WhatIfPreference = $whatIf
    }
    foreach ($process in $processes) {
        if ($process.CommandLine -match '-profile\s+"?([^"\s]+)"?') {
            $resolved = Resolve-FilePath -Path $Matches[1]
            if ($resolved) { return $resolved }
        }
    }

    # profiles.ini: [InstallXXXX] Default=Profiles/... or a [ProfileN] with Default=1.
    $ini = Join-Path $env:APPDATA 'Floorp\profiles.ini'
    if (Test-Path -LiteralPath $ini) {
        $root = Split-Path -Parent $ini
        $section = ''
        $profiles = @{}

        foreach ($line in Get-Content -LiteralPath $ini) {
            $trimmed = $line.Trim()
            if ($trimmed -match '^\[(.+)\]$') { $section = $Matches[1]; continue }
            if ($trimmed -match '^(.+?)=(.*)$') {
                $key = $Matches[1].Trim()
                $value = $Matches[2].Trim()
                if (-not $profiles.ContainsKey($section)) { $profiles[$section] = @{} }
                $profiles[$section][$key] = $value
            }
        }

        foreach ($name in $profiles.Keys) {
            $entry = $profiles[$name]
            if ($entry.ContainsKey('Default') -and $entry['Default'] -like 'Profiles/*') {
                $candidate = Join-Path $root ($entry['Default'] -replace '/', '\')
                $resolved = Resolve-FilePath -Path $candidate
                if ($resolved) { return $resolved }
            }
        }
        foreach ($name in $profiles.Keys) {
            $entry = $profiles[$name]
            if ($entry.ContainsKey('Default') -and $entry['Default'] -eq '1' -and $entry.ContainsKey('Path')) {
                $candidate = Join-Path $root ($entry['Path'] -replace '/', '\')
                $resolved = Resolve-FilePath -Path $candidate
                if ($resolved) { return $resolved }
            }
        }
    }

    # Last resort: a single profile folder.
    $profilesRoot = Join-Path $env:APPDATA 'Floorp\Profiles'
    if (Test-Path -LiteralPath $profilesRoot) {
        $folders = @(Get-ChildItem -LiteralPath $profilesRoot -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -notlike '#*' })
        if ($folders.Count -eq 1) { return (Resolve-FilePath -Path $folders[0].FullName) }
    }

    return $null
}

function Get-ShortcutFolders {
    param([string[]] $Extra)

    $folders = New-Object System.Collections.Generic.List[string]

    $candidates = @(
        (Join-Path $env:USERPROFILE 'Desktop'),
        (Join-Path $env:USERPROFILE 'OneDrive\Desktop'),
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),
        (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'),
        (Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar')
    )

    foreach ($folder in $candidates) {
        if (Test-Path -LiteralPath $folder) { $folders.Add($folder) }
    }
    foreach ($folder in $Extra) {
        if ($folder -and (Test-Path -LiteralPath $folder)) { $folders.Add($folder) }
    }

    return $folders | Select-Object -Unique
}

function Get-Shortcuts {
    param([string[]] $Folders)

    $shell = New-Object -ComObject WScript.Shell
    $result = New-Object System.Collections.Generic.List[object]

    foreach ($folder in $Folders) {
        Get-ChildItem -LiteralPath $folder -Filter '*.lnk' -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
            $link = $shell.CreateShortcut($_.FullName)
            $result.Add([pscustomobject]@{
                    Path         = $_.FullName
                    Target       = $link.TargetPath
                    IconLocation = $link.IconLocation
                })
        }
    }

    return $result
}

function Save-State {
    param([object[]] $Entries)

    $dir = Split-Path -Parent $StatePath
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $Entries | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $StatePath -Encoding UTF8
}

if ($Undo) {
    if (-not (Test-Path -LiteralPath $StatePath)) {
        Write-Warn "No state file at $StatePath - nothing to undo."
        exit 0
    }

    # ConvertFrom-Json hands back a single array object for a top level array,
    # so flatten one level before walking the entries.
    $saved = @(Get-Content -LiteralPath $StatePath -Raw | ConvertFrom-Json | ForEach-Object { $_ })
    $shell = New-Object -ComObject WScript.Shell
    $restored = 0

    foreach ($entry in $saved) {
        if (-not $entry -or -not $entry.Path) { continue }
        if (-not (Test-Path -LiteralPath $entry.Path)) { continue }
        if ($PSCmdlet.ShouldProcess($entry.Path, 'Restore the original icon')) {
            $link = $shell.CreateShortcut($entry.Path)
            $link.IconLocation = [string]$entry.OriginalIconLocation
            $link.Save()
            $restored++
        }
    }

    Write-Ok "Restored the original icon on $restored shortcut(s)."
    return
}

$icon = Resolve-FilePath -Path $IconPath
if (-not $icon) {
    throw "Icon not found: $IconPath"
}

$exe = Resolve-FloorpExecutable -Hint $BrowserPath
if (-not $exe) {
    throw 'Could not find floorp.exe. Pass -BrowserPath with the path to floorp.exe or its folder.'
}

$profile = Resolve-FloorpProfile -Hint $ProfilePath

if (-not $TargetIconPath) {
    if ($profile) {
        $TargetIconPath = Join-Path $profile 'chrome\icons\Floorp-GX-favicon.ico'
    }
    else {
        $TargetIconPath = $icon
    }
}

Write-Step "Floorp  : $exe"
if ($profile) {
    Write-Step "Profile : $profile"
}
else {
    Write-Warn 'Profile folder not detected - the icon stays where it is.'
}

if ((-not $NoCopy) -and ($TargetIconPath -ne $icon)) {
    $targetFolder = Split-Path -Parent $TargetIconPath
    if ($PSCmdlet.ShouldProcess($targetFolder, "Copy the icon to $TargetIconPath")) {
        if (-not (Test-Path -LiteralPath $targetFolder)) {
            New-Item -ItemType Directory -Path $targetFolder -Force | Out-Null
        }
        Copy-Item -LiteralPath $icon -Destination $TargetIconPath -Force
        Write-Ok "Icon copied to $TargetIconPath"
    }
}

$icon = $TargetIconPath
Write-Step "Icon    : $icon"

$folders = Get-ShortcutFolders -Extra $ShortcutFolder
Write-Step 'Scanning:'
$folders | ForEach-Object { Write-Host "          $_" -ForegroundColor DarkGray }

$shortcuts = Get-Shortcuts -Folders $folders
$state = @()
$changed = 0
$planned = 0
$shell = New-Object -ComObject WScript.Shell

foreach ($shortcut in $shortcuts) {
    $isFloorp = $false
    if ($shortcut.Target) {
        $isFloorp = ([System.IO.Path]::GetFileName($shortcut.Target) -ieq 'floorp.exe') -or
                    ($shortcut.Target -ieq $exe)
    }
    if (-not $isFloorp -and $IncludeUnresolved -and $shortcut.Target -eq '') {
        $isFloorp = ([System.IO.Path]::GetFileNameWithoutExtension($shortcut.Path) -imatch 'floorp')
    }

    if (-not $isFloorp) { continue }

    $newLocation = "$icon,0"
    if ($shortcut.IconLocation -eq $newLocation) {
        Write-Host "  already set : $($shortcut.Path)" -ForegroundColor DarkGray
        continue
    }

    $planned++
    if ($PSCmdlet.ShouldProcess($shortcut.Path, "Set icon to $icon")) {
        $link = $shell.CreateShortcut($shortcut.Path)
        $link.IconLocation = $newLocation
        $link.Save()

        $state += [pscustomobject]@{
            Path                 = $shortcut.Path
            OriginalIconLocation = $shortcut.IconLocation
        }
        $changed++
        Write-Host "  updated     : $($shortcut.Path)" -ForegroundColor Green
    }
}

if ($state.Count -gt 0) {
    Save-State -Entries $state
    Write-Ok "Updated $changed shortcut(s). Previous settings saved to $StatePath"
}
elseif ($planned -gt 0) {
    Write-Step "Nothing was changed (dry run). $planned shortcut(s) would be updated."
}
else {
    Write-Warn 'No Floorp shortcut needed a change.'
}

Write-Host ''
Write-Step 'Windows caches icons. If the new icon does not show up right away:'
Write-Host '  * unpin the taskbar icon and pin it again, or'
Write-Host '  * run this in an elevated terminal:  ie4uinit.exe -show'
Write-Host "  * for the running window and Alt+Tab, use Floorp's own picker:"
Write-Host '    Settings > Appearance > Browser icon (see Set-FloorpGxPickerIcon.ps1).'
