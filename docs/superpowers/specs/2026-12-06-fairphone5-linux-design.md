# Fairphone 5 → eigenes schlankes Debian-Linux — Design

Stand: 2026-12-06

## Absicht und Warum

Das Fairphone 5 (FP5, Codename `FP5`, SoC Qualcomm QCM6490 / Familie `sc7280`)
soll vom Android-Telefon zu einem **Entwicklungs- und Experimentiergerät**
werden. Darauf sollen **bestehende Linux-Apps** und vor allem
**eigene Flutter-Linux-Apps** laufen. Das Repo `/workspace` liefert dafür
Skripte, mit denen sich das Android-System mit wenig Aufwand durch ein selbst
gebautes, schlankes und sicheres Debian ersetzen lässt. Das System entsteht in
drei Phasen, die aufeinander aufbauen.

Telefonie, Lautsprecher-Audio und Kamera sind **kein Muss**.

## Ziele

1. **Phase 1, Basis:** Das Gerät bootet in ein Terminal und kann WLAN nutzen,
   damit es Pakete per `apt` installieren kann. Das System ist so schlank wie
   möglich und vor allem sicher.
2. **Phase 2, Desktop:** Ein schlanker, touch-tauglicher Desktop für das
   FP5-Display (1224×2700). Er lässt sich aus dem Terminal beenden und wieder
   starten. Standardmäßig bootet das Gerät weiter ins Terminal.
3. **Phase 3, Flutter:** Das System kann Linux-Apps ausführen, die mit dem
   aktuellen stabilen Flutter gebaut wurden. Dazu gehört ein bequemer Weg,
   eigene Flutter-Apps zu bauen und aufs Gerät zu bringen.
4. **Wenig Aufwand:** Jede Phase ist ein klarer Befehl. Ein Neuaufsetzen von
   Grund auf ist reproduzierbar.

## Nicht-Ziele

- Telefonie, SMS, Lautsprecher, Mikrofon, Hauptkamera, GPS, NFC, Fingerabdruck.
  Was das Hardware-Paket mitbringt, darf funktionieren. Es wird aber nicht
  aktiv darauf hingearbeitet.
- Ein eigener Kernel. Wir verwenden Mobians gepflegten `sc7280`-Kernel.
- Ein Installer auf dem Gerät. Das Image wird immer auf dem Mac gebaut und
  geflasht.
- Andere Geräte als das FP5.

## Anti-Ziele (wäre ein Fehlschlag, selbst wenn es „läuft“)

- Standardpasswörter wie Mobians `1234`, offenes SSH mit Passwort oder Dienste,
  die ohne Firewall im WLAN lauschen.
- Ein abgespecktes Fertig-Image, bei dem unklar ist, was drin ist. Jedes
  Paket im Image ist bewusst in einer Paketliste der jeweiligen Phase
  aufgeführt.
- Kaputte Firmware-Partitionen. Die Skripte schreiben **nur** auf `boot`,
  `userdata` und `dtbo` (letztere wird gelöscht). Modem-, Persist- und
  Vendor-Partitionen bleiben unberührt, weil Mobian daraus beim ersten Start
  die Firmware extrahiert (`droid-juicer`).
- Unbeabsichtigtes Flashen: Ein Flash ohne explizite Bestätigung oder auf
  ein Gerät, das nicht als FP5 erkannt wurde, darf nicht passieren.

## Rahmenbedingungen

- **Host:** macOS 27.2.1 auf Apple M3 Max (arm64), 128 GB RAM, 4 TB SSD.
- **Dieses Repo** ist auf dem Mac unter `/Users/...` gespeichert und in einem
  unprivilegierten Linux-arm64-Container eingebunden (Debian 12, kein root,
  keine User-Namespaces, kein Docker darin). In diesem Container kann
  **kein** Root-Dateisystem gebaut werden. Er dient nur zum Entwickeln der
  Skripte.
