# Gui.ps1 - Windows Forms user interface for WinMigrate.
# Form state lives in global hashtables ($Global:WMB backup, $Global:WMR restore) so
# event handlers can always reach it.

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$Global:WM.Font      = New-Object System.Drawing.Font('Segoe UI', 9)
$Global:WM.FontBold  = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
$Global:WM.FontTitle = New-Object System.Drawing.Font('Segoe UI', 14, [System.Drawing.FontStyle]::Bold)

# ---------------------------------------------------------------- small helpers

function New-WMButton {
    param([string]$Text, [int]$Width = 120, [scriptblock]$OnClick)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text; $b.Width = $Width; $b.Height = 28; $b.Font = $Global:WM.Font
    $b.Margin = New-Object System.Windows.Forms.Padding(3)
    if ($OnClick) { $b.add_Click($OnClick) }
    return $b
}

function New-WMLabel {
    param([string]$Text, [switch]$Bold, [switch]$AutoSize)
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text; $l.Font = $(if ($Bold) { $Global:WM.FontBold } else { $Global:WM.Font })
    $l.AutoSize = [bool]$AutoSize
    $l.Margin = New-Object System.Windows.Forms.Padding(3, 8, 3, 3)
    return $l
}

function New-WMFlow {
    param([string]$Dock = 'Top', [int]$Height = 40)
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.Dock = $Dock; $f.Height = $Height; $f.WrapContents = $false; $f.AutoScroll = $false
    $f.Padding = New-Object System.Windows.Forms.Padding(4)
    return $f
}

function New-WMGrid {
    param([object[]]$Columns)
    $g = New-Object System.Windows.Forms.DataGridView
    $g.Dock = 'Fill'; $g.AllowUserToAddRows = $false; $g.AllowUserToDeleteRows = $false; $g.AllowUserToResizeRows = $false
    $g.RowHeadersVisible = $false; $g.SelectionMode = 'FullRowSelect'; $g.MultiSelect = $true
    $g.BackgroundColor = [System.Drawing.SystemColors]::Window; $g.BorderStyle = 'None'; $g.Font = $Global:WM.Font
    $g.ColumnHeadersHeightSizeMode = 'AutoSize'
    $g.AlternatingRowsDefaultCellStyle.BackColor = [System.Drawing.Color]::FromArgb(246, 248, 250)
    foreach ($c in $Columns) {
        if ($c.Type -eq 'Check') { $col = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn }
        else { $col = New-Object System.Windows.Forms.DataGridViewTextBoxColumn }
        $col.Name = $c.Name; $col.HeaderText = $c.Header
        $col.ReadOnly = -not [bool]$c.Edit
        $col.SortMode = 'Automatic'
        if ($c.Fill) { $col.AutoSizeMode = 'Fill'; $col.MinimumWidth = 120 } else { $col.Width = $(if ($c.Width) { $c.Width } else { 100 }) }
        [void]$g.Columns.Add($col)
    }
    # Commit checkbox clicks immediately so CellValueChanged fires.
    $g.add_CurrentCellDirtyStateChanged({ param($s, $e) if ($s.IsCurrentCellDirty) { [void]$s.CommitEdit([System.Windows.Forms.DataGridViewDataErrorContexts]::Commit) } })
    $g.add_DataError({ param($s, $e) $e.ThrowException = $false })
    return , $g
}

function New-WMTab {
    param($TabControl, [string]$Title)
    $t = New-Object System.Windows.Forms.TabPage
    $t.Text = $Title; $t.Font = $Global:WM.Font; $t.Padding = New-Object System.Windows.Forms.Padding(4)
    [void]$TabControl.TabPages.Add($t)
    return $t
}

function Show-WMMessage {
    param([string]$Text, [string]$Title = 'WinMigrate', [string]$Buttons = 'OK', [string]$Icon = 'Information')
    return [System.Windows.Forms.MessageBox]::Show($Text, $Title, $Buttons, $Icon)
}

function New-WMLogBox {
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Multiline = $true; $tb.ScrollBars = 'Vertical'; $tb.ReadOnly = $true; $tb.Dock = 'Fill'
    $tb.Font = New-Object System.Drawing.Font('Consolas', 8.5); $tb.BackColor = [System.Drawing.SystemColors]::Window
    return $tb
}

function Connect-WMLogBox {
    param($TextBox, $StatusLabel)
    $Global:WM.UiLog = $TextBox
    $Global:WM.UiStatus = $StatusLabel
    $Global:WM.LogSink = { param($line, $level) if ($Global:WM.UiLog -and -not $Global:WM.UiLog.IsDisposed) { $Global:WM.UiLog.AppendText($line + "`r`n") } }
    $Global:WM.StatusSink = { param($text) if ($Global:WM.UiStatus -and -not $Global:WM.UiStatus.IsDisposed) { $Global:WM.UiStatus.Text = $text; $Global:WM.UiStatus.Refresh() } }
}

function New-WMForm {
    param([string]$Title, [int]$Width = 1100, [int]$Height = 760)
    $f = New-Object System.Windows.Forms.Form
    $f.Text = $Title; $f.Font = $Global:WM.Font
    $f.Size = New-Object System.Drawing.Size($Width, $Height)
    $f.MinimumSize = New-Object System.Drawing.Size(820, 560)
    $f.StartPosition = 'CenterScreen'
    try { $f.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon((Get-Process -Id $PID).Path) } catch { }
    return $f
}

# ---------------------------------------------------------------- start window

function Show-WMModeChooser {
    $f = New-WMForm -Title "WinMigrate $($Global:WM.Version)" -Width 640 -Height 400
    $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimumSize = New-Object System.Drawing.Size(100, 100)
    $f.Size = New-Object System.Drawing.Size(640, 400)
    $title = New-WMLabel 'WinMigrate - move to a clean Windows install' ; $title.Font = $Global:WM.FontTitle
    $title.SetBounds(24, 18, 580, 34)
    $sub = New-WMLabel 'Step 1 on your OLD Windows: Backup.   Step 2 on the NEW Windows: Restore.'
    $sub.SetBounds(26, 56, 580, 22)
    $f.Controls.AddRange(@($title, $sub))
    $Global:WM.ChosenMode = $null

    $mk = {
        param($text, $desc, $y, $mode)
        $b = New-Object System.Windows.Forms.Button
        $b.Text = $text; $b.Font = $Global:WM.FontTitle; $b.SetBounds(26, $y, 200, 80); $b.Tag = $mode
        $b.add_Click({ param($s, $e) $Global:WM.ChosenMode = $s.Tag; $s.FindForm().Close() })
        $l = New-WMLabel $desc; $l.SetBounds(240, $y + 6, 360, 76)
        $f.Controls.AddRange(@($b, $l))
    }
    & $mk 'Backup' "Scan this PC for the apps you use, choose what to keep, and save the app list + settings, browser profiles, game saves and folders into one zip file." 100 'Backup'
    & $mk 'Restore' "On the fresh Windows: pick the backup zip. WinMigrate installs your apps (winget, Chocolatey as fallback) and copies the settings back into place." 200 'Restore'

    $note = New-WMLabel $(if (Test-WMAdmin) { 'Running as administrator.' } else { 'WARNING: not running as administrator - start via Start-WinMigrate.cmd.' })
    $note.SetBounds(26, 300, 580, 22)
    if (-not (Test-WMAdmin)) { $note.ForeColor = [System.Drawing.Color]::DarkRed }
    $f.Controls.Add($note)
    [void]$f.ShowDialog()
    $f.Dispose()
    return $Global:WM.ChosenMode
}

# ================================================================= BACKUP WINDOW

function Get-WMAppMethodText {
    param($a)
    $parts = @()
    if ($a.WingetId) { $parts += $(if ($a.WingetSource -eq 'msstore') { "Store: $($a.WingetId)" } else { "winget: $($a.WingetId)" }) }
    if ($a.ChocoId) { $parts += "choco: $($a.ChocoId)" }
    if ($parts.Count -eq 0) {
        if ($a.Category -eq 'Game') { return 'reinstall from game launcher' }
        return 'try by name / manual'
    }
    return ($parts -join ' | ')
}

