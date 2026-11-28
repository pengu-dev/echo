# Restore.ps1 - installs apps on the new Windows and puts the saved settings back.

# ---------------------------------------------------------------- package managers

function Test-WMWingetWorks {
    param([string]$Path)
    if (-not $Path) { return $false }
    $r = Invoke-WMProcess -FilePath $Path -ArgumentList @('--version') -TimeoutSec 60
    return ($r.ExitCode -eq 0)
}

function Initialize-WMWinget {
    if ($Global:WM.WingetReady) { return $Global:WM.WingetReady }
    Set-WMStatus 'Checking winget...'
    $w = Get-WMWingetPath
    if ($w -and (Test-WMWingetWorks $w)) { $Global:WM.WingetReady = $w; return $w }

    Write-WMLog 'winget is not ready yet - registering App Installer...'
    try { Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -ErrorAction Stop } catch { Write-WMLog "Register App Installer: $($_.Exception.Message)" 'WARN' }
    $w = Get-WMWingetPath
    if ($w -and (Test-WMWingetWorks $w)) { $Global:WM.WingetReady = $w; return $w }

    Write-WMLog 'Installing winget with Microsoft''s Repair-WinGetPackageManager (needs internet, a few minutes)...'
    $script = @'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope AllUsers | Out-Null
Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
Install-Module -Name Microsoft.WinGet.Client -Force -Scope AllUsers -AllowClobber
Import-Module Microsoft.WinGet.Client
Repair-WinGetPackageManager -AllUsers -Force -Latest
'@
    $r = Invoke-WMPowerShell -Script $script -TimeoutSec 1200 -Label 'Installing winget'
    if ($r.ExitCode -ne 0) { Write-WMLog "Repair-WinGetPackageManager: $(Get-WMOutputTail $r)" 'WARN' }
    $w = Get-WMWingetPath
    if ($w -and (Test-WMWingetWorks $w)) { $Global:WM.WingetReady = $w; Write-WMLog 'winget is ready.' 'OK'; return $w }

    Write-WMLog 'Trying the App Installer package from aka.ms/getwinget...'
    try {
        $tmp = Join-Path $env:TEMP 'WinMigrate-AppInstaller.msixbundle'
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -Uri 'https://aka.ms/getwinget' -OutFile $tmp -UseBasicParsing
        Add-AppxPackage -Path $tmp -ErrorAction Stop
    } catch { Write-WMLog "App Installer download/install failed: $($_.Exception.Message)" 'WARN' }
    $w = Get-WMWingetPath
    if ($w -and (Test-WMWingetWorks $w)) { $Global:WM.WingetReady = $w; return $w }
    Write-WMLog 'winget could not be set up. Chocolatey will be used where possible.' 'ERROR'
    return $null
}

function Initialize-WMChoco {
    if ($Global:WM.ChocoReady) { return $Global:WM.ChocoReady }
    if ($Global:WM.ChocoFailed) { return $null }
    $path = Join-Path $env:ProgramData 'chocolatey\bin\choco.exe'
    if (-not (Test-Path -LiteralPath $path)) {
        $c = Get-Command choco.exe -ErrorAction SilentlyContinue
        if ($c) { $path = $c.Source }
    }
    if (-not (Test-Path -LiteralPath $path)) {
        Write-WMLog 'Installing Chocolatey (fallback package manager)...'
        $script = @'
Set-ExecutionPolicy Bypass -Scope Process -Force
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
Invoke-Expression ((New-Object System.Net.WebClient).DownloadString('https://community.chocolatey.org/install.ps1'))
'@
        $r = Invoke-WMPowerShell -Script $script -TimeoutSec 900 -Label 'Installing Chocolatey'
        if ($r.ExitCode -ne 0) { Write-WMLog "Chocolatey install: $(Get-WMOutputTail $r)" 'WARN' }
        Update-WMEnvPath
    }
    if (Test-Path -LiteralPath $path) { $Global:WM.ChocoReady = $path; return $path }
    $Global:WM.ChocoFailed = $true
    Write-WMLog 'Chocolatey is not available.' 'WARN'
    return $null
}

function Test-WMWingetSuccess {
    param($Result)
    $hex = '{0:X8}' -f $Result.ExitCode
    # 0 ok | 8A15002B no newer version (already installed) | 8A150061 already installed
    # 8A150109 restart required to finish | 8A15010D another version already installed
    if ($Result.ExitCode -in @(0, 1641, 3010)) { return $true }
    if ($hex -in @('8A15002B', '8A150061', '8A150109', '8A15010D')) { return $true }
    return $false
}

