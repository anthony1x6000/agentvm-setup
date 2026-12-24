# Shared helpers, sourced by every stage and master script. Not executable on its own.
export DEBIAN_FRONTEND=noninteractive
TARGET_USER="${TARGET_USER:-${SUDO_USER:-virt}}"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
export TARGET_USER TARGET_HOME
APT=(apt-get -y -o Dpkg::Options::=--force-confold)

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
