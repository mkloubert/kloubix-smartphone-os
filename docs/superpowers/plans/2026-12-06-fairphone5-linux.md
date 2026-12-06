# Fairphone 5 Debian-Linux: Umsetzungsplan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.
>
> **Git:** Der Nutzer führt **alle** schreibenden git-Befehle selbst aus. Es gibt keine Commit-, Branch- oder Worktree-Schritte. Am Ende jeder Aufgabe steht stattdessen „Übergabe“: Liste die geänderten Dateien auf, damit der Nutzer committen kann. Lesende git-Befehle (status, diff, log) sind erlaubt.

**Ziel:** Skripte in `/workspace`, die auf dem Mac ein verschlüsseltes, minimales Debian Trixie für das Fairphone 5 bauen und flashen. Das geht in drei kumulativen Phasen: Terminal, dann Phosh, dann Flutter-Laufzeit. Dazu kommen Werkzeuge auf dem Gerät und für das Deployment von Flutter-Apps.

**Architektur:**
- Das Mac-CLI `./fp5` (Bash, kompatibel mit 3.2) startet für den Bau einen privilegierten Docker-Desktop-Container (Debian Trixie arm64). Darin bauen `mmdebstrap`, `cryptsetup`, `mkbootimg` und `img2simg` ein Image-Paar aus `boot.img` und `rootfs.img`.
- Geflasht wird nativ mit `fastboot` auf macOS.
- Phasenlogik gibt es nur einmal: `fp5-phase` liegt im Image und wird beim Bau im chroot sowie später auf dem Gerät ausgeführt.

**Tech-Stack:**
- Bash (Mac: 3.2-kompatibel; Gerät und Builder: Bash 5)
- Docker Desktop, mmdebstrap, cryptsetup (LUKS2), mkbootimg und img2simg (Debian `mkbootimg`, `android-sdk-libsparse-utils`)
- Mobian-Repo (`sc7280-support`, `unl0kr`)
- Phosh 0.46, NetworkManager, nftables
- Flutter stable (Linux arm64)

**Spec:** `docs/superpowers/specs/2026-12-06-fairphone5-linux-design.md`

## Global Constraints

- Ziel: Fairphone 5, fastboot-Produktname `FP5`, DTB `qcom/qcm6490-fairphone-fp5.dtb`.
- Basis: Debian `trixie` arm64. Quellen:
  - `trixie`, `trixie-updates`, `trixie-security`, jeweils `main non-free-firmware`
  - Mobian `https://repo.mobian.org/` `trixie` `main non-free-firmware`
- Mobian-Signaturschlüssel (gepinnt):
  - `D569936C7E32F193CBAAEC48393F924A855FB27D` (Archiv)
  - `320660101B990C009FC0DC5AACB9BCCBED53C8BC` (Staging, nur für Kernel ≠ 6.12)
- Kernel: Standard `linux-image-6.12-sc7280` (über `sc7280-support`). Optional `FP5_KERNEL=6.18|7.3` aus Mobian `staging` mit Pin-Priority 100. Installiert wird dann nur `linux-image-${FP5_KERNEL}-sc7280`.
- Kein `mobian-base`. Pakete kommen nur aus `device/usr/share/fp5/packages/phase{1,2,3}.list`. Alle Installationen laufen mit `--no-install-recommends`.
- Geflasht wird **nur** auf `boot` und `userdata`, und `dtbo` wird gelöscht. Auf dem Gerät schreibt nur der Mobian-Hook `zz-qcom-bootimg` (aus `qcom-phone-utils`) nach `boot`.
- boot.img (aus `mobian-recipes/devices/qcom/configs/sc7280.toml`):
  - Parameter: `--header_version 2 --kernel_offset 0x8000 --ramdisk_offset 0x1000000 --second_offset 0x0 --tags_offset 0x100 --pagesize 4096 --dtb_offset 0x1f00000 --dtb <dtb>`
  - kernel = `vmlinuz` + DTB, aneinandergehängt
  - cmdline exakt: `mobile.root=/dev/mapper/root mobile.qcomsoc=qcom/qcm6490 mobile.vendor=fairphone mobile.model=fp5 init=/sbin/init ro quiet`
- Root-Dateisystem: LUKS2 (`--type luks2 --cipher aes-xts-plain64 --key-size 512 --hash sha512 --pbkdf argon2id`) direkt auf `userdata`, ohne Partitionstabelle. Darin ext4 mit `-b 4096` und `MKE2FS_DEVICE_SECTSIZE=4096`, fstab-Option `x-systemd.growfs`. Das Image wird mit `img2simg` in ein Sparse-Image umgewandelt.
- crypttab exakt: `root UUID=<luks-uuid> none luks,keyscript=/usr/share/initramfs-tools/scripts/unl0kr-keyscript`
- Benutzer: UID **1000** (Pflicht, weil `phosh.service` `User=1000` hat), Gruppen `sudo`, `netdev`, `video`, `input`, `render`. Root ist gesperrt (`passwd -l root`).
- Geheimnisse (LUKS-Passphrase, Benutzerpasswort, WLAN-PSK) gehen **nur über stdin** in den Container. Sie stehen nie in argv, ENV, Logs oder Docker-Labels. Ins Image kommt nur der Passwort-Hash (`openssl passwd -6`), außerdem die WLAN-PSK im verschlüsselten Rootfs (Rechte 600).
- USB-Netz: Das Gerät ist `10.66.0.1/24` (`mobile-usb-networking`, NM „shared“).
- Mac-Skripte: kompatibel mit Bash 3.2. Verboten sind `declare -A`, `mapfile`/`readarray`, `${x,,}`/`${x^^}`, `|&`, `&>>` und `coproc`.
- Sprache: Ausgaben an den Nutzer und Doku auf Deutsch, Code und Bezeichner auf Englisch.
- Repo-Lizenz: `LICENSE-HEADER.txt` kommt als Kommentarkopf in jede neue Skriptdatei.

## Review Focus

1. **Falsches oder gesperrtes Gerät in fastboot.** Ist `getvar product` ≠ `FP5` oder `getvar unlocked` ≠ `yes`, bricht `flash` ab, bevor etwas geschrieben wird. Test in Task 8.
2. **`boot.img` und `rootfs.img` aus verschiedenen Builds.** Die crypttab-UUID im initramfs passt dann nicht, und das Gerät bootet nicht. `flash` nimmt deshalb eine Build-ID und flasht nur ein Paar mit identischem Präfix. Test in Task 8.
3. **Passphrase leer, zu kurz (< 8 Zeichen) oder bei der Wiederholung abweichend.** Der Abbruch passiert vor dem Docker-Start. Geheimnisse tauchen nie in argv oder ENV auf. Test in Task 7.
4. **Docker Desktop läuft nicht, oder es ist zu wenig Platz frei (< 20 GB).** `doctor` und `build` melden das klar auf Deutsch, statt kryptisch abzubrechen. Test in Task 7.
5. **Benutzer hat nicht UID 1000.** Phosh würde unter dem falschen Konto starten. Der Rootfs-Bau prüft die UID, und `fp5-phase 2` bricht mit Erklärung ab. Test in Task 4.

