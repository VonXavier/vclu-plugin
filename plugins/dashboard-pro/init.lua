-- @vonxavier/dashboard-pro (Plugin API 2)
-- Kreator generuje jeden moduł: dashboard w aplikacji vclu (z edytorem) i stronę /dashboard/pro (z www dash),
-- oba na wspólnych danych (nazwy, sekcje, ukrywanie, kolejność, motyw, zdjęcie, kamery).
-- Zabezpieczenie (brak, login i hasło albo samo hasło/PIN) zostaje w pluginie (hasło w sekretach); moduł tylko pyta o zgodność.

local VERSION = "0.1.0"

local plugin = Plugin:new("dashboard-pro", {
  name = "Dashboard Pro",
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

local DEC = {}
for i = 1, 64 do DEC[B64:byte(i)] = i - 1 end
local function unbase64(s)
  s = tostring(s):gsub("[^%w%+/]", "")
  local out = {}
  for i = 1, #s, 4 do
    local chunk = s:sub(i, i + 3)
    local n, len = 0, #chunk
    if len < 2 then break end
    for k = 1, 4 do n = n * 64 + (DEC[chunk:byte(k)] or 0) end
    local b1, b2, b3 = math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256
    out[#out + 1] = string.char(b1) .. (len > 2 and string.char(b2) or "") .. (len > 3 and string.char(b3) or "")
  end
  return table.concat(out)
end

local username = "dom"
-- none: bez hasła (sieć lokalna), login: login i hasło, password: samo hasło lub PIN (login dowolny).
-- Do czasu wczytania ustawień strona jest zamknięta.
local mode = "login"
local authFails, authLock = 0, 0
local port, address = 8081, nil

-- Adres IP albo nazwa komputera, bez http:// i portu
local function host(v)
  v = tostring(v or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("^https?://", ""):gsub("[:/].*$", "")
  if #v > 0 and #v <= 100 and v:match("^[%w%.%-]+$") and v ~= "0.0.0.0" then return v end
end

-- Kafelek na liście Dashboardów vCLU, otwierający stronę Dashboard Pro
local function buildDashboard()
  if type(plugin.dashboard) ~= "function" then return end
  local ip = address or host(plugin:kvGet("ip"))
  local d = plugin:dashboard("panel"):icon("house"):auth("session"):section("Dashboard Pro", "house")
  if ip then
    d:link("open", "Otwórz panel", "box-arrow-up-right", "http://" .. ip .. ":" .. port .. "/dashboard/pro")
  else
    d:status("open", "Zapisz moduł w Konfiguruj", "info-circle", function() return "brak adresu" end)
  end
  d:build()
end

-- Adres Grafany (karty wykresów); eksport pomiarów robi plugin Historia
local grafana = nil

local function origin(v)
  v = tostring(v or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("/+$", "")
  if v == "" then return nil end
  if not v:match("^https?://") then v = "http://" .. v end
  if #v <= 120 and (v:match("^https?://[%w%.%-]+$") or v:match("^https?://[%w%.%-]+:%d+$")) then return v end
end

--- Adres Grafany (http://IP:3000) albo nil
function plugin:grafanaUrl()
  return grafana
end

local function problem()
  if mode == "none" then return nil end
  local pass = plugin:secret("password")
  local min = mode == "login" and MIN_PASSWORD or 4
  if mode == "login" and (username == "" or username:find(":", 1, true)) then return "nazwa użytkownika jest pusta albo ma dwukropek" end
  if type(pass) ~= "string" or #pass < min then return "hasło musi mieć co najmniej " .. min .. " znaków" end
end

plugin:onInit(function(cfg)
  username = tostring((cfg and cfg.username) or "dom")
  local want = cfg and cfg.protection
  if want ~= "none" and want ~= "login" and want ~= "password" then
    -- ustawienia sprzed 0.15.0: kto miał hasło, zostaje z loginem i hasłem
    local old = plugin:secret("password")
    want = (type(old) == "string" and old ~= "") and "login" or "none"
  end
  mode = want
  address = host(cfg and cfg.address)
  grafana = origin(cfg and cfg.grafana)
  port = math.floor(tonumber(cfg and cfg.port) or 8081)
  if port < 1024 or port > 65535 then port = 8081 end
  local ok, err = pcall(buildDashboard)
  if not ok then plugin:log("warn", "Nie dodano do listy Dashboardów: " .. tostring(err)) end
  local why = problem()
  if why then plugin:log("warn", "Strona jest zablokowana: " .. why)
  elseif mode == "none" then plugin:log("info", "Strona działa bez hasła (tylko sieć lokalna)") end
end)

--- Moduł podaje adres wykryty przez vCLU; adres wpisany w ustawieniach ma pierwszeństwo
function plugin:setAddress(ip)
  ip = host(ip)
  if not ip or ip == plugin:kvGet("ip") then return end
  plugin:kvSet("ip", ip)
  if not address then buildDashboard() end
end

--- Wersja pluginu; moduł porównuje ją ze swoją
function plugin:getVersion()
  return VERSION
end

local pinFails, pinLock = 0, 0

--- Kod PIN chronionych urządzeń: "ok", "bad", "locked" (5 błędów = minuta przerwy) albo "unset"
function plugin:checkPin(pin)
  local want = plugin:secret("pin")
  if type(want) ~= "string" or not want:match("^%d%d%d%d%d?%d?%d?%d?$") then return "unset" end
  if os.time() < pinLock then return "locked" end
  if pin == want then pinFails = 0; return "ok" end
  pinFails = pinFails + 1
  if pinFails >= 5 then pinFails, pinLock = 0, os.time() + 60 end
  return "bad"
end

--- Czy nagłówek Authorization pasuje do ustawionego zabezpieczenia (przy braku zabezpieczenia zawsze tak).
--- Po 20 błędnych próbach w ciągu minuty strona jest zamknięta na minutę.
function plugin:check(header)
  if mode == "none" then return true end
  if problem() or type(header) ~= "string" then return false end
  if os.time() < authLock then return false end
  local pass, ok = plugin:secret("password"), false
  if mode == "login" then
    ok = header == "Basic " .. base64(username .. ":" .. pass)
  else
    local enc = header:match("^Basic%s+(.+)$")
    local given = enc and unbase64(enc):match("^[^:]*:(.*)$")
    ok = given ~= nil and given == pass
  end
  if ok then authFails = 0; return true end
  if header ~= "" then
    authFails = authFails + 1
    if authFails >= 20 then authFails, authLock = 0, os.time() + 60 end
  end
  return false
end

--- Rodzaj zabezpieczenia: "none", "login" albo "password"
function plugin:getProtection()
  return mode
end

local TEMPLATE = [===[
-- Dashboard Pro (plugin dashboard-pro): dashboard w aplikacji vclu z edytorem (/d/dashpro, /d/dashpro_cfg)
-- i strona www (http://IP-vclu:@@PORT@@/dashboard/pro). Dane wspólne obu: nazwy, sekcje, ukrywanie, kolejność, motyw, zdjęcie, kamery.
local PORT = @@PORT@@
local VERSION = "@@VERSION@@"   -- wersja pluginu, która zapisała ten moduł

local CFG = {
  app       = @@APP@@,
  web       = @@WEB@@,
  port      = PORT,
  address   = @@ADDRESS@@,
  grafana   = @@GRAFANA@@,
  title     = @@TITLE@@,
  columns   = @@COLUMNS@@,
  poll      = @@POLL@@,
  remote    = @@REMOTE@@,
  login     = @@LOGIN@@,     -- widok w aplikacji bez PIN-u: logowanie do vCLU także w domu
  pin       = @@PIN@@,
  roles     = @@ROLES@@,
  editPin   = @@EDITPIN@@,
  editRoles = @@EDITROLES@@,
  sensors   = @@SENSORS@@,
  camRemote = @@CAMREMOTE@@,  -- kamery w aplikacji także przez chmurę
  sensitive = @@SENSITIVE@@,
  hide      = @@HIDE@@,
  readonly  = @@READONLY@@,
}
@@WARN@@
if not persist then
  Logger:getShared():warn("dashboard-pro: brak persist")
  return
end

-- Wspólne dane obu części. Po zmianie tabeli w środku trzeba wywołać st:save().
local st = persist("dashpro", { names = {}, groups = {}, alias = {}, hidden = {}, order = {}, sorder = {},
  look = {}, size = {}, icons = {}, sicons = {}, cams = {}, pages = {}, page = {} })
for _, key in ipairs({ "names", "groups", "alias", "hidden", "order", "sorder", "look", "size", "icons", "sicons", "cams", "pages", "page" }) do
  if type(st[key]) ~= "table" then st[key] = {} end
end

-- Jednorazowe przejęcie poprawek z pluginu Auto & Edit Dashboard (jego zapis zostaje nietknięty)
if not st.imported then
  st.imported = true
  local ok, old = pcall(persist, "autoedit", {})
  local okT, t = false, nil
  if ok and old then okT, t = pcall(old.toTable, old) end
  if okT and type(t) == "table" then
    for key in pairs({ names = 1, groups = 1, alias = 1, hidden = 1, order = 1, sorder = 1, look = 1, size = 1, icons = 1, sicons = 1, cams = 1, pages = 1, page = 1 }) do
      if type(t[key]) == "table" and next(t[key]) ~= nil and next(st[key]) == nil then st[key] = t[key] end
    end
    if next(st.names) ~= nil or next(st.groups) ~= nil or next(st.look) ~= nil then
      Logger:getShared():info("dashboard-pro: przejęto poprawki z Auto & Edit Dashboard")
    end
  end
  st:save()
end

local function hasMatch(list, text, upper)
  if upper then text = text:upper() end
  for _, p in ipairs(list) do
    if text:find(upper and p:upper() or p, 1, true) then return true end
  end
  return false
end

local THEMES = {
  { id = "morski", label = "Morski nocny", accent = "#7FD1C1", background = "#0E1A20", cardBg = "rgba(38,66,74,0.72)", text = "#EEF5F4" },
  { id = "grafit", label = "Grafit",       accent = "#8AB4F8", background = "#15171B", cardBg = "rgba(44,48,56,0.76)", text = "#F1F3F4" },
  { id = "bordo",  label = "Bordo",        accent = "#F2A58E", background = "#1C1114", cardBg = "rgba(86,36,46,0.72)", text = "#F8EDEE" },
  { id = "las",    label = "Leśny",        accent = "#A8D08D", background = "#101810", cardBg = "rgba(44,66,44,0.72)", text = "#EFF5EC" },
  { id = "jasny",  label = "Jasny",        accent = "#1E7F72", background = "#EEF2F3", cardBg = "rgba(255,255,255,0.88)", text = "#17272B" },
}

-- Motyw z edytora: dla aplikacji i (jako motyw "shared") dla strony
local shared = {}
function shared.theme()
  local t = THEMES[1]
  for _, x in ipairs(THEMES) do if x.id == st.look.theme then t = x end end
  return { accent = t.accent, background = t.background, cardBg = t.cardBg, text = t.text, wallpaper = st.look.wallpaper }
end

----------------------------------------------------------------------------------------------------
-- Część 1: dashboard w aplikacji vclu (z Auto & Edit Dashboard)
----------------------------------------------------------------------------------------------------
local function startApp()
  local reg = _registry or _
  if not reg or not Dashboard then
    Logger:getShared():warn("dashboard-pro: brak rejestru albo Dashboard (aplikacja pominięta)")
    return
  end
local MAXP = 6
if not st.pages or not st.page then
  st.pages = st.pages or {}
  st.page = st.page or {}
  st:save()
end
local function pageOf(path)
  local p = st.page[path]
  if p and st.pages[p] then return p end
end

local ICONS = { "lightbulb", "lamp", "power", "plug", "fan", "droplet", "water", "fire", "thermometer-half",
  "tree", "flower1", "tv", "speaker", "car-front", "door-closed", "shield-lock", "sun", "moon-stars", "snow", "lightning-charge" }
local SIZES = { { value = "normal", label = "Zwykły" }, { value = "wide", label = "Szeroki" }, { value = "large", label = "Duży" } }

local theme = shared.theme

local function weatherPlugin()
  if not Plugin or not Plugin.getPlugin then return nil end
  local ok, p = pcall(Plugin.getPlugin, "@vclu/weather")
  if ok and p and p.getForecast then return p end
end

-- Lista zakupów: plugin w przestrzeni użytkownika albo oficjalny
local function shopPlugin()
  if not Plugin or not Plugin.getPlugin then return nil end
  for _, id in ipairs({ "@vonxavier/zakupy", "@vclu/zakupy" }) do
    local ok, p = pcall(Plugin.getPlugin, id)
    if ok and p and p.lists and p.items then return p end
  end
end
local function shopMode() return st.look.shop or "tab" end -- "tab", "section" albo "off"

local selSec -- nazwa sekcji do przeniesienia na inną stronę
local selPage -- numer strony (tekst) edytowanej w edytorze
local selected -- ścieżka edytowanego obiektu (wspólna dla wszystkich, nie zapisywana)

local function slug(s) return (tostring(s):gsub("[^%w]", "_")) end
local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

local function hasMatch(list, text, upper)
  if upper then text = text:upper() end
  for _, p in ipairs(list) do
    if text:find(upper and p:upper() or p, 1, true) then return true end
  end
  return false
end

local function kindOf(o)
  if type(o) ~= "table" then return nil end
  if o.getSetpoint and o.setSetpoint then return "thermostat" end
  if o.getColor and o.setColor then return "color" end
  if o.getPosition and o.open and o.close then return "cover" end
  if o.getBrightness or o.setBrightness then return "dimmer" end
  if o.switchOn and o.switchOff then return "toggle" end
  if o.getValue then return "status" end
  return nil
end

local function autoGroup(path, o)
  if o.getTags then
    local ok, tags = pcall(function() return o:getTags() end)
    if ok and type(tags) == "table" and tags[1] then return tags[1] end
  end
  return path:match("^([^.]+)") or "Inne"
end

local function rawGroup(it) return st.groups[it.path] or it.auto end
local function groupName(it) local g = rawGroup(it); return st.alias[g] or g end
local function label(it) return st.names[it.path] or it.name end

-- Wszystkie obiekty (także ukryte w edytorze), bez tych z CFG.hide
local function scan()
  local items, byPath = {}, {}
  for _, e in ipairs(reg:list()) do
    local path = e.path
    if path and not path:find("^_") and not path:find("%.On%u") and not hasMatch(CFG.hide, path) then
      local o = reg:get(path)
      local k = kindOf(o)
      if k == "status" and not CFG.sensors then k = nil end
      if k then
        local it = { path = path, name = e.name or path, auto = autoGroup(path, o), obj = o, kind = k }
        items[#items + 1] = it
        byPath[path] = it
      end
    end
  end
  return items, byPath
end

-- Kolejność: najpierw ustawione ręcznie, potem alfabetycznie
local function before(a, b, na, nb)
  if a and b and a ~= b then return a < b end
  if (a == nil) ~= (b == nil) then return a ~= nil end
  return na < nb
end

local function layout()
  local items, byPath = scan()
  local groups, order = {}, {}
  for _, it in ipairs(items) do
    local g = groupName(it)
    if not groups[g] then groups[g] = {}; order[#order + 1] = g end
    table.insert(groups[g], it)
  end
  table.sort(order, function(a, b) return before(st.sorder[a], st.sorder[b], a, b) end)
  for _, g in ipairs(order) do
    table.sort(groups[g], function(a, b)
      return before(st.order[a.path], st.order[b.path], label(a) .. a.path, label(b) .. b.path)
    end)
  end
  return groups, order, byPath
end

local function current()
  if not selected then return nil end
  local _, byPath = scan()
  return byPath[selected]
end

-- Przesuwa element listy o jedno miejsce
local function moved(list, value, dir)
  for i, v in ipairs(list) do
    if v == value then
      local j = i + dir
      if j >= 1 and j <= #list then list[i], list[j] = list[j], list[i] end
      break
    end
  end
  return list
end

local function moveItem(dir)
  local it = current()
  if not it then return end
  local groups = layout()
  local paths = {}
  for i, x in ipairs(groups[groupName(it)]) do paths[i] = x.path end
  for i, p in ipairs(moved(paths, it.path, dir)) do st.order[p] = i end
  st:save()
end

local function moveSection(dir)
  local it = current()
  if not it then return end
  local _, order = layout()
  for i, g in ipairs(moved(order, groupName(it), dir)) do st.sorder[g] = i end
  st:save()
end

-- nil przywraca sekcję automatyczną
local function setGroup(name)
  local it = current()
  if not it then return end
  st.groups[it.path] = name
  if name then st.alias[name] = nil end -- wpisana nazwa to nazwa widoczna
  st.order[it.path] = nil
  st:save()
end

local function renameSection(new)
  local it = current()
  if not it then return end
  local old = groupName(it)
  if new == old then return end
  local raws = { [old] = true }
  for _, x in ipairs((scan())) do
    if groupName(x) == old then raws[rawGroup(x)] = true end
  end
  for raw, shown in pairs(st.alias) do
    if shown == old then raws[raw] = true end
  end
  for raw in pairs(raws) do
    if raw == new then st.alias[raw] = nil else st.alias[raw] = new end
  end
  st.sorder[new], st.sorder[old] = st.sorder[old], nil
  st.sicons[new], st.sicons[old] = st.sicons[old], nil
  st:save()
end

local function addWidget(s, w)
  local o, id, text = w.obj, "w_" .. slug(w.path), label(w)
  local opts, sensitive = nil, false
  -- wrażliwość sprawdzana po ścieżce i obu nazwach: zmiana nazwy jej nie zdejmuje
  if hasMatch(CFG.sensitive, w.path .. " " .. w.name .. " " .. text, true) then
    opts, sensitive = { remote = false }, true
  elseif hasMatch(CFG.readonly, w.path) then opts = { remote = "readonly" } end

  local size = st.size[w.path]
  if size then
    opts = opts or {}
    if size == "wide" then opts.span = 2 elseif size == "large" then opts.size, opts.span = "large", 2 end
  end
  local icon = st.icons[w.path]

  if w.kind == "toggle" then
    -- wrażliwy przełącznik (brama, zamek) działa dopiero po przytrzymaniu, nie po stuknięciu
    if sensitive then opts.hold = true end
    s:toggle(id, text, icon or (sensitive and "shield-lock") or "lightbulb",
      function() return o:getValue() end,
      function(on) if on then o:switchOn() else o:switchOff() end end, opts)
  elseif w.kind == "dimmer" then
    s:dimmer(id, text, icon or "brightness-high", {
      getValue  = function() return o:getValue() end,
      setValue  = function(v) o:setValue(v) end,
      switchOn  = function() o:switchOn() end,
      switchOff = function() o:switchOff() end,
    }, opts)
  elseif w.kind == "color" then
    s:color(id, text, icon or "palette", o, opts)
  elseif w.kind == "thermostat" then
    s:thermostat(id, text, icon or "thermometer-half", o, opts)
  elseif w.kind == "cover" then
    s:cover(id, text, icon or "arrows-expand", {
      getPosition = function() return o:getPosition() end,
      open  = function() o:open() end,
      close = function() o:close() end,
      stop  = function() o:stop() end,
    }, opts)
  else
    s:status(id, text, icon or "activity", function() return o:getValue() end, "", opts)
  end
end

-- PIN, a bez niego logowanie do vCLU (login = false: widok otwarty w sieci domowej)
local function access(b, pin, roles, login)
  if pin then b:auth("pin"):pin(pin) elseif login then b:auth("session") end
  if CFG.remote then
    b:remote({ pin = pin ~= nil, poll = CFG.poll })
    if roles then b:roles(roles) end
  end
end

-- Sekcje z obiektami jednej strony (idx = nil: główna)
local function addSections(b, idx)
  local groups, order = layout()
  for _, g in ipairs(order) do
    local visible = {}
    for _, w in ipairs(groups[g]) do
      if not st.hidden[w.path] and pageOf(w.path) == idx then visible[#visible + 1] = w end
    end
    if #visible > 0 then
      local s = b:section(g, st.sicons[g] or "grid")
      local covers = {}
      for _, w in ipairs(visible) do
        local ok, err = pcall(addWidget, s, w)
        if not ok then Logger:getShared():warn("dashboard-pro: " .. w.path .. ": " .. tostring(err)) end
        if w.kind == "cover" and not hasMatch(CFG.sensitive, w.path .. " " .. w.name, true) then covers[#covers + 1] = w.obj end
      end
      -- dwie rolety lub więcej w sekcji: jeden kafel poruszający wszystkimi
      if #covers >= 2 and not st.look.noGroups then
        pcall(function() s:covers("cg_" .. (idx or 0) .. "_" .. slug(g), "Wszystkie rolety", covers, { icon = "window" }) end)
      end
    end
  end
end

-- Każda lista zakupów jako sekcja z odhaczaniem, usuwaniem i dopisywaniem
local function addShop(b, zk)
  for _, l in ipairs(zk:lists() or {}) do
    local listId = l.id
    local s = b:section(l.name .. (l.count > 0 and (" (" .. l.count .. ")") or ""), "cart", { columns = 1 })
    s:list("shop_" .. slug(listId), l.name, function()
      local out = {}
      for _, it in ipairs(zk:items(listId) or {}) do
        out[#out + 1] = { id = it.id, label = it.qty > 1 and (it.label .. " ×" .. it.qty) or it.label, done = it.done }
      end
      return out
    end, {
      onToggle = function(id, done) zk:setDone(id, done) end,
      onDelete = function(id) zk:removeId(id) end,
      onAdd = function(text)
        local r, err = zk:add(text, listId)
        if not r then return false, err end
        return r.text
      end,
      placeholder = "Dodaj produkt", icon = "cart",
    })
  end
end

-- Zakładka niewidoczna w pasku: pusta, nieudostępniana przez chmurę
local function unused(b, what)
  b:name(what):icon("grid"):columns(1):poll(10):auth("session")
  local s = b:section(what, "info-circle")
  s:status("unused", "Nieużywana", "info-circle", function() return "-" end, "")
end

-- Dodatki: linki do strony www i Grafany, kalendarz, kamery Frigate (każdy w pcall: brak pluginu nic nie psuje)
local function getPlugin(id)
  if not Plugin or not Plugin.getPlugin then return nil end
  local ok, p = pcall(Plugin.getPlugin, id)
  if ok then return p end
end

local function extras(b)
  local links = {}
  local ip = CFG.address or __vclu_ip
  if CFG.web and ip then
    links[#links + 1] = { "www", "Panel w przeglądarce", "window", "http://" .. ip .. ":" .. CFG.port .. "/dashboard/pro" }
  end
  local hist = getPlugin("@vonxavier/historia")
  local gf = CFG.grafana
  if not gf and hist and hist.grafanaUrl then
    local ok, url = pcall(hist.grafanaUrl, hist)
    if ok then gf = url end
  end
  if gf then links[#links + 1] = { "grafana", "Wykresy z lat (Grafana)", "graph-up", gf } end
  if #links > 0 then
    local s = b:section("Panele", "window", { columns = 2 })
    for _, l in ipairs(links) do
      pcall(function() s:link(l[1], l[2], l[3], l[4], { remote = false }) end)
    end
  end

  if Calendar and Calendar.list then
    local ok, list = pcall(Calendar.list)
    if ok and type(list) == "table" then
      for i, cal in ipairs(list) do
        if i > 2 then break end
        local id = type(cal) == "table" and (cal.id or cal.name) or cal
        if id then
          local s = b:section("Kalendarz", "calendar3", { columns = 1 })
          pcall(function() s:calendar("cal_" .. slug(id), tostring(id), id, { view = "month" }) end)
        end
      end
    end
  end

  local fg = getPlugin("@vclu/frigate")
  if fg and fg.getCameras and fg.getSnapshotUrl then
    local ok, cams = pcall(fg.getCameras, fg)
    local names = {}
    for name in pairs(ok and type(cams) == "table" and cams or {}) do names[#names + 1] = tostring(name) end
    table.sort(names)
    if #names > 0 then
      local s = b:section("Kamery Frigate", "camera-video", { columns = 2 })
      for _, name in ipairs(names) do
        local okU, url = pcall(fg.getSnapshotUrl, fg, name, { h = 300 })
        if okU and type(url) == "string" then
          pcall(function() s:image("frigate_" .. slug(name), name, url, { refresh = 5, height = 150, remote = false }) end)
        end
      end
    end
  end
end

Dashboard.dynamic("dashpro", function(b)
  b:name(CFG.title):icon("house"):columns(CFG.columns):poll(2)
  access(b, CFG.pin, CFG.roles, CFG.login)
  b:theme(theme()):tabGroup("dashpro"):width("full")

  if st.look.photo then
    local s = b:section(CFG.title, "house", { columns = 1 })
    s:image("hero", "", st.look.photo, { height = 220 })
  end
  local weather = not st.look.noWeather and weatherPlugin()
  if weather then
    local s = b:section("Pogoda", "cloud-sun", { columns = 1 })
    s:forecast("forecast", "Pogoda", weather, { days = 4, hours = 12 })
  end
  local zk = shopMode() == "section" and shopPlugin()
  if zk then addShop(b, zk) end

  addSections(b, nil)
  if not st.look.noExtras then extras(b) end

  if #st.cams > 0 and Camera then
    local s = b:section("Kamery", "camera-video", { columns = 2 })
    for _, c in ipairs(st.cams) do
      local opts = { refresh = 5, height = 150 }
      if not CFG.camRemote then opts.remote = false end
      s:image("cam_" .. c.id, c.name, Camera.snapshotUrl(c.id), opts)
    end
  end
end)

-- Własne strony: dashpro_p1 ... dashpro_p6; nieużywane nie wchodzą do paska zakładek
for i = 1, MAXP do
  Dashboard.dynamic("dashpro_p" .. i, function(b)
    local page = st.pages[i]
    if not page then return unused(b, "Strona " .. i) end
    b:name(page.name):icon(page.icon or "grid"):columns(CFG.columns):poll(2)
    access(b, CFG.pin, CFG.roles, CFG.login)
    b:theme(theme()):tabGroup("dashpro"):width("full")
    addSections(b, i)
  end)
end

-- Zakładka Zakupy (domyślnie, gdy jest plugin Lista zakupów)
Dashboard.dynamic("dashpro_shop", function(b)
  local zk = shopMode() == "tab" and shopPlugin()
  if not zk then return unused(b, "Zakupy") end
  b:name("Zakupy"):icon("cart"):columns(1):poll(3)
  access(b, CFG.pin, CFG.roles, CFG.login)
  b:theme(theme()):tabGroup("dashpro"):width("full")
  addShop(b, zk)
end)

Dashboard.dynamic("dashpro_cfg", function(b)
  b:name("Układ"):icon("pencil"):columns(1):poll(2)
  -- edytor nigdy nie jest publiczny: PIN edytora albo logowanie do vCLU
  access(b, CFG.editPin, CFG.editRoles, true)
  b:theme(theme()):tabGroup("dashpro")
  local groups, order = layout()

  local objects, sections = {}, {}
  for _, g in ipairs(order) do
    sections[#sections + 1] = { value = g, label = g }
    for _, it in ipairs(groups[g]) do
      objects[#objects + 1] = { value = it.path,
        label = g .. " / " .. label(it) .. (st.hidden[it.path] and " (ukryty)" or "")
          .. (pageOf(it.path) and (" → " .. st.pages[pageOf(it.path)].name) or "") }
    end
  end

  local function field(fn)
    local it = current()
    if it then return fn(it) end
    return "-"
  end
  local function needText(fn)
    return function(text)
      if not current() then return false, "Najpierw wybierz obiekt" end
      text = trim(text)
      if text == "" then return false, "Wpisz nazwę" end
      fn(text)
    end
  end

  local s = b:section("Obiekt", "list")
  s:select("sel", "Edytowany obiekt", "search", objects,
    function() return selected end, function(v) selected = v end)
  s:status("cur_name", "Nazwa", "tag", function() return field(label) end, "")
  s:status("cur_group", "Sekcja", "folder", function() return field(groupName) end, "")
  s:status("cur_path", "Ścieżka", "info-circle",
    function() return field(function(it) return it.path end) end, "")

  local n = b:section("Nazwa i widoczność", "list")
  n:input("name", "Nowa nazwa", "tag", needText(function(text)
    st.names[selected] = text
    st:save()
  end))
  n:toggle("hidden", "Ukryty na dashboardzie", "eye-slash",
    function() return selected ~= nil and st.hidden[selected] == true end,
    function(on)
      if not current() then return end
      if on then st.hidden[selected] = true else st.hidden[selected] = nil end
      st:save()
    end)

  local g = b:section("Sekcja", "list")
  g:select("move_to", "Przenieś do sekcji", "folder-symlink", sections,
    function() local it = current(); if it then return groupName(it) end end,
    function(v) setGroup(v) end)
  g:input("new_group", "Przenieś do nowej sekcji", "folder-plus", needText(setGroup))
  g:input("ren_group", "Zmień nazwę całej sekcji", "pencil", needText(renameSection))

  -- Strony: wybór strony do zmiany nazwy / usunięcia oraz opcje przenoszenia (0 = główna)
  local pageOpts = { { value = "0", label = "Główna" } }
  local pageList = {}
  for i = 1, MAXP do
    if st.pages[i] then
      pageOpts[#pageOpts + 1] = { value = tostring(i), label = st.pages[i].name }
      pageList[#pageList + 1] = { value = tostring(i), label = st.pages[i].name }
    end
  end
  local function toPage(path, v)
    v = tonumber(v)
    st.page[path] = (v and v > 0 and st.pages[v]) and v or nil
  end

  -- Kolejność zakładek to kolejność miejsc 1-6: zamiana miejsc strony i jej sąsiada, z obiektami
  local function swapPages(dir)
    local i = tonumber(selPage)
    local j = i and i + dir
    if not i or not st.pages[i] or j < 1 or j > MAXP then return end
    st.pages[i], st.pages[j] = st.pages[j], st.pages[i]
    for path, n in pairs(st.page) do
      if n == i then st.page[path] = j elseif n == j then st.page[path] = i end
    end
    selPage = tostring(j)
    st:save()
  end

  local pg = b:section("Strony", "files")
  pg:input("page_add", "Nowa strona (nazwa)", "plus-circle", function(text)
    text = trim(text)
    if text == "" then return false, "Wpisz nazwę strony" end
    for i = 1, MAXP do
      if not st.pages[i] then st.pages[i] = { name = text }; st:save(); return "Dodano stronę „" .. text .. "”" end
    end
    return false, "Najwyżej " .. MAXP .. " stron"
  end, { maxLength = 30 })
  pg:select("obj_page", "Strona wybranego obiektu", "box-arrow-right", pageOpts,
    function() return selected and tostring(pageOf(selected) or 0) end,
    function(v)
      if not current() then return end
      toPage(selected, v)
      st:save()
    end)
  pg:select("sec_sel", "Sekcja do przeniesienia", "folder", sections,
    function() return selSec end, function(v) selSec = v end)
  pg:select("sec_page", "Przenieś tę sekcję na stronę", "folder-symlink", pageOpts,
    function() return nil end,
    function(v)
      if not selSec then return end
      for _, x in ipairs((scan())) do
        if groupName(x) == selSec then toPage(x.path, v) end
      end
      st:save()
    end)
  if #pageList > 0 then
    pg:select("page_sel", "Edytowana strona", "pencil-square", pageList,
      function() return selPage end, function(v) selPage = v end)
    pg:input("page_ren", "Zmień nazwę tej strony", "pencil", function(text)
      local i = tonumber(selPage)
      if not i or not st.pages[i] then return false, "Najpierw wybierz stronę" end
      text = trim(text)
      if text == "" then return false, "Wpisz nazwę" end
      st.pages[i].name = text
      st:save()
    end, { maxLength = 30 })
    pg:button("page_left", "Strona wcześniej (w lewo)", "arrow-left", function() swapPages(-1) end)
    pg:button("page_right", "Strona później (w prawo)", "arrow-right", function() swapPages(1) end)
    pg:button("page_del", "Usuń tę stronę (obiekty wracają na główną)", "trash", function()
      local i = tonumber(selPage)
      if not i or not st.pages[i] then return end
      st.pages[i] = nil
      for path, n in pairs(st.page) do if n == i then st.page[path] = nil end end
      selPage = nil
      st:save()
    end, { confirm = "Usunąć stronę? Jej obiekty wrócą na główną." })
  end

  local icons, themes, cams = {}, {}, {}
  for _, i in ipairs(ICONS) do icons[#icons + 1] = { value = i, label = i } end
  for _, t in ipairs(THEMES) do themes[#themes + 1] = { value = t.id, label = t.label } end
  for _, c in ipairs(st.cams) do cams[#cams + 1] = { value = c.id, label = c.name } end

  local t = b:section("Kafel", "app")
  t:select("size", "Rozmiar kafla", "aspect-ratio", SIZES,
    function() return selected and (st.size[selected] or "normal") end,
    function(v)
      if not current() then return end
      st.size[selected] = v ~= "normal" and v or nil
      st:save()
    end)
  t:select("icon", "Ikona kafla", "emoji-smile", icons,
    function() return selected and st.icons[selected] end,
    function(v)
      if not current() then return end
      st.icons[selected] = v
      st:save()
    end)
  t:select("sicon", "Ikona jego sekcji", "folder", icons,
    function() local it = current(); if it then return st.sicons[groupName(it)] end end,
    function(v)
      local it = current()
      if not it then return end
      st.sicons[groupName(it)] = v
      st:save()
    end)

  -- adres http(s) bez znaków, które psułyby CSS tła; "-" usuwa
  local function urlInput(key)
    return function(text)
      text = trim(text)
      if text == "-" then
        st.look[key] = nil
      elseif text:match("^https?://[^%s\"'()\\]+$") then
        st.look[key] = text
      else
        return false, "Podaj adres http(s)://… bez spacji i nawiasów albo - aby usunąć"
      end
      st:save()
    end
  end

  local a = b:section("Wygląd", "palette")
  a:select("theme", "Motyw", "palette", themes,
    function() return st.look.theme or THEMES[1].id end,
    function(v) st.look.theme = v; st:save() end)
  a:input("photo", "Zdjęcie domu na górze (adres URL, - usuwa)", "image", urlInput("photo"), { maxLength = 500 })
  a:input("wallpaper", "Tapeta w tle (adres URL, - usuwa)", "card-image", urlInput("wallpaper"), { maxLength = 500 })
  a:select("shop", "Lista zakupów (plugin Zakupy)", "cart", {
      { value = "tab", label = "Zakładka na górze" },
      { value = "section", label = "Sekcja na głównej" },
      { value = "off", label = "Wyłączona" } },
    function() return shopMode() end,
    function(v) st.look.shop = v; st:save() end)
  a:toggle("extras", "Dodatki: linki, kalendarz, Frigate", "plus-square",
    function() return not st.look.noExtras end,
    function(on) st.look.noExtras = (not on) or nil; st:save() end)
  a:toggle("groups", "Grupa rolet w sekcji (od 2 rolet)", "window",
    function() return not st.look.noGroups end,
    function(on) st.look.noGroups = (not on) or nil; st:save() end)
  a:toggle("weather", "Pogoda (plugin @vclu/weather)", "cloud-sun",
    function() return not st.look.noWeather end,
    function(on) st.look.noWeather = (not on) or nil; st:save() end)

  local m = b:section("Kamery", "camera-video")
  m:input("cam_add", "Dodaj: id=Nazwa (id z Camera.register)", "plus-circle", function(text)
    local id, name = trim(text):match("^([a-z0-9_%-]+)%s*=%s*(.+)$")
    if not id or #id > 32 then return false, "Format: furtka=Furtka (id małymi literami)" end
    for _, c in ipairs(st.cams) do
      if c.id == id then c.name = name; st:save(); return end
    end
    st.cams[#st.cams + 1] = { id = id, name = name }
    st:save()
  end)
  if #cams > 0 then
    m:select("cam_del", "Usuń kamerę", "trash", cams,
      function() return nil end,
      function(v)
        for i, c in ipairs(st.cams) do
          if c.id == v then table.remove(st.cams, i); break end
        end
        st:save()
      end)
  end

  local k = b:section("Kolejność", "grid")
  k:button("up", "Obiekt wyżej", "arrow-up", function() moveItem(-1) end)
  k:button("down", "Obiekt niżej", "arrow-down", function() moveItem(1) end)
  k:button("sup", "Sekcja wyżej", "chevron-double-up", function() moveSection(-1) end)
  k:button("sdown", "Sekcja niżej", "chevron-double-down", function() moveSection(1) end)

  local r = b:section("Przywracanie", "grid")
  r:button("reset", "Przywróć ten obiekt", "arrow-counterclockwise", function()
    if not current() then return end
    st.names[selected], st.hidden[selected] = nil, nil
    st.size[selected], st.icons[selected] = nil, nil
    st.page[selected] = nil
    setGroup(nil)
  end, { confirm = "Przywrócić ustawienia automatyczne tego obiektu?" })
  r:button("reset_all", "Przywróć wszystko", "trash", function()
    for _, key in ipairs({ "names", "groups", "alias", "hidden", "order", "sorder", "size", "icons", "sicons", "look", "pages", "page" }) do st[key] = {} end
  end, { confirm = "Usunąć WSZYSTKIE poprawki (w aplikacji i na stronie www)?" })
end)

end

----------------------------------------------------------------------------------------------------
-- Część 2: strona www (z www dash)
----------------------------------------------------------------------------------------------------
local function startWeb()

local SWITCHABLE = { switch = true, light = true, dimmer = true, fan = true, lock = true, garage_door = true }
local READABLE = { temperature = true, humidity = true, sensor = true, binary_sensor = true, motion = true,
                   occupancy = true, illuminance = true, power = true, energy = true, voltage = true,
                   current = true, number = true, text = true }
local RUNNABLE = { scene = true, button = true }
-- Nazwy wymagające przytrzymania
local SENSITIVE = { "BRAMA", "GARA", "ALARM", "ZAMEK", "DRZWI", "FURT", "GATE", "DOOR", "LOCK" }
for _, w in ipairs(CFG.sensitive) do SENSITIVE[#SENSITIVE + 1] = tostring(w):upper() end
local KINDS = { gauge = true, graph = true, slider = true, steps = true, colors = true, dial = true, energy = true }
local GUARDS = { confirm = true, pin = true }
-- karty, które nie potrzebują obiektu
local CARDS = { clock = true, text = true, heading = true, link = true, web = true, image = true, alloff = true, offsel = true,
                list = true, room = true, weather = true, calendar = true, shopping = true, vclu = true, multi = true,
                frequent = true, log = true, scene = true, grafana = true, influx = true, side = true }
local RANGES = { ["1h"] = true, ["6h"] = true, ["24h"] = true, ["7d"] = true, ["30d"] = true, ["1y"] = true }
local SHAPES = { circle = true, badge = true, icon = true, glow = true, zone = true }
local ALERTS = { on = true, off = true, above = true, below = true }
local SCREENS = { phone = true, wide = true }
local BADGES = { lights = true, temp = true, covers = true, motion = true }
local SIDESHOW = { clock = true, greet = true, sum = true, weather = true, cal = true }
-- "wyłącz za…" tylko tu: wyłączenie zamka albo bramy mogłoby je otworzyć
local TIMED = { switch = true, light = true, dimmer = true, fan = true }
local NUMERIC = { temperature = true, humidity = true, sensor = true, illuminance = true, power = true,
                  energy = true, voltage = true, current = true, number = true, climate = true }
local STAT_PATHS, STAT_DAYS = 20, 14
local MAX_SCENES, MAX_SCENE_ITEMS, MAX_PLANS = 40, 60, 60
local VIS = { on = true, off = true, above = true, below = true }
local THEMES = { light = true, black = true, blue = true, auto = true, glass = true, matt = true, shared = true }

local MAX_VIEWS = 12
local MAX_ITEMS = 250
local MAX_SAVERS = 10
local layout = persist("dashpro_layout", {})
-- Zdjęcie na widok; slot 1 ma nazwę z wersji 0.1
local photos = { persist("dashpro_photo", { data = "" }) }
for i = 2, MAX_VIEWS do photos[i] = persist("dashpro_photo_" .. i, { data = "" }) end
-- Zdjęcia kafelków pokoi (mozaika); karta wskazuje numer miejsca w polu pic
local MAX_PICS = 40
local pics = {}
for i = 1, MAX_PICS do pics[i] = persist("dashpro_pic_" .. i, { data = "" }) end

-- Układ z 0.1 (jedna lista) staje się widokiem "Dom"
if type(layout.views) ~= "table" or not layout.views[1] then
  layout.views = { { id = 1, name = "Dom", items = layout.items or {} } }
  layout:save()
end

local function sensitive(path, o, kind)
  if kind == "lock" or kind == "garage_door" then return true end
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

local function hasColor(h)
  return h.type == "light" and has(h.object, "getColor") and has(h.object, "setColor")
end

-- Roleta: pozycja 0 = zamknięta, 100 = otwarta; ruch 1 = w górę, 2 = w dół
local function describeCover(d, h, free)
  local obj = h.object
  local grenton = type(obj) == "table" and obj._hasPosition ~= nil
  local positioned = not (grenton and obj._hasPosition == false)
  if positioned then
    local pos
    if has(obj, "getPosition") then pos = call(obj, "getPosition") else pos = h:getValue() end
    d.value = tonumber(pos)
  end
  if grenton then d.movement = tonumber(call(obj, "getState")) end
  d.control = free and has(obj, "open") and has(obj, "close")
  d.stop = has(obj, "stop")
  d.setpos = d.control and positioned and has(obj, "setPosition")
  return d
end

local function describeBase(path, h)
  local o = h.options or {}
  local t = h.type
  if not (SWITCHABLE[t] or READABLE[t] or RUNNABLE[t] or t == "cover" or t == "climate") then return nil end
  local d = { path = path, type = t, name = tostring(o.name or path), area = o.area, hold = sensitive(path, o, t) }
  local free = not o.readonly and not o.pin
  d.changed = tonumber(call(h, "getLastChanged"))
  if t == "cover" then return describeCover(d, h, free) end
  if RUNNABLE[t] then d.control = free; return d end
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
  d.control = (SWITCHABLE[t] == true or t == "number") and free
  if t == "number" then
    d.min, d.max, d.step = tonumber(o.min) or 0, tonumber(o.max) or 100, tonumber(o.step) or 1
  end
  if d.control and dimmable(h) then
    local level = tonumber(call(h.object, "getBrightness"))
    if not level and t == "dimmer" and tonumber(v) then level = tonumber(v) * 100 end
    d.level = level and math.floor(level + 0.5) or 0
  end
  if d.control and hasColor(h) then
    local ok, r, g, b = pcall(h.object.getColor, h.object)
    if ok and tonumber(r) and tonumber(g) and tonumber(b) then
      d.rgb = string.format("#%02x%02x%02x", math.floor(r), math.floor(g), math.floor(b))
    else
      d.rgb = "#ffffff"
    end
  end
  local unit = o.unit
  if not unit and ExposedObjects.unitOf then
    local ok, u = pcall(ExposedObjects.unitOf, h)
    if ok then unit = u end
  end
  d.unit = unit
  return d
end

-- Wspólne dane z edytorem w aplikacji: nazwy, sekcje (jako pomieszczenia), ukrywanie, kolejność, tylko odczyt
local function describe(path, h)
  if hasMatch(CFG.hide, path) then return nil end
  local d = describeBase(path, h)
  if not d then return nil end
  local name = st.names[path]
  if name then d.name = name end
  local group = st.groups[path] or d.area
  if group then
    group = st.alias[group] or group
    d.area = group
    d.so = st.sorder[group]
  end
  d.io = st.order[path]
  if st.hidden[path] then d.hidden = true end
  if hasMatch(CFG.readonly, path) then d.control, d.stop, d.setpos = false, false, false end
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
<meta name="mobile-web-app-capable" content="yes"><meta name="apple-mobile-web-app-capable" content="yes"><title>Dom</title>
<style>
:root{--bg:#0e1a20;--fg:#eef5f4;--card:#14262d;--btn:#26424a;--line:#4b6a72;--acc:#7fd1c1}
body.light{--bg:#eef2f3;--fg:#10262c;--card:#ffffff;--btn:#d5e2e5;--line:#a9c0c6;--acc:#127c6c}
/*SHAREDTHEME*/
body.black{--bg:#000;--fg:#d8d8d8;--card:#101010;--btn:#222;--line:#333;--acc:#e0a63c}
body.blue{--bg:#0b1633;--fg:#eaf0ff;--card:#14224a;--btn:#24366b;--line:#41579b;--acc:#8fb4ff}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
[hidden]{display:none!important}
body{margin:0;background:var(--bg);color:var(--fg);font:15px system-ui,sans-serif}
header{display:flex;gap:8px;align-items:center;padding:8px 56px 8px 8px;flex-wrap:wrap}
body.single:not(.edit) header,body.kiosk:not(.edit) header{display:none}
button,select,input,textarea,.btn{background:var(--btn);color:inherit;border:0;border-radius:10px;padding:10px 12px;font:inherit;max-width:100%;cursor:pointer}
button.primary{background:var(--acc);color:var(--bg);font-weight:700}
#tabs{display:flex;gap:6px;flex-wrap:wrap;margin-right:auto}
#tabs button.active{background:var(--acc);color:var(--bg);font-weight:700}
.only-edit{display:none}.edit .only-edit{display:inline-block}
.edit div.only-edit{display:block}
body.single:not(.kiosk):not(.edit){padding-top:46px}
#dmenu{display:none;position:fixed;right:8px;top:54px;z-index:6;flex-direction:column;gap:2px;min-width:240px;max-width:calc(100vw - 16px);background:var(--card);border:1px solid var(--line);border-radius:14px;padding:6px;box-shadow:0 6px 24px #000a}
body.menu #dmenu{display:flex}body.edit #dmenu{display:none!important}
#dmenu button{background:none;text-align:left;width:100%;padding:12px 14px}
#dmenu button:hover,#dmenu button:active{background:var(--btn)}
#dmenu summary{padding:12px 14px;cursor:pointer;border-radius:10px;list-style:none}#dmenu summary:hover{background:var(--btn)}#dmenu details button{padding-left:30px}
#dmenu hr{border:0;border-top:1px solid var(--line);margin:4px 0;width:100%}
#histpage{position:fixed;inset:0;z-index:9;background:var(--bg);display:flex;flex-direction:column}
#histpage .hbar{display:flex;justify-content:space-between;align-items:center;padding:8px 12px}
#histframe{flex:1;border:0;width:100%}
#stale{background:#8a5a00;color:#fff;padding:8px 12px;text-align:center}
#hint{padding:0 12px 8px;opacity:.8;font-size:13px}
#burger{display:flex;align-items:center;justify-content:center;position:fixed;right:8px;top:8px;width:38px;height:38px;padding:0;border-radius:50%;font-size:19px;line-height:1;opacity:.75;z-index:6;box-shadow:0 2px 8px #0006}
body.kiosk #burger{opacity:.35}
body.edit #burger{display:none}
body.menu #burger{opacity:1;background:var(--acc);color:var(--bg)}
body.menu #burger{font-size:0}body.menu #burger::before{content:'✕';font-size:19px}
@keyframes slideL{from{transform:translateX(40px);opacity:.3}to{transform:none;opacity:1}}
@keyframes slideR{from{transform:translateX(-40px);opacity:.3}to{transform:none;opacity:1}}
#stage.sl{animation:slideL .22s ease-out}#stage.sr{animation:slideR .22s ease-out}
#badges{display:flex;gap:6px;flex-wrap:wrap;padding:0 8px 8px}
#badges:empty{display:none}
#badges button{border-radius:2em;padding:6px 12px}
#badges button.on{background:#ffc440;color:#231a00}

#stage{position:relative;margin:0 auto;max-width:100%;width:fit-content;min-width:min(100%,320px)}
#bg{display:block;max-width:100%;max-height:calc(100vh - 70px)}
#stage.empty{width:100%;min-height:calc(100vh - 70px);background:var(--card)}
#stage.grid{width:100%;min-height:0;height:auto;background:none;display:grid;gap:10px;padding:8px;align-items:stretch;
 grid-template-columns:repeat(auto-fill,minmax(calc(150px*var(--size,1)),1fr))}
#welcome{position:absolute;left:50%;top:24px;transform:translateX(-50%);width:min(92%,420px);background:var(--card);border:1px solid var(--line);border-radius:16px;padding:18px;text-align:center;z-index:2}
.grid #welcome{position:static;transform:none;grid-column:1/-1;justify-self:center;width:100%;max-width:420px}
#welcome button{display:block;width:100%;margin-top:10px;padding:14px}

.pin{position:absolute;transform:translate(-50%,-50%);width:max-content;min-width:4.9em;max-width:14em;text-align:center;overflow-wrap:anywhere;line-height:1.2;
 background:rgba(20,38,45,.85);color:#eef5f4;border:2px solid var(--line);border-radius:1em;padding:.4em .65em;user-select:none;-webkit-user-select:none;cursor:pointer;
 font-size:calc(13px * var(--k,1) * var(--s,1))}
.light .pin{background:rgba(255,255,255,.9);color:#10262c}
.grid .pin{position:relative;transform:none;width:auto;min-width:0;max-width:none;min-height:6.5em;display:flex;flex-direction:column;align-items:center;justify-content:center}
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
.pin.heading{background:none;border-color:transparent;font-size:calc(17px * var(--s,1));font-weight:700}
.grid .pin.heading{grid-column:1/-1;min-height:0;align-items:flex-start;text-align:left;padding:.5em .2em 0}
.pin.offsel .offlist{max-height:16em;overflow:auto;text-align:left;width:100%;margin:6px 0}
.pin.offsel .offroom{font-weight:700;margin-top:6px}
.pin.offsel label{display:flex;gap:8px;align-items:center;padding:3px 0;font-weight:400}
.pin.offsel .offroom{font-weight:700}
.pin.offsel input[type=checkbox]{width:20px;height:20px}
.pin.offsel .offbar{display:flex;gap:6px;flex-wrap:wrap;align-items:center;justify-content:space-between;width:100%}
.pin.list,.pin.offsel,.pin.shopping,.pin.calendar,.pin.weather{max-width:22em;min-width:14em;cursor:default}
.grid .pin.list,.grid .pin.offsel,.grid .pin.shopping,.grid .pin.calendar,.grid .pin.weather{max-width:none;min-width:0;grid-column:span 2;justify-content:flex-start}
.rows{align-self:stretch;text-align:left;margin-top:.3em}
.row{display:flex;gap:.5em;justify-content:space-between;align-items:center;padding:.45em .2em;border-top:1px solid #8885;cursor:pointer}
.row b{white-space:nowrap}.row.on b{color:#ffb000}
.days{display:flex;gap:.6em;justify-content:center;margin-top:.4em;flex-wrap:wrap}.days span{display:block}
.addline{display:flex;gap:4px;align-self:stretch;margin-top:.4em}.addline input{flex:1;min-width:0;cursor:text;padding:.4em .6em}.addline button{padding:.4em .8em}
.warn-hi{box-shadow:0 0 0 3px #e5484d}.warn-lo{box-shadow:0 0 0 3px #4a90e2}
.btns{display:flex;gap:4px;justify-content:center;margin-top:4px;align-items:center}
.btns button{padding:.45em 0;min-width:2.9em;border-radius:.6em;touch-action:none;background:var(--btn);color:var(--fg)}
.pin input[type=range]{width:100%;max-width:11em;padding:0;background:none;margin-top:.3em;touch-action:none}
.pin svg{display:block;margin:.2em auto 0}
.clock-t{font-size:2.2em;font-weight:700;display:block}
.note{white-space:pre-wrap;display:block}
.pin.web,.pin.image{padding:.3em;max-width:none}
.pin.web iframe,.pin.image img{width:18em;height:12em;border:0;border-radius:.7em;background:#000;object-fit:cover;display:block}
.grid .pin.web,.grid .pin.image{grid-column:span 2}
.grid .pin.web iframe,.grid .pin.image img{width:100%}
#stage .pin.vclu{padding:.3em;max-width:none;cursor:default}
.pin.vclu iframe{width:22em;max-width:90vw;height:calc(28em * var(--s,1));border:0;border-radius:.7em;display:block;background:#000}
.grid .pin.vclu{grid-column:1/-1}.grid .pin.vclu iframe{width:100%;max-width:100%}
.pin.grafana iframe{width:22em;max-width:90vw;height:calc(16em * var(--s,1));border:0;border-radius:.7em;display:block}
.grid .pin.grafana{grid-column:1/-1}.grid .pin.grafana iframe{width:100%;max-width:100%}
.pin.vclu a{color:inherit;font-size:.9em;display:block;padding:.3em}
.edit .pin.vclu a{pointer-events:none}
.edit .pin{border-style:dashed;cursor:move}
.edit .pin.heading{border-color:var(--line)}
.edit .grid .pin.heading{padding:.9em 1.8em}
.edit #stage:not(.grid) .pin{touch-action:none}
.edit .btns,.edit .pin input,.edit .pin iframe,.edit .pin .rows,.edit .addline{pointer-events:none;opacity:.5}
.tool{position:absolute;top:-10px;width:26px;height:26px;border-radius:13px;color:#fff;font-size:14px;line-height:26px;display:none;text-align:center;text-shadow:none;font-weight:400;z-index:1}
.edit .tool{display:block}
.rm{right:-8px;background:#c0453a}.cfg{left:-8px;background:#2f7d74}
.mv{top:auto;bottom:-8px;background:#555}.mv.l{left:-8px}.mv.r{right:-8px}

.pin iframe.gfx{display:block;width:100%;height:170px;border:0;border-radius:8px;margin-top:6px;pointer-events:none}
#d-chart iframe.gfx{height:280px;pointer-events:auto}
.sheet{position:fixed;left:0;right:0;bottom:0;margin:0 auto;max-width:460px;max-height:85vh;overflow:auto;background:var(--card);border:1px solid var(--line);
 border-radius:16px 16px 0 0;padding:14px;display:none;z-index:5;box-shadow:0 -4px 20px #0008}
.sheet h3{margin:0 0 10px;font-size:17px}
.sheet label{display:flex;gap:10px;align-items:center;justify-content:space-between;margin-bottom:8px}
.sheet label>input:not([type=checkbox]),.sheet label>select,.sheet label>textarea{flex:1;min-width:0}
.sheet input[type=color]{max-width:70px;height:40px;padding:2px}
.sheet input[type=checkbox]{width:22px;height:22px}
.foot{display:flex;gap:8px;justify-content:flex-end;flex-wrap:wrap;position:sticky;bottom:-14px;background:var(--card);padding:10px 0}
.choices{max-height:45vh;overflow:auto;margin-bottom:8px}
.choices label{justify-content:flex-start;padding:6px 2px;border-bottom:1px solid #8883;margin:0}
.choices small{opacity:.65;display:block}
.choices>button{display:block;width:100%;text-align:left;margin-bottom:6px}
.choices h4{margin:10px 0 2px;opacity:.7}
.seg{display:flex;gap:6px;margin-bottom:8px}.seg button{flex:1;padding:8px 4px}.seg button.active{background:var(--acc);color:var(--bg);font-weight:700}
#d-state{font-size:2em;font-weight:700;text-align:center}
#d-when{text-align:center;opacity:.7;margin-bottom:8px}
#d-ctl{display:flex;gap:8px;justify-content:center;flex-wrap:wrap;margin-bottom:10px;align-items:center}
#d-ctl input[type=range]{width:100%}
#d-chart svg{width:100%;height:auto;display:block}
#msg{position:fixed;bottom:10px;left:50%;transform:translateX(-50%);background:#000d;color:#fff;padding:8px 14px;border-radius:10px;display:none;z-index:8;max-width:92%}
#saver{position:fixed;inset:0;background:#000;color:#777;display:none;z-index:10;text-align:center}
#saver div{position:absolute;left:0;right:0}#saver b{display:block;font-size:18vmin}
#saver em{display:block;font-style:normal;font-size:7vmin}
#saver img{position:absolute;inset:0;width:100%;height:100%;object-fit:contain}
#saver.photos{color:#fff;text-shadow:0 0 8px #000,0 0 3px #000}
.tool.sd{left:50%;top:-10px;margin-left:-13px;background:#7a5af8}
.tool.mv.m{left:50%;margin-left:-17px;width:34px;background:#2f7d74;touch-action:none;cursor:grab}
.edit .grid .pin:not(.heading){padding-top:1.1em;padding-bottom:1.5em}
.pin.dragging{opacity:.6;outline:3px dashed var(--acc)}
.swatches{display:flex;gap:3px;justify-content:center;margin-top:5px;flex-wrap:wrap}
.swatches button{width:1.5em;height:1.5em;padding:0;border-radius:50%;border:2px solid #8888}
.edit .swatches{pointer-events:none;opacity:.5}
#pinbox{position:fixed;inset:0;background:#000b;z-index:9;display:flex;align-items:center;justify-content:center}
#pinbox>div{background:var(--card);border:1px solid var(--line);border-radius:16px;padding:16px;width:min(90%,300px);text-align:center}
#pin-in{width:100%;margin-top:10px;font-size:24px;text-align:center;letter-spacing:6px;cursor:text}

#alerts button{display:block;width:100%;background:#c0453a;color:#fff;font-size:1.15em;font-weight:700;border-radius:0;margin-bottom:2px;padding:14px}
#night{position:fixed;inset:0;background:#000;pointer-events:none;z-index:11}
.pin.glow{min-width:0;width:calc(7em * var(--s,1));height:calc(7em * var(--s,1));border:0;border-radius:50%;padding:0;background:transparent!important;display:flex;align-items:center;justify-content:center}
.pin.glow .name,.pin.glow i{display:none}.pin.glow .ico{opacity:.55}
.pin.glow.on{background:radial-gradient(circle,var(--glow,#ffc440) 0%,transparent 70%)!important;mix-blend-mode:screen}
.pin.glow.on .ico{opacity:1}
.edit .pin.glow{border:2px dashed var(--line)}
.dial{touch-action:none;cursor:pointer}
.dial text{fill:currentColor;font-weight:700}
.legend{display:flex;gap:.7em;justify-content:center;flex-wrap:wrap;font-size:.9em}
.pin.multi,.pin.log,.pin.frequent{min-width:14em;max-width:24em;cursor:default}
.grid .pin.multi,.grid .pin.log,.grid .pin.frequent{max-width:none;min-width:0;grid-column:span 2;justify-content:flex-start}
.pin.multi svg{width:100%!important}
#d-sum{text-align:center;margin:.3em 0}
#d-after{margin-bottom:8px;flex-wrap:wrap}#d-after button{padding:.5em .8em}
details{margin-bottom:8px}summary{cursor:pointer;padding:6px 0}
@media (max-width:600px){.grid .pin.multi,.grid .pin.log,.grid .pin.frequent{grid-column:1/-1}}

.days{display:flex;gap:4px;flex-wrap:wrap;margin-bottom:8px}.days button{padding:.4em .6em;opacity:.45}.days button.active{opacity:1}
.rows .row button{padding:.3em .6em}
#planpanel .row span{flex:1;text-align:left}#planpanel .row.off span{opacity:.5;text-decoration:line-through}
.pin.scene{cursor:pointer}
body.glass{--bg:#060d18;--fg:#eaf4ff;--card:#0f2236;--btn:#1d3a57;--line:#36587a;--acc:#5fe0d0;
 background:radial-gradient(900px 600px at 10% -10%,#14486a99,transparent),radial-gradient(800px 600px at 100% 0%,#4a2a8a66,transparent),#060d18;background-attachment:fixed}
.glass .pin{backdrop-filter:blur(12px);-webkit-backdrop-filter:blur(12px);border-color:rgba(255,255,255,.2);color:#eaf4ff;box-shadow:0 6px 24px #0006}
.glass .pin.glow,.glass .pin.zone,.glass .pin.heading,.glass .pin.text,.glass .pin.tile{backdrop-filter:none;-webkit-backdrop-filter:none;box-shadow:none}
#sidebox{position:absolute;left:12px;width:236px;display:flex;flex-direction:column;gap:8px;z-index:1;padding:4px}
#sidebox[hidden]{display:none}
#sidebox>*{flex:none}
#sidebox .pin.side{position:relative;transform:none;background:none!important;border:0!important;box-shadow:none;display:block!important;width:auto;text-align:left;cursor:default;min-height:0;max-width:none;padding:.2em .3em}
#sidebox .pin.side>*{display:block;margin:0 0 .35em;overflow-wrap:anywhere}
#sidebox .pin.side .clock-t{font-size:3.6em;font-weight:300;line-height:1}
#sidebox .pin.side .clock-d{font-size:1.05em;opacity:.7;text-transform:capitalize}
#sidebox .pin.side .greet{font-size:1.4em;font-weight:700;margin-top:.5em}
#sidebox .pin.side .sum{font-size:1.2em;font-weight:700;line-height:1.3}
#sidebox .pin.side .dim{opacity:.6}
body.hasside #stage.grid{padding-left:268px}
@media (max-width:640px){#sidebox{position:static;width:auto;margin:8px}body.hasside #stage.grid{padding-left:8px}}
body.matt .pin.tile,body.matt .pin.zone{background-image:none!important;text-shadow:none!important}
body.matt{--bg:#17181b;--fg:#f2f2f5;--card:#232428;--btn:#34363c;--line:#3f4148;--acc:#ffb347;background:#17181b}
.matt .pin{border:0!important;border-radius:22px;background:rgba(255,255,255,.07)!important;color:#f2f2f5!important;box-shadow:none;align-items:flex-start;text-align:left;justify-content:space-between;padding:.9em;transition:background .25s,color .25s}
.matt .pin .ico{font-size:1.5em;margin-bottom:.5em;filter:grayscale(.3)}
.matt .pin .name{font-weight:600;font-size:.95em}
.matt .pin i,.matt .pin small{opacity:.6;font-style:normal;font-size:.8em}
.matt .pin.on,.matt .pin.lit{background:#f4f4f7!important;color:#1b1c1f!important}
.matt .pin.on i,.matt .pin.on small{opacity:.55}
.matt .pin.on .ico{filter:none}
.matt .pin.heading{grid-column:1/-1;background:none!important;font-size:1.6em;font-weight:700;padding:.4em .1em 0;min-height:0}
.matt .pin.heading .name{font-size:1em;font-weight:700}
.matt .pin.side{background:none!important;position:fixed;left:14px;top:14px;width:236px;min-height:0;padding:.4em .6em;cursor:default;gap:.3em;z-index:1}
.matt .side .clock-t{font-size:4.2em;font-weight:300;line-height:1}
.matt .side .clock-d{font-size:1.05em;opacity:.7;text-transform:capitalize}
.matt .side .greet{font-size:1.5em;font-weight:700;margin-top:.7em}
.matt .side .sum{font-size:1.25em;font-weight:700;line-height:1.3}
.matt .side .dim{opacity:.55;font-size:.95em}
.matt #stage.grid{grid-template-columns:repeat(auto-fill,minmax(calc(150px*var(--size,1)),1fr));gap:12px;padding-bottom:70px}
.matt .pin.clock{grid-column:1/-1}
.matt #badges{position:fixed;left:50%;bottom:10px;transform:translateX(-50%);z-index:5;background:rgba(40,41,46,.85);backdrop-filter:blur(14px);-webkit-backdrop-filter:blur(14px);border-radius:3em;padding:6px 10px;gap:4px;max-width:96vw}
.matt #badges button{background:transparent;border:0;color:#f2f2f5}
.matt #badges button.on{background:#f4f4f7;color:#1b1c1f}
.matt #details{top:50%;bottom:auto;transform:translateY(-50%);max-width:880px;width:calc(100% - 24px);max-height:88vh;border-radius:28px;padding:22px 24px;
 background:rgba(38,39,44,.72);box-shadow:0 0 0 100vmax rgba(0,0,0,.5),0 20px 60px #000a;color:#f2f2f5}
.matt #details.open,.matt #details[style*="block"]{display:grid!important;grid-template-columns:minmax(220px,.8fr) minmax(0,1.4fr);column-gap:26px;align-items:start}
.matt #details>*{grid-column:1}
.matt #details #d-chart,.matt #details #d-range,.matt #details #d-sum,.matt #details #d-log,.matt #details #d-days{grid-column:2}
.matt #details #d-chart{grid-row:1/span 4}
.matt #details #d-range{grid-row:5}.matt #details #d-sum{grid-row:6}.matt #details #d-log{grid-row:7}.matt #details #d-days{grid-row:8}
.matt #details .foot{grid-column:1/-1;margin-top:14px}
.matt #details h3{font-size:1.5em;font-weight:700;margin-bottom:2px}
.matt #d-state{font-size:3em;font-weight:300;text-align:left;line-height:1.1;margin:.1em 0}
.matt #d-when{opacity:.55;margin-bottom:10px}
.matt #d-bar{height:10px;border-radius:6px;background:rgba(255,255,255,.14);overflow:hidden;margin:4px 0 14px}
.matt #d-bar i{display:block;height:100%;background:#ff9f1c;border-radius:6px;transition:width .3s}
.matt #d-ctl{justify-content:flex-start}
.matt #d-ctl button{border-radius:2em;background:rgba(255,255,255,.14);color:#f2f2f5;border:0;padding:.6em 1.2em}
.matt #d-ctl input[type=range]{accent-color:#ff9f1c;height:28px}
.matt #d-range button{border-radius:2em}
@media (max-width:700px){.matt #details.open,.matt #details[style*="block"]{display:block!important}.matt #details{top:auto;bottom:0;transform:none;border-radius:26px 26px 0 0}}
.matt .sheet{background:rgba(35,36,40,.78);backdrop-filter:blur(22px);-webkit-backdrop-filter:blur(22px);border:0;border-radius:26px 26px 0 0}
@media (max-width:760px){.matt #stage.grid{padding-left:8px}.matt .pin.side{position:static;width:auto;grid-column:1/-1}}
body .pin.tile{display:flex;flex-direction:column;align-items:flex-start;justify-content:flex-end;text-align:left;min-width:10em;min-height:9em;padding:.8em;
 background:transparent;color:#fff;text-shadow:0 1px 4px #000c;border-color:rgba(255,255,255,.22);transition:box-shadow .3s,border-color .3s}
.pin.tile .ico{display:none}
.pin.tile .name{font-size:1.2em;font-weight:700}
.pin.tile>*:not(.picbg):not(.tool){position:relative;z-index:1}
.picbg{position:absolute;inset:-2px;border-radius:inherit;z-index:0;background:linear-gradient(135deg,#2c5068,#101d28) center/cover;filter:brightness(.55) saturate(.9);transition:filter .3s}
.picbg:after{content:'';position:absolute;inset:0;border-radius:inherit;background:linear-gradient(to top,#000a,transparent 60%)}
.pin.tile.lit .picbg{filter:brightness(1.05) saturate(1.1)}
body .pin.tile.lit{border-color:#ffc440;box-shadow:0 0 18px rgba(255,196,64,.5)}
body .pin.zone{min-width:0;max-width:none;padding:.4em .6em;border-radius:.9em;display:flex;flex-direction:column;align-items:flex-start;justify-content:flex-end;text-align:left;
 background:rgba(255,255,255,.04);border:1.5px solid rgba(255,255,255,.3);color:#fff;text-shadow:0 1px 3px #000,0 0 2px #000;backdrop-filter:none;box-shadow:none;transition:background .3s,box-shadow .3s}
.pin.zone small,.pin.zone .ico{display:none}
.pin.zone .name{font-weight:700}
.pin.zone i{font-size:.95em;font-weight:600}
body .pin.zone.lit{background:radial-gradient(ellipse at center,rgba(var(--gl,255,196,64),.5),rgba(var(--gl,255,196,64),.14) 75%);border-color:rgba(var(--gl,255,196,64),.95);box-shadow:0 0 26px rgba(var(--gl,255,196,64),.55)}
.edit .pin.zone{border-style:dashed}
.rs{right:-8px;top:auto;bottom:-8px;background:#7a5af8;cursor:nwse-resize;touch-action:none}
</style></head><body>
<header><div id="tabs"></div>
<button id="addbtn" class="only-edit primary">+ Dodaj</button>
<button id="viewcfg2" class="only-edit">⚙ Widok</button>
<button id="undo" class="only-edit">↶ Cofnij</button>
<label class="btn only-edit" id="photobtn">Zdjęcie<input id="file" type="file" accept="image/*" hidden></label>
<button id="doneedit" class="only-edit primary">✔ Gotowe</button></header>
<button id="burger" aria-label="Menu" aria-expanded="false">☰</button>
<nav id="dmenu">
<button id="searchbtn">🔍 Szukaj urządzenia</button>
<button id="histbtn" hidden>📊 Historia (wykresy)</button>
<button id="scenesbtn">🎬 Sceny</button>
<button id="plansbtn">⏱ Harmonogram</button>
<details id="mauto"><summary>✨ Widoki automatyczne</summary>
<button id="v-auto">Karta na każde pomieszczenie</button>
<button id="v-flat">Osobne kafelki urządzeń</button>
<button id="v-rooms">Mozaika pomieszczeń</button>
<button id="v-zones">Dom na planie (strefy pokoi)</button>
</details>
<hr>
<button id="edit">✏️ Edytuj ten widok</button>
<button id="viewcfg">⚙ Ustawienia widoku</button>
<button id="newview">＋ Nowy widok</button>
<hr>
<button id="screencfg">🖥 Ustawienia panelu</button>
</nav>
<div id="histpage" hidden><div class="hbar"><b>📊 Historia</b><button id="histclose" class="primary">✕ Zamknij</button></div><iframe id="histframe" sandbox="allow-scripts allow-same-origin allow-forms" referrerpolicy="no-referrer" title="Historia"></iframe></div>
<div id="stale" role="alert" hidden></div>
<div id="alerts" role="alert"></div>
<div id="hint" class="only-edit"></div>
<div id="badges"></div>
<aside id="sidebox" class="grid" hidden></aside>
<div id="stage" class="empty"><img id="bg" alt="" hidden><div id="welcome" hidden>
<b>Ten widok jest pusty</b><br>Wybierz, jak zacząć. Wszystko można potem zmienić.
<button id="w-auto" class="primary">✨ Utwórz automatycznie: karta na każde pomieszczenie</button>
<button id="w-flat">▤ Automatycznie: osobne kafelki urządzeń</button>
<button id="w-rooms">▦ Mozaika pomieszczeń</button>
<button id="w-zones">🏡 Dom na planie (strefy pokoi)</button>
<button id="w-add">+ Dodam sam</button></div></div>
<div id="msg" role="status"></div>
<div id="night" hidden></div>
<div id="saver"><img id="saver-img" alt="" hidden><div id="saverbox"><b></b><span></span><em></em></div></div>
<form id="pinbox" hidden><div><b id="pin-why"></b><input id="pin-in" type="password" inputmode="numeric" autocomplete="off" maxlength="8" aria-label="PIN">
<div class="foot"><button type="button" id="pin-no">Anuluj</button><button class="primary">OK</button></div></div></form>

<div id="addpanel" class="sheet">
<h3>Co dodać?</h3>
<div class="seg"><button id="a-tobj" class="active">Moje urządzenia</button><button id="a-tcard">Karty dodatkowe</button><button id="a-tplug">Z pluginów</button></div>
<input id="a-search" placeholder="🔍 Szukaj po nazwie lub pokoju" style="width:100%;margin-bottom:8px;cursor:text">
<div id="a-list" class="choices"></div>
<div class="foot"><button id="a-ok" class="primary">Dodaj zaznaczone</button><button class="close">Zamknij</button></div>
</div>

<div id="search" class="sheet">
<h3>Szukaj urządzenia</h3>
<input id="q" placeholder="Nazwa, pokój lub rodzaj" style="width:100%;cursor:text">
<div id="q-list" class="rows choices"></div>
<div class="foot"><button class="close primary">Zamknij</button></div>
</div>

<div id="scenepanel" class="sheet">
<h3>Sceny</h3>
<div id="sc-list" class="rows"></div>
<details><summary>+ Nowa scena</summary>
<small>Ustaw urządzenia tak, jak mają być, zaznacz je i zapisz.</small>
<label>Nazwa <input id="sc-name" maxlength="30" placeholder="np. Kino"></label>
<div id="sc-devices" class="choices"></div>
<div class="choices"><button id="sc-save" class="primary">Zapisz obecny stan jako scenę</button></div>
</details>
<div class="foot"><button class="close primary">Zamknij</button></div>
</div>

<div id="planpanel" class="sheet">
<h3>Harmonogram</h3>
<small id="pl-clock"></small>
<div id="pl-list" class="rows"></div>
<details><summary>+ Nowy plan</summary>
<label>Co <select id="pl-target"></select></label>
<label id="pl-onrow">Zrób <select id="pl-on"><option value="1">włącz</option><option value="0">wyłącz</option></select></label>
<label>O godzinie <input id="pl-time" type="time"></label>
<div id="pl-days" class="days"></div>
<div class="choices"><button id="pl-save" class="primary">Dodaj plan</button></div>
</details>
<div class="foot"><button class="close primary">Zamknij</button></div>
</div>

<div id="panel" class="sheet">
<h3>Ustawienia karty</h3>
<label data-f="all">Nazwa <input id="p-label" maxlength="40"></label>
<label data-f="text">Treść <textarea id="p-text" rows="3" maxlength="200"></textarea></label>
<label data-f="text">Wstaw wartość <select id="p-insert"></select></label>
<label data-f="url">Adres <input id="p-url" placeholder="http://..." maxlength="400"></label>
<label data-f="gf">Wykres z Historii (Grafana) na karcie <input id="p-gf" type="checkbox"></label>
<label data-f="grange">Zakres czasu <select id="p-grange"><option value="1h">1 godzina</option><option value="6h">6 godzin</option><option value="24h">24 godziny</option><option value="7d">7 dni</option><option value="30d">30 dni</option><option value="1y">rok</option></select></label>
<small data-f="grange">W Grafanie: panel → Share → Link → skopiuj i wklej wyżej.</small>
<label data-f="link">Przejdź do <select id="p-view"></select></label>
<label data-f="room">Pokój <select id="p-area"></select></label>
<label data-f="room">Kafelek w stylu mozaiki (dotyk przełącza światła) <input id="p-tile" type="checkbox"></label>
<div class="choices" data-f="pic"><button id="p-pic">🖼 Zdjęcie kafelka (wgraj)</button><button id="p-picdel">Usuń zdjęcie kafelka</button><input id="p-picfile" type="file" accept="image/*" hidden></div>
<label data-f="shop">Lista (puste = pierwsza) <input id="p-list" maxlength="40"></label>
<div data-f="list" id="p-paths" class="choices"></div>
<label data-f="vclu">Dashboard <select id="p-dash"></select></label>
<label data-f="vclu">Port panelu vCLU <input id="p-port" type="number" placeholder="8080"></label>
<label data-f="obj">Rodzaj karty <select id="p-kind"></select></label>
<label data-f="range">Skala od <input id="p-min" type="number"></label>
<label data-f="range">Skala do <input id="p-max" type="number"></label>
<label data-f="num">Czerwona ramka powyżej <input id="p-hi" type="number"></label>
<label data-f="num">Niebieska ramka poniżej <input id="p-lo" type="number"></label>
<label data-f="all">Ikona <input id="p-icon" list="icons" maxlength="4" placeholder="emoji, - bez"></label>
<datalist id="icons"><option>💡<option>⏻<option>🌡<option>💧<option>🔥<option>❄<option>🚗<option>🚪<option>🔒<option>🌿<option>💦<option>⚡<option>📺<option>🛏<option>🛁<option>🍳<option>🎬<option>🌙<option>☀<option>🏠</datalist>
<label data-f="all">Kolor <input id="p-color" type="color"></label>
<label data-f="all">Przezroczystość <input id="p-alpha" type="range" min="0" max="100" step="5"></label>
<label data-f="all">Kształt <select id="p-shape"><option value="">kafelek</option><option value="circle">koło</option><option value="badge">plakietka</option><option value="icon">sama ikona</option><option value="glow">poświata (lampa na zdjęciu)</option><option value="zone">strefa (pokój na planie, dla karty Pokój)</option></select></label>
<label data-f="all">Wielkość <select id="p-scale"><option value="0.75">mały</option><option value="">zwykły</option><option value="1.35">duży</option><option value="1.8">bardzo duży</option></select></label>
<label data-f="act">Wymagaj przytrzymania <input id="p-hold" type="checkbox"></label>
<label data-f="all" id="p-sidel">W panelu bocznym <input id="p-side" type="checkbox"></label>
<label data-f="guard">Zabezpieczenie urządzenia <select id="p-guard"><option value="">brak</option><option value="confirm">pytaj o potwierdzenie</option><option value="pin">wymagaj PIN</option></select></label>
<label data-f="scene">Scena <select id="p-scene"></select></label>
<label data-f="grid">Szerokość <select id="p-wide"><option value="">zwykła</option><option value="2">podwójna</option><option value="3">cały wiersz</option></select></label>
<label data-f="obj">Alarm na ekranie <select id="p-alert"><option value="">nie</option><option value="on">gdy włączone / wykryte</option><option value="off">gdy wyłączone</option><option value="above">gdy powyżej</option><option value="below">gdy poniżej</option></select></label>
<label data-f="aval">Próg alarmu <input id="p-aval" type="number"></label>
<label data-f="all">Tylko od godziny <input id="p-from" type="time"></label>
<label data-f="all">Tylko do godziny <input id="p-to" type="time"></label>
<label data-f="all">Tylko na ekranie <select id="p-screen"><option value="">każdym</option><option value="phone">wąskim (telefon)</option><option value="wide">szerokim (tablet, PC)</option></select></label>
<label data-f="all">Pokazuj kartę <select id="p-vis"><option value="">zawsze</option><option value="on">gdy włączone</option><option value="off">gdy wyłączone</option><option value="above">gdy powyżej</option><option value="below">gdy poniżej</option></select></label>
<label data-f="vis">…patrząc na <select id="p-vpath"></select></label>
<label data-f="vval">Próg <input id="p-vval" type="number"></label>
<label>Przenieś do widoku <select id="p-moveto"></select></label>
<div class="foot"><button id="p-dup">Powiel</button><button id="p-all">Wygląd dla wszystkich</button><button class="close primary">Gotowe</button></div>
</div>

<div id="viewpanel" class="sheet">
<h3>Ustawienia widoku</h3>
<label>Nazwa <input id="v-name" maxlength="30"></label>
<label>Ikona <input id="v-icon" list="icons" maxlength="4" placeholder="emoji"></label>
<label>Układ <select id="v-type"><option value="">zdjęcie z obiektami</option><option value="grid">siatka kart</option></select></label>
<label>Pasek podsumowania u góry <input id="v-badges" type="checkbox"></label>
<label>Suwaki na kafelkach <input id="v-controls" type="checkbox"></label>
<label>Panel boczny (siatka kart) <input id="v-side" type="checkbox"></label>
<details id="v-sidecfg"><summary>Ustawienia panelu bocznego</summary><div id="v-sidelist" class="choices"></div><small>Kartę do panelu przenosisz w trybie edycji przyciskiem ⇥ albo w ⚙ karty.</small></details>
<label>Kolumny (siatka) <select id="v-cols"><option value="">automatycznie</option><option>1</option><option>2</option><option>3</option><option>4</option><option>5</option><option>6</option></select></label>
<details><summary>Plakietki w pasku</summary><div id="v-badgelist" class="choices"></div></details>
<div class="choices"><button id="v-dup">⧉ Kopiuj widok</button></div>
<div class="foot"><button id="v-left">◀ Przesuń</button><button id="v-right">Przesuń ▶</button><button id="v-del">Usuń widok</button><button class="close primary">Gotowe</button></div>
</div>

<div id="screenpanel" class="sheet">
<h3>Ekran</h3>
<label>Motyw (wszystkie urządzenia) <select id="s-theme"><option value="">ciemny</option><option value="light">jasny</option><option value="black">czarny</option><option value="blue">granatowy</option><option value="auto">jak w telefonie (jasny/ciemny)</option><option value="glass">szkło (ciemny, przezroczyste kafelki)</option><option value="matt">panel (grafit, jasne kafelki, panel boczny)</option><option value="shared">jak w aplikacji (wspólny motyw z edytora)</option></select></label>
<label>Rozmiar kart (to urządzenie) <select id="s-size"><option value="0.8">małe</option><option value="1">średnie</option><option value="1.3">duże</option><option value="1.6">bardzo duże</option></select></label>
<label>Ukryj pasek (to urządzenie) <input id="s-kiosk" type="checkbox"></label>
<label>Wygaszacz po <select id="s-saver"><option value="0">nigdy</option><option value="1">1 min</option><option value="5">5 min</option><option value="15">15 min</option></select></label>
<label>Wygaszacz pokazuje <select id="s-saverwhat"><option value="">zegar</option><option value="weather">zegar i pogodę</option><option value="photos">zdjęcia, zegar i pogodę</option></select></label>
<div class="choices"><button id="s-pick">🖼 Wgraj zdjęcia wygaszacza (do 10)</button><button id="s-clear">Usuń zdjęcia wygaszacza</button><button id="s-try">▶ Pokaż wygaszacz teraz</button><input id="s-photos" type="file" accept="image/*" multiple hidden></div>
<label>Powrót do 1. widoku po <select id="s-home"><option value="0">nigdy</option><option value="30">30 s</option><option value="120">2 min</option></select></label>
<div class="choices"><button id="s-export">⬇ Pobierz kopię układu (bez zdjęć)</button><button id="s-import">⬆ Wczytaj kopię układu</button><input id="s-importfile" type="file" accept=".json,application/json" hidden></div>
<label>Widok startowy (to urządzenie) <select id="s-start"></select></label>
<label>Przyciemnij w nocy <select id="s-dim"><option value="">nie</option><option value="0.5">trochę</option><option value="0.75">mocno</option><option value="0.9">bardzo mocno</option></select></label>
<label>…od <input id="s-nfrom" type="time"></label>
<label>…do <input id="s-nto" type="time"></label>
<label>Zmieniaj widoki co (to urządzenie) <select id="s-rotate"><option value="0">nigdy</option><option value="15">15 s</option><option value="30">30 s</option><option value="60">1 min</option></select></label>
<label>Dźwięk i wibracja alarmu (to urządzenie) <input id="s-beep" type="checkbox"></label>
<label>Komunikat o nowej wersji pluginu (to urządzenie) <input id="s-stale" type="checkbox"></label>
<label id="s-gfdrow">Wykresy w szczegółach z Grafany zamiast z vCLU (to urządzenie) <input id="s-gfd" type="checkbox"></label>
<details><summary>Widoki na tym urządzeniu</summary><div id="s-views" class="choices"></div></details>
<label>Blokada edycji PIN-em (wszystkie urządzenia) <input id="s-lock" type="checkbox"></label>
<small id="s-influx"></small>
<small id="s-version"></small>
<div class="foot"><button id="s-full">Pełny ekran</button><button class="close primary">Gotowe</button></div>
</div>

<div id="details" class="sheet">
<h3 id="d-name"></h3>
<div id="d-state"></div><div id="d-when"></div><div id="d-bar" hidden><i></i></div><div id="d-ctl"></div>
<div class="seg" id="d-range"><button data-h="1">1 h</button><button data-h="6">6 h</button><button data-h="24" class="active">24 h</button><button data-h="0">wszystko</button></div>
<div id="d-after" class="btns"></div>
<div id="d-sum"></div><div id="d-chart"></div><div id="d-log" class="rows"></div><div id="d-days" class="rows"></div>
<div class="foot"><button class="close primary">Zamknij</button></div>
</div>

<script>
var $=function(i){return document.getElementById(i)};
var views=[],cur=0,items=[],objs={},photos={},pics={},hist={},extra={},theme='',editing=false,busy=false,picked=null,nodes=new Map(),touched=Date.now(),version='',serverNow=0;
var editPin="",scenes=[],plans=[],locked=false,rotatedAt=0,audio=null,guard={},timers={},stats={},logs=null,alerting="",saverTimer=0,saverShots=[],saverAt=0,pinDone=null,found=null,undoStack=[],lastSaved='',detail=null,detailHours=24,addTab='obj',addPicked={};
var CARDS={heading:['Nagłówek sekcji','Duży napis na całą szerokość, np. „Salon”'],list:['Lista urządzeń','Kilka urządzeń w jednej karcie'],room:['Pokój','Temperatura i światła z jednego pokoju'],
 clock:['Zegar i data',''],weather:['Pogoda','Wymaga pluginu pogody (@vclu/weather)'],calendar:['Kalendarz','Najbliższe wydarzenia z kalendarzy vCLU'],shopping:['Lista zakupów','Wymaga pluginu Lista zakupów'],vclu:['Dashboard vCLU lub pluginu','Cała strona dashboardu w karcie'],
 multi:['Wykres kilku czujników','Do 4 urządzeń na jednym wykresie'],frequent:['Najczęściej używane','Układa się samo na tym urządzeniu'],log:['Dziennik zmian','Co i kiedy się zmieniło (około doby)'],
 scene:['Scena','Ustawia kilka urządzeń jednym dotknięciem'],
 alloff:['Zgaś światła','Jeden przycisk gasi światła w tym widoku'],offsel:['Zgaś wybrane','Lista świateł i pokoi do zaznaczenia, obok przycisk „Zgaś wybrane”'],link:['Przycisk do widoku','Przechodzi do innego widoku'],text:['Notatka','Dowolny tekst'],image:['Obraz / kamera','Obrazek z adresu http'],web:['Strona WWW','Strona z adresu http w ramce'],grafana:['Wykres Grafany','Panel z Grafany (link z Share)'],influx:['Status Historii','Ile pomiarów poszło do bazy (plugin Historia)']};
var ICONS={light:'💡',dimmer:'💡',switch:'⏻',fan:'🌀',lock:'🔒',garage_door:'🚗',temperature:'🌡',climate:'🌡',humidity:'💧',cover:'▤',scene:'▶',button:'🔘',motion:'🚶',occupancy:'🚶',power:'⚡',energy:'⚡',voltage:'⚡',current:'⚡',illuminance:'☀',number:'🔢',text:'📝',sensor:'📟',binary_sensor:'📟',link:'➜',alloff:'🌙',room:'🏠',list:'📋',calendar:'📅',shopping:'🛒',weather:'⛅',multi:'📈',frequent:'⭐',log:'📜',scene:'🎬',grafana:'📊',influx:'🗄'};
var TYPES={light:'światło',dimmer:'ściemniacz',switch:'przełącznik',fan:'wentylator',lock:'zamek',garage_door:'brama',temperature:'temperatura',climate:'termostat',humidity:'wilgotność',cover:'roleta',scene:'scena',button:'przycisk',motion:'ruch',occupancy:'obecność',power:'moc',energy:'energia',voltage:'napięcie',current:'prąd',illuminance:'jasność',number:'liczba',text:'tekst',sensor:'czujnik',binary_sensor:'czujnik'};
function pref(k,d){try{var v=localStorage.getItem('wwwdash_'+k);return v===null?d:v}catch(e){return d}}
function setPref(k,v){try{localStorage.setItem('wwwdash_'+k,v)}catch(e){}}
function msg(t){var m=$('msg');m.textContent=t;m.style.display='block';clearTimeout(m.t);m.t=setTimeout(function(){m.style.display='none'},2500)}
// pusta tabela z Lua przychodzi jako {}, nie []
function arr(x){return Array.isArray(x)?x:[]}
function el(tag,cls,txt){var e=document.createElement(tag);if(cls)e.className=cls;if(txt!==undefined)e.textContent=txt;return e}
function all(){return Object.keys(objs).map(function(k){return objs[k]}).filter(function(o){return !o.hidden}).sort(function(a,b){var sa=a.so===undefined?1e9:a.so,sb=b.so===undefined?1e9:b.so;if(sa!==sb)return sa-sb;return (a.area||'').localeCompare(b.area||'','pl')||((a.io===undefined?1e9:a.io)-(b.io===undefined?1e9:b.io))||a.name.localeCompare(b.name,'pl')})}
function nice(o){return o.name.replace(/_/g,' ')}
function api(path,body,type){
 var o={credentials:'same-origin'};
 if(body!==undefined){o.method='POST';o.headers={'X-Dash':'1','Content-Type':type||'application/json'};if(editPin)o.headers['X-Pin']=editPin;o.body=body}
 return fetch('/dashboard/pro/api/'+path,o).then(function(r){if(!r.ok)return r.text().then(function(t){throw new Error(t)});return r.json()})
}
function snapshot(){return JSON.stringify({views:views,theme:theme})}
// zdjęcie kafelka pobieramy raz; po wczytaniu karta rysuje się ponownie
function loadPic(n){if(pics[n]!==undefined)return;pics[n]='';api('pic/'+n).then(function(r){pics[n]=r.photo||'';draw()}).catch(function(){})}
function post(data){return api('layout',data).catch(function(e){msg('Błąd zapisu: '+e.message)})}
function save(){
 var now=snapshot();if(now===lastSaved)return;
 if(lastSaved){undoStack.push(lastSaved);if(undoStack.length>30)undoStack.shift()}
 lastSaved=now;return post(now)
}
function askPin(why,done){pinDone=done;$('pin-why').textContent=why;$('pin-in').value='';$('pinbox').hidden=false;$('pin-in').focus()}
function closePin(){pinDone=null;$('pinbox').hidden=true;busy=false}
$('pin-no').onclick=function(){closePin();redraw();drawDetails(true)};
$('pinbox').onsubmit=function(e){e.preventDefault();var done=pinDone,v=$('pin-in').value;if(!v)return;closePin();if(done)done(v)};
function send(cmd){
 var mode=guard[cmd.path],title=objs[cmd.path]?nice(objs[cmd.path]):cmd.path;
 if(mode==='pin'&&!cmd.pin){askPin('PIN: '+title,function(pin){cmd.pin=pin;send(cmd)});return}
 if(mode==='confirm'&&!confirm('Wykonać: '+title+'?')){redraw();drawDetails(true);return}
 countUse(cmd.path);
 // od razu pokaż nowy stan, serwer i tak potwierdzi przy odświeżeniu
 var o=objs[cmd.path];
 if(o){if(cmd.on!==undefined){o.value=cmd.on?1:0;if(o.level!==undefined&&cmd.on&&!o.level)o.level=100}
  if(cmd.level!==undefined){o.level=cmd.level;o.value=cmd.level/100}if(cmd.value!==undefined)o.value=cmd.value;if(cmd.target!==undefined)o.target=cmd.target;draw();drawDetails()}
 api('set',JSON.stringify(cmd)).then(function(){if(cmd.run)msg('Uruchomiono: '+title);setTimeout(refresh,400)}).catch(function(e){msg(e.message);refresh()})
}
function usage(){try{return JSON.parse(pref('use','{}'))||{}}catch(e){return {}}}
function countUse(q){var u=usage();u[q]=(u[q]||0)+1;setPref('use',JSON.stringify(u))}
function minutes(s){var m=/^(\d\d):(\d\d)$/.exec(s||'');return m?Number(m[1])*60+Number(m[2]):null}
// przedział godzin, także przez północ
function inTime(from,to){
 var a=minutes(from),b=minutes(to),d=new Date(),n=d.getHours()*60+d.getMinutes();
 if(a===null&&b===null)return true;if(a===null)a=0;if(b===null)b=1440;
 return a<=b?n>=a&&n<b:n>=a||n<b
}
function left(q){return timers[q]?Math.max(1,Math.ceil((timers[q]-serverNow)/60)):0}
function matches(cond,o,val){
 if(cond==='on')return isOn(o)||o.type==='cover'&&o.value>0;if(cond==='off')return !isOn(o);
 var n=Number(o.value),t=val||0;return cond==='above'?n>t:n<t
}
function noteText(it){
 return (it.text||it.label||'Notatka (⚙ aby zmienić)').replace(/\{([^{}]+)\}/g,function(all_,q){return objs[q]?label(objs[q]):all_})
}
function isGrid(){return views[cur]&&views[cur].type==='grid'}
function switchy(o){return !!o&&['switch','light','dimmer','fan','lock','garage_door'].indexOf(o.type)>=0}
function binary(o){return o.type==='binary_sensor'||o.type==='motion'||o.type==='occupancy'}
function runnable(o){return o.type==='scene'||o.type==='button'}
function isLight(o){return o.type==='light'||o.type==='dimmer'}
function isOn(o){if(!o)return false;if(o.type==='cover')return o.movement===1||o.movement===2;return Number(o.value)>0&&(switchy(o)||binary(o))}

function format(o,v){
 if(switchy(o)){if(o.type==='lock')return v>0?'zamknięty':'otwarty';if(o.type==='garage_door')return v>0?'otwarta':'zamknięta';return v>0?'wł.':'wył.'}
 if(binary(o))return v>0?'tak':'nie';
 if(o.type==='temperature'||o.type==='climate')return Number(v).toFixed(1)+' °C';
 if(o.type==='humidity')return Math.round(v)+' %';
 var n=Number(v);
 return (isNaN(n)?String(v):String(Math.round(n*100)/100))+(o.unit?' '+o.unit:'')
}
function label(o){
 if(!o)return 'brak';
 if(runnable(o))return 'uruchom';
 if(o.type==='cover'){
  if(o.movement===1)return '▲ w górę';if(o.movement===2)return '▼ w dół';
  if(o.value===undefined||o.value===null)return 'stoi';
  var p=Math.round(o.value);return p<=0?'zamknięta':p>=100?'otwarta':p+' %'
 }
 if(o.value===undefined||o.value===null)return '?';
 if((o.type==='light'||o.type==='dimmer')&&Number(o.value)>0&&o.level!==undefined&&o.level<100)return o.level+' %';
 return format(o,o.value)
}
function ago(at){
 if(!at||!serverNow)return '';var s=Math.max(0,serverNow-at);
 return s<60?'zmiana przed chwilą':s<3600?'zmiana '+Math.floor(s/60)+' min temu':s<86400?'zmiana '+Math.floor(s/3600)+' godz. temu':'zmiana '+Math.floor(s/86400)+' dni temu'
}
function visible(it){
 if(!inTime(it.from,it.to))return false;
 if(it.screen&&(window.innerWidth<=600)!==(it.screen==='phone'))return false;
 var o=objs[it.vpath||it.path];if(!it.vis||!o)return true;
 return it.vis==='on'?isOn(o):matches(it.vis,o,it.vval)
}
function range(it,o){
 var d=o&&o.type==='temperature'?[0,40]:o&&o.type==='power'?[0,3000]:o&&o.type==='number'?[o.min,o.max]:[0,100];
 var a=typeof it.min==='number'?it.min:d[0],b=typeof it.max==='number'?it.max:d[1];return b>a?[a,b]:d
}
function warnClass(it,o){
 var n=o?Number(o.value):NaN;
 if(typeof it.hi==='number'&&n>it.hi)return 'warn-hi';
 if(typeof it.lo==='number'&&n<it.lo)return 'warn-lo';
 return ''
}
var NS='http://www.w3.org/2000/svg';
function svg(w,h){var s=document.createElementNS(NS,'svg');s.setAttribute('viewBox','0 0 '+w+' '+h);s.style.width=w/12+'em';s.style.maxWidth='100%';return s}
function path(s,d,color,width){var p=document.createElementNS(NS,'path');p.setAttribute('d',d);p.setAttribute('fill','none');p.setAttribute('stroke',color);p.setAttribute('stroke-width',width);p.setAttribute('stroke-linecap','round');s.appendChild(p)}
function gauge(it,o){
 var r=range(it,o),f=Math.max(0,Math.min(1,(Number(o.value)-r[0])/(r[1]-r[0])||0)),s=svg(120,66),a=Math.PI*(1-f),w=warnClass(it,o);
 path(s,'M10 60 A50 50 0 0 1 110 60','#8886','10');
 if(f>0)path(s,'M10 60 A50 50 0 0 1 '+(60+50*Math.cos(a)).toFixed(1)+' '+(60-50*Math.sin(a)).toFixed(1),w==='warn-hi'?'#e5484d':w==='warn-lo'?'#4a90e2':it.color||'#ffc440','10');
 return s
}
var LINES=['#ffc440','#4a90e2','#34c759','#e5484d'];
function lines(series){
 var t0=Infinity,lo=Infinity,hi=-Infinity,now=Date.now(),s=svg(160,60);
 series.forEach(function(x){x.points.forEach(function(p){t0=Math.min(t0,p[0]);lo=Math.min(lo,p[1]);hi=Math.max(hi,p[1])})});
 if(t0===Infinity)return el('small','','brak historii');
 var min=lo,max=hi;if(hi===lo){hi+=1;lo-=1}
 series.forEach(function(x){
  if(!x.points.length)return;var d='';
  x.points.concat([[now,x.points[x.points.length-1][1]]]).forEach(function(p,i){
   d+=(i?' L':'M')+(3+154*(p[0]-t0)/Math.max(1,now-t0)).toFixed(1)+' '+(56-52*(p[1]-lo)/(hi-lo)).toFixed(1)});
  path(s,d,x.color,'1.5')
 });
 var box=el('div');box.style.alignSelf='stretch';box.appendChild(s);box.appendChild(el('small','',Math.round(min*10)/10+' – '+Math.round(max*10)/10));return box
}
// pokrętło: dotknij lub przeciągnij po łuku
function dial(o){
 var climate=o.type==='climate',min=o.min,max=o.max,val=climate?(typeof o.target==='number'?o.target:Number(o.value)):Number(o.value),step=climate?0.5:o.step||1;
 var s=svg(120,110);s.classList.add('dial');s.style.width='9em';
 function arc(a,b){function pt(f){var r=(135+270*f)*Math.PI/180;return (60+48*Math.cos(r)).toFixed(1)+' '+(60+48*Math.sin(r)).toFixed(1)}return 'M'+pt(a)+' A48 48 0 '+((b-a)*270>180?1:0)+' 1 '+pt(b)}
 var txt=document.createElementNS(NS,'text');txt.setAttribute('x','60');txt.setAttribute('y','68');txt.setAttribute('text-anchor','middle');txt.setAttribute('font-size','24');
 function render(v){
  while(s.firstChild)s.removeChild(s.firstChild);
  var f=Math.max(0,Math.min(1,(v-min)/(max-min)||0));path(s,arc(0,1),'#8886','10');if(f>0)path(s,arc(0,f),'#ff8a3d','10');
  txt.textContent=v+(climate?'°':'');s.appendChild(txt)
 }
 render(val);
 function at(e){
  var r=s.getBoundingClientRect(),a=Math.atan2((e.clientY-r.top)/r.height*110-60,(e.clientX-r.left)/r.width*120-60)*180/Math.PI;
  var f=((a-135+720)%360)/270;if(f>1)f=f>1.167?0:1;
  return Math.round((min+f*(max-min))/step)*step
 }
 s.onclick=function(e){e.stopPropagation()};
 s.onpointerdown=function(e){
  e.stopPropagation();e.preventDefault();busy=true;s.setPointerCapture(e.pointerId);var v=at(e);render(v);
  s.onpointermove=function(ev){v=at(ev);render(v)};
  s.onpointerup=function(){s.onpointermove=s.onpointerup=null;busy=false;send(climate?{path:o.path,target:v}:{path:o.path,value:v})};
  s.onpointercancel=function(){s.onpointermove=s.onpointerup=null;busy=false;render(val)}
 };
 return s
}
function dialable(o){return !!o&&!!o.control&&(o.type==='climate'||o.type==='number')}
// zużycie z licznika: koniec dnia minus koniec poprzedniego
function used(days){
 return days.map(function(d,n){var prev=n?days[n-1].last:d.first;return {date:d.date,v:Math.max(0,d.last-prev)}})
}
function day(offset){var d=new Date(Date.now()-offset*86400000);return d.getFullYear()+'-'+('0'+(d.getMonth()+1)).slice(-2)+'-'+('0'+d.getDate()).slice(-2)}
function energy(o){
 var days=(stats[o.path]||{}).days;if(!days||!days.length)return el('small','','liczę od teraz…');
 var u=used(days),unit=' '+(o.unit||''),box=el('div','rows');
 function line(name,from,to){var set=u.filter(function(x){return x.date>=day(to)&&x.date<=day(from)});
  var r=el('div','row');r.appendChild(el('span','',name));r.appendChild(el('b','',set.length?Math.round(set.reduce(function(a,x){return a+x.v},0)*100)/100+unit:'–'));box.appendChild(r)}
 line('Dziś',0,0);line('Wczoraj',1,1);line('7 dni',0,6);return box
}
// wykres schodkowy dla stanów wł./wył., liniowy dla liczb
function chart(pts,color,step){
 var now=Date.now(),list=pts.concat([[now,pts[pts.length-1][1]]]),t0=list[0][0],lo=Infinity,hi=-Infinity;
 list.forEach(function(p){lo=Math.min(lo,p[1]);hi=Math.max(hi,p[1])});
 var min=lo,max=hi;if(hi===lo){hi+=1;lo-=1}
 var d='',s=svg(160,56),py;
 list.forEach(function(p,i){var x=(3+154*(p[0]-t0)/Math.max(1,now-t0)).toFixed(1),y=(52-48*(p[1]-lo)/(hi-lo)).toFixed(1);d+=(i?(step?' L'+x+' '+py+' L':' L'):'M')+x+' '+y;py=y});
 path(s,d,color||'#ffc440','2');
 var box=el('div');box.appendChild(s);
 box.appendChild(el('small','',Math.round(min*10)/10+' – '+Math.round(max*10)/10+', od '+new Date(t0).toLocaleTimeString('pl-PL',{hour:'2-digit',minute:'2-digit'})));
 return box
}
function graph(it,o){
 var pts=(hist[it.path]||{}).points||[];
 return pts.length?chart(pts,it.color,switchy(o)||binary(o)):el('small','','brak historii')
}
function rgb(hex){return[1,3,5].map(function(i){return parseInt(hex.substr(i,2),16)})}
function style(p,it,on){
 var t=typeof it.alpha==='number'?it.alpha:15,a=1-t/100,light=document.body.classList.contains('light');
 var glass=document.body.classList.contains('glass');
 if(glass&&!on&&typeof it.alpha!=='number')a=.09;
 var c=rgb(on?(it.color||'#ffc440'):(light?'#ffffff':glass?'#ffffff':'#14262d'));
 p.style.background='rgba('+c+','+a+')';
 if(on){p.style.color=(c[0]*.299+c[1]*.587+c[2]*.114)>140?'#231a00':'#fff';p.style.borderColor=it.color||'#ffe0a0'}
 else if(it.color)p.style.borderColor=it.color;
 if(t>=50){p.classList.add('clear');p.style.color=''}
}
// dotknięcie = tap, przytrzymanie = long; obiekty wrażliwe (hold) wykonują tap dopiero po przytrzymaniu
function press(e,hold,tap,long){
 var timer,fired=false;
 function end(){if(timer){clearTimeout(timer);timer=0;busy=false;e.classList.remove('holding')}}
 e.onpointerdown=function(ev){
  ev.stopPropagation();fired=false;if(!hold&&!long)return;
  busy=true;if(hold)e.classList.add('holding');
  timer=setTimeout(function(){fired=true;end();(hold?tap:long)()},hold?800:600)
 };
 e.onpointerup=e.onpointerleave=e.onpointercancel=end;
 e.onclick=function(ev){ev.stopPropagation();if(fired){fired=false;return}if(hold){msg('Przytrzymaj, aby wykonać');return}if(tap)tap()};
 e.tabIndex=0;e.setAttribute('role','button');
 e.onkeydown=function(ev){if(ev.target===e&&ev.key==='Enter'){ev.preventDefault();if(hold)msg('Przytrzymaj palcem lub myszą');else if(tap)tap()}}
}
function smallButtons(list,hold){
 var box=el('div','btns');
 list.forEach(function(c){var b=el('button','',c[0]);b.setAttribute('aria-label',c[1]);b.dataset.cmd=c[3];press(b,hold&&c[3]!=='stop',c[2]);box.appendChild(b)});
 return box
}
function slider(value,min,max,step,done){
 var r=el('input');r.type='range';r.min=min;r.max=max;r.step=step||1;r.value=value;
 r.onpointerdown=function(e){e.stopPropagation();busy=true};
 r.onpointerup=r.onpointercancel=function(){busy=false};
 r.onclick=function(e){e.stopPropagation()};
 r.onchange=function(){busy=false;done(Number(r.value))};
 return r
}
function toggle(o){send({path:o.path,on:!(Number(o.value)>0)})}
function run(o){send({path:o.path,run:true})}
function controls(o,hold){
 var out=[];
 if(!o.control)return out;
 if(o.type==='cover'){
  var cmd=function(c){return function(){send({path:o.path,cmd:c})}},list=[['▲','W górę',cmd('up'),'up']];
  if(o.stop)list.push(['■','Stop',cmd('stop'),'stop']);list.push(['▼','W dół',cmd('down'),'down']);
  out.push(smallButtons(list,hold))
 }
 if(o.type==='climate'){
  var set=function(d){return function(){var v=(o.target!==undefined&&o.target!==null?o.target:Number(o.value))+d;v=Math.max(o.min,Math.min(o.max,Math.round(v*2)/2));send({path:o.path,target:v})}};
  var box=smallButtons([['−','Chłodniej',set(-.5),'minus'],['+','Cieplej',set(.5),'plus']],hold);
  box.insertBefore(el('b','',typeof o.target==='number'?o.target.toFixed(1)+'°':'–'),box.lastChild);out.push(box)
 }
 return out
}
function dimLevel(o){return isOn(o)?o.level:0}
// suwak dla tego, co da się ustawiać płynnie: jasność, liczba, położenie rolety
function sliderFor(o){
 if(o.level!==undefined)return slider(dimLevel(o),0,100,1,function(v){send({path:o.path,level:v})});
 if(o.type==='number')return slider(o.value,o.min,o.max,o.step,function(v){send({path:o.path,value:v})});
 if(o.setpos)return slider(o.value,0,100,1,function(v){send({path:o.path,position:v})});
 return null
}
function adjustable(o){return !!o&&!!o.control&&(o.level!==undefined||o.type==='number'||!!o.setpos)}
function steps(o,hold){
 function by(d){return function(){
  if(o.level!==undefined)send({path:o.path,level:Math.max(0,Math.min(100,dimLevel(o)+d*10))});
  else if(o.type==='number')send({path:o.path,value:Math.max(o.min,Math.min(o.max,Number(o.value)+d*o.step))});
  else send({path:o.path,position:Math.max(0,Math.min(100,Number(o.value||0)+d*10))})
 }}
 return smallButtons([['−','Mniej',by(-1),'less'],['+','Więcej',by(1),'more']],hold)
}
var SWATCHES=['#ffffff','#ffb45e','#ff3b30','#34c759','#0a84ff','#af52de'];
function swatches(o){
 var box=el('div','swatches');
 SWATCHES.forEach(function(c){var b=el('button');b.style.background=c;b.setAttribute('aria-label','Kolor '+c);b.dataset.color=c;press(b,!!o.hold,function(){send({path:o.path,color:c})});box.appendChild(b)});
 return box
}
function lightsIn(list){return list.filter(function(o){return o&&isLight(o)&&o.control&&!o.hold&&!guard[o.path]})}
function lightsHere(){return lightsIn(items.map(function(i){return objs[i.path]})).filter(isOn)}
var offSel={};
// karta „Zgaś wybrane”: zaznaczasz pokoje i/lub poszczególne światła, jeden przycisk gasi zaznaczone
function offselCard(it,p,hold){
 var pool=it.paths&&it.paths.length?it.paths.map(function(q){return objs[q]}):all(),lights=lightsIn(pool);
 var groups={},order=[];
 lights.forEach(function(o){var a=o.area||'';if(!groups[a]){groups[a]=[];order.push(a)}groups[a].push(o)});
 order.sort(function(a,b){return !a-!b||a.localeCompare(b,'pl')});
 p.appendChild(el('span','name',it.label||'Zgaś wybrane'));
 var bar=el('div','offbar'),btn=el('button','primary','Zgaś wybrane (0)'),
  on=el('button','','Zaznacz włączone'),none=el('button','','Wyczyść');
 var boxes=[],rooms=[];
 function chosen(){return lights.filter(function(o){return offSel[o.path]})}
 function upd(){
  var n=chosen().length;btn.textContent='Zgaś wybrane ('+n+')';btn.disabled=!n;
  boxes.forEach(function(b){b.c.checked=!!offSel[b.path]});
  rooms.forEach(function(r){r.c.checked=r.list.every(function(o){return offSel[o.path]})})
 }
 press(btn,hold,function(){var l=chosen();if(!l.length)return;l.forEach(function(o){send({path:o.path,on:false});delete offSel[o.path]});msg('Gaszę: '+l.length);upd()});
 on.onclick=function(e){e.stopPropagation();lights.forEach(function(o){if(isOn(o))offSel[o.path]=true});upd()};
 none.onclick=function(e){e.stopPropagation();lights.forEach(function(o){delete offSel[o.path]});upd()};
 bar.appendChild(btn);bar.appendChild(on);bar.appendChild(none);p.appendChild(bar);
 var box=el('div','offlist');
 if(!lights.length)box.appendChild(el('small','','Brak świateł do wyboru'));
 order.forEach(function(a){
  var list=groups[a],rl=el('label','offroom'),rc=el('input');rc.type='checkbox';
  rc.onchange=function(){list.forEach(function(o){if(rc.checked)offSel[o.path]=true;else delete offSel[o.path]});upd()};
  rl.appendChild(rc);rl.appendChild(el('span','',(a||'Pozostałe')+' ('+list.filter(isOn).length+'/'+list.length+' wł.)'));box.appendChild(rl);rooms.push({c:rc,list:list});
  list.forEach(function(o){
   var l=el('label'),c=el('input');c.type='checkbox';c.onchange=function(){if(c.checked)offSel[o.path]=true;else delete offSel[o.path];upd()};
   l.appendChild(c);l.appendChild(el('span','',nice(o)+(isOn(o)?' 💡':'')));box.appendChild(l);boxes.push({c:c,path:o.path})
  })
 });
 p.appendChild(box);upd()
}
function areaObjects(a){return all().filter(function(o){return o.area===a})}
// dashboard z panelu vCLU: ten sam adres, inny port
function dashUrl(it){return location.protocol+'//'+location.hostname+':'+(it.port||8080)+'/d/'+encodeURIComponent(it.dash)}
function row(o,box){
 var r=el('div','row'+(isOn(o)?' on':''));
 r.appendChild(el('span','',(ICONS[o.type]||'●')+' '+nice(o)));r.appendChild(el('b','',label(o)));
 if(!editing){
  var tap=o.control&&switchy(o)?function(){toggle(o)}:o.control&&runnable(o)?function(){run(o)}:function(){openDetails(o.path)};
  press(r,o.control&&o.hold&&(switchy(o)||runnable(o)),tap,function(){openDetails(o.path)})
 }
 box.appendChild(r)
}
var WEATHER=[['lightning','⛈'],['snow','❄'],['sleet','🌨'],['drizzle','🌦'],['rain','🌧'],['fog','🌫'],['haze','🌫'],['cloud-sun','⛅'],['cloud-moon','☁'],['cloud','☁'],['sun','☀'],['moon','🌙']];
function sky(name){for(var i=0;i<WEATHER.length;i++)if(String(name).indexOf(WEATHER[i][0])>=0)return WEATHER[i][1];return '☁'}
function problem(data,missing){
 if(!data)return el('small','','wczytywanie…');
 if(data.missing)return el('small','',missing);
 if(data.error)return el('small','',data.error);
 return null
}

function listPl(parts){return parts.length<2?parts.join(''):parts.slice(0,-1).join(', ')+' i '+parts[parts.length-1]}
function sideCard(p,it){sideFill(p,null)}
function sideFill(p,show){
 function on(k){return !show||show.indexOf(k)>=0}
 var h=new Date().getHours(),hi=h<5?['Dobranoc','🌙']:h<10?['Dzień dobry','☀️']:h<18?['Miłego dnia','🌤']:['Dobry wieczór','🌆'];
 if(on('clock')){p.appendChild(el('span','clock-t'));p.appendChild(el('small','clock-d'))}
 if(on('greet'))p.appendChild(el('div','greet',hi[1]+' '+hi[0]));
 var list=all(),lights=lightsIn(list).filter(isOn),parts=[];
 if(lights.length)parts.push(lights.length+(lights.length===1?' światło':lights.length<5?' światła':' świateł'));
 var fans=list.filter(function(o){return (o.type==='fan'||o.type==='switch')&&isOn(o)&&o.control});
 if(fans.length)parts.push(fans.length+(fans.length===1?' urządzenie':' urządzeń'));
 var op=list.filter(function(o){return o.type==='cover'&&o.value>0});if(op.length)parts.push('rolet otwartych: '+op.length);
 var lk=list.filter(function(o){return o.type==='lock'&&Number(o.value)<=0});if(lk.length)parts.push('niezamknięte: '+lk.length);
 if(on('sum'))p.appendChild(el('div','sum',parts.length?listPl(parts)+' '+(lights.length+fans.length===1?'jest włączone':'jest włączonych'):'Wszystko wyłączone'));
 var w=extra.weather,hh=w&&arr(w.hours)[0];
 if(on('weather')&&hh&&typeof hh.temp==='number')p.appendChild(el('div','dim',sky(hh.icon)+' '+Math.round(hh.temp)+' °C'));
 var c=extra.calendar,ev=c&&arr(c.events)[0];
 if(on('cal')&&ev)p.appendChild(el('div','dim','📅 '+ev.title+' · '+new Date(ev.at*1000).toLocaleString('pl-PL',ev.allDay?{weekday:'short',day:'numeric',month:'numeric'}:{weekday:'short',hour:'2-digit',minute:'2-digit'})))
}
function buildCard(it,p,hold){
 var k=it.kind,rows,bad,data;
 if(k==='clock'){p.appendChild(el('span','clock-t'));p.appendChild(el('small','clock-d'));if(it.label)p.appendChild(el('span','name',it.label))}
 else if(k==='side'){sideCard(p,it)}
 else if(k==='text'){p.appendChild(el('span','note',noteText(it)))}
 else if(k==='heading'){p.appendChild(el('span','name',it.label||'Nagłówek'))}
 else if(k==='link'){var to=views.filter(function(v){return v.id===it.view})[0];p.appendChild(el('span','name',it.label||(to?to.name:'Wybierz widok')));
  if(!editing)press(p,hold,function(){var n=views.indexOf(to);if(n>=0)show(n)})}
 else if(k==='alloff'){p.appendChild(el('span','name',it.label||'Zgaś światła'));var on=lightsHere().length;p.appendChild(el('i','',on?on+' wł.':'wszystko zgaszone'));
  if(!editing)press(p,hold,function(){lightsHere().forEach(function(l){send({path:l.path,on:false})})})}
 else if(k==='offsel'){offselCard(it,p,hold)}
 else if(k==='scene'){var sc=sceneById(it.scene);p.appendChild(el('span','name',it.label||(sc?sc.name:'Wybierz scenę (⚙)')));
  if(sc)p.appendChild(el('i','',sc.items.length+' urządz.'));if(sc&&!editing)press(p,hold,function(){runScene(sc)})}
 else if(k==='grafana'){
  if(it.label)p.appendChild(el('span','name',it.label));
  var gs=grafanaSrc(it);
  if(!gs)p.appendChild(el('span','name',it.url?'To nie jest link do panelu Grafany':'Wklej link panelu (⚙)'));
  else{var gf=el('iframe');gf.setAttribute('sandbox','allow-scripts allow-same-origin allow-forms');gf.referrerPolicy='no-referrer';gf.src=gs;p.appendChild(gf)}
 }
 else if(k==='influx'){
  p.appendChild(el('span','name',it.label||'Historia'));
  p.appendChild(el('b','',!influxSt?(histOn?'czeka na dane':'brak pluginu'):influxSt.lastError?'błąd':influxSt.sent+' pomiarów'));
  if(influxSt&&influxSt.lastError)p.appendChild(el('i','',String(influxSt.lastError).slice(0,60)));
  else if(influxSt&&influxSt.lastFlush)p.appendChild(el('i','','ostatnio '+new Date(influxSt.lastFlush*1000).toLocaleTimeString([],{hour:'2-digit',minute:'2-digit'})))
 }
 else if(k==='web'||k==='image'){
  if(it.label)p.appendChild(el('span','name',it.label));
  if(!it.url)p.appendChild(el('span','name','Podaj adres (⚙)'));
  else if(k==='web'){var f=el('iframe');f.setAttribute('sandbox','allow-scripts allow-same-origin allow-forms');f.referrerPolicy='no-referrer';f.src=it.url;p.appendChild(f)}
  else{var im=el('img');im.referrerPolicy='no-referrer';im.alt=it.label||'obraz';im.src=it.url;im.onload=function(){fit(p,it)};p.appendChild(im)}
 }
 else if(k==='vclu'){
  if(it.label)p.appendChild(el('span','name',it.label));
  if(!it.dash)p.appendChild(el('span','name','Wybierz dashboard (⚙)'));
  else{
   var fr=el('iframe');fr.setAttribute('sandbox','allow-scripts allow-same-origin allow-forms allow-modals allow-popups');fr.title=it.label||it.dash;fr.src=dashUrl(it);p.appendChild(fr);
   var open=el('a','open','Otwórz na całym ekranie');open.href=fr.src;open.target='_blank';open.rel='noopener';open.onclick=function(e){e.stopPropagation()};p.appendChild(open)
  }
 }
 else if(k==='frequent'){
  var u=usage();p.appendChild(el('span','name',it.label||'Najczęściej używane'));rows=el('div','rows');
  Object.keys(u).filter(function(q){return objs[q]}).sort(function(a,b){return u[b]-u[a]}).slice(0,6).forEach(function(q){row(objs[q],rows)});
  if(!rows.firstChild)rows.appendChild(el('small','','Pojawią się, gdy zaczniesz czegoś używać'));p.appendChild(rows)
 }
 else if(k==='log'){
  p.appendChild(el('span','name',it.label||'Dziennik'));rows=el('div','rows');
  arr(logs).slice(0,8).forEach(function(e){var o=objs[e.path];if(!o)return;var r=el('div','row');
   r.appendChild(el('span','',new Date(e.at).toLocaleTimeString('pl-PL',{hour:'2-digit',minute:'2-digit'})+' '+nice(o)+(e.actor?' ('+e.actor+')':'')));
   r.appendChild(el('b','',format(o,e.value)));rows.appendChild(r)});
  if(!rows.firstChild)rows.appendChild(el('small','',logs?'brak zmian':'wczytywanie…'));p.appendChild(rows)
 }
 else if(k==='multi'){
  p.appendChild(el('span','name',it.label||'Wykres'));
  var series=(it.paths||[]).filter(function(q){return objs[q]}).slice(0,4).map(function(q,n){return {o:objs[q],color:LINES[n],points:(hist[q]||{}).points||[]}});
  if(!series.length)p.appendChild(el('small','','Wybierz urządzenia (⚙)'));
  else{p.appendChild(lines(series));var key=el('div','legend');series.forEach(function(s){var x=el('span','','● '+nice(s.o)+' '+label(s.o));x.style.color=s.color;key.appendChild(x)});p.appendChild(key)}
 }
 else if(k==='list'){
  p.appendChild(el('span','name',it.label||'Lista'));rows=el('div','rows');
  (it.paths||[]).forEach(function(q){if(objs[q])row(objs[q],rows)});
  if(!rows.firstChild)rows.appendChild(el('small','','Wybierz urządzenia (⚙)'));p.appendChild(rows)
 }
 else if(k==='room'){
  var here=areaObjects(it.area),lights=lightsIn(here),lit=lights.filter(isOn).length;
  p.appendChild(el('span','name',it.label||it.area||'Wybierz pokój (⚙)'));
  var tapRoom=!!it.tile||it.shape==='zone';
  if(it.tile){
   var pb=el('div','picbg');if(it.pic){loadPic(it.pic);if(pics[it.pic])pb.style.backgroundImage='url('+pics[it.pic]+')'}
   p.insertBefore(pb,p.firstChild);p.classList.add('tile')
  }
  var info=[];
  here.forEach(function(o){if((o.type==='temperature'||o.type==='humidity')&&typeof o.value==='number'&&info.length<2)info.push(format(o,o.value))});
  if(info.length)p.appendChild(el('i','',info.join(' · ')));
  if(lights.length){
   p.appendChild(el('small','',lit?'światła: '+lit+' wł.':'światła zgaszone'));
   var all_=function(v){return function(){lights.forEach(function(l){if(isOn(l)!==v)send({path:l.path,on:v})})}};
   if(tapRoom){if(!editing)press(p,false,all_(!lit))}
   else p.appendChild(smallButtons([['Zapal','Zapal światła',all_(true),'allon'],['Zgaś','Zgaś światła',all_(false),'alloff']],hold))
  }
  if(lit){p.classList.add('lit');if(tapRoom)p.style.setProperty('--gl',rgb(it.color||'#ffc440').join(','));else style(p,it,true)}
 }
 else if(k==='weather'){
  data=extra.weather;p.appendChild(el('span','name',it.label||'Pogoda'));
  bad=problem(data,'Brak pluginu pogody');
  if(bad)p.appendChild(bad);
  else{
   var h=arr(data.hours)[0],days=el('div','days');
   if(h&&typeof h.temp==='number')p.appendChild(el('i','',Math.round(h.temp)+' °C'));
   arr(data.days).slice(0,5).forEach(function(d){var c=el('div');c.appendChild(el('span','',new Date(d.date+'T12:00').toLocaleDateString('pl-PL',{weekday:'short'})));c.appendChild(el('span','ico',sky(d.icon)));
    c.appendChild(el('small','',(typeof d.max==='number'?Math.round(d.max)+'°':'')+(typeof d.min==='number'?' / '+Math.round(d.min)+'°':'')));days.appendChild(c)});
   p.appendChild(days)
  }
 }
 else if(k==='calendar'){
  data=extra.calendar;p.appendChild(el('span','name',it.label||'Kalendarz'));
  bad=problem(data,'Brak kalendarza w vCLU');
  if(bad)p.appendChild(bad);
  else{rows=el('div','rows');arr(data.events).slice(0,6).forEach(function(e){var r=el('div','row');r.appendChild(el('span','',e.title));
    r.appendChild(el('b','',new Date(e.at*1000).toLocaleString('pl-PL',e.allDay?{weekday:'short',day:'numeric',month:'numeric'}:{weekday:'short',hour:'2-digit',minute:'2-digit'})));rows.appendChild(r)});
   if(!rows.firstChild)rows.appendChild(el('small','','Nic w ciągu 14 dni'));p.appendChild(rows)}
 }
 else if(k==='shopping'){
  var name=it.list||'';data=(extra.shopping||{})['l:'+name];
  p.appendChild(el('span','name',it.label||'🛒 '+((data&&data.name)||name||'Zakupy')));
  bad=problem(data,'Brak pluginu Lista zakupów');
  if(bad)p.appendChild(bad);
  else{
   rows=el('div','rows');
   var shop=function(body){body.list=data.name;api('shop',JSON.stringify(body)).then(loadExtra).catch(function(e){msg(e.message)})};
   arr(data.items).forEach(function(x){var r=el('div','row');r.appendChild(el('span','','☐ '+x.label+(x.qty?' ×'+x.qty:'')));if(!editing)press(r,false,function(){shop({done:x.id});msg('Kupione: '+x.label)});rows.appendChild(r)});
   if(!rows.firstChild)rows.appendChild(el('small','','Lista jest pusta'));
   p.appendChild(rows);
   var line=el('form','addline'),input=el('input'),ok=el('button','','+');input.placeholder='Dopisz…';input.maxLength=100;ok.setAttribute('aria-label','Dopisz');
   line.appendChild(input);line.appendChild(ok);
   line.onsubmit=function(e){e.preventDefault();var v=input.value.trim();if(!v)return;input.value='';input.blur();shop({add:v})};
   p.appendChild(line)
  }
 }
}

function build(it){
 var o=it.path?objs[it.path]:null,k=it.kind||'',type=o?o.type:k,missing=!!it.path&&!o;
 var p=el('div','pin'+(missing?' off-line':'')+(k?' '+k:''));
 p.style.setProperty('--s',it.scale||1);
 var auto=isGrid()||it.shape==='icon'||it.shape==='badge'||it.shape==='glow';
 var icon=it.icon==='-'?'':it.icon||(auto&&k!=='heading'&&ICONS[type]!==undefined&&['list','shopping','calendar','weather','vclu'].indexOf(k)<0?ICONS[type]:'');
 if(icon)p.appendChild(el('span','ico',icon));
 var name=it.label||(o?nice(o):it.path||'');
 var hold=!!it.hold||!!(o&&o.hold),own=false;
 if(!it.path){buildCard(it,p,hold);own=k==='room'&&p.style.background!==''}
 else{
  p.appendChild(el('span','name',name));
  if(!(o&&runnable(o)))p.appendChild(el('i','',label(o)));
  if(o&&k==='gauge')p.appendChild(gauge(it,o));
  if(dialable(o)&&k==='dial')p.appendChild(dial(o));
  if(o&&k==='energy')p.appendChild(energy(o));
  if(o&&timers[o.path])p.appendChild(el('small','','⏲ za '+left(o.path)+' min'));
  if(o&&it.gf&&gfOk(o))p.appendChild(gfFrame(o.path,it.range));
  else if(o&&k==='graph')p.appendChild(graph(it,o));
  if(adjustable(o)&&(k==='slider'||(!k&&views[cur].controls)))p.appendChild(sliderFor(o));
  if(adjustable(o)&&k==='steps')p.appendChild(steps(o,hold));
  if(o&&k==='colors'&&o.control&&o.rgb)p.appendChild(swatches(o));
  if(o)controls(o,hold).forEach(function(c){p.appendChild(c)});
  if(!editing&&o){
   var more=function(){openDetails(o.path)};
   if(o.control&&switchy(o))press(p,hold,function(){toggle(o)},more);
   else if(o.control&&runnable(o))press(p,hold,function(){run(o)},more);
   else press(p,false,more)
  }
 }
 if(!own){
  if((k==='text'||k==='heading')&&!it.color&&typeof it.alpha!=='number'){p.style.background='none';p.style.borderColor='transparent';if(k==='heading')p.style.color='var(--fg)';else p.style.color='var(--fg)'}
  else style(p,it,isOn(o))
 }
 if(k==='room'&&(it.tile||it.shape==='zone')){p.style.background='';p.style.color='';p.style.borderColor=''}
 if(o&&k!=='room'&&isOn(o)&&o.control)p.classList.add('lit');
 var w=warnClass(it,o);if(w)p.classList.add(w);
 if(it.shape==='glow'){p.style.setProperty('--glow',o&&o.rgb||it.color||'#ffc440');if(isOn(o))p.classList.add('on')}
 if(isGrid()&&it.wide>1)p.style.gridColumn=it.wide>2?'1/-1':'span 2';
 if(!visible(it))p.classList.add('hidden-now');
 if(it.shape)p.classList.add(it.shape);
 if(it.shape==='zone'&&!isGrid()){p.style.width=(it.w||16)+'%';p.style.height=(it.h||12)+'%'}
 if(name)p.title=name;
 p.oncontextmenu=function(e){e.preventDefault()};
 tools(p,it);
 if(it.shape==='zone'&&!isGrid()&&editing)resizer(p,it);
 return p
}
function tool(p,cls,txt,aria,action){
 var t=el('span','tool '+cls,txt);t.setAttribute('aria-label',aria);
 t.onpointerdown=function(e){e.stopPropagation()};t.onclick=function(e){e.stopPropagation();if(action)action()};p.appendChild(t);return t
}
function tools(p,it){
 tool(p,'rm','×','Usuń',function(){closeSheets();items.splice(items.indexOf(it),1);save();draw();msg('Usunięto. „Cofnij” przywraca')});
 tool(p,'cfg','⚙','Ustawienia',function(){openPanel(it)});
 function move(d){var i=items.indexOf(it),j=i+d;while(j>=0&&j<items.length&&inSide(items[j])!==inSide(it))j+=d;if(j<0||j>=items.length)return;items.splice(i,1);items.splice(j,0,it);save();draw()}
 if(isGrid()&&views[cur].side)tool(p,'sd',it.side?'⇤':'⇥',it.side?'Do siatki':'Do panelu bocznego',function(){if(it.side)delete it.side;else it.side=true;save();draw()});
 if(isGrid()){tool(p,'mv l','◀','Wcześniej',function(){move(-1)});tool(p,'mv r','▶','Później',function(){move(1)});sortable(p,it,tool(p,'mv m','✥','Przeciągnij'))}
 else if(editing)drag(p,it)
}
// strefa pokoju na planie: fioletowy róg zmienia szerokość i wysokość (środek zostaje)
function resizer(p,it){
 var t=tool(p,'rs','⤡','Zmień rozmiar');
 t.onpointerdown=function(e){
  e.stopPropagation();e.preventDefault();busy=true;t.setPointerCapture(e.pointerId);
  t.onpointermove=function(ev){
   var r=$('stage').getBoundingClientRect(),b=p.getBoundingClientRect(),cx=b.left+b.width/2,cy=b.top+b.height/2;
   it.w=Math.round(Math.max(4,Math.min(100,Math.abs(ev.clientX-cx)*2/r.width*100))*10)/10;
   it.h=Math.round(Math.max(4,Math.min(100,Math.abs(ev.clientY-cy)*2/r.height*100))*10)/10;
   p.style.width=it.w+'%';p.style.height=it.h+'%'
  };
  t.onpointerup=t.onpointercancel=function(){t.onpointermove=null;busy=false;save();draw()}
 }
}
// przesuwa pozostałe karty wokół przeciąganej (sama zostaje w drzewie, więc dotyk się nie urywa)
function reorder(it){
 var s=$('stage'),me=nodes.get(it).el,at=items.indexOf(it),last=me;
 items.forEach(function(o,n){var e=nodes.get(o).el;if(n<at)s.insertBefore(e,me);else if(n>at){s.insertBefore(e,last.nextSibling);last=e}})
}
function sortable(p,it,handle){
 handle.onpointerdown=function(e){
  e.stopPropagation();e.preventDefault();busy=true;p.classList.add('dragging');var over=null;
  function move(ev){
   ev.preventDefault();
   if(ev.clientY<70)window.scrollBy(0,-14);else if(ev.clientY>window.innerHeight-70)window.scrollBy(0,14);
   var t=document.elementFromPoint(ev.clientX,ev.clientY);t=t&&t.closest('.pin');
   if(!t||t===p){over=null;return}
   if(t===over)return;over=t;
   var j=-1;nodes.forEach(function(n,other){if(n.el===t)j=items.indexOf(other)});if(j<0)return;
   items.splice(items.indexOf(it),1);items.splice(j,0,it);reorder(it)
  }
  function end(){
   window.removeEventListener('pointermove',move);window.removeEventListener('pointerup',end);window.removeEventListener('pointercancel',end);
   busy=false;p.classList.remove('dragging');save();draw()
  }
  window.addEventListener('pointermove',move);window.addEventListener('pointerup',end);window.addEventListener('pointercancel',end)
 }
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
// od czego zależy wygląd karty: przebudowuje się tylko po zmianie (ramki i obrazy nie przeładowują się)
function signature(it){
 var k=it.kind,dep=[it,views[cur].side,it.path?objs[it.path]:0,it.vpath?objs[it.vpath]:0,editing,isGrid(),theme,views[cur].controls,guard,visible(it),timers[it.path]?left(it.path):0,it.gf?grafanaBase+histOn:0];
 if(k==='text')dep.push(noteText(it));
 if(k==='frequent')dep.push(usage(),Object.keys(usage()).map(function(q){return objs[q]}));
 if(k==='log')dep.push(logs);
 if(k==='multi')dep.push((it.paths||[]).map(function(q){return [objs[q],(hist[q]||{}).at]}));
 if(k==='energy')dep.push((stats[it.path]||{}).at);
 if(k==='graph'&&!it.gf)dep.push((hist[it.path]||{}).at);
 if(k==='alloff')dep.push(lightsHere().length);
 if(k==='side')dep.push(all().map(function(o){return o.path+isOn(o)}).join(),extra.weather,new Date().getHours());
 if(k==='offsel')dep.push(lightsIn(all()).map(function(o){return o.path+isOn(o)}).join());
 if(k==='scene')dep.push(sceneById(it.scene));
 if(k==='influx')dep.push(influxSt);
 if(k==='link')dep.push(views.map(function(v){return v.id+v.name}));
 if(k==='list')dep.push((it.paths||[]).map(function(q){return objs[q]}));
 if(k==='room')dep.push(areaObjects(it.area),it.pic?!!pics[it.pic]:0);
 if(k==='weather'||k==='calendar')dep.push(extra[k]);
 if(k==='shopping')dep.push((extra.shopping||{})['l:'+(it.list||'')]);
 return JSON.stringify(dep,function(key,v){return key==='changed'?undefined:v})
}
var BADGE_NAMES=[['lights','światła'],['temp','średnia temperatura'],['covers','otwarte rolety'],['motion','ruch']];
function badges(){
 var box=$('badges'),v=views[cur];box.innerHTML='';if(!v||!v.badges||editing)return;
 var list=all(),lights=lightsIn(list),lit=lights.filter(isOn);
 var want=v.badgeSet?arr(v.badgeSet):BADGE_NAMES.map(function(x){return x[0]});
 function add(text,on,action){var b=el('button',on?'on':'',text);if(action)b.onclick=action;box.appendChild(b)}
 function has_(k){return want.indexOf(k)>=0}
 if(has_('lights')&&lights.length)add('💡 '+(lit.length?lit.length+' wł.':'zgaszone'),lit.length,function(){if(lit.length&&confirm('Zgasić wszystkie światła ('+lit.length+')?'))lit.forEach(function(l){send({path:l.path,on:false})})});
 var temps=list.filter(function(o){return o.type==='temperature'&&typeof o.value==='number'});
 if(has_('temp')&&temps.length)add('🌡 '+(temps.reduce(function(a,o){return a+o.value},0)/temps.length).toFixed(1)+' °C');
 var open=list.filter(function(o){return o.type==='cover'&&o.value>0});if(has_('covers')&&open.length)add('▤ otwarte: '+open.length);
 var motion=list.filter(function(o){return (o.type==='motion'||o.type==='occupancy')&&Number(o.value)>0});if(has_('motion')&&motion.length)add('🚶 ruch: '+motion.length,true);
 arr(v.badgePaths).forEach(function(q){var o=objs[q];if(o)add((ICONS[o.type]||'')+' '+nice(o)+': '+label(o),isOn(o),function(){openDetails(q)})});
}
function beep(){
 try{
  audio=audio||new (window.AudioContext||window.webkitAudioContext)();audio.resume();
  [0,.3,.6].forEach(function(at){var o=audio.createOscillator(),g=audio.createGain();o.frequency.value=880;g.gain.value=.2;o.connect(g);g.connect(audio.destination);o.start(audio.currentTime+at);o.stop(audio.currentTime+at+.18)})
 }catch(e){}
 if(navigator.vibrate)navigator.vibrate([200,100,200])
}
function rotate(idle){
 var every=Number(pref('rotate',0))*1000;
 if(!every||idle<30||alerting||$('saver').style.display==='block'||Date.now()-rotatedAt<every)return;
 rotatedAt=Date.now();
 for(var i=1;i<views.length;i++){var n=(cur+i)%views.length;if(shown(views[n])){show(n);return}}
}
// alarmy ze wszystkich widoków; nowy alarm budzi z wygaszacza
function alerts(){
 var box=$('alerts'),found_=[];
 views.forEach(function(v,n){v.items.forEach(function(it){var o=it.alert&&objs[it.path];
  if(o&&matches(it.alert,o,it.aval))found_.push({n:n,text:'⚠ '+(it.label||nice(o))+': '+label(o),key:it.path})})});
 var key=found_.map(function(a){return a.key}).join('|');
 if(found_.some(function(a){return alerting.split('|').indexOf(a.key)<0})){stopSaver();touched=Date.now();if(pref('beep','')==='1')beep()}
 alerting=key;box.innerHTML='';
 found_.forEach(function(a){var b=el('button','',a.text);b.onclick=function(){if(!editing)show(a.n)};box.appendChild(b)})
}
function night(){
 var dim=pref('dim',''),n=$('night');
 n.hidden=!dim||!inTime(pref('nfrom','22:00'),pref('nto','06:00'))||Date.now()-touched<20000;n.style.opacity=dim||0
}
function inSide(it){var v=views[cur];return !!(v&&v.side&&isGrid()&&it.side)}
// panel boczny: informacje u góry, pod nimi karty oznaczone jako „w panelu”
function sidePlace(keep){
 var v=views[cur],sb=$('sidebox'),on=!!(v&&v.side&&isGrid());
 sb.hidden=!on;document.body.classList.toggle('hasside',on);
 if(!on)return;
 sb.style.top=Math.round($('stage').getBoundingClientRect().top+window.pageYOffset+6)+'px';
 var info=$('sideinfo');if(!info){info=el('div','pin side');info.id='sideinfo';sb.insertBefore(info,sb.firstChild)}
 info.innerHTML='';sideFill(info,v.sideShow||null);
 var prev=info;
 items.forEach(function(it){if(!inSide(it))return;var p=keep.get(it).el;if(p.parentNode!==sb||p.previousSibling!==prev)sb.insertBefore(p,prev.nextSibling);prev=p})
}
function draw(){
 if(busy||!views[cur])return;
 var s=$('stage'),keep=new Map(),prev=null;
 // najpierw usunięcia i podmiany w miejscu, żeby nie przenosić niezmienionych kart
 nodes.forEach(function(n,it){if(items.indexOf(it)<0)n.el.remove()});
 items.forEach(function(it){
  var old=nodes.get(it),sig=signature(it);
  // nie podmieniaj karty, w której ktoś właśnie pisze
  var typing=old&&old.el.contains(document.activeElement)&&document.activeElement.tagName==='INPUT'&&document.activeElement.type==='text';
  var p=old&&(old.sig===sig||typing)?old.el:build(it);
  if(old&&old.el!==p&&old.el.parentNode===s)s.replaceChild(p,old.el);
  keep.set(it,{el:p,sig:typing?old.sig:sig})
 });
 items.filter(function(it){return !inSide(it)}).forEach(function(it){
  var p=keep.get(it).el,after=prev?prev.nextSibling:$('welcome').nextSibling;
  if(p!==after)s.insertBefore(p,after);
  prev=p
 });
 sidePlace(keep);
 nodes=keep;
 $('welcome').hidden=items.length>0;
 items.forEach(function(it){fit(nodes.get(it).el,it)});
 badges();tick()
}
function clearCards(){nodes=new Map();$('stage').querySelectorAll('.pin').forEach(function(p){p.remove()});$('sidebox').querySelectorAll('.pin').forEach(function(p){p.remove()})}
function redraw(){clearCards();draw()}
function rescale(){
 var s=$('stage'),size=Number(pref('size',1))||1;s.style.setProperty('--size',size);
 s.style.setProperty('--k',isGrid()?size:Math.max(.72,Math.min(1.15,s.clientWidth/900))*size);draw()
}
function saverWeather(){
 if(!pref('saverwhat',''))return;
 api('extra',JSON.stringify({weather:true})).then(function(r){
  var w=r.weather||{},h=arr(w.hours)[0],d=arr(w.days)[0],out=[];
  if(d)out.push(sky(d.icon));if(h&&typeof h.temp==='number')out.push(Math.round(h.temp)+' °C');
  $('saverbox').lastChild.textContent=out.join(' ')
 }).catch(function(){})
}
function saverPhoto(){
 var img=$('saver-img');if(!saverShots.length){img.hidden=true;return}
 img.src=saverShots[saverAt++%saverShots.length];img.hidden=false
}
function startSaver(){
 if($('saver').style.display==='block')return;
 var what=pref('saverwhat',''),box=$('saver'),count=0;
 box.style.display='block';box.classList.toggle('photos',what==='photos');
 $('saver-img').hidden=true;$('saverbox').lastChild.textContent='';saverShots=[];saverAt=0;tick();saverWeather();
 if(what==='photos')Promise.all([1,2,3,4,5,6,7,8,9,10].map(function(n){return api('saver/'+n).then(function(r){return r.photo||''}).catch(function(){return ''})}))
  .then(function(list){saverShots=list.filter(Boolean);saverPhoto()});
 saverTimer=setInterval(function(){count++;if(what==='photos')saverPhoto();if(count%40===0)saverWeather()},15000)
}
function stopSaver(){$('saver').style.display='none';clearInterval(saverTimer)}
function tick(){
 var d=new Date(),t=d.toLocaleTimeString('pl-PL',{hour:'2-digit',minute:'2-digit'}),day=d.toLocaleDateString('pl-PL',{weekday:'long',day:'numeric',month:'long'});
 document.querySelectorAll('.clock-t').forEach(function(e){e.textContent=t});
 document.querySelectorAll('.clock-d').forEach(function(e){e.textContent=day});
 var b=$('saverbox');b.children[0].textContent=t;b.children[1].textContent=day;b.style.top=(10+(d.getMinutes()%6)*12)+'%'
}

var sheetAt=0;
function sheet(id){sheetAt=Date.now();['planpanel','scenepanel','search','addpanel','panel','viewpanel','screenpanel','details'].forEach(function(s){$(s).style.display=s===id?'block':'none'})}
function closeMenu(){document.body.classList.remove('menu');$('mauto').open=false;$('burger').setAttribute('aria-expanded','false')}
function closeSheets(){picked=null;detail=null;sheet('')}
document.querySelectorAll('.close').forEach(function(b){b.onclick=closeSheets});
// kliknięcie poza panelem zamyka go; zmiany zapisują się na bieżąco, a pole w trakcie edycji dostaje blur
document.addEventListener('click',function(ev){
var _t=ev.target;
 if(document.body.classList.contains('menu')&&_t&&_t.closest&&!_t.closest('#dmenu,#burger')){ev.stopPropagation();ev.preventDefault();closeMenu();return}
 var open=['planpanel','scenepanel','search','panel','viewpanel','screenpanel','details'].some(function(s){return $(s).style.display==='block'});
 if(!open||Date.now()-sheetAt<500)return;
 var t=ev.target;if(!t||!t.closest||t.closest('.sheet,#addpanel,#pinbox,#msg,#saver,[data-keepsheet]'))return;
 ev.stopPropagation();ev.preventDefault();
 var a=document.activeElement;if(a&&a.blur&&a!==document.body)a.blur();
 closeSheets()
},true);

// ---- szczegóły urządzenia (przytrzymanie karty, dotknięcie czujnika) ----
function openDetails(q){
 if(editing||!objs[q])return;
 sheet('details');detail=q;drawDetails(true);$('d-sum').textContent='';$('d-days').innerHTML='';drawHistory();loadStats(q,drawDays);
 api('history',JSON.stringify({path:q})).then(function(r){hist[q]={at:Date.now(),points:Array.isArray(r.points)?r.points:[]};drawHistory()}).catch(function(){})
}
var detailSig='';
function drawDetails(force){
 var o=detail&&objs[detail];if(!o||busy)return;
 drawAfter(o);
 var sig=JSON.stringify(o);if(!force&&sig===detailSig){$('d-when').textContent=ago(o.changed);return}
 detailSig=sig;
 $('d-name').textContent=(ICONS[o.type]||'')+' '+nice(o)+(o.area?' · '+o.area:'');
 var pct=o.level!==undefined?(isOn(o)?o.level:0):(o.type==='number'&&o.max>o.min?(o.value-o.min)/(o.max-o.min)*100:o.setpos?o.value:null);
 var bar=$('d-bar');bar.hidden=pct===null;if(pct!==null)bar.firstChild.style.width=Math.max(0,Math.min(100,pct))+'%';
 $('d-state').textContent=runnable(o)?'':label(o);$('d-when').textContent=ago(o.changed);
 var box=$('d-ctl');box.innerHTML='';
 function button(t,fn){var b=el('button','primary',t);press(b,o.hold,fn);box.appendChild(b)}
 if(o.control){
  if(switchy(o))button(o.type==='lock'?(Number(o.value)>0?'Otwórz':'Zamknij'):Number(o.value)>0?'Wyłącz':'Włącz',function(){toggle(o)});
  if(runnable(o))button('Uruchom',function(){run(o)});
  if(o.level!==undefined)box.appendChild(slider(isOn(o)?o.level:0,0,100,1,function(v){send({path:o.path,level:v})}));
  if(o.type==='number')box.appendChild(slider(o.value,o.min,o.max,o.step,function(v){send({path:o.path,value:v})}));
  if(o.setpos)box.appendChild(slider(o.value,0,100,1,function(v){send({path:o.path,position:v})}));
  if(o.rgb){var c=el('input');c.type='color';c.value=o.rgb;c.setAttribute('aria-label','Kolor światła');c.onchange=function(){send({path:o.path,color:c.value})};box.appendChild(c)}
  controls(o,o.hold).forEach(function(c){box.appendChild(c)})
 }
}
function after(q,min,pin){
 if(guard[q]==='pin'&&!pin){askPin('PIN',function(p){after(q,min,p)});return}
 api('after',JSON.stringify({path:q,minutes:min,pin:pin})).then(function(){msg(min?'Wyłączy się za '+min+' min':'Odwołano');return refresh()}).catch(function(e){msg(e.message)})
}
function onFor(q,min,pin){
 if(guard[q]==='pin'&&!pin){askPin('PIN',function(p){onFor(q,min,p)});return}
 if(guard[q]==='confirm'&&!confirm('Włączyć na '+min+' min?'))return;
 api('set',JSON.stringify({path:q,on:true,pin:pin})).then(function(){after(q,min,pin)}).catch(function(e){msg(e.message)})
}
function drawAfter(o){
 var box=$('d-after');box.innerHTML='';
 if(!o.control||o.hold||['switch','light','dimmer','fan'].indexOf(o.type)<0)return;
 var timed=!!timers[o.path],turnOn=!timed&&!isOn(o);
 box.appendChild(el('small','',timed?'Wyłączy się za '+left(o.path)+' min':turnOn?'Włącz na:':'Wyłącz za:'));
 (timed?[[0,'Odwołaj']]:[[5,'5 min'],[15,'15 min'],[30,'30 min'],[60,'1 h']]).forEach(function(x){
  var b=el('button','',x[1]);b.dataset.min=x[0];b.onclick=function(){if(turnOn)onFor(o.path,x[0]);else after(o.path,x[0])};box.appendChild(b)})
}
function loadStats(q,then){
 api('stats',JSON.stringify({path:q})).then(function(r){stats[q]={at:Date.now(),days:arr(r.days)};then()}).catch(function(){})
}
function drawDays(){
 var o=detail&&objs[detail],box=$('d-days');box.innerHTML='';
 if(!o||switchy(o)||binary(o)||typeof o.value!=='number')return;
 var days=(stats[detail]||{}).days||[];if(!days.length)return;
 box.appendChild(el('small','',o.type==='energy'?'Zużycie dzienne':'Dni: min / średnia / max'));
 var u=used(days),f=function(n){return Math.round(n*10)/10};
 days.map(function(d,n){return [d.date,o.type==='energy'?String(Math.round(u[n].v*100)/100):f(d.min)+' / '+f(d.avg)+' / '+f(d.max)]}).reverse().forEach(function(x){
  var r=el('div','row');r.appendChild(el('span','',x[0].slice(8)+'.'+x[0].slice(5,7)));r.appendChild(el('b','',x[1]));box.appendChild(r)})
}
function drawHistory(){
 var o=detail&&objs[detail];if(!o)return;
 var every=(hist[detail]||{}).points||[],from=detailHours?Date.now()-detailHours*3600000:0;
 var pts=every.filter(function(p){return p[0]>=from}),before=every.filter(function(p){return p[0]<from}).pop();
 if(before&&from)pts.unshift([from,before[1]]);
 var box=$('d-chart'),log=$('d-log');
 if(detailGfOn()&&gfOk(o)){
  var r=detailHours===1?'1h':detailHours===6?'6h':detailHours===0?'30d':'24h',cur=box.firstChild;
  if(cur&&cur.tagName==='IFRAME'&&cur.dataset.path===o.path&&cur.dataset.r===r)return;
  box.innerHTML='';log.innerHTML='';$('d-sum').textContent='';$('d-range').hidden=false;
  box.appendChild(gfFrame(o.path,r));return
 }
 box.innerHTML='';log.innerHTML='';$('d-sum').textContent='';
 $('d-range').hidden=!every.length;
 if(!pts.length){box.appendChild(el('small','',every.length?'brak zmian w tym czasie':'brak historii'));return}
 if(!switchy(o)&&!binary(o)){var v=pts.map(function(p){return p[1]});$('d-sum').textContent='min '+format(o,Math.min.apply(null,v))+' · średnia '+format(o,Math.round(v.reduce(function(a,b){return a+b},0)/v.length*10)/10)+' · max '+format(o,Math.max.apply(null,v))}
 var c=chart(pts,'',switchy(o)||binary(o));c.firstChild.style.width='100%';box.appendChild(c);
 every.slice(-8).reverse().forEach(function(p){var r=el('div','row');r.appendChild(el('span','',new Date(p[0]).toLocaleString('pl-PL',{day:'numeric',month:'numeric',hour:'2-digit',minute:'2-digit'})));r.appendChild(el('b','',format(o,p[1])));log.appendChild(r)})
}
$('d-range').querySelectorAll('button').forEach(function(b){b.onclick=function(){
 detailHours=Number(b.dataset.h);$('d-range').querySelectorAll('button').forEach(function(x){x.classList.toggle('active',x===b)});drawHistory()}});

// ---- ustawienia karty ----
function options(sel,list,value){sel.innerHTML='';list.forEach(function(c){sel.add(new Option(c[1],c[0]))});sel.value=value}
function areas(){var seen={};all().forEach(function(o){if(o.area)seen[o.area]=1});return Object.keys(seen)}
function openPanel(it){
 picked=it;var o=it.path?objs[it.path]:null,k=it.kind||'';
 var kinds=[['','zwykła']];
 if(o&&o.type!=='text'&&!runnable(o)&&o.type!=='cover'&&o.type!=='climate'){kinds.push(['graph','wykres historii']);if(!switchy(o)&&!binary(o))kinds.push(['gauge','wskaźnik'])}
 if(adjustable(o))kinds.push(['slider','suwak'],['steps','przyciski − i +']);
 if(dialable(o))kinds.push(['dial','pokrętło']);
 if(o&&o.type==='energy')kinds.push(['energy','zużycie energii']);
 if(o&&o.control&&o.rgb)kinds.push(['colors','przyciski kolorów']);
 options($('p-kind'),kinds,k);
 options($('p-scene'),[['','— wybierz —']].concat(scenes.map(function(s){return[s.id,s.name]})),it.scene||'');
 options($('p-view'),views.map(function(v){return[v.id,v.name]}),it.view||'');
 options($('p-area'),[['','— wybierz —']].concat(areas().map(function(a){return[a,a]})),it.area||'');
 var dashes=found?arr(found.dashboards).map(function(d){return[d.id,d.name]}):[];
 if(it.dash&&!dashes.some(function(d){return d[0]===it.dash}))dashes.push([it.dash,it.dash]);
 options($('p-dash'),[['','— wybierz —']].concat(dashes),it.dash||'');
 $('p-port').value=it.port||'';
 if(k==='vclu'&&!found)loadContent(function(){if(picked===it)openPanel(it)});
 options($('p-vpath'),[['','to urządzenie']].concat(all().map(function(x){return[x.path,(x.area?x.area+' · ':'')+nice(x)]})),it.vpath||'');
 options($('p-moveto'),[['','— zostaw tutaj —']].concat(views.filter(function(v){return v!==views[cur]}).map(function(v){return[v.id,v.name]})),'');
 var box=$('p-paths');box.innerHTML='';
 if(k==='list'||k==='multi'||k==='offsel')all().filter(function(x){return k==='offsel'?lightsIn([x]).length>0:k==='list'||typeof x.value==='number'}).forEach(function(x){
  var l=el('label'),c=el('input');c.type='checkbox';c.checked=(it.paths||[]).indexOf(x.path)>=0;c.dataset.path=x.path;
  c.onchange=function(){var set=(it.paths||[]).filter(function(q){return q!==x.path});if(c.checked)set.push(x.path);if(set.length)it.paths=set.slice(0,k==='multi'?4:k==='offsel'?100:30);else delete it.paths;if(k==='multi'&&set.length>4){c.checked=false;msg('Najwyżej 4 na wykresie')}loadHistory();draw();save()};
  l.appendChild(c);l.appendChild(el('span','',(x.area?x.area+' · ':'')+nice(x)));box.appendChild(l)
 });
 var numeric=!!o&&typeof o.value==='number'&&!switchy(o)&&!binary(o)&&o.type!=='cover';
 var show={all:true,pic:k==='room'&&!!it.tile,text:k==='text',url:k==='web'||k==='image'||k==='grafana',grange:k==='grafana'||(!!it.gf&&!!o&&gfOk(o)),gf:!!o&&gfOk(o),link:k==='link',room:k==='room',shop:k==='shopping',vclu:k==='vclu',list:k==='list'||k==='multi'||k==='offsel',grid:isGrid(),aval:it.alert==='above'||it.alert==='below',
  obj:!!it.path,range:k==='gauge',num:numeric,scene:k==='scene',act:k==='scene'||k==='link'||k==='alloff'||k==='offsel'||k==='room'||!!(o&&o.control),
  vis:!!it.vis,vval:it.vis==='above'||it.vis==='below',guard:!!(it.path&&o&&o.control)};
 $('panel').querySelectorAll('[data-f]').forEach(function(e){e.style.display=show[e.dataset.f]?'':'none'});
 options($('p-insert'),[['','— wybierz urządzenie —']].concat(all().map(function(x){return[x.path,(x.area?x.area+' · ':'')+nice(x)]})),'');
 $('p-wide').value=it.wide||'';$('p-alert').value=it.alert||'';$('p-aval').value=typeof it.aval==='number'?it.aval:'';
 ['from','to','screen'].forEach(function(f){$('p-'+f).value=it[f]||''});
 $('p-grange').value=it.range||'24h';
 $('p-label').value=it.label||'';$('p-label').placeholder=o?o.name:'';
 ['text','url','icon','list'].forEach(function(f){$('p-'+f).value=it[f]||''});
 ['min','max','vval','hi','lo'].forEach(function(f){$('p-'+f).value=typeof it[f]==='number'?it[f]:''});
 $('p-color').value=it.color||'#ffc440';
 $('p-alpha').value=typeof it.alpha==='number'?it.alpha:15;$('p-shape').value=it.shape||'';$('p-scale').value=it.scale||'';
 $('p-gf').checked=!!it.gf;$('p-tile').checked=!!it.tile;$('p-hold').checked=!!it.hold;$('p-side').checked=!!it.side;$('p-sidel').style.display=views[cur].side&&isGrid()?'':'none';$('p-guard').value=guard[it.path]||'';$('p-vis').value=it.vis||'';
 sheet('panel')
}
function change(key,value){
 if(!picked)return;
 if(value===''||value===false||value===undefined||(typeof value==='number'&&isNaN(value)))delete picked[key];else picked[key]=value;
 draw();save();
 if(key==='list')loadExtra();
 if(key==='kind')loadHistory();
 if(key==='vis'||key==='kind'||key==='alert'){loadHistory();openPanel(picked)}
}
function number(v){return v===''?'':Number(v)}
['label','text','url','icon','color','shape','kind','vis','area','list','vpath','dash','alert','from','to','screen'].forEach(function(f){$('p-'+f).onchange=function(){change(f,this.value.trim())}});
['alpha','min','max','vval','hi','lo','view','scale','port','wide','aval','scene'].forEach(function(f){$('p-'+f).onchange=function(){change(f,number(this.value))}});
$('p-insert').onchange=function(){
 if(!picked||!this.value)return;var t=$('p-text').value;t=(t&&!/\s$/.test(t)?t+' ':t)+'{'+this.value+'}';this.value='';
 if(t.length>200){msg('Treść jest za długa');return}
 $('p-text').value=t;change('text',t)
};
$('p-hold').onchange=function(){change('hold',this.checked)};
$('p-side').onchange=function(){change('side',this.checked)};
$('p-gf').onchange=function(){change('gf',this.checked);if(picked)openPanel(picked)};
$('p-tile').onchange=function(){change('tile',this.checked);if(picked)openPanel(picked)};
function picSlot(it){
 if(it.pic)return it.pic;
 var used={};views.forEach(function(v){v.items.forEach(function(i){if(i.pic)used[i.pic]=1})});
 for(var n=1;n<=40;n++)if(!used[n])return n;
 return 0
}
$('p-pic').onclick=function(){$('p-picfile').click()};
$('p-picfile').onchange=function(){
 var f=this.files[0],it=picked;this.value='';if(!f||!it)return;
 var n=picSlot(it);if(!n){msg('Najwyżej 40 zdjęć kafelków');return}
 msg('Wgrywam…');
 shrink(f,960,230000).then(function(d){
  it.pic=n;
  // najpierw układ (miejsce n jest wtedy zajęte), potem zdjęcie
  return Promise.resolve(save()).then(function(){return api('pic/'+n,d,'text/plain')}).then(function(){pics[n]=d;redraw();msg('Zdjęcie kafelka zapisane')})
 }).catch(function(e){msg('Błąd: '+e.message)})
};
$('p-picdel').onclick=function(){
 if(!picked||!picked.pic)return;
 delete pics[picked.pic];delete picked.pic;save();redraw();msg('Usunięto zdjęcie kafelka')
};
$('p-guard').onchange=function(){
 var it=picked,mode=this.value;if(!it||!it.path)return;
 var was=guard[it.path]||'';
 function apply(pin){
  api('protect',JSON.stringify({path:it.path,mode:mode,pin:pin})).then(function(){return refresh()}).then(function(){msg('Zapisano zabezpieczenie')})
   .catch(function(e){msg(e.message);$('p-guard').value=was})
 }
 if(mode==='pin'||was==='pin'){$('p-guard').value=was;askPin('Podaj PIN',function(pin){$('p-guard').value=mode;apply(pin)})}else apply()
};
$('p-moveto').onchange=function(){
 var id=Number(this.value),to=views.filter(function(v){return v.id===id})[0];if(!picked||!to)return;
 if(to.items.length>=100){msg('Tamten widok jest pełny');return}
 items.splice(items.indexOf(picked),1);to.items.push(picked);save();closeSheets();draw();msg('Przeniesiono do: '+to.name)
};
$('p-dup').onclick=function(){
 if(!picked||items.length>=100)return;var c=JSON.parse(JSON.stringify(picked));c.x=Math.min(100,c.x+6);c.y=Math.min(100,c.y+6);
 items.splice(items.indexOf(picked)+1,0,c);save();draw();openPanel(c);msg('Powielono')
};
$('p-all').onclick=function(){
 if(!picked)return;
 items.forEach(function(i){['color','alpha','shape','scale'].forEach(function(k){if(i.kind==='heading'||(k==='shape'&&(picked.shape==='zone'||i.shape==='zone')))return;if(picked[k]===undefined)delete i[k];else i[k]=picked[k]})});
 save();draw();msg('Zastosowano w tym widoku')
};

// ---- dodawanie ----
function place(it){
 if(items.length>=250){msg('Najwyżej 250 kart w widoku');return false}
 var n=items.length;it.x=20+(n%5)*15;it.y=22+(Math.floor(n/5)%4)*19;items.push(it);return true
}
function loadContent(then){
 api('plugins','{}').then(function(r){found=r;then()}).catch(function(e){msg(e.message)})
}
function addCard(it){if(!place(it))return;save();draw();loadExtra();openPanel(it)}
function fillContent(box){
 if(!found){box.appendChild(el('small','','Szukam…'));return}
 function add(text,sub,key,it){var b=el('button','',text);b.dataset.content=key;if(sub)b.appendChild(el('small','',sub));b.onclick=function(){addCard(it)};box.appendChild(b)}
 arr(found.dashboards).forEach(function(d){add('🧩 '+d.name,d.plugin?'dashboard pluginu '+d.plugin:'dashboard z vCLU','dash:'+d.id,{kind:'vclu',dash:d.id,label:d.name})});
 if(found.weather)add('⛅ Pogoda','z pluginu pogody','weather',{kind:'weather'});
 if(found.shopping!==undefined&&found.shopping!==null)(arr(found.shopping).length?arr(found.shopping):['']).forEach(function(n){add('🛒 Lista zakupów'+(n?': '+n:''),'dopisywanie i odhaczanie','shop:'+n,n?{kind:'shopping',list:n}:{kind:'shopping'})});
 if(found.calendar)add('📅 Kalendarz','najbliższe wydarzenia','calendar',{kind:'calendar'});
 arr(found.cameras).forEach(function(c){add('📷 '+c.name,'kamera z pluginu Frigate','cam:'+c.name,{kind:'image',url:c.url,label:c.name})});
 if(!box.firstChild)box.appendChild(el('small','','Żaden plugin nie udostępnia jeszcze zawartości (zobacz README, krok „Zawartość z pluginów”).'));
 box.appendChild(el('small','','Urządzenia z pluginów (np. Shelly, BleBox) są w zakładce „Moje urządzenia”.'))
}
function openAdd(){found=null;if(!editing)setEditing(true);addPicked={};$('a-search').value='';addTab='obj';sheet('addpanel');fillAdd()}
function fillAdd(){
 var box=$('a-list');box.innerHTML='';
 $('a-tobj').classList.toggle('active',addTab==='obj');$('a-tcard').classList.toggle('active',addTab==='card');
 $('a-tplug').classList.toggle('active',addTab==='plug');
 $('a-search').style.display=addTab==='obj'?'':'none';$('a-ok').style.display=addTab==='obj'?'':'none';
 if(addTab==='plug'){fillContent(box);return}
 if(addTab==='card'){
  Object.keys(CARDS).forEach(function(k){
   var b=el('button','',(ICONS[k]?ICONS[k]+' ':'')+CARDS[k][0]);b.dataset.card=k;if(CARDS[k][1])b.appendChild(el('small','',CARDS[k][1]));
   b.onclick=function(){var it={kind:k};if(k==='link')it.view=views[0].id;addCard(it)};
   box.appendChild(b)
  });return
 }
 var used={};items.forEach(function(i){if(i.path&&!i.kind)used[i.path]=1});
 var find=$('a-search').value.toLowerCase(),area=null;
 var free=all().filter(function(o){return !used[o.path]&&(!find||(nice(o)+' '+(o.area||'')+' '+(TYPES[o.type]||'')).toLowerCase().indexOf(find)>=0)});
 free.forEach(function(o){
  if((o.area||'')!==area){area=o.area||'';box.appendChild(el('h4','',area||'Bez pokoju'))}
  var l=el('label'),c=el('input'),t=el('span','',nice(o));c.type='checkbox';c.checked=!!addPicked[o.path];c.dataset.path=o.path;
  t.appendChild(el('small','',(TYPES[o.type]||o.type)+' · '+label(o)));
  c.onchange=function(){if(c.checked)addPicked[o.path]=1;else delete addPicked[o.path];count()};
  l.appendChild(c);l.appendChild(t);box.appendChild(l)
 });
 if(!free.length)box.appendChild(el('small','',Object.keys(objs).length?'Nic nie pasuje albo wszystko już dodane':'vCLU nie udostępnia żadnych urządzeń (zobacz README, krok „Brak urządzeń”)'));
 count()
}
function count(){var n=Object.keys(addPicked).length;$('a-ok').textContent=n?'Dodaj zaznaczone ('+n+')':'Dodaj zaznaczone';$('a-ok').disabled=!n}
$('a-tobj').onclick=function(){addTab='obj';fillAdd()};
$('a-tcard').onclick=function(){addTab='card';fillAdd()};
$('a-search').oninput=fillAdd;
$('a-tplug').onclick=function(){addTab='plug';fillAdd();loadContent(function(){if(addTab==='plug')fillAdd()})};
$('a-ok').onclick=function(){
 var n=0;all().forEach(function(o){if(addPicked[o.path]&&place({path:o.path}))n++});
 addPicked={};save();draw();closeSheets();msg('Dodano: '+n+(isGrid()?'':'. Przeciągnij na miejsce'))
};

function fillSearch(){
 var box=$('q-list'),find=$('q').value.toLowerCase();box.innerHTML='';
 all().filter(function(o){return !find||(nice(o)+' '+(o.area||'')+' '+(TYPES[o.type]||'')).toLowerCase().indexOf(find)>=0}).slice(0,40).forEach(function(o){row(o,box)});
 if(!box.firstChild)box.appendChild(el('small','','Nic nie pasuje'))
}
$('searchbtn').onclick=function(){if(editing)return;$('q').value='';sheet('search');fillSearch()};
$('q').oninput=fillSearch;
// ---- Grafana ----
var influxSt=null,grafanaBase='',histOn=false;
// Link z Share (…/d/UID/nazwa?viewPanel=2) zamieniamy na wersję do osadzenia (…/d-solo/…?panelId=2)
function grafanaSrc(it){
 var u;try{u=new URL(it.url)}catch(e){return ''}
 var m=u.pathname.match(/^(.*)\/d(?:-solo)?\/([^\/]+)(?:\/([^\/]*))?$/),panel=u.searchParams.get('panelId')||u.searchParams.get('viewPanel');
 if(!m||!panel)return '';
 var o=new URL(u.origin+m[1]+'/d-solo/'+m[2]+'/'+(m[3]||'panel'));
 o.searchParams.set('orgId',u.searchParams.get('orgId')||'1');
 o.searchParams.set('panelId',panel.replace(/^panel-/,''));
 u.searchParams.forEach(function(v,k){if(k.indexOf('var-')===0)o.searchParams.append(k,v)});
 o.searchParams.set('theme',document.body.classList.contains('light')?'light':'dark');
 o.searchParams.set('from','now-'+(it.range||'24h'));o.searchParams.set('to','now');o.searchParams.set('refresh','1m');
 return o.href
}
$('p-grange').onchange=function(){change('range',this.value)};
// wykres z Grafany dla jednego obiektu (dashboard Historii, panel 1, zmienna path)
function gfOk(o){return !!(histOn&&grafanaBase&&o&&typeof o.value==='number'&&['scene','button','text'].indexOf(o.type)<0)}
function gfFrame(path,range){
 var f=el('iframe','gfx');f.setAttribute('sandbox','allow-scripts allow-same-origin allow-forms');f.referrerPolicy='no-referrer';f.loading='lazy';f.dataset.path=path;f.dataset.r=range||'24h';
 f.src=grafanaBase+'/d-solo/vclu-historia/vclu?orgId=1&panelId=1&var-path='+encodeURIComponent(path)+'&theme='+(document.body.classList.contains('light')?'light':'dark')+'&from=now-'+(range||'24h')+'&to=now&refresh=1m';
 return f
}
function detailGfOn(){return pref('gfdetail','')==='1'}
// ---- sceny i harmonogram ----
var DAYS=['Pn','Wt','Śr','Cz','Pt','So','Nd'];
function sceneById(id){return scenes.filter(function(s){return s.id===id})[0]}
function runScene(sc){
 if(sc.items.some(function(x){return guard[x.path]==='confirm'})&&!confirm('Uruchomić scenę „'+sc.name+'”?'))return;
 api('scene',JSON.stringify({action:'run',id:sc.id})).then(function(r){msg('Scena „'+sc.name+'”: '+r.done+' z '+r.all);setTimeout(refresh,400)}).catch(function(e){msg(e.message)})
}
function plannable(o){return o.control&&!o.hold&&guard[o.path]!=='pin'&&['switch','light','dimmer','fan'].indexOf(o.type)>=0}
function full(o){return (o.area?o.area+' · ':'')+nice(o)}
function change_(endpoint,data,done){
 return api(endpoint,JSON.stringify(data)).then(function(){return refresh()}).then(function(){fillPlans();draw();if(done)msg(done)}).catch(function(e){msg(e.message)})
}
function fillPlans(){
 var list=$('sc-list');list.innerHTML='';
 scenes.forEach(function(s){
  var r=el('div','row');r.appendChild(el('span','',s.name+' ('+s.items.length+')'));
  var go=el('button','','▶');go.setAttribute('aria-label','Uruchom');go.onclick=function(){runScene(s)};
  var del=el('button','','🗑');del.setAttribute('aria-label','Usuń');del.onclick=function(){if(confirm('Usunąć scenę „'+s.name+'”?'))change_('scene',{action:'delete',id:s.id},'Usunięto')};
  r.appendChild(go);r.appendChild(del);list.appendChild(r)
 });
 if(!scenes.length)list.appendChild(el('small','','Nie ma jeszcze scen'));
 list=$('pl-list');list.innerHTML='';
 plans.forEach(function(p){
  var sc=p.scene&&sceneById(p.scene),o=p.path&&objs[p.path],days=arr(p.days);
  var what=p.scene?'scena '+(sc?sc.name:'(usunięta)'):(p.on?'włącz ':'wyłącz ')+(o?nice(o):p.path);
  var r=el('div','row'+(p.enabled===false?' off':''));
  r.appendChild(el('span','',p.time+' · '+(days.length===7?'codziennie':days.slice().sort().map(function(d){return DAYS[d-1]}).join(' '))+' · '+what));
  var pause=el('button','',p.enabled===false?'▶':'⏸');pause.setAttribute('aria-label',p.enabled===false?'Włącz plan':'Wstrzymaj');pause.onclick=function(){change_('plan',{action:'enable',id:p.id,enabled:p.enabled===false})};
  var del=el('button','','🗑');del.setAttribute('aria-label','Usuń');del.onclick=function(){change_('plan',{action:'delete',id:p.id},'Usunięto')};
  r.appendChild(pause);r.appendChild(del);list.appendChild(r)
 });
 if(!plans.length)list.appendChild(el('small','','Nie ma jeszcze planów'));
 var target=$('pl-target').value;
 options($('pl-target'),scenes.map(function(s){return['s:'+s.id,'🎬 '+s.name]}).concat(all().filter(plannable).map(function(o){return['d:'+o.path,full(o)]})),target);
 $('pl-onrow').style.display=$('pl-target').value.indexOf('s:')===0?'none':''
}
function prepPlans(){
 var box=$('sc-devices');box.innerHTML='';
 all().filter(plannable).forEach(function(o){var l=el('label'),c=el('input');c.type='checkbox';c.value=o.path;l.appendChild(c);l.appendChild(el('span','',full(o)));box.appendChild(l)});
 var days=$('pl-days');days.innerHTML='';
 DAYS.forEach(function(name,n){var b=el('button','active',name);b.dataset.day=n+1;b.onclick=function(){b.classList.toggle('active')};days.appendChild(b)});
 fillPlans();$('pl-clock').textContent='';
 api('clock','{}').then(function(r){$('pl-clock').textContent='Godzina w vCLU: '+r.time}).catch(function(){})
}
$('scenesbtn').onclick=function(){prepPlans();sheet('scenepanel')};
$('plansbtn').onclick=function(){prepPlans();sheet('planpanel')};
$('sc-save').onclick=function(){
 var paths=Array.prototype.map.call($('sc-devices').querySelectorAll('input:checked'),function(c){return c.value}),name=$('sc-name').value.trim();
 var old=scenes.filter(function(s){return s.name===name})[0];
 if(old&&!confirm('Zastąpić scenę „'+name+'”?'))return;
 change_('scene',{action:'save',id:old?old.id:undefined,name:name,paths:paths},'Zapisano scenę')
};
$('pl-target').onchange=function(){$('pl-onrow').style.display=this.value.indexOf('s:')===0?'none':''};
$('pl-save').onclick=function(){
 var t=$('pl-target').value,data={action:'save',time:$('pl-time').value,days:Array.prototype.map.call($('pl-days').querySelectorAll('.active'),function(b){return Number(b.dataset.day)})};
 if(t.indexOf('s:')===0)data.scene=Number(t.slice(2));else{data.path=t.slice(2);data.on=$('pl-on').value==='1'}
 change_('plan',data,'Dodano plan')
};
// ---- automatyczne tworzenie widoku z pokoi ----
function autoItems(){
 var out=[],list=all(),groups={};
 list.forEach(function(o){var a=o.area||'';(groups[a]=groups[a]||[]).push(o)});
 var names=Object.keys(groups).sort(function(a,b){return !a-!b||a.localeCompare(b,'pl')});
 out.push({kind:'clock'});
 if(lightsIn(list).length)out.push({kind:'alloff'});
 names.forEach(function(a){
  if(names.length>1)out.push({kind:'heading',label:a||'Pozostałe'});
  groups[a].forEach(function(o){var it={path:o.path};if(o.level!==undefined)it.kind='slider';else if(o.type==='temperature')it.kind='graph';out.push(it)})
 });
 out.forEach(function(i){i.x=50;i.y=50});
 return out
}
// karta na pomieszczenie: lista jego urządzeń (po 12 na kartę)
function roomCards(){
 var out=[{kind:'clock'}],list=all(),groups={};
 list.forEach(function(o){var a=o.area||'';(groups[a]=groups[a]||[]).push(o)});
 if(lightsIn(list).length)out.push({kind:'alloff'});
 Object.keys(groups).sort(function(a,b){return !a-!b||a.localeCompare(b,'pl')}).forEach(function(a){
  var paths=groups[a].map(function(o){return o.path});
  for(var i=0;i<paths.length;i+=12)out.push({kind:'list',label:(a||'Pozostałe')+(i?' ('+(i/12+1)+')':''),paths:paths.slice(i,i+12)})
 });
 out.forEach(function(i){i.x=50;i.y=50});
 return out
}
function autoView(flat){
 if(!Object.keys(objs).length){msg('vCLU nie udostępnia żadnych urządzeń');return}
 var made=flat===true?autoItems():roomCards();
 if(items.length){
  var free=freeId();if(!free){msg('Brak miejsca na nowy widok (najwyżej 12)');return}
  views.push({id:free,name:'Automatyczny',items:[]});photos[free]='';cur=views.length-1
 }
 var v=views[cur];v.type='grid';v.badges=true;v.items=made.slice(0,250);
 save();closeSheets();show(cur);
 msg(made.length>250?'Dodano pierwsze 250 kart':'Gotowe! Użyj „Edytuj”, aby poprawić')
}
$('w-auto').onclick=$('v-auto').onclick=function(){autoView(false)};
$('w-flat').onclick=$('v-flat').onclick=function(){autoView(true)};
// nowy widok, gdy obecny ma już karty
function freshView(name){
 if(items.length){
  var free=freeId();if(!free){msg('Brak miejsca na nowy widok (najwyżej 12)');return null}
  views.push({id:free,name:name,items:[]});photos[free]='';cur=views.length-1
 }
 return views[cur]
}
// mozaika: po jednym kafelku na pokój, dwa największe pokoje są szersze
function roomMosaic(){
 var rooms=areas();if(!rooms.length){msg('Żaden obiekt nie ma przypisanego pokoju');return}
 var v=freshView('Pomieszczenia');if(!v)return;
 var n=function(a){return areaObjects(a).length};
 rooms.sort(function(a,b){return n(b)-n(a)||a.localeCompare(b,'pl')});
 var made=theme==='matt'?[]:[{kind:'clock',wide:2}];
 rooms.slice(0,80).forEach(function(a,i){var it={kind:'room',area:a,tile:true};if(i<2&&theme!=='matt')it.wide=2;made.push(it)});
 made.forEach(function(i){i.x=50;i.y=50});
 v.type='grid';v.badges=true;if(theme==='matt')v.side=true;v.icon=v.icon||'▦';v.items=made;
 save();closeSheets();show(cur);
 msg('Gotowe! Dotknięcie kafelka przełącza światła. Zdjęcie: Edytuj, ⚙ na kafelku')
}
// dom na planie: strefy pokoi rozłożone w siatce, do przeciągnięcia na właściwe miejsca
function houseZones(){
 var rooms=areas();if(!rooms.length){msg('Żaden obiekt nie ma przypisanego pokoju');return}
 var v=freshView('Dom na planie');if(!v)return;
 var list=rooms.slice(0,80),cols=Math.ceil(Math.sqrt(list.length)),rows=Math.ceil(list.length/cols),w=Math.floor(84/cols),h=Math.floor(80/rows);
 var made=list.map(function(a,i){return{kind:'room',area:a,shape:'zone',x:8+w*(i%cols)+w/2,y:10+h*Math.floor(i/cols)+h/2,w:w-2,h:h-2}});
 delete v.type;v.icon=v.icon||'🏡';v.items=made;
 save();closeSheets();show(cur);setEditing(true);
 msg(photos[v.id]?'Przeciągnij strefy na pokoje, ⤡ zmienia rozmiar':'Najpierw wgraj plan domu (Zdjęcie), potem ustaw strefy')
}
$('w-rooms').onclick=$('v-rooms').onclick=roomMosaic;
$('w-zones').onclick=$('v-zones').onclick=houseZones;
$('w-add').onclick=$('addbtn').onclick=openAdd;

// ---- widoki i ekran ----
function showPhoto(){
 var b=$('bg'),s=$('stage'),d=!isGrid()&&views[cur]&&photos[views[cur].id];
 s.classList.toggle('grid',!!isGrid());
 var cols=isGrid()&&views[cur].cols;s.style.gridTemplateColumns=cols?'repeat('+cols+',minmax(0,1fr))':'';
 if(d){if(b.getAttribute('src')!==d)b.src=d;b.hidden=false;s.classList.remove('empty')}
 else{b.removeAttribute('src');b.hidden=true;s.classList.toggle('empty',!isGrid())}
 $('photobtn').style.display=isGrid()?'none':'';
 $('hint').textContent=isGrid()?'Edycja: + Dodaj nowe karty, przeciągnij ✥ (lub ◀ ▶), aby zmienić kolejność, ⚙ ustawienia, × usuwa.':'Edycja: + Dodaj nowe karty, przeciągnij je po zdjęciu, ⚙ ustawienia, × usuwa. Strefa pokoju: fioletowy ⤡ zmienia jej rozmiar.';
 rescale()
}
function hiddenViews(){try{return JSON.parse(pref('hidden','[]'))||[]}catch(e){return []}}
function shown(v){return hiddenViews().indexOf(v.id)<0}
function tabs(){
 var t=$('tabs');t.innerHTML='';
 views.forEach(function(v,n){if(!editing&&!shown(v)&&n!==cur)return;var b=el('button',n===cur?'active':'',(v.icon?v.icon+' ':'')+v.name);b.onclick=function(){show(n)};t.appendChild(b)});
 document.body.classList.toggle('single',t.children.length<2)
}
function show(n){
 closeSheets();document.body.classList.remove('menu');
 cur=Math.max(0,Math.min(views.length-1,n));var v=views[cur];items=v.items;setPref('view',v.id);
 tabs();clearCards();showPhoto();loadHistory();loadExtra();
 if(!isGrid())api('photo/'+v.id).then(function(r){photos[v.id]=r.photo||'';showPhoto()}).catch(function(e){msg('Błąd: '+e.message)})
}
var lightQuery=window.matchMedia('(prefers-color-scheme: light)');
function applyTheme(){var t=theme==='auto'?(lightQuery.matches?'light':''):theme;document.body.classList.remove('light','black','blue','glass','matt','shared');if(t)document.body.classList.add(t)}
if(lightQuery.addEventListener)lightQuery.addEventListener('change',function(){applyTheme();redraw()});
function adopt(r){
 views=r.views.map(function(v){return{id:v.id,name:v.name,icon:v.icon,type:v.type,badges:v.badges,controls:v.controls,cols:v.cols,badgeSet:v.badgeSet&&arr(v.badgeSet),side:v.side,sideShow:v.sideShow&&arr(v.sideShow),badgePaths:v.badgePaths,items:Array.isArray(v.items)?v.items:[]}});
 theme=r.theme||'';applyTheme()
}
function load(){
 // adres z #2 przypina urządzenie do widoku numer 2
 var want=Number(location.hash.slice(1))||Number(pref('start',0))||Number(pref('view',0));
 if(views[cur])want=views[cur].id;
 return api('layout').then(function(r){
  adopt(r);lastSaved=snapshot();
  var n=-1;views.forEach(function(v,i){if(v.id===want&&(editing||location.hash||shown(v)))n=i});
  if(n<0){n=0;for(var i=0;i<views.length;i++)if(shown(views[i])){n=i;break}}
  return refresh().then(function(){show(n)})
 }).catch(function(e){msg('Błąd: '+e.message)})
}
function refresh(){
 return api('state').then(function(r){
  guard=r.guard||{};timers=r.timers||{};scenes=arr(r.scenes);plans=arr(r.plans);influxSt=r.influx||null;grafanaBase=r.grafana||'';histOn=!!r.historia;$('histbtn').hidden=!(histOn&&grafanaBase);if(!histOn)$('histpage').hidden=true;locked=!!r.lock;objs={};(Array.isArray(r.objects)?r.objects:[]).forEach(function(o){objs[o.path]=o});version=r.module;serverNow=r.now;draw();drawDetails();alerts();
  if($('search').style.display==='block'&&!busy)fillSearch();
  var w=$('stale');w.hidden=!r.stale||pref('nostale','')==='1';
  if(r.stale)w.textContent='Plugin ma wersję '+r.stale+', a ta strona '+r.module+'. W vCLU: Plugins → Dashboard Pro → Konfiguruj → Dalej → „Zapisz do modułu i przeładuj”.'
 }).catch(function(){msg('Brak połączenia z vCLU')})
}
function loadHistory(){
 var paths=[];
 items.forEach(function(it){
  if(it.kind==='graph'&&it.path)paths.push(it.path);
  if(it.kind==='multi')paths=paths.concat((it.paths||[]).slice(0,4));
  if(it.kind==='energy'&&it.path&&!(stats[it.path]&&Date.now()-stats[it.path].at<60000))loadStats(it.path,draw)
 });
 paths.forEach(function(q){
  var h=hist[q];if(h&&Date.now()-h.at<30000)return;
  hist[q]={at:Date.now(),points:h?h.points:[]};
  api('history',JSON.stringify({path:q})).then(function(r){hist[q]={at:Date.now()+1,points:Array.isArray(r.points)?r.points:[]};draw()}).catch(function(){})
 })
}
function loadExtra(){
 var want={},lists=[];
 if(items.some(function(it){return it.kind==='log'}))api('log','{}').then(function(r){logs=arr(r.entries);draw()}).catch(function(){});
 items.forEach(function(it){
  if(it.kind==='weather'||it.kind==='calendar')want[it.kind]=true;
  if(it.kind==='shopping'&&lists.indexOf(it.list||'')<0)lists.push(it.list||'')
 });
 if(lists.length)want.shopping=lists;
 if(!Object.keys(want).length)return;
 api('extra',JSON.stringify(want)).then(function(r){Object.keys(r).forEach(function(k){extra[k]=r[k]});draw()}).catch(function(){})
}

function setEditing(on){closeSheets();editing=on;tabs();document.body.classList.toggle('edit',on);document.body.classList.remove('menu');redraw()}
// przed edycją pobierz aktualny układ (mógł go zmienić inny ekran)
$('edit').onclick=function(){
 if(editing){setEditing(false);editPin='';return}
 load().then(function(){
  if(!locked){setEditing(true);return}
  askPin('PIN, aby edytować',function(pin){api('unlock',JSON.stringify({pin:pin})).then(function(){editPin=pin;setEditing(true)}).catch(function(e){msg(e.message)})})
 })
};
$('doneedit').onclick=function(){setEditing(false);editPin=''};
$('viewcfg2').onclick=function(){$('viewcfg').onclick()};
$('undo').onclick=function(){
 if(!undoStack.length){msg('Nie ma czego cofnąć');return}
 var id=views[cur].id;lastSaved=undoStack.pop();adopt(JSON.parse(lastSaved));post(lastSaved);
 var n=0;views.forEach(function(v,i){if(v.id===id)n=i});show(n);msg('Cofnięto')
};
$('burger').onclick=function(){var on=document.body.classList.toggle('menu');this.setAttribute('aria-expanded',on?'true':'false')};
document.querySelectorAll('#dmenu button').forEach(function(b){b.addEventListener('click',closeMenu)});
// Historia: osobna część portalu (dashboard Grafany na całym ekranie)
$('histbtn').onclick=function(){
 if(!histOn||!grafanaBase)return;
 var f=$('histframe'),src=grafanaBase+'/d/vclu-historia/vclu?orgId=1&theme='+(document.body.classList.contains('light')?'light':'dark')+'&from=now-24h&to=now';
 if(f.getAttribute('src')!==src)f.src=src;
 $('histpage').hidden=false
};
$('histclose').onclick=function(){$('histpage').hidden=true};
// przeciągnięcie palcem w bok zmienia widok
function stepView(d){
 for(var n=cur+d;n>=0&&n<views.length;n+=d){
  if(!shown(views[n]))continue;
  show(n);var s=$('stage');s.classList.remove('sl','sr');void s.offsetWidth;s.classList.add(d>0?'sl':'sr');
  s.onanimationend=function(){s.classList.remove('sl','sr')};return
 }
}
var swipe=null;
document.addEventListener('touchstart',function(e){
 swipe=null;
 if(e.touches.length!==1||editing||document.body.classList.contains('menu'))return;
 var t=e.target;
 if(t.closest&&t.closest('input,select,textarea,iframe,.sheet,#pinbox,.rs,#saver,.drag,[data-noswipe]'))return;
 swipe={x:e.touches[0].clientX,y:e.touches[0].clientY,t:Date.now()}
},{passive:true});
document.addEventListener('touchend',function(e){
 var s=swipe;swipe=null;if(!s||!e.changedTouches.length)return;
 var dx=e.changedTouches[0].clientX-s.x,dy=e.changedTouches[0].clientY-s.y;
 if(Math.abs(dx)<70||Math.abs(dy)>Math.abs(dx)*0.55||Date.now()-s.t>700)return;
 stepView(dx<0?1:-1)
},{passive:true});
document.addEventListener('touchcancel',function(){swipe=null},{passive:true});
function freeId(){return [1,2,3,4,5,6,7,8,9,10,11,12].filter(function(i){return !views.some(function(v){return v.id===i})})[0]}
$('newview').onclick=function(){
 var free=freeId();if(!free){msg('Najwyżej 12 widoków');return}
 views.push({id:free,name:'Widok '+free,items:[]});photos[free]='';save();show(views.length-1);openView()
};
function openView(){var v=views[cur];$('v-name').value=v.name;$('v-icon').value=v.icon||'';$('v-type').value=v.type||'';$('v-badges').checked=!!v.badges;$('v-controls').checked=!!v.controls;$('v-side').checked=!!v.side;fillSide();$('v-cols').value=v.cols||'';fillBadges();sheet('viewpanel')}
$('viewcfg').onclick=openView;
$('v-name').onchange=function(){var n=this.value.trim();if(!n)return;views[cur].name=n;save();tabs();draw()};
$('v-icon').onchange=function(){var n=this.value.trim();if(n)views[cur].icon=n;else delete views[cur].icon;save();tabs()};
$('v-badges').onchange=function(){if(this.checked)views[cur].badges=true;else delete views[cur].badges;save()};
var SIDE_NAMES=[['clock','Zegar i data'],['greet','Powitanie'],['sum','Co jest włączone'],['weather','Pogoda'],['cal','Najbliższe wydarzenie']];
function fillSide(){
 var v=views[cur],box=$('v-sidelist');box.innerHTML='';
 SIDE_NAMES.forEach(function(x){var l=el('label'),c=el('input');c.type='checkbox';c.checked=!v.sideShow||v.sideShow.indexOf(x[0])>=0;
  c.onchange=function(){var set=(v.sideShow||SIDE_NAMES.map(function(y){return y[0]})).filter(function(y){return y!==x[0]});if(c.checked)set.push(x[0]);v.sideShow=set;save();draw()};
  l.appendChild(c);l.appendChild(el('span','',x[1]));box.appendChild(l)})
}
$('v-side').onchange=function(){if(this.checked)views[cur].side=true;else{delete views[cur].side;arr(views[cur].items).forEach(function(i){delete i.side})}save();show(cur)};
$('v-controls').onchange=function(){if(this.checked)views[cur].controls=true;else delete views[cur].controls;save();redraw()};
function fillBadges(){
 var v=views[cur],box=$('v-badgelist');box.innerHTML='';
 function check(text,on,id,change_){var l=el('label'),c=el('input');c.type='checkbox';c.checked=on;c.dataset.badge=id;c.onchange=function(){change_(c.checked);save()};l.appendChild(c);l.appendChild(el('span','',text));box.appendChild(l)}
 BADGE_NAMES.forEach(function(x){check(x[1],!v.badgeSet||v.badgeSet.indexOf(x[0])>=0,x[0],function(on){
  var set=(v.badgeSet||BADGE_NAMES.map(function(y){return y[0]})).filter(function(y){return y!==x[0]});if(on)set.push(x[0]);v.badgeSet=set})});
 box.appendChild(el('h4','','Własne plakietki (urządzenia)'));
 all().forEach(function(o){check((o.area?o.area+' · ':'')+nice(o),arr(v.badgePaths).indexOf(o.path)>=0,o.path,function(on){
  var set=arr(v.badgePaths).filter(function(q){return q!==o.path});if(on)set.push(o.path);if(set.length)v.badgePaths=set.slice(0,10);else delete v.badgePaths})})
}
$('v-cols').onchange=function(){if(this.value)views[cur].cols=Number(this.value);else delete views[cur].cols;save();showPhoto()};
$('v-type').onchange=function(){if(this.value)views[cur].type=this.value;else delete views[cur].type;save();show(cur);openView()};
function moveView(by){var to=cur+by;if(to<0||to>=views.length)return;var v=views.splice(cur,1)[0];views.splice(to,0,v);cur=to;save();tabs()}
$('v-left').onclick=function(){moveView(-1)};
$('v-right').onclick=function(){moveView(1)};
$('v-dup').onclick=function(){
 var free=freeId();if(!free){msg('Najwyżej 12 widoków');return}
 var old=views[cur].id,copy=JSON.parse(JSON.stringify(views[cur]));copy.id=free;copy.name=(copy.name+' (kopia)').slice(0,30);
 views.push(copy);photos[free]=photos[old]||'';
 var saved=save();show(views.length-1);openView();
 if(photos[free])Promise.resolve(saved).then(function(){return api('photo/'+free,photos[free],'text/plain')}).catch(function(e){msg(e.message)})
};
$('v-del').onclick=function(){
 if(views.length<2){msg('Musi zostać jeden widok');return}
 if(!confirm('Usunąć widok „'+views[cur].name+'”? Zdjęcia tego widoku nie da się przywrócić.'))return;
 delete photos[views[cur].id];views.splice(cur,1);save();show(0)
};
function applyScreen(){document.body.classList.toggle('kiosk',pref('kiosk','')==='1');rescale()}
$('screencfg').onclick=function(){
 $('s-theme').value=theme;$('s-size').value=String(Number(pref('size',1)));$('s-kiosk').checked=pref('kiosk','')==='1';
 $('s-saver').value=pref('saver','0');$('s-saverwhat').value=pref('saverwhat','');$('s-home').value=pref('home','0');options($('s-start'),[['','ostatnio oglądany']].concat(views.map(function(v){return[v.id,v.name]})),pref('start',''));
 $('s-dim').value=pref('dim','');$('s-nfrom').value=pref('nfrom','22:00');$('s-nto').value=pref('nto','06:00');
 $('s-rotate').value=pref('rotate','0');$('s-beep').checked=pref('beep','')==='1';$('s-stale').checked=pref('nostale','')!=='1';$('s-gfd').checked=pref('gfdetail','')==='1';$('s-gfdrow').hidden=!histOn;$('s-lock').checked=locked;
 var hide=$('s-views');hide.innerHTML='';
 views.forEach(function(v){var l=el('label'),c=el('input');c.type='checkbox';c.checked=shown(v);c.dataset.view=v.id;
  c.onchange=function(){var set=hiddenViews().filter(function(i){return i!==v.id});if(!c.checked)set.push(v.id);
   if(views.every(function(x){return set.indexOf(x.id)>=0})){c.checked=true;msg('Jeden widok musi zostać');return}setPref('hidden',JSON.stringify(set))};
  l.appendChild(c);l.appendChild(el('span','',v.name));hide.appendChild(l)});
 $('s-influx').textContent=influxSt?'Historia: wysłano '+influxSt.sent+', błędów '+influxSt.failed+(influxSt.lastError?' ('+influxSt.lastError+')':''):histOn?'Historia: czeka na dane (sprawdź ustawienia pluginu)':'Historia: nie zainstalowana (wykresy na lata)';
 $('s-version').textContent='Dashboard Pro, wersja strony: '+version;sheet('screenpanel')
};
$('s-theme').onchange=function(){theme=this.value;applyTheme();save();redraw()};
$('s-size').onchange=function(){setPref('size',this.value);rescale()};
$('s-kiosk').onchange=function(){setPref('kiosk',this.checked?'1':'');applyScreen()};
$('s-saver').onchange=function(){setPref('saver',this.value)};
$('s-saverwhat').onchange=function(){setPref('saverwhat',this.value)};
$('s-try').onclick=function(){closeSheets();touched=Date.now();startSaver()};
$('s-pick').onclick=function(){$('s-photos').click()};
function saveShot(n,data){return api('saver/'+n,data,'text/plain')}
$('s-photos').onchange=function(){
 var files=Array.prototype.slice.call(this.files,0,10);this.value='';if(!files.length)return;msg('Wgrywam…');
 var chain=Promise.resolve();
 [1,2,3,4,5,6,7,8,9,10].forEach(function(n){var f=files[n-1];chain=chain.then(function(){return f?shrink(f).then(function(d){return saveShot(n,d)}):saveShot(n,'')})});
 chain.then(function(){setPref('saverwhat','photos');$('s-saverwhat').value='photos';msg('Zapisano zdjęć: '+files.length)}).catch(function(e){msg('Błąd: '+e.message)})
};
$('s-clear').onclick=function(){
 if(!confirm('Usunąć zdjęcia wygaszacza?'))return;
 Promise.all([1,2,3,4,5,6,7,8,9,10].map(function(n){return saveShot(n,'')})).then(function(){msg('Usunięto')}).catch(function(e){msg('Błąd: '+e.message)})
};
$('s-home').onchange=function(){setPref('home',this.value)};
$('s-rotate').onchange=function(){setPref('rotate',this.value)};
$('s-gfd').onchange=function(){setPref('gfdetail',this.checked?'1':'')};
$('s-stale').onchange=function(){setPref('nostale',this.checked?'':'1');if(this.checked)refresh();else $('stale').hidden=true};
$('s-beep').onchange=function(){setPref('beep',this.checked?'1':'');if(this.checked)beep()};
$('s-lock').onchange=function(){
 var box=this,on=box.checked;box.checked=locked;
 askPin('Podaj PIN',function(pin){
  api('lock',JSON.stringify({on:on,pin:pin})).then(function(){editPin=on?pin:'';box.checked=on;msg(on?'Edycja zablokowana PIN-em':'Blokada zdjęta');return refresh()}).catch(function(e){msg(e.message)})
 })
};
['start','dim','nfrom','nto'].forEach(function(k){$('s-'+k).onchange=function(){setPref(k,this.value);night()}});
$('s-full').onclick=function(){var d=document.documentElement;if(document.fullscreenElement)document.exitFullscreen();else if(d.requestFullscreen)d.requestFullscreen()};
$('s-export').onclick=function(){
 var a=el('a');a.href=URL.createObjectURL(new Blob([snapshot()],{type:'application/json'}));a.download='dashboard-pro-kopia.json';document.body.appendChild(a);a.click();a.remove()
};
$('s-import').onclick=function(){$('s-importfile').click()};
$('s-importfile').onchange=function(){
 var f=this.files[0];this.value='';if(!f)return;
 f.text().then(function(t){
  var data=JSON.parse(t);if(!data||!Array.isArray(data.views)||!data.views.length)throw new Error('to nie jest kopia układu');
  if(!confirm('Zastąpić obecny układ kopią?'))return;
  // serwer sprawdza i czyści dane, potem wczytujemy to, co przyjął
  return api('layout',JSON.stringify(data)).then(function(){undoStack.push(lastSaved);views=[];return load()}).then(function(){msg('Wczytano kopię')})
 }).catch(function(e){msg('Nie wczytano: '+e.message)})
};
// zdjęcie zmniejszone tak, by zmieściło się w pamięci vCLU
function shrink(f,w0,max){
 return new Promise(function(ok,fail){
  var img=new Image(),url=URL.createObjectURL(f);
  img.onload=function(){
   var w=w0||1920,lim=max||430000,q=0.78,d;
   do{var k=Math.min(1,w/img.width),c=el('canvas');c.width=Math.round(img.width*k);c.height=Math.round(img.height*k);
    c.getContext('2d').drawImage(img,0,0,c.width,c.height);d=c.toDataURL('image/jpeg',q);w=Math.round(w*.85);q=Math.max(.55,q-.05)}while(d.length>lim&&w>(w0?300:400));
   URL.revokeObjectURL(url);ok(d)
  };
  img.onerror=function(){URL.revokeObjectURL(url);fail(new Error('Nie można otworzyć tego pliku'))};img.src=url
 })
}
$('file').onchange=function(){
 var f=this.files[0];if(!f)return;var id=views[cur].id;this.value='';
 shrink(f).then(function(d){return api('photo/'+id,d,'text/plain').then(function(){photos[id]=d;showPhoto();msg('Zdjęcie zapisane')})}).catch(function(e){msg('Błąd: '+e.message)})
};
['pointerdown','keydown'].forEach(function(t){document.addEventListener(t,function(){touched=Date.now()},true)});
// dotknięcie wygaszacza tylko go zamyka, niczego pod spodem nie przełącza
$('saver').onclick=function(e){e.stopPropagation();stopSaver()};
setInterval(function(){
 tick();var idle=(Date.now()-touched)/1000,s=Number(pref('saver',0))*60,h=Number(pref('home',0));
 night();
 if(editing)return;
 if(s&&idle>s&&!alerting)startSaver();
 var home=0,start=Number(pref('start',0));views.forEach(function(v,i){if(v.id===start)home=i});
 rotate(idle);
 if(h&&idle>h&&cur!==home&&!Number(pref('rotate',0)))show(home)
},1000);
// obrazy z kamer odświeżane co 5 s
setInterval(function(){document.querySelectorAll('.pin.image img').forEach(function(i){
 var base=i.dataset.base||(i.dataset.base=i.getAttribute('src'));i.src=base+(base.indexOf('?')<0?'?':'&')+'_='+Date.now()})},5000);
$('bg').onload=rescale;window.addEventListener('resize',rescale);window.addEventListener('hashchange',function(){var n=Number(location.hash.slice(1));views.forEach(function(v,i){if(v.id===n)show(i)})});
applyScreen();load();
setInterval(refresh,2000);setInterval(loadHistory,60000);setInterval(loadExtra,30000);
</script></body></html>
]==]

-- Logowanie sprawdza plugin: hasło nie jest zapisane w tym pliku.
local function guard(handler)
  return function(req)
    local p = Plugin.getPlugin("@vonxavier/dashboard-pro")
    local header = req.headers and req.headers["Authorization"] or ""
    if not p or p:check(header) ~= true then
      return { status = 401, body = "Wymagane logowanie",
               headers = { ["WWW-Authenticate"] = 'Basic realm="Dashboard Pro", charset="UTF-8"',
                           ["Content-Type"] = "text/plain; charset=utf-8" } }
    end
    return handler(req)
  end
end

local function route(path, methods, handler)
  HTTPServer:on(path, methods, guard(handler))
end

-- POST z naszej strony z treścią JSON
local function post(path, handler)
  route(path, "POST", function(req)
    if not ours(req) then return text(403, "Odrzucone") end
    local data = JSON:decode(req.body)
    if type(data) ~= "table" then return text(400, "Złe dane") end
    return handler(data, req)
  end)
end

HTTPServer:start(PORT)   -- jeśli serwer już działa, zostaje

-- motyw wspólny z aplikacją: kolory idą z ustawień edytora
local function sharedThemeCss()
  local t = shared.theme()
  return "body.shared{--bg:" .. t.background .. ";--fg:" .. t.text .. ";--card:" .. t.cardBg .. ";--acc:" .. t.accent
    .. ";--btn:color-mix(in srgb," .. t.accent .. " 22%," .. t.cardBg .. ");--line:color-mix(in srgb," .. t.accent
    .. " 40%," .. t.cardBg .. ");background:" .. t.background .. "}"
end

route("/dashboard/pro", "GET", function()
  local css = sharedThemeCss()
  local page = PAGE:gsub("/%*SHAREDTHEME%*/", function() return css end)
  return reply(200, "text/html; charset=utf-8", page)
end)

-- Historia (plugin @vonxavier/historia): stan wysyłki do InfluxDB i adres Grafany
local function historia() return Plugin.getPlugin("@vonxavier/historia") end

local function exportStatus()
  local h = historia()
  if not h or type(h.getStatus) ~= "function" then return nil end
  local ok, s = pcall(h.getStatus, h)
  return ok and s or nil
end

local function grafanaBase()
  for _, p in ipairs({ Plugin.getPlugin("@vonxavier/dashboard-pro"), historia() }) do
    if p and type(p.grafanaUrl) == "function" then
      local ok, url = pcall(p.grafanaUrl, p)
      if ok and url then return url end
    end
  end
end

route("/dashboard/pro/api/state", "GET", function()
  local list = {}
  for path, h in pairs(ExposedObjects:list()) do
    local ok, d = pcall(describe, path, h)
    if ok and d then list[#list + 1] = d end
  end
  -- aktualizacja pluginu nie nadpisuje modułu: strona o tym przypomina
  local p = Plugin.getPlugin("@vonxavier/dashboard-pro")
  local latest = p and p:getVersion()
  return json({ objects = list, module = VERSION, now = os.time(), stale = latest ~= VERSION and latest or nil,
                influx = exportStatus(), grafana = grafanaBase(), historia = historia() ~= nil or nil,
                guard = layout.guard or {}, timers = layout.timers or {},
                scenes = layout.scenes or {}, plans = layout.plans or {}, lock = layout.lock or nil })
end)

local function failed(path, what, err)
  Logger:getShared():warn("[WWW] " .. path .. " " .. what .. ": " .. tostring(err))
  return text(500, "Nie udało się wykonać")
end

local function within(n, min, max)
  return type(n) == "number" and n >= min and n <= max
end

-- PIN sprawdza plugin; nil = w porządku, inaczej gotowa odpowiedź
local PIN_ERRORS = { bad = "Zły PIN", locked = "Za dużo prób. Poczekaj minutę",
                     unset = "Ustaw najpierw Kod PIN w ⚙ pluginu Dashboard Pro" }
local function pinRefused(pin)
  if type(pin) ~= "string" or pin == "" then return text(403, "Podaj PIN") end
  local p = Plugin.getPlugin("@vonxavier/dashboard-pro")
  local r
  if p then
    local ok, v = pcall(function() return p:checkPin(pin) end)
    if ok then r = v end
  end
  if r ~= "ok" then return text(403, PIN_ERRORS[r] or "Nie można sprawdzić PIN-u (zaktualizuj plugin)") end
end

-- Blokada edycji: zmiany układu, scen i planów wymagają PIN-u w nagłówku X-Pin
local function editRefused(req)
  if not layout.lock then return nil end
  return pinRefused(req.headers and req.headers["X-Pin"])
end

post("/dashboard/pro/api/lock", function(data)
  local refused = pinRefused(data.pin)
  if refused then return refused end
  layout.lock = data.on == true or nil
  layout:save()
  return json({ ok = true })
end)

post("/dashboard/pro/api/unlock", function(data)
  return pinRefused(data.pin) or json({ ok = true })
end)

-- Zabezpieczenie dotyczy urządzenia (nie karty); nałożenie i zdjęcie PIN-u wymaga PIN-u
post("/dashboard/pro/api/protect", function(data, req)
  local locked = editRefused(req)
  if locked then return locked end
  if type(data.path) ~= "string" or #data.path > 200 or not ExposedObjects:get(data.path) then
    return text(400, "Złe dane")
  end
  local mode = GUARDS[data.mode] and data.mode or nil
  local guarded = {}
  for k, v in pairs(layout.guard or {}) do guarded[k] = v end
  if mode == "pin" or guarded[data.path] == "pin" then
    local refused = pinRefused(data.pin)
    if refused then return refused end
  end
  guarded[data.path] = mode
  layout.guard = guarded
  layout:save()
  return json({ ok = true })
end)

-- Wyłącz za N minut: liczy vCLU, terminy przetrwają przeładowanie modułu
local pending = {}

local function setDeadline(path, at)
  local t = {}
  for k, v in pairs(layout.timers or {}) do t[k] = v end
  t[path] = at
  layout.timers = t
  layout:save()
end

local function schedule(path, at, delay)
  if pending[path] then clearTimeout(pending[path]) end
  pending[path] = setTimeout(function()
    pending[path] = nil
    -- termin mógł zostać zmieniony albo odwołany
    if (persist("dashpro_layout", {}).timers or {})[path] ~= at then return end
    setDeadline(path, nil)
    local h = ExposedObjects:get(path)
    local d = h and describe(path, h)
    if d and d.control and TIMED[d.type] and not d.hold then pcall(h.setValue, h, 0) end
  end, delay * 1000)
end

local function cancelTimer(path)
  if pending[path] then clearTimeout(pending[path]); pending[path] = nil end
  if (layout.timers or {})[path] then setDeadline(path, nil) end
end

-- po przeładowaniu pluginy ładują się po modułach, więc zaległe czekają pół minuty
for path, at in pairs(layout.timers or {}) do schedule(path, at, math.max(30, at - os.time())) end

post("/dashboard/pro/api/after", function(data)
  if type(data.path) ~= "string" then return text(400, "Złe dane") end
  local h = ExposedObjects:get(data.path)
  local d = h and describe(data.path, h)
  if not d or not d.control or not TIMED[d.type] or d.hold then return text(403, "Tego urządzenia nie można tak wyłączać") end
  if (layout.guard or {})[data.path] == "pin" then
    local refused = pinRefused(data.pin)
    if refused then return refused end
  end
  if data.minutes == 0 then
    cancelTimer(data.path)
  else
    if type(data.minutes) ~= "number" or data.minutes < 1 or data.minutes > 720 then return text(400, "Złe dane") end
    local at = os.time() + math.floor(data.minutes * 60)
    setDeadline(data.path, at)
    schedule(data.path, at, at - os.time())
  end
  return json({ ok = true })
end)

-- Dziennik: ostatnie zmiany widocznych urządzeń (vCLU trzyma je około doby)
post("/dashboard/pro/api/log", function()
  local out, seen = {}, {}
  local ok, raw = pcall(ExposedObjects.getHistory, nil, 500)
  local list = ok and type(raw) == "string" and JSON:decode(raw)
  for _, e in ipairs(type(list) == "table" and list or {}) do
    if #out >= 60 then break end
    local path = tostring(e.path)
    if seen[path] == nil then
      local h = ExposedObjects:get(path)
      seen[path] = h and describe(path, h) and true or false
    end
    local v = e.value
    if type(v) == "boolean" then v = v and 1 or 0 end
    if seen[path] and (type(v) == "number" or type(v) == "string") and tonumber(e.atMs) then
      out[#out + 1] = { path = path, at = tonumber(e.atMs), value = v,
                        origin = tostring(e.origin or ""), actor = tostring(e.actor or "") }
    end
  end
  return json({ entries = out })
end)

-- Statystyki dzienne urządzeń z kart: vCLU nie daje modułom historii dłuższej niż doba
local stats = persist("dashpro_stats", {})

local function sample()
  local want, count = {}, 0
  for _, v in ipairs(layout.views or {}) do
    for _, it in ipairs(v.items or {}) do
      local paths = {}
      if it.path then paths[1] = it.path end
      for _, p in ipairs(it.paths or {}) do paths[#paths + 1] = p end
      for _, p in ipairs(paths) do
        local h = not want[p] and count < STAT_PATHS and ExposedObjects:get(p)
        if h and NUMERIC[h.type] then want[p] = h; count = count + 1 end
      end
    end
  end
  local today, cutoff = os.date("%Y-%m-%d"), os.date("%Y-%m-%d", os.time() - (STAT_DAYS - 1) * 86400)
  local all = {}
  for path, days in pairs(stats.paths or {}) do
    local kept = {}
    for day, s in pairs(days) do
      if day >= cutoff then kept[day] = s end
    end
    if next(kept) then all[path] = kept end
  end
  for path, h in pairs(want) do
    local ok, v = pcall(h.getValue, h)
    v = ok and tonumber(v)
    if v then
      local days = all[path] or {}
      local s = days[today]
      if s then
        s = { min = math.min(s.min, v), max = math.max(s.max, v), sum = s.sum + v, n = s.n + 1,
              first = s.first, last = v }
      else
        s = { min = v, max = v, sum = v, n = 1, first = v, last = v }
      end
      days[today] = s
      all[path] = days
    end
  end
  stats.paths = all
  stats:save()
end

setTimeout(function() pcall(sample) end, 60000)
setInterval(function() pcall(sample) end, 600000)

post("/dashboard/pro/api/stats", function(data)
  local h = type(data.path) == "string" and ExposedObjects:get(data.path)
  if not h or not describe(data.path, h) then return text(404, "Brak obiektu") end
  local out = {}
  for day, s in pairs((stats.paths or {})[data.path] or {}) do
    out[#out + 1] = { date = day, min = s.min, max = s.max, avg = s.sum / s.n, first = s.first, last = s.last }
  end
  table.sort(out, function(a, b) return a.date < b.date end)
  return json({ days = out })
end)

post("/dashboard/pro/api/set", function(data)
  if type(data.path) ~= "string" then return text(400, "Złe dane") end
  local h = ExposedObjects:get(data.path)
  local d = h and describe(data.path, h)
  if not d or not d.control then return text(403, "Tym obiektem nie można sterować") end
  if (layout.guard or {})[data.path] == "pin" then
    local refused = pinRefused(data.pin)
    if refused then return refused end
  end
  local ok, result
  if d.type == "cover" then
    if data.position ~= nil then
      if not d.setpos or not within(data.position, 0, 100) then return text(400, "Złe dane") end
      ok, result = pcall(ExposedObjects.coverSetPosition, h.object, data.position)
    else
      local method = ({ up = "open", down = "close", stop = "stop" })[data.cmd]
      if not method or not has(h.object, method) then return text(400, "Złe polecenie") end
      ok, result = pcall(h.object[method], h.object)
    end
  elseif RUNNABLE[d.type] then
    if data.run ~= true then return text(400, "Złe dane") end
    ok, result = pcall(h.executeScene, h)
  elseif d.type == "climate" then
    if not within(data.target, d.min, d.max) then return text(400, "Złe dane") end
    ok, result = pcall(h.setValue, h, data.target)
  elseif d.type == "number" then
    if not within(data.value, d.min, d.max) then return text(400, "Złe dane") end
    ok, result = pcall(h.setValue, h, data.value)
  elseif data.color ~= nil then
    local r, g, b = tostring(data.color):match("^#(%x%x)(%x%x)(%x%x)$")
    if not d.rgb or not r then return text(400, "Złe dane") end
    ok, result = pcall(h.object.setColor, h.object, tonumber(r, 16), tonumber(g, 16), tonumber(b, 16))
  elseif data.level ~= nil then
    if d.level == nil or not within(data.level, 0, 100) then return text(400, "Złe dane") end
    if has(h.object, "setBrightness") then ok, result = pcall(h.object.setBrightness, h.object, data.level)
    else ok, result = pcall(h.setValue, h, data.level / 100) end
  else
    if type(data.on) ~= "boolean" then return text(400, "Złe dane") end
    ok, result = pcall(h.setValue, h, data.on and 1 or 0)
  end
  if ok and data.on == false then cancelTimer(data.path) end
  if not ok then return failed(data.path, "sterowanie", result) end
  if result == false then return text(500, "Nie udało się wykonać") end
  return json({ ok = true })
end)

-- Czas lokalny: datetime uwzględnia datetime.setTimezone, os.date to czas serwera (często UTC)
local function localNow()
  if datetime then return datetime.now() end
  local t = os.date("*t")
  return { year = t.year, month = t.month, day = t.day, hour = t.hour, minute = t.min,
           weekday = (t.wday + 5) % 7 + 1 } -- 1 = poniedziałek
end

-- Sceny i plany sterują tylko zwykłymi włącznikami i światłami: nigdy zamkiem, bramą ani urządzeniem z PIN-em
local function switchable(path, guarded)
  local h = type(path) == "string" and ExposedObjects:get(path)
  local d = h and describe(path, h)
  if d and d.control and TIMED[d.type] and not d.hold and (guarded or {})[path] ~= "pin" then return h, d end
end

local function applyState(path, h, d, on, level)
  if not on then cancelTimer(path) end
  if on and level and d.level ~= nil then
    if has(h.object, "setBrightness") then return pcall(h.object.setBrightness, h.object, level) end
    return pcall(h.setValue, h, level / 100)
  end
  return pcall(h.setValue, h, on and 1 or 0)
end

local function runScene(scene, guarded)
  local done = 0
  for _, it in ipairs(scene.items or {}) do
    local h, d = switchable(it.path, guarded)
    if h and applyState(it.path, h, d, it.on, it.level) then done = done + 1 end
  end
  return done
end

local function byId(list, id)
  for i, x in ipairs(list or {}) do
    if x.id == id then return x, i end
  end
end

local function copyList(list)
  local out = {}
  for i, x in ipairs(list or {}) do out[i] = x end
  return out
end

local function nextId(list)
  local id = 0
  for _, x in ipairs(list) do id = math.max(id, x.id) end
  return id + 1
end

local function cleanName(v)
  if type(v) == "string" and v ~= "" and #v <= 120 then return v end
end

post("/dashboard/pro/api/scene", function(data, req)
  if data.action == "run" then
    local scene = byId(layout.scenes, data.id)
    if not scene then return text(404, "Nie ma takiej sceny") end
    return json({ ok = true, done = runScene(scene, layout.guard), all = #scene.items })
  end
  local locked = editRefused(req)
  if locked then return locked end
  local scenes = copyList(layout.scenes)
  if data.action == "delete" then
    local _, i = byId(scenes, data.id)
    if i then table.remove(scenes, i) end
  elseif data.action == "save" then
    local name = cleanName(data.name)
    if not name or type(data.paths) ~= "table" then return text(400, "Podaj nazwę i urządzenia") end
    local items = {}
    for _, path in ipairs(data.paths) do
      local h, d = switchable(path, layout.guard)
      if h and #items < MAX_SCENE_ITEMS then
        local on = (tonumber(d.value) or 0) > 0
        items[#items + 1] = { path = path, on = on, level = on and d.level and d.level > 0 and d.level or nil }
      end
    end
    if #items == 0 then return text(400, "Wybierz urządzenia") end
    local old, i = byId(scenes, data.id)
    if old then
      scenes[i] = { id = old.id, name = name, items = items }
    else
      if #scenes >= MAX_SCENES then return text(400, "Za dużo scen") end
      scenes[#scenes + 1] = { id = nextId(scenes), name = name, items = items }
    end
  else
    return text(400, "Złe dane")
  end
  layout.scenes = scenes
  layout:save()
  return json({ ok = true })
end)

post("/dashboard/pro/api/clock", function()
  local now = localNow()
  return json({ time = string.format("%02d:%02d", now.hour, now.minute) })
end)

post("/dashboard/pro/api/plan", function(data, req)
  local locked = editRefused(req)
  if locked then return locked end
  local plans = copyList(layout.plans)
  if data.action == "delete" then
    local _, i = byId(plans, data.id)
    if i then table.remove(plans, i) end
  elseif data.action == "enable" then
    local old, i = byId(plans, data.id)
    if not old then return text(404, "Nie ma takiego planu") end
    plans[i] = { id = old.id, path = old.path, scene = old.scene, time = old.time, days = old.days,
                 on = old.on, enabled = data.enabled == true }
  elseif data.action == "save" then
    local hh, mm = tostring(data.time):match("^(%d%d):(%d%d)$")
    if not hh or tonumber(hh) > 23 or tonumber(mm) > 59 then return text(400, "Podaj godzinę") end
    local days, seen = {}, {}
    for _, day in ipairs(type(data.days) == "table" and data.days or {}) do
      if type(day) == "number" and day >= 1 and day <= 7 and day % 1 == 0 and not seen[day] then
        seen[day] = true
        days[#days + 1] = day
      end
    end
    if #days == 0 then return text(400, "Wybierz dni") end
    local plan = { time = data.time, days = days, enabled = true }
    if data.scene ~= nil then
      if not byId(layout.scenes, data.scene) then return text(400, "Nie ma takiej sceny") end
      plan.scene = data.scene
    else
      if not switchable(data.path, layout.guard) then return text(403, "Tego urządzenia nie można planować") end
      plan.path, plan.on = data.path, data.on == true
    end
    if #plans >= MAX_PLANS then return text(400, "Za dużo planów") end
    plan.id = nextId(plans)
    plans[#plans + 1] = plan
  else
    return text(400, "Złe dane")
  end
  layout.plans = plans
  layout:save()
  return json({ ok = true })
end)

local ran = {}
local function runPlans()
  local now = localNow()
  local time = string.format("%02d:%02d", now.hour, now.minute)
  local key = string.format("%d-%d-%d %s", now.year, now.month, now.day, time)
  for _, plan in ipairs(layout.plans or {}) do
    local today = false
    for _, day in ipairs(plan.days or {}) do today = today or day == now.weekday end
    if plan.enabled ~= false and plan.time == time and today and ran[plan.id] ~= key then
      ran[plan.id] = key
      if plan.scene then
        local scene = byId(layout.scenes, plan.scene)
        if scene then runScene(scene, layout.guard) end
      else
        local h, d = switchable(plan.path, layout.guard)
        if h then applyState(plan.path, h, d, plan.on) end
      end
    end
  end
end

setInterval(function() pcall(runPlans) end, 20000)

-- Historia zmian jednego obiektu (do wykresu), od najstarszej
post("/dashboard/pro/api/history", function(data)
  local h = type(data.path) == "string" and ExposedObjects:get(data.path)
  if not h or not describe(data.path, h) then return text(404, "Brak obiektu") end
  local points = {}
  local ok, raw = pcall(ExposedObjects.getHistory, data.path, 500)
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

-- Pogoda, kalendarz i listy zakupów: tylko gdy strona ma takie karty
local function shopping()
  return Plugin.getPlugin("@vonxavier/zakupy") or Plugin.getPlugin("@vclu/zakupy")
end

local function weather()
  local p = Plugin.getPlugin("@vclu/weather")
  if not p then return { missing = true } end
  local f = p:getForecast()
  if type(f) ~= "table" then return {} end
  local days, hours = {}, {}
  for _, d in ipairs(f.days or {}) do
    if #days < 6 and type(d) == "table" then
      days[#days + 1] = { date = d.date, icon = tostring(d.iconName or d.icon or ""), min = tonumber(d.min),
                          max = tonumber(d.max) }
    end
  end
  for _, x in ipairs(f.hours or {}) do
    -- od bieżącej godziny
    if #hours < 12 and type(x) == "table" and tonumber(x.at) and tonumber(x.at) > os.time() - 3600 then
      hours[#hours + 1] = { at = tonumber(x.at), temp = tonumber(x.temp) }
    end
  end
  return { days = days, hours = hours }
end

local function agenda()
  local out = {}
  if not Calendar or not Calendar.list then return { missing = true } end
  for _, cal in ipairs(Calendar.list()) do
    local ok, events = pcall(cal.upcoming, cal, 14)
    if ok and type(events) == "table" then
      for _, e in ipairs(events) do
        out[#out + 1] = { title = tostring(e.title or e.id or ""), at = tonumber(e.at), allDay = e.allDay == true }
      end
    end
  end
  table.sort(out, function(a, b) return (a.at or 0) < (b.at or 0) end)
  while #out > 20 do table.remove(out) end
  return { events = out }
end

local function shoppingList(name)
  local p = shopping()
  if not p then return { missing = true } end
  local items, err
  if name == "" then
    local lists = p:lists()
    name = lists and lists[1] and lists[1].name or ""
  end
  items, err = p:items(name ~= "" and name or nil)
  if not items then return { error = tostring(err) } end
  local out = {}
  for _, it in ipairs(items) do
    if not it.done and #out < 50 then out[#out + 1] = { id = tostring(it.id), label = it.label, qty = it.qty } end
  end
  return { name = name, items = out }
end

local function safe(fn, ...)
  local ok, r = pcall(fn, ...)
  if ok then return r end
  return { error = tostring(r) }
end

post("/dashboard/pro/api/extra", function(data)
  local out = {}
  if data.weather == true then out.weather = safe(weather) end
  if data.calendar == true then out.calendar = safe(agenda) end
  if type(data.shopping) == "table" then
    out.shopping = {}
    for i, name in ipairs(data.shopping) do
      if i <= 6 and type(name) == "string" then out.shopping["l:" .. name] = safe(shoppingList, name) end
    end
  end
  return json(out)
end)

-- Co dają pluginy: dashboardy vCLU (także pluginów), pogoda, listy zakupów, kalendarz
local function content()
  local out = { dashboards = {} }
  if Dashboard and Dashboard.API and Dashboard.API.list then
    local ok, raw = pcall(Dashboard.API.list)
    local list = ok and type(raw) == "string" and JSON:decode(raw)
    if type(list) == "table" then
      for _, d in ipairs(list) do
        out.dashboards[#out.dashboards + 1] = { id = tostring(d.id), name = tostring(d.name or d.id),
          plugin = type(d.plugin) == "string" and d.plugin or nil, auth = tostring(d.auth or "") }
      end
    end
  end
  out.weather = Plugin.getPlugin("@vclu/weather") ~= nil
  local p = shopping()
  if p then
    local names = {}
    local ok, lists = pcall(p.lists, p)
    if ok and type(lists) == "table" then
      for _, l in ipairs(lists) do names[#names + 1] = tostring(l.name) end
    end
    out.shopping = names
  end
  out.calendar = Calendar ~= nil and Calendar.list ~= nil and #Calendar.list() > 0
  local fg = Plugin.getPlugin("@vclu/frigate")
  if fg and type(fg.getCameras) == "function" and type(fg.getSnapshotUrl) == "function" then
    local cams = {}
    for name in pairs(fg:getCameras() or {}) do
      local ok, url = pcall(fg.getSnapshotUrl, fg, name)
      if ok and type(url) == "string" and url:match("^https?://") then cams[#cams + 1] = { name = tostring(name), url = url } end
    end
    table.sort(cams, function(a, b) return a.name < b.name end)
    if #cams > 0 then out.cameras = cams end
  end
  return out
end

post("/dashboard/pro/api/plugins", function() return json(safe(content)) end)

post("/dashboard/pro/api/shop", function(data)
  local p = shopping()
  if not p then return text(404, "Brak pluginu Lista zakupów") end
  local list = type(data.list) == "string" and data.list ~= "" and data.list or nil
  local ok, result, err
  if type(data.add) == "string" and data.add ~= "" and #data.add <= 200 then
    ok, result, err = pcall(p.add, p, data.add, list)
  elseif type(data.done) == "string" then
    ok, result, err = pcall(p.setDone, p, data.done, true)
  else
    return text(400, "Złe dane")
  end
  if not ok then return failed("zakupy", "lista", result) end
  if not result then return text(400, tostring(err)) end
  return json({ ok = true })
end)

local function str(v, max)
  if type(v) == "string" and v ~= "" and #v <= max then return v end
end
local function num(v, min, max)
  if within(v, min, max) then return v end
end

local function cleanItem(it)
  if type(it) ~= "table" then return nil end
  local kind = (KINDS[it.kind] or CARDS[it.kind]) and it.kind or nil
  local path = str(it.path, 200)
  if not path and not CARDS[kind] then return nil end
  local url = str(it.url, 500)
  if url and not url:match("^https?://") then url = nil end
  local paths
  if type(it.paths) == "table" then
    paths = {}
    for _, p in ipairs(it.paths) do
      if #paths < 100 and str(p, 200) then paths[#paths + 1] = p end
    end
    if #paths == 0 then paths = nil end
  end
  local pic = num(it.pic, 1, MAX_PICS)
  if pic then pic = math.floor(pic) end
  return {
    path = path, kind = kind, url = url, paths = paths,
    pic = pic, tile = it.tile == true or nil, w = num(it.w, 4, 100), h = num(it.h, 4, 100),
    x = num(it.x, 0, 100) or 50, y = num(it.y, 0, 100) or 50,
    label = str(it.label, 160), icon = str(it.icon, 16), text = str(it.text, 600),
    area = str(it.area, 120), list = str(it.list, 120),
    dash = type(it.dash) == "string" and #it.dash <= 80 and it.dash:match("^[%w_%-%.]+$") or nil,
    port = num(it.port, 1, 65535),
    color = type(it.color) == "string" and it.color:match("^#%x%x%x%x%x%x$") and it.color or nil,
    alpha = num(it.alpha, 0, 100), scale = num(it.scale, 0.5, 4),
    shape = SHAPES[it.shape] and it.shape or nil,
    hold = it.hold == true or nil, gf = it.gf == true or nil, side = it.side == true or nil,
    vis = VIS[it.vis] and it.vis or nil, vval = num(it.vval, -1e9, 1e9), vpath = str(it.vpath, 200),
    min = num(it.min, -1e9, 1e9), max = num(it.max, -1e9, 1e9),
    hi = num(it.hi, -1e9, 1e9), lo = num(it.lo, -1e9, 1e9),
    view = num(it.view, 1, MAX_VIEWS),
    wide = num(it.wide, 1, 3),
    alert = ALERTS[it.alert] and it.alert or nil, aval = num(it.aval, -1e9, 1e9),
    from = type(it.from) == "string" and it.from:match("^%d%d:%d%d$") or nil,
    to = type(it.to) == "string" and it.to:match("^%d%d:%d%d$") or nil,
    screen = SCREENS[it.screen] and it.screen or nil,
    range = RANGES[it.range] and it.range or nil,
    scene = num(it.scene, 1, 100000),
  }
end

route("/dashboard/pro/api/layout", "GET,POST", function(req)
  if req.method == "GET" then
    local t = layout:toTable()
    return json({ views = t.views, theme = t.theme })
  end
  if not ours(req) then return text(403, "Odrzucone") end
  local locked = editRefused(req)
  if locked then return locked end
  local data = JSON:decode(req.body)
  if type(data) ~= "table" or type(data.views) ~= "table" then return text(400, "Złe dane") end
  local views, used = {}, {}
  for _, v in ipairs(data.views) do
    local id = type(v) == "table" and v.id
    if type(id) == "number" and photos[id] and not used[id] and type(v.items) == "table" then
      used[id] = true
      local items = {}
      for _, it in ipairs(v.items) do
        local c = #items < MAX_ITEMS and cleanItem(it)
        if c then items[#items + 1] = c end
      end
      local badgeSet, badgePaths, sideShow
      if type(v.sideShow) == "table" then
        sideShow = {}
        for _, b in ipairs(v.sideShow) do
          if #sideShow < 5 and SIDESHOW[b] then sideShow[#sideShow + 1] = b end
        end
      end
      if type(v.badgeSet) == "table" then
        badgeSet = {}
        for _, b in ipairs(v.badgeSet) do
          if #badgeSet < 4 and BADGES[b] then badgeSet[#badgeSet + 1] = b end
        end
      end
      if type(v.badgePaths) == "table" then
        badgePaths = {}
        for _, p in ipairs(v.badgePaths) do
          if #badgePaths < 10 and str(p, 200) then badgePaths[#badgePaths + 1] = p end
        end
        if #badgePaths == 0 then badgePaths = nil end
      end
      views[#views + 1] = { id = id, cols = num(v.cols, 1, 6), badgeSet = badgeSet, badgePaths = badgePaths, name = str(v.name, 120) or ("Widok " .. id), icon = str(v.icon, 16),
                            type = v.type == "grid" and "grid" or nil, badges = v.badges == true or nil,
                            controls = v.controls == true or nil,
                            side = v.side == true or nil, sideShow = sideShow,
                            items = items }
    end
  end
  if #views == 0 then return text(400, "Złe dane") end
  if #JSON:encode(views) > 600000 then return text(413, "Za dużo kart: usuń część") end
  layout.views = views
  layout.theme = THEMES[data.theme] and data.theme or nil
  layout.items = nil
  layout:save()
  for i = 1, MAX_VIEWS do
    if not used[i] and photos[i].data ~= "" then photos[i].data = ""; photos[i]:save() end
  end
  -- zdjęcia kafelków, których żadna karta już nie używa, zwalniają pamięć
  local usedPics = {}
  for _, v in ipairs(views) do
    for _, it in ipairs(v.items) do
      if it.pic then usedPics[it.pic] = true end
    end
  end
  for i = 1, MAX_PICS do
    if not usedPics[i] and pics[i].data ~= "" then pics[i].data = ""; pics[i]:save() end
  end
  return json({ ok = true })
end)

for i = 1, MAX_VIEWS do
  route("/dashboard/pro/api/photo/" .. i, "GET,POST", function(req)
    if req.method == "GET" then
      local d = photos[i].data
      if d == "" and st.look.photo then d = st.look.photo end
      return json({ photo = d })
    end
    if not ours(req) then return text(403, "Odrzucone") end
    local locked = editRefused(req)
    if locked then return locked end
    local d = req.body or ""
    if d:sub(1, 23) ~= "data:image/jpeg;base64," or #d > 450000 then return text(400, "Złe zdjęcie") end
    photos[i].data = d
    photos[i]:save()
    return json({ ok = true })
  end)
end

-- Zdjęcia kafelków pokoi
for i = 1, MAX_PICS do
  route("/dashboard/pro/api/pic/" .. i, "GET,POST", function(req)
    if req.method == "GET" then return json({ photo = pics[i].data }) end
    if not ours(req) then return text(403, "Odrzucone") end
    local locked = editRefused(req)
    if locked then return locked end
    local d = req.body or ""
    if d:sub(1, 23) ~= "data:image/jpeg;base64," or #d > 250000 then return text(400, "Złe zdjęcie") end
    pics[i].data = d
    pics[i]:save()
    return json({ ok = true })
  end)
end

-- Zdjęcia wygaszacza (puste ciało = usuń)
local savers = {}
for i = 1, MAX_SAVERS do
  savers[i] = persist("dashpro_saver_" .. i, { data = "" })
  route("/dashboard/pro/api/saver/" .. i, "GET,POST", function(req)
    if req.method == "GET" then return json({ photo = savers[i].data }) end
    if not ours(req) then return text(403, "Odrzucone") end
    local locked = editRefused(req)
    if locked then return locked end
    local d = req.body or ""
    if d ~= "" and (d:sub(1, 23) ~= "data:image/jpeg;base64," or #d > 450000) then return text(400, "Złe zdjęcie") end
    savers[i].data = d
    savers[i]:save()
    return json({ ok = true })
  end)
end

-- Jednorazowe przejęcie układu, zdjęć, scen, planów i statystyk z pluginu www dash (stare klucze zostają nietknięte)
local function adoptOld()
  if layout.adopted then return end
  layout.adopted = true
  local function old(key)
    local ok, p = pcall(persist, key, {})
    if ok and p then
      local ok2, t = pcall(p.toTable, p)
      if ok2 and type(t) == "table" and next(t) then return t end
    end
  end
  local lay = old("wwwdash_layout")
  local nViews, nItems = 0, 0
  for _ in ipairs(layout.views or {}) do nViews = nViews + 1 end
  if layout.views and layout.views[1] then for _ in ipairs(layout.views[1].items or {}) do nItems = nItems + 1 end end
  local fresh = nViews == 1 and nItems == 0
  if lay and fresh and type(lay.views) == "table" and lay.views[1] then
    for k, v in pairs(lay) do layout[k] = v end
    layout.adopted = true
    Logger:getShared():info("[Pro] Przejęto układ z www dash")
  end
  layout:save()
  local function copyData(list, prefix, first)
    for i, p in ipairs(list) do
      if p.data == "" then
        local t = old(i == 1 and first or (prefix .. i))
        if t and type(t.data) == "string" and t.data ~= "" then p.data = t.data; p:save() end
      end
    end
  end
  copyData(photos, "wwwdash_photo_", "wwwdash_photo")
  copyData(pics, "wwwdash_pic_", "wwwdash_pic_1")
  copyData(savers, "wwwdash_saver_", "wwwdash_saver_1")
  local s = old("wwwdash_stats")
  if s and next(stats.paths or {}) == nil then stats.paths = s.paths; stats:save() end
end
if not pcall(adoptOld) then Logger:getShared():warn("[Pro] Nie udało się przejąć danych z www dash") end

-- Kafelek na liście Dashboardów: adres vCLU wykryty automatycznie
local own = Plugin.getPlugin("@vonxavier/dashboard-pro")
if own then
  local ok, err = pcall(function() own:setAddress(__vclu_ip) end)
  if not ok then Logger:getShared():warn("[WWW] adres dla listy Dashboardów: " .. tostring(err)) end
end

Logger:getShared():info("[Pro] Dashboard " .. VERSION .. ": port " .. PORT .. " /dashboard/pro")
end

if CFG.app then
  local ok, err = pcall(startApp)
  if not ok then Logger:getShared():warn("dashboard-pro: aplikacja: " .. tostring(err)) end
end
if CFG.web then
  local ok, err = pcall(startWeb)
  if not ok then Logger:getShared():warn("dashboard-pro: strona www: " .. tostring(err)) end
end
]===]

local function q(s) return string.format("%q", tostring(s or "")) end

local function list(csv)
  local out = {}
  for raw in tostring(csv or ""):gmatch("[^,]+") do
    local part = raw:gsub("^%s+", ""):gsub("%s+$", "")
    if part ~= "" then out[#out + 1] = q(part) end
  end
  return "{ " .. table.concat(out, ", ") .. " }"
end

local function bool(v, default)
  if v == nil then return default end
  return v == true
end

local function pinValue(v)
  v = tostring(v or "")
  return v:match("^%d%d%d%d$") and q(v) or "nil"
end

local function textValue(v)
  v = tostring(v or "")
  return v ~= "" and q(v) or "nil"
end

plugin:moduleCode(function(cfg)
  cfg = cfg or {}
  local port = math.floor(tonumber(cfg.port) or 8081)
  if port < 1024 or port > 65535 then port = 8081 end
  local sensitive = bool(cfg.hideSensitive, true)
      and list(cfg.sensitiveWords or "BRAMA,GARAZ,ALARM,ZAMEK,DRZWI") or "{}"
  -- PIN, który nie ma 4 cyfr, jest pomijany: moduł mówi o tym w logu przy każdym starcie
  local warn = {}
  for key, what in pairs({ viewPin = "widoku", editPin = "edytora" }) do
    local v = tostring(cfg[key] or "")
    if v ~= "" and pinValue(v) == "nil" then
      warn[#warn + 1] = 'Logger:getShared():warn(' .. q("dashboard-pro: PIN " .. what
        .. " musi mieć 4 cyfry, pominięty") .. ')'
    end
  end
  table.sort(warn)
  local values = {
    PORT      = tostring(port),
    VERSION   = VERSION,
    APP       = tostring(bool(cfg.appEnabled, true)),
    WEB       = tostring(bool(cfg.webEnabled, true)),
    ADDRESS   = textValue(host(cfg.address)),
    GRAFANA   = textValue(origin(cfg.grafana)),
    TITLE     = q((cfg.title and cfg.title ~= "") and cfg.title or "Dom"),
    COLUMNS   = tostring(math.floor(tonumber(cfg.columns) or 3)),
    POLL      = tostring(math.floor(tonumber(cfg.poll) or 5)),
    REMOTE    = tostring(bool(cfg.remote, true)),
    LOGIN     = tostring(bool(cfg.viewLogin, true)),
    WARN      = table.concat(warn, "\n"),
    PIN       = pinValue(cfg.viewPin),
    ROLES     = textValue(cfg.viewRoles),
    EDITPIN   = pinValue(cfg.editPin),
    EDITROLES = textValue(cfg.editRoles),
    SENSORS   = tostring(bool(cfg.showSensors, true)),
    CAMREMOTE = tostring(bool(cfg.camerasRemote, false)),
    SENSITIVE = sensitive,
    HIDE      = list(cfg.hide),
    READONLY  = list(cfg.readonly),
  }
  local code = TEMPLATE:gsub("@@(%u+)@@", function(k) return values[k] end)
  return code
end)

return plugin
