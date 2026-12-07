# Audio über den Lautsprecher – Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ton aus dem FP5-Lautsprecher für alle Apps (Firefox, Flutter) ohne Handarbeit, auch nach Neustarts.

**Architecture:** Kernel 7.3 wird Standard (nur er hat die AW88261-Verstärker im DTB). Phase 1 lenkt Mobians
droid-juicer-Liste für das FP5 um und installiert eine eigene Liste mit der Verstärker-Firmware. Phase 2 installiert
PipeWire/WirePlumber/alsa-utils, eine WirePlumber-Regel („pro-audio“) und ein udev-gestartetes Skript, das den
DSP-Routing-Schalter setzt.

**Tech Stack:** Bash/POSIX sh (bash 3.2 auf dem Mac), udev, WirePlumber 0.5 (SPA-JSON), droid-juicer (TOML),
dpkg-divert, Tests mit `tests/lib.sh` (Stubs via PATH).

**Spec:** `docs/superpowers/specs/2026-12-07-audio-speaker-design.md`

## Global Constraints

- Code, Kommentare, Meldungen, Doku, Wiki: einfaches Englisch. Dieser Plan und die Spec bleiben deutsch.
- Jede eigene Code-/Konfig-Datei beginnt mit dem vollen Text von `LICENSE-HEADER.txt` als Kommentar (nach einer
  Shebang-Zeile). Markdown ohne Header.
- **Keine schreibenden git-Befehle.** Statt „Commit“: geänderte Dateien in den Ledger schreiben.
- TDD: Test zuerst, rot sehen, dann Code; `bash tests/run.sh` zeigt am Ende `Result: N passed, 0 failed, ...`.
- Alles, was die Unit-Tests ausführen, muss mit bash 3.2 laufen (Geräteskripte als POSIX `sh` wie `fp5-dtb-usb`).
- Pakete nur in `device/usr/share/fp5/packages/*.list`, jede Zeile mit Grund-Kommentar, `--no-install-recommends`.
- Werte aus der Spec, exakt:
  - Kernel-Standard: `7.3`; erlaubt bleiben `6.12`, `6.18`, `7.3`.
  - Firmware-Eintrag: `{ name = "aw882xx_acf.bin", rename = "aw88261_acf.bin" }` im Block
    `partition = "vendor", origin = "firmware", destination = "qcom/qcm6490/fairphone5"`.
  - droid-juicer-Liste: `/usr/share/droid-juicer/configs/fairphone,fp5.toml`; Umlenkziel
    `/usr/share/droid-juicer/configs/fairphone,fp5.toml.mobian`; unsere Vorlage
    `device/usr/share/fp5/droid-juicer/fairphone,fp5.toml`.
  - Kartenname: `Fairphone 5`. Schalter: `QUIN_MI2S_RX Audio Mixer MultiMedia1` = `on`.
  - WirePlumber-Regel: `monitor.alsa.rules`, match `api.alsa.card.name = "Fairphone 5"`,
    `update-props = { device.profile = "pro-audio" }`, Datei `etc/wireplumber/wireplumber.conf.d/51-fp5-audio.conf`.
  - Pakete Phase 2: `pipewire`, `pipewire-pulse`, `pipewire-alsa`, `wireplumber`, `alsa-utils`. Kein `rtkit`.
- Mobians droid-juicer-Liste ist MIT-lizenziert (Copyright 2022-2025 Arnaud Ferraris): unsere abgeleitete Liste
  trägt AGPL-Header **und** den MIT-Hinweis mit Copyright-Zeile als Kommentar.

## Review Focus

1. Keine oder fremde Soundkarte (USB-Audio, Karte noch nicht da) → `fp5-audio-route` ändert nichts, Exit 0.
2. Schalter fehlt (z. B. Kernel 6.18 ohne Verstärker) oder `amixer` scheitert → nur Warnung, Exit 0, udev/Phase laufen weiter.
3. Phase 1 zweimal anwenden (Umlenkung schon da) → kein Fehler, unsere Liste liegt weiter an Ort und Stelle,
   Mobians Original bleibt unter `.mobian`.
4. droid-juicer nicht installiert (kein `configs`-Ordner) → Hook überspringt mit INFO, Phase schlägt nicht fehl.
5. Phase 2 im Build-Container (kein `/`-Ziel) → Hook ruft `fp5-audio-route` nicht auf (würde Host-Karten anfassen).

---

### Task 1: Kernel 7.3 als Standard

