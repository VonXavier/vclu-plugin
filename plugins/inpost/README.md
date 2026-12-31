# InPost Paczki: instrukcja krok po kroku

Plugin pilnuje Twoich paczek InPost i daje znać Grentonowi, gdy:

- pojawi się **nowa paczka**,
- paczka jest **gotowa do odbioru** w paczkomacie,
- paczka została **odebrana**.

Do tego przyjdzie **powiadomienie w aplikacji vCLU** na telefony domowników (przez chmurę vCLU).

Instrukcja jest dla osoby, która nie zna Lua. Wszystko ustawiasz **klikając w panelu vCLU**
(kreator pluginu). Nie musisz pisać ani wklejać kodu.

## 1. Co plugin robi, a czego nie

1. Co kilka minut czyta Twojego Gmaila (tylko do odczytu) i szuka maili od InPost.
2. Wyciąga z nich 24-cyfrowe numery przesyłek.
3. Pyta publiczne API InPost o status każdej paczki (bez logowania, bez klucza InPost).
4. Gdy status się zmieni, wysyła sygnał do wskazanych wyjść Grentona i powiadomienie do aplikacji vCLU.

**Ograniczenia, które warto znać od razu:**

- Plugin potrzebuje maila z numerem przesyłki. InPost nie udostępnia publicznie listy
  paczek wysłanych na Twój numer telefonu.
- Plugin **nie zmienia sam żadnych obiektów vCLU** (to celowe zabezpieczenie vCLU).
  Sygnały do Grentona wysyła krótki moduł, który **pisze za Ciebie kreator** (krok 5).
- **Liczba paczek nie trafi do Grentona jako liczba.** Wirtualny moduł DOUT8T ma tylko
  wejście analogowe, którego wartości vCLU nie ustawia z kodu. Zamiast liczby dostajesz
  cztery "poziomy": wyjście ON, gdy czeka co najmniej 1, 2, 3 albo 4 paczki.
- Kod odbioru, numer telefonu i termin odbioru plugin bierze z maila „Paczka już na Ciebie czeka” (od wersji 0.4.0). Bez takiego maila w skrzynce ich nie zna.

## 2. Co będzie potrzebne

- Działający vCLU w wersji **1.13 lub nowszej** (plugin korzysta z kreatora i uprawnień
  pluginów) i dostęp do jego panelu WWW (adres `http://<adres-vclu>:8080`).
- Konto Gmail, na które przychodzą powiadomienia InPost.
- Do Grentona: vCLU skonfigurowany jako **CLU** (z modułami) oraz komputer z
  Grenton Object Managerem w tej samej sieci lokalnej co vCLU.

## 3. Instalacja pluginu