---

## Dateistruktur

```
fp5                                   # Mac-CLI, Dispatcher
lib/common.sh                         # die, info, confirm_word, load_config, require_cmd (Mac)
lib/build.sh                          # cmd_build, read_secrets, docker-Aufruf
lib/flash.sh                          # cmd_flash, cmd_doctor, cmd_ssh, cmd_restore_android
lib/flutter.sh                        # cmd_flutter_deploy
config/fp5.conf.example
builder/Dockerfile                    # Image fp5-builder
builder/flutter.Dockerfile            # Image fp5-flutter (FROM fp5-builder)
builder/build-image.sh                # Einstieg im Container
builder/lib/keyring.sh                # verify_keyring
builder/lib/rootfs.sh                 # build_rootfs, setup_user, setup_wifi
builder/lib/image.sh                  # make_encrypted_image, write_crypttab_fstab, regen_initramfs
builder/lib/bootimg.sh                # bootimg_args, make_bootimg
builder/keys/fingerprints.txt
device/usr/local/sbin/fp5-phase
device/usr/local/sbin/fp5-ssh-wlan
device/usr/local/bin/desk
device/usr/share/fp5/packages/phase1.list phase2.list phase3.list phase3-sdk.list
device/usr/share/fp5/overlay/phase1/...   # sshd, nftables, unattended-upgrades, apt sources
device/usr/share/fp5/overlay/phase2/...   # polkit rule, phoc.ini
device/usr/share/fp5/hooks/phase1.sh phase2.sh phase3.sh
tests/lib.sh tests/run.sh tests/test_*.sh tests/integration/*.sh
docs/anleitung.md
```

Tests liegen unter `tests/`. `tests/run.sh` läuft ohne root und ohne Netz in jedem Linux oder macOS mit Bash. Externe Befehle (`docker`, `fastboot`, `systemctl`, `apt-get`, `ssh`, `rsync`, `nft`, `chvt`, `sudo`) werden über PATH-Stubs ersetzt. `tests/integration/` braucht den privilegierten Builder und wird über `./fp5 test --integration` ausgeführt.

---

### Task 1: Test-Harness, Konfiguration und CLI-Gerüst

**Dateien:**
- Neu: `tests/lib.sh`, `tests/run.sh`, `tests/test_cli.sh`, `tests/test_bash32.sh`
- Neu: `fp5`, `lib/common.sh`, `config/fp5.conf.example`, `.gitignore` (Datei anlegen, kein git-Befehl)

**Schnittstellen:**
- Liefert:
  - `tests/lib.sh`: `assert_eq <expected> <actual> [msg]`, `assert_contains <haystack> <needle>`, `assert_not_contains`, `assert_status <code> <cmd...>`, `make_stub <name> [<exit> [<stdout>]]`. Der Stub schreibt `name args` als Zeile nach `$STUB_LOG` und stdin nach `$STUB_LOG.<name>.stdin`. Dazu `setup_tmp` (setzt `$T`, `$STUB_LOG`, PATH-Präfix `$T/bin`).
  - `lib/common.sh`: `die <msg>` (Exit 1, Präfix `FEHLER:`), `info <msg>`, `confirm_word <prompt> <word>` (liest stdin, liefert 0 nur bei exakter Übereinstimmung), `load_config` (liest `${FP5_CONFIG:-./fp5.conf}`, setzt Defaults, prüft Pflichtwerte), `require_cmd <cmd> <hinweis>`.
  - `fp5 <subcommand>` mit `help|doctor|build|flash|ssh|flutter-deploy|restore-android|test`. Ein unbekannter Befehl liefert Exit 2 und zeigt die Hilfe.
- Konfigurationsschlüssel mit Defaults:
  - `FP5_USER` (Pflicht)
  - `FP5_HOSTNAME=fp5`
  - `FP5_SSH_PUBKEY_FILE=~/.ssh/id_ed25519.pub` (Pflicht, die Datei muss existieren)
  - `FP5_KERNEL=6.12`
  - `FP5_IMAGE_SIZE=6G`
  - `FP5_LOCALE=de_DE.UTF-8`
  - `FP5_TIMEZONE=Europe/Berlin`
  - `FP5_KEYMAP=de`
  - `FP5_OUT=./out`
  - `FP5_FLUTTER_CHANNEL=stable`

- [ ] **Schritt 1: Tests schreiben.** In `tests/test_cli.sh`:
  - `test_unknown_command_exits_2`: `./fp5 quatsch` → Status 2, Ausgabe enthält `Verwendung:`.
  - `test_help_lists_commands`: Die Ausgabe enthält alle acht Befehle.
  - `test_missing_config_message`: Fehlt die Config, meldet `FP5_CONFIG=$T/none ./fp5 build` Status 1 und `cp config/fp5.conf.example fp5.conf`.
  - `test_kernel_validation`: `FP5_KERNEL=5.0` → Status 1, Ausgabe enthält `6.12, 6.18, 7.3`.
  - `test_confirm_word`: `echo FP5 | confirm_word x FP5` → 0. `echo fp5 | …` → 1.

  In `tests/test_bash32.sh`: `test_no_bash4_constructs` greppt `fp5 lib/*.sh` nach den verbotenen Konstrukten aus den Global Constraints und erwartet 0 Treffer.
- [ ] **Schritt 2:** `bash tests/run.sh` → FAIL (fp5 fehlt).
- [ ] **Schritt 3:** Umsetzen. `fp5` ermittelt das Repo-Verzeichnis per `cd "$(dirname "$0")" && pwd -P` und lädt `lib/*.sh` per `source`. `.gitignore` enthält `/fp5.conf` und `/out/`.
- [ ] **Schritt 4:** `bash tests/run.sh` → alle PASS.
- [ ] **Übergabe:** Dateiliste an den Nutzer.

### Task 2: Paketlisten und `fp5-phase`

**Dateien:**
- Neu: `device/usr/share/fp5/packages/phase{1,2,3}.list`, `phase3-sdk.list`
- Neu: `device/usr/local/sbin/fp5-phase`, `device/usr/share/fp5/hooks/phase{1,2,3}.sh` (zunächst leer bzw. minimal)
- Neu: `tests/test_fp5_phase.sh`, `tests/test_package_lists.sh`

**Schnittstellen:**
- Liefert: `fp5-phase <1|2|3> [--with-sdk] [--root DIR] [--no-apt]`, Exit 0 bei Erfolg.
  - Für jede Phase k = 1..N, in dieser Reihenfolge: `apt-get install -y --no-install-recommends $(Liste k)`, dann `cp -a` von `overlay/phase<k>/.` nach `DIR/`, dann `hooks/phase<k>.sh DIR`.
  - `--with-sdk` ist nur mit N=3 gültig und installiert zusätzlich `phase3-sdk.list`.
  - `--root` ist der Standard `/` und dient für Tests und den chroot.
  - `--no-apt` überspringt apt, weil mmdebstrap die Pakete selbst installiert.
  - Nach Erfolg schreibt es `N` nach `DIR/etc/fp5-phase`.
  - Listenformat: ein Paket pro Zeile, `#`-Kommentare erlaubt. Jede Zeile hat einen Kommentar mit Begründung.
