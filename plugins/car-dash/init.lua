--[[
    @vonxavier/car-dash
    The wizard lists registry objects, the user picks which go to the car screen, and the plugin
    writes a module with Dashboard.new(...):car() dashboards, at most 6 widgets each (vclu 1.17+).
]]

local VERSION = "0.1.1"
local PER_SCREEN = 6
local MAX_ROWS = 500

local plugin = Plugin:new("car-dash", {
    name = "Car-Dash",
    version = VERSION,
    description = "Car dashboard (CarPlay, Android Auto) from objects picked in the wizard"
})

local KINDS = { toggle = true, pulse = true, gate = true, cover = true, scene = true }

local function trim(s) return (tostring(s or ""):match("^%s*(.-)%s*$")) end
local function q(s) return string.format("%q", tostring(s)) end

local function registry()
    local ok, reg = pcall(function() return _registry or _ end)
    if ok and type(reg) == "table" and type(reg.list) == "function" then return reg end
    return nil
end

-- only what a button can drive: CLU outputs, dimmers, covers, lights and scenes,
-- and anything else in the registry that can be switched, opened or executed
local function controllable(reg, path)
    if path:match("^scene:") then return true end
    local prefix = path:match("^CLU%w+%.(%u%u%u)%w*$")
    if prefix == "DOU" or prefix == "DIM" or prefix == "ROL" or prefix == "LED" then return true end
    if prefix then return false end
    local ok, yes = pcall(function()
        local o = reg:get(path)
        return type(o) == "table" and (o.switchOn ~= nil or o.open ~= nil or o.execute ~= nil)
    end)
    return ok and yes or false
end

plugin:onInit(function()
    plugin:log("info", "Car-Dash " .. VERSION)
end)

