# Tray-side update controls. Network and disk work happens in a separate process.
$script:updateCfg=$null
try{$script:updateCfg=[IO.File]::ReadAllText((Join-Path $root 'release.json'))|ConvertFrom-Json}catch{}
$script:updatePL=$script:updateCfg.language -eq 'PL'
function U([string]$en,[string]$pl){if($script:updatePL){return $pl}else{return $en}}
$script:updateResult=Join-Path $dir "update-result-$PID.json"
$script:updateFlag=Join-Path $dir 'auto-update-enabled'
$script:updateFailed=Join-Path $dir 'update-failed-version'
$script:updateProcess=$null
$script:updateMode=''
$script:updateManual=$false
$script:updateHandoff=$false
$script:updateVersion=''
$script:updateLastCheck=[DateTime]::MinValue
$script:updateLastState=''
$script:updateNotified=''
$script:updateStatus=''
$script:updateIntervalMinutes=240
$script:syncingAutoUpdate=$false
$updateItem=[Windows.Forms.ToolStripMenuItem]::new((U 'Check for updates' 'Sprawdź aktualizacje'))
$updateItem.Enabled=[bool]$script:updateCfg.repository
# Manual checking remains in the tray. Automatic installation is a normal Settings checkbox.
$menu.Items.Insert(($menu.Items.Count-1),[Windows.Forms.ToolStripSeparator]::new())
$menu.Items.Insert(($menu.Items.Count-1),$updateItem)
$autoUpdateCheck=[Windows.Forms.CheckBox]::new()
$autoUpdateCheck.Text=U 'Install updates automatically' 'Instaluj aktualizacje automatycznie'
$autoUpdateCheck.AutoSize=$true
$autoUpdateCheck.ForeColor=$text
$autoUpdateCheck.Location=[Drawing.Point]::new(24,614)
$form.Controls.Add($autoUpdateCheck)
$updateStatusLabel=Add-Label '' 43 640 433 30 $small $accent
$form.ClientSize=[Drawing.Size]::new($form.ClientSize.Width,700)
function Set-UpdateStatus([string]$status){
    $script:updateStatus=$status
    Sync-AutoUpdateUI
}
function Sync-AutoUpdateUI{
    $script:syncingAutoUpdate=$true
    try{
        $autoUpdateCheck.Checked=[IO.File]::Exists($script:updateFlag)
        $autoUpdateCheck.Enabled=([bool]$script:updateCfg.repository -and !($script:updateProcess -and $script:updateMode -eq 'Install'))
        $updateStatusLabel.Text=if($script:updateStatus){$script:updateStatus}else{U 'Checks at startup and every 4 hours.' 'Sprawdzanie przy starcie i co 4 godziny.'}
    }finally{$script:syncingAutoUpdate=$false}
}
function Show-UpdateNotice([string]$message){
    $notify.BalloonTipTitle='Relay Music'
    $notify.BalloonTipText=$message
    $notify.ShowBalloonTip(5000)
}
Sync-AutoUpdateUI
function Start-UpdateJob([string]$mode,[bool]$manual=$false){
    if(!$script:updateCfg.repository -or $script:updateProcess){return}
    Remove-Item -LiteralPath $script:updateResult,"$script:updateResult.tmp" -Force -ErrorAction SilentlyContinue
    $script:updateMode=$mode;$script:updateManual=$manual;$script:updateLastState=''
    if($mode -eq 'Check'){$script:updateLastCheck=[DateTime]::UtcNow}
    $updateItem.Enabled=$false
    $updateItem.Text=if($mode -eq 'Check'){U 'Checking for updates...' 'Sprawdzanie aktualizacji...'}else{U 'Downloading update...' 'Pobieranie aktualizacji...'}
    Set-UpdateStatus $updateItem.Text
    if($mode -eq 'Install'){$autoUpdateCheck.Enabled=$false}
    try{
        $args='-NoLogo -NoProfile -MTA -ExecutionPolicy Bypass -WindowStyle Hidden -File "'+(Join-Path $root 'Updater.ps1')+'" -Mode '+$mode+' -ResultFile "'+$script:updateResult+'" -ParentProcessId '+$PID
        if($mode -eq 'Install'){$args+=' -ExpectedVersion '+$script:updateVersion}
        $script:updateProcess=Start-RelayHiddenProcess $power $args (Split-Path $root -Parent)
        if(!$script:updateProcess){throw 'Updater process did not start.'}
    }catch{
        $updateItem.Enabled=$true;$updateItem.Text=U 'Check for updates' 'Sprawdź aktualizacje'
        Set-UpdateStatus (U 'Check failed' 'Sprawdzenie nie powiodło się')
        if($manual){Message ((U 'Unable to start updater: ' 'Nie można uruchomić aktualizacji: ')+$_.Exception.Message)}
    }
}
function Ask-InstallUpdate{
    if(!$script:updateVersion){Start-UpdateJob 'Check' $true;return}
    $q=(U "Install Relay Music $script:updateVersion? Relay will restart briefly; Apple Music will keep playing." "Zainstalować Relay Music $script:updateVersion? Relay na chwilę się uruchomi ponownie; Apple Music będzie nadal odtwarzać.")
    if([Windows.Forms.MessageBox]::Show($q,'Relay Music','YesNo','Question') -eq 'Yes'){
        Start-UpdateJob 'Install' $true
    }
}
$updateItem.Add_Click({if($script:updateVersion){Ask-InstallUpdate}else{Start-UpdateJob 'Check' $true}})
function Set-AutoUpdateEnabled([bool]$enabled){
    # Persist exactly the visible checkbox setting. No additional update check is
    # needed: the next normal check (or a manual check) will use the saved choice.
    if($enabled){[IO.File]::WriteAllText($script:updateFlag,'enabled')}
    elseif([IO.File]::Exists($script:updateFlag)){[IO.File]::Delete($script:updateFlag)}
    Sync-AutoUpdateUI
}
$autoUpdateCheck.Add_CheckedChanged({
    if($script:syncingAutoUpdate){return}
    try{Set-AutoUpdateEnabled $autoUpdateCheck.Checked}
    catch{Sync-AutoUpdateUI;Message (U 'Unable to save auto-update setting.' 'Nie można zapisać ustawienia automatycznej aktualizacji.')}
})
$notify.Add_BalloonTipClicked({if($script:updateVersion -and !$script:updateProcess){Ask-InstallUpdate}})
function Invoke-UpdateTick{
    if(!$script:updateCfg.repository){return}
    if(!$script:updateProcess){
        if(([DateTime]::UtcNow-$script:updateLastCheck).TotalMinutes -ge $script:updateIntervalMinutes){Start-UpdateJob 'Check'}
        return
    }
    $result=$null
    if([IO.File]::Exists($script:updateResult)){
        try{$result=[IO.File]::ReadAllText($script:updateResult)|ConvertFrom-Json}catch{}
    }
    if($result.state -eq 'ready' -and !$script:updateHandoff -and $script:updateMode -eq 'Install'){
        # Only accept a handoff file inside the uniquely named sibling staging folder.
        $path=[string]$result.commit
        $expectedRoot=[IO.Path]::GetFullPath((Split-Path $root -Parent))+'\'
        $absolute=''
        try{$absolute=[IO.Path]::GetFullPath($path)}catch{}
        if($absolute.StartsWith($expectedRoot,[StringComparison]::OrdinalIgnoreCase) -and $absolute.Substring($expectedRoot.Length) -cmatch '^\.relay-update-[0-9a-f]{32}\\install-approved$' -and $result.version -ceq $script:updateVersion){
            try{
                [IO.File]::WriteAllText($absolute,'approved')
                $script:updateHandoff=$true
                Exit-Relay
                return
            }catch{Message (U 'Unable to hand off update.' 'Nie można rozpocząć instalacji aktualizacji.')}
        }
    }
    if(!$script:updateProcess.HasExited){return}
    $mode=$script:updateMode;$manual=$script:updateManual
    $script:updateProcess.Dispose();$script:updateProcess=$null
    $updateItem.Enabled=$true;$updateItem.Text=U 'Check for updates' 'Sprawdź aktualizacje'
    if($result.state -eq 'available' -and $mode -eq 'Check' -and [string]$result.version -match '^\d+\.\d+\.\d+$'){
        $script:updateVersion=[string]$result.version
        $updateItem.Text=U "Install update $script:updateVersion" "Zainstaluj aktualizację $script:updateVersion"
        Set-UpdateStatus (U "Version $script:updateVersion available" "Dostępna wersja $script:updateVersion")
        $skipAuto=$false
        if([IO.File]::Exists($script:updateFailed)){
            try{$skipAuto=([IO.File]::ReadAllText($script:updateFailed).Trim() -ceq $script:updateVersion)}catch{}
        }
        if([IO.File]::Exists($script:updateFlag) -and !$skipAuto){
            Show-UpdateNotice (U "Installing Relay $script:updateVersion..." "Instaluję Relay $script:updateVersion...")
            Start-UpdateJob 'Install';return
        }
        if($manual){Ask-InstallUpdate;return}
        if($script:updateNotified -cne $script:updateVersion){
            $script:updateNotified=$script:updateVersion
            $notify.BalloonTipTitle=U 'Relay update available' 'Dostępna aktualizacja Relay'
            $notify.BalloonTipText=U "Version $script:updateVersion is ready. Click to install." "Wersja $script:updateVersion jest dostępna. Kliknij, aby zainstalować."
            $notify.ShowBalloonTip(7000)
        }
    }elseif($result.state -eq 'current'){
        $script:updateVersion=''
        Set-UpdateStatus (U 'Up to date' 'Najnowsza wersja')
        if($manual){Message (U 'Relay Music is up to date.' 'Relay Music jest aktualny.')}
    }else{
        if($mode -eq 'Check'){$script:updateVersion=''}
        elseif($script:updateVersion){$updateItem.Text=U "Retry update $script:updateVersion" "Ponów aktualizację $script:updateVersion"}
        Set-UpdateStatus (U 'Update check/install failed' 'Błąd aktualizacji')
        if($manual -or $mode -eq 'Install'){
            Message ((U 'Update unavailable: ' 'Aktualizacja niedostępna: ')+[string]$result.message)
        }
    }
}
function Stop-UpdateCheck{
    if($script:updateProcess){
        if(!$script:updateHandoff){
            try{if(!$script:updateProcess.HasExited){$script:updateProcess.Kill();[void]$script:updateProcess.WaitForExit(2000)}}catch{}
        }
        $script:updateProcess.Dispose();$script:updateProcess=$null
    }
    if(!$script:updateHandoff){Remove-Item -LiteralPath $script:updateResult,"$script:updateResult.tmp" -Force -ErrorAction SilentlyContinue}
}
