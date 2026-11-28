# Discovery.ps1 - finds installed apps, how recently they were used, which winget /
# Chocolatey packages they map to, browser profiles and game saves.

# ---------------------------------------------------------------- catalog

function Get-WMCatalog {
    if ($Global:WM.Catalog) { return $Global:WM.Catalog }
    $file = Join-Path $Global:WM.Root 'data\apps.json'
    $data = [IO.File]::ReadAllText($file) | ConvertFrom-Json
    $Global:WM.Catalog = @($data.apps)
    return $Global:WM.Catalog
}

function Find-WMCatalogEntry {
    param([string]$Name, [string]$WingetId)
    $cat = Get-WMCatalog
    if ($WingetId) {
        foreach ($c in $cat) { if ($c.winget -and $c.winget -eq $WingetId) { return $c } }
    }
    if ($Name) {
        foreach ($c in $cat) { if ($c.match -and $Name -match $c.match) { return $c } }
    }
    return $null
}

function Get-WMCatalogSettings {
    param($Entry)
    $list = New-Object System.Collections.Generic.List[object]
    if (-not $Entry) { return , $list }
    foreach ($s in @($Entry.settings)) {
        if ($null -eq $s) { continue }
        if ($s -is [string]) { $list.Add([pscustomobject]@{ path = $s; exclude = @() }) }
        else { $list.Add([pscustomobject]@{ path = [string]$s.path; exclude = @($s.exclude | Where-Object { $_ }) }) }
    }
    return , $list
}

# ---------------------------------------------------------------- item model

function New-WMAppItem {
    param([string]$Name)
    return [pscustomobject]@{
        Key             = [guid]::NewGuid().ToString('N')
        Selected        = $false
        Name            = $Name
        Version         = ''
        Publisher       = ''
        Category        = 'App'      # App | Runtime | Game | Builtin
        WingetId        = ''
        WingetSource    = 'winget'
        ChocoId         = ''
        Url             = ''
        Notes           = ''
        CatalogName     = ''
        Settings        = (New-Object System.Collections.Generic.List[object])
        Registry        = @()
        Export          = $null
        Processes       = @()
        IncludeSettings = $true
        LastUsed        = $null
        RunCount        = 0
        Pinned          = $false
        IsRegular       = $false
        Origin          = 'Detected'
        Homes           = (New-Object System.Collections.Generic.List[object])
        NormName        = (Get-WMNormName $Name)
        NormPublisher   = ''
        InstallLocation = ''
    }
}

function Set-WMItemCatalog {
    param($Item, $Entry)
    if (-not $Entry) { return }
    $Item.CatalogName = [string]$Entry.name
    if (-not $Item.WingetId -and $Entry.winget) {
        $Item.WingetId = [string]$Entry.winget
        $Item.WingetSource = $(if ($Item.WingetId -match '^[0-9A-Z]{12}$') { 'msstore' } else { 'winget' })
    }
    if (-not $Item.ChocoId -and $Entry.choco) { $Item.ChocoId = [string]$Entry.choco }
    if (-not $Item.Url -and $Entry.url) { $Item.Url = [string]$Entry.url }
    if ($Entry.notes) { $Item.Notes = [string]$Entry.notes }
    $Item.Settings = Get-WMCatalogSettings $Entry
    $Item.Registry = @($Entry.registry | Where-Object { $_ })
    $Item.Processes = @($Entry.processes | Where-Object { $_ })
    if ($Entry.export -and $Entry.export.command) { $Item.Export = $Entry.export }
}

function Get-WMItemSettingsFound {
    # Number of settings locations that actually exist on this PC.
    param($Item)
    $n = 0
    foreach ($s in @($Item.Settings)) {
        if (-not $s) { continue }
        if (Test-Path -LiteralPath (Resolve-WMPortablePath $s.path)) { $n++ }
    }
    foreach ($r in @($Item.Registry)) { if ($r -and (Test-WMRegKey $r)) { $n++ } }
    if ($Item.Export) { $n++ }
    return $n
}

# ---------------------------------------------------------------- classification

$Global:WM.RuntimeNamePattern = '(?i)(Microsoft Visual C\+\+ .*Redistributable|Visual C\+\+ .*Runtime|Microsoft \.NET|\.NET (Runtime|Desktop Runtime|SDK|Framework)|ASP\.NET Core|Windows Software Development Kit|Windows SDK|Windows App SDK|WindowsAppRuntime|Microsoft Windows Desktop Runtime|Microsoft Update Health Tools|Update for Windows|Windows PC Health Check|Microsoft Edge Update|WebView2|NVIDIA .*(Driver|PhysX|HD Audio|FrameView|USBC|Container|Telemetry|Update Core)|Realtek|Intel\(R\)|Intel .*(Driver|Management Engine|Chipset)|AMD (Chipset|Software|Settings|Install Manager)|Microsoft GameInput|Visual Studio Installer|Windows Driver Package|DirectX|Vulkan Run ?Time|Bonjour|Proofing Tools|Language Pack|Microsoft Office .* MUI|Teams Machine-Wide Installer|Microsoft Policy Platform|Microsoft Visual Studio .* (Tools|Setup|Shell)|Java Auto Updater|Windows Subsystem for Linux Update|MSVC|vcpp_crt|Office 16 Click-to-Run|Microsoft Search in Bing|Windows Setup Remediations|Local Administrator Password Solution)'
$Global:WM.BuiltinNamePattern = '(?i)^(Microsoft Edge|Microsoft OneDrive|Microsoft Photos|Microsoft Clipchamp|Microsoft To Do|Microsoft Sticky Notes|Microsoft Store|Microsoft Teams \(free\)|Microsoft 365 \(Office\)|Windows (Calculator|Camera|Clock|Notepad|Media Player|Sound Recorder|Security|Web Experience Pack|Terminal)|Xbox( Identity Provider| Game Bar.*| TCUI)?|Paint|Snipping Tool|Phone Link|Outlook for Windows|Quick Assist|Dev Home|Get Help|Feedback Hub|Microsoft Bing|MSN Weather|News|Solitaire.*|Power Automate|Cortana|App Installer|Store Experience Host)$'
$Global:WM.RuntimeIdPattern = '(?i)^Microsoft\.(VCRedist|VCLibs|DotNet|WindowsAppRuntime|UI\.Xaml|Edge$|EdgeWebView2Runtime|AppInstaller|OneDrive|WindowsSDK|DesktopAppInstaller|VisualStudio\.Locator|GameInput|DirectX|NuGet)'
$Global:WM.GameUninstallPattern = '(?i)(steam://|com\.epicgames\.launcher://|GalaxyClient|GOG Galaxy|Ubisoft Game Launcher\\Uninstall|EADesktop|Origin\\|Battle\.net|Amazon Games|Riot Client|itch)'

