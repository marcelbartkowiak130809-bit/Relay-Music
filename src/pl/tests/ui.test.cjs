const vm=require('vm'), fs=require('fs'), assert=require('assert/strict'),path=require('path');
const root=path.join(__dirname,'..','web');
const html=fs.readFileSync(path.join(root,'index.html'),'utf8');
class Element {
 constructor(id){this.id=id;this.hidden=false;this.disabled=false;this.value='';this.max='100';this.min='0';this.textContent='';this.className='';this.events={};this.children=[];this.style={setProperty:()=>{}};this.classList={contains:n=>this.className.split(' ').includes(n),toggle:(n,on)=>{let a=this.className.split(' ').filter(x=>x&&x!==n);if(on)a.push(n);this.className=a.join(' ');}};}
 append(...elements){this.children.push(...elements);}
 replaceChildren(...elements){this.children=[...elements];}
 addEventListener(type,fn){this.events[type]=fn;}
 setAttribute(k,v){this[k]=v;}
 removeAttribute(k){delete this[k];}
 showModal(){this.open=true;}
 close(){this.open=false;}
 click(){return this.events.click?.({});}
 fire(type){return this.events[type]?.({preventDefault(){}});}
}
const els=Object.fromEntries([...html.matchAll(/\bid="([^"]+)"/g)].map(m=>[m[1],new Element(m[1])]));
const localStorage={map:{},getItem(k){return this.map[k]||null},setItem(k,v){this.map[k]=v;},removeItem(k){delete this.map[k];}};
let paused=false,count=0,position=42,volume=43,shuffle=false,repeat='None',session=true,online=true,commands=[],played=null,revoked=false,multi=false,appRunning=true,appControl=true,powerError=false;
function reply(payload,status=200){return {ok:status===200,status,json:async()=>payload};}
const fetch=async (url,init)=>{
 if(!online)throw new Error('offline');
 const data=init.body&&JSON.parse(init.body);
 if(url==='/api/pair'){if(data.pin==='12345678'){revoked=false;return reply({token:'test-token'});}return reply({error:'Nieprawidłowy kod.'},401);}
 if(revoked||init.headers.Authorization!=='Bearer test-token')return reply({error:'Sparuj urządzenie.'},401);
 assert.equal(init.headers['X-Relay'],'1');
 if(url==='/api/state')return reply({connected:appRunning&&session,appControl,appRunning,title:count%2?'Drugi utwór':'Moonlight Signal',artist:'Fikcyjny artysta',album:'Nocne fale',playing:appRunning&&session&&!paused,position,duration:206,capabilities:{play:true,previous:true,next:true,seek:true,shuffle:true,repeat:true},shuffle,repeat,volume,artKey:appRunning&&session?'track-'+count:'',computer:'DESKTOP-RELAY',multipleConnections:multi});
 if(url==='/api/art-info')return reply({ok:true,key:'track-'+count,mime:'image/png',data:'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO++6x8AAAAASUVORK5CYII=',source:count?'Apple':'Windows',link:count?'https://music.apple.com/pl/album/example/12345':''});
 if(url==='/api/unpair'){revoked=true;return reply({ok:true});}
 if(url==='/api/library')return reply({ok:true,items:[{id:'p1',name:'Testowa playlista'}]});
 if(url==='/api/playlist'){assert.equal(data.id,'p1');return reply({ok:true,items:[{id:'0',title:'Testowy utwór',artist:'Testowy artysta',duration:'3:01'}],complete:true});}
 if(url==='/api/playtrack'){played=data;return reply({ok:true});}
 if(url==='/api/control'){
  commands.push(data.action);
  if(data.action==='app-open'||data.action==='app-close'){
   if(powerError)return reply({error:'Test power error.'},400);
   appRunning=data.action==='app-open';session=false;return reply({ok:true,appRunning});
  }
  switch(data.action){case 'toggle': paused=!paused;break;case 'next':count++;break;case 'seek':position=data.value;break;case 'volume':volume=data.value;break;case 'shuffle':shuffle=!shuffle;break;case 'repeat':repeat='List';break;}
  return reply({ok:true});
 }
 return reply({},404);
};
const context=vm.createContext({document:{createElement:tag=>new Element(tag),getElementById:id=>{assert.ok(els[id],id);return els[id]},hidden:false,addEventListener(){}},window:{addEventListener(){}},localStorage,fetch,AbortController,URL,performance,console,setTimeout:()=>0,clearTimeout(){},setInterval:()=>0});
const script=fs.readFileSync(path.join(root,'app.js'),'utf8');
vm.runInContext(script,context);
const tick=()=>new Promise(r=>setImmediate(r));
const refresh=()=>vm.runInContext('refresh()',context);
(async()=>{
 assert.equal(els.pairing.hidden,false);
 els.pin.value='00000000';await els.pairForm.fire('submit');assert.equal(els.pairError.textContent,'Nieprawidłowy kod.');
 els.pin.value='12345678';await els.pairForm.fire('submit');await tick();
 assert.equal(els.player.hidden,false);assert.equal(els.trackTitle.textContent,'Moonlight Signal');
 assert.equal(els.connectionText.textContent,'Połączony');
 assert.equal(els.toggle['data-playing'],'true');
 assert.equal(els.art.hidden,false);assert.ok(els.art.src.startsWith('data:image/png;base64,'));assert.equal(els.artLink.hidden,true);assert.match(els.pairMode.textContent,/jedno/);
 assert.equal(localStorage.map['relay-key'],'test-token');
 await els.toggle.click();await refresh();assert.equal(paused,true);assert.equal(els.toggle['data-playing'],'false');assert.equal(els.toggle['aria-label'],'Odtwórz');
 await els.toggle.click();await refresh();assert.equal(paused,false);assert.equal(position,42);assert.equal(els.toggle['data-playing'],'true');assert.equal(els.toggle['aria-label'],'Pauza');
 await els.next.click();await refresh();await tick();assert.equal(els.trackTitle.textContent,'Drugi utwór');assert.equal(els.artLink.hidden,false);assert.match(els.artLink.href,/^https:\/\/music\.apple\.com/);assert.match(els.artStatus.textContent,/katalog Apple/);multi=true;await refresh();assert.match(els.pairMode.textContent,/wiele/);
 els.seek.value='120';els.seek.fire('input');await els.seek.fire('change');await refresh();assert.equal(position,120);
 els.volume.value='65';els.volume.fire('input');await els.volume.fire('change');await refresh();assert.equal(volume,65);
 await els.shuffle.click();await refresh();assert.equal(shuffle,true);assert.equal(els.shuffle['aria-pressed'],'true');
 await els.repeat.click();await refresh();assert.equal(repeat,'List');
 els.openLibrary.click();await tick();assert.equal(els.library.open,true);assert.equal(els.libraryList.children.length,1);
 await els.libraryList.children[0].click();await tick();assert.equal(els.libraryTitle.textContent,'Testowa playlista');assert.equal(els.libraryList.children.length,1);
 await els.libraryList.children[0].click();await tick();assert.equal(els.library.open,false);assert.equal(played.playlist,'p1');assert.equal(played.track,'0');
 session=false;await refresh();assert.equal(els.next.disabled,true);assert.equal(els.trackTitle.textContent,'Oczekiwanie na muzykę');

 // The app may be open even when no media session exists.
 assert.equal(els.appPower.disabled,false);assert.equal(els.appPowerLabel.textContent,'Zamknij Apple Music');
 await els.appPower.click();await refresh();
 assert.equal(appRunning,false);assert.equal(els.appPower.disabled,false);
 assert.equal(els.appPowerLabel.textContent,'Uruchom Apple Music');assert.equal(els.trackTitle.textContent,'Apple Music jest zamknięte');
 assert.equal(els.openLibrary.disabled,true);assert.equal(els.toggle.disabled,true);assert.equal(els.art.hidden,true);
 assert.equal(localStorage.map['relay-key'],'test-token');
 powerError=true;await els.appPower.click();await refresh();
 assert.equal(appRunning,false);assert.equal(els.appPowerError.textContent,'Test power error.');assert.equal(els.appPowerError.hidden,false);
 powerError=false;await els.appPower.click();await refresh();
 assert.equal(appRunning,true);assert.equal(els.appPowerLabel.textContent,'Zamknij Apple Music');assert.equal(els.openLibrary.disabled,false);
 appControl=false;await refresh();assert.equal(els.appPower.disabled,true);
 appControl=true;await refresh();assert.equal(els.appPower.disabled,false);
 online=false;await refresh();assert.equal(els.appPower.disabled,true);assert.equal(els.connectionText.textContent,'Offline');
 els.connection.click();assert.equal(els.settings.open,true);await els.disconnect.click();assert.equal(els.pairing.hidden,false);assert.equal(localStorage.map['relay-key'],undefined);
 online=true;session=true;els.pin.value='12345678';await els.pairForm.fire('submit');await tick();
 revoked=true;await refresh();assert.equal(els.pairing.hidden,false);assert.match(els.pairError.textContent,/zastąpione/);
 assert.deepEqual(commands,['toggle','toggle','next','seek','volume','shuffle','repeat','app-close','app-open','app-open']);
 console.log('PASS simulated DOM and API: artwork data URL and Apple link, connection policy/revocation, correct pause/play state, incorrect PIN, pairing, playback, next, seek, volume, shuffle, repeat, library browsing, track selection, missing music, app open/close independent of media session, failure, offline, disconnect; every referenced element exists.');
})().catch(e=>{console.error(e);process.exitCode=1;});
