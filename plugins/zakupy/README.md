# Lista zakupów

Wspólne listy zakupów domu, np. osobna na każdy sklep: na dashboardzie, z asystenta głosowego
albo agenta i z kodu w module (np. bot Telegram). Listy są zapisane w pluginie i przetrwają
restart vclu. Plugin zgłasza też każdą nową pozycję, żeby moduł mógł wysłać powiadomienie.
Plugin nie potrzebuje żadnych uprawnień: nie łączy się z siecią ani z urządzeniami.
Wymaga vclu 1.13.

## Kto otwiera listę

Lista jest pod `/d/zakupy_lista`, domyślnie tylko dla zalogowanych do panelu. Kto jeszcze ją
otwiera, ustawiasz Ty, nie plugin: Pluginy → Lista zakupów → Konfiguruj, krok **Dashboardy**:

- **Nazwa**: domyślnie „Zakupy”;
- **Kto może otworzyć**: zalogowani do panelu, z kodem PIN (4 cyfry), każdy w sieci domowej
  (wygodne na tablecie w kuchni) albo wyłączony (lista znika z panelu);
- **W aplikacji vclu (przez chmurę)**: lista w telefonie także w sklepie, opcjonalnie z PIN-em
  w aplikacji i **rolami** z chmury (np. `domownicy, gosia`; znane role są do kliknięcia).
  Bez ról listę widzą wszyscy domownicy.

Krok **Kod** pokazuje różnicę i zapisuje to jako kod w `modules/plugins/vonxavier__zakupy.lua`. To ten
kod decyduje o dostępie, więc ludzie i agenci mogą go też napisać sami, w dowolnym module:

```lua
local zakupy = Plugin.getPlugin("@vonxavier/zakupy")
if zakupy then
    zakupy:dashboardAccess("lista", { name = "Zakupy", auth = "public",
        remote = { pin = false, roles = { "domownicy", "gosia" } } })
end
```

`auth` to `"session"`, `"pin"` (wtedy `pin = "1234"`), `"public"` albo `"off"`. Kod z kreatora
nadpisuje ręczne zmiany w tym pliku dopiero po pokazaniu różnicy.

## Listy

Na początku jest jedna lista, „Zakupy” (po aktualizacji z 1.0.0 trafiają na nią dotychczasowe
produkty). Kolejne tworzysz na dashboardzie w sekcji **Nowa lista** albo głosem
(„załóż listę Biedronka”). Nazwę każdej listy zmienisz polem „Zmień nazwę listy”, a listę
usuniesz przyciskiem „Usuń listę” (trzeba przytrzymać; razem z jej produktami; ostatniej listy
nie da się usunąć). Do 10 list, nazwa do 40 znaków, nazwy się nie powtarzają (wielkość liter
i polskie znaki nie mają znaczenia).

Pierwsza lista jest domyślna: dodawanie bez podania listy trafia na nią. „Kupiłem mleko”
bez listy szuka produktu na wszystkich listach; jeśli to samo jest na kilku, plugin prosi
o wskazanie listy.

## Dashboard

Każda lista ma swoją sekcję:

- lista: dotknięcie odhacza produkt jako kupiony, krzyżyk go usuwa, a pole na dole dopisuje
  jeden produkt albo kilka naraz, np. `mleko, 2 chleby i masło`;
- „Usuń kupione”: zdejmuje z listy odhaczone;
- „Wyczyść wszystko”: trzeba przytrzymać, czyści tę jedną listę;
- „Zmień nazwę listy” i „Usuń listę”.

Pozycje dopisane w ostatniej godzinie mają przy sobie znacznik „nowe: 5 min temu”, a na dole
liczy je „Nowe w ostatniej godzinie”. Dashboard odświeża się co 5 s, więc widzi to każdy, kto ma
go otwartego. Telefon, na którym dashboard nie jest otwarty, dostanie powiadomienie dopiero
z modułu (niżej).

## Powiadomienia o nowych pozycjach

Plugin sam nie wyśle powiadomienia: vclu nie ma jeszcze dla pluginów uprawnienia `notify`, a plugin
nie może wywoływać metod innego pluginu (np. Telegrama). Daje za to zdarzenie `onAdded`, a wysyła
moduł, bo to Ty decydujesz, dokąd idzie powiadomienie. Przykład z pluginem Telegram
(`modules/zakupy_powiadomienia.lua`):

```lua
local zakupy = Plugin.getPlugin("@vonxavier/zakupy")
local tg = Plugin.getPlugin("@vclu/telegram")

if zakupy and tg then
    zakupy:onAdded(function(ev)
        tg:send("🛒 " .. ev.text)   -- np. „Dodano („Biedronka”): mleko, chleb.”
    end)
end
```

Żeby dostali go wszyscy domownicy, `chatId` pluginu Telegram ustaw na wspólną grupę.

`ev` to `{ list = { id, name }, added, restored, increased, text, source }`:

- `added`, `restored` (kupiony wrócił na listę), `increased` (większa ilość): nazwy produktów;
- `text`: gotowe zdanie po polsku;
- `source`: skąd to przyszło, `"dashboard"`, `"action"` (głos, agent) albo `"module"`.
  Dashboard nie przekazuje, kto dopisał, więc plugin tego nie zna.

Produkt, który już był na liście, powiadomienia nie wywołuje. Każde dopisanie to osobne
zdarzenie, więc kilka pozycji dopisywanych po jednej da kilka wiadomości.

## Głos i agenci

Plugin daje akcje, które asystent głosowy albo agent wywołuje sam, gdy użytkownik o to prosi.
„Dodaj mleko i chleb do listy zakupów” to `add` z `item = "mleko i chleb"`.

