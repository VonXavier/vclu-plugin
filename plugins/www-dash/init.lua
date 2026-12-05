-- @vonxavier/www-dash (Plugin API 2)
-- Kreator generuje moduł, który podaje stronę /dashboard/www przez HTTPServer.
-- Login i hasło zostają w pluginie (hasło w sekretach); moduł tylko pyta o zgodność.

local VERSION = "0.4.0"

local plugin = Plugin:new("www-dash", {
  name = "www dash",
  version = VERSION
})

local MIN_PASSWORD = 8

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function base64(s)
  local out = {}
  for i = 1, #s, 3 do
    local a, b, c = s:byte(i, i + 2)
    local n = a * 65536 + (b or 0) * 256 + (c or 0)
    local function ch(shift)
      local k = math.floor(n / shift) % 64
      return B64:sub(k + 1, k + 1)
    end
    out[#out + 1] = ch(262144) .. ch(4096) .. (b and ch(64) or "=") .. (c and ch(1) or "=")
  end
  return table.concat(out)
end

local username = "dom"

local function problem()
  local pass = plugin:secret("password")
  if username == "" or username:find(":", 1, true) then return "nazwa użytkownika jest pusta albo ma dwukropek" end
  if type(pass) ~= "string" or #pass < MIN_PASSWORD then return "hasło musi mieć co najmniej " .. MIN_PASSWORD .. " znaków" end
end

plugin:onInit(function(cfg)
  username = tostring((cfg and cfg.username) or "dom")
  local why = problem()
  if why then plugin:log("warn", "Strona jest zablokowana: " .. why) end
end)

--- Wersja pluginu; moduł porównuje ją ze swoją
function plugin:getVersion()
  return VERSION
end

--- Czy nagłówek Authorization pasuje do loginu i hasła z kreatora
function plugin:check(header)
  if problem() or type(header) ~= "string" then return false end
  return header == "Basic " .. base64(username .. ":" .. plugin:secret("password"))
end

local TEMPLATE = [===[
-- Dashboard WWW (plugin www dash). Adres: http://IP-vclu:@@PORT@@/dashboard/www
local PORT = @@PORT@@
local VERSION = "@@VERSION@@"   -- wersja pluginu, która zapisała ten moduł

local SWITCHABLE = { switch = true, light = true, dimmer = true }
local READABLE = { temperature = true, humidity = true, sensor = true, binary_sensor = true, motion = true,
                   occupancy = true, illuminance = true, power = true, energy = true, voltage = true,
                   current = true, number = true, text = true }
-- Nazwy wymagające przytrzymania
local SENSITIVE = { "BRAMA", "GARA", "ALARM", "ZAMEK", "DRZWI", "FURT", "GATE", "DOOR", "LOCK" }
local KINDS = { gauge = true, graph = true, slider = true, clock = true, text = true, link = true,
                web = true, image = true, alloff = true }
local SHAPES = { circle = true, badge = true, icon = true }
local VIS = { on = true, off = true, above = true, below = true }
local THEMES = { light = true, black = true, blue = true }

local MAX_VIEWS = 6
local layout = persist("wwwdash_layout", {})
-- Zdjęcie na widok; slot 1 ma nazwę z wersji 0.1
local photos = { persist("wwwdash_photo", { data = "" }) }
for i = 2, MAX_VIEWS do photos[i] = persist("wwwdash_photo_" .. i, { data = "" }) end

-- Układ z 0.1 (jedna lista) staje się widokiem "Dom"
if type(layout.views) ~= "table" or not layout.views[1] then
  layout.views = { { id = 1, name = "Dom", items = layout.items or {} } }
  layout:save()
end

local function sensitive(path, o)
  local s = (tostring(o.name or "") .. " " .. path):upper()
  for _, w in ipairs(SENSITIVE) do
    if s:find(w, 1, true) then return true end
  end
  return o.confirm == true or o.device_class == "garage"
end

local function call(obj, method)
  if type(obj) ~= "table" or type(obj[method]) ~= "function" then return nil end
  local ok, v = pcall(obj[method], obj)
  if ok then return v end
end

local function has(obj, method) return type(obj) == "table" and type(obj[method]) == "function" end

local function dimmable(h)
  return h.type == "dimmer" or (h.type == "light" and has(h.object, "getBrightness"))
end

-- Roleta: pozycja 0 = zamknięta, 100 = otwarta; ruch 1 = w górę, 2 = w dół
local function describeCover(d, h, free)
  local obj = h.object
  local grenton = type(obj) == "table" and obj._hasPosition ~= nil
  if not (grenton and obj._hasPosition == false) then
    local pos
    if has(obj, "getPosition") then pos = call(obj, "getPosition") else pos = h:getValue() end
    d.value = tonumber(pos)
  end
  if grenton then d.movement = tonumber(call(obj, "getState")) end
  d.control = free and has(obj, "open") and has(obj, "close")
  d.stop = has(obj, "stop")
  return d
end

local function describe(path, h)
  local o = h.options or {}
  local t = h.type
  if not (SWITCHABLE[t] or READABLE[t] or t == "cover" or t == "scene" or t == "climate") then return nil end
  local d = { path = path, type = t, name = tostring(o.name or path), area = o.area, hold = sensitive(path, o) }
  local free = not o.readonly and not o.pin
  if t == "cover" then return describeCover(d, h, free) end
  if t == "scene" then d.control = free; return d end
  local v = h:getValue()
  if type(v) == "boolean" then v = v and 1 or 0 end
  if type(v) ~= "number" and type(v) ~= "string" then v = nil end
  d.value = v
  if t == "climate" then
    d.target = tonumber(call(h.object, "getSetpoint") or call(h.object, "getTarget"))
    d.min, d.max = tonumber(o.min) or 5, tonumber(o.max) or 35
    d.control = free and has(h.object, "setSetpoint")
    return d
  end
  d.control = SWITCHABLE[t] == true and free
  if d.control and dimmable(h) then
    local level = tonumber(call(h.object, "getBrightness"))
    if not level and t == "dimmer" and tonumber(v) then level = tonumber(v) * 100 end
    d.level = level and math.floor(level + 0.5) or 0
  end
  local unit = o.unit
  if not unit and ExposedObjects.unitOf then
    local ok, u = pcall(ExposedObjects.unitOf, h)
    if ok then unit = u end
  end
  d.unit = unit
  return d
end

local function reply(status, ctype, body)
  return { status = status, body = body, headers = { ["Content-Type"] = ctype, ["Cache-Control"] = "no-store" } }
end
local function text(status, msg) return reply(status, "text/plain; charset=utf-8", msg) end
local function json(t) return reply(200, "application/json; charset=utf-8", JSON:encode(t)) end

-- Zapis tylko z naszej strony (nagłówek X-Dash blokuje formularze z obcych stron)
local function ours(req) return req.method == "POST" and req.headers and req.headers["X-Dash"] == "1" end

local PAGE = [==[<!DOCTYPE html>
<html lang="pl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="mobile-web-app-capable" content="yes"><title>Dom</title>
<style>
:root{--bg:#0e1a20;--fg:#eef5f4;--card:#14262d;--btn:#26424a;--line:#4b6a72;--acc:#7fd1c1}
body.light{--bg:#eef2f3;--fg:#10262c;--card:#ffffff;--btn:#d5e2e5;--line:#a9c0c6;--acc:#127c6c}
body.black{--bg:#000;--fg:#d8d8d8;--card:#101010;--btn:#222;--line:#333;--acc:#e0a63c}
body.blue{--bg:#0b1633;--fg:#eaf0ff;--card:#14224a;--btn:#24366b;--line:#41579b;--acc:#8fb4ff}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
body{margin:0;background:var(--bg);color:var(--fg);font:15px system-ui,sans-serif}
header{display:flex;gap:8px;align-items:center;padding:8px;flex-wrap:wrap}
button,select,input,textarea,.btn{background:var(--btn);color:inherit;border:0;border-radius:10px;padding:10px 12px;font:inherit;max-width:100%}
#tabs{display:flex;gap:6px;flex-wrap:wrap;margin-right:auto}
#tabs button.active{background:var(--acc);color:var(--bg);font-weight:700}
.only-edit{display:none}.edit .only-edit{display:inline-block}
body.kiosk header{display:none}body.kiosk.menu header,body.kiosk.edit header{display:flex}
#stale{display:none;background:#8a5a00;color:#fff;padding:8px 12px;text-align:center}
#burger{display:none;position:fixed;right:4px;top:4px;opacity:.35;z-index:4;padding:4px 10px}
body.kiosk:not(.edit) #burger{display:block}

#stage{position:relative;margin:0 auto;max-width:100%;width:fit-content;min-width:min(100%,320px)}
#bg[hidden]{display:none}
#bg{display:block;max-width:100%;max-height:calc(100vh - 70px)}
#stage.empty{width:100%;height:calc(100vh - 70px);background:var(--card)}
#stage.grid{width:100%;height:auto;background:none;display:grid;gap:10px;padding:8px;align-items:stretch;
 grid-template-columns:repeat(auto-fill,minmax(calc(150px*var(--size,1)),1fr))}

.pin{position:absolute;transform:translate(-50%,-50%);width:max-content;min-width:4.9em;max-width:14em;text-align:center;overflow-wrap:anywhere;line-height:1.2;
 background:rgba(20,38,45,.85);color:#eef5f4;border:2px solid var(--line);border-radius:1em;padding:.4em .65em;user-select:none;cursor:pointer;
 font-size:calc(13px * var(--k,1) * var(--s,1))}
.light .pin{background:rgba(255,255,255,.9);color:#10262c}
.grid .pin{position:relative;transform:none;width:auto;max-width:none;min-height:6.5em;display:flex;flex-direction:column;align-items:center;justify-content:center}
.pin i{display:block;font-style:normal;font-weight:700;font-size:1.15em}
.ico{display:block;font-size:1.7em;line-height:1.2}
.pin.on{background:#ffc440;border-color:#ffe0a0;color:#231a00}
.pin.off-line{opacity:.45}
.pin.holding,.btns button.holding{outline:3px solid var(--acc)}
.pin.hidden-now{display:none}.edit .pin.hidden-now{display:block;opacity:.4}.edit .grid .pin.hidden-now{display:flex}
.pin.clear{text-shadow:0 0 4px #000,0 0 2px #000;color:#fff}
.pin.circle{border-radius:50%;display:flex;flex-direction:column;align-items:center;justify-content:center;padding:.5em}
.grid .pin.circle{justify-self:center}
.pin.badge{display:flex;gap:.4em;align-items:center;justify-content:center;border-radius:3em;max-width:22em;min-height:0;flex-direction:row}
.pin.badge .ico{display:inline;font-size:1.1em}.pin.badge i{display:inline;font-size:1em}
.pin.icon{min-width:0;border-radius:50%;padding:.35em;width:2.9em;height:2.9em;display:flex;align-items:center;justify-content:center}
.grid .pin.icon{justify-self:center;align-self:center}
.pin.icon .name,.pin.icon i{display:none}
.btns{display:flex;gap:4px;justify-content:center;margin-top:4px;align-items:center}
.btns button{padding:.45em 0;width:2.9em;border-radius:.6em;touch-action:none;background:var(--btn);color:var(--fg)}
.pin input[type=range]{width:11em;padding:0;background:none;margin-top:.3em;touch-action:none}
.pin svg{display:block;margin:.2em auto 0}
.clock-t{font-size:2.2em;font-weight:700;display:block}
.note{white-space:pre-wrap;display:block}
.pin.web,.pin.image{padding:.3em;max-width:none}
.pin.web iframe,.pin.image img{width:18em;height:12em;border:0;border-radius:.7em;background:#000;object-fit:cover;display:block}
.grid .pin.web,.grid .pin.image{grid-column:span 2}
.grid .pin.web iframe,.grid .pin.image img{width:100%}
.edit .pin{border-style:dashed;cursor:move}
.edit #stage:not(.grid) .pin{touch-action:none}
.edit .btns,.edit .pin input,.edit .pin iframe{pointer-events:none;opacity:.5}
.tool{position:absolute;top:-10px;width:24px;height:24px;border-radius:12px;color:#fff;font-size:14px;line-height:24px;display:none;text-align:center;text-shadow:none}
.edit .tool{display:block}
.rm{right:-8px;background:#c0453a}.cfg{left:-8px;background:#2f7d74}
.mv{top:auto;bottom:-8px;background:#555}.mv.l{left:-8px}.mv.r{right:-8px}

.sheet{position:fixed;left:0;right:0;bottom:0;margin:0 auto;max-width:440px;max-height:75vh;overflow:auto;background:var(--card);border:1px solid var(--line);
 border-radius:16px 16px 0 0;padding:14px;display:none;z-index:5;box-shadow:0 -4px 20px #0008}
.sheet label{display:flex;gap:10px;align-items:center;justify-content:space-between;margin-bottom:8px}
.sheet label>input:not([type=checkbox]),.sheet label>select,.sheet label>textarea{flex:1;min-width:0}
.sheet input[type=color]{max-width:70px;height:40px;padding:2px}
.sheet div{display:flex;gap:8px;justify-content:flex-end;flex-wrap:wrap}
#msg{position:fixed;bottom:10px;left:50%;transform:translateX(-50%);background:#000c;color:#fff;padding:8px 14px;border-radius:10px;display:none;z-index:8}
#saver{position:fixed;inset:0;background:#000;color:#777;display:none;z-index:10;text-align:center}
#saver div{position:absolute;left:0;right:0}#saver b{display:block;font-size:18vmin}
</style></head><body>
<header><div id="tabs"></div>
<button id="newview" class="only-edit">+ Widok</button>
<button id="viewcfg" class="only-edit">Widok</button>
<button id="screencfg" class="only-edit">Ekran</button>
<select id="add" class="only-edit"></select>
<label class="btn only-edit" id="photobtn">Zdjęcie<input id="file" type="file" accept="image/*" hidden></label>
<button id="edit">Edytuj</button></header>
<button id="burger" aria-label="Menu">☰</button>
<div id="stale" role="alert"></div>
<div id="stage" class="empty"><img id="bg" alt="" hidden></div>
<div id="msg"></div>
<div id="saver"><div id="saverbox"><b></b><span></span></div></div>

<div id="panel" class="sheet">
<label data-f="all">Nazwa <input id="p-label" maxlength="40"></label>
<label data-f="text">Treść <textarea id="p-text" rows="3" maxlength="200"></textarea></label>
<label data-f="url">Adres <input id="p-url" placeholder="http://..." maxlength="400"></label>
<label data-f="link">Przejdź do <select id="p-view"></select></label>
<label data-f="obj">Rodzaj karty <select id="p-kind"></select></label>
<label data-f="range">Skala od <input id="p-min" type="number"></label>
<label data-f="range">Skala do <input id="p-max" type="number"></label>
<label data-f="all">Ikona <input id="p-icon" list="icons" maxlength="4" placeholder="emoji, - bez"></label>
<datalist id="icons"><option>💡<option>⏻<option>🌡<option>💧<option>🔥<option>❄<option>🚗<option>🚪<option>🔒<option>🌿<option>💦<option>⚡<option>📺<option>🛏<option>🛁<option>🍳<option>🎬<option>🌙<option>☀<option>🏠</datalist>
<label data-f="all">Kolor <input id="p-color" type="color"></label>
<label data-f="all">Przezroczystość <input id="p-alpha" type="range" min="0" max="100" step="5"></label>
<label data-f="all">Kształt <select id="p-shape"><option value="">kafelek</option><option value="circle">koło</option><option value="badge">plakietka</option><option value="icon">sama ikona</option></select></label>
<label data-f="all">Wielkość <select id="p-scale"><option value="0.75">mały</option><option value="">zwykły</option><option value="1.35">duży</option><option value="1.8">bardzo duży</option></select></label>
<label data-f="act">Wymagaj przytrzymania <input id="p-hold" type="checkbox"></label>
<label data-f="obj">Pokazuj <select id="p-vis"><option value="">zawsze</option><option value="on">gdy włączone</option><option value="off">gdy wyłączone</option><option value="above">gdy powyżej</option><option value="below">gdy poniżej</option></select></label>
<label data-f="vval">Próg <input id="p-vval" type="number"></label>
<div><button id="p-all">Wygląd dla wszystkich w widoku</button><button id="p-close">Zamknij</button></div>
</div>

<div id="viewpanel" class="sheet">
<label>Nazwa <input id="v-name" maxlength="30"></label>
<label>Układ <select id="v-type"><option value="">zdjęcie z obiektami</option><option value="grid">siatka kart</option></select></label>
<div><button id="v-left">◀ Przesuń</button><button id="v-del">Usuń widok</button><button id="v-close">Zamknij</button></div>
</div>

<div id="screenpanel" class="sheet">
<label>Motyw (wszystkie urządzenia) <select id="s-theme"><option value="">ciemny</option><option value="light">jasny</option><option value="black">czarny</option><option value="blue">granatowy</option></select></label>
<label>Rozmiar kart (to urządzenie) <select id="s-size"><option value="0.8">małe</option><option value="1">średnie</option><option value="1.3">duże</option></select></label>
<label>Ukryj pasek (to urządzenie) <input id="s-kiosk" type="checkbox"></label>
<label>Wygaszacz po <select id="s-saver"><option value="0">nigdy</option><option value="1">1 min</option><option value="5">5 min</option><option value="15">15 min</option></select></label>
<label>Powrót do 1. widoku po <select id="s-home"><option value="0">nigdy</option><option value="30">30 s</option><option value="120">2 min</option></select></label>
<div><button id="s-full">Pełny ekran</button><button id="s-close">Zamknij</button></div>
</div>

<script>
var $=function(i){return document.getElementById(i)};
var views=[],cur=0,items=[],objs={},photos={},hist={},theme='',editing=false,busy=false,picked=null,nodes=new Map(),touched=Date.now();
var CARDS={clock:'Zegar i data',text:'Tekst / nagłówek',link:'Przycisk do widoku',alloff:'Zgaś światła w widoku',image:'Obraz / kamera (URL)',web:'Strona WWW (URL)'};
var ICONS={light:'💡',dimmer:'💡',switch:'⏻',temperature:'🌡',climate:'🌡',humidity:'💧',cover:'▤',scene:'▶',motion:'🚶',occupancy:'🚶',power:'⚡',energy:'⚡',voltage:'⚡',current:'⚡',illuminance:'☀',clock:'',text:'',link:'➜',alloff:'🌙',image:'',web:''};
function pref(k,d){try{var v=localStorage.getItem('wwwdash_'+k);return v===null?d:v}catch(e){return d}}
function setPref(k,v){try{localStorage.setItem('wwwdash_'+k,v)}catch(e){}}
function msg(t){var m=$('msg');m.textContent=t;m.style.display='block';clearTimeout(m.t);m.t=setTimeout(function(){m.style.display='none'},2500)}
function el(tag,cls,txt){var e=document.createElement(tag);if(cls)e.className=cls;if(txt!==undefined)e.textContent=txt;return e}
function api(path,body,type){
 var o={credentials:'same-origin'};
 if(body!==undefined){o.method='POST';o.headers={'X-Dash':'1','Content-Type':type||'application/json'};o.body=body}
 return fetch('/dashboard/api/'+path,o).then(function(r){if(!r.ok)return r.text().then(function(t){throw new Error(t)});return r.json()})
}
function save(){api('layout',JSON.stringify({views:views,theme:theme})).catch(function(e){msg('Błąd zapisu: '+e.message)})}
function send(cmd){api('set',JSON.stringify(cmd)).then(function(){setTimeout(refresh,300)}).catch(function(e){msg(e.message)})}
function isGrid(){return views[cur]&&views[cur].type==='grid'}
function switchy(o){return !!o&&(o.type==='switch'||o.type==='light'||o.type==='dimmer')}
function isOn(o){if(!o)return false;if(o.type==='cover')return o.movement===1||o.movement===2;return Number(o.value)>0&&(switchy(o)||o.type==='binary_sensor'||o.type==='motion'||o.type==='occupancy')}

function label(o){
 if(!o)return 'brak';
 if(o.type==='scene')return 'uruchom';
 if(o.type==='cover'){
  if(o.movement===1)return '▲ w górę';if(o.movement===2)return '▼ w dół';
  if(o.value===undefined||o.value===null)return 'stoi';
  var p=Math.round(o.value);return p<=0?'zamknięta':p>=100?'otwarta':p+' %'
 }
 if(o.value===undefined||o.value===null)return '?';
 if(switchy(o))return Number(o.value)>0?(o.level!==undefined&&o.level<100?o.level+' %':'wł.'):'wył.';
 if(o.type==='binary_sensor'||o.type==='motion'||o.type==='occupancy')return Number(o.value)>0?'tak':'nie';
 if(o.type==='temperature'||o.type==='climate')return Number(o.value).toFixed(1)+' °C';
 if(o.type==='humidity')return Math.round(o.value)+' %';
 var n=Number(o.value);
 return (isNaN(n)?String(o.value):String(Math.round(n*100)/100))+(o.unit?' '+o.unit:'')
}
function visible(it,o){
 if(!it.vis||!o)return true;
 if(it.vis==='on')return isOn(o);if(it.vis==='off')return !isOn(o);
 var n=Number(o.value),t=it.vval||0;return it.vis==='above'?n>t:n<t
}
function range(it,o){
 var d=o&&o.type==='temperature'?[0,40]:o&&o.type==='power'?[0,3000]:[0,100];
 var a=typeof it.min==='number'?it.min:d[0],b=typeof it.max==='number'?it.max:d[1];return b>a?[a,b]:d
}
var NS='http://www.w3.org/2000/svg';
function svg(w,h){var s=document.createElementNS(NS,'svg');s.setAttribute('viewBox','0 0 '+w+' '+h);s.style.width=w/12+'em';s.style.maxWidth='100%';return s}
function path(s,d,color,width){var p=document.createElementNS(NS,'path');p.setAttribute('d',d);p.setAttribute('fill','none');p.setAttribute('stroke',color);p.setAttribute('stroke-width',width);p.setAttribute('stroke-linecap','round');s.appendChild(p)}
function gauge(it,o){
 var r=range(it,o),f=Math.max(0,Math.min(1,(Number(o.value)-r[0])/(r[1]-r[0])||0)),s=svg(120,66),a=Math.PI*(1-f);
 path(s,'M10 60 A50 50 0 0 1 110 60','#8886','10');
 if(f>0)path(s,'M10 60 A50 50 0 0 1 '+(60+50*Math.cos(a)).toFixed(1)+' '+(60-50*Math.sin(a)).toFixed(1),it.color||'#ffc440','10');
 return s
}
function graph(it){
 var pts=(hist[it.path]||{}).points||[];
 if(!pts.length)return el('small','','brak historii');
 var now=Date.now(),all=pts.concat([[now,pts[pts.length-1][1]]]),t0=all[0][0],lo=Infinity,hi=-Infinity;
 all.forEach(function(p){lo=Math.min(lo,p[1]);hi=Math.max(hi,p[1])});
 if(hi===lo){hi+=1;lo-=1}
 var d='',s=svg(160,56);
 all.forEach(function(p,i){var x=(3+154*(p[0]-t0)/Math.max(1,now-t0)).toFixed(1),y=(52-48*(p[1]-lo)/(hi-lo)).toFixed(1);d+=(i?' L':'M')+x+' '+y});
 path(s,d,it.color||'#ffc440','2');
 var box=el('div');box.appendChild(s);
 box.appendChild(el('small','',Math.round(lo*10)/10+' – '+Math.round(hi*10)/10+', od '+new Date(t0).toLocaleTimeString('pl-PL',{hour:'2-digit',minute:'2-digit'})));
 return box
}
function rgb(hex){return[1,3,5].map(function(i){return parseInt(hex.substr(i,2),16)})}
function style(p,it,on){
 var t=typeof it.alpha==='number'?it.alpha:15,a=1-t/100,light=document.body.classList.contains('light');
 var c=rgb(on?(it.color||'#ffc440'):(light?'#ffffff':'#14262d'));
 p.style.background='rgba('+c+','+a+')';
 if(on){p.style.color=(c[0]*.299+c[1]*.587+c[2]*.114)>140?'#231a00':'#fff';p.style.borderColor=it.color||'#ffe0a0'}
 else if(it.color)p.style.borderColor=it.color;
 if(t>=50){p.classList.add('clear');p.style.color=''}
}
// dotknięcie albo przytrzymanie 800 ms (obiekty wrażliwe)
function press(e,hold,action){
 if(!hold){e.onclick=function(ev){ev.stopPropagation();action()};return}
 var timer,held=false;
 function end(){clearTimeout(timer);if(held){held=false;busy=false;e.classList.remove('holding');draw()}}
 e.onpointerdown=function(){held=true;busy=true;e.classList.add('holding');timer=setTimeout(function(){end();action()},800)};
 e.onpointerup=e.onpointerleave=e.onpointercancel=end;
 e.onclick=function(ev){ev.stopPropagation();msg('Przytrzymaj, aby wykonać')};
}
function smallButtons(list,hold){
 var box=el('div','btns');
 list.forEach(function(c){var b=el('button','',c[0]);b.setAttribute('aria-label',c[1]);b.dataset.cmd=c[3];press(b,hold&&c[3]!=='stop',c[2]);box.appendChild(b)});
 return box
}
function lightsHere(){
 return items.map(function(i){return objs[i.path]}).filter(function(o){return o&&(o.type==='light'||o.type==='dimmer')&&o.control&&!o.hold&&isOn(o)})
}

function build(it){
 var o=it.path?objs[it.path]:null,k=it.kind||'',type=o?o.type:k,missing=!!it.path&&!o;
 var p=el('div','pin'+(missing?' off-line':'')+(k?' '+k:''));
 p.style.setProperty('--s',it.scale||1);
 var icon=it.icon==='-'?'':it.icon||((isGrid()||it.shape==='icon'||it.shape==='badge')?(ICONS[type]!==undefined?ICONS[type]:'●'):'');
 if(icon)p.appendChild(el('span','ico',icon));
 var name=it.label||(o?o.name.replace(/_/g,' '):it.path||'');
 var hold=!!it.hold||!!(o&&o.hold);
 if(k==='clock'){p.appendChild(el('span','clock-t'));p.appendChild(el('small','clock-d'));if(it.label)p.appendChild(el('span','name',it.label))}
 else if(k==='text'){p.appendChild(el('span','note',it.text||it.label||'Tekst'))}
 else if(k==='link'){var to=views.filter(function(v){return v.id===it.view})[0];p.appendChild(el('span','name',it.label||(to?to.name:'Wybierz widok')));
  if(!editing)press(p,hold,function(){var n=views.indexOf(to);if(n>=0)show(n)})}
 else if(k==='alloff'){p.appendChild(el('span','name',it.label||'Zgaś światła'));var on=lightsHere().length;p.appendChild(el('i','',on?on+' wł.':'wszystko zgaszone'));
  if(!editing)press(p,hold,function(){lightsHere().forEach(function(l){send({path:l.path,on:false})})})}
 else if(k==='web'||k==='image'){
  if(it.label)p.appendChild(el('span','name',it.label));
  if(!it.url)p.appendChild(el('span','name','Podaj adres (⚙)'));
  else if(k==='web'){var f=el('iframe');f.setAttribute('sandbox','allow-scripts allow-same-origin allow-forms');f.referrerPolicy='no-referrer';f.src=it.url;p.appendChild(f)}
  else{var im=el('img');im.referrerPolicy='no-referrer';im.alt=it.label||'obraz';im.src=it.url;im.onload=function(){fit(p,it)};p.appendChild(im)}
 }else{
  p.appendChild(el('span','name',name));
  if(!(o&&o.type==='scene'))p.appendChild(el('i','',label(o)));
  if(o&&k==='gauge')p.appendChild(gauge(it,o));
  if(o&&k==='graph')p.appendChild(graph(it));
  if(o&&k==='slider'&&o.level!==undefined&&o.control){
   var r=el('input');r.type='range';r.min=0;r.max=100;r.value=isOn(o)?o.level:0;
   r.onpointerdown=function(e){e.stopPropagation();busy=true};
   r.onpointerup=r.onpointercancel=function(){busy=false};
   r.onclick=function(e){e.stopPropagation()};
   r.onchange=function(){busy=false;send({path:o.path,level:Number(r.value)})};
   p.appendChild(r)
  }
  if(o&&o.type==='cover'&&o.control){
   var cmd=function(c){return function(){send({path:o.path,cmd:c})}},list=[['▲','W górę',cmd('up'),'up']];
   if(o.stop)list.push(['■','Stop',cmd('stop'),'stop']);list.push(['▼','W dół',cmd('down'),'down']);
   p.appendChild(smallButtons(list,hold))
  }
  if(o&&o.type==='climate'&&o.control){
   var set=function(d){return function(){var v=(o.target!==undefined?o.target:Number(o.value))+d;v=Math.max(o.min,Math.min(o.max,Math.round(v*2)/2));o.target=v;send({path:o.path,target:v});draw()}};
   var box=smallButtons([['−','Chłodniej',set(-.5),'minus'],['+','Cieplej',set(.5),'plus']],hold);
   box.insertBefore(el('b','',o.target!==undefined?o.target.toFixed(1)+'°':'–'),box.lastChild);p.appendChild(box)
  }
  if(!editing&&o&&o.control){
   if(switchy(o))press(p,hold,function(){send({path:o.path,on:!(Number(o.value)>0)})});
   if(o.type==='scene')press(p,hold,function(){send({path:o.path,run:true});msg('Uruchomiono: '+name)})
  }
 }
 if(k!=='text'||it.color||typeof it.alpha==='number')style(p,it,isOn(o));else p.style.cssText+=';background:none;border-color:transparent';
 if(!visible(it,o))p.classList.add('hidden-now');
 if(it.shape)p.classList.add(it.shape);
 p.title=name;
 p.oncontextmenu=function(e){e.preventDefault()};
 tools(p,it);
 return p
}
function tool(p,cls,txt,aria,action){
 var t=el('span','tool '+cls,txt);t.setAttribute('aria-label',aria);
 t.onpointerdown=function(e){e.stopPropagation()};t.onclick=function(e){e.stopPropagation();action()};p.appendChild(t)
}
function tools(p,it){
 tool(p,'rm','×','Usuń',function(){closeSheets();items.splice(items.indexOf(it),1);save();draw();fillAdd()});
 tool(p,'cfg','⚙','Ustawienia',function(){openPanel(it)});
 function move(d){var i=items.indexOf(it),j=i+d;if(j<0||j>=items.length)return;items.splice(i,1);items.splice(j,0,it);save();draw()}
 if(isGrid()){tool(p,'mv l','◀','Wcześniej',function(){move(-1)});tool(p,'mv r','▶','Później',function(){move(1)})}
 else if(editing)drag(p,it)
}
function drag(p,it){
 p.onpointerdown=function(e){
  if(e.target.classList.contains('tool'))return;
  busy=true;p.setPointerCapture(e.pointerId);
  p.onpointermove=function(ev){var r=$('stage').getBoundingClientRect();
   it.x=Math.round(Math.max(0,Math.min(100,(ev.clientX-r.left)/r.width*100))*10)/10;
   it.y=Math.round(Math.max(0,Math.min(100,(ev.clientY-r.top)/r.height*100))*10)/10;
   p.style.left=it.x+'%';p.style.top=it.y+'%'};
  p.onpointerup=p.onpointercancel=function(){p.onpointermove=null;busy=false;save();draw()};
 }
}
// kafelek nie wychodzi poza zdjęcie (zapisana pozycja się nie zmienia)
function fit(p,it){
 var s=$('stage');if(isGrid()){p.style.left=p.style.top='';return}
 if(it.shape==='circle'){p.style.width=p.style.height='';var d=Math.max(p.offsetWidth,p.offsetHeight);if(d){p.style.maxWidth='none';p.style.width=p.style.height=d+'px'}}
 function side(v,size,own){var half=own/2;return size>own?Math.max(half,Math.min(size-half,v/100*size))+'px':'50%'}
 p.style.left=side(it.x,s.clientWidth,p.offsetWidth);p.style.top=side(it.y,s.clientHeight,p.offsetHeight)
}
// przebudowuje tylko karty, które się zmieniły (ramki i obrazy nie przeładowują się)
function signature(it){
 return JSON.stringify([it,it.path?objs[it.path]:0,editing,isGrid(),theme,it.kind==='graph'?(hist[it.path]||{}).at:0,
  it.kind==='alloff'?lightsHere().length:0,it.kind==='link'?views.map(function(v){return v.id+v.name}):0])
}
function draw(){
 if(busy)return;
 var s=$('stage'),keep=new Map(),prev=null;
 // najpierw usunięcia i podmiany w miejscu, żeby nie przenosić niezmienionych kart
 nodes.forEach(function(n,it){if(items.indexOf(it)<0)n.el.remove()});
 items.forEach(function(it){
  var old=nodes.get(it),sig=signature(it),p=old&&old.sig===sig?old.el:build(it);
  if(old&&old.el!==p&&old.el.parentNode===s)s.replaceChild(p,old.el);
  keep.set(it,{el:p,sig:sig})
 });
 items.forEach(function(it){
  var p=keep.get(it).el,after=prev?prev.nextSibling:$('bg').nextSibling;
  if(p!==after)s.insertBefore(p,after);
  prev=p
 });
 nodes=keep;
 items.forEach(function(it){fit(nodes.get(it).el,it)});
 tick()
}
function s_clear(){$('stage').querySelectorAll('.pin').forEach(function(p){p.remove()})}
function redraw(){nodes=new Map();s_clear();draw()}
function rescale(){
 var s=$('stage'),size=Number(pref('size',1))||1;s.style.setProperty('--size',size);
 s.style.setProperty('--k',isGrid()?size:Math.max(.72,Math.min(1.15,s.clientWidth/900))*size);draw()
}
function tick(){
 var d=new Date(),t=d.toLocaleTimeString('pl-PL',{hour:'2-digit',minute:'2-digit'}),day=d.toLocaleDateString('pl-PL',{weekday:'long',day:'numeric',month:'long'});
 document.querySelectorAll('.clock-t').forEach(function(e){e.textContent=t});
 document.querySelectorAll('.clock-d').forEach(function(e){e.textContent=day});
 var b=$('saverbox');b.firstChild.textContent=t;b.lastChild.textContent=day;b.style.top=(10+(d.getMinutes()%6)*12)+'%'
}

function sheet(id){['panel','viewpanel','screenpanel'].forEach(function(s){$(s).style.display=s===id?'block':'none'})}
function closeSheets(){picked=null;sheet('')}
function openPanel(it){
 picked=it;var o=it.path?objs[it.path]:null,k=it.kind||'';
 var kinds=[['','zwykła']];
 if(o&&o.type!=='text'&&o.type!=='scene'&&o.type!=='cover'&&o.type!=='climate'){kinds.push(['graph','wykres historii']);if(!switchy(o))kinds.push(['gauge','wskaźnik'])}
 if(o&&o.level!==undefined)kinds.push(['slider','suwak jasności']);
 var sel=$('p-kind');sel.innerHTML='';kinds.forEach(function(c){sel.add(new Option(c[1],c[0]))});
 var to=$('p-view');to.innerHTML='';views.forEach(function(v){to.add(new Option(v.name,v.id))});
 var show={all:true,text:k==='text',url:k==='web'||k==='image',link:k==='link',obj:!!it.path,range:k==='gauge',
  act:k==='link'||k==='alloff'||!!(o&&o.control),vval:it.vis==='above'||it.vis==='below'};
 $('panel').querySelectorAll('[data-f]').forEach(function(e){e.style.display=show[e.dataset.f]?'':'none'});
 $('p-label').value=it.label||'';$('p-label').placeholder=o?o.name:'';
 ['text','url','icon'].forEach(function(f){$('p-'+f).value=it[f]||''});
 ['min','max','vval'].forEach(function(f){$('p-'+f).value=typeof it[f]==='number'?it[f]:''});
 $('p-view').value=it.view||'';sel.value=k;$('p-color').value=it.color||'#ffc440';
 $('p-alpha').value=typeof it.alpha==='number'?it.alpha:15;$('p-shape').value=it.shape||'';$('p-scale').value=it.scale||'';
 $('p-hold').checked=!!it.hold;$('p-vis').value=it.vis||'';
 sheet('panel')
}
function change(key,value){
 if(!picked)return;
 if(value===''||value===false||value===undefined||(typeof value==='number'&&isNaN(value)))delete picked[key];else picked[key]=value;
 draw();save();
 if(key==='vis'||key==='kind'){loadHistory();openPanel(picked)}
}
function number(v){return v===''?'':Number(v)}
['label','text','url','icon','color','shape','kind','vis'].forEach(function(f){$('p-'+f).onchange=function(){change(f,this.value.trim())}});
['alpha','min','max','vval','view','scale'].forEach(function(f){$('p-'+f).onchange=function(){change(f,number(this.value))}});
$('p-hold').onchange=function(){change('hold',this.checked)};
$('p-all').onclick=function(){
 if(!picked)return;
 items.forEach(function(i){['color','alpha','shape','scale'].forEach(function(k){if(picked[k]===undefined)delete i[k];else i[k]=picked[k]})});
 save();draw();msg('Zastosowano w tym widoku')
};
$('p-close').onclick=$('v-close').onclick=$('s-close').onclick=closeSheets;

function fillAdd(){
 var s=$('add');s.innerHTML='';s.add(new Option('+ Dodaj',''));
 function group(name){var g=el('optgroup');g.label=name;s.appendChild(g);return g}
 var cards=group('Karty');Object.keys(CARDS).forEach(function(k){cards.appendChild(new Option(CARDS[k],'card:'+k))});
 var used={};items.forEach(function(i){if(i.path)used[i.path]=1});
 var free=Object.keys(objs).map(function(k){return objs[k]}).filter(function(o){return !used[o.path]})
  .sort(function(a,b){return ((a.area||'')+a.name).localeCompare((b.area||'')+b.name,'pl')});
 var areas={};free.forEach(function(o){if(o.area)areas[o.area]=(areas[o.area]||0)+1});
 if(Object.keys(areas).length){var all=group('Cały obszar naraz');Object.keys(areas).forEach(function(a){all.appendChild(new Option(a+' ('+areas[a]+')','area:'+a))})}
 var g=group('Obiekty');free.forEach(function(o){g.appendChild(new Option((o.area?o.area+' · ':'')+o.name+' ('+o.type+')',o.path))})
}
$('add').onchange=function(){
 var v=this.value;if(!v)return;
 function add(it){if(items.length>=100)return;var n=items.length;it.x=20+(n%5)*15;it.y=25+(Math.floor(n/5)%4)*18;items.push(it)}
 if(v.indexOf('card:')===0){var it={kind:v.slice(5)};if(it.kind==='link')it.view=views[0].id;add(it);save();draw();openPanel(it)}
 else{
  if(v.indexOf('area:')===0)Object.keys(objs).forEach(function(p){if(objs[p].area===v.slice(5)&&!items.some(function(i){return i.path===p}))add({path:p})});
  else add({path:v});
  save();draw()
 }
 fillAdd()
};

function showPhoto(){
 var b=$('bg'),s=$('stage'),d=!isGrid()&&views[cur]&&photos[views[cur].id];
 s.classList.toggle('grid',!!isGrid());
 if(d){if(b.getAttribute('src')!==d)b.src=d;b.hidden=false;s.classList.remove('empty')}
 else{b.removeAttribute('src');b.hidden=true;s.classList.toggle('empty',!isGrid())}
 $('photobtn').style.display=isGrid()?'none':'';
 rescale()
}
function tabs(){
 var t=$('tabs');t.innerHTML='';
 views.forEach(function(v,n){var b=el('button',n===cur?'active':'',v.name);b.onclick=function(){show(n)};t.appendChild(b)})
}
function show(n){
 closeSheets();document.body.classList.remove('menu');
 cur=Math.max(0,Math.min(views.length-1,n));var v=views[cur];items=v.items;setPref('view',v.id);
 tabs();fillAdd();nodes=new Map();s_clear();showPhoto();loadHistory();
 if(!isGrid())api('photo/'+v.id).then(function(r){photos[v.id]=r.photo||'';showPhoto()}).catch(function(e){msg('Błąd: '+e.message)})
}
function applyTheme(){document.body.classList.remove('light','black','blue');if(theme)document.body.classList.add(theme)}
function load(){
 // adres z #2 przypina urządzenie do widoku numer 2
 var want=Number(location.hash.slice(1))||Number(pref('view',0));
 if(views[cur])want=views[cur].id;
 return api('layout').then(function(r){
  views=r.views.map(function(v){return{id:v.id,name:v.name,type:v.type,items:Array.isArray(v.items)?v.items:[]}});
  theme=r.theme||'';applyTheme();
  var n=0;views.forEach(function(v,i){if(v.id===want)n=i});
  return refresh().then(function(){show(n)})
 }).catch(function(e){msg('Błąd: '+e.message)})
}
function refresh(){
 return api('state').then(function(r){
  objs={};(Array.isArray(r.objects)?r.objects:[]).forEach(function(o){objs[o.path]=o});draw();
  var w=$('stale');w.style.display=r.stale?'block':'none';
  if(r.stale)w.textContent='Plugin ma wersję '+r.stale+', a ta strona '+r.module+'. W vCLU: Plugins → www dash → Konfiguruj → zapisz moduł od nowa.'
 }).catch(function(){msg('Brak połączenia z vCLU')})
}
function loadHistory(){
 items.forEach(function(it){
  if(it.kind!=='graph'||!it.path)return;
  var h=hist[it.path];if(h&&Date.now()-h.at<30000)return;
  hist[it.path]={at:Date.now(),points:h?h.points:[]};
  api('history',JSON.stringify({path:it.path})).then(function(r){hist[it.path]={at:Date.now()+1,points:Array.isArray(r.points)?r.points:[]};draw()}).catch(function(){})
 })
}

function setEditing(on){closeSheets();editing=on;document.body.classList.toggle('edit',on);document.body.classList.remove('menu');$('edit').textContent=on?'Gotowe':'Edytuj';fillAdd();redraw()}
// przed edycją pobierz aktualny układ (mógł go zmienić inny ekran)
$('edit').onclick=function(){if(editing)setEditing(false);else load().then(function(){setEditing(true)})};
$('burger').onclick=function(){document.body.classList.toggle('menu')};
$('newview').onclick=function(){
 var free=[1,2,3,4,5,6].filter(function(i){return !views.some(function(v){return v.id===i})})[0];
 if(!free){msg('Najwyżej 6 widoków');return}
 views.push({id:free,name:'Widok '+free,items:[]});photos[free]='';save();show(views.length-1);openView()
};
function openView(){$('v-name').value=views[cur].name;$('v-type').value=views[cur].type||'';sheet('viewpanel')}
$('viewcfg').onclick=openView;
$('v-name').onchange=function(){var n=this.value.trim();if(!n)return;views[cur].name=n;save();tabs();draw()};
$('v-type').onchange=function(){if(this.value)views[cur].type=this.value;else delete views[cur].type;save();var p=$('viewpanel').style.display;show(cur);if(p==='block')openView()};
$('v-left').onclick=function(){if(cur<1)return;var v=views.splice(cur,1)[0];views.splice(cur-1,0,v);cur--;save();tabs()};
$('v-del').onclick=function(){
 if(views.length<2){msg('Musi zostać jeden widok');return}
 if(!confirm('Usunąć widok „'+views[cur].name+'” razem ze zdjęciem?'))return;
 delete photos[views[cur].id];views.splice(cur,1);save();show(0)
};
function applyScreen(){document.body.classList.toggle('kiosk',pref('kiosk','')==='1');rescale()}
$('screencfg').onclick=function(){
 $('s-theme').value=theme;$('s-size').value=String(Number(pref('size',1)));$('s-kiosk').checked=pref('kiosk','')==='1';
 $('s-saver').value=pref('saver','0');$('s-home').value=pref('home','0');sheet('screenpanel')
};
$('s-theme').onchange=function(){theme=this.value;applyTheme();save();redraw()};
$('s-size').onchange=function(){setPref('size',this.value);rescale()};
$('s-kiosk').onchange=function(){setPref('kiosk',this.checked?'1':'');applyScreen()};
$('s-saver').onchange=function(){setPref('saver',this.value)};
$('s-home').onchange=function(){setPref('home',this.value)};
$('s-full').onclick=function(){var d=document.documentElement;if(document.fullscreenElement)document.exitFullscreen();else if(d.requestFullscreen)d.requestFullscreen()};
$('file').onchange=function(){
 var f=this.files[0];if(!f)return;var id=views[cur].id,img=new Image(),url=URL.createObjectURL(f);
 img.onload=function(){
  var w=1280,q=0.78,d;
  do{var k=Math.min(1,w/img.width),c=el('canvas');c.width=Math.round(img.width*k);c.height=Math.round(img.height*k);
   c.getContext('2d').drawImage(img,0,0,c.width,c.height);d=c.toDataURL('image/jpeg',q);w=Math.round(w*.85);q=Math.max(.55,q-.05)}while(d.length>190000&&w>400);
  URL.revokeObjectURL(url);
  api('photo/'+id,d,'text/plain').then(function(){photos[id]=d;showPhoto();msg('Zdjęcie zapisane')}).catch(function(e){msg('Błąd: '+e.message)})
 };
 img.onerror=function(){msg('Nie można otworzyć tego pliku')};img.src=url;this.value=''
};
['pointerdown','keydown'].forEach(function(t){document.addEventListener(t,function(){touched=Date.now()},true)});
// dotknięcie wygaszacza tylko go zamyka, niczego pod spodem nie przełącza
$('saver').onclick=function(e){e.stopPropagation();this.style.display='none'};
setInterval(function(){
 tick();var idle=(Date.now()-touched)/1000,s=Number(pref('saver',0))*60,h=Number(pref('home',0));
 if(editing)return;
 if(s&&idle>s)$('saver').style.display='block';
 if(h&&idle>h&&cur!==0)show(0)
},1000);
// obrazy z kamer odświeżane co 5 s
setInterval(function(){document.querySelectorAll('.pin.image img').forEach(function(i){
 var base=i.dataset.base||(i.dataset.base=i.getAttribute('src'));i.src=base+(base.indexOf('?')<0?'?':'&')+'_='+Date.now()})},5000);
$('bg').onload=rescale;window.addEventListener('resize',rescale);window.addEventListener('hashchange',function(){var n=Number(location.hash.slice(1));views.forEach(function(v,i){if(v.id===n)show(i)})});
applyScreen();load();
setInterval(refresh,2000);setInterval(loadHistory,60000);
</script></body></html>]==]

-- Logowanie sprawdza plugin: hasło nie jest zapisane w tym pliku.
local function guard(handler)
  return function(req)
    local p = Plugin.getPlugin("@vonxavier/www-dash")
    local header = req.headers and req.headers["Authorization"] or ""
    if not p or p:check(header) ~= true then
      return { status = 401, body = "Wymagane logowanie",
               headers = { ["WWW-Authenticate"] = 'Basic realm="www dash", charset="UTF-8"',
                           ["Content-Type"] = "text/plain; charset=utf-8" } }
    end
    return handler(req)
  end
end

local function route(path, methods, handler)
  HTTPServer:on(path, methods, guard(handler))
end

HTTPServer:start(PORT)   -- jeśli serwer już działa, zostaje

route("/dashboard/www", "GET", function() return reply(200, "text/html; charset=utf-8", PAGE) end)

route("/dashboard/api/state", "GET", function()
  local list = {}
  for path, h in pairs(ExposedObjects:list()) do
    local ok, d = pcall(describe, path, h)
    if ok and d then list[#list + 1] = d end
  end
  -- aktualizacja pluginu nie nadpisuje modułu: strona o tym przypomina
  local p = Plugin.getPlugin("@vonxavier/www-dash")
  local latest = p and p:getVersion()
  return json({ objects = list, module = VERSION, stale = latest ~= VERSION and latest or nil })
end)

local function failed(path, what, err)
  Logger:getShared():warn("[WWW] " .. path .. " " .. what .. ": " .. tostring(err))
  return text(500, "Nie udało się wykonać")
end

route("/dashboard/api/set", "POST", function(req)
  if not ours(req) then return text(403, "Odrzucone") end
  local data = JSON:decode(req.body)
  if type(data) ~= "table" or type(data.path) ~= "string" then return text(400, "Złe dane") end
  local h = ExposedObjects:get(data.path)
  local d = h and describe(data.path, h)
  if not d or not d.control then return text(403, "Tym obiektem nie można sterować") end
  local ok, result
  if d.type == "cover" then
    local method = ({ up = "open", down = "close", stop = "stop" })[data.cmd]
    if not method or not has(h.object, method) then return text(400, "Złe polecenie") end
    ok, result = pcall(h.object[method], h.object)
  elseif d.type == "scene" then
    if data.run ~= true then return text(400, "Złe dane") end
    ok, result = pcall(h.executeScene, h)
  elseif d.type == "climate" then
    if type(data.target) ~= "number" or data.target < d.min or data.target > d.max then return text(400, "Złe dane") end
    ok, result = pcall(h.setValue, h, data.target)
  elseif data.level ~= nil then
    local n = data.level
    if d.level == nil or type(n) ~= "number" or n < 0 or n > 100 then return text(400, "Złe dane") end
    if has(h.object, "setBrightness") then ok, result = pcall(h.object.setBrightness, h.object, n)
    else ok, result = pcall(h.setValue, h, n / 100) end
  else
    if type(data.on) ~= "boolean" then return text(400, "Złe dane") end
    ok, result = pcall(h.setValue, h, data.on and 1 or 0)
  end
  if not ok then return failed(data.path, "sterowanie", result) end
  if result == false then return text(500, "Nie udało się wykonać") end
  return json({ ok = true })
end)

-- Historia zmian jednego obiektu (do wykresu), od najstarszej
route("/dashboard/api/history", "POST", function(req)
  if not ours(req) then return text(403, "Odrzucone") end
  local data = JSON:decode(req.body)
  local h = type(data) == "table" and type(data.path) == "string" and ExposedObjects:get(data.path)
  if not h or not describe(data.path, h) then return text(404, "Brak obiektu") end
  local points = {}
  local ok, raw = pcall(ExposedObjects.getHistory, data.path, 200)
  local list = ok and type(raw) == "string" and JSON:decode(raw)
  if type(list) == "table" then
    for i = #list, 1, -1 do
      local e = list[i]
      local v = e.value
      if type(v) == "boolean" then v = v and 1 or 0 end
      if tonumber(v) and tonumber(e.atMs) then points[#points + 1] = { tonumber(e.atMs), tonumber(v) } end
    end
  end
  return json({ points = points })
end)

local function str(v, max)
  if type(v) == "string" and v ~= "" and #v <= max then return v end
end
local function num(v, min, max)
  if type(v) == "number" and v >= min and v <= max then return v end
end

local function cleanItem(it)
  if type(it) ~= "table" then return nil end
  local kind = KINDS[it.kind] and it.kind or nil
  local path = str(it.path, 200)
  if not path and not (kind == "clock" or kind == "text" or kind == "link" or kind == "web"
                       or kind == "image" or kind == "alloff") then return nil end
  local url = str(it.url, 500)
  if url and not url:match("^https?://") then url = nil end
  return {
    path = path, kind = kind, url = url,
    x = num(it.x, 0, 100) or 50, y = num(it.y, 0, 100) or 50,
    label = str(it.label, 160), icon = str(it.icon, 16), text = str(it.text, 600),
    color = type(it.color) == "string" and it.color:match("^#%x%x%x%x%x%x$") and it.color or nil,
    alpha = num(it.alpha, 0, 100), scale = num(it.scale, 0.5, 4),
    shape = SHAPES[it.shape] and it.shape or nil,
    hold = it.hold == true or nil,
    vis = VIS[it.vis] and it.vis or nil, vval = num(it.vval, -1e9, 1e9),
    min = num(it.min, -1e9, 1e9), max = num(it.max, -1e9, 1e9),
    view = num(it.view, 1, MAX_VIEWS),
  }
end

route("/dashboard/api/layout", "GET,POST", function(req)
  if req.method == "GET" then
    local t = layout:toTable()
    return json({ views = t.views, theme = t.theme })
  end
  if not ours(req) then return text(403, "Odrzucone") end
  local data = JSON:decode(req.body)
  if type(data) ~= "table" or type(data.views) ~= "table" then return text(400, "Złe dane") end
  local views, used = {}, {}
  for _, v in ipairs(data.views) do
    local id = type(v) == "table" and v.id
    if type(id) == "number" and photos[id] and not used[id] and type(v.items) == "table" then
      used[id] = true
      local items = {}
      for _, it in ipairs(v.items) do
        local c = #items < 100 and cleanItem(it)
        if c then items[#items + 1] = c end
      end
      views[#views + 1] = { id = id, name = str(v.name, 120) or ("Widok " .. id),
                            type = v.type == "grid" and "grid" or nil, items = items }
    end
  end
  if #views == 0 then return text(400, "Złe dane") end
  layout.views = views
  layout.theme = THEMES[data.theme] and data.theme or nil
  layout.items = nil
  layout:save()
  for i = 1, MAX_VIEWS do
    if not used[i] and photos[i].data ~= "" then photos[i].data = ""; photos[i]:save() end
  end
  return json({ ok = true })
end)

for i = 1, MAX_VIEWS do
  route("/dashboard/api/photo/" .. i, "GET,POST", function(req)
    if req.method == "GET" then return json({ photo = photos[i].data }) end
    if not ours(req) then return text(403, "Odrzucone") end
    local d = req.body or ""
    if d:sub(1, 23) ~= "data:image/jpeg;base64," or #d > 200000 then return text(400, "Złe zdjęcie") end
    photos[i].data = d
    photos[i]:save()
    return json({ ok = true })
  end)
end

Logger:getShared():info("[WWW] Dashboard: port " .. PORT .. " /dashboard/www")
]===]

plugin:moduleCode(function(cfg)
  local port = math.floor(tonumber(cfg and cfg.port) or 8081)
  if port < 1024 or port > 65535 then port = 8081 end
  local code = TEMPLATE:gsub("@@PORT@@", tostring(port)):gsub("@@VERSION@@", VERSION)
  return code
end)

return plugin
