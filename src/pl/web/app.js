'use strict';
const $ = id => document.getElementById(id);
let token = '';
try { token = localStorage.getItem('relay-key') || ''; } catch {}
let state = null, syncedAt = 0, artworkKey = '', artworkURL = '', polling = false, operating = false, seeking = false, adjustingVolume = false, pollTimer = 0, toastTimer = 0, generation = 0;
const controls = ['previous','toggle','next','shuffle','repeat'];
let powerOperation='',powerErrorTimer=0;
let artAttempts=0,artLastTry=0,artLoading=false,libraryBusy=false,libraryItems=[],currentPlaylist=null,libraryGeneration=0;
const labels = {toggle:'Odtwarzanie',previous:'Poprzedni utwór',next:'Następny utwór',shuffle:'Losowo',repeat:'Powtarzanie',seek:'Przewijanie',volume:'Głośność'};
function setToken(value) {
  token = value;
  try { if (value) localStorage.setItem('relay-key', value); else localStorage.removeItem('relay-key'); } catch {}
}
function status(text, type='') {
  $('connectionText').textContent = text;
  $('dot').className = 'dot' + (type ? ' ' + type : '');
  $('settingsStatus').textContent = text;
}
function showPair(error='') {
  ++generation;
  setToken('');
  state = null;
  powerOperation=''; showPowerError('');
  $('appPower').disabled=true; $('openLibrary').disabled=true;
  clearTimeout(pollTimer);
  $('pairing').hidden = false; $('player').hidden = true; $('disconnect').hidden = true;
  $('pairError').textContent = error;
  $('pin').value = '';
  status('Niepołączony');
  resetArt();
  if ($('library').open) closeLibrary();
  if ($('settings').open) $('settings').close();
}
function showPlayer() {
  $('player').hidden = false; $('pairing').hidden = true; $('disconnect').hidden = false;
  $('appPower').disabled=true; $('openLibrary').disabled=true;
  status('Łączenie…');
}
function toast(text, persistent=false) {
  clearTimeout(toastTimer);
  $('notice').textContent = text;
  $('notice').hidden = !text;
  if (text && !persistent) toastTimer = setTimeout(()=> { $('notice').hidden=true; },3500);
}
function rangeProgress(el) {
  const max = Number(el.max), min = Number(el.min);
  const pct = max > min ? (Number(el.value)-min)/(max-min)*100 : 0;
  el.style.setProperty('--pct', Math.max(0,Math.min(100,pct))+'%');
}
function formatTime(seconds) {
  seconds = Math.max(0, Math.floor(Number(seconds) || 0));
  return Math.floor(seconds/60)+':'+String(seconds%60).padStart(2,'0');
}
async function request(path, data) {
  const controller = new AbortController();
  const timer = setTimeout(()=>controller.abort(), (['app-open','app-close'].includes(data?.action)||['/api/playlist','/api/playtrack','/api/library','/api/art-info'].includes(path))?35000:9000);
  try {
    const headers = {'X-Relay':'1'};
    if (token) headers.Authorization = 'Bearer ' + token;
    const init = {headers,cache:'no-store',signal:controller.signal};
    if (data !== undefined) { init.method='POST'; headers['Content-Type']='application/json'; init.body=JSON.stringify(data); }
    return await fetch(path,init);
  } finally { clearTimeout(timer); }
}
async function json(path,data) {
  const r = await request(path,data);
  let payload={};
  try { payload=await r.json(); } catch {}
  if (!r.ok) {
    const e=new Error(payload.error || 'Nie udało się wykonać polecenia.');
    e.status=r.status;
    throw e;
  }
  return payload;
}
function resetArt() {
  artworkURL=''; artworkKey=''; artAttempts=0; artLastTry=0; artLoading=false;
  $('art').hidden=true; $('art').removeAttribute('src');
  $('artStatus').textContent='Okładka: oczekiwanie na dane.';
  $('artLink').hidden=true; $('artLink').removeAttribute('href');
}
async function syncArt(key) {
  if (!key) { resetArt(); return; }
  if (key!==artworkKey) { resetArt(); artworkKey=key; }
  if (artAttempts>=5 && Date.now()-artLastTry>45000) artAttempts=0;
  if (artworkURL || artLoading || artAttempts>=5 || (artAttempts && Date.now()-artLastTry<4000)) return;
  artAttempts++; artLastTry=Date.now(); artLoading=true;
  try {
    const data=await json('/api/art-info');
    if(artworkKey!==key) return;
    if(!data.ok) {
      $('artStatus').textContent=data.appleEnabled?'Okładka: nie znaleziono pasującego obrazu.':'Okładka: brak obrazu. Włącz wyszukiwanie okładek w katalogu Apple w ustawieniach PC.';
      return;
    }
    const allowed=['image/jpeg','image/png','image/webp','image/gif','image/bmp'];
    if(data.key!==key || !allowed.includes(data.mime) || typeof data.data!=='string' || !data.data || data.data.length>11500000 || !/^[A-Za-z0-9+/=]+$/.test(data.data)) return;
    artworkURL='data:'+data.mime+';base64,'+data.data;
    $('art').src=artworkURL;
    $('art').hidden=false;
    $('artStatus').textContent='Okładka: '+(data.source==='AMWin-RP'?'AMWin-RP':data.source==='Apple'?'katalog Apple':'Windows');
    if(data.source==='Apple' && typeof data.link==='string' && /^https:\/\/(music|itunes)\.apple\.com\//i.test(data.link)){
      $('artLink').setAttribute('href',data.link); $('artLink').hidden=false;
    }
  } catch {
    if(artworkKey===key) $('artStatus').textContent='Okładka: chwilowo nie można odebrać obrazu.';
  } finally { if(artworkKey===key) artLoading=false; }
}
$('art').addEventListener('error',()=> {
  $('art').hidden=true;
  $('artLink').hidden=true; $('artLink').removeAttribute('href');
  artworkURL='';
  $('artStatus').textContent='Okładka: nie można wyświetlić obrazu.';
});
function currentPosition() {
  if (!state || !state.duration) return 0;
  const delta = state.playing ? (performance.now()-syncedAt)/1000 : 0;
  return Math.min(state.duration,Math.max(0, state.position+delta));
}
function updateTime() {
  if (!state || seeking || !state.connected) return;
  const p=currentPosition();
  $('seek').value=String(p);
  rangeProgress($('seek'));
  $('elapsed').textContent=formatTime(p);
}
function syncPlaybackIcon(playing) {
  const button = $('toggle');
  button.setAttribute('data-playing', playing ? 'true' : 'false');
  button.setAttribute('aria-label', playing ? 'Pauza' : 'Odtwórz');
}
function showPowerError(message) {
  clearTimeout(powerErrorTimer);
  $('appPowerError').textContent=message;
  $('appPowerError').hidden=!message;
  if(message) powerErrorTimer=setTimeout(()=>showPowerError(''),9000);
}
function renderPower(s) {
  const available=s?.appControl===true && typeof s.appRunning==='boolean';
  const running=available&&s.appRunning;
  $('appPower').disabled=!available||operating||libraryBusy;
  $('appPower').setAttribute('data-running',String(running));
  $('appPowerLabel').textContent=powerOperation==='app-open'?'Uruchamianie Apple Music…':powerOperation==='app-close'?'Zamykanie Apple Music…':!available?'Sterowanie aplikacją niedostępne':running?'Zamknij Apple Music':'Uruchom Apple Music';
  $('openLibrary').disabled=(available&&!running)||operating||libraryBusy;
}
function render(s) {
  const wasConnected = state?.connected;
  state=s; syncedAt=performance.now();
  const c=s.capabilities||{};
  $('trackTitle').textContent=s.connected ? (s.title || 'Brak tytułu') : (s.appControl&&s.appRunning===false?'Apple Music jest zamknięte':'Oczekiwanie na muzykę');
  $('trackArtist').textContent=s.connected ? (s.artist || 'Apple Music') : (s.appControl&&s.appRunning===false?'Uruchom na komputerze lub słuchaj na telefonie.':'Włącz utwór na komputerze');
  $('trackAlbum').textContent=s.connected ? (s.album || '') : '';
  $('settingsComputer').textContent=s.computer || 'Komputer Windows';
  $('pairMode').textContent=s.multipleConnections?'Tryb połączenia: wiele urządzeń.':'Tryb połączenia: jedno urządzenie.';
  $('footerText').textContent=s.computer ? 'Apple Music · '+s.computer : 'Sterowanie Apple Music na Windowsie';
  status(s.connected ? 'Połączony' : 'Gotowy','online');
  $('source').textContent=s.connected ? (s.playing ? 'ODTWARZA' : 'WSTRZYMANE') : 'WINDOWS';
  syncPlaybackIcon(!!s.playing);
  renderPower(s);
  $('toggle').disabled=!s.connected||!c.play||operating;
  for (const id of ['previous','next','shuffle','repeat']) $(id).disabled=!s.connected||!c[id]||operating;
  $('shuffle').classList.toggle('active',!!s.shuffle);
  $('shuffle').setAttribute('aria-pressed',String(!!s.shuffle));
  const repeating=s.repeat==='List'||s.repeat==='Track';
  $('repeat').classList.toggle('active',repeating);
  $('repeat').setAttribute('aria-pressed',String(repeating));
  $('repeatOne').hidden=s.repeat!=='Track';
  $('seek').disabled=!s.connected||!c.seek||operating;
  $('seek').max=String(s.duration||1);
  $('duration').textContent=s.duration?formatTime(s.duration):'–:–';
  if (!s.connected) {
    $('seek').value='0'; $('elapsed').textContent='0:00'; rangeProgress($('seek'));
    toast(s.message || 'Uruchom utwór w Apple Music.',true);
  } else {
    if (!wasConnected) toast('');
    updateTime();
  }
  $('volumeCard').hidden=s.volume===null||s.volume===undefined;
  $('volume').disabled=s.volume===null||s.volume===undefined||operating;
  if (!adjustingVolume && !$('volumeCard').hidden) {
    $('volume').value=String(s.volume);
    $('volumeValue').textContent=s.volume+'%';
    rangeProgress($('volume'));
  }
  void syncArt(s.artKey);
}
function offline() {
  status('Offline','offline');
  for (const id of controls) $(id).disabled=true;
  $('seek').disabled=true; $('volume').disabled=true; $('appPower').disabled=true; $('openLibrary').disabled=true;
  if (state) state.playing=false;
  syncPlaybackIcon(false);
  toast('Nie można połączyć się z komputerem. Sprawdź Tailscale lub Wi-Fi i uruchom Relay na Windowsie.',true);
}
async function refresh() {
  clearTimeout(pollTimer);
  if (!token || polling) return;
  if (operating||libraryBusy) { pollTimer=setTimeout(refresh,600); return; }
  polling=true;
  const g=generation;
  try {
    const s=await json('/api/state');
    if (g!==generation) return;
    if ($('dot').classList.contains('offline')) toast('');
    render(s);
  } catch (e) {
    if (g!==generation) return;
    if (e.status===401) showPair('Połączenie wygasło lub zostało zastąpione. Sparuj ponownie.');
    else offline();
  } finally {
    polling=false;
    if (token) pollTimer=setTimeout(refresh, document.hidden?5000:1200);
  }
}
async function command(action,value) {
  if (!token||operating||libraryBusy) return;
  const powerAction=action==='app-open'||action==='app-close';
  if(powerAction&&(!state?.appControl||typeof state.appRunning!=='boolean'||$('appPower').disabled))return;
  operating=true;
  clearTimeout(pollTimer);
  const g=generation;
  for (const id of controls) $(id).disabled=true;
  $('appPower').disabled=true; $('openLibrary').disabled=true;
  if(powerAction){powerOperation=action;showPowerError('');renderPower(state);}
  try {
    const result=await json('/api/control', {action,value});
    if (g!==generation) return;
    if(powerAction&&state&&typeof result.appRunning==='boolean'){
      state.appRunning=result.appRunning;
      if(!result.appRunning){
        state.connected=false;state.playing=false;state.artKey='';
        resetArt();syncPlaybackIcon(false);
      }
    }
    if (action==='seek'&&state) {state.position=Number(value);syncedAt=performance.now();}
    if (action==='toggle'&&state) {
      state.position=currentPosition();syncedAt=performance.now();state.playing=!state.playing;
      syncPlaybackIcon(state.playing);
    }
  } catch (e) {
    if (g!==generation) return;
    if (e.status===401) showPair('Połączenie wygasło lub zostało zastąpione. Sparuj ponownie.');
    else if(powerAction) showPowerError(e.status?e.message:'Utracono połączenie. Sprawdź komputer i spróbuj ponownie.');
    else toast(e.status ? e.message : labels[action]+': utracono połączenie.');
  } finally {
    operating=false;seeking=false;adjustingVolume=false;powerOperation='';
    if(g===generation&&state)renderPower(state);
    if (token) { clearTimeout(pollTimer); pollTimer=setTimeout(refresh,200); }
  }
}
$('pairForm').addEventListener('submit',async e=>{
  e.preventDefault();
  const pin=$('pin').value.trim();
  if (!/^\d{8}$/.test(pin)) return;
  $('pairButton').disabled=true; $('pairError').textContent='';
  try {
    const result=await json('/api/pair',{pin});
    if (!result.token) throw new Error('Brak klucza połączenia.');
    setToken(result.token); showPlayer(); void refresh();
  } catch (error) {
    $('pairError').textContent=error.status ? error.message : 'Sprawdź, czy Relay działa na komputerze i czy Tailscale lub sieć lokalna działa.';
  } finally { $('pairButton').disabled=false; }
});
$('pin').addEventListener('input',()=>{ $('pin').value=$('pin').value.replace(/\D/g,'').slice(0,8); });
for (const id of controls) $(id).addEventListener('click',()=>command(id));
$('appPower').addEventListener('click',()=>command(state?.appRunning?'app-close':'app-open'));
$('seek').addEventListener('input',()=>{ seeking=true;rangeProgress($('seek'));$('elapsed').textContent=formatTime($('seek').value); });
$('seek').addEventListener('change',()=>command('seek', Number($('seek').value)));
$('seek').addEventListener('pointercancel',()=>{seeking=false;updateTime();});
$('volume').addEventListener('input',()=>{ adjustingVolume=true;rangeProgress($('volume'));$('volumeValue').textContent=$('volume').value+'%'; });
$('volume').addEventListener('change',()=>command('volume',Number($('volume').value)));
$('volume').addEventListener('pointercancel',()=>{adjustingVolume=false;});
$('connection').addEventListener('click',()=>{ if (typeof $('settings').showModal==='function') $('settings').showModal(); else $('settings').setAttribute('open',''); });
$('closeSettings').addEventListener('click',()=>{ if (typeof $('settings').close==='function') $('settings').close(); else $('settings').removeAttribute('open'); });
$('disconnect').addEventListener('click',async ()=>{
  $('disconnect').disabled=true;
  const g=generation;
  try { await json('/api/unpair',{}); if(g===generation) showPair(); }
  catch(e) { if(g===generation) showPair(e.status===401?'':'Rozłączono lokalnie. Jeśli komputer był offline, użyj resetu parowania na PC, aby unieważnić klucz.'); }
  finally { $('disconnect').disabled=false; }
});
document.addEventListener('visibilitychange',()=>{ if(!document.hidden && token) void refresh(); });
window.addEventListener('online',()=>{ if(token) void refresh(); });
setInterval(updateTime,300);
if (token) { showPlayer(); void refresh(); } else { showPair(); }