function Get-WMAppSettingsText {
    param($a)
    $n = Get-WMItemSettingsFound $a
    if ($n -gt 0) { return "$n location(s)" }
    if ($a.Notes -and $a.Notes -match 'Browsers tab') { return 'Browsers tab' }
    return '-'
}

function Set-WMAppRow {
    param($Row, $a)
    $Row.Cells['Include'].Value = [bool]$a.Selected
    $Row.Cells['Name'].Value = $a.Name
    $Row.Cells['LastUsed'].Value = $(if ($a.LastUsed) { $a.LastUsed.ToString('yyyy-MM-dd') } else { '' })
    $Row.Cells['Runs'].Value = $(if ($a.RunCount -gt 0) { $a.RunCount } else { '' })
    $Row.Cells['Usage'].Value = $(if ($a.Pinned) { 'pinned' } elseif ($a.IsRegular) { 'regular' } elseif ($a.Category -ne 'App') { $a.Category.ToLower() } else { '' })
    $Row.Cells['Method'].Value = Get-WMAppMethodText $a
    $Row.Cells['Settings'].Value = Get-WMAppSettingsText $a
    $Row.Cells['CopySettings'].Value = [bool]$a.IncludeSettings
    $Row.Cells['Version'].Value = $a.Version
    $Row.Cells['Publisher'].Value = $a.Publisher
    $Row.Tag = $a
}

function Add-WMAppRow {
    param($a)
    $g = $Global:WMB.AppGrid
    $i = $g.Rows.Add()
    Set-WMAppRow $g.Rows[$i] $a
    return $i
}

function Update-WMAppFilter {
    $g = $Global:WMB.AppGrid
    if (-not $g) { return }
    $mode = [string]$Global:WMB.Filter.SelectedItem
    $text = $Global:WMB.Search.Text.Trim()
    $showHidden = $Global:WMB.ShowHidden.Checked
    $g.CurrentCell = $null
    $shown = 0
    foreach ($row in $g.Rows) {
        $a = $row.Tag
        $v = $true
        if ($mode -like 'Regularly*') { $v = $a.IsRegular -or $a.Selected }
        elseif ($mode -like 'Selected*') { $v = $a.Selected }
        if ($v -and -not $showHidden -and $a.Category -ne 'App' -and -not $a.Selected) { $v = $false }
        if ($v -and $text) { $v = ($a.Name -like "*$text*") -or ($a.WingetId -like "*$text*") -or ($a.Publisher -like "*$text*") }
        try { $row.Visible = $v } catch { }
        if ($v) { $shown++ }
    }
    $sel = @($Global:WMB.Apps | Where-Object { $_.Selected }).Count
    $Global:WMB.Counter.Text = "$sel selected / $shown shown / $($Global:WMB.Apps.Count) total"
}

function Show-WMWingetSearchDialog {
    param([string]$Query)
    $f = New-WMForm -Title 'Search winget' -Width 760 -Height 480
    $f.StartPosition = 'CenterParent'
    $top = New-WMFlow
    $tb = New-Object System.Windows.Forms.TextBox; $tb.Width = 420; $tb.Text = $Query; $tb.Margin = New-Object System.Windows.Forms.Padding(3, 6, 3, 3)
    $lv = New-Object System.Windows.Forms.ListView
    $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.Dock = 'Fill'; $lv.MultiSelect = $false; $lv.HideSelection = $false
    foreach ($c in @(@('Name', 260), @('Id', 260), @('Version', 100), @('Source', 70))) { [void]$lv.Columns.Add($c[0], $c[1]) }
    $status = New-WMLabel '' -AutoSize
    $doSearch = {
        $lv.Items.Clear()
        $status.Text = 'Searching...'; $f.Refresh()
        $res = Search-WMWinget -Query $tb.Text.Trim()
        foreach ($r in $res) {
            $it = New-Object System.Windows.Forms.ListViewItem($r.Name)
            [void]$it.SubItems.Add($r.Id); [void]$it.SubItems.Add($r.Version); [void]$it.SubItems.Add($r.Source)
            $it.Tag = $r
            [void]$lv.Items.Add($it)
        }
        $status.Text = "$($res.Count) results"
    }.GetNewClosure()
    $btnSearch = New-WMButton 'Search' 90 $doSearch
    $top.Controls.AddRange(@($tb, $btnSearch, $status))
    $bottom = New-WMFlow -Dock 'Bottom' -Height 44
    $bottom.FlowDirection = 'RightToLeft'
    $Global:WM.SearchPick = $null
    $btnCancel = New-WMButton 'Cancel' 90 { param($s, $e) $s.FindForm().Close() }
    $btnOk = New-WMButton 'Use selected' 120 ({
            if ($lv.SelectedItems.Count -gt 0) { $Global:WM.SearchPick = $lv.SelectedItems[0].Tag; $f.Close() }
        }.GetNewClosure())
    $lv.add_DoubleClick(({ if ($lv.SelectedItems.Count -gt 0) { $Global:WM.SearchPick = $lv.SelectedItems[0].Tag; $f.Close() } }).GetNewClosure())
    $bottom.Controls.AddRange(@($btnCancel, $btnOk))
    $f.Controls.Add($lv); $f.Controls.Add($bottom); $f.Controls.Add($top)
    $f.AcceptButton = $btnSearch
    $f.add_Shown(({ if ($tb.Text) { & $doSearch } }).GetNewClosure())
    [void]$f.ShowDialog()
    $f.Dispose()
    return $Global:WM.SearchPick
}

