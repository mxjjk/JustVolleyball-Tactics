#requires -Version 7.0
# Build a player-only ZIP from the working tree. Never archive the game or a previous install.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$bootstrap = [IO.File]::ReadAllText("$root/src/bootstrap.gd")
$version = [regex]::Match($bootstrap, '(?m)^const VERSION := "(\d+\.\d+\.\d+)"').Groups[1].Value
$pck = [regex]::Match($bootstrap, '(?m)^const PCK_SHA := "([a-fA-F0-9]{64})"').Groups[1].Value
$installer = [IO.File]::ReadAllText("$root/tools/install.ps1")
$installHash = [regex]::Match($installer, '(?m)^\$build = ''([a-fA-F0-9]{64})''').Groups[1].Value
if (!$version -or !$pck -or $installHash -ne $pck) {
    throw 'Check VERSION and the game hash in bootstrap.gd and install.ps1.'
}
$folder = "VolleyTactics-Setup-v$version"
$dist = [IO.Directory]::CreateDirectory("$root/dist").FullName
$output = Join-Path $dist "VolleyTactics-v$version-Windows.zip"
$files = [ordered]@{
    'LICENSE' = "$root/LICENSE"
    'tools/install.ps1' = "$root/tools/install.ps1"
    'tools/report.ps1' = "$root/tools/report.ps1"
    'src/bootstrap.gd' = "$root/src/bootstrap.gd"
    'src/brain.gd' = "$root/src/brain.gd"
    'src/selector.gd' = "$root/src/selector.gd"
    'src/team.gd' = "$root/src/team.gd"
    'src/attributes.gd' = "$root/src/attributes.gd"
}
foreach ($file in Get-ChildItem -LiteralPath "$root/src" -Filter '*.gd' -File -Recurse) {
    if (!$files.Contains("src/$($file.Name)") -or $file.DirectoryName -ne (Join-Path $root src)) {
        throw "Review new source file $file and update the package and installer lists."
    }
}

# Both buttons run only the adjacent script. The policy applies to this process only.
$launcher = @'
@echo off
setlocal DisableDelayedExpansion
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0tools\install.ps1"{0}
set "rc=%errorlevel%"
if not "%rc%"=="0" echo VolleyTactics failed. Check the message above.
pause
exit /b %rc%
'@
$launcher = ($launcher -replace '\r?\n', "`r`n") + "`r`n"
$instructions = [IO.File]::ReadAllText("$root/docs/player.txt").Replace('{version}', $version)
$generated = [ordered]@{
    '1-安装或更新.cmd' = $launcher -f ''
    '2-卸载.cmd' = $launcher -f ' -Restore'
    '3-导出诊断包.cmd' = $launcher -f ' -Diagnose'
    '使用说明.txt' = [char]0xFEFF + ($instructions -replace '\r?\n', "`r`n")
}

# Finish and close the new archive before replacing an earlier build of this version.
$temp = "$output.$([guid]::NewGuid()).tmp"
try {
    $zip = [IO.Compression.ZipFile]::Open($temp, 'Create', [Text.Encoding]::UTF8)
    try {
        foreach ($item in $files.GetEnumerator()) {
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $item.Value, "$folder/$($item.Key)") | Out-Null
        }
        foreach ($item in $generated.GetEnumerator()) {
            $stream = $zip.CreateEntry("$folder/$($item.Key)").Open()
            try { $stream.Write([Text.Encoding]::UTF8.GetBytes($item.Value)) } finally { $stream.Dispose() }
        }
    } finally { $zip.Dispose() }
    [IO.File]::Move($temp, $output, $true)
} finally {
    if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
}
Write-Host "SHA256  $((Get-FileHash -LiteralPath $output).Hash)"
Write-Output $output