function closeLibrary() {
  ++libraryGeneration;
  if (typeof $('library').close==='function') $('library').close(); else $('library').removeAttribute('open');
}
function updateLibraryView() {
  const view=$('libraryList');
  view.replaceChildren();
  const q=$('librarySearch').value.toLocaleLowerCase().trim();
  const tracks=!!currentPlaylist;
  const items=libraryItems.filter(item=>(String(tracks?item.title:item.name)+' '+String(item.artist||'')).toLocaleLowerCase().includes(q));
  for (const item of items) {
    const row=document.createElement('button'); row.type='button'; row.className='library-row';
    const icon=document.createElement('span'); icon.className='row-icon'; icon.textContent=tracks?'▶':'♫'; icon.setAttribute('aria-hidden','true');
    const text=document.createElement('span'); text.className='row-text';
    const title=document.createElement('strong'); title.textContent=tracks?(item.title||'Utwór'):(item.name||'Playlista');
    text.append(title);
    if (tracks&&item.artist) { const artist=document.createElement('small'); artist.textContent=item.artist;text.append(artist); }
    const end=document.createElement('span'); end.className='row-end'; end.textContent=tracks?(item.duration||''):'›';
    row.append(icon,text,end);
    row.addEventListener('click',()=>tracks?playLibraryTrack(item):loadLibrary(item));
    view.append(row);
  }
  if (!items.length && q) { const p=document.createElement('p');p.className='library-status';p.textContent='Brak wyników.';view.append(p); }
}
async function loadLibrary(playlist=null) {
  if (libraryBusy||!token) return;
  currentPlaylist=playlist;
  libraryBusy=true;clearTimeout(pollTimer);
  const localGeneration=++libraryGeneration;
  $('libraryBack').hidden=!playlist;
  $('libraryTitle').textContent=playlist?playlist.name:'Twoje playlisty';
  $('librarySearch').value='';$('librarySearch').placeholder=playlist?'Filtruj utwory':'Filtruj playlisty';
  $('libraryList').replaceChildren();$('libraryStatus').textContent=playlist?'Odczytywanie utworów z Apple Music…':'Odczytywanie playlist…';
  $('libraryRefresh').disabled=true;
  try {
    const data=await json(playlist?'/api/playlist':'/api/library',playlist?{id:playlist.id}:undefined);
    if (localGeneration!==libraryGeneration) return;
    if (!data.ok) throw new Error(data.error||'Nie udało się odczytać danych.');
    libraryItems=Array.isArray(data.items)?data.items:[];
    $('libraryStatus').textContent=playlist?(libraryItems.length+' utworów'+(data.complete?'':' · lista może być niepełna')):(data.message||libraryItems.length+' playlist');
    updateLibraryView();
  } catch (e) {
    if (localGeneration===libraryGeneration) $('libraryStatus').textContent=e.message||'Operacja niedostępna.';
  } finally {
    libraryBusy=false;$('libraryRefresh').disabled=false;
    if(token){clearTimeout(pollTimer);pollTimer=setTimeout(refresh,300);}
  }
}
async function playLibraryTrack(item) {
  if (libraryBusy||!currentPlaylist||!token) return;
  libraryBusy=true;clearTimeout(pollTimer);
  $('libraryStatus').textContent='Uruchamianie: '+item.title;
  try {
    await json('/api/playtrack',{playlist:currentPlaylist.id,track:item.id});
    $('libraryStatus').textContent='Polecenie odtwarzania: '+item.title;
    closeLibrary();
  } catch(e) { $('libraryStatus').textContent=e.message||'Nie udało się odtworzyć.'; }
  finally {libraryBusy=false;if(token)pollTimer=setTimeout(refresh,300);}
}
$('openLibrary').addEventListener('click',()=>{
  if($('openLibrary').disabled||operating)return;
  if (typeof $('library').showModal==='function') $('library').showModal(); else $('library').setAttribute('open','');
  void loadLibrary();
});
$('closeLibrary').addEventListener('click',closeLibrary);
$('libraryRefresh').addEventListener('click',()=>loadLibrary(currentPlaylist));
$('libraryBack').addEventListener('click',()=>loadLibrary());
$('librarySearch').addEventListener('input',updateLibraryView);