function Get-WMCategory {
    param([string]$Name, [string]$UninstallString, [string]$WingetId)
    if ($WingetId -and $WingetId -match $Global:WM.RuntimeIdPattern) { return 'Runtime' }
    if ($Name -match $Global:WM.RuntimeNamePattern) { return 'Runtime' }
    if ($Name -match $Global:WM.BuiltinNamePattern) { return 'Builtin' }
    if ($UninstallString -and $UninstallString -match $Global:WM.GameUninstallPattern) { return 'Game' }
    return 'App'
}

# ---------------------------------------------------------------- installed programs

function Get-WMExePathFromCommand {
    param([string]$Cmd)
    if (-not $Cmd) { return $null }
    $c = $Cmd.Trim()
    if ($c.StartsWith('"')) {
        $end = $c.IndexOf('"', 1)
        if ($end -gt 1) { $c = $c.Substring(1, $end - 1) }
    } else {
        $m = [regex]::Match($c, '^(.+?\.(exe|ico|dll))', 'IgnoreCase')
        if ($m.Success) { $c = $m.Groups[1].Value }
    }
    $c = $c -replace ',\s*-?\d+$', ''
    $c = [Environment]::ExpandEnvironmentVariables($c)
    if ($c -match '^[A-Za-z]:\\') { return $c }
    return $null
}

function Get-WMGenericKeys {
    if ($Global:WM.GenericKeys) { return $Global:WM.GenericKeys }
    $set = @{ '' = $true; '\users' = $true; '\program files\common files' = $true; '\program files (x86)\common files' = $true; '\program files\windowsapps' = $true }
    foreach ($v in (Get-WMPathTokens).Values) { $k = Get-WMPathKey ([string]$v); if ($null -ne $k) { $set[$k] = $true } }
    foreach ($extra in @("$env:LOCALAPPDATA\Programs", "$env:LOCALAPPDATA\Microsoft", "$env:APPDATA\Microsoft", "$env:ProgramData\Microsoft", "$env:LOCALAPPDATA\Temp", "$env:ProgramData\Package Cache")) {
        $set[(Get-WMPathKey $extra)] = $true
    }
    $Global:WM.GenericKeys = $set
    return $set
}

function Add-WMHome {
    param($Item, [string]$Dir)
    if (-not $Dir) { return }
    $Dir = $Dir.Trim().Trim('"').TrimEnd('\')
    $key = Get-WMPathKey $Dir
    if ($null -eq $key) { return }
    if ((Get-WMGenericKeys).ContainsKey($key)) { return }
    if ($key -match '^\\windows(\\|$)') { return }
    if ($key -match '\\(installer|package cache|installshield installation information|uninstall information)(\\|$)') { return }
    if ($key -match '\\\{[0-9a-f\-]{36}\}$') { return }
    foreach ($h in $Item.Homes) { if ($h.Key -eq $key) { return } }
    $Item.Homes.Add([pscustomobject]@{ Path = $Dir; Key = $key })
}

function Get-WMInstalledPrograms {
    $roots = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    )
    $seen = @{}
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($root in $roots) {
        foreach ($k in @(Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue)) {
            try {
                $name = [string]$k.GetValue('DisplayName')
                if (-not $name) { continue }
                $name = $name.Trim()
                if ($k.GetValue('SystemComponent') -eq 1) { continue }
                if ($k.GetValue('ParentKeyName')) { continue }
                if ([string]$k.GetValue('ReleaseType') -match 'Update|Hotfix') { continue }
                if ($name -match '^(Security )?Update for|^Hotfix for|\(KB\d{6,}\)') { continue }
                $norm = $name.ToLowerInvariant()
                if ($seen.ContainsKey($norm)) { continue }
                $seen[$norm] = $true

                $uninst = [string]$k.GetValue('UninstallString')
                $item = New-WMAppItem $name
                $item.Version = [string]$k.GetValue('DisplayVersion')
                $item.Publisher = [string]$k.GetValue('Publisher')
                $item.NormPublisher = Get-WMNormName $item.Publisher
                $item.InstallLocation = [string]$k.GetValue('InstallLocation')
                $item.Url = [string]$k.GetValue('URLInfoAbout')
                $item.Category = Get-WMCategory -Name $name -UninstallString $uninst
                Add-WMHome $item $item.InstallLocation
                foreach ($c in @([string]$k.GetValue('DisplayIcon'), $uninst)) {
                    $exe = Get-WMExePathFromCommand $c
                    if ($exe -and $exe -notmatch '(?i)\\(msiexec|rundll32)\.exe$') { Add-WMHome $item ([IO.Path]::GetDirectoryName($exe)) }
                }
                $list.Add($item)
            } catch { }
        }
    }
    return , $list
}

