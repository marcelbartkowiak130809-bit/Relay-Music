# Optional, user-approved restrictive Windows Firewall rules. No router changes.
$ErrorActionPreference='Stop'
$program=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
try {
    $lanRule='RelayMusic_02_LAN'
    if (Get-NetFirewallRule -Name $lanRule -ErrorAction SilentlyContinue) { Remove-NetFirewallRule -Name $lanRule }
    New-NetFirewallRule -Name $lanRule -DisplayName 'Relay Music - prywatna siec LAN' -Direction Inbound -Action Allow -Protocol TCP -LocalPort 8765 -RemoteAddress LocalSubnet -Program $program -Profile Private -EdgeTraversalPolicy Block | Out-Null
    $aliases=@(Get-NetAdapter -ErrorAction Stop | Where-Object { $_.Name -match '(?i)tailscale' -or $_.InterfaceDescription -match '(?i)tailscale' } | Select-Object -ExpandProperty Name)
    if ($aliases.Count -gt 0) {
        $tsRule='RelayMusic_02_Tailscale'
        if (Get-NetFirewallRule -Name $tsRule -ErrorAction SilentlyContinue) { Remove-NetFirewallRule -Name $tsRule }
        New-NetFirewallRule -Name $tsRule -DisplayName 'Relay Music - Tailscale' -Direction Inbound -Action Allow -Protocol TCP -LocalPort 8765 -RemoteAddress '100.64.0.0/10' -InterfaceAlias $aliases -Program $program -Profile Any -EdgeTraversalPolicy Block | Out-Null
        Write-Host 'Reguly LAN i Tailscale zostaly dodane.' -ForegroundColor Green
    } else {
        Write-Host 'Dodano regule LAN. Po instalacji Tailscale uruchom ten przycisk ponownie.' -ForegroundColor Yellow
    }
} catch { Write-Host $_.Exception.Message -ForegroundColor Red }
Write-Host 'Nie przekierowuj portu 8765 w routerze.'
Read-Host 'Enter, aby zamknac'
