<#
.SYNOPSIS
    Optional: makes the Floorp GX icon appear in Floorp's own browser-icon picker.

.DESCRIPTION
    Floorp 12.17+ ships a browser-icon picker (Settings > Appearance > Browser icon) with
    about thirty icons. The list is hardcoded in the browser, so a userChrome theme cannot
    add an entry to it.

    This script edits the installed Floorp so that one of the entries shows the GX artwork:

      * -TargetIconId default (the default): the "Default" entry is pointed at the GX
        artwork. The name is left alone - the entry keeps saying "Default", it just shows
        and applies the GX icon. Selecting it puts the GX icon on the taskbar, the Desktop,
        the Start menu and the window / Alt+Tab.
      * -TargetIconId floorpAsagao (or any other built-in): that entry's artwork is
        replaced, and -Label can rename it.

    What is edited:
      * <install>\omni.ja
          moz-src/browser/components/shell/CustomIconManager.sys.mjs
          -> the preview of the target catalog entry
      * <install>\browser\omni.ja
          chrome/browser/content/browser/icons/<name>.png
          -> the GX artwork (added for the default entry, replaced for a built-in one)
      * <install>\browser\omni.ja
          localization/en-US/browser/preferences/browserIcon.ftl
          -> the label, only when -Label is given

    A Floorp update replaces omni.ja, so the script has to be run again afterwards.

    The original files are kept next to them as omni.ja.gx-backup; -Undo restores them.

.PARAMETER BrowserPath
    Path to floorp.exe, or to the folder it lives in. Auto-detected when omitted.

.PARAMETER RootOmniJaPath
    Path to the top level omni.ja. Derived from BrowserPath when omitted.

.PARAMETER OmniJaPath
    Path to browser\omni.ja. Derived from BrowserPath when omitted.

.PARAMETER IconPng
    The 1024x1024 PNG to install. Defaults to the copy shipped with the theme.

.PARAMETER Label
    New name shown in the picker. Empty (the default) keeps the existing name.

.PARAMETER TargetIconId
    Which entry to take over: "default" or a catalog id such as "floorpAsagao".

.PARAMETER PreviewIconName
    File name used for the artwork inside the browser package.

.PARAMETER Undo
    Restore omni.ja from the backups.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\Set-FloorpGxPickerIcon.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\Set-FloorpGxPickerIcon.ps1 -Undo
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $BrowserPath,
    [string] $RootOmniJaPath,
    [string] $OmniJaPath,
    [string] $IconPng,
    [string] $Label = '',
    [string] $TargetIconId = 'default',
    [string] $PreviewIconName = 'floorp-gx.png',
    [switch] $Undo
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$ScriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $IconPng) {
    $IconPng = Join-Path $ScriptRoot '..\chrome\icons\floorp-gx-1024.png'
}

$MANAGER_ENTRY = 'moz-src/browser/components/shell/CustomIconManager.sys.mjs'
$FTL_ENTRY = 'localization/en-US/browser/preferences/browserIcon.ftl'
$BROWSER_ICON_DIR = 'chrome/browser/content/browser/icons'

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

function Test-FileLocked {
    param([string] $Path)

    try {
        $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $stream.Dispose()
        return $false
    }
    catch {
        Write-Verbose "Lock check failed: $($_.Exception.Message)"
        return $true
    }
}

function Get-ZipEntry {
    param([System.IO.Compression.ZipArchive] $Archive, [string] $Pattern)

    foreach ($entry in $Archive.Entries) {
        if ($entry.FullName -like $Pattern) { return $entry }
    }
    return $null
}

function Set-ZipEntryBytes {
    param([System.IO.Compression.ZipArchive] $Archive, [System.IO.Compression.ZipArchiveEntry] $Entry, [byte[]] $Bytes)

    $stream = $Entry.Open()
    $stream.SetLength(0)
    $stream.Write($Bytes, 0, $Bytes.Length)
    $stream.Flush()
    $stream.Dispose()
}

function Add-ZipEntryBytes {
    param([System.IO.Compression.ZipArchive] $Archive, [string] $Name, [byte[]] $Bytes)

    $entry = $Archive.CreateEntry($Name, [System.IO.Compression.CompressionLevel]::Optimal)
    $stream = $entry.Open()
    $stream.Write($Bytes, 0, $Bytes.Length)
    $stream.Flush()
    $stream.Dispose()
}

function Get-ZipEntryText {
    param([System.IO.Compression.ZipArchive] $Archive, [System.IO.Compression.ZipArchiveEntry] $Entry)

    $reader = New-Object System.IO.StreamReader($Entry.Open())
    $text = $reader.ReadToEnd()
    $reader.Dispose()
    return $text
}

# The l10n id of a catalog entry: "default" and "floorpAsagao" both use the
# appearance-browser-icon-<name> form.
function Get-L10nId {
    param([string] $Id)

    $name = $Id
    if ($name -match '^floorp') { $name = $name.Substring('floorp'.Length) }
    return "appearance-browser-icon-$($name.ToLowerInvariant())"
}

