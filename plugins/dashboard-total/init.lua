-- @vonxavier/dashboard-total (Plugin API 2)
-- Kreator generuje moduł: natywny dashboard vCLU "dashtotal" (zakładki, czipy, pokoje, sceny, plany,
-- energia, wykresy, plan domu) + edytor "dashtotal_cfg" w aplikacji vclu.
-- Poprawki z telefonu są zapisywane osobno (persist), klucz = ścieżka obiektu.

local plugin = Plugin:new("dashboard-total", {
  name = "Dashboard Total",
  version = "0.6.0"
})

local TEMPLATE = [==[
-- Dashboardy: "dashtotal" (widok) i "dashtotal_cfg" (edycja w aplikacji vclu).
local CFG = {
  title     = @@TITLE@@,
  columns   = @@COLUMNS@@,
  poll      = @@POLL@@,
  remote    = @@REMOTE@@,
  login     = @@LOGIN@@,     -- widok bez PIN-u: logowanie do vCLU także w domu
  pin       = @@PIN@@,
  roles     = @@ROLES@@,
  editPin   = @@EDITPIN@@,
  editRoles = @@EDITROLES@@,
  securePin = @@SECUREPIN@@,  -- osobna strona Wrażliwe, tylko w domu (nil = brak strony)
  sensors   = @@SENSORS@@,
  camRemote = @@CAMREMOTE@@,  -- kamery także przez chmurę
  sensitive = @@SENSITIVE@@,
  hide      = @@HIDE@@,
  readonly  = @@READONLY@@,
}

local reg = _registry or _
if not reg or not Dashboard or not persist then
  Logger:getShared():warn("dashboard-total: brak rejestru, Dashboard albo persist")
  return
end
@@WARN@@
-- Poprawki użytkownika. Po zmianie tabeli w środku trzeba wywołać st:save().
local st = persist("dashtotal", { names = {}, groups = {}, alias = {}, hidden = {}, order = {}, sorder = {} })
-- Jednorazowy import poprawek z pluginu Auto & Edit Dashboard (jeśli były)
if not st.imported then
  pcall(function()
    local old = persist("autoedit")
    local fresh = next(st.names) == nil and next(st.groups) == nil and next(st.hidden) == nil
    if old and fresh and old.names then
      for _, key in ipairs({ "names", "groups", "alias", "hidden", "order", "sorder", "size", "icons", "sicons", "look", "pages", "page", "cams" }) do
        if type(old[key]) == "table" then
          local copy = {}
          for k, v in pairs(old[key]) do copy[k] = v end
          st[key] = copy
        end
      end
    end
  end)
  st.imported = true
  st:save()
end
-- Wygląd i dodatki (od 0.2.0; starsze zapisy ich nie mają)
if not st.look or not st.size then
  st.look = st.look or {}
  st.size = st.size or {}
  st.icons = st.icons or {}
  st.sicons = st.sicons or {}
  st.cams = st.cams or {}
  st:save()
end

-- Strony (od 0.3.0): do MAXP własnych zakładek; st.page[ścieżka] = numer strony, brak = główna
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

local THEMES = {
  { id = "morski", label = "Morski nocny", accent = "#7FD1C1", background = "#0E1A20", cardBg = "rgba(38,66,74,0.72)", text = "#EEF5F4" },
  { id = "grafit", label = "Grafit",       accent = "#8AB4F8", background = "#15171B", cardBg = "rgba(44,48,56,0.76)", text = "#F1F3F4" },
  { id = "bordo",  label = "Bordo",        accent = "#F2A58E", background = "#1C1114", cardBg = "rgba(86,36,46,0.72)", text = "#F8EDEE" },
  { id = "las",    label = "Leśny",        accent = "#A8D08D", background = "#101810", cardBg = "rgba(44,66,44,0.72)", text = "#EFF5EC" },
  { id = "jasny",  label = "Jasny",        accent = "#1E7F72", background = "#EEF2F3", cardBg = "rgba(255,255,255,0.88)", text = "#17272B" },
}
local ICONS = { "lightbulb", "lamp", "power", "plug", "fan", "droplet", "water", "fire", "thermometer-half",
  "tree", "flower1", "tv", "speaker", "car-front", "door-closed", "shield-lock", "sun", "moon-stars", "snow", "lightning-charge" }
local SIZES = { { value = "normal", label = "Zwykły" }, { value = "wide", label = "Szeroki" }, { value = "large", label = "Duży" } }

local function theme()
  local id = st.look.theme
  if id == "auto" then
    -- dzień 7:00-19:00 jasny, poza tym nocny
    local h = tonumber(os.date("%H"))
    id = (h >= 7 and h < 19) and "jasny" or "morski"
  end
  local t = THEMES[1]
  for _, x in ipairs(THEMES) do if x.id == id then t = x end end
  return { accent = t.accent, background = t.background, cardBg = t.cardBg, text = t.text, wallpaper = st.look.wallpaper }
end

-- vCLU 1.17+ przyjmuje w :theme() funkcję i liczy ją przy każdym odświeżeniu, starsze tylko tabelę
local function themeFor()
  if st.look.theme == "auto" and Notify then return theme end
  return theme()
end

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
  -- kolor obiektu, a w jego braku kolor sekcji (od 0.4.0)
  local col = (not w.nocolor) and ((st.colors or {})[w.path] or (st.colors or {})["g:" .. groupName(w)]) or nil
  if col then opts = opts or {}; opts.color = col end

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
  elseif w.kind == "thermostat" then
    s:thermostat(id, text, icon or "thermometer-half", o, opts)
  elseif w.kind == "color" then
    s:color(id, text, icon or "palette", o, opts)
  elseif w.kind == "cover" then
    local fns = {
      getPosition = function() return o:getPosition() end,
      open  = function() o:open() end,
      close = function() o:close() end,
      stop  = function() o:stop() end,
    }
    if o.getState then fns.getState = function() return o:getState() end end
    if o.setPosition then fns.set = function(p) o:setPosition(p) end end
    -- suwak lameli 0..90°, gdy roleta je obsługuje
    if o.getTilt and o.setTilt then
      fns.getTilt = function() return o:getTilt() end
      fns.setTilt = function(t) o:setTilt(t) end
    end
    s:cover(id, text, icon or "arrows-expand", fns, opts)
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

-- Strona Wrażliwe istnieje, gdy jest jej PIN i jakieś słowa wrażliwe
local function secureOn() return CFG.securePin ~= nil and #CFG.sensitive > 0 end
local function isSensitive(w)
  return hasMatch(CFG.sensitive, w.path .. " " .. w.name .. " " .. label(w), true)
end

-- Sekcje z obiektami jednej strony (idx = nil: główna; idx = "secure": tylko wrażliwe)
local function addSections(b, idx)
  local groups, order = layout()
  local secure = idx == "secure"
  for _, g in ipairs(order) do
    local visible = {}
    for _, w in ipairs(groups[g]) do
      local sens = secureOn() and isSensitive(w)
      local here
      if secure then here = sens else here = (not sens) and pageOf(w.path) == idx end
      if not st.hidden[w.path] and here then visible[#visible + 1] = w end
    end
    if #visible > 0 then
      local s = b:section(g, st.sicons[g] or "grid")
      for _, w in ipairs(visible) do
        local ok, err = pcall(addWidget, s, w)
        if not ok and ((st.colors or {})[w.path] or (st.colors or {})["g:" .. groupName(w)]) then
          w.nocolor = true -- ten rodzaj kafla nie przyjmuje koloru
          ok, err = pcall(addWidget, s, w)
        end
        if not ok then Logger:getShared():warn("dashboard-total: " .. w.path .. ": " .. tostring(err)) end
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

-- ===== Dashboard Total: dodatki natywne =====
st.scenes = st.scenes or {}
st.plans = st.plans or {}
st.energy = st.energy or {}
st.mets = st.mets or {}
st.colors = st.colors or {}
st.chips = st.chips or {}

local function log(msg) Logger:getShared():warn("dashboard-total: " .. tostring(msg)) end

local function getPlugin(id)
  if not Plugin or not Plugin.getPlugin then return nil end
  local ok, p = pcall(Plugin.getPlugin, id)
  if ok and p then return p end
end

-- Obiekty wystawione przez expose(): ścieżka, typ, nazwa, obszar
local function exposedList()
  local out = {}
  if not ExposedObjects or not ExposedObjects.list then return out end
  local ok, map = pcall(function() return ExposedObjects:list() end)
  if not ok or type(map) ~= "table" then return out end
  for path, h in pairs(map) do
    pcall(function()
      local opt = type(h.options) == "table" and h.options or {}
      out[#out + 1] = { path = path, type = h.type, name = opt.name or path, area = opt.area, h = h }
    end)
  end
  table.sort(out, function(a, b) return a.path < b.path end)
  return out
end

local function valueOf(e)
  local ok, v = pcall(function() return e.h:getValue() end)
  if ok then return v end
end
local function isOn(e)
  local v = valueOf(e)
  if type(v) == "number" then return v > 0 end
  return v == true or v == "on" or v == "ON"
end

local LIGHT = { light = true, dimmer = true }
local CTRL = { light = true, dimmer = true, switch = true, fan = true }
-- sceny i plany nigdy nie ruszają zamków, bram ani obiektów z listy wrażliwych
local function controllable(e)
  return CTRL[e.type] and not hasMatch(CFG.sensitive, e.path .. " " .. tostring(e.name), true)
end
local function setState(e, v) pcall(function() e.h:setValue(v) end) end

local function areasOf(list)
  local seen, out = {}, {}
  for _, e in ipairs(list) do
    if type(e.area) == "string" and e.area ~= "" and not seen[e.area] then
      seen[e.area] = true
      out[#out + 1] = e.area
    end
  end
  table.sort(out)
  return out
end

local function lightsOff(area)
  local n = 0
  for _, e in ipairs(exposedList()) do
    if LIGHT[e.type] and controllable(e) and (not area or e.area == area) and isOn(e) then
      setState(e, e.type == "dimmer" and 0 or false)
      n = n + 1
    end
  end
  return n
end

-- ----- Sceny -----
local function captureScene(name, area)
  local items, n = {}, 0
  for _, e in ipairs(exposedList()) do
    if controllable(e) and (not area or e.area == area) then
      local v = valueOf(e)
      if v ~= nil then
        if e.type == "dimmer" then items[e.path] = tonumber(v) or 0
        else items[e.path] = (v == true or (type(v) == "number" and v > 0)) end
        n = n + 1
      end
    end
  end
  if n == 0 then return false, "Brak świateł i włączników do zapisania" end
  for _, sc in ipairs(st.scenes) do
    if sc.name == name then sc.items, sc.area = items, area; st:save(); return end
  end
  if #st.scenes >= 12 then return false, "Maksymalnie 12 scen" end
  st.scenes[#st.scenes + 1] = { name = name, area = area, items = items }
  st:save()
end

local function applyScene(sc)
  local by = {}
  for _, e in ipairs(exposedList()) do by[e.path] = e end
  for path, v in pairs(sc.items or {}) do
    local e = by[path]
    if e and controllable(e) then setState(e, v) end
  end
end

local function sceneByName(name)
  for _, sc in ipairs(st.scenes) do if sc.name == name then return sc end end
end

-- ----- Plany (godzina + dni -> scena) -----
local DAYS = {
  { value = "1234567", label = "Codziennie" },
  { value = "12345", label = "Pon-Pt" },
  { value = "67", label = "Weekend" },
}
local function dayLabel(d)
  for _, x in ipairs(DAYS) do if x.value == d then return x.label end end
  return d
end

local function localNow()
  if datetime then return datetime.now() end
  local t = os.date("*t")
  return { year = t.year, month = t.month, day = t.day, hour = t.hour, minute = t.min,
           weekday = (t.wday + 5) % 7 + 1 } -- 1 = poniedziałek
end

local ran = {}
local function runPlans()
  local now = localNow()
  local time = string.format("%02d:%02d", now.hour, now.minute)
  local key = string.format("%d-%d-%d %s", now.year, now.month, now.day, time)
  for i, plan in ipairs(st.plans) do
    local today = tostring(plan.days or ""):find(tostring(now.weekday), 1, true)
    local id = tostring(i) .. plan.time .. tostring(plan.scene)
    if plan.enabled ~= false and plan.time == time and today and ran[id] ~= key then
      ran[id] = key
      if plan.scene == "*lights_off*" then
        lightsOff(nil)
      else
        local sc = sceneByName(plan.scene)
        if sc then applyScene(sc) end
      end
    end
  end
end
if setInterval then setInterval(function() pcall(runPlans) end, 20000) end

-- ----- Energia i wykresy -----
local function numeric(e)
  return type(valueOf(e)) == "number"
end
local function readPath(path)
  return function()
    if not ExposedObjects then return nil end
    local h = ExposedObjects:get(path)
    if not h then return nil end
    return tonumber(h:getValue())
  end
end
local function metricId(path) return "dashtotal:" .. slug(path) end
local function registerMetric(path)
  if not metric then return end
  pcall(metric, metricId(path), readPath(path), { unit = "", interval = 60 })
end
for _, path in ipairs(st.mets) do registerMetric(path) end

local ENERGY_ROLES = {
  { value = "pv", label = "Fotowoltaika (W)" },
  { value = "grid", label = "Sieć (W, + pobór)" },
  { value = "battery", label = "Bateria (W, + ładowanie)" },
  { value = "batterySoc", label = "Bateria (% naładowania)" },
  { value = "home", label = "Zużycie domu (W)" },
}

-- ----- Wspólny początek dashboardu -----
local function base(b, name, icon, columns, poll)
  b:name(name):icon(icon):columns(columns or CFG.columns):poll(poll or 3)
  access(b, CFG.pin, CFG.roles, CFG.login)
  b:theme(themeFor()):tabGroup("dashtotal"):width("full")
end

-- ----- Czipy w nagłówku -----
local function addChips(b)
  local hd = b:header()
  hd:chip("dt_lights", "lightbulb", function()
    local n = 0
    for _, e in ipairs(exposedList()) do
      if LIGHT[e.type] and isOn(e) then n = n + 1 end
    end
    if n == 0 then return nil end
    return n .. " św."
  end)
  hd:chip("dt_temp", "thermometer-half", function()
    local sum, n = 0, 0
    for _, e in ipairs(exposedList()) do
      if e.type == "temperature" then
        local v = valueOf(e)
        if type(v) == "number" then sum, n = sum + v, n + 1 end
      end
    end
    if n == 0 then return nil end
    return string.format("%.1f °C", sum / n)
  end)
  hd:chip("dt_presence", "people", function()
    local names, any = {}, false
    for _, e in ipairs(exposedList()) do
      if e.type == "occupancy" then
        any = true
        if isOn(e) then names[#names + 1] = e.name end
      end
    end
    if not any then return nil end
    if #names == 0 then return "Nikogo w domu" end
    return table.concat(names, ", ")
  end)
end

-- Własne czipy (od 0.4.0): odczyt jednego typu w obszarze albo w całym domu, kolor według progów
local CHIP_UNITS = { temperature = "°C", humidity = "%" }
local function chipValue(c)
  local vals = {}
  for _, e in ipairs(exposedList()) do
    if e.type == c.type and (not c.area or e.area == c.area) then
      local v = valueOf(e)
      if type(v) == "number" then vals[#vals + 1] = v end
    end
  end
  if #vals == 0 then return nil end
  local r = vals[1]
  if c.agg == "max" then for _, v in ipairs(vals) do if v > r then r = v end end
  elseif c.agg == "min" then for _, v in ipairs(vals) do if v < r then r = v end end
  else
    r = 0
    for _, v in ipairs(vals) do r = r + v end
    r = r / #vals
  end
  return r
end
local function addCustomChips(b)
  if #st.chips == 0 then return end
  local hd = b:header()
  for i, c in ipairs(st.chips) do
    hd:chip("dt_c" .. i, c.icon or "thermometer-half", function()
      local v = chipValue(c)
      if v == nil then return nil end
      local color
      if c.lo and v < c.lo then color = "info"
      elseif c.hi and v > c.hi then color = "danger"
      elseif c.lo or c.hi then color = "success" end
      local unit = CHIP_UNITS[c.type] or ""
      return { text = (c.name and c.name ~= "" and (c.name .. " ") or "") .. string.format("%.1f", v) .. (unit ~= "" and (" " .. unit) or ""),
        color = color }
    end)
  end
end

-- ----- Dodatki na stronie głównej -----
local function addExtras(b)
  if st.look.noExtras then return end
  local hist = getPlugin("@vonxavier/historia")
  if hist and hist.grafanaUrl then
    local ok, url = pcall(function() return hist:grafanaUrl() end)
    if ok and type(url) == "string" and url ~= "" then
      local s = b:section("Historia", "graph-up", { columns = 1 })
      s:link("dt_grafana", "Grafana: historia i wykresy", "graph-up", url)
    end
  end
  if Calendar and Calendar.list then
    local ok, cals = pcall(Calendar.list)
    if ok and type(cals) == "table" and #cals > 0 then
      local s = b:section("Kalendarz", "calendar3", { columns = 1 })
      for _, c in ipairs(cals) do
        local id, name = type(c) == "table" and (c.id or c.name) or c, type(c) == "table" and (c.name or c.id) or c
        pcall(s.calendar, s, "cal_" .. slug(id), tostring(name), id, { view = "month" })
      end
    end
  end
  local fr = getPlugin("@vclu/frigate")
  if fr and fr.getCameras and fr.getSnapshotUrl then
    local ok, cams = pcall(function() return fr:getCameras() end)
    if ok and type(cams) == "table" then
      local names = {}
      for name in pairs(cams) do names[#names + 1] = tostring(name) end
      table.sort(names)
      if #names > 0 then
        local s = b:section("Frigate", "camera-video", { columns = 2 })
        for _, name in ipairs(names) do
          pcall(function()
            s:image("frigate_" .. slug(name), name, fr:getSnapshotUrl(name, { h = 300 }),
              { refresh = 5, height = 150, remote = false })
          end)
        end
      end
    end
  end
end

-- ----- Strony dodatkowe -----
local function pageRooms(b)
  base(b, "Pokoje", "door-open", CFG.columns, 3)
  local areas = areasOf(exposedList())
  if #areas == 0 then
    local s = b:section("Pokoje", "door-open")
    s:status("dt_noareas", "Brak obiektów z obszarem", "info-circle", function() return "Przypisz obszar w expose()" end, "")
    return
  end
  local s = b:section("Pokoje", "door-open")
  for _, area in ipairs(areas) do
    local ok, err = pcall(s.room, s, "room_" .. slug(area), area, {})
    if not ok then log("pokój " .. area .. ": " .. tostring(err)) end
  end
  local q = b:section("Szybkie akcje", "lightning", { columns = CFG.columns })
  for _, area in ipairs(areas) do
    q:button("off_" .. slug(area), "Zgaś: " .. area, "lightbulb-off", function() lightsOff(area) end)
  end
end

local function pageScenes(b)
  base(b, "Sceny", "stars", CFG.columns, 3)
  local s = b:section("Sceny", "stars")
  s:button("dt_alloff", "Zgaś wszystkie światła", "lightbulb-off", function() lightsOff(nil) end,
    { confirm = "Zgasić wszystkie światła w domu?" })
  for i, sc in ipairs(st.scenes) do
    local name = sc.name
    s:button("scene_" .. i, name, "play-circle", function() applyScene(sc) end)
  end
  if #st.scenes == 0 then
    s:status("dt_noscenes", "Brak scen", "info-circle", function() return "Zapisz scenę w zakładce Układ" end, "")
  end
  if #st.plans > 0 then
    local p = b:section("Plany", "alarm", { columns = 1 })
    for i, plan in ipairs(st.plans) do
      local what = plan.scene == "*lights_off*" and "Zgaś światła" or tostring(plan.scene)
      p:status("plan_" .. i, plan.time .. "  " .. what, "alarm", function()
        return dayLabel(plan.days) .. (plan.enabled == false and " (wyłączony)" or "")
      end, "")
    end
  end
end

local function pageEnergy(b)
  base(b, "Energia", "lightning-charge", 2, 5)
  local s = b:section("Przepływ energii", "lightning-charge", { columns = 1 })
  local o, any = { unit = "W" }, false
  for _, r in ipairs(ENERGY_ROLES) do
    local path = st.energy[r.value]
    if path then o[r.value] = readPath(path); any = true end
  end
  if not any then
    s:status("dt_noenergy", "Nie wybrano liczników", "info-circle", function() return "Wybierz w zakładce Układ" end, "")
    return
  end
  local ok, err = pcall(s.energy, s, "dt_energy", "Energia", o)
  if not ok then log("energia: " .. tostring(err)) end
end

local function pageCharts(b)
  base(b, "Wykresy", "graph-up", 2, 10)
  local s = b:section("Wykresy", "graph-up")
  if #st.mets == 0 then
    s:status("dt_nocharts", "Brak wykresów", "info-circle", function() return "Dodaj w zakładce Układ" end, "")
    return
  end
  local names = {}
  for _, e in ipairs(exposedList()) do names[e.path] = e.name end
  for _, path in ipairs(st.mets) do
    local ok, err = pcall(s.chart, s, "ch_" .. slug(path), names[path] or path, metricId(path),
      { range = "24h", ranges = { "2h", "24h", "7d" } })
    if not ok then log("wykres " .. path .. ": " .. tostring(err)) end
  end
end

-- Plan domu: kafelki pokoi (świeci się, gdy w pokoju jest włączone światło); stuknięcie przełącza światła pokoju
local function pageHouse(b)
  base(b, "Plan domu", "house-door", 1, 3)
  local areas = areasOf(exposedList())
  local s = b:section("Plan domu", "house-door", { columns = 1 })
  if #areas == 0 then
    s:status("dt_nohouse", "Brak obszarów", "info-circle", function() return "Przypisz obszar w expose()" end, "")
    return
  end
  if #areas > 12 then for i = #areas, 13, -1 do areas[i] = nil end end
  local cols = 3
  local rows = math.ceil(#areas / cols)
  local cw, ch, gap = 120, 70, 8
  local W, H = cols * (cw + gap) + gap, rows * (ch + gap) + gap
  local ok, err = pcall(function()
    s:scene("dt_house", "Plan domu", function(sc)
      sc:size(W, H)
      for i, area in ipairs(areas) do
        local x = gap + ((i - 1) % cols) * (cw + gap)
        local y = gap + math.floor((i - 1) / cols) * (ch + gap)
        sc:rect{ x = x, y = y, w = cw, h = ch, r = 10,
          fill = Draw.bind("r" .. i, { map = { [true] = "$accent", [false] = "$raised" } }),
          tap = { action = "room", arg = i, label = area } }
        sc:text{ x = x + cw / 2, y = y + 26, text = area, size = 14, weight = 600, align = "center",
          maxW = cw - 12, fill = "$text" }
        sc:text{ x = x + cw / 2, y = y + 50, text = Draw.bind("t" .. i), size = 13, align = "center", fill = "$text2" }
      end
    end, {
      values = function()
        local v, list = {}, exposedList()
        for i, area in ipairs(areas) do
          local on, sum, n = false, 0, 0
          for _, e in ipairs(list) do
            if e.area == area then
              if LIGHT[e.type] and isOn(e) then on = true end
              if e.type == "temperature" then
                local x = valueOf(e)
                if type(x) == "number" then sum, n = sum + x, n + 1 end
              end
            end
          end
          v["r" .. i] = on
          v["t" .. i] = n > 0 and string.format("%.1f °C", sum / n) or ""
        end
        return v
      end,
      actions = { room = function(i)
        local area = areas[tonumber(i)]
        if not area then return end
        local anyOn = false
        local list = exposedList()
        for _, e in ipairs(list) do
          if e.area == area and LIGHT[e.type] and controllable(e) and isOn(e) then anyOn = true end
        end
        for _, e in ipairs(list) do
          if e.area == area and LIGHT[e.type] and controllable(e) then
            setState(e, e.type == "dimmer" and (anyOn and 0 or 100) or (not anyOn))
          end
        end
      end },
    })
  end)
  if not ok then log("plan domu: " .. tostring(err)) end
end

local EXTRA_PAGES = {
  { id = "rooms", fn = pageRooms, title = "Pokoje", icon = "door-open" },
  { id = "scenes", fn = pageScenes, title = "Sceny i plany", icon = "stars" },
  { id = "energy", fn = pageEnergy, title = "Energia", icon = "lightning-charge" },
  { id = "charts", fn = pageCharts, title = "Wykresy", icon = "graph-up" },
  { id = "house", fn = pageHouse, title = "Plan domu", icon = "house-door" },
}
-- Zakładka pojawia się, gdy jest co pokazać, i znika po wyłączeniu w edytorze (st.look.off[id])
local function pageOn(id)
  if st.look.off and st.look.off[id] then return false end
  if id == "scenes" then return #st.scenes > 0 or #st.plans > 0 end
  if id == "energy" then return next(st.energy) ~= nil end
  if id == "charts" then return #st.mets > 0 end
  return #areasOf(exposedList()) > 0 -- rooms, house
end
for _, p in ipairs(EXTRA_PAGES) do
  Dashboard.dynamic("dashtotal_" .. p.id, function(b)
    if not pageOn(p.id) then return unused(b, p.title) end
    p.fn(b)
  end)
end

-- ----- Edytor: sceny, plany, energia, wykresy, dodatki -----
local ed = { days = "1234567" }
local function labelOf(e) return e.name .. " (" .. e.path .. ")" end

local function editorScenes(b, list, areas)
  local areaOpts = { { value = "*", label = "Cały dom" } }
  for _, a in ipairs(areas) do areaOpts[#areaOpts + 1] = { value = a, label = a } end
  local sceneOpts = {}
  for _, sc in ipairs(st.scenes) do sceneOpts[#sceneOpts + 1] = { value = sc.name, label = sc.name } end

  local s = b:section("Sceny", "stars")
  s:select("sc_area", "Zakres nowej sceny", "door-open", areaOpts,
    function() return ed.area or "*" end, function(v) ed.area = v end)
  s:input("sc_add", "Zapisz obecny stan świateł jako scenę (nazwa)", "plus-circle", function(text)
    text = trim(text)
    if text == "" or #text > 30 then return false, "Nazwa 1-30 znaków" end
    return captureScene(text, ed.area ~= "*" and ed.area or nil)
  end, { maxLength = 30 })
  if #sceneOpts > 0 then
    s:select("sc_del", "Usuń scenę", "trash", sceneOpts, function() return nil end, function(v)
      for i, sc in ipairs(st.scenes) do
        if sc.name == v then table.remove(st.scenes, i); break end
      end
      for i = #st.plans, 1, -1 do
        if st.plans[i].scene == v then table.remove(st.plans, i) end
      end
      st:save()
    end)
  end

  local p = b:section("Plany (godzina i dni)", "alarm")
  local planOpts = { { value = "*lights_off*", label = "Zgaś wszystkie światła" } }
  for _, o in ipairs(sceneOpts) do planOpts[#planOpts + 1] = o end
  p:select("pl_scene", "Co uruchomić", "play-circle", planOpts,
    function() return ed.planScene end, function(v) ed.planScene = v end)
  p:select("pl_days", "Dni", "calendar-week", DAYS,
    function() return ed.days end, function(v) ed.days = v end)
  p:input("pl_add", "Dodaj plan: godzina HH:MM", "plus-circle", function(text)
    local h, m = trim(text):match("^(%d%d?):(%d%d)$")
    h, m = tonumber(h), tonumber(m)
    if not h or h > 23 or m > 59 then return false, "Format GG:MM, np. 22:30" end
    if not ed.planScene then return false, "Najpierw wybierz, co uruchomić" end
    if #st.plans >= 20 then return false, "Maksymalnie 20 planów" end
    st.plans[#st.plans + 1] = { scene = ed.planScene, time = string.format("%02d:%02d", h, m), days = ed.days, enabled = true }
    st:save()
  end, { maxLength = 5 })
  if #st.plans > 0 then
    local delOpts = {}
    for i, pl in ipairs(st.plans) do
      local what = pl.scene == "*lights_off*" and "Zgaś światła" or tostring(pl.scene)
      delOpts[#delOpts + 1] = { value = tostring(i), label = pl.time .. " " .. what .. " (" .. dayLabel(pl.days) .. ")" }
    end
    p:select("pl_del", "Usuń plan", "trash", delOpts, function() return nil end, function(v)
      table.remove(st.plans, tonumber(v) or 0)
      st:save()
    end)
  end
end

local function editorEnergy(b, list)
  local nums = {}
  for _, e in ipairs(list) do
    if numeric(e) then nums[#nums + 1] = { value = e.path, label = labelOf(e) } end
  end
  local s = b:section("Energia", "lightning-charge")
  if #nums == 0 then
    s:status("en_none", "Liczniki", "info-circle", function() return "Brak liczbowych obiektów" end, "")
    return
  end
  s:select("en_role", "Rola", "tag", ENERGY_ROLES, function() return ed.role end, function(v) ed.role = v end)
  local withNone = { { value = "-", label = "- (usuń)" } }
  for _, o in ipairs(nums) do withNone[#withNone + 1] = o end
  s:select("en_path", "Obiekt dla wybranej roli", "plug", withNone,
    function() return ed.role and st.energy[ed.role] or nil end,
    function(v)
      if not ed.role then return false, "Najpierw wybierz rolę" end
      st.energy[ed.role] = (v ~= "-") and v or nil
      st:save()
    end)

  local c = b:section("Wykresy", "graph-up")
  c:select("ch_add", "Dodaj wykres obiektu", "plus-circle", nums, function() return nil end, function(v)
    for _, p in ipairs(st.mets) do if p == v then return end end
    if #st.mets >= 40 then return false, "Maksymalnie 40 wykresów" end
    st.mets[#st.mets + 1] = v
    registerMetric(v)
    st:save()
  end)
  if #st.mets > 0 then
    local cur = {}
    for _, p in ipairs(st.mets) do cur[#cur + 1] = { value = p, label = p } end
    c:select("ch_del", "Usuń wykres", "trash", cur, function() return nil end, function(v)
      for i, p in ipairs(st.mets) do
        if p == v then table.remove(st.mets, i); break end
      end
      st:save()
    end)
  end
end

local COLORS = {
  { value = "-", label = "- (domyślny)" }, { value = "accent", label = "Akcent" },
  { value = "success", label = "Zielony" }, { value = "warning", label = "Żółty" },
  { value = "danger", label = "Czerwony" }, { value = "info", label = "Niebieski" },
  { value = "primary", label = "Główny" },
}
local function editorColors(b)
  local s = b:section("Kolory", "palette")
  local function key(kind)
    local it = current()
    if not it then return nil end
    return kind == "obj" and it.path or ("g:" .. groupName(it))
  end
  local function pick(kind)
    return function(v)
      local k = key(kind)
      if not k then return false, "Najpierw wybierz obiekt" end
      st.colors[k] = (v ~= "-") and v or nil
      st:save()
    end
  end
  local function get(kind)
    return function()
      local k = key(kind)
      if not k then return nil end
      return st.colors[k] or "-"
    end
  end
  s:select("col_obj", "Kolor wybranego obiektu", "droplet", COLORS, get("obj"), pick("obj"))
  s:select("col_grp", "Kolor całej sekcji wybranego obiektu", "palette", COLORS, get("grp"), pick("grp"))
  s:status("col_note", "Kolor", "info-circle", function() return "Działa na kaflach, które go obsługują" end, "")
end

local function editorChips(b, list, areas)
  local s = b:section("Własne czipy", "tags")
  local types, seen = {}, {}
  for _, e in ipairs(list) do
    if numeric(e) and not seen[e.type] then
      seen[e.type] = true
      types[#types + 1] = { value = e.type, label = tostring(e.type) }
    end
  end
  if #types == 0 then
    s:status("chip_none", "Czipy", "info-circle", function() return "Brak liczbowych odczytów" end, "")
    return
  end
  local areaOpts = { { value = "*", label = "Cały dom" } }
  for _, a in ipairs(areas) do areaOpts[#areaOpts + 1] = { value = a, label = a } end
  s:select("chip_type", "Rodzaj odczytu", "thermometer-half", types,
    function() return ed.chipType end, function(v) ed.chipType = v end)
  s:select("chip_area", "Obszar", "door-open", areaOpts,
    function() return ed.chipArea or "*" end, function(v) ed.chipArea = v end)
  s:select("chip_agg", "Wartość", "calculator", {
      { value = "avg", label = "Średnia" }, { value = "max", label = "Najwyższa" }, { value = "min", label = "Najniższa" } },
    function() return ed.chipAgg or "avg" end, function(v) ed.chipAgg = v end)
  local function num(k)
    return function(text)
      text = trim(text)
      if text == "" or text == "-" then ed[k] = nil; return end
      local v = tonumber((text:gsub(",", ".")))
      if not v then return false, "Podaj liczbę albo - aby usunąć próg" end
      ed[k] = v
    end
  end
  s:input("chip_lo", "Próg niski (poniżej: niebieski), - usuwa", "arrow-down", num("chipLo"), { maxLength = 8 })
  s:input("chip_hi", "Próg wysoki (powyżej: czerwony), - usuwa", "arrow-up", num("chipHi"), { maxLength = 8 })
  s:input("chip_add", "Dodaj czip (nazwa, np. Salon)", "plus-circle", function(text)
    if not ed.chipType then return false, "Najpierw wybierz rodzaj odczytu" end
    if #st.chips >= 8 then return false, "Maksymalnie 8 własnych czipów" end
    st.chips[#st.chips + 1] = { name = trim(text), type = ed.chipType, agg = ed.chipAgg or "avg",
      area = (ed.chipArea and ed.chipArea ~= "*") and ed.chipArea or nil, lo = ed.chipLo, hi = ed.chipHi }
    st:save()
  end, { maxLength = 20 })
  if #st.chips > 0 then
    local cur = {}
    for i, c in ipairs(st.chips) do
      cur[#cur + 1] = { value = tostring(i), label = (c.name ~= "" and c.name or c.type) .. " (" .. (c.area or "dom") .. ", " .. c.type .. ")" }
    end
    s:select("chip_del", "Usuń czip", "trash", cur, function() return nil end, function(v)
      table.remove(st.chips, tonumber(v) or 0)
      st:save()
    end)
  end
end

-- Przenoszenie wielu obiektów: lista z zaznaczaniem
ed.sel = {}
local function selCount()
  local n = 0
  for _ in pairs(ed.sel) do n = n + 1 end
  return n
end
local function editorMove(b)
  local _, order = layout()
  local sections, filter = {}, { { value = "*", label = "Wszystkie sekcje" } }
  for _, g in ipairs(order) do
    sections[#sections + 1] = { value = g, label = g }
    filter[#filter + 1] = { value = g, label = g }
  end
  local pageOpts = { { value = "0", label = "Główna" } }
  for i = 1, MAXP do
    if st.pages[i] then pageOpts[#pageOpts + 1] = { value = tostring(i), label = st.pages[i].name } end
  end
  local s = b:section("Przenoszenie wielu obiektów", "check2-square")
  s:select("mv_filter", "Pokaż w liście", "funnel", filter,
    function() return ed.mvFilter or "*" end, function(v) ed.mvFilter = v end)
  s:list("mv_list", "Zaznacz obiekty", function()
    local g2, o2 = layout()
    local out = {}
    for _, g in ipairs(o2) do
      if not ed.mvFilter or ed.mvFilter == "*" or ed.mvFilter == g then
        for _, it in ipairs(g2[g]) do
          out[#out + 1] = { id = it.path, label = label(it), note = g .. (st.hidden[it.path] and " (ukryty)" or ""),
            done = ed.sel[it.path] == true }
        end
      end
    end
    return out
  end, { onToggle = function(id, done) ed.sel[id] = done or nil end, maxItems = 1000, icon = "check2-square" })
  s:status("mv_count", "Zaznaczono", "check2-square", function() return selCount() end, "")
  local function each(fn)
    if selCount() == 0 then return false, "Najpierw zaznacz obiekty na liście" end
    for path in pairs(ed.sel) do fn(path) end
    ed.sel = {}
    st:save()
  end
  local function toSection(name)
    return each(function(path)
      st.groups[path] = name
      st.alias[name] = nil
      st.order[path] = nil
    end)
  end
  s:select("mv_section", "Przenieś zaznaczone do sekcji", "folder-symlink", sections,
    function() return nil end, function(v) return toSection(v) end)
  s:input("mv_new", "Przenieś zaznaczone do nowej sekcji", "folder-plus", function(text)
    text = trim(text)
    if text == "" then return false, "Wpisz nazwę sekcji" end
    return toSection(text)
  end, { maxLength = 40 })
  s:select("mv_page", "Przenieś zaznaczone na stronę", "box-arrow-right", pageOpts,
    function() return nil end, function(v)
      return each(function(path)
        local n = tonumber(v)
        st.page[path] = (n and n > 0 and st.pages[n]) and n or nil
      end)
    end)
  s:button("mv_hide", "Ukryj zaznaczone", "eye-slash", function() return each(function(path) st.hidden[path] = true end) end)
  s:button("mv_show", "Pokaż zaznaczone", "eye", function() return each(function(path) st.hidden[path] = nil end) end)
  s:button("mv_clear", "Wyczyść zaznaczenie", "x-circle", function() ed.sel = {} end)
end

local function editorExtras(b)
  local list = exposedList()
  local areas = areasOf(list)
  for _, fn in ipairs({ editorScenes, editorEnergy, editorColors, editorChips, editorMove }) do
    local ok, err = pcall(fn, b, list, areas)
    if not ok then log("edytor: " .. tostring(err)) end
  end
  local a = b:section("Zakładki dodatkowe", "layout-text-window")
  for _, p in ipairs(EXTRA_PAGES) do
    a:toggle("pg_" .. p.id, p.title, p.icon,
      function() return not (st.look.off and st.look.off[p.id]) end,
      function(on)
        st.look.off = st.look.off or {}
        st.look.off[p.id] = (not on) or nil
        st:save()
      end)
  end
  a:toggle("pg_extras", "Dodatki na głównej (kalendarz, Frigate, Grafana)", "puzzle",
    function() return not st.look.noExtras end,
    function(on) st.look.noExtras = (not on) or nil; st:save() end)
  a:toggle("pg_chips", "Czipy w nagłówku", "tags",
    function() return not st.look.noChips end,
    function(on) st.look.noChips = (not on) or nil; st:save() end)
end

Dashboard.dynamic("dashtotal", function(b)
  b:name(CFG.title):icon("house"):columns(CFG.columns):poll(2)
  access(b, CFG.pin, CFG.roles, CFG.login)
  b:theme(themeFor()):tabGroup("dashtotal"):width("full")
  if not st.look.noChips then
    local ok, err = pcall(addChips, b)
    if not ok then log("czipy: " .. tostring(err)) end
  end
  do
    local ok, err = pcall(addCustomChips, b)
    if not ok then log("własne czipy: " .. tostring(err)) end
  end

  if st.look.photo then
    local s = b:section(CFG.title, "house", { columns = 1 })
    s:image("hero", "", st.look.photo, { height = 220 })
  end
  local weather = not st.look.noWeather and weatherPlugin()
  if weather then
    local s = b:section("Pogoda", "cloud-sun", { columns = 1 })
    s:forecast("forecast", "Pogoda", weather, { days = 4, hours = 12 })
  end
  if type(DomDodatki) == "function" then
    local ok, err = pcall(DomDodatki, b)
    if not ok then log("DomDodatki: " .. tostring(err)) end
  end
  local zk = shopMode() == "section" and shopPlugin()
  if zk then addShop(b, zk) end

  if #st.scenes > 0 then
    local s = b:section("Sceny", "stars", { columns = CFG.columns })
    for i, sc in ipairs(st.scenes) do
      if i > 6 then break end
      s:button("home_scene_" .. i, sc.name, "play-circle", function() applyScene(sc) end)
    end
  end

  addSections(b, nil)

  if #st.cams > 0 and Camera then
    local s = b:section("Kamery", "camera-video", { columns = 2 })
    for _, c in ipairs(st.cams) do
      local opts = { refresh = 5, height = 150 }
      if not CFG.camRemote then opts.remote = false end
      s:image("cam_" .. c.id, c.name, Camera.snapshotUrl(c.id), opts)
    end
  end
  local ok, err = pcall(addExtras, b)
  if not ok then log("dodatki: " .. tostring(err)) end
end)

-- Własne strony: dashtotal_p1 ... dashtotal_p6; nieużywane nie wchodzą do paska zakładek
for i = 1, MAXP do
  Dashboard.dynamic("dashtotal_p" .. i, function(b)
    local page = st.pages[i]
    if not page then return unused(b, "Strona " .. i) end
    b:name(page.name):icon(page.icon or "grid"):columns(CFG.columns):poll(2)
    access(b, CFG.pin, CFG.roles, CFG.login)
    b:theme(themeFor()):tabGroup("dashtotal"):width("full")
    addSections(b, i)
  end)
end

-- Zakładka Zakupy (domyślnie, gdy jest plugin Lista zakupów)
Dashboard.dynamic("dashtotal_shop", function(b)
  local zk = shopMode() == "tab" and shopPlugin()
  if not zk then return unused(b, "Zakupy") end
  b:name("Zakupy"):icon("cart"):columns(1):poll(3)
  access(b, CFG.pin, CFG.roles, CFG.login)
  b:theme(themeFor()):tabGroup("dashtotal"):width("full")
  addShop(b, zk)
end)

-- Strona Wrażliwe: brama, zamki, alarm. Własny PIN, nigdy przez chmurę
Dashboard.dynamic("dashtotal_secure", function(b)
  if not secureOn() then return unused(b, "Wrażliwe") end
  b:name("Wrażliwe"):icon("shield-lock"):columns(CFG.columns):poll(2)
  b:auth("pin"):pin(CFG.securePin)
  b:theme(themeFor()):tabGroup("dashtotal"):width("full")
  addSections(b, "secure")
end)

Dashboard.dynamic("dashtotal_cfg", function(b)
  b:name("Układ"):icon("pencil"):columns(1):poll(2)
  -- edytor nigdy nie jest publiczny: PIN edytora albo logowanie do vCLU
  access(b, CFG.editPin, CFG.editRoles, true)
  b:theme(themeFor()):tabGroup("dashtotal")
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
  themes[#themes + 1] = { value = "auto", label = "Dzień / noc" }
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

  editorExtras(b)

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
    for _, key in ipairs({ "names", "groups", "alias", "hidden", "order", "sorder", "size", "icons", "sicons", "look", "pages", "page", "scenes", "plans", "energy", "mets", "colors", "chips" }) do st[key] = {} end
  end, { confirm = "Usunąć WSZYSTKIE poprawki?" })
end)
]==]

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

plugin:moduleCode(function(cfg, devices)
  cfg = cfg or {}
  local sensitive = bool(cfg.hideSensitive, true)
      and list(cfg.sensitiveWords or "BRAMA,GARAZ,ALARM,ZAMEK,DRZWI") or "{}"
  -- PIN, który nie ma 4 cyfr, jest pomijany: moduł mówi o tym w logu przy każdym starcie
  local warn = {}
  for key, what in pairs({ pin = "widoku", editPin = "edytora", securePin = "strony Wrażliwe" }) do
    local v = tostring(cfg[key] or "")
    if v ~= "" and pinValue(v) == "nil" then
      warn[#warn + 1] = 'Logger:getShared():warn(' .. q("dashboard-total: PIN " .. what
        .. " musi mieć 4 cyfry, pominięty") .. ')'
    end
  end
  table.sort(warn)
  local values = {
    TITLE     = q((cfg.title and cfg.title ~= "") and cfg.title or "Dom"),
    COLUMNS   = tostring(math.floor(tonumber(cfg.columns) or 3)),
    POLL      = tostring(math.floor(tonumber(cfg.poll) or 5)),
    REMOTE    = tostring(bool(cfg.remote, true)),
    LOGIN     = tostring(bool(cfg.login, true)),
    WARN      = table.concat(warn, "\n"),
    PIN       = pinValue(cfg.pin),
    ROLES     = textValue(cfg.roles),
    EDITPIN   = pinValue(cfg.editPin),
    EDITROLES = textValue(cfg.editRoles),
    SECUREPIN = pinValue(cfg.securePin),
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
