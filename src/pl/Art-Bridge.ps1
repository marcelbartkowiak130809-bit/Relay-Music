# Optional artwork-only fallbacks: existing AMWin-RP log URL or public Apple
# catalog metadata. Both are off until explicitly enabled. Never download audio.
$script:amwinArtFlag=Join-Path $profileDir 'amwin-art-enabled'
$script:appleArtFlag=Join-Path $profileDir 'apple-art-enabled'
$script:amwinArtStatus='not checked'
$script:appleArtStatus='not checked'
$script:appleArtLastKey=''
$script:appleArtLastAt=[DateTime]::MinValue
function Test-AppleArtEnabled {return [IO.File]::Exists($script:appleArtFlag)}
function Test-AmwinArtEnabled { return [IO.File]::Exists($script:amwinArtFlag) }
function Normalize-ArtText([string]$text) {
    $text=[regex]::Replace($text,'[\u200B-\u200F\u202A-\u202E]','')
    return ([regex]::Replace($text.Trim(),'\s+',' ')).ToLowerInvariant()
}
function Get-AmwinArtworkUrl($props) {
    if(!(Test-AmwinArtEnabled)){return $null}
    $dir=Join-Path $env:LOCALAPPDATA 'AMWin-RichPresence'
    if(!(Test-Path -LiteralPath $dir)){$script:amwinArtStatus='brak folderu logow';return $null}
    $title=[string]$props.Title
    $artist=[string]$props.Artist
    $album=[string]$props.AlbumTitle
    if(!$album -and $artist -match '^(.+?) \u2014 (.+)$'){$artist=$Matches[1];$album=$Matches[2]}
    if(!$title -or !$artist){return $null}
    $prefix=Normalize-ArtText ("$title by $artist on ")
    $albumNormalized=Normalize-ArtText $album
    $files=@(Get-ChildItem -LiteralPath $dir -File -Filter '*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 3)
    $script:amwinArtStatus=if($files.Count){'brak zgodnego wpisu z adresem okladki'}else{'brak logow'}
    foreach($file in $files) {
        try {
            $lines=@(Get-Content -LiteralPath $file.FullName -Encoding UTF8 -Tail 1200 -ErrorAction Stop)
            for($i=$lines.Count-1;$i -ge 0;$i--) {
                if($lines[$i] -notmatch '\[AppleMusicInfo\]\s*(.+)$'){continue}
                $info=Normalize-ArtText $Matches[1]
                # Match title, artist and (when known) release, not an arbitrary previous track.
                if(!$info.StartsWith($prefix+' ')){continue}
                $recordAlbum=$info.Substring($prefix.Length).Trim()
                if($albumNormalized -and $recordAlbum -ne $albumNormalized){continue}
                for($j=$i+1;$j -lt [Math]::Min($i+12,$lines.Count);$j++) {
                    if($lines[$j] -match '\[AppleMusicInfo\]'){break}
                    if($lines[$j] -match 'Album art:\s*(https://\S+)') {
                        $uri=$null
                        if(![Uri]::TryCreate($Matches[1],[UriKind]::Absolute,[ref]$uri)){continue}
                        $hostName=$uri.DnsSafeHost.ToLowerInvariant()
                        $trusted=($hostName.EndsWith('.mzstatic.com') -or $hostName -eq 'lastfm.freetls.fastly.net' -or $hostName -eq 'lastfm-img2.akamaized.net')
                        if($uri.Scheme -eq 'https' -and $uri.IsDefaultPort -and !$uri.UserInfo -and $trusted -and $uri.AbsolutePath -match '(?i)\.(jpg|jpeg|png|webp|gif)$') {
                            $script:amwinArtStatus='znaleziono adres okladki'
                            return $uri
                        }
                    }
                }
            }
        } catch {}
    }
    return $null
}
function Test-ImageUrl([Uri]$uri,[bool]$allowLastFm=$false) {
    if(!$uri -or !$uri.IsAbsoluteUri -or $uri.Scheme -ne 'https' -or !$uri.IsDefaultPort -or $uri.UserInfo){return $false}
    $hostname=$uri.DnsSafeHost.ToLowerInvariant()
    $trusted=$hostname.EndsWith('.mzstatic.com') -or ($allowLastFm -and $hostname -in @('lastfm.freetls.fastly.net','lastfm-img2.akamaized.net'))
    return ($trusted -and $uri.AbsolutePath -match '(?i)\.(jpg|jpeg|png|webp|gif)$')
}
function Read-BoundedArtWeb([Uri]$uri,[int]$limit,[string[]]$types) {
    $response=$null;$stream=$null;$mem=$null
    try {
        # Only the caller's validated HTTPS catalog/image URL; never follow redirects.
        try{[Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12}catch{}
        $req=[Net.HttpWebRequest]::Create($uri)
        $req.Method='GET';$req.AllowAutoRedirect=$false
        $req.Timeout=3500;$req.ReadWriteTimeout=1700
        $req.UserAgent='RelayMusic/0.2.4'
        $response=$req.GetResponse()
        if([int]$response.StatusCode -ne 200){throw 'HTTP response not OK'}
        $mime=([string]$response.ContentType).Split(';')[0].Trim().ToLowerInvariant()
        if($mime -notin $types){throw 'Unexpected content type'}
        if($response.ContentLength -gt $limit){throw 'Response exceeds limit'}
        $stream=$response.GetResponseStream()
        $mem=[IO.MemoryStream]::new()
        $buffer=[byte[]]::new(32768)
        $deadline=[DateTime]::UtcNow.AddSeconds(5)
        while(($n=$stream.Read($buffer,0,$buffer.Length)) -gt 0) {
            if([DateTime]::UtcNow -gt $deadline){throw 'Response timeout'}
            if($mem.Length+$n -gt $limit){throw 'Response exceeds limit'}
            $mem.Write($buffer,0,$n)
        }
        if($mem.Length -lt 4){throw 'Empty response'}
        return @{bytes=$mem.ToArray();mime=$mime}
    } finally {
        if($mem){$mem.Dispose()}
        if($stream){$stream.Dispose()}
        if($response){$response.Dispose()}
    }
}
function Read-AmwinArtwork($props) {
    $uri=Get-AmwinArtworkUrl $props
    if(!$uri -or !(Test-ImageUrl $uri $true)){return $null}
    try {
        $found=Read-BoundedArtWeb $uri 8388608 @('image/jpeg','image/png','image/webp','image/gif')
        return $found
    }catch{$script:amwinArtStatus='nie udalo sie pobrac obrazu';return $null}
}

# Apple Search API: send track metadata only when the user has opted in.
# Choose exact song, artist AND album so an alternate release cannot replace its cover.
# Only image bytes from Apple's CDN are read, never previewUrl or audio.
function Normalize-Release([string]$value){
    $v=Normalize-ArtText $value
    return ($v -replace '\s+[-–—]\s+(single|ep)$','')
}
function Get-AppleArtCandidate($rows,$props) {
    $title=Normalize-ArtText ([string]$props.Title)
    $artistText=[string]$props.Artist
    $albumText=[string]$props.AlbumTitle
    if(!$albumText -and $artistText -match '^(.+?) \u2014 (.+)$'){$artistText=$Matches[1];$albumText=$Matches[2]}
    $artist=Normalize-ArtText $artistText
    $album=Normalize-Release $albumText
    if(!$title -or !$artist){return $null}
    $candidates=@()
    foreach($r in @($rows)){
        if($r.wrapperType -ne 'track' -or $r.kind -ne 'song'){continue}
        if((Normalize-ArtText ([string]$r.trackName)) -cne $title -or (Normalize-ArtText ([string]$r.artistName)) -cne $artist){continue}
        if($album -and (Normalize-Release ([string]$r.collectionName)) -cne $album){continue}
        $uri=$null
        if(![Uri]::TryCreate([string]$r.artworkUrl100,[UriKind]::Absolute,[ref]$uri) -or !(Test-ImageUrl $uri)){continue}
        $link=$null
        foreach($candidateLink in @($r.collectionViewUrl,$r.trackViewUrl)){
            $candidateUri=$null
            if([Uri]::TryCreate([string]$candidateLink,[UriKind]::Absolute,[ref]$candidateUri) -and $candidateUri.Scheme -eq 'https' -and $candidateUri.IsDefaultPort -and !$candidateUri.UserInfo -and $candidateUri.DnsSafeHost -in @('music.apple.com','itunes.apple.com')){
                $link=$candidateUri.AbsoluteUri;break
            }
        }
        if(!$link){continue}
        # Preserve the exact URL from Apple (no guessed artist/album artwork).
        $candidates+=@{uri=$uri;link=$link}
    }
    if(!($candidates.Count)){return $null}
    # If multiple different covers match (e.g. unknown album), leave the placeholder.
    $unique=@($candidates | ForEach-Object {$_.uri.AbsoluteUri} | Select-Object -Unique)
    if($unique.Count -gt 1){return $null}
    return $candidates[0]
}
function Read-AppleCatalogArtwork($props) {
    if(!(Test-AppleArtEnabled)){return $null}
    $key=Get-TrackKey $props
    if($key -eq $script:appleArtLastKey -and ([DateTime]::UtcNow-$script:appleArtLastAt).TotalSeconds -lt 45){
        return $null
    }
    $script:appleArtLastKey=$key;$script:appleArtLastAt=[DateTime]::UtcNow
    $title=[string]$props.Title;$artist=[string]$props.Artist;$album=[string]$props.AlbumTitle
    if(!$album -and $artist -match '^(.+?) \u2014 (.+)$'){$artist=$Matches[1];$album=$Matches[2]}
    if(!$title -or !$artist){$script:appleArtStatus='brak metadanych';return $null}
    $term=("$title $artist").Trim()
    if($term.Length -gt 200){$term=$term.Substring(0,200)}
    $region='US'
    try{$region=[Globalization.RegionInfo]::CurrentRegion.TwoLetterISORegionName.ToUpperInvariant()}catch{}
    if($region -notmatch '^[A-Z]{2}$'){$region='US'}
    $script:appleArtStatus='brak zgodnego wydania w katalogu'
    foreach($country in @(@($region,'US') | Select-Object -Unique)) {
        try {
            $uri=[Uri]("https://itunes.apple.com/search?term="+[Uri]::EscapeDataString($term)+"&entity=song&country=$country&limit=35")
            $raw=Read-BoundedArtWeb $uri 2097152 @('application/json','text/javascript','application/javascript','text/plain')
            $json=[Text.Encoding]::UTF8.GetString($raw.bytes) | ConvertFrom-Json
            $candidate=Get-AppleArtCandidate $json.results $props
            if(!$candidate){continue}
            # Try a larger square rendition, then the original 100px image.
            $large=[Uri]($candidate.uri.AbsoluteUri -replace '/100x100bb\.(jpg|png)$','/600x600bb.$1')
            foreach($imageUri in @(@($large,$candidate.uri) | Select-Object -Unique)){
                if(!(Test-ImageUrl $imageUri)){continue}
                try {
                    $result=Read-BoundedArtWeb $imageUri 8388608 @('image/jpeg','image/png','image/webp','image/gif')
                    $script:appleArtStatus='ok'
                    $result.link=$candidate.link
                    return $result
                }catch{$script:appleArtStatus='obraz niedostepny'}
            }
        }catch{$script:appleArtStatus='blad polaczenia z katalogiem'}
    }
    return $null
}
