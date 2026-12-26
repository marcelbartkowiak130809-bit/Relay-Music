# Relay Music 0.2.7 - Windows PowerShell 5.1, Windows 10 1809+ / 11.
# Runs locally; optional public artwork lookup only. No account credentials or audio streaming.
param([int]$Port = 8765, [switch]$ResetPairing, [switch]$Diagnose, [string]$StatusFile, [int]$ParentProcessId = 0)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$web = Join-Path $root 'web'
$script:manager = $null
$script:artKey = ''
$script:artBytes = $null
$script:artMime = 'image/jpeg'
$script:pairFailures = 0
$script:pairWindow = [DateTime]::UtcNow
$script:version = '0.2.7'
try { $script:version=[string](([IO.File]::ReadAllText((Join-Path $root 'release.json')) | ConvertFrom-Json).version) } catch {}

if ($PSVersionTable.PSEdition -ne 'Desktop') {
    throw 'Uzyj Windows PowerShell (powershell.exe), nie PowerShell 7.'
}

function New-Secret {
    $b = [byte[]]::new(32)
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($b) } finally { $rng.Dispose() }
    return ([Convert]::ToBase64String($b).TrimEnd('=').Replace('+','-').Replace('/','_'))
}
function New-Pin {
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $b = [byte[]]::new(4)
        $rng.GetBytes($b)
        return ('{0:00000000}' -f ([BitConverter]::ToUInt32($b,0) % 100000000))
    } finally { $rng.Dispose() }
}
$profileDir = Join-Path $env:LOCALAPPDATA 'RelayMusic'
[void](New-Item -ItemType Directory -Force -Path $profileDir)
. (Join-Path $root 'Pairing.ps1')
# Diagnostics must not rewrite a live server's authorization store.
if(!$Diagnose){Initialize-Pairings ([bool]$ResetPairing)}
$script:pin = New-Pin
. (Join-Path $root 'Apple-UI.ps1')
. (Join-Path $root 'Music-App.ps1') 'PL'
. (Join-Path $root 'Art-Bridge.ps1')
$script:artSource=''
$script:artLink=''
$script:nativeArtSize='unknown'
$script:artTryKey=''
$script:nativeArtTryKey=''
$script:nativeArtTryAt=[DateTime]::MinValue
$script:nativeArtLastError=''
$script:artTryAt=[DateTime]::MinValue
$script:wasPlaying = $null
$script:resumedAt = $null
$script:seekOverride = $null
$script:artError = ''

# Native Windows media sessions. Select only the official Apple Music session.
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$script:managerType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType=WindowsRuntime]
$script:mediaType = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media.Control, ContentType=WindowsRuntime]
$script:streamType = $null
$script:repeatType = $null
try { $script:streamType = [Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType=WindowsRuntime] } catch {}
try { $script:repeatType = [Windows.Media.Playback.MediaPlaybackAutoRepeatMode, Windows.Media.Playback, ContentType=WindowsRuntime] } catch {}
$script:asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.IsGenericMethodDefinition -and
    $_.GetGenericArguments().Length -eq 1 -and $_.GetParameters().Length -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1
