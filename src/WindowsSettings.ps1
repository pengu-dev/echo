# WindowsSettings.ps1 - the optional Windows settings shown as toggles.
# Each definition has a Backup and a Restore scriptblock:
#   Backup  param($ctx, $def): write files into $ctx.Dir, return a small metadata hashtable
#   Restore param($ctx, $def): read files from $ctx.Dir ($ctx.OldProfile = old user folder)

function New-WMRegValueSetting {
    param([string]$Id, [string]$Name, [string]$Description, [bool]$Default = $true, [object[]]$Keys, [switch]$RestartExplorer)
    return [pscustomobject]@{
        Id = $Id; Name = $Name; Description = $Description; Default = $Default; Sensitive = $false
        RestartExplorer = [bool]$RestartExplorer; Keys = $Keys
        Backup  = {
            param($ctx, $def)
            $vals = @(foreach ($k in $def.Keys) { Get-WMRegValues -Key $k.Key -Names $k.Names })
            if ($vals.Count -eq 0) { return $null }
            Save-WMJson (Join-Path $ctx.Dir 'values.json') $vals
            return @{ Values = $vals.Count }
        }
        Restore = {
            param($ctx, $def)
            $vals = Read-WMJson (Join-Path $ctx.Dir 'values.json')
            $n = Set-WMRegValues -Values $vals -OldProfile $ctx.OldProfile
            Write-WMLog ('{0}: {1} values written' -f $def.Name, $n)
        }
    }
}

function New-WMCustomSetting {
    param([string]$Id, [string]$Name, [string]$Description, [bool]$Default = $true, [scriptblock]$Backup, [scriptblock]$Restore, [switch]$RestartExplorer, [switch]$Sensitive)
    return [pscustomobject]@{
        Id = $Id; Name = $Name; Description = $Description; Default = $Default; Sensitive = [bool]$Sensitive
        RestartExplorer = [bool]$RestartExplorer; Keys = $null; Backup = $Backup; Restore = $Restore
    }
}

$Global:WM.ExplorerAdvancedNames = @('HideFileExt', 'Hidden', 'ShowSuperHidden', 'LaunchTo', 'NavPaneShowAllFolders', 'NavPaneExpandToCurrentFolder',
    'SeparateProcess', 'ShowStatusBar', 'ShowInfoTip', 'HideDrivesWithNoMedia', 'AutoCheckSelect', 'ShowCompColor', 'ShowEncryptCompressedColor',
    'Start_TrackDocs', 'ShowSyncProviderNotifications', 'PersistBrowsers', 'DontPrettyPath', 'HideMergeConflicts')
$Global:WM.TaskbarAdvancedNames = @('TaskbarAl', 'TaskbarSmallIcons', 'TaskbarGlomLevel', 'MMTaskbarEnabled', 'MMTaskbarMode', 'MMTaskbarGlomLevel',
    'ShowTaskViewButton', 'TaskbarDa', 'TaskbarMn', 'TaskbarSi', 'TaskbarSd', 'TaskbarBadges', 'TaskbarFlashing', 'ShowCopilotButton',
    'Start_Layout', 'Start_IrisRecommendations', 'Start_TrackProgs', 'Start_AccountNotifications', 'Start_ShowClassicMode', 'TaskbarEndTask')

