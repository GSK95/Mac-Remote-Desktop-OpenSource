# Pravi HTML za "Uputstvo" i "Licence" koji idu u DMG (scripts/dmg_assets.swift ih pretvara u PDF).
# Upotreba: python3 scripts/make_docs.py <izlazni-folder> <verzija>
import html, os, sys, datetime

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
out, version = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
year = datetime.date.today().year
HOLDER = os.environ.get("MACRDP_COPYRIGHT", "Drugela")

CSS = """

* { box-sizing: border-box; -webkit-print-color-adjust: exact; print-color-adjust: exact; }
body { font: 10.5pt/1.55 -apple-system, "SF Pro Text", "Helvetica Neue", sans-serif; color: #1d2433; margin: 0; }
.hero { background: linear-gradient(135deg, #0a5cf2 0%, #00bff2 100%); color: #fff; border-radius: 14px;
        padding: 22px 26px; margin-bottom: 22px; }
.hero h1 { margin: 0 0 4px; font-size: 24pt; letter-spacing: -0.5px; }
.hero p { margin: 0; opacity: .9; font-size: 11pt; }
h2 { font-size: 14pt; color: #0a4fd0; margin: 22px 0 8px; padding-bottom: 4px; border-bottom: 1px solid #dbe4f5; }
h3 { font-size: 11.5pt; margin: 16px 0 6px; }
.step { display: flex; gap: 12px; margin: 10px 0; align-items: flex-start; page-break-inside: avoid; }
.num { flex: 0 0 26px; height: 26px; border-radius: 13px; background: #0a5cf2; color: #fff; font-weight: 700;
       text-align: center; line-height: 26px; }
.card { background: #f3f6fc; border: 1px solid #dbe4f5; border-radius: 10px; padding: 10px 14px; margin: 10px 0;
        page-break-inside: avoid; }
.note { background: #fff7e6; border-color: #ffd98a; }
code { font: 9.5pt "SF Mono", Menlo, monospace; background: #eef2fa; padding: 1px 5px; border-radius: 4px; }
ul { margin: 6px 0; padding-left: 20px; } li { margin: 3px 0; }
table { border-collapse: collapse; width: 100%; margin: 8px 0; font-size: 9.5pt; }
th, td { text-align: left; padding: 6px 8px; border-bottom: 1px solid #e3e9f5; vertical-align: top; }
th { background: #eef3fd; }
pre { font: 7.6pt/1.35 "SF Mono", Menlo, monospace; white-space: pre-wrap; background: #f7f9fd;
      border: 1px solid #e3e9f5; border-radius: 8px; padding: 10px 12px; }
.lic { page-break-before: always; }
.en { color: #4a5568; }
.foot { margin-top: 26px; font-size: 8.5pt; color: #8090a8; text-align: center; }
"""

def page(title, body):
    return f"<!DOCTYPE html><html lang='sr'><head><meta charset='utf-8'><title>{html.escape(title)}</title><style>{CSS}</style></head><body>{body}</body></html>"

# ------------------------------------------------------------------ Uputstvo
steps_sr = [
    ("Instalacija", "Prevuci ikonicu <b>MacRDP</b> na folder <b>Applications</b> u ovom prozoru. Zatim izbaci disk (⏏ u Finder-u)."),
    ("Prvo pokretanje", "Otvori MacRDP iz foldera Applications (ili Launchpad-a). Ako macOS kaže da aplikacija dolazi od neidentifikovanog programera: desni klik na MacRDP → <b>Open / Otvori</b> → <b>Open</b>. To je potrebno samo prvi put."),
    ("Nova konekcija", "Klikni <b>Dodaj PC</b> (⌘N), upiši adresu računara (npr. <code>server.firma.rs</code> ili <code>192.168.1.20</code>), korisničko ime i lozinku. Lozinka se čuva u macOS Keychain-u."),
    ("Povezivanje", "Dupli klik na konekciju. Postojeće <code>.rdp</code> fajlove možeš da uvezeš (⌘O) ili samo dupli klik na njih u Finder-u."),
]
steps_en = [
    ("Install", "Drag the <b>MacRDP</b> icon onto the <b>Applications</b> folder in this window, then eject the disk."),
    ("First launch", "Open MacRDP from Applications. If macOS warns about an unidentified developer: right-click MacRDP → <b>Open</b> → <b>Open</b> (first time only)."),
    ("New connection", "Click <b>Add PC</b> (⌘N) and enter the computer address, user name and password (stored in the macOS Keychain)."),
    ("Connect", "Double-click the connection. Existing <code>.rdp</code> files can be imported (⌘O) or opened from Finder."),
]
def steps(lst):
    return "".join(f"<div class='step'><div class='num'>{i}</div><div><b>{t}</b><br>{d}</div></div>" for i, (t, d) in enumerate(lst, 1))

