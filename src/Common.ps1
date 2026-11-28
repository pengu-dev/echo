# Common.ps1 - shared helpers for WinMigrate
# Logging, portable paths, external processes, zip reading/writing, registry helpers.
# Must stay compatible with Windows PowerShell 5.1 and contain ASCII characters only.

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

if (-not $Global:WM) { $Global:WM = @{} }
$Global:WM.Version    = '1.0.0'
$Global:WM.LogFile    = Join-Path $env:TEMP ('WinMigrate-{0:yyyyMMdd-HHmmss}.log' -f (Get-Date))
$Global:WM.LogSink    = $null   # scriptblock(line, level) set by the GUI
$Global:WM.StatusSink = $null   # scriptblock(text) set by the GUI
$Global:WM.Cancel     = $false
$Global:WM.Tokens     = $null

# ---------------------------------------------------------------- logging / UI

function Write-WMLog {
    param([string]$Message, [ValidateSet('INFO', 'WARN', 'ERROR', 'OK')][string]$Level = 'INFO')
    $line = '{0:HH:mm:ss} [{1}] {2}' -f (Get-Date), $Level, $Message
    try { Add-Content -LiteralPath $Global:WM.LogFile -Value $line -Encoding UTF8 } catch { }
    if ($Global:WM.LogSink) { try { & $Global:WM.LogSink $line $Level } catch { } }
    Write-Host $line
}

function Set-WMStatus {
    param([string]$Text)
    if ($Global:WM.StatusSink) { try { & $Global:WM.StatusSink $Text } catch { } }
}

function Invoke-WMUiPump {
    if ('System.Windows.Forms.Application' -as [type]) { [System.Windows.Forms.Application]::DoEvents() }
}

function Test-WMAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Format-WMSize {
    param([double]$Bytes)
    if ($Bytes -ge 1GB) { return '{0:N1} GB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:N1} MB' -f ($Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return '{0:N0} KB' -f ($Bytes / 1KB) }
    return '{0:N0} B' -f $Bytes
}

function Get-WMNormName {
    # "Notepad++ 8.6.4 (64-bit x64)" -> "notepad"
    param([string]$Name)
    if (-not $Name) { return '' }
    $n = $Name.ToLowerInvariant()
    $n = $n -replace '\(.*?\)', ' '
    $n = $n -replace '\bv?\d+(\.\d+)+\b', ' '
    $n = $n -replace '\b(x64|x86|64-bit|32-bit|amd64|arm64)\b', ' '
    return ($n -replace '[^a-z0-9]', '')
}

# ---------------------------------------------------------------- JSON helpers

function Save-WMJson {
    param([string]$Path, $Object)
    $json = ConvertTo-Json -InputObject $Object -Depth 12
    [IO.File]::WriteAllText($Path, $json, (New-Object Text.UTF8Encoding($false)))
}

function Read-WMJson {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    return ([IO.File]::ReadAllText($Path) | ConvertFrom-Json)
}

# ---------------------------------------------------------------- portable paths
# Paths are stored with tokens such as {APPDATA} so they resolve correctly on a new
# PC even if the user name or the Documents location (OneDrive) is different.

function Get-WMShellFolder {
    param([string]$Guid, [string]$Default)
    try {
        $v = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -Name $Guid -ErrorAction Stop).$Guid
        if ($v) { return [Environment]::ExpandEnvironmentVariables($v) }
    } catch { }
    return $Default
}

