param(
    [int]$Frames = 660,
    [switch]$WithChinese,
    [string]$Game = $env:JV_GAME_DIR,
    [switch]$DefaultLaunch,
    [switch]$MenuLaunch,
    [switch]$ReturnMenu,
    [switch]$Scrimmage,
    [switch]$SingleSet,
    [switch]$DecisionBench,
    [switch]$CallForSet,
    [switch]$QuickSet,
    [switch]$Attributes,
    [ValidateRange(2,3)][int]$BackLane,
    [switch]$Mirror,
    [ValidateSet('OH1','MB1','OP','S')][string]$PlayerRole,
    [ValidateSet('front','back','save','switch','late','opnear','opfar','opassist','left','block','repeat','rebound','dig','tip35','tip36','relief','low','cross','short','wing','freewing','bailout','call','safe')][string]$ReplayCase,
    [ValidateRange(0,5)][int]$Rotation = 3,
    [int]$TestSeed = 137,
    [ValidateRange(15,120)][int]$FixedFps = 15,
    [switch]$Installed
)
$ErrorActionPreference='Stop'
if ($Mirror -and (!$BackLane -or $CallForSet)) {throw 'Mirror requires a CPU BackLane scenario.'}
if ($BackLane) {
    if ($PlayerRole -or $QuickSet) {throw 'BackLane selects its own position and rotation.'}
    $PlayerRole = if (!$CallForSet) { 'MB1' } elseif ($BackLane -eq 2) { 'OP' } else { 'OH1' }
    $Rotation = 3
}
if ($QuickSet) {
    if ($CallForSet -or $PlayerRole) { throw 'QuickSet uses its own back-row player.' }
    $PlayerRole = 'OH1'
    $Rotation = 3
}
$modes = @($DefaultLaunch, $MenuLaunch, $ReturnMenu, $Scrimmage, $DecisionBench, $Attributes, [bool]$ReplayCase, [bool]$PlayerRole)
if (@($modes | Where-Object { $_ }).Count -gt 1) { throw 'Select only one startup scenario.' }
if ($SingleSet -and !$Scrimmage) { throw 'SingleSet requires Scrimmage.' }
if ($CallForSet -and !$PlayerRole) { throw 'CallForSet requires PlayerRole.' }
if ($Scrimmage -and !$PSBoundParameters.ContainsKey('Frames')) { $Frames = 1400 * $FixedFps }
# Three starts, two menu transitions and the final scene stability check.
if ($ReturnMenu -and !$PSBoundParameters.ContainsKey('Frames')) { $Frames = 90 * $FixedFps }
$root = Split-Path $PSScriptRoot -Parent
if (!$Game) { $Game = Read-Host 'Paste the Just Volleyball folder from Steam' }
if ([string]::IsNullOrWhiteSpace($Game)) { throw 'Specify -Game or set JV_GAME_DIR.' }
$Game = (Resolve-Path -LiteralPath $Game.Trim().Trim('"')).Path
$lab = Join-Path $root 'lab'
if (Get-Process volleyball -ErrorAction SilentlyContinue) { throw 'Close Just Volleyball before testing.' }
if ((Get-FileHash "$Game\volleyball.pck").Hash -ne '5427B9905694AEBA0B0130C7756696FF00553082B1804AAC4C4EC790806DE27D') {throw 'Unverified game build'}
New-Item -ItemType Directory -Path $lab,"$lab\userdata","$lab\local","$lab\user" -Force | Out-Null
Copy-Item -LiteralPath "$Game\volleyball.exe","$Game\volleyball.pck","$Game\steam_api64.dll","$root\tests\probe.gd","$root\src\brain.gd","$root\src\bootstrap.gd","$root\src\selector.gd","$root\src\team.gd","$root\src\attributes.gd" -Destination $lab -Force
if ($PlayerRole) { Copy-Item -LiteralPath "$root\tests\roles.gd" -Destination "$lab\probe.gd" -Force }
if ($Attributes) { Copy-Item -LiteralPath "$root\tests\attributes.gd" -Destination "$lab\probe.gd" -Force }
if ($ReturnMenu) { Copy-Item -LiteralPath "$root\tests\return.gd" -Destination "$lab\probe.gd" -Force }
if ($ReplayCase) {
    $probe = if ($ReplayCase -in @('low','cross','short','wing','freewing','bailout','call','safe')) { 'jump.gd' }
        elseif ($ReplayCase -in @('block','repeat','rebound','dig','tip35','tip36','relief')) { 'defense.gd' }
        else { 'cases.gd' }
    Copy-Item -LiteralPath "$root\tests\$probe" -Destination "$lab\probe.gd" -Force
}
if ($Scrimmage -or $DecisionBench) {Copy-Item -LiteralPath "$root\tests\simulation.gd" -Destination "$lab\probe.gd" -Force}
$locale = ''
if ($WithChinese) {
    $zh = Join-Path $Game 'zh-localization\localize.gd'
    if (!(Test-Path $zh)) {throw 'Chinese localization is not installed'}
    $locale = 'JVLocalization="*' + $zh.Replace('\','/') + '"' + "`n"
}
$dir=$lab.Replace('\','/')
$source=$dir
if ($Installed) {
    $source=(Join-Path $Game 'FixedSetter').Replace('\','/')
    foreach ($name in @('bootstrap.gd','brain.gd','selector.gd','team.gd','attributes.gd')) {
        if ((Get-FileHash -LiteralPath "$source/$name").Hash -ne (Get-FileHash -LiteralPath "$root/src/$name").Hash) {
            throw "Installed $name and the working copy differ."
        }
    }
}
# Keep the dummy renderer's mesh allocations serial when loading the portraits.
# This setting is confined to the lab, never written by the installer.
$workers = if ($MenuLaunch -or $ReturnMenu) { "[threading]`nworker_pool/max_threads=1`n" } else { '' }
[IO.File]::WriteAllText("$lab\override.cfg",($workers+"[application]`nconfig/name=`"JVSetterLab`"`nconfig/use_custom_user_dir=false`n[autoload]`n"+$locale+"JVFixedSetter=`"*"+$source+"/bootstrap.gd`"`nLab=`"*"+$dir+"/probe.gd`"`n"))
$orig=@($env:APPDATA,$env:LOCALAPPDATA,$env:USERPROFILE)
Push-Location $lab
try {
    $env:APPDATA="$lab\userdata"
    $env:LOCALAPPDATA="$lab\local"
    $env:USERPROFILE="$lab\user"
    Set-Content report.txt 'starting'
    # Check the observed mode separately so a dropped launch argument cannot pass.
    $launchArgs = @()
    $expected = 'default'
    if ($Scrimmage -or $DecisionBench) {
        $expected = if ($Scrimmage) { 'scrimmage' } else { 'decisions' }
        $launchArgs = @('--', '--jv-fixed-setter', "--test-$expected")
        if ($SingleSet) { $launchArgs += '--test-ten' }
    } elseif ($Attributes) {
        $expected = 'attributes'
        $launchArgs = @('--', '--jv-fixed-setter', '--test-attributes')
    } elseif ($PlayerRole) {
        $expected = 'roles'
        $launchArgs = @('--', '--jv-fixed-setter', "--test-role=$($PlayerRole.ToUpperInvariant())")
        if ($CallForSet) { $launchArgs += '--test-call' }
        if ($QuickSet) { $launchArgs += '--test-quick' }
        if ($BackLane) { $launchArgs += "--back-lane=$BackLane" }
        if ($Mirror) { $launchArgs += '--test-mirror' }
    } elseif ($ReplayCase) {
        $expected = $ReplayCase.ToLowerInvariant()
        $launchArgs = @('--', '--jv-fixed-setter', "--case-$expected")
    } elseif ($ReturnMenu) {
        $launchArgs = @('--', '--jv-fixed-setter', '--test-return')
        $expected = 'return'
    } elseif ($MenuLaunch) {
        $launchArgs = @('--', '--test-menu')
        $expected = 'menu'
    } elseif (!$DefaultLaunch) {
        $launchArgs = @('--', '--jv-fixed-setter')
        $expected = 'fixed-setter'
    }
    if (!$DefaultLaunch -and !$Scrimmage -and !$DecisionBench -and (!$ReplayCase -or $ReplayCase -in @('switch','late','opassist','left'))) { $launchArgs += "--setter-rot=$Rotation" }
    if (!$DefaultLaunch) { $launchArgs += "--test-seed=$TestSeed" }
    $runtime = [Diagnostics.Stopwatch]::StartNew()
    # The menu loads court previews and player portraits. Keep UI layout and
    # input processing, but skip drawing those previews on the dummy renderer.
    $menuArgs = @()
    if ($MenuLaunch -or $ReturnMenu) { $menuArgs = @('--single-threaded-scene','--render-thread','safe','--disable-render-loop') }
    & .\volleyball.exe --headless @menuArgs --fixed-fps $FixedFps --quit-after $Frames --log-file run.log --audio-driver Dummy @launchArgs 2>&1 | Out-Null
    $rc = $LASTEXITCODE
    $runtime.Stop()
    Get-Content report.txt
    Write-Output ("Process wall time {0:N2} seconds" -f $runtime.Elapsed.TotalSeconds)
    Get-Content run.log | Select-String "SCRIPT ERROR|Failed to load script|\.gd:|FixedSetter" | Select-Object -First 10 | ForEach-Object Line
    if ($WithChinese -and !(Select-String -Path run.log -Pattern 'JV localization: zh_CN')) { throw 'Simplified Chinese failed to load' }
    if ($rc -ne 0) {throw "The game returned exit code $rc for $expected. See $lab\run.log"}
    if (Select-String -Path run.log -Pattern 'SCRIPT ERROR|Failed to load script') {throw "Script error in $expected. See $lab\run.log"}
    if (!(Select-String -Path report.txt -Pattern "^TEST OK ${expected}$")) {throw "Incomplete $expected scenario. See $lab\report.txt"}
} finally {
    $env:APPDATA,$env:LOCALAPPDATA,$env:USERPROFILE=$orig
    Pop-Location
}
