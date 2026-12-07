#!/usr/bin/env bash
# NVIDIA passthrough GPU: proprietary driver, KMS, evict virtio-gpu so only NVIDIA drives display,
# and force a "connected" output (a VM has no monitor attached).
# Needs `finalize.sh` afterwards (initramfs + grub). Ubuntu: no MOK signing needed.
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_root
NV_VER="${NV_VER:-580}"                    # Quadro P1000 (Pascal) -> 580 is the newest branch that supports it
FORCE_CONNECTOR="${FORCE_CONNECTOR:-DP-1}" # connector to force-enable on the NVIDIA card

log "NVIDIA proprietary driver $NV_VER"
apt-get update
# Secure Boot: use Canonical's prebuilt, *signed* modules (no MOK enrollment needed).
# apt otherwise falls back to DKMS, whose unsigned modules the kernel rejects ("Key was rejected by service").
kver="$(uname -r)"
signed=("linux-modules-nvidia-$NV_VER-$kver" "linux-signatures-nvidia-$kver")
if apt-cache show "${signed[0]}" >/dev/null 2>&1; then
  "${APT[@]}" install "${signed[@]}" "linux-modules-nvidia-$NV_VER-generic"   # -generic meta keeps future kernels covered
elif mokutil --sb-state 2>/dev/null | grep -qi enabled; then
  echo "ABORT: Secure Boot is on and no signed NVIDIA modules exist for kernel $kver."
  echo "       Boot a kernel that has them, or disable Secure Boot in the VM firmware."; exit 1
fi
pkgs=("nvidia-driver-$NV_VER")
apt-cache show "libnvidia-encode-$NV_VER" >/dev/null 2>&1 && pkgs+=("libnvidia-encode-$NV_VER")
apt-cache show "libnvidia-fbc1-$NV_VER"   >/dev/null 2>&1 && pkgs+=("libnvidia-fbc1-$NV_VER")
"${APT[@]}" install "${pkgs[@]}"
# Drop the DKMS builder (it makes unsigned modules). Keep nvidia-kernel-source: nvidia-driver-$NV_VER depends
# on it, and purging it would remove the driver metapackage and leave its libs open to autoremove.
installed "nvidia-dkms-$NV_VER" && "${APT[@]}" purge "nvidia-dkms-$NV_VER"
depmod -a
# Wayland/KMS: modesetting + fbdev are mandatory for kwin + Sunshine KMS capture
cat > /etc/modprobe.d/nvidia-kms.conf <<'EOF2'
options nvidia-drm modeset=1 fbdev=1
options nvidia NVreg_PreserveVideoMemoryAllocations=1
EOF2
printf 'blacklist nouveau\noptions nouveau modeset=0\n' > /etc/modprobe.d/blacklist-nouveau.conf
systemctl enable nvidia-suspend.service nvidia-resume.service nvidia-hibernate.service 2>/dev/null || true

log "evict the virtual GPU (virtio-gpu) — NVIDIA is the only display device"
# 'blacklist' alone does not stop alias autoload; 'install ... /bin/false' does.
cat > /etc/modprobe.d/no-virtio-gpu.conf <<'EOF2'
blacklist virtio_gpu
install virtio_gpu /bin/false
blacklist bochs
install bochs /bin/false
blacklist simpledrm
EOF2
# Belt and braces: even if something loads it, pin kwin to the NVIDIA card.
# KWIN_DRM_DEVICES is a colon-separated list, so the /dev/dri/by-path/pci-0000:08:00.0-card name (full of
# colons) gets split into garbage and kwin finds no GPU. Use a colon-free udev symlink instead.
lspci -D -d 10de:: | grep -qE 'VGA|3D' || { echo "no NVIDIA GPU found on PCI bus"; exit 1; }
cat > /etc/udev/rules.d/61-nvidia-drm-card.rules <<'EOF2'
SUBSYSTEM=="drm", KERNEL=="card[0-9]*", SUBSYSTEMS=="pci", ATTRS{vendor}=="0x10de", SYMLINK+="dri/nvidia-card"
EOF2
mkdir -p /etc/environment.d
echo "KWIN_DRM_DEVICES=/dev/dri/nvidia-card" > /etc/environment.d/90-nvidia-only.conf
udevadm control --reload

# initcall_blacklist=sysfb_init stops the EFI/firmware framebuffer from becoming a DRM card (simpledrm "card0"),
# which Sunshine would otherwise pick instead of the NVIDIA GPU ("card0 is not a CUDA device" -> NVENC fails).
log "headless trick: force $FORCE_CONNECTOR 'connected' (no monitor in a VM)"
sed -i -E '/^GRUB_CMDLINE_LINUX_DEFAULT=/ s/ ?(video=[^ "'"'"']*|nvidia-drm\.modeset=[^ "'"'"']*|nvidia-drm\.fbdev=[^ "'"'"']*|initcall_blacklist=[^ "'"'"']*)//g' /etc/default/grub
sed -i -E "/^GRUB_CMDLINE_LINUX_DEFAULT=/ s/([\"'])\$/ nvidia-drm.modeset=1 nvidia-drm.fbdev=1 initcall_blacklist=sysfb_init video=${FORCE_CONNECTOR}:1920x1080@60e\1/" /etc/default/grub
sed -i -E 's/^GRUB_TIMEOUT_STYLE=.*/GRUB_TIMEOUT_STYLE=hidden/; s/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=2/' /etc/default/grub

log "headless output: fix the mode (NVIDIA offers only 1024x768 without an EDID)"
# With no EDID the driver exposes only fallback modes and rejects custom modes above roughly 1366 wide
# (1600x900 / 1920x1080 are refused, even at 30 Hz; 1280x720 is accepted). Add and select one at every login.
HEADLESS_MODE="${HEADLESS_MODE:-1280.720.60000.full}"   # kscreen-doctor addCustomMode syntax: W.H.mHz.blanking
mode_w="${HEADLESS_MODE%%.*}"; mode_rest="${HEADLESS_MODE#*.}"; mode_h="${mode_rest%%.*}"
install -d /usr/local/bin
cat > /usr/local/bin/agentvm-set-mode <<EOF2
#!/bin/sh
# Add a custom mode to ${FORCE_CONNECTOR} and select it (retry until kwin is ready).
export LANG=C.UTF-8
for _ in \$(seq 1 30); do
  if kscreen-doctor output.${FORCE_CONNECTOR}.addCustomMode.${HEADLESS_MODE} >/dev/null 2>&1; then
    idx=\$(kscreen-doctor -o 2>&1 | sed 's/\x1b\[[0-9;]*m//g' | grep Modes | grep -oE "[0-9]+:${mode_w}x${mode_h}@[0-9.]+" | tail -n1 | cut -d: -f1)
    [ -n "\$idx" ] && kscreen-doctor output.${FORCE_CONNECTOR}.mode.\$idx >/dev/null 2>&1 && exit 0
  fi
  sleep 2
done
EOF2
chmod +x /usr/local/bin/agentvm-set-mode
cat > /etc/xdg/autostart/agentvm-set-mode.desktop <<'EOF2'
[Desktop Entry]
Type=Application
Name=Set headless display mode
Exec=/usr/local/bin/agentvm-set-mode
OnlyShowIn=KDE;
EOF2

remove_video_banner