$exe = Resolve-FloorpExecutable -Hint $BrowserPath
if (-not $exe) {
    throw 'Could not find floorp.exe. Pass -BrowserPath with the path to floorp.exe or its folder.'
}

$install = Split-Path -Parent $exe
if (-not $RootOmniJaPath) { $RootOmniJaPath = Join-Path $install 'omni.ja' }
if (-not $OmniJaPath) { $OmniJaPath = Join-Path $install 'browser\omni.ja' }

$RootOmniJaPath = Resolve-FilePath -Path $RootOmniJaPath
$OmniJaPath = Resolve-FilePath -Path $OmniJaPath
if (-not $RootOmniJaPath -or -not $OmniJaPath) {
    throw "omni.ja not found. Looked for: $install\omni.ja and $install\browser\omni.ja"
}

if ($Undo) {
    $restored = 0
    foreach ($archive in @($RootOmniJaPath, $OmniJaPath)) {
        $backup = "$archive.gx-backup"
        if (-not (Test-Path -LiteralPath $backup)) { continue }
        if (Test-FileLocked -Path $archive) {
            throw "Close Floorp before undoing the patch ($archive is in use)."
        }
        if ($PSCmdlet.ShouldProcess($archive, 'Restore the original omni.ja')) {
            Copy-Item -LiteralPath $backup -Destination $archive -Force
            $restored++
        }
    }
    if ($restored -eq 0) {
        Write-Warn 'No backup found - nothing to undo.'
    }
    else {
        Write-Ok "Restored $restored file(s). Restart Floorp."
    }
    return
}

foreach ($archive in @($RootOmniJaPath, $OmniJaPath)) {
    if (Test-FileLocked -Path $archive) {
        throw "Close Floorp before patching it ($archive is in use)."
    }
}
if (Get-Process -Name 'floorp' -ErrorAction SilentlyContinue) {
    Write-Warn 'Floorp is running - the new icon shows up after a restart.'
}

$png = Resolve-FilePath -Path $IconPng
if (-not $png) {
    throw "Icon not found: $IconPng"
}

$image = [System.Drawing.Image]::FromFile($png)
try {
    if ($image.Width -ne 1024 -or $image.Height -ne 1024) {
        throw "The picker icon has to be 1024x1024, this one is $($image.Width)x$($image.Height)."
    }
}
finally {
    $image.Dispose()
}

$pngBytes = [System.IO.File]::ReadAllBytes($png)

Write-Step "Target  : $TargetIconId"
Write-Step "root    : $RootOmniJaPath"
Write-Step "browser : $OmniJaPath"
Write-Step "icon    : $png"
if ($Label) {
    Write-Step "name    : $Label"
}
else {
    Write-Step 'name    : unchanged'
}

foreach ($archive in @($RootOmniJaPath, $OmniJaPath)) {
    $backup = "$archive.gx-backup"
    if (-not (Test-Path -LiteralPath $backup)) {
        Copy-Item -LiteralPath $archive -Destination $backup -Force
        Write-Ok "Backup written to $backup"
    }
    else {
        Write-Step "Backup already exists, keeping it: $backup"
    }
}

# --- 1. the catalog entry that carries the artwork ---------------------------
$rootArchive = [System.IO.Compression.ZipFile]::Open($RootOmniJaPath, [System.IO.Compression.ZipArchiveMode]::Update)
try {
    $managerEntry = Get-ZipEntry -Archive $rootArchive -Pattern "*$MANAGER_ENTRY"
    if (-not $managerEntry) {
        throw "Could not find $MANAGER_ENTRY inside the root omni.ja."
    }

    $source = Get-ZipEntryText -Archive $rootArchive -Entry $managerEntry

    $entryName = if ($TargetIconId -eq 'default') { 'default' } else { $TargetIconId }
    $pattern = '(?s)(' + [regex]::Escape($entryName) + ':\s*Object\.freeze\(\{.{0,400}?preview:\s*")([^"]+)(")'

    $match = [regex]::Match($source, $pattern)
    if (-not $match.Success) {
        throw "No catalog entry '$entryName' with a preview found in the icon manager."
    }

    $newPreview = "chrome://browser/content/icons/$PreviewIconName"
    $patchedSource = $source.Substring(0, $match.Index) + $match.Groups[1].Value + $newPreview + $match.Groups[3].Value +
        $source.Substring($match.Index + $match.Length)

    Set-ZipEntryBytes -Archive $rootArchive -Entry $managerEntry -Bytes ([System.Text.Encoding]::UTF8.GetBytes($patchedSource))
    Write-Ok "Catalog entry '$entryName' now uses $newPreview"
}
catch {
    Write-Warn "Patching the catalog failed: $($_.Exception.Message)"
    Write-Warn 'Restoring the original files.'
    foreach ($archive in @($RootOmniJaPath, $OmniJaPath)) {
        $backup = "$archive.gx-backup"
        if (Test-Path -LiteralPath $backup) { Copy-Item -LiteralPath $backup -Destination $archive -Force }
    }
    throw
}
finally {
    $rootArchive.Dispose()
}

