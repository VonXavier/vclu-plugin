#!/usr/bin/env python3
"""Kontrola przed wydaniem wtyczki Analiza (uruchom: python3 -I tools/analiza-kontrola.py [plugins/analiza/init.lua]).

1. Składa wygenerowany moduł tak jak plugin:moduleCode i kompiluje go w całości (Lua 5.1, ten sam kompilator i limit
   200 zmiennych lokalnych na funkcję co w gopher-lua). Sprawdzenie samego ENGINE w osobnej funkcji nie łapie tego limitu.
2. Liczy zmienne lokalne najwyższego poziomu modułu i sprawdza zapas (limit 170, twardy limit Lua: 200).
3. Sprawdza init.lua wtyczki i skrypt strony (node --check).
Kod wyjścia 0 = wszystko w porządku."""
import re, subprocess, sys, tempfile, os
from lupa import lua51

SOFT, HARD = 170, 200
path = sys.argv[1] if len(sys.argv) > 1 else 'plugins/analiza/init.lua'
src = open(path, encoding='utf-8').read()
L = lua51.LuaRuntime()
kompiluj = L.eval('function(c) local f, e = loadstring(c) if f then return "OK" end return e end')

engine = re.search(r'local ENGINE = \[==\[\n(.*?)\]==\]', src, re.S).group(1)
page = re.search(r'local PAGE = \[=====\[\n(.*?)\]=====\]', src, re.S).group(1)
# stałe z plugin:moduleCode (wartości domyślne); lista brana z pliku, więc nowa stała nie umknie
blok = src[src.index('plugin:moduleCode'):]
stale = ['local %s = 1' % n for n in re.findall(r'^\s+"local ([A-Z_]+) = ', blok, re.M) if n != 'PAGE']
modul = '\n'.join(['local dobrze, blad = pcall(function()'] + stale +
                  ['local PAGE = [=====[\n' + page + ']=====]', engine, 'end)']) + '\n'

def lokalne_poziomu_1(kod):
    """Liczy nazwy zadeklarowane przez `local` bezpośrednio w ciele funkcji pcall (głębokość 1)."""
    kod = re.sub(r'\[(=*)\[.*?\]\1\]', '""', kod, flags=re.S)
    kod = re.sub(r'--[^\n]*', '', kod)
    kod = re.sub(r'"(?:\\.|[^"\\\n])*"|\'(?:\\.|[^\'\\\n])*\'', '""', kod)
    depth, n = 0, 0
    for m in re.finditer(r'\b(function|if|do|repeat|end|until|local)\b', kod):
        w = m.group(1)
        if w in ('function', 'if', 'do', 'repeat'): depth += 1
        elif w in ('end', 'until'): depth -= 1
        elif depth == 1:
            rest = kod[m.end():m.end() + 400]
            f = re.match(r'\s+function\s+[\w.:]+', rest)
            if f: n += 1
            else:
                names = re.match(r'\s+([\w\s,]+?)\s*(=|$|\n)', rest)
                if names: n += len([x for x in names.group(1).split(',') if x.strip()])
    return n

problemy = 0
wynik = kompiluj(src); print('plugin (init.lua):', wynik); problemy += wynik != 'OK'
wynik = kompiluj(modul); print('modul (caly wygenerowany plik):', wynik); problemy += wynik != 'OK'
ile = lokalne_poziomu_1(modul)
if wynik == 'OK':
    # dokładny zapas: ile dodatkowych `local` jeszcze się kompiluje tuż przed końcem funkcji
    lo, hi = 0, 220
    while lo < hi:
        mid = (lo + hi + 1) // 2
        extra = ''.join('local zz%d = 1\n' % i for i in range(mid))
        glowa, _, ogon = modul.rpartition('\nend)\n')
        if kompiluj(glowa + '\n' + extra + 'end)\n' + ogon) == 'OK': lo = mid
        else: hi = mid - 1
    ile_dokladnie = HARD - lo
    print('zmienne lokalne najwyzszego poziomu: %d z %d (zapas %d); licznik przyblizony: %d' % (ile_dokladnie, HARD, lo, ile))
    if ile_dokladnie > SOFT: print('ZA DUZO lokalnych: %d > %d' % (ile_dokladnie, SOFT)); problemy += 1
else:
    print('zmienne lokalne najwyzszego poziomu (licznik przyblizony): %d, limit %d' % (ile, HARD)); problemy += 1
luac = None
for c in ('luac5.1', 'luac51', 'luac'):
    if subprocess.run(['which', c], capture_output=True).returncode == 0: luac = c; break
if luac:
    d = tempfile.mkdtemp(); f = os.path.join(d, 'modul.lua'); open(f, 'w', encoding='utf-8').write(modul)
    r = subprocess.run([luac, '-p', f], capture_output=True, text=True)
    print('luac -p:', 'OK' if r.returncode == 0 else r.stderr.strip()); problemy += r.returncode != 0
else:
    print('luac: brak w systemie (kompilacja przez loadstring Lua 5.1 jest rownowazna)')
js = re.search(r'<script>(.*?)</script>', page, re.S).group(1)
d = tempfile.mkdtemp(); f = os.path.join(d, 'strona.js'); open(f, 'w', encoding='utf-8').write(js)
r = subprocess.run(['node', '--check', f], capture_output=True, text=True)
print('strona (JS):', 'OK' if r.returncode == 0 else r.stderr.strip()); problemy += r.returncode != 0
sys.exit(1 if problemy else 0)