# ---------------------------------------------------------------- usage evidence

function ConvertFrom-WMRot13 {
    param([string]$Text)
    $chars = $Text.ToCharArray()
    for ($i = 0; $i -lt $chars.Length; $i++) {
        $c = [int]$chars[$i]
        if ($c -ge 65 -and $c -le 90) { $chars[$i] = [char](65 + (($c - 65 + 13) % 26)) }
        elseif ($c -ge 97 -and $c -le 122) { $chars[$i] = [char](97 + (($c - 97 + 13) % 26)) }
    }
    return (-join $chars)
}

function Get-WMKnownFolderMap {
    $pf = if ($env:ProgramW6432) { $env:ProgramW6432 } else { $env:ProgramFiles }
    return @{
        '6D809377-6AF0-444B-8957-A3773F02200E' = $pf
        '7C5A40EF-A0FB-4BFC-874A-C0F2E0B9FA8E' = ${env:ProgramFiles(x86)}
        'F38BF404-1D43-42F2-9305-67DE0B28FC23' = $env:windir
        '1AC14E77-02E7-4E5D-B744-2EB1AE5198B7' = "$env:windir\System32"
        'D65231B0-B2F1-4857-A4CE-A8E7C6EA7D27' = "$env:windir\SysWOW64"
        '0139D44E-6AFE-49F2-8690-3DAFCAE6FFB8' = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs"
        'A77F5D77-2E2B-44C3-A6A2-ABA601054A51' = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs"
        '9E3995AB-1F9C-4F13-B827-48B24B6C7174' = "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned"
        'F1B32785-6FBA-4FCF-9D55-7B8E7F157091' = $env:LOCALAPPDATA
        '3EB685DB-65F9-4CF6-A03A-E3EF65729F3D' = $env:APPDATA
        '5E6C858F-0E22-4760-9AFE-EA3317B67173' = $env:USERPROFILE
        '62AB5D82-FDC1-4DC3-A9DD-070D1D495D97' = $env:ProgramData
        'B4BFCC3A-DB2C-424C-B029-7FE99A87C641' = [Environment]::GetFolderPath('Desktop')
        'FDD39AD0-238F-46AF-ADB4-6C85480369C7' = [Environment]::GetFolderPath('MyDocuments')
        '374DE290-123F-4565-9164-39C4925E467B' = (Join-Path $env:USERPROFILE 'Downloads')
    }
}

function Resolve-WMShortcut {
    param([string]$Path)
    try {
        if (-not $Global:WM.Shell) { $Global:WM.Shell = New-Object -ComObject WScript.Shell }
        $t = $Global:WM.Shell.CreateShortcut($Path).TargetPath
        if ($t) { return $t }
    } catch { }
    return $null
}

function New-WMUsage {
    param([string]$Path, [string]$Exe, $LastUsed, [int]$Count, [string]$Source, [bool]$Pinned = $false, [string]$Aumid)
    return [pscustomobject]@{
        Key = (Get-WMPathKey $Path); Exe = $(if ($Exe) { $Exe.ToLowerInvariant() } else { '' })
        LastUsed = $LastUsed; Count = $Count; Source = $Source; Pinned = $Pinned
        Aumid = $(if ($Aumid) { Get-WMNormName $Aumid } else { '' })
    }
}

