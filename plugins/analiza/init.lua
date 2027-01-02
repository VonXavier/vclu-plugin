--[[
    Analiza Grenton (@vonxavier/analiza, Plugin API 2)

    Kreator generuje moduł. Moduł (poza piaskownicą) tylko CZYTA:
      - zdarzenia z StateBus ("state_changed"): strumień na żywo, liczniki, serie przełączeń;
      - rejestr obiektów: nazwy i stany;
      - zdrowie CLU: co N sekund get(0) (Uptime), po kolei, z czasem odpowiedzi;
      - 0.18.0: bez collectgarbage w module (w gopher-lua to pełny GC na pętli zdarzeń), zapisy i porządki w kawałkach
        po ok. 20 ms, ograniczony /api/live, tik kontrolny pętli vCLU, lista wolnych odpowiedzi CLU (>150 ms)
        z informacją, czy pętla vCLU była wtedy zablokowana, rozmiary tablic modułu co 10 min (log + /api/live);
      - 0.20.0: licznik rejestracji subskrypcji (SYSTEM:clientRegister) na każdym CLU od jego startu: rej i obj, tempo/h,
        historia 20 cykli (od restartu do restartu), limit z mediany pełnych cykli i prognoza restartu; liczone z obserwacji
        RemoteSubscription.activeSubscriptions co 10 s, bez zapytań do CLU;
      - pamięć Lua w CLU (0.17.0): co kilka minut jedno zapytanie collectgarbage('count') na CLU, seria KB,
        trend i prognoza w karcie zdrowia, ostatnie pomiary w czarnej skrzynce; opcjonalnie (domyślnie wyłączone)
        sprzątanie collectgarbage('collect') co N minut (min. 30);
      - opcjonalnie om.lua / user.lua z kopii pluginu OM (audyt i mapa).
    Strona: http://<vCLU>:<port>/analiza  (login admin, hasło z kreatora).
    Audyt i mapa liczą się w przeglądarce, także z pliku .omp, który nie opuszcza komputera.
]]

local VERSION = "0.20.1"
local MIN_PASSWORD = 8

local plugin = Plugin:new("analiza", {
    name = "Analiza Grenton",
    version = VERSION,
    description = "Live analysis of a Grenton installation"
})
if type(plugin.moduleCode) ~= "function" then
    error("@vonxavier/analiza needs vclu 1.14 or newer", 0)
end

-- Hasło zostaje w pluginie, moduł tylko pyta o zgodność nagłówka
function plugin:check(header)
    local pass = plugin:secret("password")
    if type(pass) ~= "string" or #pass < MIN_PASSWORD then return false end
    local want = plugin:basicAuth("admin", pass)
    if type(want) == "table" then want = want.Authorization end
    return header == want
end

function plugin:getVersion() return VERSION end

