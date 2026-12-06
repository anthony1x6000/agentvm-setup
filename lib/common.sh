# Shared helpers, sourced by every stage and master script. Not executable on its own.
export DEBIAN_FRONTEND=noninteractive
TARGET_USER="${TARGET_USER:-${SUDO_USER:-virt}}"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
export TARGET_USER TARGET_HOME
APT=(apt-get -y -o Dpkg::Options::=--force-confold)

log() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
require_root() { [[ $EUID -eq 0 ]] || { echo "run as root (sudo)"; exit 1; }; }
installed() { dpkg-query -Wf '${db:Status-Status}' "$1" 2>/dev/null | grep -q '^installed$'; }
filter_installed() { local p; for p in "$@"; do installed "$p" && echo "$p"; done; }

# The guest cannot detach its own virtual video device; only the hypervisor host can.
remove_video_banner() {
  printf '\n\033[1;97;41m'
  cat <<'EOT'
 ############################################################
 #                                                          #
 #   REMOVE VIDEO NOW!                                      #
 #                                                          #
 #   This script cannot detach the VM's virtual video       #
 #   device from inside the guest. On the HOST:             #
 #     1. shut this VM down                                 #
 #     2. delete the virtual video device (e.g. virtio-gpu, #
 #        "Video Virtio", QXL, VGA) from the VM config      #
 #     3. start the VM: only the NVIDIA GPU will output     #
 #   (the VM console will go black; use SSH or Sunshine)    #
 #                                                          #
 ############################################################
EOT
  printf '\033[0m\n'
}
