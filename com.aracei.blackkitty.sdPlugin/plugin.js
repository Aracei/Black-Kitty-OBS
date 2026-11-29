'use strict';
// No third-party dependencies. Uses the WebSocket implementation in Stream Deck's Node 24 runtime.
const {createHash,randomUUID}=require('node:crypto');
const args=process.argv.slice(2),arg=k=>args[args.indexOf(k)+1];
const port=Number(arg('-port')),uuid=arg('-pluginUUID'),register=arg('-registerEvent');
if(!Number.isInteger(port)||port<1||!uuid||!register)throw Error('Start from Stream Deck');
const scope='com.aracei.blackkitty.v1',moods=new Set(['normal','delight','panic','angry','crying','contempt','frustration','surprise','break']);
const sd=new WebSocket(`ws://127.0.0.1:${port}`),keys=new Map(),inspectors=new Set(),instances=new Map();
let obs=null,identified=false,settings=null,retryAt=0,reason='Ожидание настройки',lastQuery=0,firstQuery=0,requestNo=0;
const requests=new Map();
function emit(event,context,payload){if(sd.readyState===1)sd.send(JSON.stringify({event,context,...(payload===undefined?{}:{payload})}));}
function digest(v){return createHash('sha256').update(v).digest('base64')}
function current(){const t=Date.now();for(const [id,v] of instances)if(t-v.seen>2600)instances.delete(id);return instances.size===1?[...instances.values()][0]:null;}
function label(){const v=current();return !identified?reason:instances.size>1?'Найдено несколько котов. Оставьте один браузерный источник.':!v?'OBS подключён; откройте совместимую версию Black Kitty.':`Кот подключён · ${v.active}`;}
function render(){const v=current();for(const [context,k] of keys){const state=v?.active===k.mood?1:0;if(k.state!==state){k.state=state;emit('setState',context,{state});}}const status=label();for(const context of inspectors)emit('sendToPropertyInspector',context,{status});}
function closeObs(){const old=obs;obs=null;identified=false;instances.clear();requests.clear();firstQuery=lastQuery=0;if(old){try{old.close()}catch{}}}
function configure(raw){const p=Number(raw?.port??4455);const next={port:Number.isInteger(p)&&p>=1&&p<=65535?p:4455,password:typeof raw?.password==='string'?raw.password:''};if(settings&&settings.port===next.port&&settings.password===next.password)return;settings=next;closeObs();retryAt=0;reason='Подключение к OBS…';connect();render();}
function connect(){if(!settings||obs||Date.now()<retryAt)return;reason='Подключение к OBS…';let s;try{s=new WebSocket(`ws://127.0.0.1:${settings.port}`,'obswebsocket.json')}catch{retryAt=Date.now()+3000;return;}obs=s;const timeout=setTimeout(()=>{if(obs===s&&!identified){reason='Тайм-аут OBS';s.close();}},8000);
 s.addEventListener('message',ev=>{if(obs!==s)return;let m;try{m=JSON.parse(ev.data)}catch{return}const d=m.d||{};
 if(m.op===0){const a=d.authentication;const data={rpcVersion:1,eventSubscriptions:1};if(a)data.authentication=digest(digest(settings.password+a.salt)+a.challenge);s.send(JSON.stringify({op:1,d:data}));}
 else if(m.op===2){clearTimeout(timeout);identified=true;reason='OBS подключён';query();render();}
 else if(m.op===5&&d.eventType==='CustomEvent'){const e=d.eventData||{};if(e.scope!==scope||e.type!=='status'||typeof e.instance!=='string'||(e.protocol!==1&&!['0.9.1','0.9.2','0.9.3'].includes(e.version))||!moods.has(e.selected)||!(moods.has(e.active)||e.active==='sleep'))return;instances.set(e.instance,{...e,seen:Date.now()});render();}
 else if(m.op===7){const p=requests.get(d.requestId);requests.delete(d.requestId);if(p?.context&&!d.requestStatus?.result)emit('showAlert',p.context);}
 });
 s.addEventListener('error',()=>{if(obs===s)reason='OBS недоступен. Проверьте WebSocket и порт.'});
 s.addEventListener('close',ev=>{clearTimeout(timeout);if(obs!==s)return;closeObs();reason=ev.code===4009?'Неверный пароль OBS':'Нет связи с OBS';retryAt=Date.now()+(ev.code===4009?10000:3000);render();});
}
function broadcast(event,context){if(!identified||obs?.readyState!==1){if(context)emit('showAlert',context);return false;}const requestId=String(++requestNo);requests.set(requestId,{context,time:Date.now()});obs.send(JSON.stringify({op:6,d:{requestType:'BroadcastCustomEvent',requestId,requestData:{eventData:{scope,nonce:randomUUID(),...event}}}}));return true;}
function query(){if(broadcast({type:'query'})){lastQuery=Date.now();if(!firstQuery)firstQuery=lastQuery;}}
sd.addEventListener('open',()=>{sd.send(JSON.stringify({event:register,uuid}));emit('getGlobalSettings',uuid);});
sd.addEventListener('message',ev=>{let m;try{m=JSON.parse(ev.data)}catch{return}const {event,context,action,payload}=m;
 if(event==='didReceiveGlobalSettings'){configure(payload?.settings||{});return;}
 const mood=typeof action==='string'?action.split('.').at(-1):'';
 if(event==='willAppear'&&moods.has(mood)){keys.set(context,{mood,state:-1});render();}
 else if(event==='willDisappear'){keys.delete(context);inspectors.delete(context);}
 else if(event==='propertyInspectorDidAppear'){inspectors.add(context);render();}
 else if(event==='propertyInspectorDidDisappear'){inspectors.delete(context);}
 else if(event==='sendToPlugin'&&payload?.type==='status'){inspectors.add(context);render();}
 else if(event==='keyDown'&&moods.has(mood)){const v=current();if(!v||Date.now()-firstQuery<500){emit('showAlert',context);query();return;}broadcast({type:'mood',instance:v.instance,mood},context);}
});
sd.addEventListener('close',()=>{closeObs();process.exit(0)});sd.addEventListener('error',()=>{});
setInterval(()=>{if(!obs)connect();if(identified&&Date.now()-lastQuery>=800)query();for(const [id,p] of requests)if(Date.now()-p.time>3000){requests.delete(id);if(p.context)emit('showAlert',p.context);}render();},250);
