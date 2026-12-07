# CLAUDE.md — KloubiX Smartphone OS (`kloubix-smartphone-os`)

Instructions for Claude sessions working on this repository. Read this file fully before you change anything.
Rules marked **MUST** / **NEVER** are strict. Everything else is guidance and may be extended (see "Extending this file").

**Status: work in progress.** Unit tests pass. On the Mac, the integration tests `rootfs`, `image`, `build`
(phase 1) and `flutter_smoke` (phase-3 rootfs, no SDK) passed on 2026-12-06 (logs in `out/*.log`); `rootfs` and
`image` passed again with kernel 6.18 the same day, and with kernel 7.3 + audio on 2026-12-07. Speaker sound works on the device (2026-12-07). Phase 1 is
built, flashed and accepted on the FP5 (2026-12-06). Phase 2 runs on the device (installed with `fp5-phase 2`;
browser, terminal and on-screen keyboard work, smooth only with kernel 6.18). Phase 3: installed on the device with `fp5-phase 3`; the demo app `examples/fp5_demo` was deployed over Wi-Fi and runs (user report, 2026-12-06).
See "Open items / WIP".

---

## 1. What this project is

KloubiX Smartphone OS replaces Android on a **Fairphone 5** (Qualcomm QCM6490 / sc7280, fastboot product `FP5`)
with a small, secure, **encrypted Debian trixie (arm64)** that uses **Mobian's sc7280 kernel and firmware packages**.
It is built on a Mac (Apple silicon) inside Docker and flashed with fastboot. Three phases build on each other:

| Phase | Goal | Package list |
|---|---|---|
| 1 | Console, Wi-Fi, apt, SSH over USB; as slim and secure as possible | `phase1.list`, `phase1-late.list` |
| 2 | Phosh desktop for the phone screen, started/stopped from the terminal (`desk`) | `phase2.list` |
| 3 | Run Linux apps built with current Flutter (GTK3, arm64) | `phase3.list` (+ `phase3-sdk.list` with `--with-sdk`) |

Purpose (user): a development/experimentation device for existing Linux apps and the user's own Flutter apps
(Flutter is a must). Speaker sound for all apps is a goal (since 2026-12-07); calls and the microphone are **not**.

## 2. Hard rules (MUST / NEVER)

1. **NEVER run git commands that write** (add, commit, push, branch, checkout/switch, merge, rebase, stash, reset,
   tag, rm, mv, init, worktree add). Read-only git (status, log, diff, show, blame, ls-files) is fine.
   The user does all git writes. This also applies to the wiki repo in `wiki/`. When work is done, give the user
   the list of changed files to commit (main repo and wiki repo separately). If a skill, plan or workflow says
   to commit, branch or create a worktree, skip that step and tell the user which files are ready to commit.
2. **Language:** code, comments, CLI messages, docs and wiki **MUST** be in **simple English** (short, plain
   sentences). Chat with the user is in **German**. Internal design docs under `docs/superpowers/` stay German.
3. **Licence:** the project is **AGPL-3.0-or-later**. Every own code/config file that allows comments **MUST**
   start with the full text of `LICENSE-HEADER.txt` as a comment (after a shebang line if any). Its first line is
   the project name `KloubiX Smartphone OS`. Markdown files get **no** header block. Only two have a licence
   footer: `docs/guide.md` ends with `Licensed under AGPL-3.0-or-later. See LICENSE.` and `wiki/Home.md` ends with
   `Licensed under AGPL-3.0-or-later.` Other Markdown files get no footer.
   `tests/test_language.sh` checks only two things: each own file contains the AGPL licence text somewhere, and no
   own file contains German umlauts or ß. It does not check the header position, simple English, or Markdown.
   Check those by hand.
4. **Project name:** "KloubiX Smartphone OS" / slug `kloubix-smartphone-os`. Never "WinDoof" (an old copy mistake).
5. **Secrets** (LUKS passphrase, user password, Wi-Fi PSK) **NEVER** go into argv, environment variables, logs,
   Docker labels or plain files in `out/`. They travel only via stdin / file descriptor 3. Functions that handle
   them start with `{ set +x; } 2>/dev/null`. Tests assert this — keep them. Allowed by design: the password hash
   in the image, the Wi-Fi PSK in the NetworkManager keyfile (mode 600) inside the encrypted rootfs, and the
   SD-card key file `/etc/cryptsetup-keys.d/sdcard.key` (on the phone only).