function Show-WMAppDialog {
    # Add a new app (Item = $null) or edit an existing one. Returns the item or $null.
    param($Item)
    $isNew = -not $Item
    $f = New-WMForm -Title $(if ($isNew) { 'Add app to the list' } else { "Edit: $($Item.Name)" }) -Width 720 -Height 600
    $f.StartPosition = 'CenterParent'
    $tl = New-Object System.Windows.Forms.TableLayoutPanel
    $tl.Dock = 'Fill'; $tl.ColumnCount = 2; $tl.Padding = New-Object System.Windows.Forms.Padding(10)
    [void]$tl.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Absolute', 190)))
    [void]$tl.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))

    $D = @{}   # dialog controls
    $addRow = {
        param([string]$label, $control, [int]$h = 30)
        $l = New-WMLabel $label; $l.Dock = 'Fill'
        $control.Dock = 'Fill'
        $r = $tl.RowCount
        $tl.RowCount = $r + 1
        [void]$tl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', $h)))
        $tl.Controls.Add($l, 0, $r); $tl.Controls.Add($control, 1, $r)
    }
    $newTb = { param([switch]$Multi) $t = New-Object System.Windows.Forms.TextBox; if ($Multi) { $t.Multiline = $true; $t.ScrollBars = 'Vertical'; $t.WordWrap = $false }; $t }

    $D.Catalog = New-Object System.Windows.Forms.ComboBox
    $D.Catalog.DropDownStyle = 'DropDownList'
    [void]$D.Catalog.Items.Add('(none - fill in manually)')
    foreach ($c in @(Get-WMCatalog | Sort-Object name)) { [void]$D.Catalog.Items.Add([string]$c.name) }
    $D.Catalog.SelectedIndex = 0
    $D.Name = & $newTb
    $D.Winget = & $newTb
    $wingetRow = New-Object System.Windows.Forms.TableLayoutPanel
    $wingetRow.ColumnCount = 2; $wingetRow.Margin = New-Object System.Windows.Forms.Padding(0)
    [void]$wingetRow.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
    [void]$wingetRow.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Absolute', 130)))
    $D.Winget.Dock = 'Fill'
    $wingetRow.Controls.Add($D.Winget, 0, 0)
    $D.SearchBtn = New-WMButton 'Search winget...' 125
    $wingetRow.Controls.Add($D.SearchBtn, 1, 0)
    $D.Source = 'winget'
    $D.Choco = & $newTb
    $D.Url = & $newTb
    $D.Settings = & $newTb -Multi
    $setRow = New-Object System.Windows.Forms.TableLayoutPanel
    $setRow.ColumnCount = 2; $setRow.Margin = New-Object System.Windows.Forms.Padding(0)
    [void]$setRow.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
    [void]$setRow.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Absolute', 130)))
    $D.Settings.Dock = 'Fill'
    $setRow.Controls.Add($D.Settings, 0, 0)
    $btnCol = New-Object System.Windows.Forms.FlowLayoutPanel; $btnCol.FlowDirection = 'TopDown'; $btnCol.Dock = 'Fill'
    $D.AddFolderBtn = New-WMButton 'Add folder...' 120
    $D.AddFileBtn = New-WMButton 'Add file...' 120
    $btnCol.Controls.AddRange(@($D.AddFolderBtn, $D.AddFileBtn))
    $setRow.Controls.Add($btnCol, 1, 0)
    $D.Registry = & $newTb -Multi
    $D.Processes = & $newTb

    & $addRow 'Start from catalog:' $D.Catalog
    & $addRow 'App name: *' $D.Name
    & $addRow 'winget package ID:' $wingetRow 36
    & $addRow 'Chocolatey package ID:' $D.Choco
    & $addRow 'Download page (if no package):' $D.Url
    & $addRow 'Settings to copy (one folder or file per line):' $setRow 150
    & $addRow 'Registry keys to copy (one per line, e.g. HKCU\Software\Vendor\App):' $D.Registry 80
    & $addRow 'Processes to close first (comma separated, e.g. notepad++):' $D.Processes 40
    $hint = New-WMLabel 'Paths may use {APPDATA}, {LOCALAPPDATA}, {DOCUMENTS}, {USERPROFILE}, {SAVEDGAMES}, {PROGRAMFILES}... so they work for a different user name.'
    $hint.ForeColor = [System.Drawing.Color]::DimGray
    & $addRow '' $hint 40

    $fill = {
        param($src)
        $D.Name.Text = [string]$src.Name
        $D.Winget.Text = [string]$src.WingetId
        $D.Source = $(if ($src.WingetSource) { [string]$src.WingetSource } else { 'winget' })
        $D.Choco.Text = [string]$src.ChocoId
        $D.Url.Text = [string]$src.Url
        $D.Settings.Lines = [string[]]@($src.Settings | Where-Object { $_ } | ForEach-Object { $_.path })
        $D.Registry.Lines = [string[]]@($src.Registry | Where-Object { $_ })
        $D.Processes.Text = (@($src.Processes) -join ', ')
    }.GetNewClosure()

    if (-not $isNew) { & $fill $Item }

    $D.Catalog.add_SelectedIndexChanged(({
                if ($D.Catalog.SelectedIndex -le 0) { return }
                $entry = Get-WMCatalog | Where-Object { $_.name -eq $D.Catalog.SelectedItem } | Select-Object -First 1
                $tmp = New-WMAppItem ([string]$entry.name)
                Set-WMItemCatalog $tmp $entry
                if ($D.Name.Text -and -not $isNew) { $tmp.Name = $D.Name.Text }
                & $fill $tmp
            }).GetNewClosure())
    $D.SearchBtn.add_Click(({
                $q = $(if ($D.Name.Text) { $D.Name.Text } else { $D.Winget.Text })
                $pick = Show-WMWingetSearchDialog -Query $q
                if ($pick) {
                    $D.Winget.Text = $pick.Id; $D.Source = $pick.Source
                    if (-not $D.Name.Text) { $D.Name.Text = $pick.Name }
                }
            }).GetNewClosure())
    $D.AddFolderBtn.add_Click(({
                $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
                $dlg.Description = 'Choose a settings folder for this app'
                $dlg.SelectedPath = $env:APPDATA
                if ($dlg.ShowDialog() -eq 'OK') { $D.Settings.AppendText($(if ($D.Settings.Text -and -not $D.Settings.Text.EndsWith("`n")) { "`r`n" } else { '' }) + (ConvertTo-WMPortablePath $dlg.SelectedPath) + "`r`n") }
            }).GetNewClosure())
    $D.AddFileBtn.add_Click(({
                $dlg = New-Object System.Windows.Forms.OpenFileDialog
                $dlg.Title = 'Choose a settings file for this app'
                $dlg.InitialDirectory = $env:APPDATA
                if ($dlg.ShowDialog() -eq 'OK') { $D.Settings.AppendText($(if ($D.Settings.Text -and -not $D.Settings.Text.EndsWith("`n")) { "`r`n" } else { '' }) + (ConvertTo-WMPortablePath $dlg.FileName) + "`r`n") }
            }).GetNewClosure())

    $Global:WM.DialogResult = $null
    $bottom = New-WMFlow -Dock 'Bottom' -Height 46
    $bottom.FlowDirection = 'RightToLeft'
    $btnCancel = New-WMButton 'Cancel' 90 { param($s, $e) $s.FindForm().Close() }
    $btnOk = New-WMButton $(if ($isNew) { 'Add to list' } else { 'Save' }) 110 ({
            $name = $D.Name.Text.Trim()
            if (-not $name) { [void](Show-WMMessage 'Please enter a name for the app.' 'WinMigrate' 'OK' 'Warning'); return }
            $target = $(if ($isNew) { New-WMAppItem $name } else { $Item })
            $target.Name = $name
            $target.NormName = Get-WMNormName $name
            $target.WingetId = $D.Winget.Text.Trim()
            $target.WingetSource = $(if ($target.WingetId -match '^[0-9A-Z]{12}$') { 'msstore' } else { $D.Source })
            $target.ChocoId = $D.Choco.Text.Trim()
            $target.Url = $D.Url.Text.Trim()
            $oldSettings = @($target.Settings)
            $newSettings = New-Object System.Collections.Generic.List[object]
            foreach ($line in $D.Settings.Lines) {
                $p = $line.Trim().Trim('"')
                if (-not $p) { continue }
                $p = ConvertTo-WMPortablePath $p
                $prev = $oldSettings | Where-Object { $_ -and $_.path -eq $p } | Select-Object -First 1
                $newSettings.Add([pscustomobject]@{ path = $p; exclude = $(if ($prev) { @($prev.exclude) } else { @() }) })
            }
            $target.Settings = $newSettings
            $target.Registry = @($D.Registry.Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            $target.Processes = @($D.Processes.Text -split '[,;]' | ForEach-Object { $_.Trim() -replace '\.exe$', '' } | Where-Object { $_ })
            if ($isNew) {
                $target.Origin = 'Manual'; $target.Selected = $true; $target.IsRegular = $true
                if ($D.Catalog.SelectedIndex -gt 0) {
                    $entry = Get-WMCatalog | Where-Object { $_.name -eq $D.Catalog.SelectedItem } | Select-Object -First 1
                    if ($entry -and $entry.export) { $target.Export = $entry.export }
                    if ($entry -and $entry.notes) { $target.Notes = [string]$entry.notes }
                    $target.CatalogName = [string]$D.Catalog.SelectedItem
                }
            }
            $Global:WM.DialogResult = $target
            $f.Close()
        }.GetNewClosure())
    $bottom.Controls.AddRange(@($btnCancel, $btnOk))
    $f.Controls.Add($tl); $f.Controls.Add($bottom)
    [void]$f.ShowDialog()
    $f.Dispose()
    return $Global:WM.DialogResult
}

function Get-WMSizeText {
    param($x)
    if ($null -eq $x) { return '' }
    return (Format-WMSize $x)
}

function Add-WMFolderRow {
    param($Grid, $Item)
    $i = $Grid.Rows.Add()
    $r = $Grid.Rows[$i]
    $r.Cells['Include'].Value = [bool]$Item.Selected
    $r.Cells['Name'].Value = $Item.Name
    $r.Cells['Size'].Value = Get-WMSizeText $Item.Size
    $r.Cells['Path'].Value = $Item.Path
    $r.Tag = $Item
}

function Connect-WMIncludeColumn {
    # Keeps item.Selected in sync with the "Include" checkbox column.
    param($Grid, [string]$Column = 'Include', [string]$Property = 'Selected')
    $Grid.Tag = @{ Column = $Column; Property = $Property }
    $Grid.add_CellValueChanged({
            param($s, $e)
            if ($e.RowIndex -lt 0) { return }
            $map = $s.Tag
            $col = $s.Columns[$e.ColumnIndex].Name
            $row = $s.Rows[$e.RowIndex]
            if (-not $row.Tag) { return }
            if ($col -eq $map.Column) { $row.Tag.($map.Property) = [bool]$row.Cells[$col].Value }
            if ($Global:WMB -and $s -eq $Global:WMB.AppGrid) {
                if ($col -eq 'CopySettings') { $row.Tag.IncludeSettings = [bool]$row.Cells[$col].Value }
                if ($col -eq 'Include' -and $Global:WMB.Counter) {
                    $sel = @($Global:WMB.Apps | Where-Object { $_.Selected }).Count
                    $Global:WMB.Counter.Text = ($Global:WMB.Counter.Text -replace '^\d+ selected', "$sel selected")
                }
            }
        })
}