- **Image-Bau** braucht eine privilegierte arm64-Linux-Umgebung. Dafür startet
  `./fp5 build` auf dem Mac einen privilegierten Container (`--privileged`,
  Zugriff auf Loop-Devices und device-mapper) in **Docker Desktop**, der
  Laufzeitumgebung des Nutzers. Am 2026-12-06 geprüft: Der Docker-Desktop-Kernel
  (LinuxKit 7.0.14) hat `CONFIG_DM_CRYPT=y`, `CONFIG_BLK_DEV_DM=y` und
  `CONFIG_BLK_DEV_LOOP=y`. LUKS2 kann also im Builder angelegt werden. Da Host
  und Ziel arm64 sind, ist keine Emulation nötig.
- **Flashen** passiert nativ auf macOS mit `fastboot` (Homebrew
  `android-platform-tools`), weil Docker auf macOS kein USB durchreicht.
- **Bootloader:** Wird mit dem Code von Fairphone entsperrt (IMEI und
  Seriennummer) und dann mit `fastboot flashing unlock` (löscht alle Daten).
  `unlock_critical` ist **nicht** nötig.
- **Flutter:** Linux-arm64 wird offiziell nur auf Debian und Ubuntu mit glibc
  unterstützt. Flutter baut nicht über Architekturgrenzen hinweg, also wird
  auf arm64-Linux gebaut. Laufzeitabhängigkeit ist GTK 3.
- **Mobian-Pakete** (geprüft 2026-12-06, `repo.mobian.org`, Suite `trixie`):
  - `sc7280-support` 0.3.3 → `linux-image-6.12-sc7280` (6.12.90) und
    `qcom-support-common`. Letzteres zieht `droid-juicer`,
    `firmware-qcom-soc`, `firmware-atheros`, `rmtfs`, `qrtr-tools`,
    `protection-domain-mapper`, `tqftpserv`, `mobile-usb-networking`,
    `systemd-zram-generator` und weitere nach.
  - `staging` hat neuere Kernel (6.18, 7.3). Diese sind optional, nicht
    Standard.
  - `mobian-base` wird **nicht** verwendet, weil es Audio, Plymouth,
    Bluetooth und anderes nachzieht. Phase 1 wählt einzeln.

## Ansätze (in Betracht gezogen)

| | Ansatz | Abwägung |
|---|---|---|
| **A (gewählt)** | Eigenes minimales Debian Trixie, mit Mobians `sc7280`-Kernel- und Firmware-Paketen | Flutter wird offiziell unterstützt (glibc). Alle Debian-Apps sind per `apt` verfügbar. Debian liefert Sicherheitsupdates. Der Inhalt ist voll nachvollziehbar. Dafür etwas größer als Alpine, und die FP5-Unterstützung hängt Nura teils hinterher. |
| B | Nura (früher postmarketOS, Alpine/musl) über `pmbootstrap`, Terminal-Variante | Am schlanksten, beste FP5-Unterstützung. Flutter läuft aber nur über `gcompat` oder Flatpak: inoffiziell, bricht leicht und frisst den Platzvorteil wieder auf. |
| C | Fertiges Mobian-Image nehmen und abspecken | Am schnellsten. Widerspricht aber „bewusst schlank und sicher“ und ist weniger nachvollziehbar. |

**Gewählt: A** (Entscheidung des Nutzers am 2026-12-06). Der Grund: Ein
Flutter-Gerät ist ein Muss, und dann ist nur A zugleich schlank, sicher und
offiziell unterstützt.

## Was entschieden ist

### Gesamtablauf

```
Mac (macOS)                         Builder (privilegierter arm64-Linux-Container)
──────────                          ───────────────────────────────────────────────
./fp5 build --phase N  ───────────▶ debootstrap/mmdebstrap Trixie + Mobian-Repo
                                    + Paketliste Phase 1..N + Overlays + Härtung
                                    → out/fp5-phaseN-<datum>.boot.img
                                    → out/fp5-phaseN-<datum>.rootfs.img
./fp5 flash out/...    (fastboot, nativ auf macOS)
./fp5 ssh              (über USB-Netzwerk oder WLAN)
./fp5 flutter-deploy <app-dir>  ──▶ flutter build linux (arm64) → rsync aufs Gerät
```

