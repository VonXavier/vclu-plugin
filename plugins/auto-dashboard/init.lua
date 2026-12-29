-- @vonxavier/auto-dashboard (Plugin API 2)
-- Plugin niczego nie steruje: kreator generuje zwykły moduł Lua
-- (modules/plugins/vonxavier__auto-dashboard.lua), który skanuje rejestr
-- i buduje Dashboard.dynamic("auto"). Użytkownik widzi kod przed zapisem.

local plugin = Plugin:new("auto-dashboard", {
  name = "Automatyczny Dashboard",
  version = "0.4.0"
})

local TEMPLATE = [==[
-- Dashboard "auto": buduje się sam z obiektów w rejestrze.
-- Zmiany ustawień: kreator pluginu (/plugins -> Konfiguruj) albo ręcznie poniżej.
local CFG = {
  id          = "auto",
  title       = @@TITLE@@,
  columns     = @@COLUMNS@@,
  poll        = @@POLL@@,
  remote      = @@REMOTE@@,
  pin         = @@PIN@@,
  dayNight    = @@DAYNIGHT@@,   -- jasny w dzień (7-19), ciemny w nocy
  roles       = @@ROLES@@,
  showSensors = @@SENSORS@@,
  sensitive   = @@SENSITIVE@@,   -- w aplikacji poza domem niewidoczne
  hide        = @@HIDE@@,        -- niewidoczne wszędzie
  readonly    = @@READONLY@@,    -- w aplikacji tylko odczyt
}

local reg = _registry or _
if not reg or not Dashboard then
  Logger:warn("auto-dashboard: brak rejestru albo Dashboard")
  return
end

local function slug(s) return (tostring(s):gsub("[^%w]", "_")) end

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

local function groupOf(path, o)
  if o.getTags then
    local ok, tags = pcall(function() return o:getTags() end)
    if ok and type(tags) == "table" and tags[1] then return tags[1] end
  end
  return path:match("^([^.]+)") or "Inne"
end

local function collect()
  local groups, order = {}, {}
  for _, e in ipairs(reg:list()) do
    local path = e.path
    if path and not path:find("^_") and not path:find("%.On%u")
       and not hasMatch(CFG.hide, path) then
      local o = reg:get(path)
      local k = kindOf(o)
      if k == "status" and not CFG.showSensors then k = nil end
      if k then
        local g = groupOf(path, o)
        if not groups[g] then groups[g] = {}; order[#order + 1] = g end
        table.insert(groups[g], { path = path, name = e.name or path, obj = o, kind = k })
      end
    end
  end
  table.sort(order)
  for _, g in ipairs(order) do
    table.sort(groups[g], function(a, b) return a.name < b.name end)
  end
  return groups, order
end

local function addWidget(s, w)
  local o, id, label = w.obj, "w_" .. slug(w.path), w.name
  local opts = nil
  if hasMatch(CFG.sensitive, w.path .. " " .. w.name, true) then opts = { remote = false }
  elseif hasMatch(CFG.readonly, w.path) then opts = { remote = "readonly" } end

  if w.kind == "toggle" then
    s:toggle(id, label, "lightbulb",
      function() return o:getValue() end,
      function(on) if on then o:switchOn() else o:switchOff() end end, opts)
  elseif w.kind == "dimmer" then
    s:dimmer(id, label, "brightness-high", {
      getValue  = function() return o:getValue() end,
      setValue  = function(v) o:setValue(v) end,
      switchOn  = function() o:switchOn() end,
      switchOff = function() o:switchOff() end,
    }, opts)
  elseif w.kind == "cover" then
    s:cover(id, label, "arrows-expand", {
      getPosition = function() return o:getPosition() end,
      open  = function() o:open() end,
      close = function() o:close() end,
      stop  = function() o:stop() end,
    }, opts)
  else
    s:status(id, label, "activity", function() return o:getValue() end, "", opts)
  end
end

Dashboard.dynamic(CFG.id, function(b)
  b:name(CFG.title):icon("house"):columns(CFG.columns):poll(2)
  if CFG.dayNight then
    local function motyw()
      local h = tonumber(os.date("%H"))
      if h >= 7 and h < 19 then
        return { accent = "#1E7F72", background = "#EEF2F3", cardBg = "rgba(255,255,255,0.88)", text = "#17272B" }
      end
      return { accent = "#7FD1C1", background = "#0E1A20", cardBg = "rgba(38,66,74,0.72)", text = "#EEF5F4" }
    end
    -- vCLU 1.17+ przyjmuje funkcję, starszy dostaje motyw z chwili budowania
    if not pcall(b.theme, b, motyw) then b:theme(motyw()) end
  end
  if CFG.pin then b:pin(CFG.pin) end
  if CFG.remote then
    b:remote({ pin = CFG.pin ~= nil, poll = CFG.poll })
    if CFG.roles then b:roles(CFG.roles) end
  end
  local groups, order = collect()
  for _, g in ipairs(order) do
    local s = b:section(g, "grid")
    for _, w in ipairs(groups[g]) do
      local ok, err = pcall(addWidget, s, w)
      if not ok then Logger:warn("auto-dashboard: " .. w.path .. ": " .. tostring(err)) end
    end
  end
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

plugin:moduleCode(function(cfg, devices)
  cfg = cfg or {}
  local pin = tostring(cfg.pin or "")
  local roles = tostring(cfg.roles or "")
  local sensitive = bool(cfg.hideSensitive, true)
      and list(cfg.sensitiveWords or "BRAMA,GARAZ,ALARM,ZAMEK,DRZWI") or "{}"
  local values = {
    TITLE     = q((cfg.title and cfg.title ~= "") and cfg.title or "Dom"),
    COLUMNS   = tostring(math.floor(tonumber(cfg.columns) or 3)),
    POLL      = tostring(math.floor(tonumber(cfg.poll) or 5)),
    REMOTE    = tostring(bool(cfg.remote, true)),
    DAYNIGHT  = tostring(bool(cfg.dayNight, false)),
    PIN       = pin:match("^%d%d%d%d$") and q(pin) or "nil",
    ROLES     = roles ~= "" and q(roles) or "nil",
    SENSORS   = tostring(bool(cfg.showSensors, true)),
    SENSITIVE = sensitive,
    HIDE      = list(cfg.hide),
    READONLY  = list(cfg.readonly),
  }
  local code = TEMPLATE:gsub("@@(%u+)@@", function(k) return values[k] end)
  return code
end)

return plugin
