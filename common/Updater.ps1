# Update only from this package's configured public GitHub repository.
# No credentials, silent elevation, or arbitrary shell commands are used.
param(
    [ValidateSet('Check','Install')][string]$Mode='Check',
    [Parameter(Mandatory=$true)][string]$ResultFile,
    [int]$ParentProcessId=0,
    [string]$ExpectedVersion=''
)
$ErrorActionPreference='Stop'
$root=$PSScriptRoot
$installRoot=Split-Path $root -Parent
. (Join-Path $root 'Background.ps1')
$profileDir=Join-Path $env:LOCALAPPDATA 'RelayMusic'
$power=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$stage=$null
$backup=$null
$handoff=$false
$rolledBack=$false
$cfg=$null
function Write-Result($obj){
    $temp="$ResultFile.tmp"
    [IO.File]::WriteAllText($temp,($obj|ConvertTo-Json -Compress -Depth 4),[Text.UTF8Encoding]::new($false))
    if([IO.File]::Exists($ResultFile)){
        [IO.File]::Replace($temp,$ResultFile,[System.Management.Automation.Language.NullString]::Value)
    }else{[IO.File]::Move($temp,$ResultFile)}
}
function Test-GitHubUri([Uri]$uri,[string[]]$hosts){
    return ($uri.IsAbsoluteUri -and $uri.Scheme -ceq 'https' -and $uri.IsDefaultPort -and !$uri.UserInfo -and $uri.DnsSafeHost.ToLowerInvariant() -in $hosts)
}
function Read-GitHubBytes([Uri]$uri,[int]$limit,[string[]]$hosts,[string]$accept){
    # Manually follow only HTTPS redirects to GitHub-owned release hosts.
    for($i=0;$i -lt 6;$i++){
        if(!(Test-GitHubUri $uri $hosts)){throw 'Untrusted update URL.'}
        $request=[Net.HttpWebRequest]::Create($uri)
        $request.Method='GET';$request.AllowAutoRedirect=$false
        $request.UserAgent='RelayMusic-Updater/1.0'
        $request.Accept=$accept;$request.Timeout=15000;$request.ReadWriteTimeout=12000
        if($uri.DnsSafeHost -eq 'api.github.com'){$request.Headers['X-GitHub-Api-Version']='2022-11-28'}
        $response=$null;$stream=$null;$mem=$null
        try{
            $response=$request.GetResponse()
            $status=[int]$response.StatusCode
            if($status -in 301,302,303,307,308){
                $next=$response.Headers['Location']
                if(!$next){throw 'Update redirect has no destination.'}
                $uri=[Uri]::new($uri,$next);continue
            }
            if($status -ne 200){throw "Update server HTTP $status."}
            if($response.ContentLength -gt $limit){throw 'Update response is too large.'}
            $stream=$response.GetResponseStream();$mem=[IO.MemoryStream]::new()
            $buffer=[byte[]]::new(65536);$deadline=[DateTime]::UtcNow.AddMinutes(2)
            while(($n=$stream.Read($buffer,0,$buffer.Length)) -gt 0){
                if($mem.Length+$n -gt $limit -or [DateTime]::UtcNow -gt $deadline){throw 'Update download exceeded limits.'}
                $mem.Write($buffer,0,$n)
            }
            return ,$mem.ToArray()
        }finally{
            if($mem){$mem.Dispose()}
            if($stream){$stream.Dispose()}
            if($response){$response.Dispose()}
        }
    }
    throw 'Too many update redirects.'
}
function Get-LatestRelease {
    $repo=[string]$cfg.repository;$lang=[string]$cfg.language
    $api=[Uri]("https://api.github.com/repos/$repo/releases/latest")
    $raw=Read-GitHubBytes $api 2097152 @('api.github.com') 'application/vnd.github+json'
    $release=[Text.Encoding]::UTF8.GetString($raw)|ConvertFrom-Json
    if($release.draft -or $release.prerelease -or [string]$release.tag_name -cnotmatch '^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'){
        throw 'No stable compatible release.'
    }
    $version=([string]$release.tag_name).Substring(1)
    if([version]$version -le [version]$cfg.version){return @{available=$false;version=$version}}
    $assetName="Relay-Music-v$version-$lang.zip"
    $asset=@($release.assets|Where-Object {$_.name -ceq $assetName -and $_.state -eq 'uploaded'})
    if($asset.Count -ne 1 -or $asset[0].size -le 0 -or $asset[0].size -gt 33554432){throw 'Compatible release asset is missing or invalid.'}
    $zipUrl="https://github.com/$repo/releases/download/v$version/$assetName"
    if([string]$asset[0].browser_download_url -ne $zipUrl){throw 'Unexpected release asset location.'}
    $digest=[string]$asset[0].digest
    $expectedHash=''
    if($digest -cmatch '^sha256:([a-fA-F0-9]{64})$'){$expectedHash=$Matches[1].ToLowerInvariant()}
    $sumName="$assetName.sha256"
    $sum=@($release.assets|Where-Object {$_.name -ceq $sumName -and $_.state -eq 'uploaded'})
    $sumUrl="https://github.com/$repo/releases/download/v$version/$sumName"
    if($sum.Count -eq 1 -and $sum[0].size -le 2048 -and [string]$sum[0].browser_download_url -eq $sumUrl){
        $checksumUrl=$sumUrl
    }else{$checksumUrl=''}
    if(!$expectedHash -and !$checksumUrl){throw 'Release has no SHA-256 checksum.'}
    return @{available=$true;version=$version;zipUrl=$zipUrl;size=[int]$asset[0].size;hash=$expectedHash;checksumUrl=$checksumUrl;assetName=$assetName}
}
function Get-VerifiedArchive($release){
    $hosts=@('github.com','release-assets.githubusercontent.com','objects.githubusercontent.com','github-releases.githubusercontent.com','github-cloud.githubusercontent.com')
    $expected=[string]$release.hash
    if($release.checksumUrl){
        $sumBytes=Read-GitHubBytes ([Uri]$release.checksumUrl) 2048 $hosts 'application/octet-stream'
        $sumText=[Text.Encoding]::ASCII.GetString($sumBytes).Trim()
        if($sumText -cnotmatch '^([a-fA-F0-9]{64})(?:[ \t]+\*?([^\r\n]+))?$'){throw 'Invalid SHA-256 checksum file.'}
        $sumHash=$Matches[1].ToLowerInvariant()
        if($Matches[2] -and $Matches[2] -cne $release.assetName){throw 'Checksum names a different file.'}
        if($expected -and $expected -cne $sumHash){throw 'GitHub digest and checksum disagree.'}
        $expected=$sumHash
    }
    $bytes=Read-GitHubBytes ([Uri]$release.zipUrl) 33554432 $hosts 'application/octet-stream'
    if($bytes.Length -ne $release.size){throw 'Update size does not match release information.'}
    $sha=[Security.Cryptography.SHA256]::Create()
    try{$actual=([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
    if($actual -cne $expected){throw 'Update checksum verification failed.'}
    return ,$bytes
}
function Expand-VerifiedPackage([byte[]]$bytes,[string]$dest,[string]$version){
    Add-Type -AssemblyName System.IO.Compression
    $mem=[IO.MemoryStream]::new($bytes,$false)
    $zip=$null;$seen=@{};$total=0
    try{
        $zip=[IO.Compression.ZipArchive]::new($mem,[IO.Compression.ZipArchiveMode]::Read)
        if($zip.Entries.Count -gt 256){throw 'Too many archive entries.'}
        foreach($entry in $zip.Entries){
            $name=$entry.FullName
            if($name.EndsWith('/')){continue}
            if($name -ceq 'Relay-Music/Start-Relay.cmd'){continue}
            if(!$name.StartsWith('Relay-Music/app/',[StringComparison]::Ordinal)){throw 'Unexpected package layout.'}
            $rel=$name.Substring('Relay-Music/app/'.Length)
            if(!$rel -or $rel.Length -gt 200 -or $rel -match '[\\:*?"<>|\x00-\x1f]'){throw 'Unsafe archive path.'}
            foreach($part in $rel.Split('/')){
                if(!$part -or $part -in '.','..' -or $part.EndsWith('.') -or $part.EndsWith(' ') -or $part -match '^(?i:con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)'){throw 'Unsafe archive filename.'}
            }
            if($seen.ContainsKey($rel)){throw 'Duplicate archive entry.'}
            $seen[$rel]=$true
            $total+=$entry.Length
            if($total -gt 67108864 -or $entry.Length -gt 20971520){throw 'Extracted package exceeds limits.'}
            $target=Join-Path $dest ($rel.Replace('/','\'))
            $full=[IO.Path]::GetFullPath($target)
            if(!$full.StartsWith(([IO.Path]::GetFullPath($dest)+'\'),[StringComparison]::OrdinalIgnoreCase)){throw 'Archive path escaped staging folder.'}
            [void](New-Item -ItemType Directory -Force -Path (Split-Path $full -Parent))
            $input=$entry.Open()
            $output=[IO.File]::Open($full,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
            try{
                $buffer=[byte[]]::new(32768);$written=0
                while(($n=$input.Read($buffer,0,$buffer.Length)) -gt 0){
                    $written+=$n
                    if($written -gt $entry.Length){throw 'Archive entry is larger than advertised.'}
                    $output.Write($buffer,0,$n)
                }
                if($written -ne $entry.Length){throw 'Truncated archive entry.'}
            }finally{$output.Dispose();$input.Dispose()}
        }
    }finally{if($zip){$zip.Dispose()};$mem.Dispose()}
    foreach($required in @('Relay-Tray.ps1','Relay.ps1','Updater.ps1','Update-Tray.ps1','Background.ps1','Relay Music.exe','release.json','web/index.html','web/app.js')){
        if(![IO.File]::Exists((Join-Path $dest $required))){throw 'Update is missing required files.'}
    }
    $next=[IO.File]::ReadAllText((Join-Path $dest 'release.json'))|ConvertFrom-Json
    if([string]$next.repository -cne [string]$cfg.repository -or [string]$next.language -cne [string]$cfg.language -or [string]$next.version -cne $version){throw 'Update source, version, or language does not match.'}
}
function Start-RelayTray {
    $target=Join-Path $installRoot 'app\Relay-Tray.ps1'
    $args='-NoLogo -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "'+$target+'"'
    return Start-RelayHiddenProcess $power $args $installRoot
}
try{
    $cfg=[IO.File]::ReadAllText((Join-Path $root 'release.json'))|ConvertFrom-Json
    if([string]$cfg.repository -cnotmatch '^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}$' -or $cfg.language -cnotin @('EN','PL') -or [string]$cfg.version -cnotmatch '^\d+\.\d+\.\d+$'){throw 'Update source is not configured.'}
    try{[Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12}catch{}
    $release=Get-LatestRelease
    if($Mode -eq 'Check'){
        Write-Result @{state=if($release.available){'available'}else{'current'};version=$release.version}
        return
    }
    if(!$release.available -or $release.version -cne $ExpectedVersion){throw 'The available release changed. Check again.'}
    if(!(Test-Path -LiteralPath (Join-Path $installRoot 'Start-Relay.cmd')) -or (Split-Path $root -Leaf) -cne 'app'){throw 'Use the extracted release layout for updates.'}
    if((Get-Item -LiteralPath $root).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'App folder cannot be a symbolic link.'}
    $parent=Get-Process -Id $ParentProcessId -ErrorAction Stop
    $id=[Guid]::NewGuid().ToString('N')
    $stage=Join-Path $installRoot ".relay-update-$id"
    [void](New-Item -ItemType Directory -Path $stage)
    $newApp=Join-Path $stage 'app'
    [void](New-Item -ItemType Directory -Path $newApp)
    Write-Result @{state='downloading';version=$release.version}
    $bytes=Get-VerifiedArchive $release
    Expand-VerifiedPackage $bytes $newApp $release.version
    $commit=Join-Path $stage 'install-approved'
    Write-Result @{state='ready';version=$release.version;commit=$commit}
    # The tray writes the one-time handoff flag only after explicit approval or
    # a previously enabled automatic-install setting, then exits normally.
    $deadline=[DateTime]::UtcNow.AddSeconds(35)
    while(![IO.File]::Exists($commit) -and !$parent.HasExited -and [DateTime]::UtcNow -lt $deadline){Start-Sleep -Milliseconds 200}
    if(![IO.File]::Exists($commit)){throw 'Update handoff was cancelled.'}
    $handoff=$true
    if(!$parent.WaitForExit(30000)){throw 'Relay did not exit for update.'}
    # Both folders are on the same volume. The old app is retained until the
    # new tray's worker reports running, otherwise restore the previous app.
    $backup=Join-Path $installRoot ".relay-backup-$id"
    [IO.Directory]::Move($root,$backup)
    try{
        [IO.Directory]::Move($newApp,$root)
        $process=Start-RelayTray
        $status=Join-Path $profileDir ("tray-"+$process.Id+".json")
        $deadline=[DateTime]::UtcNow.AddSeconds(20);$ok=$false
        while(!$process.HasExited -and [DateTime]::UtcNow -lt $deadline){
            if([IO.File]::Exists($status)){
                try{$state=[IO.File]::ReadAllText($status)|ConvertFrom-Json;if($state.state -eq 'running' -and $state.version -eq $release.version){$ok=$true;break}}catch{}
            }
            Start-Sleep -Milliseconds 300
        }
        if(!$ok){
            try{if(!$process.HasExited){$process.Kill();[void]$process.WaitForExit(5000)}}catch{}
            Start-Sleep -Milliseconds 700
            throw 'Updated Relay did not start successfully.'
        }
        # Updater may still have the previous script loaded from backup.
        try{Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction Stop}catch{}
        $backup=$null
        Write-Result @{state='installed';version=$release.version}
    }catch{
        $failure=$_.Exception.Message
        if([IO.Directory]::Exists($root)){[IO.Directory]::Move($root,(Join-Path $stage 'failed-app'))}
        if([IO.Directory]::Exists($backup)){[IO.Directory]::Move($backup,$root);$backup=$null}
        $rolledBack=$true
        [IO.File]::WriteAllText((Join-Path $profileDir 'update-failed-version'),$release.version)
        [void](Start-RelayTray)
        throw $failure
    }
}catch{
    try{Write-Result @{state='error';message=$_.Exception.Message}}catch{}
    if($handoff -and !$rolledBack -and [IO.Directory]::Exists($root)){
        try{[void](Start-RelayTray)}catch{}
    }
    if($handoff){
        try{Add-Type -AssemblyName System.Windows.Forms;[void][Windows.Forms.MessageBox]::Show("Update failed. Previous version was retained if possible. " + $_.Exception.Message,'Relay Music','OK','Warning')}catch{}
    }
}finally{
    if($stage -and [IO.Directory]::Exists($stage)){try{Remove-Item -LiteralPath $stage -Recurse -Force}catch{}}
}
