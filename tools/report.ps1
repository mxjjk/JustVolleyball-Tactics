#requires -Version 5.1
# Called by install.ps1 -Diagnose with the same resolved paths and build checks.
# Generate fresh text only. Do not add arbitrary files or exception text to the ZIP.
if (!$Diagnose) { throw '请双击「3-导出诊断包.cmd」。' }
Add-Type -AssemblyName System.IO.Compression
function Get-ScriptVersion([string]$Path) {
    if (![IO.File]::Exists($Path)) { return 'missing' }
    try {
        if ([IO.File]::ReadAllText($Path) -cmatch '(?m)^const VERSION := "(\d+\.\d+\.\d+)"') { return $Matches[1] }
    } catch { return 'unreadable' }
    return 'unknown'
}
function Get-FileStatus([string]$Path, [string]$Expected) {
    if (![IO.File]::Exists($Path)) { return 'missing' }
    try {
        if ((Get-SetterHash $Path) -eq $Expected) { return 'match' }
        return 'different'
    } catch { return 'unreadable' }
}
$report = @(
    "VolleyTactics diagnostics UTC $([DateTime]::UtcNow.ToString('s'))Z"
    "Windows $([Environment]::OSVersion.Version) PowerShell $($PSVersionTable.PSVersion)"
    "package=$(Get-ScriptVersion "$root\src\bootstrap.gd") installed=$(Get-ScriptVersion "$mod\bootstrap.gd")"
    "exe=$([IO.File]::Exists($exe)) pck=$(Get-FileStatus "$Game\volleyball.pck" $build) manifest=$([IO.File]::Exists($marker))"
)
foreach ($name in $scripts) {
    try { $status = Get-FileStatus "$mod\$name" (Get-SetterHash "$root\src\$name") }
    catch { $status = 'source_unavailable' }
    $report += "$name=$status"
}
if ([IO.File]::Exists($cfg)) {
    try {
        $config = [IO.File]::ReadAllText($cfg, $utf8)
        $report += "autoload_sections=$([regex]::Matches($config, '(?m)^[ \t]*\[autoload\]').Count)"
        $report += "JVFixedSetter_entries=$([regex]::Matches($config, '(?m)^[ \t]*JVFixedSetter[ \t]*=').Count)"
        $expected = 'JVFixedSetter="*' + $mod.Replace('\','/') + '/bootstrap.gd"'
        $report += "entry_matches=$($config.Contains($expected))"
        $report += "localization_entry=$($config -cmatch '(?m)^[ \t]*JVLocalization[ \t]*=')"
    } catch { $report += 'override.cfg=unreadable' }
} else { $report += 'override.cfg=absent' }

# Only export known event formats even if other programs write to those filenames.
$profileDir = Join-Path $env:APPDATA 'Godot\app_userdata\volleyball'
$logs = [ordered]@{
    'setup.log' = "$root\local\setup.log"
    'fixedsetter.previous.log' = "$profileDir\fixedsetter.previous.log"
    'fixedsetter.log' = "$profileDir\fixedsetter.log"
}
$event = @(
    '(install|uninstall) stage=[a-z_]+ result=(begin|ok|absent|failed|rollback|restored) line=\d+ type=[A-Za-z0-9]+'
    'start version=[0-9.]+ godot=[0-9.]+'
    'mode fixed=(true|false) requested=(auto|S|OH1|MB1|OP) setters_only=(true|false)'
    'levels home=[0-3] away=[0-3]( side=-?1)?'
    'rear enabled=(true|false)'
    'rear stage=(plan|set|hit|end) side=-?1 lane=[23] role=(OH[12]|OP)'
    'call status=(requested|target|sent|late|wait|role|back|line|rescue|far|expired)'
    'intro skipped'
    'attributes enabled=(true|false)'
    'preview kind=(high|quick|back|adjust) lane=[234] role=(S|OH[12]|MB[12]|OP)'
    'preview kind=rear lane=[23] role=(OH[12]|OP)'
    'preview (lead|ready)_ticks=\d+'
    'jump_attempt side=-?1'
    'pin stage=(hold|rescue) side=-?1 role=OH[12]'
    'approach start side=-?1 role=(OH[12]|OP) sprint=(true|false) gap10=\d{1,3}'
    'approach fallback side=-?1 role=(OH[12]|OP) gap10=\d{1,3} locked=(true|false)'
    'spike side=-?1 role=(S|OH[12]|MB[12]|OP) level=[0-3] charge100=\d{1,3} power100=\d{1,3} momentum100=\d{1,3} speed10=\d{1,4}'
    'serve side=-?1 type=(standing|drive|float) speed10=\d{1,4}'
    'jump_set side=-?1 height100=\d{1,4}'
    'attach mode=6v6 bots=\d+ role=(S|OH[12]|MB[12]|OP|none) setter_plus=\d setter_minus=\d'
    'touch set=\d+ plus=\d+ minus=\d+ side=-?1 role=(S|OH[12]|MB[12]|OP) zone=\d count=\d+ kind=-?\d+'
    'toggle fixed=(true|false) markers=(true|false)'
    '(disabled|waiting) reason=(game_build|selector|team|brain|attributes|lineup|nonstandard_bot)'
    'error file=(bootstrap|brain|team|selector|attributes)\.gd line=-?\d+ type=\d+ category=(Parse|Compile|Invalid|null|freed|index|load|other)'
    'exit|detach|match leaving'
)
$pattern = '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ (' + ($event -join '|') + ')$'
$contents = [ordered]@{}
foreach ($item in $logs.GetEnumerator()) {
    if (![IO.File]::Exists($item.Value)) { $report += "$($item.Key)=absent"; continue }
    try {
        $info = Get-Item -LiteralPath $item.Value -Force
        if ($info.Length -gt 140KB -or ($info.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            $report += "$($item.Key)=skipped"
            continue
        }
        $lines = @([IO.File]::ReadAllLines($item.Value) -cmatch $pattern)
        $report += "$($item.Key) events=$($lines.Count)"
        if ($lines.Count) { $contents[$item.Key] = $lines -join "`r`n" }
    } catch { $report += "$($item.Key)=unreadable" }
}
$contents['report.txt'] = $report -join "`r`n"
$output = Join-Path $root ("VolleyTactics-Diagnostics-{0}.zip" -f (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
$file = [IO.File]::Open($output, [IO.FileMode]::CreateNew)
try {
    $archive = [IO.Compression.ZipArchive]::new($file, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($item in $contents.GetEnumerator()) {
            $stream = $archive.CreateEntry($item.Key).Open()
            try {
                $bytes = $utf8.GetBytes($item.Value + "`r`n")
                $stream.Write($bytes, 0, $bytes.Length)
            } finally { $stream.Dispose() }
        }
    } finally { $archive.Dispose() }
} finally { $file.Dispose() }
Write-Output "诊断包已保存到安装器文件夹：$output"
if (!$contents.Contains('fixedsetter.log')) { Write-Output '没有读取到本次运行记录。若刚刚复现了问题，请退出游戏后再导出。' }
Write-Output '未自动上传。请检查 ZIP 内容后，将诊断包、问题出现时间和复现步骤一起发给作者。'
