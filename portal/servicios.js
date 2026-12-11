
const $ = id => document.getElementById(id);
const overview = document.querySelectorAll('button[data-view]');
let current, failures = 0, busy = false;
for (const link of document.querySelectorAll('[data-port]')) {
  const url = new URL('/', location.href);
  url.port = link.dataset.port;
  link.href = url.href;
}
const timeLabel = value => new Date(value).toLocaleTimeString('es', {hour:'2-digit', minute:'2-digit'});

function rows(id, entries) {
  $(id).replaceChildren(...entries.map(([name,value,style]) => {
    const row=document.createElement('li'), label=document.createElement('span'), detail=document.createElement('span');
    row.className='row'; label.textContent=name; detail.textContent=value;
    if(style) detail.className=style;
    row.append(label, detail); return row;
  }));
}
function table(target, headings, values) {
  const wrap=$(target);
  if (!values.length) {
    wrap.textContent = 'Sin lecturas disponibles';
    if (document.activeElement !== wrap) wrap.removeAttribute('tabindex');
    return;
  }
  const table=document.createElement('table');
  const header=table.createTHead().insertRow();
  for(const text of headings) {
    const th=document.createElement('th');th.scope='col';th.textContent=text;header.append(th);
  }
  const body=table.createTBody();
  for(const valuesRow of values){
    const row=body.insertRow();
    valuesRow.forEach((value,i)=>{
      const cell=row.insertCell();cell.dataset.label=headings[i];
      if(value&&typeof value==='object'){
        const pill=document.createElement('span');pill.className=value.className;pill.textContent=value.text;cell.append(pill);
      } else cell.textContent=value;
    });
  }
  wrap.replaceChildren(table);
  syncTableFocus(wrap);
}
function syncTableFocus(wrap) {
  if (wrap.clientWidth && wrap.scrollWidth > wrap.clientWidth) wrap.tabIndex = 0;
  else if (document.activeElement !== wrap) wrap.removeAttribute('tabindex');
}

const tableObserver = new ResizeObserver(entries => {
  for (const {target} of entries) syncTableFocus(target);
});
document.querySelectorAll('.table-wrap').forEach(wrap => tableObserver.observe(wrap));