function Get-WMUsageEntries {
    $list = New-Object System.Collections.Generic.List[object]
    $kf = Get-WMKnownFolderMap

    # 1) UserAssist: programs started from Explorer / Start menu, with run count and last run time.
    Set-WMStatus 'Reading usage history (UserAssist)...'
    $ua = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\UserAssist'
    foreach ($g in @(Get-ChildItem -LiteralPath $ua -ErrorAction SilentlyContinue)) {
        $k = Get-Item -LiteralPath (Join-Path $g.PSPath 'Count') -ErrorAction SilentlyContinue
        if (-not $k) { continue }
        foreach ($n in $k.GetValueNames()) {
            try {
                $data = $k.GetValue($n)
                if ($data -isnot [byte[]] -or $data.Length -lt 68) { continue }
                $name = ConvertFrom-WMRot13 $n
                $count = [BitConverter]::ToInt32($data, 4)
                $ft = [BitConverter]::ToInt64($data, 60)
                $last = $null
                if ($ft -gt 0) { try { $last = [DateTime]::FromFileTimeUtc($ft).ToLocalTime() } catch { } }
                $path = $name
                if ($name -match '^\{([0-9A-Fa-f\-]{36})\}(.*)$') {
                    $g2 = $Matches[1].ToUpperInvariant(); $rest = $Matches[2]
                    if ($kf.ContainsKey($g2) -and $kf[$g2]) { $path = $kf[$g2] + $rest }
                }
                if ($path -match '(?i)\.lnk$' -and (Test-Path -LiteralPath $path)) {
                    $t = Resolve-WMShortcut $path
                    if ($t) { $path = $t }
                }
                if ($path -match '^[A-Za-z]:\\') {
                    $exe = ''
                    try { $exe = [IO.Path]::GetFileName($path) } catch { }
                    $list.Add((New-WMUsage -Path $path -Exe $exe -LastUsed $last -Count $count -Source 'UserAssist'))
                } elseif ($path -notmatch '^(UEME_|\{)') {
                    $list.Add((New-WMUsage -Path $null -Exe '' -LastUsed $last -Count $count -Source 'UserAssist' -Aumid $path))
                }
            } catch { }
        }
    }

    # 2) Prefetch: last run time of every executable (needs admin).
    Set-WMStatus 'Reading usage history (Prefetch)...'
    foreach ($f in @(Get-ChildItem -LiteralPath "$env:windir\Prefetch" -Filter '*.pf' -ErrorAction SilentlyContinue)) {
        $exe = $f.Name -replace '-[0-9A-F]{8}\.pf$', ''
        $list.Add((New-WMUsage -Path $null -Exe $exe -LastUsed $f.LastWriteTime -Count 0 -Source 'Prefetch'))
    }

    # 3) BAM: Background Activity Moderator, full paths + last run (needs admin).
    Set-WMStatus 'Reading usage history (BAM)...'
    try {
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        foreach ($base in @('HKLM:\SYSTEM\CurrentControlSet\Services\bam\State\UserSettings', 'HKLM:\SYSTEM\CurrentControlSet\Services\bam\UserSettings')) {
            $k = Get-Item -LiteralPath (Join-Path $base $sid) -ErrorAction SilentlyContinue
            if (-not $k) { continue }
            foreach ($n in $k.GetValueNames()) {
                $d = $k.GetValue($n)
                if ($d -isnot [byte[]] -or $d.Length -lt 8 -or $n -notmatch '\\') { continue }
                $last = $null
                try { $last = [DateTime]::FromFileTimeUtc([BitConverter]::ToInt64($d, 0)).ToLocalTime() } catch { }
                $exe = ($n -split '\\')[-1]
                $list.Add((New-WMUsage -Path $n -Exe $exe -LastUsed $last -Count 0 -Source 'BAM'))
            }
        }
    } catch { }

    # 4) Running right now.
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
        try { if ($p.Path) { $list.Add((New-WMUsage -Path $p.Path -Exe ([IO.Path]::GetFileName($p.Path)) -LastUsed (Get-Date) -Count 0 -Source 'Running')) } } catch { }
    }

    # 5) Pinned to the taskbar.
    $pinDir = "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"
    foreach ($l in @(Get-ChildItem -LiteralPath $pinDir -Filter '*.lnk' -ErrorAction SilentlyContinue)) {
        $t = Resolve-WMShortcut $l.FullName
        if ($t) { $list.Add((New-WMUsage -Path $t -Exe ([IO.Path]::GetFileName($t)) -LastUsed $null -Count 0 -Source 'Pinned' -Pinned $true)) }
        else { $list.Add((New-WMUsage -Path $null -Exe '' -LastUsed $null -Count 0 -Source 'Pinned' -Pinned $true -Aumid $l.BaseName)) }
    }
    return , $list
}

function Get-WMStartMenuShortcuts {
    $dirs = @("$env:APPDATA\Microsoft\Windows\Start Menu\Programs", "$env:ProgramData\Microsoft\Windows\Start Menu\Programs")
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($d in $dirs) {
        foreach ($l in @(Get-ChildItem -LiteralPath $d -Filter '*.lnk' -Recurse -ErrorAction SilentlyContinue)) {
            if ($l.BaseName -match '(?i)uninstall|readme|help|manual|website|release notes|documentation|license') { continue }
            $t = Resolve-WMShortcut $l.FullName
            if ($t -and $t -match '(?i)\.exe$') { $list.Add([pscustomobject]@{ Norm = (Get-WMNormName $l.BaseName); Target = $t }) }
        }
    }
    return , $list
}

$Global:WM.IgnoredExePattern = '(?i)^(unins\d*|uninst(all)?|.*uninstaller.*|update|updater|.*update.*|.*crash.*|setup|install(er)?|.*helper.*|maintenanceservice.*|elevation_service|notification_helper|.*service|.*svc|.*agent|.*launcherhelper|squirrel|dxsetup|vc_redist.*)\.exe$'

