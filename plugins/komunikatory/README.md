# WhatsApp i Messenger

Wysyła powiadomienia z vCLU na WhatsApp i Messenger przez [CallMeBot](https://www.callmebot.com/).
Do 4 osób, każda z własnym kanałem. Wymaga vCLU 1.17 lub nowszego.

## Klucz API

Każda osoba zdobywa go raz, ze swojego telefonu.

- **Messenger:** napisz do [@api.callmebot](https://m.me/api.callmebot) wiadomość `create apikey`.
  Aktualna instrukcja: <https://www.callmebot.com/blog/free-api-facebook-messenger/>
- **WhatsApp:** numer bota i instrukcja są na
  <https://www.callmebot.com/blog/free-api-whatsapp-messages/>. W grudniu 2026 strona podawała, że
  nie ma wolnych miejsc i numer nie jest pokazany.

## Konfiguracja

1. **Plugins → Repositories**, dodaj `https://github.com/VonXavier/vclu-plugin`, zainstaluj **WhatsApp i Messenger**.
2. **Konfiguruj:** dla każdej osoby imię, kanał, klucz API, a przy WhatsAppie także numer z kierunkowym.
3. Na stronie wtyczki `test` przycisk **Test: imię** wysyła wiadomość próbną.

## Strona Powiadomienia

Każda skonfigurowana osoba to osobny kanał, np. **Messenger: Ania**. Na stronie **Powiadomienia**
wybierasz, którzy nadawcy (alarm, kalendarz, inne pluginy) mają do niej pisać. Przycisk testu kanału
potwierdza tylko przyjęcie do kolejki; błąd wysyłki widać na stronie wtyczki w „Ostatni błąd”.

## Wysyłanie

Z modułu Lua:

```lua
local k = Plugin.getPlugin("@vonxavier/komunikatory")
k:send("Brama otwarta")                              -- do wszystkich
k:send("Pranie skończone", "Ania")                   -- do jednej osoby
k:sendImage("https://przyklad.pl/foto.jpg", "Ania")  -- tylko Messenger, adres publiczny
```

Akcje dla asystenta i agentów: `send` (z potwierdzeniem) i `status`.

## Ograniczenia

- CallMeBot to zewnętrzna, darmowa usługa do użytku prywatnego. Widzi treść wiadomości, więc nie
  wysyłaj kodów, stanu alarmu ani informacji, że nikogo nie ma w domu.
- Do alarmów krytycznych używaj powiadomień w aplikacji vclu.
- Wiadomości wychodzą co 5 sekund, w kolejce mieści się 30. Nieudane nie są ponawiane.