- **phase1.list** (Pflichtinhalt):
  - Systemd und Basis: `systemd systemd-sysv systemd-resolved systemd-timesyncd udev dbus libpam-systemd sudo locales console-setup kbd less nano bash-completion ca-certificates curl iproute2 iputils-ping`
  - Netz und Sicherheit: `network-manager wpasupplicant wireless-regdb iw rfkill openssh-server nftables unattended-upgrades apparmor`
  - Boot und Verschlüsselung: `cryptsetup cryptsetup-initramfs initramfs-tools unl0kr e2fsprogs zstd`
  - Mobian und Gerät: `mobian-archive-keyring sc7280-support`
- **phase2.list:** `phosh-core gnome-console firefox-esr fonts-noto-core polkitd`
- **phase3.list:** `libgtk-3-0t64 libblkid1 liblzma5 libstdc++6 libepoxy0 libegl1 libgles2 mesa-vulkan-drivers libgl1-mesa-dri xdg-desktop-portal-gtk fonts-noto-color-emoji`
- **phase3-sdk.list:** `git clang cmake ninja-build pkg-config libgtk-3-dev xz-utils unzip`

- [ ] **Schritt 1: Tests schreiben** (Stub für `apt-get`, `--root $T/root`). In `test_fp5_phase.sh`:
  - `test_phase2_installs_1_then_2`: Das Stub-Log zeigt genau zwei `apt-get install`-Zeilen, zuerst mit `nftables`, dann mit `phosh-core`. Danach gilt `$T/root/etc/fp5-phase` = `2`.
  - `test_with_sdk_requires_3`: `fp5-phase 2 --with-sdk` → Status 2.
  - `test_no_apt_skips_apt`: Mit `--no-apt` enthält das Stub-Log keine `apt-get`-Zeile.
  - `test_comments_stripped`: Kein `#` in den apt-Argumenten.

  In `test_package_lists.sh`:
  - `test_lists_resolvable`: Jedes Paket aus allen Listen steht im Debian-trixie-arm64-Index (main + non-free-firmware) oder im Mobian-trixie-arm64-Index. Die Indizes werden geladen und in `$T` zwischengespeichert. Mit `FP5_OFFLINE=1` wird der Test als SKIP übersprungen.
  - `test_no_mobian_base`: `mobian-base` und `mobian-phosh` stehen in keiner Liste.
- [ ] **Schritt 2:** `bash tests/run.sh` → FAIL.
- [ ] **Schritt 3:** `fp5-phase` umsetzen (Bash 5, `set -euo pipefail`). Pfade der Listen relativ zu `${FP5_SHARE:-$ROOT/usr/share/fp5}`.
- [ ] **Schritt 4:** `bash tests/run.sh` → PASS (inklusive Netz-Test, sofern online).
- [ ] **Übergabe.**

### Task 3: Härtung in Phase 1 und `fp5-ssh-wlan`

**Dateien:**
- Neu: `device/usr/share/fp5/overlay/phase1/etc/ssh/sshd_config.d/10-fp5.conf`
- Neu: `…/overlay/phase1/etc/nftables.conf`, `…/overlay/phase1/etc/nftables.d/.keep`
- Neu: `…/overlay/phase1/etc/apt/apt.conf.d/52fp5-unattended`, `…/overlay/phase1/etc/apt/sources.list.d/debian.sources`, `mobian.sources`
- Neu: `device/usr/local/sbin/fp5-ssh-wlan`
- Ändern: `device/usr/share/fp5/hooks/phase1.sh`
- Test: `tests/test_hardening.sh`

**Schnittstellen:**
- Liefert: `fp5-ssh-wlan on|off|status [--root DIR]`.
  - `on` schreibt `DIR/etc/nftables.d/ssh-wlan.nft` mit `add rule inet filter input iifname "wlan0" tcp dport 22 accept` und ruft dann `nft -f /etc/nftables.conf` auf.
  - `off` löscht die Datei und lädt neu.
  - `status` gibt `an` oder `aus` aus.
- `hooks/phase1.sh DIR`:
  - `systemctl --root=DIR enable nftables ssh NetworkManager systemd-resolved systemd-timesyncd unattended-upgrades mobile-usb-gadget mobile-usb-network-setup`
  - `systemctl --root=DIR set-default multi-user.target`
  - `systemctl --root=DIR mask` für `bluetooth.service` und `ModemManager.service`, falls vorhanden
- Bei der SSH-Bindung weicht der Plan bewusst von der Spec ab: `sshd` lauscht auf allen Interfaces, abgesichert wird nur per nftables. Grund: `usb0` existiert beim Start von sshd nicht zuverlässig, und eine Bindung an 10.66.0.1 würde SSH über USB brechen.

- [ ] **Schritt 1: Tests.**
  - `test_sshd_hardened`: `10-fp5.conf` enthält `PasswordAuthentication no`, `KbdInteractiveAuthentication no`, `PermitRootLogin no` und `AuthenticationMethods publickey`.
  - `test_nft_default_drop`: `nftables.conf` enthält `policy drop` in der input-Chain. Außerdem: `iifname "lo" accept`, `ct state established,related accept`, `iifname "usb0" tcp dport 22 accept`, `iifname "usb0" udp dport { 53, 67 } accept`, `include "/etc/nftables.d/*.nft"`. Es gibt **keine** Regel mit `wlan0`.
  - `test_ssh_wlan_toggle`: `on`, dann `status` → `an`; `off`, dann `status` → `aus`. Der `nft`-Stub wird jeweils mit `-f` aufgerufen.
  - `test_unattended_no_reboot`: `52fp5-unattended` enthält `Unattended-Upgrade::Automatic-Reboot "false";` und Origins-Pattern für `Debian-Security` sowie `origin=Mobian`.
  - `test_sources_signed_by`: `mobian.sources` enthält `Signed-By: /usr/share/keyrings/mobian-archive-keyring.gpg` und `Components: main non-free-firmware`.
- [ ] **Schritt 2:** FAIL. **Schritt 3:** Umsetzen. **Schritt 4:** PASS. Die Syntaxprüfung `nft -c -f` läuft in Task 6 im Builder.
- [ ] **Übergabe.**

### Task 4: Desktop-Wechsel mit `desk`, Phase-2-Overlay und UID-Prüfung

**Dateien:**
- Neu: `device/usr/local/bin/desk`
- Neu: `device/usr/share/fp5/overlay/phase2/etc/polkit-1/rules.d/50-fp5-desk.rules`, `…/overlay/phase2/etc/phosh/phoc.ini`
- Ändern: `device/usr/share/fp5/hooks/phase2.sh`
- Test: `tests/test_desk.sh`