function Set-WMUsageOnApps {
    # Attaches LastUsed / RunCount / Pinned to every app item.
    param($Apps, $Usage, $Shortcuts)

    # Start-menu shortcuts give install folders for apps whose registry entry has none.
    foreach ($a in $Apps) {
        if (-not $a.NormName -or $a.NormName.Length -lt 3) { continue }
        foreach ($s in $Shortcuts) {
            if ($s.Norm -and ($s.Norm -eq $a.NormName -or ($s.Norm.Length -ge 5 -and $a.NormName.StartsWith($s.Norm)) -or ($a.NormName.Length -ge 5 -and $s.Norm.StartsWith($a.NormName)))) {
                Add-WMHome $a ([IO.Path]::GetDirectoryName($s.Target))
            }
        }
    }

    # Home-folder index, longest first, so the most specific folder wins.
    $homeIndex = New-Object System.Collections.Generic.List[object]
    foreach ($a in $Apps) { foreach ($h in $a.Homes) { $homeIndex.Add([pscustomobject]@{ Key = $h.Key; App = $a }) } }
    $homeIndex = @($homeIndex | Sort-Object { $_.Key.Length } -Descending)

    # Exe-name index (for Prefetch, which only knows file names).
    Set-WMStatus 'Indexing program folders...'
    $exeIndex = @{}
    foreach ($a in $Apps) {
        foreach ($h in $a.Homes) {
            if (-not (Test-Path -LiteralPath $h.Path)) { continue }
            $exes = @(Get-ChildItem -LiteralPath $h.Path -Filter '*.exe' -Recurse -Depth 2 -File -ErrorAction SilentlyContinue | Select-Object -First 300)
            foreach ($e in $exes) {
                $n = $e.Name.ToLowerInvariant()
                if ($n -match $Global:WM.IgnoredExePattern) { continue }
                if ($exeIndex.ContainsKey($n) -and -not [object]::ReferenceEquals($exeIndex[$n], $a)) { $exeIndex[$n] = 'AMBIGUOUS' }
                else { $exeIndex[$n] = $a }
            }
            Invoke-WMUiPump
        }
    }

    Set-WMStatus 'Matching usage history to apps...'
    $i = 0
    foreach ($u in $Usage) {
        $i++
        if ($i % 200 -eq 0) { Invoke-WMUiPump }
        if ($u.Exe -and $u.Exe -match $Global:WM.IgnoredExePattern) { continue }
        $app = $null
        if ($u.Key) {
            foreach ($h in $homeIndex) {
                if ($u.Key.StartsWith($h.Key + '\')) { $app = $h.App; break }
            }
        }
        if (-not $app -and $u.Exe -and $exeIndex.ContainsKey($u.Exe)) {
            $cand = $exeIndex[$u.Exe]
            if ($cand -isnot [string]) { $app = $cand }
        }
        if (-not $app -and $u.Aumid -and $u.Aumid.Length -ge 5) {
            foreach ($a in $Apps) {
                if ($a.NormName.Length -ge 5 -and $u.Aumid.Contains($a.NormName)) { $app = $a; break }
            }
        }
        if (-not $app) { continue }
        if ($u.LastUsed -and (-not $app.LastUsed -or $u.LastUsed -gt $app.LastUsed)) { $app.LastUsed = $u.LastUsed }
        if ($u.Count -gt 0) { $app.RunCount += $u.Count }
        if ($u.Pinned) { $app.Pinned = $true }
    }
}

# ---------------------------------------------------------------- winget

function Get-WMWingetPath {
    $c = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    if (Test-Path -LiteralPath $alias) { return $alias }
    $d = Get-ChildItem -LiteralPath "$env:ProgramFiles\WindowsApps" -Filter 'Microsoft.DesktopAppInstaller_*_8wekyb3d8bbwe' -Directory -ErrorAction SilentlyContinue |
        Sort-Object { try { [version](($_.Name -split '_')[1]) } catch { [version]'0.0' } } -Descending |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'winget.exe') } | Select-Object -First 1
    if ($d) { return (Join-Path $d.FullName 'winget.exe') }
    return $null
}

function Get-WMWingetPackages {
    # Installed packages that winget can reinstall: Id, Name (may be empty), Source.
    $list = New-Object System.Collections.Generic.List[object]
    $winget = Get-WMWingetPath
    if (Get-Module -ListAvailable -Name Microsoft.WinGet.Client) {
        try {
            Set-WMStatus 'Asking winget which apps it recognises (PowerShell module)...'
            Import-Module Microsoft.WinGet.Client -ErrorAction Stop
            foreach ($p in @(Get-WinGetPackage -ErrorAction Stop)) {
                if ($p.Source) { $list.Add([pscustomobject]@{ Id = [string]$p.Id; Name = [string]$p.Name; Source = [string]$p.Source }) }
            }
            if ($list.Count -gt 0) { return , $list }
        } catch { Write-WMLog "WinGet PowerShell module failed, falling back to winget export: $($_.Exception.Message)" 'WARN' }
    }
    if (-not $winget) { Write-WMLog 'winget was not found on this PC; apps will be matched using the built-in catalog only.' 'WARN'; return , $list }
    $file = Join-Path $env:TEMP ('wm-winget-export-{0}.json' -f [guid]::NewGuid().ToString('N'))
    $null = Invoke-WMProcess -FilePath $winget -ArgumentList @('export', '-o', $file, '--accept-source-agreements') -TimeoutSec 600 -Label 'Asking winget which apps it recognises'
    if (-not (Test-Path -LiteralPath $file)) { Write-WMLog 'winget export produced no file.' 'WARN'; return , $list }
    try {
        $j = [IO.File]::ReadAllText($file) | ConvertFrom-Json
        foreach ($src in @($j.Sources)) {
            $sname = [string]$src.SourceDetails.Name
            foreach ($p in @($src.Packages)) {
                if ($p.PackageIdentifier) { $list.Add([pscustomobject]@{ Id = [string]$p.PackageIdentifier; Name = ''; Source = $sname }) }
            }
        }
    } catch { Write-WMLog "Could not read winget export: $($_.Exception.Message)" 'WARN' }
    Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue

    # Store apps only have an ID like 9NKSQGP7F2NH - look up their names.
    foreach ($p in $list) {
        if ($p.Name -or $p.Source -ne 'msstore') { continue }
        $r = Invoke-WMProcess -FilePath $winget -ArgumentList @('show', '--id', $p.Id, '--source', 'msstore', '--accept-source-agreements') -TimeoutSec 60 -Label "Looking up Store app $($p.Id)"
        foreach ($line in ($r.Output -split "`r?`n")) {
            $line = ($line -split "`r")[-1]
            $m = [regex]::Match($line, '^\S+\s+(.+?)\s+\[' + [regex]::Escape($p.Id) + '\]\s*$')
            if ($m.Success) { $p.Name = $m.Groups[1].Value; break }
        }
    }
    return , $list
}