const formatValue=(value,unit='')=>value==null?'—':Number(value).toLocaleString('es',{maximumFractionDigits:1})+unit;
function chart(id, points, series) {
  const canvas=$(id);
  const w=canvas.clientWidth,h=canvas.clientHeight;
  if(!w || !h)return;
  const ratio=Math.min(2,window.devicePixelRatio||1);
  const width=Math.round(w*ratio),height=Math.round(h*ratio);
  if(canvas.width!==width)canvas.width=width;
  if(canvas.height!==height)canvas.height=height;
  const ctx=canvas.getContext('2d');
  ctx.setTransform(ratio,0,0,ratio,0,0);
  const left=48,right=w-(series.length>1?65:12),top=14,bottom=h-14;
  const highestTemp=Math.max(100,...points.map(([,p])=>p.temp??0));
  const tempMax=Math.ceil(highestTemp/20)*20;
  ctx.clearRect(0,0,w,h);
  ctx.font='12px system-ui';ctx.textBaseline='middle';
  for(let i=0;i<=4;i++){
    const y=bottom-i*(bottom-top)/4;
    ctx.fillStyle=palette.getPropertyValue('--soft');ctx.fillText(i*25+" %",2,y);
    if(series.some(([key])=>key==='temp')){
      ctx.fillStyle=palette.getPropertyValue('--s3');ctx.fillText(i*tempMax/4+" °C",right+7,y);
    }
    ctx.strokeStyle=palette.getPropertyValue('--chart-grid');ctx.setLineDash([6,8]);ctx.beginPath();ctx.moveTo(left,y);ctx.lineTo(right,y);ctx.stroke();
  }
  ctx.setLineDash([]);
  const start=points.length?Date.parse(points[0][0]):0;
  const end=points.length?Date.parse(points.at(-1)[0]):0;
  for(const [key,color] of series) {
    ctx.strokeStyle=color;ctx.fillStyle=color;ctx.lineWidth=2.5;ctx.setLineDash(key==='ram'?[8,4]:key==='temp'?[3,3]:[]);ctx.beginPath();let prev=false;
    points.forEach(([timestamp,data])=>{
      const value=data[key];
      if(value==null){prev=false;return;}
      const x=left+(Date.parse(timestamp)-start)*(right-left)/Math.max(1,end-start);
      const max=key==='temp'?tempMax:100;
      const y=bottom-Math.min(max,Math.max(0,value))*(bottom-top)/max;
      if(prev)ctx.lineTo(x,y);else{ctx.moveTo(x,y);ctx.arc(x,y,2,0,Math.PI*2);ctx.moveTo(x,y);}
      prev=true;
    });ctx.stroke();
  }
  $(id.replace('chart','axis')).replaceChildren(...(end>start?[start,(start+end)/2,end]:[]).map(t=>{
    const el=document.createElement('span');el.textContent=timeLabel(t);return el;
  }));
  const selected=id==='live-chart'?points.slice(-12):points;
  table(id.replace('chart','samples'),['Hora',...series.map(([key])=>({cpu:'CPU (%)',ram:'RAM (%)',temp:'Temperatura (°C)'})[key])],
    [...selected].reverse().map(([t,p])=>[timeLabel(t),...series.map(([key])=>formatValue(p[key]))]));
}
const form=$('settings-form');
const configFields=['reportMinutes','warn','shutdown','thermalRepeat','discordChart','sshDiscord','sshDetails'];
let editing=false;
function syncSettings(config){
  $('settings-mode').textContent=config.editable?'':'Edición desactivada: configura MONITOR_SETTINGS_TOKEN en el servidor.';
  for(const name of configFields){
    const field=form.elements.namedItem(name);
    field.disabled=!config.editable;
    if(!editing){
      if(field.type==='checkbox')field.checked=Boolean(config[name]);
      else field.value=config[name]??'';
    }
  }
  const warn=form.elements.namedItem('warn');
  const shutdown=form.elements.namedItem("shutdown").valueAsNumber;
  warn.setCustomValidity(warn.valueAsNumber>=shutdown?'El aviso debe ser inferior al apagado de seguridad.':'');
  $('settings-token').disabled=!config.editable;
  form.querySelector('button').disabled=!config.editable;
}
form.addEventListener('input',()=>{
  editing=true;
  if(current)syncSettings(current.settings);
});
form.addEventListener('submit',async event=>{
  event.preventDefault();
  const result=$('settings-result'),button=form.querySelector('button'),token=$('settings-token');
  button.disabled=true;
  try{
    const data=Object.fromEntries(configFields.map(name=>{
      const field=form.elements.namedItem(name);
      return [name,field.type==='checkbox'?field.checked:Number(field.value)];
    }));
    const response=await fetch('/monitor/api/settings',{method:'PUT',headers:{'Content-Type':'application/json','X-Monitor-Token':token.value},body:JSON.stringify(data)});
    if(response.status===401)throw Error('Código incorrecto o ya usado. Espera al siguiente.');
    const saved=await response.json();
    if(!response.ok)throw Error(saved.error);
    editing=false;
    if(current)current.settings=saved;
    syncSettings(saved);
    result.textContent='Ajustes guardados.';
  }catch(error){result.textContent=error.message;}finally{button.disabled=false;}
});
const poweroffDialog=$('poweroff-dialog');
const poweroffForm=$('poweroff-form');
let poweroffPending=false;
let poweroffSent=false;

