# Zdalne CLU (@vonxavier/zdalne-clu) 0.2.1

Reguły „gdy X, zrób Y” na obiektach zdalnych CLU, klikane w kreatorze, bez pisania kodu. Działa na obiektach
z fizycznych CLU Grenton i z innych instancji vCLU, które vCLU widzi jak lokalne
(zobacz [Zdalne CLU w dokumentacji vCLU](https://docs.vclu.pl/docs/runtime/remote-clu/)).

Wymagania: vCLU 1.13 lub nowszy, projekt z Object Managera zaimportowany do vCLU
(**Integracje → Grenton → OM Files**) i klucze szyfrowania CLU ustawione w wizardzie (krok 3).
Ustawianie cech użytkownika CLU wymaga vCLU 1.11+ i firmware CLU, który tę cechę ma.

## Jak użyć

1. Zainstaluj plugin i otwórz **Konfiguruj**.
2. Dodaj regułę: nazwa, **Kiedy**, obiekt wyzwalający, **Zrób**, obiekt docelowy.
3. Zapisz. Kreator pokaże moduł `modules/plugins/vonxavier__zdalne-clu.lua` przed zapisem.
4. W logu vCLU zobaczysz `[Zdalne CLU] aktywne reguły: N z M` i każdą wykonaną akcję.

Ścieżki obiektów bierzesz z **Debug → Registry**, np. `CLU221000290.DOU5048`. Zapis z Object Managera
(`CLU221000290->DOU5048`) też działa.

## Kiedy

| W kreatorze | Działa |
|---|---|
| Gdy obiekt się włączy / wyłączy | przejście z 0 na ≠0 / z ≠0 na 0 |
| Przy każdej zmianie | każda nowa wartość |
| Gdy przekroczy próg w górę / spadnie poniżej | raz przy przekroczeniu progu, nie przy każdym odczycie |
| Codziennie o godzinie | GG:MM, czas serwera vCLU |

## Zrób

| W kreatorze | Na czym |
|---|---|
| Włącz, Wyłącz, Przełącz | obiekt docelowy |
| Włącz na czas (impuls) | obiekt docelowy, potem wyłącza po N sekundach |
| Ustaw wartość | obiekt docelowy, liczba z pola **Wartość** (np. jasność, pozycja rolety) |
| Przepisz wartość | wartość obiektu wyzwalającego idzie do obiektu docelowego |
| Ustaw cechę użytkownika CLU | `CLU.cecha`, np. `CLU221000290.temp_zadana`, wartość `21` albo `eco` |
| Uruchom skrypt na CLU | `CLU.skrypt`, np. `CLU221000290.Swiatla_All_Off` (skrypt z Object Managera) Skrypt idzie do CLU bez czekania na odpowiedź (`executeNoReply`), więc chwilowy brak odpowiedzi CLU nie daje błędu w logu. Pole „Czekaj na odpowiedź CLU” włącz tylko, gdy potrzebujesz potwierdzenia. |
| Powiadomienie w aplikacji vclu | do wszystkich domowników przez chmurę vclu; `{wartosc}` w tekście = aktualna wartość |

Każda reguła może mieć **Opóźnienie** w sekundach i daje się wyłączyć bez kasowania.

## Uwagi

- Reguła z błędem (np. brak obiektu, zła godzina) jest pomijana: widać ją w module jako komentarz `-- pominięta`
  i w logu. Obiekt, którego nie ma w rejestrze, daje ostrzeżenie przy starcie.
- Zmiany na fizycznym CLU wracają do vCLU same (subskrypcje vCLU). Jeśli jakiś stan się nie odświeża,
  dodaj na CLU w zdarzeniu obiektu `VCLU:execute("_:sync('CLU221000290.DOU5048', 1)")`.
- Reguły nie odpytują cech CLU w pętli (dokumentacja vCLU to odradza).
- Nie rób pętli: reguła A włącza B, a reguła B włącza A, będą się wołać nawzajem.
- Ręczne zmiany w module znikają przy następnym zapisie kreatora.

## Nowe w 0.2.0

- Od vCLU 1.17 powiadomienia mają własnego nadawcę `zdalne-clu`: na stronie Powiadomienia można go osobno wyciszyć albo wybrać mu kanały. Na starszym vCLU idą jak dotąd. Po aktualizacji otwórz kreator i zapisz moduł ponownie.

## Zmiany

- 0.1.0: pierwsza wersja. Wyzwalacze: włączenie, wyłączenie, zmiana, progi, godzina. Akcje: włącz, wyłącz,
  przełącz, impuls, ustaw, przepisz, cecha CLU, skrypt CLU, powiadomienie. Opóźnienie i wyłączanie reguł.