Die Phasen sind **kumulativ**. Ein Image für Phase N enthält alles aus 1..N.
Zusätzlich gibt es einen **Upgrade-Weg auf dem Gerät**: `fp5-phase 2` und
`fp5-phase 3` installieren per `apt` die Pakete der nächsten Phase auf ein
laufendes System, ohne neu zu flashen. Dafür liegen dieselben Paketlisten auch
im Image.

### Phase 1: Basis (Terminal, WLAN, sicher)

- Debian Trixie arm64, `--variant=minbase` plus explizite Paketliste. Dazu das
  Mobian-Repo mit Keyring, beschränkt auf das, was das FP5 braucht
  (`sc7280-support`, `mobile-tweaks-common` bzw. `mobian-tweaks-common`).
- **Init:** systemd. Standardziel ist `multi-user.target`, also Terminal.
- **Netzwerk:** NetworkManager mit `nmcli`/`nmtui`, weil Mobians Kernel-,
  Modem- und USB-Netzwerk-Tooling darauf abgestimmt ist. Optional lassen sich
  WLAN-Zugangsdaten beim Bauen übergeben. Sie landen dann nur im
  verschlüsselten Root-Dateisystem.
- **Eingabe im Terminal** (das FP5 hat keine Tastatur), *meine Entscheidung*:
  1. Hauptweg: **SSH über USB-Netzwerk** (`mobile-usb-networking`, USB-C am
     Mac) und, sobald konfiguriert, über WLAN.
  2. Auf dem Gerät: eine Bildschirmtastatur für die Linux-Konsole
     (`buffyboard` aus dem BuffyBox-Projekt), falls in Debian bzw. Mobian
     verfügbar. Sonst eine USB-C- oder Bluetooth-Tastatur.
- **Sicherheit:**
  - Vollverschlüsselung mit LUKS2 für das Root-Dateisystem (in `userdata`).
    Entsperrt wird beim Booten über eine Touch-Eingabe in der initramfs
    (`unl0kr`, BuffyBox). Das Image wird auf dem Mac verschlüsselt gebaut,
    die Passphrase wird beim Build abgefragt und nie gespeichert.
  - Kein Standardpasswort. Benutzername, Passwort und öffentlicher SSH-Schlüssel
    werden beim Build abgefragt bzw. übergeben.
  - SSH nur mit Schlüssel, kein Root-Login, kein Passwort-Login.
  - nftables: Standard ist *drop* für eingehende Verbindungen. Die Ausnahme ist
    SSH auf dem USB-Netzwerk-Interface, im WLAN nur nach `fp5-ssh-wlan on`.
  - `unattended-upgrades` für Debian-Security und Mobian.
  - Kein Bluetooth-, Avahi-, Druck-, Audio- oder Modem-Stack in Phase 1, außer
    dem, was `qcom-support-common` für den Boot zwingend braucht.
  - AppArmor ist aktiv (Debian-Standard).
- **Größe:** so klein wie möglich. Eine Zielgröße wird nicht festgelegt. Die
  installierte Größe wird nach jedem Build ausgegeben.

### Phase 2: Desktop

- **Phosh** (*meine Entscheidung*). Das ist Mobians Standard und auf dem FP5 am
  besten erprobt. Es ist touch-optimiert, basiert auf Wayland und hat eine
  Bildschirmtastatur (Squeekboard bzw. Stevia). GTK-Apps, darunter Flutter,
  passen sich daran an. Plasma Mobile ist deutlich schwerer. Sxmo/Sway ist
  zwar leichter, aber mit Touch schlecht zu bedienen.
