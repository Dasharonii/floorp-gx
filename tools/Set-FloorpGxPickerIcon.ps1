<#
.SYNOPSIS
    Optional: makes the Floorp GX icon appear in Floorp's own browser-icon picker.

.DESCRIPTION
    Floorp 12.17+ ships a browser-icon picker (Settings > Appearance > Browser icon) with
    about thirty icons. The list is hardcoded in the browser, so a userChrome theme cannot
    add an entry to it.

    This script takes a different route: it edits the installed Floorp so that one of the
    built-in entries - "Floorp Asagao" by default - is replaced by the GX artwork and
    renamed to "Floorp GX". Nothing else is touched, and the catalog id stays the same, so
    the browser behaves exactly as if the icon had shipped with it.

    What is edited, inside <install>\browser\omni.ja:
      * chrome/browser/content/browser/icons/floorp-asagao.png  <- chrome/icons/floorp-gx-1024.png
      * localization/en-US/browser/preferences/browserIcon.ftl <- label changed to "Floorp GX"

    After running it, restart Floorp and pick "Floorp GX" in Settings > Appearance >
    Browser icon. Floorp then writes the icon to <profile>/floorp-custom-icons/floorpAsagao.ico
    and applies it to the taskbar, Desktop and Start menu shortcuts, just like any other
    icon from the picker.

    A Floorp update replaces omni.ja, so the script has to be run again afterwards.

    The original omni.ja is kept next to it as omni.ja.gx-backup; -Undo restores it.

.PARAMETER BrowserPath
    Path to floorp.exe, or to the folder it lives in. Auto-detected when omitted.

.PARAMETER OmniJaPath
    Path to the browser\omni.ja to patch. Derived from BrowserPath when omitted.

.PARAMETER IconPng
    The 1024x1024 PNG to install. Defaults to the copy shipped with the theme.

.PARAMETER Label
    Name shown in the picker. Defaults to "Floorp GX".

.PARAMETER TargetIconId
    Which built-in Floorp icon to replace. Defaults to "asagao".

.PARAMETER Undo
    Restore omni.ja from the backup.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\Set-FloorpGxPickerIcon.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\Set-FloorpGxPickerIcon.ps1 -Undo
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $BrowserPath,
    [string] $OmniJaPath,
    [string] $IconPng,
    [string] $Label = 'Floorp GX',
    [string] $TargetIconId = 'asagao',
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

function Write-Step { param([string] $Message) Write-Host $Message -ForegroundColor Cyan }
function Write-Ok   { param([string] $Message) Write-Host $Message -ForegroundColor Green }
function Write-Warn { param([string] $Message) Write-Host $Message -ForegroundColor Yellow }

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
            return (Resolve-Path -LiteralPath $path).Path
        }
    }

    return $null
}

function Resolve-FilePath {
    param([string] $Path)

    $resolved = Resolve-Path -LiteralPath $Path -ErrorAction SilentlyContinue
    if (-not $resolved) { return $null }
    if ($resolved -is [System.Management.Automation.PathInfo]) { return $resolved.ProviderPath }
    return [string]$resolved
}