**Files:**
- Modify: `lib/common.sh:151` (`FP5_KERNEL` Standard), `config/fp5.conf.example` (Zeile `FP5_KERNEL=` + Kommentar)
- Modify: `tests/test_cli.sh:43-52` (Test umbenennen), `tests/integration/test_rootfs.sh:31`,
  `tests/integration/test_image.sh:32`, `tests/integration/test_build.sh:41`, `tests/integration/test_flutter_smoke.sh:32`
  (Standard `${FP5_KERNEL:-7.3}`)
- Modify: `docs/guide.md:94`, `wiki/Configuration.md:12`

**Interfaces:**
- Produces: `load_config` setzt ohne Konfig-Wert `FP5_KERNEL=7.3`.

- [ ] **Step 1: Test anpassen** – `test_default_kernel_is_6_18` wird `test_default_kernel_is_7_3`; Kommentar:
  7.3 ist der einzige Mobian-Kernel mit Lautsprecher-Treibern (Spec 2026-12-07). Asserts:
  `assert_contains "$OUT" "kernel=7.3"` und `grep -q '^FP5_KERNEL=7.3$' config/fp5.conf.example`.
- [ ] **Step 2: rot sehen** – `bash tests/run.sh 2>&1 | grep -A2 FAIL` → `test_cli::test_default_kernel_is_7_3` FAIL.
- [ ] **Step 3: umsetzen** – Standard in `lib/common.sh` und `fp5.conf.example` auf `7.3`; Kommentar im Beispiel:
  7.3 = Lautsprecher, 6.18 = flüssig ohne Lautsprecher, 6.12 = sehr langsames Display. Integrations-Standards auf
  `7.3`. Doku/Wiki-Zeile: „7.3 (default, from Mobian staging, speaker sound), 6.18 (no speaker) or 6.12 (no speaker,
  very slow screen)“.
- [ ] **Step 4: grün** – `bash tests/run.sh | tail -1` → `0 failed`.
- [ ] **Step 5: Ledger** – geänderte Dateien eintragen.

### Task 2: Verstärker-Firmware über droid-juicer (Phase 1)

**Files:**
- Create: `device/usr/share/fp5/droid-juicer/fairphone,fp5.toml`
- Create: `tests/fixtures/droid-juicer-fairphone-fp5.toml.fixture` (Mobians Datei aus `droid-juicer` 0.x, unverändert;
  Quelle: Paket `droid-juicer`, `usr/share/droid-juicer/configs/fairphone,fp5.toml`)
- Modify: `device/usr/share/fp5/hooks/phase1.sh` (Funktion am Ende)
- Create: `tests/test_audio.sh`
- Modify: `tests/integration/test_rootfs.sh` (Prüfungen nach `apply_phase 1`)

**Interfaces:**
- Produces: nach Phase 1 liegt unsere Liste unter `$dir/usr/share/droid-juicer/configs/fairphone,fp5.toml`, Mobians
  unter `….toml.mobian`, eingetragen per `dpkg-divert --root="$dir" --local --rename --divert <…>.mobian --add <…>`.

- [ ] **Step 1: Tests schreiben** in `tests/test_audio.sh`:
  - `test_juicer_list_has_amp_firmware`: Datei enthält `name = "aw882xx_acf.bin", rename = "aw88261_acf.bin"`.
  - `test_juicer_list_keeps_mobian_entries`: jede Zeile mit `name = "` der Fixture steht auch in unserer Liste;
    `dynpart = "super"` ebenfalls.
  - `test_juicer_list_licences`: enthält `GNU Affero General Public License` und `Arnaud Ferraris` und
    `Permission is hereby granted`.
  - `test_phase1_hook_diverts_juicer_list`: `make_stub systemctl 0`, `make_stub dpkg-divert 0`, Root mit
    `usr/share/droid-juicer/configs/fairphone,fp5.toml` (Inhalt `mobian`) und `usr/local/sbin/fp5-dtb-usb`
    (leeres sh-Skript); Hook mit `assert_status 0`; Stub-Log enthält
    `dpkg-divert --root=$r --local --rename --divert /usr/share/droid-juicer/configs/fairphone,fp5.toml.mobian --add /usr/share/droid-juicer/configs/fairphone,fp5.toml`;
    die Datei im Root ist jetzt gleich `device/usr/share/fp5/droid-juicer/fairphone,fp5.toml`.
    (Der Hook nimmt die Vorlage aus `$dir/usr/share/fp5/droid-juicer/` – im Test dorthin kopieren.)
  - `test_phase1_hook_juicer_twice`: zweiter Lauf Exit 0, Datei weiter gleich unserer Vorlage.
  - `test_phase1_hook_without_droid_juicer`: kein `configs`-Ordner → Exit 0, Ausgabe enthält `INFO`, kein
    `dpkg-divert` im Stub-Log.
  - `test_phase1_hook_divert_fails`: `make_stub dpkg-divert 1` → Hook Exit 1 mit Meldung `ERROR` (eine halbe
    Umlenkung soll nicht unbemerkt bleiben; der Build bricht ab).
