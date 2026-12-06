# Entsperren per SSH über USB (initramfs) — Design

Stand: 2026-12-06. Kleines Design (Erweiterung von Phase 1).

## Warum

Auf dem FP5 zeigt unl0kr im initramfs nichts an: der Bildschirm wird schwarz, sobald unl0kr
startet (vermutet: fbdev-Ausgabe erreicht das Panel nicht). Der Nutzer hat keine USB-Tastatur.
Das Telefon ist damit nicht entsperrbar. Eine Entsperrung, die nicht vom Display abhängt,
macht das Gerät benutzbar und erlaubt die Fehlersuche an unl0kr direkt im initramfs.

## Ziele / Nicht-Ziele

- Ziel: `./fp5 unlock` am Mac entsperrt das Root-Laufwerk über das USB-Kabel.
- Ziel: `./fp5 unlock --shell` öffnet eine Root-Shell im initramfs (Fehlersuche).
- Ziel: unl0kr bleibt aktiv; wer zuerst die Passphrase liefert, gewinnt.
- Nicht-Ziel: Entsperren über WLAN; Reparatur der unl0kr-Anzeige (folgt danach, mit dieser Shell).
- Anti-Ziel: die Passphrase in argv, Umgebung, Logs oder Dateien; SSH-Zugang ohne Schlüssel.

## Ansätze

1. **dropbear-initramfs + eigenes USB-Gadget im initramfs + eigenes Keyscript (gewählt).**
   Debian-Standardpaket für SSH-Entsperrung; nur Netzwerk und Keyscript sind FP5-spezifisch.
2. Nur Text-Konsole (askpass) über USB-Seriell (ACM-Gadget). Braucht ein Terminalprogramm am Mac,
   keine Verschlüsselung der Verbindung, keine Schlüssel-Authentifizierung. Verworfen.
3. Keyfile auf SD-Karte / automatisches Entsperren. Schwächt die Verschlüsselung. Verworfen.

## Design

- **Paket:** `dropbear-initramfs` in `phase1-late.list` (mit Begründung).
- **Keyscript:** neues `/usr/share/initramfs-tools/scripts/fp5-keyscript` (crypttab
  `keyscript=` zeigt darauf statt auf `unl0kr-keyscript`). Es startet unl0kr im Hintergrund,
  dessen Ausgabe direkt in `/lib/cryptsetup/passfifo` geht (wartet, bis die FIFO existiert),
  und führt dann `exec /lib/cryptsetup/askpass` aus. Damit funktioniert Debians
  `cryptroot-unlock` unverändert (es sucht genau askpass + passfifo). Nach der Antwort wird
  unl0kr beendet. Die Passphrase steht nie in einer Variable, argv oder Datei.
  Pfade per `FP5_ASKPASS` / `FP5_PASSFIFO` überschreibbar (nur für Tests).
- **USB-Netz im initramfs:** `/etc/initramfs-tools/scripts/init-premount/fp5-usbnet`:
  configfs mounten, Gadget `fp5init` mit ECM-Funktion (wie Mobians `mobile-usb-gadget`, macOS
  kann ECM ohne Treiber), feste MAC-Adressen, auf UDC warten (max. 30 s), `usb0` =
  `10.66.0.1/24`, busybox `udhcpd` für den Mac (Bereich .10–.20, **kein** Router, **kein** DNS).
  Läuft im Hintergrund, blockiert den Start nicht.
- **Abbau:** `/etc/initramfs-tools/scripts/init-bottom/fp5-usbnet` (nach dropbear): udhcpd
  beenden, UDC lösen, Gadget löschen. Danach richtet das System wie bisher sein eigenes Gadget
  (`mobile-usb-gadget`) ein.
- **dropbear-Optionen:** eigener Hook `/etc/initramfs-tools/hooks/fp5-usbnet` (nach dem
  dropbear-Hook) hängt an die Kopie im initramfs an:
  `DROPBEAR_OPTIONS="-p 2222 -s -j -k"` (Port 2222, kein Passwort, kein Forwarding) und
  `IP=none` als conf.d-Datei, damit initramfs-tools selbst kein DHCP versucht. Die Conffile
  `/etc/dropbear/initramfs/dropbear.conf` bleibt unverändert (sonst blockiert sie
  unattended-upgrades). udhcpd kommt über die busybox-Applets ins initramfs (kein eigener Schritt nötig).
  Nachtrag nach Review: `DROPBEAR_SHUTDOWN_TIMEOUT=5`; der Kernel hat `g_ether` fest eingebaut
  (`CONFIG_USB_ETH=y`). Ist der UDC schon belegt oder das Binden scheitert, wird das vorhandene `usb0`
  genutzt; init-bottom entfernt nur ein selbst angelegtes Gadget (Marker `/run/fp5-usbnet.gadget`).
- **Schlüssel:** der Build schreibt den SSH-Public-Key des Nutzers nach
  `/etc/dropbear/initramfs/authorized_keys` (600) mit Präfix
  `no-port-forwarding,no-agent-forwarding,no-X11-forwarding`. Host-Schlüssel erzeugt das Paket
  beim Build (neu bei jedem Build).
- **Mac:** `./fp5 unlock` = `ssh <ssh_opts> -p 2222 -t root@$FP5_HOST cryptroot-unlock`
  (Passphrase wird im TTY getippt, nicht übergeben). `--shell` ohne Befehl.
  `./fp5 flash` (voll) löscht zusätzlich den known_hosts-Eintrag `[$FP5_HOST]:2222`.
- **Doku:** guide.md (erster Start, Entsperren), Wiki (Commands, Security, Troubleshooting),
  `./fp5 help`, CLAUDE.md (Fakten: crypttab-Keyscript, Port 2222).

## Sicherheit

- Nur über USB (im initramfs gibt es kein WLAN), nur mit dem Schlüssel des Nutzers.
- Die Root-Shell im initramfs sieht keine entschlüsselten Daten.
- Bekannte Grenze (wie bei jedem dropbear-initramfs): der Host-Schlüssel liegt unverschlüsselt in
  `boot`. Wer das Telefon in der Hand hat und den Bootloader nutzt, kann ohnehin ein eigenes
  boot.img flashen (offener Bootloader). Wird in Security.md erklärt.

## Tests

- Unit: Keyscript mit Stubs (Passphrase von unl0kr; Antwort über askpass/FIFO; unl0kr wird
  beendet; nichts in argv). Overlay-Dateien vorhanden + Lizenzkopf. Paketliste. crypttab-Pfad.
  `./fp5 unlock` ruft ssh mit `-p 2222 -t root@… cryptroot-unlock`. Flash löscht beide
  known_hosts-Einträge. Hilfe/Doku-Befehle.
- Integration (Mac): image-Test prüft im initrd `dropbear`, `fp5-keyscript`, `fp5-usbnet`,
  `authorized_keys`.
- Gerät: offen (USB-Rolle ohne ADSP-Firmware beim ersten Start ist nicht verifiziert;
  dwc3 startet laut Kernel-Code im Device-Modus).

## Offen für den Bauenden

- Genaue Wartezeiten, Log-Ausgaben, Namen von Hilfsfunktionen.
