-- @vonxavier/historia (Plugin API 2)
-- Wysyła pomiary urządzeń do InfluxDB przez plugin "InfluxDB Metrics". Token zostaje w pluginie:
-- moduł wygenerowany przez kreator pyta o niego tylko przy starcie.

local VERSION = "0.2.2"

local plugin = Plugin:new("historia", {
  name = "Historia",
  version = VERSION
})

-- Adres http(s)://host albo host:port, bez ścieżki
local function origin(v)
  v = tostring(v or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("/+$", "")
  if v == "" then return nil end
  if not v:match("^https?://") then v = "http://" .. v end
  if #v <= 120 and (v:match("^https?://[%w%.%-]+$") or v:match("^https?://[%w%.%-]+:%d+$")) then return v end
end

local function urlenc(s)
  return (tostring(s):gsub("[^%w%-_%.~]", function(c) return string.format("%%%02X", c:byte()) end))
end

local influx, grafana, status = nil, nil, {}

plugin:onInit(function(cfg)
  influx, grafana = nil, origin(cfg and cfg.grafana)
  local base = origin(cfg and cfg.influxHost)
  local token = plugin:secret("influxToken")
  local org = tostring((cfg and cfg.influxOrg) or "")
  local bucket = tostring((cfg and cfg.influxBucket) or "")
  if org == "" then org = "dom" end
  if bucket == "" then bucket = "vclu" end
  if not base then
    plugin:log("warn", "Podaj adres InfluxDB, np. http://127.0.0.1:8086")
    return
  end
  if type(token) ~= "string" or token == "" then
    plugin:log("warn", "Podaj token InfluxDB")
    return
  end
  local every = math.floor(tonumber(cfg and cfg.every) or 60)
  if every < 30 then every = 30 elseif every > 3600 then every = 3600 end
  influx = { url = base .. "/api/v2/write?org=" .. urlenc(org) .. "&bucket=" .. urlenc(bucket),
             token = token, every = every }
end)

--- Dane do wysyłania (url, token, every) albo nil, gdy nie ustawiono adresu i tokenu
function plugin:influxConfig()
  if not influx then return nil end
  return { url = influx.url, token = influx.token, every = influx.every }
end

--- Adres Grafany albo nil
function plugin:grafanaUrl()
  return grafana
end

--- Link do wykresu urządzenia w gotowym dashboardzie Grafany albo nil
function plugin:chartUrl(path)
  if not grafana or type(path) ~= "string" or path == "" or #path > 200 then return nil end
  return grafana .. "/d/vclu-historia/vclu?orgId=1&viewPanel=1&var-path=" .. urlenc(path)
end

--- Moduł zgłasza, ile pomiarów poszło do bazy
function plugin:setStatus(s)
  if type(s) ~= "table" then return end
  status = { sent = tonumber(s.sent) or 0, failed = tonumber(s.failed) or 0, buffered = tonumber(s.buffered) or 0,
             lastFlush = tonumber(s.lastFlush), lastError = s.lastError and tostring(s.lastError):sub(1, 120) or nil,
             at = os.time() }
end

--- Stan wysyłki; nil, gdy moduł jeszcze nic nie zgłosił
function plugin:getStatus()
  if status.at == nil then return nil end
  return status
end

function plugin:getVersion()
  return VERSION
end

local TEMPLATE = [===[
-- Historia (plugin vonxavier/historia): wysyłanie pomiarów do InfluxDB
local VERSION = "@@VERSION@@"
local EXPORT_MAX = 300

local function skip(h)
  local t = h.type
  return t == "scene" or t == "button" or t == "text"
end

-- Wartość tagu albo nil: InfluxDB odrzuca całą paczkę, gdy któryś tag jest pusty
-- ("missing tag value"), a nowa linia lub końcowy \ psują składnię linii.
local function tag(v)
  if v == nil then return nil end
  local s = tostring(v):gsub("[\r\n]+", " "):gsub("\\+$", "")
  if s:match("^%s*$") then return nil end
  return s
end

local function number(h)
  local ok, v = pcall(h.getValue, h)
  if not ok then return nil end
  if type(v) == "boolean" then return v and 1 or 0 end
  if type(v) == "number" and v - v == 0 then return v end
end

local function start()
  local own = Plugin.getPlugin("@vonxavier/historia")
  if not own then return end
  local cfg = own:influxConfig()
  if not cfg then
    own:setStatus({ lastError = "uzupełnij adres i token w ustawieniach pluginu" })
    return
  end
  local metrics = Plugin.getPlugin("@vclu/influx-metrics")
  if not metrics then
    own:setStatus({ lastError = "zainstaluj plugin InfluxDB Metrics" })
    return
  end
  if metrics:get("historia") then metrics:remove("historia") end
  local collector = metrics:create({ url = cfg.url, token = cfg.token, interval = cfg.every, batchSize = 500,
    maxBuffer = 5000, tags = { host = "vclu", source = "historia" } }, "historia")
  if not collector then
    own:setStatus({ lastError = "plugin InfluxDB Metrics nie wystartował" })
    return
  end
  local function export()
    local n = 0
    for path, h in pairs(ExposedObjects:list()) do
      if n >= EXPORT_MAX then break end
      if not skip(h) then
        local v = number(h)
        if v then
          local o = h.options or {}
          collector:fields("vclu", { value = v },
            { path = tag(path), type = tag(h.type), name = tag(o.name) or tag(path), area = tag(o.area) })
          n = n + 1
        end
      end
    end
    local s = collector:stats()
    own:setStatus({ sent = s.sent, failed = s.failed, buffered = s.buffered, lastFlush = s.lastFlush, lastError = s.lastError })
  end
  setTimeout(function() pcall(export) end, 15000)
  setInterval(function() pcall(export) end, cfg.every * 1000)
  own:setStatus({})
end

local ok, err = pcall(start)
if not ok then Logger:getShared():warn("[Historia] " .. tostring(err)) end
Logger:getShared():info("[Historia] " .. VERSION)
]===]

plugin:moduleCode(function()
  return (TEMPLATE:gsub("@@VERSION@@", VERSION))
end)

return plugin
