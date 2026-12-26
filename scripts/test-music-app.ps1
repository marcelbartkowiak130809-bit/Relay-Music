# Isolated Windows tests. All package/process/launch actions are mocks; nothing gets closed.
$ErrorActionPreference='Stop'
$repo=Split-Path $PSScriptRoot -Parent
. (Join-Path $repo 'common\Music-App.ps1') 'EN'
$script:fakePackage=[pscustomobject]@{
    PackageFamilyName=$script:musicPackageFamily
    PackageFullName='AppleInc.AppleMusicWin_1.0.0.0_x64__nzyj5cx40ttqa'
    InstallLocation='C:\Program Files\WindowsApps\AppleMusicTest'
    Version=[version]'1.0.0.0'
}
$script:fakeProcesses=@()
$script:launches=0
$script:wrongPackage=$false
$script:useManifest=$false
function Get-AppxPackage($Name,$ErrorAction){
    if($Name -cne 'AppleInc.AppleMusicWin'){throw 'Unexpected package query'}
    if(!$script:wrongPackage){$script:fakePackage}
}
function Get-Process($Name,$ErrorAction){
    if($Name -cne 'AppleMusic'){throw 'Unexpected process query'}
    $script:fakeProcesses
}
function Get-StartApps($ErrorAction){
    if($script:useManifest){throw 'Start menu unavailable'}
    [pscustomobject]@{AppID=$script:musicPackageFamily+'!App'}
    [pscustomobject]@{AppID='Other.App!App'}
}
function Get-AppxPackageManifest($Package,$ErrorAction){
    [xml]'<Package><Applications><Application Id="Music" Executable="AppleMusic.exe" /></Applications></Package>'
}
function New-TestProcess([string]$path,[int]$sessionId,[bool]$visible=$true,[bool]$graceful=$true){
    $p=[pscustomobject]@{
        ProcessName='AppleMusic';Path=$path;SessionId=$sessionId;HasExited=$false
        MainWindowHandle=if($visible){[IntPtr]123}else{[IntPtr]::Zero}
        Graceful=$graceful;CloseCount=0;KillCount=0
    }
    $p | Add-Member ScriptMethod CloseMainWindow { $this.CloseCount++;if($this.Graceful){$this.HasExited=$true};return $this.Graceful }
    $p | Add-Member ScriptMethod Refresh {}
    $p | Add-Member ScriptMethod Kill { $this.KillCount++;$this.HasExited=$true }
    return $p
}
function Start-Process($FilePath,$ArgumentList,$ErrorAction){
    if($FilePath -ne (Join-Path $env:SystemRoot 'explorer.exe') -or $ArgumentList -ne ('shell:AppsFolder\'+$script:musicPackageFamily+'!App')){throw 'Wrong launch target'}
    $script:launches++
    $script:fakeProcesses+=New-TestProcess ($script:fakePackage.InstallLocation+'\AppleMusic.exe') $script:musicSessionId
}
# Avoid real sleeping when testing the close timeout.
function Wait-MusicApp($package,[bool]$running,[int]$seconds){
    return ((@(Get-MusicProcesses $package).Count -gt 0) -eq $running)
}
function Assert-True([bool]$v,[string]$message){if(!$v){throw $message}}
$legitPath=$script:fakePackage.InstallLocation+'\AppleMusic.exe'
$foreign=New-TestProcess 'C:\Users\Test\AppleMusic.exe' $script:musicSessionId
$otherSession=New-TestProcess $legitPath ($script:musicSessionId+1)
$script:fakeProcesses=@($foreign,$otherSession)
$s=Get-MusicAppState
Assert-True ($s.appControl -and !$s.appRunning) 'A different app or session was mistaken for Apple Music'
$script:useManifest=$true
Assert-True ((Get-MusicAppId $script:fakePackage) -ceq ($script:musicPackageFamily+'!Music')) 'Manifest fallback failed'
$script:useManifest=$false
$r=Invoke-MusicAppAction 'app-open'
Assert-True ($r.ok -and $r.appRunning -and $script:launches -eq 1) 'Opening did not launch registered app'
$r=Invoke-MusicAppAction 'app-open'
Assert-True ($r.ok -and $script:launches -eq 1) 'Opening twice launched again'
$s=Get-MusicAppState
Assert-True ($s.appRunning) 'Running state not detected'
$official=$script:fakeProcesses[-1]
$r=Invoke-MusicAppAction 'app-close'
Assert-True ($r.ok -and !$r.appRunning -and $official.CloseCount -eq 1 -and $official.KillCount -eq 0) 'Normal close failed'
Assert-True (!$foreign.HasExited -and !$otherSession.HasExited) 'Unrelated process touched'
$bg=New-TestProcess $legitPath $script:musicSessionId $false $false
$script:fakeProcesses+= $bg
$r=Invoke-MusicAppAction 'app-close'
Assert-True ($r.ok -and !$r.appRunning -and $bg.KillCount -eq 1) 'Background-only app not stopped'
$dialog=New-TestProcess $legitPath $script:musicSessionId $true $false
$script:fakeProcesses+= $dialog
$r=Invoke-MusicAppAction 'app-close'
Assert-True (!$r.ok -and !$dialog.HasExited -and $dialog.KillCount -eq 0) 'Visible app was force-closed'
$r=Invoke-MusicAppAction 'notepad.exe'
Assert-True (!$r.ok -and $script:launches -eq 1) 'Arbitrary app action accepted'
$script:wrongPackage=$true
$r=Invoke-MusicAppAction 'app-open'
Assert-True (!$r.ok -and $script:launches -eq 1) 'Unregistered app launched'
Write-Host 'PASS Apple Music registered launch, no-session open/close, idempotency, exact process/session isolation, graceful close, background fallback and visible dialog safety.'