function Get-WMCleanSearchName {
    param([string]$Name)
    $n = $Name -replace '\(.*?\)', '' -replace '\bv?\d+(\.\d+)+\b', '' -replace '\b(x64|x86|64-bit|32-bit)\b', ''
    return ($n -replace '\s{2,}', ' ').Trim(' ', '-')
}

function Install-WMApp {
    param($App, [bool]$UseChoco)
    $agree = @('--accept-package-agreements', '--accept-source-agreements', '--silent')
    $winget = $null
    if ($App.wingetId -or -not $App.chocoId) { $winget = Initialize-WMWinget }
    $why = New-Object System.Collections.Generic.List[string]

    if ($App.wingetId -and $winget) {
        $src = if ($App.wingetSource) { [string]$App.wingetSource } else { 'winget' }
        $wa = @('install', '--id', [string]$App.wingetId, '--exact', '--source', $src) + $agree
        $r = Invoke-WMProcess -FilePath $winget -ArgumentList $wa -TimeoutSec 1800 -Label "Installing $($App.name) with winget"
        if (Test-WMWingetSuccess $r) { return @{ Ok = $true; Method = "winget ($($App.wingetId))" } }
        $why.Add(('winget exit 0x{0:X8}: {1}' -f $r.ExitCode, (Get-WMOutputTail $r 3)))
    }
    if ($App.wingetId -and -not $winget) { $why.Add('winget is not available on this PC') }
    if ($UseChoco -and $App.chocoId) {
        $choco = Initialize-WMChoco
        if ($choco) {
            $r = Invoke-WMProcess -FilePath $choco -ArgumentList @('install', [string]$App.chocoId, '-y', '--no-progress') -TimeoutSec 1800 -Label "Installing $($App.name) with Chocolatey"
            if ($r.ExitCode -in @(0, 1641, 3010)) { return @{ Ok = $true; Method = "Chocolatey ($($App.chocoId))" } }
            $why.Add(('choco exit {0}: {1}' -f $r.ExitCode, (Get-WMOutputTail $r 3)))
        }
    }
    if (-not $App.wingetId -and $winget -and $App.category -ne 'Game') {
        $search = Get-WMCleanSearchName $App.name
        if ($search.Length -ge 3) {
            $wa = @('install', '--name', $search, '--exact', '--source', 'winget') + $agree
            $r = Invoke-WMProcess -FilePath $winget -ArgumentList $wa -TimeoutSec 1800 -Label "Installing $($App.name) (search by name)"
            if (Test-WMWingetSuccess $r) { return @{ Ok = $true; Method = "winget (by name '$search')" } }
            $why.Add("no package found named '$search'")
        }
    }
    if ($why.Count -eq 0) { $why.Add('no package manager ID known') }
    return @{ Ok = $false; Method = ''; Reason = ($why -join '; ') }
}

# ---------------------------------------------------------------- settings restore