- [ ] **Step 2: rot sehen** – neue Tests FAIL (Datei/Funktion fehlt).
- [ ] **Step 3: umsetzen**
  - Liste = Fixture-Inhalt + neuer Eintrag im `vendor`-Block; Header: AGPL-Text, dann
    `# Based on droid-juicer's fairphone,fp5.toml. Copyright (C) 2022-2025 Arnaud Ferraris. MIT licence:` + MIT-Text,
    dann Satz „Added: the speaker amplifier firmware (spec 2026-12-07).“
  - Hook: Funktion `install_juicer_list` am Ende von `phase1.sh`; überspringt mit
    `INFO: droid-juicer is not installed, no speaker firmware list.`, wenn `$dir/usr/share/droid-juicer/configs`
    fehlt; sonst `dpkg-divert` wie oben (bei Fehler `ERROR …` und `exit 1`), dann `cp` der Vorlage.
    `dpkg-divert --add` ist bei schon vorhandener gleicher Umlenkung ein No-op (Exit 0).
  - Integration `test_rootfs.sh`: `dpkg-divert --root="$R" --list` enthält `fairphone,fp5.toml.mobian`;
    `….toml.mobian` existiert; jede `name = "`-Zeile der `.mobian`-Datei steht in unserer; unsere enthält
    `aw88261_acf.bin`.
- [ ] **Step 4: grün** – `bash tests/run.sh | tail -1` → `0 failed`; `bash -n tests/integration/test_rootfs.sh`.
- [ ] **Step 5: Ledger.**

### Task 3: Sound-Server, Profil-Regel und Routing (Phase 2)

**Files:**
- Modify: `device/usr/share/fp5/packages/phase2.list`
- Create: `device/usr/share/fp5/overlay/phase2/etc/wireplumber/wireplumber.conf.d/51-fp5-audio.conf`
- Create: `device/usr/local/sbin/fp5-audio-route` (POSIX sh, ausführbar)
- Create: `device/usr/share/fp5/overlay/phase2/etc/udev/rules.d/90-fp5-audio.rules`
- Modify: `device/usr/share/fp5/hooks/phase2.sh`
- Modify: `tests/test_audio.sh`, `tests/test_package_lists.sh`

**Interfaces:**
- Produces: `fp5-audio-route [card-number]` – ohne Argument alle Karten; liest `${FP5_ASOUND:-/proc/asound}/cards`,
  handelt nur bei Karten, deren Zeile ` - Fairphone 5` enthält; ruft
  `amixer -q -c <n> cset name='QUIN_MI2S_RX Audio Mixer MultiMedia1' on`; Exit immer 0; Meldung bei Erfolg
  `fp5-audio-route: card <n>: speaker routing on.`, bei Fehler `fp5-audio-route: WARNING: …` auf stderr.

