--[[
    Grenton for vclu: Grenton objects from the CLUs shown in Home Assistant.

    vclu already publishes every expose()d object to Home Assistant over MQTT discovery. This
    plugin only writes those expose() calls: the wizard finds the CLU objects, the user picks
    what to show, as what, with which name and in which room, and the module it
    writes looks like this:

        local function show(path, kind, opts)
            local obj = _:get(path)
            if obj then expose(obj, kind, opts) else Logger:getShared():warn(...) end
        end
        show("CLU221010884.DOU0961", "light", { name = "Nocne LED", area = "Nocne" })

    The other way (Home Assistant entities in vclu) is the Home Assistant plugin.
]]

local VERSION = "0.2.1"

local plugin = Plugin:new("grenton-ha", {
    name = "Grenton",
    version = VERSION,
    description = "Grenton objects shown in Home Assistant through vclu"
})
if type(plugin.discover) ~= "function" or type(plugin.moduleCode) ~= "function" then
    error("@vonxavier/grenton-ha needs vclu 1.14 or newer", 0)
end

local MAX_ROWS = 500

-- The object ids of a Grenton CLU: a prefix and four digits (DOU0961). A plugin cannot list the
-- registry, but _:get reads any path, so Discover asks for every one of them.
local PREFIXES = {
    "DOU", "DIM", "LED", "ROL", "ANA", "AOU", "ONE", "HUM", "THE", "PAN", "DIN", "PRE", "ZWA", "SAT", "JAB", "MOD",
}

local ALLOWED = {
    light = true, switch = true, dimmer = true, cover = true, temperature = true, humidity = true,
    sensor = true, binary_sensor = true, motion = true,
}

local function trim(s) return (tostring(s or ""):match("^%s*(.-)%s*$")) end

local function serials(s)
    local out, seen = {}, {}
    for part in trim(s):gmatch("[^,%s;]+") do
        part = part:upper()
        if part:match("^%d+$") then part = "CLU" .. part end
        if part:match("^CLU%w+$") then part = "CLU" .. part:sub(4) else part = nil end
        if part and not seen[part] then
            seen[part] = true
            out[#out + 1] = part
        end
    end
    return out
end

plugin:onInit(function()
    plugin:log("info", "Grenton " .. VERSION)
end)

plugin:discover(function(cfg, done)
    local clus = serials(cfg and cfg.clu)
    if #clus == 0 then
        done(nil, "Wpisz numer CLU w ustawieniach (Debug → Registry, np. CLU221010884) i zapisz")
        return
    end
    local rows, more = {}, false
    for _, clu in ipairs(clus) do
        for _, prefix in ipairs(PREFIXES) do
            for n = 0, 9999 do
                local path = string.format("%s.%s%04d", clu, prefix, n)
                local obj = _registry[path]
                if obj ~= nil then
                    if #rows >= MAX_ROWS then
                        more = true
                    else
                        local name = trim(obj.name)
                        rows[#rows + 1] = { object = path, name = name, area = "", expose = "none" }
                    end
                end
            end
        end
    end
    if more then plugin:log("warn", "Więcej niż " .. MAX_ROWS .. " obiektów: pokazuję pierwsze, zostaw mniej CLU w ustawieniach") end
    if #rows == 0 then
        done(nil, "Nie znaleziono obiektów dla " .. table.concat(clus, ", ") .. " (sprawdź numer w Debug → Registry i import z Object Managera)")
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
            -- no name: expose() takes the one the object has in the registry
            local opts = {}
            if name ~= "" then opts[#opts + 1] = "name = " .. q(name) end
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
