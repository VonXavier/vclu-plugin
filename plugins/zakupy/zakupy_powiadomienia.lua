-- Powiadomienie w aplikacji vclu (przez chmurę), gdy ktoś dopisze coś do listy zakupów.
-- Wtyczka: @vonxavier/zakupy (od 1.2.2 ten plik jest w jej pakiecie).
--
-- Gdzie: nowy plik modules/zakupy_powiadomienia.lua (Edytor w panelu vCLU).
-- Płaski plik w modules/ wczytuje się sam; w podkatalogu trzeba by dopisać require w modules/init.lua.
--
-- Wtyczka nie może wysłać push sama: Cloud.notify jest dostępne tylko w modułach.
-- Po aktualizacji samej wtyczki (bez przeładowania Lua) zapisz ten plik jeszcze raz albo przeładuj
-- vCLU, bo wtyczka po swoim przeładowaniu zapomina słuchaczy onAdded.

local zakupy = Plugin.getPlugin("@vonxavier/zakupy")

if not zakupy then
    print("zakupy_powiadomienia: brak wtyczki @vonxavier/zakupy (zainstalowana i włączona?)")
elseif not Cloud then
    print("zakupy_powiadomienia: brak Cloud (vCLU niesparowane z chmurą?), powiadomienia wyłączone")
else
    zakupy:onAdded(function(ev)
        Cloud.notify{
            title = "Zakupy: " .. ev.list.name,
            body = ev.text,                       -- np. „Dodano („Biedronka”): mleko, chleb.”
            tag = "zakupy-" .. ev.list.id,        -- nowsze powiadomienie z tej listy zastępuje starsze
            open = "zakupy_lista",                -- dotknięcie otwiera dashboard z listą
        }
    end, { delay = 20 })                          -- seria dopisań w 20 s = jedno powiadomienie
    print("zakupy_powiadomienia: włączone (seria dopisań w 20 s = jedno powiadomienie)")
end