function Get-ZipEntry {
    param([System.IO.Compression.ZipArchive] $Archive, [string] $Pattern)

    foreach ($entry in $Archive.Entries) {
        if ($entry.FullName -like $Pattern) { return $entry }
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

function Set-ZipEntryBytes {
    param([System.IO.Compression.ZipArchive] $Archive, [System.IO.Compression.ZipArchiveEntry] $Entry, [byte[]] $Bytes)

    $stream = $Entry.Open()
    $stream.SetLength(0)
    $stream.Write($Bytes, 0, $Bytes.Length)
    $stream.Flush()
    $stream.Dispose()
}

$exe = Resolve-FloorpExecutable -Hint $BrowserPath
if (-not $exe) {
    throw 'Could not find floorp.exe. Pass -BrowserPath with the path to floorp.exe or its folder.'
}

if (-not $OmniJaPath) {
    # The browser resources live in <install>\browser\omni.ja, next to the
    # executable. Some builds put the executable one folder deeper.
    $exeFolder = Split-Path -Parent $exe
    $candidates = @(
        (Join-Path $exeFolder 'browser\omni.ja'),
        (Join-Path (Split-Path -Parent $exeFolder) 'browser\omni.ja')
    )
    foreach ($candidate in $candidates) {
        $resolved = Resolve-FilePath -Path $candidate
        if ($resolved) { $OmniJaPath = $resolved; break }
    }
    if (-not $OmniJaPath) {
        throw "omni.ja not found. Looked in: $($candidates -join ', ')"
    }
}
else {
    $OmniJaPath = (Resolve-FilePath -Path $OmniJaPath)
    if (-not $OmniJaPath) {
        throw "omni.ja not found: $OmniJaPath"
    }
}
$backupPath = "$OmniJaPath.gx-backup"

if ($Undo) {
    if (-not (Test-Path -LiteralPath $backupPath)) {
        Write-Warn "No backup at $backupPath - nothing to undo."
        exit 0
    }
    if (Test-FileLocked -Path $OmniJaPath) {
        throw 'Close Floorp before undoing the patch (omni.ja is in use).'
    }
    if ($PSCmdlet.ShouldProcess($OmniJaPath, 'Restore the original omni.ja')) {
        Copy-Item -LiteralPath $backupPath -Destination $OmniJaPath -Force
        Write-Ok "Restored the original omni.ja. Restart Floorp."
    }
    return
}

if (Test-FileLocked -Path $OmniJaPath) {
    throw "Close Floorp before patching it (omni.ja is in use). [$OmniJaPath]"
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

Write-Step "omni.ja : $OmniJaPath"
Write-Step "icon    : $png"
Write-Step "name    : $Label"

if (-not (Test-Path -LiteralPath $backupPath)) {
    Copy-Item -LiteralPath $OmniJaPath -Destination $backupPath -Force
    Write-Ok "Backup written to $backupPath"
}
else {
    Write-Step "Backup already exists, keeping it: $backupPath"
}

$archive = [System.IO.Compression.ZipFile]::Open($OmniJaPath, [System.IO.Compression.ZipArchiveMode]::Update)
try {
    $iconEntry = Get-ZipEntry -Archive $archive -Pattern "*/icons/floorp-$TargetIconId.png"
    if (-not $iconEntry) {
        throw "Could not find the floorp-$TargetIconId.png icon inside omni.ja."
    }

    $ftlEntry = Get-ZipEntry -Archive $archive -Pattern '*/browser/preferences/browserIcon.ftl'
    if (-not $ftlEntry) {
        throw 'Could not find browserIcon.ftl inside omni.ja.'
    }

    $ftlReader = New-Object System.IO.StreamReader($ftlEntry.Open())
    $ftlText = $ftlReader.ReadToEnd()
    $ftlReader.Dispose()

    $pattern = '(?ms)(^appearance-browser-icon-' + [regex]::Escape($TargetIconId) + '\s*=\s*\r?\n)(\s*\.label\s*=\s*)([^\r\n]*)'
    if ($ftlText -notmatch $pattern) {
        throw "No label found for appearance-browser-icon-$TargetIconId in browserIcon.ftl."
    }

    $newLabel = if ($Label -eq '') { 'Floorp GX' } else { $Label }
    $patchedFtl = [regex]::Replace($ftlText, $pattern, ('${1}${2}' + $newLabel))

    Set-ZipEntryBytes -Archive $archive -Entry $iconEntry -Bytes ([System.IO.File]::ReadAllBytes($png))
    Set-ZipEntryBytes -Archive $archive -Entry $ftlEntry -Bytes ([System.Text.Encoding]::UTF8.GetBytes($patchedFtl))

    Write-Ok "Patched $($iconEntry.FullName) and $($ftlEntry.FullName)"
}
catch {
    Write-Warn "Patching failed: $($_.Exception.Message)"
    Write-Warn 'Restoring the original omni.ja.'
    Copy-Item -LiteralPath $backupPath -Destination $OmniJaPath -Force
    throw
}
finally {
    $archive.Dispose()
}

# Verify the result before declaring success.
$verify = [System.IO.Compression.ZipFile]::OpenRead($OmniJaPath)
try {
    $iconEntry = Get-ZipEntry -Archive $verify -Pattern "*/icons/floorp-$TargetIconId.png"
    $ftlEntry = Get-ZipEntry -Archive $verify -Pattern '*/browser/preferences/browserIcon.ftl'
    if (-not $iconEntry -or -not $ftlEntry) {
        throw 'The patched omni.ja is missing the expected entries.'
    }

    $reader = New-Object System.IO.StreamReader($ftlEntry.Open())
    $checkText = $reader.ReadToEnd()
    $reader.Dispose()
    if ($checkText -notmatch [regex]::Escape($newLabel)) {
        throw "The label '$newLabel' was not found in the patched browserIcon.ftl."
    }
}
catch {
    Write-Warn "Verification failed: $($_.Exception.Message)"
    Write-Warn 'Restoring the original omni.ja.'
    Copy-Item -LiteralPath $backupPath -Destination $OmniJaPath -Force
    throw
}
finally {
    $verify.Dispose()
}

Write-Ok 'omni.ja patched and verified.'
Write-Host ''
Write-Step 'Next:'
Write-Host '  1. Start Floorp.'
Write-Host '  2. Settings > Appearance > Browser icon > More icons.'
Write-Host "  3. Pick '$newLabel' - Floorp copies it to the taskbar, Desktop and Start menu."
Write-Host '  4. A Floorp update replaces omni.ja, so run this script again afterwards.'