function Invoke-WMBackupScan {
    $B = $Global:WMB
    $B.Busy = $true
    $B.Form.UseWaitCursor = $true
    foreach ($c in $B.LockWhileBusy) { $c.Enabled = $false }
    try {
        $B.AppGrid.Rows.Clear(); $B.BrowserGrid.Rows.Clear(); $B.GameGrid.Rows.Clear()
        $B.Progress.Style = 'Marquee'
        $B.Apps = Invoke-WMAppScan -Days ([int]$B.Days.Value)
        foreach ($a in $B.Apps) { [void](Add-WMAppRow $a) }
        Update-WMAppFilter
        Set-WMStatus 'Looking for browser profiles...'
        $B.Browsers = Find-WMBrowsers
        foreach ($b in $B.Browsers) { Add-WMFolderRow $B.BrowserGrid ([pscustomobject]@{ Selected = $b.Selected; Name = $b.Name; Size = $b.Size; Path = $b.Path; Ref = $b }) }
        Set-WMStatus 'Looking for game saves...'
        $B.Games = Find-WMGameSaves
        foreach ($g in $B.Games) { Add-WMFolderRow $B.GameGrid $g }
        $reg = @($B.Apps | Where-Object { $_.IsRegular }).Count
        Write-WMLog ("Scan complete: {0} apps ({1} used regularly), {2} browsers, {3} game save folders." -f $B.Apps.Count, $reg, $B.Browsers.Count, $B.Games.Count) 'OK'
        Set-WMStatus 'Scan complete. Review the tabs, then press "Create backup".'
    } catch {
        Write-WMLog "Scan failed: $($_.Exception.Message)" 'ERROR'
        [void](Show-WMMessage "Scan failed:`r`n$($_.Exception.Message)" 'WinMigrate' 'OK' 'Error')
    } finally {
        $B.Progress.Style = 'Continuous'; $B.Progress.Value = 0
        foreach ($c in $B.LockWhileBusy) { $c.Enabled = $true }
        $B.Form.UseWaitCursor = $false
        $B.Busy = $false
    }
}

