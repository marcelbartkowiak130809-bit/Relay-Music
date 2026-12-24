# Optional Windows PowerShell test. Uses only a temporary folder, never real Relay settings.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$profileDir=Join-Path ([IO.Path]::GetTempPath()) ('RelayPairTest-'+[Guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $profileDir)
function New-Secret {
    $b=[byte[]]::new(32);$rng=[Security.Cryptography.RandomNumberGenerator]::Create()
    try{$rng.GetBytes($b)}finally{$rng.Dispose()}
    return [Convert]::ToBase64String($b).TrimEnd('=').Replace('+','-').Replace('/','_')
}
function Assert-True([bool]$value,[string]$message){if(!$value){throw $message}}
try{
    . (Join-Path $root 'Pairing.ps1')
    $legacy=New-Secret
    [IO.File]::WriteAllText($script:legacyPairingFile,$legacy)
    Initialize-Pairings $false
    Assert-True (Test-PairedAuthorization "Bearer $legacy") 'legacy migration failed'
    $first=New-RelayPair
    Assert-True (!(Test-PairedAuthorization "Bearer $legacy")) 'legacy key not revoked'
    Assert-True (Test-PairedAuthorization "Bearer $first") 'first pairing rejected'
    $second=New-RelayPair
    Assert-True (!(Test-PairedAuthorization "Bearer $first")) 'new single pairing did not revoke previous'
    Assert-True (Test-PairedAuthorization "Bearer $second") 'second pairing rejected'
    [IO.File]::WriteAllText($script:multiPairFlag,'enabled')
    $third=New-RelayPair
    Assert-True (Test-PairedAuthorization "Bearer $second") 'multi mode revoked existing pairing'
    Assert-True (Test-PairedAuthorization "Bearer $third") 'multi mode rejected newer pairing'
    Initialize-Pairings $false
    Assert-True (Test-PairedAuthorization "Bearer $second") 'pairing did not persist'
    [IO.File]::Delete($script:multiPairFlag)
    Assert-True (!(Test-PairedAuthorization "Bearer $second")) 'single mode did not revoke older pairing'
    Assert-True (Test-PairedAuthorization "Bearer $third") 'single mode did not retain newest pairing'
    Remove-RelayPair "Bearer $third"
    Assert-True (!(Test-PairedAuthorization "Bearer $third")) 'explicit unpair failed'
    $fourth=New-RelayPair
    Initialize-Pairings $true
    Assert-True (!(Test-PairedAuthorization "Bearer $fourth")) 'reset did not revoke every pairing'
    Write-Host 'PASS migration, single, multi, persistence, unpair, reset.'
}finally{Remove-Item -LiteralPath $profileDir -Recurse -Force}
