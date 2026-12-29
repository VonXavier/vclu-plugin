-- @vonxavier/auto-edit-dashboard (Plugin API 2)
-- Kreator generuje moduł: automatyczny dashboard "autoedit" + edytor "autoedit_cfg".
-- Poprawki z telefonu są zapisywane osobno (persist), klucz = ścieżka obiektu.

local plugin = Plugin:new("auto-edit-dashboard", {
  name = "Auto & Edit Dashboard",
  version = "0.5.0"
})

local TEMPLATE = [==[
-- Dashboardy: "autoedit" (widok) i "autoedit_cfg" (edycja w aplikacji vclu).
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
  sensors   = @@SENSORS@@,
  camRemote = @@CAMREMOTE@@,  -- kamery także przez chmurę
  sensitive = @@SENSITIVE@@,
  hide      = @@HIDE@@,
  readonly  = @@READONLY@@,
}

local reg = _registry or _
if not reg or not Dashboard or not persist then
  Logger:getShared():warn("auto-edit-dashboard: brak rejestru, Dashboard albo persist")
  return
end
@@WARN@@
-- Poprawki użytkownika. Po zmianie tabeli w środku trzeba wywołać st:save().
local st = persist("autoedit", { names = {}, groups = {}, alias = {}, hidden = {}, order = {}, sorder = {} })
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
      for _, w in ipairs(visible) do
        local ok, err = pcall(addWidget, s, w)
        if not ok then Logger:getShared():warn("auto-edit-dashboard: " .. w.path .. ": " .. tostring(err)) end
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

Dashboard.dynamic("autoedit", function(b)
  b:name(CFG.title):icon("house"):columns(CFG.columns):poll(2)
  access(b, CFG.pin, CFG.roles, CFG.login)
  b:theme(themeFor()):tabGroup("autoedit"):width("full")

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

  if #st.cams > 0 and Camera then
    local s = b:section("Kamery", "camera-video", { columns = 2 })
    for _, c in ipairs(st.cams) do
      local opts = { refresh = 5, height = 150 }
      if not CFG.camRemote then opts.remote = false end
      s:image("cam_" .. c.id, c.name, Camera.snapshotUrl(c.id), opts)
    end
  end
end)

-- Własne strony: autoedit_p1 ... autoedit_p6; nieużywane nie wchodzą do paska zakładek
for i = 1, MAXP do
  Dashboard.dynamic("autoedit_p" .. i, function(b)
    local page = st.pages[i]
    if not page then return unused(b, "Strona " .. i) end
    b:name(page.name):icon(page.icon or "grid"):columns(CFG.columns):poll(2)
    access(b, CFG.pin, CFG.roles, CFG.login)
    b:theme(themeFor()):tabGroup("autoedit"):width("full")
    addSections(b, i)
  end)
end

-- Zakładka Zakupy (domyślnie, gdy jest plugin Lista zakupów)
Dashboard.dynamic("autoedit_shop", function(b)
  local zk = shopMode() == "tab" and shopPlugin()
  if not zk then return unused(b, "Zakupy") end
  b:name("Zakupy"):icon("cart"):columns(1):poll(3)
  access(b, CFG.pin, CFG.roles, CFG.login)
  b:theme(themeFor()):tabGroup("autoedit"):width("full")
  addShop(b, zk)
end)

Dashboard.dynamic("autoedit_cfg", function(b)
  b:name("Układ"):icon("pencil"):columns(1):poll(2)
  -- edytor nigdy nie jest publiczny: PIN edytora albo logowanie do vCLU
  access(b, CFG.editPin, CFG.editRoles, true)
  b:theme(themeFor()):tabGroup("autoedit")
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
  for key, what in pairs({ pin = "widoku", editPin = "edytora" }) do
    local v = tostring(cfg[key] or "")
    if v ~= "" and pinValue(v) == "nil" then
      warn[#warn + 1] = 'Logger:getShared():warn(' .. q("auto-edit-dashboard: PIN " .. what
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
