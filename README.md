# MacRDP

Remote Desktop klijent za macOS, napravljen po uzoru na Microsoft Remote Desktop.
Za RDP protokol koristi FreeRDP 3 (SDL klijent, bez X11). Po potrebi, za pojedinačnu konekciju
može da koristi i Microsoft Windows App.

## Preuzimanje / Download

**[⬇ MacRDP.dmg (najnovija verzija)](https://github.com/GSK95/Mac-Remote-Desktop-OpenSource/releases/latest/download/MacRDP.dmg)** ·
[sajt / website](https://gsk95.github.io/Mac-Remote-Desktop-OpenSource/) ·
[uputstvo / instructions](https://gsk95.github.io/Mac-Remote-Desktop-OpenSource/uputstvo.html)

- macOS **10.15 Catalina i noviji** (na 10.15–12 klasičan AppKit interfejs, na 13+ puni SwiftUI interfejs)
- Universal: **Apple Silicon i Intel**
- RDP motor (FreeRDP 3) je ugrađen — ništa dodatno ne treba da se instalira

## MacRDP Host za Windows

**[⬇ MacRDP-Host-windows.zip](https://github.com/GSK95/Mac-Remote-Desktop-OpenSource/releases/latest/download/MacRDP-Host-windows.zip)** — mali program za Windows računar na koji se povezuješ.
Proveri i jednim klikom podesi Remote Desktop, NLA, firewall (samo privatne mreže), servis, pristup naloga,
spavanje i Windows Hello prijavu, pa pokaže adresu i korisničko ime za MacRDP (i napravi `.rdp` fajl).
Svaka izmena traži Windows UAC dozvolu; sam program ne radi kao administrator, ništa ne instalira i ne radi u pozadini.
Windows 10/11 Pro, Enterprise ili Education, x64 i ARM64. Izvorni kod je u [`windows/`](windows/) (Go, bez zavisnosti).

```bash
./scripts/build_windows.sh           # dist/windows/MacRDP-Host-<verzija>-windows.zip (sa Mac-a, treba Go)
```

## Build iz izvornog koda

```bash
scripts/build_freerdp_universal.sh   # jednom: universal FreeRDP (traje dugo)
./build.sh                           # dist/MacRDP.app (universal, min. macOS 10.15)
./build.sh --native                  # brži build samo za ovaj Mac
./scripts/make_dmg.sh                # dist/MacRDP-<verzija>.dmg sa uputstvom i licencama
```

Potreban je Swift 5.9+ (Command Line Tools su dovoljni, Xcode nije obavezan).

## Mogućnosti

- **Konekcije** se čuvaju odmah, u `~/Library/Application Support/MacRDP/connections.json`
  (uz automatsku `.bak` rezervnu kopiju). Lozinke idu u macOS Keychain.
  Konekcije možeš da izmeniš, dupliraš, obrišeš, grupišeš i pretražuješ, i da ih uvezeš/izvezeš kao `.rdp`.
  Dupli klik na `.rdp` fajl u Finder-u otvara konekciju.
- **Ekran:** pun ekran ili prozor; rezolucija kao lokalni ekran, fiksna (sa predefinisanim vrednostima) ili procenat ekrana;
  Retina/HiDPI; dinamička rezolucija; smart sizing; skaliranje Windows desktopa (100–300 %); dubina boja.
- **Više monitora:** svi, izabrani (lista monitora sa rezolucijama) ili span.
- **Clipboard:** dvosmerni ili jednosmerni, uključujući kopiranje fajlova.
- **Diskovi:** lokalni folderi, Home folder, svi diskovi iz /Volumes i mrežni share-ovi
  (SMB, FTP, SFTP, WebDAV, AFP, NFS). Share se automatski montira pre povezivanja i u Windows-u
  se vidi kao `\\tsclient\Ime`.
- **Zvuk, mikrofon, štampači, smart kartice, USB, raspored tastature.**
- **Performanse:** tip veze, kodek (AVC444 za editovanje, AVC420, Progressive, RemoteFX, legacy),
  vizuelni efekti, bitmap keš i trajni keš.
- **Stabilnost:** auto-reconnect u samom protokolu; ako proces potpuno padne zbog mreže,
  aplikacija ga ponovo pokreće sa sve dužim razmakom između pokušaja; timeout se podešava.
- **RD Gateway:** HTTP, RPC i ARM transport, sa istim ili posebnim kredencijalima.
- **Sertifikati:** pitaj / TOFU / zakačen otisak / ignoriši / odbij. „Sinhronizuj sertifikat sa servera“
  preuzima i pamti sertifikat. Postoji i sinhronizacija CA sertifikata iz macOS Keychain-a (firmini/MDM CA),
  uvoz CA fajlova i pregled i brisanje zapamćenih sertifikata.
- **Izgled:** Glossy (staklena) ili klasična tema, sa 5 boja (Podešavanja → Izgled i jezik).
- **Jezik:** srpski ili engleski (ili jezik sistema). Promena ponovo pokreće aplikaciju.
  Prevodi su u `scripts/en.py`, a `build.sh` od njih pravi `Localizable.strings`.
- **Traka menija (tray):** brzo povezivanje i aktivne sesije su dostupni iz trake menija. Kada zatvoriš prozor,
  aplikacija nestaje iz Dock-a i čeka u traci (0 % CPU). Opciono se pokreće pri prijavi na Mac.
- **Sesije:** lista aktivnih sesija sa stanjem i logom uživo, dugmad „Prikaži“ i „Prekini“, logovi se čuvaju na disku.

## Podešavanja, ažuriranja i održavanje

- **Izgled:** Glossy ili klasična tema, svetla/tamna/sistemska, 8 boja + „Moja boja“ (bilo koja boja), manje providnosti,
  dugme „Podrazumevani izgled“.
- **Ažuriranja (Podešavanja → Ažuriranja, ili meni MacRDP → Proveri ažuriranja…):** aplikacija pri pokretanju i na svakih
  6 sati proverava `update.json` na tvom serveru i prozorom javlja novu verziju (Preuzmi i instaliraj / Kasnije / Preskoči).
  Paket se proverava (SHA-256 + Ed25519 potpis + potpis koda), zatim se aplikacija zamenjuje i ponovo pokreće;
  prethodna verzija se čuva u `~/Library/Caches/MacRDP/Updates`.
- **Održavanje:** provera integriteta (potpis aplikacije, resursi, JSON podaci, dozvole, FreeRDP) sa dugmadima za popravku,
  rezervne kopije (`~/Library/Application Support/MacRDP Backups`) i povratak na fabrička podešavanja po stavkama.
  Pri pokretanju se radi brza provera podataka; ako je nešto oštećeno, aplikacija nudi automatsku popravku.

### Objava nove verzije na Hostinger

1. Jednom: `swift scripts/update_keygen.swift` (već urađeno — ključ je u `~/.macrdp/update_signing.key`; **napravi kopiju
   tog fajla na sigurnom mestu**: bez njega postojeće instalacije ne mogu da prime nove verzije).
2. Jednom: `cp scripts/update_server.conf.example scripts/update_server.conf` i upiši FTP podatke i javnu HTTPS adresu.
3. Za svaku verziju: povećaj broj u `VERSION`, pa
   `./scripts/publish_update.sh "Šta je novo"` (gradi, pakuje, potpisuje i šalje preko FTPS-a; prvi put pita FTP lozinku i čuva je u Keychain-u).

## DMG i sajt

```bash
./scripts/make_dmg.sh     # dist/MacRDP-<verzija>.dmg (prevuci u Applications, uputstvo i licence kao PDF) + dist/docs/
./scripts/make_site.sh    # dist/site/ — sajt + MacRDP.dmg + PDF-ovi, spreman za upload
```

Izvor sajta je `site/` (čist HTML/CSS, srpski/engleski). Licence komponenti su u `Resources/licenses/`.
Pri prvom pokretanju `make_dmg.sh` macOS traži dozvolu da Terminal upravlja Finder-om (raspored ikonica u DMG prozoru).
