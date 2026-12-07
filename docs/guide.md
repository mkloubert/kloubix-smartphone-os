# KloubiX Smartphone OS: user guide

This guide for KloubiX Smartphone OS (`kloubix-smartphone-os`) shows how to put a small, encrypted Debian (Mobian kernel) on a Fairphone 5. You work on a Mac. There are three phases:

- Phase 1: console, Wi-Fi and apt.
- Phase 2: the Phosh desktop. You switch it on and off with `desk`.
- Phase 3: Flutter apps.

## Contents

1. [Requirements](#1-requirements)
2. [Prepare the phone](#2-prepare-the-phone)
3. [Set up the project](#3-set-up-the-project)
4. [Phase 1: console, Wi-Fi, apt](#4-phase-1-console-wi-fi-apt)
5. [Phase 2 and 3](#5-phase-2-and-3)
6. [The desk commands and input](#6-the-desk-commands-and-input)
7. [Flutter apps](#7-flutter-apps)
8. [Updates, rescue, SSH over Wi-Fi, SD card](#8-updates-rescue-ssh-over-wi-fi-sd-card)
9. [Residual risk: unlocked bootloader](#9-residual-risk-unlocked-bootloader)
10. [Back to Android](#10-back-to-android)
11. [Troubleshooting](#11-troubleshooting)
12. [Acceptance checklist](#12-acceptance-checklist)

## 1. Requirements

1. Install Docker Desktop on the Mac.
   - Give it at least 4 CPUs (the image integration test checks threads).
   - Keep at least 20 GB of free disk space.
   - HTTP proxies do not work inside the build chroot.
2. Install the Android tools:

```sh
brew install android-platform-tools
```

3. You need an SSH key (default: `~/.ssh/id_ed25519.pub`).

Some facts about the build:

- The builder image is rebuilt by `./fp5` when its files change. To force it:

```sh
./fp5 build --phase 1 --rebuild-builder
```

- The `fp5-flutter` image is rebuilt when its own files or the channel change. After a forced base rebuild, remove it so it is built again on the new base:

```sh
docker rmi fp5-flutter:latest
```

- The builder images are not pinned to a digest, so packages are always current. The manifest file next to each image lists every installed package version.

## 2. Prepare the phone

WARNING: Unlocking the bootloader erases all data on the phone. Make a backup first.

1. Back up your Android data (photos, chats, files). Everything will be lost.
2. Ask Fairphone for an unlock code. You need IMEI 1 and the serial number of the phone. The official reference is "How to unlock or lock your Fairphone's bootloader": https://support.fairphone.com/hc/en-us/articles/10492476238865
3. On the phone, open Settings, About phone, and tap "Build number" seven times. This shows the developer options.
4. In the developer options, switch on "OEM unlocking". Type the code from Fairphone on the phone when it asks. The phone may also ask for your screen-lock PIN. USB debugging is not needed.
5. Switch the phone off. Hold power + volume down. The phone starts in fastboot mode.
6. Connect it to the Mac with USB and run the unlock command.

```sh
fastboot flashing unlock
```

The phone only asks you to confirm with the volume keys and the power key. Then it erases itself and restarts.

7. Optional check (back in fastboot mode). It shows "Device unlocked: true":

```sh
fastboot oem device-info
```

Do NOT run `fastboot flashing unlock_critical` for this Linux install. (For going back to Android, follow Fairphone's own restore guide.)

WARNING: Never lock the bootloader (`fastboot flashing lock`) while Linux is installed. The phone may not start again. Lock it only after the official Android is installed and has booted once.

## 3. Set up the project

1. Copy the example config and edit it. `FP5_USER` is required. The public key file in `FP5_SSH_PUBKEY_FILE` must exist. Create one with `ssh-keygen -t ed25519` if needed. Use the public key (the file that ends in `.pub`). `./fp5` refuses a private key.

```sh
cp config/fp5.conf.example fp5.conf
```

Main settings (defaults in `config/fp5.conf.example`):

- `FP5_USER`: user name on the phone (required).
- `FP5_SSH_PUBKEY_FILE`: your public SSH key (default `~/.ssh/id_ed25519.pub`).
- `FP5_HOSTNAME`: host name of the phone (default `fp5`).
- `FP5_KERNEL`: 7.3 (default, from Mobian staging, speaker sound), 6.18 (no speaker) or 6.12 (no speaker). With 6.12 the screen is very slow: every frame waits for a display timeout (measured on the device). Only this one kernel is installed.
- `FP5_IMAGE_SIZE` (default `6G`) and `FP5_OUT` (default `./out`).
- `FP5_LOCALE` (default `de_DE.UTF-8`), `FP5_TIMEZONE` (default `Europe/Berlin`) and `FP5_KEYMAP` (default `de`). Change them if you are not in Germany.
- `FP5_FLUTTER_CHANNEL`: Flutter channel (default `stable`).
- `FP5_HOST`: address of the phone on the USB network (default `10.66.0.1`). `FP5_HOST` in the environment wins over `fp5.conf`. Example for Wi-Fi (needs `fp5-ssh-wlan on` on the phone): `FP5_HOST=192.168.1.16 ./fp5 flutter-deploy examples/fp5_demo`. `./fp5 unlock` still needs USB.
- `FP5_VNC_LOCAL_PORT`: local port for the VNC tunnel (default `5901`).

2. Check your Mac:

```sh
./fp5 doctor
```

Fix everything it reports before you continue.

## 4. Phase 1: console, Wi-Fi, apt

About the encryption:

- The whole root file system is LUKS2 (aes-xts-plain64, 512-bit key, argon2id).
- The unlock cost is fixed at build time: 256 MiB memory, 4 threads, 4 iterations. It does not depend on the build machine.
- Expect about 1 to 3 seconds to unlock on the phone. This is an estimate. You confirm it in the acceptance checklist.
- WARNING: The passphrase cannot be recovered. If you lose it, you lose all data on the phone.

Steps:

1. Build the image. The command asks you for secrets:
   - the disk passphrase (asked twice, at least 8 characters),
   - the user password (asked twice, at least 8 characters). Your user is in the group `sudo`, so this is also the sudo password,
   - the Wi-Fi password, only if you use `--wifi-ssid`. It is asked once. It must have 8 to 63 characters, or exactly 64 hex characters.

   Tip: choose a passphrase that is easy to type on the unl0kr on-screen keyboard.

```sh
./fp5 build --phase 1
```

   With a Wi-Fi name:

```sh
./fp5 build --phase 1 --wifi-ssid "MyWifi"
```

   You press Ctrl-C to stop a build. The first Ctrl-C stops the container cleanly. The second one kills it hard.

2. At the end, the build prints the image files and the next step, for example `./fp5 flash fp5-phase1-<date>`. The files are in `out/`. Use the prefix exactly as the build prints it.
3. Switch the phone off. Hold power + volume down to enter fastboot mode. Connect USB.
4. Flash the image. Use exactly one phone in fastboot (or set `ANDROID_SERIAL`).

WARNING: Flashing erases all data on the phone. The command checks for product FP5 and an unlocked bootloader. It asks you to type `FP5`.

```sh
./fp5 flash <prefix>
```

   If a step fails, the phone stays in fastboot. It is safe to run the same command again.

5. First boot: the phone asks for the passphrase. You can type it in two ways. The first answer wins.
   - On the phone: unl0kr shows an on-screen keyboard. Type the passphrase and tap Enter. The keyboard comes a few seconds after the first kernel messages, when the display driver is ready.
   - From the Mac over the USB cable. Keep the phone connected. After a few seconds the phone makes a USB network, and the Mac gets an address from it. Then run:

```sh
./fp5 unlock
```

   Type the passphrase when `Please unlock disk root` appears. It is not shown while you type. It goes over the encrypted SSH connection.
   Then droid-juicer copies firmware from the Android partitions and the phone reboots. Unlock again after each reboot. On the first boot, the root file system also grows to the full userdata size. After that, Wi-Fi, the battery status and sound work: `fp5-dsp-start.service` starts the audio DSP after each boot.
   After a kernel update or any other new initramfs, the boot partition is written again by itself. You do not need to do anything.
6. Connect from the Mac over the USB network:

```sh
./fp5 ssh
```

   SSH accepts keys only. There is no password login.
   `./fp5` keeps the host key of the phone in its own file `known_hosts` in the `FP5_OUT` folder (default `out/known_hosts`), not in `~/.ssh/known_hosts`. Each new image makes new host keys. So a full `./fp5 flash <prefix>` removes the old entries for `FP5_HOST` (port 22 and port 2222 of `./fp5 unlock`). The next connection then accepts the new key.

7. Connect the phone to Wi-Fi (on the phone):

```sh
nmtui
```

8. Check apt:

```sh
sudo apt update && sudo apt install htop
```

## 5. Phase 2 and 3

You have two ways to get the next phase.

Way A: on the phone (needs Wi-Fi). Phase 3 includes phase 2.

```sh
sudo apt update
sudo fp5-phase 2
sudo fp5-phase 3
```

For the Flutter SDK on the phone itself (clones Flutter into `~/flutter`):

```sh
sudo fp5-phase 3 --with-sdk
```

Way B: build a new image and flash it. WARNING: this erases the phone again. Enter fastboot mode again (power + volume down) before you flash. The build asks for a new passphrase and a new password.

```sh
./fp5 build --phase 2
./fp5 flash <prefix>
```

Use `--phase 3` for phase 3.

Running `sudo fp5-phase N` again is allowed. Note what it does:

- It runs the hooks again. The phase 1 hook makes the console the default, and the phase 2 hook disables `phosh.service`. So `desk enable-autostart` is reset. The hooks print an `INFO` line when this happens. Run `desk enable-autostart` again if you want it.
- It copies the overlay files again. Your own changes to these files are lost, for example `/etc/nftables.conf` and `/etc/ssh/sshd_config.d/10-fp5.conf`. Save your changes first and add them again afterwards.

## 6. The desk commands and input

Run these on the phone as your normal user. Start, stop and restart need no sudo. The autostart commands use sudo themselves.

```sh
desk start
desk stop
desk restart
desk status
desk enable-autostart
desk disable-autostart
```

- `desk start` starts Phosh. `desk stop` goes back to the console. `desk stop` also works from a terminal inside Phosh.
- Run `desk restart` over SSH or on the console, not inside Phosh.
- Remote screen on the phone: `desk vnc on`, `desk vnc off`, `desk vnc status`. Run it as the normal user, not with sudo.

Remote screen from the Mac:

```sh
./fp5 vnc
```

- It opens a tunnel on `127.0.0.1` (local port `FP5_VNC_LOCAL_PORT`, default 5901). wayvnc on the phone listens only on `127.0.0.1:5900`.
- There is no VNC password. It is safe only because of the SSH tunnel.
- Stop it with Ctrl-C. Use `./fp5 vnc --no-open` if you do not want it to open a viewer.
- If macOS Screen Sharing refuses, use RealVNC Viewer or TigerVNC.

Input on the phone:

- On the console, `buffyboard` is not in Debian/Mobian trixie (checked on 2026-12-06). Use SSH over USB, or a Bluetooth keyboard. A USB keyboard on the phone's USB-C port does not work: the port only works as a USB device (see section 8, "Kernel 6.18 and USB").
- In the desktop, Phosh has an on-screen keyboard.
- If the screen scale is wrong, find the output name. Install `wlr-randr` with `sudo apt install wlr-randr`, or look in the phoc log (`journalctl -b -u phosh`). If the name is not `DSI-1`, change `phoc.ini`.

## 7. Flutter apps

You need phase 3 on the phone (it installs rsync).

```sh
./fp5 flutter-deploy <project-dir>
./fp5 flutter-deploy <project-dir> --no-run
```

- The app is built for arm64 in Docker and copied to the phone. It shows up in Phosh. There is no autostart.
- A demo and test app is in `examples/fp5_demo` (frames per second, multi-touch, on-screen keyboard, GPU info). See its `README.md` for the one-time `flutter create` step.
- Put a file `fp5-deps.txt` in your project. It lists Debian packages the app needs. One package per line. Lines that start with `#` are comments. Names with an architecture like `pkg:arm64` are not supported.
- The pub cache is in the Docker volume `fp5-pub-cache`. To free space:

```sh
docker volume rm fp5-pub-cache
```

## 8. Updates, rescue, SSH over Wi-Fi, SD card

Updates (on the phone):

```sh
sudo apt update && sudo apt full-upgrade
```

A kernel update rewrites the boot partition through the Mobian hook. You see the log line `I: writing boot image`.

Kernel 6.18 and USB:

- With kernel 6.18 the USB controller only works as a USB device if the device tree says `dr_mode = "peripheral"`. The FP5 device tree says `otg`. Then the Mac sees nothing over USB.
- `/usr/local/sbin/fp5-dtb-usb` changes this value in `/usr/lib/linux-image-<version>/qcom/qcm6490-fairphone-fp5.dtb`. The kernel hook `/etc/kernel/postinst.d/fp5-dtb-usb` runs it after each kernel update, before the boot partition is written. You see the line `fp5-dtb-usb: set dr_mode to peripheral`.
- `sudo dpkg --verify` reports this DTB file as changed. This is expected.
- The cost: the USB-C port cannot be a USB host. A USB keyboard or USB stick on the phone does not work. Bluetooth keyboards work.
- Kernel 6.18 also has USB, touch and USB-C drivers as modules. The list `/usr/share/initramfs-tools/modules.d/fp5-usb-touch` puts them into the initramfs. Without it there is no touch and no USB at the unlock screen.

Move a phone from kernel 6.12 to 6.18 (no new image needed):

1. Copy the new `device/` files to the phone. The phone only has the files of its own image. On the Mac, in the repo folder:

```sh
COPYFILE_DISABLE=1 tar -C device -czf - usr | ./fp5 ssh 'cat > /tmp/fp5-device.tgz'
```

2. On the phone (`./fp5 ssh`), unpack them and apply the same phase again (new package list, module list, kernel hook):

```sh
sudo tar -C / --no-same-owner --no-overwrite-dir -xzf /tmp/fp5-device.tgz && rm /tmp/fp5-device.tgz
sudo fp5-phase "$(cat /etc/fp5-phase)"
ls -l /etc/kernel/postinst.d/fp5-dtb-usb /usr/share/initramfs-tools/modules.d/fp5-usb-touch
```

tar may print `Ignoring unknown extended header keyword` lines (extended attributes from macOS or Docker). They are harmless.

Both files must exist. If not, stop here: the new kernel would boot without touch and USB.

3. Install kernel 6.18 (still on the phone):

```sh
printf 'Types: deb\nURIs: https://repo.mobian.org/\nSuites: staging\nComponents: main non-free-firmware\nSigned-By: /usr/share/keyrings/mobian-archive-keyring.gpg\n' \
  | sudo tee /etc/apt/sources.list.d/mobian-staging.sources > /dev/null
printf 'Package: *\nPin: release n=staging\nPin-Priority: 100\n' | sudo tee /etc/apt/preferences.d/mobian-staging > /dev/null
sudo apt update
sudo apt install --no-install-recommends linux-image-6.18-sc7280
```

4. Check the boot partition. It must have 6.18 and `peripheral`:

```sh
cd /tmp && rm -rf bi && sudo unpack_bootimg --boot_img /dev/disk/by-partlabel/boot_a --out bi > /dev/null
sudo sh -c 'zcat -f bi/kernel | grep -a -o -m1 "Linux version [^ ]*"'
sudo fdtget -t s bi/dtb /soc@0/usb@a600000 dr_mode
```

5. Restart and unlock with `./fp5 unlock` (this tests USB). Check `uname -r` shows `6.18-sc7280`.

6. Only then remove 6.12 (not while it is the running kernel). A later 6.12 update would write 6.12 into the boot partition again:

```sh
sudo apt purge sc7280-support linux-image-6.12-sc7280
```

If the phone does not start after step 5, unlock on the screen or flash the boot image of your build (`./fp5 flash --boot-only <prefix>.boot.img`). 6.12 is still installed at that point.

Sound:

- Only kernel 7.3 has the drivers for the two speaker amplifiers (AW88261). With 6.18 or 6.12 there is no speaker sound.
- The amplifiers need the firmware `aw88261_acf.bin`. droid-juicer copies it from the Android vendor partition (there it is `aw882xx_acf.bin`) on the first boot, with the other firmware. The phase 1 hook installs our droid-juicer list for the FP5 in place of Mobian's (`dpkg-divert`; Mobian's file stays as `fairphone,fp5.toml.mobian`).
- Phase 2 installs PipeWire. A WirePlumber rule (`/etc/wireplumber/wireplumber.conf.d/51-fp5-audio.conf`) starts the sound card with the profile "Pro Audio". A udev rule runs `fp5-audio-route` when the card appears: it turns on the routing to the amplifiers.
- The top speaker (earpiece) and the bottom speaker always play together. The volume in Phosh is a software volume.
- Not supported: microphone, calls, headphones (the USB-C port is USB device only).

Move a phone to kernel 7.3 with sound (no new image needed; the phone has phase 2):

1. Copy the new `device/` files to the phone and apply the phase again, like steps 1 and 2 of the move to 6.18 above. `fp5-phase` installs the droid-juicer list, PipeWire and the rules.
2. Check the amplifier firmware. droid-juicer runs by itself only on the first boot of an image. Run it by hand only if the file is missing, and before step 3: it writes the boot partition for the running kernel.

```sh
ls /lib/firmware/updates/qcom/qcm6490/fairphone5/aw88261_acf.bin || sudo droid-juicer
```

3. Install kernel 7.3 like step 3 of the move to 6.18 (the staging source is already there): `sudo apt install --no-install-recommends linux-image-7.3-sc7280`. Check the boot partition like step 4 (it must show `7.3-sc7280` and `peripheral`).
4. Restart and unlock. Check `uname -r` shows `7.3-sc7280`. Then remove 6.18: `sudo apt purge linux-image-6.18-sc7280`.
5. Check the sound: `wpctl status` shows `Built-in Audio Pro` with a `*`, and `pw-play /usr/share/sounds/alsa/Front_Center.wav` is audible.

If you tested sound by hand before, remove the test files: `sudo rm -f /usr/share/droid-juicer/configs/fp5-audio-test.toml` and `rm -f ~/.config/wireplumber/wireplumber.conf.d/51-fp5-test.conf`.

Rescue:

- Fastboot mode (power + volume down) is always available.
- Write only the boot partition again (it asks you to type `BOOT`):

```sh
./fp5 flash --boot-only <prefix>.boot.img
```

- The `.boot.img` for `--boot-only` must come from the same build as the flashed rootfs. Its initramfs knows the LUKS UUID of that build. A boot image of another build cannot open the encrypted data.
- After kernel updates on the phone, this boot image may be older than the kernel modules on the phone. Then some drivers (for example Wi-Fi) may not load. Use it only to start the phone. Then reinstall the kernel package (for example `sudo apt install --reinstall linux-image-6.18-sc7280`), so the Mobian hook writes a matching boot partition (not yet tested on the device).
- `./fp5 flash` writes the boot partition of the active slot only. If the phone does not boot, flash again with `./fp5 flash --boot-only <prefix>.boot.img` or the full `./fp5 flash <prefix>`. Do not switch slots: the other slot has Android's boot image, which cannot open the encrypted data.
- WARNING: Never lock the bootloader (`fastboot flashing lock`) while Linux is installed.

- `./fp5 restore-android` prints the way back to Android (see section 10).

SSH over Wi-Fi is off by default. On the phone:

```sh
sudo fp5-ssh-wlan on
sudo fp5-ssh-wlan off
sudo fp5-ssh-wlan status
```

Encrypted SD card (optional):

WARNING: `fp5-sdcard encrypt` ERASES the whole card. You must type `ERASE` to continue. Back up the card first.

```sh
sudo fp5-sdcard status
sudo fp5-sdcard encrypt
```

- You must set a backup passphrase.
- A key file unlocks the card at boot. After a reboot it is mounted at `/media/sdcard` with no extra prompt.
- The mount uses `nofail`, so the phone also boots without a card.

## 9. Residual risk: unlocked bootloader

What is protected:

- Your data on a switched-off or locked phone (LUKS2 full encryption).
- The network access (all incoming connections are closed).

What is NOT protected: the bootloader stays unlocked. A person with physical access to the phone can write a changed `boot.img` or initramfs and steal your passphrase. Locking it again with your own AVB keys is not planned, because it can make the phone unusable.

SSH works only over the USB network by default. You open it for Wi-Fi on purpose with `fp5-ssh-wlan`.

Unlock over SSH (`./fp5 unlock`): while the phone waits for the passphrase, a small SSH server (dropbear) runs in the initramfs. It listens on port 2222. It is reachable only over the USB cable, because the initramfs starts no other network (no Wi-Fi). It accepts only your SSH key as user `root`. Password logins and port forwarding are off. Before the disk is unlocked, this shell cannot see your data. The SSH host key of the initramfs is stored unencrypted in the `boot` partition. A person with the phone could read it and pretend to be your phone. This adds no new risk, because with an unlocked bootloader such a person can also flash a changed `boot.img`. Never type your passphrase if `./fp5 unlock` warns that the host key has changed, unless you have just flashed.

Passwords: Mobian's PAM settings allow passwords with only 4 characters (for numeric PINs on the lock screen). So a password you set later with `passwd` may be very short. Your password is also the password for `sudo`. Choose a strong one.

## 10. Back to Android

1. Run:

```sh
./fp5 restore-android
```

2. It shows the steps. It writes nothing to the phone. In short: get the official Fairphone 5 factory image (start at https://support.fairphone.com), boot the phone into fastboot mode, run the flash script from the package, and let Android start once.
3. Lock the bootloader only after Android has booted once (optional).

WARNING: Never lock the bootloader while Linux is installed.

## 11. Troubleshooting

- Build says a device-mapper device `root` already exists. A build was killed hard. Restart Docker Desktop (or run the command the error prints), then build again.
- Ctrl-C during `./fp5 build`: the first press stops the container cleanly. The second kills it hard (see above).
- The phone does not start after flashing:
  1. Hold power + volume down. Fastboot is still there.
  2. Flash again with `./fp5 flash <prefix>`, or only the boot partition with `./fp5 flash --boot-only <prefix>.boot.img`.
  3. Do not switch slots. The other slot has Android's boot image, which cannot open the encrypted data.
  4. As a last step: `./fp5 restore-android`.
- `./fp5 flash` finds no device or several devices: connect only one phone, or set `ANDROID_SERIAL`.
- `./fp5 vnc` says wayvnc stopped: on the phone, run:

```sh
journalctl --user -u fp5-wayvnc
```

- `./fp5 ssh` says `REMOTE HOST IDENTIFICATION HAS CHANGED`: the phone has new host keys, but the old entry was not removed (for example after flashing with plain fastboot). If you are sure it is your phone, run `ssh-keygen -R 10.66.0.1 -f out/known_hosts` (use your `FP5_HOST` and `FP5_OUT`).
- `./fp5 ssh` says `Network is unreachable` right after the unlock: the system is still starting, and the Mac sets up the USB network again. Wait about one minute and try again.
- `./fp5 unlock` fails:
  1. Wait about 30 seconds after the phone starts. Then try again.
  2. If the Mac shows no USB device from the phone at all, the initramfs may contain the DSP firmware (with it, USB does not start). The hook `fp5-no-dsp-firmware` removes it. On the phone, check with `sudo lsinitramfs /boot/initrd.img-* | grep fairphone5` (no output is right).
  3. Check that the Mac has a new network device with an address from `10.66.0.10` to `10.66.0.20` (System Settings, Network).
  4. `./fp5 unlock --shell` opens a shell in the initramfs. The log of the USB network is in `/run/fp5-usbnet.log`.
  5. `Connection refused` after the unlock is normal: the initramfs is gone and the system starts. Use `./fp5 ssh`.
- `./fp5 flutter-deploy` says rsync is missing on the phone: run `sudo fp5-phase 3` on the phone.
- No sound from the speaker. Check in this order:
  1. `uname -r` must be `7.3-sc7280` (6.18 and 6.12 have no speaker drivers).
  2. `cat /proc/asound/cards` must show `Fairphone 5`.
  3. `find /lib/firmware -iname 'aw88261*'` must find the firmware. If not: `sudo droid-juicer`, then restart (droid-juicer writes the boot partition for the running kernel, so run it only when 7.3 is running).
  4. `sudo amixer -c 0 cget name='QUIN_MI2S_RX Audio Mixer MultiMedia1'` must end with `values=on` (over SSH, `amixer` needs `sudo`: `/dev/snd/*` belongs to group `audio`). Use the card number from `/proc/asound/cards` if it is not `0`. If not: `sudo fp5-audio-route`.
  5. `wpctl status` must show `Built-in Audio Pro` with a `*`. If you see only `Dummy Output`: the WirePlumber rule is missing. Apply your phase again (`sudo fp5-phase "$(cat /etc/fp5-phase)"`), then `systemctl --user restart wireplumber`.
- macOS Screen Sharing refuses the VNC connection: use RealVNC Viewer or TigerVNC.

## 12. Acceptance checklist

Do this on the phone. Tick each item.

- [ ] P1: `./fp5 unlock` unlocks the phone over USB. A wrong passphrase is refused. `./fp5 unlock --shell` opens a shell.
- [ ] P1: unl0kr appears and unlocks with the passphrase. After the firmware reboots on the first boot, it asks again and unlocks. A wrong passphrase is refused.
- [ ] Unlock time with the passphrase is acceptable (write down the seconds: ____).
- [ ] P1: `./fp5 ssh` over USB works. A password login over SSH is refused.
- [ ] P1: `cat /sys/class/power_supply/qcom-battmgr-bat/capacity` shows the battery level. `systemctl --failed` shows no failed units.
- [ ] P1: `nmtui` connects to Wi-Fi. `sudo apt update && sudo apt install htop` works.
- [ ] P1: From another computer in the Wi-Fi, `nc -zv <ip> 22` is closed. After `sudo fp5-ssh-wlan on` the port is open.
- [ ] P1: After the first boot, `systemctl list-unit-files --state=enabled` shows only expected units (no systemd-networkd, no phosh.service unless autostart is on).
- [ ] P1: `df -h /` shows the full userdata size after the first boot (growfs).
- [ ] P2: `desk start` shows Phosh. Touch and the on-screen keyboard work. The scale is readable (`wlr-randr` or `journalctl -b -u phosh` gives the output name; if it is not `DSI-1`, change `phoc.ini`). `desk stop` goes back to the console.
- [ ] P2: `systemd-analyze verify` shows no errors for `fp5-desk-stop.service` and `fp5-firstboot.service`. `desk stop` works from a terminal inside Phosh (polkit rule).
- [ ] P1 (optional): `sudo fp5-sdcard encrypt` encrypts an inserted SD card. After a reboot it is mounted at `/media/sdcard` with no extra prompt. The phone also boots without a card.
- [ ] P2: Firefox plays sound from the speaker (kernel 7.3). After a restart there is still sound, and `sudo dmesg | grep -ciE 'kickoff timeout'` shows 0.
- [ ] P2: `./fp5 vnc` shows the Phosh screen on the Mac. Mouse clicks and keyboard input work. From another device in the Wi-Fi, port 5900 is closed.
- [ ] P2: `./fp5 vnc`: after closing with Ctrl-C, `desk vnc status` on the phone says `off`.
- [ ] P3: `./fp5 flutter-deploy <app>` installs the app. It starts from Phosh, renders with the GPU (no `llvmpipe` in the `flutter` logs) and reacts to touch.
- [ ] Update: `sudo apt full-upgrade` with a kernel update rewrites `boot` (log `I: writing boot image`), and the phone boots afterwards.

Licensed under AGPL-3.0-or-later. See LICENSE.
