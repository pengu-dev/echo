# Backup.ps1 - writes the backup zip (manifest + app settings + extras + a copy of this tool).
#
# Zip layout (every stored item lives under exactly three path segments):
#   manifest.json               what was backed up and where it goes back
#   apps.csv                    human-readable app list
#   apps/<nnn>/f<k>/...         app settings files / folders
#   apps/<nnn>/r<k>/x.reg       app registry keys
#   apps/<nnn>/x<k>/list.txt    output of an export command (e.g. VS Code extensions)
#   windows/<id>/data/...       Windows settings
#   browsers/<id>/data/...      browser profiles
#   games/<nnn>/data/...        game saves
#   folders/<nnn>/data/...      extra folders
#   _WinMigrate/...             a copy of this tool, so the zip is all you need

function Invoke-WMBackup {
    param(
        [Parameter(Mandatory = $true)][string]$ZipPath,
        $Apps, $WindowsSettings, $Browsers, $GameSaves, $Folders,
        [scriptblock]$OnProgress   # param([int]$Percent)
    )
    $Global:WM.Cancel = $false
    $stage = Join-Path $env:TEMP ('WinMigrate-stage-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($stage)
    $tmpZip = $ZipPath + '.partial'
    $summary = @{ Files = 0; Bytes = [long]0; Errors = 0; Warnings = (New-Object System.Collections.Generic.List[string]) }

    $Apps = @($Apps); $WindowsSettings = @($WindowsSettings); $Browsers = @($Browsers); $GameSaves = @($GameSaves); $Folders = @($Folders)
    $totalSteps = [Math]::Max(1, $Apps.Count + $WindowsSettings.Count + $Browsers.Count + $GameSaves.Count + $Folders.Count + 2)
    $counter = @{ Step = 0 }
    $progress = { $counter.Step++; if ($OnProgress) { & $OnProgress ([int][Math]::Min(99, 100 * $counter.Step / $totalSteps)) } }

    $addStats = {
        param($s)
        $summary.Files += $s.Files; $summary.Bytes += $s.Bytes; $summary.Errors += $s.Errors
    }

    $manifest = [ordered]@{
        format      = 1
        toolVersion = $Global:WM.Version
        created     = (Get-Date).ToString('s')
        source      = [ordered]@{
            computer    = $env:COMPUTERNAME
            user        = $env:USERNAME
            userProfile = $env:USERPROFILE
            os          = [string](Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).Caption
        }
        apps        = (New-Object System.Collections.Generic.List[object])
        windows     = (New-Object System.Collections.Generic.List[object])
        browsers    = (New-Object System.Collections.Generic.List[object])
        games       = (New-Object System.Collections.Generic.List[object])
        folders     = (New-Object System.Collections.Generic.List[object])
    }

    Write-WMLog "Creating backup: $ZipPath"
    $zip = New-WMZipWriter $tmpZip
    try {
        # ---------------------------------------------------------- apps
        $i = 0
        foreach ($a in $Apps) {
            $i++
            $key = 'apps/{0:D3}' -f $i
            Set-WMStatus "Backing up app: $($a.Name)"
            $entry = [ordered]@{
                name = $a.Name; version = $a.Version; wingetId = $a.WingetId; wingetSource = $a.WingetSource
                chocoId = $a.ChocoId; url = $a.Url; notes = $a.Notes; category = $a.Category
                processes = @($a.Processes); settings = (New-Object System.Collections.Generic.List[object])
            }
            if ($a.IncludeSettings) {
                $k = 0
                foreach ($s in @($a.Settings)) {
                    if (-not $s) { continue }
                    $real = Resolve-WMPortablePath $s.path
                    if (-not (Test-Path -LiteralPath $real)) { continue }
                    $k++
                    $arc = "$key/f$k"
                    try {
                        if ([IO.File]::Exists($real)) {
                            Add-WMZipFile -Zip $zip -Source $real -EntryName ($arc + '/' + [IO.Path]::GetFileName($real))
                            & $addStats @{ Files = 1; Bytes = (New-Object IO.FileInfo($real)).Length; Errors = 0 }
                            $entry.settings.Add([ordered]@{ type = 'files'; path = (ConvertTo-WMPortablePath $real); archive = $arc; isFile = $true })
                        } else {
                            $st = Add-WMZipFolder -Zip $zip -Source $real -EntryPrefix $arc -Exclude @($s.exclude) -Label $a.Name
                            & $addStats $st
                            $entry.settings.Add([ordered]@{ type = 'files'; path = (ConvertTo-WMPortablePath $real); archive = $arc; isFile = $false })
                        }
                    } catch {
                        $summary.Errors++
                        Write-WMLog ('{0}: could not back up {1}: {2}' -f $a.Name, $real, $_.Exception.Message) 'WARN'
                    }
                }
                $k = 0
                foreach ($rk in @($a.Registry)) {
                    if (-not $rk) { continue }
                    $k++
                    $tmp = Join-Path $stage ('reg-{0}-{1}.reg' -f $i, $k)
                    if (Export-WMRegKey -Key $rk -File $tmp) {
                        $arc = "$key/r$k"
                        Add-WMZipFile -Zip $zip -Source $tmp -EntryName ($arc + '/settings.reg')
                        $entry.settings.Add([ordered]@{ type = 'registry'; key = $rk; archive = $arc })
                    }
                }
                if ($a.Export -and $a.Export.command) {
                    $r = Invoke-WMProcess -FilePath 'cmd.exe' -ArgumentList @('/c', [string]$a.Export.command) -TimeoutSec 300 -Label "Exporting $($a.Name) list"
                    $lines = @($r.Output -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
                    if ($r.ExitCode -eq 0 -and $lines.Count -gt 0) {
                        $arc = "$key/x1"
                        Add-WMZipText -Zip $zip -EntryName ($arc + '/list.txt') -Text ($lines -join "`r`n")
                        $entry.settings.Add([ordered]@{ type = 'command'; import = [string]$a.Export.import; archive = $arc; count = $lines.Count })
                        Write-WMLog ('{0}: saved {1} items from "{2}"' -f $a.Name, $lines.Count, $a.Export.command)
                    }
                }
            }
            $manifest.apps.Add($entry)
            & $progress
            Invoke-WMUiPump
        }
        Write-WMLog ('Saved {0} apps to the list.' -f $Apps.Count) 'OK'

        # ---------------------------------------------------------- windows settings
        foreach ($def in $WindowsSettings) {
            Set-WMStatus "Backing up Windows setting: $($def.Name)"
            $dir = Join-Path $stage ('win-' + $def.Id)
            [void][IO.Directory]::CreateDirectory($dir)
            try {
                $meta = & $def.Backup @{ Dir = $dir } $def
                $has = @(Get-ChildItem -LiteralPath $dir -Recurse -File -ErrorAction SilentlyContinue).Count -gt 0
                if ($has) {
                    $arc = "windows/$($def.Id)/data"
                    & $addStats (Add-WMZipFolder -Zip $zip -Source $dir -EntryPrefix $arc -Label $def.Name)
                    $manifest.windows.Add([ordered]@{ id = $def.Id; name = $def.Name; archive = $arc; meta = $meta })
                    Write-WMLog "Windows setting saved: $($def.Name)" 'OK'
                } else {
                    Write-WMLog "Windows setting skipped (nothing to save on this PC): $($def.Name)"
                }
            } catch {
                $summary.Errors++
                Write-WMLog ('Windows setting {0} failed: {1}' -f $def.Name, $_.Exception.Message) 'WARN'
            }
            & $progress
        }

        # ---------------------------------------------------------- browsers
        foreach ($b in $Browsers) {
            Set-WMStatus "Backing up browser: $($b.Name)"
            $arc = "browsers/$($b.Id)/data"
            try {
                $st = Add-WMZipFolder -Zip $zip -Source $b.RealPath -EntryPrefix $arc -Exclude $b.Exclude -Label $b.Name
                & $addStats $st
                $manifest.browsers.Add([ordered]@{ id = $b.Id; name = $b.Name; path = $b.Path; archive = $arc; processes = @($b.Processes); kind = $b.Kind })
                Write-WMLog ('Browser {0}: {1} files ({2})' -f $b.Name, $st.Files, (Format-WMSize $st.Bytes)) 'OK'
            } catch { $summary.Errors++; Write-WMLog ('Browser {0} failed: {1}' -f $b.Name, $_.Exception.Message) 'WARN' }
            & $progress
        }

        # ---------------------------------------------------------- game saves and extra folders
        $i = 0
        foreach ($g in $GameSaves) {
            $i++
            $arc = 'games/{0:D3}/data' -f $i
            try {
                $real = Resolve-WMPortablePath $g.Path
                $st = Add-WMZipFolder -Zip $zip -Source $real -EntryPrefix $arc -Exclude @($g.Exclude) -Label $g.Name
                & $addStats $st
                $manifest.games.Add([ordered]@{ name = $g.Name; path = $g.Path; archive = $arc })
                Write-WMLog ('Game saves {0}: {1} files ({2})' -f $g.Name, $st.Files, (Format-WMSize $st.Bytes)) 'OK'
            } catch { $summary.Errors++; Write-WMLog ('Game saves {0} failed: {1}' -f $g.Name, $_.Exception.Message) 'WARN' }
            & $progress
        }
        $i = 0
        foreach ($f in $Folders) {
            $i++
            $arc = 'folders/{0:D3}/data' -f $i
            try {
                $real = Resolve-WMPortablePath $f.Path
                $st = Add-WMZipFolder -Zip $zip -Source $real -EntryPrefix $arc -Exclude @($f.Exclude) -Label $f.Name
                & $addStats $st
                $manifest.folders.Add([ordered]@{ name = $f.Name; path = $f.Path; archive = $arc })
                Write-WMLog ('Folder {0}: {1} files ({2})' -f $f.Path, $st.Files, (Format-WMSize $st.Bytes)) 'OK'
            } catch { $summary.Errors++; Write-WMLog ('Folder {0} failed: {1}' -f $f.Path, $_.Exception.Message) 'WARN' }
            & $progress
        }

        # ---------------------------------------------------------- manifest, list, tool copy
        Set-WMStatus 'Writing manifest...'
        Add-WMZipText -Zip $zip -EntryName 'manifest.json' -Text (ConvertTo-Json -InputObject $manifest -Depth 12)
        $csv = @($Apps | ForEach-Object {
                [pscustomobject]@{ Name = $_.Name; Version = $_.Version; Winget = $_.WingetId; Chocolatey = $_.ChocoId; LastUsed = $(if ($_.LastUsed) { $_.LastUsed.ToString('yyyy-MM-dd') } else { '' }); CopySettings = $_.IncludeSettings }
            } | ConvertTo-Csv -NoTypeInformation) -join "`r`n"
        Add-WMZipText -Zip $zip -EntryName 'apps.csv' -Text $csv
        Add-WMZipText -Zip $zip -EntryName 'README.txt' -Text (Get-WMZipReadme $manifest)
        & $addStats (Add-WMZipFolder -Zip $zip -Source $Global:WM.Root -EntryPrefix '_WinMigrate' -Exclude @('.git', '*.partial', '*.zip') -Label 'Tool copy')
        & $progress
    } catch {
        $zip.Dispose(); $zip = $null
        Remove-Item -LiteralPath $tmpZip -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
        throw
    } finally {
        if ($zip) { $zip.Dispose() }
    }
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $ZipPath) { Remove-Item -LiteralPath $ZipPath -Force }
    Move-Item -LiteralPath $tmpZip -Destination $ZipPath
    $size = (Get-Item -LiteralPath $ZipPath).Length
    Write-WMLog ('Backup finished: {0} files, {1} compressed, {2} problems. Log: {3}' -f $summary.Files, (Format-WMSize $size), $summary.Errors, $Global:WM.LogFile) 'OK'
    if ($OnProgress) { & $OnProgress 100 }
    return @{ Files = $summary.Files; Size = $size; Errors = $summary.Errors }
}

function Get-WMZipReadme {
    param($Manifest)
    return @"
WinMigrate backup
=================
Created : $($Manifest.created)
From PC : $($Manifest.source.computer)  (user $($Manifest.source.user))
Apps    : $($Manifest.apps.Count)
Windows settings: $($Manifest.windows.Count)   Browsers: $($Manifest.browsers.Count)   Game save folders: $($Manifest.games.Count)   Extra folders: $($Manifest.folders.Count)

HOW TO RESTORE ON THE NEW WINDOWS INSTALL
1. Copy this zip to the new PC (USB stick, external drive, network...).
2. Open the zip, copy the "_WinMigrate" folder out of it (e.g. to the Desktop).
3. Double-click "Start-WinMigrate.cmd" inside that folder and accept the admin prompt.
4. Choose "Restore", pick this zip, review the checklists and press "Start restore".

SECURITY: if you included Wi-Fi passwords, SSH keys, browser profiles or chat
sessions, this zip contains sensitive data. Store it somewhere safe and delete it
when you are done.
"@
}