- [ ] **Step 1: Tests schreiben** (`tests/test_audio.sh`, Stub `amixer` via `make_stub`, Fixture-Text für `cards`:
  ` 0 [F5             ]: qcm6490 - Fairphone 5` + Folgezeile `                      Fairphone 5`):
  - `test_route_sets_switch`: `FP5_ASOUND=$T/asound fp5-audio-route 0` → Exit 0, Log
    `amixer -q -c 0 cset name=QUIN_MI2S_RX Audio Mixer MultiMedia1 on`, Ausgabe enthält `speaker routing on`.
  - `test_route_all_cards`: ohne Argument, `cards` mit Karte 0 = USB-Audio (` - USB Audio`) und Karte 1 = FP5 →
    nur `-c 1` im Log.
  - `test_route_other_card`: nur fremde Karte → kein `amixer`, Exit 0.
  - `test_route_no_cards_file`: `FP5_ASOUND` zeigt ins Leere → Exit 0, kein `amixer`.
  - `test_route_amixer_fails`: `make_stub amixer 1` → Exit 0, stderr enthält `WARNING`.
  - `test_udev_rule`: Datei enthält `ACTION=="add"`, `SUBSYSTEM=="sound"`, `KERNEL=="controlC*"`,
    `RUN+="/usr/local/sbin/fp5-audio-route %n"`.
  - `test_wireplumber_rule`: Datei enthält `monitor.alsa.rules`, `api.alsa.card.name = "Fairphone 5"`,
    `device.profile = "pro-audio"`.
  - `test_phase2_hook_routes_only_on_phone`: Hook mit Root `$T/r` (UID-1000-passwd, `make_stub systemctl 0`) →
    `fp5-audio-route` nicht aufgerufen (Stub `fp5-audio-route` im PATH legen und prüfen; Hook ruft über
    `$dir/usr/local/sbin/fp5-audio-route` nur wenn `$dir` = `/`).
  - `test_package_lists.sh::test_phase2_has_audio`: `phase2.list` hat die fünf Pakete, kein `rtkit`.
- [ ] **Step 2: rot sehen.**
- [ ] **Step 3: umsetzen** – Pakete mit Grund-Kommentar; Regel-Datei (SPA-JSON, `#`-Kommentare für den Header);
  Skript; udev-Regel; Hook-Zeile am Ende von `phase2.sh`:
  `[ "$dir" != / ] || "$dir/usr/local/sbin/fp5-audio-route" || true` (Pfad ohne doppelten Slash bilden).
- [ ] **Step 4: grün** – `bash tests/run.sh | tail -1` → `0 failed`.
- [ ] **Step 5: Ledger.**

### Task 4: Doku, Umzug des bestehenden Handys, CLAUDE.md

**Files:**
- Modify: `docs/guide.md` (Abschnitt 8: „Sound“ + „Move a phone to kernel 7.3 with sound“; Abnahme-Checkliste:
  `- [ ] P2: Firefox plays sound from the speaker.`), `wiki/Troubleshooting.md` (Zeile „No sound“),
  `wiki/Configuration.md` (falls nicht in Task 1), `CLAUDE.md` (Abschnitt 1 Zweck-Satz: Lautsprecher ist Ziel,
  Anrufe/Mikro nicht; Abschnitt 5: `fp5-audio-route`, droid-juicer-Liste; Abschnitt 6: Fakten aus dem Test bleiben;
  Abschnitt 8: Audio-Punkt aktualisieren, UCM als Idee)

- [ ] **Step 1:** Guide-Umzug (Schritte, englisch): (1) `device/` kopieren wie bei 6.18, (2) `sudo fp5-phase 2`
  (installiert Liste, Pakete, Regeln), (3) Testdateien entfernen:
  `sudo rm /usr/share/droid-juicer/configs/fp5-audio-test.toml` und `rm ~/.config/wireplumber/wireplumber.conf.d/51-fp5-test.conf`,
  (4) falls noch 6.18: 7.3 wie im 6.18-Abschnitt installieren, prüfen, neu starten, (5) erst dann
  `sudo apt purge linux-image-6.18-sc7280`, (6) Prüfung: `wpctl status` zeigt `Built-in Audio Pro` mit `*`,
  `pw-play /usr/share/sounds/alsa/Front_Center.wav` hörbar.
  Troubleshooting „No sound“: `cat /proc/asound/cards` (Karte?), `find /lib/firmware -iname '*aw88261*'`
  (Firmware?), `amixer -c0 cget name='QUIN_MI2S_RX Audio Mixer MultiMedia1'` (on?), `wpctl status` (Profil
  pro-audio?), Kernel 6.18/6.12 → kein Lautsprecher.
- [ ] **Step 2:** `bash tests/run.sh | tail -1` → `0 failed` (prüft u. a. `./fp5`-Befehle im Guide, Sprache, Header).
- [ ] **Step 3: Ledger** mit Dateiliste Hauptrepo und Wiki getrennt.

### Abschluss (Mac und Gerät, vom Nutzer)

- `./fp5 test --integration rootfs 2>&1 | tee out/rootfs-test.log | tail -5` und
  `./fp5 test --integration image 2>&1 | tee out/image-test.log | tail -5` (beide mit 7.3).
- Handy per Guide-Umzug; Abnahme: Firefox-Ton, `kickoff timeout` = 0 nach Neustart, `./fp5 unlock`.
