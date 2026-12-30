# Lista zakupów

Wspólne listy zakupów domu, np. osobna na każdy sklep: na dashboardzie, z asystenta głosowego
albo agenta i z kodu w module. Listy są zapisane w pluginie i przetrwają
restart vclu. Plugin zgłasza też każdą nową pozycję, a krótki moduł zamienia to na powiadomienie
w aplikacji vclu u wszystkich domowników (przez chmurę vclu, bez Telegrama).
Plugin nie potrzebuje żadnych uprawnień: nie łączy się z siecią ani z urządzeniami.
Wymaga vclu 1.15.

## Nowe w 1.6.1

- Pole kreatora **Zbieraj dopisania przez** jest teraz wymagane (wpisz np. `20`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Strona z kafelkami

Kreator (ustawienie **Strona z kafelkami**, domyślnie włączone) zapisuje w module stronę `/d/zakupy`:

- **lista**: u góry nazwa, ile zostało i kółko postępu; pod spodem przyciski list z liczbą rzeczy do
  kupienia (przy więcej niż trzech listach strzałka pokazuje następne). Dotknięcie produktu odhacza go
  albo cofa, ołówek otwiera edycję. Kafelek ma wysokość na 2, 4, 6 albo 10 pozycji, zależnie od listy,
  a dłuższa lista ma strony;
- **Co kupić?**: dopisuje do wybranej listy jeden albo kilka produktów (`mleko, 2 chleby i masło`);
- **edycja** (po dotknięciu ołówka, na samej górze strony): ilość − / +, usunięcie, nowa nazwa;
  zamyka się przyciskiem „Gotowe” albo sama po 3 minutach;
- **Opcje** (przycisk na liście): zmiana nazwy listy, nowa lista, „Wyczyść listę” i „Usuń listę”
  (oba trzeba przytrzymać); zamykają się same po 5 minutach;
- **Usuń kupione**: pojawia się, gdy na liście jest coś kupionego;
- **Szybkie dodawanie**: produkty najczęściej dopisywane do tej listy, na pierwszej liście uzupełnione
  zwykłymi zakupami. „Zmień” pozwala usunąć podpowiedź; dopisywany znowu produkt jest liczony od nowa.
  Liczenie zaczyna się od wersji 1.5.0.

Wybrana lista, otwarta edycja i opcje są wspólne dla wszystkich ekranów (plugin nie rozróżnia osób).
Strona wymaga zalogowania. W aplikacji vclu widzą ją wszyscy domownicy, chyba że wyłączysz
**Dostęp w aplikacji vclu**. Krok **Dashboardy** (nazwa, PIN, role) dotyczy tylko prostej strony.

Dotychczasowa strona `/d/zakupy_lista`, opisana niżej, powstaje obok tylko po włączeniu
**Także prosta strona z listami** albo gdy strona z kafelkami jest wyłączona.

Kafelki można też wstawić na własną stronę w module: `zakupy.lista` (`rows` 2 do 12, `pager`),
`zakupy.edytor` i `zakupy.czeste` (`rows` 1 do 4).

## Kto otwiera listę

Prosta strona jest pod `/d/zakupy_lista`, domyślnie tylko dla zalogowanych do panelu. Kto jeszcze ją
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

## Prosta strona

Na co dzień każda lista to karta z tytułem „<nazwa> - do kupienia” (np. „Apteka - do kupienia”),
pozycjami, polem dopisywania i małym przyciskiem **⋮** pod spodem. Sekcji bez listy nie widać.

vclu ma stałe etykiety, więc nazwa jest wpisana w tytuł przy budowie dashboardu. Po utworzeniu,
zmianie nazwy lub usunięciu listy plugin buduje dashboard na nowo, a aplikacja pokaże nowy tytuł
po zamknięciu i otwarciu (zachowuje układ, który ma).

- lista: dotknięcie odhacza produkt jako kupiony, krzyżyk go usuwa, a pole na dole dopisuje
  jeden produkt albo kilka naraz, np. `mleko, 2 chleby i masło`;
- **⋮** („Opcje listy”) rozwija opcje tej jednej listy: „Usuń kupione”, „Wyczyść wszystko”
  (przytrzymać), „Popraw pozycję” (tylko na vclu przed 1.17: nowsze poprawiają stuknięciem w napis),
  „Zmień nazwę listy” i „Usuń listę” (przytrzymać).
  W polu „Popraw pozycję” wpisz starą i nową nazwę rozdzielone `>`, np. `śmietana 18% > śmietana 36%`
  (może też być `->`, `=>` albo `→`); wystarczy początek starej nazwy, o ile pasuje do jednej pozycji; Dotknięcie ⋮ jeszcze raz je zwija,
  a bez tego zwijają się same po 5 minutach. Naraz jest otwarte jedno menu.

vclu nie ma widżetu menu ani zwijanych sekcji, więc ⋮ to zwykły przycisk, który pokazuje i chowa
pozostałe kafelki (opcja `visible`). Otwarte menu jest wspólne dla wszystkich, którzy mają dashboard
otwarty (plugin nie rozróżnia osób).

Nową listę dodajesz polem „Nowa lista” na samym dole (znika, gdy jest już 10 list).

Pozycje dopisane w ostatniej godzinie mają przy sobie znacznik „nowe: 5 min temu”. Dashboard
odświeża się co 5 s, więc widzi to każdy, kto ma go otwartego. Telefon, na którym dashboard nie jest
otwarty, dostaje powiadomienie z modułu (niżej).

Dashboard jest zbudowany raz, ze stałymi miejscami na 10 list. Utworzenie, zmiana nazwy i usunięcie
listy działają od razu, bez przeładowania pluginu i bez ponownego budowania dashboardu.

## Powiadomienia o nowych pozycjach

Powiadomienie na telefon wysyła chmura vclu (`Cloud.notify`) i pokazuje je aplikacja vclu jako push,
więc domownicy nie potrzebują żadnej dodatkowej aplikacji. Plugin nie ma dostępu do `Cloud`
(to API modułów), dlatego daje zdarzenie `onAdded`, a wysyła je moduł. **Moduł zapisuje kreator
wtyczki**, niczego nie kopiujesz ręcznie:

1. W panelu vCLU wejdź w **Plugins → Lista zakupów → Configure** (kreator).
2. Zostaw zaznaczone **Powiadomienia w aplikacji vclu o nowych pozycjach**. Drugie pole,
   **Powiadom, gdy wszystko z listy zostanie kupione**, włącza powiadomienie „Wszystko kupione”, gdy
   ktoś zaznaczy ostatnią pozycję listy. Ustaw, przez ile sekund
   zbierać dopisania w jedno powiadomienie (domyślnie 20 s) i kto je dostaje (wszyscy domownicy albo
   tylko administratorzy).
3. W kroku „Kod modułu” kliknij **Zapisz**. vCLU zapisze `modules/plugins/vonxavier__zakupy.lua`
   (ten sam plik, w którym kreator trzyma dostęp do dashboardu).
4. W **Editor** kliknij **Reload Lua Runtime**. W logu powinno być `[Zakupy] powiadomienia włączone`.

Bez tego plugin minutę po starcie pisze w logu `no module listens to onAdded`.
Masz z wersji 1.2.2 ręcznie wgrany `modules/zakupy_powiadomienia.lua`? Usuń go, bo powiadomienia
przychodziłyby podwójnie.

Kreator pisze mniej więcej taki kod:

```lua
local zakupy = Plugin.getPlugin("@vonxavier/zakupy")
if zakupy and Cloud then
    zakupy:onAdded(function(ev)
        Cloud.notify{
            title = "Zakupy: " .. ev.list.name,
            body = ev.text,                       -- np. „Dodano („Biedronka”): mleko, chleb.”
            tag = "zakupy-" .. ev.list.id,        -- nowsze powiadomienie z tej listy zastępuje starsze
            open = "zakupy",                      -- dotknięcie otwiera dashboard z listą
        }
    end, { delay = 20 })
end
```

`to` pomijasz, bo wtedy powiadomienie dostają wszyscy domownicy (`"all"`). Można je zawęzić:
`to = "admins"` albo lista osób (`"cloud:<id>"`).

**Po co `delay`.** Chmura przyjmuje 5 powiadomień na minutę i 30 na godzinę na dom, a produkty
dopisuje się zwykle po jednym. Z `{ delay = 20 }` plugin czeka 20 s od pierwszego dopisanego
produktu i wysyła jedno zdarzenie na listę ze wszystkim, co w tym czasie doszło („Dodano: mleko,
chleb, masło.”). Bez `delay` każdy produkt to osobne zdarzenie. Można podać 0 do 600 s.

**Co trzeba mieć.** Vclu sparowane z chmurą, aplikację vclu u każdego domownika i włączone
powiadomienia: w aplikacji menu ⋮ → **Powiadomienia** (jest tam też **Wyślij testowe
powiadomienie**). Zwykłe wiadomości trafiają na kanał „Wiadomości z domu”.

`ev` to `{ list = { id, name }, added, restored, increased, text, source }`:

- `added`, `restored` (kupiony wrócił na listę), `increased` (większa ilość): nazwy produktów;
- `text`: gotowe zdanie po polsku;
- `source`: skąd to przyszło, `"dashboard"`, `"action"` (głos, agent), `"module"` albo `"mixed"`
  (w jednym oknie `delay` dopisano z kilku źródeł).

Plugin nie wie, kto dopisał (dashboard tego nie przekazuje), więc powiadomienie dostaje też osoba,
która dopisała produkt, i nie da się go od niej odciąć. Produkt, który już był na liście,
powiadomienia nie wywołuje, tak samo jak odhaczanie i usuwanie.

## Głos i agenci

Plugin daje akcje, które asystent głosowy albo agent wywołuje sam, gdy użytkownik o to prosi.
„Dodaj mleko i chleb do listy zakupów” to `add` z `item = "mleko i chleb"`.

| Akcja | Parametry | Co robi |
|---|---|---|
| `add` | `item`, `list` | dodaje jeden albo kilka produktów (`mleko, chleb i masło`, `2 mleka`, `mleko x2`) na listę (domyślnie pierwszą) |
| `remove` | `item`, `list` | usuwa produkty z listy |
| `edit` | `item`, `to`, `list` | poprawia nazwę pozycji („zmień śmietanę 18% na 36%”): zostaje na miejscu i zachowuje stan kupione; `x3` w nowej nazwie ustawia ilość |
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
| `zakupy:edit(old, new, listRef)` | poprawia nazwę jednej pozycji; `{ from, to, text }` albo `nil, błąd` (nie ma jej, pasuje do kilku, nowa nazwa już jest na liście); nie wywołuje `onAdded` |
| `zakupy:remove(text, listRef)`, `zakupy:done(text, listRef)` | usuwa, odhacza; `nil, błąd`, gdy któregoś produktu nie ma (albo jest na kilku listach) |
| `zakupy:items(listRef)` | kopia: `{ id, listId, list, label, done, qty, addedAt }`, lista po liście, niekupione pierwsze |
| `zakupy:pending(listRef)` | `{ items, count, text }`: co zostało do kupienia |
| `zakupy:clearDone(listRef)` | usuwa kupione; zwraca liczbę usuniętych |
| `zakupy:clearAll(listRef)` | czyści listę; przy kilku listach trzeba ją podać (`nil, błąd`) |
| `zakupy:lists()` | `{ { id, name, count, total } }`, pierwsza jest domyślna |
| `zakupy:createList(name)`, `zakupy:renameList(listRef, name)`, `zakupy:deleteList(listRef)` | zarządzanie listami; `nil, błąd`, gdy nazwa jest zajęta, listy nie ma albo to ostatnia |
| `zakupy:onChange(fn(items, listId))` | po każdej zmianie, `items` ze wszystkich list, `listId` listy, która się zmieniła (`nil`, gdy kilku); zwraca funkcję, która wyrejestrowuje `fn` |
| `zakupy:onCompleted(fn(ev))` | gdy ktoś zaznaczy jako kupioną ostatnią otwartą pozycję listy (`ev = { list = { id, name }, total, text }`); dopisanie, usunięcie i wyczyszczenie nie wywołują; lista, która już jest cała kupiona, wywoła je znów dopiero po tym, jak znów będzie miała coś do kupienia; zwraca funkcję, która wyrejestrowuje `fn` |
| `zakupy:onAdded(fn(ev), { delay })` | gdy coś nowego trafia na listę (sekcja o powiadomieniach); `delay` w sekundach łączy serię dopisań w jedno zdarzenie; zwraca funkcję, która wyrejestrowuje `fn` |

`addedAt` to czas ostatniego dopisania produktu, także gdy wrócił na listę albo urosła ilość.

## Ograniczenia

- Do 10 list, na każdej do 200 pozycji, nazwa produktu do 100 znaków, listy do 40.
- Bez kategorii w obrębie listy.
- Odmiana nie jest rozpoznawana: `2 mleka` i `mleko` to dwa różne produkty.
- Kafelki wymagają vclu 1.15 (`plugin:widget`).

## Zmiany

### 1.6.0
- Prosta strona z listami (druga zakładka, ustawienie „Także prosta strona z listami”): stuknięcie w
  napis pozycji zmienia go w pole edycji (Enter zapisuje, Esc anuluje). Wymaga vclu 1.17. Na starszym
  vclu plugin sam wraca do pola „Popraw pozycję” w menu ⋮. Strona z kafelkami ma edycję od 1.5.0.

### 1.5.1
- Poprawka: strony z kafelkami nie było w aplikacji vclu, bo kreator nie przekazuje jej ustawień z kroku
  Dashboardy. Decyduje o tym nowe ustawienie **Dostęp w aplikacji vclu**, domyślnie włączone.
  Po aktualizacji zapisz kreator ponownie i przeładuj Lua.

### 1.5.0
- Strona z kafelkami `/d/zakupy` w stylu Zadań Pro: przyciski list, postęp, odhaczanie całym wierszem,
  edycja ilości i nazwy, opcje na żądanie, szybkie dodawanie najczęstszych produktów. Prosta strona
  tylko na życzenie. Powiadomienia otwierają nową stronę. Listy, akcje głosowe i API bez zmian.
- Po aktualizacji zapisz kreator ponownie i przeładuj Lua. Wymaga vclu 1.15.

### 1.2.3
- Moduł powiadomień zapisuje kreator wtyczki (`form.json`, krok „Kod modułu”) do
  `modules/plugins/vonxavier__zakupy.lua`: włączenie, czas zbierania dopisań, odbiorcy.
  Nie trzeba już kopiować pliku. Dostęp do dashboardu z kroku Dashboardy zostaje w tym samym pliku.
- Plik `zakupy_powiadomienia.lua` z 1.2.2 usunięty z pakietu.

### 1.2.2
- Moduł powiadomień jest w pakiecie wtyczki (`zakupy_powiadomienia.lua`) z instrukcją jako płaski plik
  `modules/zakupy_powiadomienia.lua`. Poprzednia instrukcja (`modules/zakupy_powiadomienia/init.lua`)
  nie działała bez dopisania `require` w `modules/init.lua`.
- Gdy żaden moduł nie słucha `onAdded`, plugin minutę po starcie pisze o tym w logu.

### 1.4.0
- Edycja pozycji: akcja `edit` dla głosu i agentów („zmień śmietanę 18% na 36%”), `zakupy:edit()`
  i pole „Popraw pozycję” w menu ⋮ listy. Wzorzec dla głosu: udostępnij akcję `edit` w kroku Akcje kreatora.

### 1.3.0
- Powiadomienie „Wszystko kupione” (`onCompleted`), gdy ktoś zaznaczy ostatnią pozycję listy. Kreator ma
  na to osobne pole (domyślnie włączone); po aktualizacji zapisz kreator ponownie i przeładuj Lua.

### 1.2.4
- Dashboard: nazwa listy w tytule karty („Apteka - do kupienia”), bez osobnego kafelka „Lista”
  i bez napisu „Lista jest pusta”.

### 1.2.1
- Poprawka: `plugin:setTimeout` w runtime vclu 1.13 przyjmuje `(fn, ms)`, a dokumentacja `(ms, fn)`.
  W 1.2.0 kończyło się to błędem przy otwieraniu menu ⋮ na dashboardzie i przy dopisywaniu pozycji,
  gdy moduł słucha `onAdded` z `delay` (zbieranie serii do jednego powiadomienia). Plugin działa
  teraz z obiema kolejnościami.

### 1.2.0
- Wiele list (do 10, np. po jednej na sklep), menu ⋮ listy na dashboardzie, `onAdded` dla powiadomień.
