# Compact presentation only: user preferences never change selected folders or icon theme.
$script:Locale = 'en'
$script:Appearance = 'light'
$script:PreferencesPath = Join-Path $env:LOCALAPPDATA 'IconKit\ui-preferences.json'
$script:Strings = @{ en = @{}; 'zh-CN' = @{} }
@'
Subtitle|Folder icon studio|图标工作台
Folder|Folder|文件夹
Browse|Choose…|选择…
IconTheme|Icon theme|图标主题
Outline|Outline|简约线条
Mocha|Mocha outline|Mocha 线条
AddFolder|Add folder…|添加文件夹…
FoldersTitle|Folder preview|文件夹预览
FoldersHint|Choose the folders you want to update.|勾选你想更新图标的文件夹。
EmptyTargets|Choose a folder to see its preview.|选择一个文件夹开始预览。
Detail|Selection detail|选中项详情
SelectTarget|Select a folder|选择一个文件夹
Size|Preview size|预览尺寸
Edit|Edit icon|编辑图标
UseTheme|Use current theme|使用当前主题
UseCustom|Use a custom icon file|使用自定义图标文件
ChooseIcon|Choose PNG / SVG / ICO…|选择 PNG / SVG / ICO…
Clear|Clear|清除
Overwrite|Allow overwrite for this folder|允许覆盖此文件夹
Advanced|Advanced & activity log|高级设置和操作日志
Unsafe|Allow user-home paths (advanced)|允许处理用户主目录（高级）
UnsafeHint|System folders, links, drive roots and user-home paths are protected by default.|系统目录、链接、磁盘根目录和用户主目录默认受保护。
Undo|Undo|撤销
Apply|Apply|应用
Count|{0} selected|已选 {0} 项
ToDark|Switch to dark appearance|切换到深色
ToLight|Switch to light appearance|切换到浅色
ToChinese|Switch to Chinese|切换到中文
ToEnglish|Switch to English|切换到英文
Root|[Root] {0}|[根目录] {0}
Current|Current · {0}px|当前图标 · {0}px
Preview|Preview · {0}px|预览图标 · {0}px
Keep|Keep current icon|保留现有图标
KeepHint|This folder already has a custom icon. Allow overwrite to change it.|此文件夹已有自定义图标。允许覆盖后才能更改。
PreviewFailed|Preview unavailable|预览不可用
PreviewError|Preview failed: {0}|预览失败：{0}
StatusNone|Ready|可应用
StatusCustom|Custom icon|自定义图标
StatusForeign|Protected|已保护
StatusManaged|Managed|已管理
MissingFolder|Folder does not exist: {0}|目录不存在：{0}
NotFolder|Not a folder: {0}|不是目录：{0}
NoSelection|No folders selected.|没有勾选文件夹。
ApplyPrompt|Update icons for {0} checked folders? Preview alone has not changed any folder.|将更改 {0} 个已勾选文件夹的图标，预览本身不会修改文件夹。继续？
ApplyTitle|IconKit · Confirm apply|IconKit · 确认应用
Cancelled|Cancelled.|已取消。
Skipped|Skipped {0}: custom icon protected.|跳过 {0}：自定义图标受保护。
MissingIcon|Could not update {0}: icon file not found ({1}).|无法更新 {0}：图标文件不存在（{1}）。
Applied|Applied: {0} → {1}|已应用：{0} → {1}
Failed|Could not update {0}: {1}|无法更新 {0}：{1}
ApplyDone|Updated {0} folders. Details are in Advanced & activity log.|已更新 {0} 个文件夹。详情见高级设置和操作日志。
NoUndo|No changes to undo.|没有可撤销的更改。
UndoPrompt|Restore {0} folders to their appearance before the last change?|将 {0} 个文件夹恢复到上次更改前的状态？
UndoTitle|IconKit · Confirm undo|IconKit · 确认撤销
Undone|Restored {0} ({1}, {2} history entries remain).|已恢复 {0}（{1}，剩余 {2} 条历史）。
UndoFailed|Could not restore {0}: {1}|无法恢复 {0}：{1}
UndoDone|Undo finished. Open Advanced & activity log for details.|撤销已结束。详情见高级设置和操作日志。
PickTitle|Choose a PNG, safe SVG or ICO|选择 PNG、安全 SVG 或 ICO
InvalidType|Only PNG, SVG and ICO are supported.|只支持 PNG、SVG 或 ICO。
InvalidIcon|Could not verify this icon: {0}|未能验证该图标：{0}
Picked|Selected a custom icon: {0}|已选择自定义图标：{0}
Cleared|This folder is using the theme again.|该文件夹已恢复使用主题。
PickFolder|Choose a root folder|选择一个根目录
Loaded|Opened folder: {0}|已打开文件夹：{0}
PickTarget|Add a target folder|添加一个目标文件夹
Duplicate|This folder is already listed.|该文件夹已在列表中。
Added|Added folder: {0}|已添加文件夹：{0}
ThemeSet|Icon theme: {0}|图标主题：{0}
SelectRow|Show details for {0}|查看 {0} 的详情
CheckRow|Include {0}|勾选 {0}
'@ -split '\r?\n' | ForEach-Object {
    $parts = $_ -split '\|', 3
    $script:Strings.en[$parts[0]] = $parts[1]
    $script:Strings['zh-CN'][$parts[0]] = $parts[2]
}

