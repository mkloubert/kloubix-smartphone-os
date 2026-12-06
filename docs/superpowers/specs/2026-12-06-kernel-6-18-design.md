# Kernel 6.18 als Standard (USB, Touch, flüssiges Display) — Design

Stand: 2026-12-06. Kleines Design (Änderung an Phase 1, wirkt auf alle Phasen).

## Warum

Mit Mobians Kernel 6.12 ist das FP5-Display im Command Mode extrem langsam: beim Wischen unter Phosh
nur 16 fertige Bilder in 20 s, dauernd `kickoff timeout` (gemessen am Gerät). Mit Mobians
`staging`-Kernel 6.18.67 läuft Phosh flüssig (1209 Bilder in 20 s, 0 Timeouts). Ziel von Phase 2/3
(eigene Apps, Flutter, Browser, Terminal) ist mit 6.12 praktisch nicht erreichbar.

6.18 brauchte am Gerät zwei Korrekturen (beide am Gerät bewiesen, 2026-12-06):

1. USB, USB-Gadget, Type-C und Touch sind ab 6.18 Module (6.12: fest eingebaut). Ohne sie im
   initramfs gibt es dort weder Touch noch USB-Entsperren.
2. Der neue „flache“ `dwc3-qcom`-Treiber setzt das VBUS-Signal beim Start nur bei
   `dr_mode = "peripheral"`; das FP5-DTB hat `otg`. Mit `peripheral` im DTB funktionieren
   `./fp5 unlock` und `./fp5 ssh` über USB.

## Ziele / Nicht-Ziele / Anti-Ziele

- Ziel: Ein neues Image bootet mit 6.18, Entsperren am Bildschirm und über USB geht, Phosh ist flüssig.
- Ziel: Kernel-Updates aus `staging` halten beide Korrekturen (DTB wird nach jedem Update neu gesetzt).
- Ziel: Das laufende Handy lässt sich ohne Neuflashen umstellen (Befehlsliste, 6.12 entfernen).
- Nicht-Ziel: Kernel 7.3 lauffähig machen (bleibt erlaubt, aber ungetestet).
- Nicht-Ziel: USB-Host-Modus am Handy (geht mit `peripheral` verloren; Bluetooth-Tastaturen gehen weiter).
- Anti-Ziel: weitere Pakete aus Mobian `staging` als den Kernel; ein 6.12-Kernel neben 6.18 (ein
  6.12-Update würde `boot` wieder auf 6.12 schreiben); ein apt-Lauf, der an unserem Hook scheitert.

## Ansätze (Paketwahl)

- **A)** `sc7280-support` aus `staging` (0.3.5 hängt von 6.18 ab). Mobians Weg, folgt Kernelwechseln
  automatisch; zieht aber `qcom-support-common` u. a. aus `staging`, und ein Mobian-Kernelwechsel
  (z. B. auf 7.x) käme ungefragt per Update.
- **B) (gewählt vom Nutzer)** `sc7280-support` ersetzen durch `qcom-support-common` (trixie) plus genau
  das Kernelpaket aus `FP5_KERNEL`. Nur der Kernel kommt aus `staging`; genau diese Kombination läuft
  am Gerät. Kernelwechsel nur bewusst über `FP5_KERNEL`.

## Design

- **Paketliste:** `phase1.list`: `sc7280-support` → `qcom-support-common` (mit Begründung).
  `device-tree-compiler` neu (für `fdtput`/`fdtget`).
- **Kernel-Installation (`build_rootfs`):** der Kernel wird immer in einem eigenen Schritt nach
  `fp5-phase 1 --no-apt` installiert (Overlay und Hooks liegen dann schon da). Für 6.18/7.3 vorher
  `staging`-Quelle + Pin 100 wie bisher; für 6.12 ohne `staging`. Danach prüfen: genau ein
  `linux-image-*-sc7280` installiert.
- **Standard:** `FP5_KERNEL=6.18` (`lib/common.sh`, `config/fp5.conf.example`, Integrationstests).
- **Modulliste:** `overlay/phase1/usr/share/initramfs-tools/modules.d/fp5-usb-touch` mit configfs,
  libcomposite, u_ether, usb_f_ecm, dwc3, dwc3-qcom, phy-qcom-qmp-combo, phy-qcom-snps-femto-v2,
  pmic_glink, pmic_glink_altmode, ucsi_glink, ptn36502, fsa4480, gpi, spi-geni-qcom,
  goodix_berlin_spi. Bei 6.12 (fest eingebaut) ändert sie nichts (am Gerät geprüft).
- **DTB-Korrektur:** `/usr/local/sbin/fp5-dtb-usb [<kernel-version>...]` setzt
  `/soc@0/usb@a600000` `dr_mode` auf `peripheral` in
  `/usr/lib/linux-image-<v>/qcom/qcm6490-fairphone-fp5.dtb` (ohne Argument: alle installierten).
  Schreibt nur, wenn der Wert abweicht. Fehlt `fdtput`, die Datei oder der Knoten: Warnung, Exit 0
  (apt darf nie scheitern). Aufrufer:
  - `overlay/phase1/etc/kernel/postinst.d/fp5-dtb-usb` (ruft es mit der Kernel-Version). Der Name sortiert
    vor `initramfs-tools` und `zz-qcom-bootimg`, so landet das korrigierte DTB in `boot`.
  - Phase-1-Hook (`hooks/phase1.sh`) ruft es ohne Argument (Upgrade-Weg `sudo fp5-phase 1`).
  - Beim Build greift der postinst-Hook bei der Kernel-Installation; `make_bootimg` nimmt das DTB
    aus dem rootfs.
  - Bekannte Folge: `dpkg --verify` meldet das DTB als geändert.
- **`fp5-dsp-start`:** erkennt den ADSP unter `3700000.remoteproc` (6.12) und `adsp` (6.18).
- **Gerät umstellen:** Befehlsliste (Doku): Overlay-Dateien per `sudo fp5-phase 1` übernehmen,
  `qcom-support-common` als manuell markieren, `sc7280-support` und `linux-image-6.12-sc7280` entfernen,
  `staging`-Quelle/Pin wie im Image, prüfen (`boot_a` = 6.18, DTB `peripheral`).
- **Doku:** CLAUDE.md (Fakten, USB-C-Tastatur entfällt, offene Punkte), guide.md, Wiki.

## Tests

- Unit: Modulliste vorhanden + Lizenzkopf + Module; `fp5-dtb-usb` mit Stubs für `fdtget`/`fdtput`
  (setzt nur bei Abweichung, alle Kernel ohne Argument, nur der genannte mit Argument, ohne `fdtput`
  Warnung + Exit 0); postinst-Hook ausführbar und sortiert vor `initramfs-tools` und
  `zz-qcom-bootimg`; Phase-1-Hook ruft `fp5-dtb-usb`; `fp5-dsp-start` mit Name `adsp`; Paketliste
  (`qcom-support-common`, `device-tree-compiler`, kein `sc7280-support`); Standard `FP5_KERNEL=6.18`.
- Integration (Mac): `image`: genau ein Kernel (6.18), DTB im rootfs `peripheral` (fdtget im chroot),
  Module im initrd. `rootfs`: Kernel installiert, kein 6.12.
- Gerät: neues Image oder Umstellung des laufenden Handys; USB-Entsperren, Touch, Phosh flüssig.

## Offen für den Bauenden

- Genaue Texte der Meldungen, Namen interner Hilfsfunktionen, Testaufteilung auf Dateien.
