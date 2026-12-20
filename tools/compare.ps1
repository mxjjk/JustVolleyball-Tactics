#requires -Version 7.0
# Mirrored local 6v6 comparisons. Each process has its own game, profile and logs.
[CmdletBinding()]
param(
    [string]$Game = $env:JV_GAME_DIR,
    [string[]]$Pairs = @('01','02','03','12','13','23'),
    [int[]]$Seeds = @(137,189),
    [ValidateRange(0,2)][int]$Base = 2,
    [ValidateRange(1,8)][int]$Jobs = 4,
    [switch]$AttackLine,
    [switch]$NoBackAttacks,
    [switch]$Match
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (!$Game) { $Game = Read-Host 'Paste the Just Volleyball folder from Steam' }
if ([string]::IsNullOrWhiteSpace($Game)) { throw 'Specify -Game or set JV_GAME_DIR.' }
$Game = (Resolve-Path -LiteralPath $Game.Trim().Trim('"')).Path
if (Get-Process volleyball -ErrorAction SilentlyContinue) {throw 'Close Just Volleyball first.'}
if (!$Seeds.Count -or !$Pairs.Count) { throw 'Specify at least one seed and pair.' }
$unique = @{}
foreach ($pair in $Pairs) {
    if ($pair -cnotmatch '^[0-3]{2}$') { throw 'Each pair must contain two levels in 0..3.' }
    $key = ($pair.ToCharArray() | Sort-Object) -join ''
    if ($unique.ContainsKey($key)) { throw "Duplicate matchup $pair. Both sides run automatically." }
    $unique[$key] = $true
}
if (@($Seeds | Sort-Object -Unique).Count -ne $Seeds.Count) { throw 'Duplicate seeds.' }
if ((Get-FileHash -LiteralPath "$Game\volleyball.pck").Hash -ne '5427B9905694AEBA0B0130C7756696FF00553082B1804AAC4C4EC790806DE27D') {throw 'Unverified game build'}
$run = [IO.Directory]::CreateDirectory("$root\local\compare-$([DateTime]::Now.Ticks)").FullName
Write-Host "Reports $run"
foreach ($name in 'team','brain','selector','bootstrap','attributes') { [IO.File]::Copy("$root\src\$name.gd","$run\$name.gd") }
[IO.File]::Copy("$root\tests\simulation.gd","$run\probe.gd")
$cases = foreach ($seed in $Seeds) {
    foreach ($pair in $Pairs) {
        $orders = @($pair)
        if ($pair[0] -ne $pair[1]) { $orders += $pair[1].ToString()+$pair[0] }
        foreach ($levels in $orders) {
            [pscustomobject]@{Seed=$seed; Home=$levels[0]; Away=$levels[1]}
        }
    }
}
$results = $cases | ForEach-Object -Parallel {
    $ErrorActionPreference = 'Stop'
    $case = $_
    $dir = [IO.Directory]::CreateDirectory("$using:run\$($case.Seed)-$($case.Home)$($case.Away)").FullName
    $src = ($using:run).Replace('\','/')
    $files = @('volleyball.exe','volleyball.pck','steam_api64.dll')
    $copied = @()
    try {
        foreach ($name in $files) {
            [IO.File]::Copy("$using:Game\$name","$dir\$name")
            $copied += $name
        }
        [IO.File]::WriteAllText("$dir\override.cfg","[application]`nconfig/name=`"JVSetterLab`"`nconfig/use_custom_user_dir=false`n[autoload]`nJVFixedSetter=`"*$src/bootstrap.gd`"`nLab=`"*$src/probe.gd`"`n")
        $info = [Diagnostics.ProcessStartInfo]::new("$dir\volleyball.exe")
        $info.WorkingDirectory = $dir
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        foreach ($key in 'APPDATA','LOCALAPPDATA','USERPROFILE') {
            $info.Environment[$key] = [IO.Directory]::CreateDirectory("$dir\$key").FullName
        }
        $info.Arguments = "--headless --disable-render-loop --single-threaded-scene --render-thread safe --fixed-fps 10 --quit-after 14000 --log-file run.log --audio-driver Dummy -- --jv-fixed-setter --test-scrimmage --home=$($case.Home) --away=$($case.Away) --base=$using:Base --test-seed=$($case.Seed)"
        if (!$using:Match) { $info.Arguments += ' --test-ten' }
        if ($using:AttackLine) { $info.Arguments += ' --test-attack-line' }
        if ($using:NoBackAttacks) { $info.Arguments += ' --test-no-back' }
        $process = [Diagnostics.Process]::Start($info)
        $process.WaitForExit()
        $lines = [IO.File]::ReadAllLines("$dir\report.txt")
        if ($process.ExitCode -or $lines[-1] -ne 'TEST OK scrimmage' -or
            (Select-String -LiteralPath "$dir\run.log" -Pattern 'SCRIPT ERROR|Failed to load script')) {
            throw "Match failed in $dir. $($lines[-1])"
        }
        $json = ($lines -cmatch '^METRICS ')[0].Substring(8)
        Write-Host $json
        $json
    } finally {
        foreach ($name in $copied) { [IO.File]::Delete("$dir\$name") }
    }
} -ThrottleLimit $Jobs
if ($results.Count -ne $cases.Count) { throw 'Incomplete comparisons. Check individual reports.' }
$results | Set-Content -LiteralPath "$run\results.jsonl"
