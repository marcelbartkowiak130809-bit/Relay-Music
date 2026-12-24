# Optional Apple Music accessibility bridge. No mouse or keyboard simulation.
# Known control IDs from public interoperability research (see README).
. (Join-Path $PSScriptRoot 'Window-Bridge.ps1')
$script:uiaAvailable=$false
$script:seekElement=$null
$script:seekChecked=[DateTime]::MinValue
$script:playlistIndex=@{}
$script:trackCache=@{}
try {
    Add-Type -AssemblyName UIAutomationClient
    Add-Type -AssemblyName UIAutomationTypes
    $script:uiaAvailable=$true
} catch {}
function Get-AppleWindow {
    if (!$script:uiaAvailable) { return $null }
    try {
        $h=Get-AppleWindowHandle
        if ($h -eq [IntPtr]::Zero) { return $null }
        return [System.Windows.Automation.AutomationElement]::FromHandle($h)
    } catch { return $null }
}
function Find-UIId($window,[string]$id) {
    if (!$window -or !$id) { return $null }
    $cond=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::AutomationIdProperty,$id)
    return $window.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$cond)
}
function Find-UIType($window,$type,[switch]$Children) {
    if(!$window){return}
    $cond=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::ControlTypeProperty,$type)
    $scope=if($Children){[System.Windows.Automation.TreeScope]::Children}else{[System.Windows.Automation.TreeScope]::Descendants}
    foreach($e in $window.FindAll($scope,$cond)){ $e }
}
function Get-UISeekPattern([switch]$Force) {
    if(!$script:uiaAvailable){return $null}
    if(!$Force -and ([DateTime]::UtcNow-$script:seekChecked).TotalSeconds -lt 8) {
        if(!$script:seekElement){return $null}
        try{
            $r=$script:seekElement.GetCurrentPattern([System.Windows.Automation.RangeValuePattern]::Pattern)
            if(!$r.Current.IsReadOnly){return $r}
        }catch{}
        return $null
    }
    $script:seekChecked=[DateTime]::UtcNow
    $script:seekElement=$null
    try {
        $w=Get-AppleWindow
        if(!$w){return $null}
        $e=Find-UIId $w 'LCDScrubber'
        if(!$e) {
            foreach($candidate in @(Find-UIType $w ([System.Windows.Automation.ControlType]::Slider))) {
                $id=[string]$candidate.Current.AutomationId
                $name=[string]$candidate.Current.Name
                if("$id $name" -match '(?i)seek|scrub|playback.?position|timeline|pozycja odtwarzania') {$e=$candidate;break}
            }
        }
        if(!$e -or !$e.Current.IsEnabled){return $null}
        $r=$e.GetCurrentPattern([System.Windows.Automation.RangeValuePattern]::Pattern)
        if($r.Current.IsReadOnly){return $null}
        $script:seekElement=$e
        return $r
    } catch { return $null }
}
function Set-UISeek([double]$seconds,[double]$duration) {
    if($duration -le 0){return $false}
    try {
        $r=Get-UISeekPattern -Force
        if(!$r){return $false}
        $min=[double]$r.Current.Minimum;$max=[double]$r.Current.Maximum
        if($max -le $min){return $false}
        # LCDScrubber is expressed in seconds; normalize alternative slider ranges.
        $value=if([Math]::Abs(($max-$min)-$duration) -lt 2){$min+$seconds}else{$min+($seconds/$duration)*($max-$min)}
        $r.SetValue([Math]::Max($min,[Math]::Min($max,$value)))
        return $true
    } catch { return $false }
}
# Only recognizable sidebar and playlist controls are expanded. Never click coordinates.
function Get-PlaylistElements($w) {
    foreach($e in @(Find-UIType $w ([System.Windows.Automation.ControlType]::ListItem))) {
        try {
            if(([string]$e.Current.AutomationId -like '*IKIND:ePlaylist*') -and $e.Current.Name){$e}
        }catch{}
    }
}
function Expand-PlaylistNavigation($w) {
    if(!$w){return}
    if(@(Get-PlaylistElements $w).Count){return}
    $types=@([System.Windows.Automation.ControlType]::Button,[System.Windows.Automation.ControlType]::TreeItem,[System.Windows.Automation.ControlType]::Group)
    # First open the sidebar if its explicit show command is exposed.
    foreach($b in @(Find-UIType $w ([System.Windows.Automation.ControlType]::Button))) {
        try {
            $n=[string]$b.Current.Name;$id=[string]$b.Current.AutomationId
            if($n -match '(?i)^(show (the )?sidebar|poka. (panel|pasek) boczny)$' -or $id -match '(?i)^ShowSidebar(Button)?$') {
                $b.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
                Start-Sleep -Milliseconds 350
                break
            }
        }catch{}
    }
    if(@(Get-PlaylistElements $w).Count){return}
    foreach($type in $types) {
        foreach($e in @(Find-UIType $w $type)) {
            try {
                $n=[string]$e.Current.Name
                if($n -notmatch '(?i)^(playlists|playlisty|listy odtwarzania)(:)?$'){continue}
                $pattern=$null
                if($e.TryGetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern,[ref]$pattern)){
                    if([string]$pattern.Current.ExpandCollapseState -eq 'Collapsed'){
                        $pattern.Expand();Start-Sleep -Milliseconds 350
                    }
                    if(@(Get-PlaylistElements $w).Count){return}
                } elseif($e.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button) {
                    if($e.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern,[ref]$pattern)){
                        $pattern.Invoke();Start-Sleep -Milliseconds 350
                        # Do not toggle another same-name button if layout did not change.
                        return
                    }
                }
            }catch{}
        }
    }
}
function Get-UIPlaylists {
    $ctx=Start-PlaylistWindow
    try { return (Get-UIPlaylistsCore) } finally { Restore-PlaylistWindow $ctx }
}
function Read-UIPlaylist([string]$id) {
    $ctx=Start-PlaylistWindow
    try { return (Read-UIPlaylistCore $id) } finally { Restore-PlaylistWindow $ctx }
}
function Play-UITrack([string]$id,[string]$trackId) {
    $ctx=Start-PlaylistWindow
    try { return (Play-UITrackCore $id $trackId) } finally { Restore-PlaylistWindow $ctx }
}
function Get-UIPlaylistsCore {
    $out=@();$script:playlistIndex=@{}
    try {
        $w=Get-AppleWindow
        if(!$w){return @{ok=$false;error='Uruchom Apple Music na komputerze.';items=@()}}
        Expand-PlaylistNavigation $w
        foreach($e in @(Get-PlaylistElements $w)) {
            try {
                $id=[string]$e.Current.AutomationId;$name=[string]$e.Current.Name
                if($id -like '*IKIND:ePlaylist*' -and $name -and !$script:playlistIndex.ContainsKey($id)) {
                    $script:playlistIndex[$id]=$name
                    $out += @{id=$id;name=$name}
                }
            }catch{}
        }
        return @{ok=$true;items=@($out);message=if(!$out.Count){'Nie udalo sie automatycznie rozwinac playlist. Sprawdz, czy Apple Music nie jest w trybie miniodtwarzacza, i sprobuj ponownie.'}else{''}}
    } catch { return @{ok=$false;items=@();error='Nie udalo sie odczytac playlist.'} }
}
function Get-PlaylistTrackList($w,[string]$name) {
    foreach($list in @(Find-UIType $w ([System.Windows.Automation.ControlType]::List))) {
        try {
            if([string]$list.Current.AutomationId -like 'PlayQueueListView*'){continue}
            $header=$list.FindFirst([System.Windows.Automation.TreeScope]::Children,[System.Windows.Automation.Condition]::TrueCondition)
            if($header -and ([string]$header.Current.Name).StartsWith($name,[StringComparison]::OrdinalIgnoreCase)){return $list}
        } catch {}
    }
    return $null
}
function Open-UIPlaylist([string]$id) {
    if(!$script:playlistIndex.ContainsKey($id)){[void](Get-UIPlaylistsCore)}
    if(!$script:playlistIndex.ContainsKey($id)){throw 'Nie znaleziono tej playlisty w Apple Music.'}
    $w=Get-AppleWindow
    if(!$w){throw 'Uruchom Apple Music na komputerze.'}
    Expand-PlaylistNavigation $w
    $e=Find-UIId $w $id
    if(!$e){throw 'Playlista nie jest widoczna w bocznym panelu.'}
    $select=$e.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern)
    if($select.Current.IsSelected) {
        $list=Get-PlaylistTrackList $w $script:playlistIndex[$id]
        if($list){return @{window=$w;list=$list}}
    }
    $select.Select()
    Start-Sleep -Milliseconds 250
    $end=[DateTime]::UtcNow.AddSeconds(4)
    do {
        $list=Get-PlaylistTrackList $w $script:playlistIndex[$id]
        if($list){return @{window=$w;list=$list}}
        Start-Sleep -Milliseconds 180
    } while([DateTime]::UtcNow -lt $end)
    throw 'Playlista zostala otwarta, ale nie odczytano listy utworow.'
}
function Get-PlaylistRows($list) {
    $out=@()
    foreach($row in @(Find-UIType $list ([System.Windows.Automation.ControlType]::ListItem) -Children)) {
        try {
            $name=[string]$row.Current.Name
            if(!$name){continue}
            $cells=@()
            foreach($t in @(Find-UIType $row ([System.Windows.Automation.ControlType]::Text) -Children)) {
                $v=[string]$t.Current.Name
                if($v -and $v -notmatch '^[\uE000-\uF8FF]+$'){$cells+=$v}
            }
            if($cells.Count -lt 1) {
                foreach($t in @(Find-UIType $row ([System.Windows.Automation.ControlType]::Text))) {
                    $v=[string]$t.Current.Name
                    if($v -and $v -notmatch '^[\uE000-\uF8FF]+$'){$cells+=$v}
                }
            }
            if(!$cells.Count){continue}
            $dur=if($cells[-1] -match '^\d+:\d{2}(:\d{2})?$'){$cells[-1]}else{''}
            $out += @{name=$name;title=$cells[0];artist=if($cells.Count -gt 1 -and $cells[1] -ne $dur){$cells[1]}else{''};duration=$dur}
        } catch {}
    }
    return $out
}
function Read-UIPlaylistCore([string]$id) {
    try {
        $ctx=Open-UIPlaylist $id
        $list=$ctx.list
        $scroll=$null
        try{
            $scroll=$list.GetCurrentPattern([System.Windows.Automation.ScrollPattern]::Pattern)
            if(!$scroll.Current.VerticallyScrollable){$scroll=$null}
        }catch{}
        if($scroll){try{$scroll.SetScrollPercent(-1,0);Start-Sleep -Milliseconds 250}catch{}}
        $tracks=@();$seen=@{};$complete=$false
        $stop=[DateTime]::UtcNow.AddSeconds(12)
        for($page=0;$page -lt 24;$page++){
            $percent=if($scroll){[double]$scroll.Current.VerticalScrollPercent}else{0}
            foreach($r in @(Get-PlaylistRows $list)) {
                if(!$seen.ContainsKey($r.name)){
                    $seen[$r.name]=$true
                    $tracks += @{id=[string]$tracks.Count;name=$r.name;title=$r.title;artist=$r.artist;duration=$r.duration;percent=$percent}
                }
            }
            if(!$scroll -or $percent -ge 99.9){$complete=$true;break}
            if([DateTime]::UtcNow -gt $stop -or $tracks.Count -ge 400){break}
            try{
                $scroll.Scroll([System.Windows.Automation.ScrollAmount]::NoAmount,[System.Windows.Automation.ScrollAmount]::LargeIncrement)
                Start-Sleep -Milliseconds 140
                if([Math]::Abs($scroll.Current.VerticalScrollPercent-$percent) -lt 0.1){break}
            }catch{break}
        }
        if($scroll){try{$scroll.SetScrollPercent(-1,0)}catch{}}
        $script:trackCache[$id]=@($tracks)
        $public=@($tracks|ForEach-Object{@{id=$_.id;title=$_.title;artist=$_.artist;duration=$_.duration}})
        return @{ok=$true;items=$public;complete=$complete;name=$script:playlistIndex[$id]}
    } catch {return @{ok=$false;items=@();error=$_.Exception.Message}}
}
function Play-UITrackCore([string]$id,[string]$trackId) {
    try {
        if(!$script:trackCache.ContainsKey($id)){throw 'Najpierw odswiez playliste.'}
        $track=$script:trackCache[$id] | Where-Object {$_.id -eq $trackId} | Select-Object -First 1
        if(!$track){throw 'Nieznany utwor.'}
        $ctx=Open-UIPlaylist $id
        $list=$ctx.list
        $cond=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::NameProperty,[string]$track.name)
        $row=$list.FindFirst([System.Windows.Automation.TreeScope]::Children,$cond)
        if(!$row){
            try{
                $scroll=$list.GetCurrentPattern([System.Windows.Automation.ScrollPattern]::Pattern)
                $scroll.SetScrollPercent(-1,[double]$track.percent)
                Start-Sleep -Milliseconds 300
                $row=$list.FindFirst([System.Windows.Automation.TreeScope]::Children,$cond)
            }catch{}
        }
        if(!$row){throw 'Utwor nie jest widoczny. Odswiez playliste.'}
        try{$row.GetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView()}catch{}
        $button=$null
        foreach($b in @(Find-UIType $row ([System.Windows.Automation.ControlType]::Button))){
            $n=[string]$b.Current.Name;$aid=[string]$b.Current.AutomationId
            if("$n $aid" -match '(?i)more|ellipsis|wi.ce[j]?|context.?menu|overflow|^\.\.\.$'){$button=$b;break}
        }
        if(!$button){
            $pattern=$row.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
            $pattern.Invoke()
            return @{ok=$true}
        }
        $button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
        $end=[DateTime]::UtcNow.AddSeconds(2)
        do {
            foreach($item in @(Find-UIType $ctx.window ([System.Windows.Automation.ControlType]::MenuItem))) {
                $n=[string]$item.Current.Name
                if($n -match '(?i)^(play|odtw.rz)(\s|$)' -and $n -notmatch '(?i)play next|play later|nast.pn|p.niej|kolejk' -and ($n.IndexOf([string]$track.title,[StringComparison]::OrdinalIgnoreCase) -ge 0 -or $n -match '(?i)^(play|odtw.rz)$')) {
                    $item.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
                    return @{ok=$true}
                }
            }
            Start-Sleep -Milliseconds 100
        }while([DateTime]::UtcNow -lt $end)
        throw 'Nie znaleziono przycisku Odtworz dla utworu.'
    }catch{return @{ok=$false;error=$_.Exception.Message}}
}
function Write-UIDiagnostics {
    Write-Output '--- Apple Music UI Automation ---'
    $w=Get-AppleWindow
    if(!$w){Write-Output 'Nie znaleziono pelnego okna Apple Music.';return}
    foreach($type in @([System.Windows.Automation.ControlType]::Slider,[System.Windows.Automation.ControlType]::ListItem,[System.Windows.Automation.ControlType]::Button)){
        foreach($e in @((Find-UIType $w $type)|Select-Object -First 120)){
            try{Write-Output ("{0} | ID={1} | Name={2}" -f $type.ProgrammaticName,$e.Current.AutomationId,$e.Current.Name)}catch{}
        }
    }
}