function Find-WMProgramForWingetId {
    param([string]$Id, $Programs, $Claimed)
    $parts = $Id.Split('.')
    if ($parts.Count -lt 2) { return $null }
    $pub = Get-WMNormName $parts[0]
    $prod = Get-WMNormName (($parts[1..($parts.Count - 1)]) -join '')
    if ($prod.Length -lt 3) { return $null }
    $best = $null; $bestScore = 0
    foreach ($p in $Programs) {
        if ($Claimed.ContainsKey($p.Key)) { continue }
        $n = $p.NormName
        if (-not $n) { continue }
        $score = 0
        if ($n -eq $prod -or $n -eq ($pub + $prod)) { $score = 100 }
        elseif ($prod.Length -ge 4 -and $n.StartsWith($prod)) { $score = 60 }
        elseif ($n.Length -ge 4 -and $prod.StartsWith($n)) { $score = 50 }
        elseif ($prod.Length -ge 5 -and $n.Contains($prod)) { $score = 40 }
        if ($score -gt 0 -and $pub.Length -ge 3 -and $p.NormPublisher -and $p.NormPublisher.Contains($pub)) { $score += 20 }
        if ($score -gt $bestScore) { $best = $p; $bestScore = $score }
    }
    if ($bestScore -ge 50) { return $best }
    return $null
}

function Search-WMWinget {
    # Parses "winget search" output (language independent: uses the dashed separator line).
    param([string]$Query)
    $results = New-Object System.Collections.Generic.List[object]
    $winget = Get-WMWingetPath
    if (-not $winget -or -not $Query) { return , $results }
    $r = Invoke-WMProcess -FilePath $winget -ArgumentList @('search', $Query, '--accept-source-agreements') -TimeoutSec 120 -Label "Searching winget for '$Query'"
    $lines = @($r.Output -split "`r?`n" | ForEach-Object { ($_ -split "`r")[-1] })
    $sep = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^-{5,}\s*$') { $sep = $i; break } }
    if ($sep -lt 1) { return , $results }
    $header = $lines[$sep - 1].TrimEnd()
    $starts = New-Object System.Collections.Generic.List[int]
    $starts.Add(0)
    for ($i = 1; $i -lt $header.Length; $i++) { if ($header[$i] -ne ' ' -and $header[$i - 1] -eq ' ') { $starts.Add($i) } }
    if ($starts.Count -lt 3) { return , $results }
    for ($i = $sep + 1; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        if (-not $line.Trim() -or $line.Length -le $starts[1]) { continue }
        $cols = @()
        for ($c = 0; $c -lt $starts.Count; $c++) {
            $s = $starts[$c]
            if ($s -ge $line.Length) { $cols += ''; continue }
            $e = if ($c + 1 -lt $starts.Count) { [Math]::Min($starts[$c + 1], $line.Length) } else { $line.Length }
            $cols += $line.Substring($s, $e - $s).Trim()
        }
        $id = $cols[1]
        if (-not $id -or $id.Contains([string][char]0x2026)) { continue }
        $src = 'winget'
        if ($cols.Count -ge 4 -and $cols[-1] -match '^(winget|msstore)$') { $src = $cols[-1] }
        $results.Add([pscustomobject]@{ Name = $cols[0]; Id = $id; Version = $cols[2]; Source = $src })
    }
    return , $results
}

# ---------------------------------------------------------------- full app scan

function Invoke-WMAppScan {
    param([int]$Days = 30)
    Set-WMStatus 'Reading installed programs...'
    $apps = Get-WMInstalledPrograms
    Write-WMLog ("Found {0} installed programs." -f $apps.Count)

    # Package-manager matching
    $packages = Get-WMWingetPackages
    Write-WMLog ("winget recognises {0} installed packages." -f $packages.Count)
    $claimed = @{}
    $pkgDone = @{}
    $byName = @{}
    foreach ($a in $apps) { $byName[$a.Name.ToLowerInvariant()] = $a }
    # a) exact names (WinGet module / Store lookups)
    foreach ($p in $packages) {
        if (-not $p.Name) { continue }
        $a = $byName[$p.Name.ToLowerInvariant()]
        if ($a -and -not $claimed.ContainsKey($a.Key)) { $a.WingetId = $p.Id; $a.WingetSource = $p.Source; $claimed[$a.Key] = $true; $pkgDone[$p.Id] = $true }
    }
    # b) catalog regex -> winget id
    foreach ($a in $apps) {
        $entry = Find-WMCatalogEntry -Name $a.Name -WingetId $a.WingetId
        if ($entry) {
            Set-WMItemCatalog $a $entry
            if ($entry.winget -and -not $claimed.ContainsKey($a.Key)) {
                foreach ($p in $packages) {
                    if ($p.Id -eq $entry.winget) { $claimed[$a.Key] = $true; $pkgDone[$p.Id] = $true; break }
                }
            }
        }
    }
    # c) heuristic id <-> name match
    foreach ($p in $packages) {
        if ($pkgDone.ContainsKey($p.Id)) { continue }
        $a = Find-WMProgramForWingetId -Id $p.Id -Programs $apps -Claimed $claimed
        if ($a) {
            $a.WingetId = $p.Id; $a.WingetSource = $p.Source
            $claimed[$a.Key] = $true; $pkgDone[$p.Id] = $true
            if (-not $a.CatalogName) { Set-WMItemCatalog $a (Find-WMCatalogEntry -Name $a.Name -WingetId $p.Id) }
        }
    }
    # d) packages without a registry match get their own row
    foreach ($p in $packages) {
        if ($pkgDone.ContainsKey($p.Id)) { continue }
        $name = if ($p.Name) { $p.Name } else { $p.Id }
        $a = New-WMAppItem $name
        $a.WingetId = $p.Id; $a.WingetSource = $p.Source; $a.Origin = 'winget'
        $a.Category = Get-WMCategory -Name $name -WingetId $p.Id
        Set-WMItemCatalog $a (Find-WMCatalogEntry -Name $name -WingetId $p.Id)
        $apps.Add($a)
    }
    foreach ($a in $apps) { if ($a.WingetId -and $a.WingetId -match $Global:WM.RuntimeIdPattern) { $a.Category = 'Runtime' } }

    # Usage
    $usage = Get-WMUsageEntries
    Write-WMLog ("Collected {0} usage records." -f $usage.Count)
    $shortcuts = Get-WMStartMenuShortcuts
    Set-WMUsageOnApps -Apps $apps -Usage $usage -Shortcuts $shortcuts
    Update-WMRegularFlags -Apps $apps -Days $Days -SetSelection

    $sorted = New-Object System.Collections.Generic.List[object]
    foreach ($a in @($apps | Sort-Object @{ Expression = { [int]$_.IsRegular }; Descending = $true }, Name)) { $sorted.Add($a) }
    return , $sorted
}

