# Audio: Ton aus dem Lautsprecher für alle Apps (Design)

Datum: 2026-12-07. Status: Entwurf, wartet auf Freigabe.

## Ziel und Grund

Der Nutzer will „normal Sound über alle Apps per Lautsprecher“, zum Beispiel Browser und Flutter-Apps.
Bisher stand in `CLAUDE.md` „Calls and audio are not goals“; das Ziel Lautsprecher-Ton ist neu (2026-12-07).

**Erfolg:** Nach Flashen eines neuen Images (oder `fp5-phase 2` auf einem bestehenden Handy) kommt Ton aus Firefox
und Flutter-Apps aus dem Lautsprecher, ohne Handarbeit, auch nach jedem Neustart.

**Nicht-Ziele:** Mikrofon, Anrufe, Kopfhörer (USB-C-Port ist nur Gerät, kein Host), getrennte Wahl
Hörmuschel/Lautsprecher, Hardware-Lautstärke der Verstärker, UCM-Profil.

**Anti-Ziele (wäre ein Fehlschlag, auch wenn Ton kommt):** langsames Display (der Grund für 6.18 war ein flüssiges
Phosh), weniger Sicherheit (keine neuen offenen Ports, nichts am Bootloader), Handarbeit nach jedem Neustart.

## Belegt auf dem Gerät (Test von Hand, 2026-12-07)

Details in `CLAUDE.md` Abschnitt 6, „Audio spike“.

- Nur Mobians `linux-image-7.3-sc7280` (7.3.7, Staging) hat die Lautsprecher-Einträge im DTB (zwei `aw88261`,
  Upstream-Commit 83f13e07c521) und das Modul `snd-soc-aw88261`. 6.18 hat sie nicht.
- Display unter 7.3: zweiter und dritter Start flüssig, 0 `kickoff timeout`. Der erste Start nach der Installation
  war langsam, Ursache unbekannt.
- Firmware: Android `vendor/firmware/aw882xx_acf.bin` (in `super`), mit droid-juicer als `aw88261_acf.bin` nach
  `/lib/firmware/updates/qcom/qcm6490/fairphone5/` kopiert. Beide Verstärker laden sie (chip id 2113).
- Routing: `amixer -c0 cset name='QUIN_MI2S_RX Audio Mixer MultiMedia1' on` → `speaker-test` hörbar.
- PipeWire (`pipewire pipewire-pulse pipewire-alsa wireplumber`): Karte startet mit Profil `off`. Das Profil
  `stereo-fallback` hängt am Port `analog-output-headphones` und ist ohne Kopfhörer „nicht verfügbar“, deshalb
  verbindet WirePlumber nichts. Profil `pro-audio` geht. Eine WirePlumber-Regel
  (`monitor.alsa.rules`, `api.alsa.card.name = "Fairphone 5"` → `device.profile = "pro-audio"`) hält es über
  Neustarts. Ton aus `pw-play` und aus Firefox bestätigt.

## Ansätze

- **A (gewählt):** genau das Getestete: WirePlumber-Regel „pro-audio“ + Routing-Schalter beim Start setzen.
  Belegt, wenig Arbeit. Kosten: Phosh-Lautstärke ist reine Software-Lautstärke; Hörmuschel und Lautsprecher spielen
  immer beide.
- **B:** eigenes UCM-Profil für das FP5. Üblicher Weg, später erweiterbar (Kopfhörer, Mikrofon), aber viel Versuch
  und Irrtum auf dem Gerät; kein fertiges Profil gefunden.
- **C:** A jetzt, B später, wenn Mikrofon/Kopfhörer Ziel werden oder Mobian ein Profil liefert.

Der Nutzer hat **A** gewählt (2026-12-07). B bleibt als offener Punkt in `CLAUDE.md` Abschnitt 8.

## Entwurf

### 1. Kernel 7.3 wird Standard (Phase 1, Build)

- `FP5_KERNEL` Standard `7.3` statt `6.18` (`lib/common.sh`, `config/fp5.conf.example`, Doku, Wiki).
  `install_kernel` funktioniert schon für jede Version aus Staging (Pin 100) und behält die Regel „genau ein Kernel“.
- 6.18 und 6.12 bleiben erlaubt; Doku sagt: ohne Lautsprecher.
- Die zwei 6.18-Fixes (Modulliste `fp5-usb-touch`, `fp5-dtb-usb`) greifen unter 7.3 schon (auf dem Gerät gesehen:
  `dr_mode` gesetzt, Module im initramfs, Touch und Entsperren gingen).

### 2. Verstärker-Firmware über droid-juicer (Phase 1)

- droid-juicer liest seine Geräteliste nur aus `/usr/share/droid-juicer/configs/<compatible>.toml` (im Binary
  gelesen; `/etc/droid-juicer/config.toml` hat nur `[postprocess]`).
