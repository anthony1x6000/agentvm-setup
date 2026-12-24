#!/usr/bin/env bash
# Bottles (Wine prefix manager) from Flathub.
set -euo pipefail
. "$(dirname "$0")/../lib/common.sh"; require_user
log "Bottles (flatpak)"
flatpak install --or-update --user -y --noninteractive flathub com.usebottles.bottles

# Wine/Proton in a flatpak sandbox only gets GPU acceleration if the flatpak NVIDIA GL runtimes (GL + GL32, 64 and
# 32-bit) match the host driver *exactly*; otherwise Bottles silently falls back to software rendering (llvmpipe).
NV_VER="${NV_VER:-580}"
if installed "nvidia-driver-$NV_VER"; then
  drv="$(dpkg-query -W -f='${Version}' "nvidia-driver-$NV_VER" | sed -E 's/^[0-9]+://; s/-.*//; s/\./-/g')"   # 580.196.07 -> 580-196-07
  for rt in GL GL32; do
    if flatpak remote-ls --user flathub --runtime 2>/dev/null | grep -q "org.freedesktop.Platform.$rt.nvidia-$drv"; then
      flatpak install --or-update --user -y --noninteractive flathub "org.freedesktop.Platform.$rt.nvidia-$drv"
    else
      echo "WARNING: Flathub has no org.freedesktop.Platform.$rt.nvidia-$drv yet; Bottles will use software rendering until it appears (flatpak update)"
    fi
  done
  # drop runtimes of older drivers left from earlier installs
  flatpak list --user --runtime --columns=application 2>/dev/null | grep -E "^org\.freedesktop\.Platform\.GL(32)?\.nvidia-" | grep -v -- "-$drv\$" \
    | xargs -r flatpak uninstall --user -y --noninteractive || true
fi
