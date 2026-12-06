# agentvm-setup

Setup scripts for Kubuntu 26.04 VMs with a passed-through NVIDIA GPU.

## Master scripts (run these)

| Script | Stages, in order |
|---|---|
| `sudo ./agent-vm-setup.sh` | mirror, debloat, flatpak, brave, nvidia, sunshine, autologin, zram, ssd-tuning, node, finalize |
| `sudo ./gaming-vm-setup.sh` | mirror, debloat, flatpak, nvidia, zram, bottles, finalize |

Both reboot at the end (`NO_REBOOT=1` to skip). Skip stages with `SKIP="node ssd-tuning" sudo -E ./agent-vm-setup.sh`.

## Stages (`stages/`, each runnable alone)

| Stage | What it does |
|---|---|
| `mirror.sh` | apt -> University of Waterloo CSC mirror |
| `debloat.sh` | removes snap and Kubuntu bloat (with a safety check), keeps a small tool base, sets the default wallpaper |
| `flatpak.sh` | Flatpak + Flathub |
| `brave.sh` / `bottles.sh` | Brave / Bottles from Flathub |
| `nvidia.sh` | proprietary driver (580), KMS, removes virtio-gpu so only the NVIDIA card drives display, forces a headless output |
| `sunshine.sh` | Sunshine, enabled by default for every graphical session |
| `autologin.sh` | SDDM autologin into Plasma (Wayland), no wallet or screen lock |
| `zram.sh` | removes disk swap, zstd zram swap at 50% of RAM, priority 180 |
| `ssd-tuning.sh` | btrfs/SSD tuning for slow-write cheap disks (`CACHE_TMPFS=1` also puts `~/.cache` on tmpfs) |
| `node.sh` | pnpm + Node LTS for the current user (runs as the user, not root) |
| `finalize.sh` | initramfs + grub rebuild |

Shared helpers live in `lib/common.sh`.

Environment knobs: `TARGET_USER`, `MIRROR`, `NV_VER` (default 580, the last branch with Pascal support), `FORCE_CONNECTOR` (default `DP-1`), `WALLPAPER_URL`, `SUNSHINE_USER` / `SUNSHINE_PASS`.

The scripts blacklist the virtio-gpu driver but cannot detach the virtual video device from inside the guest: they print a red **REMOVE VIDEO NOW!** banner. On the host, shut the VM down and delete its virtual video device (virtio-gpu / "Video Virtio", or similar: QXL, VGA) from the VM config. The VM console then goes black; use SSH or Sunshine.
