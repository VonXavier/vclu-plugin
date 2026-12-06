--[[
    Grenton for vclu: Grenton objects from the CLUs shown in Home Assistant.

    vclu already publishes every expose()d object to Home Assistant over MQTT discovery. This
    plugin only writes those expose() calls: the wizard lists the CLU objects from the registry,
    the user picks what to show, as what, with which name and in which room, and the module it
    writes looks like this:

        local function show(path, kind, opts)
            local obj = _:get(path)
            if obj then expose(obj, kind, opts) else Logger:getShared():warn(...) end
        end
        show("CLU221010884.DOU0961", "light", { name = "Nocne LED", area = "Nocne" })

    The other way (Home Assistant entities in vclu) is the Home Assistant plugin.
]]

local VERSION = "0.1.0"

local plugin = Plugin:new("grenton-ha", {
    name = "Grenton",
    version = VERSION,
    description = "Grenton objects shown in Home Assistant through vclu"
})
if type(plugin.discover) ~= "function" or type(plugin.moduleCode) ~= "function" then
    error("@vonxavier/grenton-ha needs vclu 1.14 or newer", 0)
end

local MAX_ROWS = 500

local ALLOWED = {
    light = true, switch = true, dimmer = true, cover = true, temperature = true, humidity = true,
    sensor = true, binary_sensor = true, motion = true,
}

local function trim(s) return (tostring(s or ""):match("^%s*(.-)%s*$")) end

local function listSet(s)
    s = trim(s)
    if s == "" then return nil end
    local set = {}
    for part in s:gmatch("[^,%s]+") do set[part:upper()] = true end
    return next(set) and set or nil
end

-- What the wizard proposes: the kind of an object something already exposes (a module written
-- by hand: switching to the plugin keeps its names and rooms), else nothing. Every output is
-- not a lamp: a gate or a helper output must not land in Home Assistant unasked.
-- The registry gives the Grenton class (DOUT) and the Object Manager name; the kind, name and
-- room an expose() gave are on its handle.
local function exposedAs(path)
    local ok, h = pcall(function() return ExposedObjects and ExposedObjects:get(path) end)
    if ok and type(h) == "table" then return h end
    return nil
end

local function proposal(e, path)
    local h = exposedAs(path)
    local o = h and type(h.options) == "table" and h.options or {}
    local kind = h and ALLOWED[h.type] and h.type or "none"
    local name = trim(o.name) ~= "" and trim(o.name) or trim(e.name)
    return kind, (name ~= "" and name or path), trim(o.area) ~= "" and trim(o.area) or trim(e.area)
end

-- the registry, where the plugin may read it
local function registry()
    local ok, reg = pcall(function() return _registry or _ end)
    if ok and type(reg) == "table" and type(reg.list) == "function" then return reg end
    return nil
end

plugin:onInit(function()
    plugin:log("info", "Grenton " .. VERSION)
end)

plugin:discover(function(cfg, done)
    local reg = registry()
    if not reg then
        done(nil, "Ta wersja vCLU nie daje pluginowi dostępu do rejestru: dodaj obiekty ręcznie (Obiekt Grenton, nazwa, typ)")
        return
    end
    local ok, list = pcall(reg.list, reg)
    if not ok or type(list) ~= "table" then
        done(nil, "Nie udało się odczytać rejestru: " .. tostring(list))
        return
    end
    local want = listSet(cfg and cfg.clu)
    local rows = {}
    for _, e in ipairs(list) do
        local path = type(e) == "table" and tostring(e.path or "") or ""
        local clu = path:match("^(CLU%w+)%.%u%u%u%w*$")
        if clu and (not want or want[clu:upper()]) then
            local kind, name, area = proposal(e, path)
            rows[#rows + 1] = {
                object = path,
                name = name,
                area = area,
                expose = kind,
                _order = (kind == "none") and 1 or 0,
            }
        end
    end
    table.sort(rows, function(a, b)
        if a._order ~= b._order then return a._order < b._order end
        return a.object < b.object
    end)
    for _, r in ipairs(rows) do r._order = nil end
    if #rows > MAX_ROWS then
        plugin:log("warn", #rows .. " objects: the first " .. MAX_ROWS .. " are listed, narrow it down with the CLU setting")
        for i = #rows, MAX_ROWS + 1, -1 do rows[i] = nil end
    end
    if #rows == 0 then
        done(nil, "Nie znaleziono obiektów CLU w rejestrze (zaimportuj projekt z Object Managera albo sprawdź filtr CLU)")
    else
        done(rows)
    end
end)

--------------------------------------------------------------------------------
-- Wizard: the module
--------------------------------------------------------------------------------

local function q(s) return string.format("%q", tostring(s)) end

plugin:moduleCode(function(cfg, rows)
    rows = rows or (cfg and cfg.devices) or {}
    local out = {
        "-- Grenton (plugin @vonxavier/grenton-ha " .. VERSION .. ")",
        "-- Obiekty Grenton wystawione do Home Assistanta. Zmiany: kreator pluginu (Pluginy → Konfiguruj).",
        "",
        "local log = Logger:getShared()",
        "local function show(path, kind, opts)",
        "    local obj = _:get(path)",
        "    if obj then",
        "        expose(obj, kind, opts)",
        "    else",
        "        log:warn(\"[Grenton→HA] brak obiektu \" .. path .. \" w rejestrze\")",
        "    end",
        "end",
        "",
    }
    local seen, n = {}, 0
    for _, r in ipairs(rows) do
        local path = trim(r.object)
        local kind = tostring(r.expose or "none")
        if path ~= "" and ALLOWED[kind] and not seen[path] then
            seen[path] = true
            n = n + 1
            local name = trim(r.name)
            if name == "" then name = path end
            local opts = { "name = " .. q(name) }
            local area = trim(r.area)
            -- an empty room is left out: Home Assistant and InfluxDB both trip on an empty value
            if area ~= "" then opts[#opts + 1] = "area = " .. q(area) end
            out[#out + 1] = string.format("show(%s, %s, { %s })", q(path), q(kind), table.concat(opts, ", "))
        end
    end
    if n == 0 then out[#out + 1] = "-- nic nie wybrano: ustaw „Wystaw w Home Assistancie jako” przy obiektach" end
    out[#out + 1] = ""
    return table.concat(out, "\n")
end)

function plugin:getVersion()
    return VERSION
end

return plugin
