-- Powiadomienie w aplikacji vclu (przez chmurę), gdy ktoś dopisze coś do listy zakupów.
-- Wtyczka: @vonxavier/zakupy. Wgraj jako modules/zakupy_powiadomienia/init.lua
local zakupy = Plugin.getPlugin("@vonxavier/zakupy")

if zakupy and Cloud then
    zakupy:onAdded(function(ev)
        Cloud.notify{
            title = "Zakupy: " .. ev.list.name,
            body = ev.text,                       -- np. „Dodano („Biedronka”): mleko, chleb.”
            tag = "zakupy-" .. ev.list.id,        -- nowsze powiadomienie z tej listy zastępuje starsze
            open = "zakupy_lista",                -- dotknięcie otwiera dashboard z listą
        }
    end, { delay = 20 })                          -- seria dopisań w 20 s = jedno powiadomienie
end
