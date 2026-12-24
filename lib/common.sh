# Shared helpers, sourced by every stage and master script. Not executable on its own.
export DEBIAN_FRONTEND=noninteractive
TARGET_USER="${TARGET_USER:-${SUDO_USER:-$(id -un)}}"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
export TARGET_USER TARGET_HOME
# `env` carries the variable through sudo, which drops it otherwise
APT=(env DEBIAN_FRONTEND=noninteractive apt-get -y -o Dpkg::Options::=--force-confold)
COMMON_SH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"   # absolute: stages may cd
if (( EUID != 0 )); then export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"; fi   # for systemctl --user

log() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
# Fresh VMs run unattended-upgrade (apt.systemd.daily) at first boot. It holds the dpkg lock for minutes and
# replaces core packages (even /usr/bin/env) while it works, so scripts started meanwhile fail at random.
wait_for_apt_idle() {
  local waited=0
  while pgrep -f '/usr/bin/unattended-upgrade( |$)|apt\.systemd\.daily' >/dev/null \
     || fuser /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock >/dev/null 2>&1; do
    if (( waited == 0 )); then echo "waiting for first-boot apt/unattended-upgrade to finish..."; fi
    sleep 10; waited=$((waited+10))
    if (( waited >= 1800 )); then echo "apt still busy after 30 min, continuing anyway"; break; fi
  done
  return 0   # a loop's status is its last body command's: without this set -e killed the script after any wait
}

# Stages that set up things for the user run as the user, and call sudo only for the system parts.
require_user() {
  [[ $EUID -ne 0 ]] || { echo "run this as your normal user, without sudo: it asks for sudo where it needs it"; exit 1; }
}
# For a user stage that installs packages: wait for apt and repair dpkg (require_root) first.
# </dev/null on everything run through sudo from a script: sudo-rs gives the command its own terminal, and with a
# real terminal as stdin apt gets stopped at random by SIGTTOU/SIGTTIN and the run hangs forever.
prepare_apt() { sudo bash -c '. "$1"; require_root' _ "$COMMON_SH" </dev/null; }
apt_root() { sudo "${APT[@]}" "$@" </dev/null; }

require_root() {
  [[ $EUID -eq 0 ]] || { echo "run as root (sudo)"; exit 1; }
  # Fresh VMs run unattended-upgrade / PackageKit at first boot and hold the dpkg lock for minutes:
  # make every apt/apt-get call wait for it instead of failing with "Could not get lock".
  echo 'DPkg::Lock::Timeout "1800";' > /etc/apt/apt.conf.d/00-agentvm-lock-timeout
  wait_for_apt_idle
  repair_apt
}
# An earlier run that was interrupted (Ctrl-C, closed terminal, power off) can leave dpkg half-configured, after
# which every apt call fails. Finish that first so any script here can simply be run again.
repair_apt() {
  dpkg --force-confold --configure -a
  apt-get -y -f -o Dpkg::Options::=--force-confold install
}
# Ask for the sudo password once and keep the ticket alive for the whole run.
keep_sudo() {
  echo "Some steps change the system and need sudo; the rest runs as $(id -un)."
  sudo -v
  ( while sleep 60; do kill -0 $$ 2>/dev/null && sudo -n -v 2>/dev/null || exit; done ) &
  trap "kill $! 2>/dev/null || true" EXIT
}
# Master scripts: user stages run directly, the rest under sudo with the settings passed on.
USER_STAGES=" flatpak brave bottles sunshine autologin clock24 node "
KNOBS=(TARGET_USER MIRROR NV_VER FORCE_CONNECTOR WALLPAPER_URL SWAP_SIZE SWAP_PRIO SWAP_FILE ZRAM_FRACTION CACHE_TMPFS TIME_LOCALE)
run_stage() {
  local v pass=()
  if [[ $USER_STAGES == *" $1 "* ]]; then bash "$DIR/stages/$1.sh"; return; fi
  for v in "${KNOBS[@]}"; do [[ -z ${!v+x} ]] || pass+=("$v=${!v}"); done
  sudo env "${pass[@]}" bash "$DIR/stages/$1.sh" </dev/null
}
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