1. W panelu vCLU wejdź w **Plugins**.
2. W sekcji **Repositories** sprawdź, czy jest repozytorium z tym pluginem. Jeśli nie,
   dodaj je (nazwa i adres URL): [`https://github.com/VonXavier/vclu-plugin`](https://github.com/VonXavier/vclu-plugin).
3. W zakładce **Available** znajdź **InPost Paczki** i kliknij **Install**.
4. Okno instalacji pokaże, do czego plugin sięga: **internet** (tylko trzy adresy: API InPost,
   `oauth2.googleapis.com` i `gmail.googleapis.com`) oraz **MQTT** (tylko temat `vclu/inpost/#`,
   do ręcznego dodawania numerów). Zatwierdź.
5. Plugin pojawi się w **Installed**. Śledzenie paczek ruszy dopiero po przejściu kreatora (krok 5).

### Aktualizacja z wersji 0.2.x lub 0.3.x do 0.4.0

Po aktualizacji (0.3.0 dodało powiadomienia, 0.4.0 kod odbioru) wejdź w **Plugins → InPost Paczki → Konfiguruj**, przejdź kreator i kliknij **Zapisz**
w kroku „Kod modułu". Dopiero wtedy vCLU zapisze nowy moduł z powiadomieniami. Potem kliknij **Reload Lua Runtime**.
Jeśli w module zostało `paczki:track("...")` ze starym numerem testowym, możesz je usunąć.

### Aktualizacja z wersji 0.1.x

1. W **Plugins → Installed** zaktualizuj plugin (albo odinstaluj i zainstaluj ponownie).
   Jeśli karta pluginu pokazuje **czeka na zgodę**, kliknij **Zezwól**.
2. W **Editor** usuń (albo zmień nazwę) stary moduł `modules/inpost.lua`. Gdyby został, obok
   modułu z kreatora działałby drugi i impulsy dla Grentona wysyłałyby się podwójnie.
3. Przejdź kreator (krok 5). Dane Google wpisz w nim od nowa. Kreator trzyma je w bezpiecznym
   miejscu, a nie w pliku z kodem.
4. W **Editor** kliknij **Reload Lua Runtime**.

## 4. Dane z Google (Gmail)

Aby vCLU mogło czytać Gmaila, Google wymaga własnych danych dostępowych. Potrzebujesz
trzech wartości: `clientId`, `clientSecret` i `refreshToken`. Robisz to **raz**.

Nazwy przycisków w Google zmieniają się od czasu do czasu. Jeśli czegoś nie widzisz,
szukaj pozycji o podobnej nazwie.

### 4.1 Projekt w Google Cloud

1. Otwórz [Google Cloud Console](https://console.cloud.google.com) i zaloguj się kontem Google z tym Gmailem.
2. Kliknij listę projektów na górnym pasku → **New project** → nazwa np. `vCLU InPost` → **Create**.
3. Upewnij się, że ten projekt jest wybrany.

### 4.2 Włączenie Gmail API

1. Otwórz [Gmail API w Google Cloud](https://console.cloud.google.com/apis/library/gmail.googleapis.com)
2. Kliknij **Enable**. Jeśli widzisz, że API jest już włączone, przejdź dalej.

### 4.3 Ekran zgody OAuth

1. Otwórz [**Google Auth Platform**](https://console.cloud.google.com/auth/overview) (w starszym widoku: **APIs & Services → OAuth consent screen**).
2. Jeśli widzisz **Get started**, kliknij i wpisz nazwę aplikacji (np. `vCLU InPost`)
   oraz swój adres e-mail.
3. Jako odbiorców wybierz **External** (zwykłe konto Gmail).
4. W zakładce [**Audience**](https://console.cloud.google.com/auth/audience) w sekcji **Test users** dodaj swój adres Gmail.
5. **Ważne:** w trybie **Testing** token wygasa po 7 dniach i plugin przestanie czytać
   pocztę. Przełącz aplikację na **In production** (przycisk w zakładce **Audience**).
   Google pokaże ostrzeżenie o niezweryfikowanej aplikacji. To Twoja własna aplikacja,
   więc przy zgodzie wybierz **Advanced → Go to ... (unsafe)**.

### 4.4 Identyfikator klienta

1. W Google Auth Platform otwórz [**Clients**](https://console.cloud.google.com/auth/clients) → **Create client**.
2. Typ aplikacji: **Web application**. Nie wybieraj "Desktop app": OAuth Playground
   z takim klientem kończy się błędem `redirect_uri_mismatch`.
3. Nazwa np. `vCLU InPost`.
4. W sekcji **Authorized redirect URIs** kliknij **Add URI** i wpisz dokładnie
   (bez spacji i bez ukośnika na końcu):

```text
https://developers.google.com/oauthplayground
```

5. Kliknij **Create**. Skopiuj **Client ID** (kończy się na `.apps.googleusercontent.com`)
   i **Client secret**.
6. Zmiany w Google mogą zacząć działać dopiero po kilku minutach. Jeśli w kroku 4.5
   pojawi się błąd, odczekaj chwilę i spróbuj ponownie.

### 4.5 Refresh token

1. Otwórz [Google OAuth 2.0 Playground](https://developers.google.com/oauthplayground)
2. Kliknij **koło zębate** (prawy górny róg) i zaznacz **Use your own OAuth credentials**.
3. Wklej **Client ID** i **Client secret** z kroku 4.4 i zamknij okno ustawień.
4. W polu zakresów w **Step 1** wpisz dokładnie (bez spacji i bez niczego dookoła):

```text
https://www.googleapis.com/auth/gmail.readonly
```

5. Kliknij **Authorize APIs**, wybierz swoje konto i zaakceptuj dostęp.
6. W **Step 2** kliknij **Exchange authorization code for tokens**.
7. Skopiuj wartość **refresh_token**. Nie kopiuj `access_token`, bo ten wygasa po godzinie.

Jeśli `refresh_token` się nie pojawi, wejdź na [stronę uprawnień konta Google](https://myaccount.google.com/permissions),
usuń zgodę dla swojej aplikacji i powtórz kroki 5 i 6.

Masz teraz trzy wartości. **Nie wysyłaj ich nikomu i nie umieszczaj ich w GitHubie.**

## 5. Kreator w vCLU

Dane z Google i wyjścia Grentona wpisujesz w kreatorze, a vCLU samo zapisuje potrzebny moduł.
Nie musisz tworzyć żadnego pliku ani wklejać kodu.

### 5.1 Otwórz kreator

W panelu vCLU wejdź w **Plugins**, znajdź **InPost Paczki** na liście **Installed** i kliknij **Konfiguruj**.

### 5.2 Krok „Ustawienia"

| Pole | Co wpisać |
|---|---|
| Szukaj numerów paczek w Gmailu | Zostaw włączone |
| Google: Client ID | Z kroku 4.4 (kończy się na `.apps.googleusercontent.com`) |
| Google: Client secret | Z kroku 4.4 (pole ukryte) |
| Google: Refresh token | Z kroku 4.5, `refresh_token` (nie `access_token`; pole ukryte) |
| Które maile przeszukiwać | Zostaw domyślne, chyba że chcesz zmienić (krok 5.6) |
| Sprawdzaj pocztę co | Domyślnie 300 s |
| Sprawdzaj status paczek co | Domyślnie 600 s |
| Cecha CLU: liczba czekających paczek | Opcjonalnie, krok 7.6. Np. `CLU221000290.paczki_czeka` |
| Skrypt CLU po zmianie liczby | Opcjonalnie, krok 7.6 |
| Powiadomienia w aplikacji vCLU | Zostaw włączone. Wymaga, żeby vCLU było połączone z chmurą vCLU i żeby aplikacja vCLU była zainstalowana na telefonach |
| Pokaż kod odbioru i telefon w powiadomieniu | Domyślnie wyłączone. Włącz, jeśli chcesz mieć kod w telefonie (patrz 5.4a) |
| Powiadom też o nowej paczce w drodze | Włączone: dostaniesz też krótką wiadomość o nowej paczce. Wyłączone: tylko „czeka w paczkomacie” i „odebrana” |
| Kto dostaje powiadomienia | Wszyscy domownicy albo tylko administratorzy |
| Wyjścia DOUT (7 pól) | Ścieżki wyjść Grentona z kroku 7.4. Możesz zostawić puste i wrócić po kroku 7 |

Tokeny (`Client secret`, `Refresh token`) vCLU przechowuje osobno, w pliku ustawień
pluginu, a nie w pliku z kodem. Panel po zapisie nie pokazuje ich wartości, tylko to, że są ustawione.

Kliknij **Dalej**. Kreator nie pozwoli przejść dalej, dopóki wymagane pola są puste lub błędne.

### 5.3 Krok „Kod modułu"

Kreator pokazuje kod, który zapisze (różnicę względem obecnego pliku). Nie musisz go czytać ani zmieniać.
Kliknij **Zapisz**. vCLU zapisze go do pliku `modules/plugins/vonxavier__inpost.lua`
i sam włączy go przy starcie. Nie dopisuj nic do `modules/init.lua`.

### 5.4 Uruchom i sprawdź

1. Otwórz **Editor** i kliknij żółty przycisk **Reload Lua Runtime**.
2. W zakładce **Lua Logs** powinien pojawić się wpis `[InPost] uruchomiono`.

Dopóki pola wyjść DOUT są puste, w logu nie będzie ostrzeżeń, a sygnały dla Grentona po prostu
nie są wysyłane. Samo śledzenie paczek już działa.

Jeśli w logu jest `[InPost] plugin ... nie jest wczytany`, sprawdź w **Plugins → Installed**, czy plugin ma
znaczek **enabled** i nie czeka na zgodę.

### 5.4a Powiadomienia w aplikacji vCLU

Powiadomienia wysyła moduł zapisany przez kreator (plugin sam nie ma jeszcze takiego uprawnienia w vCLU).
Dostajesz trzy rodzaje:

| Kiedy | Tytuł | Priorytet |
|---|---|---|
| Plugin znalazł nową paczkę (można wyłączyć) | Nowa paczka InPost | zwykły |
| Paczka czeka w paczkomacie | Paczka czeka w paczkomacie (z numerem paczkomatu) | wysoki |
| Paczka odebrana | Paczka odebrana | zwykły |

**Kod odbioru w powiadomieniu (opcjonalnie).** Po włączeniu pola „Pokaż kod odbioru i telefon” powiadomienie
„czeka w paczkomacie” zawiera kod odbioru, numer telefonu i termin odbioru, np.
`Gotowa do odbioru - paczkomat XXX01M. Kod odbioru: 123456, telefon +48700000000. Do 14.12 12:24`.
Dane plugin odczytuje z maila InPost „Paczka już na Ciebie czeka”. Jeśli mail przyjdzie po statusie
„czeka”, powiadomienie z kodem zastąpi wcześniejsze. Uwaga: powiadomienie idzie przez chmurę vCLU do osób
wybranych w polu „Kto dostaje powiadomienia”. Kod otwiera paczkomat, więc najlepiej wybierz
**Tylko administratorzy**. Plugin zapisuje kod tylko lokalnie w vCLU, usuwa go po odebraniu paczki
i nie wpisuje go do logów.

Powiadomienia o tej samej paczce zastępują się nawzajem, więc na telefonie zostaje jedno, ostatnie.
Chmura vCLU przyjmuje najwyżej 5 powiadomień na minutę i 30 na godzinę. Przy pierwszym uruchomieniu,
gdy plugin znajdzie kilka starszych paczek naraz, część powiadomień może się więc nie wysłać.
Jeśli w logu pojawi się `powiadomienie nie poszlo`, sprawdź w panelu vCLU, czy jest połączenie z chmurą.
Wyjścia Grentona działają niezależnie od powiadomień.

Po zmianie ustawień powiadomień zapisz kreator ponownie (krok „Kod modułu") i kliknij **Reload Lua Runtime**.

### 5.5 Jak to sprawdzić na prawdziwej paczce

Numery z maili plugin znajduje sam. Żeby sprawdzić go od razu:

1. W **Editor** otwórz `modules/plugins/vonxavier__inpost.lua`.
2. Pod linią `local paczki = inpost:create({ id = "paczki" })` dopisz:
   `paczki:track("TU_NUMER_24_CYFRY")` i wpisz numer starej, już odebranej paczki z maila od InPost.
3. **Save** i **Reload Lua Runtime**.
4. W **Lua Logs** zobaczysz `[InPost] nowa paczka ...`.
5. Po teście usuń tę linię (albo zostaw: numer, którego InPost nie zna, plugin sam przestaje śledzić po trzech próbach). Ręczna zmiana pliku jest bezpieczna: kreator przy następnym uruchomieniu
   pokaże różnicę i niczego nie nadpisze bez Twojej zgody.

### 5.6 Jak plugin wybiera maile

Domyślnie czyta maile od `inpost.pl` z ostatnich 3 dni, co 5 minut. Jeśli numer
przesyłki przychodzi z maili sklepu, zmień w kreatorze pole **Które maile przeszukiwać**, np. na
`from:(inpost.pl OR sklep.pl) newer_than:3d` (zamiast `sklep.pl` wpisz domenę sklepu).
Plugin szuka dowolnego 24-cyfrowego ciągu w treści maila, więc jeśli trafi się inny 24-cyfrowy ciąg,
też go potraktuje jako paczkę.

Przy pierwszym uruchomieniu plugin zobaczy też maile o paczkach z ostatnich 3 dni,
w tym już odebranych. Dostaniesz wtedy "nową paczkę" i od razu "odebraną". Żeby tego
uniknąć, wpisz krótszy okres, np. `newer_than:1d`.

## 6. Dane Google są wrażliwe

Dane dostępowe do Twojej poczty (tylko do odczytu) są zapisane w osobnym pliku ustawień pluginu
w katalogu danych vCLU, nie w kodzie modułu i nie w `.vclu.json`. Mimo to kopie zapasowe vCLU
(zakładka **Backup**) mogą zawierać pliki danych, więc nie udostępniaj ich innym.
Dostęp możesz w każdej chwili cofnąć na [stronie uprawnień konta Google](https://myaccount.google.com/permissions).

## 7. Przekazanie danych do Grentona, krok po kroku

Plugin sygnalizuje zdarzenia przez wyjścia cyfrowe **DOUT** wirtualnego modułu vCLU.
Object Manager widzi je jak zwykłe wyjścia Grentona.

Potrzebujesz **co najmniej 4 wolnych wyjść DOUT**:

| Wyjście | Rodzaj | Znaczenie |
|---|---|---|
| 1 | impuls (1 s) | nowa paczka |
| 2 | impuls (1 s) | paczka czeka w paczkomacie |
| 3 | impuls (1 s) | paczka odebrana |
| 4 | stan ON/OFF | czeka co najmniej 1 paczka |
| 5 do 7 (opcjonalnie) | stan ON/OFF | czekają co najmniej 2, 3, 4 paczki |

### 7.1 Sprawdź, czy masz wolne DOUT

1. W panelu vCLU wejdź w **Debug** → zakładka **Registry**.
2. W filtrze typu wybierz **DOUT** (albo wpisz `DOU` w wyszukiwarkę).
3. Każdy wiersz to jeden obiekt. Ścieżka ma postać `CLU123456789.DOU0123`. Cyfry będą u Ciebie inne.
4. **Nie używaj wyjść, które obsługują już inne urządzenia** (np. most do innych wtyczek).

Masz 4 wolne? Pomiń 7.2 i 7.3 i przejdź do 7.4. W kroku 8 sprawdzisz, czy Object Manager widzi te wyjścia.

### 7.2 Brakuje wyjść: dodaj moduł DOUT8T

1. W panelu wejdź w **Grenton** → zakładka **Modules** → **Add Module**.
2. Wybierz typ **DOUT8T** (8 wyjść DOUT, 8 wejść DIN) i zapisz.
3. Zakładka **Modules** jest widoczna tylko wtedy, gdy vCLU ma typ **CLU**. Typ wybiera się
   w kreatorze konfiguracji i po jego zakończeniu nie można go zmienić.
4. Po zmianie modułów kreator każe **zrestartować vCLU** i wykonać **discovery** w Object Managerze.
   Zrób to w kolejności opisanej w 7.3.

### 7.3 Object Manager: odśwież kontroler

1. Uruchom vCLU od nowa (restart usługi lub komputera).
2. W Object Managerze uruchom **CLU Discovery**. Komputer z OM i vCLU muszą być w tej samej sieci,
   a zapora nie może blokować UDP na porcie 1234.
3. Jeśli vCLU nie ma jeszcze w projekcie, dodaj go. Jeśli już jest, odśwież jego konfigurację
   (odczyt modułów kontrolera).
4. Sprawdź, że nowe wyjścia DOUT widać w projekcie.
5. Zapisz projekt i wyślij konfigurację do kontrolera.
6. **Nie edytuj ręcznie plików `om.lua` ani `user.lua`.** Object Manager zapisuje je od nowa
   przy każdej synchronizacji. Moduł pluginu zapisuje kreator (krok 5), więc niczego tam nie zmieniaj ręcznie.

Dokładne nazwy przycisków zależą od wersji Object Managera.

### 7.4 Zapisz ścieżki wyjść

1. Wróć do vCLU: **Debug → Registry**, typ **DOUT**.
2. Dla wyjść 1 do 4 skopiuj pełną ścieżkę z kolumny **Path**, np. `CLU123456789.DOU0123`.
3. Ścieżki zawsze bierz **ze swojego** Registry. Nie przepisuj ich z przykładów.
4. W vCLU ścieżka ma kropkę: `CLU123456789.DOU0123`. Object Manager zapisuje ją ze strzałką
   (`CLU123456789->DOU0123`). Moduł sam zamienia strzałkę na kropkę, więc zadziała każdy zapis.

### 7.5 Wpisz ścieżki w kreatorze

1. **Plugins → InPost Paczki → Konfiguruj**.
2. W kroku „Ustawienia" wpisz ścieżki w polach wyjść DOUT:
   - **nowa paczka (impuls)** → wyjście 1,
   - **paczka czeka w paczkomacie (impuls)** → wyjście 2,
   - **paczka odebrana (impuls)** → wyjście 3,
   - **czeka co najmniej 1 paczka (stan)** → wyjście 4.
3. Dla poziomów 2, 3 i 4 wpisz ścieżki kolejnych wolnych wyjść. Nieużywane zostaw puste.
4. Kliknij **Dalej**, w kroku „Kod modułu" **Zapisz**, potem w **Editor** **Reload Lua Runtime**.
5. W **Lua Logs** nie powinno być ostrzeżeń `nie znaleziono obiektu`. Jeśli są, sprawdź
   ścieżkę: musi być taka jak w **Debug → Registry**.

### 7.6 Sprawdź działanie

1. Zrób test z 5.5 (stary numer paczki).
2. Pierwsze wyjście da impuls 1 s ("nowa paczka"), a po chwili trzecie ("odebrana").
3. Obserwuj te wyjścia w **Debug → Registry** (wartość zmienia się 0 → 1 → 0) albo
   w Object Managerze po podłączeniu automatyki z kroku 8.

### 7.7 Gdy zmieni się liczba paczek

Poziomy (wyjście 4 i opcjonalnie 5 do 7) aktualizują się przy każdej zmianie statusu
oraz po każdym uruchomieniu vCLU, więc po restarcie nie zaczynają od zera.

### 7.6 Liczba paczek jako liczba na fizycznym CLU (opcjonalnie)

Wirtualne wyjścia DOUT8T dają tylko „poziomy” (czeka co najmniej 1, 2, 3, 4). Jeśli masz prawdziwy CLU,
plugin może zapisać **dokładną liczbę** czekających paczek w jego cesze użytkownika:

1. W Object Managerze dodaj cechę użytkownika typu **liczba** na swoim CLU, np. `paczki_czeka`, i wyślij projekt do CLU.
2. W kreatorze wpisz w polu **Cecha CLU: liczba czekających paczek** `CLU221000290.paczki_czeka`
   (numer CLU weź z **Debug → Registry**; zapis z `->` też działa).
3. Opcjonalnie wpisz w **Skrypt CLU po zmianie liczby** nazwę skryptu z OM (np. `PaczkiZmiana`). Uruchomi się po każdej zmianie.
4. **Zapisz** kreator (krok „Kod modułu") i kliknij **Reload Lua Runtime**. W logu zobaczysz
   `[InPost] liczba paczek -> CLU221000290.paczki_czeka`.

Zapis idzie bez czekania na odpowiedź CLU (`CLU:bind`), więc chwilowy brak odpowiedzi CLU nie blokuje vCLU
ani nie daje błędu w logu. vCLU powtarza zapis po restarcie CLU. Wymaga vCLU 1.13 lub nowszego.

## 8. Automatyzacje w Object Managerze

Poniżej opis w ogólnej formie. Nazwy menu zależą od wersji Object Managera.

Dla każdego wyjścia DOUT, które podłączyłeś w kroku 7.5, możesz w OM dodać
**zdarzenie** i przypisać do niego akcję. Dostępne zdarzenia wyjścia to między innymi
**OnSwitchOn** (po włączeniu), **OnSwitchOff** (po wyłączeniu) i **OnValueChange** (po zmianie).

| Co chcesz | Wyjście | Zdarzenie | Przykładowa akcja |
|---|---|---|---|
| Wiadomość o nowej paczce | 1 | OnSwitchOn | komunikat na panelu, sygnał, światło |
| Paczka czeka w paczkomacie | 2 | OnSwitchOn | komunikat "Paczka czeka w paczkomacie" |
| Paczka odebrana | 3 | OnSwitchOn | wyłączenie sygnalizacji |
| Są paczki do odbioru | 4 | OnValueChange | gdy Value = 1: wskaźnik włączony, gdy Value = 0: wyłączony |
| Dwie lub więcej paczek | 5 | OnValueChange | gdy Value = 1: inny komunikat |

**Które zdarzenie wybrać:**

- **Wyjścia 1 do 3 (impulsy): OnSwitchOn.** Zdarzenie wywołuje się przy każdym impulsie,
  także gdy kilka paczek pojawi się jednocześnie.
- **Wyjścia 4 do 7 (stany): OnValueChange.** Plugin ustawia im wartość 0 lub 1, a to wywołuje
  tylko OnValueChange (OnSwitchOn i OnSwitchOff się nie wywołają). W akcji sprawdź
  wartość wyjścia: 1 = paczki czekają, 0 = brak.

## 9. Co robić, gdy coś nie działa

| Objaw | Co sprawdzić |
|---|---|
| Plugin nie działa po restarcie vCLU | W **Plugins → Installed** sprawdź znaczek **enabled** i brak **czeka na zgodę**. Plugin z kreatorem nie startuje, dopóki nie przejdziesz kreatora do końca i nie klikniesz **Zapisz**. Jeśli problem wraca, wklej wpisy z logu z czasu startu (szukaj `PLUGINS` i `inpost`). |
| Karta pluginu: **czeka na zgodę** | Kliknij **Zezwól**. Aktualizacja doda uprawnienia (internet, MQTT), których poprzednia wersja nie deklarowała. |
| W logu: `MQTT is not allowed ... allow "mqtt"` | Kliknij **Zezwól** na karcie pluginu. Bez MQTT plugin działa, tylko nie przyjmuje numerów ręcznie. |
| `gmail: brak danych Google` | W kreatorze uzupełnij **Client ID**, **Client secret** i **Refresh token** i zapisz. |
| Impulsy wysyłają się podwójnie | Został stary moduł `modules/inpost.lua`. Usuń go (patrz „Aktualizacja z wersji 0.1.x"). |
| Brak wpisu `[InPost] uruchomiono` | Czy w **Editor** jest plik `modules/plugins/vonxavier__inpost.lua` (kreator zapisuje go po **Zapisz** w kroku „Kod modułu") i czy kliknąłeś **Reload Lua Runtime**. |
| `nie znaleziono obiektu` | Ścieżka różni się od tej w **Debug → Registry**, albo moduł DOUT8T nie został jeszcze dodany lub wysłany do OM. |
| W logu: `context deadline exceeded` albo `timeout` | Chwilowy brak internetu albo powolna odpowiedź Google lub InPost. Plugin sam próbuje ponownie. Od wersji 0.4.1 to tylko ostrzeżenie w logu, a czerwone powiadomienie pojawia się dopiero po godzinie bez połączenia. |
| Błąd `gmail token: invalid_grant` | Refresh token wygasł lub został cofnięty. Sprawdź tryb **In production** (krok 4.3) i wygeneruj token od nowa (4.5) i wpisz go w kreatorze. |
| Google: `Błąd 403: access_denied` ("aplikacja nie przeszła weryfikacji") | Aplikacja jest w trybie **Testing**, a konto, którym się logujesz, nie jest na liście **Test users**. Najprościej: w [**Audience**](https://console.cloud.google.com/auth/audience) kliknij **Publish app** (tryb **In production**) i potwierdź. Przy logowaniu wybierz **Advanced → Go to ... (unsafe)**. Alternatywa: dodaj dokładnie ten adres Gmail do **Test users**, ale token wygaśnie po 7 dniach. |
| Google: `Błąd 400: redirect_uri_mismatch` w OAuth Playground | Klient musi być typu **Web application** z adresem `https://developers.google.com/oauthplayground` w **Authorized redirect URIs** (krok 4.4). Po poprawce odczekaj kilka minut. |
| Błąd `gmail token: invalid_client` | `clientId` lub `clientSecret` wpisane z błędem (np. dodatkowa spacja). |
| W logu: `HTTP 404` przy jednym numerze (wersja 0.2.0), czerwone powiadomienie w panelu | InPost nie zna tego numeru (stary numer testowy). Od wersji 0.3.0 plugin sam przestaje go śledzić po trzech próbach. Usuń też linię `paczki:track(...)` z `modules/plugins/vonxavier__inpost.lua`. |
| `nie ma bind` albo `nie znaleziono CLU` przy cesze CLU | Zaktualizuj vCLU (1.13+) albo sprawdź numer CLU w **Debug → Registry**. Cecha musi istnieć w OM jako liczba. |
| Brak powiadomień w aplikacji vCLU | Czy pole **Powiadomienia w aplikacji vCLU** jest włączone i zapisałeś kreator? Czy vCLU jest połączone z chmurą? Czy w logu jest `powiadomienie nie poszlo`? |
| W logu: `registry overflow` przy czytaniu maili | Błąd wersji 0.1.0. Zaktualizuj plugin do 0.2.0 lub nowszej i kliknij **Reload Lua Runtime**. |
| Plugin nie znajduje paczek z maili | Zmień pole **Które maile przeszukiwać** (5.6): sprawdź nadawcę maili InPost w swojej skrzynce. |
| Impulsy działają w vCLU, ale OM nic nie robi | Zapisz projekt OM i wyślij go ponownie do kontrolera. Sprawdź, czy zdarzenie jest przypisane do właściwego wyjścia. |
| vCLU nie widać w Object Managerze | Ta sama sieć, UDP 1234 odblokowany, brak osobnych VLAN-ów. |

## 10. Zaawansowane (opcjonalnie)

- **Ręczne dane Google w kodzie** (jak w wersji 0.1.x): w module możesz wywołać
  `inpost:create({ id = "paczki", gmail = { clientId = "...", clientSecret = "...", refreshToken = "..." } })`.
  Pominięcie `gmail` używa ustawień z kreatora, a `gmail = false` wyłącza pocztę.
- Numer paczki możesz dodać ręcznie, publikując go na wbudowanym brokerze MQTT vCLU
  w temacie `vclu/inpost/paczki/add` (treść to sam numer).
- Moduł z kreatora możesz edytować ręcznie. Przy następnym uruchomieniu kreatora zobaczysz różnicę.

## Nowe w 0.5.0

- Od vCLU 1.17 powiadomienia wysyłane do wszystkich mają własnego nadawcę `inpost`: na stronie Powiadomienia można go osobno wyciszyć albo wybrać mu kanały. Powiadomienia tylko dla administratorów i na starszym vCLU idą jak dotąd. Po aktualizacji otwórz kreator i zapisz moduł ponownie.