**Schnittstellen:**
- Liefert: `desk start|stop|restart|status|enable-autostart|disable-autostart`.
  - `start`: `systemctl start phosh.service`
  - `stop`: `systemctl stop phosh.service`, dann `systemctl start getty@tty1.service`, dann `sudo chvt 1`
  - `restart`: `stop`, dann `start`
  - `status`: `systemctl is-active phosh.service`, Ausgabe `läuft` oder `gestoppt`
  - `enable-autostart`: `sudo systemctl set-default graphical.target` und `sudo systemctl enable phosh.service`
  - `disable-autostart`: das Gegenteil, `multi-user.target`
- Polkit-Regel: Mitglieder der Gruppe `sudo` dürfen `org.freedesktop.systemd1.manage-units` für die Units `phosh.service` und `getty@tty1.service` mit den Verben `start`, `stop` und `restart` ohne Passwort ausführen. Alles andere bleibt Standard.
- `phoc.ini`: `[output:DSI-1]` mit `scale = 2.5`. Ob der Ausgabename stimmt, prüft die Abnahme in Task 10.
- `hooks/phase2.sh DIR`: Bricht mit `FEHLER: phosh.service erwartet UID 1000 …` und Exit 1 ab, wenn in `DIR/etc/passwd` keine Zeile mit UID 1000 steht. Danach `systemctl --root=DIR disable phosh.service`, weil das Gerät weiter ins Terminal booten soll.

- [ ] **Schritt 1: Tests** (Stubs für `systemctl`, `sudo` (führt das Argument aus) und `chvt`):
  - `test_stop_returns_to_console`: Die Log-Reihenfolge ist `systemctl stop phosh.service`, `systemctl start getty@tty1.service`, `chvt 1`.
  - `test_autostart_toggle`: Prüft die exakten Aufrufe für `enable-autostart` und `disable-autostart`.
  - `test_unknown_subcommand`: Status 2.
  - `test_phase2_hook_requires_uid1000`: Eine passwd ohne UID 1000 führt zu Status 1 und der Meldung. Mit UID 1000 ist der Status 0, und das Log enthält `disable phosh.service`.
  - `test_polkit_rule_scoped`: Die Regeldatei enthält `phosh.service`, `getty@tty1.service` und `isInGroup("sudo")`, aber nicht `return polkit.Result.YES;` außerhalb der Unit-Prüfung (grep auf die Struktur).
- [ ] **Schritt 2:** FAIL. **Schritt 3:** Umsetzen. **Schritt 4:** PASS.
- [ ] **Übergabe.**

### Task 5: Builder-Container und Rootfs

**Dateien:**
- Neu: `builder/Dockerfile`, `builder/keys/fingerprints.txt`, `builder/lib/keyring.sh`, `builder/lib/rootfs.sh`
- Test: `tests/test_keyring.sh`, `tests/integration/test_rootfs.sh`

**Schnittstellen:**
- `builder/Dockerfile`: `FROM debian:trixie` (arm64). Installiert werden `mmdebstrap cryptsetup-bin e2fsprogs mkbootimg android-sdk-libsparse-utils gnupg curl ca-certificates openssl jq shellcheck nftables initramfs-tools-core`. Image-Tag: `fp5-builder:latest`.
- `verify_keyring <gpg-datei> <fingerprints-datei>`: Exit 0 nur, wenn alle Primärschlüssel-Fingerprints der Datei in der Pinliste stehen und die Archiv-Fingerprint vorhanden ist.
- `build_rootfs <rootdir> <phase> <kernel>`:
  - Lädt `https://repo.mobian.org/mobian.gpg` und prüft ihn mit `verify_keyring`.
  - Ruft `mmdebstrap --variant=minbase --architectures=arm64 --include=<phase1.list> trixie <rootdir> <sources>` auf, plus `--customize-hook`s:
    1. `device/` nach `$1/` kopieren
    2. bei Kernel ≠ 6.12 Staging-Source und Pin, dann `apt-get install linux-image-<k>-sc7280`
    3. im chroot `fp5-phase <phase> --no-apt` für Phase 1 (Overlay und Hook), danach für Phase ≥ 2 `fp5-phase <phase>` mit apt
    4. Locale, Zeitzone, Keymap und Hostname aus ENV
    5. `rm -f /etc/ssh/ssh_host_*` (Host-Keys entstehen beim ersten Boot über `ssh-keygen -A` in einem Oneshot-Dienst `fp5-firstboot.service`, Teil dieser Aufgabe)
    6. `apt-get clean`, `/etc/machine-id` = `uninitialized`
- `./fp5 test [--integration <rootfs|image|flutter_smoke>]` (Ergänzung zu `fp5`, Task 1): Ohne Option läuft `bash tests/run.sh`. Mit Option läuft `docker run --rm --privileged --platform linux/arm64 -v <repo>:/fp5:ro fp5-builder:latest bash /fp5/tests/integration/test_<name>.sh`. `flutter_smoke` nutzt das Image `fp5-flutter`.
- `setup_user <rootdir> <user> <pubkey-file>`: liest den Passwort-Klartext von fd 3 und hasht ihn mit `openssl passwd -6`. Legt den Benutzer mit UID 1000 an, Gruppen wie in den Global Constraints. `~/.ssh/authorized_keys` mit Rechten 600. Dazu `passwd -l root`.
- `setup_wifi <rootdir> <ssid>`: liest die PSK von fd 3. Schreibt `/etc/NetworkManager/system-connections/<ssid>.nmconnection` mit Rechten 600 und `wifi-sec.key-mgmt=wpa-psk`.

- [ ] **Schritt 1: Tests.**
  - `test_keyring.sh` (lokal, gpg vorhanden): Ein selbst erzeugter Testschlüssel (`gpg --batch --quick-gen-key` in `$T`) wird abgelehnt. Eine Datei mit den gepinnten Fingerprints wird akzeptiert. Fixture: `builder/keys/mobian.gpg.fixture`, einmalig von repo.mobian.org geladen.
  - `tests/integration/test_rootfs.sh` (im Builder): Phase-1-Rootfs bauen und prüfen:
    - `/etc/fp5-phase` = `1`
    - `getent passwd <user>` hat UID 1000
    - der Shadow-Eintrag von root beginnt mit `!`
    - es gibt kein `/etc/ssh/ssh_host_*`
    - `dpkg -l mobian-base` ist nicht installiert
    - `linux-image-6.12-sc7280` ist installiert
    - `/usr/lib/linux-image-*/qcom/qcm6490-fairphone-fp5.dtb` existiert
    - `nft -c -f /etc/nftables.conf` liefert 0 (im chroot)
    - kein Klartext-Testpasswort in irgendeiner Datei (`grep -r`)
- [ ] **Schritt 2:** `bash tests/run.sh` → `test_keyring` FAIL.
- [ ] **Schritt 3:** Umsetzen.
- [ ] **Schritt 4:** `bash tests/run.sh` → PASS. Auf dem Mac: `./fp5 test --integration rootfs` → PASS. Diesen Befehl bittest du den Nutzer auszuführen, falls hier kein Docker verfügbar ist. Das Ergebnis wird übernommen.
- [ ] **Übergabe.**

### Task 6: Verschlüsseltes Image und boot.img

