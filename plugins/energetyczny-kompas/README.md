# Energetyczny Kompas (@vonxavier/energetyczny-kompas) 0.2.1

Pokazuje w vCLU dane z [Energetycznego Kompasu](https://www.energetycznykompas.pl/) PSE: czy teraz warto zużywać prąd, czy oszczędzać, oraz ile produkują wiatr i fotowoltaika.
Plugin pyta publiczne API raportów PSE (`api.raporty.pse.pl`, bez klucza i logowania), z którego korzysta ta strona. Nie czyta samej strony.

Wymagania: vCLU 1.13 lub nowszy. Do powiadomień vCLU musi być sparowany z chmurą vclu.

> **Status:** logika sprawdzona na atrapie odpowiedzi API, na żywym vCLU jeszcze nie.
> Nazwy pól i filtry zostały odczytane z API, ale znaczenie wartości zalecenia (0–3) pochodzi z opisu PSE i warto je porównać ze stroną.

## Nowe w 0.2.1

- Pole kreatora **Co ile sekund pobierać dane** jest teraz wymagane (wpisz np. `600`). Bez tego świeżo zainstalowana wtyczka nie startowała („not configured”), jeśli w pierwszym kroku nic się nie zmieniło.

## Jak użyć

1. Zainstaluj plugin i otwórz **Konfiguruj**. Domyślne ustawienia wystarczą.
2. Opcjonalnie wskaż wyjścia DOUT Grentona: **oszczędzaj prąd** (włączone przy zaleceniu „oszczędzaj” i „ogranicz”) oraz **zalecane użytkowanie** (nadwyżka mocy, np. do ładowania auta lub bojlera).
3. Zapisz. W Logach zobaczysz `[Kompas] uruchomiono`, a po kilkunastu sekundach czujniki dostaną wartości.

## Czujniki

Dodajesz je do dashboardu jak każde urządzenie (np. w www dash: Dodaj → Moje urządzenia).

| Czujnik | Znaczenie |
|---|---|
| Kompas: zalecenie teraz | 0 zużywaj, 1 normalnie, 2 oszczędzaj, 3 ogranicz |
| Kompas: zalecenie za godzinę | to samo dla następnej godziny |
| Kompas: zapotrzebowanie KSE | MW |
| Kompas: wiatr, fotowoltaika, generacja konwencjonalna | MW, ostatni pomiar (co 15 minut) |
| Kompas: wiatr i PV w zapotrzebowaniu | % |

Udział liczony jest jako (wiatr + PV) / zapotrzebowanie. Pozostałe OZE (biomasa, woda) nie wchodzą do tego wskaźnika.

## Jak działa

- Co 10 minut (ustawienie) plugin pobiera dwa raporty PSE: `pdgsz` (zalecenie na każdą godzinę, także na jutro po publikacji) i `his-wlk-cal` (generacja i zapotrzebowanie co 15 minut).
- Moduł pisany przez kreator co minutę przepisuje dane do czujników i wyjść DOUT.
- Powiadomienie w aplikacji vclu przychodzi, gdy zalecenie zmienia się na „oszczędzaj”, „ogranicz” albo „zużywaj” (ustawienie, domyślnie wyłączone).

## Dla innych pluginów

```lua
local k = Plugin.getPlugin("@vonxavier/energetyczny-kompas")
k:zalecenie(0)   -- bieżąca godzina: 0..3, nil gdy brak danych
k:zalecenie(1)   -- następna godzina
k:pomiar()       -- { demand, jg, wi, pv, udzial, dtime }
```

## Czego nie ma

Częstotliwości sieci, salda wymiany transgranicznej i cen: wymiana wymaga osobnego raportu PSE i jeszcze nie jest obsłużona.

## Nowe w 0.2.0

- Od vCLU 1.17 powiadomienia mają własnego nadawcę `energetyczny-kompas`: na stronie Powiadomienia można go osobno wyciszyć albo wybrać mu kanały. Na starszym vCLU idą jak dotąd. Po aktualizacji otwórz kreator i zapisz moduł ponownie.
- Własny kafel „zużywaj / oszczędzaj”: `section:widget("energetyczny-kompas.kompas", "kompas", "Kompas")`.
