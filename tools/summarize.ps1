#requires -Version 7.0
# Combine completed compare.ps1 runs. Keep different game settings separate.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string[]]$Run,
    [switch]$ByOpponent
)
$ErrorActionPreference = 'Stop'
$stats = @{}
$seen = @{}
foreach ($dir in $Run) {
    $script = Get-Content -Raw -LiteralPath (Join-Path $dir 'bootstrap.gd')
    $version = [regex]::Match($script, 'const VERSION := "([0-9.]+)"').Groups[1].Value
    foreach ($line in Get-Content -LiteralPath (Join-Path $dir 'results.jsonl')) {
        $row = ConvertFrom-Json -InputObject $line
        $levels = @($row.home, $row.away)
        $format = if ($row.points.Count -eq 1) { '10' } else { '7x3' }
        $rules = "$($row.attack_line)-$($row.back_attacks)"
        $id = "$version-$($row.base)-$rules-$format-$($row.seed)-$($row.home)$($row.away)"
        if ($seen.ContainsKey($id)) { throw "Duplicate game $id" }
        $seen[$id] = $true
        $file = Join-Path $dir "$($row.seed)-$($row.home)$($row.away)/report.txt"
        $log = [IO.File]::ReadAllLines((Resolve-Path -LiteralPath $file).Path)
        if ($log[-1] -ne 'TEST OK scrimmage' -or $log -cnotcontains "METRICS $line") { throw "Incomplete or mismatched report $file" }
        $ready = ConvertFrom-Json -InputObject ($log -cmatch '^\["ready",')[0]
        $hz = $ready[2]
        if ($ready[0] -ne 'ready' -or $ready[5] -ne 12 -or $hz -le 0) { throw "Invalid roster or tick rate in $file" }
        # Observe real launches and third contacts, including failed runs.
        # Ball strike_seq changes on a hit. Match that hit to the same jumper
        # within one second, never to another attacker or a later rally.
        $motion = foreach ($i in 0,1) {
            @{Attempts=0; Takeoffs=0; Hits=0; Sprints=0; SprintHits=0; LineFaults=0;
              Speed=0.0; Measured=0; SprintSpeed=0.0; StepSpeed=0.0}
        }
        $runs = @{}
        $jumps = @{}
        foreach ($event in $log) {
            if ($event.StartsWith('["score",')) { $runs.Clear(); $jumps.Clear(); continue }
            if ($event -cnotmatch '^(RUN|LEAP|SHOT) (\[.*\])$') { continue }
            $tag = $Matches[1]
            $e = ConvertFrom-Json -InputObject $Matches[2]
            $m = $motion[$e[1]]
            $id = "$($e[1])-$($e[2])"
            if ($tag -eq 'RUN') {
                if ($levels[$e[1]] -ne 3) { throw "Run outside Master in $file" }
                $runs[$id] = $e
                $m.Attempts++
            } elseif ($tag -eq 'LEAP') {
                $jumps.Remove($id)
                if (!$runs.ContainsKey($id) -or $runs[$id][3] -ne $e[3]) { continue }
                if (!$runs[$id][6] -and $e[7]) { $m.LineFaults++ }
                $m.Takeoffs++
                if ($e[8]) { $m.Sprints++ }
                $jumps[$id] = $e
                $runs.Remove($id)
            } else {
                $m.Measured++
                $m.Speed += $e[5]
                if (!$jumps.ContainsKey($id) -or $e[0]-$jumps[$id][0] -gt $hz) { continue }
                $m.Hits++
                if ($jumps[$id][8]) { $m.SprintHits++; $m.SprintSpeed += $e[5] }
                else { $m.StepSpeed += $e[5] }
                $jumps.Remove($id)
            }
        }
        for ($i = 0; $i -lt 2; $i++) {
            $opponent = if ($ByOpponent) { $levels[1-$i] } else { '*' }
            $key = "$version-$($row.base)-$rules-$format-$($levels[$i])-$opponent"
            if (!$stats.ContainsKey($key)) {
                $stats[$key] = [ordered]@{
                    Version=$version; Base=$row.base; Format=$format; Level=$levels[$i]; Opponent=$opponent
                    AttackLine=$row.attack_line; BackAttacks=$row.back_attacks
                    Won=0; Lost=0; For=0; Against=0; PointsPct=0
                    DecisionsPerSecond=0; ReturnPct=0; Returns=0; Faced=0; Shots=0
                    Cycles=0; PlayerSeconds=0.0
                    Sets=0; MiddleSpikes=0; RightSpikes=0; FastSets=0; FastSpikes=0; FastSeconds=0.0
                    Attempts=0; Takeoffs=0; Hits=0; Sprints=0; SprintHits=0; LineFaults=0
                    Speed=0.0; Measured=0; SprintSpeed=0.0; StepSpeed=0.0
                }
            }
            $s = $stats[$key]
            foreach ($field in $motion[$i].Keys) { $s[$field] += $motion[$i][$field] }
            foreach ($set in $row.points) {
                if ($set[$i] -gt $set[1-$i]) { $s.Won++ } else { $s.Lost++ }
                $s.For += $set[$i]
                $s.Against += $set[1-$i]
            }
            $s.Cycles += $row.teams[$i].cycles
            $s.PlayerSeconds += 6 * $row.live_ticks / $hz
            $s.Shots += $row.teams[$i].shots
            $s.Faced += $row.teams[1-$i].shots
            $s.Returns += $row.teams[$i].returns
            $team = $row.teams[$i]
            $s.Sets += $team.sets
            $s.MiddleSpikes += $team.middle
            $s.RightSpikes += $team.right
            $s.FastSets += $team.fast_sets
            $s.FastSpikes += $team.fast_hits
            $s.FastSeconds += $team.fast_ticks / $hz
        }
    }
}
foreach ($key in ($stats.Keys | Sort-Object)) {
    $s = $stats[$key]
    $s.PointsPct = [math]::Round(100 * $s.For / ($s.For + $s.Against), 1)
    $s.DecisionsPerSecond = [math]::Round($s.Cycles / $s.PlayerSeconds, 2)
    $s.ReturnPct = if ($s.Faced) { [math]::Round(100 * $s.Returns / $s.Faced, 1) }
    $s.Speed = if ($s.Measured) { [math]::Round($s.Speed / $s.Measured, 2) }
    $s.SprintSpeed = if ($s.SprintHits) { [math]::Round($s.SprintSpeed / $s.SprintHits, 2) }
    $s.StepSpeed = if ($s.Hits -gt $s.SprintHits) { [math]::Round($s.StepSpeed / ($s.Hits - $s.SprintHits), 2) }
    [pscustomobject]$s
}