| Akcja | Parametry | Co robi |
|---|---|---|
| `add` | `item`, `list` | dodaje jeden albo kilka produktów (`mleko, chleb i masło`, `2 mleka`, `mleko x2`) na listę (domyślnie pierwszą) |
| `remove` | `item`, `list` | usuwa produkty z listy |
| `done` | `item`, `list` | odhacza jako kupione („kupiłem mleko”) |
| `list` | `list` | co jest do kupienia: z jednej listy albo ze wszystkich, z gotowym zdaniem do przeczytania (`text`) |
| `clear_done` | `list` | usuwa kupione z jednej listy albo ze wszystkich |
| `clear_all` | `list`, `confirm` | czyści listę (przy kilku trzeba ją podać); tylko z `confirm = true`, po potwierdzeniu użytkownika |
| `lists` | | jakie są listy i ile czeka na każdej |
| `create_list` | `name` | tworzy listę |
| `rename_list` | `list`, `name` | zmienia nazwę listy |
| `delete_list` | `list`, `confirm` | usuwa listę z produktami; tylko z `confirm = true` |

`list` to nazwa listy, wielkość liter i polskie znaki nie mają znaczenia, wystarczy początek
nazwy (`biedr`). „Dodaj mleko do Biedronki” to `add` z `item = "mleko"`, `list = "Biedronka"`.

Każda akcja zwraca też `text`: krótkie zdanie po polsku, co się stało.

### Jak plugin rozumie produkty

- Kilka produktów rozdzielają przecinki, średniki, „ i ” oraz „ oraz ”. Liczba z przecinkiem
  zostaje: `mleko 3,2%` to jeden produkt.
- Ilość: `2 mleka`, `2x mleko`, `mleko x2`. Liczba przed jednostką jest częścią nazwy:
  `2 kg ziemniaków` to jeden produkt o takiej nazwie.
- Wielkość liter i polskie znaki nie mają znaczenia: `Maslo` to `masło`.
- Produkt, który już jest na liście, nie pojawia się drugi raz: bez ilości zostaje, jak był,
  z ilością (`2 mleka`) ilość rośnie. Kupiony produkt wraca na listę.
- `remove` i `done` przyjmują pełną nazwę albo jej początek, jeśli pasuje do jednego produktu
  (`chl` → `chleb`). Gdy pasuje do kilku albo do żadnego, nic się nie zmienia i akcja mówi dlaczego.

## Kod w module

```lua
local zakupy = Plugin.getPlugin("@vonxavier/zakupy")

zakupy:add("mleko, 2 chleby i masło")             -- pierwsza lista
zakupy:add("kawa", "Biedronka")                   -- lista po nazwie
zakupy:done("mleko")

for _, it in ipairs(zakupy:items()) do
    Logger:info(it.list .. ": " .. it.label .. " x" .. it.qty .. (it.done and " (kupione)" or ""))
end

local off = zakupy:onChange(function(items, listId)
    Logger:info("lista zakupów: " .. #items)
end)
-- off() wyrejestrowuje
```

### API

`listRef` to nazwa listy (jak w akcjach) albo jej `id`. Bez niej: pierwsza lista przy dodawaniu,
wszystkie listy przy reszcie.

| | |
|---|---|
| `zakupy:add(text, listRef)` | dodaje; zwraca `{ added, increased, already, restored, list, text }` albo `nil, błąd` |
| `zakupy:remove(text, listRef)`, `zakupy:done(text, listRef)` | usuwa, odhacza; `nil, błąd`, gdy któregoś produktu nie ma (albo jest na kilku listach) |
| `zakupy:items(listRef)` | kopia: `{ id, listId, list, label, done, qty, addedAt }`, lista po liście, niekupione pierwsze |
| `zakupy:pending(listRef)` | `{ items, count, text }`: co zostało do kupienia |
| `zakupy:clearDone(listRef)` | usuwa kupione; zwraca liczbę usuniętych |
| `zakupy:clearAll(listRef)` | czyści listę; przy kilku listach trzeba ją podać (`nil, błąd`) |
| `zakupy:lists()` | `{ { id, name, count, total } }`, pierwsza jest domyślna |
| `zakupy:createList(name)`, `zakupy:renameList(listRef, name)`, `zakupy:deleteList(listRef)` | zarządzanie listami; `nil, błąd`, gdy nazwa jest zajęta, listy nie ma albo to ostatnia |
| `zakupy:onChange(fn(items, listId))` | po każdej zmianie, `items` ze wszystkich list, `listId` listy, która się zmieniła (`nil`, gdy kilku); zwraca funkcję, która wyrejestrowuje `fn` |
| `zakupy:onAdded(fn(ev))` | gdy coś nowego trafia na listę (sekcja o powiadomieniach); zwraca funkcję, która wyrejestrowuje `fn` |

`addedAt` to czas ostatniego dopisania produktu, także gdy wrócił na listę albo urosła ilość.

## Ograniczenia

- Do 10 list, na każdej do 200 pozycji, nazwa produktu do 100 znaków, listy do 40.
- Bez kategorii w obrębie listy.
- Dashboard buduje sekcje po zmianie listy w ułamku sekundy; gdyby się nie odświeżył, wyłącz i włącz plugin (w logu będzie ostrzeżenie).
- Odmiana nie jest rozpoznawana: `2 mleka` i `mleko` to dwa różne produkty.
- Dashboard, pole „Dodaj”, lista i akcje wymagają vclu 1.13 (dashboardy pluginów i
  `dashboardAccess`, widgety `input` i `list`, akcje pluginów).