function Show-WMBackupForm {
    $Global:WMB = @{ Apps = (New-Object System.Collections.Generic.List[object]); Browsers = @(); Games = @(); Folders = (New-Object System.Collections.Generic.List[object]); Busy = $false; LockWhileBusy = @() }
    $B = $Global:WMB
    $f = New-WMForm -Title 'WinMigrate - Backup (step 1 of 2, run on your OLD Windows)'
    $B.Form = $f

    # ---- top bar
    $top = New-WMFlow -Height 42
    $B.Rescan = New-WMButton 'Rescan' 80 { Invoke-WMBackupScan }
    $lblDays = New-WMLabel 'Regular = used in last' -AutoSize
    $B.Days = New-Object System.Windows.Forms.NumericUpDown
    $B.Days.Minimum = 1; $B.Days.Maximum = 365; $B.Days.Value = 30; $B.Days.Width = 55; $B.Days.Margin = New-Object System.Windows.Forms.Padding(3, 6, 3, 3)
    $B.Days.add_ValueChanged({ if ($Global:WMB.Apps.Count -gt 0) {
                Update-WMRegularFlags -Apps $Global:WMB.Apps -Days ([int]$Global:WMB.Days.Value)
                foreach ($r in $Global:WMB.AppGrid.Rows) { Set-WMAppRow $r $r.Tag }
                Update-WMAppFilter } })
    $lblDays2 = New-WMLabel 'days.   Show:' -AutoSize
    $B.Filter = New-Object System.Windows.Forms.ComboBox
    $B.Filter.DropDownStyle = 'DropDownList'; $B.Filter.Width = 170; $B.Filter.Margin = New-Object System.Windows.Forms.Padding(3, 6, 3, 3)
    [void]$B.Filter.Items.AddRange(@('Regularly used + selected', 'All installed apps', 'Selected only'))
    $B.Filter.SelectedIndex = 0
    $B.Filter.add_SelectedIndexChanged({ Update-WMAppFilter })
    $lblSearch = New-WMLabel 'Search:' -AutoSize
    $B.Search = New-Object System.Windows.Forms.TextBox
    $B.Search.Width = 150; $B.Search.Margin = New-Object System.Windows.Forms.Padding(3, 6, 3, 3)
    $B.Search.add_TextChanged({ Update-WMAppFilter })
    $B.ShowHidden = New-Object System.Windows.Forms.CheckBox
    $B.ShowHidden.Text = 'Show runtimes, built-ins, launcher games'; $B.ShowHidden.AutoSize = $true; $B.ShowHidden.Margin = New-Object System.Windows.Forms.Padding(8, 8, 3, 3)
    $B.ShowHidden.add_CheckedChanged({ Update-WMAppFilter })
    $top.Controls.AddRange(@($B.Rescan, $lblDays, $B.Days, $lblDays2, $B.Filter, $lblSearch, $B.Search, $B.ShowHidden))

    # ---- tabs
    $tabs = New-Object System.Windows.Forms.TabControl
    $tabs.Dock = 'Fill'

    # Apps tab
    $tApps = New-WMTab $tabs 'Apps'
    $B.AppGrid = New-WMGrid @(
        @{ Name = 'Include'; Header = 'Keep'; Type = 'Check'; Width = 45; Edit = $true },
        @{ Name = 'Name'; Header = 'App'; Fill = $true },
        @{ Name = 'LastUsed'; Header = 'Last used'; Width = 85 },
        @{ Name = 'Runs'; Header = 'Runs'; Width = 50 },
        @{ Name = 'Usage'; Header = 'Usage'; Width = 65 },
        @{ Name = 'Method'; Header = 'Reinstall via'; Width = 250 },
        @{ Name = 'Settings'; Header = 'Settings found'; Width = 95 },
        @{ Name = 'CopySettings'; Header = 'Copy settings'; Type = 'Check'; Width = 60; Edit = $true },
        @{ Name = 'Version'; Header = 'Version'; Width = 90 },
        @{ Name = 'Publisher'; Header = 'Publisher'; Width = 140 }
    )
    Connect-WMIncludeColumn $B.AppGrid
    $B.AppGrid.add_CellDoubleClick({ param($s, $e) if ($e.RowIndex -ge 0 -and $e.ColumnIndex -ge 0 -and $s.Columns[$e.ColumnIndex].ReadOnly) {
                $a = $s.Rows[$e.RowIndex].Tag
                if (Show-WMAppDialog -Item $a) { Set-WMAppRow $s.Rows[$e.RowIndex] $a } } })
    $appBar = New-WMFlow -Dock 'Bottom' -Height 42
    $btnAdd = New-WMButton 'Add app...' 100 {
        $n = Show-WMAppDialog -Item $null
        if ($n) { $Global:WMB.Apps.Add($n); $i = Add-WMAppRow $n; Update-WMAppFilter; try { $Global:WMB.AppGrid.FirstDisplayedScrollingRowIndex = $i } catch { } }
    }
    $btnEdit = New-WMButton 'Edit selected...' 120 {
        $g = $Global:WMB.AppGrid
        if ($g.SelectedRows.Count -eq 0) { return }
        $row = $g.SelectedRows[0]
        if (Show-WMAppDialog -Item $row.Tag) { Set-WMAppRow $row $row.Tag }
    }
    $btnRemove = New-WMButton 'Remove from list' 130 {
        $g = $Global:WMB.AppGrid
        foreach ($row in @($g.SelectedRows)) { [void]$Global:WMB.Apps.Remove($row.Tag); $g.Rows.Remove($row) }
        Update-WMAppFilter
    }
    $btnAll = New-WMButton 'Tick all shown' 110 { foreach ($r in $Global:WMB.AppGrid.Rows) { if ($r.Visible) { $r.Tag.Selected = $true; $r.Cells['Include'].Value = $true } }; Update-WMAppFilter }
    $btnNone = New-WMButton 'Untick all shown' 120 { foreach ($r in $Global:WMB.AppGrid.Rows) { if ($r.Visible) { $r.Tag.Selected = $false; $r.Cells['Include'].Value = $false } }; Update-WMAppFilter }
    $btnCsv = New-WMButton 'Export list (CSV)...' 140 {
        $dlg = New-Object System.Windows.Forms.SaveFileDialog
        $dlg.Filter = 'CSV file (*.csv)|*.csv'; $dlg.FileName = 'WinMigrate app list.csv'
        if ($dlg.ShowDialog() -eq 'OK') {
            $Global:WMB.Apps | Where-Object { $_.Selected } | Select-Object Name, Version, Publisher, WingetId, ChocoId, @{ n = 'LastUsed'; e = { $_.LastUsed } }, RunCount, IncludeSettings |
                Export-Csv -LiteralPath $dlg.FileName -NoTypeInformation -Encoding UTF8
            Write-WMLog "App list exported: $($dlg.FileName)" 'OK'
        }
    }
    $B.Counter = New-WMLabel '' -AutoSize
    $appBar.Controls.AddRange(@($btnAdd, $btnEdit, $btnRemove, $btnAll, $btnNone, $btnCsv, $B.Counter))
    $tApps.Controls.Add($B.AppGrid); $tApps.Controls.Add($appBar)

    # Windows settings tab
    $tWin = New-WMTab $tabs 'Windows settings'
    $B.WinGrid = New-WMGrid @(
        @{ Name = 'Include'; Header = 'Keep'; Type = 'Check'; Width = 45; Edit = $true },
        @{ Name = 'Name'; Header = 'Setting'; Width = 300 },
        @{ Name = 'Desc'; Header = 'What it includes'; Fill = $true }
    )
    Connect-WMIncludeColumn $B.WinGrid
    $B.WinItems = @()
    foreach ($d in Get-WMWindowsSettingDefinitions) {
        $item = [pscustomobject]@{ Selected = [bool]$d.Default; Def = $d }
        $B.WinItems += $item
        $i = $B.WinGrid.Rows.Add()
        $r = $B.WinGrid.Rows[$i]
        $r.Cells['Include'].Value = $item.Selected; $r.Cells['Name'].Value = $d.Name; $r.Cells['Desc'].Value = $d.Description
        if ($d.Sensitive) { $r.DefaultCellStyle.ForeColor = [System.Drawing.Color]::DarkRed }
        $r.Tag = $item
    }
    $tWin.Controls.Add($B.WinGrid)

    # Browsers tab
    $tBr = New-WMTab $tabs 'Browsers'
    $B.BrowserGrid = New-WMGrid @(
        @{ Name = 'Include'; Header = 'Keep'; Type = 'Check'; Width = 45; Edit = $true },
        @{ Name = 'Name'; Header = 'Browser'; Width = 200 },
        @{ Name = 'Size'; Header = 'Size'; Width = 90 },
        @{ Name = 'Path'; Header = 'Profile folder'; Fill = $true }
    )
    Connect-WMIncludeColumn $B.BrowserGrid
    $brNote = New-WMLabel ('Copies every profile: bookmarks, extensions, history, settings, open tabs. Caches are skipped. ' +
        'Chrome/Edge/Brave/Opera/Vivaldi encrypt saved passwords and cookies with a key tied to this Windows install, so those do NOT survive - turn on browser sync or export passwords to CSV first. ' +
        'Firefox-based browsers keep their passwords (unless you use a primary password, then you will need it).')
    $brNote.Dock = 'Bottom'; $brNote.Height = 58; $brNote.ForeColor = [System.Drawing.Color]::DimGray
    $tBr.Controls.Add($B.BrowserGrid); $tBr.Controls.Add($brNote)

    # Game saves tab
    $tGames = New-WMTab $tabs 'Game saves'
    $B.GameGrid = New-WMGrid @(
        @{ Name = 'Include'; Header = 'Keep'; Type = 'Check'; Width = 45; Edit = $true },
        @{ Name = 'Name'; Header = 'Game / location'; Width = 280 },
        @{ Name = 'Size'; Header = 'Size'; Width = 90 },
        @{ Name = 'Path'; Header = 'Folder'; Fill = $true }
    )
    Connect-WMIncludeColumn $B.GameGrid
    $gameBar = New-WMFlow -Dock 'Bottom' -Height 42
    $btnGameAdd = New-WMButton 'Add save folder...' 140 {
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = 'Choose a game save folder'
        if ($dlg.ShowDialog() -eq 'OK') {
            $p = $dlg.SelectedPath
            $g = [pscustomobject]@{ Selected = $true; Name = [IO.Path]::GetFileName($p); Path = (ConvertTo-WMPortablePath $p); RealPath = $p; Exclude = @(); Size = (Get-WMPathSize -Path $p) }
            $Global:WMB.Games.Add($g)
            Add-WMFolderRow $Global:WMB.GameGrid $g
        }
    }
    $gameNote = New-WMLabel 'Games with cloud saves (Steam Cloud, Epic, Xbox) usually restore themselves. Folders over 2 GB start unticked.' -AutoSize
    $gameBar.Controls.AddRange(@($btnGameAdd, $gameNote))
    $tGames.Controls.Add($B.GameGrid); $tGames.Controls.Add($gameBar)

    # Extra folders tab
    $tFold = New-WMTab $tabs 'Extra folders'
    $B.FolderGrid = New-WMGrid @(
        @{ Name = 'Include'; Header = 'Keep'; Type = 'Check'; Width = 45; Edit = $true },
        @{ Name = 'Name'; Header = 'Name'; Width = 200 },
        @{ Name = 'Size'; Header = 'Size'; Width = 90 },
        @{ Name = 'Path'; Header = 'Folder (restored to the same place)'; Fill = $true }
    )
    Connect-WMIncludeColumn $B.FolderGrid
    $foldBar = New-WMFlow -Dock 'Bottom' -Height 42
    $btnFoldAdd = New-WMButton 'Add folder...' 110 {
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = 'Choose a folder to take to the new Windows'
        if ($dlg.ShowDialog() -eq 'OK') {
            $p = $dlg.SelectedPath
            Set-WMStatus "Measuring $p ..."
            $item = [pscustomobject]@{ Selected = $true; Name = [IO.Path]::GetFileName($p); Path = (ConvertTo-WMPortablePath $p); RealPath = $p; Exclude = @(); Size = (Get-WMPathSize -Path $p) }
            $Global:WMB.Folders.Add($item)
            Add-WMFolderRow $Global:WMB.FolderGrid $item
            Set-WMStatus ''
        }
    }
    $btnFoldRemove = New-WMButton 'Remove selected' 120 {
        foreach ($row in @($Global:WMB.FolderGrid.SelectedRows)) { [void]$Global:WMB.Folders.Remove($row.Tag); $Global:WMB.FolderGrid.Rows.Remove($row) }
    }
    $foldNote = New-WMLabel 'E.g. Documents, Pictures, scripts, KeePass databases, Obsidian vaults. Big folders make a big zip.' -AutoSize
    $foldBar.Controls.AddRange(@($btnFoldAdd, $btnFoldRemove, $foldNote))
    $tFold.Controls.Add($B.FolderGrid); $tFold.Controls.Add($foldBar)

    # ---- bottom: destination, progress, log
    $bottom = New-Object System.Windows.Forms.Panel
    $bottom.Dock = 'Bottom'; $bottom.Height = 230
    $dest = New-WMFlow -Height 40
    $lblDest = New-WMLabel 'Save backup to:' -AutoSize
    $B.ZipPath = New-Object System.Windows.Forms.TextBox
    $B.ZipPath.Width = 560; $B.ZipPath.Margin = New-Object System.Windows.Forms.Padding(3, 6, 3, 3)
    $B.ZipPath.Text = Join-Path ([Environment]::GetFolderPath('Desktop')) ('WinMigrate-{0}-{1:yyyy-MM-dd}.zip' -f $env:COMPUTERNAME, (Get-Date))
    $btnBrowse = New-WMButton 'Browse...' 90 {
        $dlg = New-Object System.Windows.Forms.SaveFileDialog
        $dlg.Filter = 'Zip file (*.zip)|*.zip'; $dlg.FileName = [IO.Path]::GetFileName($Global:WMB.ZipPath.Text)
        if ($dlg.ShowDialog() -eq 'OK') { $Global:WMB.ZipPath.Text = $dlg.FileName }
    }
    $B.Start = New-WMButton 'Create backup' 140 { Start-WMBackupFromForm }
    $B.Start.Font = $Global:WM.FontBold
    $B.CancelBtn = New-WMButton 'Cancel' 80 { $Global:WM.Cancel = $true }
    $B.CancelBtn.Enabled = $false
    $dest.Controls.AddRange(@($lblDest, $B.ZipPath, $btnBrowse, $B.Start, $B.CancelBtn))
    $B.Progress = New-Object System.Windows.Forms.ProgressBar
    $B.Progress.Dock = 'Top'; $B.Progress.Height = 18
    $B.Status = New-WMLabel 'Starting...'
    $B.Status.Dock = 'Top'; $B.Status.Height = 22
    $log = New-WMLogBox
    $bottom.Controls.Add($log); $bottom.Controls.Add($B.Status); $bottom.Controls.Add($B.Progress); $bottom.Controls.Add($dest)

    $f.Controls.Add($tabs); $f.Controls.Add($bottom); $f.Controls.Add($top)
    $B.LockWhileBusy = @($B.Rescan, $B.Start, $btnAdd, $btnEdit, $btnRemove, $btnBrowse, $btnFoldAdd, $btnGameAdd, $B.Days)
    Connect-WMLogBox $log $B.Status
    $B.Games = New-Object System.Collections.Generic.List[object]

    $f.add_Shown({
            Write-WMLog "WinMigrate $($Global:WM.Version) - backup mode. Log file: $($Global:WM.LogFile)"
            if (-not (Test-WMAdmin)) { Write-WMLog 'Not running as administrator: Prefetch/BAM usage data and some settings cannot be read.' 'WARN' }
            Test-WMUserMatch
            Invoke-WMBackupScan
            # Find-WMGameSaves returns a List; keep it as one so "Add save folder" works.
            if ($Global:WMB.Games -isnot [System.Collections.Generic.List[object]]) {
                $l = New-Object System.Collections.Generic.List[object]; foreach ($x in @($Global:WMB.Games)) { $l.Add($x) }; $Global:WMB.Games = $l
            }
        })
    $f.add_FormClosing({ param($s, $e) if ($Global:WMB.Busy) {
                if ((Show-WMMessage 'A backup is running. Cancel it and close?' 'WinMigrate' 'YesNo' 'Warning') -eq 'Yes') { $Global:WM.Cancel = $true }
                $e.Cancel = $true } })
    [void]$f.ShowDialog()
    $f.Dispose()
}

