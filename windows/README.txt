MacRDP Host za Windows / for Windows
=====================================

SRPSKI
------
MacRDP Host priprema Windows računar da se na njega povežeš sa Mac-a preko MacRDP-a.

1. Pokreni MacRDP-Host.exe (na ARM računarima MacRDP-Host-ARM64.exe).
   Ako Windows prikaže "Windows protected your PC": More info -> Run anyway.
2. Klikni "Podesi sve". Windows jednom traži administratorsku dozvolu (UAC).
   Program uključuje Remote Desktop, NLA, firewall pravilo i servis,
   i po potrebi isključuje spavanje na struji i "samo Windows Hello" prijavu.
3. Na Mac-u u MacRDP-u: Dodaj PC -> Host = adresa iz programa,
   Korisnik = korisničko ime iz programa, lozinka Windows naloga (ne PIN).
   Ili sačuvaj .rdp fajl i uvezi ga u MacRDP (Uvezi .rdp).

Napomene:
- Windows Home izdanje ne može da prima Remote Desktop konekcije (potreban Pro).
- Program ne radi stalno u pozadini i ništa ne instalira; zatvori prozor kad završiš.
- Ne otvaraj port 3389 na ruteru. Za pristup preko interneta koristi Cloudflare
  Tunnel - uputstvo: https://gsk95.github.io/Mac-Remote-Desktop-OpenSource/uputstvo.html#hosting
- Za interfejs koristi Microsoft Edge (deo Windows-a).

ENGLISH
-------
MacRDP Host prepares a Windows PC so you can connect to it from a Mac with MacRDP.

1. Run MacRDP-Host.exe (MacRDP-Host-ARM64.exe on ARM PCs).
   If Windows shows "Windows protected your PC": More info -> Run anyway.
2. Click "Set up everything". Windows asks for administrator permission once (UAC).
   It turns on Remote Desktop, NLA, the firewall rule and the service, and if
   needed turns off sleep while plugged in and "Windows Hello only" sign-in.
3. On the Mac, in MacRDP: Add PC -> Host = the address shown in the app,
   User = the user name shown, the Windows account password (not the PIN).
   Or save the .rdp file and import it in MacRDP (Import .rdp).

Notes:
- Windows Home can't accept Remote Desktop connections (Pro is required).
- The app doesn't keep running in the background and installs nothing; close the window when done.
- Don't open port 3389 on your router. For access over the internet use Cloudflare
  Tunnel - guide: https://gsk95.github.io/Mac-Remote-Desktop-OpenSource/uputstvo.html?lang=en#hosting-en
- The interface uses Microsoft Edge (part of Windows).

Source: https://github.com/GSK95/Mac-Remote-Desktop-OpenSource (windows/)
