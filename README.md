# agentvm-setup

Setup scripts for Kubuntu 26.04 VMs with a passed-through NVIDIA GPU.

## Master scripts (run these)

Run them as your normal user, **without** `sudo`. They ask for your password once and use it only for the system steps;
flatpaks (`--user`), user services and Plasma settings are set up as you.

| Script | Stages, in order |
|---|---|
| `./agent-vm-setup.sh` | mirror, debloat, flatpak, brave, nvidia, sunshine, autologin, clock24, zram, ssd-tuning, node, finalize |
| `./gaming-vm-setup.sh` | mirror, debloat, flatpak, nvidia, sunshine, autologin, clock24, zram, diskswap, bottles, finalize |

If a run stops midway, run the same command again: every stage is safe to repeat, and a half-configured `dpkg` is repaired first.

Both reboot at the end (`NO_REBOOT=1` to skip). Skip stages with `SKIP="node ssd-tuning" ./agent-vm-setup.sh`.

## Stages (`stages/`, each runnable alone)

`flatpak`, `brave`, `bottles`, `sunshine`, `autologin`, `clock24`, `node` and `deepseek-harness` run as your user; the others with `sudo`.

| Stage | What it does |
|---|---|
| `mirror.sh` | apt -> University of Waterloo CSC mirror |
| `debloat.sh` | removes snap and Kubuntu bloat (with a safety check), keeps a small tool base, sets the default wallpaper |
| `flatpak.sh` | Flatpak + Flathub |
| `brave.sh` / `bottles.sh` | Brave / Bottles from Flathub |
| `nvidia.sh` | proprietary driver (580), KMS, removes virtio-gpu so only the NVIDIA card drives display (expects a dummy plug / monitor on the GPU) |
| `sunshine.sh` | Sunshine, enabled by default for every graphical session; restarted if it starts without opening a port |
| `autologin.sh` | SDDM autologin into Plasma (Wayland), no wallet or screen lock |
| `clock24.sh` | 24-hour clock system-wide and in Plasma (`TIME_LOCALE`, default en_GB.UTF-8) |
| `zram.sh` | removes disk swap, zstd zram swap at 50% of RAM, priority 180 |
| `diskswap.sh` | 2 GB disk swapfile at priority 10, below zram (180), so it only fills once zram is full; gaming master only (`SWAP_SIZE`, `SWAP_PRIO`) |
| `ssd-tuning.sh` | btrfs/SSD tuning for slow-write cheap disks (`CACHE_TMPFS=1` also puts `~/.cache` on tmpfs) |
| `node.sh` | pnpm + Node LTS for the current user |
| `deepseek-harness.sh` | [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness): `pnpm add -g @deepseek-ai/dsh`, plus a systemd **user** service `dsh-web` (profile `web`, `127.0.0.1:3080`), lingering so it starts at boot. Standalone: not part of either master. also installs the [dsh-remote](https://github.com/anthony1x6000/dsh-remote) plugin (Tailscale access). `DSH_TAG`, `DSH_HOST`, `DSH_PORT`, `DSH_REMOTE_SPEC` (empty = skip) |
| `finalize.sh` | initramfs + grub rebuild |

Shared helpers live in `lib/common.sh`.

Environment knobs: `TARGET_USER`, `MIRROR`, `NV_VER` (default 580, the last branch with Pascal support), `FORCE_CONNECTOR` (default empty; only for a GPU with nothing plugged in, e.g. `DP-1`), `WALLPAPER_URL`, `SUNSHINE_USER` / `SUNSHINE_PASS`.

The scripts blacklist the virtio-gpu driver but cannot detach the virtual video device from inside the guest: they print a red **REMOVE VIDEO NOW!** banner. On the host, shut the VM down and delete its virtual video device (virtio-gpu / "Video Virtio", or similar: QXL, VGA) from the VM config. The VM console then goes black; use SSH or Sunshine.

## Headless streaming notes

- **Sunshine capture** goes through the KDE portal, whose first-use permission dialog can't be clicked on a headless box. `sunshine.sh` installs a systemd drop-in that pre-authorizes Sunshine in the portal permission store on every start. (KMS capture doesn't work: the NVIDIA driver reports the output as 0x0.)
- **Firmware framebuffer**: `nvidia.sh` adds `initcall_blacklist=sysfb_init` so the EFI framebuffer never becomes `card0`; otherwise Sunshine's NVENC picks it and fails ("card0 is not a CUDA device").
- **Resolution**: use a dummy plug (or monitor) on the GPU. Its EDID gives the driver real modes, so 1080p and up work. Don't force a connector when a plug is present: a fake output has no EDID, the driver rejects anything above ~1366 wide, and picking a bigger mode freezes kwin (`GL_FRAMEBUFFER_INCOMPLETE_ATTACHMENT`). `FORCE_CONNECTOR` exists only for plug-less machines and is capped at 1280x720.
- **First-boot apt**: scripts wait for the first-boot `unattended-upgrade` to finish (it holds the dpkg lock and replaces core binaries).
- **First run**: open `https://localhost:47990` (e.g. `ssh -L 47990:localhost:47990 host`) and set the Sunshine username/password.

## DeepSeek Harness notes

- Installed from npm (`@deepseek-ai/dsh`, the same code as the repo): the repo root is a private pnpm workspace, so `pnpm add -g <git url>` yields no `dsh` binary.
- Needs: Node >= 24 (the `node` stage), `bubblewrap` (command sandbox), `git`, ripgrep (bundled).
- Two upstream packaging gaps the stage works around: pnpm blocks the install scripts of `node-pty`, `koffi`, `protobufjs` and `dsh-subprocess-local` unless allowed (`--allow-build`), and several `dsh-*` packages import `zod` without declaring it, so the default pnpm layout makes `dsh web` start but fail to activate plugins. `--config.node-linker=hoisted` fixes the second.
- Login URL with its per-start token: `journalctl --user -u dsh-web | grep token=`. It listens on loopback only; use `ssh -L 3080:localhost:3080 host`.
- **dsh-remote** (serve the GUI on your tailnet) is added to the `web` profile with `dsh plugin --profile web add`. The stage also runs `tailscale set --operator=<user>` when Tailscale is up, so the plugin can fetch the trusted HTTPS cert. The tailnet URL is in the journal: `journalctl --user -u dsh-web | grep dsh-remote`. Install Tailscale yourself first; without it the plugin stays idle.
- The default tag is `latest` (0.2.2-rc.5), not `alpha`: dsh 0.2.3-alpha.4 removed `connection.authenticatedUrl`, which dsh-remote calls, so on alpha.4 it can't announce URLs.