function Get-WMPathTokens {
    if ($Global:WM.Tokens) { return $Global:WM.Tokens }
    $pf = if ($env:ProgramW6432) { $env:ProgramW6432 } else { $env:ProgramFiles }
    $pf86 = ${env:ProgramFiles(x86)}
    if (-not $pf86) { $pf86 = $pf }
    $t = [ordered]@{}
    $t['{DOCUMENTS}']       = [Environment]::GetFolderPath('MyDocuments')
    $t['{DESKTOP}']         = [Environment]::GetFolderPath('Desktop')
    $t['{PICTURES}']        = [Environment]::GetFolderPath('MyPictures')
    $t['{MUSIC}']           = [Environment]::GetFolderPath('MyMusic')
    $t['{VIDEOS}']          = [Environment]::GetFolderPath('MyVideos')
    $t['{DOWNLOADS}']       = Get-WMShellFolder '{374DE290-123F-4565-9164-39C4925E467B}' (Join-Path $env:USERPROFILE 'Downloads')
    $t['{SAVEDGAMES}']      = Get-WMShellFolder '{4C5C32FF-BB9D-43b0-B5B4-2D72E54EAAA4}' (Join-Path $env:USERPROFILE 'Saved Games')
    $t['{LOCALLOW}']        = Join-Path $env:USERPROFILE 'AppData\LocalLow'
    $t['{LOCALAPPDATA}']    = $env:LOCALAPPDATA
    $t['{APPDATA}']         = $env:APPDATA
    $t['{USERPROFILE}']     = $env:USERPROFILE
    $t['{PUBLIC}']          = $env:PUBLIC
    $t['{PROGRAMDATA}']     = $env:ProgramData
    $t['{PROGRAMFILESX86}'] = $pf86
    $t['{PROGRAMFILES}']    = $pf
    $t['{WINDIR}']          = $env:windir
    $Global:WM.Tokens = $t
    return $t
}