$('poweroff').addEventListener('click',()=>{
  $('poweroff-error').textContent='';
  $('poweroff-code').required = true;
  poweroffDialog.showModal();
});
$('poweroff-cancel').addEventListener('click',()=>poweroffDialog.close());
poweroffDialog.addEventListener('cancel',event=>{
  if(poweroffPending)event.preventDefault();
});
poweroffDialog.addEventListener('close',()=>poweroffForm.reset());
poweroffForm.addEventListener('submit',async event=>{
  event.preventDefault();
  if(poweroffPending || poweroffSent)return;
  poweroffPending=true;
  $('poweroff-confirm').disabled=true;
  $('poweroff-cancel').disabled=true;
  $('poweroff-error').textContent='';
  try{
    const response=await fetch('/monitor/api/poweroff',{
      method:'POST',headers:{'X-Homelab-Poweroff-Code': $('poweroff-code').value},signal:AbortSignal.timeout(15000),
    }).catch(()=>null);
    if(!response)throw Error('No se pudo confirmar la orden. Comprueba si el equipo sigue encendido.');
    if(response.status===401||response.status===403)throw Error('Código incorrecto o ya usado. Espera al siguiente.');
    const result=await response.json();
    if(response.status!==202 || !result.ok)throw Error(result.error || 'No se confirmó el apagado.');
    poweroffSent=true;
    poweroffDialog.close();
    $('poweroff-status').textContent='Orden de apagado aceptada.';
    $('poweroff').disabled=true;
  }catch(error){
    $('poweroff-error').textContent=error.message;
  }finally{
    poweroffPending=false;
    $('poweroff-confirm').disabled=false;
    $('poweroff-cancel').disabled=false;
  }
});
const STATES={running:['En marcha','good'],unhealthy:['Con fallos','warn'],restarting:['Reiniciando','warn'],paused:['En pausa','warn'],created:['Creado','idle'],exited:['Detenido','down'],dead:['Caído','down'],removing:['Eliminándose','warn']};
function stateCell(state){
  const [text,level]=STATES[state]??[state,'idle'];
  return {text,className:'state-pill '+level};
}
function reasons(d){
  const list=[];
  if(d.metrics.temp!=null && d.metrics.temp>=d.settings.warn)
    list.push('Temperatura '+formatValue(d.metrics.temp,' °C')+' (aviso a '+formatValue(d.settings.warn,' °C')+')');
  if(d.containers===null) list.push('Docker no responde');
  else {
    const bad=d.containers.filter(c=>c.state!=='running');
    if(bad.length) list.push(bad.length===1?'Contenedor con problemas: '+bad[0].name:bad.length+' contenedores con problemas');
  }
  return list;
}
function status() {
  const age=current ? Math.max(0,Date.now()/1000-current.updated) : Infinity;
  const containers=current?.containers;
  let level='unknown', label='Esperando datos';
  if (!navigator.onLine) {level='down';label='Sin conexión a la red';}
  else if(failures>=2){level='down';label='Sin conexión';}
  else if(age>45){label=current?'Datos desactualizados':'Esperando datos';}
  else if(current) {
    const warning=(current.metrics.temp!=null && current.metrics.temp>=current.settings.warn) ||
      containers===null || containers?.some(c=>c.state!=='running');
    level=warning?'warn':'good'; label=warning?'Requiere atención':'Servidor operativo';
  }
  $('poweroff').disabled=!current?.poweroff_available || age>45 || failures>=2 || !navigator.onLine || poweroffSent;
  if(!poweroffSent){
    $('poweroff-status').textContent=current && !current.poweroff_available
      ? 'Apagado remoto desactivado. Requiere la clave de ajustes de Monitor.' : '';
  }
  const why=$('status-reason');
  const list=level==='warn'?reasons(current):[];
  why.hidden=!list.length;
  why.textContent=list.join(' · ');
  const badge = $('status');
  badge.className = 'badge ' + level;
  if (badge.textContent !== label) badge.textContent = label;
  $('stick').dataset.state=level;
  const mood=level==='good'?'Todo en marcha. Pincho está tranquilo.':level==='warn'?'Algo necesita atención y Pincho está sudando.':
    level==='down'?'Pincho no consigue hablar con el servidor.':current?'Las lecturas se han parado y Pincho se ha dormido.':'Pincho espera las primeras lecturas.';
  if($('mood').textContent!==mood)$('mood').textContent=mood;
  $('last').textContent=current?'Última lectura · '+timeLabel(current.updated*1000):'Sin lecturas';
}
const palette = getComputedStyle(document.documentElement);
// Los colores se leen al dibujar para seguir el tema elegido con el botón
const chartSeries = {
  'live-chart': [['cpu','--s1']],
  'history-chart': [['cpu','--s1'],['ram','--s2'],['temp','--s3']],
};
function drawChart(id,d){
  chart(id,id==='live-chart'?d.recent:d.history,chartSeries[id].map(([k,v])=>[k,palette.getPropertyValue(v)]));
}
addEventListener('homelab-tema',()=>{if(current)for(const id of Object.keys(chartSeries))drawChart(id,current);});
function draw(d) {
  const config=d.settings;
  $('identity').textContent=[d.host,d.os].filter(Boolean).join(' · ');
  $('ip').textContent=d.ips.join(' · ');
  $('uptime').textContent='Activo '+d.uptimeText;
  for(const card of $('metrics').children) {
    const k=card.dataset.key,v=d.metrics[k];
    card.querySelector('strong').textContent=v==null?'—':formatValue(v)+(k==='temp'?' °C':' %');
    card.querySelector('progress').value=v??0;
    card.querySelector('small').textContent=d.details[k]??'';
    card.classList.toggle('alto',k==='temp'&&v!=null&&v>=config.warn);
  }
  const active=d.containers?.filter(c=>c.state==='running').length;
  const docker=d.containers===null?'No disponible':active+'/'+d.containers.length+' activos';
  $('docker-count').textContent=docker; $('docker-summary').textContent='Docker · '+docker;
  const ordered=[...(d.containers??[])].sort((a,b)=>(a.state==='running')-(b.state==='running')||a.name.localeCompare(b.name));
  drawBoxes(ordered,d.containers===null?'Docker no responde.':docker);
  table('containers',['Contenedor','Estado','CPU','RAM usada','% del límite','Imagen'],ordered.map(c=>[c.name,stateCell(c.state),formatValue(c.cpu,' %'),c.ram??'—',formatValue(c.ramPct,' %'),c.image??'—']));
  $('ssh-state').textContent=d.ssh.available?(d.ssh.events.length?'Últimos accesos':'Sin accesos recientes'):'Registro no disponible';
  rows('ssh-events',d.ssh.events.map(e=>[e.time,[e.user,e.ip].filter(Boolean).join(' · ') || 'Acceso aceptado']));
  const discord=d.discord.last===null?'Sin envíos comprobados':d.discord.ok?'Último envío correcto':'Último envío fallido';
  $('discord-summary').textContent='Discord · '+discord;
  rows('discord-info',[['Estado',discord,d.discord.ok?'good':''],['Último intento',d.discord.last===null?'—':timeLabel(d.discord.last*1000)],['Avisos SSH',config.sshDiscord?'Activados':'Desactivados'],['Informe',config.reportMinutes? 'Cada '+config.reportMinutes+' min':'Desactivado']]);
  drawSecurity(d.security);
  drawActivity();
  syncSettings(config);
  for(const id of Object.keys(chartSeries))drawChart(id,d);
  status();
}
function showSection(name, moveFocus = false) {
  const button = Array.from(overview).find(item => item.dataset.view === name);
  if (!button) return;
  for (const item of overview) item.setAttribute('aria-pressed', String(item === button));
  for (const panel of document.querySelectorAll('[data-section]')) panel.hidden = panel.id !== name;
  if (moveFocus) $('heading-' + name)?.focus();
}

