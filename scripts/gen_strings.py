# Generiše Resources/en.lproj i sr.lproj Localizable.strings i prijavljuje tekstove bez prevoda.
import os, re, sys
sys.path.insert(0, os.path.dirname(__file__))
from en import EN
root = os.path.join(os.path.dirname(__file__), "..")
src = os.path.join(root, "Sources/MacRDP")

def esc(s): return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")

# Swift literal -> runtime string (bez interpolacije)
def unswift(s):
    return s.encode().decode("unicode_escape").encode("latin-1").decode("utf-8")

serb = re.compile(r"[čćšđžČĆŠĐŽ]|\b(je|ili|za|sa|na|nije|Poveži|Dodaj|Sačuvaj|Prikaz|Opšte|Grupa|Ime|Domen|Server|Port|Lozinka|Korisnik|Monitori|Gateway|Veza|Zvuk|Prijava|Pregled|Tema|Stil|Boja|Share|Putanja|Prekini|Prikaži|Otvori|Zaboravi|Osveži|Argumenti|Transport|Režim|Smer|Raspored|Kompresija|Rezolucija|Motor|Verzija|Pronađen|Stabilnost|Autentifikacija|Protokol|Projekti)\b")
missing = set()
for fn in os.listdir(src):
    if not fn.endswith(".swift"): continue
    text = open(os.path.join(src, fn)).read()
    for m in re.finditer(r'"((?:[^"\\\n]|\\.)*)"', text):
        lit = m.group(1)
        if "\\(" in lit: continue
        try: val = unswift(lit)
        except Exception: continue
        if not serb.search(val): continue
        if val.startswith(("[MacRDP]", "/", "+", "-", "com.", "MacRDP")): continue
        if val not in EN: missing.add(val)

for lang, table in (("en", EN), ("sr", {})):
    d = os.path.join(root, "Resources", f"{lang}.lproj")
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, "Localizable.strings"), "w") as f:
        f.write(f"/* MacRDP {lang} – generisano iz scripts/en.py */\n")
        for k, v in sorted(table.items()):
            f.write(f'"{esc(k)}" = "{esc(v)}";\n')
print(f"{len(EN)} prevoda")
for m in sorted(missing): print("NEMA PREVODA:", repr(m))