function Get-WMWindowsSettingDefinitions {
    if ($Global:WM.WinSettingDefs) { return $Global:WM.WinSettingDefs }
    $adv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
    $defs = New-Object System.Collections.Generic.List[object]

    $defs.Add((New-WMRegValueSetting -Id 'theme' -Name 'Theme: dark/light mode, accent color, transparency' -RestartExplorer `
        -Description 'App and Windows color mode, accent color, transparency effects.' -Keys @(
            @{ Key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'; Names = @('AppsUseLightTheme', 'SystemUsesLightTheme', 'EnableTransparency', 'ColorPrevalence') },
            @{ Key = 'HKCU:\Software\Microsoft\Windows\DWM'; Names = @('AccentColor', 'ColorizationColor', 'ColorizationAfterglow', 'ColorPrevalence', 'AccentColorInactive') },
            @{ Key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Accent'; Names = @('AccentPalette', 'AccentColorMenu', 'StartColorMenu') }
        )))

    $defs.Add((New-WMCustomSetting -Id 'wallpaper' -Name 'Desktop wallpaper' -Description 'Copies the current wallpaper image and fit style.' -Backup {
            param($ctx, $def)
            $desk = Get-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop' -ErrorAction SilentlyContinue
            $src = [string]$desk.WallPaper
            if (-not $src -or -not (Test-Path -LiteralPath $src)) { $src = Join-Path $env:APPDATA 'Microsoft\Windows\Themes\TranscodedWallpaper' }
            if (-not (Test-Path -LiteralPath $src)) { return $null }
            $ext = [IO.Path]::GetExtension($src); if (-not $ext) { $ext = '.jpg' }
            Copy-Item -LiteralPath $src -Destination (Join-Path $ctx.Dir ('wallpaper' + $ext)) -Force
            Save-WMJson (Join-Path $ctx.Dir 'style.json') @{ Style = [string]$desk.WallpaperStyle; Tile = [string]$desk.TileWallpaper; Ext = $ext }
            return @{ File = [IO.Path]::GetFileName($src) }
        } -Restore {
            param($ctx, $def)
            $style = Read-WMJson (Join-Path $ctx.Dir 'style.json')
            $img = Get-ChildItem -LiteralPath $ctx.Dir -Filter 'wallpaper*' | Select-Object -First 1
            if (-not $img) { return }
            $destDir = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Wallpapers'
            [void][IO.Directory]::CreateDirectory($destDir)
            $dest = Join-Path $destDir ('WinMigrate-wallpaper' + $img.Extension)
            Copy-Item -LiteralPath $img.FullName -Destination $dest -Force
            if ($style.Style) { Set-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop' -Name WallpaperStyle -Value $style.Style }
            if ($style.Tile) { Set-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop' -Name TileWallpaper -Value $style.Tile }
            if (-not ('WMWallpaper' -as [type])) {
                Add-Type -TypeDefinition 'using System.Runtime.InteropServices; public static class WMWallpaper { [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int SystemParametersInfo(int a, int b, string c, int d); }'
            }
            [void][WMWallpaper]::SystemParametersInfo(0x14, 0, $dest, 3)
            Write-WMLog "Wallpaper set: $dest"
        }))

    $defs.Add((New-WMRegValueSetting -Id 'mouse' -Name 'Mouse, pointer and touchpad' -Description 'Pointer speed, double-click speed, cursor scheme, touchpad gestures. Takes effect after signing out.' -Keys @(
            @{ Key = 'HKCU:\Control Panel\Mouse'; Names = $null },
            @{ Key = 'HKCU:\Control Panel\Cursors'; Names = $null },
            @{ Key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\PrecisionTouchPad'; Names = $null }
        )))

    $defs.Add((New-WMCustomSetting -Id 'keyboard' -Name 'Keyboard layouts and input languages' -Description 'Installed keyboard layouts / languages, repeat rate, Sticky Keys prompts.' -Backup {
            param($ctx, $def)
            $langs = @(Get-WinUserLanguageList | ForEach-Object { [pscustomobject]@{ Tag = $_.LanguageTag; Inputs = @($_.InputMethodTips) } })
            Save-WMJson (Join-Path $ctx.Dir 'languages.json') $langs
            $vals = @(
                Get-WMRegValues -Key 'HKCU:\Control Panel\Keyboard'
                Get-WMRegValues -Key 'HKCU:\Control Panel\Accessibility\StickyKeys' -Names @('Flags')
                Get-WMRegValues -Key 'HKCU:\Control Panel\Accessibility\ToggleKeys' -Names @('Flags')
                Get-WMRegValues -Key 'HKCU:\Control Panel\Accessibility\Keyboard Response' -Names @('Flags')
            )
            Save-WMJson (Join-Path $ctx.Dir 'values.json') $vals
            return @{ Languages = ($langs | ForEach-Object { $_.Tag }) -join ', ' }
        } -Restore {
            param($ctx, $def)
            $langs = @(Read-WMJson (Join-Path $ctx.Dir 'languages.json'))
            if ($langs.Count -gt 0 -and $langs[0]) {
                try {
                    $list = New-WinUserLanguageList $langs[0].Tag
                    for ($i = 1; $i -lt $langs.Count; $i++) { $list.Add([string]$langs[$i].Tag) }
                    for ($i = 0; $i -lt $langs.Count -and $i -lt $list.Count; $i++) {
                        $tips = @($langs[$i].Inputs | Where-Object { $_ })
                        if ($tips.Count -gt 0) { $list[$i].InputMethodTips.Clear(); foreach ($t in $tips) { $list[$i].InputMethodTips.Add([string]$t) } }
                    }
                    Set-WinUserLanguageList $list -Force
                    Write-WMLog ('Input languages set: {0}' -f (($langs | ForEach-Object { $_.Tag }) -join ', '))
                } catch { Write-WMLog "Could not set language list: $($_.Exception.Message)" 'WARN' }
            }
            [void](Set-WMRegValues -Values (Read-WMJson (Join-Path $ctx.Dir 'values.json')))
        }))

    $defs.Add((New-WMCustomSetting -Id 'region' -Name 'Region, formats and time zone' -Description 'Regional format (date/time/number), home location, time zone and custom format tweaks.' -Backup {
            param($ctx, $def)
            $info = @{ Culture = (Get-Culture).Name; GeoId = $null; TimeZone = (Get-TimeZone).Id }
            try { $info.GeoId = (Get-WinHomeLocation).GeoId } catch { }
            Save-WMJson (Join-Path $ctx.Dir 'region.json') $info
            $vals = @(Get-WMRegValues -Key 'HKCU:\Control Panel\International' -Names @('sShortDate', 'sLongDate', 'sShortTime', 'sTimeFormat', 'iFirstDayOfWeek',
                    'sDecimal', 'sThousand', 'sList', 'iMeasure', 'sCurrency', 'iPaperSize', 'iCurrDigits', 'iNegCurr', 'sGrouping', 'sYearMonth', 's1159', 's2359'))
            Save-WMJson (Join-Path $ctx.Dir 'values.json') $vals
            return @{ Culture = $info.Culture; TimeZone = $info.TimeZone }
        } -Restore {
            param($ctx, $def)
            $info = Read-WMJson (Join-Path $ctx.Dir 'region.json')
            try { if ($info.Culture) { Set-Culture -CultureInfo $info.Culture } } catch { Write-WMLog "Set-Culture failed: $($_.Exception.Message)" 'WARN' }
            try { if ($info.GeoId) { Set-WinHomeLocation -GeoId ([int]$info.GeoId) } } catch { }
            try { if ($info.TimeZone) { Set-TimeZone -Id $info.TimeZone } } catch { Write-WMLog "Set-TimeZone failed: $($_.Exception.Message)" 'WARN' }
            [void](Set-WMRegValues -Values (Read-WMJson (Join-Path $ctx.Dir 'values.json')))
            Write-WMLog ('Region: {0}, time zone {1}' -f $info.Culture, $info.TimeZone)
        }))

    $defs.Add((New-WMRegValueSetting -Id 'explorer' -Name 'File Explorer options' -RestartExplorer `
        -Description 'Show file extensions / hidden files, open to This PC, Quick Access history, full path in title, desktop icons.' -Keys @(
            @{ Key = $adv; Names = $Global:WM.ExplorerAdvancedNames },
            @{ Key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'; Names = @('ShowFrequent', 'ShowRecent', 'ShowCloudFilesInQuickAccess') },
            @{ Key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\CabinetState'; Names = @('FullPath') },
            @{ Key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel'; Names = $null }
        )))

    $defs.Add((New-WMRegValueSetting -Id 'taskbar' -Name 'Taskbar and Start preferences' -RestartExplorer `
        -Description 'Alignment, search box style, Task View / widgets buttons, combine buttons, Start recommendations, taskbar position.' -Keys @(
            @{ Key = $adv; Names = $Global:WM.TaskbarAdvancedNames },
            @{ Key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search'; Names = @('SearchboxTaskbarMode') },
            @{ Key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StuckRects3'; Names = @('Settings') }
        )))

    $defs.Add((New-WMCustomSetting -Id 'quickaccess' -Name 'Quick Access pinned folders' -RestartExplorer -Description 'Folders pinned to Quick Access / Home in File Explorer.' -Backup {
            param($ctx, $def)
            $f = Join-Path $env:APPDATA 'Microsoft\Windows\Recent\AutomaticDestinations\f01b4d95cf55d32a.automaticDestinations-ms'
            if (-not (Test-Path -LiteralPath $f)) { return $null }
            Copy-Item -LiteralPath $f -Destination $ctx.Dir -Force
            return @{ }
        } -Restore {
            param($ctx, $def)
            $dest = Join-Path $env:APPDATA 'Microsoft\Windows\Recent\AutomaticDestinations'
            [void][IO.Directory]::CreateDirectory($dest)
            Copy-Item -LiteralPath (Join-Path $ctx.Dir 'f01b4d95cf55d32a.automaticDestinations-ms') -Destination $dest -Force
        }))

    $defs.Add((New-WMCustomSetting -Id 'wifi' -Name 'Wi-Fi networks and passwords' -Sensitive -Description 'Saved Wi-Fi networks. NOTE: passwords are stored in plain text inside the backup zip - keep it safe.' -Backup {
            param($ctx, $def)
            $r = Invoke-WMProcess -FilePath 'netsh.exe' -ArgumentList @('wlan', 'export', 'profile', 'key=clear', ('folder=' + $ctx.Dir)) -TimeoutSec 120
            $n = @(Get-ChildItem -LiteralPath $ctx.Dir -Filter '*.xml' -ErrorAction SilentlyContinue).Count
            if ($n -eq 0) { Write-WMLog 'No Wi-Fi profiles exported (no wireless adapter or WLAN service off).' 'WARN'; return $null }
            return @{ Networks = $n }
        } -Restore {
            param($ctx, $def)
            foreach ($x in @(Get-ChildItem -LiteralPath $ctx.Dir -Filter '*.xml')) {
                $r = Invoke-WMProcess -FilePath 'netsh.exe' -ArgumentList @('wlan', 'add', 'profile', ('filename=' + $x.FullName), 'user=all') -TimeoutSec 60
                if ($r.ExitCode -eq 0) { Write-WMLog "Wi-Fi profile added: $($x.BaseName)" }
                else { Write-WMLog "Wi-Fi profile failed: $($x.BaseName) - $(Get-WMOutputTail $r)" 'WARN' }
            }
        }))

    $defs.Add((New-WMCustomSetting -Id 'power' -Name 'Power plan' -Description 'The active power plan with all its sleep / screen-off / lid settings.' -Backup {
            param($ctx, $def)
            $r = Invoke-WMProcess -FilePath 'powercfg.exe' -ArgumentList @('/getactivescheme') -TimeoutSec 30
            $m = [regex]::Match($r.Output, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}')
            if (-not $m.Success) { return $null }
            $file = Join-Path $ctx.Dir 'plan.pow'
            $r2 = Invoke-WMProcess -FilePath 'powercfg.exe' -ArgumentList @('/export', $file, $m.Value) -TimeoutSec 30
            if (-not (Test-Path -LiteralPath $file)) { Write-WMLog "powercfg export failed: $(Get-WMOutputTail $r2)" 'WARN'; return $null }
            $name = ''
            $nm = [regex]::Match($r.Output, '\((.+)\)\s*$'); if ($nm.Success) { $name = $nm.Groups[1].Value }
            return @{ Guid = $m.Value; Plan = $name }
        } -Restore {
            param($ctx, $def)
            $g = [guid]::NewGuid().ToString()
            $r = Invoke-WMProcess -FilePath 'powercfg.exe' -ArgumentList @('/import', (Join-Path $ctx.Dir 'plan.pow'), $g) -TimeoutSec 30
            if ($r.ExitCode -ne 0) { Write-WMLog "powercfg import failed: $(Get-WMOutputTail $r)" 'WARN'; return }
            $null = Invoke-WMProcess -FilePath 'powercfg.exe' -ArgumentList @('/setactive', $g) -TimeoutSec 30
            Write-WMLog 'Power plan imported and activated.'
        }))

    $defs.Add((New-WMCustomSetting -Id 'envvars' -Name 'User environment variables' -Description 'Your user environment variables. PATH is merged (nothing removed), others are overwritten.' -Backup {
            param($ctx, $def)
            $vals = @(Get-WMRegValues -Key 'HKCU:\Environment')
            if ($vals.Count -eq 0) { return $null }
            Save-WMJson (Join-Path $ctx.Dir 'values.json') $vals
            return @{ Variables = $vals.Count }
        } -Restore {
            param($ctx, $def)
            $skip = @('TEMP', 'TMP', 'OneDrive', 'OneDriveConsumer', 'OneDriveCommercial')
            $vals = @(Read-WMJson (Join-Path $ctx.Dir 'values.json'))
            $old = $ctx.OldProfile
            foreach ($v in $vals) {
                if (-not $v -or $skip -contains $v.Name) { continue }
                $val = [string]$v.Value
                if ($old) { $val = [regex]::Replace($val, [regex]::Escape($old), $env:USERPROFILE.Replace('$', '$$'), 'IgnoreCase') }
                if ($v.Name -eq 'Path') {
                    $cur = [string](Get-ItemProperty -LiteralPath 'HKCU:\Environment' -ErrorAction SilentlyContinue).Path
                    $parts = New-Object System.Collections.Generic.List[string]
                    foreach ($p in (($cur + ';' + $val) -split ';')) {
                        $p = $p.Trim()
                        if (-not $p) { continue }
                        $dupe = $false
                        foreach ($q in $parts) { if ($q.TrimEnd('\').Equals($p.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) { $dupe = $true; break } }
                        if (-not $dupe) { $parts.Add($p) }
                    }
                    $val = $parts -join ';'
                }
                try {
                    New-ItemProperty -LiteralPath 'HKCU:\Environment' -Name $v.Name -Value $val -PropertyType $(if ($v.Kind -eq 'ExpandString') { 'ExpandString' } else { 'String' }) -Force | Out-Null
                } catch { Write-WMLog "Could not set variable $($v.Name): $($_.Exception.Message)" 'WARN' }
            }
            Write-WMLog 'User environment variables restored (sign out to apply everywhere).'
        }))

    $defs.Add((New-WMCustomSetting -Id 'hosts' -Name 'Hosts file' -Description 'Your custom hosts file entries (only if you have any).' -Backup {
            param($ctx, $def)
            $f = Join-Path $env:windir 'System32\drivers\etc\hosts'
            if (-not (Test-Path -LiteralPath $f)) { return $null }
            $active = @(Get-Content -LiteralPath $f | Where-Object { $_.Trim() -and -not $_.Trim().StartsWith('#') })
            if ($active.Count -eq 0) { return $null }
            Copy-Item -LiteralPath $f -Destination (Join-Path $ctx.Dir 'hosts') -Force
            return @{ Entries = $active.Count }
        } -Restore {
            param($ctx, $def)
            $f = Join-Path $env:windir 'System32\drivers\etc\hosts'
            if (Test-Path -LiteralPath $f) { Copy-Item -LiteralPath $f -Destination ($f + '.before-winmigrate') -Force }
            Copy-Item -LiteralPath (Join-Path $ctx.Dir 'hosts') -Destination $f -Force
            Write-WMLog 'Hosts file restored (old one saved as hosts.before-winmigrate).'
        }))

    $defs.Add((New-WMCustomSetting -Id 'netdrives' -Name 'Mapped network drives' -Description 'Drive letters mapped to network shares (you will be asked for passwords again).' -Backup {
            param($ctx, $def)
            if (@(Get-ChildItem -LiteralPath 'HKCU:\Network' -ErrorAction SilentlyContinue).Count -eq 0) { return $null }
            if (-not (Export-WMRegKey -Key 'HKCU\Network' -File (Join-Path $ctx.Dir 'network.reg'))) { return $null }
            return @{ Drives = (@(Get-ChildItem -LiteralPath 'HKCU:\Network' | ForEach-Object { $_.PSChildName }) -join ', ') }
        } -Restore {
            param($ctx, $def)
            [void](Import-WMRegFile -File (Join-Path $ctx.Dir 'network.reg') -OldProfile $ctx.OldProfile)
            Write-WMLog 'Mapped drives restored (they reconnect after signing in again).'
        }))

    $defs.Add((New-WMCustomSetting -Id 'fonts' -Name 'Fonts you installed' -Description 'Fonts installed for your user plus fonts added to Windows after it was installed (best effort).' -Backup {
            param($ctx, $def)
            $fontDir = Join-Path $env:windir 'Fonts'
            $since = [DateTime]::MinValue
            try { $since = [DateTimeOffset]::FromUnixTimeSeconds([long](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').InstallDate).LocalDateTime.AddDays(1) } catch { }
            $files = Join-Path $ctx.Dir 'files'
            [void][IO.Directory]::CreateDirectory($files)
            $out = New-Object System.Collections.Generic.List[object]
            foreach ($reg in @('HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts', 'HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts')) {
                $k = Get-Item -LiteralPath $reg -ErrorAction SilentlyContinue
                if (-not $k) { continue }
                $isUser = $reg.StartsWith('HKCU')
                foreach ($n in $k.GetValueNames()) {
                    $v = [string]$k.GetValue($n)
                    if (-not $v) { continue }
                    $file = if ([IO.Path]::IsPathRooted($v)) { $v } else { Join-Path $fontDir $v }
                    if (-not (Test-Path -LiteralPath $file)) { continue }
                    if (-not $isUser -and (Get-Item -LiteralPath $file).CreationTime -lt $since) { continue }
                    $leaf = [IO.Path]::GetFileName($file)
                    if (-not (Test-Path -LiteralPath (Join-Path $files $leaf))) { Copy-Item -LiteralPath $file -Destination $files -Force }
                    $out.Add([pscustomobject]@{ Name = $n; File = $leaf })
                }
            }
            if ($out.Count -eq 0) { return $null }
            Save-WMJson (Join-Path $ctx.Dir 'fonts.json') $out
            return @{ Fonts = $out.Count }
        } -Restore {
            param($ctx, $def)
            $fontDir = Join-Path $env:windir 'Fonts'
            $n = 0
            foreach ($f in @(Read-WMJson (Join-Path $ctx.Dir 'fonts.json'))) {
                if (-not $f) { continue }
                try {
                    $dest = Join-Path $fontDir $f.File
                    if (-not (Test-Path -LiteralPath $dest)) { Copy-Item -LiteralPath (Join-Path $ctx.Dir ('files\' + $f.File)) -Destination $dest -Force }
                    New-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts' -Name $f.Name -Value $f.File -PropertyType String -Force | Out-Null
                    $n++
                } catch { Write-WMLog "Font $($f.File): $($_.Exception.Message)" 'WARN' }
            }
            Write-WMLog "$n fonts installed (visible after a restart)."
        }))

    $defs.Add((New-WMCustomSetting -Id 'ssh' -Name 'SSH keys and config (~/.ssh)' -Default $false -Sensitive -Description 'Your private SSH keys and config. Off by default because the zip is not encrypted.' -Backup {
            param($ctx, $def)
            $src = Join-Path $env:USERPROFILE '.ssh'
            if (-not (Test-Path -LiteralPath $src)) { return $null }
            Copy-Item -LiteralPath $src -Destination (Join-Path $ctx.Dir 'ssh') -Recurse -Force
            return @{ }
        } -Restore {
            param($ctx, $def)
            $dest = Join-Path $env:USERPROFILE '.ssh'
            [void][IO.Directory]::CreateDirectory($dest)
            Copy-Item -Path (Join-Path $ctx.Dir 'ssh\*') -Destination $dest -Recurse -Force
            # Private keys must only be readable by you or OpenSSH refuses them.
            & icacls.exe $dest /inheritance:r /grant:r ('{0}:(OI)(CI)F' -f $env:USERNAME) /T /Q | Out-Null
            Write-WMLog 'SSH folder restored and permissions tightened.'
        }))

    # These two run last on restore because they refer to apps that must be installed first.
    $defs.Add((New-WMCustomSetting -Id 'startpins' -Name 'Start menu pinned apps (Windows 11)' -RestartExplorer -Description 'Your pinned Start menu layout. Best effort; apps that are not installed are skipped by Windows.' -Backup {
            param($ctx, $def)
            $dir = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState'
            $files = @(Get-ChildItem -LiteralPath $dir -Filter 'start*.bin' -ErrorAction SilentlyContinue)
            if ($files.Count -eq 0) { return $null }
            foreach ($f in $files) { Copy-Item -LiteralPath $f.FullName -Destination $ctx.Dir -Force }
            return @{ Files = $files.Count }
        } -Restore {
            param($ctx, $def)
            $dir = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState'
            if (-not (Test-Path -LiteralPath $dir)) { Write-WMLog 'Start menu folder not found (not Windows 11?) - skipped.' 'WARN'; return }
            Get-Process -Name StartMenuExperienceHost -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            foreach ($f in @(Get-ChildItem -LiteralPath $ctx.Dir -Filter 'start*.bin')) { Copy-Item -LiteralPath $f.FullName -Destination $dir -Force }
        }))

    $defs.Add((New-WMCustomSetting -Id 'taskbarpins' -Name 'Taskbar pinned apps' -RestartExplorer -Description 'Apps pinned to the taskbar. Best effort; restored after the apps are installed.' -Backup {
            param($ctx, $def)
            $src = Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'
            if (-not (Test-Path -LiteralPath $src)) { return $null }
            Copy-Item -LiteralPath $src -Destination (Join-Path $ctx.Dir 'TaskBar') -Recurse -Force
            [void](Export-WMRegKey -Key 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband' -File (Join-Path $ctx.Dir 'taskband.reg'))
            return @{ Pins = @(Get-ChildItem -LiteralPath $src -Filter '*.lnk').Count }
        } -Restore {
            param($ctx, $def)
            $dest = Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'
            [void][IO.Directory]::CreateDirectory($dest)
            Copy-Item -Path (Join-Path $ctx.Dir 'TaskBar\*') -Destination $dest -Recurse -Force
            $reg = Join-Path $ctx.Dir 'taskband.reg'
            if (Test-Path -LiteralPath $reg) { [void](Import-WMRegFile -File $reg -OldProfile $ctx.OldProfile) }
        }))

    $Global:WM.WinSettingDefs = $defs
    return $defs
}