function sectionFromLocation() {
  const target = location.hash.slice(1);
  const name = target || 'resumen';
  const activeSection = document.activeElement?.closest?.('[data-section]');
  showSection(name, Boolean(activeSection && activeSection.id !== name));
}

for (const button of overview) {
  button.addEventListener('click', () => {
    const name = button.dataset.view;
    if (location.hash !== '#' + name) history.pushState(null, '', '#' + name);
    showSection(name, true);
  });
}
window.addEventListener('popstate', sectionFromLocation);
window.addEventListener('hashchange', sectionFromLocation);
sectionFromLocation();
const chartObserver=new ResizeObserver(entries=>{
  if(!current)return;
  for(const {target} of entries)drawChart(target.id,current);
});
document.querySelectorAll('canvas.chart').forEach(el=>chartObserver.observe(el));
async function refresh(){
  if (busy) return;
  busy = true;
  const refreshButton = $('refresh');
  refreshButton.setAttribute('aria-disabled', 'true');
  refreshButton.textContent = 'Actualizando…';
  try {
    const r=await fetch('/monitor/api/status',{cache:'no-store',signal:AbortSignal.timeout(4500)});
    if(!r.ok)throw Error(r.status);const snapshot=await r.json();
    if(!snapshot.metrics)throw Error('Lecturas aún no disponibles');
    current=snapshot;failures=0;draw(current);
  } catch {
    failures++;
    status();
  } finally {
    busy = false;
    refreshButton.setAttribute('aria-disabled', 'false');
    refreshButton.textContent = failures ? 'Reintentar conexión' : 'Actualizar ahora';
  }
}
$('refresh').addEventListener('click',refresh);
let refreshTimer;
function scheduleRefresh() {
  clearTimeout(refreshTimer);
  if (document.hidden || !navigator.onLine) return;
  const delay = Math.min(60000, 10000 * 2 ** Math.min(failures, 3));
  refreshTimer = setTimeout(refreshVisible, delay);
}
async function refreshVisible() {
  if (document.hidden || !navigator.onLine) return;
  await refresh();
  scheduleRefresh();
}
document.addEventListener('visibilitychange', () => {
  clearTimeout(refreshTimer);
  refreshVisible();
});
window.addEventListener('offline', () => { status(); scheduleRefresh(); });
window.addEventListener('online', refreshVisible);
refreshVisible();
$('logout').addEventListener('click', async () => {
  const button = $('logout');
  button.setAttribute('aria-disabled', 'true');
  button.textContent = 'Cerrando…';
  try {
    await fetch('/_logout', {method: 'POST', cache: 'no-store', signal: AbortSignal.timeout(4500)});
  } catch {}
  location.replace('/_login');
});
const dateTime=seconds=>new Date(seconds*1000).toLocaleString('es',{weekday:'short',day:'numeric',month:'short',hour:'2-digit',minute:'2-digit'});
const hours=seconds=>seconds>=3600?Math.round(seconds/3600)+' h':Math.max(1,Math.round(seconds/60))+' min';
function drawSecurity(security){
  const trivy=security?.trivy, drive=security?.drive;
  if(trivy){
    $('trivy-state').textContent='Último análisis: '+dateTime(trivy.scanned)+' · '+trivy.critical+' críticas, '+trivy.high+' altas (con parche disponible)'+(trivy.dbUpdated?' · Base de vulnerabilidades del '+new Date(trivy.dbUpdated*1000).toLocaleDateString('es')+(Date.now()/1000-trivy.dbUpdated>30*86400?' (antigua: ./escanear-imagenes.sh --actualizar)':''):'');
    table('trivy',['Imagen','Críticas','Altas','Principales'],trivy.images.map(i=>[
      i.image, i.error?{text:'Error',className:'state-pill warn'}:{text:String(i.critical),className:'state-pill '+(i.critical?'down':'good')},
      i.error?'—':String(i.high), i.error||i.top.map(v=>v.id+' ('+v.pkg+(v.fixed?' → '+v.fixed:'')+')').join(', ')||'—']));
  }
  if(drive){
    $('drive-state').textContent=drive.quarantined?drive.quarantined+' archivo(s) en cuarentena':'Ningún archivo en cuarentena';
    table('quarantine',['Fecha','Archivo','Motivo'],drive.last.map(e=>[dateTime(e.time),e.name,e.reason]));
  }
}
let bansBusy=false;
async function refreshBans(){
  if(bansBusy||document.hidden)return;
  bansBusy=true;
  try{
    const r=await fetch('/api/seguridad',{cache:'no-store',signal:AbortSignal.timeout(4500)});
    if(!r.ok)throw Error(r.status);
    const data=await r.json();
    $('bans-state').textContent=!data.enabled?'CrowdSec no está configurado.':data.synced==null?'Esperando a CrowdSec…':
      data.count?data.count+' IP(s) bloqueadas. Para desbloquear: docker compose exec crowdsec cscli decisions delete --ip IP':'Ninguna IP bloqueada.';
    $('security-summary').textContent='CrowdSec · '+(data.enabled&&data.synced!=null&&data.synced<60?'activo':'sin conexión');
    lastBans=data;drawActivity();
    table('bans',['IP','Motivo','Queda'],data.blocked.map(b=>[b.value,b.reason,hours(b.remaining)]));
  }catch{
    $('bans-state').textContent='No se pudo consultar CrowdSec.';
  }finally{bansBusy=false;}
}
refreshBans();
setInterval(refreshBans,30000);