- Installiert wird die minimale Phosh-Sitzung ohne die volle Mobian-App-Auswahl,
  dazu ein Terminal (z. B. `gnome-console`) und ein Browser (Firefox ESR).
  Die genaue Auswahl trifft der Builder (siehe unten).
- Das Gerät bootet **weiter ins Terminal** (`multi-user.target`). Der Desktop
  läuft als systemd-Dienst `phosh.service` für den angelegten Benutzer.
- Befehl zum Wechseln: `desk start | stop | restart | status | enable-autostart |
  disable-autostart`. `desk stop` beendet die Sitzung und kehrt zur Konsole
  bzw. zu `getty` zurück.
- Display-Skalierung ist sinnvoll vorgegeben (Phosh-Skalierung ~2–2,5 für
  1224×2700).

### Phase 3: Flutter

- **Auf dem Gerät:** die Laufzeitabhängigkeiten für Flutter-Linux-Release-Bundles
  (`libgtk-3-0` und was `ldd` eines Referenz-Bundles verlangt), dazu
  Schriftarten und `xdg-desktop-portal-gtk`. Flutter-Apps laufen nativ unter
  Wayland in Phosh.
- **Bauen der eigenen Apps:** im Builder-Container (arm64-Linux) mit dem
  aktuellen stabilen Flutter-SDK. `./fp5 flutter-deploy <projektverzeichnis>`
  baut `flutter build linux --release`, kopiert das Bundle per `rsync` nach
  `~/apps/<name>/` auf dem Gerät und legt eine `.desktop`-Datei an. Die App
  erscheint dann in Phosh.
- **Optional:** das Flutter-SDK auf dem Gerät (`fp5-phase 3 --with-sdk`) für
  `flutter run -d linux` direkt am Gerät. Wegen des Speicherbedarfs ist es
  nicht Standard.
- Zusätzliche native Abhängigkeiten von Plugins (z. B. GStreamer, libsecret)
  deklariert jede App optional in einer Datei `fp5-deps.txt` im Projekt.
  `flutter-deploy` installiert diese Pakete auf dem Gerät per `apt` nach
  (*meine Entscheidung*).
- Ein Beispiel-/Smoke-Test-Projekt (`flutter create`) belegt, dass die Kette
  vom Build bis zum Start in Phosh funktioniert.

### Updates (meine Entscheidung)

- Pakete einschließlich Kernel werden **auf dem Gerät** per `apt` aktualisiert.
  Nach einem Kernel-Update erzeugt ein Hook auf dem Gerät (initramfs-tools bzw.
  Kernel-postinst, wie bei Mobian für Qualcomm-Geräte üblich) das `boot.img`
  neu und schreibt es in die `boot`-Partition. Das Anti-Ziel „nur `boot`,
  `userdata`, `dtbo`“ gilt damit auch für das Gerät: Der Hook schreibt nur
  `boot`.
- `unattended-upgrades` installiert Sicherheitsupdates automatisch. Neue Kernel
  werden installiert, ein Neustart erfolgt aber nie automatisch.
- Notfall: `./fp5 flash --boot-only <boot.img>` schreibt nur `boot` und lässt
  Daten unberührt, etwa wenn ein Kernel-Update nicht mehr bootet.
- Ein vollständiges `./fp5 flash` löscht `userdata` und damit alles. Das wird
  beim Bestätigen deutlich angezeigt.

### Reproduzierbarkeit (meine Entscheidung)

„Reproduzierbar“ heißt: Derselbe Befehl erzeugt jederzeit ein funktionierendes
System aus den **aktuellen** Paketen. Es gibt kein Pinning auf Snapshots,
Mobian hat auch keinen Snapshot-Dienst. Jedes Build protokolliert die
installierten Paketversionen (`out/<image>.manifest`) und die verwendete
Flutter-Version, damit sich Unterschiede nachvollziehen lassen.

### Werkzeuge rund ums Gerät

