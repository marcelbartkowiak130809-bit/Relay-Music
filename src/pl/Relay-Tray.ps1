param([switch]$ShowSettings)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$root=$PSScriptRoot
$relayVersion='0.2.5'
try{$relayVersion=[string](([IO.File]::ReadAllText((Join-Path $root 'release.json'))|ConvertFrom-Json).version)}catch{}
$dir=Join-Path $env:LOCALAPPDATA 'RelayMusic'
[void](New-Item -ItemType Directory -Force -Path $dir)
$power=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
. (Join-Path $root 'Background.ps1')
$launcher=Join-Path $root 'Relay Music.exe'
$wscript=Join-Path $env:SystemRoot 'System32\wscript.exe'
$statusFile=Join-Path $dir "tray-$PID.json"
$startupFile=Join-Path ([Environment]::GetFolderPath('Startup')) 'Relay Music.lnk'
$amwinArtFlag=Join-Path $dir 'amwin-art-enabled'
$appleArtFlag=Join-Path $dir 'apple-art-enabled'
$multiPairFlag=Join-Path $dir 'allow-multiple-pairings'
$logOut=Join-Path $dir 'relay-output.log'
$logErr=Join-Path $dir 'relay-error.log'
$script:worker=$null
$script:workerStreams=@()
$script:workerCopies=@()
$script:state=$null
$script:exiting=$false
$script:addressesSignature=''
$script:workerExitReported=$false
$first=$false
$mutex=[Threading.Mutex]::new($true,'Local\RelayMusicTray_v02',[ref]$first)
if (!$first) {
    try {
        $existing=[Threading.EventWaitHandle]::OpenExisting('Local\RelayMusicTrayShow_v02')
        [void]$existing.Set()
        $existing.Dispose()
    } catch {}
    $mutex.Dispose()
    return
}
$showEvent=[Threading.EventWaitHandle]::new($false,[Threading.EventResetMode]::AutoReset,'Local\RelayMusicTrayShow_v02')

function Color([int]$r,[int]$g,[int]$b) { return [Drawing.Color]::FromArgb($r,$g,$b) }
$bg=Color 24 24 33
$panel=Color 35 33 46
$text=Color 242 239 248
$muted=Color 175 168 190
$accent=Color 183 158 250
$green=Color 116 218 168
$red=Color 248 150 151
$white=[Drawing.Color]::White
$darkText=Color 34 24 56
$font=[Drawing.Font]::new('Segoe UI',10)
$heading=[Drawing.Font]::new('Segoe UI Semibold',18)
$small=[Drawing.Font]::new('Segoe UI',9)
$icon=[Drawing.Icon]::new((Join-Path $root 'Relay.ico'))
$form=[Windows.Forms.Form]::new()
$form.Text='Relay Music '+$relayVersion+' - Ustawienia'
$form.Icon=$icon
$form.StartPosition='CenterScreen'
$form.ClientSize=[Drawing.Size]::new(500,658)
$form.FormBorderStyle='FixedDialog'
$form.MaximizeBox=$false
$form.BackColor=$bg
$form.ForeColor=$text
$form.Font=$font
$form.AutoScaleMode='Dpi'