function Test-WMUserMatch {
    # Warn when elevated with a different admin account (paths would point at the wrong profile).
    try {
        $owner = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop | Select-Object -First 1 | Invoke-CimMethod -MethodName GetOwner
        if ($owner -and $owner.User -and $owner.User -ne $env:USERNAME) {
            Write-WMLog ("You are signed in as '{0}' but WinMigrate runs as '{1}'. It will read/write {1}'s profile. Run it from an account that is an administrator itself." -f $owner.User, $env:USERNAME) 'WARN'
            [void](Show-WMMessage ("WinMigrate is running as '{0}', but the desktop belongs to '{1}'.`r`n`r`nApps settings would be read from / written to the wrong user profile. Sign in with an administrator account (or make your account an administrator) and run it again." -f $env:USERNAME, $owner.User) 'WinMigrate' 'OK' 'Warning')
        }
    } catch { }
}

function Start-WMBackupFromForm {
    $B = $Global:WMB
    $zipPath = $B.ZipPath.Text.Trim()
    if (-not $zipPath) { [void](Show-WMMessage 'Choose where to save the backup zip.'); return }
    if (-not $zipPath.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase)) { $zipPath += '.zip'; $B.ZipPath.Text = $zipPath }
    $apps = @($B.Apps | Where-Object { $_.Selected })
    $win = @($B.WinItems | Where-Object { $_.Selected } | ForEach-Object { $_.Def })
    $browsers = @($B.BrowserGrid.Rows | Where-Object { $_.Tag.Selected } | ForEach-Object { $_.Tag.Ref })
    $games = @($B.Games | Where-Object { $_.Selected })
    $folders = @($B.Folders | Where-Object { $_.Selected })
    if ($apps.Count + $win.Count + $browsers.Count + $games.Count + $folders.Count -eq 0) { [void](Show-WMMessage 'Nothing is selected.'); return }

    # Estimate the size and check free space on the target drive.
    $estimate = [long]0
    foreach ($x in $browsers) { $estimate += [long]$x.Size }
    foreach ($x in $games) { $estimate += [long]$x.Size }
    foreach ($x in $folders) { $estimate += [long]$x.Size }
    try {
        $root = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($zipPath))
        $free = (New-Object IO.DriveInfo($root)).AvailableFreeSpace
        if ($free -lt $estimate) {
            if ((Show-WMMessage ("The selected data is about {0} (before compression) but {1} has only {2} free. Continue anyway?" -f (Format-WMSize $estimate), $root, (Format-WMSize $free)) 'WinMigrate' 'YesNo' 'Warning') -ne 'Yes') { return }
        }
    } catch { }

    # Apps/browsers that are running will have locked files.
    $procs = @()
    foreach ($a in $apps) { if ($a.IncludeSettings) { $procs += @($a.Processes) } }
    foreach ($b in $browsers) { $procs += @($b.Processes) }
    $running = @(Get-WMRunningProcessNames ($procs | Select-Object -Unique))
    if ($running.Count -gt 0) {
        $ans = Show-WMMessage ("These programs are running and should be closed so their settings copy cleanly:`r`n`r`n  {0}`r`n`r`nClose them now? (Save your work first.)`r`nYes = close them, No = continue anyway, Cancel = go back." -f ($running -join ', ')) 'WinMigrate' 'YesNoCancel' 'Question'
        if ($ans -eq 'Cancel') { return }
        if ($ans -eq 'Yes') { Stop-WMProcesses $running }
    }
    if ($win | Where-Object { $_.Sensitive }) {
        Write-WMLog 'Sensitive items selected (Wi-Fi passwords / SSH keys). Keep the zip somewhere safe.' 'WARN'
    }

    $B.Busy = $true
    foreach ($c in $B.LockWhileBusy) { $c.Enabled = $false }
    $B.CancelBtn.Enabled = $true
    $B.Progress.Value = 0
    try {
        $res = Invoke-WMBackup -ZipPath $zipPath -Apps $apps -WindowsSettings $win -Browsers $browsers -GameSaves $games -Folders $folders -OnProgress { param($p) $Global:WMB.Progress.Value = [Math]::Max(0, [Math]::Min(100, $p)) }
        Set-WMStatus ('Backup saved: {0} ({1})' -f $zipPath, (Format-WMSize $res.Size))
        $msg = "Backup saved:`r`n$zipPath`r`n`r`nSize: $(Format-WMSize $res.Size)   Files: $($res.Files)   Problems: $($res.Errors)`r`n`r`n" +
            "Copy this zip to a USB drive / external disk / cloud before you reinstall Windows.`r`n`r`nOpen the folder now?"
        if ((Show-WMMessage $msg 'WinMigrate - backup complete' 'YesNo' 'Information') -eq 'Yes') { Start-Process explorer.exe -ArgumentList ('/select,"{0}"' -f $zipPath) }
    } catch {
        Write-WMLog "Backup failed: $($_.Exception.Message)" 'ERROR'
        [void](Show-WMMessage "Backup failed:`r`n$($_.Exception.Message)" 'WinMigrate' 'OK' 'Error')
    } finally {
        $B.Busy = $false
        foreach ($c in $B.LockWhileBusy) { $c.Enabled = $true }
        $B.CancelBtn.Enabled = $false
    }
}

# ================================================================= RESTORE WINDOW