**Dateien:**
- Neu: `builder/lib/image.sh`, `builder/lib/bootimg.sh`
- Test: `tests/test_bootimg.sh`, `tests/integration/test_image.sh`

**Schnittstellen:**
- `bootimg_args <dtb-pfad>`: gibt die mkbootimg-Argumente aus den Global Constraints aus, ohne `--kernel`, `--ramdisk` und `--cmdline`.
- `bootimg_cmdline`: gibt die exakte cmdline aus den Global Constraints aus.
- `make_bootimg <rootdir> <out.img>`: nimmt den neuesten Kernel per `linux-version list | linux-version sort | tail -1` im chroot. Kernel ist `vmlinuz` + DTB, Ramdisk ist `initrd.img-<v>`.
- `make_encrypted_image <rootdir> <out-raw.img> <size>`: Passphrase über fd 3.
  - Ablauf: `truncate`, `losetup`, `cryptsetup luksFormat --batch-mode --key-file=-`, `open … root_build`, `mkfs.ext4 -b 4096 -L rootfs`, `mount`, `cp -a` des Rootfs, `write_crypttab_fstab`, `regen_initramfs` (bind-mount von `/dev`, `/proc`, `/sys`, dann `update-initramfs -u -k all` im chroot), `make_bootimg`, unmount, close, losetup -d.
  - Aufräumen per `trap`, auch im Fehlerfall.
- `write_crypttab_fstab <mnt> <luks-uuid>`: crypttab exakt wie in den Global Constraints. fstab: `/dev/mapper/root / ext4 defaults,noatime,x-systemd.growfs 0 1`.
- Ausgabe: `<raw>` wird per `img2simg` zu `<prefix>.rootfs.img`, dazu `<prefix>.boot.img` und `<prefix>.manifest` (`dpkg-query -W` + Flutter-Version falls vorhanden + Kernel-Version). `<prefix>` = `fp5-phase<N>-<YYYYmmdd-HHMM>`.

- [ ] **Schritt 1: Tests.**
  - `test_bootimg.sh`: `bootimg_args /x.dtb` = `--header_version 2 --kernel_offset 0x8000 --ramdisk_offset 0x1000000 --second_offset 0x0 --tags_offset 0x100 --pagesize 4096 --dtb_offset 0x1f00000 --dtb /x.dtb`. `bootimg_cmdline` entspricht exakt dem Wert aus den Global Constraints und enthält weder `splash` noch `1234`.
  - `tests/integration/test_image.sh` (im Builder, Testpassphrase `test-passphrase-123`), Phase-1-Image bauen und prüfen:
    - Ein `cryptsetup open` mit der Passphrase gelingt, ein falscher Wert scheitert.
    - `cryptsetup luksDump` zeigt `luks2`, `argon2id` und `aes-xts-plain64`.
    - Die crypttab-UUID ist gleich der UUID aus `luksUUID`.
    - `lsinitramfs` des initrd enthält `unl0kr`, `cryptsetup` und `conf/conf.d/cryptroot`.
    - `unpack_bootimg --boot_img *.boot.img` zeigt Header-Version 2, Seitengröße 4096 und die exakte cmdline.
    - `simg2img` des rootfs.img ergibt wieder einen LUKS-Header (`cryptsetup isLuks`).
- [ ] **Schritt 2:** FAIL. **Schritt 3:** Umsetzen. **Schritt 4:** `bash tests/run.sh` PASS. `./fp5 test --integration image` PASS (vom Nutzer auf dem Mac ausgeführt, falls nötig).
- [ ] **Übergabe.**

### Task 7: `./fp5 build`, Geheimnisse und Orchestrierung

**Dateien:**
- Neu: `builder/build-image.sh`, `lib/build.sh`
- Ändern: `fp5`
- Test: `tests/test_build.sh`

**Schnittstellen:**
- `./fp5 build --phase <1|2|3> [--wifi-ssid <ssid>] [--rebuild-builder]`:
  1. `load_config`, Phase prüfen.
  2. `docker info` muss klappen, sonst `FEHLER: Docker Desktop läuft nicht – bitte starten.`
  3. Freier Platz unter `FP5_OUT` muss ≥ 20 GB sein (`df -k`), sonst Meldung mit dem gemessenen Wert.
  4. `read_secrets`: LUKS-Passphrase und Benutzerpasswort, jeweils zweimal, mit `read -rs`. Optional die WLAN-PSK. Leere Werte, solche unter 8 Zeichen oder abweichende Wiederholungen → Abbruch vor Docker.
  5. Das Builder-Image wird gebaut, wenn es fehlt oder `--rebuild-builder` gesetzt ist.
  6. `docker run --rm -i --privileged --platform linux/arm64 -v <repo>:/fp5:ro -v <out>:/out -e FP5_PHASE -e FP5_KERNEL -e FP5_USER -e FP5_HOSTNAME -e FP5_LOCALE -e FP5_TIMEZONE -e FP5_KEYMAP -e FP5_IMAGE_SIZE -e FP5_WIFI_SSID fp5-builder:latest /fp5/builder/build-image.sh`
     - Der öffentliche SSH-Schlüssel wird nach `<out>/.pubkey` kopiert und danach gelöscht.
     - Geheimnisse gehen als drei Zeilen über stdin: Passphrase, Passwort, PSK (leer, wenn keine).
  7. Am Ende: Pfade der zwei Images und Hinweis `./fp5 flash <prefix>`.
- `builder/build-image.sh` gibt am Ende `du -sh` des Rootfs als `Installierte Größe: <wert>` aus (Spec: Größe nach jedem Build).
- `builder/build-image.sh`: liest die drei Zeilen von stdin in Variablen und gibt sie über fd 3 an `setup_user`, `setup_wifi` und `make_encrypted_image` weiter. Danach `unset`. `set +x` ist erzwungen.

- [ ] **Schritt 1: Tests** (Stubs `docker`, `df`; Geheimnisse per stdin an `./fp5 build`):
  - `test_secrets_not_in_argv_or_env`: Das Stub-Log (argv) enthält weder die Passphrase noch das Passwort. Die Docker-stdin-Datei enthält beide in den Zeilen 1 und 2.
  - `test_passphrase_mismatch_aborts_before_docker`: Status 1, kein `docker run` im Log.
  - `test_short_passphrase_rejected`: 7 Zeichen → Status 1, Meldung enthält `mindestens 8`.
  - `test_docker_not_running`: `docker info` endet mit Exit 1 → Meldung `Docker Desktop läuft nicht`.
  - `test_low_disk`: Der `df`-Stub meldet 5 GB → Status 1, Meldung enthält `20 GB`.
  - `test_run_flags`: Das Log enthält `--privileged`, `--platform linux/arm64` und `-e FP5_PHASE`.
- [ ] **Schritt 2:** FAIL. **Schritt 3:** Umsetzen. **Schritt 4:** PASS.
- [ ] **Schritt 5:** End-to-End auf dem Mac (Nutzer): `./fp5 build --phase 1` erzeugt `out/fp5-phase1-*.{boot,rootfs}.img` und `.manifest`. Die installierte Größe steht in der Ausgabe.
- [ ] **Übergabe.**