- Eigene vollständige Liste `fairphone,fp5.toml` = Mobians Liste + Eintrag
  `{ name = "aw882xx_acf.bin", rename = "aw88261_acf.bin" }` im Block `partition = "vendor", origin = "firmware"`.
  Sie liegt unter `device/usr/share/fp5/` (nicht im Overlay, weil das Overlay vor dem Hook kopiert wird).
- Der Phase-1-Hook lenkt Mobians Datei mit `dpkg-divert --local --rename` um und legt unsere Datei an ihre Stelle.
  So überschreibt ein droid-juicer-Update unsere Datei nicht. Wiederholbar (zweiter Lauf ändert nichts).
- Beim ersten Start kopiert droid-juicer dann alles in einem Lauf, und `status.json` ist vollständig.
- Risiko: ändert Mobian seine Liste, fehlt die Änderung bei uns. Der Integrationstest `rootfs` prüft, dass jede
  Zeile `name = ...` der umgelenkten Mobian-Datei auch in unserer steht.

### 3. Sound-Server (Phase 2)

- `phase2.list`: `pipewire`, `pipewire-pulse`, `pipewire-alsa`, `wireplumber`, `alsa-utils` (amixer für das
  Routing), jeweils mit Grund-Kommentar, `--no-install-recommends`.
- `rtkit` nicht (PipeWire warnt nur; ohne Knacken im Test). Notiert als Idee, falls es knackt.

### 4. Profil-Regel (Phase 2)

- Overlay `etc/wireplumber/wireplumber.conf.d/51-fp5-audio.conf` mit der getesteten Regel (systemweit statt im
  Home-Ordner).

### 5. Routing beim Start (Phase 2)

- Skript `/usr/local/sbin/fp5-audio-route`: sucht die Karte mit Namen „Fairphone 5“, schaltet
  `QUIN_MI2S_RX Audio Mixer MultiMedia1` ein. Schlägt nie fehl (nur Warnung), ändert nichts, wenn die Karte fehlt.
- Start über eine udev-Regel bei `ACTION=="add"`, `SUBSYSTEM=="sound"`, `KERNEL=="controlC*"` (Karte ist dann
  fertig angemeldet). Kein `alsactl store` im Image: der Zustand enthält alle ~1300 Schalter und hängt vom Kernel ab.
- Verstärker-Lautstärke bleibt beim Treiber-Standard (270 = −22,5 dB, im Test passend).

### 6. Bestehendes Handy

Abschnitt im Guide: neue `device/`-Dateien kopieren (wie bei 6.18), `fp5-phase 2`, die Test-Dateien entfernen
(`/usr/share/droid-juicer/configs/fp5-audio-test.toml`, `~/.config/wireplumber/wireplumber.conf.d/51-fp5-test.conf`),
6.18 entfernen, sobald 7.3 läuft (`apt purge linux-image-6.18-sc7280`). Die Firmware ist schon da.

### 7. Tests und Doku

- Unit-Tests (TDD): Standard-Kernel 7.3; Hook lenkt um und installiert die Liste (stubs für `dpkg-divert`),
  zweiter Lauf idempotent; Liste enthält den aw88261-Eintrag; `fp5-audio-route` (stub `amixer`/`aplay`): Karte da →
  Schalter gesetzt, Karte fehlt → nichts, Exit 0; udev-Regel und WirePlumber-Regel vorhanden; Paketliste.
- Integration (Mac): `rootfs` prüft Umlenkung, Listen-Vergleich, Overlay-Dateien; `image` mit 7.3.
- Doku: Guide (Kernel, Audio, Umzug), Wiki (Configuration, Troubleshooting: „kein Ton“ → `wpctl status`,
  Profil, Routing), `CLAUDE.md`, Abnahme-Checkliste neu: „P2: Ton aus Firefox über den Lautsprecher“.

## Dem Umsetzer überlassen

Genaue Testnamen, Aufteilung der Tasks, Wortlaut der Meldungen, ob die udev-Regel das Skript direkt oder über eine
kurze systemd-Unit startet (Hauptsache: läuft nach dem Anmelden der Karte, blockiert udev nicht).

## Risiken

- Früherer Forenbericht über einen Absturz des aw88261-Treibers beim Abspielen: im Test nicht gesehen.
- Langsamer erster Start unter 7.3 einmal gesehen. Abnahme misst `kickoff timeout` nach dem ersten Start des neuen
  Images.
- 7.3 kommt aus Mobian Staging und kann sich ändern; der Pin 100 holt nur den Kernel.
- USB-Ausfall nach einigen Minuten wurde unter 6.18 gesehen; unter 7.3 nicht geprüft.
