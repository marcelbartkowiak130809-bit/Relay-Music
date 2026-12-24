# Isolated test of automatic update state transitions. No networking, no real settings.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$repo=Split-Path $PSScriptRoot -Parent
$dir=Join-Path ([IO.Path]::GetTempPath()) ('RelayUpdateTest-'+[Guid]::NewGuid().ToString('N'))
$root=Join-Path $dir 'app'
[void](New-Item -ItemType Directory -Path $root)
[IO.File]::WriteAllText((Join-Path $root 'release.json'),'{"version":"0.2.6","language":"EN","repository":"test/relay"}')
$menu=[Windows.Forms.ContextMenuStrip]::new()
[void]$menu.Items.Add('Exit')
$form=[Windows.Forms.Form]::new()
$notify=[Windows.Forms.NotifyIcon]::new()
$small=[Drawing.Font]::new('Segoe UI',9)
$accent=[Drawing.Color]::Purple
$text=[Drawing.Color]::White
$power='powershell.exe'
$script:jobs=@()
$script:messages=@()
function Add-Label($caption,$x,$y,$w,$h,$font,$color){
    $l=[Windows.Forms.Label]::new();$l.Text=$caption;$form.Controls.Add($l);return $l
}
function Start-RelayHiddenProcess($exe,$arguments,$directory){
    $script:jobs+= $arguments
    $p=[pscustomobject]@{HasExited=$false}
    $p | Add-Member -MemberType ScriptMethod -Name Dispose -Value {}
    return $p
}
function Message([string]$m){$script:messages+=$m}
function Assert-True([bool]$v,[string]$m){if(!$v){throw $m}}
function Complete-Check($response){
    [IO.File]::WriteAllText($script:updateResult,($response|ConvertTo-Json -Compress))
    $script:updateProcess.HasExited=$true
    Invoke-UpdateTick
}
try {
    . (Join-Path $repo 'common\Update-Tray.ps1')
    function Show-UpdateNotice([string]$message){$script:messages+=$message}
    Assert-True (!$autoUpdateCheck.Checked) 'Default must not enable auto-install'
    Assert-True ($script:updateIntervalMinutes -eq 240) 'Four-hour interval mismatch'
    Assert-True ($form.Controls.Contains($autoUpdateCheck)) 'Auto checkbox missing from settings'
    Assert-True ($menu.Items.Count -eq 3) 'Tray should contain only manual update item'
    $autoUpdateCheck.Checked=$true
    Assert-True ($autoUpdateCheck.Checked -and [IO.File]::Exists($script:updateFlag)) 'Auto setting not persisted by checkbox'
    $script:syncingAutoUpdate=$true
    $autoUpdateCheck.Checked=$false
    $script:syncingAutoUpdate=$false
    Sync-AutoUpdateUI
    Assert-True ($autoUpdateCheck.Checked) 'Persisted setting not restored'
    Assert-True ($script:jobs.Count -eq 0) 'Toggling should not trigger a check'
    Invoke-UpdateTick
    Assert-True ($script:jobs.Count -eq 1 -and $script:jobs[0] -match '-Mode Check') 'Startup check did not run'
    Complete-Check @{state='current';version='0.2.6'}
    Assert-True ($updateStatusLabel.Text -match 'Up to date') 'Current status not visible'
    $script:updateLastCheck=[DateTime]::UtcNow.AddMinutes(-60)
    Invoke-UpdateTick
    Assert-True ($script:jobs.Count -eq 1) 'Checked too soon'
    $script:updateLastCheck=[DateTime]::UtcNow.AddMinutes(-241)
    Invoke-UpdateTick
    Assert-True ($script:jobs.Count -eq 2) 'Scheduled check did not run'
    Complete-Check @{state='available';version='0.2.7'}
    Assert-True ($script:jobs.Count -eq 3 -and $script:jobs[2] -match '-Mode Install -ResultFile' -and $script:jobs[2] -match '-ExpectedVersion 0.2.7') 'Available version not automatically installed'
    Assert-True (!$autoUpdateCheck.Enabled) 'Setting should not toggle during install'
    $script:updateProcess.HasExited=$true
    [IO.File]::WriteAllText($script:updateResult,'{"state":"error","message":"test"}')
    Invoke-UpdateTick
    Assert-True ($autoUpdateCheck.Enabled) 'Toggle stuck disabled'
    $autoUpdateCheck.Checked=$false
    Assert-True (!$autoUpdateCheck.Checked -and ![IO.File]::Exists($script:updateFlag)) 'Disabling did not persist'
    Start-UpdateJob 'Check'
    Complete-Check @{state='available';version='0.2.7'}
    Assert-True ($script:jobs.Count -eq 4 -and !$script:updateProcess) 'Disabled setting still installed'
    $autoUpdateCheck.Checked=$true
    Start-UpdateJob 'Check'
    [IO.File]::WriteAllText($script:updateFailed,'0.2.7')
    Complete-Check @{state='available';version='0.2.7'}
    Assert-True ($script:jobs.Count -eq 5 -and !$script:updateProcess) 'Failed version retried automatically'
    Write-Host 'PASS settings checkbox, persistence, four-hour schedule, auto-install, disabled install and rollback skip.'
}finally{
    $notify.Dispose();$menu.Dispose();$form.Dispose();$small.Dispose()
    Remove-Item -LiteralPath $dir -Recurse -Force
}