# --- 2. the artwork and, optionally, the name -------------------------------
$browserArchive = [System.IO.Compression.ZipFile]::Open($OmniJaPath, [System.IO.Compression.ZipArchiveMode]::Update)
try {
    $iconEntryName = if ($TargetIconId -eq 'default') {
        "$BROWSER_ICON_DIR/$PreviewIconName"
    }
    else {
        "$BROWSER_ICON_DIR/floorp-$($TargetIconId.Substring('floorp'.Length)).png"
    }

    $iconEntry = Get-ZipEntry -Archive $browserArchive -Pattern "*$iconEntryName"
    if ($iconEntry) {
        Set-ZipEntryBytes -Archive $browserArchive -Entry $iconEntry -Bytes $pngBytes
        Write-Ok "Replaced $iconEntryName"
    }
    else {
        Add-ZipEntryBytes -Archive $browserArchive -Name $iconEntryName -Bytes $pngBytes
        Write-Ok "Added $iconEntryName"
    }

    if ($Label) {
        $ftlEntry = Get-ZipEntry -Archive $browserArchive -Pattern "*$FTL_ENTRY"
        if (-not $ftlEntry) {
            throw "Could not find $FTL_ENTRY inside browser\omni.ja."
        }

        $ftlText = Get-ZipEntryText -Archive $browserArchive -Entry $ftlEntry
        $l10nId = Get-L10nId -Id $TargetIconId
        $ftlPattern = '(?ms)(^' + [regex]::Escape($l10nId) + '\s*=\s*\r?\n)(\s*\.label\s*=\s*)([^\r\n]*)'
        if ($ftlText -notmatch $ftlPattern) {
            throw "No label found for $l10nId in browserIcon.ftl."
        }

        $patchedFtl = [regex]::Replace($ftlText, $ftlPattern, ('${1}${2}' + $Label))
        Set-ZipEntryBytes -Archive $browserArchive -Entry $ftlEntry -Bytes ([System.Text.Encoding]::UTF8.GetBytes($patchedFtl))
        Write-Ok "Renamed $l10nId to '$Label'"
    }
}
catch {
    Write-Warn "Patching the artwork failed: $($_.Exception.Message)"
    Write-Warn 'Restoring the original files.'
    foreach ($archive in @($RootOmniJaPath, $OmniJaPath)) {
        $backup = "$archive.gx-backup"
        if (Test-Path -LiteralPath $backup) { Copy-Item -LiteralPath $backup -Destination $archive -Force }
    }
    throw
}
finally {
    $browserArchive.Dispose()
}

# --- 3. verify --------------------------------------------------------------
$verifyRoot = [System.IO.Compression.ZipFile]::OpenRead($RootOmniJaPath)
try {
    $managerEntry = Get-ZipEntry -Archive $verifyRoot -Pattern "*$MANAGER_ENTRY"
    $source = Get-ZipEntryText -Archive $verifyRoot -Entry $managerEntry
    if ($source -notmatch [regex]::Escape("chrome://browser/content/icons/$PreviewIconName")) {
        throw 'The patched icon manager does not point at the GX artwork.'
    }
}
catch {
    Write-Warn "Verification failed: $($_.Exception.Message)"
    Write-Warn 'Restoring the original files.'
    foreach ($archive in @($RootOmniJaPath, $OmniJaPath)) {
        $backup = "$archive.gx-backup"
        if (Test-Path -LiteralPath $backup) { Copy-Item -LiteralPath $backup -Destination $archive -Force }
    }
    throw
}
finally {
    $verifyRoot.Dispose()
}

$verifyBrowser = [System.IO.Compression.ZipFile]::OpenRead($OmniJaPath)
try {
    $iconEntryName = if ($TargetIconId -eq 'default') {
        "$BROWSER_ICON_DIR/$PreviewIconName"
    }
    else {
        "$BROWSER_ICON_DIR/floorp-$($TargetIconId.Substring('floorp'.Length)).png"
    }
    $iconEntry = Get-ZipEntry -Archive $verifyBrowser -Pattern "*$iconEntryName"
    if (-not $iconEntry) {
        throw "The patched browser omni.ja is missing $iconEntryName."
    }
}
finally {
    $verifyBrowser.Dispose()
}

Write-Ok 'Patched and verified.'
Write-Host ''
Write-Step 'Next:'
Write-Host '  1. Start Floorp.'
Write-Host '  2. Settings > Appearance > Browser icon.'
if ($Label) {
    Write-Host "  3. Pick '$Label' - Floorp copies it to the taskbar, Desktop and Start menu."
}
else {
    Write-Host "  3. Pick the '$TargetIconId' entry - Floorp copies it to the taskbar, Desktop and Start menu."
}
Write-Host '  4. A Floorp update replaces omni.ja, so run this script again afterwards.'
