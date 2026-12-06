# CLAUDE.md — KloubiX Smartphone OS (`kloubix-smartphone-os`)

Instructions for Claude sessions working on this repository. Read this file fully before you change anything.
Rules marked **MUST** / **NEVER** are strict. Everything else is guidance and may be extended (see "Extending this file").

**Status: work in progress.** Unit tests pass. On the Mac, the integration tests `rootfs`, `image`, `build`
(phase 1) and `flutter_smoke` (phase-3 rootfs, no SDK) passed on 2026-12-06 (logs in `out/*.log`). Phase 1 is
built, flashed and accepted on the FP5 (2026-12-06). Phases 2 and 3 are not tested on the device yet.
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
(Flutter is a must). Calls and audio are **not** goals.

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
  usr/local/sbin/fp5-usb-free-udc  unbind the built-in g_ether (RNDIS) before mobile-usb-gadget (ECM for macOS)
  usr/local/bin/desk            start/stop Phosh, autostart, vnc on|off|status
  usr/share/fp5/packages/       phase*.list
  usr/share/fp5/overlay/phaseN/ config files (sshd, nftables, apt, polkit, phoc.ini, systemd units)
  usr/share/fp5/hooks/phaseN.sh per-phase hook
tests/                   lib.sh (asserts, stubs), run.sh, test_*.sh (unit), integration/test_*.sh (Mac/Docker)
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
- **Kernel:** `sc7280-support` → `linux-image-6.12-sc7280` (default `FP5_KERNEL=6.12`); 6.18 / 7.3 from Mobian
  `staging` (pin priority 100); a staging kernel is installed next to 6.12 and the newest kernel goes into
  boot.img. `qcom-support-common` brings droid-juicer, qcom-phone-utils, rmtfs, mobile-usb-networking (from Mobian
  package metadata, 2026-12-06).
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
  a USB-C/Bluetooth keyboard. postmarketOS was renamed Nura (nura.eco) — not used here.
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

- [ ] Display: msm logs `kickoff timeout` on each frame (command-mode panel); check if Phosh is slow because of it.
- [ ] On-device acceptance checklist in `docs/guide.md`: P1 passed on 2026-12-06 (user report: SSH key-only and no root,
      units, growfs 94G, battery, firewall, Wi-Fi + apt, `fp5-ssh-wlan` on/off, unlock on screen and over SSH with a
      wrong passphrase refused). Unlock time not written down yet. P2, P3, VNC and kernel update not run yet.
- [ ] Confirm on the device: phoc scale (output name `DSI-1` confirmed),
      unlock time with the fixed argon2id cost, GPU rendering for Flutter apps (no llvmpipe), wayvnc with phoc,
      and the right device path for `cryptsetup luksChangeKey`.
- [ ] Deferred review items (low risk), see the ledger: proxy variables not passed into the build chroot; Ctrl-C
      while reading secrets may leave terminal echo off; `doctor` sources `fp5.conf` directly; unquoted path in flash
      retry hints; chown of `linux/flutter` generated files after Flutter builds;
      nothing sets `FP5_FLUTTER_VERSION`, so the manifest never has a `flutter:` line (`write_manifest` supports it);
      relative `FP5_CONFIG` is resolved against the repo root (undocumented); username regex locale; colon in repo path breaks `docker -v`;
      `fp5-sdcard` leaves foreign `/media/sdcard` fstab lines; builder images are not pinned to a digest.
- [ ] LUKS `--sector-size 4096` (faster on 4K UFS) not set yet; needs a new image integration run.
- [ ] Untested: full phase-2 image build, staging kernel 6.18, on-screen keyboard package with
      `--no-install-recommends`.
- [ ] Display errors on 6.12: on the text console msm prints `kickoff timeout`, `wait for commit done returned
      -110/-22`, `intf1 ctl start interrupt wait failed`, `frame done timeout` all the time (205 kickoff timeouts in one
      boot). The bootloader passes `msm_drm.dsi_display0=qcom,mdss_dsi_rm692e5_boe_amoled_cmd` (command-mode panel).
      Probably the panel's "frame done" (TE) signal never arrives. The console text is also upside down (panel mounted
      rotated). Overlay `etc/sysctl.d/90-fp5-console.conf` (`kernel.printk = 3 4 1 3`) keeps them off the console
      (journal only; value applied on the device, 2026-12-06). The blinking console cursor caused the frames:
      with `/sys/class/graphics/fbcon/cursor_blink` = 0 the count fell from 49 to 0 in 30 s (device, 2026-12-06);
      overlay `etc/tmpfiles.d/fp5-fbcon.conf` sets it at boot (after reboot: blink 0, 78 kickoff timeouts in the boot instead of 205). Root cause still open. Staging kernel 7.3.7-1 (device, 2026-12-06, installed by hand next to 6.12): `boot_a` was rebuilt with
      7.3 and its initramfs had msm, panel, dropbear and no DSP firmware, but in the initramfs touch did not work
      (keyboard shown, no input) and the Mac saw no USB device, so the phone could not be unlocked. Do not use 7.3.
      Cause (Mobian package configs compared, 2026-12-06): from 6.18 on, USB (dwc3, dwc3-qcom, PHYs, configfs,
      libcomposite, usb_f_ecm), Type-C (pmic_glink, ptn36502, fsa4480) and touch (goodix_berlin_spi for `goodix,gt9897`,
      spi-geni-qcom, gpi) are modules; 6.12 has them built in. With these modules listed in
      `/usr/share/initramfs-tools/modules.d/fp5-usb-touch` (by hand on the device), staging kernel 6.18.67-1 booted:
      unl0kr keyboard and touch work, system `running`, all remoteprocs running, battery read, Wi-Fi connected, no zap
      error. Phosh is smooth: in 20 s of swiping 1209 frames done (about 60/s), 1360 TE interrupts, 0 kickoff timeouts in
      the whole boot (6.12: 16 frames in 20 s). Not yet in the project; USB unlock and USB network on 6.18 not yet checked.
- [ ] Low-risk items from the final review: a `%` in the FP5_OUT path breaks ssh `UserKnownHostsFile`; the rsync
      `-e` string relies on rsync honouring quotes (Samba rsync and current Apple openrsync do); the known_hosts entry
      is removed only after `fastboot reboot` succeeds; consider masking unused modem/audio units (qcom-modem-setup,
      q6voiced, rmtfs, tqftpserv) to save boot time and attack surface.
- [ ] Ideas not started: calls/audio (explicitly not a goal so far), buffyboard if it reaches Debian.

## 9. Extending this file

- Keep the rules in section 2 strict. Change or remove a rule only when the user says so; note the date and reason.
- Add new verified facts to section 6 (with how they were verified), new tools to section 5, new commands to section 4.
- Move finished items out of section 8; add new open items there.
- Keep the file in simple English and short. Do not put secrets or personal data here.