/* Carruseles de contenedores y actividad */
let lastBans=null;
const carousels=new Map();
function carousel(track){
  if(carousels.has(track))return carousels.get(track);
  const box=track.closest('.carrusel'),dots=box.querySelector('.puntos'),prev=box.querySelector('[data-prev]'),next=box.querySelector('[data-next]');
  const items=()=>[...track.children].filter(el=>!el.classList.contains('vacio'));
  /* Una parada por cada posición a la que el scroll llega de verdad: si caben varias
     tarjetas a la vez, las últimas comparten la posición final y no tienen punto propio. */
  const stops=()=>{
    const list=items();if(!list.length)return[];
    const max=Math.max(0,track.scrollWidth-track.clientWidth),base=list[0].offsetLeft,out=[];
    for(const el of list){const x=Math.min(max,el.offsetLeft-base);if(!out.length||x-out.at(-1)>4)out.push(x);}
    if(max-out.at(-1)>4)out.push(max);
    return out;
  };
  const index=()=>{const s=stops(),x=track.scrollLeft;let m=0;s.forEach((v,i)=>{if(Math.abs(v-x)<Math.abs(s[m]-x))m=i;});return m;};
  const go=i=>{const s=stops();if(!s.length)return;track.scrollTo({left:s[Math.max(0,Math.min(s.length-1,i))]});};
  const sync=()=>{
    const s=stops(),i=index();
    if(dots.children.length!==s.length)dots.replaceChildren(...s.map((_,j)=>{const b=document.createElement('button');b.type='button';b.setAttribute('aria-label',(j+1)+' de '+s.length);b.addEventListener('click',()=>go(j));return b;}));
    [...dots.children].forEach((b,j)=>b.setAttribute('aria-current',String(j===i)));
    dots.style.visibility=s.length<2?"hidden":"";
    prev.disabled=track.scrollLeft<4;next.disabled=track.scrollLeft+track.clientWidth>=track.scrollWidth-4;
  };
  prev.addEventListener('click',()=>go(index()-1));
  next.addEventListener('click',()=>go(index()+1));
  track.addEventListener('keydown',e=>{if(e.key==='ArrowRight'){e.preventDefault();go(index()+1);}if(e.key==='ArrowLeft'){e.preventDefault();go(index()-1);}});
  track.addEventListener('scroll',sync,{passive:true});
  const carouselObserver=new ResizeObserver(sync);carouselObserver.observe(track);
  carousels.set(track,sync);return sync;
}
function fill(track,cards,empty){
  if(!cards.length){const p=document.createElement('p');p.className='muted vacio';p.textContent=empty;track.replaceChildren(p);}
  else track.replaceChildren(...cards);
  carousel(track)();
}
function drawBoxes(list,summary){
  $('cajas-count').textContent=summary;
  const model=$('t-caja').content.firstElementChild;
  fill($('cajas'),list.map(c=>{
    const card=model.cloneNode(true),[text,level]=STATES[c.state]??[c.state,'idle'];
    card.classList.toggle('mal',c.state!=='running');
    card.querySelector('h3').textContent=c.name;
    const pill=card.querySelector('.state-pill');pill.textContent=text;pill.classList.add(level);
    card.querySelector('small').textContent=c.state==='running'?'CPU '+formatValue(c.cpu,' %')+' · '+(c.ram??'—'):(c.image??'');
    return card;
  }),'Docker no responde o no hay contenedores.');
}
const ICONS={ssh:'M4 8h40v32H4z M12 18l7 5-7 5m11 0h9',bloq:'M24 5l15 6v11c0 9-6 15-15 20-9-5-15-11-15-20V11z M17 17l14 14m0-14L17 31',ok:'M24 5l15 6v11c0 9-6 15-15 20-9-5-15-11-15-20V11z M16 24l6 6 11-12',disc:'M8 10h32v22H22l-9 7v-7H8z M16 21h16'};
function eventCard(icon,title,detail,when){
  const card=document.createElement('article');card.className='ev';
  const svg=document.createElementNS('http://www.w3.org/2000/svg','svg');svg.setAttribute('viewBox','0 0 48 48');svg.setAttribute('aria-hidden','true');
  const path=document.createElementNS('http://www.w3.org/2000/svg','path');path.setAttribute('d',ICONS[icon]);svg.append(path);
  const h=document.createElement('h3');h.textContent=title;
  const small=document.createElement('small');small.textContent=detail;
  card.append(svg,h,small);
  if(when){const t=document.createElement('time');t.textContent=when;card.append(t);}
  return card;
}
function drawActivity(){
  const cards=[];
  if(current?.ssh?.available)for(const e of current.ssh.events.slice(0,4))cards.push(eventCard('ssh','Acceso SSH aceptado',[e.user,e.ip].filter(Boolean).join(' · ')||'Acceso aceptado',e.time));
  if(lastBans?.enabled)cards.push(lastBans.count?eventCard('bloq',lastBans.count+' IP bloqueada'+(lastBans.count>1?'s':'')+' por CrowdSec','Detalle en Seguridad',''):eventCard('ok','CrowdSec vigilando','Ninguna IP bloqueada ahora',''));
  if(current?.discord&&current.discord.last!==null)cards.push(eventCard('disc',current.discord.ok?'Aviso enviado a Discord':'Fallo al enviar a Discord','Último intento',timeLabel(current.discord.last*1000)));
  fill($('actividad'),cards,'Sin actividad reciente.');
}

/* Aparición suave al hacer scroll, apagada con «reducir movimiento» */
if(!matchMedia('(prefers-reduced-motion: reduce)').matches&&'IntersectionObserver' in window){
  document.documentElement.classList.add('rv-on');
  const revealObserver=new IntersectionObserver(entries=>{for(const e of entries)if(e.isIntersecting){e.target.classList.add('in');revealObserver.unobserve(e.target);}},{rootMargin:'0px 0px -8% 0px',threshold:.12});
  document.querySelectorAll('.rv').forEach(el=>revealObserver.observe(el));
}
document.addEventListener('visibilitychange',()=>document.body.classList.toggle('pausa',document.hidden));