uputstvo = f"""
<div class='hero'><h1>MacRDP {html.escape(version)}</h1><p>Remote Desktop za macOS — uputstvo / instructions</p></div>

<h2>Brzi početak</h2>
{steps(steps_sr)}

<div class='card'><b>Radi na svakom Mac-u:</b> Apple Silicon (M1–M4…) i Intel, macOS 10.15 Catalina i noviji (na 10.15–12 klasičan interfejs).
RDP motor (FreeRDP) je ugrađen u aplikaciju — ništa dodatno ne treba da instaliraš.</div>

<h2>Najvažnije mogućnosti</h2>
<table>
<tr><th>Ekran</th><td>Pun ekran ili prozor, Retina/HiDPI, dinamička rezolucija, više monitora, skaliranje.</td></tr>
<tr><th>Resursi</th><td>Dvosmerni clipboard (i fajlovi), zvuk i mikrofon, štampači, lokalni folderi i mrežni diskovi (SMB, FTP, SFTP, WebDAV) vidljivi u Windows-u kao <code>\\\\tsclient\\Ime</code>.</td></tr>
<tr><th>Stabilnost</th><td>Automatsko ponovno povezivanje, putni režim za hotspot/hotel mreže.</td></tr>
<tr><th>Bezbednost</th><td>NLA/TLS, RD Gateway, zapamćeni i zakačeni sertifikati, sinhronizacija firminih CA sertifikata.</td></tr>
<tr><th>Traka menija</th><td>Brzo povezivanje i aktivne sesije iz trake menija; posle zatvaranja prozora aplikacija čeka u traci.</td></tr>
</table>

<h2>Podešavanja (⌘,)</h2>
<ul>
<li><b>Izgled i jezik</b> — Glossy ili klasična tema, svetla/tamna, izbor boje (i sopstvena boja), srpski ili engleski.</li>
<li><b>Ažuriranja</b> — MacRDP sam proverava nove verzije i nudi instalaciju u jednom kliku. Svaka verzija je digitalno potpisana; aplikacija instalira samo originalne pakete. Ručno: meni <b>MacRDP → Proveri ažuriranja…</b></li>
<li><b>Održavanje</b> — provera integriteta i automatska popravka, rezervne kopije podataka i vraćanje na fabrička podešavanja.</li>
</ul>

<h2>Rešavanje problema</h2>
<div class='card'><b>Ne mogu da se povežem:</b> proveri adresu i port (podrazumevano 3389), da li je na Windows-u uključen Remote Desktop i da li firewall dozvoljava vezu. U listi <b>Aktivne sesije</b> vidi se log sa tačnim razlogom.</div>
<div class='card'><b>Upozorenje o sertifikatu:</b> u izmeni konekcije klikni „Sinhronizuj sertifikat sa servera“; način provere se menja u opciji „Provera sertifikata“.</div>
<div class='card'><b>Nešto ne radi kako treba:</b> Podešavanja → Održavanje → <b>Pokreni proveru</b>. Oštećeni podaci se vraćaju iz rezervne kopije jednim klikom; po potrebi vrati aplikaciju na fabrička podešavanja (pre toga se automatski pravi kopija).</div>
<div class='card note'><b>Deinstalacija:</b> prevuci MacRDP iz Applications u Trash. Podaci su u <code>~/Library/Application Support/MacRDP</code>, a lozinke u Keychain-u pod <code>com.macrdp.credentials</code>.</div>

<h2 class='lic'>Quick start (English)</h2>
<div class='en'>
{steps(steps_en)}
<p>Works on Apple Silicon and Intel Macs running macOS 10.15 Catalina or later (classic interface on 10.15–12). The FreeRDP engine is built in.
Settings (⌘,) let you change the theme and language, check for signed updates, run an integrity check, back up your data
or reset MacRDP to factory settings. For connection problems, the session log in <b>Active sessions</b> shows the exact reason.</p>
</div>

<div class='foot'>MacRDP {html.escape(version)} · © {year} {html.escape(HOLDER)}</div>
"""
open(os.path.join(out, "uputstvo.html"), "w").write(page("MacRDP – Uputstvo", uputstvo))