function Show-WMRestoreForm {
    param([string]$ZipPath)
    $Global:WMR = @{ Backup = $null; Busy = $false }
    $R = $Global:WMR
    $f = New-WMForm -Title 'WinMigrate - Restore (step 2 of 2, run on your NEW Windows)'
    $R.Form = $f

    $top = New-WMFlow -Height 42
    $lbl = New-WMLabel 'Backup zip:' -AutoSize
    $R.ZipPath = New-Object System.Windows.Forms.TextBox
    $R.ZipPath.Width = 560; $R.ZipPath.Margin = New-Object System.Windows.Forms.Padding(3, 6, 3, 3)
    $R.ZipPath.Text = $ZipPath
    $btnBrowse = New-WMButton 'Browse...' 90 {
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Filter = 'WinMigrate backup (*.zip)|*.zip'
        $parent = Split-Path $Global:WM.Root -Parent
        if ($parent -and (Test-Path -LiteralPath $parent)) { $dlg.InitialDirectory = $parent }
        if ($dlg.ShowDialog() -eq 'OK') { $Global:WMR.ZipPath.Text = $dlg.FileName; Open-WMRestoreZip }
    }
    $btnLoad = New-WMButton 'Load' 70 { Open-WMRestoreZip }
    $R.Info = New-WMLabel '' -AutoSize
    $R.Info.Font = $Global:WM.FontBold
    $top.Controls.AddRange(@($lbl, $R.ZipPath, $btnBrowse, $btnLoad, $R.Info))

    $tabs = New-Object System.Windows.Forms.TabControl
    $tabs.Dock = 'Fill'
    $tApps = New-WMTab $tabs 'Apps'
    $R.AppGrid = New-WMGrid @(
        @{ Name = 'Install'; Header = 'Install'; Type = 'Check'; Width = 55; Edit = $true },
        @{ Name = 'DoSettings'; Header = 'Restore settings'; Type = 'Check'; Width = 70; Edit = $true },
        @{ Name = 'Name'; Header = 'App'; Fill = $true },
        @{ Name = 'Method'; Header = 'Install via'; Width = 280 },
        @{ Name = 'SettingsCount'; Header = 'Saved settings'; Width = 100 },
        @{ Name = 'Notes'; Header = 'Notes'; Width = 260 }
    )
    $R.AppGrid.add_CellValueChanged({ param($s, $e)
            if ($e.RowIndex -lt 0) { return }
            $row = $s.Rows[$e.RowIndex]; $col = $s.Columns[$e.ColumnIndex].Name
            if ($col -eq 'Install') { $row.Tag.DoInstall = [bool]$row.Cells[$col].Value }
            if ($col -eq 'DoSettings') { $row.Tag.DoSettings = [bool]$row.Cells[$col].Value } })
    $appBar = New-WMFlow -Dock 'Bottom' -Height 42
    $btnAllI = New-WMButton 'Install: all' 90 { foreach ($r in $Global:WMR.AppGrid.Rows) { $r.Cells['Install'].Value = $true; $r.Tag.DoInstall = $true } }
    $btnNoneI = New-WMButton 'Install: none' 100 { foreach ($r in $Global:WMR.AppGrid.Rows) { $r.Cells['Install'].Value = $false; $r.Tag.DoInstall = $false } }
    $R.UseChoco = New-Object System.Windows.Forms.CheckBox
    $R.UseChoco.Text = 'Use Chocolatey as fallback (installs it if needed)'; $R.UseChoco.Checked = $true; $R.UseChoco.AutoSize = $true
    $R.UseChoco.Margin = New-Object System.Windows.Forms.Padding(12, 8, 3, 3)
    $appBar.Controls.AddRange(@($btnAllI, $btnNoneI, $R.UseChoco))
    $tApps.Controls.Add($R.AppGrid); $tApps.Controls.Add($appBar)

    $tWin = New-WMTab $tabs 'Windows settings'
    $R.WinGrid = New-WMGrid @(
        @{ Name = 'Include'; Header = 'Restore'; Type = 'Check'; Width = 60; Edit = $true },
        @{ Name = 'Name'; Header = 'Setting'; Width = 320 },
        @{ Name = 'Info'; Header = 'Saved'; Fill = $true }
    )
    Connect-WMIncludeColumn $R.WinGrid
    $winBar = New-WMFlow -Dock 'Bottom' -Height 36
    $R.RestartExplorer = New-Object System.Windows.Forms.CheckBox
    $R.RestartExplorer.Text = 'Restart Explorer at the end to apply theme / taskbar / Explorer settings'; $R.RestartExplorer.Checked = $true; $R.RestartExplorer.AutoSize = $true
    $winBar.Controls.Add($R.RestartExplorer)
    $tWin.Controls.Add($R.WinGrid); $tWin.Controls.Add($winBar)

    $mkDestGrid = {
        param($tab, [string]$header)
        $g = New-WMGrid @(
            @{ Name = 'Include'; Header = 'Restore'; Type = 'Check'; Width = 60; Edit = $true },
            @{ Name = 'Name'; Header = $header; Width = 260 },
            @{ Name = 'Dest'; Header = 'Restore to (click to edit)'; Fill = $true; Edit = $true }
        )
        Connect-WMIncludeColumn $g
        $g.add_CellEndEdit({ param($s, $e) if ($s.Columns[$e.ColumnIndex].Name -eq 'Dest') { $s.Rows[$e.RowIndex].Tag.Dest = [string]$s.Rows[$e.RowIndex].Cells['Dest'].Value } })
        $tab.Controls.Add($g)
        return , $g
    }
    $R.BrowserGrid = & $mkDestGrid (New-WMTab $tabs 'Browsers') 'Browser'
    $R.GameGrid = & $mkDestGrid (New-WMTab $tabs 'Game saves') 'Game / location'
    $tFold = New-WMTab $tabs 'Extra folders'
    $R.FolderGrid = & $mkDestGrid $tFold 'Folder'
    $foldBar = New-WMFlow -Dock 'Bottom' -Height 42
    $btnDest = New-WMButton 'Change destination...' 160 {
        $g = $Global:WMR.FolderGrid
        if ($g.SelectedRows.Count -eq 0) { return }
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = 'Restore this folder into...'
        if ($dlg.ShowDialog() -eq 'OK') { foreach ($row in $g.SelectedRows) { $row.Tag.Dest = $dlg.SelectedPath; $row.Cells['Dest'].Value = $dlg.SelectedPath } }
    }
    $foldBar.Controls.Add($btnDest)
    $tFold.Controls.Add($foldBar)

    $bottom = New-Object System.Windows.Forms.Panel
    $bottom.Dock = 'Bottom'; $bottom.Height = 230
    $bar = New-WMFlow -Height 40
    $R.Start = New-WMButton 'Start restore' 140 { Start-WMRestoreFromForm }
    $R.Start.Font = $Global:WM.FontBold; $R.Start.Enabled = $false
    $R.CancelBtn = New-WMButton 'Stop after current step' 170 { $Global:WM.Cancel = $true; Write-WMLog 'Stopping after the current step...' 'WARN' }
    $R.CancelBtn.Enabled = $false
    $hint = New-WMLabel 'Tip: connect to the internet first. Installing many apps can take a while - the PC may restart some apps on its own.' -AutoSize
    $bar.Controls.AddRange(@($R.Start, $R.CancelBtn, $hint))
    $R.Progress = New-Object System.Windows.Forms.ProgressBar
    $R.Progress.Dock = 'Top'; $R.Progress.Height = 18
    $R.Status = New-WMLabel 'Choose your backup zip.'
    $R.Status.Dock = 'Top'; $R.Status.Height = 22
    $log = New-WMLogBox
    $bottom.Controls.Add($log); $bottom.Controls.Add($R.Status); $bottom.Controls.Add($R.Progress); $bottom.Controls.Add($bar)

    $f.Controls.Add($tabs); $f.Controls.Add($bottom); $f.Controls.Add($top)
    $R.LockWhileBusy = @($R.Start, $btnBrowse, $btnLoad, $btnDest)
    Connect-WMLogBox $log $R.Status
    $f.add_Shown({
            Write-WMLog "WinMigrate $($Global:WM.Version) - restore mode. Log file: $($Global:WM.LogFile)"
            if (-not (Test-WMAdmin)) { Write-WMLog 'Not running as administrator: installs and some settings will fail. Use Start-WinMigrate.cmd.' 'ERROR' }
            Test-WMUserMatch
            if (-not $Global:WMR.ZipPath.Text) {
                # Running from <zip>\_WinMigrate? Look for a backup zip next to the tool folder.
                $parent = Split-Path $Global:WM.Root -Parent
                $cand = Get-ChildItem -LiteralPath $parent -Filter 'WinMigrate-*.zip' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
                if ($cand) { $Global:WMR.ZipPath.Text = $cand.FullName }
            }
            if ($Global:WMR.ZipPath.Text) { Open-WMRestoreZip }
        })
    $f.add_FormClosing({ param($s, $e)
            if ($Global:WMR.Busy) { [void](Show-WMMessage 'Restore is running. Use "Stop after current step" first.'); $e.Cancel = $true; return }
            Close-WMBackup $Global:WMR.Backup })
    [void]$f.ShowDialog()
    $f.Dispose()
}

