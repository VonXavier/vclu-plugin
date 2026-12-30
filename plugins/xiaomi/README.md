# Xiaomi

Łączy vCLU z urządzeniami z aplikacji **Mi Home (Xiaomi Home)** przez chmurę Xiaomi lub po sieci domowej. Logujesz się kodem QR,
kreator pobiera urządzenia z konta i sam pisze moduł.

Wymagania: vCLU 1.14 lub nowsze, konto Xiaomi z dodanymi urządzeniami, dostęp vCLU do internetu.

> **Status: wersja 0.2.1, jeszcze nie sprawdzona na prawdziwym koncie ani urządzeniach.** Testowana tylko na
> symulacji chmury Xiaomi. Możliwy problem przy logowaniu opisuje sekcja „Znane ograniczenia”.

## Nowe w 0.2.1

- Pole kreatora **Odczyt stanu co** jest teraz wymagane (wpisz np. `30`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Instalacja

1. **Plugins → Repositories**, dodaj `https://github.com/VonXavier/vclu-plugin`, zainstaluj **Xiaomi**.
2. **Konfiguruj → Ustawienia:** wybierz region `de`, jeśli konto jest europejskie (np. polskie), i zapisz.
   Przy złym regionie kreator nie znajdzie urządzeń; po zmianie regionu zaloguj się ponownie.
3. Kliknij **Zaloguj**. Zeskanuj kod w Mi Home albo otwórz link i zaloguj się.
4. **Urządzenia → Wykryj**, popraw nazwy i pomieszczenia.
5. **Kod → Zapisz do modułu i przeładuj**.

Hasło do konta Xiaomi nie trafia do vCLU. Tokeny sesji są trzymane w sekretach wtyczki.

## Co obsługuje

Wtyczka czyta opis funkcji każdego modelu z [miot-spec.org](https://miot-spec.org). To, co faktycznie się pojawi,
zależy od tego opisu.

| Urządzenie | Jako co |
|---|---|
| Lampki i żarówki | światło: włącz/wyłącz, jasność, temperatura barwowa, kolor |
| Gniazdka i przełączniki | przełącznik |
| Czujniki | temperatura, wilgotność, bateria, światło, moc, PM2.5, PM10, CO2, LZO; ruch, obecność, drzwi, zalanie |
| Oczyszczacze, nawilżacze, osuszacze, wentylatory | wentylator z prędkością, tryb, wilgotność zadana, zużycie filtra |
| Klimatyzatory, grzejniki, termostaty | termostat: temperatura, wartość zadana, włącz/wyłącz, tryb |
| Rolety i zasłony | roleta: otwórz, zamknij, stop, pozycja |
| Odkurzacze (np. X20+) | patrz niżej |
| Sceny ręczne z Mi Home | przycisk |
| Każde urządzenie | stan online (domyślnie nie wystawiany) |

Pomieszczenia z Mi Home kreator wpisuje sam.

### Odkurzacz

Przełącznik (włącz: sprzątanie, wyłącz: powrót do bazy), stan, siła ssania (tryb), ilość wody, bateria, zużycie
szczotek, filtra i mopa. Przyciski: pauza, stop, do bazy, znajdź, opróżnij kurz, mycie mopa, suszenie mopa.
Resety liczników są w kreatorze, domyślnie nie wystawiane.

**Sprzątanie pokoi** (odkurzacze o układzie Dreame, np. X20+) tylko ze skryptu, po numerach pokoi z mapy odkurzacza.
Nazw pokoi wtyczka nie odczytuje, więc numery trzeba ustalić próbą:

```lua
local odkurzacz = xiaomi:entity(...)  -- linia odkurzacza z wygenerowanego modułu
odkurzacz:cleanRooms({ 1 })           -- pokój 1
odkurzacz:cleanRooms({ 2, 3 }, 2)     -- pokoje 2 i 3, dwa przejazdy
```

## Sterowanie lokalne

Włącz w ustawieniach **Sterowanie lokalne** i zezwól wtyczce na UDP (port 54321). Wtyczka bierze adres IP i token
każdego urządzenia z konta, więc logowanie nadal jest potrzebne.

- Działa dla urządzeń Wi-Fi w tej samej sieci co vCLU. Urządzenia Bluetooth i Zigbee idą przez chmurę.
- Gdy urządzenie nie odpowie, wtyczka przez 5 minut używa chmury. Akcji wysłanej bez potwierdzenia nie powtarza.
- Stany online i sceny zawsze idą przez chmurę.
- Najlepiej przypisz urządzeniom stałe adresy IP w routerze.

## Znane ograniczenia

- **Logowanie:** vCLU przekazuje wtyczce tylko pierwsze ciasteczko z odpowiedzi serwera. Jeśli Xiaomi nie wyśle
  `serviceToken` jako pierwszego, kreator pokaże błąd z nazwą ciasteczka, które dostał. Wtedy potrzebna jest
  zmiana w vCLU.
- **Czujniki Bluetooth** (np. Mi Temperature and Humidity Monitor): chmura dostaje odczyty tylko przez bramkę
  lub hub Bluetooth dodany do tego samego konta. Bez niego wartości nie będą się odświeżać.
- Zmiany z aplikacji lub przycisku na urządzeniu pojawiają się przy następnym odczycie (domyślnie do 30 s).
- Zaktualizowałeś z 0.1.0? Zrób ponownie **Wykryj** i **Zapisz do modułu**, żeby pojawiły się nowe pozycje.
- Bez sterowania lokalnego i bez internetu urządzenia nie odpowiedzą.
- Urządzenia udostępnione z cudzego konta mogą nie pojawić się na liście.

## Ze skryptu

```lua
local xiaomi = Plugin.getPlugin("@vonxavier/xiaomi")
-- identyfikatory (did, siid, piid) widać w kroku z urządzeniami kreatora
local lampka = xiaomi:entity("DID", "light", { siid = 2, on = 1, bright = 2 })
lampka:setBrightness(40)
```

Rodzaje: `switch`, `light`, `vacuum` (`start()`, `pause()`, `stop()`, `dock()`, `locate()`, `cleanRooms()`),
`fan` (`setSpeed(0-100)`), `climate` (`setSetpoint()`), `cover` (`open()`, `close()`, `stop()`, `setPosition()`),
`number`, `setpoint`, `binary`, `text` (`setMode(nazwa)`), `button` i `scene` (`execute()`), `online`.
