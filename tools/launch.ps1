#requires -Version 5.1
[CmdletBinding(SupportsShouldProcess)]
param()
$ErrorActionPreference = 'Stop'
if (Get-Process -Name volleyball -ErrorAction SilentlyContinue) {
    throw 'Close Just Volleyball before switching launch modes.'
}
$steam = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\Valve\Steam' -Name SteamExe
$steam = (Get-Item -LiteralPath $steam).FullName
if ([IO.Path]::GetFileName($steam) -ine 'steam.exe') {
    throw 'Could not find the Steam client.'
}
# Supply the Godot user argument to this process only. Leave Steam preferences unchanged.
$launchArgs = @('-applaunch', '5037200', '--', '--jv-fixed-setter')
if ($PSCmdlet.ShouldProcess($steam, ($launchArgs -join ' '))) {
    Start-Process -FilePath $steam -ArgumentList $launchArgs -WorkingDirectory (Split-Path -Parent $steam)
}
