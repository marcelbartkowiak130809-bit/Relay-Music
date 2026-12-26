# Launch/close only the registered Apple Music Microsoft Store app in this Windows session.
# No user-supplied executable, process name, path or shell argument is accepted.
param([string]$RelayAppLanguage='EN')
$script:musicAppPL=$RelayAppLanguage -eq 'PL'
$script:musicPackageFamily='AppleInc.AppleMusicWin_nzyj5cx40ttqa'
$script:musicPackage=$null
$script:musicPackageChecked=[DateTime]::MinValue
$script:musicSessionId=[Diagnostics.Process]::GetCurrentProcess().SessionId
function Music-AppText([string]$en,[string]$pl){if($script:musicAppPL){return $pl};return $en}
function Get-MusicPackage([switch]$Refresh){
    if(!$Refresh -and ([DateTime]::UtcNow-$script:musicPackageChecked).TotalSeconds -lt 60){return $script:musicPackage}
    $script:musicPackageChecked=[DateTime]::UtcNow
    $script:musicPackage=$null
    try{
        $script:musicPackage=Get-AppxPackage -Name 'AppleInc.AppleMusicWin' -ErrorAction Stop |
            Where-Object { $_.PackageFamilyName -ceq $script:musicPackageFamily -and $_.InstallLocation } |
            Sort-Object Version -Descending | Select-Object -First 1
    }catch{}
    return $script:musicPackage
}
function Test-MusicProcess($process,$package){
    if(!$process -or !$package){return $false}
    if($process.ProcessName -ine 'AppleMusic' -or $process.SessionId -ne $script:musicSessionId){return $false}
    # Refuse to act on an unrelated executable even if it has the same filename.
    $exe=[string]$process.Path
    if(!$exe){throw (Music-AppText 'Cannot verify the Apple Music process.' 'Nie można zweryfikować procesu Apple Music.')}
    $base=[IO.Path]::GetFullPath([string]$package.InstallLocation).TrimEnd('\')+'\'
    $full=[IO.Path]::GetFullPath($exe)
    return ($full.StartsWith($base,[StringComparison]::OrdinalIgnoreCase) -and [IO.Path]::GetFileName($full) -ieq 'AppleMusic.exe')
}
function Get-MusicProcesses($package){
    if(!$package){return}
    foreach($p in @(Get-Process -Name 'AppleMusic' -ErrorAction SilentlyContinue)){
        # A process can exit between enumeration and inspection.
        if($p.HasExited){continue}
        try{if(Test-MusicProcess $p $package){$p}}
        catch{if(!$p.HasExited){throw}}
    }
}
function Get-MusicAppState{
    $package=Get-MusicPackage
    if(!$package){return @{appControl=$false;appRunning=$null}}
    try{return @{appControl=$true;appRunning=(@(Get-MusicProcesses $package).Count -gt 0)}}
    catch{return @{appControl=$false;appRunning=$null}}
}
function Get-MusicAppId($package){
    # Use the registered Start menu entry, not a hard-coded executable launch.
    $prefix=$script:musicPackageFamily+'!'
    $ids=@()
    try{
        $ids=@(Get-StartApps -ErrorAction Stop | Where-Object {
            ([string]$_.AppID).StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)
        } | ForEach-Object {[string]$_.AppID} | Select-Object -Unique)
    }catch{}
    if($ids.Count -eq 1 -and $ids[0].Substring($prefix.Length) -cmatch '^[A-Za-z0-9._-]+$'){return $ids[0]}
    # Some systems omit Store apps from Get-StartApps. Read the registered manifest.
    $manifest=Get-AppxPackageManifest -Package $package.PackageFullName -ErrorAction Stop
    $apps=@($manifest.Package.Applications.Application | Where-Object { [IO.Path]::GetFileName([string]$_.Executable) -ieq 'AppleMusic.exe' })
    if($apps.Count -eq 1 -and [string]$apps[0].Id -cmatch '^[A-Za-z0-9._-]+$'){return $prefix+[string]$apps[0].Id}
    throw (Music-AppText 'Apple Music is not registered in the Start menu.' 'Apple Music nie jest zarejestrowane w menu Start.')
}
function Start-RegisteredMusic($appId){
    if($appId -notmatch ('^'+[regex]::Escape($script:musicPackageFamily)+'![A-Za-z0-9._-]+$')){throw 'Invalid Apple Music app identity.'}
    Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('shell:AppsFolder\'+$appId) -ErrorAction Stop
}
function Wait-MusicApp($package,[bool]$running,[int]$seconds){
    $until=[DateTime]::UtcNow.AddSeconds($seconds)
    do{
        if((@(Get-MusicProcesses $package).Count -gt 0) -eq $running){return $true}
        if([DateTime]::UtcNow -ge $until){return $false}
        Start-Sleep -Milliseconds 250
    }while($true)
}
function Stop-RegisteredMusic($package){
    $processes=@(Get-MusicProcesses $package)
    if(!$processes.Count){return $true}
    foreach($p in $processes){
        if(!$p.HasExited){try{[void]$p.CloseMainWindow()}catch{if(!$p.HasExited){throw}}}
    }
    # Allow a graceful quit. A background-only process may survive the window close.
    if(Wait-MusicApp $package $false 6){return $true}
    foreach($p in $processes){
        if($p.HasExited){continue}
        $p.Refresh()
        # Never force-close a visible window, a dialog, or a newly started process.
        # Only the originally verified background-only Apple Music process may be stopped.
        if($p.MainWindowHandle -eq [IntPtr]::Zero -and (Test-MusicProcess $p $package)){
            try{$p.Kill()}catch{if(!$p.HasExited){throw}}
        }
    }
    return (Wait-MusicApp $package $false 3)
}
function Invoke-MusicAppAction([string]$action){
    try{
        if($action -cnotin @('app-open','app-close')){throw (Music-AppText 'Unknown Apple Music app action.' 'Nieznana akcja Apple Music.')}
        $package=Get-MusicPackage -Refresh
        if(!$package){throw (Music-AppText 'Install the official Apple Music app from Microsoft Store.' 'Zainstaluj oficjalną aplikację Apple Music z Microsoft Store.')}
        if($action -ceq 'app-open'){
            if(@(Get-MusicProcesses $package).Count -eq 0){
                Start-RegisteredMusic (Get-MusicAppId $package)
                if(!(Wait-MusicApp $package $true 12)){throw (Music-AppText 'Apple Music did not start in time. Try again on your PC.' 'Apple Music nie uruchomiło się na czas. Spróbuj na komputerze.')}
            }
            return @{ok=$true;appRunning=$true}
        }
        if(!(Stop-RegisteredMusic $package)){throw (Music-AppText 'Apple Music is still running. Check for an open dialog on your PC.' 'Apple Music nadal działa. Sprawdź, czy na komputerze nie ma otwartego okna dialogowego.')}
        return @{ok=$true;appRunning=$false}
    }catch{return @{ok=$false;error=$_.Exception.Message}}
}