function Restore-WMAppSettings {
    param($Backup, $App, [string]$OldProfile)
    $res = @{ Ok = 0; Failed = 0 }
    foreach ($s in @($App.settings)) {
        if (-not $s) { continue }
        try {
            switch ([string]$s.type) {
                'files' {
                    $dest = Resolve-WMPortablePath ([string]$s.path)
                    if ($s.isFile) { [void](Expand-WMBackupFile -Backup $Backup -Archive $s.archive -TargetFile $dest) }
                    else {
                        $st = Expand-WMBackupItem -Backup $Backup -Archive $s.archive -Destination $dest -Label $App.name
                        if ($st.Errors -gt 0) { throw "$($st.Errors) files could not be written" }
                    }
                }
                'registry' {
                    $tmp = Join-Path $env:TEMP ('WinMigrate-' + [guid]::NewGuid().ToString('N') + '.reg')
                    [void](Expand-WMBackupFile -Backup $Backup -Archive $s.archive -TargetFile $tmp)
                    $ok = Import-WMRegFile -File $tmp -OldProfile $OldProfile
                    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
                    if (-not $ok) { throw "registry import of $($s.key) failed" }
                }
                'command' {
                    Update-WMEnvPath
                    $text = Read-WMBackupText -Backup $Backup -Archive $s.archive
                    $lines = @($text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
                    $n = 0
                    foreach ($l in $lines) {
                        $cmd = ([string]$s.import).Replace('{item}', $l)
                        $r = Invoke-WMProcess -FilePath 'cmd.exe' -ArgumentList @('/c', $cmd) -TimeoutSec 300 -Label "$($App.name): $l"
                        if ($r.ExitCode -eq 0) { $n++ } else { Write-WMLog "$($App.name): '$cmd' failed" 'WARN' }
                    }
                    Write-WMLog ('{0}: {1}/{2} items re-installed' -f $App.name, $n, $lines.Count)
                }
            }
            $res.Ok++
        } catch {
            $res.Failed++
            Write-WMLog ('{0}: settings restore problem: {1}' -f $App.name, $_.Exception.Message) 'WARN'
        }
    }
    return $res
}

function Restore-WMBrowser {
    param($Backup, $Browser)
    Stop-WMProcesses $Browser.processes
    $dest = Resolve-WMPortablePath ([string]$Browser.path)
    if (Test-Path -LiteralPath $dest) {
        $bak = '{0}.before-winmigrate-{1:yyyyMMdd-HHmmss}' -f $dest, (Get-Date)
        try { Rename-Item -LiteralPath $dest -NewName ([IO.Path]::GetFileName($bak)) -ErrorAction Stop; Write-WMLog "Existing $($Browser.name) profile kept as $bak" }
        catch { Write-WMLog "Could not move the existing $($Browser.name) profile aside, merging instead: $($_.Exception.Message)" 'WARN' }
    }
    return (Expand-WMBackupItem -Backup $Backup -Archive $Browser.archive -Destination $dest -Label $Browser.name)
}

function Restart-WMExplorer {
    Write-WMLog 'Restarting Explorer to apply settings...'
    Get-Process -Name explorer -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 3
    if (-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
}

# ---------------------------------------------------------------- main restore

function Invoke-WMRestore {
    param(
        $Backup,
        $Apps,             # manifest app entries with added .DoInstall / .DoSettings
        $WindowsSettings,  # manifest windows entries
        $Browsers, $GameSaves, $Folders,   # manifest entries with .Dest
        [bool]$UseChoco = $true,
        [bool]$RestartExplorer = $true,
        [scriptblock]$OnProgress
    )
    $Global:WM.Cancel = $false
    $old = [string]$Backup.Manifest.source.userProfile
    $report = @{
        Installed = (New-Object System.Collections.Generic.List[object])
        Failed    = (New-Object System.Collections.Generic.List[object])
        Settings  = (New-Object System.Collections.Generic.List[object])
        Problems  = (New-Object System.Collections.Generic.List[string])
    }
    $Apps = @($Apps); $WindowsSettings = @($WindowsSettings); $Browsers = @($Browsers); $GameSaves = @($GameSaves); $Folders = @($Folders)
    $installList = @($Apps | Where-Object { $_.DoInstall })
    $settingsList = @($Apps | Where-Object { $_.DoSettings -and @($_.settings).Count -gt 0 })
    $total = [Math]::Max(1, $installList.Count * 3 + $settingsList.Count + $WindowsSettings.Count + $Browsers.Count + $GameSaves.Count + $Folders.Count)
    $counter = @{ Done = 0 }
    $tick = { param([int]$w = 1) $counter.Done += $w; if ($OnProgress) { & $OnProgress ([int][Math]::Min(99, 100 * $counter.Done / $total)) } }

    # 1. Install apps
    if ($installList.Count -gt 0) {
        Write-WMLog ("Installing {0} apps..." -f $installList.Count)
        $n = 0
        foreach ($a in $installList) {
            if ($Global:WM.Cancel) { break }
            $n++
            Write-WMLog ("[{0}/{1}] {2}" -f $n, $installList.Count, $a.name)
            $r = Install-WMApp -App $a -UseChoco $UseChoco
            if ($r.Ok) {
                Write-WMLog ("Installed {0} via {1}" -f $a.name, $r.Method) 'OK'
                $report.Installed.Add([pscustomobject]@{ Name = $a.name; Method = $r.Method })
            } else {
                Write-WMLog ("Could not install {0}: {1}" -f $a.name, $r.Reason) 'ERROR'
                $report.Failed.Add([pscustomobject]@{ Name = $a.name; Reason = $r.Reason; Url = [string]$a.url; Notes = [string]$a.notes })
            }
            & $tick 3
        }
        Update-WMEnvPath
    }

    # 2. App settings (close apps that auto-started after installing)
    foreach ($a in $settingsList) {
        if ($Global:WM.Cancel) { break }
        Set-WMStatus "Restoring settings: $($a.name)"
        Stop-WMProcesses $a.processes
        $r = Restore-WMAppSettings -Backup $Backup -App $a -OldProfile $old
        $report.Settings.Add([pscustomobject]@{ Name = $a.name; Ok = $r.Ok; Failed = $r.Failed })
        if ($r.Failed -gt 0) { $report.Problems.Add("$($a.name): $($r.Failed) settings item(s) could not be restored") }
        else { Write-WMLog "Settings restored: $($a.name)" 'OK' }
        & $tick
    }

    # 3. Browsers
    foreach ($b in $Browsers) {
        if ($Global:WM.Cancel) { break }
        Set-WMStatus "Restoring browser: $($b.name)"
        try {
            $st = Restore-WMBrowser -Backup $Backup -Browser $b
            Write-WMLog ('Browser {0}: {1} files restored' -f $b.name, $st.Files) 'OK'
            if ($st.Errors -gt 0) { $report.Problems.Add("$($b.name): $($st.Errors) files could not be written") }
        } catch { $report.Problems.Add("$($b.name): $($_.Exception.Message)"); Write-WMLog "Browser $($b.name): $($_.Exception.Message)" 'ERROR' }
        & $tick
    }

    # 4. Game saves and extra folders
    foreach ($g in @($GameSaves + $Folders)) {
        if ($Global:WM.Cancel) { break }
        if (-not $g) { continue }
        Set-WMStatus "Restoring: $($g.name)"
        try {
            $st = Expand-WMBackupItem -Backup $Backup -Archive $g.archive -Destination $g.Dest -Label $g.name
            Write-WMLog ('{0}: {1} files restored to {2}' -f $g.name, $st.Files, $g.Dest) 'OK'
            if ($st.Errors -gt 0) { $report.Problems.Add("$($g.name): $($st.Errors) files could not be written") }
        } catch { $report.Problems.Add("$($g.name): $($_.Exception.Message)"); Write-WMLog "$($g.name): $($_.Exception.Message)" 'ERROR' }
        & $tick
    }

    # 5. Windows settings (definition order: pinned apps last)
    $defs = Get-WMWindowsSettingDefinitions
    $needExplorer = $false
    foreach ($def in $defs) {
        if ($Global:WM.Cancel) { break }
        $w = $WindowsSettings | Where-Object { $_.id -eq $def.Id } | Select-Object -First 1
        if (-not $w) { continue }
        Set-WMStatus "Restoring Windows setting: $($def.Name)"
        $dir = Join-Path $env:TEMP ('WinMigrate-win-' + $def.Id + '-' + [guid]::NewGuid().ToString('N'))
        try {
            [void](Expand-WMBackupItem -Backup $Backup -Archive $w.archive -Destination $dir)
            & $def.Restore @{ Dir = $dir; Meta = $w.meta; OldProfile = $old } $def
            if ($def.RestartExplorer) { $needExplorer = $true }
            Write-WMLog "Windows setting restored: $($def.Name)" 'OK'
        } catch {
            $report.Problems.Add("$($def.Name): $($_.Exception.Message)")
            Write-WMLog "Windows setting $($def.Name) failed: $($_.Exception.Message)" 'ERROR'
        }
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
        & $tick
    }
    if ($needExplorer -and $RestartExplorer -and -not $Global:WM.Cancel) { Restart-WMExplorer }

    $reportFile = Write-WMRestoreReport -Report $report -Backup $Backup
    if ($OnProgress) { & $OnProgress 100 }
    Write-WMLog ("Restore finished. Installed {0}, failed {1}, other problems {2}. Report: {3}" -f $report.Installed.Count, $report.Failed.Count, $report.Problems.Count, $reportFile) 'OK'
    return @{ Report = $report; ReportFile = $reportFile }
}

function ConvertTo-WMHtml {
    param([string]$Text)
    return [Net.WebUtility]::HtmlEncode($Text)
}

function Write-WMRestoreReport {
    param($Report, $Backup)
    $desk = [Environment]::GetFolderPath('Desktop')
    $file = Join-Path $desk 'WinMigrate restore report.html'
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append('<!DOCTYPE html><html><head><meta charset="utf-8"><title>WinMigrate restore report</title><style>')
    [void]$sb.Append('body{font-family:Segoe UI,Arial,sans-serif;margin:2em;max-width:60em;color:#222}h1{font-size:1.6em}h2{margin-top:1.6em;font-size:1.2em}')
    [void]$sb.Append('table{border-collapse:collapse;width:100%}td,th{border-bottom:1px solid #ddd;padding:.35em .5em;text-align:left;vertical-align:top}')
    [void]$sb.Append('.bad{color:#b00020}.ok{color:#0a7d27}.note{color:#555;font-size:.9em}</style></head><body>')
    [void]$sb.Append('<h1>WinMigrate restore report</h1>')
    [void]$sb.Append(('<p class="note">Backup from {0} ({1}). Restored {2}. Full log: {3}</p>' -f (ConvertTo-WMHtml $Backup.Manifest.source.computer), (ConvertTo-WMHtml $Backup.Manifest.created), (Get-Date).ToString('s'), (ConvertTo-WMHtml $Global:WM.LogFile)))

    [void]$sb.Append(('<h2 class="bad">Needs your attention: {0} app(s) to install by hand</h2>' -f $Report.Failed.Count))
    if ($Report.Failed.Count -gt 0) {
        [void]$sb.Append('<table><tr><th>App</th><th>Get it</th><th>Why it failed</th></tr>')
        foreach ($f in $Report.Failed) {
            $link = if ($f.Url -and $f.Url -match '^https?://') { $f.Url } else { 'https://www.bing.com/search?q=' + [Uri]::EscapeDataString($f.Name + ' download') }
            $settingsNote = if ($f.Notes) { '<br><span class="note">' + (ConvertTo-WMHtml $f.Notes) + '</span>' } else { '' }
            [void]$sb.Append(('<tr><td>{0}{1}</td><td><a href="{2}">{3}</a></td><td class="note">{4}</td></tr>' -f (ConvertTo-WMHtml $f.Name), $settingsNote, (ConvertTo-WMHtml $link), $(if ($f.Url) { 'Download page' } else { 'Search the web' }), (ConvertTo-WMHtml $f.Reason)))
        }
        [void]$sb.Append('</table><p class="note">Tip: install these, then run WinMigrate Restore again with only "Restore settings" ticked for them.</p>')
    } else { [void]$sb.Append('<p class="ok">Nothing - every selected app installed.</p>') }

    if ($Report.Problems.Count -gt 0) {
        [void]$sb.Append('<h2 class="bad">Other problems</h2><ul>')
        foreach ($p in $Report.Problems) { [void]$sb.Append('<li>' + (ConvertTo-WMHtml $p) + '</li>') }
        [void]$sb.Append('</ul>')
    }

    [void]$sb.Append(('<h2 class="ok">Installed: {0}</h2><table><tr><th>App</th><th>How</th></tr>' -f $Report.Installed.Count))
    foreach ($i in $Report.Installed) { [void]$sb.Append(('<tr><td>{0}</td><td class="note">{1}</td></tr>' -f (ConvertTo-WMHtml $i.Name), (ConvertTo-WMHtml $i.Method))) }
    [void]$sb.Append('</table>')

    [void]$sb.Append('<h2>Still to do by hand</h2><ul>')
    [void]$sb.Append('<li>Sign in to your browsers, Microsoft account, OneDrive, Steam, Discord, etc.</li>')
    [void]$sb.Append('<li>Chrome / Edge / Brave saved passwords and cookies are encrypted per Windows install: use browser sync, or export passwords to CSV on the old PC and import them here.</li>')
    [void]$sb.Append('<li>Default apps (browser, PDF reader, media player) must be chosen in Settings &gt; Apps &gt; Default apps - Windows does not allow tools to set them.</li>')
    [void]$sb.Append('<li>Install drivers (GPU, chipset, peripherals) from the manufacturer if Windows Update did not.</li>')
    [void]$sb.Append('<li>Sign out and back in (or restart) so mouse, keyboard, fonts and environment variables fully apply.</li>')
    [void]$sb.Append('</ul></body></html>')
    [IO.File]::WriteAllText($file, $sb.ToString(), (New-Object Text.UTF8Encoding($false)))
    return $file
}