# ------------------------------------------------------------------ Licence
third = [
    ("FreeRDP", "3.34", "Apache License 2.0", "FreeRDP.txt", "https://www.freerdp.com"),
    ("OpenSSL", "3.5", "Apache License 2.0", "OpenSSL.txt", "https://www.openssl.org"),
    ("SDL3", "3.4", "zlib License", "SDL3.txt", "https://libsdl.org"),
    ("SDL3_ttf", "3.2", "zlib License", "SDL3_ttf.txt", "https://github.com/libsdl-org/SDL_ttf"),
    ("FreeType", "", "FreeType License (FTL)", "FreeType-FTL.txt", "https://freetype.org"),
    ("HarfBuzz", "", "MIT („Old MIT“)", "HarfBuzz.txt", "https://harfbuzz.github.io"),
    ("FFmpeg (libavcodec, libavutil, libswresample)", "8.0", "GNU LGPL 2.1 ili novija", "FFmpeg-LGPL-2.1.txt", "https://ffmpeg.org"),
]
rows = "".join(f"<tr><td><b>{html.escape(n)}</b> {v}</td><td>{html.escape(l)}</td><td>{u}</td></tr>" for n, v, l, f, u in third)
texts = "".join(
    f"<h3 class='lic'>{html.escape(n)} — {html.escape(l)}</h3><pre>{html.escape(open(os.path.join(root, 'Resources/licenses', f), encoding='utf-8', errors='replace').read())}</pre>"
    for n, v, l, f, u in third)

licence = f"""
<div class='hero'><h1>Licence</h1><p>MacRDP {html.escape(version)} — licenca za korišćenje i licence komponenti / licenses</p></div>

<h2>Licenca za korišćenje MacRDP-a</h2>
<p>© {year} {html.escape(HOLDER)}. Sva prava zadržana.</p>
<ol>
<li><b>Korišćenje.</b> Dozvoljeno je da instalirate i koristite MacRDP na svojim Mac računarima, za ličnu i poslovnu upotrebu.</li>
<li><b>Ograničenja.</b> Nije dozvoljeno prodavati, iznajmljivati ili distribuirati izmenjene verzije aplikacije, niti uklanjati obaveštenja o autorskim pravima. Komponente otvorenog koda navedene ispod i dalje možete koristiti pod njihovim sopstvenim licencama.</li>
<li><b>Ažuriranja.</b> Aplikacija može da proverava i preuzima nove verzije sa servera autora. Pri tome se ne šalju lični podaci, konekcije ni lozinke.</li>
<li><b>Privatnost.</b> Konekcije i podešavanja čuvaju se samo na vašem Mac-u; lozinke u macOS Keychain-u.</li>
<li><b>Bez garancije.</b> Softver se isporučuje „takav kakav jeste“, bez ikakve garancije. Autor nije odgovoran za bilo kakvu štetu nastalu korišćenjem softvera, u meri u kojoj to zakon dozvoljava.</li>
</ol>
<p class='en'><b>English summary:</b> You may install and use MacRDP on your Macs for personal and business use. You may not sell, rent or
distribute modified versions or remove copyright notices. The open-source components below remain under their own licenses.
The software is provided “as is”, without warranty of any kind.</p>
<p class='en'>Microsoft, Windows i Remote Desktop su žigovi kompanije Microsoft. MacRDP nije povezan sa Microsoft-om.</p>

<h2>Komponente otvorenog koda</h2>
<p>MacRDP sadrži sledeće biblioteke. Puni tekstovi licenci su na sledećim stranama.</p>
<table><tr><th>Komponenta</th><th>Licenca</th><th>Izvor</th></tr>{rows}</table>
<div class='card'>Portions of this software are copyright © The FreeType Project (www.freetype.org). All rights reserved.</div>
<div class='card'><b>FFmpeg / LGPL:</b> FFmpeg biblioteke su dinamički povezane (zasebni <code>.dylib</code> fajlovi unutar aplikacije) i mogu se zameniti
sopstvenom izgradnjom. Izvorni kod korišćene verzije: <code>https://ffmpeg.org/releases/</code> (ffmpeg-8.0.4); skripta za izgradnju je deo
izvornog koda MacRDP-a. / FFmpeg is dynamically linked and replaceable; source code is available at the address above.</div>
<p class='en'>rclone (MIT) nije deo aplikacije — opciono se preuzima sa zvaničnog sajta tek kada ga korisnik instalira.</p>
{texts}
<div class='foot'>MacRDP {html.escape(version)} · © {year} {html.escape(HOLDER)}</div>
"""
open(os.path.join(out, "licence.html"), "w").write(page("MacRDP – Licence", licence))
print("ok")