function Add-Label([string]$caption,[int]$x,[int]$y,[int]$w,[int]$h,$f=$font,$c=$text) {
    $l=[Windows.Forms.Label]::new()
    $l.Text=$caption
    $l.Location=[Drawing.Point]::new($x,$y)
    $l.Size=[Drawing.Size]::new($w,$h)
    $l.Font=$f
    $l.ForeColor=$c
    $l.BackColor=$bg
    $form.Controls.Add($l)
    return $l
}
function Add-Button([string]$caption,[int]$x,[int]$y,[int]$w,[int]$h,[bool]$primary=$false) {
    $b=[Windows.Forms.Button]::new()
    $b.Text=$caption
    $b.Location=[Drawing.Point]::new($x,$y)
    $b.Size=[Drawing.Size]::new($w,$h)
    $b.FlatStyle='Flat'
    $b.FlatAppearance.BorderSize=0
    $b.BackColor=if($primary){$accent}else{$panel}
    $b.ForeColor=if($primary){$darkText}else{$text}
    $b.Font=$font
    $form.Controls.Add($b)
    return $b
}
function Add-Field([int]$x,[int]$y,[int]$w,[int]$h) {
    $t=[Windows.Forms.TextBox]::new()
    $t.Location=[Drawing.Point]::new($x,$y)
    $t.Size=[Drawing.Size]::new($w,$h)
    $t.ReadOnly=$true
    $t.BorderStyle='FixedSingle'
    $t.BackColor=$panel
    $t.ForeColor=$text
    $t.Font=[Drawing.Font]::new('Consolas',12)
    $form.Controls.Add($t)
    return $t
}
[void](Add-Label 'Relay Music' 22 17 300 38 $heading $text)
[void](Add-Label 'Apple Music / Windows' 24 56 280 23 $small $muted)
$serviceLabel=Add-Label 'Uruchamianie...' 24 85 450 25 $font $accent
[void](Add-Label 'Tailscale - stały adres, również przez 5G' 24 124 450 24 $font $accent)
$tailField=Add-Field 24 152 344 30
$copyTail=Add-Button 'Kopiuj' 380 147 96 34 $true
$copyTail.Enabled=$false
$tailHelp=Add-Label 'Połącz oba urządzenia w aplikacji Tailscale.' 24 185 452 28 $small $muted
[void](Add-Label 'Sieć lokalna (alternatywnie)' 24 224 450 25 $font $muted)
$lanList=[Windows.Forms.ComboBox]::new()
$lanList.DropDownStyle='DropDownList'
$lanList.Location=[Drawing.Point]::new(24,251)
$lanList.Size=[Drawing.Size]::new(344,31)
$lanList.BackColor=$panel
$lanList.ForeColor=$text
$form.Controls.Add($lanList)
$copyLan=Add-Button 'Kopiuj' 380 246 96 34
$copyLan.Enabled=$false
[void](Add-Label 'Kod parowania' 24 292 160 23 $font $muted)
$pinField=Add-Field 24 321 218 30
$pinField.Text='--------'
$copyPin=Add-Button 'Kopiuj kod' 254 316 120 34
$copyPin.Enabled=$false
$auto=[Windows.Forms.CheckBox]::new()
$auto.Text='Uruchamiaj automatycznie po zalogowaniu do Windows'
$auto.AutoSize=$true
$auto.ForeColor=$text
$auto.Location=[Drawing.Point]::new(24,365)
$auto.Checked=[IO.File]::Exists($startupFile)
$script:syncingAuto=$false
$form.Controls.Add($auto)
$amwinArt=[Windows.Forms.CheckBox]::new()
$amwinArt.Text="Użyj okładek z AMWin-RP, gdy brakuje ich w Windows"
$amwinArt.AutoSize=$true
$amwinArt.ForeColor=$text
$amwinArt.Location=[Drawing.Point]::new(24,391)
$amwinArt.Checked=[IO.File]::Exists($amwinArtFlag)
$form.Controls.Add($amwinArt)
$appleArt=[Windows.Forms.CheckBox]::new()
$appleArt.Text='Szukaj brakujących okładek w katalogu Apple'
$appleArt.AutoSize=$true
$appleArt.ForeColor=$text
$appleArt.Location=[Drawing.Point]::new(24,417)
$appleArt.Checked=[IO.File]::Exists($appleArtFlag)
$form.Controls.Add($appleArt)
[void](Add-Label 'Wysyła tytuł i wykonawcę do Apple; tylko obrazy.' 43 443 432 21 $small $muted)
$multiPair=[Windows.Forms.CheckBox]::new()
$multiPair.Text='Zezwalaj na wiele połączeń'
$multiPair.AutoSize=$true
$multiPair.ForeColor=$text
$multiPair.Location=[Drawing.Point]::new(24,470)
$multiPair.Checked=[IO.File]::Exists($multiPairFlag)
$form.Controls.Add($multiPair)
$pairMode=Add-Label 'Nowe parowanie zastępuje poprzednie.' 43 493 430 25 $small $muted
$openButton=Add-Button 'Otwórz panel' 24 528 144 36 $true
$firewallButton=Add-Button 'Zezwól w zaporze' 180 528 152 36
$downloadButton=Add-Button 'Tailscale' 344 528 132 36
$retryButton=Add-Button 'Restart serwera' 24 573 144 34
$resetButton=Add-Button 'Reset parowania' 180 573 152 34
$diagnosticButton=Add-Button 'Diagnostyka' 344 573 132 34
[void](Add-Label 'Zamknięcie okna pozostawia Relay w zasobniku systemowym.' 24 618 452 26 $small $muted)

