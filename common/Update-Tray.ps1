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
$script:updateActivated=$false
$script:updateStatus=''
$script:updateIntervalMinutes=30
$updateItem=[Windows.Forms.ToolStripMenuItem]::new((U 'Check for updates' 'Sprawdź aktualizacje'))
$autoUpdateItem=[Windows.Forms.ToolStripMenuItem]::new()
$autoUpdateItem.Checked=[IO.File]::Exists($script:updateFlag)
$updateItem.Enabled=[bool]$script:updateCfg.repository
$autoUpdateItem.Enabled=$updateItem.Enabled
# Place both choices just before Exit, keeping setup and advanced controls separate.
$menu.Items.Insert(($menu.Items.Count-1),[Windows.Forms.ToolStripSeparator]::new())
$menu.Items.Insert(($menu.Items.Count-1),$updateItem)
$menu.Items.Insert(($menu.Items.Count-1),$autoUpdateItem)
$updateStatusLabel=Add-Label '' 24 644 452 34 $small $accent
$form.ClientSize=[Drawing.Size]::new($form.ClientSize.Width,680)
function Set-UpdateStatus([string]$status){
    $script:updateStatus=$status
    Sync-AutoUpdateUI
}
function Sync-AutoUpdateUI{
    $enabled=[IO.File]::Exists($script:updateFlag)
    $autoUpdateItem.Checked=$enabled
    $autoUpdateItem.Text=if($enabled){U 'Automatic updates: ON' 'Automatyczne aktualizacje: WŁ.'}else{U 'Automatic updates: OFF' 'Automatyczne aktualizacje: WYŁ.'}
    $label=if($enabled){U 'Auto-update: ON' 'Autoaktualizacje: WŁ.'}else{U 'Auto-update: OFF' 'Autoaktualizacje: WYŁ.'}
    $updateStatusLabel.Text=if($script:updateStatus){$label+' • '+$script:updateStatus}else{$label+' • '+(U 'Right-click the tray icon' 'Kliknij prawym ikonę Relay')}
    $autoUpdateItem.Enabled=([bool]$script:updateCfg.repository -and !($script:updateProcess -and $script:updateMode -eq 'Install'))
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
    if($mode -eq 'Install'){$autoUpdateItem.Enabled=$false}
    try{
        $args='-NoLogo -NoProfile -MTA -ExecutionPolicy Bypass -WindowStyle Hidden -File "'+(Join-Path $root 'Updater.ps1')+'" -Mode '+$mode+' -ResultFile "'+$script:updateResult+'" -ParentProcessId '+$PID
        if($mode -eq 'Install'){$args+=' -ExpectedVersion '+$script:updateVersion}
        $script:updateProcess=Start-RelayHiddenProcess $power $args (Split-Path $root -Parent)
        if(!$script:updateProcess){throw 'Updater process did not start.'}
    }catch{
        $updateItem.Enabled=$true;$updateItem.Text=U 'Check for updates' 'Sprawdź aktualizacje'
        Set-UpdateStatus (U 'Check failed' 'Sprawdzenie nie powiodło się')
        if($manual -or $script:updateActivated){Message ((U 'Unable to start updater: ' 'Nie można uruchomić aktualizacji: ')+$_.Exception.Message)}
        $script:updateActivated=$false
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
    # The caller has already confirmed automatic installation. Never begin a
    # new automatic install after the setting is disabled.
    if($enabled){
        [IO.File]::WriteAllText($script:updateFlag,'enabled')
        $script:updateActivated=$true
        Set-UpdateStatus (U 'Checking now...' 'Sprawdzam teraz...')
        if(!$script:updateProcess){Start-UpdateJob 'Check'}
        Show-UpdateNotice (U 'Automatic updates enabled. Checking now.' 'Automatyczne aktualizacje włączone. Sprawdzam teraz.')
    }else{
        if([IO.File]::Exists($script:updateFlag)){[IO.File]::Delete($script:updateFlag)}
        $script:updateActivated=$false
        Set-UpdateStatus (U 'Manual confirmation required' 'Instalacja po potwierdzeniu')
        Show-UpdateNotice (U 'Automatic installation disabled. Updates still checked.' 'Automatyczna instalacja wyłączona. Nadal sprawdzam aktualizacje.')
    }
}
$autoUpdateItem.Add_Click({
    try{
        $enable=![IO.File]::Exists($script:updateFlag)
        if($enable){
            $q=U 'Enable automatic installation of future verified GitHub releases? Relay may briefly restart. An update check will start immediately.' 'Włączyć automatyczne instalowanie przyszłych zweryfikowanych wydań GitHub? Relay może się na chwilę uruchomić ponownie. Od razu sprawdzę aktualizacje.'
            if([Windows.Forms.MessageBox]::Show($q,'Relay Music','YesNo','Question') -ne 'Yes'){return}
        }
        Set-AutoUpdateEnabled $enable
    }catch{Sync-AutoUpdateUI;Message (U 'Unable to save auto-update setting.' 'Nie można zapisać ustawienia automatycznej aktualizacji.')}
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
    $mode=$script:updateMode;$manual=$script:updateManual;$activated=$script:updateActivated
    $script:updateActivated=$false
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
        elseif($activated){Show-UpdateNotice (U 'Automatic updates are ON. Already up to date.' 'Automatyczne aktualizacje są WŁĄCZONE. Masz najnowszą wersję.')}
    }else{
        if($mode -eq 'Check'){$script:updateVersion=''}
        elseif($script:updateVersion){$updateItem.Text=U "Retry update $script:updateVersion" "Ponów aktualizację $script:updateVersion"}
        Set-UpdateStatus (U 'Update check/install failed' 'Błąd aktualizacji')
        if($manual -or $mode -eq 'Install' -or $activated){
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