function Update-WMRegularFlags {
    param($Apps, [int]$Days, [switch]$SetSelection)
    $cut = (Get-Date).AddDays(-$Days)
    foreach ($a in $Apps) {
        $a.IsRegular = ($a.Category -eq 'App') -and ($a.Pinned -or ($a.LastUsed -and $a.LastUsed -gt $cut))
        if ($SetSelection) { $a.Selected = $a.IsRegular }
    }
}

# ---------------------------------------------------------------- browsers

$Global:WM.ChromiumExclude = @('Cache', 'Code Cache', 'GPUCache', 'DawnCache', 'DawnGraphiteCache', 'DawnWebGPUCache', 'GrShaderCache',
    'GraphiteDawnCache', 'ShaderCache', 'CacheStorage', 'ScriptCache', 'Crashpad', 'BrowserMetrics*', '*.pma', 'component_crx_cache',
    'extensions_crx_cache', 'Safe Browsing', 'SwReporter', 'OptimizationGuidePredictionModels', 'optimization_guide_model_store',
    'Snapshots', 'OnDeviceHeadSuggestModel', 'Subresource Filter', 'segmentation_platform', 'screen_ai', 'hyphen-data', 'ZxcvbnData',
    'MEIPreload', 'TrustTokenKeyCommitments', 'FileTypePolicies', 'CertificateRevocation', 'SSLErrorAssistant', 'OriginTrials',
    'PKIMetadata', 'Crowd Deny', 'FirstPartySetsPreloaded', 'WidevineCdm', 'Speech', 'GraphiteDawnCache', 'WasmTtsEngine',
    'ProvenanceData', 'Edge Shopping', 'Edge Wallet', 'EdgeCoupons', 'SmartScreen', 'Nurturing', '*.tmp', 'lockfile')
$Global:WM.FirefoxExclude = @('cache2', 'startupCache', 'thumbnails', 'crashes', 'minidumps', 'datareporting', 'saved-telemetry-pings',
    'shader-cache', 'Crash Reports', 'Pending Pings', 'storage\temporary', '*\storage\temporary', 'parent.lock', '.parentlock', 'lock')

function Get-WMBrowserDefinitions {
    return @(
        @{ Id = 'chrome';   Name = 'Google Chrome';  Path = '{LOCALAPPDATA}\Google\Chrome\User Data';                 Processes = @('chrome');   Kind = 'Chromium' },
        @{ Id = 'edge';     Name = 'Microsoft Edge'; Path = '{LOCALAPPDATA}\Microsoft\Edge\User Data';                Processes = @('msedge');   Kind = 'Chromium' },
        @{ Id = 'brave';    Name = 'Brave';          Path = '{LOCALAPPDATA}\BraveSoftware\Brave-Browser\User Data';   Processes = @('brave');    Kind = 'Chromium' },
        @{ Id = 'vivaldi';  Name = 'Vivaldi';        Path = '{LOCALAPPDATA}\Vivaldi\User Data';                       Processes = @('vivaldi');  Kind = 'Chromium' },
        @{ Id = 'chromium'; Name = 'Chromium';       Path = '{LOCALAPPDATA}\Chromium\User Data';                      Processes = @('chrome');   Kind = 'Chromium' },
        @{ Id = 'opera';    Name = 'Opera';          Path = '{APPDATA}\Opera Software\Opera Stable';                  Processes = @('opera');    Kind = 'Chromium' },
        @{ Id = 'operagx';  Name = 'Opera GX';       Path = '{APPDATA}\Opera Software\Opera GX Stable';               Processes = @('opera');    Kind = 'Chromium' },
        @{ Id = 'firefox';  Name = 'Mozilla Firefox'; Path = '{APPDATA}\Mozilla\Firefox';                             Processes = @('firefox');  Kind = 'Firefox' },
        @{ Id = 'librewolf'; Name = 'LibreWolf';     Path = '{APPDATA}\librewolf';                                    Processes = @('librewolf'); Kind = 'Firefox' },
        @{ Id = 'waterfox'; Name = 'Waterfox';       Path = '{APPDATA}\Waterfox';                                     Processes = @('waterfox'); Kind = 'Firefox' },
        @{ Id = 'zen';      Name = 'Zen Browser';    Path = '{APPDATA}\zen';                                          Processes = @('zen');      Kind = 'Firefox' },
        @{ Id = 'floorp';   Name = 'Floorp';         Path = '{APPDATA}\Floorp';                                       Processes = @('floorp');   Kind = 'Firefox' }
    )
}

