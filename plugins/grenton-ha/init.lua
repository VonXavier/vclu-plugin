--[[
    Grenton for vclu: Grenton objects from the CLUs shown in Home Assistant.

    vclu already publishes every expose()d object to Home Assistant over MQTT discovery. This
    plugin only writes those expose() calls: in the wizard the user picks an object from the list
    of home objects, what to show it as, with which name and in which room, and the module it
    writes looks like this:

        local function show(path, kind, opts)
            local obj = _:get(path)
            if obj then expose(obj, kind, opts) else Logger:getShared():warn(...) end
        end
        show("CLU221010884.DOU0961", "light", { name = "Nocne LED", area = "Nocne" })

    The other way (Home Assistant entities in vclu) is the Home Assistant plugin.
]]

local VERSION = "0.2.0"

local plugin = Plugin:new("grenton-ha", {
    name = "Grenton",
    version = VERSION,
    description = "Grenton objects shown in Home Assistant through vclu"
})
if type(plugin.moduleCode) ~= "function" then
    error("@vonxavier/grenton-ha needs vclu 1.15 or newer", 0)
end

local ALLOWED = {
    light = true, switch = true, dimmer = true, cover = true, temperature = true, humidity = true,
    sensor = true, binary_sensor = true, motion = true,
}

local function trim(s) return (tostring(s or ""):match("^%s*(.-)%s*$")) end

-- The pick list of the wizard exists only for fields with "bind": the core lists the home
-- objects and links the pick to this control. Nothing is done with the values.
plugin:onInit(function()
    plugin:control("wybor", function() return nil end, function() end)
    plugin:log("info", "Grenton " .. VERSION)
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
