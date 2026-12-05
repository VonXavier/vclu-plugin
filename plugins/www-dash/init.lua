-- @vonxavier/www-dash (Plugin API 2)
-- Kreator generuje moduł, który podaje stronę /dashboard/www przez HTTPServer.
-- Login i hasło zostają w pluginie (hasło w sekretach); moduł tylko pyta o zgodność.

local plugin = Plugin:new("www-dash", {
  name = "www dash",
  version = "0.1.0"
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

local layout = persist("wwwdash_layout", { items = {} })
local photo  = persist("wwwdash_photo", { data = "" })

local function sensitive(path, o)
  local s = (tostring(o.name or "") .. " " .. path):upper()
  for _, w in ipairs(SENSITIVE) do
    if s:find(w, 1, true) then return true end
  end
  return o.confirm == true
end

local function describe(path, h)
  local o = h.options or {}
  if not (SWITCHABLE[h.type] or READABLE[h.type]) then return nil end
  local v = h:getValue()
  if type(v) == "boolean" then v = v and 1 or 0 end
  if type(v) ~= "number" and type(v) ~= "string" then v = nil end
  return {
    path = path, type = h.type, name = tostring(o.name or path), area = o.area, value = v,
    control = SWITCHABLE[h.type] == true and not o.readonly and not o.pin,
    hold = sensitive(path, o),
  }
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
header b{margin-right:auto;font-size:18px}
button,select,.btn{background:#26424a;color:inherit;border:0;border-radius:10px;padding:10px 12px;font:inherit;max-width:100%}
#stage{position:relative;margin:0 auto;max-width:100%;width:fit-content;min-width:min(100%,320px)}
#bg{display:block;max-width:100%;max-height:calc(100vh - 70px)}
#stage.empty{width:100%;height:calc(100vh - 70px);background:#14262d}
.pin{position:absolute;transform:translate(-50%,-50%);min-width:64px;max-width:150px;text-align:center;
 background:rgba(20,38,45,.85);border:2px solid #4b6a72;border-radius:14px;padding:6px 10px;user-select:none;cursor:pointer;font-size:13px}
.pin i{display:block;font-style:normal;font-weight:700;font-size:15px}
.pin.on{background:rgba(255,196,64,.95);border-color:#ffe0a0;color:#231a00}
.pin.off-line{opacity:.45}
.pin.holding{outline:4px solid #7fd1c1}
.edit .pin{touch-action:none;cursor:move;border-style:dashed}
.rm{position:absolute;top:-10px;right:-10px;width:24px;height:24px;border-radius:12px;background:#c0453a;color:#fff;line-height:24px;display:none}
.edit .rm{display:block}
.only-edit{display:none}.edit .only-edit{display:inline-block}
#msg{position:fixed;bottom:10px;left:50%;transform:translateX(-50%);background:#000c;padding:8px 14px;border-radius:10px;display:none}
</style></head><body>
<header><b>Dom</b>
<select id="add" class="only-edit"></select>
<label class="btn only-edit">Zdjęcie<input id="file" type="file" accept="image/*" hidden></label>
<button id="edit">Edytuj</button></header>
<div id="stage" class="empty"><img id="bg" alt="" hidden></div>
<div id="msg"></div>
<script>
var $=function(i){return document.getElementById(i)};
var items=[],objs={},editing=false,dragging=false;
function msg(t){var m=$('msg');m.textContent=t;m.style.display='block';clearTimeout(m.t);m.t=setTimeout(function(){m.style.display='none'},2500)}
function api(path,body,type){
 var o={credentials:'same-origin'};
 if(body!==undefined){o.method='POST';o.headers={'X-Dash':'1','Content-Type':type||'application/json'};o.body=body}
 return fetch('/dashboard/api/'+path,o).then(function(r){if(!r.ok)return r.text().then(function(t){throw new Error(t)});return r.json()})
}
function save(){api('layout',JSON.stringify({items:items})).catch(function(e){msg('Błąd zapisu: '+e.message)})}
function label(o){
 if(!o)return 'brak';
 if(o.value===undefined||o.value===null)return '?';
 if(o.type==='switch'||o.type==='light'||o.type==='dimmer')return Number(o.value)>0?'wł.':'wył.';
 if(o.type==='temperature')return Number(o.value).toFixed(1)+' °C';
 if(o.type==='humidity')return Math.round(o.value)+' %';
 return String(o.value)
}
function draw(){
 if(dragging)return;
 var s=$('stage');s.querySelectorAll('.pin').forEach(function(p){p.remove()});
 items.forEach(function(it,n){
  var o=objs[it.path],p=document.createElement('div');
  p.className='pin'+(o&&(o.type==='switch'||o.type==='light'||o.type==='dimmer')&&Number(o.value)>0?' on':'')+(o?'':' off-line');
  p.style.left=it.x+'%';p.style.top=it.y+'%';
  p.textContent=o?o.name:it.path;
  var i=document.createElement('i');i.textContent=label(o);p.appendChild(i);
  var rm=document.createElement('span');rm.className='rm';rm.textContent='×';p.appendChild(rm);
  rm.onpointerdown=function(e){e.stopPropagation()};
  rm.onclick=function(e){e.stopPropagation();items.splice(n,1);save();draw();fillAdd()};
  bind(p,it,o);s.appendChild(p)
 })
}
function toggle(o){
 api('set',JSON.stringify({path:o.path,on:!(Number(o.value)>0)})).then(function(){setTimeout(refresh,300)}).catch(function(e){msg(e.message)})
}
var holding=false;
function bind(p,it,o){
 var timer;
 p.oncontextmenu=function(e){e.preventDefault()};
 p.onpointerdown=function(e){
  if(editing){
   if(e.target.className==='rm')return;
   dragging=true;p.setPointerCapture(e.pointerId);
   p.onpointermove=function(ev){var r=$('stage').getBoundingClientRect();
    it.x=Math.round(Math.max(0,Math.min(100,(ev.clientX-r.left)/r.width*100))*10)/10;
    it.y=Math.round(Math.max(0,Math.min(100,(ev.clientY-r.top)/r.height*100))*10)/10;
    p.style.left=it.x+'%';p.style.top=it.y+'%'};
   p.onpointerup=p.onpointercancel=function(){p.onpointermove=null;dragging=false;save()};
  }else if(o&&o.control&&o.hold){
   holding=true;dragging=true;p.classList.add('holding');
   timer=setTimeout(function(){end();toggle(o)},800);
  }
 };
 function end(){clearTimeout(timer);if(holding){holding=false;dragging=false;p.classList.remove('holding')}}
 if(!editing){
  p.onpointerup=p.onpointerleave=p.onpointercancel=end;
  p.onclick=function(){if(!o||!o.control)return;if(o.hold){msg('Przytrzymaj, aby przełączyć');return}toggle(o)}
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
function setPhoto(d){var b=$('bg');if(d){b.src=d;b.hidden=false;$('stage').classList.remove('empty')}}
$('edit').onclick=function(){editing=!editing;document.body.classList.toggle('edit',editing);this.textContent=editing?'Gotowe':'Edytuj';fillAdd();draw()};
$('add').onchange=function(){if(!this.value)return;items.push({path:this.value,x:50,y:50});save();draw();fillAdd()};
$('file').onchange=function(){
 var f=this.files[0];if(!f)return;var img=new Image(),url=URL.createObjectURL(f);
 img.onload=function(){
  var w=1280,q=0.78,d;
  do{var k=Math.min(1,w/img.width),c=document.createElement('canvas');c.width=Math.round(img.width*k);c.height=Math.round(img.height*k);
   c.getContext('2d').drawImage(img,0,0,c.width,c.height);d=c.toDataURL('image/jpeg',q);w=Math.round(w*.85);q=Math.max(.55,q-.05)}while(d.length>190000&&w>400);
  URL.revokeObjectURL(url);
  api('photo',d,'text/plain').then(function(){setPhoto(d);msg('Zdjęcie zapisane')}).catch(function(e){msg('Błąd: '+e.message)})
 };
 img.onerror=function(){msg('Nie można otworzyć tego pliku')};img.src=url;this.value=''
};
api('layout').then(function(r){items=Array.isArray(r.items)?r.items:[];setPhoto(r.photo);return refresh()}).catch(function(e){msg('Błąd: '+e.message)});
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
  if type(data) ~= "table" or type(data.path) ~= "string" or type(data.on) ~= "boolean" then
    return text(400, "Złe dane")
  end
  local h = ExposedObjects:get(data.path)
  local d = h and describe(data.path, h)
  if not d or not d.control then return text(403, "Tego obiektu nie można przełączać") end
  if h:setValue(data.on and 1 or 0) == false then return text(500, "Nie udało się przełączyć") end
  return json({ ok = true })
end)

route("/dashboard/api/layout", "GET,POST", function(req)
  if req.method == "GET" then
    return json({ items = layout:toTable().items, photo = photo.data })
  end
  if not ours(req) then return text(403, "Odrzucone") end
  local data = JSON:decode(req.body)
  if type(data) ~= "table" or type(data.items) ~= "table" then return text(400, "Złe dane") end
  local items = {}
  for _, it in ipairs(data.items) do
    if #items < 100 and type(it) == "table" and type(it.path) == "string"
       and type(it.x) == "number" and type(it.y) == "number" then
      items[#items + 1] = { path = it.path, x = it.x, y = it.y }
    end
  end
  layout.items = items
  layout:save()
  return json({ ok = true })
end)

route("/dashboard/api/photo", "POST", function(req)
  if not ours(req) then return text(403, "Odrzucone") end
  local d = req.body or ""
  if d:sub(1, 23) ~= "data:image/jpeg;base64," or #d > 200000 then return text(400, "Złe zdjęcie") end
  photo.data = d
  photo:save()
  return json({ ok = true })
end)

Logger:getShared():info("[WWW] Dashboard: port " .. PORT .. " /dashboard/www")
]===]

plugin:moduleCode(function(cfg)
  local port = math.floor(tonumber(cfg and cfg.port) or 8081)
  if port < 1024 or port > 65535 then port = 8081 end
  local code = TEMPLATE:gsub("@@PORT@@", tostring(port))
  return code
end)

return plugin