- `./fp5 doctor`: prüft die Voraussetzungen auf dem Mac (fastboot, Container
  Runtime, freier Platz) und das Gerät (fastboot-Produktname `FP5`, entsperrt).
- `./fp5 flash`: zeigt Ziel und Dateien und verlangt die Eingabe von `FP5` als
  Bestätigung. Danach: `fastboot flash boot`, `fastboot flash userdata`,
  `fastboot erase dtbo`, `fastboot reboot`.
- `./fp5 restore-android`: dokumentierter Weg zurück zum offiziellen
  Fairphone-Image (Fairphone-Werksimage bzw. Fairphones Installationsanleitung).
- `docs/`: Schritt-für-Schritt-Anleitung von „Fairphone ausgepackt“ bis
  „Flutter-App läuft“, auf Deutsch.

## Bedrohungsmodell (mein Vorschlag, mit der Freigabe dieses Dokuments bestätigt)

- **Geschützt:** Daten auf dem ausgeschalteten bzw. gesperrten Gerät
  (LUKS2-Vollverschlüsselung) und der Netzwerkzugang (eingehend alles zu).
- **Akzeptiertes Restrisiko:** Weil der Bootloader entsperrt bleibt, kann
  jemand mit physischem Zugriff ein manipuliertes `boot.img` bzw. eine
  manipulierte initramfs aufspielen und die Passphrase abgreifen. Ein
  Neusperren mit eigenen AVB-Schlüsseln ist nicht vorgesehen, weil es das
  Gerät unbrauchbar machen kann. Die Anleitung weist auf dieses Risiko hin.
- **SSH:** Standardmäßig nur über USB-Netzwerk. Für das WLAN wird es per
  `fp5-ssh-wlan on|off` gezielt eingeschaltet, was die Firewall-Regel und die
  `sshd`-Bindung anpasst.

## Was dem Builder überlassen ist

- Ob mmdebstrap oder debos (mit `--disable-fakemachine` im privilegierten
  Container) verwendet wird. Das Ergebnis muss dieselben zwei Images liefern.
- Exakte Paketlisten pro Phase, solange sie die Anti-Ziele einhalten und
  begründet bzw. kommentiert sind.
- Wie das boot.img erzeugt wird (Mobians `mkbootimg`-Parameter und DTB für
  `qcm6490-fairphone-fp5` aus `mobian-recipes` übernehmen) und wie die
  initramfs mit `unl0kr` und `cryptsetup` gebaut wird. Falls `unl0kr` bzw.
  `buffyboard` in Debian/Mobian nicht verfügbar ist, kommt ein dokumentierter
  Ausweichweg mit kurzer Begründung ins Repo.
- Sprache der Skripte: POSIX-sh bzw. Bash, mit `shellcheck` geprüft.
- Testbarkeit: alles, was ohne Gerät testbar ist (Argumente, Paketlisten,
  Image-Inhalt per Loop-Mount im Builder), wird automatisch getestet.
- Kernel-Version: Standard ist `linux-image-6.12-sc7280` (trixie), optional
  über einen Build-Schalter die `staging`-Kernel.

## Quellen

- Debian Wiki FP5: https://wiki.debian.org/InstallingDebianOn/Fairphone/Fairphone5
- Mobian-Repo: https://repo.mobian.org/ · Images: https://images.mobian-project.org/qcom/weekly/
- Mobian-Rezepte: https://salsa.debian.org/Mobian-team/mobian-recipes
- Fairphone Bootloader: https://support.fairphone.com/hc/en-us/articles/10492476238865
- FOSDEM 2026, Mainline kernel for Fairphones: https://fosdem.org/2026/schedule/event/mainline_kernel_for_fairphones_-_2026_update
- Flutter unterstützte Plattformen: https://docs.flutter.dev/reference/supported-platforms
- Flutter Linux bauen: https://docs.flutter.dev/platform-integration/linux/building
