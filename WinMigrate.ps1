#Requires -Version 5.1
<#
.SYNOPSIS
    WinMigrate - move your apps and settings to a clean Windows install.

.DESCRIPTION
    Backup  (old PC): finds the apps you use, lets you edit the list, and saves the list,
                      app settings, Windows settings, browser profiles, game saves and
                      chosen folders into a single zip.
    Restore (new PC): installs the apps with winget (Chocolatey as fallback) and puts
                      every saved setting back where it belongs.

    Start it with Start-WinMigrate.cmd (asks for administrator rights).

.PARAMETER Mode
    Backup or Restore. If omitted a small window asks.

.PARAMETER ZipPath
    Restore only: the backup zip to open right away.
#>
param(
    [ValidateSet('', 'Backup', 'Restore')][string]$Mode = '',
    [string]$ZipPath = ''
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    # Windows Forms dialogs need a single-threaded apartment.
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$PSCommandPath`"")
    if ($Mode) { $argList += @('-Mode', $Mode) }
    if ($ZipPath) { $argList += @('-ZipPath', "`"$ZipPath`"") }
    Start-Process -FilePath (Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList $argList
    return
}

$Global:WM = @{ Root = $PSScriptRoot }

# Files copied from a downloaded zip carry a "downloaded from the internet" mark.
Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue

foreach ($name in @('Common', 'Discovery', 'WindowsSettings', 'Backup', 'Restore', 'Gui')) {
    . (Join-Path $PSScriptRoot "src\$name.ps1")
}
$Global:WM.Root = $PSScriptRoot

# Make every WinMigrate function global so GUI closures (GetNewClosure) can call them.
Get-ChildItem function: | Where-Object { $_.ScriptBlock.File -and $_.ScriptBlock.File.StartsWith($PSScriptRoot, [StringComparison]::OrdinalIgnoreCase) } |
    ForEach-Object { Set-Item -Path ('function:global:' + $_.Name) -Value $_.ScriptBlock }

try {
    if (-not $Mode) { $Mode = Show-WMModeChooser }
    switch ($Mode) {
        'Backup'  { Show-WMBackupForm }
        'Restore' { Show-WMRestoreForm -ZipPath $ZipPath }
        default   { }
    }
} catch {
    Write-WMLog "Unexpected error: $($_.Exception.Message)`r`n$($_.ScriptStackTrace)" 'ERROR'
    [System.Windows.Forms.MessageBox]::Show("Unexpected error:`r`n$($_.Exception.Message)`r`n`r`nLog: $($Global:WM.LogFile)", 'WinMigrate', 'OK', 'Error') | Out-Null
}
