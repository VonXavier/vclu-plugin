-- @vonxavier/www-dash (Plugin API 2)
-- Kreator generuje moduł, który podaje stronę /dashboard/www przez HTTPServer.
-- Login i hasło zostają w pluginie (hasło w sekretach); moduł tylko pyta o zgodność.

local plugin = Plugin:new("www-dash", {
  name = "www dash",
  version = "0.3.0"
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

--- Czy nagłówek Authorization pasuje do loginu i hasła z kreatora
function plugin:check(header)
  if problem() or type(header) ~= "string" then return false end
  return header == "Basic " .. base64(username .. ":" .. plugin:secret("password"))
end

local TEMPLATE = [===[
-- Dashboard WWW (plugin www dash). Adres: http://IP-vclu:@@PORT@@/dashboard/www
local PORT = @@PORT@@

local SWITCHABLE = { switch = true, light = true, dimmer = true }
local READABLE = { temperature = true, humidity = true, sensor = true, motion = true, occupancy = true,
                   illuminance = true, power = true, energy = true, number = true, text = true }
-- Nazwy wymagające przytrzymania
local SENSITIVE = { "BRAMA", "GARA", "ALARM", "ZAMEK", "DRZWI", "FURT", "GATE", "DOOR", "LOCK" }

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

-- Roleta: pozycja 0 = zamknięta, 100 = otwarta; ruch 1 = w górę, 2 = w dół
local function describeCover(d, h)
  local o, obj = h.options or {}, h.object
  local grenton = type(obj) == "table" and obj._hasPosition ~= nil
  if not (grenton and obj._hasPosition == false) then
    local pos
    if type(obj) == "table" and type(obj.getPosition) == "function" then pos = call(obj, "getPosition")
    else pos = h:getValue() end
    d.value = tonumber(pos)
  end
  if grenton then d.movement = tonumber(call(obj, "getState")) end
  d.control = type(obj) == "table" and type(obj.open) == "function" and type(obj.close) == "function"
    and not o.readonly and not o.pin
  d.stop = type(obj) == "table" and type(obj.stop) == "function"
  return d
end

local function describe(path, h)
  local o = h.options or {}
  if not (h.type == "cover" or SWITCHABLE[h.type] or READABLE[h.type]) then return nil end
  local d = { path = path, type = h.type, name = tostring(o.name or path), area = o.area, hold = sensitive(path, o) }
  if h.type == "cover" then return describeCover(d, h) end
  local v = h:getValue()
  if type(v) == "boolean" then v = v and 1 or 0 end
  if type(v) ~= "number" and type(v) ~= "string" then v = nil end
  d.value = v
  d.control = SWITCHABLE[h.type] == true and not o.readonly and not o.pin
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
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
body{margin:0;background:#0e1a20;color:#eef5f4;font:15px system-ui,sans-serif}
header{display:flex;gap:8px;align-items:center;padding:8px;flex-wrap:wrap}
#tabs{display:flex;gap:6px;flex-wrap:wrap;margin-right:auto}
#tabs button.active{background:#7fd1c1;color:#06231e;font-weight:700}
.btns{display:flex;gap:4px;justify-content:center;margin-top:4px}
.btns button{padding:.45em 0;width:2.9em;border-radius:.6em;touch-action:none}
.btns button.holding{outline:3px solid #7fd1c1}
.edit .btns{pointer-events:none;opacity:.5}
button,select,.btn{background:#26424a;color:inherit;border:0;border-radius:10px;padding:10px 12px;font:inherit;max-width:100%}
#stage{position:relative;margin:0 auto;max-width:100%;width:fit-content;min-width:min(100%,320px)}
#bg{display:block;max-width:100%;max-height:calc(100vh - 70px)}
#stage.empty{width:100%;height:calc(100vh - 70px);background:#14262d}
.pin{position:absolute;transform:translate(-50%,-50%);width:max-content;min-width:4.9em;max-width:11.5em;text-align:center;overflow-wrap:anywhere;line-height:1.2;
 background:rgba(20,38,45,.85);border:2px solid #4b6a72;border-radius:1em;padding:.4em .65em;user-select:none;cursor:pointer;font-size:calc(13px * var(--k,1))}
.pin i{display:block;font-style:normal;font-weight:700;font-size:1.15em}
.pin.on{background:rgba(255,196,64,.95);border-color:#ffe0a0;color:#231a00}
.pin.off-line{opacity:.45}
.pin.holding{outline:4px solid #7fd1c1}
.edit .pin{touch-action:none;cursor:move;border-style:dashed}
.rm,.cfg{position:absolute;top:-10px;width:24px;height:24px;border-radius:12px;color:#fff;font-size:14px;line-height:24px;display:none}
.rm{right:-10px;background:#c0453a}.cfg{left:-10px;background:#2f7d74}
.edit .rm,.edit .cfg{display:block}
.pin.circle{border-radius:50%;display:flex;flex-direction:column;align-items:center;justify-content:center;padding:.5em}
.pin.clear{text-shadow:0 0 4px #000,0 0 2px #000;color:#fff}
#panel{position:fixed;left:0;right:0;bottom:0;margin:0 auto;max-width:420px;background:#1b3138;border-radius:16px 16px 0 0;padding:14px;display:none;z-index:5;box-shadow:0 -4px 20px #0008}
#panel label{display:flex;gap:10px;align-items:center;justify-content:space-between;margin-bottom:10px}
#panel input[type=text],#panel input[type=range],#panel select{flex:1;min-width:0}
#panel input[type=text]{background:#0e1a20;color:inherit;border:1px solid #4b6a72;border-radius:8px;padding:9px;font:inherit}
#panel input[type=color]{width:64px;height:38px;border:0;background:none}
#panel div{display:flex;gap:8px;justify-content:flex-end;flex-wrap:wrap}
.only-edit{display:none}.edit .only-edit{display:inline-block}
#msg{position:fixed;bottom:10px;left:50%;transform:translateX(-50%);background:#000c;padding:8px 14px;border-radius:10px;display:none}
</style></head><body>
<header><div id="tabs"></div>
<button id="newview" class="only-edit">+ Widok</button>
<button id="rename" class="only-edit">Nazwa</button>
<button id="delview" class="only-edit">Usuń widok</button>
<select id="size" class="only-edit" aria-label="Rozmiar kafelków"><option value="0.8">Kafelki: małe</option><option value="1" selected>Kafelki: średnie</option><option value="1.3">Kafelki: duże</option></select>
<select id="add" class="only-edit"></select>
<label class="btn only-edit">Zdjęcie<input id="file" type="file" accept="image/*" hidden></label>
<button id="edit">Edytuj</button></header>
<div id="stage" class="empty"><img id="bg" alt="" hidden></div>
<div id="msg"></div>
<div id="panel">
<label>Nazwa <input id="p-name" type="text" maxlength="40"></label>
<label id="p-colorrow">Kolor po włączeniu <input id="p-color" type="color"></label>
<label>Przezroczystość <input id="p-alpha" type="range" min="0" max="100" step="5"></label>
<label>Kształt <select id="p-shape"><option value="">kafelek</option><option value="circle">koło</option></select></label>
<div><button id="p-all">Wygląd dla wszystkich w widoku</button><button id="p-close">Zamknij</button></div>
</div>
<script>
var $=function(i){return document.getElementById(i)};
var views=[],cur=0,items=[],objs={},photos={},editing=false,dragging=false,last="";
function msg(t){var m=$('msg');m.textContent=t;m.style.display='block';clearTimeout(m.t);m.t=setTimeout(function(){m.style.display='none'},2500)}
function api(path,body,type){
 var o={credentials:'same-origin'};
 if(body!==undefined){o.method='POST';o.headers={'X-Dash':'1','Content-Type':type||'application/json'};o.body=body}
 return fetch('/dashboard/api/'+path,o).then(function(r){if(!r.ok)return r.text().then(function(t){throw new Error(t)});return r.json()})
}
function save(){api('layout',JSON.stringify({views:views})).catch(function(e){msg('Błąd zapisu: '+e.message)})}
function label(o){
 if(!o)return 'brak';
 if(o.value===undefined||o.value===null)return '?';
 if(o.type==='switch'||o.type==='light'||o.type==='dimmer')return Number(o.value)>0?'wł.':'wył.';
 if(o.type==='temperature')return Number(o.value).toFixed(1)+' °C';
 if(o.type==='humidity')return Math.round(o.value)+' %';
 return String(o.value)
}
function coverLabel(o){
 if(o.movement===1)return '▲ w górę';
 if(o.movement===2)return '▼ w dół';
 if(o.value===undefined||o.value===null)return 'stoi';
 var p=Math.round(o.value);return p<=0?'zamknięta':p>=100?'otwarta':p+' %'
}
function draw(){
 if(dragging)return;
 // przerysowanie tylko po zmianie, żeby nie gubić dotknięć
 var sig=JSON.stringify([cur,editing,items,items.map(function(i){return objs[i.path]})]);
 if(sig===last)return;last=sig;
 var s=$('stage');s.querySelectorAll('.pin').forEach(function(p){p.remove()});
 items.forEach(function(it,n){
  var o=objs[it.path],p=document.createElement('div'),sw=o&&(o.type==='switch'||o.type==='light'||o.type==='dimmer');
  p.className='pin'+(sw&&Number(o.value)>0?' on':'')+(o?'':' off-line');
  p.style.left=it.x+'%';p.style.top=it.y+'%';
  p.textContent=it.label||(o?o.name:it.path).replace(/_/g,' ');
  var i=document.createElement('i');i.textContent=o&&o.type==='cover'?coverLabel(o):label(o);p.appendChild(i);
  if(o&&o.type==='cover'&&o.control)p.appendChild(coverButtons(o));
  var rm=document.createElement('span');rm.className='rm';rm.textContent='×';p.appendChild(rm);
  rm.onpointerdown=function(e){e.stopPropagation()};
  rm.onclick=function(e){e.stopPropagation();closePanel();items.splice(n,1);save();draw();fillAdd()};
  var cfg=document.createElement('span');cfg.className='cfg';cfg.textContent='⚙';p.appendChild(cfg);
  cfg.onpointerdown=function(e){e.stopPropagation()};
  cfg.onclick=function(e){e.stopPropagation();openPanel(it,o)};
  style(p,it,sw&&Number(o.value)>0);
  if(editing)drag(p,it);else if(sw&&o.control)press(p,o.hold,function(){send({path:o.path,on:!(Number(o.value)>0)})});
  p.oncontextmenu=function(e){e.preventDefault()};
  s.appendChild(p);if(it.shape==='circle')round(p);fit(p,it)
 })
}
// kafelek nie wychodzi poza zdjęcie (zapisana pozycja się nie zmienia)
function fit(p,it){
 var s=$('stage');
 function side(v,size,own){var half=own/2;return size>own?Math.max(half,Math.min(size-half,v/100*size))+'px':'50%'}
 p.style.left=side(it.x,s.clientWidth,p.offsetWidth);p.style.top=side(it.y,s.clientHeight,p.offsetHeight)
}
// wielkość kafelków zależy od szerokości zdjęcia i wyboru na tym urządzeniu
var size=1;try{size=Number(localStorage.getItem('wwwdash_size'))||1}catch(e){}
function rescale(){
 var s=$('stage');s.style.setProperty('--k',Math.max(.72,Math.min(1.15,s.clientWidth/900))*size);last='';draw()
}
// kolor i przezroczystość tła; przy mocnej przezroczystości napis dostaje cień
function rgb(hex){return[1,3,5].map(function(i){return parseInt(hex.substr(i,2),16)})}
function alphaOf(it){return typeof it.alpha==='number'?it.alpha:15}
function style(p,it,on){
 var t=alphaOf(it),c=rgb(on?(it.color||'#ffc440'):'#14262d'),a=1-t/100;
 p.style.background='rgba('+c+','+a+')';
 if(on){p.style.color=(c[0]*.299+c[1]*.587+c[2]*.114)>140?'#231a00':'#fff';p.style.borderColor=it.color||'#ffe0a0'}
 if(t>=50){p.classList.add('clear');p.style.color=''}
}
function round(p){p.classList.add('circle');var d=Math.max(p.offsetWidth,p.offsetHeight);p.style.maxWidth='none';p.style.width=p.style.height=d+'px'}
var picked=null;
function openPanel(it,o){
 picked=it;var sw=o&&(o.type==='switch'||o.type==='light'||o.type==='dimmer');
 $('p-name').value=it.label||'';$('p-name').placeholder=o?o.name:it.path;
 $('p-colorrow').style.display=sw?'':'none';$('p-color').value=it.color||'#ffc440';
 $('p-alpha').value=alphaOf(it);$('p-shape').value=it.shape||'';
 $('panel').style.display='block'
}
function closePanel(){picked=null;$('panel').style.display='none'}
function change(key,value,store){
 if(!picked)return;
 if(value===''||value===undefined)delete picked[key];else picked[key]=value;
 draw();if(store)save()
}
$('p-name').oninput=function(){change('label',this.value.trim(),false)};
$('p-name').onchange=function(){change('label',this.value.trim(),true)};
$('p-color').oninput=function(){change('color',this.value,false)};
$('p-color').onchange=function(){change('color',this.value,true)};
$('p-alpha').oninput=function(){change('alpha',Number(this.value),false)};
$('p-alpha').onchange=function(){change('alpha',Number(this.value),true)};
$('p-shape').onchange=function(){change('shape',this.value,true)};
$('p-all').onclick=function(){
 if(!picked)return;
 items.forEach(function(i){['color','alpha','shape'].forEach(function(k){if(picked[k]===undefined)delete i[k];else i[k]=picked[k]})});
 save();draw();msg('Zastosowano w tym widoku')
};
$('p-close').onclick=closePanel;
function send(cmd){
 api('set',JSON.stringify(cmd)).then(function(){setTimeout(refresh,300)}).catch(function(e){msg(e.message)})
}
// dotknięcie albo przytrzymanie 800 ms (obiekty wrażliwe)
function press(el,hold,action){
 if(!hold){el.onclick=action;return}
 var timer,held=false;
 function end(){clearTimeout(timer);if(held){held=false;dragging=false;el.classList.remove('holding')}}
 el.onpointerdown=function(){held=true;dragging=true;el.classList.add('holding');timer=setTimeout(function(){end();action()},800)};
 el.onpointerup=el.onpointerleave=el.onpointercancel=end;
 el.onclick=function(){msg('Przytrzymaj, aby przełączyć')};
}
function coverButtons(o){
 var box=document.createElement('div');box.className='btns';
 [['up','▲','W górę'],['stop','■','Stop'],['down','▼','W dół']].forEach(function(c){
  if(c[0]==='stop'&&!o.stop)return;
  var b=document.createElement('button');b.textContent=c[1];b.setAttribute('aria-label',c[2]);b.dataset.cmd=c[0];
  press(b,o.hold&&c[0]!=='stop',function(){send({path:o.path,cmd:c[0]})});
  box.appendChild(b)
 });
 return box
}
function drag(p,it){
 p.onpointerdown=function(e){
  if(e.target.className==='rm'||e.target.className==='cfg')return;
  dragging=true;p.setPointerCapture(e.pointerId);
  p.onpointermove=function(ev){var r=$('stage').getBoundingClientRect();
   it.x=Math.round(Math.max(0,Math.min(100,(ev.clientX-r.left)/r.width*100))*10)/10;
   it.y=Math.round(Math.max(0,Math.min(100,(ev.clientY-r.top)/r.height*100))*10)/10;
   p.style.left=it.x+'%';p.style.top=it.y+'%'};
  p.onpointerup=p.onpointercancel=function(){p.onpointermove=null;dragging=false;save();fit(p,it)};
 }
}
function fillAdd(){
 var s=$('add');s.innerHTML='';s.add(new Option('+ Dodaj obiekt',''));
 var used={};items.forEach(function(i){used[i.path]=1});
 Object.keys(objs).map(function(k){return objs[k]}).filter(function(o){return !used[o.path]})
  .sort(function(a,b){return ((a.area||'')+a.name).localeCompare((b.area||'')+b.name,'pl')})
  .forEach(function(o){s.add(new Option((o.area?o.area+' · ':'')+o.name+' ('+o.type+')',o.path))})
}
function refresh(){
 return api('state').then(function(r){
  objs={};(Array.isArray(r.objects)?r.objects:[]).forEach(function(o){objs[o.path]=o});draw()
 }).catch(function(){msg('Brak połączenia z vCLU')})
}
function showPhoto(){
 var b=$('bg'),d=views[cur]&&photos[views[cur].id];
 if(d){b.src=d;b.hidden=false;$('stage').classList.remove('empty')}
 else{b.removeAttribute('src');b.hidden=true;$('stage').classList.add('empty')}
 rescale()
}
function tabs(){
 var t=$('tabs');t.innerHTML='';
 views.forEach(function(v,n){var b=document.createElement('button');b.textContent=v.name;
  if(n===cur)b.className='active';b.onclick=function(){show(n)};t.appendChild(b)})
}
function show(n){
 closePanel();
 cur=Math.max(0,Math.min(views.length-1,n));var v=views[cur];items=v.items;
 try{localStorage.setItem('wwwdash_view',v.id)}catch(e){}
 tabs();fillAdd();showPhoto();draw();
 api('photo/'+v.id).then(function(r){photos[v.id]=r.photo||'';showPhoto()}).catch(function(e){msg('Błąd: '+e.message)})
}
function load(){
 var want;try{want=Number(localStorage.getItem('wwwdash_view'))}catch(e){}
 if(views[cur])want=views[cur].id;
 return api('layout').then(function(r){
  views=r.views.map(function(v){return{id:v.id,name:v.name,items:Array.isArray(v.items)?v.items:[]}});
  var n=0;views.forEach(function(v,i){if(v.id===want)n=i});
  return refresh().then(function(){show(n)})
 }).catch(function(e){msg('Błąd: '+e.message)})
}
function setEditing(on){if(!on)closePanel();editing=on;document.body.classList.toggle('edit',on);$('edit').textContent=on?'Gotowe':'Edytuj';fillAdd();draw()}
// przed edycją pobierz aktualny układ (mógł go zmienić inny ekran)
$('edit').onclick=function(){if(editing)setEditing(false);else load().then(function(){setEditing(true)})};
$('newview').onclick=function(){
 var free=[1,2,3,4,5,6].filter(function(i){return !views.some(function(v){return v.id===i})})[0];
 if(!free){msg('Najwyżej 6 widoków');return}
 var name=(prompt('Nazwa widoku','Piętro')||'').trim().slice(0,30);if(!name)return;
 views.push({id:free,name:name,items:[]});photos[free]='';save();show(views.length-1)
};
$('rename').onclick=function(){
 var name=(prompt('Nazwa widoku',views[cur].name)||'').trim().slice(0,30);if(!name)return;
 views[cur].name=name;save();tabs()
};
$('delview').onclick=function(){
 if(views.length<2){msg('Musi zostać jeden widok');return}
 if(!confirm('Usunąć widok „'+views[cur].name+'” razem ze zdjęciem?'))return;
 delete photos[views[cur].id];views.splice(cur,1);save();show(0)
};
$('add').onchange=function(){if(!this.value)return;items.push({path:this.value,x:50,y:50});save();draw();fillAdd()};
$('file').onchange=function(){
 var f=this.files[0];if(!f)return;var id=views[cur].id;var img=new Image(),url=URL.createObjectURL(f);
 img.onload=function(){
  var w=1280,q=0.78,d;
  do{var k=Math.min(1,w/img.width),c=document.createElement('canvas');c.width=Math.round(img.width*k);c.height=Math.round(img.height*k);
   c.getContext('2d').drawImage(img,0,0,c.width,c.height);d=c.toDataURL('image/jpeg',q);w=Math.round(w*.85);q=Math.max(.55,q-.05)}while(d.length>190000&&w>400);
  URL.revokeObjectURL(url);
  api('photo/'+id,d,'text/plain').then(function(){photos[id]=d;showPhoto();msg('Zdjęcie zapisane')}).catch(function(e){msg('Błąd: '+e.message)})
 };
 img.onerror=function(){msg('Nie można otworzyć tego pliku')};img.src=url;this.value=''
};
$('bg').onload=rescale;window.addEventListener('resize',rescale);
$('size').value=String(size);
$('size').onchange=function(){size=Number(this.value);try{localStorage.setItem('wwwdash_size',size)}catch(e){}rescale()};
load();
setInterval(refresh,2000);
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
  return json({ objects = list })
end)

route("/dashboard/api/set", "POST", function(req)
  if not ours(req) then return text(403, "Odrzucone") end
  local data = JSON:decode(req.body)
  if type(data) ~= "table" or type(data.path) ~= "string" then return text(400, "Złe dane") end
  local h = ExposedObjects:get(data.path)
  local d = h and describe(data.path, h)
  if not d or not d.control then return text(403, "Tego obiektu nie można przełączać") end
  if d.type == "cover" then
    local method = ({ up = "open", down = "close", stop = "stop" })[data.cmd]
    if not method or type(h.object[method]) ~= "function" then return text(400, "Złe polecenie") end
    local ok, err = pcall(h.object[method], h.object)
    if not ok then
      Logger:getShared():warn("[WWW] " .. data.path .. " " .. method .. ": " .. tostring(err))
      return text(500, "Nie udało się sterować roletą")
    end
  else
    if type(data.on) ~= "boolean" then return text(400, "Złe dane") end
    if h:setValue(data.on and 1 or 0) == false then return text(500, "Nie udało się przełączyć") end
  end
  return json({ ok = true })
end)

local function cleanItems(list)
  local items = {}
  for _, it in ipairs(list) do
    if #items < 100 and type(it) == "table" and type(it.path) == "string"
       and type(it.x) == "number" and type(it.y) == "number" then
      local item = { path = it.path, x = it.x, y = it.y }
      if type(it.label) == "string" and it.label ~= "" and #it.label <= 160 then item.label = it.label end
      if type(it.color) == "string" and it.color:match("^#%x%x%x%x%x%x$") then item.color = it.color end
      if type(it.alpha) == "number" and it.alpha >= 0 and it.alpha <= 100 then item.alpha = it.alpha end
      if it.shape == "circle" then item.shape = "circle" end
      items[#items + 1] = item
    end
  end
  return items
end

route("/dashboard/api/layout", "GET,POST", function(req)
  if req.method == "GET" then return json({ views = layout:toTable().views }) end
  if not ours(req) then return text(403, "Odrzucone") end
  local data = JSON:decode(req.body)
  if type(data) ~= "table" or type(data.views) ~= "table" then return text(400, "Złe dane") end
  local views, used = {}, {}
  for _, v in ipairs(data.views) do
    local id = type(v) == "table" and v.id
    if type(id) == "number" and photos[id] and not used[id] and type(v.items) == "table" then
      used[id] = true
      local name = v.name
      if type(name) ~= "string" or name == "" or #name > 120 then name = "Widok " .. id end
      views[#views + 1] = { id = id, name = name, items = cleanItems(v.items) }
    end
  end
  if #views == 0 then return text(400, "Złe dane") end
  layout.views = views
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
  local code = TEMPLATE:gsub("@@PORT@@", tostring(port))
  return code
end)

return plugin
