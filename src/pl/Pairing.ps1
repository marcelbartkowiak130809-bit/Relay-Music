# A distinct random bearer credential for each pairing; persist only SHA-256 hashes.
# Single-pair mode is the default. The tray setting is local to the Windows account.
$script:pairingFile=Join-Path $profileDir 'pairing-sessions.json'
$script:legacyPairingFile=Join-Path $profileDir 'pairing.key'
$script:multiPairFlag=Join-Path $profileDir 'allow-multiple-pairings'
$script:pairHashes=@()
function Test-MultiplePairings {return [IO.File]::Exists($script:multiPairFlag)}
function Get-PairHash([string]$token) {
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($token)))).Replace('-','').ToLowerInvariant()}
    finally{$sha.Dispose()}
}
function Save-Pairings([string[]]$hashes) {
    $valid=@($hashes | Where-Object {$_ -cmatch '^[0-9a-f]{64}$'})
    $json=ConvertTo-Json -InputObject @{version=1;hashes=@($valid)} -Compress
    $temp=$script:pairingFile+'.'+$PID+'.tmp'
    try {
        [IO.File]::WriteAllText($temp,$json,[Text.UTF8Encoding]::new($false))
        if([IO.File]::Exists($script:pairingFile)){[IO.File]::Replace($temp,$script:pairingFile,[System.Management.Automation.Language.NullString]::Value)}
        else{[IO.File]::Move($temp,$script:pairingFile)}
        # Do not authorize a new credential until its revocation state is saved.
        $script:pairHashes=@($valid)
    }finally{
        if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}
    }
}
function Sync-PairingPolicy {
    if(!(Test-MultiplePairings) -and $script:pairHashes.Count -gt 1){
        Save-Pairings @($script:pairHashes[-1])
    }
}
function Initialize-Pairings([bool]$reset=$false) {
    if($reset){
        if([IO.File]::Exists($script:legacyPairingFile)){[IO.File]::Delete($script:legacyPairingFile)}
        if([IO.File]::Exists($script:pairingFile)){[IO.File]::Delete($script:pairingFile)}
        Save-Pairings @()
    }elseif([IO.File]::Exists($script:pairingFile)){
        $stored=[IO.File]::ReadAllText($script:pairingFile)|ConvertFrom-Json
        if($stored.version -ne 1 -or !$stored.PSObject.Properties['hashes']){throw 'Niepoprawny zapis parowania. Uzyj Reset parowania.'}
        $script:pairHashes=@($stored.hashes | Where-Object {$_ -cmatch '^[0-9a-f]{64}$'})
    }else{
        $old=@()
        if([IO.File]::Exists($script:legacyPairingFile)){
            $legacy=[IO.File]::ReadAllText($script:legacyPairingFile).Trim()
            if($legacy -cmatch '^[A-Za-z0-9_-]{43}$'){$old+=Get-PairHash $legacy}
        }
        Save-Pairings $old
        # The old shared credential is represented by its hash in the new store.
        if([IO.File]::Exists($script:legacyPairingFile)){try{[IO.File]::Delete($script:legacyPairingFile)}catch{}}
    }
    Sync-PairingPolicy
}
function New-RelayPair {
    $token=New-Secret
    $hash=Get-PairHash $token
    if(Test-MultiplePairings){
        # Limit the retained list to the 64 most recent browser pairings.
        $new=@($script:pairHashes | Select-Object -Last 63)+@($hash)
    }else{$new=@($hash)}
    Save-Pairings $new
    return $token
}
function Get-AuthorizationHash([string]$authorization) {
    if($authorization -cmatch '^Bearer ([A-Za-z0-9_-]{43})$'){return (Get-PairHash $Matches[1])}
    return $null
}
function Test-PairedAuthorization([string]$authorization) {
    Sync-PairingPolicy
    $hash=Get-AuthorizationHash $authorization
    return ($null -ne $hash -and $script:pairHashes -ccontains $hash)
}
function Remove-RelayPair([string]$authorization) {
    $hash=Get-AuthorizationHash $authorization
    if($hash -and $script:pairHashes -ccontains $hash){
        Save-Pairings @($script:pairHashes | Where-Object {$_ -cne $hash})
    }
}