-- Kafelek na liście Dashboardów vCLU. Port: ten z ustawień (moduł nie zna portu serwera uruchomionego przez inny moduł)
local port = 8081
local showTile = false                  -- kafelek tylko na życzenie (ustawienie "tile")
local function host(v)
    v = tostring(v or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("^https?://", ""):gsub("[:/].*$", "")
    if #v > 0 and #v <= 100 and v:match("^[%w%.%-]+$") and v ~= "0.0.0.0" then return v end
end

local function buildDashboard()
    if not showTile or type(plugin.dashboard) ~= "function" then return end
    local ip = host(plugin:kvGet("ip"))
    local d = plugin:dashboard("panel"):icon("activity"):auth("session"):section("Analiza Grenton", "activity")
    if ip then
        d:link("open", "Otwórz analizę", "box-arrow-up-right", "http://" .. ip .. ":" .. port .. "/analiza")
    else
        d:status("open", "Zapisz moduł w Konfiguruj", "info-circle", function() return "brak adresu" end)
    end
    d:build()
end

local function tile()
    local ok, err = pcall(buildDashboard)
    if not ok then plugin:log("warn", "kafelek w Dashboardach: " .. tostring(err)) end
end

-- InfluxDB: własne ustawienia, bez zależności od innych pluginów
local influx

local function urlenc(v)
    return (tostring(v):gsub("[^%w%-_%.~]", function(c) return string.format("%%%02X", c:byte()) end))
end

local function influxSetup(cfg)
    influx = nil
    if not cfg or cfg.influx ~= true then return end
    local base = tostring(cfg.influxHost or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("/+$", "")
    if base ~= "" and not base:match("^https?://") then base = "http://" .. base end
    local token = plugin:secret("influxToken")
    if not (base:match("^https?://[%w%.%-]+$") or base:match("^https?://[%w%.%-]+:%d+$"))
        or type(token) ~= "string" or token == "" then
        plugin:log("warn", "InfluxDB: podaj adres (np. http://127.0.0.1:8086) i token")
        return
    end
    local org = tostring(cfg.influxOrg or "")
    local bucket = tostring(cfg.influxBucket or "")
    if org == "" then org = "dom" end
    if bucket == "" then bucket = "vclu" end
    influx = { url = base .. "/api/v2/write?precision=s&org=" .. urlenc(org) .. "&bucket=" .. urlenc(bucket),
               token = token }
end

--- Adres zapisu i token dla modułu albo nil
function plugin:influxConfig()
    if not influx then return nil end
    return { url = influx.url, token = influx.token }
end

plugin:onInit(function(cfg)
    influxSetup(cfg)
    showTile = cfg ~= nil and cfg.tile == true
    port = math.floor(tonumber(cfg and cfg.port) or 8081)
    tile()
end)

function plugin:setAddress(ip)
    ip = host(ip)
    if not ip or ip == plugin:kvGet("ip") then return end
    plugin:kvSet("ip", ip)
    tile()
end

local PAGE = [=====[
<!DOCTYPE html>
<html lang="pl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Analiza Grenton</title>
<style>
 :root{--bg:#141a23;--card:#1e2633;--line:#303b4b;--tx:#e6e9ee;--mut:#98a3b3;--ac:#27c2a5;--warn:#f0c060;--bad:#ff7b72}
 *{box-sizing:border-box} body{margin:0;background:var(--bg);color:var(--tx);font:14px/1.45 "Segoe UI",system-ui,sans-serif}
 header{position:sticky;top:0;background:var(--bg);border-bottom:1px solid var(--line);padding:8px 12px;display:flex;gap:6px;flex-wrap:wrap;align-items:center;z-index:2}
 header b{margin-right:8px} main{padding:12px;max-width:1200px;margin:0 auto}
 button{background:var(--line);color:var(--tx);border:0;border-radius:7px;padding:7px 12px;cursor:pointer;font:inherit}
 button.on{background:var(--ac);color:#08211d;font-weight:600}
 input{background:var(--card);color:var(--tx);border:1px solid var(--line);border-radius:7px;padding:7px 10px;font:inherit;max-width:100%}
 section{display:none} section.on{display:block}
 .cards{display:grid;grid-template-columns:repeat(auto-fill,minmax(280px,1fr));gap:10px}
 .card{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:12px;margin-bottom:10px;overflow:auto}
 h3{margin:0 0 8px;font-size:15px} table{width:100%;border-collapse:collapse} td,th{text-align:left;padding:4px 8px 4px 0;border-bottom:1px solid var(--line);vertical-align:top;overflow-wrap:anywhere}
 th{color:var(--mut);font-weight:500} .m{color:var(--mut);font-size:12px} .warn{color:var(--warn)} .bad{color:var(--bad)} .ok{color:var(--ac)}
 .link{cursor:pointer;color:var(--ac)} pre{background:var(--bg);padding:10px;border-radius:7px;overflow:auto;max-height:320px;font-size:12px}
 #alerts2 td:first-child,#alerts2 button{white-space:nowrap} details{margin-top:6px} summary{cursor:pointer}
 .types,.row{display:flex;flex-wrap:wrap;gap:6px;margin-top:8px} th{white-space:nowrap} #events td:first-child{white-space:nowrap}
 #graph{overflow:auto} svg text{fill:var(--tx);font:12px "Segoe UI",sans-serif}
</style>
</head>
<body>
<header>
 <b>Analiza Grenton</b>
 <button data-t="live" class="on">Na żywo</button>
 <button data-t="alerts2">Alerty</button>
 <button data-t="report">Raport</button>
 <button data-t="work">Czas pracy</button>
 <button data-t="timeline">Oś czasu</button>
 <button data-t="watch">Pod obserwacją</button>
 <button data-t="health">Zdrowie</button>
 <button data-t="history">Historia</button>
 <button data-t="audit">Audyt</button>
 <button data-t="map">Mapa</button>
 <button data-t="filters">Filtry</button>
 <button data-t="packages">Paczki</button>
 <span id="status" class="m" role="status">łączę…</span>
</header>
<main>
<div class="card" id="object" hidden></div>
<section id="history">
 <div class="card"><h3>Zdarzenia: ostatnie 24 godziny</h3><div id="h24"></div></div>
 <div class="card"><h3>Zdarzenia: ostatnie 7 dni</h3><div id="h7"></div></div>
 <div class="cards" id="hlat"></div>
 <div class="m" id="hinfo"></div>
</section>
<section id="packages">
 <div class="card"><h3>Paczki logów (jedna na dobę)</h3><div id="pinfo" class="m" role="status"></div><table><tbody id="plist"></tbody></table></div>
</section>
<section id="report">
 <div id="repinfo" class="m" role="status"></div>
 <div id="replist"></div>
</section>
<section id="work">
 <div class="card"><h3>Czas pracy wyjść, ściemniaczy i LED</h3><select id="wday"></select> <span id="workinfo" class="m" role="status"></span>
  <table><thead><tr><th>Obiekt</th><th>Czas włączenia</th><th>Załączeń</th></tr></thead><tbody id="worklist"></tbody></table></div>
</section>
<section id="timeline">
 <div class="card"><h3>Wspólna oś czasu (do 6 obiektów)</h3>
  <input id="tpath" placeholder="id lub nazwa obiektu" list="tnodes"><datalist id="tnodes"></datalist> <button id="tadd">Dodaj</button>
  <select id="trange"><option value="600">10 minut</option><option value="3600" selected>1 godzina</option><option value="21600">6 godzin</option><option value="86400">24 godziny</option></select>
  <div class="row" id="tchips"></div><div id="tinfo" class="m" role="status"></div></div>
 <div class="card" id="tgraph"></div>
 <div class="card"><h3>Co po czym</h3><table><tbody id="tlist"></tbody></table></div>
</section>
<section id="alerts2">
 <div class="card"><h3>Własny alarm</h3>
  <input id="apath" placeholder="pełne id obiektu" list="anodes"><datalist id="anodes"></datalist>
  <select id="aop"><option value="on">włączony</option><option value="off">wyłączony</option><option value="below">poniżej</option><option value="above">powyżej</option></select>
  <input id="aval" type="number" step="any" placeholder="próg">
  dłużej niż <input id="amin" type="number" min="0" placeholder="minut">
  <label><input type="checkbox" id="anotify"> powiadom</label> <button id="aadd">Dodaj</button>
  <div id="ainfo" class="m" role="status"></div><table><tbody id="alist"></tbody></table></div>
 <div class="card"><h3>Aktywne</h3><table><tbody id="aactive"></tbody></table></div>
 <div class="card"><h3>Wyciszone</h3><table><tbody id="amuted"></tbody></table></div>
 <div class="card"><h3>Minione (od startu)</h3><table><tbody id="apast"></tbody></table></div>
</section>
<section id="watch">
 <div class="card"><h3>Dodaj do obserwacji</h3>
  <input id="wpath" placeholder="id obiektu lub CLU" list="wnodes"><datalist id="wnodes"></datalist> <button id="wadd">Obserwuj</button>
  <div id="winfo" class="m" role="status"></div></div>
 <div id="wlist"></div>
</section>
<section id="filters">
 <div class="card"><h3>Nowa reguła</h3>
  <p class="m">Obiekt: pełne id, fragment nazwy (np. Voltage) albo wzorzec z * (np. CLU*.ANA*). Wielkość liter nie ma znaczenia.</p>
  <input id="rpattern" placeholder="obiekt lub wzorzec" list="rnodes"><datalist id="rnodes"></datalist>
  <select id="rmode">
   <option value="ignore">ignoruj całkiem</option>
   <option value="move">przenieś do zakładki</option>
   <option value="cross">pokaż tylko przekroczenie i powrót</option>
   <option value="outside">pokaż zmiany poza zakresem</option>
   <option value="inside">pokaż zmiany w zakresie</option>
  </select>
  <input id="rtab" placeholder="nazwa zakładki" list="rtabs" maxlength="40"><datalist id="rtabs"></datalist>
  <input id="rmin" type="number" step="any" placeholder="od (min)"> <input id="rmax" type="number" step="any" placeholder="do (maks.)">
  <button id="radd">Dodaj</button>
  <div id="rinfo" class="m" role="status"></div></div>
 <div class="card"><h3>Reguły</h3><p class="m">Gdy pasuje kilka, działa pierwsza od góry.</p><table><tbody id="rules"></tbody></table></div>
</section>
<section id="live" class="on">
 <div class="card"><input id="filter" placeholder="filtruj: nazwa, id, źródło"> <button id="pause">Pauza</button> <button id="csv">Zapisz CSV</button><div class="types"></div></div>
 <div class="row" id="views" style="margin:0 0 10px"></div>
 <div id="alerts"></div>
 <div class="card"><h3>Zdarzenia</h3><table><thead><tr><th>Czas</th><th>Obiekt</th><th>Zmiana</th><th>Kto</th></tr></thead><tbody id="events"></tbody></table></div>
 <div class="card"><h3>Najaktywniejsze (24 h)</h3><table><tbody id="top"></tbody></table></div>
</section>
<section id="health">
 <div class="cards" id="clus"></div>
 <div class="card"><h3>Wolne odpowiedzi CLU (ponad 150 ms)</h3><div id="slowinfo" class="m"></div>
  <table><thead><tr><th>Czas</th><th>CLU</th><th>Odpowiedź</th><th>Pętla vCLU w tym czasie</th></tr></thead><tbody id="slowlist"></tbody></table></div>
 <div class="card"><h3>Rozmiary tablic modułu (co 10 minut)</h3><div id="sizes" class="m"></div></div>
 <div class="card"><h3>Czarna skrzynka (restarty i brak odpowiedzi)</h3><div id="boxlist" class="m"></div></div>
 <div class="card"><h3>Wszystkie obiekty</h3><div class="types"></div><input id="ofilter" placeholder="szukaj"> <table><thead><tr><th>Obiekt</th><th>Stan</th><th>Zmian 24 h</th><th>Ostatnia</th></tr></thead><tbody id="objs"></tbody></table></div>
</section>
<section id="audit">
 <div class="card"><h3>Zmiany obiektów (to, co widzi vCLU)</h3><div id="chlist" class="m"></div></div>
 <div class="card"><h3>Konfiguracja do analizy</h3>
  <p>Wczytaj projekt <b>.omp</b> (najpełniej: nazwy, zdarzenia, skrypty) albo pliki <b>om.lua</b> i <b>user.lua</b>. Pliki są czytane w przeglądarce i nigdzie nie są wysyłane.</p>
  <input type="file" id="file" multiple accept=".omp,.zip,.lua"> <button id="fromom">Pobierz z pluginu OM</button>
  <div id="src" class="m" role="status"></div></div>
 <div id="findings"></div>
</section>
<section id="map">
 <div class="card"><input id="mfilter" placeholder="szukaj obiektu lub skryptu" list="nodes"><datalist id="nodes"></datalist>
  <span class="m">Kliknij węzeł, żeby zobaczyć, co nim steruje (z lewej) i czym on steruje (z prawej).</span></div>
 <div class="card" id="graph">Najpierw wczytaj konfigurację w zakładce Audyt.</div>
 <div class="card" id="detail" hidden></div>
</section>
</main>
<script>
const $=i=>document.getElementById(i), arr=x=>Array.isArray(x)?x:[];
function el(tag,text,cls){const e=document.createElement(tag); if(text!=null)e.textContent=text; if(cls)e.className=cls; return e}
function row(body,cells){const r=body.insertRow(); for(const c of cells){const td=r.insertCell(); if(c instanceof Node)td.append(c); else td.textContent=c??''} return r}
const clock=t=>t?new Date(t*1000).toLocaleTimeString('pl'):'–';
const when=t=>t?new Date(t*1000).toLocaleString('pl'):'–';
document.querySelectorAll('[data-t]').forEach(b=>b.onclick=()=>show(b.dataset.t));
function show(id){
  document.querySelectorAll('[data-t]').forEach(b=>b.classList.toggle('on',b.dataset.t===id));
  document.querySelectorAll('section').forEach(s=>s.classList.toggle('on',s.id===id));
  if(id==='health'||id==='live')loadObjects();
  if(id==='health')loadBox();
  if(id==='report')loadReport();
  if(id==='work')loadWork();
  if(id==='timeline')drawTimeline();
  if(id==='alerts2')loadAlarms();
  if(id==='audit')loadChanges();
  if(id==='history')loadHistory();
  if(id==='filters')loadRules();
  if(id==='watch')loadWatch();
  if(id==='alerts2')loadAlerts();
  if(id==='packages')loadPackages();
  if(id==='audit')audit();
  if(id==='map')draw();
}
async function api(p){const r=await fetch('/analiza/api/'+p,{cache:'no-store'}); if(!r.ok)throw new Error('HTTP '+r.status); return r.json()}

/* ---- na żywo ---- */
let since=0, events=[], paused=false, objects={}, started=0;
const label=p=>{const o=objects[p]; return o&&o.name?o.name+' ('+p+')':p};
/* ---- zakładki typów: litery z id obiektu, np. CLU1.DOU0001 -> DOU ---- */
const TYPES={DOU:'Wyjścia',DIN:'Wejścia',ROL:'Rolety',DIM:'Ściemniacze',LED:'LED',ANA:'Analogowe',PAN:'Panele',BUT:'Przyciski',
  THE:'Termostaty',ONE:'1-Wire',HUM:'Wilgotność',PRE:'Obecność',POW:'Zasilanie'};
let type='';
try{type=localStorage.getItem('analiza.type')||''}catch{}
const typeOf=p=>(/\.([A-Z]+)\d+$/.exec(p)||[])[1]||'inne';
const ofType=p=>!type||typeOf(p)===type;
function renderTypes(){
  const found=new Set([...Object.keys(objects),...events.map(e=>e.path)].map(typeOf));
  if(type)found.add(type);
  const list=['',...[...found].sort((a,b)=>(TYPES[a]||a).localeCompare(TYPES[b]||b,'pl'))];
  for(const box of document.querySelectorAll('.types'))box.replaceChildren(...list.map(t=>{
    const b=el('button',t?(TYPES[t]||t):'Wszystkie',t===type?'on':null);
    b.onclick=()=>{type=t; try{localStorage.setItem('analiza.type',t)}catch{} renderObjects(); renderEvents()};
    return b;
  }));
}
function renderEvents(){
  const f=$('filter').value.toLowerCase(), b=$('events'); b.replaceChildren();
  let n=0;
  for(let i=events.length-1;i>=0&&n<200;i--){
    const e=events[i]; if((e.tab||'')!==view||!ofType(e.path))continue;
    const name=label(e.path), who=e.origin+' / '+e.actor;
    if(f&&!(name+' '+who).toLowerCase().includes(f))continue;
    row(b,[clock(e.t),objLink(e.path),(e.old??'–')+' → '+(e.value??'–'),who]); n++;
  }
  if(!n)row(b,['','czekam na zmiany stanów…','','']);
}
let polling=false;
async function poll(){
  if(polling||document.hidden||(paused&&started))return; polling=true;
  try{
    let d=await api('live?since='+since);
    if(started&&d.started!==started){events=[];d=await api('live?since=0')}
    started=d.started; since=d.seq||0;
    if(d.paused!==paused){paused=!!d.paused; $('pause').textContent=paused?'Wznów':'Pauza'; if(paused){$('status').textContent='PAUZA: moduł wstrzymany, nic nie zbiera'; $('status').className='bad'; polling=false; return}}
    events.push(...arr(d.events));
    /* limit osobno dla każdej zakładki, żeby częste zmiany nie wypychały pozostałych */
    if(events.length>12000){const n={}; events=events.reverse().filter(e=>(n[e.tab||'']=(n[e.tab||'']||0)+1)<=(e.tab?200:10000)).reverse()}
    if(!paused&&arr(d.events).length){renderEvents(); if(!$('object').contains(document.activeElement))renderObject()}
    cluIds=arr(d.clus).map(c=>c.id);
    renderClus(arr(d.clus));
    renderSlow(arr(d.wolne),d.petla,d.tablice);
    const a=$('alerts'); a.replaceChildren();
    for(const x of arr(d.alerts).slice(-5).reverse())a.append(el('div',clock(x.t)+'  '+label(x.path)+': '+x.text,'card warn'));
    document.querySelector('[data-t="alerts2"]').textContent=d.problems?'Alerty ('+d.problems+')':'Alerty';
    $('status').textContent='na żywo od '+when(d.started)+(d.petla&&d.petla.tik>=100?' · pętla vCLU opóźniona o '+Math.round(d.petla.tik)+' ms':''); $('status').className='m';
  }catch(e){$('status').textContent='brak połączenia: '+e.message; $('status').className='bad'}
  polling=false;
}
async function loadObjects(){
  try{const d=await api('objects'); objects={}; for(const o of arr(d.objects))objects[o.path]=o}catch{return}
  renderObjects(); if(!paused)renderEvents();
}
function renderObjects(){
  renderTypes();
  const list=Object.values(objects).filter(o=>ofType(o.path)), f=$('ofilter').value.toLowerCase();
  const top=$('top'); top.replaceChildren();
  for(const o of list.filter(o=>o.day&&!o.tab).sort((a,b)=>b.day-a.day).slice(0,10))row(top,[objLink(o.path),o.day+' zmian',o.min==null?'':'min '+o.min+' · maks. '+o.max]);
  if(!top.rows.length)row(top,['jeszcze bez zmian']);
  const b=$('objs'); b.replaceChildren();
  for(const o of list.filter(o=>label(o.path).toLowerCase().includes(f)).sort((a,b)=>a.path.localeCompare(b.path)))
    row(b,[objLink(o.path),String(o.value??'–'),o.day,when(o.last)]);
}
$('filter').oninput=renderEvents; $('ofilter').oninput=renderObjects;
$('pause').onclick=async e=>{
  const want=!paused;
  try{const r=await fetch('/analiza/api/pause',{method:'POST',headers:{'Content-Type':'application/json','X-Analiza':'1'},body:JSON.stringify({on:want})}); if(!r.ok)throw new Error('HTTP '+r.status)}catch(x){$('status').textContent='nie udało się: '+x.message; return}
  paused=want; e.target.textContent=paused?'Wznów':'Pauza';
  if(paused){$('status').textContent='PAUZA: moduł wstrzymany, nic nie zbiera ani nie pyta CLU'; $('status').className='bad'}
  else{renderEvents(); poll()}
};
function save(name,text){const a=el('a'); a.href=URL.createObjectURL(new Blob(['﻿'+text])); a.download=name; a.click(); setTimeout(()=>URL.revokeObjectURL(a.href),1000)}
const csvCell=v=>{let s=String(v??''); if(/^[=+\-@]/.test(s)&&isNaN(s))s="'"+s; return '"'+s.replace(/"/g,'""')+'"'};
$('csv').onclick=()=>save('zdarzenia.csv',[['czas','obiekt','nazwa','było','jest','źródło','kto'],
  ...events.map(e=>[when(e.t),e.path,objects[e.path]?.name,e.old,e.value,e.origin,e.actor])].map(r=>r.map(csvCell).join(';')).join('\r\n'));

/* ---- pojedynczy obiekt ---- */
let chosen=null;
function objLink(p){const a=el('span',label(p),'link'); a.onclick=()=>{chosen=p; renderObject(); $('object').scrollIntoView({block:'start'})}; return a}
const isOn=v=>v===true||Number(v)>0;
function dur(s){s=Math.round(s); return s<60?s+' s':s<3600?Math.floor(s/60)+' min':(s/3600).toFixed(1)+' h'}
function renderObject(){
  const box=$('object'); box.hidden=!chosen; if(!chosen)return; box.replaceChildren();
  const list=events.filter(e=>e.path===chosen), o=objects[chosen];
  const close=el('button','Zamknij'); close.onclick=()=>{chosen=null; renderObject()};
  const skip=el('button','Ignoruj ten obiekt'), cond=el('button','Ustaw warunek'), id=chosen;
  skip.onclick=async()=>{await loadRules(); await saveRules([{pattern:id,mode:'ignore'},...rules.filter(r=>r.pattern!==id)]); chosen=null; renderObject(); show('filters')};
  cond.onclick=()=>{$('rpattern').value=id; $('rmode').value='cross'; chosen=null; renderObject(); show('filters')};
  const pick=el('input'), opts=el('datalist'), mv=el('button','Przenieś do zakładki');
  pick.placeholder='nazwa zakładki (istniejąca lub nowa)'; pick.maxLength=40; pick.setAttribute('list','otabs'); opts.id='otabs';
  for(const t of tabNames()){const x=el('option'); x.value=t; opts.append(x)}
  mv.onclick=async()=>{const tab=pick.value.trim(); if(!tab){pick.focus(); return}
    await loadRules(); await saveRules([{pattern:id,mode:'move',tab},...rules.filter(r=>r.pattern!==id)]); chosen=null; renderObject(); show('live')};
  const movebox=el('div',null,'row'); movebox.append(pick,opts,mv);
  const eye=el('button','Obserwuj');
  eye.onclick=async()=>{if(await setWatch(id,true)){chosen=null; renderObject(); show('watch')}};
  const tl=el('button','Na oś czasu'); tl.onclick=()=>{addLine(id); chosen=null; renderObject(); show('timeline')};
  box.append(el('h3',label(chosen)),close,' ',eye,' ',tl,' ',skip,' ',cond,movebox);
  const t=el('table'), add=(k,v)=>row(t,[k,v]);
  add('Stan',String(o?.value??'–')); add('Zmian w zapamiętanej historii',list.length);
  if(list.length){
    add('Od',when(list[0].t));
    let total=0, from=null;
    for(const e of list){if(isOn(e.value)){if(from===null)from=e.t}else if(from!==null){total+=e.t-from; from=null}}
    if(from!==null)total+=Date.now()/1000-from;
    add('Czas włączenia (stan > 0)',dur(total));
    const who={}; for(const e of list){const k=e.origin+' / '+e.actor; who[k]=(who[k]||0)+1}
    add('Kto przełączał',Object.entries(who).sort((a,b)=>b[1]-a[1]).map(([k,n])=>k+': '+n).join(', '));
  }
  box.append(t);
  const h=el('table'); for(const e of list.slice(-50).reverse())row(h,[when(e.t),(e.old??'–')+' → '+(e.value??'–'),e.origin+' / '+e.actor]);
  box.append(h);
}

/* ---- własne zakładki w "Na żywo" ---- */
let view='';
const tabNames=()=>[...new Set(rules.filter(r=>r.mode==='move').map(r=>r.tab))];
function renderViews(){
  const names=tabNames(); if(!names.includes(view))view='';
  $('views').hidden=!names.length;
  $('views').replaceChildren(...['',...names].map(t=>{
    const b=el('button',t||'Główne',t===view?'on':null);
    b.onclick=()=>{view=t; renderViews(); renderEvents()};
    return b;
  }));
}

/* ---- filtry ---- */
let rules=[];
const MODES={ignore:'ignoruj',move:'przenieś do zakładki',cross:'przekroczenie i powrót',outside:'poza zakresem',inside:'w zakresie'};
function renderRules(d){
  rules=arr(d.rules); const b=$('rules'); b.replaceChildren();
  for(const r of rules){
    const x=el('button','Usuń'); x.onclick=()=>saveRules(rules.filter(y=>y!==r));
    const range=r.mode==='ignore'?'':r.mode==='move'?r.tab:(r.min??'…')+' – '+(r.max??'…');
    row(b,[r.pattern,MODES[r.mode]||r.mode,range,x]);
  }
  if(!rules.length)row(b,['brak reguł: zapisywane są wszystkie zmiany']);
  renderViews(); $('rtabs').replaceChildren(...tabNames().map(t=>{const o=el('option'); o.value=t; return o}));
  $('rinfo').textContent='Pominięte zmiany od startu: '+(d.skipped||0)+(d.saved?'':' · reguły znikną po restarcie vCLU');
  $('rnodes').replaceChildren(...Object.keys(objects).sort().map(p=>{const o=el('option'); o.value=p; o.label=label(p); return o}));
}
async function loadRules(){try{renderRules(await api('rules'))}catch(e){$('rinfo').textContent='Błąd: '+e.message}}
async function saveRules(next){
  try{
    const r=await fetch('/analiza/api/rules-save',{method:'POST',headers:{'Content-Type':'application/json','X-Analiza':'1'},body:JSON.stringify({rules:next})});
    const d=await r.json().catch(()=>({})); if(!r.ok)throw new Error(d.error||'HTTP '+r.status);
    renderRules(d); events=[]; since=0; poll(); loadObjects();
  }catch(e){$('rinfo').textContent='Nie zapisano: '+e.message}
}
$('radd').onclick=()=>{
  const r={pattern:$('rpattern').value.trim(),mode:$('rmode').value};
  if(!r.pattern){$('rinfo').textContent='Podaj obiekt lub wzorzec'; return}
  if(r.mode==='move'){
    r.tab=$('rtab').value.trim();
    if(!r.tab){$('rinfo').textContent='Podaj nazwę zakładki'; return}
  }else if(r.mode!=='ignore'){
    for(const [k,i] of [['min','rmin'],['max','rmax']])if($(i).value!=='')r[k]=Number($(i).value);
    if(r.min==null&&r.max==null){$('rinfo').textContent='Podaj min albo maks.'; return}
  }
  saveRules([r,...rules.filter(y=>y.pattern!==r.pattern)]);
};

/* ---- pod obserwacją ---- */
const wopen=new Set();
let cluIds=[];
async function setWatch(path,on){
  try{
    const r=await fetch('/analiza/api/watch-set',{method:'POST',headers:{'Content-Type':'application/json','X-Analiza':'1'},body:JSON.stringify({path,on})});
    const d=await r.json().catch(()=>({})); if(!r.ok)throw new Error(d.error||'HTTP '+r.status);
    $('winfo').textContent=''; loadWatch(); return true;
  }catch(e){$('winfo').textContent='Błąd: '+e.message; show('watch'); return false}
}
const gapText=x=>x==null?'–':x<90?(+x).toFixed(1)+' s':x<5400?(x/60).toFixed(1)+' min':(x/3600).toFixed(1)+' h';
function plot(log){
  const pts=log.map(e=>[e.t,Number(e.value===true?1:e.value===false?0:e.value)]).filter(p=>Number.isFinite(p[1]));
  if(pts.length<2)return null;
  const ns='http://www.w3.org/2000/svg', svg=document.createElementNS(ns,'svg'), line=document.createElementNS(ns,'polyline');
  const t0=pts[0][0], t1=pts[pts.length-1][0], ys=pts.map(p=>p[1]), lo=Math.min(...ys), hi=Math.max(...ys);
  const X=t=>(t-t0)/(t1-t0||1)*300, Y=v=>55-(v-lo)/(hi-lo||1)*50;
  let out=[], prev=null;
  for(const [t,v] of pts){ if(prev!==null)out.push(X(t)+','+Y(prev)); out.push(X(t)+','+Y(v)); prev=v }
  line.setAttribute('points',out.join(' ')); line.setAttribute('fill','none'); line.setAttribute('stroke','currentColor');
  svg.setAttribute('viewBox','0 0 300 60'); svg.setAttribute('width','100%'); svg.append(line);
  return svg;
}
function watchCsv(w){
  const q=v=>{let t=String(v??''); if(/^[=+\-@]/.test(t)&&isNaN(t))t="'"+t; return '"'+t.replace(/"/g,'""')+'"'};
  const text='\ufeffczas;było;jest;kto\r\n'+arr(w.log).map(e=>[new Date(e.t*1000).toLocaleString('pl-PL'),e.old,e.value,e.who].map(q).join(';')).join('\r\n');
  const a=el('a'); a.href=URL.createObjectURL(new Blob([text],{type:'text/csv'})); a.download='obserwacja-'+w.path+'.csv'; a.click();
  setTimeout(()=>URL.revokeObjectURL(a.href),60000);
}
async function loadWatch(){
  let d; try{d=await api('watch')}catch(e){$('winfo').textContent='Błąd: '+e.message; return}
  $('wnodes').replaceChildren(...[...new Set([...cluIds,...Object.keys(objects)])].sort().map(p=>{const o=el('option'); o.value=p; o.label=label(p); return o}));
  const list=arr(d.list), box=$('wlist'); box.replaceChildren();
  box.append(el('div',d.files?'Zmiany trafiają do osobnych paczek (zakładka Paczki, „obserwacja”), a zebrane dane przetrwają restart.'
    :'Dane są tylko w pamięci i znikną po restarcie. Włącz „Codzienne paczki logów” w Konfiguruj, żeby zapisywać je do plików.','card m'));
  if(!list.length)box.append(el('div','Nic nie jest obserwowane. Dodaj obiekt powyżej albo przyciskiem na karcie obiektu.','card m'));
  for(const w of list){
    const card=el('div',null,'card'), cur=objects[w.path];
    card.append(el('h3',label(w.path)));
    const lines=['Obserwacja od '+new Date(w.since*1000).toLocaleString('pl-PL')+' · zmian: '+w.n,
      'Odstęp między zmianami: najkrótszy '+gapText(w.minGap)+', średni '+gapText(w.avgGap)+', najdłuższy '+gapText(w.maxGap),
      'Szybkie zmiany (co mniej niż 2 s): '+(w.quick||0)];
    if(cur&&cur.value!==undefined)lines.unshift('Teraz: '+cur.value);
    if(w.min!=null)lines.push('Wartość: min '+w.min+', średnia '+(+w.avg).toFixed(2)+', maks. '+w.max);
    if(w.clu){
      const all=arr(w.log), ok=all.map(e=>Number(e.value)).filter(Number.isFinite).sort((a,b)=>a-b);
      lines.length=0;
      lines.push('Obserwacja CLU od '+new Date(w.since*1000).toLocaleString('pl-PL')+' · pomiarów: '+w.n);
      if(all.length)lines.push('Ostatnia odpowiedź: '+all[all.length-1].value+' ms');
      if(ok.length)lines.push('Ostatnie '+all.length+' pomiarów: typowo '+ok[Math.ceil(ok.length/2)-1]+' ms, najszybsza '+ok[0]+' ms, najwolniejsza '+ok[ok.length-1]+' ms',
        'Powyżej 500 ms: '+ok.filter(v=>v>500).length+' · bez odpowiedzi: '+(all.length-ok.length));
      lines.push('Restarty od startu analizy: '+(w.restarts||0));
      for(const t of lines)card.append(el('div',t,'m'));
      lines.length=0; w.dur={}; w.who={}; w.hours={}; w.min=null;
    }
    const states=Object.entries(w.dur||{}), total=states.reduce((a,x)=>a+x[1],0);
    if(states.length&&states.length<8&&total)lines.push('Czas w stanach: '+states.map(([k,v])=>k+' → '+gapText(v)+' ('+Math.round(v/total*100)+'%)').join(', '));
    const who=Object.entries(w.who||{}).sort((a,b)=>b[1]-a[1]).slice(0,5);
    if(who.length)lines.push('Kto zmieniał: '+who.map(([k,v])=>k+': '+v).join(', '));
    const hours=Object.entries(w.hours||{}).map(([k,v])=>[Number(k.slice(1)),v]).sort((a,b)=>a[0]-b[0]);
    if(hours.length)lines.push('Zmiany wg godzin: '+hours.map(([h,v])=>new Date(h*3600000).getHours()+':00 → '+v).join(', '));
    if(!w.clu)for(const t of lines)card.append(el('div',t,'m'));
    const graph=plot(arr(w.log)); if(graph)card.append(graph);
    const det=el('details'); det.open=wopen.has(w.path); det.ontoggle=()=>det.open?wopen.add(w.path):wopen.delete(w.path);
    det.append(el('summary','Ostatnie zmiany'));
    for(const e of arr(w.log).slice(-100).reverse())det.append(el('div',clock(e.t)+'  '+e.old+' → '+e.value+'  ('+e.who+')','m'));
    const csv=el('button','Zapisz CSV'), off=el('button','Przestań obserwować'), more=el('button','Karta obiektu');
    csv.onclick=()=>watchCsv(w); off.onclick=()=>setWatch(w.path,false);
    const bar=el('div',null,'row'); bar.append(csv,off); if(!w.clu)bar.append(more); more.onclick=()=>{chosen=w.path; renderObject(); $('object').scrollIntoView({block:'start'})};
    card.append(det,bar); box.append(card);
  }
}
$('wadd').onclick=()=>{const p=$('wpath').value.trim(); if(p)setWatch(p,true).then(ok=>{if(ok)$('wpath').value=''})};
setInterval(()=>{if(!paused&&$('watch').classList.contains('on'))loadWatch()},5000);

/* ---- alerty ---- */
const LV={error:['Błąd','bad'],warn:['Uwaga','warn'],info:['Drobne','m']};
const HELP={
  alarm:['Spełniony jest warunek, który sam ustawiłeś','Sprawdź, czy to zamierzone; alarm znika sam, gdy warunek przestaje być spełniony'],
  martwy:['Czujnik stracił zasilanie lub połączenie, zawiesił się, albo po prostu nic się nie dzieje','Porównaj wskazanie z rzeczywistością i sprawdź moduł czujnika'],
  'clu-wolne':['CLU było zajęte (skrypty, dużo zdarzeń), sieć jest przeciążona lub słaba, albo vCLU dopiero wystartował',
    'Porównaj z medianą. Jeśli wraca: sprawdź kabel i switch, ping do CLU, skrypty uruchamiane w godzinie alertu'],
  'clu-bledy':['Zgubione pakiety, chwilowy brak sieci lub restart CLU','Sprawdź zasilanie i połączenie CLU ze switchem, czy w tym czasie były restarty'],
  'clu-cisza':['CLU wyłączone, zawieszone albo odcięte od sieci; możliwa też zmiana adresu IP lub klucza projektu','Sprawdź diody CLU, ping, a potem połączenie z Object Managera'],
  'clu-restart':['Zanik zasilania, wysłanie konfiguracji z Object Managera albo zawieszenie skryptu','Porównaj godziny restartów z własnymi zmianami; bez nich sprawdź zasilacz'],
  seria:['Drgający styk, czujnik na granicy progu, skrypt wywołujący sam siebie',
    'Zobacz w ostatnich zmianach, między jakimi wartościami skacze i kto je wywołuje'],
  czeste:['Czujnik obecności w używanym pomieszczeniu przełącza się często i to bywa normalne','Jeśli zmiany są też w nocy lub gdy nikogo nie ma, sprawdź czułość i czas podtrzymania, potem wycisz albo filtruj'],
  volt:['Słaby lub przeciążony zasilacz 24 V, spadek napięcia na długim przewodzie, luźny zacisk','Zmierz napięcie przy module i przy zasilaczu, sprawdź zaciski'],
  influx:['Zły adres, token lub bucket, albo serwer InfluxDB nie działa','Sprawdź ustawienia i log InfluxDB'],
  'paczki-blad':['Brak miejsca lub uprawnień do zapisu','Sprawdź df -h na serwerze vCLU'],
  'paczki-pelne':['Paczki zajęły ustawiony limit','Zwiększ limit albo wybierz usuwanie najstarszych']
};
const opened=new Set();
function explain(a){
  const help=HELP[a.key.split(':')[0]], d=el('details'); d.open=opened.has(a.key);
  d.ontoggle=()=>d.open?opened.add(a.key):opened.delete(a.key);
  d.append(el('summary','Szczegóły'));
  for(const line of arr(a.details))d.append(el('div',line,'m'));
  if(help)d.append(el('div','Możliwe przyczyny: '+help[0]),el('div','Co sprawdzić: '+help[1]));
  return d;
}
async function mute(key,on){
  await fetch('/analiza/api/mute',{method:'POST',headers:{'Content-Type':'application/json','X-Analiza':'1'},body:JSON.stringify({key,mute:on})});
  loadAlerts();
}
async function loadAlerts(){
  let d; try{d=await api('alerts')}catch(e){$('aactive').replaceChildren(); row($('aactive'),['Błąd: '+e.message]); return}
  const fill=(id,list,extra,empty)=>{
    const b=$(id); b.replaceChildren();
    for(const a of list){
      const lv=LV[a.level]||LV.info, box=el('div');
      box.append(el('div',a.title),el('div',a.text,'m'));
      if(a.path)box.append(objLink(a.path));
      box.append(explain(a));
      row(b,[el('span',lv[0],lv[1]),box,extra(a)]);
    }
    if(!list.length)row(b,[empty]);
  };
  const btn=(text,key,on)=>{const x=el('button',text); x.onclick=()=>mute(key,on); return x};
  fill('aactive',arr(d.active),a=>btn('Wycisz',a.key,true),'nic nie wykryto');
  fill('amuted',arr(d.muted),a=>btn('Przywróć',a.key,false),'brak');
  fill('apast',arr(d.past).slice().reverse(),a=>clock(a.since)+' – '+clock(a.till),'brak');
}
setInterval(()=>{if(!paused&&$('alerts2').classList.contains('on'))loadAlerts()},30000);

/* ---- raport, czas pracy, skrzynka, zmiany ---- */
const hm=s=>s<60?Math.round(s)+' s':s<3600?Math.round(s/60)+' min':Math.floor(s/3600)+' h '+Math.round(s%3600/60)+' min';
const topN=(map,n)=>Object.entries(map||{}).sort((a,b)=>b[1]-a[1]).slice(0,n);
const repOpen=new Set();
async function loadReport(){
  let d; try{d=await api('report')}catch(e){$('repinfo').textContent='Błąd: '+e.message; return}
  $('repinfo').textContent=d.saved?'Ostatnie 30 dni. Liczone od włączenia tej wersji.':'Zapis historii jest wyłączony: raport zniknie po restarcie.';
  const box=$('replist'); box.replaceChildren();
  for(const day of Object.keys(d.days||{}).sort().reverse()){
    const r=d.days[day], det=el('details',null,'card');
    det.open=day===d.today||repOpen.has(day); det.ontoggle=()=>det.open?repOpen.add(day):repOpen.delete(day);
    const alerts=Object.entries(r.alerts||{});
    det.append(el('summary',day+(day===d.today?' (dziś)':'')+' · zdarzeń '+r.events+' · alertów '+alerts.reduce((a,x)=>a+x[1],0)));
    det.append(el('div','Restarty CLU: '+(r.restarts||0)+' · nieudane pytania do CLU: '+(r.fails||0)+' · zmiany obiektów: '+(r.changes||0)));
    const part=(title,lines)=>{if(!lines.length)return; det.append(el('h3',title)); for(const t of lines)det.append(el('div',t,'m'))};
    part('Alerty',alerts.map(([k,n])=>k+': '+n));
    part('Najaktywniejsze',topN(r.top,5).map(([p,n])=>label(p)+': '+n+' zmian'));
    const work=Object.entries((d.work||{})[day]||{}).sort((a,b)=>b[1].s-a[1].s).slice(0,5);
    part('Najdłużej włączone',work.map(([p,w])=>label(p)+': '+hm(w.s)+', załączeń '+w.n));
    box.append(det);
  }
  if(!box.children.length)box.append(el('div','Jeszcze nic nie zebrano.','card m'));
}
let workData={};
async function loadWork(){
  try{const d=await api('report'); workData=d.work||{}}catch(e){$('workinfo').textContent='Błąd: '+e.message; return}
  const sel=$('wday'), days=Object.keys(workData).sort().reverse(), prev=sel.value;
  sel.replaceChildren(...days.map(x=>{const o=el('option',x); o.value=x; return o}));
  if(days.includes(prev))sel.value=prev;
  renderWork();
}
function renderWork(){
  const b=$('worklist'); b.replaceChildren();
  const list=Object.entries(workData[$('wday').value]||{}).sort((a,b)=>b[1].s-a[1].s);
  for(const [p,w] of list)row(b,[objLink(p),hm(w.s),w.n]);
  if(!list.length)row(b,['jeszcze nic']);
  $('workinfo').textContent='14 dni wstecz; czas, gdy analiza nie działała, nie jest liczony';
}
$('wday').onchange=renderWork;
const boxOpen=new Set();
async function loadBox(){
  let d; try{d=await api('blackbox')}catch(e){$('boxlist').textContent='Błąd: '+e.message; return}
  const list=arr(d.list).slice().reverse(), box=$('boxlist'); box.replaceChildren();
  if(!list.length)box.textContent='Nic nie zarejestrowano. Zapis powstaje sam przy restarcie CLU lub 3 pytaniach bez odpowiedzi.';
  for(const x of list){
    const det=el('details'), key=x.t+x.clu; det.open=boxOpen.has(key); det.ontoggle=()=>det.open?boxOpen.add(key):boxOpen.delete(key);
    det.append(el('summary',when(x.at)+' · '+x.clu+' · '+x.powod+' · zdarzeń przed: '+x.ile));
    det.append(el('div','Czasy odpowiedzi (ms, -1 = brak): '+arr(x.czasy).join(', ')));
    if(arr(x.pamiec).length)det.append(el('div','Pamięć Lua CLU (KB, ostatnie pomiary): '+arr(x.pamiec).map(p=>clock(p[0])+' '+Math.round(p[1])).join(', ')));
    const csv=el('button','Zapisz CSV');
    csv.onclick=()=>save('skrzynka-'+x.clu+'.csv',[['czas','obiekt','nazwa','było','jest','kto'],...arr(x.events).map(e=>[when(e.t),e.p,objects[e.p]?.name,e.o,e.v,e.k])].map(r=>r.map(csvCell).join(';')).join('\r\n'));
    det.append(csv);
    for(const e of arr(x.events).slice(-60).reverse())det.append(el('div',clock(e.t)+'  '+label(e.p)+'  '+e.o+' → '+e.v+'  ('+e.k+')'));
    box.append(det);
  }
}
async function loadChanges(){
  let d; try{d=await api('changes')}catch(e){$('chlist').textContent='Błąd: '+e.message; return}
  const list=arr(d.list).slice().reverse(), box=$('chlist'); box.replaceChildren();
  if(!list.length)box.textContent='Brak zmian od pierwszego spisu (spis powstaje po ok. 90 s, porównanie co 10 minut).';
  for(const z of list)box.append(el('div',when(z.t)+'  '+z.co+': '+(z.name||'bez nazwy')+' ('+z.path+')'+(z.old!==undefined?' · było: '+(z.old||'bez nazwy'):'')));
}

/* ---- własne alarmy ---- */
let alarms=[];
const OPS={on:'włączony',off:'wyłączony',below:'poniżej',above:'powyżej'};
function renderAlarms(){
  const b=$('alist'); b.replaceChildren();
  for(const a of alarms){
    const del=el('button','Usuń'); del.onclick=()=>saveAlarms(alarms.filter(x=>x!==a));
    row(b,[objLink(a.path),OPS[a.op]+(a.value!==undefined?' '+a.value:'')+' dłużej niż '+a.minutes+' min'+(a.notify?' · z powiadomieniem':''),del]);
  }
}
async function loadAlarms(){
  $('anodes').replaceChildren(...Object.keys(objects).sort().map(p=>{const o=el('option'); o.value=p; o.label=label(p); return o}));
  try{const d=await api('alarms'); alarms=arr(d.list)}catch(e){$('ainfo').textContent='Błąd: '+e.message; return}
  renderAlarms();
}
async function saveAlarms(list){
  try{
    const r=await fetch('/analiza/api/alarms-save',{method:'POST',headers:{'Content-Type':'application/json','X-Analiza':'1'},body:JSON.stringify({list})});
    const d=await r.json().catch(()=>({})); if(!r.ok)throw new Error(d.error||'HTTP '+r.status);
    alarms=arr(d.list); $('ainfo').textContent=d.saved?'Zapisane. Czas liczy się od teraz.':'Działa do restartu (zapis niedostępny).'; renderAlarms(); return true;
  }catch(e){$('ainfo').textContent='Błąd: '+e.message; return false}
}
$('aadd').onclick=()=>{
  const path=$('apath').value.trim(), op=$('aop').value;
  if(!path||$('amin').value===''){$('ainfo').textContent='Podaj obiekt i liczbę minut.'; return}
  saveAlarms([...alarms,{path,op,value:$('aval').value===''?undefined:Number($('aval').value),minutes:Number($('amin').value),notify:$('anotify').checked}])
    .then(ok=>{if(ok)$('apath').value=''});
};

/* ---- oś czasu ---- */
let lines=[];
try{lines=arr(JSON.parse(localStorage.getItem('analiza.lines'))).slice(0,6)}catch{}
function keepLines(){try{localStorage.setItem('analiza.lines',JSON.stringify(lines))}catch{}}
function addLine(p){
  if(!lines.includes(p)){if(lines.length>=6)lines.shift(); lines.push(p); keepLines()}
}
$('tadd').onclick=()=>{
  const v=$('tpath').value.trim().toLowerCase(); if(!v)return;
  const all=Object.values(objects);
  const hit=all.find(o=>o.path.toLowerCase()===v||o.name.toLowerCase()===v)||all.find(o=>label(o.path).toLowerCase().includes(v));
  if(!hit){$('tinfo').textContent='Nie ma takiego obiektu.'; return}
  addLine(hit.path); $('tpath').value=''; drawTimeline();
};
$('trange').onchange=()=>drawTimeline();
const num=v=>v===true?1:v===false?0:Number(v);
function drawTimeline(){
  $('tnodes').replaceChildren(...Object.keys(objects).sort().map(p=>{const o=el('option'); o.value=p; o.label=label(p); return o}));
  $('tchips').replaceChildren(...lines.map(p=>{const b=el('button',label(p)+' ✕'); b.onclick=()=>{lines=lines.filter(x=>x!==p); keepLines(); drawTimeline()}; return b}));
  const range=Number($('trange').value), now=Date.now()/1000, t0=now-range, box=$('tgraph'), list=$('tlist'); box.replaceChildren(); list.replaceChildren();
  $('tinfo').textContent='Z zebranych zdarzeń; obiekty ignorowane w Filtrach nie mają przebiegu.';
  if(!lines.length){box.append(el('div','Dodaj obiekty powyżej albo przyciskiem „Na oś czasu” na karcie obiektu.','m')); return}
  const W=600, H=34, X=t=>(Math.max(t0,t)-t0)/range*W;
  for(const p of lines){
    const all=events.filter(e=>e.path===p).sort((a,b)=>a.seq-b.seq), inside=all.filter(e=>e.t>=t0), before=all.filter(e=>e.t<t0);
    const start=before.length?before[before.length-1].value:inside.length?inside[0].old:objects[p]?.value;
    const pts=[[t0,num(start)],...inside.map(e=>[e.t,num(e.value)])].filter(x=>Number.isFinite(x[1]));
    box.append(el('div',label(p)+' · zmian: '+inside.length,'m'));
    if(!pts.length){box.append(el('div','brak wartości liczbowych','m')); continue}
    const ys=pts.map(x=>x[1]), lo=Math.min(...ys), hi=Math.max(...ys), Y=v=>H-3-(hi===lo?(v>0?1:0):(v-lo)/(hi-lo))*(H-6);
    const out=[]; let prev=null;
    for(const [t,v] of pts){ if(prev!==null)out.push(X(t)+','+Y(prev)); out.push(X(t)+','+Y(v)); prev=v }
    out.push(W+','+Y(prev));
    const s=mk('svg',{viewBox:'0 0 '+W+' '+H,width:'100%',height:H,preserveAspectRatio:'none'});
    s.append(mk('polyline',{points:out.join(' '),fill:'none',stroke:'#27c2a5','stroke-width':1.5,'vector-effect':'non-scaling-stroke'}));
    box.append(s);
  }
  box.append(el('div',clock(t0)+' → '+clock(now),'m'));
  const merged=events.filter(e=>lines.includes(e.path)&&e.t>=t0).sort((a,b)=>b.seq-a.seq).slice(0,100);
  merged.forEach((e,i)=>{const older=merged[i+1]; row(list,[clock(e.t),label(e.path),(e.old??'–')+' → '+(e.value??'–'),older?'+'+(e.t-older.t)+' s':''])});
  if(!merged.length)row(list,['brak zmian w tym czasie']);
}
setInterval(()=>{if($('timeline').classList.contains('on')&&!paused&&!$('timeline').contains(document.activeElement))drawTimeline()},3000);
setInterval(()=>{if(paused)return; if($('work').classList.contains('on')&&document.activeElement!==$('wday'))loadWork(); if($('report').classList.contains('on'))loadReport()},30000);

/* ---- paczki ---- */
const size=n=>n<1048576?Math.ceil(n/1024)+' KB':n<1073741824?(n/1048576).toFixed(1)+' MB':(n/1073741824).toFixed(2)+' GB';
async function download(p,button){
  button.disabled=true;
  try{
    const parts=[]; let offset=0;
    while(offset<p.size){
      const r=await fetch('/analiza/api/package?key='+encodeURIComponent(p.key)+'&offset='+offset,{cache:'no-store'});
      if(!r.ok)throw new Error('HTTP '+r.status);
      const part=await r.blob(); if(!part.size)break;
      parts.push(part); offset+=part.size; button.textContent=Math.min(100,Math.round(offset/p.size*100))+'%';
    }
    const a=el('a'); a.href=URL.createObjectURL(new Blob(parts,{type:'text/csv'})); a.download='analiza-'+p.key+'.csv'; a.click();
    setTimeout(()=>URL.revokeObjectURL(a.href),60000); button.textContent='Pobierz';
  }catch(e){button.textContent='Błąd, spróbuj ponownie'}
  button.disabled=false;
}
async function loadPackages(){
  let d; try{d=await api('packages')}catch(e){$('pinfo').textContent='Błąd: '+e.message; return}
  const list=arr(d.list), b=$('plist'); b.replaceChildren();
  $('pinfo').textContent=!d.enabled?'Wyłączone. Włącz „Codzienne paczki logów” w Konfiguruj i zapisz moduł.'
    :'Zajęte razem '+size(list.reduce((a,p)=>a+p.size,0))+' z '+size(d.limit)+(d.days?' · trzymane dni: '+d.days:'')+(d.replace?' · po limicie usuwane najstarsze':' · po limicie zapis staje')+(d.full?' · PEŁNE: nowe zdarzenia nie są zapisywane':'')+(d.error?' · błąd zapisu: '+d.error:'');
  for(const p of list){
    const a=el('button','Pobierz'); a.onclick=()=>download(p,a);
    row(b,[p.key.replace('-obs',' obserwacja')+(p.open?' (dziś, niepełna)':''),size(p.size),a]);
  }
  if(d.enabled&&!list.length)row(b,['jeszcze nic nie zapisano']);
}

/* ---- historia ---- */
function bars(values,titles,color){
  const s=mk('svg',{viewBox:'0 0 '+values.length*6+' 80',width:'100%',height:120,preserveAspectRatio:'none'}), max=Math.max(1,...values);
  values.forEach((v,i)=>{const h=v?Math.max(2,v/max*78):0, r=mk('rect',{x:i*6,y:80-h,width:4,height:h,fill:color||'#27c2a5'});
    const t=mk('title',{}); t.textContent=titles[i]; r.append(t); s.append(r)});
  return s;
}
async function loadHistory(){
  let d; try{d=await api('history')}catch(e){$('hinfo').textContent='Błąd: '+e.message; return}
  const now=Math.floor(d.now/3600), hours=n=>Array.from({length:n},(_,i)=>now-n+1+i), at=h=>new Date(h*3600000).toLocaleString('pl');
  for(const [id,n] of [['h24',24],['h7',168]]){
    const hs=hours(n), v=hs.map(h=>(d.hourly||{})['h'+h]||0);
    $(id).replaceChildren(bars(v,hs.map((h,i)=>at(h)+': '+v[i])),el('div','razem '+v.reduce((a,b)=>a+b,0)+', najwięcej w godzinie '+Math.max(0,...v),'m'));
  }
  const box=$('hlat'); box.replaceChildren();
  for(const [clu,m] of Object.entries(d.latency||{})){
    const hs=hours(168), ms=hs.map(h=>{const x=m['h'+h]; return x&&x.n?x.s/x.n:0}), fail=hs.map(h=>m['h'+h]?.f||0);
    const c=el('div',null,'card');
    c.append(el('h3',clu),el('div','Średni czas odpowiedzi, 7 dni','m'),bars(ms,hs.map((h,i)=>at(h)+': '+Math.round(ms[i])+' ms')),
      el('div','Nieudane pytania: '+fail.reduce((a,b)=>a+b,0),'m'),bars(fail,hs.map((h,i)=>at(h)+': '+fail[i]),'#ff7b72'));
    box.append(c);
  }
  $('hinfo').textContent=d.saved?'Historia jest zapisywana co minutę i przetrwa restart.':'Zapisywanie historii jest wyłączone: restart ją czyści.';
}

/* ---- zdrowie ---- */
const SVG='http://www.w3.org/2000/svg';
const mk=(t,a)=>{const e=document.createElementNS(SVG,t); for(const k in a)e.setAttribute(k,a[k]); return e};
function spark(lat){
  const s=mk('svg',{viewBox:'0 0 240 40',width:'100%'}), max=Math.max(20,...lat);
  lat.forEach((v,i)=>{const h=v<0?40:Math.max(2,v/max*38); s.append(mk('rect',{x:i*2,y:40-h,width:1.5,height:h,fill:v<0?'#ff7b72':'#27c2a5'}))});
  return s;
}
function renderSlow(list,petla,sizes){
  const b=$('slowlist'); b.replaceChildren();
  for(const x of list.slice().reverse())row(b,[when(x.t),x.clu,x.ms+' ms',x.blok?'zablokowana o ok. '+Math.round(x.blok)+' ms (zwłoka vCLU)':'bez opóźnień (zwłoka CLU lub sieci)']);
  if(!list.length)row(b,['brak','','','']);
  const last=petla&&petla.ostatnia?'Ostatnie zablokowanie pętli vCLU: '+when(petla.ostatnia.t)+' ('+petla.ostatnia.d+' ms).':'Pętla vCLU nie zgłaszała opóźnień.';
  const slow=petla&&petla.timer?' Ostatni wolny timer Analizy: '+petla.timer.nazwa+', '+petla.timer.ms+' ms o '+clock(petla.timer.t)+'.':'';
  $('slowinfo').textContent=last+slow;
  const s=Object.entries(sizes||{}).filter(x=>x[0]!=='t').sort((x,y)=>x[0].localeCompare(y[0]));
  $('sizes').textContent=s.length?s.map(x=>x[0]+' '+x[1]).join(' · ')+(sizes.t?' (stan z '+clock(sizes.t)+')':''):'pierwszy pomiar po ok. 2 minutach od startu';
}
function renderClus(list){
  const box=$('clus'); box.replaceChildren();
  for(const c of list){
    const d=el('div',null,'card'), lat=arr(c.lat), good=lat.filter(v=>v>=0);
    const state=!c.checked?['czekam na pomiar','m']:c.streak>=3?['nie odpowiada','bad']:(c.streak||c.restarts)?['uwaga','warn']:['działa','ok'];
    d.append(el('h3',c.id+(c.remote===false?' (vCLU)':'')), el('div',state[0],state[1]));
    const t=el('table'), add=(k,v)=>row(t,[k,v]);
    add('Start CLU',when(c.boot)); add('Czas pracy',c.uptime!=null?(c.uptime/3600).toFixed(1)+' h':'–');
    add('Odpowiedź',good.length?c.ms+' ms (śr. '+Math.round(good.reduce((a,b)=>a+b,0)/good.length)+', maks. '+Math.max(...good)+')':'–');
    add('Udane / nieudane',(c.ok||0)+' / '+(c.fail||0)); add('Restarty',c.restarts||0);
    const m=c.memInfo;
    if(m&&m.kb!=null){
      add('Pamięć Lua',Math.round(m.kb)+' KB (od startu CLU: min '+Math.round(m.min)+', maks. '+Math.round(m.max)+', pomiarów '+m.n+')');
      if(m.trend!=null)add('Trend pamięci',(m.trend>=0?'+':'')+m.trend.toFixed(1)+' KB/h'+(m.hours!=null?' · jak przed ostatnim restartem ('+Math.round(m.szczyt)+' KB) za ok. '+m.hours.toFixed(1)+' h':''));
    }else if(c.memOff)add('Pamięć Lua','pomiar pamięci nieobsługiwany'+(c.memError?' ('+c.memError+')':''));
    else if(c.memError)add('Pamięć Lua','błąd pomiaru: '+c.memError);
    const q=c.rejInfo;
    if(q){
      if(q.on===false)add('clientRegister','niedostępne: moduł nie widzi RemoteSubscription');
      else{
        add('clientRegister od startu',q.rej+' rej. · '+q.obj+' obj. · '+(q.tempo!=null?Math.round(q.tempo)+' rej./h · '+Math.round(q.tempoObj)+' obj./h':'tempo po 5 min')+' · sesji '+q.sesje+' · batch '+(arr(q.batch).join('/')||'–'));
        if(!q.pelny)add('Liczenie','cykl liczony niepełnie'+(q.luki?' (luki w liczeniu: '+Math.round(q.luki/60)+' min)':' (zaczęte w trakcie cyklu)'));
        if(q.limit)add('Prognoza restartu','zużyto '+q.rej+' z ~'+Math.round(q.limit)+' ('+Math.round(q.uzyto)+'%)'+(q.zaH!=null?', restart za ok. '+q.zaH.toFixed(1)+' h ('+new Date(q.zaT*1000).toLocaleTimeString('pl',{hour:'2-digit',minute:'2-digit'})+')':'')+(q.n<3?' · szacunek z '+q.n+' cykli':''));
        if(q.limitObj)add('Limit obiektów','obj '+q.obj+' z ~'+Math.round(q.limitObj)+(q.zaHObj!=null?', za ok. '+q.zaHObj.toFixed(1)+' h':''));
      }
    }
    if(c.error)add('Błąd',c.error);
    d.append(t,spark(lat));
    if(q&&q.przekroczony)d.append(el('div','CLU przekroczył dawny limit rejestracji: możliwe, że problem został usunięty (np. aktualizacja firmware)','card warn'));
    if(q&&arr(q.cykle).length){
      const ct=el('table'); row(ct,['koniec cyklu','godz.','rej.','obj.','batch','pełny']);
      for(const r of arr(q.cykle).slice().reverse())row(ct,[when(r['do']),r.godzin,r.rej,r.obj,arr(r.batch).join('/'),r.pelny?'tak':'nie']);
      d.append(el('div','Ostatnie cykle clientRegister','m'),ct);
    }
    if(m&&arr(m.spark).length>1)d.append(el('div','Pamięć Lua CLU od startu (KB)','m'),spark(arr(m.spark)));
    box.append(d);
  }
  if(!list.length)box.append(el('div','W rejestrze vCLU nie ma jeszcze CLU.','card'));
}

/* ---- konfiguracja: .omp / om.lua / user.lua ---- */
const td=new TextDecoder();
async function unzip(buf){
  const u8=new Uint8Array(buf), dv=new DataView(buf), out={};
  let e=u8.length-22; while(e>=0&&dv.getUint32(e,true)!==0x06054b50)e--;
  if(e<0)throw new Error('to nie jest archiwum ZIP / plik .omp');
  let p=dv.getUint32(e+16,true); const count=dv.getUint16(e+10,true); let total=0;
  for(let k=0;k<count;k++){
    const method=dv.getUint16(p+10,true), size=dv.getUint32(p+20,true), nl=dv.getUint16(p+28,true), xl=dv.getUint16(p+30,true), cl=dv.getUint16(p+32,true), off=dv.getUint32(p+42,true);
    const name=td.decode(u8.subarray(p+46,p+46+nl)); p+=46+nl+xl+cl;
    /* properties.xml trzyma klucze projektu: nie czytamy go */
    if(!(name==='system.xml'||/^scripts\/.*\.lua$/.test(name)))continue;
    const s=off+30+dv.getUint16(off+26,true)+dv.getUint16(off+28,true); let raw=u8.subarray(s,s+size);
    if(method===8)raw=new Uint8Array(await new Response(new Blob([raw]).stream().pipeThrough(new DecompressionStream('deflate-raw'))).arrayBuffer());
    total+=raw.length; if(total>6e7)throw new Error('projekt za duży');
    out[name]=td.decode(raw);
  }
  return out;
}
const newModel=()=>({nodes:new Map(),edges:[],scripts:new Map(),broken:[],source:''});
function node(m,key,props){const n=m.nodes.get(key)||{key,label:key,type:'?',clu:'',events:[]}; Object.assign(n,props); m.nodes.set(key,n); return n}
const strip=s=>s.replace(/--\[(=*)\[[\s\S]*?\]\1\]/g,'').replace(/--[^\n]*/g,'');

function parseOmp(files){
  const m=newModel(), doc=new DOMParser().parseFromString(files['system.xml']||'','application/xml');
  if(!files['system.xml']||doc.querySelector('parsererror'))throw new Error('brak albo uszkodzony system.xml');
  const ids=new Map(); for(const n of doc.querySelectorAll('[id]'))ids.set(n.getAttribute('id'),n);
  const get=n=>n&&n.hasAttribute('reference')?ids.get(n.getAttribute('reference')):n;
  const kid=(n,t)=>{for(const k of n?.children||[])if(k.tagName===t)return get(k); return null};
  const txt=(n,t)=>kid(n,t)?.textContent.trim()||'';
  const items=(n,t)=>[...(kid(n,t)?.children||[])].map(get).filter(Boolean);
  const gone=n=>txt(n,'isRemoved')==='true'||txt(n,'active')==='false';
  const commands=e=>items(e,'commands').map(x=>x.textContent.trim()).filter(Boolean);
  const cmds=[], seen=new Set(), cluNames=new Set();
  for(const c of doc.querySelectorAll('*')){
    if(c.hasAttribute('reference')||!kid(c,'nameOnCLU')||!kid(c,'iosList')||!kid(c,'modulesList'))continue;
    const id=txt(c,'nameOnCLU'), clu=txt(c,'name')||id;
    if(!/^CLU\d+$/.test(id)||seen.has(id)||txt(c,'isRemoved')==='true')continue;
    seen.add(id); cluNames.add(clu);
    const events=(n,o,list)=>{for(const e of items(o,list)){const l=commands(e);
      if(l.length){n.events.push({name:txt(e,'name'),code:l.join('\n')}); cmds.push({from:n.key,event:txt(e,'name'),code:l.join('\n')})}}};
    const add=(o,type,list)=>{const name=txt(o,'name')||txt(o,'nameOnCLU');
      events(node(m,clu+'->'+name,{id:txt(o,'nameOnCLU'),type,clu}),o,list)};
    events(node(m,clu,{id,type:'CLU',clu}),c,'eventsList');
    for(const o of items(c,'iosList'))if(!gone(o))add(o,txt(o,'type')||'IO','events');
    for(const o of items(c,'peripheryList'))if(txt(o,'isRemoved')!=='true')add(o,txt(o,'typeName')||'wirtualny','events');
    for(const s of items(c,'scripts')){
      if(txt(s,'isRemoved')==='true')continue;
      const name=txt(s,'name'); if(!name)continue;
      const key=clu+'->'+name, code=files['scripts/'+clu+'/'+name+'.lua'];
      node(m,key,{type:'skrypt',clu,code:code||''}); m.scripts.set(key,code||'');
      if(code!=null)cmds.push({from:key,event:'skrypt',code});
    }
  }
  if(!seen.size)throw new Error('w system.xml nie znalazłem żadnego CLU');
  for(const c of cmds){
    for(const r of strip(c.code).matchAll(/([A-Za-z_]\w*)->([A-Za-z_]\w*)(?:->([A-Za-z_]\w*))?/g)){
      const [,a,b,method]=r, key=a+'->'+b;
      if(m.nodes.has(key)){
        /* odczyt wartości w warunku to nie sterowanie */
        const read=/^(Value|value|get|getValue)$/.test(method||'');
        m.edges.push({from:read?key:c.from,to:read?c.from:key,event:c.event,method:method||'()',read});
      }else if(cluNames.has(a)){
        /* CLU->metoda: metoda samego CLU; CLU->obiekt->metoda bez obiektu to brak */
        if(method||!/^(set|get|execute|SetDateTime|AddToLog|ClearLog|logInfo|logError|logWarning|logDebug)$/i.test(b))
          m.broken.push({from:c.from,ref:key+(method?'->'+method:''),event:c.event});
      }
    }
  }
  return m;
}
function parseLua(files){
  const m=newModel(), names=new Map(), blocks=[];
  for(const f of files){
    for(const r of f.text.matchAll(/--[ \t]*NAME_(?:IO|PERIPHERY|CLU)[ \t]+([^\s=]+)[ \t]*=[ \t]*(\w+)/g))names.set(f.clu+'|'+r[2],r[1]);
    for(const r of f.text.matchAll(/^[ \t]*(\w+)[ \t]*=[ \t]*(?:OBJECT|GATE)[ \t]*:[ \t]*new[ \t]*\([ \t]*(\d+)/gm)){
      const [,id,cls]=r; if(cls==='1'||cls==='2')continue;
      const kind={3:'DIN',4:'DOUT'}[cls]||(/^CLU/.test(id)?'CLU':id.replace(/\d+$/,''));
      node(m,f.clu+':'+id,{id,type:kind,clu:f.clu});
    }
  }
  for(const n of m.nodes.values()){const name=names.get(n.clu+'|'+n.id); n.label=name?n.clu+'->'+name+' ('+n.id+')':n.clu+'->'+n.id}
  for(const f of files){
    for(const part of strip(f.text).split(/^(?=[ \t]*(?:local[ \t]+)?function[ \t])/m)){
      const h=part.match(/^[ \t]*(?:local[ \t]+)?function[ \t]+([\w.:]+)/); if(!h)continue;
      /* ciało kończy się na ostatnim 'end' od początku linii */
      const end=[...part.matchAll(/^end\b/gm)].pop();
      blocks.push({clu:f.clu,name:h[1],body:end?part.slice(0,end.index+3):part});
    }
  }
  for(const f of files)for(const r of strip(f.text).matchAll(/(\w+):add_event\(\s*(\d+)\s*,\s*(\w+)\s*\)/g)){
    const n=m.nodes.get(f.clu+':'+r[1]), b=blocks.find(b=>b.clu===f.clu&&b.name===r[3]);
    if(n&&b){b.from=n.key; b.event='zdarzenie '+r[2]; n.events.push({name:b.event,code:b.body})}
  }
  for(const b of blocks)if(!b.from){
    const key=b.clu+':'+b.name+'()'; node(m,key,{type:'skrypt',clu:b.clu,label:b.clu+'->'+b.name,code:b.body}); m.scripts.set(key,b.body); b.from=key; b.event='skrypt';
  }
  for(const b of blocks){
    const code=b.body.slice(b.body.indexOf('\n')+1);
    for(const r of code.matchAll(/\b([A-Z]{3}\d{3,})\b(?:\s*:\s*(\w+))?/g)){
      const key=b.clu+':'+r[1];
      if(m.nodes.has(key)){const read=/^(get|getValue)$/.test(r[2]||''); m.edges.push({from:read?key:b.from,to:read?b.from:key,event:b.event,method:r[2]||'()',read})}
      else if(r[2])m.broken.push({from:b.from,ref:r[1]+':'+r[2],event:b.event});
    }
    for(const r of code.matchAll(/(?<![\w.:])([A-Za-z_]\w*)\s*\(/g)){
      const key=b.clu+':'+r[1]+'()'; if(m.scripts.has(key))m.edges.push({from:b.from,to:key,event:b.event,method:'()'});
    }
  }
  return m;
}

/* ---- audyt ---- */
let model=null;
function loops(m){
  const next=new Map(); for(const e of m.edges)if(!e.read){if(!next.has(e.from))next.set(e.from,[]); next.get(e.from).push(e.to)}
  const state=new Map(), found=new Map();
  for(const start of next.keys()){
    if(state.get(start))continue;
    const stack=[[start,0]]; state.set(start,1);
    while(stack.length){
      const top=stack[stack.length-1], [n,i]=top, to=(next.get(n)||[])[i];
      if(to===undefined){state.set(n,2); stack.pop(); continue}
      top[1]++;
      if(state.get(to)===1){const at=stack.findIndex(x=>x[0]===to), c=stack.slice(at).map(x=>x[0]); found.set([...c].sort().join(),c)}
      else if(!state.get(to)){state.set(to,1); stack.push([to,0])}
    }
  }
  return [...found.values()];
}
function findings(m){
  const out=[], incoming=new Set(m.edges.map(e=>e.to)), linked=new Set(m.edges.flatMap(e=>[e.from,e.to]));
  const all=[...m.nodes.values()], lab=k=>m.nodes.get(k)?.label||k;
  const add=(level,title,hint,items)=>{if(items.length)out.push({level,title,hint,items})};
  add('bad','Odwołania do nieistniejących obiektów lub skryptów','Po zmianie nazwy albo usunięciu obiektu ta komenda nic nie zrobi.',
    m.broken.map(b=>({key:b.from,text:lab(b.from)+' ['+b.event+'] → '+b.ref})));
  add('warn','Pętle sterowania','Obiekt lub skrypt przez łańcuch zdarzeń wywołuje sam siebie. Bywa celowe (timer, miganie), sprawdź warunek wyjścia.',
    loops(m).map(c=>({key:c[0],text:[...c,c[0]].map(lab).join(' → ')})));
  add('warn','Pętle bez końca w skryptach','„while true” blokuje CLU.',
    all.filter(n=>n.code&&/while\s*\(?\s*true\s*\)?\s*do/.test(strip(n.code))).map(n=>({key:n.key,text:n.label})));
  add('info','Wejścia, które nic nie robią','Brak komend w zdarzeniach i żaden skrypt nie czyta ich stanu.',
    all.filter(n=>n.type==='DIN'&&!n.events.length&&!linked.has(n.key)).map(n=>({key:n.key,text:n.label})));
  add('info','Wyjścia, którymi nic nie steruje','W skryptach i zdarzeniach CLU. Mogą być sterowane z aplikacji albo z vCLU.',
    all.filter(n=>n.type==='DOUT'&&!incoming.has(n.key)).map(n=>({key:n.key,text:n.label})));
  add('info','Skrypty, których nic nie wywołuje','Mogą być wywoływane z aplikacji, z vCLU albo z innego CLU.',
    [...m.scripts.keys()].filter(k=>!incoming.has(k)).map(k=>({key:k,text:lab(k)})));
  add('info','Obiekty z domyślną nazwą','Nadaj nazwy, łatwiej będzie diagnozować.',
    all.filter(n=>/->x\d+_\w+/.test(n.label)).map(n=>({key:n.key,text:n.label})));
  return out;
}
function audit(){
  const box=$('findings'); box.replaceChildren(); if(!model)return;
  const all=[...model.nodes.values()], count={}; for(const n of all)count[n.type]=(count[n.type]||0)+1;
  const sum=el('div',null,'card'); sum.append(el('h3','Podsumowanie'),el('div',Object.entries(count).sort().map(([k,v])=>k+': '+v).join(' · ')),
    el('div','Powiązań: '+model.edges.length,'m'));
  const exp=el('button','Zapisz raport'); sum.append(exp); box.append(sum);
  const list=findings(model);
  exp.onclick=()=>save('audyt-grenton.txt',['Audyt: '+model.source,...list.flatMap(f=>['',f.title+' ('+f.items.length+')',...f.items.map(i=>'  '+i.text)])].join('\r\n'));
  if(!list.length)box.append(el('div','Nie znalazłem problemów.','card ok'));
  for(const f of list){
    const d=el('details',null,'card'); d.open=f.level!=='info';
    d.append(el('summary',f.title+' ('+f.items.length+')',f.level==='info'?'':f.level),el('div',f.hint,'m'));
    for(const i of f.items.slice(0,300)){const a=el('div',i.text,'link'); a.onclick=()=>{focus_=i.key; show('map')}; d.append(a)}
    box.append(d);
  }
}
function use(m,source){model=m; m.source=source; focus_=null; $('src').textContent='Analizuję: '+source;
  $('nodes').replaceChildren(...[...m.nodes.values()].map(n=>new Option(n.label))); audit()}
$('file').onchange=async ev=>{
  const list=[...ev.target.files]; if(!list.length)return;
  try{
    const omp=list.find(f=>/\.(omp|zip)$/i.test(f.name));
    if(omp)use(parseOmp(await unzip(await omp.arrayBuffer())),omp.name);
    else use(parseLua(await Promise.all(list.map(async f=>({clu:'CLU',file:f.name,text:await f.text()})))),list.map(f=>f.name).join(', '));
  }catch(e){$('src').textContent='Błąd: '+e.message}
  ev.target.value='';
};
$('fromom').onclick=async()=>{
  try{const d=await api('om'); if(d.error)throw new Error(d.error); use(parseLua(arr(d.files)),'kopie pluginu OM')}
  catch(e){$('src').textContent=e.message}
};

/* ---- mapa ---- */
let focus_=null;
function draw(){
  const box=$('graph'); if(!model)return; box.replaceChildren(); $('detail').hidden=true;
  if(!focus_||!model.nodes.has(focus_)){
    const deg={}; for(const e of model.edges){deg[e.from]=(deg[e.from]||0)+1; deg[e.to]=(deg[e.to]||0)+1}
    box.append(el('h3','Najbardziej powiązane'));
    for(const [k,n] of Object.entries(deg).sort((a,b)=>b[1]-a[1]).slice(0,30)){const a=el('div',model.nodes.get(k).label+'  ('+n+')','link'); a.onclick=()=>{focus_=k;draw()}; box.append(a)}
    if(!Object.keys(deg).length)box.append(el('div','Nie znalazłem powiązań.','m'));
    return;
  }
  /* dwa poziomy w każdą stronę */
  const cols=new Map([[focus_,0]]);
  for(const dir of [-1,1]){
    let front=[focus_];
    for(let d=1;d<=2;d++){
      const nextFront=[];
      for(const e of model.edges){const [a,b]=dir<0?[e.to,e.from]:[e.from,e.to];
        if(front.includes(a)&&!cols.has(b)){cols.set(b,dir*d); nextFront.push(b)}}
      front=nextFront;
    }
  }
  const byCol={}; for(const [k,c] of cols)(byCol[c]=byCol[c]||[]).push(k);
  const used=Object.keys(byCol).map(Number).sort((a,b)=>a-b), pos=new Map(), W=230, GAP=80, H=30;
  let height=0;
  used.forEach((c,x)=>byCol[c].slice(0,60).forEach((k,y)=>{pos.set(k,[10+x*(W+GAP),10+y*(H+10)]); height=Math.max(height,y*(H+10)+H+20)}));
  const svg=mk('svg',{width:used.length*(W+GAP),height});
  for(const e of model.edges){
    const a=pos.get(e.from), b=pos.get(e.to); if(!a||!b||e.from===e.to)continue;
    const fwd=b[0]>a[0], x1=a[0]+(fwd?W:0), x2=b[0]+(fwd?0:W), y1=a[1]+H/2, y2=b[1]+H/2, bend=a[0]===b[0]?-GAP:(x2-x1)/2;
    const p=mk('path',{d:`M${x1},${y1} C${x1+bend},${y1} ${x2-bend},${y2} ${x2},${y2}`,fill:'none',stroke:e.read?'#5b6b80':'#27c2a5','stroke-width':1.5,opacity:.7});
    if(e.read)p.setAttribute('stroke-dasharray','4 4');
    const t=mk('title',{}); t.textContent=e.event+' → '+e.method; p.append(t); svg.append(p,mk('circle',{cx:x2,cy:y2,r:3,fill:e.read?'#5b6b80':'#27c2a5'}));
  }
  for(const [k,[x,y]] of pos){
    const n=model.nodes.get(k), g=mk('g',{}); g.style.cursor='pointer';
    g.append(mk('rect',{x,y,width:W,height:H,rx:7,fill:k===focus_?'#1f4a45':'#1e2633',stroke:n.type==='skrypt'?'#f0c060':'#303b4b'}));
    const t=mk('text',{x:x+8,y:y+19}), s=n.label.replace(/^[^-]*->/,''); t.textContent=s.length>30?s.slice(0,29)+'…':s; g.append(t);
    const tip=mk('title',{}); tip.textContent=n.label+' ['+n.type+']'; g.append(tip);
    g.onclick=()=>{focus_=k; draw()}; svg.append(g);
  }
  box.append(el('div','Linia ciągła: steruje. Przerywana: czyta stan. Żółta ramka: skrypt.','m'),svg);
  const n=model.nodes.get(focus_), d=$('detail'); d.hidden=false; d.replaceChildren(el('h3',n.label+' ['+n.type+']'));
  for(const e of n.events)d.append(el('div',e.name,'m'),el('pre',e.code));
  if(n.code)d.append(el('pre',n.code));
}
$('mfilter').onchange=e=>{
  const v=e.target.value.toLowerCase(); if(!model)return;
  const all=[...model.nodes.values()], hit=all.find(n=>n.label.toLowerCase()===v)||all.find(n=>n.label.toLowerCase().includes(v));
  focus_=v&&hit?hit.key:null; draw();
};

loadRules(); loadObjects(); poll(); setInterval(poll,1500);
setInterval(()=>{if(!document.hidden&&($('live').classList.contains('on')||$('health').classList.contains('on')))loadObjects()},5000);
</script>
</body>
</html>
]=====]

local ENGINE = [==[

local log = Logger:getShared()
local FN = {}                           -- funkcje pomocnicze modułu (limit 200 zmiennych lokalnych w Lua 5.1)
local started = os.time()
local wstrzymany = false                -- Pauza: moduł nic nie zbiera, nie liczy i nie pyta CLU

-- Kubełki godzinowe mają klucze tekstowe "h<numer godziny>". Klucz liczbowy ~500 tys. w gopher-lua dopełnia część
-- tablicową nilami (ok. 9 MB na tabelę), więc nie wolno używać numeru godziny jako indeksu liczbowego.
local function wiekKubelka(h, k)
    if type(k) ~= "string" then return nil end
    local n = tonumber(k:sub(2))
    return n and (h - n) or nil
end

local events, head, seq = {}, 1, 0      -- bufor kołowy
local stats = {}                        -- ścieżka -> { n, last, burst... }
local alerts = {}                       -- serie szybkich przełączeń
local health = {}                       -- id CLU -> stan
local hourly = {}                       -- "h<godzina>" -> liczba zdarzeń (7 dni)
local latency = {}                      -- id CLU -> "h<godzina>" -> { s, n, f }
local boots = {}                        -- id CLU -> czas startu (unix)
local rejestr, rejHist = {}, {}           -- id CLU -> bieżący cykl clientRegister; id CLU -> ostatnie cykle (tablica)
local notified = {}                     -- ścieżka -> kiedy ostatnio powiadomiono o serii
local zmiany = {}                       -- ścieżka -> zmiany od ostatniej wysyłki do InfluxDB
local linie = {}                        -- pomiary czekające na wysłanie do InfluxDB
local LINIE_MAX = 5000
-- Linia InfluxDB: znaki specjalne w tagach poprzedza \, nowe linie i końcowe \ są usuwane
local function tag(v)
    local s = tostring(v):gsub("[\r\n]+", " "):gsub("\\+$", "")
    if s:match("^%s*$") then return nil end
    return (s:gsub("[,= ]", "\\%0"))
end

function FN.punkt(pomiar, tagi, pola)
    local head, body = { pomiar, "host=vclu", "source=analiza" }, {}
    for k, v in pairs(tagi) do
        local t = tag(v)
        if t then head[#head + 1] = k .. "=" .. t end
    end
    for k, v in pairs(pola) do
        if type(v) == "number" and v - v == 0 then body[#body + 1] = k .. "=" .. string.format("%.14g", v) end
    end
    if #body == 0 then return end
    linie[#linie + 1] = table.concat(head, ",") .. " " .. table.concat(body, ",") .. " " .. os.time()
    if #linie > LINIE_MAX then table.remove(linie, 1) end
end

local ZAPISANE = 300                    -- tyle ostatnich zdarzeń przetrwa restart (limit magazynu)

local pamiec
if PAMIEC and type(persist) == "function" then
    local ok, p = pcall(persist, "analiza_grenton", {})
    if ok then pamiec = p else log:warn("[Analiza] historia nie będzie zapisywana: " .. tostring(p)) end
end
if pamiec then
    if type(pamiec.hourly) == "table" then hourly = pamiec.hourly end
    if type(pamiec.latency) == "table" then latency = pamiec.latency end
    if type(pamiec.boots) == "table" then boots = pamiec.boots end
    -- liczniki clientRegister: kopia do zwykłych tablic (wartości liczbowe i tekstowe, klucze tekstowe lub małe sekwencje)
    local function kopiuj(v, g)
        if type(v) == "table" then
            if g > 4 then return nil end
            local o = {}
            for k, x in pairs(v) do
                if type(k) == "string" or (type(k) == "number" and k >= 1 and k <= 200) then o[k] = kopiuj(x, g + 1) end
            end
            return o
        elseif type(v) == "number" or type(v) == "string" or type(v) == "boolean" then
            return v
        end
    end
    if type(pamiec.rejestr) == "table" then rejestr = kopiuj(pamiec.rejestr, 0) or {} end
    if type(pamiec.rejHist) == "table" then rejHist = kopiuj(pamiec.rejHist, 0) or {} end
    if type(pamiec.events) == "table" then
        for _, e in ipairs(pamiec.events) do
            if type(e) == "table" and type(e.path) == "string" then
                seq = seq + 1
                e.seq = seq
                events[head] = e
                head = head % HISTORIA + 1
            end
        end
    end
end

function FN.prune(map)
    local oldest = math.floor(os.time() / 3600) - 167
    local old = {}
    for k in pairs(map) do
        if (tonumber(tostring(k):sub(2)) or 0) < oldest then old[#old + 1] = k end
    end
    for _, k in ipairs(old) do map[k] = nil end
end

function FN.save()
    if wstrzymany then return end
    FN.prune(hourly)
    for _, m in pairs(latency) do FN.prune(m) end
    if not pamiec then return end
    local last = {}
    for i = 0, HISTORIA - 1 do
        local e = events[(head - 1 + i) % HISTORIA + 1]
        if e then last[#last + 1] = e end
    end
    while #last > ZAPISANE do table.remove(last, 1) end
    local ok, err = pcall(function()
        pamiec.events = last
        pamiec.hourly = hourly
        pamiec.latency = latency
        pamiec.boots = boots
        pamiec.rejestr = rejestr
        pamiec.rejHist = rejHist
    end)
    if not ok then log:warn("[Analiza] zapis historii: " .. tostring(err)) end
end
setInterval(FN.save, 60000)

-- Od vCLU 1.17 powiadomienie ma nadawcę "analiza" (strona Powiadomienia: kanały i wyciszenie),
-- gdy idzie do wszystkich; do wybranych osób i na starszym vCLU idzie jak dotąd przez Cloud.notify
local function wyslijPowiadomienie(n)
    if Notify and Notify.new and (n.to == nil or n.to == "all") then
        local p = Notify.new(n.title):from("analiza"):body(n.body):priority(n.priority or "normal")
        if n.tag then p:tag(n.tag) end
        return p:send()
    end
    if not (Cloud and Cloud.notify) then return nil, "brak Cloud.notify" end
    return Cloud.notify(n)
end

local function notify(title, body)
    if not POWIADOMIENIA then return end
    local ok, _, err = pcall(wyslijPowiadomienie, { title = title, body = body, to = DO_KOGO })
    if not ok or err then log:warn("[Analiza] powiadomienie nie wyszło: " .. tostring(err or _)) end
end

local function nameOf(path)
    local obj = _registry[path]
    local name = type(obj) == "table" and rawget(obj, "_name")
    if type(name) == "string" and name ~= "" then return name .. " (" .. path .. ")" end
    return path
end

local function scalar(v)
    local t = type(v)
    if t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then return nil end
        return v
    end
    if t == "boolean" then return v end
    if t == "string" then return v:sub(1, 120) end
    return nil
end

function FN.cluOf(path) return path:match("^(CLU%d+)") end

-- Narzędzia: praca w kawałkach i kontrola opóźnień pętli vCLU ------------------------------------
-- Uwaga: collectgarbage() w gopher-lua ignoruje argumenty i robi pełny GC zatrzymujący pętlę, więc moduł go nie woła.
local BUDZET_MS = 20                    -- jeden kawałek pracy trwa najwyżej tyle, potem oddajemy pętlę
local TIK_MS = 250
local petla = { tik = 0, blokady = {}, oczek = __go_time_ms() + TIK_MS }
local asyncOczekuje = 0                 -- zapytania do CLU, na które jeszcze czekamy
local rozmiary, rozmiaryBusy, zmierzRozmiary = {}, false, nil

-- timer z pomiarem czasu: wolny (>= 100 ms) trafia do logu i do strony
local function bezpiecznie(fn, nazwa)
    return function()
        if wstrzymany then return end
        local t0 = __go_time_ms()
        local ok, err = pcall(fn)
        if not ok then log:warn("[Analiza] " .. tostring(err)) end
        local ms = math.floor(__go_time_ms() - t0)
        if ms >= 100 then
            petla.wolnyTimer = { t = os.time(), ms = ms, nazwa = nazwa or "?" }
            log:warn("[Analiza] wolny timer " .. (nazwa or "?") .. ": " .. ms .. " ms")
        end
    end
end

function FN.zegar(ms, fn)            -- setTimeout, który można anulować
    local id = setTimeout(fn, ms)
    return function()
        if id and type(clearTimeout) == "function" then pcall(clearTimeout, id) end
    end
end

-- Przechodzi po liście w kawałkach: po BUDZET_MS oddaje pętlę na 100 ms. koniec(ok) dostaje false po błędzie.
function FN.kawalkami(lista, fn, koniec)
    local i, n, blad = 1, #lista, false
    local function krok()
        local t0 = __go_time_ms()
        local ok, err = pcall(function()
            while i <= n do
                fn(lista[i])
                i = i + 1
                if __go_time_ms() - t0 >= BUDZET_MS then break end
            end
        end)
        if not ok then
            blad, i = true, n + 1
            log:warn("[Analiza] " .. tostring(err))
        end
        if i <= n then
            setTimeout(krok, 100)
        elseif koniec then
            local ok2, err2 = pcall(koniec, not blad)
            if not ok2 then log:warn("[Analiza] " .. tostring(err2)) end
        end
    end
    krok()
end

-- tik kontrolny: o ile później niż trzeba wywołał się timer (= o ile pętla vCLU była zajęta)
setInterval(function()
    local now = __go_time_ms()
    local d = math.max(0, now - petla.oczek)
    petla.tik = d
    if d >= 100 then
        local b = petla.blokady
        b[#b + 1] = { at = now, d = d }
        if #b > 30 then table.remove(b, 1) end
        petla.ostatnia = { t = os.time(), d = math.floor(d) }
    end
    petla.oczek = now + TIK_MS
end, TIK_MS)

-- Filtry: reguły ze strony, trzymane osobno od historii (działają też bez jej zapisu) -----------
local TRYBY = { ignore = true, move = true, cross = true, outside = true, inside = true }
local filtry, rules = nil, {}
local ruleCache, ruleState, skipped = {}, {}, 0
local moved, MOVED_MAX = {}, 200          -- zakładka -> osobny bufor, żeby częste zmiany nie wypychały reszty

local function matches(pattern, text)
    local p, t = pattern:lower(), text:lower()
    if p:find("*", 1, true) then
        local expr = p:gsub("[%^%$%(%)%%%.%[%]%+%-%?]", "%%%0"):gsub("%*", ".*")
        return t:find("^" .. expr .. "$") ~= nil
    end
    if p:match("^clu%d+%.") then return t == p end      -- pełne id: DOU1 nie łapie DOU10
    return t:find(p, 1, true) ~= nil
end

local function ruleFor(path)
    local hit = ruleCache[path]
    if hit == nil then
        hit = false
        local obj = _registry[path]
        local name = type(obj) == "table" and rawget(obj, "_name")
        for _, r in ipairs(rules) do
            if matches(r.pattern, path) or (type(name) == "string" and matches(r.pattern, name)) then
                hit = r
                break
            end
        end
        ruleCache[path] = hit
    end
    return hit or nil
end

local function tabOf(path, r)
    r = r or ruleFor(path)
    return r and r.mode == "move" and r.tab or nil
end

local function toTab(e)
    local list = moved[e.tab]
    if not list then list = {} moved[e.tab] = list end
    list[#list + 1] = e
    if #list > MOVED_MAX then table.remove(list, 1) end
end

local function condition(r, v)
    if r.mode == "inside" then
        return (r.min == nil or v >= r.min) and (r.max == nil or v <= r.max)
    end
    return (r.min ~= nil and v < r.min) or (r.max ~= nil and v > r.max)
end

local function skipChange(e)
    local r = ruleFor(e.path)
    if not r then return false end
    if r.mode == "ignore" then return true end
    if r.mode == "move" then return false end
    local v = tonumber(e.value)
    if not v then return false end                      -- warunek dotyczy tylko liczb
    local now = condition(r, v)
    if r.mode ~= "cross" then return not now end
    local before = ruleState[e.path]
    if before == nil then
        local old = tonumber(e.old)
        before = old ~= nil and condition(r, old)
    end
    ruleState[e.path] = now
    return now == before
end

function FN.cleanRules(list)
    if type(list) ~= "table" then return nil, "brak listy reguł" end
    local out = {}
    for _, r in ipairs(list) do
        if #out >= 100 then return nil, "najwyżej 100 reguł" end
        if type(r) ~= "table" or type(r.pattern) ~= "string" or r.pattern == "" or #r.pattern > 120
            or not TRYBY[r.mode] then
            return nil, "błędna reguła"
        end
        local c = { pattern = r.pattern, mode = r.mode }
        if r.mode == "move" then
            local nazwa = type(r.tab) == "string" and r.tab:gsub("^%s+", ""):gsub("%s+$", "") or ""
            if nazwa == "" or #nazwa > 40 then return nil, "podaj nazwę zakładki (do 40 znaków)" end
            c.tab = nazwa
        elseif r.mode ~= "ignore" then
            local lo, hi = tonumber(r.min), tonumber(r.max)
            if lo and lo - lo == 0 then c.min = lo end
            if hi and hi - hi == 0 then c.max = hi end
            if c.min == nil and c.max == nil then return nil, "podaj min albo maks." end
            if c.min and c.max and c.min > c.max then return nil, "min jest większe niż maks." end
        end
        out[#out + 1] = c
    end
    return out
end

-- Po zmianie reguł układa to, co już zebrano: ignorowane znika, przenoszone idzie do zakładek
function FN.purge()
    local all = {}
    for i = 0, HISTORIA - 1 do
        local e = events[(head - 1 + i) % HISTORIA + 1]
        if e then all[#all + 1] = e end
    end
    for _, list in pairs(moved) do
        for _, e in ipairs(list) do all[#all + 1] = e end
    end
    table.sort(all, function(x, y) return x.seq < y.seq end)
    local keep = {}
    moved = {}
    for _, e in ipairs(all) do
        local r = ruleFor(e.path)
        if not (r and r.mode == "ignore") then
            e.tab = tabOf(e.path, r)
            if e.tab then toTab(e) else keep[#keep + 1] = e end
        end
    end
    while #keep > HISTORIA do table.remove(keep, 1) end
    events = {}
    for i, e in ipairs(keep) do events[i] = e end
    head = #keep % HISTORIA + 1
    local drop = {}
    for path in pairs(stats) do
        local r = ruleFor(path)
        if r and r.mode == "ignore" then drop[#drop + 1] = path end
    end
    for _, path in ipairs(drop) do stats[path], zmiany[path] = nil, nil end
end

function FN.setRules(list)
    rules, ruleCache, ruleState = list, {}, {}
    FN.purge()
end

if type(persist) == "function" then
    local ok, p = pcall(persist, "analiza_filtry", {})
    if ok then filtry = p else log:warn("[Analiza] filtry nie będą zapisywane: " .. tostring(p)) end
end
if filtry then
    local list = FN.cleanRules(filtry.rules)
    if list then FN.setRules(list) end
end

-- Paczki logów: jeden plik CSV na dobę w katalogu danych vCLU, po 100 MB następna paczka. Ze strony nie da się
-- ich usunąć; najstarsze kasuje tylko moduł według ustawień (dni, limit miejsca). Zapis co 10 s, więc restart gubi najwyżej tyle.
local PART_MAX = 100 * 1024 * 1024      -- rozmiar paczki, po nim następna
local pelne = false
local CHUNK = 4 * 1024 * 1024           -- pobieranie w kawałkach, żeby nie czytać całej paczki do pamięci
local DIR = package.path:match("^([^;]-)[/\\]%?%.lua;")
local paczki, spis = nil, {}            -- spis: "RRRR-MM-DD" albo "RRRR-MM-DD-2" -> bajty
local czekaja, bladZapisu = {}, nil

if ARCHIWUM then
    local ok, p = false, "brak katalogu danych albo persist"
    if DIR and io and type(persist) == "function" then ok, p = pcall(persist, "analiza_paczki", {}) end
    if ok then
        paczki = p
        if type(paczki.spis) == "table" then spis = paczki.spis end
    else
        log:warn("[Analiza] paczki logów wyłączone: " .. tostring(p))
    end
end

function FN.plik(klucz) return DIR .. "/analiza-log-" .. klucz .. ".csv" end

local function komorka(v)
    local t = tostring(v == nil and "" or v)
    if t:match("^[=+%-@]") and not tonumber(t) then t = "'" .. t end   -- arkusz nie policzy tego jako formuły
    return '"' .. t:gsub('"', '""') .. '"'
end

local function archive(e, seria)        -- seria: nil (wszystko) albo "obs"
    if not paczki then return end
    local obj = _registry[e.path]
    local name = type(obj) == "table" and rawget(obj, "_name")
    local row = { os.date("%Y-%m-%d %H:%M:%S", e.t), e.path, type(name) == "string" and name or "",
        e.old, e.value, e.origin, e.actor, e.tab }
    local out = {}
    for i = 1, 8 do out[i] = komorka(row[i]) end
    czekaja[#czekaja + 1] = { day = os.date("%Y-%m-%d", e.t) .. (seria and "-" .. seria or ""), line = table.concat(out, ";") .. "\r\n" }
    if #czekaja > 20000 then            -- naraz 2000 najstarszych, nie po jednym (table.remove z początku jest O(n))
        local rest = {}
        for i = 2001, #czekaja do rest[#rest + 1] = czekaja[i] end
        czekaja = rest
    end
end

-- Klucze paczek od najstarszej
function FN.kolejnosc()
    local keys = {}
    for klucz in pairs(spis) do keys[#keys + 1] = klucz end
    table.sort(keys, function(x, y)
        local dx, dy = x:sub(1, 10), y:sub(1, 10)
        if dx ~= dy then return dx < dy end
        return (tonumber(x:sub(11):match("(%d+)$")) or 1) < (tonumber(y:sub(11):match("(%d+)$")) or 1)
    end)
    return keys
end

-- Usuwa tylko pliki ze spisu modułu
function FN.usun(klucz, powod)
    local ok, err = os.remove(FN.plik(klucz))
    if not ok then
        local f = io.open(FN.plik(klucz), "rb")
        if f then
            f:close()
            if bladZapisu ~= tostring(err) then log:warn("[Analiza] nie mogę usunąć paczki: " .. tostring(err)) end
            bladZapisu = tostring(err)
            return false
        end
    else
        log:info("[Analiza] usunięta paczka " .. klucz .. " (" .. powod .. ")")
    end
    spis[klucz] = nil
    return true
end

function FN.zajete()
    local razem = 0
    for _, n in pairs(spis) do razem = razem + n end
    return razem
end

-- Retencja: starsze niż DNI dni, potem limit miejsca
function FN.porzadki()
    local zmiana = false
    if DNI > 0 then
        local od = os.date("%Y-%m-%d", os.time() - (DNI - 1) * 86400)
        for _, klucz in ipairs(FN.kolejnosc()) do
            if klucz:sub(1, 10) < od and FN.usun(klucz, "starsza niż " .. DNI .. " dni") then zmiana = true end
        end
    end
    local razem = FN.zajete()
    if razem >= RAZEM_MAX then
        local keys = FN.kolejnosc()
        for i, klucz in ipairs(keys) do
            local n = spis[klucz]
            if ZASTAP then
                -- najnowszej nie ruszamy, do niej właśnie piszemy
                if razem >= RAZEM_MAX and i < #keys and FN.usun(klucz, "limit miejsca") then
                    razem, zmiana = razem - n, true
                end
            else
                -- pliki skasowane ręcznie na serwerze zwalniają miejsce
                local f = io.open(FN.plik(klucz), "rb")
                if f then f:close() else spis[klucz] = nil razem, zmiana = razem - n, true end
            end
        end
    end
    if zmiana then paczki.spis = spis end
    local full = razem >= RAZEM_MAX
    if full and not pelne then log:warn("[Analiza] paczki logów doszły do limitu: nowe zdarzenia nie są archiwizowane") end
    pelne = full
end

function FN.zapiszPaczki()
    if not paczki then return end
    FN.porzadki()
    if pelne then czekaja = {} end
    if #czekaja == 0 then return end
    local day, chunk, ile = czekaja[1].day, {}, 0
    for _, w in ipairs(czekaja) do
        if w.day ~= day or ile >= 2000 then break end
        ile = ile + 1
        chunk[ile] = w.line
    end
    local klucz, czesc = day, 1
    while (spis[klucz] or 0) >= PART_MAX do
        czesc = czesc + 1
        klucz = day .. "-" .. czesc
    end
    local ok, err = pcall(function()
        local f = assert(io.open(FN.plik(klucz), "ab"))
        if f:seek("end") == 0 then
            assert(f:write("\239\187\191czas;obiekt;nazwa;było;jest;źródło;kto;zakładka\r\n"))
        end
        assert(f:write(table.concat(chunk)))
        spis[klucz] = f:seek("end")
        f:close()
    end)
    if not ok then
        if bladZapisu ~= tostring(err) then log:warn("[Analiza] paczki logów: " .. tostring(err)) end
        bladZapisu = tostring(err)
        return
    end
    bladZapisu = nil
    paczki.spis = spis
    local rest = {}
    for i = ile + 1, #czekaja do rest[#rest + 1] = czekaja[i] end
    czekaja = rest
end
if ARCHIWUM then setInterval(function() if not wstrzymany then FN.zapiszPaczki() end end, 10000) end

local volt = {}                         -- napięcia zasilania modułów: ścieżka -> ostatnia wartość (mimo filtrów)
local voltRange = {}                    -- ścieżka -> { najniższe, najwyższe } od startu

-- Pod obserwacją: wybrane obiekty mają własny, dokładniejszy zapis (przed filtrami) ----------------
local WATCH_MAX, WATCH_LOG = 20, 300
local watch = {}                        -- ścieżka -> dane od początku obserwacji
local watchDirty = false

function FN.nowaObserwacja()
    return { since = os.time(), n = 0, log = {}, who = {}, hours = {}, dur = {}, keys = 0, quick = 0 }
end

local function observe(e)
    local w = watch[e.path]
    if not w then return end
    local ms, now = __go_time_ms(), os.time()
    local value, old = scalar(e.value), scalar(e.old)
    w.n = w.n + 1
    if w.lastMs then
        local gap = (ms - w.lastMs) / 1000
        w.minGap = math.min(w.minGap or gap, gap)
        w.maxGap = math.max(w.maxGap or gap, gap)
        w.gaps = (w.gaps or 0) + gap
        if gap < 2 then w.quick = w.quick + 1 end
        local k = tostring(old)                 -- ile czasu obiekt był w poprzednim stanie
        if not w.dur[k] and w.keys < 8 then w.dur[k], w.keys = 0, w.keys + 1 end
        if w.dur[k] then w.dur[k] = w.dur[k] + gap end
    end
    w.lastMs = ms
    local v = tonumber(value)
    if v then
        w.min, w.max = math.min(w.min or v, v), math.max(w.max or v, v)
        w.sum, w.count = (w.sum or 0) + v, (w.count or 0) + 1
    end
    local who = tostring(e.origin or "?") .. " / " .. tostring(e.actor or "?")
    w.who[who] = (w.who[who] or 0) + 1
    local bucket = math.floor(now / 3600)
    w.hours["h" .. bucket] = (w.hours["h" .. bucket] or 0) + 1
    for k in pairs(w.hours) do
        if bucket - tonumber(k:sub(2)) >= 24 then w.hours[k] = nil end
    end
    w.log[#w.log + 1] = { t = now, old = old, value = value, who = who }
    if #w.log > WATCH_LOG then table.remove(w.log, 1) end
    watchDirty = true
    archive({ t = now, path = e.path, old = old, value = value,
        origin = tostring(e.origin or "?"), actor = tostring(e.actor or "?") }, "obs")
end

-- Zebrane dane w osobnym pliku, żeby przetrwały restart (tylko przy włączonych paczkach logów)
-- Zapis dużej tablicy do pliku JSON w kawałkach (JSON.lua jest w Lua: jednorazowe kodowanie blokowało pętlę)
local pisze = {}
function FN.zapiszKawalkami(nazwa, obj, po, grupa)
    if not DIR then return po and po(false) end
    if pisze[nazwa] then return po and po(false) end
    pisze[nazwa] = true
    grupa = grupa or 10
    local zadania, gora, jakoTablica = {}, {}, obj[1] ~= nil
    if jakoTablica then
        for i = 1, #obj do zadania[#zadania + 1] = { i = i, v = obj[i] } end
    else
        for k, v in pairs(obj) do
            gora[#gora + 1] = k
            if type(v) == "table" and v[1] == nil and next(v) ~= nil then
                local keys = {}
                for kk in pairs(v) do keys[#keys + 1] = kk end
                for i = 1, #keys, grupa do
                    zadania[#zadania + 1] = { k = k, v = v, keys = keys, od = i, dop = math.min(i + grupa - 1, #keys) }
                end
            else
                zadania[#zadania + 1] = { k = k, v = v }
            end
        end
    end
    local wyniki = {}
    FN.kawalkami(zadania, function(z)
        if z.keys then
            local sub = {}
            for i = z.od, z.dop do
                local val = z.v[z.keys[i]]
                if val ~= nil then sub[z.keys[i]] = val end
            end
            if next(sub) ~= nil then
                local enc = JSON:encode(sub)
                assert(enc:sub(1, 1) == "{" and enc:sub(-1) == "}", "nieoczekiwany format JSON")
                local r = wyniki[z.k]
                if not r then r = {} wyniki[z.k] = r end
                r[#r + 1] = enc:sub(2, -2)
            end
        elseif z.i then
            wyniki[z.i] = JSON:encode(z.v)
        else
            wyniki[z.k] = JSON:encode(z.v)
        end
    end, function(ok)
        if ok then
            ok = select(1, pcall(function()
                local czesci = {}
                local tekst
                if jakoTablica then
                    for i = 1, #zadania do czesci[i] = wyniki[i] or "null" end
                    tekst = "[" .. table.concat(czesci, ",") .. "]"
                else
                    for _, k in ipairs(gora) do
                        local r = wyniki[k]
                        local czesc = type(r) == "string" and r or ("{" .. table.concat(r or {}, ",") .. "}")
                        czesci[#czesci + 1] = JSON:encode(tostring(k)) .. ":" .. czesc
                    end
                    tekst = "{" .. table.concat(czesci, ",") .. "}"
                end
                local tmp = DIR .. "/" .. nazwa .. ".tmp"
                local f = assert(io.open(tmp, "wb"))
                assert(f:write(tekst))
                f:close()
                assert(os.rename(tmp, DIR .. "/" .. nazwa))
            end))
            if not ok then log:warn("[Analiza] zapis " .. nazwa .. " nie wyszedł") end
        end
        pisze[nazwa] = nil
        if po then po(ok) end
    end)
end

function FN.zapiszStan()
    if not paczki or not watchDirty then return end
    watchDirty = false
    FN.zapiszKawalkami("analiza-obserwacja.json", watch, function(ok) if not ok then watchDirty = true end end, 2)
end

function FN.wczytajStan()
    if not paczki then return end
    local f = io.open(DIR .. "/analiza-obserwacja.json", "rb")
    if not f then return end
    local text = f:read("*a")
    f:close()
    local ok, data = pcall(function() return JSON:decode(text) end)
    if not ok or type(data) ~= "table" then return log:warn("[Analiza] nie można odczytać danych obserwacji") end
    for path in pairs(watch) do
        local w = data[path]
        if type(w) == "table" and type(w.log) == "table" and type(w.who) == "table"
            and type(w.hours) == "table" and type(w.dur) == "table" then
            w.lastMs = nil                  -- przerwy na restart nie liczymy jako odstępu
            watch[path] = w
        end
    end
end

function FN.zapiszObserwowane()
    watchDirty = true
    if not filtry then return end
    local list = {}
    for path in pairs(watch) do list[#list + 1] = path end
    pcall(function() filtry.watch = list end)
end

if filtry and type(filtry.watch) == "table" then
    for _, path in ipairs(filtry.watch) do watch[path] = FN.nowaObserwacja() end
    FN.wczytajStan()
end
setInterval(bezpiecznie(FN.zapiszStan, "obserwacja"), 180000)

local zakresy = {}                      -- ścieżka -> godzina -> { min, maks. }

local function zapamietajZakres(e)
    local h = math.floor(os.time() / 3600)
    for _, raw in ipairs({ e.old or false, e.value or false }) do
        local v = tonumber(raw)
        if v and v - v == 0 then
            local r = zakresy[e.path]
            if not r then r = {} zakresy[e.path] = r end
            local b = r["h" .. h]
            if not b then
                r["h" .. h] = { v, v }
                r["h" .. (h - 24)] = nil
            else
                b[1], b[2] = math.min(b[1], v), math.max(b[2], v)
            end
        end
    end
end

-- Dane dodatkowe: czas pracy, raport dzienny, czujniki, spis obiektów, czarna skrzynka ------------
local dane = { praca = {}, raport = {}, czujniki = {}, zmiany = {}, pamiec = {}, szczyt = {}, sprzatania = {}, wolne = {} }
local spisObiektow = false          -- osobny plik: duży i rzadko się zmienia
local skrzynka, daneZmiana = {}, false
local ZAPIS_DANYCH = PAMIEC and DIR ~= nil

function FN.czytajPlik(nazwa)
    if not ZAPIS_DANYCH then return nil end
    local f = io.open(DIR .. "/" .. nazwa, "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    local ok, t = pcall(function() return JSON:decode(text) end)
    if ok and type(t) == "table" then return t end
    log:warn("[Analiza] nie można odczytać " .. nazwa)
end


do
    local t = FN.czytajPlik("analiza-dane.json")
    if t then
        for _, k in ipairs({ "praca", "raport", "czujniki", "zmiany", "pamiec", "szczyt", "sprzatania", "wolne" }) do
            if type(t[k]) == "table" then dane[k] = t[k] end
        end
    end
    spisObiektow = FN.czytajPlik("analiza-spis.json") or false
    skrzynka = FN.czytajPlik("analiza-skrzynka.json") or {}
end

local function dzien(wstecz) return os.date("%Y-%m-%d", os.time() - (wstecz or 0) * 86400) end
local dzisCache, dzisCzas = "", 0
local function dzis()                    -- wołane przy każdym zdarzeniu: data liczona najwyżej co 30 s
    local now = os.time()
    if now - dzisCzas >= 30 or dzisCache == "" then dzisCache, dzisCzas = dzien(), now end
    return dzisCache
end
local rodzajCache = {}
local function rodzaj(path)              -- DOU, DIN... z id obiektu, liczone raz
    local k = rodzajCache[path]
    if k == nil then k = path:match("%.(%u+)%d+$") or false rodzajCache[path] = k end
    return k or ""
end

local function przytnijMape(map, limit, miara)      -- zostaje `limit` największych wpisów; zwraca ich liczbę
    local list = {}
    for k, v in pairs(map) do list[#list + 1] = { k, miara(v) } end
    if #list <= limit then return #list end
    table.sort(list, function(a, b) return a[2] > b[2] end)
    for i = limit + 1, #list do map[list[i][1]] = nil end
    return limit
end
local pracaN = {}                       -- dzień -> liczba obiektów w czasie pracy

local function usunStare(map, dni)
    local granica, stare = dzien(dni - 1), {}
    for k in pairs(map) do if k < granica then stare[#stare + 1] = k end end
    for _, k in ipairs(stare) do map[k] = nil end
end

local function raportDnia()
    local d = dzis()
    local r = dane.raport[d]
    if not r then
        -- z poprzednich dni zostaje 20 najaktywniejszych
        for _, stary in pairs(dane.raport) do
            local list = {}
            for path, n in pairs(stary.top or {}) do list[#list + 1] = { path, n } end
            table.sort(list, function(a, b) return a[2] > b[2] end)
            local top = {}
            for i = 1, math.min(20, #list) do top[list[i][1]] = list[i][2] end
            stary.top = top
        end
        usunStare(dane.raport, 14)
        r = { events = 0, restarts = 0, fails = 0, changes = 0, top = {}, alerts = {} }
        dane.raport[d] = r
    end
    r.top, r.alerts = r.top or {}, r.alerts or {}
    daneZmiana = true
    return r
end

-- czas pracy wyjść, ściemniaczy i LED
local PRACA_RODZAJE = { DOU = true, DIM = true, LED = true }
local wlaczone = {}                     -- ścieżka -> od kiedy czas nie został doliczony

function FN.wlaczony(v) return v == true or (tonumber(v) or 0) > 0 end

function FN.wpisPracy(path)
    local d = dzis()
    local t = dane.praca[d]
    if not t then
        usunStare(dane.praca, 14)
        t = {}
        dane.praca[d] = t
    end
    local w = t[path]
    if not w then
        local n = pracaN[d]
        if not n then n = 0 for _ in pairs(t) do n = n + 1 end end
        if n >= 300 then n = przytnijMape(t, 100, function(x) return x.s end) end      -- tablica nie rośnie bez końca
        w = { s = 0, n = 0 }
        t[path] = w
        pracaN[d] = n + 1
    end
    daneZmiana = true
    return w
end

function FN.nalicz(path, now)
    local od = wlaczone[path]
    if not od then return end
    local w = FN.wpisPracy(path)
    w.s = w.s + math.max(0, now - od)
    wlaczone[path] = now
end

local function liczPrace(path, value, now)
    if not PRACA_RODZAJE[rodzaj(path)] or value == nil then return end
    if FN.wlaczony(value) then
        if not wlaczone[path] then
            wlaczone[path] = now
            local w = FN.wpisPracy(path)
            w.n = w.n + 1
        end
    elseif wlaczone[path] then
        FN.nalicz(path, now)
        wlaczone[path] = nil
    end
end

function FN.naliczWszystko()
    local now = os.time()
    for path in pairs(wlaczone) do FN.nalicz(path, now) end
end

setTimeout(function()
    for path, obj in pairs(_registry) do
        if type(path) == "string" and type(obj) == "table" and PRACA_RODZAJE[path:match("%.(%u+)%d+$") or ""] then
            local ok, v = pcall(StateChange.read, obj)
            if ok and FN.wlaczony(v) and not wlaczone[path] then
                wlaczone[path] = os.time()
                FN.wpisPracy(path)
            end
        end
    end
end, 10000)

-- czujniki liczbowe: jak często zwykle się zmieniają
local NIE_CZUJNIK = { DOU = true, ROL = true, DIM = true, LED = true, BUT = true, DIN = true }
local ileCzujnikow = 0
for _ in pairs(dane.czujniki) do ileCzujnikow = ileCzujnikow + 1 end

local function liczCzujnik(path, value, now)
    if type(value) == "boolean" or not tonumber(value) or NIE_CZUJNIK[rodzaj(path)] then return end
    local c = dane.czujniki[path]
    if not c then
        if ileCzujnikow >= 500 then return end
        ileCzujnikow = ileCzujnikow + 1
        dane.czujniki[path] = { n = 1, last = now, sum = 0, gaps = 0 }
    else
        if c.last >= started then c.sum, c.gaps = c.sum + (now - c.last), c.gaps + 1 end   -- bez przerw na restart
        c.n, c.last = c.n + 1, now
    end
    daneZmiana = true
end

-- czarna skrzynka: ostatnie zmiany przed filtrami, zrzucane przy restarcie lub ciszy CLU
local RING_MAX = 1500
local ring, ringHead = {}, 1

local function doRingu(e, now)
    ring[ringHead] = { t = now, p = e.path, o = scalar(e.old), v = scalar(e.value),
        k = tostring(e.origin or "?") .. " / " .. tostring(e.actor or "?") }
    ringHead = ringHead % RING_MAX + 1
end

function FN.zrzut(powod, h, od, doKiedy)
    local list = {}
    for i = 0, RING_MAX - 1 do
        local e = ring[(ringHead - 1 + i) % RING_MAX + 1]
        if e and e.t >= od and e.t <= doKiedy then list[#list + 1] = e end
    end
    local ile = #list
    while #list > 400 do table.remove(list, 1) end
    local czasy = {}
    for i = math.max(1, #h.lat - 14), #h.lat do czasy[#czasy + 1] = h.lat[i] end
    local mem, seriaMem = {}, dane.pamiec[h.id] or {}
    for i = math.max(1, #seriaMem - 23), #seriaMem do mem[#mem + 1] = seriaMem[i] end
    skrzynka[#skrzynka + 1] = { t = os.time(), at = doKiedy, powod = powod, clu = h.id, czasy = czasy, ile = ile,
        pamiec = mem, events = list }
    while #skrzynka > 10 do table.remove(skrzynka, 1) end
    FN.zapiszKawalkami("analiza-skrzynka.json", skrzynka)
end

-- spis obiektów CLU: co doszło, zniknęło lub zmieniło nazwę (np. po wgraniu z Object Managera); w kawałkach
local porownuje = false
function FN.porownajObiekty()
    if porownuje then return end
    porownuje = true
    local sciezki = {}
    for path, obj in pairs(_registry) do
        if type(path) == "string" and type(obj) == "table" and path:sub(1, 3) == "CLU" then sciezki[#sciezki + 1] = path end
    end
    local teraz, clus, n = {}, {}, 0
    FN.kawalkami(sciezki, function(path)
        local clu = path:match("^(CLU%d+)%.")
        local obj = _registry[path]
        if clu and type(obj) == "table" then
            local name = rawget(obj, "_name")
            teraz[path], clus[clu], n = type(name) == "string" and name or "", true, n + 1
        end
    end, function(ok)
        if not ok or n == 0 then porownuje = false return end
        local stare, nowe = spisObiektow, {}
        local function zakoncz()
            if #nowe > 0 then
                local r = raportDnia()
                r.changes = (r.changes or 0) + #nowe
                table.sort(nowe, function(a, b) return a.path < b.path end)
                for _, z in ipairs(nowe) do
                    z.t = os.time()
                    dane.zmiany[#dane.zmiany + 1] = z
                end
                while #dane.zmiany > 200 do table.remove(dane.zmiany, 1) end
                daneZmiana = true
            end
            spisObiektow = teraz
            if stare == false or #nowe > 0 then FN.zapiszKawalkami("analiza-spis.json", teraz, nil, 100) end
            porownuje = false
        end
        if not stare then return zakoncz() end
        local klTeraz = {}
        for path in pairs(teraz) do klTeraz[#klTeraz + 1] = path end
        FN.kawalkami(klTeraz, function(path)
            local name = teraz[path]
            if stare[path] == nil then nowe[#nowe + 1] = { path = path, co = "dodany", name = name }
            elseif stare[path] ~= name then nowe[#nowe + 1] = { path = path, co = "nowa nazwa", name = name, old = stare[path] } end
        end, function(ok2)
            if not ok2 then porownuje = false return end
            local klStare = {}
            for path in pairs(stare) do klStare[#klStare + 1] = path end
            FN.kawalkami(klStare, function(path)
                if teraz[path] == nil then
                    if clus[path:match("^(CLU%d+)")] then nowe[#nowe + 1] = { path = path, co = "usunięty", name = stare[path] }
                    else teraz[path] = stare[path] end      -- całego CLU chwilowo nie ma: nie zgłaszamy
                end
            end, function(ok3)
                if ok3 then zakoncz() else porownuje = false end
            end)
        end)
    end)
end
setTimeout(bezpiecznie(FN.porownajObiekty, "spis"), 90000)
setInterval(bezpiecznie(FN.porownajObiekty, "spis"), 600000)
local ostatniZapis, ostatniRozmiar = os.time(), os.time()
setInterval(bezpiecznie(function()
    if DODATKI then FN.naliczWszystko() end
    local now = os.time()
    if ZAPIS_DANYCH and daneZmiana and now - ostatniZapis >= 900 then       -- zapis najwyżej co 15 minut, w kawałkach
        ostatniZapis = now
        daneZmiana = false
        FN.zapiszKawalkami("analiza-dane.json", dane, function(ok) if not ok then daneZmiana = true end end, 3)
    end
    if now - ostatniRozmiar >= 600 then
        ostatniRozmiar = now
        if zmierzRozmiary then zmierzRozmiary() end
    end
end, "minuta"), 60000)
setTimeout(bezpiecznie(function() if zmierzRozmiary then zmierzRozmiary() end end, "rozmiary"), 120000)

-- własne alarmy: warunek trwający dłużej niż podane minuty
local ALARM_OP = { on = true, off = true, below = true, above = true }
local alarmy, alarmOd, alarmZgl = {}, {}, {}

function FN.cleanAlarms(list, sprawdzaj)
    if type(list) ~= "table" then return nil, "brak listy alarmów" end
    local out = {}
    for _, a in ipairs(list) do
        if #out >= 30 then return nil, "najwyżej 30 alarmów" end
        if type(a) ~= "table" or type(a.path) ~= "string" or a.path == "" or #a.path > 200 or not ALARM_OP[a.op] then
            return nil, "błędny alarm"
        end
        if sprawdzaj and type(_registry[a.path]) ~= "table" then return nil, "nie ma obiektu " .. a.path end
        local minutes = tonumber(a.minutes)
        if not minutes or minutes < 0 or minutes > 10080 then return nil, "czas: od 0 do 10080 minut" end
        local c = { path = a.path, op = a.op, minutes = math.floor(minutes), notify = a.notify == true }
        if a.op == "below" or a.op == "above" then
            local v = tonumber(a.value)
            if not v or v - v ~= 0 then return nil, "podaj wartość progu" end
            c.value = v
        end
        c.id = c.path .. "|" .. c.op .. "|" .. tostring(c.value or "") .. "|" .. c.minutes
        out[#out + 1] = c
    end
    return out
end

if filtry and type(filtry.alarms) == "table" then alarmy = FN.cleanAlarms(filtry.alarms) or {} end

function FN.spelniony(a, v)
    if a.op == "on" then return FN.wlaczony(v) end
    if a.op == "off" then return v == false or tonumber(v) == 0 end
    local x = tonumber(v)
    if not x then return false end
    if a.op == "below" then return x < a.value end
    return x > a.value
end

local function sprawdzAlarm(a, v)
    if FN.spelniony(a, v) then alarmOd[a.id] = alarmOd[a.id] or os.time()
    else alarmOd[a.id], alarmZgl[a.id] = nil, nil end
end

local function zdarzenieDodatkowe(e)
    local now, v = os.time(), scalar(e.value)
    doRingu(e, now)
    liczPrace(e.path, v, now)
    liczCzujnik(e.path, v, now)
    for _, a in ipairs(alarmy) do
        if a.path == e.path then sprawdzAlarm(a, v) end
    end
end

local function onChange(e)
    if wstrzymany then return end
    if type(e) ~= "table" or type(e.path) ~= "string" or e.baseline then return end
    observe(e)
    zapamietajZakres(e)
    if DODATKI then
        local dobrze, blad = pcall(zdarzenieDodatkowe, e)
        if not dobrze then log:warn("[Analiza] " .. tostring(blad)) end
    end
    local obj = _registry[e.path]
    local nazwa = type(obj) == "table" and rawget(obj, "_name")
    if type(nazwa) == "string" and nazwa:find("PowerSupplyVoltage", 1, true) then volt[e.path] = tonumber(e.value)
        local v, r = volt[e.path], voltRange[e.path]
        if v then
            if not r then voltRange[e.path] = { v, v } else r[1], r[2] = math.min(r[1], v), math.max(r[2], v) end
        end
    end
    if skipChange(e) then skipped = skipped + 1 return end
    local now = os.time()
    seq = seq + 1
    if INFLUX then zmiany[e.path] = (zmiany[e.path] or 0) + 1 end
    local bucket = "h" .. math.floor(now / 3600)
    hourly[bucket] = (hourly[bucket] or 0) + 1
    local wpis = { seq = seq, t = now, path = e.path, old = scalar(e.old), value = scalar(e.value),
        origin = tostring(e.origin or "?"), actor = tostring(e.actor or "?"), tab = tabOf(e.path) }
    archive(wpis)
    if wpis.tab then
        toTab(wpis)
    else
        events[head] = wpis
        head = head % HISTORIA + 1
    end

    local s = stats[e.path]
    if not s then s = { n = 0, from = now, burst = 0, hours = {} } stats[e.path] = s end
    s.n, s.last = s.n + 1, now
    if DODATKI then
        local rap = raportDnia()
        rap.events = rap.events + 1
        local top = rap.top
        if top[e.path] then
            top[e.path] = top[e.path] + 1
        else
            if (rap.tn or 0) >= 200 then rap.tn = przytnijMape(top, 60, function(n) return n end) end
            top[e.path] = 1
            rap.tn = (rap.tn or 0) + 1
        end
    end
    local h = math.floor(now / 3600)
    local hk = "h" .. h
    s.hours[hk] = (s.hours[hk] or 0) + 1
    s.hours["h" .. (h - 24)] = nil
    -- seria: 10 zmian w 10 s na wyjściu/wejściu to zwykle pętla albo drgający styk
    if now - s.from > 10 then s.from, s.burst, s.flips, s.zgloszona = now, 0, 0, false end
    s.burst = s.burst + 1
    -- zmiany w jedną stronę to ruch (pozycja rolety, ściemnianie), alarmują tylko skoki tam i z powrotem
    local function liczba(v) if v == true then return 1 elseif v == false then return 0 end return tonumber(v) end
    local teraz, przed = liczba(e.value), liczba(e.old)
    if teraz and przed then
        local dir = teraz > przed and 1 or teraz < przed and -1 or nil
        if dir then
            if s.dir and dir ~= s.dir then s.flips = (s.flips or 0) + 1 end
            s.dir = dir
        end
    else
        s.flips = (s.flips or 0) + 1
    end
    local kind = e.path:match("%.(%u+)%d+$")
    if not s.zgloszona and s.burst >= 10 and (s.flips or 0) >= 5 and (kind == "DIN" or kind == "DOU" or kind == "ROL") then
        s.zgloszona = true
        alerts[#alerts + 1] = { t = now, path = e.path, text = "10 zmian w 10 s (pętla albo drgający styk?)" }
        if #alerts > 50 then table.remove(alerts, 1) end
        if now - (notified[e.path] or 0) > 3600 then
            notified[e.path] = now
            notify("Seria przełączeń", nameOf(e.path) .. ": 10 zmian w 10 s")
        end
    end
end

StateBus:getShared():on("state_changed", onChange)

-- min i maks. z ostatnich 24 h (nil, gdy obiekt nie ma wartości liczbowych)
local function zakresZ24h(path)
    local r = zakresy[path]
    if not r then return nil, nil end
    local h, lo, hi = math.floor(os.time() / 3600), nil, nil
    for k, v in pairs(r) do
        local w = wiekKubelka(h, k)
        if w and w < 24 then lo, hi = math.min(lo or v[1], v[1]), math.max(hi or v[2], v[2]) end
    end
    return lo, hi
end

local function objects()
    local out = {}
    for path, obj in pairs(_registry) do
        if type(path) == "string" and type(obj) == "table" then
            local value
            local ok, v = pcall(StateChange.read, obj)
            if ok then value = scalar(v) end
            local s = stats[path]
            local recent = 0
            if s then
                local h = math.floor(os.time() / 3600)
                for k, n in pairs(s.hours) do local w = wiekKubelka(h, k) if w and w < 24 then recent = recent + n end end
            end
            local name = rawget(obj, "_name")
            local lo, hi = zakresZ24h(path)
            out[#out + 1] = { path = path, name = type(name) == "string" and name or "", value = value, min = lo, max = hi,
                n = s and s.n or 0, day = recent, last = s and s.last or nil, tab = tabOf(path) }
        end
    end
    return out
end

-- Zdrowie CLU ---------------------------------------------------------------
function FN.findClus()
    local found = {}
    for path in pairs(_registry) do
        local id = type(path) == "string" and FN.cluOf(path)
        if id and not health[id] then
            health[id] = { id = id, ok = 0, fail = 0, streak = 0, restarts = 0, lat = {} }
        end
    end
    for id in pairs(health) do found[#found + 1] = id end
    table.sort(found)
    return found
end

-- Pamięć Lua w CLU: jedno zapytanie na CLU co POMIAR_MS, bez zmiany czegokolwiek w CLU --------------------
local PAMIEC_MAX = 600                  -- ok. 50 h przy pomiarze co 5 min

function FN.infoPamieci(id, h)
    local od, pts = h.boot or 0, {}
    for _, p in ipairs(dane.pamiec[id] or {}) do
        if p[1] >= od then pts[#pts + 1] = p end         -- po restarcie CLU zaczyna się nowa seria
    end
    local info = { n = #pts }
    h.memInfo = info
    if #pts == 0 then return end
    local lo, hi = pts[1][2], pts[1][2]
    for _, p in ipairs(pts) do lo, hi = math.min(lo, p[2]), math.max(hi, p[2]) end
    local last = pts[#pts]
    info.kb, info.min, info.max, info.t = last[2], lo, hi, last[1]
    if #pts >= 3 and last[1] - pts[1][1] >= 1800 then
        local n, sx, sy, sxx, sxy, t0 = #pts, 0, 0, 0, 0, pts[1][1]
        for _, p in ipairs(pts) do
            local x = (p[1] - t0) / 3600
            sx, sy, sxx, sxy = sx + x, sy + p[2], sxx + x * x, sxy + x * p[2]
        end
        local den = n * sxx - sx * sx
        if den > 0 then
            info.trend = (n * sxy - sx * sy) / den                -- KB na godzinę
            local szczyt = dane.szczyt[id]
            if szczyt and info.trend > 0 and szczyt > last[2] then
                info.hours = (szczyt - last[2]) / info.trend
                info.szczyt = szczyt
            end
        end
    end
    local spark, step = {}, math.max(1, math.ceil(#pts / 60))
    for i = 1, #pts, step do spark[#spark + 1] = pts[i][2] end
    info.spark = spark
end

-- przy restarcie CLU: poziom pamięci tuż przed nim to punkt odniesienia dla prognozy
function FN.zamknijSerie(id, boot)
    local seria, m, ile = dane.pamiec[id] or {}, 0, 0
    for i = #seria, 1, -1 do
        if seria[i][1] < boot then
            m, ile = math.max(m, seria[i][2]), ile + 1
            if ile >= 3 then break end
        end
    end
    if ile > 0 then dane.szczyt[id] = m daneZmiana = true end
end

function FN.zapytajClu(id, skrypt, done)
    local clu = rawget(_G, id) or _registry[id]
    if not (clu and clu.executeAsync) then return done(nil, "CLU nie jest zdalne") end
    local koniec, anuluj = false, nil
    asyncOczekuje = asyncOczekuje + 1
    local function raz(result, err)
        if koniec then return end
        koniec = true
        if anuluj then anuluj() end
        asyncOczekuje = math.max(0, asyncOczekuje - 1)
        done(result, err)
    end
    anuluj = FN.zegar(20000, function() raz(nil, "brak odpowiedzi w 20 s") end)
    local ok, e = pcall(function() clu:executeAsync(skrypt, raz) end)    -- bez "return": CLU dodaje je samo
    if not ok then raz(nil, e) end
end

function FN.zmierzPamiec(id, done)
    local h = health[id]
    if h.memOff or h.remote == false then return done() end
    FN.zapytajClu(id, "collectgarbage('count')", function(result, err)
        local kb = tonumber(result)
        local ok, blad = pcall(function()
            if err ~= nil or not kb or kb ~= kb then
                kb = nil
                h.memBledy = (h.memBledy or 0) + 1
                h.memError = tostring(err or ("odpowiedź: " .. tostring(result)))
                if h.memBledy >= 3 then
                    h.memOff = true
                    log:warn("[ANALIZA] " .. id .. ": pomiar pamięci nieobsługiwany (" .. h.memError .. ")")
                end
            else
                h.memBledy, h.memError = 0, nil
                local seria = dane.pamiec[id]
                if not seria then seria = {} dane.pamiec[id] = seria end
                seria[#seria + 1] = { os.time(), math.floor(kb * 10 + 0.5) / 10 }
                while #seria > PAMIEC_MAX do table.remove(seria, 1) end
                daneZmiana = true
                if INFLUX then FN.punkt("analiza_clu_pamiec", { clu = id }, { kb = kb }) end
            end
            FN.infoPamieci(id, h)
        end)
        if not ok then log:warn("[ANALIZA] pamięć CLU: " .. tostring(blad)) end
        done(kb)
    end)
end

-- opcjonalne sprzątanie: pomiar, collectgarbage('collect'), pomiar
function FN.sprzatnij(id, done)
    local h = health[id]
    if h.memOff or h.remote == false then return done() end
    FN.zmierzPamiec(id, function(przed)
        if not przed then return done() end
        FN.zapytajClu(id, "collectgarbage('collect')", function(_, err)
            if err ~= nil then
                log:warn("[ANALIZA] " .. id .. ": sprzątanie pamięci nie wyszło: " .. tostring(err))
                return done()
            end
            FN.zmierzPamiec(id, function(po)
                log:info(string.format("[ANALIZA] %s pamięć: przed %d KB, po %s KB", id, math.floor(przed),
                    po and tostring(math.floor(po)) or "?"))
                local lista = dane.sprzatania
                lista[#lista + 1] = { t = os.time(), clu = id, przed = przed, po = po }
                while #lista > 50 do table.remove(lista, 1) end
                daneZmiana = true
                done()
            end)
        end)
    end)
end

function FN.poKolei(fn)
    local list, i = FN.findClus(), 0
    local function nextOne()
        i = i + 1
        if list[i] then fn(list[i], nextOne) end
    end
    nextOne()
end
setTimeout(bezpiecznie(function() FN.poKolei(FN.zmierzPamiec) end), 20000)
setInterval(bezpiecznie(function() FN.poKolei(FN.zmierzPamiec) end), POMIAR_MS)
if SPRZATANIE_MIN > 0 then
    setInterval(bezpiecznie(function() FN.poKolei(FN.sprzatnij) end), SPRZATANIE_MIN * 60000)
end

-- Licznik clientRegister (0.20.0) ------------------------------------------------------------------
-- Tylko obserwacja RemoteSubscription.activeSubscriptions co 10 s (bez podmiany funkcji i bez zapytań do CLU):
--   nowa sesja ("ip:sessionID") = 1 clientRegister, wzrost expiresAt sesji = odnowienie = 1 clientRegister.
-- rej = liczba clientRegister, obj = suma obiektów w nich. Cykl = od restartu CLU do następnego restartu.
-- REJ-POCZATEK
local REJ_CYKLE = 20                    -- tyle ostatnich cykli na CLU
local REJ_MINUT = 62                    -- próbki co minutę: tempo z 60 min i podział przy spóźnionym wykryciu restartu
local rejDostepne = nil                 -- nil: jeszcze nie sprawdzono; false: brak RemoteSubscription
local rejProbki = {}                    -- id CLU -> { t, s = { "ip:sid" -> { expiresAt, liczba obiektów } } } (tylko w pamięci)

function FN.rejMediana(t)
    local a = {}
    for i, v in ipairs(t) do a[i] = v end
    table.sort(a)
    local n = #a
    if n == 0 then return nil end
    if n % 2 == 1 then return a[(n + 1) / 2] end
    return (a[n / 2] + a[n / 2 + 1]) / 2
end

function FN.rejNowyCykl(id, boot, pelny, t)
    local c = { boot = boot, rej = 0, obj = 0, luki = 0, pelny = pelny, batch = {}, min = {}, sesje = 0, t0 = t }
    rejestr[id] = c
    return c
end

-- Podsumowanie do karty CLU (w /api/live jako health[id].rejInfo)
function FN.rejOpis(id, c, now)
    local hist = rejHist[id] or {}
    local rejs, objs = {}, {}
    for _, r in ipairs(hist) do
        if r.pelny and (r.rej or 0) > 0 then rejs[#rejs + 1] = r.rej objs[#objs + 1] = r.obj or 0 end
    end
    local o = { on = rejDostepne, rej = c.rej, obj = c.obj, sesje = c.sesje, batch = c.batch, od = c.boot,
        pelny = c.pelny, luki = c.luki, n = #rejs }
    local m = c.min
    local tempo, tempoObj
    if #m >= 2 then
        local ref = m[1]
        for i = #m, 1, -1 do
            if m[i][1] <= now - 3600 then ref = m[i] break end
        end
        local dt = now - ref[1]
        if dt >= 300 then
            tempo, tempoObj = (c.rej - ref[2]) / dt * 3600, (c.obj - ref[3]) / dt * 3600
            o.tempo, o.tempoObj = tempo, tempoObj
        end
    end
    if #rejs >= 1 then
        local limit, limitObj = FN.rejMediana(rejs), FN.rejMediana(objs)
        o.limit, o.limitObj = limit, limitObj
        if limit and limit > 0 then
            o.uzyto = c.rej / limit * 100
            if tempo and tempo > 0 and c.rej < limit then
                o.zaH = (limit - c.rej) / tempo
                o.zaT = now + math.floor(o.zaH * 3600)
            end
            if c.rej > 1.5 * limit then o.przekroczony = true end
        end
        if limitObj and limitObj > 0 and tempoObj and tempoObj > 0 and c.obj < limitObj then
            o.zaHObj = (limitObj - c.obj) / tempoObj
        end
    end
    local ost = {}
    for i = math.max(1, #hist - 9), #hist do ost[#ost + 1] = hist[i] end
    o.cykle = ost
    return o
end

local rejZamknij                        -- zamyka cykl i otwiera nowy (niżej)

function FN.rejProbka()
    local RS = rawget(_G, "RemoteSubscription")
    if type(RS) ~= "table" or type(RS.activeSubscriptions) ~= "table" then
        rejDostepne = false
        return
    end
    rejDostepne = true
    local cfg = type(RS.config) == "table" and RS.config or {}
    local ttl = tonumber(cfg.ttl) or 60
    local bs
    if type(RS.batchSize) == "function" then
        local ok, v = pcall(RS.batchSize)
        if ok then bs = tonumber(v) end
    end
    bs = bs or tonumber(cfg.batchSize)
    local now = os.time()
    local teraz = {}                    -- id CLU -> "ip:sid" -> { expiresAt, obiekty }
    for key, sub in pairs(RS.activeSubscriptions) do
        if type(key) == "string" and type(sub) == "table" and type(sub.cluSerial) == "string" then
            local t = teraz[sub.cluSerial]
            if not t then t = {} teraz[sub.cluSerial] = t end
            t[key] = { tonumber(sub.expiresAt) or 0, type(sub.objects) == "table" and #sub.objects or 0 }
        end
    end
    for id, h in pairs(health) do
        if h.remote and h.boot then
            local c = rejestr[id]
            if c and c.boot and h.boot - c.boot > 120 then             -- restart, którego nie złapał probe (np. vCLU nie działał)
                rejZamknij(id, h.boot)
                c = rejestr[id]
                c.pelny = false
            end
            if not c then
                c = FN.rejNowyCykl(id, h.boot, false, now)                     -- liczenie zaczęło się w trakcie cyklu: niepełny
            end
            local tc = teraz[id] or {}
            local pr = rejProbki[id]
            if pr and now - pr.t <= 2 * ttl then
                for key, x in pairs(tc) do
                    local p = pr.s[key]
                    if p == nil or x[1] > p[1] then c.rej, c.obj = c.rej + 1, c.obj + x[2] end
                end
            else
                -- pierwsza próbka po starcie modułu albo luka dłuższa niż 2 ttl: tylko stan wyjściowy, cykl niepełny
                local od = pr and pr.t or c.ost
                if od then
                    c.luki = c.luki + math.max(0, now - od)
                    c.pelny = false
                end
            end
            rejProbki[id] = { t = now, s = tc }
            if bs then
                local jest = false
                for _, v in ipairs(c.batch) do if v == bs then jest = true end end
                if not jest and #c.batch < 6 then c.batch[#c.batch + 1] = bs end
            end
            local n = 0
            for _ in pairs(tc) do n = n + 1 end
            c.sesje, c.ost = n, now
            local m = c.min
            if #m == 0 or now - m[#m][1] >= 60 then
                m[#m + 1] = { now, c.rej, c.obj }
                while #m > REJ_MINUT do table.remove(m, 1) end
            end
            h.rejInfo = FN.rejOpis(id, c, now)
        end
    end
end

-- Restart CLU (boot = czas nowego startu): zamyka cykl, otwiera nowy.
-- Rejestracje po starcie CLU, policzone jeszcze do starego cyklu (restart wykryty z opóźnieniem), przechodzą do nowego.
rejZamknij = function(id, boot)
    local c = rejestr[id]
    local now = os.time()
    local przejdzie_rej, przejdzie_obj, podzial = 0, 0, true
    if c and c.boot then
        local r0, o0, znaleziono = 0, 0, false
        for i = #c.min, 1, -1 do
            if c.min[i][1] <= boot then r0, o0, znaleziono = c.min[i][2], c.min[i][3], true break end
        end
        if not znaleziono and c.t0 and c.t0 >= boot - 60 then znaleziono = true end
        if znaleziono then
            przejdzie_rej, przejdzie_obj = math.max(0, c.rej - r0), math.max(0, c.obj - o0)
        else
            podzial = false                 -- nie wiadomo, ile z tego było przed restartem
        end
        local hist = rejHist[id]
        if not hist then hist = {} rejHist[id] = hist end
        hist[#hist + 1] = { od = c.boot, ["do"] = boot, rej = c.rej - przejdzie_rej, obj = c.obj - przejdzie_obj,
            godzin = math.floor((boot - c.boot) / 360 + 0.5) / 10, pelny = (c.pelny and podzial) or false, batch = c.batch }
        while #hist > REJ_CYKLE do table.remove(hist, 1) end
    end
    local n = FN.rejNowyCykl(id, boot, podzial and c ~= nil and c.boot ~= nil, now)
    n.rej, n.obj = przejdzie_rej, przejdzie_obj
    local pr = rejProbki[id]
    n.ost = pr and pr.t or now
end

function FN.rejNowyBoot(id, boot)
    pcall(FN.rejProbka)                    -- najpierw bieżące liczniki, potem podział cyklu
    rejZamknij(id, boot)
end
-- REJ-KONIEC
setInterval(bezpiecznie(FN.rejProbka, "rejestracje"), 10000)

function FN.probe(id, done)
    local h = health[id]
    local clu = rawget(_G, id) or _registry[id]
    if not clu then h.error = "brak obiektu CLU w rejestrze" return done() end
    local t0 = __go_time_ms()
    local finished = false
    local anuluj
    asyncOczekuje = asyncOczekuje + 1
    local function finish(result, err)
        if finished then return end
        finished = true
        if anuluj then anuluj() end
        asyncOczekuje = math.max(0, asyncOczekuje - 1)
        local tKoniec = __go_time_ms()
        local ms = math.floor(tKoniec - t0)
        local up = tonumber(result)
        if ms > 150 then
            -- czy w tym czasie pętla vCLU była zajęta (zwłoka po stronie vCLU), czy odpowiedź przyszła wolno z CLU / sieci
            local maxd = 0
            for i = #petla.blokady, 1, -1 do
                local b = petla.blokady[i]
                if b.at < t0 then break end
                if b.at - b.d <= tKoniec and b.d > maxd then maxd = b.d end
            end
            local spoznienie = tKoniec - petla.oczek
            if maxd == 0 and spoznienie >= 100 then maxd = spoznienie end
            local wolne = dane.wolne
            wolne[#wolne + 1] = { t = os.time(), clu = id, ms = ms, blok = math.floor(maxd) }
            while #wolne > 200 do table.remove(wolne, 1) end
            daneZmiana = true
        end
        h.checked = os.time()
        local hours = latency[id] or {}
        latency[id] = hours
        local bucket = "h" .. math.floor(os.time() / 3600)
        local slot = hours[bucket] or { s = 0, n = 0, f = 0 }
        hours[bucket] = slot
        if err == nil and up then slot.s, slot.n = slot.s + ms, slot.n + 1 else slot.f = slot.f + 1 end
        if err == nil and up then
            local boot = os.time() - up
            local before = h.boot or tonumber(boots[id])
            if h.remote and before and boot - before > 120 then
                h.restarts = h.restarts + 1
                h.lastRestart = boot
                h.restartTimes = h.restartTimes or {}
                table.insert(h.restartTimes, os.date("%d.%m %H:%M:%S", boot))
                if #h.restartTimes > 10 then table.remove(h.restartTimes, 1) end
                local rap = raportDnia()
                rap.restarts = rap.restarts + 1
                FN.zrzut("restart CLU", h, boot - 300, boot + 30)
                FN.zamknijSerie(id, boot)
                pcall(FN.rejNowyBoot, id, boot)
                notify("Restart CLU", id .. " wystartowało o " .. os.date("%H:%M:%S", boot))
            end
            if h.streak >= 3 then notify("CLU wróciło", id .. " znowu odpowiada") end
            boots[id] = boot
            h.boot, h.uptime, h.ms, h.error = boot, up, ms, nil
            h.ok, h.streak = h.ok + 1, 0
        else
            h.fail, h.streak = h.fail + 1, h.streak + 1
            h.error = tostring(err or ("odpowiedź: " .. tostring(result)))
            local rap = raportDnia()
            rap.fails = rap.fails + 1
            if h.remote and h.streak == 3 then
                FN.zrzut("CLU nie odpowiada", h, os.time() - 300 - 3 * math.floor(CO_ILE_MS / 1000), os.time())
            end
            if h.remote and h.streak == 3 then notify("CLU nie odpowiada", id .. ": 3 pytania bez odpowiedzi") end
        end
        if INFLUX then
            local good = err == nil and up ~= nil
            FN.punkt("analiza_clu", { clu = id },
                { ms = good and ms or 0, failed = good and 0 or 1, uptime = good and up or 0 })
        end
        if watch[id] then
            local prev = h.lat[#h.lat]
            observe({ path = id, old = prev and (prev < 0 and "błąd" or prev) or "-",
                value = (err == nil and up) and ms or "błąd", origin = "analiza", actor = "pomiar" })
        end
        h.lat[#h.lat + 1] = (err == nil and up) and ms or -1
        if #h.lat > 120 then table.remove(h.lat, 1) end
        done()
    end
    h.remote = clu.executeAsync ~= nil
    if h.remote then
        anuluj = FN.zegar(30000, function() finish(nil, "brak odpowiedzi w 30 s") end)
        local ok, e = pcall(function() clu:executeAsync(id .. ":get(0)", finish) end)
        if not ok then finish(nil, e) end
    else
        local ok, v = pcall(function() return clu:get(0) end)
        if ok then finish(v) else finish(nil, v) end
    end
end

local rundaTrwa, rundaStart = false, 0
function FN.round()
    if wstrzymany then return end
    if rundaTrwa and os.time() - rundaStart < 120 then return end      -- poprzednia runda jeszcze trwa
    rundaTrwa, rundaStart = true, os.time()
    local list, i = FN.findClus(), 0
    local function nextOne()
        i = i + 1
        if list[i] then FN.probe(list[i], nextOne) else rundaTrwa = false end
    end
    nextOne()
end
setTimeout(FN.round, 5000)
setInterval(FN.round, CO_ILE_MS)

-- Alerty: co minutę z tego, co moduł już wie (bez dodatkowych odczytów z CLU) ---------------------
local problemy, minione, wyciszone = {}, {}, {}
local influxError                       -- ostatni błąd wysyłki do InfluxDB (false: działa)
local LEVEL = { error = 1, warn = 2, info = 3 }

if filtry and type(filtry.muted) == "table" then
    for _, key in ipairs(filtry.muted) do wyciszone[key] = true end
end

-- Szczegóły alertu ----------------------------------------------------------------------------
local function nazwaObiektu(path)
    local obj = _registry[path]
    local name = type(obj) == "table" and rawget(obj, "_name")
    return type(name) == "string" and name ~= "" and name or path
end

-- zebrane zdarzenia od najnowszego (z widoku głównego i zakładek)
function FN.zdarzenia()
    local all = {}
    for i = 0, HISTORIA - 1 do
        local e = events[(head - 1 + i) % HISTORIA + 1]
        if e then all[#all + 1] = e end
    end
    for _, list in pairs(moved) do
        for _, e in ipairs(list) do all[#all + 1] = e end
    end
    table.sort(all, function(x, y) return x.seq > y.seq end)
    return all
end

-- co się działo w 5 minutach przed pojawieniem się alertu
local function tlo(all)
    local od, ile, per = os.time() - 300, 0, {}
    for _, e in ipairs(all) do
        if e.t >= od then
            ile = ile + 1
            per[e.path] = (per[e.path] or 0) + 1
        end
    end
    local top = {}
    for path, n in pairs(per) do top[#top + 1] = { path = path, n = n } end
    table.sort(top, function(x, y) return x.n > y.n end)
    local out = { "Zdarzeń w 5 minut przed alertem: " .. ile }
    for i = 1, math.min(3, #top) do out[#out + 1] = "· " .. nazwaObiektu(top[i].path) .. ": " .. top[i].n end
    return out
end

function FN.faktyClu(h)
    local ostatnie, dobre, wszystkie = {}, {}, {}
    for i, ms in ipairs(h.lat) do
        if i > #h.lat - 10 then
            ostatnie[#ostatnie + 1] = ms < 0 and "błąd" or tostring(ms)
            if ms >= 0 then dobre[#dobre + 1] = ms end
        end
        if ms >= 0 then wszystkie[#wszystkie + 1] = ms end
    end
    local out = { "Ostatnie odpowiedzi (ms, od najstarszej): " .. table.concat(ostatnie, ", ") }
    if #dobre > 0 then
        table.sort(dobre)
        out[#out + 1] = "Z tych: najszybsza " .. dobre[1] .. " ms, najwolniejsza " .. dobre[#dobre] .. " ms"
    end
    if #wszystkie > 0 then
        table.sort(wszystkie)
        out[#out + 1] = "Typowo (mediana z " .. #wszystkie .. " pytań): " .. wszystkie[math.ceil(#wszystkie / 2)] .. " ms"
    end
    if h.uptime then out[#out + 1] = "CLU pracuje od " .. string.format("%.1f", h.uptime / 3600) .. " h" end
    if h.restartTimes then out[#out + 1] = "Restarty o: " .. table.concat(h.restartTimes, ", ") end
    if h.error then out[#out + 1] = "Ostatni błąd: " .. tostring(h.error) end
    return out
end

function FN.faktyObiektu(path, all)
    local out, ile = {}, 0
    local st = stats[path]
    if st then
        local h, n = math.floor(os.time() / 3600), 0
        for k, v in pairs(st.hours) do local w = wiekKubelka(h, k) if w and w < 24 then n = n + v end end
        out[#out + 1] = "Zmian w 24 h: " .. n
    end
    out[#out + 1] = "Ostatnie zmiany:"
    for _, e in ipairs(all) do
        if e.path == path then
            ile = ile + 1
            out[#out + 1] = "· " .. os.date("%H:%M:%S", e.t) .. "  " .. tostring(e.old) .. " → " .. tostring(e.value)
                .. "  (" .. e.origin .. " / " .. e.actor .. ")"
            if ile >= 8 then break end
        end
    end
    if ile == 0 then out[#out] = "Brak zmian tego obiektu w buforze zdarzeń" end
    return out
end

function FN.szczegoly(a, all)
    local out = {}
    local kind, rest = a.key:match("^([^:]+):?(.*)$")
    if kind:sub(1, 4) == "clu-" and health[rest] then
        out = FN.faktyClu(health[rest])
    elseif kind == "seria" or kind == "czeste" then
        out = FN.faktyObiektu(rest, all)
    elseif kind == "alarm" or kind == "martwy" then
        out = FN.faktyObiektu(a.path, all)
    elseif kind == "volt" and voltRange[rest] then
        out = { "Od startu: najniższe " .. voltRange[rest][1] .. " V, najwyższe " .. voltRange[rest][2] .. " V" }
    end
    if a.since - started < 600 then
        out[#out + 1] = "Alert pojawił się w pierwszych 10 minutach po starcie analizy: może być przejściowy"
    end
    for _, line in ipairs(a.tlo or {}) do out[#out + 1] = line end
    return out
end

-- „Bardzo częste przełączanie”: liczone co 5 minut w kawałkach, wykryj() tylko czyta wynik
local czesteWynik, czesteBusy = {}, false
function FN.odswiezCzeste()
    if czesteBusy then return end
    czesteBusy = true
    local lista = {}
    for path in pairs(stats) do
        local k = rodzaj(path)
        if k == "DOU" or k == "DIN" then lista[#lista + 1] = path end
    end
    local wynik, h = {}, math.floor(os.time() / 3600)
    FN.kawalkami(lista, function(path)
        local st = stats[path]
        if st then
            local n = 0
            for k, ile in pairs(st.hours) do local w = wiekKubelka(h, k) if w and w < 24 then n = n + ile end end
            if n > 200 then wynik[path] = n end
        end
    end, function(ok)
        if ok then czesteWynik = wynik end
        czesteBusy = false
    end)
end
setTimeout(bezpiecznie(FN.odswiezCzeste, "czeste"), 45000)
setInterval(bezpiecznie(FN.odswiezCzeste, "czeste"), 300000)

function FN.wykryj()
    local teraz, found = os.time(), {}
    local function add(key, level, title, text, path)
        found[key] = { key = key, level = level, title = title, text = text, path = path }
    end

    for id, h in pairs(health) do
        if h.streak >= 3 then
            add("clu-cisza:" .. id, "error", id .. " nie odpowiada", tostring(h.error or "brak odpowiedzi"))
        end
        local ile, zle, czasy, dlugie = #h.lat, 0, {}, 0
        for i, ms in ipairs(h.lat) do
            if ms < 0 then zle = zle + 1
            elseif i > ile - 10 then
                czasy[#czasy + 1] = ms
                if ms > 1000 then dlugie = dlugie + 1 end
            end
        end
        if zle > 0 and h.streak < 3 then
            add("clu-bledy:" .. id, zle >= 5 and "warn" or "info", id .. ": nieudane pytania", zle .. " z ostatnich " .. ile)
        end
        -- mediana, żeby pojedyncze długie odpowiedzi nie wyglądały jak wolne CLU
        table.sort(czasy)
        local med = #czasy >= 5 and czasy[math.ceil(#czasy / 2)] or 0
        if med > 300 then
            add("clu-wolne:" .. id, med > 1000 and "warn" or "info", id .. " odpowiada wolno",
                "typowo " .. med .. " ms (mediana z " .. #czasy .. " ostatnich)")
        elseif dlugie >= 3 then
            add("clu-wolne:" .. id, "info", id .. " miewa długie odpowiedzi",
                dlugie .. " z " .. #czasy .. " ostatnich powyżej 1 s")
        end
        if h.restarts > 0 then
            add("clu-restart:" .. id, "warn", id .. " restartował się", h.restarts .. " raz(y) od startu analizy")
        end
    end

    -- zasilanie modułów Grentona to 24 V
    for path, v in pairs(volt) do
        if v < 21.6 or v > 26.4 then
            add("volt:" .. path, "error", "Złe napięcie zasilania", v .. " V (oczekiwane ok. 24 V)", path)
        elseif v < 22.8 or v > 25.2 then
            add("volt:" .. path, "info", "Napięcie zasilania odbiega", v .. " V (oczekiwane ok. 24 V)", path)
        end
    end

    local seria = {}
    for _, a in ipairs(alerts) do
        if teraz - a.t < 86400 then seria[a.path] = a end
    end
    for path, a in pairs(seria) do
        add("seria:" .. path, "warn", "Seria przełączeń", a.text .. " (" .. os.date("%H:%M", a.t) .. ")", path)
    end

    for path, n in pairs(czesteWynik) do
        add("czeste:" .. path, "info", "Bardzo częste przełączanie", n .. " zmian w 24 h", path)
    end

    if influxError then add("influx", "warn", "InfluxDB nie przyjmuje danych", tostring(influxError)) end
    if bladZapisu then add("paczki-blad", "warn", "Błąd zapisu paczek logów", bladZapisu) end
    if pelne then add("paczki-pelne", "warn", "Paczki logów doszły do limitu", "nowe zdarzenia nie są archiwizowane") end

    for _, a in ipairs(alarmy) do
        local obj = _registry[a.path]
        if type(obj) == "table" then
            local ok, v = pcall(StateChange.read, obj)
            if ok then sprawdzAlarm(a, scalar(v)) end
        end
        local od = alarmOd[a.id]
        if od and teraz - od >= a.minutes * 60 then
            local opis = a.op == "on" and "włączone" or a.op == "off" and "wyłączone"
                or (a.op == "below" and "poniżej " or "powyżej ") .. a.value
            local text = nazwaObiektu(a.path) .. ": " .. opis .. " od " .. math.floor((teraz - od) / 60) .. " min"
            add("alarm:" .. a.id, "warn", "Własny alarm", text, a.path)
            if a.notify and not alarmZgl[a.id] and not wyciszone["alarm:" .. a.id] then
                alarmZgl[a.id] = true
                notify("Alarm", text)
            end
        end
    end

    -- czujnik, który zwykle zmienia się często, od dawna milczy (liczone tylko czas działania analizy)
    for path, c in pairs(dane.czujniki) do
        local r = ruleFor(path)
        if c.n >= 20 and c.gaps >= 10 and type(_registry[path]) == "table" and not (r and r.mode == "ignore") then
            local srednio = c.sum / c.gaps
            local cisza = teraz - math.max(c.last, started)
            if srednio < 21600 and cisza > math.max(21600, 10 * srednio) then
                add("martwy:" .. path, "info", "Czujnik milczy",
                    "brak zmian od " .. string.format("%.1f", (teraz - c.last) / 3600) .. " h, zwykle co "
                    .. math.max(1, math.floor(srednio / 60)) .. " min", path)
            end
        end
    end

    local all                           -- lista zdarzeń (z sortowaniem) tylko wtedy, gdy naprawdę potrzebna
    local function wszystkie() all = all or FN.zdarzenia() return all end
    local teraz_tlo
    for key, a in pairs(found) do
        local prev = problemy[key]
        a.since = prev and prev.since or teraz
        if prev then
            a.tlo = prev.tlo
        else
            teraz_tlo = teraz_tlo or tlo(wszystkie())
            a.tlo = teraz_tlo
            local rap = raportDnia()
            rap.alerts[a.title] = (rap.alerts[a.title] or 0) + 1
        end
        if prev and prev.details and prev.detAt and teraz - prev.detAt < 300 then
            a.details, a.detAt = prev.details, prev.detAt       -- szczegóły odświeżane co 5 minut
        else
            a.details, a.detAt = FN.szczegoly(a, wszystkie()), teraz
        end
    end
    for key, a in pairs(problemy) do
        if not found[key] then
            a.till = teraz
            minione[#minione + 1] = a
            if #minione > 100 then table.remove(minione, 1) end
        end
    end
    problemy = found
end

-- Aktywne, niewyciszone: błędy na górze
function FN.alertList()
    local active, muted = {}, {}
    for key, a in pairs(problemy) do
        local out = wyciszone[key] and muted or active
        out[#out + 1] = a
    end
    table.sort(active, function(x, y)
        if x.level ~= y.level then return LEVEL[x.level] < LEVEL[y.level] end
        return x.since > y.since
    end)
    return active, muted
end

local ostatniaKontrola = 0
function FN.sprawdz()
    if wstrzymany then return end
    ostatniaKontrola = os.time()
    local ok, err = pcall(FN.wykryj)
    if not ok then log:warn("[Analiza] alerty: " .. tostring(err)) end
end
setTimeout(FN.sprawdz, 30000)
setInterval(bezpiecznie(FN.sprawdz, "alerty"), 60000)

-- InfluxDB: wysyłka co minutę własnym klientem HTTP -----------------------------------------
local influxClient, influxBusy

function FN.influxFlush()
    for path, n in pairs(zmiany) do
        local obj = _registry[path]
        local name = type(obj) == "table" and rawget(obj, "_name")
        if type(name) ~= "string" or name == "" then name = path end
        FN.punkt("analiza_activity", { path = path, name = name }, { changes = n })
    end
    zmiany = {}
    if influxBusy or #linie == 0 then return end
    local own = Plugin.getPlugin("@vonxavier/analiza")
    local cfg = own and own:influxConfig()
    if not cfg then return end
    if not influxClient then influxClient = HTTP:new("analiza_influx"):setTimeout(10000) end

    local paczka, reszta = {}, {}
    for i, l in ipairs(linie) do
        if i <= 1000 then paczka[#paczka + 1] = l else reszta[#reszta + 1] = l end
    end
    linie = reszta
    influxBusy = true
    influxClient:asyncRequest("POST", cfg.url, table.concat(paczka, "\n"),
        { Authorization = "Token " .. cfg.token, ["Content-Type"] = "text/plain; charset=utf-8" },
        function(res, err)
            influxBusy = false
            if res and res.ok then
                if influxError ~= false then log:info("[Analiza] InfluxDB: wysyłka działa") end
                influxError = false
                return
            end
            local status = res and res.status or 0
            local opis = status > 0 and ("HTTP " .. status) or tostring(err)
            if influxError ~= opis then log:warn("[Analiza] InfluxDB: " .. opis) end
            influxError = opis
            -- błędnych danych (400) nie ponawiamy, resztę próbujemy w następnej minucie
            if status ~= 400 then
                for _, l in ipairs(linie) do paczka[#paczka + 1] = l end
                while #paczka > LINIE_MAX do table.remove(paczka, 1) end
                linie = paczka
            end
        end)
end

if INFLUX then
    local function run()
        if wstrzymany then return end
        local ok, err = pcall(FN.influxFlush)
        if not ok then
            influxBusy = false
            log:warn("[Analiza] InfluxDB: " .. tostring(err))
        end
    end
    setTimeout(run, 20000)
    setInterval(run, 60000)
end

-- Rozmiary tablic modułu (co 10 min do logu i do /api/live): widać, która struktura rośnie ---------------
zmierzRozmiary = function()
    if rozmiaryBusy then return end
    rozmiaryBusy = true
    local w = {}
    local function ile(t) local n = 0 if type(t) == "table" then for _ in pairs(t) do n = n + 1 end end return n end
    local function ile2(t)
        local n = 0
        if type(t) == "table" then for _, v in pairs(t) do n = n + (type(v) == "table" and ile(v) or 1) end end
        return n
    end
    w.events, w.moved, w.stats, w.zakresy = ile(events), ile2(moved), ile(stats), ile(zakresy)
    w.alerts, w.problemy, w.minione, w.wyciszone = ile(alerts), ile(problemy), ile(minione), ile(wyciszone)
    w.notified, w.ruleCache, w.rodzaj = ile(notified), ile(ruleCache), ile(rodzajCache)
    w.influxZmiany, w.influxLinie, w.czekaja = ile(zmiany), #linie, #czekaja
    w.latency, w.hourly, w.watch = ile2(latency), ile(hourly), ile(watch)
    local wl = 0
    for _, x in pairs(watch) do wl = wl + ile(x.log) end
    w.watchLog = wl
    local rg = 0
    for i = 1, RING_MAX do if ring[i] then rg = rg + 1 end end
    w.ring = rg
    local sk = 0
    for _, d in ipairs(skrzynka) do sk = sk + ile(d.events) end
    w.skrzynka, w.skrzynkaZdarzen = #skrzynka, sk
    w.raport, w.praca, w.czujniki, w.pamiec = ile2(dane.raport), ile2(dane.praca), ile(dane.czujniki), ile2(dane.pamiec)
    w.wolne, w.spis, w.volt, w.voltRange = #dane.wolne, ile(spisObiektow or {}), ile(volt), ile(voltRange)
    local hl, rt = 0, 0
    for _, h in pairs(health) do hl, rt = hl + ile(h.lat), rt + ile(h.restartTimes) end
    w.healthLat, w.restartTimes = hl, rt
    w.wlaczone, w.alarmOd, w.oczekujace = ile(wlaczone), ile(alarmOd), asyncOczekuje
    local rc, rm = 0, 0
    for _, hh in pairs(rejHist) do rc = rc + ile(hh) end
    for _, cc in pairs(rejestr) do rm = rm + ile(cc.min) end
    w.rejCykle, w.rejProbki = rc, rm

    -- kubełki godzinowe liczone w kawałkach; przy okazji usuwamy te starsze niż 24 h (nie są czyszczone przy zdarzeniach)
    local h24, kubelki, zk = math.floor(os.time() / 3600), 0, 0
    local lista = {}
    for path in pairs(stats) do lista[#lista + 1] = path end
    local function koniecWszystkiego(ok)
        if ok then
            w.statsKubelki, w.zakresyKubelki = kubelki, zk
            local prev, names, out = rozmiary, {}, {}
            for k in pairs(w) do names[#names + 1] = k end
            table.sort(names)
            for _, k in ipairs(names) do
                local d = prev[k] and (w[k] - prev[k]) or 0
                out[#out + 1] = k .. "=" .. w[k] .. (d ~= 0 and string.format("(%+d)", d) or "")
            end
            w.t = os.time()
            rozmiary = w
            log:info("[Analiza] tablice: " .. table.concat(out, " "))
        end
        rozmiaryBusy = false
    end
    FN.kawalkami(lista, function(path)
        local s = stats[path]
        if s then
            for k in pairs(s.hours) do
                local w = wiekKubelka(h24, k)
                if not w or w >= 24 then s.hours[k] = nil else kubelki = kubelki + 1 end
            end
        end
    end, function(ok)
        if not ok then rozmiaryBusy = false return end
        local lz = {}
        for path in pairs(zakresy) do lz[#lz + 1] = path end
        FN.kawalkami(lz, function(path)
            local r = zakresy[path]
            if r then
                for k in pairs(r) do
                    local w = wiekKubelka(h24, k)
                    if not w or w >= 24 then r[k] = nil else zk = zk + 1 end
                end
            end
        end, koniecWszystkiego)
    end)
end

-- HTTP ------------------------------------------------------------------------
local function headers(kind)
    return { ["Content-Type"] = kind, ["Cache-Control"] = "no-store", ["X-Content-Type-Options"] = "nosniff",
             ["X-Frame-Options"] = "DENY" }
end

local function json(data) return { status = 200, body = JSON:encode(data), headers = headers("application/json") } end

local function route(path, handler, method)
    HTTPServer:on(path, method or "GET", function(req)
        local p = Plugin.getPlugin("@vonxavier/analiza")
        local auth = req.headers and req.headers["Authorization"] or ""
        if not p or p:check(auth) ~= true then
            local h = headers("text/plain; charset=utf-8")
            h["WWW-Authenticate"] = 'Basic realm="Analiza Grenton", charset="UTF-8"'
            return { status = 401, body = "Wymagane logowanie", headers = h }
        end
        return handler(req)
    end)
end

-- Serwer HTTP modułów jest jeden. Uruchamiamy go sami; inny moduł nie jest potrzebny.
local wystartowal, powod = HTTPServer:start(PORT)

route("/analiza", function()
    local h = headers("text/html; charset=utf-8")
    h["Content-Security-Policy"] = "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'"
    return { status = 200, body = PAGE, headers = h }
end)

local LIVE_MAX = 500                    -- najwyżej tyle zdarzeń w jednej odpowiedzi; since=0 daje tylko ostatnie LIVE_MAX
route("/analiza/api/live", function(req)
    local since = math.max(0, tonumber(req.query and req.query.since) or 0)
    local list, skrocone = {}, false
    for i = HISTORIA - 1, 0, -1 do      -- od najnowszego; bufor jest uporządkowany po numerze zdarzenia
        local e = events[(head - 1 + i) % HISTORIA + 1]
        if e then
            if e.seq <= since then break end
            if #list >= LIVE_MAX then skrocone = true break end
            list[#list + 1] = e
        end
    end
    for _, t in pairs(moved) do
        for i = #t, 1, -1 do
            local e = t[i]
            if e.seq <= since then break end
            list[#list + 1] = e
        end
    end
    table.sort(list, function(x, y) return x.seq < y.seq end)
    if #list > LIVE_MAX then
        local cut = {}
        for i = #list - LIVE_MAX + 1, #list do cut[#cut + 1] = list[i] end
        list, skrocone = cut, true
    end
    local clus = {}
    for _, id in ipairs(FN.findClus()) do clus[#clus + 1] = health[id] end
    local pilne = 0
    for _, a in ipairs((FN.alertList())) do if a.level ~= "info" then pilne = pilne + 1 end end
    local wolne, w = {}, dane.wolne
    for i = math.max(1, #w - 29), #w do wolne[#wolne + 1] = w[i] end
    return json({ paused = wstrzymany, problems = pilne, seq = seq, events = list, truncated = skrocone or nil, clus = clus, alerts = alerts,
        wolne = wolne, tablice = rozmiary,
        petla = { tik = math.floor(petla.tik), ostatnia = petla.ostatnia, timer = petla.wolnyTimer },
        now = os.time(), started = started })
end)

route("/analiza/api/history", function()
    return json({ now = os.time(), hourly = hourly, latency = latency, saved = pamiec ~= nil })
end)

route("/analiza/api/objects", function() return json({ objects = objects() }) end)

function FN.rulesView()
    return json({ rules = rules, skipped = skipped, saved = filtry ~= nil })
end

route("/analiza/api/rules", FN.rulesView)

-- Zapis reguł. Własny nagłówek blokuje wysłanie formularza z obcej strony (przeglądarka dokleja hasło sama).
route("/analiza/api/rules-save", function(req)
    local function bad(text)
        return { status = 400, body = JSON:encode({ error = text }), headers = headers("application/json") }
    end
    if not (req.headers and (req.headers["X-Analiza"] or req.headers["x-analiza"]) == "1") then return bad("brak nagłówka") end
    if type(req.body) ~= "string" or #req.body > 32768 then return bad("za duże żądanie") end
    local ok, data = pcall(function() return JSON:decode(req.body) end)
    if not ok or type(data) ~= "table" then return bad("błędny JSON") end
    local list, why = FN.cleanRules(data.rules)
    if not list then return bad(why) end
    FN.setRules(list)
    if filtry then
        local saved, err = pcall(function() filtry.rules = list end)
        if not saved then log:warn("[Analiza] zapis filtrów: " .. tostring(err)) end
    end
    return FN.rulesView()
end, "POST")

route("/analiza/api/alerts", function()
    if os.time() - ostatniaKontrola >= 15 then FN.sprawdz() end
    local active, muted = FN.alertList()
    return json({ active = active, muted = muted, past = minione })
end)

route("/analiza/api/pause", function(req)
    local function bad() return { status = 400, body = "{}", headers = headers("application/json") } end
    if not (req.headers and (req.headers["X-Analiza"] or req.headers["x-analiza"]) == "1") then return bad() end
    local ok, d = pcall(function() return JSON:decode(req.body) end)
    if not ok or type(d) ~= "table" then return bad() end
    local on = d.on == true
    if on ~= wstrzymany then
        if on then pcall(FN.save) end                  -- zapis stanu przed zatrzymaniem
        wstrzymany = on
        petla.oczek = __go_time_ms() + TIK_MS
        log:info("[Analiza] " .. (on and "pauza: moduł wstrzymany" or "wznowiono"))
    end
    return json({ ok = true, paused = wstrzymany })
end, "POST")

route("/analiza/api/mute", function(req)
    local function bad() return { status = 400, body = "{}", headers = headers("application/json") } end
    if not (req.headers and (req.headers["X-Analiza"] or req.headers["x-analiza"]) == "1") then return bad() end
    local ok, d = pcall(function() return JSON:decode(req.body) end)
    if not ok or type(d) ~= "table" or type(d.key) ~= "string" or #d.key > 200 then return bad() end
    wyciszone[d.key] = d.mute == true or nil
    local keys = {}
    for key in pairs(wyciszone) do if #keys < 500 then keys[#keys + 1] = key end end
    if filtry then pcall(function() filtry.muted = keys end) end
    return json({ ok = true })
end, "POST")

route("/analiza/api/watch", function()
    local list = {}
    for path, w in pairs(watch) do
        list[#list + 1] = { path = path, since = w.since, n = w.n, min = w.min, max = w.max,
            avg = w.count and w.sum / w.count or nil, minGap = w.minGap, maxGap = w.maxGap,
            avgGap = w.gaps and w.gaps / (w.n - 1) or nil, quick = w.quick, who = w.who, hours = w.hours,
            dur = w.dur, log = w.log, clu = health[path] ~= nil or nil,
            restarts = health[path] and health[path].restarts or nil }
    end
    table.sort(list, function(x, y) return x.path < y.path end)
    return json({ list = list, max = WATCH_MAX, saved = filtry ~= nil, files = paczki ~= nil, now = os.time() })
end)

route("/analiza/api/watch-set", function(req)
    local function bad(text)
        return { status = 400, body = JSON:encode({ error = text }), headers = headers("application/json") }
    end
    if not (req.headers and (req.headers["X-Analiza"] or req.headers["x-analiza"]) == "1") then return bad("brak nagłówka") end
    local ok, d = pcall(function() return JSON:decode(req.body) end)
    if not ok or type(d) ~= "table" or type(d.path) ~= "string" or #d.path > 200 then return bad("błędne żądanie") end
    if d.on == true then
        if not watch[d.path] then
            FN.findClus()
            if type(_registry[d.path]) ~= "table" and not health[d.path] then
                return bad("nie ma takiego obiektu ani CLU (podaj pełne id)")
            end
            local n = 0
            for _ in pairs(watch) do n = n + 1 end
            if n >= WATCH_MAX then return bad("najwyżej " .. WATCH_MAX .. " obiektów") end
            watch[d.path] = FN.nowaObserwacja()
        end
    else
        watch[d.path] = nil
    end
    FN.zapiszObserwowane()
    return json({ ok = true })
end, "POST")

route("/analiza/api/report", function()
    FN.naliczWszystko()
    return json({ days = dane.raport, work = dane.praca, today = dzien(), saved = ZAPIS_DANYCH })
end)

route("/analiza/api/blackbox", function() return json({ list = skrzynka, saved = ZAPIS_DANYCH }) end)

route("/analiza/api/changes", function() return json({ list = dane.zmiany, saved = ZAPIS_DANYCH }) end)

route("/analiza/api/alarms", function() return json({ list = alarmy, saved = filtry ~= nil }) end)

route("/analiza/api/alarms-save", function(req)
    local function bad(text)
        return { status = 400, body = JSON:encode({ error = text }), headers = headers("application/json") }
    end
    if not (req.headers and (req.headers["X-Analiza"] or req.headers["x-analiza"]) == "1") then return bad("brak nagłówka") end
    if type(req.body) ~= "string" or #req.body > 32768 then return bad("za duże żądanie") end
    local ok, d = pcall(function() return JSON:decode(req.body) end)
    if not ok or type(d) ~= "table" then return bad("błędny JSON") end
    local list, why = FN.cleanAlarms(d.list, true)
    if not list then return bad(why) end
    alarmy = list
    if filtry then pcall(function() filtry.alarms = list end) end
    FN.sprawdz()
    return json({ list = alarmy, saved = filtry ~= nil })
end, "POST")

-- Paczki: tylko lista i pobieranie, celowo bez usuwania
route("/analiza/api/packages", function()
    local list, today = {}, os.date("%Y-%m-%d")
    for klucz, n in pairs(spis) do
        list[#list + 1] = { key = klucz, size = n, open = klucz:sub(1, 10) == today }
    end
    table.sort(list, function(x, y) return x.key > y.key end)
    return json({ enabled = paczki ~= nil, full = pelne, limit = RAZEM_MAX, days = DNI, replace = ZASTAP, list = list, error = bladZapisu })
end)

route("/analiza/api/package", function(req)
    local klucz = tostring(req.query and req.query.key or "")
    local f = spis[klucz] and io.open(FN.plik(klucz), "rb")    -- tylko nazwy ze spisu, żadnych ścieżek z zapytania
    if not f then return { status = 404, body = "Nie ma takiej paczki", headers = headers("text/plain; charset=utf-8") } end
    f:seek("set", math.max(0, math.floor(tonumber(req.query and req.query.offset) or 0)))
    local body = f:read(CHUNK) or ""
    f:close()
    return { status = 200, body = body, headers = headers("application/octet-stream") }
end)

-- Pliki CLU z kopii pluginu OM (jeśli zainstalowany i ma kopię)
route("/analiza/api/om", function()
    local om = Plugin.getPlugin("@vonxavier/om")
    if not om then return json({ error = "Plugin OM nie jest zainstalowany. Wczytaj plik .omp albo om.lua i user.lua." }) end
    local out = {}
    local ok, err = pcall(function()
        for _, c in ipairs(om:clus()) do
            local name = type(c) == "table" and (c.name or c.id) or c
            for _, file in ipairs({ "OM.LUA", "om.lua", "USER.LUA", "user.lua" }) do
                local good, raw = pcall(om.getFile, om, name, nil, file)
                if good and type(raw) == "string" then out[#out + 1] = { clu = tostring(name), file = file, text = raw } end
            end
        end
    end)
    if not ok then return json({ error = tostring(err) }) end
    if #out == 0 then return json({ error = "Plugin OM nie ma jeszcze kopii z om.lua / user.lua (zrób „Kopia teraz”)." }) end
    return json({ files = out })
end)

if wystartowal then
    local own = Plugin.getPlugin("@vonxavier/analiza")
if own then
    local ok, err = pcall(function() own:setAddress(__vclu_ip) end)
    if not ok then log:warn("[Analiza] kafelek w Dashboardach: " .. tostring(err)) end
end

log:info("[Analiza] " .. VERSION .. ": http://" .. tostring(__vclu_ip or "<adres vCLU>") .. ":" .. PORT .. "/analiza")
else
    -- serwer już działa (inny moduł albo przed przeładowaniem): jego portu moduł nie zna
    log:warn("[Analiza] " .. VERSION .. ": strona /analiza działa na porcie już uruchomionego serwera HTTP (" .. tostring(powod)
        .. "). Może to być inny port niż " .. PORT .. ", np. galerii kamer")
end
]==]

plugin:moduleCode(function(cfg)
    cfg = cfg or {}
    local function num(v, default, lo, hi)
        return math.floor(math.max(lo, math.min(hi, tonumber(v) or default)))
    end
    return table.concat({
        "-- Analiza Grenton (plugin @vonxavier/analiza " .. VERSION .. "), wygenerowane przez kreator.",
        "-- Zmiany: Pluginy → Analiza Grenton → Konfiguruj.",
        "local dobrze, blad = pcall(function()",
        "local VERSION = \"" .. VERSION .. "\"",
        "local PORT = " .. num(cfg.port, 8081, 1024, 65535),
        "local CO_ILE_MS = " .. num(cfg.interval, 30, 10, 3600) * 1000,
        "local HISTORIA = " .. num(cfg.history, 2000, 100, 10000),
        "local PAMIEC = " .. tostring(cfg.persist ~= false),
        "local POWIADOMIENIA = " .. tostring(cfg.notify ~= false),
        "local DODATKI = " .. tostring(cfg.extras ~= false),
        "local POMIAR_MS = " .. num(cfg.memInterval, 5, 1, 60) * 60000,
        "local SPRZATANIE_MIN = " .. ((tonumber(cfg.memGc) or 0) > 0 and num(cfg.memGc, 30, 30, 1440) or 0),
        "local INFLUX = " .. tostring(cfg.influx == true),
        "local ARCHIWUM = " .. tostring(cfg.archive == true),
        "local RAZEM_MAX = " .. num(cfg.archiveMaxGb, 10, 1, 1000) * 1024 * 1024 * 1024,
        "local DNI = " .. num(cfg.archiveDays, 0, 0, 3650),
        "local ZASTAP = " .. tostring(cfg.archiveFull ~= "stop"),
        "local DO_KOGO = \"" .. (cfg.notifyAdmins == true and "admins" or "all") .. "\"",
        "local PAGE = [=====[\n" .. PAGE .. "]=====]",
        ENGINE,
        "end)",
        "if not dobrze then Logger:getShared():error(\"[Analiza] moduł nie wystartował: \" .. tostring(blad)) end",
    }, "\n")
end)

return plugin
