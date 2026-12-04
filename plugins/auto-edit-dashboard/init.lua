-- @vonxavier/auto-edit-dashboard (Plugin API 2)
-- Kreator generuje moduł: automatyczny dashboard "autoedit" + edytor "autoedit_cfg".
-- Poprawki z telefonu są zapisywane osobno (persist), klucz = ścieżka obiektu.

local plugin = Plugin:new("auto-edit-dashboard", {
  name = "Auto & Edit Dashboard",
  version = "0.1.1"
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
  st:save()
end

local function addWidget(s, w)
  local o, id, text = w.obj, "w_" .. slug(w.path), label(w)
  local opts, sensitive = nil, false
  -- wrażliwość sprawdzana po ścieżce i obu nazwach: zmiana nazwy jej nie zdejmuje
  if hasMatch(CFG.sensitive, w.path .. " " .. w.name .. " " .. text, true) then
    opts, sensitive = { remote = false }, true
  elseif hasMatch(CFG.readonly, w.path) then opts = { remote = "readonly" } end

  if w.kind == "toggle" then
    -- wrażliwy przełącznik (brama, zamek) działa dopiero po przytrzymaniu, nie po stuknięciu
    if sensitive then opts.hold = true end
    s:toggle(id, text, sensitive and "shield-lock" or "lightbulb",
      function() return o:getValue() end,
      function(on) if on then o:switchOn() else o:switchOff() end end, opts)
  elseif w.kind == "dimmer" then
    s:dimmer(id, text, "brightness-high", {
      getValue  = function() return o:getValue() end,
      setValue  = function(v) o:setValue(v) end,
      switchOn  = function() o:switchOn() end,
      switchOff = function() o:switchOff() end,
    }, opts)
  elseif w.kind == "cover" then
    s:cover(id, text, "arrows-expand", {
      getPosition = function() return o:getPosition() end,
      open  = function() o:open() end,
      close = function() o:close() end,
      stop  = function() o:stop() end,
    }, opts)
  else
    s:status(id, text, "activity", function() return o:getValue() end, "", opts)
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

Dashboard.dynamic("autoedit", function(b)
  b:name(CFG.title):icon("house"):columns(CFG.columns):poll(2)
  access(b, CFG.pin, CFG.roles, CFG.login)
  local groups, order = layout()
  for _, g in ipairs(order) do
    local visible = {}
    for _, w in ipairs(groups[g]) do
      if not st.hidden[w.path] then visible[#visible + 1] = w end
    end
    if #visible > 0 then
      local s = b:section(g, "grid")
      for _, w in ipairs(visible) do
        local ok, err = pcall(addWidget, s, w)
        if not ok then Logger:getShared():warn("auto-edit-dashboard: " .. w.path .. ": " .. tostring(err)) end
      end
    end
  end
end)

Dashboard.dynamic("autoedit_cfg", function(b)
  b:name(CFG.title .. " - edycja"):icon("pencil"):columns(1):poll(2)
  -- edytor nigdy nie jest publiczny: PIN edytora albo logowanie do vCLU
  access(b, CFG.editPin, CFG.editRoles, true)
  local groups, order = layout()

  local objects, sections = {}, {}
  for _, g in ipairs(order) do
    sections[#sections + 1] = { value = g, label = g }
    for _, it in ipairs(groups[g]) do
      objects[#objects + 1] = { value = it.path,
        label = g .. " / " .. label(it) .. (st.hidden[it.path] and " (ukryty)" or "") }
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

  local k = b:section("Kolejność", "grid")
  k:button("up", "Obiekt wyżej", "arrow-up", function() moveItem(-1) end)
  k:button("down", "Obiekt niżej", "arrow-down", function() moveItem(1) end)
  k:button("sup", "Sekcja wyżej", "chevron-double-up", function() moveSection(-1) end)
  k:button("sdown", "Sekcja niżej", "chevron-double-down", function() moveSection(1) end)

  local r = b:section("Przywracanie", "grid")
  r:button("reset", "Przywróć ten obiekt", "arrow-counterclockwise", function()
    if not current() then return end
    st.names[selected], st.hidden[selected] = nil, nil
    setGroup(nil)
  end, { confirm = "Przywrócić ustawienia automatyczne tego obiektu?" })
  r:button("reset_all", "Przywróć wszystko", "trash", function()
    for _, key in ipairs({ "names", "groups", "alias", "hidden", "order", "sorder" }) do st[key] = {} end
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
    SENSITIVE = sensitive,
    HIDE      = list(cfg.hide),
    READONLY  = list(cfg.readonly),
  }
  local code = TEMPLATE:gsub("@@(%u+)@@", function(k) return values[k] end)
  return code
end)

return plugin