function Open-WMRestoreZip {
    $R = $Global:WMR
    $path = $R.ZipPath.Text.Trim().Trim('"')
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { [void](Show-WMMessage 'Backup zip not found.' 'WinMigrate' 'OK' 'Warning'); return }
    Close-WMBackup $R.Backup
    try { $R.Backup = Open-WMBackup -ZipPath $path }
    catch { [void](Show-WMMessage "Could not open the backup:`r`n$($_.Exception.Message)" 'WinMigrate' 'OK' 'Error'); return }
    $m = $R.Backup.Manifest
    $R.Info.Text = ('From {0} ({1}), created {2}' -f $m.source.computer, $m.source.user, $m.created)
    Write-WMLog ("Loaded backup: {0} apps, {1} Windows settings, {2} browsers, {3} game save folders, {4} folders." -f @($m.apps).Count, @($m.windows).Count, @($m.browsers).Count, @($m.games).Count, @($m.folders).Count)

    foreach ($g in @($R.AppGrid, $R.WinGrid, $R.BrowserGrid, $R.GameGrid, $R.FolderGrid)) { $g.Rows.Clear() }
    foreach ($a in @($m.apps)) {
        if (-not $a) { continue }
        $hasSettings = @($a.settings | Where-Object { $_ }).Count
        $a | Add-Member -NotePropertyName DoInstall -NotePropertyValue ([bool]($a.category -ne 'Game' -and $a.category -ne 'Builtin')) -Force
        $a | Add-Member -NotePropertyName DoSettings -NotePropertyValue ([bool]($hasSettings -gt 0)) -Force
        $i = $R.AppGrid.Rows.Add()
        $r = $R.AppGrid.Rows[$i]
        $r.Cells['Install'].Value = $a.DoInstall
        $r.Cells['DoSettings'].Value = $a.DoSettings
        $r.Cells['Name'].Value = $a.name
        $r.Cells['Method'].Value = Get-WMAppMethodText ([pscustomobject]@{ WingetId = $a.wingetId; WingetSource = $a.wingetSource; ChocoId = $a.chocoId; Category = $a.category })
        $r.Cells['SettingsCount'].Value = $(if ($hasSettings) { "$hasSettings item(s)" } else { '-' })
        $r.Cells['Notes'].Value = [string]$a.notes
        if ($hasSettings -eq 0) { $r.Cells['DoSettings'].ReadOnly = $true }
        $r.Tag = $a
    }
    $defs = Get-WMWindowsSettingDefinitions
    foreach ($w in @($m.windows)) {
        if (-not $w) { continue }
        $def = $defs | Where-Object { $_.Id -eq $w.id } | Select-Object -First 1
        if (-not $def) { Write-WMLog "Unknown Windows setting in backup: $($w.id)" 'WARN'; continue }
        $item = [pscustomobject]@{ Selected = $true; Entry = $w }
        $i = $R.WinGrid.Rows.Add()
        $r = $R.WinGrid.Rows[$i]
        $r.Cells['Include'].Value = $true; $r.Cells['Name'].Value = $def.Name
        $info = ''
        if ($w.meta) { $info = (@($w.meta.PSObject.Properties | ForEach-Object { '{0}: {1}' -f $_.Name, $_.Value }) -join ', ') }
        $r.Cells['Info'].Value = $info
        $r.Tag = $item
    }
    $fillDest = {
        param($grid, $entries)
        foreach ($x in @($entries)) {
            if (-not $x) { continue }
            $x | Add-Member -NotePropertyName Selected -NotePropertyValue $true -Force
            $x | Add-Member -NotePropertyName Dest -NotePropertyValue (Resolve-WMPortablePath ([string]$x.path)) -Force
            $i = $grid.Rows.Add()
            $r = $grid.Rows[$i]
            $r.Cells['Include'].Value = $true; $r.Cells['Name'].Value = $x.name; $r.Cells['Dest'].Value = $x.Dest
            $r.Tag = $x
        }
    }
    & $fillDest $R.BrowserGrid $m.browsers
    & $fillDest $R.GameGrid $m.games
    & $fillDest $R.FolderGrid $m.folders
    $R.Start.Enabled = $true
    Set-WMStatus 'Backup loaded. Review the tabs, then press "Start restore".'
}

function Start-WMRestoreFromForm {
    $R = $Global:WMR
    if (-not $R.Backup) { return }
    $apps = @($R.AppGrid.Rows | ForEach-Object { $_.Tag } | Where-Object { $_.DoInstall -or $_.DoSettings })
    $win = @($R.WinGrid.Rows | Where-Object { $_.Tag.Selected } | ForEach-Object { $_.Tag.Entry })
    $browsers = @($R.BrowserGrid.Rows | Where-Object { $_.Tag.Selected } | ForEach-Object { $_.Tag })
    $games = @($R.GameGrid.Rows | Where-Object { $_.Tag.Selected } | ForEach-Object { $_.Tag })
    $folders = @($R.FolderGrid.Rows | Where-Object { $_.Tag.Selected } | ForEach-Object { $_.Tag })
    $nInstall = @($apps | Where-Object { $_.DoInstall }).Count
    $msg = "Ready to restore:`r`n`r`n  Install $nInstall apps`r`n  Restore settings for $(@($apps | Where-Object { $_.DoSettings }).Count) apps`r`n  $($win.Count) Windows settings, $($browsers.Count) browsers, $($games.Count) game save folders, $($folders.Count) folders`r`n`r`n" +
        "Existing files in those locations will be overwritten (browser profiles already on this PC are kept as a backup copy). Programs being restored will be closed.`r`n`r`nStart now?"
    if ((Show-WMMessage $msg 'WinMigrate' 'YesNo' 'Question') -ne 'Yes') { return }

    $R.Busy = $true
    foreach ($c in $R.LockWhileBusy) { $c.Enabled = $false }
    $R.CancelBtn.Enabled = $true
    $R.Progress.Value = 0
    try {
        $res = Invoke-WMRestore -Backup $R.Backup -Apps $apps -WindowsSettings $win -Browsers $browsers -GameSaves $games -Folders $folders `
            -UseChoco $R.UseChoco.Checked -RestartExplorer $R.RestartExplorer.Checked -OnProgress { param($p) $Global:WMR.Progress.Value = [Math]::Max(0, [Math]::Min(100, $p)) }
        $rep = $res.Report
        Set-WMStatus ('Done. Installed {0}, failed {1}.' -f $rep.Installed.Count, $rep.Failed.Count)
        $msg = "Restore finished.`r`n`r`nInstalled: $($rep.Installed.Count)`r`nNeed manual install: $($rep.Failed.Count)`r`nOther problems: $($rep.Problems.Count)`r`n`r`nA report with download links for anything that failed was saved to your Desktop. Open it now?`r`n`r`nRestart the PC when you are done so every setting applies."
        if ((Show-WMMessage $msg 'WinMigrate - restore complete' 'YesNo' 'Information') -eq 'Yes') { Start-Process $res.ReportFile }
    } catch {
        Write-WMLog "Restore failed: $($_.Exception.Message)" 'ERROR'
        [void](Show-WMMessage "Restore failed:`r`n$($_.Exception.Message)" 'WinMigrate' 'OK' 'Error')
    } finally {
        $R.Busy = $false
        foreach ($c in $R.LockWhileBusy) { $c.Enabled = $true }
        $R.CancelBtn.Enabled = $false
    }
}