6. **Bash 3.2:** everything that runs on the Mac **MUST** work with macOS bash 3.2: `fp5`, `lib/*.sh`, `tests/*.sh`,
   and every builder/device script the unit tests source or run (`builder/lib/*.sh`, `device/usr/local/*/*`,
   `device/usr/share/fp5/hooks/*.sh`). So: no `declare -A`, `mapfile`/`readarray`, `${x,,}`/`${x^^}`, `|&`, `&>>`,
   `coproc`, `local -n`, negative array indexes; take care with empty arrays under `set -u`.
   `tests/test_bash32.sh` only greps `fp5` and `lib/*.sh` for some of these. The workspace has bash 5, so bash 3.2
   errors only show when the user runs the tests on the Mac.
7. **Flashing safety:** only the partitions `boot` and `userdata` are written, and `dtbo` is erased. Before any
   write: exactly one fastboot device (or `ANDROID_SERIAL`), `product` = `FP5`, `unlocked` = `yes`, and the typed
   confirmation word. **NEVER** suggest locking the bootloader (`fastboot flashing lock`) while Linux is installed.
   **NEVER** suggest `fastboot flashing unlock_critical` for this Linux install. Do not recommend switching A/B slots
   as recovery (the other slot holds Android's boot image, which cannot open the encrypted data).
8. **Destructive tools** (`./fp5 flash`, `fp5-sdcard encrypt`) keep their gates: checks first, typed confirmation
   (`FP5`, `BOOT`, `ERASE`), nothing written before the gates. Do not weaken them.
9. **Do not edit scripts while the user runs them on the Mac.** Bash reads scripts while it runs them. If the user
   says a build/test is running, edit only files it does not use (or let the user test in a copy, e.g.
   `rsync -a --delete --exclude out --exclude .git ./ ../fp5-test/`). Builds and integration tests mount the live
   repo read-only at `/fp5` in the container, so edits during a Docker run also change that run.
10. **TDD:** new behaviour gets a test in `tests/` first (stubs via PATH, see `tests/lib.sh`). Run `bash tests/run.sh`
    before claiming anything works and show the result line. Never claim on-device behaviour that was not tested
    on the device.
11. **Package policy:** no `mobian-base` meta package; everything comes from the `device/usr/share/fp5/packages/*.list`
    files, always with `--no-install-recommends`. Every list line has a reason comment.

## 3. Environment facts

- **User host:** macOS 27 on an M3 Max, Docker Desktop (arm64 VM; its kernel has DM_CRYPT, BLK_DEV_DM, LOOP built in).
  Needs ≥ 20 GB free disk; the image integration test expects ≥ 4 CPUs in the Docker VM.
- **This Claude workspace** (`/workspace`) is usually an unprivileged arm64 Debian 12 container: **no docker, no root,
  no shellcheck**, bash 5.2. So: unit tests (`bash tests/run.sh`) run here; integration tests **cannot** run here — write them,
  check with `bash -n`, and ask the user to run them on the Mac and save the log in `out/<name>.log`, then read it.
- shellcheck exists only inside the `fp5-builder` image; the user can run it on the Mac:
  `docker run --rm -v "$PWD":/fp5:ro -w /fp5 fp5-builder:latest shellcheck fp5 lib/*.sh tests/*.sh`.
- `out/` (build output and logs), `fp5.conf` (user config with personal values), `wiki/` and `.superpowers/`
  are git-ignored. Never print or publish the contents of `fp5.conf`.
- `./fp5` first changes into the repo root (`fp5:22`). Relative paths (FP5_CONFIG, FP5_OUT, flash prefix,
  flutter-deploy folder) are read from the repo root, not from the caller's folder.

## 4. How to run things

| What | Command | Where |
|---|---|---|
| Unit tests (all) | `bash tests/run.sh` or `./fp5 test` (lines `PASS file::test`; last line `Result: N passed, N failed, N skipped`) | here or Mac |
| Unit tests offline | `FP5_OFFLINE=1 bash tests/run.sh` (skips the package-index download test) | here or Mac |
| Integration tests | `./fp5 test --integration rootfs\|image\|build\|flutter_smoke` | Mac only (Docker) |
| Help | `./fp5 help` | anywhere |
| Build image | `./fp5 build --phase 1\|2\|3 [--wifi-ssid <ssid>] [--rebuild-builder]` | Mac |
| Flash | `./fp5 flash <prefix>` / `./fp5 flash --boot-only <prefix>.boot.img` | Mac + phone in fastboot |
| Unlock (phone waits for passphrase) | `./fp5 unlock [--shell]` (SSH, port 2222, user root) | Mac + phone on USB |
| Other | `./fp5 doctor`, `./fp5 ssh`, `./fp5 vnc [--no-open]`, `./fp5 flutter-deploy <dir> [--no-run]`, `./fp5 restore-android` | Mac |

Ask the user to log integration runs like: `./fp5 test --integration image 2>&1 | tee out/image-test.log`.

## 5. Architecture (where things are)

```
fp5                      Mac CLI dispatcher (sources lib/*.sh; commands listed in ./fp5 help)
lib/common.sh            die, info, confirm_word, load_config (defaults + validation), require_cmd,
                         ensure_image (Docker image; rebuilds when builder files/args change: label fp5.builder-hash)
lib/build.sh             ./fp5 build: checks, read_secrets, docker run (--init, Ctrl-C handling) of builder/build-image.sh
lib/flash.sh             ./fp5 flash | doctor | ssh | unlock | restore-android (fastboot device selection with -s <serial>)
lib/flutter.sh           ./fp5 flutter-deploy (fp5-flutter container, rsync over ssh, .desktop file); phone_ssh helper
lib/vnc.sh               ./fp5 vnc (SSH tunnel 127.0.0.1:<FP5_VNC_LOCAL_PORT> -> phone 127.0.0.1:5900)
config/fp5.conf.example  all config keys with defaults (copy to ./fp5.conf)
builder/Dockerfile       fp5-builder (Debian trixie: mmdebstrap, cryptsetup, mkbootimg, img2simg, ...)
builder/flutter.Dockerfile  fp5-flutter (FROM fp5-builder; Flutter SDK, ARG FLUTTER_CHANNEL)
builder/build-image.sh   container entry: build_rootfs -> setup_user -> setup_wifi -> apply_phase -> finalize_rootfs -> make_image_files
builder/lib/rootfs.sh    mmdebstrap rootfs, chroot_run (clean env -i), user (UID 1000), Wi-Fi, locale/keymap
builder/lib/image.sh     LUKS2 image, crypttab/fstab, initramfs regen + check, boot.img, sparse image, manifest
builder/lib/bootimg.sh   mkbootimg arguments and cmdline
builder/lib/keyring.sh   Mobian keyring verification against builder/keys/fingerprints.txt
device/                  files copied into the image (and usable on the phone):
  usr/local/sbin/fp5-phase      apply phases 1..N (list, late list, overlay, hook; --with-sdk/--no-apt/--root);
                                writes /etc/fp5-phase
  usr/local/sbin/fp5-ssh-wlan   open/close SSH on wlan0 (nftables include)
  usr/local/sbin/fp5-sdcard     encrypt the SD card (LUKS2 + key file auto-unlock)
  usr/local/sbin/fp5-audio-route  speaker routing on the card "Fairphone 5" (udev rule 90-fp5-audio.rules, phase 2)
  usr/share/fp5/droid-juicer/   our droid-juicer list for the FP5 (+ speaker firmware); phase 1 hook diverts Mobian's
  usr/local/sbin/fp5-usb-free-udc  unbind the built-in g_ether (RNDIS) before mobile-usb-gadget (ECM for macOS)
  usr/local/bin/desk            start/stop Phosh, autostart, vnc on|off|status
  usr/share/fp5/packages/       phase*.list
  usr/share/fp5/overlay/phaseN/ config files (sshd, nftables, apt, polkit, phoc.ini, systemd units)
  usr/share/fp5/hooks/phaseN.sh per-phase hook
tests/                   lib.sh (asserts, stubs), run.sh, test_*.sh (unit), integration/test_*.sh (Mac/Docker)
examples/fp5_demo/       Flutter demo/test app (FPS, touch, keyboard, GPU info); linux/ is made by flutter create (git-ignored)
docs/guide.md            user guide (simple English) + on-device acceptance checklist
docs/superpowers/        design spec and implementation plan (German, historical)
wiki/                    GitHub wiki checkout (separate repo, the user commits it)
```

## 6. Key technical facts (verified; change only with evidence)

- **Repos:** Debian `trixie`, `trixie-updates`, `trixie-security` (`main non-free-firmware`) + Mobian
  `https://repo.mobian.org/` `trixie` (`main`). Mobian keyring at
  `/usr/share/keyrings/mobian-archive-keyring.gpg`, fingerprints pinned in `builder/keys/fingerprints.txt`.
  `/etc/apt/sources.list.d/mobian.sources` is a conffile of `mobian-archive-keyring` (`deb deb-src`, `main`); the
  overlay must not replace it (it did until 2026-12-06: `dpkg --verify` showed `??5`). mmdebstrap gets its own Mobian
  source (`mobian_sources_content`); its copy `0001mobian.sources` is removed once the package file exists. Mobian's
  `non-free-firmware` has only firmware for other phones (bes2600, librem5, ov5640, pinephonepro; checked on the device).
  Integration `rootfs` passed on 2026-12-06 with no "configured multiple times" warning and a clean `dpkg --verify`.
- **Kernel:** exactly one FP5 kernel from `FP5_KERNEL` (default `7.3` since 2026-12-07 = `linux-image-7.3-sc7280`
  from Mobian `staging`, the only one with speaker drivers; `6.18` also from staging, smooth display, no speaker;
  staging has pin priority 100, so it gives only the kernel; `6.12` from trixie, very slow display).
  `install_kernel` (`builder/lib/rootfs.sh`) installs it after the phase 1 overlay and fails unless exactly one
  `linux-image-*-sc7280` is installed (a second kernel would write itself into `boot` on its next update).
  `phase1.list` has `qcom-support-common` (droid-juicer, qcom-phone-utils, rmtfs, mobile-usb-networking) instead of
  `sc7280-support`, which pulls its own kernel (trixie 0.3.3: 6.12; staging 0.3.5: 6.18). Spec:
  `docs/superpowers/specs/2026-12-06-kernel-6-18-design.md`.
- **Why 6.18 (device, 2026-12-06):** with 6.12 the command-mode panel never got its frames done in time: msm logged
  `kickoff timeout` / `wait for commit done returned -110/-22` / `frame done timeout`, and Phosh managed 16 frames in
  20 s of swiping (DPU IRQ counters in `/sys/kernel/debug/dri/*/debug/core_irq`). With 6.18.67: 1209 frames in 20 s,
  0 kickoff timeouts, no GPU zap error. The TE pin (gpio80 `mdp_vsync`) was fine on both. The FP5 display is upstream
  only since 6.16 (commit c365a026155c).
- **Kernel 6.18 needs two fixes (both found and confirmed on the device, 2026-12-06):**
  1. USB, gadget, Type-C and touch are modules (6.12: built in). `overlay/phase1/usr/share/initramfs-tools/modules.d/
     fp5-usb-touch` puts them into the initramfs; without it the unl0kr keyboard shows but touch and USB do not work
     (seen with 7.3 and 6.18). Touch driver: `goodix_berlin_spi` (`goodix,gt9897`).
  2. 6.18 uses the flattened `dwc3-qcom` glue (DT node `usb@a600000`); its probe sets the VBUS override only for
     `dr_mode = "peripheral"` (6.12's glue did it for every mode but host; read in both sources). The FP5 DTB has
     `otg`, so the UDC stayed `not attached`. `/usr/local/sbin/fp5-dtb-usb` sets `peripheral` with `fdtput` in
     `/usr/lib/linux-image-<v>/qcom/qcm6490-fairphone-fp5.dtb` (the file `zz-qcom-bootimg` uses); kernel hook
     `overlay/phase1/etc/kernel/postinst.d/fp5-dtb-usb` runs it before `initramfs-tools` / `zz-qcom-bootimg`, the
     phase 1 hook runs it too. 6.12 has the old layout (`usb@a6f8800/usb@a600000`, `otg`, works): left unchanged. Then `./fp5 unlock` and `./fp5 ssh` over USB work. Cost: no USB host mode (no USB
     keyboard on the phone). `dpkg --verify` reports the DTB as changed.
  With 6.18 the ADSP remoteproc is called `adsp` and starts by itself (module loads in the running system);
  `fp5-dsp-start` knows both names.
- **Console (device, 2026-12-06):** the blinking fbcon cursor made msm draw frames all the time (49 kickoff timeouts in
  30 s on 6.12, 0 with blink off). Overlay `etc/tmpfiles.d/fp5-fbcon.conf` turns the blink off at boot, and
  `etc/sysctl.d/90-fp5-console.conf` (`kernel.printk = 3 4 1 3`) keeps kernel errors off the console (journal only).
  The console text is upside down (panel mounted rotated); not fixed.
- **Audio spike (device, 2026-12-07, by hand; now in the project, see `fp5-audio-route` and `51-fp5-audio.conf`):** speaker sound works with Mobian
  `linux-image-7.3-sc7280` 7.3.7 (its DTB has the two `aw88261` amps from upstream commit 83f13e07c521, module
  `snd-soc-aw88261`). 6.18 has no speaker nodes. Firmware: Android `vendor/firmware/aw882xx_acf.bin` (in `super`)
  copied with droid-juicer (own test config `-d fp5-audio-test`, `rename = "aw88261_acf.bin"`) to
  `/lib/firmware/updates/qcom/qcm6490/fairphone5/aw88261_acf.bin`; both amps load it (chip id 2113). Card
  `F5` "Fairphone 5" (MultiMedia1-3). Routing: `amixer -c0 cset name='QUIN_MI2S_RX Audio Mixer MultiMedia1' on`,
  then `speaker-test -D plughw:0,0 -c 2 -r 48000 -t sine` is audible. Amp controls `Amplifier L/R PCM Playback
  Volume` (0-360, 270 = -22.5 dB), `Profile Set` (Music/Receiver). `alsactl store` keeps the routing over a reboot.
  PipeWire (`pipewire pipewire-pulse pipewire-alsa wireplumber`): without UCM the card starts with profile `off`
  (`api.acp.auto-profile = false`); profile `stereo-fallback` maps to port `analog-output-headphones` (availability
  group "Legacy 1"), which is unavailable without a headset, so WirePlumber links nothing ("no target node
  available"). Profile `pro-audio` (`wpctl set-profile <card> 2`) works: `pw-play` is audible. A FP5 UCM profile
  should replace this. `rtkit` is not installed (PipeWire warns). WirePlumber does not keep `pro-audio` over a
  reboot (card is back to `off`, "Dummy Output"); a rule in `~/.config/wireplumber/wireplumber.conf.d/
  51-fp5-test.conf` (`monitor.alsa.rules`, match `api.alsa.card.name = "Fairphone 5"`, `update-props =
  { device.profile = "pro-audio" }`) makes it stick: sound after reboot (device, 2026-12-07).
  `wcd938x` codec also binds on 7.3. Display on 7.3: first boot after install was slow, second boot smooth with 0
  kickoff timeouts (cause of the slow first boot unknown). droid-juicer's run with the test config likely replaced
  `/var/lib/droid-juicer/status.json` (only matters for `droid-juicer --cleanup`).
- **unl0kr** is installed in a separate, later apt step (`phase1-late.list`): otherwise the kernel postinst runs
  update-initramfs before unl0kr's conffile is configured and fails.
- **boot.img:** mkbootimg `--header_version 2 --kernel_offset 0x8000 --ramdisk_offset 0x1000000 --second_offset 0x0
  --tags_offset 0x100 --pagesize 4096 --dtb_offset 0x1f00000 --dtb qcom/qcm6490-fairphone-fp5.dtb`; kernel =
  vmlinuz + DTB. cmdline exactly: `mobile.root=/dev/mapper/root mobile.qcomsoc=qcom/qcm6490 mobile.vendor=fairphone
  mobile.model=fp5 init=/sbin/init ro quiet`. On the phone, Mobian's hook `/etc/kernel/postinst.d/zz-qcom-bootimg`
  (from qcom-phone-utils) rewrites `boot` after kernel updates and reuses the current cmdline, so the cmdline must
  stay exact. It reads the cmdline from the current boot partition (`unpack_bootimg`); from `/proc/cmdline` it
  takes only `mobile.*` to find the DTB, and without `mobile.model=` it exits (checked on the device, 2026-12-06).
  Overlay hook `etc/initramfs/post-update.d/fp5-bootimg` runs it after every update-initramfs, so initramfs
  changes from package updates also reach `boot` (a failure only warns) Device test 2026-12-06: `update-initramfs -u`
  wrote `boot_a`.
- **Display on the FP5 (2026-12-06, device):** the bootloader framebuffer (simpledrm, 1224x2700) shows kernel text;
  about 30 s after boot the kernel turns off unused regulators and the screen goes dark. With `msm` + panel in the
  initramfs, or with unl0kr running, the screen goes black right after the early messages. unl0kr 2.0.3 has only
  the fbdev backend. Root cause not found yet; debug with `./fp5 unlock --shell`.
  In the running system (2026-12-06, after unlock over SSH) the display works: `/proc/fb` = `msmdrmfb`,
  `/dev/dri/card1` + `renderD128`; the last unl0kr frame (keyboard) stayed on screen and writing to `/dev/fb0` showed
  noise. msm still logs `kickoff timeout` / `wait for commit done returned -110` on each frame (command-mode panel).
  The screen stays black until something writes to `/dev/fb0` with write(); then the noise and the console text show.
  DRM connectors: `card1-DSI-1` connected (output name `DSI-1` confirmed), `card1-DP-1` disconnected.
  Root cause of the black unlock screen (device, 2026-12-06): unl0kr started on the boot framebuffer before msm took
  over; a unl0kr started later in the initramfs (`./fp5 unlock --shell`) was visible and took touch input. So
  `fp5-keyscript` waits up to 30 s for `msm` in `/proc/fb` before it starts unl0kr (in the background; askpass and
  SSH unlock do not wait). xkbcommon errors from unl0kr in the initramfs only affect hardware keyboards.
  Confirmed on the device (2026-12-06): the keyboard shows at boot and unlocking on the screen works.
- **Display in the initramfs:** unl0kr needs the real display driver. `msm` and the FP5 panel driver
  `panel-raydium-rm692e5` are modules (`CONFIG_DRM_PANEL_RAYDIUM_RM692E5=m`) and are NOT added by
  `MODULES=most`. `overlay/phase1/usr/share/initramfs-tools/modules.d/fp5-display` adds them. Without it: no unlock
  screen, only kernel text, screen off after ~30 s (found on the device on 2026-12-06).
- **Docker Desktop:** device-mapper names are global in its VM. A leftover `root` mapping from an interrupted build
  blocks the next build; the error prints `FP5_DM_HINT` (`builder/lib/image.sh:32`) with the fix.
- **Root fs:** LUKS2 directly on `userdata` (no partition table): aes-xts-plain64, 512-bit key, sha512, argon2id with
  **fixed** cost `--pbkdf-force-iterations 4 --pbkdf-memory 262144 --pbkdf-parallel 4`. Mapper name `root`. ext4
  `-b 4096` (`MKE2FS_DEVICE_SECTSIZE=4096`), label `rootfs`, fstab `x-systemd.growfs`. Sparse image via img2simg.
- **crypttab:** `root UUID=<luks-uuid> none luks,initramfs,keyscript=/usr/share/initramfs-tools/scripts/fp5-keyscript`
  (`CRYPTSETUP=y` conf hook). The build checks that the initrd contains `cryptroot/crypttab` with this UUID.
  `fp5-keyscript` (overlay phase1) runs unl0kr in the background and `/lib/cryptsetup/askpass`; a non-empty unl0kr
  answer is forwarded into `/lib/cryptsetup/passfifo`. Reason: Debian's `cryptroot-unlock` only finds askpass +
  passfifo, so with the plain `unl0kr-keyscript` SSH unlock does not work (read in cryptsetup-initramfs 2.7.5 sources).
- **Unlock over SSH (`./fp5 unlock`):** `dropbear-initramfs` (phase1-late.list). initramfs files in overlay phase1
  `etc/initramfs-tools/`: `scripts/init-premount/fp5-usbnet` (configfs ECM gadget `fp5init`, `usb0` 10.66.0.1/24,
  busybox udhcpd .10-.20 without router/DNS, log `/run/fp5-usbnet.log`), `scripts/init-bottom/fp5-usbnet` (removes
  it, after dropbear), `hooks/fp5-usbnet` (appends `DROPBEAR_OPTIONS="-p 2222 -s -j -k"` to the initramfs copy of
  dropbear.conf; the conffile stays unchanged), `conf.d/fp5-usbnet` (`IP=none`). Keys: `write_initramfs_keys`
  (`builder/lib/rootfs.sh`) writes `/etc/dropbear/initramfs/authorized_keys` with no-forwarding options.
  Kernel 6.12-sc7280 has USB gadget, configfs, ECM/NCM and dwc3 built in, and also the legacy `g_ether` gadget
  (`CONFIG_USB_ETH=y`, checked in its config, 2026-12-06). On the device g_ether binds the UDC first and the Mac sees
  "RNDIS_Ethernet Gadget" 0525:a4a2; macOS has no RNDIS driver, so no network (seen on 2026-12-06). Fix: unbind via
  `/sys/bus/gadget/drivers/g_ether/unbind` (gadget bus, device `gadget.N`) in init-premount/fp5-usbnet and in
  `/usr/local/sbin/fp5-usb-free-udc` (ExecStartPre drop-in for mobile-usb-gadget.service). If the UDC is still busy,
  fp5-usbnet uses the existing `usb0` and removes only a gadget it made itself (marker `/run/fp5-usbnet.gadget`).
  `DROPBEAR_SHUTDOWN_TIMEOUT=5`. Device test 2026-12-06: `./fp5 unlock` works over USB. cryptroot-unlock waits only
  10 s for cryptsetup ("Timeout reached while waiting for PID"); the unlock goes on. The keyscript must close stdout
  right after askpass and must NOT use `wait`: busybox ash's `wait` hung on an exited unl0kr and kept the pipe to
  cryptsetup open (cryptsetup reads the key until EOF).
- **First boot from a fresh image (2026-12-06, image 1808):** unl0kr at boot, droid-juicer copies firmware and
  reboots, unlock again; then system `running`, no failed units, ADSP up, battery read, Wi-Fi connected.
- **First boot on the device (2026-12-06):** active slot is `a` (`boot_a` = ours, header v2; `boot_b` = Android, v3).
  `qbootctl` cannot read the slot (no `androidboot.slot_suffix` in the cmdline) and falls back to `boot_a`.
  `zz-qcom-bootimg <kver>` rebuilds `boot` from the current boot partition (cmdline kept) and works by hand.
  droid-juicer (config `fairphone,fp5.toml`, `dynpart = "super"`) failed at boot with "No such file or directory",
  worked by hand (copies firmware to `/lib/firmware/updates`, runs update-initramfs and rewrites `boot`).
  Overlay drop-in `droid-juicer.service.d/fp5-retry.conf` retries it. pd-mapper fails until the firmware is there.
- **DSP firmware must stay out of the initramfs (device, 2026-12-06):** after droid-juicer, Mobian's initramfs hook
  `qcom-firmware` adds adsp/cdsp/ipa/a660_zap (and qca/msnv11.bin). With them in the initramfs the FP5 showed no USB
  device at all, so `./fp5 unlock` failed. The overlay hook `etc/initramfs-tools/hooks/fp5-no-dsp-firmware` removes
  them; then unlock worked again. Side effect: the ADSP (`3700000.remoteproc`) and CDSP (`a300000`) stay offline in
  the running system (no auto start after switch_root); modem (`4080000`) and WPSS (`8a00000`) run. Starting the ADSP by
  hand (`echo start > /sys/class/remoteproc/<n>/state`) worked and USB stayed up: qcom-battmgr-bat/usb, ucsi and the
  sound card appeared. `fp5-dsp-start.service` (+ `/usr/local/sbin/fp5-dsp-start`) does this after pd-mapper and
  before `mobile-usb-gadget.service`, and waits up to 10 s for `ucsi-source-psy-*`. When the ADSP started 15 ms after
  the gadget, the Mac saw no USB device until the cable was plugged in again; with this order SSH works at once
  (device, 2026-12-06).
- **User:** UID 1000 is required (`phosh.service` has `User=1000`); groups sudo, netdev, video, input, render.
  SSH is key-only, no root login. Firewall (nftables): input policy drop; only `usb0` allows SSH/DHCP/DNS.
  `fp5-ssh-wlan on` adds SSH on `wlan0`.
- **USB network:** phone `10.66.0.1/24` (NetworkManager "shared" on `usb0`), default `FP5_HOST`. "shared" mode runs
  dnsmasq from `dnsmasq-base`, which is only a Recommends of network-manager, so `phase1.list` lists it
  (review 2026-12-06).
- **First-boot presets:** `/etc/machine-id` is `uninitialized`, so systemd 257 runs preset-all (enable-only) on the first
  boot; Debian's `90-systemd.preset` enables systemd-networkd and more. The overlay `00-fp5.preset` (`disable *`, must
  sort before `90-`) keeps the units the build enabled (checked in Debian systemd 257.13 sources, 2026-12-06).
- **SSH from the Mac:** `ssh_opts` (`lib/common.sh`) = `StrictHostKeyChecking=accept-new` + own known_hosts file
  `$FP5_OUT/known_hosts`; a full `./fp5 flash` removes the `FP5_HOST` entries for port 22 and 2222 (new host keys after each build).
- **Phosh:** `phosh.service` conflicts with `getty@tty1`; `desk stop` uses `fp5-desk-stop.service` + a polkit rule
  for group sudo. `/etc/phosh/phoc.ini` sets output `DSI-1` scale 2.5 (output name confirmed on the device; scale not yet).
- **VNC:** wayvnc only on `127.0.0.1:5900` on the phone, started as transient user unit `fp5-wayvnc`; no VNC password;
  reachable only through the SSH tunnel bound to `127.0.0.1` on the Mac (default local port 5901).
- **Flutter:** apps are built in `fp5-flutter` (arm64 Linux container) with `flutter build linux --release`; bundle
  `build/linux/arm64/release/bundle/`; deployed to `~/apps/<name>/` with rsync (needs phase 3 on the phone).
- **Not available:** buffyboard is not in Debian/Mobian trixie (checked 2026-12-06): console input = SSH over USB or
  a Bluetooth keyboard (USB host mode is off, see kernel 6.18). postmarketOS was renamed Nura (nura.eco) — not used here.
- **Fairphone unlock:** unlock code (IMEI 1 + serial) is typed on the phone when switching on "OEM unlocking";
  then `fastboot flashing unlock`. Official article: https://support.fairphone.com/hc/en-us/articles/10492476238865

## 7. Working process

- Larger changes follow the superpowers flow: brainstorming → spec (`docs/superpowers/specs/`) → plan
  (`docs/superpowers/plans/`) → implementation with review. Small fixes: test first, fix, run all tests.
- Process notes, briefs, reports and the progress ledger live in `.superpowers/` (git-ignored). For the first build,
  the ledger is `.superpowers/sdd/2026-12-06-fairphone5-linux/progress.md` if present (rulings and deferred items;
  it is not in git, so it may be missing after a fresh clone — then section 8 is the record).
- **Progress table:** during multi-task work, after each finished task print (in German) a 3-row table:
  Erledigt / In Arbeit (with a time estimate per running task) / Ausstehend, plus an overall remaining estimate below.
- Ask the user to run Mac-only tests; tell them exactly which command, and read the log they save in `out/`.
- Keep `docs/guide.md`, the wiki and `./fp5 help` in sync with the code. `tests/test_cli.sh::test_docs_commands_exist`
  checks that every `./fp5 <command>` in the guide exists.

## 8. Open items / WIP (update this list)

- [ ] On-device acceptance checklist in `docs/guide.md`: P1 passed on 2026-12-06 (user report: SSH key-only and no root,
      units, growfs 94G, battery, firewall, Wi-Fi + apt, `fp5-ssh-wlan` on/off, unlock on screen and over SSH with a
      wrong passphrase refused). Unlock time not written down yet. P3 passed on 2026-12-07 (`fp5_demo` from the Phosh icon: about 60 FPS,
      0 `kickoff timeout`, multi-touch, on-screen keyboard; GPU: the app holds 3 fds on `/dev/dri/renderD128`, which
      llvmpipe does not open; `EGL_LOG_LEVEL=debug` printed nothing). P2 sound passed; rest of P2, VNC and kernel
      update not run yet.
- [ ] Confirm on the device: phoc scale (output name `DSI-1` confirmed),
      unlock time with the fixed argon2id cost, wayvnc with phoc,
      and the right device path for `cryptsetup luksChangeKey`.
- [ ] Deferred review items (low risk), see the ledger: proxy variables not passed into the build chroot; Ctrl-C
      while reading secrets may leave terminal echo off; `doctor` sources `fp5.conf` directly; unquoted path in flash
      retry hints; chown of `linux/flutter` generated files after Flutter builds;
      nothing sets `FP5_FLUTTER_VERSION`, so the manifest never has a `flutter:` line (`write_manifest` supports it);
      relative `FP5_CONFIG` is resolved against the repo root (undocumented); username regex locale; colon in repo path breaks `docker -v`;
      `fp5-sdcard` leaves foreign `/media/sdcard` fstab lines; builder images are not pinned to a digest.
- [ ] LUKS `--sector-size 4096` (faster on 4K UFS) not set yet; needs a new image integration run.
- [ ] Kernel 6.18 in the project (2026-12-06): unit tests pass; integration `rootfs` and `image` with 6.18 passed
      (`image` log shows `fp5-dtb-usb: set dr_mode to peripheral`). Not run yet: `build`/`flutter_smoke` with 6.18
      and a new image on the device. The running phone was moved to 6.18 (device files copied, `fp5-phase` again,
      6.12 and `sc7280-support` purged, 2026-12-06). Kernel 7.3 (audio test, 2026-12-07): both 6.18 fixes work
      (`dr_mode` set by the hook, modules in the initramfs, touch and unlock on the screen); the phone runs 7.3 now.
- [ ] USB stops working on 6.18 some minutes after boot (device, 2026-12-06, seen in two boots): `dmesg` shows
      `dwc3-qcom a600000.usb: remote wakeup not configured`, then the UDC stays in `default`, link state `Suspend`,
      `usb0` DOWN; replugging and another Mac port do not help. Not runtime PM (`power/control` is `on`). Rebinding
      `a600000.usb` on `/sys/bus/platform/drivers/dwc3-qcom` and writing `a600000.usb` to the gadget `UDC` brings it
      back. Cause not found yet (guess: the Mac suspends the bus and the gadget cannot wake it). UCSI `PPM init failed`
      happens too, but also in a boot where USB worked.
- [ ] Untested: full phase-2 image build, on-screen keyboard package with `--no-install-recommends`
      (on the device `phosh-osk-stub` came as a dependency of `phosh-core`, 2026-12-06).
- [ ] Low-risk items from the final review: a `%` in the FP5_OUT path breaks ssh `UserKnownHostsFile`; the rsync
      `-e` string relies on rsync honouring quotes (Samba rsync and current Apple openrsync do); the known_hosts entry
      is removed only after `fastboot reboot` succeeds; consider masking unused modem/audio units (qcom-modem-setup,
      q6voiced, rmtfs, tqftpserv) to save boot time and attack surface.
- [x] Audio (goal since 2026-12-07: speaker sound for all apps): done (spec/plan 2026-12-07-audio-speaker). Integration
      `rootfs`/`image` with 7.3 passed. Phone moved with the guide steps; after purging 6.18 and a reboot: `7.3-sc7280`,
      0 `kickoff timeout`, routing `on`, sink `Built-in Audio Pro` default, Firefox sound (user, 2026-12-07).
      Over SSH `amixer` needs sudo (`/dev/snd/*` is `root:audio` 660). PipeWire warns about missing RTKit (harmless so
      far). Ideas: an FP5 UCM profile instead of "pro-audio" (headset/mic later); rtkit if sound crackles.
- [ ] Ideas not started: calls/mic, buffyboard if it reaches Debian.

## 9. Extending this file

- Keep the rules in section 2 strict. Change or remove a rule only when the user says so; note the date and reason.
- Add new verified facts to section 6 (with how they were verified), new tools to section 5, new commands to section 4.
- Move finished items out of section 8; add new open items there.
- Keep the file in simple English and short. Do not put secrets or personal data here.
