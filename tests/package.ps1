#requires -Version 7.0
# Build, extract, and exercise the two actual Windows launchers in a private game copy.
[CmdletBinding()]
param(
    [string]$Game = $env:JV_GAME_DIR,
    [switch]$WithChinese
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$root = Split-Path -Parent $PSScriptRoot
if (!$Game) { $Game = Read-Host 'Paste the Just Volleyball folder from Steam' }
if ([string]::IsNullOrWhiteSpace($Game)) { throw 'Specify -Game or set JV_GAME_DIR.' }
$Game = (Resolve-Path -LiteralPath $Game.Trim().Trim('"')).Path
if (Get-Process volleyball -ErrorAction SilentlyContinue) { throw 'Close Just Volleyball first.' }
$zip = & "$root/tools/package.ps1"
$lab = [IO.Directory]::CreateDirectory("$root\local\package-$([DateTime]::Now.Ticks)\排球 & Steam [1]").FullName
Write-Output "ZIP $zip"
Write-Output "Lab $lab"
[IO.Compression.ZipFile]::ExtractToDirectory($zip, $lab)
$setup = (Get-ChildItem -LiteralPath $lab -Directory -Filter 'VolleyTactics-Setup-v*').FullName
if (!$setup -or (Get-FileHash -LiteralPath "$setup\LICENSE").Hash -ne (Get-FileHash -LiteralPath "$root\LICENSE").Hash) {
    throw 'Missing installer folder or mismatched license.'
}
$cfg = "$lab\override.cfg"
$mod = "$lab\FixedSetter"
$marker = "$mod\installed.json"
$dir = $lab.Replace('\','/')
$entry = "JVFixedSetter=`"*$dir/FixedSetter/bootstrap.gd`""

function Assert-Package([bool]$Pass, [string]$Label) {
    if (!$Pass) { throw "FAIL $Label" }
    Write-Output "PASS $Label"
}
function Invoke-Button([switch]$Uninstall, [switch]$Fail) {
    $button = if ($Uninstall) { '2-卸载.cmd' } else { '1-安装或更新.cmd' }
    $log = '' | & "$setup\$button" 2>&1
    $rc = $LASTEXITCODE
    $log | Add-Content -LiteralPath "$lab\buttons.log"
    if (($rc -ne 0) -ne [bool]$Fail) { throw "$button ($rc) $log" }
}
function Test-Config([string]$Expected) {
    # Read bytes (including any UTF-8 BOM) without newline or Unicode normalization.
    return [Convert]::ToBase64String([IO.File]::ReadAllBytes($cfg)) -ceq
        [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Expected))
}
function Invoke-MenuProbe {
    $orig = @($env:APPDATA,$env:LOCALAPPDATA,$env:USERPROFILE)
    Push-Location -LiteralPath $lab
    try {
        $env:APPDATA = [IO.Directory]::CreateDirectory("$lab\roaming").FullName
        $env:LOCALAPPDATA = [IO.Directory]::CreateDirectory("$lab\local").FullName
        $env:USERPROFILE = [IO.Directory]::CreateDirectory("$lab\user").FullName
        & .\volleyball.exe --headless --single-threaded-scene --render-thread safe --disable-render-loop `
            --fixed-fps 15 --quit-after 660 --log-file run.log --audio-driver Dummy `
            -- --test-menu --setter-rot=3 --test-seed=137 2>&1 | Out-Null
        $rc = $LASTEXITCODE
        $log = [IO.File]::ReadAllText("$lab\run.log")
        Assert-Package ($rc -eq 0 -and $log -notmatch 'SCRIPT ERROR|Failed to load script' -and
            $log.Contains('OtherMod loaded') -and [IO.File]::ReadAllText("$lab\report.txt").Contains('TEST OK menu')) 'game loads installed mod + other autoload, F6, roles and 6v6'
        if ($WithChinese) { Assert-Package ($log.Contains('JV localization: zh_CN')) 'Simplified Chinese loaded' }
        # Force a parse error in this copy only. Do not include raw error text in diagnostics.
        $selector = [IO.File]::ReadAllBytes("$mod\selector.gd")
        $original = [IO.File]::ReadAllBytes($cfg)
        try {
            [IO.File]::WriteAllText($cfg, "$base`n[autoload]`n$entry`n")
            [IO.File]::WriteAllText("$mod\selector.gd", "extends CanvasLayer`nfunc _ready():`n    var broken = PrivateTestValue`n")
            & .\volleyball.exe --headless --disable-render-loop --fixed-fps 15 --quit-after 4 `
                --log-file injected.log --audio-driver Dummy 2>&1 | Out-Null
        } finally {
            [IO.File]::WriteAllBytes("$mod\selector.gd", $selector)
            [IO.File]::WriteAllBytes($cfg, $original)
        }
        $logs = "$env:APPDATA\Godot\app_userdata\volleyball"
        [IO.File]::AppendAllText("$logs\fixedsetter.log", "PrivateTestValue $lab`n")
        foreach ($event in 'call status=target','call status=sent','call status=far','match leaving','call status=PrivateTestValue',
            'pin stage=hold side=1 role=OH1','pin stage=rescue side=-1 role=OH2','pin stage=hold side=1 role=PrivateTestValue',
            'approach start side=1 role=OP sprint=true gap10=59','approach fallback side=-1 role=OH2 gap10=48 locked=false',
            'spike side=1 role=OP level=3 charge100=82 power100=108 momentum100=62 speed10=360',
            'spike side=1 role=OH1 level=3 charge100=PrivateTestValue','approach start side=1 role=PrivateTestValue',
            'intro skipped','preview kind=quick lane=3 role=MB2','preview lead_ticks=25','preview ready_ticks=47','preview kind=PrivateTestValue',
            'preview ready_ticks=PrivateTestValue','jump_attempt side=-1','jump_attempt side=PrivateTestValue',
            'rear stage=set side=1 lane=2 role=OP','rear stage=hit side=-1 lane=3 role=OH2','preview kind=rear lane=3 role=OH1',
            'serve side=1 type=drive speed10=304','serve side=-1 type=float speed10=287','jump_set side=-1 height100=121',
            'serve side=1 type=PrivateTestValue speed10=300','rear stage=plan side=1 lane=4 role=OH2','call status=line') {
            [IO.File]::AppendAllText("$logs\fixedsetter.log", "2026-12-19T00:00:00Z $event`n")
        }
        '' | & "$setup\3-导出诊断包.cmd" 2>&1 | Add-Content -LiteralPath "$lab\buttons.log"
        if ($LASTEXITCODE) { throw 'Diagnostic export failed' }
        $report = (Get-ChildItem -LiteralPath $setup -Filter 'VolleyTactics-Diagnostics-*.zip').FullName
        [IO.Compression.ZipFile]::ExtractToDirectory($report, "$lab\report")
        $items = Get-ChildItem -LiteralPath "$lab\report" -File
        $all = ($items | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
        Assert-Package ($items.Count -eq 4 -and $all -notmatch 'PrivateTestValue|:[\\/]|OtherMod|JVLocalization|\[autoload\]') 'diagnostics exclude paths, config and free text'
        Assert-Package ($all -match 'stage=config result=failed' -and $all -match 'entry_matches=True' -and
            $all -match 'attach mode=6v6' -and $all -match 'touch set=') 'setup failures, configuration check and previous 6v6 session'
        Assert-Package ($all -match 'levels home=1 away=3' -and $all -match 'levels home=0 away=0 side=1') 'confirmed difficulty and actual team in diagnostics'
        Assert-Package ($all -match 'pin stage=hold side=1 role=OH1' -and
            $all -match 'pin stage=rescue side=-1 role=OH2') 'human outside cover diagnostics'
        Assert-Package ($all -match 'approach start side=1 role=OP sprint=true gap10=59' -and
            $all -match 'approach fallback side=-1 role=OH2 gap10=48 locked=false' -and
            $all -match 'spike side=1 role=OP level=3 charge100=82 power100=108 momentum100=62 speed10=360') 'approach and spike diagnostics'
        Assert-Package ($all -match 'attributes enabled=true') 'role attributes in diagnostics'
        Assert-Package ($all -match 'rear enabled=true' -and $all -match 'rear stage=set side=1 lane=2 role=OP' -and
            $all -match 'rear stage=hit side=-1 lane=3 role=OH2' -and $all -match 'preview kind=rear lane=3 role=OH1' -and
            $all -match 'call status=line' -and $all -notmatch 'rear stage=plan side=1 lane=4') 'only supported back attacks in diagnostics'
        Assert-Package ($all -match 'serve side=1 type=drive speed10=304' -and $all -match 'serve side=-1 type=float speed10=287' -and
            $all -match 'jump_set side=-1 height100=121') 'drive, jump float and jump set diagnostics'
        Assert-Package ($all -match 'intro skipped' -and $all -match 'preview kind=quick lane=3 role=MB2' -and
            $all -match 'preview lead_ticks=25' -and $all -match 'preview ready_ticks=47' -and $all -match 'jump_attempt side=-1') 'tactical preview and intro diagnostics'
        Assert-Package ($all -match 'call status=target' -and $all -match 'call status=sent' -and
            $all -match 'call status=far' -and $all -match 'match leaving') 'call feedback and exit in diagnostics'
        Assert-Package ($all -match 'error file=selector.gd line=3 type=\d+ category=Parse' -and
            $all -match 'disabled reason=selector') 'injected error attributed to the mod script, line and category'
    } finally {
        $env:APPDATA,$env:LOCALAPPDATA,$env:USERPROFILE = $orig
        Pop-Location
    }
}

$copies = @()
try {
    Invoke-Button -Fail
    Assert-Package (!(Test-Path -LiteralPath $mod) -and ![IO.File]::Exists($cfg)) 'wrong directory'
    $files = @('volleyball.exe','steam_api64.dll','volleyball.pck')
    $locale = ''
    if ($WithChinese) {
        $files += Get-ChildItem -LiteralPath "$Game\zh-localization" -File | ForEach-Object { "zh-localization\$($_.Name)" }
        [IO.Directory]::CreateDirectory("$lab\zh-localization") | Out-Null
        $locale = "JVLocalization=`"*$dir/zh-localization/localize.gd`"`n"
    }
    foreach ($file in $files) {
        [IO.File]::Copy("$Game\$file", "$lab\$file")
        $copies += "$lab\$file"
    }
    if ($WithChinese) { [IO.File]::WriteAllText("$lab\zh-localization\language.txt", 'zh_CN') }
    Invoke-Button
    Assert-Package (Test-Config "[autoload]`n$entry`n") 'clean install, correct local path'
    # Reproduce the four-script manifest used through v0.9.0. A same-name
    # foreign file must block the upgrade before any managed script is written.
    $old = [IO.File]::ReadAllText($marker) | ConvertFrom-Json
    $old.version = '0.9.0'
    $old.hashes.PSObject.Properties.Remove('attributes.gd')
    [IO.File]::WriteAllText($marker, ($old | ConvertTo-Json -Depth 4))
    [IO.File]::WriteAllText("$mod\attributes.gd", 'foreign')
    Invoke-Button -Fail
    Assert-Package ([IO.File]::ReadAllText("$mod\attributes.gd") -eq 'foreign') 'protect unowned attributes.gd'
    [IO.File]::Delete("$mod\attributes.gd")
    Invoke-Button
    $upgraded = [IO.File]::ReadAllText($marker) | ConvertFrom-Json
    Assert-Package ($upgraded.hashes.'attributes.gd' -eq (Get-FileHash -LiteralPath "$mod\attributes.gd").Hash -and
        (Test-Config "[autoload]`n$entry`n")) 'upgrade from four managed scripts without another autoload'
    Invoke-Button -Uninstall
    Invoke-Button -Uninstall
    Assert-Package (![IO.File]::Exists($cfg) -and ![IO.Directory]::Exists($mod)) 'clean uninstall twice'

    $prefix = "`u{FEFF}; 保留注释`r`n[autoload]`r`nJVLocalization=`"*zh.gd`"`r`nOther=`"*other.gd`"`r`n"
    $tail = "[display]`r`nwindow/size/mode=2"
    [IO.File]::WriteAllText($cfg, $prefix + $tail)
    Invoke-Button
    Invoke-Button
    Assert-Package (Test-Config "$prefix$entry`r`n$tail") 'reinstall keeps one entry, BOM, CRLF, comments and sections'
    $changed = $prefix.Replace('zh.gd', 'zh-tw.gd')
    [IO.File]::WriteAllText($cfg, "$changed$entry`r`n$tail")
    Invoke-Button -Uninstall
    Assert-Package (Test-Config ($changed + $tail)) 'uninstall preserves a later language change'

    $base = "[threading]`nworker_pool/max_threads=1`n[application]`nconfig/name=`"volleyball`"`nconfig/use_custom_user_dir=false"
    [IO.File]::WriteAllText($cfg, $base)
    Invoke-Button
    Invoke-Button -Uninstall
    Assert-Package (Test-Config $base) 'no autoload section, no final newline'
    foreach ($bad in @("[autoload]`nJVFixedSetter=`"*foreign.gd`"`n", "[autoload]`n[autoload]`n")) {
        [IO.File]::WriteAllText($cfg, $bad)
        Invoke-Button -Fail
        Assert-Package ((Test-Config $bad) -and ![IO.Directory]::Exists($mod)) 'conflicting config untouched'
    }
    [IO.File]::WriteAllText($cfg, $base)
    [IO.File]::SetAttributes($cfg, 'ReadOnly')
    try { Invoke-Button -Fail } finally { [IO.File]::SetAttributes($cfg, 'Normal') }
    Assert-Package ((Test-Config $base) -and ![IO.Directory]::Exists($mod)) 'read-only config rolls back copied scripts'

    # No rewrite of the generated config by the game harness. Load the probe as a later mod.
    [IO.File]::WriteAllText("$lab\other.gd", "extends Node`nfunc _ready():`n    print(`"OtherMod loaded`")`n")
    [IO.File]::Copy("$root\tests\probe.gd", "$lab\probe.gd")
    $before = "$base`n[autoload]`n${locale}OtherMod=`"*$dir/other.gd`""
    [IO.File]::WriteAllText($cfg, $before)
    Invoke-Button
    $backup = (Get-ChildItem -LiteralPath "$setup\local\backups" -Directory | Sort-Object Name | Select-Object -Last 1).FullName
    Assert-Package ([IO.File]::ReadAllText("$backup\override.cfg").Equals($before)) 'backup before writing'
    $later = "Lab=`"*$dir/probe.gd`"`n"
    [IO.File]::AppendAllText($cfg, $later)
    [IO.File]::AppendAllText("$mod\team.gd", "`n# local edit")
    Invoke-Button -Fail
    Invoke-Button -Uninstall -Fail
    Assert-Package ([IO.File]::ReadAllText("$mod\team.gd").EndsWith('# local edit') -and
        (Test-Config "$before`n$entry`n$later")) 'protect local edits on install and uninstall'
    [IO.File]::Copy("$setup\src\team.gd", "$mod\team.gd", $true)
    $state = [IO.File]::ReadAllText($marker) | ConvertFrom-Json
    foreach ($file in Get-ChildItem -LiteralPath "$root\src" -Filter '*.gd' -File) {
        $hash = (Get-FileHash -LiteralPath $file.FullName).Hash
        Assert-Package ($state.hashes.($file.Name) -eq $hash -and
            (Get-FileHash -LiteralPath "$mod\$($file.Name)").Hash -eq $hash) "installed $($file.Name)"
    }
    Invoke-MenuProbe
    [IO.File]::WriteAllText("$mod\other.txt", 'keep')
    [IO.File]::WriteAllText("$lab\volleyball.pck", 'simulated game update')
    Invoke-Button -Fail
    Assert-Package ([IO.File]::Exists($marker) -and (Test-Config "$before`n$entry`n$later")) 'reject incompatible game'
    Invoke-Button -Uninstall
    Assert-Package ((Test-Config "$before`n$later") -and ![IO.File]::Exists($marker) -and
        [IO.File]::ReadAllText("$mod\other.txt") -eq 'keep') 'uninstall after game update keeps later mods and files'
    Write-Output 'TEST OK package'
} finally {
    # Keep reports, but not additional game binaries or localization copies.
    foreach ($path in $copies) { [IO.File]::Delete($path) }
}