$notify=[Windows.Forms.NotifyIcon]::new()
$notify.Icon=$icon
$notify.Text='Relay Music - uruchamianie'
$notify.Visible=$true
$menu=[Windows.Forms.ContextMenuStrip]::new()
$menu.ShowImageMargin=$false
$header=[Windows.Forms.ToolStripMenuItem]::new('Relay Music')
$header.Enabled=$false
[void]$menu.Items.Add($header)
[void]$menu.Items.Add([Windows.Forms.ToolStripSeparator]::new())
$settingsItem=[Windows.Forms.ToolStripMenuItem]::new('Ustawienia / parowanie')
$panelItem=[Windows.Forms.ToolStripMenuItem]::new('Otwórz panel na PC')
$startupItem=[Windows.Forms.ToolStripMenuItem]::new('Uruchamiaj z Windowsem')
$startupItem.Checked=$auto.Checked
$startupItem.Text=if($auto.Checked){'Nie uruchamiaj z Windowsem'}else{'Uruchamiaj z Windowsem'}
$exitItem=[Windows.Forms.ToolStripMenuItem]::new('Zakończ')
foreach($item in @($settingsItem,$panelItem,$startupItem)){[void]$menu.Items.Add($item)}
[void]$menu.Items.Add([Windows.Forms.ToolStripSeparator]::new())
[void]$menu.Items.Add($exitItem)
$notify.ContextMenuStrip=$menu