function Find-WMBrowsers {
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($d in Get-WMBrowserDefinitions) {
        $real = Resolve-WMPortablePath $d.Path
        if (-not (Test-Path -LiteralPath $real)) { continue }
        Set-WMStatus "Measuring $($d.Name) profile..."
        $ex = if ($d.Kind -eq 'Firefox') { $Global:WM.FirefoxExclude } else { $Global:WM.ChromiumExclude }
        $size = Get-WMPathSize -Path $real -Exclude $ex
        $list.Add([pscustomobject]@{ Selected = $true; Id = $d.Id; Name = $d.Name; Path = $d.Path; RealPath = $real; Processes = $d.Processes; Kind = $d.Kind; Exclude = $ex; Size = $size })
    }
    return , $list
}

# ---------------------------------------------------------------- game saves

function Find-WMGameSaves {
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    $add = {
        param([string]$Name, [string]$Path, [string[]]$Exclude)
        if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return }
        $k = $Path.ToLowerInvariant().TrimEnd('\')
        if ($seen.ContainsKey($k)) { return }
        $seen[$k] = $true
        Set-WMStatus "Measuring game saves: $Name"
        $size = Get-WMPathSize -Path $Path -Exclude $Exclude
        if ($size -le 0) { return }
        $list.Add([pscustomobject]@{ Selected = ($size -lt 2GB); Name = $Name; Path = (ConvertTo-WMPortablePath $Path); RealPath = $Path; Exclude = @($Exclude); Size = $size })
    }
    $t = Get-WMPathTokens
    $skipLow = '^(Microsoft|Adobe|Sun|Intel|NVIDIA|Mozilla|Temp|Oracle|AMD|Google|Unity|Packages|Apple Computer|Low|IGDump)$'

    foreach ($d in @(Get-ChildItem -LiteralPath $t['{SAVEDGAMES}'] -Directory -ErrorAction SilentlyContinue)) { & $add ("Saved Games\" + $d.Name) $d.FullName @() }
    foreach ($d in @(Get-ChildItem -LiteralPath (Join-Path $t['{DOCUMENTS}'] 'My Games') -Directory -ErrorAction SilentlyContinue)) { & $add ("My Games\" + $d.Name) $d.FullName @('*.log', 'Logs', 'Crashes', 'CrashDumps') }
    foreach ($d in @(Get-ChildItem -LiteralPath $t['{LOCALLOW}'] -Directory -ErrorAction SilentlyContinue)) {
        if ($d.Name -match $skipLow) { continue }
        & $add ("LocalLow\" + $d.Name) $d.FullName @('*.log', 'Unity', 'Cache', 'Crashes', 'Player.log', 'Player-prev.log')
    }
    foreach ($n in @('Rockstar Games', 'Electronic Arts', 'Paradox Interactive', 'Klei', 'BioWare', 'Euro Truck Simulator 2', 'American Truck Simulator', 'Larian Studios', 'CD Projekt Red', 'Ubisoft', 'Battlefield 2042', 'Respawn', 'Square Enix', 'NBGI', 'FromSoftware', 'Bethesda', 'Remedy')) {
        & $add ("Documents\" + $n) (Join-Path $t['{DOCUMENTS}'] $n) @('*.log', 'Logs', 'Crashes', 'Cache', 'ShaderCache', 'Mods')
    }
    # Unreal Engine games: %LOCALAPPDATA%\<Game>\Saved\SaveGames
    foreach ($d in @(Get-ChildItem -LiteralPath $t['{LOCALAPPDATA}'] -Directory -ErrorAction SilentlyContinue)) {
        if (Test-Path -LiteralPath (Join-Path $d.FullName 'Saved\SaveGames')) {
            & $add ("Unreal: " + $d.Name) (Join-Path $d.FullName 'Saved') @('Logs', 'Crashes', 'webcache*', 'ShaderCache', 'Demos', '*.log')
        }
    }
    foreach ($n in @('StardewValley', 'Factorio', 'Balatro', 'EldenRing', 'DarkSoulsIII', 'Sekiro', 'Nightreign', 'Godot\app_userdata', 'Hollow Knight', 'Terraria', 'Vampire Survivors')) {
        & $add ("AppData\" + $n) (Join-Path $t['{APPDATA}'] $n) @('*.log', 'Logs', 'crash*')
    }
    & $add 'Minecraft (.minecraft)' (Join-Path $t['{APPDATA}'] '.minecraft') @('versions', 'libraries', 'assets', 'logs', 'crash-reports', 'runtime', 'webcache*', 'bin', 'debug', '*.log')
    $steam = $null
    try { $steam = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam' -ErrorAction Stop).SteamPath } catch { }
    if (-not $steam) { $steam = Join-Path $t['{PROGRAMFILESX86}'] 'Steam' }
    & $add 'Steam userdata (local saves + game configs)' (Join-Path ($steam -replace '/', '\') 'userdata') @('screenshots', 'ugc*')
    & $add 'Ubisoft Connect savegames' (Join-Path $t['{PROGRAMFILESX86}'] 'Ubisoft\Ubisoft Game Launcher\savegames') @()
    return , $list
}