function ConvertTo-WMPortablePath {
    param([string]$Path)
    if (-not $Path) { return $Path }
    $Path = $Path.TrimEnd('\')
    $best = $null; $bestLen = 0
    foreach ($kv in (Get-WMPathTokens).GetEnumerator()) {
        $v = [string]$kv.Value
        if (-not $v) { continue }
        $v = $v.TrimEnd('\')
        if ($Path.Equals($v, [StringComparison]::OrdinalIgnoreCase) -or
            $Path.StartsWith($v + '\', [StringComparison]::OrdinalIgnoreCase)) {
            if ($v.Length -gt $bestLen) { $best = $kv.Key; $bestLen = $v.Length }
        }
    }
    if ($best) { return $best + $Path.Substring($bestLen) }
    return $Path
}

function Resolve-WMPortablePath {
    param([string]$Path)
    if (-not $Path) { return $Path }
    if ($Path -match '^(\{[A-Za-z0-9]+\})(.*)$') {
        $tok = $Matches[1].ToUpperInvariant()
        $rest = $Matches[2]
        $t = Get-WMPathTokens
        if ($t.Contains($tok)) { return ([string]$t[$tok]).TrimEnd('\') + $rest }
    }
    return [Environment]::ExpandEnvironmentVariables($Path)
}

function Get-WMPathKey {
    # Drive-less, lower-case path used to compare paths from different sources.
    param([string]$Path)
    if (-not $Path) { return $null }
    $p = $Path.Trim().Trim('"').ToLowerInvariant() -replace '/', '\'
    $p = $p -replace '^\\\\\?\\', ''
    $p = $p -replace '^\\device\\harddiskvolume\d+', ''
    $p = $p -replace '^[a-z]:', ''
    return $p.TrimEnd('\')
}

# ---------------------------------------------------------------- external processes

function ConvertTo-WMArg {
    param([string]$Value)
    if ($Value -eq '') { return '""' }
    if ($Value -notmatch '[\s"]') { return $Value }
    $v = $Value -replace '(\\*)"', '$1$1\"'
    $v = $v -replace '(\\+)$', '$1$1'
    return '"' + $v + '"'
}

function Invoke-WMProcess {
    # Runs a program without freezing the GUI; returns ExitCode / Output / Error.
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [int]$TimeoutSec = 3600,
        [string]$Label
    )
    $out = [IO.Path]::GetTempFileName()
    $err = [IO.Path]::GetTempFileName()
    $argLine = (@($ArgumentList) | Where-Object { $null -ne $_ } | ForEach-Object { ConvertTo-WMArg ([string]$_) }) -join ' '
    $sp = @{
        FilePath               = $FilePath
        NoNewWindow            = $true
        PassThru               = $true
        RedirectStandardOutput = $out
        RedirectStandardError  = $err
    }
    if ($argLine) { $sp.ArgumentList = $argLine }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        $p = Start-Process @sp -ErrorAction Stop
    } catch {
        Remove-Item -LiteralPath $out, $err -Force -ErrorAction SilentlyContinue
        return [pscustomobject]@{ ExitCode = -1; Output = ''; Error = $_.Exception.Message; TimedOut = $false }
    }
    $null = $p.Handle   # caches the handle so ExitCode is available later
    $timedOut = $false
    while (-not $p.HasExited) {
        Invoke-WMUiPump
        Start-Sleep -Milliseconds 150
        if ($Label) { Set-WMStatus ('{0} ({1}s)' -f $Label, [int]$sw.Elapsed.TotalSeconds) }
        if ($sw.Elapsed.TotalSeconds -gt $TimeoutSec) {
            try { $p.Kill() } catch { }
            $timedOut = $true
            break
        }
    }
    try { $p.WaitForExit(5000) | Out-Null } catch { }
    $code = if ($timedOut) { -2 } else { $p.ExitCode }
    if ($null -eq $code) { $code = -1 }
    $o = Get-Content -LiteralPath $out -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
    $e = Get-Content -LiteralPath $err -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $out, $err -Force -ErrorAction SilentlyContinue
    return [pscustomobject]@{ ExitCode = [int]$code; Output = [string]$o; Error = [string]$e; TimedOut = $timedOut }
}

function Invoke-WMPowerShell {
    # Runs a script in a separate Windows PowerShell process (keeps the GUI responsive).
    param([string]$Script, [int]$TimeoutSec = 1800, [string]$Label)
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($Script))
    $ps = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
    return Invoke-WMProcess -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $enc) -TimeoutSec $TimeoutSec -Label $Label
}

function Get-WMOutputTail {
    param($Result, [int]$Lines = 6)
    $text = ([string]$Result.Output + "`n" + [string]$Result.Error)
    $clean = @($text -split "`r?`n" | ForEach-Object { ($_ -split "`r")[-1].Trim() } |
        Where-Object { $_ -and $_ -notmatch '^[\-\\|/ ]+$' -and $_ -notmatch '[\u2580-\u259F]{3,}' })
    if ($clean.Count -gt $Lines) { $clean = $clean[($clean.Count - $Lines)..($clean.Count - 1)] }
    return ($clean -join ' | ')
}

function Update-WMEnvPath {
    $m = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $u = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = ($m, $u | Where-Object { $_ }) -join ';'
    $choco = Join-Path $env:ProgramData 'chocolatey\bin'
    if ((Test-Path -LiteralPath $choco) -and ($env:Path -notlike "*$choco*")) { $env:Path += ";$choco" }
}

function Stop-WMProcesses {
    # Politely closes the named processes, then kills what is left.
    param([string[]]$Names, [int]$GraceSec = 6)
    $Names = @($Names | Where-Object { $_ } | ForEach-Object { $_ -replace '\.exe$', '' })
    if (-not $Names) { return }
    $procs = @(Get-Process -Name $Names -ErrorAction SilentlyContinue)
    if (-not $procs) { return }
    Write-WMLog ('Closing: {0}' -f (($procs | Select-Object -ExpandProperty ProcessName -Unique) -join ', '))
    foreach ($p in $procs) { try { [void]$p.CloseMainWindow() } catch { } }
    $deadline = (Get-Date).AddSeconds($GraceSec)
    while ((Get-Date) -lt $deadline -and @(Get-Process -Name $Names -ErrorAction SilentlyContinue).Count -gt 0) {
        Invoke-WMUiPump
        Start-Sleep -Milliseconds 250
    }
    Get-Process -Name $Names -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
}

function Get-WMRunningProcessNames {
    param([string[]]$Names)
    $Names = @($Names | Where-Object { $_ } | ForEach-Object { $_ -replace '\.exe$', '' })
    if (-not $Names) { return @() }
    return @(Get-Process -Name $Names -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique)
}

# ---------------------------------------------------------------- folder walking

function Test-WMExcluded {
    # Patterns without a backslash match any file/folder NAME at any depth;
    # patterns with a backslash match the path relative to the root.
    param([string]$Rel, [string]$Name, [string[]]$Patterns)
    foreach ($p in $Patterns) {
        if (-not $p) { continue }
        if ($p.Contains('\')) { if ($Rel -like $p) { return $true } }
        elseif ($Name -like $p) { return $true }
    }
    return $false
}

function Get-WMFolderFiles {
    # Returns FileInfo objects under Root. Skips junctions/symlinks (avoids loops)
    # and cloud-only placeholder files (OneDrive "online-only").
    param([string]$Root, [string[]]$Exclude)
    $result = New-Object System.Collections.Generic.List[System.IO.FileInfo]
    if (-not [IO.Directory]::Exists($Root)) { return , $result }
    $rootFull = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push('')
    $n = 0
    while ($stack.Count -gt 0) {
        $rel = $stack.Pop()
        $dir = if ($rel) { $rootFull + '\' + $rel } else { $rootFull + '\' }
        try { $children = (New-Object IO.DirectoryInfo($dir)).GetFileSystemInfos() }
        catch { Write-WMLog ('Cannot read folder {0}: {1}' -f $dir, $_.Exception.Message) 'WARN'; continue }
        foreach ($c in $children) {
            $childRel = if ($rel) { $rel + '\' + $c.Name } else { $c.Name }
            if (Test-WMExcluded $childRel $c.Name $Exclude) { continue }
            $attr = [int]$c.Attributes
            $isDir = ($attr -band 0x10) -ne 0
            if ($isDir) {
                if (($attr -band 0x400) -ne 0) {
                    $lt = $null
                    try { $lt = (Get-Item -LiteralPath $c.FullName -Force -ErrorAction Stop).LinkType } catch { }
                    if ($lt) { continue }   # junction or symbolic link
                }
                $stack.Push($childRel)
            } else {
                if (($attr -band 0x401000) -ne 0) { continue }   # Offline / RecallOnDataAccess
                $result.Add([IO.FileInfo]$c)
            }
            $n++
            if ($n % 500 -eq 0) { Invoke-WMUiPump }
        }
    }
    return , $result
}

function Get-WMPathSize {
    param([string]$Path, [string[]]$Exclude)
    if ([IO.File]::Exists($Path)) { return (New-Object IO.FileInfo($Path)).Length }
    $total = [long]0
    foreach ($f in (Get-WMFolderFiles -Root $Path -Exclude $Exclude)) { $total += $f.Length }
    return $total
}

# ---------------------------------------------------------------- zip writing

function New-WMZipWriter {
    param([string]$Path)
    $dir = [IO.Path]::GetDirectoryName($Path)
    if ($dir) { [void][IO.Directory]::CreateDirectory($dir) }
    $fs = New-Object IO.FileStream($Path, [IO.FileMode]::Create, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    return New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create, $false)
}

function Add-WMZipFile {
    param($Zip, [string]$Source, [string]$EntryName)
    # Open the source first (shared read) so locked files fail before an entry is created.
    $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
    $src = New-Object IO.FileStream($Source, [IO.FileMode]::Open, [IO.FileAccess]::Read, $share)
    try {
        $entry = $Zip.CreateEntry($EntryName, [IO.Compression.CompressionLevel]::Optimal)
        try { $entry.LastWriteTime = [DateTimeOffset][IO.File]::GetLastWriteTime($Source) } catch { }
        $dst = $entry.Open()
        try { $src.CopyTo($dst) } finally { $dst.Dispose() }
    } finally { $src.Dispose() }
}

function Add-WMZipText {
    param($Zip, [string]$EntryName, [string]$Text)
    $entry = $Zip.CreateEntry($EntryName, [IO.Compression.CompressionLevel]::Optimal)
    $w = New-Object IO.StreamWriter($entry.Open(), (New-Object Text.UTF8Encoding($false)))
    try { $w.Write($Text) } finally { $w.Dispose() }
}

function Add-WMZipFolder {
    param($Zip, [string]$Source, [string]$EntryPrefix, [string[]]$Exclude, [string]$Label)
    $stats = @{ Files = 0; Bytes = [long]0; Errors = 0 }
    $rootFull = [IO.Path]::GetFullPath($Source).TrimEnd('\')
    $files = Get-WMFolderFiles -Root $rootFull -Exclude $Exclude
    $total = $files.Count
    $i = 0
    foreach ($f in $files) {
        $i++
        if ($Global:WM.Cancel) { throw 'Cancelled by user.' }
        $rel = $f.FullName.Substring($rootFull.Length + 1) -replace '\\', '/'
        try {
            Add-WMZipFile -Zip $Zip -Source $f.FullName -EntryName ($EntryPrefix + '/' + $rel)
            $stats.Files++
            $stats.Bytes += $f.Length
        } catch {
            $stats.Errors++
            Write-WMLog ('Skipped (in use or unreadable): {0} - {1}' -f $f.FullName, $_.Exception.Message) 'WARN'
        }
        if ($i % 20 -eq 0) {
            if ($Label) { Set-WMStatus ('{0}: {1} / {2} files' -f $Label, $i, $total) }
            Invoke-WMUiPump
        }
    }
    return $stats
}

# ---------------------------------------------------------------- zip reading

function Open-WMBackup {
    param([string]$ZipPath)
    $zip = [IO.Compression.ZipFile]::OpenRead($ZipPath)
    $m = $zip.GetEntry('manifest.json')
    if (-not $m) { $zip.Dispose(); throw 'manifest.json was not found. Is this a WinMigrate backup zip?' }
    $r = New-Object IO.StreamReader($m.Open(), [Text.Encoding]::UTF8)
    try { $json = $r.ReadToEnd() } finally { $r.Dispose() }
    $manifest = $json | ConvertFrom-Json
    # Index entries by their first three path segments, e.g. "apps/003/f1".
    $index = @{}
    foreach ($e in $zip.Entries) {
        $parts = $e.FullName.Split('/')
        if ($parts.Count -lt 4) { continue }
        $key = $parts[0] + '/' + $parts[1] + '/' + $parts[2]
        if (-not $index.ContainsKey($key)) { $index[$key] = New-Object System.Collections.Generic.List[object] }
        $index[$key].Add($e)
    }
    return @{ Zip = $zip; Manifest = $manifest; Index = $index; Path = $ZipPath }
}

function Close-WMBackup {
    param($Backup)
    if ($Backup -and $Backup.Zip) { try { $Backup.Zip.Dispose() } catch { } }
}

function Save-WMZipEntry {
    param($Entry, [string]$Target)
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Target))
    if ([IO.File]::Exists($Target)) {
        $a = [IO.File]::GetAttributes($Target)
        if (($a -band [IO.FileAttributes]::ReadOnly) -ne 0) {
            [IO.File]::SetAttributes($Target, ($a -bxor [IO.FileAttributes]::ReadOnly))
        }
    }
    [IO.Compression.ZipFileExtensions]::ExtractToFile($Entry, $Target, $true)
}

function Expand-WMBackupItem {
    # Extracts everything stored under archive prefix $Archive into folder $Destination.
    param($Backup, [string]$Archive, [string]$Destination, [string]$Label)
    $stats = @{ Files = 0; Errors = 0 }
    $entries = $Backup.Index[$Archive]
    if (-not $entries) { return $stats }
    $destFull = [IO.Path]::GetFullPath($Destination).TrimEnd('\')
    $prefixLen = $Archive.Length + 1
    $i = 0
    foreach ($e in $entries) {
        $i++
        if ($Global:WM.Cancel) { throw 'Cancelled by user.' }
        $rel = $e.FullName.Substring($prefixLen)
        if (-not $rel -or $rel.EndsWith('/')) { continue }
        $target = [IO.Path]::GetFullPath($destFull + '\' + ($rel -replace '/', '\'))
        if (-not $target.StartsWith($destFull + '\', [StringComparison]::OrdinalIgnoreCase)) {
            Write-WMLog "Ignoring unsafe path in backup: $($e.FullName)" 'WARN'
            continue
        }
        try { Save-WMZipEntry $e $target; $stats.Files++ }
        catch { $stats.Errors++; Write-WMLog ('Could not write {0}: {1}' -f $target, $_.Exception.Message) 'WARN' }
        if ($i % 20 -eq 0) {
            if ($Label) { Set-WMStatus ('{0}: {1} / {2} files' -f $Label, $i, $entries.Count) }
            Invoke-WMUiPump
        }
    }
    return $stats
}

function Expand-WMBackupFile {
    # Extracts the single file stored under $Archive to the exact path $TargetFile.
    param($Backup, [string]$Archive, [string]$TargetFile)
    $entries = $Backup.Index[$Archive]
    if (-not $entries) { return $false }
    Save-WMZipEntry $entries[0] $TargetFile
    return $true
}

function Read-WMBackupText {
    param($Backup, [string]$Archive)
    $entries = $Backup.Index[$Archive]
    if (-not $entries) { return $null }
    $r = New-Object IO.StreamReader($entries[0].Open(), [Text.Encoding]::UTF8)
    try { return $r.ReadToEnd() } finally { $r.Dispose() }
}

# ---------------------------------------------------------------- registry

function ConvertTo-WMRegExePath {
    # "HKCU:\Software\X" -> "HKCU\Software\X" (for reg.exe)
    param([string]$Key)
    return ($Key -replace '^(HKCU|HKLM|HKCR|HKU):?\\', '$1\').TrimEnd('\')
}

function ConvertTo-WMRegProviderPath {
    param([string]$Key)
    $k = ConvertTo-WMRegExePath $Key
    $k = $k -replace '^HKCU\\', 'HKEY_CURRENT_USER\' -replace '^HKLM\\', 'HKEY_LOCAL_MACHINE\' -replace '^HKCR\\', 'HKEY_CLASSES_ROOT\' -replace '^HKU\\', 'HKEY_USERS\'
    return 'Registry::' + $k
}

function Test-WMRegKey {
    param([string]$Key)
    return (Test-Path -LiteralPath (ConvertTo-WMRegProviderPath $Key))
}

function Export-WMRegKey {
    param([string]$Key, [string]$File)
    if (-not (Test-WMRegKey $Key)) { return $false }
    $r = Invoke-WMProcess -FilePath 'reg.exe' -ArgumentList @('export', (ConvertTo-WMRegExePath $Key), $File, '/y') -TimeoutSec 120
    return ($r.ExitCode -eq 0 -and (Test-Path -LiteralPath $File))
}

function Import-WMRegFile {
    # Imports a .reg file, rewriting the old user-profile path to the new one.
    param([string]$File, [string]$OldProfile)
    if ($OldProfile -and -not $OldProfile.Equals($env:USERPROFILE, [StringComparison]::OrdinalIgnoreCase)) {
        $text = [IO.File]::ReadAllText($File)
        $oldEsc = $OldProfile.Replace('\', '\\')
        $newEsc = $env:USERPROFILE.Replace('\', '\\')
        $text = [regex]::Replace($text, [regex]::Escape($oldEsc), $newEsc.Replace('$', '$$'), 'IgnoreCase')
        [IO.File]::WriteAllText($File, $text, [Text.Encoding]::Unicode)
    }
    $r = Invoke-WMProcess -FilePath 'reg.exe' -ArgumentList @('import', $File) -TimeoutSec 120
    if ($r.ExitCode -ne 0) { Write-WMLog ('reg import failed: {0}' -f (Get-WMOutputTail $r)) 'WARN' }
    return ($r.ExitCode -eq 0)
}

function Get-WMRegValues {
    # Captures registry values (with their types) so they can be written back later.
    param([string]$Key, [string[]]$Names)
    $item = Get-Item -LiteralPath $Key -ErrorAction SilentlyContinue
    if (-not $item) { return }
    $existing = @($item.GetValueNames())
    $want = if ($Names) { $Names } else { $existing }
    foreach ($n in $want) {
        if (-not $n) { continue }
        if ($existing -notcontains $n) { continue }
        $kind = $item.GetValueKind($n).ToString()
        if ($kind -eq 'Unknown' -or $kind -eq 'None') { continue }
        $val = $item.GetValue($n, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if ($kind -eq 'Binary') { $val = [Convert]::ToBase64String([byte[]]$val) }
        [pscustomobject]@{ Key = $Key; Name = $n; Kind = $kind; Value = $val }
    }
}

function Set-WMRegValues {
    param($Values, [string]$OldProfile)
    $ok = 0
    foreach ($v in @($Values)) {
        if (-not $v -or -not $v.Key -or -not $v.Name) { continue }
        try {
            if (-not (Test-Path -LiteralPath $v.Key)) { New-Item -Path $v.Key -Force | Out-Null }
            $val = $v.Value
            switch ($v.Kind) {
                'Binary'      { $val = [Convert]::FromBase64String([string]$val) }
                'DWord'       { $val = [int]$val }
                'QWord'       { $val = [long]$val }
                'MultiString' { $val = [string[]]@($val) }
                default {
                    $val = [string]$val
                    if ($OldProfile -and $val) {
                        $val = [regex]::Replace($val, [regex]::Escape($OldProfile), $env:USERPROFILE.Replace('$', '$$'), 'IgnoreCase')
                    }
                }
            }
            New-ItemProperty -LiteralPath $v.Key -Name $v.Name -Value $val -PropertyType $v.Kind -Force -ErrorAction Stop | Out-Null
            $ok++
        } catch {
            Write-WMLog ('Could not set {0}\{1}: {2}' -f $v.Key, $v.Name, $_.Exception.Message) 'WARN'
        }
    }
    return $ok
}