function Open-Settings {
    $form.Show()
    $form.WindowState='Normal'
    $form.Activate()
}
function Message([string]$message,[string]$title='Relay Music') {
    [void][Windows.Forms.MessageBox]::Show($message,$title,'OK','Information')
}
function Sync-AutostartUI {
    $actual=[IO.File]::Exists($startupFile)
    $script:syncingAuto=$true
    try {
        $auto.Checked=$actual
        $auto.Text=if($actual){'Autostart: włączony (uruchamiaj po zalogowaniu)'}else{'Autostart: wyłączony (uruchamiaj po zalogowaniu)'}
        $startupItem.Checked=$actual
        $startupItem.Text=if($actual){'Nie uruchamiaj z Windowsem'}else{'Uruchamiaj z Windowsem'}
    } finally {$script:syncingAuto=$false}
}
function Set-Autostart([bool]$enabled,[bool]$feedback=$true) {
    $sh=$null;$lnk=$null
    try {
        if ($enabled) {
            $sh=New-Object -ComObject WScript.Shell
            $lnk=$sh.CreateShortcut($startupFile)
            $lnk.TargetPath=$launcher
            $lnk.Arguments='--background'
            $lnk.WorkingDirectory=$root
            $lnk.IconLocation=(Join-Path $root 'Relay.ico')+',0'
            $lnk.Save()
            if(![IO.File]::Exists($startupFile)){throw 'Nie udało się utworzyć skrótu.'}
        } elseif (Test-Path -LiteralPath $startupFile) {
            Remove-Item -LiteralPath $startupFile -Force
        }
        Sync-AutostartUI
        if($feedback){
            $notify.BalloonTipTitle='Relay Music'
            $notify.BalloonTipText=if($enabled){'Autostart włączony. Relay uruchomi się po zalogowaniu do Windows.'}else{'Autostart wyłączony.'}
            $notify.ShowBalloonTip(3000)
        }
    } catch { Message ('Nie można zmienić autostartu: '+$_.Exception.Message); Sync-AutostartUI }
    finally {
        if($lnk){[void][Runtime.InteropServices.Marshal]::ReleaseComObject($lnk)}
        if($sh){[void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh)}
    }
}
function Ensure-LaunchShortcut {
    # Keep the application folder layout compatible with version 0.2.4's updater.
    # After the first launch, expose an ordinary graphical shortcut at the root.
    $sh=$null;$lnk=$null
    try {
        $path=Join-Path (Split-Path $root -Parent) 'Relay Music.lnk'
        $sh=New-Object -ComObject WScript.Shell
        $lnk=$sh.CreateShortcut($path)
        $lnk.TargetPath=$launcher
        $lnk.Arguments=''
        $lnk.WorkingDirectory=$root
        $lnk.IconLocation=(Join-Path $root 'Relay.ico')+',0'
        $lnk.Save()
    } catch {} finally {
        if($lnk){[void][Runtime.InteropServices.Marshal]::ReleaseComObject($lnk)}
        if($sh){[void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh)}
    }
}
function Stop-Worker {
    if ($script:worker) {
        try {
            if (!$script:worker.HasExited) { $script:worker.Kill(); [void]$script:worker.WaitForExit(3000) }
        } catch {}
        foreach($copy in $script:workerCopies){try{[void]$copy.Wait(2000)}catch{}}
        $script:worker.Dispose()
        $script:worker=$null
    }
    foreach($stream in $script:workerStreams){try{$stream.Dispose()}catch{}}
    $script:workerStreams=@()
    $script:workerCopies=@()
}
function Start-Worker([bool]$reset=$false) {
    Stop-Worker
    Remove-Item -LiteralPath $statusFile,"$statusFile.tmp" -Force -ErrorAction SilentlyContinue
    $script:state=$null
    $script:addressesSignature=''
    $script:workerExitReported=$false
    $serviceLabel.Text='Uruchamianie serwera...'
    $serviceLabel.ForeColor=$accent
    $pinField.Text='--------'
    $tailField.Text=''
    $lanList.Items.Clear()
    $copyPin.Enabled=$false
    $copyTail.Enabled=$false
    $copyLan.Enabled=$false
    $openButton.Enabled=$false
    $panelItem.Enabled=$false
    $arg='-NoLogo -NoProfile -MTA -ExecutionPolicy Bypass -File "'+(Join-Path $root 'Relay.ps1')+'" -StatusFile "'+$statusFile+'" -ParentProcessId '+$PID
    if($reset){$arg+=' -ResetPairing'}
    try {
        $info=New-RelayHiddenStartInfo $power $arg $root
        $info.RedirectStandardOutput=$true
        $info.RedirectStandardError=$true
        foreach($file in @($logOut,$logErr)){
            $script:workerStreams+= [IO.File]::Open($file,[IO.FileMode]::Create,[IO.FileAccess]::Write,[IO.FileShare]::ReadWrite)
        }
        $script:worker=[Diagnostics.Process]::Start($info)
        $script:workerCopies=@(
            $script:worker.StandardOutput.BaseStream.CopyToAsync($script:workerStreams[0])
            $script:worker.StandardError.BaseStream.CopyToAsync($script:workerStreams[1])
        )
    } catch {
        Stop-Worker
        $serviceLabel.Text='Nie udało się uruchomić serwera.'
        $serviceLabel.ForeColor=$red
        Message $_.Exception.Message
    }
}
function Read-Status {
    if ($script:worker -and $script:worker.HasExited) {
        if(!$script:workerExitReported) {
            $script:workerExitReported=$true
            $serviceLabel.Text='Serwer zatrzymany. Sprawdź diagnostykę.'
            $serviceLabel.ForeColor=$red
            $notify.Text='Relay Music - serwer zatrzymany'
            $copyPin.Enabled=$false
            $copyTail.Enabled=$false
            $copyLan.Enabled=$false
            $openButton.Enabled=$false
            $panelItem.Enabled=$false
        }
        return
    }
    if (!(Test-Path -LiteralPath $statusFile)) { return }
    try { $s=[IO.File]::ReadAllText($statusFile) | ConvertFrom-Json } catch { return }
    if (!$s -or $s.state -ne 'running') { return }
    $script:state=$s
    $serviceLabel.Text='Działa w tle • gotowy do połączenia'
    $serviceLabel.ForeColor=$green
    $notify.Text='Relay Music - działa w tle'
    $pinField.Text=[string]$s.pin
    $pairMode.Text=if($multiPair.Checked){"Sparowane przeglądarki: $($s.pairedCount) • wiele połączeń"}else{"Sparowane przeglądarki: $($s.pairedCount) • jedno połączenie"}
    $copyPin.Enabled=$true
    $openButton.Enabled=$true
    $panelItem.Enabled=$true
    $list=@($s.addresses | Where-Object { $_ -and $_.url })
    $sig=($list | ForEach-Object {$_.url+' '+$_.kind}) -join '|'
    if ($sig -ne $script:addressesSignature -or !$tailField.Text) {
        $script:addressesSignature=$sig
        $tail=$list | Where-Object {$_.kind -eq 'tailscale'} | Select-Object -First 1
        if ($tail) {
            $tailField.Text=$tail.url
            $copyTail.Enabled=$true
            $tailHelp.Text='Połącz iPhone z tym samym kontem Tailscale.'
            $tailHelp.ForeColor=$green
        } else {
            $tailField.Text='Brak połączenia'
            $copyTail.Enabled=$false
            $tailHelp.Text='Zainstaluj i włącz Tailscale na PC i iPhonie.'
            $tailHelp.ForeColor=$muted
        }
        $old=[string]$lanList.SelectedItem
        $lanList.Items.Clear()
        foreach($a in @($list | Where-Object {$_.kind -eq 'lan'})) {[void]$lanList.Items.Add([string]$a.url)}
        if($lanList.Items.Count -gt 0) {
            $idx=$lanList.Items.IndexOf($old)
            $lanList.SelectedIndex=if($idx -ge 0){$idx}else{0}
        }
        $copyLan.Enabled=($lanList.Items.Count -gt 0)
    }
}
function Copy-Text([string]$value) {
    if($value){try{[Windows.Forms.Clipboard]::SetText($value)}catch{Message 'Nie udało się skopiować.'}}
}
function Open-Panel {
    if($script:state){Start-Process "http://127.0.0.1:$($script:state.port)"}
}
function Exit-Relay {
    $script:exiting=$true
    [Windows.Forms.Application]::Exit()
}
$form.Add_FormClosing({param($sender,$event) if(!$script:exiting){$event.Cancel=$true;$form.Hide()}})
$notify.Add_DoubleClick({Open-Settings})
$settingsItem.Add_Click({Open-Settings})
$panelItem.Add_Click({Open-Panel})
$exitItem.Add_Click({Exit-Relay})
$startupItem.Add_Click({Set-Autostart (-not [IO.File]::Exists($startupFile))})
$auto.Add_CheckedChanged({if(!$script:syncingAuto){Set-Autostart $auto.Checked}})
$amwinArt.Add_CheckedChanged({
    try {
        if($amwinArt.Checked){[IO.File]::WriteAllText($amwinArtFlag,"enabled")}
        else{Remove-Item -LiteralPath $amwinArtFlag -Force -ErrorAction SilentlyContinue}
    } catch {Message "Nie można zapisać ustawienia okładek."}
})
$appleArt.Add_CheckedChanged({
    try {
        if($appleArt.Checked){[IO.File]::WriteAllText($appleArtFlag,"enabled")}
        else{Remove-Item -LiteralPath $appleArtFlag -Force}
    } catch {Message "Nie można zapisać ustawienia katalogu Apple."}
})
$script:syncingMulti=$false
$multiPair.Add_CheckedChanged({
    if($script:syncingMulti){return}
    try {
        if($multiPair.Checked){[IO.File]::WriteAllText($multiPairFlag,"enabled")}
        else{if([IO.File]::Exists($multiPairFlag)){[IO.File]::Delete($multiPairFlag)}}
        $pairMode.Text=if($multiPair.Checked){'Wiele parowań jest teraz dozwolone.'}else{'Pozostanie tylko ostatnio sparowane urządzenie.'}
    } catch {
        Message 'Nie można zapisać ustawienia połączeń.'
        $script:syncingMulti=$true
        try{$multiPair.Checked=[IO.File]::Exists($multiPairFlag)}finally{$script:syncingMulti=$false}
    }
})
$copyTail.Add_Click({Copy-Text $tailField.Text})
$copyLan.Add_Click({Copy-Text ([string]$lanList.SelectedItem)})
$copyPin.Add_Click({Copy-Text $pinField.Text})
$openButton.Add_Click({Open-Panel})
$retryButton.Add_Click({Start-Worker})
$resetButton.Add_Click({
    if([Windows.Forms.MessageBox]::Show('Rozłączyć wszystkie sparowane urządzenia?','Relay Music','YesNo','Question') -eq 'Yes'){Start-Worker $true}
})
$downloadButton.Add_Click({Start-Process 'https://tailscale.com/download'})
$firewallButton.Add_Click({
    if([Windows.Forms.MessageBox]::Show('Dodać reguły dla portu 8765, wyłącznie w prywatnej sieci lokalnej i na adapterze Tailscale? Windows poprosi o uprawnienia administratora.','Zapora Windows','YesNo','Question') -eq 'Yes'){
        try{Start-Process $power -Verb RunAs -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "'+(Join-Path $root 'Firewall.ps1')+'"')}catch{Message 'Anulowano lub nie udało się uruchomić konfiguracji zapory.'}
    }
})
$diagnosticButton.Add_Click({
    Start-Process (Join-Path $env:SystemRoot 'System32\cmd.exe') -ArgumentList ('/c ""'+(Join-Path $root 'Diagnostyka.cmd')+'""')
})
. (Join-Path $root 'Update-Tray.ps1')
$timer=[Windows.Forms.Timer]::new()
$timer.Interval=500
$timer.Add_Tick({
    if($showEvent.WaitOne(0)){Open-Settings}
    Read-Status
    Invoke-UpdateTick
})
try {
    Ensure-LaunchShortcut
    # Carry an existing opt-in forward to the new installation folder.
    if([IO.File]::Exists($startupFile)){Set-Autostart $true $false}else{Sync-AutostartUI}
    Start-Worker
    $timer.Start()
    if($ShowSettings){Open-Settings}
    [Windows.Forms.Application]::Run()
} finally {
    $timer.Stop();$timer.Dispose()
    Stop-Worker
    Stop-UpdateCheck
    $notify.Visible=$false
    $notify.Dispose()
    $menu.Dispose();$form.Dispose();$icon.Dispose()
    Remove-Item -LiteralPath $statusFile,"$statusFile.tmp" -Force -ErrorAction SilentlyContinue
    $showEvent.Dispose()
    $mutex.ReleaseMutex();$mutex.Dispose()
}