function L([string]$Key) {
    $value = $script:Strings[$script:Locale][$Key]
    if ($args.Count) { return ($value -f $args) }
    return $value
}

function Read-UIOptions {
    $script:Locale = 'en'
    $script:Appearance = 'light'
    try {
        if (-not (Test-Path -LiteralPath $script:PreferencesPath -PathType Leaf)) { return }
        $stored = Get-Content -LiteralPath $script:PreferencesPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($stored.locale -cin @('en', 'zh-CN')) { $script:Locale = $stored.locale }
        if ($stored.appearance -cin @('light', 'dark')) { $script:Appearance = $stored.appearance }
    } catch { } # Invalid or inaccessible preference files cannot break the UI.
}

function Save-UIOptions {
    $temp = $null
    try {
        $directory = Split-Path -Parent $script:PreferencesPath
        [void][IO.Directory]::CreateDirectory($directory)
        $temp = Join-Path $directory ('ui-options-' + [Guid]::NewGuid().ToString('N') + '.tmp')
        $json = @{locale=$script:Locale; appearance=$script:Appearance} | ConvertTo-Json -Compress
        [IO.File]::WriteAllText($temp, $json, [Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($script:PreferencesPath)) {
            [IO.File]::Replace($temp, $script:PreferencesPath, [NullString]::Value)
        } else {
            [IO.File]::Move($temp, $script:PreferencesPath)
        }
    } catch {
        # A locked preference file must not prevent session-level switching.
    } finally {
        if ($temp -and [IO.File]::Exists($temp)) { try { [IO.File]::Delete($temp) } catch {} }
    }
}

function Sync-CompactAppearance {
    $dark = $script:Appearance -eq 'dark'
    $palette = if ($dark) {
        @{Page='#1F211E';Panel='#262822';Ink='#ECEEE6';Muted='#B5BAAC';Line='#494E43';TileBrush='#34392F';Selected='#394237';Focus='#A8C099';Action='#DCE6D4';ActionInk='#252B23';Warn='#F0CB86'}
    } else {
        @{Page='#F8F9F6';Panel='#FFFFFF';Ink='#22271F';Muted='#525A4F';Line='#D7DBD2';TileBrush='#F0F2EC';Selected='#EDF2E9';Focus='#576F4D';Action='#30382E';ActionInk='#FFFFFF';Warn='#8C4D13'}
    }
    foreach ($key in $palette.Keys) {
        $brush = [System.Windows.Media.BrushConverter]::new().ConvertFromString($palette[$key])
        $brush.Freeze()
        $script:Window.Resources[$key] = $brush
    }
    $glyph = if ($dark) {
        'M12,7 A5,5 0 1 0 12,17 A5,5 0 1 0 12,7 M12,1 V4 M12,20 V23 M1,12 H4 M20,12 H23 M4,4 L6,6 M18,18 L20,20 M4,20 L6,18 M18,6 L20,4'
    } else {
        'M 21,14 A 9,9 0 1 1 10,3 A 7,7 0 0 0 21,14 Z'
    }
    $script:Window.FindName('AppearanceGlyph').Data = [System.Windows.Media.Geometry]::Parse($glyph)
    Sync-CompactToggleNames
}

function Sync-CompactToggleNames {
    $labels = @{
        AppearanceToggle = $(if ($script:Appearance -eq 'dark') { L 'ToLight' } else { L 'ToDark' })
        LanguageToggle = $(if ($script:Locale -eq 'en') { L 'ToChinese' } else { L 'ToEnglish' })
    }
    foreach ($key in $labels.Keys) {
        $button = $script:Window.FindName($key)
        $button.ToolTip = $labels[$key]
        [System.Windows.Automation.AutomationProperties]::SetName($button, $labels[$key])
    }
}

function Sync-CompactLanguage {
    foreach ($key in $script:Strings[$script:Locale].Keys) {
        $script:Window.Resources[$key] = L $key
    }
    $script:Window.Language = [System.Windows.Markup.XmlLanguage]::GetLanguage($(if ($script:Locale -eq 'en') {'en-US'} else {'zh-CN'}))
    Sync-CompactToggleNames
    Refresh-TargetRows
    Update-Counts
    if ($script:Selected) { Update-Preview } else { Clear-SelectionDisplay }
}

function Clear-SelectionDisplay {
    $script:Window.FindName('SelectedTitle').Text = L 'SelectTarget'
    foreach ($id in @('SelectedPath','PreviewHint','CustomPathBox')) { $script:Window.FindName($id).Text = '' }
    foreach ($id in @('BeforeImage','AfterImage')) { $script:Window.FindName($id).Source = $null }
    $size = $script:Window.FindName('SizeBox').SelectedItem
    $script:Window.FindName('BeforeLabel').Text = L 'Current' $size
    $script:Window.FindName('AfterLabel').Text = L 'Preview' $size
    $script:Window.FindName('EditPanel').IsEnabled = $false
}