plugin:discover(function(cfg, done)
    local reg = registry()
    if not reg then
        done(nil, "Plugin nie ma dostępu do rejestru: dodaj obiekty ręcznie")
        return
    end
    local ok, list = pcall(reg.list, reg)
    if not ok or type(list) ~= "table" then
        done(nil, "Nie udało się odczytać rejestru: " .. tostring(list))
        return
    end
    local rows = {}
    for _, e in ipairs(list) do
        local path = type(e) == "table" and tostring(e.path or "") or ""
        if path ~= "" and controllable(reg, path) then
            local name = trim(e.name)
            rows[#rows + 1] = { id = path, object = path, name = name ~= "" and name or path, kind = "none" }
        end
    end
    table.sort(rows, function(a, b) return a.name < b.name end)
    for i = #rows, MAX_ROWS + 1, -1 do rows[i] = nil end
    if #rows == 0 then
        done(nil, "Nie znaleziono obiektów do sterowania w rejestrze")
    else
        done(rows)
    end
end)

local RUNTIME = [==[
local log = Logger:getShared()

local function call(path, method, ...)
    local o = _:get(path)
    if o and o[method] then return o[method](o, ...) end
    log:warn("[Car-Dash] " .. path .. ": brak obiektu albo metody " .. method)
end

local function read(path, method)
    local o = _:get(path)
    if o and o[method] then return o[method](o) end
    return nil
end

local function add(s, it)
    local p = it.path
    local opts = it.confirm and { remote = { confirm = true } } or nil
    if it.kind == "toggle" then
        s:toggle(it.id, it.name, "lightbulb",
            function()
                local v = read(p, "getValue")
                return v == true or (tonumber(v) or 0) > 0
            end,
            function(on) call(p, on and "switchOn" or "switchOff") end)
    elseif it.kind == "pulse" then
        s:button(it.id, it.name, "lightning", function() call(p, "switchOn", PULSE) end, opts)
    elseif it.kind == "scene" then
        s:button(it.id, it.name, "play-circle", function() call(p, "execute") end, opts)
    elseif it.kind == "cover" then
        s:cover(it.id, it.name, "window", {
            getPosition = function() return read(p, "getPosition") end,
            open = function() call(p, "open") end,
            close = function() call(p, "close") end,
            stop = function() call(p, "stop") end,
        })
    elseif it.kind == "gate" then
        local g = {
            open = function() call(p, "switchOn", PULSE) end,
            hold = false,
        }
        if it.state then
            g.state = function()
                local v = read(it.state, "getValue")
                if v == nil then return nil end
                if v == true or tonumber(v) == 1 then return "closed" end
                return "open"
            end
        end
        if it.confirm then g.remote = { confirm = true } end
        s:gate(it.id, it.name, g)
    end
end

for _, screen in ipairs(SCREENS) do
    local d = Dashboard.new(screen.id):name(screen.name):icon("car-front"):car():remote(screen.pin and { pin = true } or nil)
    if screen.pin then d:auth("pin"):pin(screen.pin) else d:auth("session") end
    if ROLES then d:roles(ROLES) end
    local s = d:section(screen.name)
    for _, it in ipairs(screen.items) do add(s, it) end
    d:build()
end
]==]

local function selected(rows)
    local out, seen = {}, {}
    for i, r in ipairs(rows) do
        local path = trim(r.object)
        local kind = tostring(r.kind or "none")
        if path ~= "" and KINDS[kind] and not seen[path .. kind] then
            seen[path .. kind] = true
            local order = tonumber(r.order) or 0
            local name = trim(r.name)
            out[#out + 1] = {
                path = path, kind = kind, name = name ~= "" and name or path,
                state = trim(r.state), order = order > 0 and order or 1000, index = i,
            }
        end
    end
    table.sort(out, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.index < b.index
    end)
    return out
end

local function itemCode(it, n, confirm)
    local f = { "id = " .. q("w" .. n), "kind = " .. q(it.kind), "path = " .. q(it.path), "name = " .. q(it.name) }
    if it.kind == "gate" and it.state ~= "" then f[#f + 1] = "state = " .. q(it.state) end
    if confirm and (it.kind == "gate" or it.kind == "pulse" or it.kind == "scene") then f[#f + 1] = "confirm = true" end
    return "        { " .. table.concat(f, ", ") .. " },"
end

plugin:moduleCode(function(cfg, rows)
    cfg = cfg or {}
    local items = selected(rows or cfg.devices or {})
    local title = trim(cfg.title) ~= "" and trim(cfg.title) or "Auto"
    local pin, roles = trim(cfg.pin), trim(cfg.roles)
    local confirm = cfg.confirm ~= false
    local pulse = math.floor(tonumber(cfg.pulse) or 1000)

    local out = {
        "-- Car-Dash (plugin @vonxavier/car-dash " .. VERSION .. ")",
        "-- Dashboard do samochodu. Zmiany: kreator pluginu (Pluginy → Konfiguruj).",
        "",
    }
    -- a mistyped PIN must not leave a gate open to anyone: leave gates out and say why
    local badPin = pin ~= "" and not pin:match("^%d%d%d%d$")
    local plain, secured = {}, {}
    for _, it in ipairs(items) do
        if it.kind == "gate" and pin ~= "" then
            if not badPin then secured[#secured + 1] = it end
        else
            plain[#plain + 1] = it
        end
    end
    if badPin then out[#out + 1] = "-- PIN musi mieć 4 cyfry: bramy pominięte, popraw PIN w kreatorze" end
    if #plain + #secured == 0 then
        out[#out + 1] = "-- nic nie wybrano: ustaw „Na ekranie auta” przy obiektach"
        out[#out + 1] = ""
        return table.concat(out, "\n")
    end

    out[#out + 1] = "local PULSE = " .. pulse
    out[#out + 1] = "local ROLES = " .. (roles ~= "" and q(roles) or "nil")
    out[#out + 1] = "local SCREENS = {"
    local n = 0
    local function screens(list, baseId, baseName, screenPin)
        local count = math.ceil(#list / PER_SCREEN)
        for page = 1, count do
            local id = page == 1 and baseId or (baseId .. "_" .. page)
            local name = page == 1 and baseName or (baseName .. " " .. page)
            out[#out + 1] = string.format("    { id = %s, name = %s, pin = %s, items = {",
                q(id), q(name), screenPin and q(screenPin) or "nil")
            for i = (page - 1) * PER_SCREEN + 1, math.min(page * PER_SCREEN, #list) do
                n = n + 1
                out[#out + 1] = itemCode(list[i], n, confirm)
            end
            out[#out + 1] = "    } },"
        end
    end
    screens(plain, "car_dash", title, nil)
    screens(secured, "car_dash_pin", title .. " PIN", pin)
    out[#out + 1] = "}"
    out[#out + 1] = ""
    out[#out + 1] = RUNTIME
    return table.concat(out, "\n")
end)

function plugin:getVersion()
    return VERSION
end

return plugin
