$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$temp=Join-Path ([IO.Path]::GetTempPath()) ('RelayLaunchTest-'+[Guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $temp)
try {
    # Use a harmless fake tray script: verify the exact launcher path and flags,
    # including that PowerShell has no associated console window.
    @'
param([switch]$ShowSettings)
Add-Type -Name ConsoleTest -Namespace RelayTest -MemberDefinition '[System.Runtime.InteropServices.DllImport("kernel32.dll")] public static extern System.IntPtr GetConsoleWindow();'
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'result.txt'),([string]$ShowSettings.IsPresent+'|'+[string]([RelayTest.ConsoleTest]::GetConsoleWindow() -eq [IntPtr]::Zero)))
'@ | Set-Content -LiteralPath (Join-Path $temp 'Relay-Tray.ps1') -Encoding UTF8
    foreach($language in @('EN','PL')){
        $launcher=Join-Path $temp 'Relay Music.exe'
        Copy-Item -LiteralPath (Join-Path $root "build\Relay-Music-$language.exe") -Destination $launcher -Force
        foreach($background in @($false,$true)){
            $marker=Join-Path $temp 'result.txt'
            if(Test-Path -LiteralPath $marker){Remove-Item -LiteralPath $marker}
            $process=if($background){Start-Process -FilePath $launcher -ArgumentList '--background' -PassThru}else{Start-Process -FilePath $launcher -PassThru}
            if(!$process.WaitForExit(10000) -or $process.ExitCode -ne 0){throw 'GUI launcher failed'}
            $deadline=[DateTime]::UtcNow.AddSeconds(15)
            while(!(Test-Path -LiteralPath $marker) -and [DateTime]::UtcNow -lt $deadline){Start-Sleep -Milliseconds 100}
            if(!(Test-Path -LiteralPath $marker)){throw 'Launcher never started fake tray'}
            $expected=([string](!$background))+'|True'
            if([IO.File]::ReadAllText($marker) -cne $expected){throw "Wrong launcher flags or visible console"}
        }
    }
    # The worker/updater use this same hidden process primitive.
    . (Join-Path $root 'common\Background.ps1')
    $power=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Remove-Item -LiteralPath (Join-Path $temp 'result.txt')
    $p=Start-RelayHiddenProcess $power ('-NoProfile -File "'+(Join-Path $temp 'Relay-Tray.ps1')+'"') $temp
    if(!$p.WaitForExit(15000) -or $p.ExitCode -ne 0){throw 'Hidden process failed'}
    if([IO.File]::ReadAllText((Join-Path $temp 'result.txt')) -cne 'False|True'){throw 'Background process unexpectedly has a console'}
    Write-Host 'PASS both GUI launchers, autostart flags and console-free PowerShell subprocesses.'
} finally {Remove-Item -LiteralPath $temp -Recurse -Force}