if (!$script:asTask) { throw 'Brak obslugi WinRT w systemie.' }
function Wait-WinRT($Operation, [Type]$ResultType,[int]$TimeoutMs=5000) {
    $task = $script:asTask.MakeGenericMethod($ResultType).Invoke($null,@($Operation))
    if (!$task.Wait($TimeoutMs)) { throw 'Windows nie odpowiedzial na czas.' }
    return $task.Result
}
function Wait-WinRTProgress($Operation,[Type]$ResultType,[Type]$ProgressType) {
    $method=[System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and $_.IsGenericMethodDefinition -and
        $_.GetGenericArguments().Length -eq 2 -and $_.GetParameters().Length -eq 1 -and
        $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperationWithProgress`2'
    } | Select-Object -First 1
    if(!$method){throw 'Brak obslugi operacji WinRT z postepem.'}
    $task=$method.MakeGenericMethod($ResultType,$ProgressType).Invoke($null,@($Operation))
    if(!$task.Wait(5000)){throw 'Windows nie odpowiedzial na czas.'}
    return $task.Result
}
function Get-AppleSession {
    if (!$script:manager) {
        $script:manager = Wait-WinRT ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType=WindowsRuntime]::RequestAsync()) $script:managerType
    }
    try {
        $current = $script:manager.GetCurrentSession()
        if ($current -and $current.SourceAppUserModelId -match 'apple.?music') { return $current }
        foreach ($s in $script:manager.GetSessions()) {
            if ($s.SourceAppUserModelId -match 'apple.?music') { return $s }
        }
        return $null
    } catch {
        $script:manager = $null
        throw
    }
}

# Optional Windows master output volume. No other application's media session is controlled.
$script:volumeAvailable = $false
try {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace RelayMusic {
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    class MMDeviceEnumeratorComObject {}
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceEnumerator {
        [PreserveSig] int EnumAudioEndpoints(int flow, uint mask, out IntPtr devices);
        [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IMMDevice device);
    }
    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDevice {
        [PreserveSig] int Activate(ref Guid iid, uint clsCtx, IntPtr args, [MarshalAs(UnmanagedType.IUnknown)] out object instance);
    }
    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioEndpointVolume {
        [PreserveSig] int RegisterControlChangeNotify(IntPtr callback);
        [PreserveSig] int UnregisterControlChangeNotify(IntPtr callback);
        [PreserveSig] int GetChannelCount(out uint count);
        [PreserveSig] int SetMasterVolumeLevel(float db, ref Guid context);
        [PreserveSig] int SetMasterVolumeLevelScalar(float value, ref Guid context);
        [PreserveSig] int GetMasterVolumeLevel(out float db);
        [PreserveSig] int GetMasterVolumeLevelScalar(out float value);
    }
    public static class Volume {
        public static float Read() { return Access(null); }
        public static void Set(float value) { Access(Math.Max(0, Math.Min(1, value))); }
        static float Access(float? value) {
            IMMDeviceEnumerator e=null;
            IMMDevice d=null;
            IAudioEndpointVolume v=null;
            object instance=null;
            try {
                e=(IMMDeviceEnumerator)new MMDeviceEnumeratorComObject();
                Marshal.ThrowExceptionForHR(e.GetDefaultAudioEndpoint(0,1,out d));
                Guid iid=typeof(IAudioEndpointVolume).GUID;
                Marshal.ThrowExceptionForHR(d.Activate(ref iid,23,IntPtr.Zero,out instance));
                v=(IAudioEndpointVolume)instance;
                if(value.HasValue) {
                    Guid context=Guid.Empty;
                    Marshal.ThrowExceptionForHR(v.SetMasterVolumeLevelScalar(value.Value,ref context));
                }
                float result;
                Marshal.ThrowExceptionForHR(v.GetMasterVolumeLevelScalar(out result));
                return result;
            } finally {
                if(instance!=null) Marshal.ReleaseComObject(instance);
                if(d!=null) Marshal.ReleaseComObject(d);
                if(e!=null) Marshal.ReleaseComObject(e);
            }
        }
    }
}
'@
    $script:volumeAvailable = $true
} catch { Write-Host 'Regulacja glosnosci niedostepna; pozostale funkcje beda dzialac.' -ForegroundColor Yellow }

function Get-Volume {
    if ($script:volumeAvailable) {
        try { return [Math]::Round([double][RelayMusic.Volume]::Read() * 100) } catch {}
    }
    return $null
}
function Get-Timeline($session, $info) {
    $tl = $session.GetTimelineProperties()
    $start = [double]$tl.StartTime.TotalSeconds
    $duration = [Math]::Max(0,[double]$tl.EndTime.TotalSeconds - $start)
    $position = [Math]::Max(0,[double]$tl.Position.TotalSeconds - $start)
    if ($duration -gt 0 -and [string]$info.PlaybackStatus -eq 'Playing') {
        $delta = ([DateTimeOffset]::UtcNow - $tl.LastUpdatedTime).TotalSeconds
        if ($script:resumedAt) { $delta = [Math]::Min($delta,([DateTime]::UtcNow-$script:resumedAt).TotalSeconds) }
        $rate = 1.0
        if ($null -ne $info.PlaybackRate -and $info.PlaybackRate -gt 0) { $rate = [double]$info.PlaybackRate }
        if ($delta -ge 0 -and $delta -lt 86400) { $position += $delta * $rate }
    }
    if ($duration -le 0) {
        try {
            $slider=Get-UISeekPattern
            if($slider -and $script:seekElement.Current.AutomationId -eq 'LCDScrubber') {
                $duration=[Math]::Max(0,[double]$slider.Current.Maximum-[double]$slider.Current.Minimum)
                $position=[Math]::Max(0,[double]$slider.Current.Value-[double]$slider.Current.Minimum)
                $start=0
            }
        } catch {}
    }
    if ($duration -gt 0) { $position = [Math]::Min($duration,$position) }
    return @{start=$start;duration=[Math]::Round($duration,2);position=[Math]::Round($position,2);
        min=[double]$tl.MinSeekTime.TotalSeconds;max=[double]$tl.MaxSeekTime.TotalSeconds}
}
function Get-TrackKey($p) {
    $raw = [Text.Encoding]::UTF8.GetBytes(([string]$p.Title + '|' + [string]$p.Artist + '|' + [string]$p.AlbumTitle))
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash($raw)).Replace('-','').ToLowerInvariant()) }
    finally { $sha.Dispose() }
}
function Get-State {
    $state = @{
        connected=$false;title='';artist='';album='';playing=$false;position=0;duration=0
        capabilities=@{previous=$false;next=$false;play=$false;seek=$false;shuffle=$false;repeat=$false}
        shuffle=$null;repeat=$null;volume=(Get-Volume);artKey='';message='Uruchom utwor w Apple Music na komputerze.'
        computer=$env:COMPUTERNAME;version=$script:version;multipleConnections=(Test-MultiplePairings)
    }
    $appState=Get-MusicAppState
    $state.appControl=$appState.appControl
    $state.appRunning=$appState.appRunning
    if($appState.appControl -and !$appState.appRunning){
        $state.message='Apple Music jest zamknięte. Uruchom je przyciskiem powyżej.'
        return $state
    }
    try {
        $s = Get-AppleSession
        if (!$s) { return $state }
        $info = $s.GetPlaybackInfo()
        $c = $info.Controls
        $p = Wait-WinRT ($s.TryGetMediaPropertiesAsync()) $script:mediaType
        $nowPlaying = ([string]$info.PlaybackStatus -eq 'Playing')
        if ($nowPlaying -and $script:wasPlaying -eq $false) { $script:resumedAt=[DateTime]::UtcNow }
        elseif (!$nowPlaying) { $script:resumedAt=$null }
        $script:wasPlaying=$nowPlaying
        try { $timeline = Get-Timeline $s $info } catch { $timeline = @{start=0;duration=0;position=0;min=0;max=0} }
        $state.connected = $true
        $state.title = [string]$p.Title
        $state.artist = [string]$p.Artist
        $state.album = [string]$p.AlbumTitle
        if (!$state.album -and $state.artist -match '^(.+?) — (.+)$') { $state.artist=$Matches[1];$state.album=$Matches[2] }
        $state.playing = ([string]$info.PlaybackStatus -eq 'Playing')
        $state.position = $timeline.position
        $trackKey = Get-TrackKey $p
        if($script:seekOverride -and $script:seekOverride.key -eq $trackKey -and ([DateTime]::UtcNow-$script:seekOverride.at).TotalSeconds -lt 2){
            $state.position=$script:seekOverride.pos + $(if($nowPlaying){([DateTime]::UtcNow-$script:seekOverride.at).TotalSeconds}else{0})
        }
        $state.duration = $timeline.duration
        $state.message = ''
        $state.capabilities = @{
            previous=[bool]$c.IsPreviousEnabled;next=[bool]$c.IsNextEnabled
            play=([bool]$c.IsPlayPauseToggleEnabled -or [bool]$c.IsPauseEnabled -or [bool]$c.IsPlayEnabled)
            seek=($timeline.duration -gt 0 -and ([bool]$c.IsPlaybackPositionEnabled -or $null -ne (Get-UISeekPattern)))
            shuffle=[bool]$c.IsShuffleEnabled;repeat=([bool]$c.IsRepeatEnabled -and $null -ne $script:repeatType)
        }
        if ($null -ne $info.IsShuffleActive) { $state.shuffle = [bool]$info.IsShuffleActive }
        if ($null -ne $info.AutoRepeatMode) { $state.repeat = [string]$info.AutoRepeatMode }
        if ($state.title) { $state.artKey = $trackKey }
        return $state
    } catch {
        $state.message = 'Windows nie zwrocil danych Apple Music. Sprobuj wlaczyc utwor.'
        return $state
    }
}
function Get-ImageMime([byte[]]$bytes,[string]$reported) {
    if($bytes.Length -ge 4) {
        if($bytes[0] -eq 137 -and $bytes[1] -eq 80 -and $bytes[2] -eq 78 -and $bytes[3] -eq 71){return 'image/png'}
        if($bytes[0] -eq 255 -and $bytes[1] -eq 216){return 'image/jpeg'}
        if([Text.Encoding]::ASCII.GetString($bytes,0,4) -eq 'GIF8'){return 'image/gif'}
        if($bytes.Length -ge 12 -and [Text.Encoding]::ASCII.GetString($bytes,8,4) -eq 'WEBP'){return 'image/webp'}
        if($bytes[0] -eq 66 -and $bytes[1] -eq 77){return 'image/bmp'}
    }
    return $null
}
# WinRT may project the derived interface without the inherited Size property.
# Read sequentially from the stream instead of rejecting unknown or zero Size.
function Get-ThumbnailSize($random) {
    try {
        $base=[Windows.Storage.Streams.IRandomAccessStream, Windows.Storage.Streams, ContentType=WindowsRuntime]
        $prop=$base.GetProperty('Size')
        if($prop){return $prop.GetValue($random,$null)}
    }catch{}
    try{if($null -ne $random.Size){return $random.Size}}catch{}
    return $null
}
function Get-ThumbnailInput($random) {
    try { return $random.GetInputStreamAt([uint64]0) } catch {}
    try {
        $base=[Windows.Storage.Streams.IRandomAccessStream, Windows.Storage.Streams, ContentType=WindowsRuntime]
        return $base.GetMethod('GetInputStreamAt').Invoke($random,@([uint64]0))
    }catch { return $random }
}
function Read-ThumbnailBytes($reference,[bool]$useDataReader) {
    $random=$null;$inputStream=$null;$stream=$null;$reader=$null;$mem=$null
    try {
        $random=Wait-WinRT ($reference.OpenReadAsync()) $script:streamType 1800
        if(!$random){throw 'Windows nie otworzyl strumienia miniatury.'}
        $size=Get-ThumbnailSize $random
        $script:nativeArtSize=if($null -eq $size){'unknown'}else{[string]$size}
        $reported=''
        try{$reported=([string]$random.ContentType).ToLowerInvariant()}catch{}
        # If Size is unavailable or 0, attempt an actual bounded read anyway.
        if($null -ne $size -and $size -gt 8388608){throw 'Miniatura przekracza limit 8 MB.'}
        $inputStream=Get-ThumbnailInput $random
        $mem=[IO.MemoryStream]::new()
        $deadline=[DateTime]::UtcNow.AddSeconds(5)
        if($useDataReader) {
            $reader=[Windows.Storage.Streams.DataReader, Windows.Storage.Streams, ContentType=WindowsRuntime]::new($inputStream)
            $reader.InputStreamOptions=[Windows.Storage.Streams.InputStreamOptions, Windows.Storage.Streams, ContentType=WindowsRuntime]::Partial
            while([DateTime]::UtcNow -lt $deadline) {
                $n=[int](Wait-WinRT ($reader.LoadAsync([uint32]32768)) ([uint32]) 1500)
                if($n -eq 0){break}
                if($n -lt 0 -or $mem.Length+$n -gt 8388608){throw 'Miniatura przekracza limit 8 MB.'}
                $chunk=[byte[]]::new($n)
                $reader.ReadBytes($chunk)
                $mem.Write($chunk,0,$n)
                if($size -gt 0 -and $mem.Length -ge $size){break}
            }
        } else {
            try{$stream=[System.IO.WindowsRuntimeStreamExtensions]::AsStreamForRead($inputStream)}
            catch{$stream=[System.IO.WindowsRuntimeStreamExtensions]::AsStreamForRead($random)}
            $chunk=[byte[]]::new(32768)
            while([DateTime]::UtcNow -lt $deadline) {
                $task=$stream.ReadAsync($chunk,0,$chunk.Length)
                if(!$task.Wait(2000)){throw 'Odczyt miniatury przekroczyl limit czasu.'}
                $n=$task.Result
                if($n -eq 0){break}
                if($n -lt 0 -or $mem.Length+$n -gt 8388608){throw 'Miniatura przekracza limit 8 MB.'}
                $mem.Write($chunk,0,$n)
                if($size -gt 0 -and $mem.Length -ge $size){break}
            }
        }
        if([DateTime]::UtcNow -ge $deadline){throw 'Odczyt miniatury przekroczyl limit czasu.'}
        if($mem.Length -lt 4){throw 'Strumien miniatury jest pusty.'}
        if($size -gt 0 -and $mem.Length -lt $size){throw 'Niepelna miniatura.'}
        $bytes=$mem.ToArray()
        $type=Get-ImageMime $bytes $reported
        if(!$type){throw 'Nierozpoznany format obrazu.'}
        return @{bytes=$bytes;mime=$type}
    } finally {
        if($reader -is [IDisposable]){try{$reader.Dispose()}catch{}}
        if($stream){try{$stream.Dispose()}catch{}}
        if($mem){$mem.Dispose()}
        if($inputStream -is [IDisposable]){try{$inputStream.Dispose()}catch{}}
        if($random -is [IDisposable]){try{$random.Dispose()}catch{}}
    }
}
function Get-NativeArtwork($props,[string]$key) {
    $script:artError='';$script:nativeArtSize='unknown'
    try {
        if(!$script:streamType -or !$props.Thumbnail){$script:artError='Brak miniatury w SMTC.';return $false}
        $errors=@()
        foreach($useDataReader in @($false,$true)) {
            try {
                $found=Read-ThumbnailBytes $props.Thumbnail $useDataReader
                if($found){
                    $script:artBytes=[byte[]]$found.bytes;$script:artMime=$found.mime;$script:artKey=$key;$script:artError='';$script:artSource='Windows';$script:artLink=''
                    return $true
                }
            }catch{$errors+=$_.Exception.Message}
        }
        $script:artError="SMTC size=$script:nativeArtSize / "+($errors -join ' / ')
        return $false
    }catch{$script:artError=$_.Exception.Message;return $false}
}
# Cache only successful art for the currently playing track. The optional
# AMWin-RP bridge uses a matching existing artwork URL from the user's own log.
function Get-Artwork {
    try {
        $s=Get-AppleSession
        if(!$s){$script:artError='Brak sesji Apple Music.';return $false}
        $p=Wait-WinRT ($s.TryGetMediaPropertiesAsync()) $script:mediaType
        $key=Get-TrackKey $p
        if($key -eq $script:artKey -and $script:artBytes){
            if(($script:artSource -eq 'Windows') -or ($script:artSource -eq 'AMWin-RP' -and (Test-AmwinArtEnabled)) -or ($script:artSource -eq 'Apple' -and (Test-AppleArtEnabled))){return $true}
        }
        $tryKey=$key + ':' + (Test-AmwinArtEnabled) + ':' + (Test-AppleArtEnabled)
        if($script:artTryKey -eq $tryKey -and ([DateTime]::UtcNow-$script:artTryAt).TotalSeconds -lt 4){return $false}
        $script:artTryKey=$tryKey;$script:artTryAt=[DateTime]::UtcNow
        $script:artBytes=$null;$script:artKey='';$script:artSource='';$script:artLink=''
        if($script:nativeArtTryKey -ne $key -or ([DateTime]::UtcNow-$script:nativeArtTryAt).TotalSeconds -ge 30){
            $script:nativeArtTryKey=$key;$script:nativeArtTryAt=[DateTime]::UtcNow
            if(Get-NativeArtwork $p $key){return $true}
            $script:nativeArtLastError=$script:artError
        }
        $script:artError=$script:nativeArtLastError
        $nativeError=$script:artError
        if(Test-AmwinArtEnabled){
            $found=Read-AmwinArtwork $p
            if($found){
                $type=Get-ImageMime $found.bytes $found.mime
                if($type){
                    $script:artBytes=[byte[]]$found.bytes;$script:artMime=$type;$script:artKey=$key;$script:artSource='AMWin-RP';$script:artError=''
                    return $true
                }
            }
            $script:artError="$nativeError / AMWin-RP: $script:amwinArtStatus"
        }
        if(Test-AppleArtEnabled){
            $found=Read-AppleCatalogArtwork $p
            if($found){
                $type=Get-ImageMime $found.bytes $found.mime
                if($type){
                    $script:artBytes=[byte[]]$found.bytes;$script:artMime=$type;$script:artKey=$key;$script:artSource='Apple';$script:artLink=$found.link;$script:artError=''
                    return $true
                }
            }
            $script:artError+=" / Apple: $script:appleArtStatus"
        }
        return $false
    }catch{$script:artError=$_.Exception.Message;return $false}
}
function Invoke-Control($req) {
    try {
        $action = [string]$req.action
        # These two explicit actions work without an active media session.
        if ($action -cin @('app-open','app-close')) {
            $result=Invoke-MusicAppAction $action
            if($result.ok -and !$result.appRunning){
                $script:manager=$null;$script:wasPlaying=$null;$script:resumedAt=$null
                $script:seekOverride=$null;$script:seekElement=$null;$script:seekChecked=[DateTime]::MinValue
                $script:playlistIndex=@{};$script:trackCache=@{}
            }
            return $result
        }
        if ($action -eq 'volume') {
            if (!$script:volumeAvailable) { throw 'Glosnosc systemowa jest niedostepna.' }
            $volume = [double]$req.value
            if ([double]::IsNaN($volume) -or [double]::IsInfinity($volume) -or $volume -lt 0 -or $volume -gt 100) { throw 'Nieprawidlowa glosnosc.' }
            [RelayMusic.Volume]::Set([single]($volume / 100))
            return @{ok=$true}
        }
        $s = Get-AppleSession
        if (!$s) { throw 'Najpierw uruchom Apple Music na Windowsie.' }
        $info = $s.GetPlaybackInfo()
        $c = $info.Controls
        $op = $null
        switch ($action) {
            'toggle' {
                try { if (Wait-WinRT ($s.TryTogglePlayPauseAsync()) ([bool])) { return @{ok=$true} } } catch {}
                if ([string]$info.PlaybackStatus -eq 'Playing' -and $c.IsPauseEnabled) { $op = $s.TryPauseAsync() }
                elseif ([string]$info.PlaybackStatus -ne 'Playing' -and $c.IsPlayEnabled) { $op = $s.TryPlayAsync() }
            }
            'previous' { if ($c.IsPreviousEnabled) { $op = $s.TrySkipPreviousAsync() } }
            'next' { if ($c.IsNextEnabled) { $op = $s.TrySkipNextAsync() } }
            'seek' {
                $t=Get-Timeline $s $info
                $value=[double]$req.value
                if([double]::IsNaN($value) -or [double]::IsInfinity($value) -or $t.duration -le 0){throw 'Nieprawidlowa pozycja.'}
                $value=[Math]::Max(0,[Math]::Min($t.duration,$value))
                if(Set-UISeek $value $t.duration){
                    try{$p=Wait-WinRT ($s.TryGetMediaPropertiesAsync()) $script:mediaType;$script:seekOverride=@{key=(Get-TrackKey $p);pos=$value;at=[DateTime]::UtcNow}}catch{}
                    return @{ok=$true}
                }
                if($c.IsPlaybackPositionEnabled) {
                    $pos=$t.start+$value
                    if($t.max -gt $t.min){$pos=[Math]::Max($t.min,[Math]::Min($t.max,$pos))}
                    $op=$s.TryChangePlaybackPositionAsync([long][Math]::Round($pos*10000000))
                }
            }
            'shuffle' {
                if ($c.IsShuffleEnabled) { $op = $s.TryChangeShuffleActiveAsync(-not [bool]$info.IsShuffleActive) }
            }
            'repeat' {
                if ($c.IsRepeatEnabled -and $script:repeatType) {
                    $mode = switch ([string]$info.AutoRepeatMode) { 'List' {'Track'} 'Track' {'None'} default {'List'} }
                    $enum = [Enum]::Parse($script:repeatType,$mode)
                    $op = $s.TryChangeAutoRepeatModeAsync($enum)
                }
            }
            default { throw 'Nieznana komenda.' }
        }
        if (!$op) { throw 'Apple Music nie udostepnia tej funkcji.' }
        $ok = Wait-WinRT $op ([bool])
        if (!$ok) { throw 'Apple Music odrzucilo polecenie.' }
        return @{ok=$true}
    } catch { return @{ok=$false;error=$_.Exception.Message} }
}

# Tiny IPv4 HTTP server: one request per connection, bounded headers/body, no URL ACL or admin required.
function Get-Request($stream) {
    $header = New-Object Text.StringBuilder
    for ($i=0; $i -lt 16384; $i++) {
        $b = $stream.ReadByte()
        if ($b -lt 0) { return $null }
        [void]$header.Append([char]$b)
        if ($header.Length -ge 4 -and $header.ToString($header.Length-4,4) -eq "`r`n`r`n") { break }
    }
    $raw = $header.ToString()
    if (!$raw.EndsWith("`r`n`r`n")) { throw 'Headers too large.' }
    $lines = $raw -split "`r`n"
    $match = [regex]::Match($lines[0],'^(GET|POST) ([^ ]+) HTTP/1\.[01]$')
    if (!$match.Success) { throw 'Invalid request line.' }
    $method = $match.Groups[1].Value; $path = ($match.Groups[2].Value -split '\?',2)[0]
    $headers = @{}
    for ($i=1; $i -lt $lines.Count; $i++) {
        if (!$lines[$i]) { break }
        $idx = $lines[$i].IndexOf(':')
        if ($idx -lt 1) { throw 'Invalid header.' }
        $name = $lines[$i].Substring(0,$idx).Trim()
        if ($headers.ContainsKey($name)) { throw 'Duplicate header.' }
        $headers[$name] = $lines[$i].Substring($idx+1).Trim()
    }
    if ($headers.ContainsKey('Transfer-Encoding')) { throw 'Unsupported transfer encoding.' }
    $length = 0
    if ($headers.ContainsKey('Content-Length') -and ![int]::TryParse($headers['Content-Length'],[ref]$length)) { throw 'Invalid body length.' }
    if ($length -lt 0 -or $length -gt 4096) { throw 'Body too large.' }
    $body = [byte[]]::new($length)
    $offset = 0
    while ($offset -lt $length) {
        $n = $stream.Read($body,$offset,$length-$offset)
        if ($n -le 0) { throw 'Incomplete body.' }
        $offset += $n
    }
    return @{method=$method;path=$path;headers=$headers;body=[Text.Encoding]::UTF8.GetString($body)}
}
function Send-Response($stream,[int]$status,[string]$contentType,[byte[]]$body) {
    $reason = switch ($status) { 200 {'OK'} 400 {'Bad Request'} 401 {'Unauthorized'} 403 {'Forbidden'} 404 {'Not Found'} 429 {'Too Many Requests'} 500 {'Internal Server Error'} default {'Error'} }
    $head = "HTTP/1.1 $status $reason`r`nContent-Type: $contentType`r`nContent-Length: $($body.Length)`r`nConnection: close`r`nCache-Control: no-store`r`nX-Content-Type-Options: nosniff`r`nReferrer-Policy: no-referrer`r`nX-Frame-Options: DENY`r`nContent-Security-Policy: default-src 'self'; img-src 'self' blob: data:; style-src 'self'; script-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'`r`n`r`n"
    $h = [Text.Encoding]::ASCII.GetBytes($head)
    $stream.Write($h,0,$h.Length)
    if ($body.Length -gt 0) { $stream.Write($body,0,$body.Length) }
    $stream.Flush()
}
function Send-Json($stream,[int]$status,$obj) {
    $body = [Text.Encoding]::UTF8.GetBytes(($obj | ConvertTo-Json -Compress -Depth 6))
    Send-Response $stream $status 'application/json; charset=utf-8' $body
}
# Restrict the listener to addresses actually belonging to this machine.
# CGNAT addresses are accepted only on an identified Tailscale adapter.
function Is-PrivateIPv4([string]$address) {
    return ($address -match '^(127\.|10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|169\.254\.)')
}
function Is-TailscaleIPv4([string]$address) {
    return ($address -match '^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.')
}
function Get-NetworkAddresses {
    $ips = @()
    foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($nic.OperationalStatus -ne [Net.NetworkInformation.OperationalStatus]::Up) { continue }
        $isTail = ($nic.Name -match '(?i)tailscale' -or $nic.Description -match '(?i)tailscale')
        foreach ($u in $nic.GetIPProperties().UnicastAddresses) {
            if ($u.Address.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) { continue }
            $ip = $u.Address.ToString()
            if ($isTail -and (Is-TailscaleIPv4 $ip)) {
                $ips += [pscustomobject]@{ip=$ip;kind='tailscale';adapter=$nic.Name;url="http://${ip}:$Port"}
            } elseif (!$isTail -and $ip -notmatch '^127\.' -and (Is-PrivateIPv4 $ip)) {
                $ips += [pscustomobject]@{ip=$ip;kind='lan';adapter=$nic.Name;url="http://${ip}:$Port"}
            }
        }
    }
    return @($ips | Sort-Object -Property ip -Unique)
}
$script:addresses = @()
$script:lastNetworkUpdate = [DateTime]::MinValue
function Write-RelayStatus([string]$state,[string]$message='') {
    if (!$StatusFile) { return }
    try {
        $obj = @{state=$state;message=$message;pin=$script:pin;port=$Port;addresses=@($script:addresses);version=$script:version;pid=$PID;multipleConnections=(Test-MultiplePairings);pairedCount=$script:pairHashes.Count}
        [IO.File]::WriteAllText($StatusFile,($obj | ConvertTo-Json -Compress -Depth 5),[Text.Encoding]::UTF8)
    } catch { }
}
function Update-Network {
    if (([DateTime]::UtcNow - $script:lastNetworkUpdate).TotalSeconds -lt 3) { return }
    $script:lastNetworkUpdate = [DateTime]::UtcNow
    try { $script:addresses = @(Get-NetworkAddresses) } catch {}
    Sync-PairingPolicy
    Write-RelayStatus 'running'
}
function Get-AllowedHosts([string]$local,[string]$remote) {
    if ($local -match '^127\.' -and $remote -match '^127\.') {
        return @("127.0.0.1:$Port","localhost:$Port")
    }
    $entry = $script:addresses | Where-Object { $_.ip -eq $local } | Select-Object -First 1
    if (!$entry) { return @() }
    if ($entry.kind -eq 'tailscale' -and (Is-TailscaleIPv4 $remote)) { return @("${local}:$Port") }
    if ($entry.kind -eq 'lan' -and (Is-PrivateIPv4 $remote) -and $remote -notmatch '^127\.') { return @("${local}:$Port") }
    return @()
}
$static = @{
    '/'=@('index.html','text/html; charset=utf-8')
    '/index.html'=@('index.html','text/html; charset=utf-8')
    '/app.css'=@('app.css','text/css; charset=utf-8')
    '/app.js'=@('app.js','application/javascript; charset=utf-8')
    '/icon.png'=@('icon.png','image/png')
    '/manifest.webmanifest'=@('manifest.webmanifest','application/manifest+json')
}
function Handle-Request($stream,$r,$allowedHosts) {
    $hostHeader = $r.headers['Host']
    if ($hostHeader -notin $allowedHosts) { Send-Json $stream 403 @{error='Nieprawidlowy adres serwera.'}; return }
    if ($r.headers.ContainsKey('Origin') -and $r.headers['Origin'] -ne "http://$hostHeader") { Send-Json $stream 403 @{error='Niedozwolone zrodlo.'}; return }
    if ($r.method -eq 'GET' -and $static.ContainsKey($r.path)) {
        $file = $static[$r.path]
        Send-Response $stream 200 $file[1] ([IO.File]::ReadAllBytes((Join-Path $web $file[0])))
        return
    }
    if ($r.headers['X-Relay'] -ne '1') { Send-Json $stream 403 @{error='Niedozwolone zadanie.'}; return }
    if ($r.path -eq '/api/pair' -and $r.method -eq 'POST') {
        $now = [DateTime]::UtcNow
        if (($now - $script:pairWindow).TotalSeconds -ge 60) { $script:pairFailures=0; $script:pairWindow=$now }
        if ($script:pairFailures -ge 10) { Send-Json $stream 429 @{error='Za duzo prob. Poczekaj minute.'}; return }
        try { $data = $r.body | ConvertFrom-Json } catch { Send-Json $stream 400 @{error='Nieprawidlowe dane.'}; return }
        if ([string]$data.pin -cne $script:pin) {
            $script:pairFailures++
            Send-Json $stream 401 @{error='Nieprawidlowy kod.'}; return
        }
        $newToken=New-RelayPair
        $script:pin=New-Pin
        Write-RelayStatus 'running'
        Send-Json $stream 200 @{ok=$true;token=$newToken}; return
    }
    if (!(Test-PairedAuthorization $r.headers['Authorization'])) { Send-Json $stream 401 @{error='Parowanie wygaslo lub zostalo zastapione przez inne urzadzenie.'}; return }
    if ($r.path -eq '/api/unpair' -and $r.method -eq 'POST') {
        Remove-RelayPair $r.headers['Authorization']
        Write-RelayStatus 'running'
        Send-Json $stream 200 @{ok=$true};return
    }
    if ($r.method -eq 'GET' -and $r.path -eq '/api/library') {
        $data=Get-UIPlaylists
        Send-Json $stream 200 $data; return
    }
    if ($r.method -eq 'POST' -and $r.path -eq '/api/playlist') {
        try {$data=$r.body | ConvertFrom-Json} catch {Send-Json $stream 400 @{error='Nieprawidlowe dane.'};return}
        $result=Read-UIPlaylist ([string]$data.id)
        Send-Json $stream 200 $result;return
    }
    if ($r.method -eq 'POST' -and $r.path -eq '/api/playtrack') {
        try {$data=$r.body | ConvertFrom-Json} catch {Send-Json $stream 400 @{error='Nieprawidlowe dane.'};return}
        $result=Play-UITrack ([string]$data.playlist) ([string]$data.track)
        $status=if($result.ok){200}else{400}
        Send-Json $stream $status $result;return
    }
    if ($r.method -eq 'GET' -and $r.path -eq '/api/state') {
        Send-Json $stream 200 (Get-State); return
    }
    if ($r.method -eq 'GET' -and $r.path -eq '/api/art-info') {
        if(Get-Artwork){
            Send-Json $stream 200 @{ok=$true;key=$script:artKey;mime=$script:artMime;data=[Convert]::ToBase64String($script:artBytes);source=$script:artSource;link=$script:artLink}
        }else{
            Send-Json $stream 200 @{ok=$false;error=$script:artError;amwinEnabled=(Test-AmwinArtEnabled);appleEnabled=(Test-AppleArtEnabled)}
        }
        return
    }
    if ($r.method -eq 'GET' -and $r.path -eq '/api/art') {
        if (Get-Artwork) { Send-Response $stream 200 $script:artMime $script:artBytes }
        else { Send-Json $stream 404 @{error='Brak okladki.'} }
        return
    }
    if ($r.method -eq 'POST' -and $r.path -eq '/api/control') {
        try { $data = $r.body | ConvertFrom-Json } catch { Send-Json $stream 400 @{error='Nieprawidlowe dane.'}; return }
        $result = Invoke-Control $data
        $status = if ($result.ok) { 200 } else { 400 }
        Send-Json $stream $status $result; return
    }
    Send-Json $stream 404 @{error='Nie znaleziono.'}
}
if ($Diagnose) {
    Write-Host "Relay $script:version - diagnostyka" -ForegroundColor Cyan
    Write-Host 'Sesje mediow Windows (wlacz utwor w Apple Music):'
    try {
        $script:manager = Wait-WinRT ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType=WindowsRuntime]::RequestAsync()) $script:managerType
        foreach ($session in $script:manager.GetSessions()) {
            Write-Host (" - " + $session.SourceAppUserModelId)
        }
        Get-State | ConvertTo-Json -Depth 6
        Write-Host "Okladka: $(Get-Artwork) / $script:artError / source=$script:artSource / bytes=$($script:artBytes.Length) / SMTC-size=$script:nativeArtSize / AMWin-enabled=$(Test-AmwinArtEnabled) / Apple-enabled=$(Test-AppleArtEnabled)"
        Write-UIDiagnostics
    } catch { Write-Host $_.Exception.ToString() -ForegroundColor Red }
    return
}
$parent = $null
if ($ParentProcessId -gt 0) {
    try { $parent = [Diagnostics.Process]::GetProcessById($ParentProcessId) } catch { return }
}
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Any,$Port)
try {
    $listener.Start()
    Update-Network
    if (!$StatusFile) {
        Write-Host "Relay $script:version / kod parowania: $script:pin" -ForegroundColor Cyan
        foreach ($a in $script:addresses) { Write-Host " $($a.kind): $($a.url)" -ForegroundColor Green }
        Write-Host "Panel na tym PC: http://127.0.0.1:$Port"
        Write-Host 'Zakoncz: Ctrl+C.'
    }
    while ($true) {
        if ($parent -and $parent.HasExited) { break }
        Update-Network
        if (!$listener.Pending()) { Start-Sleep -Milliseconds 80; continue }
        $client = $listener.AcceptTcpClient()
        $stream = $null
        try {
            $local = $client.Client.LocalEndPoint.Address.ToString()
            $remote = $client.Client.RemoteEndPoint.Address.ToString()
            $hosts = @(Get-AllowedHosts $local $remote)
            if (!$hosts.Count) { continue }
            $client.ReceiveTimeout = 3000
            $client.SendTimeout = 5000
            $client.NoDelay = $true
            $stream = $client.GetStream()
            $request = Get-Request $stream
            if ($request) { Handle-Request $stream $request $hosts }
        } catch {
            if ($stream) {
                try { Send-Json $stream 400 @{error='Nie udalo sie obsluzyc zadania.'} } catch {}
            }
        } finally {
            if ($stream) { $stream.Dispose() }
            $client.Close()
        }
    }
} catch {
    Write-RelayStatus 'error' $_.Exception.Message
    throw
} finally {
    $listener.Stop()
    if ($parent) { $parent.Dispose() }
}