### Task 8: Flashen, doctor, ssh, restore-android

**Dateien:**
- Neu: `lib/flash.sh`
- Ändern: `fp5`
- Test: `tests/test_flash.sh`

**Schnittstellen:**
- `./fp5 doctor`:
  - prüft `fastboot` (Hinweis `brew install android-platform-tools`), `docker`, freien Platz, `fp5.conf` und die Datei mit dem öffentlichen SSH-Schlüssel
  - wenn ein Gerät in fastboot hängt: `product` und `unlocked`
  - Ausgabe als `OK`/`FEHLT`-Zeilen, Exit 1 bei mindestens einem `FEHLT`
- `./fp5 flash <prefix>`:
  - Erwartet `<prefix>.boot.img` **und** `<prefix>.rootfs.img`. Fehlt eines, wird abgebrochen.
  - Prüft `fastboot getvar product` → `FP5` und `fastboot getvar unlocked` → `yes`. Die Ausgabe kommt auf stderr und wird geparst.
  - Fragt `confirm_word "… ALLE DATEN AUF DEM TELEFON WERDEN GELÖSCHT. Zum Fortfahren FP5 eingeben:" FP5` ab.
  - Danach exakt: `fastboot flash boot <boot>`, `fastboot flash userdata <rootfs>`, `fastboot erase dtbo`, `fastboot reboot`.
- `./fp5 flash --boot-only <boot.img>`: dieselben Geräteprüfungen und die Bestätigung `BOOT`, danach nur `fastboot flash boot <img>` und `fastboot reboot`.
- `./fp5 ssh [args…]`: `exec ssh -o StrictHostKeyChecking=accept-new "$FP5_USER@${FP5_HOST:-10.66.0.1}" "$@"`
- `./fp5 restore-android`: gibt die deutsche Anleitung aus. Inhalt: Link zum Fairphone-Werksimage und zur Anleitung (support.fairphone.com), der Hinweis, den Bootloader erst nach erfolgreicher Android-Installation wieder zu sperren, und die passenden Befehle. Es wird nichts automatisch geflasht.

- [ ] **Schritt 1: Tests** (`fastboot`-Stub mit konfigurierbaren getvar-Antworten):
  - `test_flash_wrong_product_aborts`: `product: FP4` → Status 1, keine `flash`-Zeile im Log.
  - `test_flash_locked_aborts`: `unlocked: no` → Status 1, Meldung verweist auf `fastboot flashing unlock`.
  - `test_flash_requires_pair`: nur `.boot.img` vorhanden → Status 1, kein fastboot-Aufruf außer `getvar`.
  - `test_flash_wrong_confirmation`: Eingabe `fp5` → Status 1, keine `flash`-Zeile.
  - `test_flash_sequence`: Bei Eingabe `FP5` sind die vier Befehle exakt in dieser Reihenfolge im Log.
  - `test_boot_only_never_touches_userdata`: Das Log enthält `flash boot` und kein `userdata`.
  - `test_doctor_reports_missing_fastboot`: Ohne fastboot im PATH erscheint `FEHLT` mit `brew install android-platform-tools`, Exit 1.
- [ ] **Schritt 2:** FAIL. **Schritt 3:** Umsetzen. **Schritt 4:** PASS.
- [ ] **Übergabe.**

### Task 8b: Encrypt the SD card with `fp5-sdcard` (simple English)

**Files:**
- Create: `device/usr/local/sbin/fp5-sdcard`
- Test: `tests/test_sdcard.sh`

**Interfaces:**
- `fp5-sdcard status [--root DIR]`: prints the card device (or `no SD card`), whether it is LUKS-encrypted, whether it is set up for auto-unlock (a crypttab line `sdcard` exists), and whether it is mounted at `/media/sdcard`.
- `fp5-sdcard encrypt [--device /dev/mmcblkN] [--root DIR]`, run as root:
  1. Find the card. The default is the first `/sys/block/mmcblk*` whose `device/type` is `SD`. With no card, or more than one, exit 1 with a clear message, or ask for `--device`. **Never** pick the internal UFS storage (`sd*`). Refuse any device that is not `mmcblk*`.
  2. Show the device, its size and the warning `ALL DATA ON THE SD CARD WILL BE ERASED.` Then `confirm_word`-style input: the user must type `ERASE`. Anything else exits 1 and nothing is written.
  3. Ask twice for a **backup passphrase** (at least 8 characters). Reason: if the phone is reflashed, the key file in the root file system is lost, and the backup passphrase is the only way back to the card's data.
  4. `wipefs -a <dev>`, then `cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --hash sha512 --pbkdf argon2id <dev> -` with the backup passphrase on stdin.
  5. Create the key file `/etc/cryptsetup-keys.d/sdcard.key` (64 random bytes from `/dev/urandom`, mode 0400, owner root, directory 0700) and `cryptsetup luksAddKey` it. The backup passphrase goes in through stdin or a key-file descriptor, never argv.
  6. `cryptsetup open --key-file <key> <dev> sdcard`, then `mkfs.ext4 -L sdcard /dev/mapper/sdcard`.
  7. Append `sdcard UUID=<luks-uuid> /etc/cryptsetup-keys.d/sdcard.key luks,nofail` to `/etc/crypttab`. Append `/dev/mapper/sdcard /media/sdcard ext4 defaults,noatime,nofail,x-systemd.device-timeout=10s 0 2` to `/etc/fstab`. Before writing, remove any old `sdcard` lines, so a second run on a new card does not create duplicates.
  8. `mkdir -p /media/sdcard`, `mount /media/sdcard`, `chown 1000:1000 /media/sdcard`.
  9. Print a summary and a note: keep the backup passphrase safe. The card can only be read on Linux.
- With `--root DIR`, all file paths are under DIR (for tests). Commands are called by name, so the tests can stub them.

- [ ] **Step 1: Tests** (stubs `cryptsetup`, `wipefs`, `mkfs.ext4`, `mount`, `chown`, `blkid`; a fake `/sys/block` under `--root`):
  - `test_wrong_confirmation_writes_nothing`: input `erase` → exit 1. No `wipefs` or `cryptsetup` line in the log.
  - `test_refuses_non_mmc_device`: `--device /dev/sda` → exit 1.
  - `test_no_card`: no SD entry → exit 1, message `no SD card`.
  - `test_encrypt_sequence`: the order is wipefs, luksFormat, luksAddKey, open, mkfs.ext4, mount. The passphrase never appears in the stub argv log.
  - `test_crypttab_fstab_lines`: the exact lines are written, and a second run does not duplicate them.
  - `test_keyfile_mode`: the key file has mode 400 and is 64 bytes.
  - `test_short_backup_passphrase`: 7 characters → exit 1 before wipefs.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** `bash tests/run.sh` PASS.
- [ ] **Handoff.**

### Task 9: Flutter-Builder, `flutter-deploy` und Phase 3

**Dateien:**
- Neu: `builder/flutter.Dockerfile`, `lib/flutter.sh`
- Ändern: `device/usr/share/fp5/hooks/phase3.sh`, `fp5`
- Test: `tests/test_flutter.sh`, `tests/integration/test_flutter_smoke.sh`

**Schnittstellen:**
- `builder/flutter.Dockerfile`: `FROM fp5-builder:latest`, dazu `git clang cmake ninja-build pkg-config libgtk-3-dev xz-utils unzip`. Das Flutter SDK wird per `git clone --depth 1 -b ${FLUTTER_CHANNEL} https://github.com/flutter/flutter.git /opt/flutter` geholt, danach `flutter precache --linux` und `flutter config --no-analytics`. Image-Tag: `fp5-flutter:latest`. Ein Volume `fp5-pub-cache` dient als Pub-Cache.
- `./fp5 flutter-deploy <projektverzeichnis> [--no-run]`:
  1. App-Name = Wert von `name:` in `pubspec.yaml`. Fehlt er, wird abgebrochen.
  2. `docker run --rm -v <proj>:/app -v fp5-pub-cache:/root/.pub-cache fp5-flutter flutter build linux --release`
  3. Das Bundle liegt unter `build/linux/arm64/release/bundle/`. Gibt es den Pfad nicht, wird `build/linux/*/release/bundle` gesucht und eine Fehlermeldung mit dem gefundenen Pfad ausgegeben.
  4. Gibt es `fp5-deps.txt`, wird per ssh `sudo apt-get install -y --no-install-recommends <pakete>` ausgeführt (Kommentare entfernt).
  5. `rsync -a --delete <bundle>/ <user>@<host>:apps/<name>/`
  6. `~/.local/share/applications/<name>.desktop` wird per ssh geschrieben, mit `Exec=/home/<user>/apps/<name>/<name>`, `Type=Application`, `Name=<name>` und `Categories=Development;`.
  7. Ohne `--no-run` gibt es keinen Autostart, nur einen Hinweis, dass die App in Phosh erscheint.
- `hooks/phase3.sh DIR` mit `--with-sdk` (ENV `FP5_WITH_SDK=1` von `fp5-phase` gesetzt): Für den Benutzer mit UID 1000 klont es Flutter nach `~/flutter` und legt in `~/.profile` eine PATH-Zeile an.

- [ ] **Schritt 1: Tests** (Stubs `docker`, `ssh`, `rsync`; Projekt-Fixture mit `pubspec.yaml` `name: hello_fp5` und gefälschtem Bundle-Verzeichnis):
  - `test_name_from_pubspec`: Das rsync-Ziel endet auf `apps/hello_fp5/`.
  - `test_missing_pubspec_name`: Status 1.
  - `test_deps_installed_when_file_present`: Das ssh-Log enthält `apt-get install -y --no-install-recommends libsecret-1-0`, aber nicht die Kommentarzeile.
  - `test_desktop_file_content`: Die ssh-stdin enthält `Exec=/home/<user>/apps/hello_fp5/hello_fp5`.
  - `test_wrong_arch_bundle_message`: Existiert nur `build/linux/x64/…`, ist der Status 1 und die Meldung enthält `x64`.
  - `tests/integration/test_flutter_smoke.sh` (Mac/Docker): `flutter create hello_fp5` in `$T`, dann `flutter build linux --release` im Container. `file` auf das Binary meldet `ARM aarch64`. `ldd` im fp5-Phase-3-Rootfs (chroot) liefert kein `not found`.
- [ ] **Schritt 2:** FAIL. **Schritt 3:** Umsetzen. **Schritt 4:** PASS (Unit). Integration vom Nutzer auf dem Mac.
- [ ] **Übergabe.**

### Task 9b: Remote control with wayvnc (simple English)

**Files:**
- Modify: `device/usr/share/fp5/packages/phase2.list` (add `wayvnc`, with a reason comment)
- Modify: `device/usr/local/bin/desk` (subcommand `vnc on|off|status`)
- Create: `lib/vnc.sh`. Modify: `fp5` (subcommand `vnc`), `config/fp5.conf.example` (new key `FP5_VNC_LOCAL_PORT=5901`)
- Test: `tests/test_vnc.sh`; extend `tests/test_desk.sh`

**Interfaces:**
- `desk vnc on`: starts `wayvnc 127.0.0.1 5900` inside the running Phosh session of UID 1000 and keeps it running after the SSH session ends. Use `systemd-run --user --unit=fp5-wayvnc --setenv=WAYLAND_DISPLAY=<socket> --setenv=XDG_RUNTIME_DIR=/run/user/1000 wayvnc 127.0.0.1 5900`. The socket is the first `wayland-*` socket in `/run/user/1000`.
  - Phosh must be running. If not, print `ERROR: The desktop is not running. Start it with: desk start` and exit 1.
  - When it is already on, print a note and exit 0.
- `desk vnc off`: `systemctl --user stop fp5-wayvnc`.
- `desk vnc status`: prints `on` or `off`.
- wayvnc listens **only on 127.0.0.1**. There is no firewall change: access only goes through the SSH tunnel. The tests assert that `0.0.0.0` and a bare `wayvnc` without an address never appear.
- `./fp5 vnc [--no-open]`:
  1. `load_config`.
  2. Start `ssh -N -L ${FP5_VNC_LOCAL_PORT}:127.0.0.1:5900 $FP5_USER@$FP5_HOST` in the background and remember its PID.
  3. Run `ssh … desk vnc on`.
  4. Unless `--no-open`: `open vnc://localhost:${FP5_VNC_LOCAL_PORT}` on macOS (`uname` = Darwin). Otherwise print the address.
  5. Wait until Ctrl-C. A trap kills the tunnel and runs `ssh … desk vnc off`.
- The default local port is 5901, not 5900, because macOS Screen Sharing may already use 5900.
- Help text notes: wayvnc runs without a VNC password. This is safe because it is reachable only through the SSH tunnel. If the macOS Screen Sharing app refuses a server without a password, use a viewer such as RealVNC Viewer or TigerVNC.

- [ ] **Step 1: Tests** (stubs `ssh`, `open`, `uname`, `systemd-run`, `systemctl`):
  - `test_vnc_tunnel_args`: the ssh log contains `-N -L 5901:127.0.0.1:5900`.
  - `test_vnc_custom_port`: `FP5_VNC_LOCAL_PORT=6000` gives `-L 6000:127.0.0.1:5900`.
  - `test_vnc_no_open`: with `--no-open`, the `open` stub is not called.
  - `test_desk_vnc_localhost_only`: the systemd-run log contains `wayvnc 127.0.0.1 5900` and never `0.0.0.0`.
  - `test_desk_vnc_requires_desktop`: when `systemctl is-active phosh.service` fails, the exit is 1 with the error text.
  - `test_wayvnc_in_phase2_list`: `wayvnc` is in phase2.list.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** `bash tests/run.sh` PASS.
- [ ] **Handoff.**

### Task 10: Anleitung und Abnahme am Gerät

**Dateien:**
- Neu: `docs/anleitung.md`
- (CLAUDE.md: moved to Task 12)

**Inhalt von `docs/anleitung.md`** (Deutsch, in dieser Reihenfolge):
1. Voraussetzungen: Docker Desktop und `brew install android-platform-tools`
2. Android-Backup, Unlock-Code bei Fairphone beantragen (IMEI 1 und Seriennummer), OEM-Entsperrung in den Entwickleroptionen, `fastboot flashing unlock` (ohne `unlock_critical`)
3. `cp config/fp5.conf.example fp5.conf`, `./fp5 doctor`
4. Phase 1: `./fp5 build --phase 1`, fastboot-Modus (Power + Leiser), `./fp5 flash out/<prefix>`
   - Beim ersten Start gibt es zwei Reboots (droid-juicer), dann die Entsperrung per unl0kr.
   - `./fp5 ssh`, WLAN mit `nmtui`.
5. Phase 2 und 3: entweder `sudo fp5-phase 2|3` auf dem Gerät oder ein Neubau
6. `desk`-Befehle. Eingabe auf der Konsole am Gerät: `buffyboard` ist nicht in Debian/Mobian trixie (geprüft am 2026-12-06). Der dokumentierte Ausweichweg ist SSH über USB oder eine USB-C- bzw. Bluetooth-Tastatur. Im Desktop gibt es die Phosh-Bildschirmtastatur.
7. `flutter-deploy` und `fp5-deps.txt`
8. Updates, `--boot-only` als Rettung, `fp5-ssh-wlan`
9. Restrisiko „Bootloader entsperrt“ (Wortlaut aus dem Spec-Bedrohungsmodell)
10. Zurück zu Android

**Abnahme-Checkliste am Gerät** (in der Anleitung, abzuhaken durch den Nutzer):
- [ ] P1: unl0kr erscheint und entsperrt mit der Passphrase. Eine falsche Passphrase wird abgelehnt.
- [ ] P1: `./fp5 ssh` über USB funktioniert. Ein Passwort-Login per SSH wird abgelehnt.
- [ ] P1: `nmtui` verbindet mit dem WLAN, `sudo apt update && sudo apt install htop` klappt.
- [ ] P1: Aus einem anderen Rechner im WLAN ist `nc -zv <ip> 22` geschlossen. Nach `sudo fp5-ssh-wlan on` ist der Port offen.
- [ ] P1: `df -h /` zeigt nach dem ersten Boot die volle Userdata-Größe (growfs).
- [ ] P2: `desk start` zeigt Phosh. Touch und Bildschirmtastatur funktionieren, die Skalierung ist lesbar (`wlr-randr` bzw. phoc-Log liefert den Ausgabenamen; falls er nicht `DSI-1` heißt, `phoc.ini` anpassen). `desk stop` führt zurück zur Konsole.
- [ ] P1 (optional): `sudo fp5-sdcard encrypt` encrypts an inserted SD card. After a reboot it is mounted at `/media/sdcard` with no extra prompt. The phone also boots without a card.
- [ ] P2: `./fp5 vnc` shows the Phosh screen on the Mac. Mouse clicks and keyboard input work. From another device in the WLAN, port 5900 is closed.
- [ ] P3: `./fp5 flutter-deploy <app>` installiert die App. Sie startet aus Phosh, rendert per GPU (kein `llvmpipe` in `flutter`-Logs) und reagiert auf Touch.
- [ ] Update: `sudo apt full-upgrade` mit Kernel-Update schreibt `boot` neu (Log `I: writing boot image`), und das Gerät bootet danach.

- [ ] **Schritt 1:** Write the guide (docs/guide.md, simple English).
- [ ] **Schritt 2:** `bash tests/run.sh` → PASS. Jeder in der Anleitung genannte `./fp5`-Befehl muss in `./fp5 help` vorkommen (Test `test_docs_commands_exist` in `tests/test_cli.sh`).
- [ ] **Übergabe:** Gesamt-Dateiliste und Hinweis auf die Abnahme-Checkliste.

### Task 11: Wiki reference (simple English)

**Files:**
- Modify: `wiki/Home.md` (separate git repo, the GitHub wiki; the user commits it)
- Create: `wiki/_Sidebar.md` and one page per topic, e.g. `wiki/Quick-Start.md`, `wiki/Commands.md`, `wiki/Configuration.md`, `wiki/Phases.md`, `wiki/Security.md`, `wiki/Flashing-and-Recovery.md`, `wiki/Flutter-Apps.md`, `wiki/Troubleshooting.md`, `wiki/FAQ.md`

**Goal:** A short reference in simple English where every fact can be found fast. It is not a second guide: it points to `docs/guide.md` for long step-by-step text.

- `Home.md`: one paragraph on what the project is, then a table of contents with one line per page.
- `_Sidebar.md`: the same links, so every page shows them.
- `Commands.md`: one table per tool (`./fp5`, `fp5-phase`, `desk`, `fp5-ssh-wlan`). Columns: command, what it does, example.
- `Configuration.md`: one table for all `fp5.conf` keys. Columns: key, default, meaning.
- `Flashing-and-Recovery.md`: fastboot keys, flash commands, boot-only rescue, A/B slots, the warning never to relock the bootloader while Linux is installed, the way back to Android.
- `Security.md`: what is encrypted and what is not, the firewall default, SSH over USB and over WLAN, the accepted risk of the unlocked bootloader.
- Every fact must match the code. The command and key names come from `./fp5 help` and `config/fp5.conf.example`.
- Wiki pages are documentation, not code files: no license header (the repo LICENSE covers them). Add one footer line on Home.md: "Licensed under AGPL-3.0-or-later."

- [ ] **Step 1:** Write the pages.
- [ ] **Step 2:** Check that every link in Home.md and _Sidebar.md points to an existing page, and that every `./fp5` subcommand and every config key appears in the wiki (a small check script in the scratchpad, not in the repo).
- [ ] **Handoff:** list the wiki files for the user to commit in the wiki repo.

### Task 12: CLAUDE.md for future sessions (English)

**Files:** Modify: `CLAUDE.md` (currently empty). Written by the controller, who holds the cross-session context, then checked by a reviewer against the repo.

**Content:**
- **Strict rules (MUST/NEVER):** no git write commands; simple English for code and docs, German in chat with the user; AGPL header in every own code file; Bash 3.2 on the Mac side; secrets only via stdin/fd 3; flash only `boot`, `userdata`, `dtbo`; never relock the bootloader; tests before claims; the 3-row progress table with time estimates.
- **Project facts:** goal and phases; architecture (Mac CLI, builder container, device/ tree, fp5-phase as the single phase path); key files and their jobs; exact boot.img and crypttab values; Mobian packages and keys; known pitfalls already solved (unl0kr ordering, mmdebstrap sources names, /etc/phosh/phoc.ini override, NM shared table).
- **Workflow:** how to run tests (`bash tests/run.sh`); integration tests run on the user's Mac (`./fp5 test --integration …`) with logs in `out/`; this container has no docker, no root, no shellcheck.
- **Where things live:** spec, plan, wiki (separate repo), docs/guide.md.
- **An "Extending this file" section:** how to add rules and facts (dated, short, keep strict rules separate from WIP notes), and an "Open items / WIP" list.
