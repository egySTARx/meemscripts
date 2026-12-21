#!/usr/bin/env bash
# TechnoMeeM | Debian Server Setup
# Keep functions sourceable for unprivileged tests. Only main() changes the host.

usage() {
    cat <<'HELP'
MeemScripts | Debian Server Setup (Debian 12/13, systemd)
  bash setup.sh             Interactive menu as root
  bash setup.sh --status    Read-only inventory, no root required
  bash setup.sh --help      Show this help

Use the VM console for network work. Keep a second session for SSH tests.
No changes are selected by default. See debian/README.md for recovery.
HELP
}

installed() {
    [[ $(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
}

ask() {
    local answer
    read -r -p "$1 [y/N] " answer || return 1
    [[ $answer == [yY] || $answer == [Yy][Ee][Ss] ]]
}

fail() { printf 'Stopped: %s\n' "$*" >&2; return 1; }

platform() {
    local vm
    vm=$(systemd-detect-virt --vm 2>/dev/null) || vm=none
    printf '%s\n' "$vm"
}

status_report() {
    local pkg svc state missing=0
    printf '\n%s | %s | VM: %s\n' "$PRETTY_NAME" "$(hostname)" "$(platform)"
    ip -br -4 addr show || :
    ip -4 route show default || :
    printf 'Packages missing:'
    for pkg in curl wget nano sudo ca-certificates; do
        if ! installed "$pkg"; then printf ' %s' "$pkg"; missing=1; fi
    done
    if (( ! missing )); then printf ' none'; fi
    printf '\n'
    if [[ -d /run/systemd/system ]]; then
        for svc in ssh ssh.socket serial-getty@ttyS0 open-vm-tools qemu-guest-agent; do
            state=$(systemctl is-active "$svc" 2>/dev/null || :)
            printf '  %-25s %s\n' "$svc" "${state:-unknown}"
        done
        timedatectl show -p Timezone -p NTPSynchronized 2>/dev/null || :
    fi
    [[ ! -L /run/meem-ip ]] || echo 'IPv4 trial pending. Check access before confirming.'
    [[ ! -e /dev/virtio-ports/org.qemu.guest_agent.0 ]] || echo 'QEMU agent channel detected.'
}

packages() {
    local pkg
    local -a missing=()
    for pkg in "$@"; do
        if ! installed "$pkg"; then missing+=("$pkg"); fi
    done
    if (( ${#missing[@]} == 0 )); then
        echo 'All requested packages are present.'
        return 0
    fi
    printf 'Install missing packages: %s\n' "${missing[*]}"
    ask 'Update APT indexes and install?' || return 1
    apt-get update --error-on=any
    apt-get install -y --no-install-recommends --no-remove "${missing[@]}"
    for pkg in "${missing[@]}"; do
        installed "$pkg" || fail "Missing after installation: $pkg"
    done
}

guest_tools() {
    local kind=$1 pkg
    case "$kind" in
        vmware) pkg=open-vm-tools ;;
        kvm|qemu) pkg=qemu-guest-agent ;;
        *) fail 'VM type not detected. Select the matching agent manually.'; return 1 ;;
    esac
    ask "Install/start $pkg in this guest?" || return 0
    packages "$pkg"
    if [[ $pkg == qemu-guest-agent ]]; then
        if [[ ! -e /dev/virtio-ports/org.qemu.guest_agent.0 ]]; then
            echo 'Agent installed but channel missing. Enable QEMU Guest Agent on the host, fully stop/start the VM and recheck.'
            return 0
        fi
        # Debian activates the static QEMU unit on the virtio device event.
        systemctl start qemu-guest-agent.service
    else
        systemctl enable --now open-vm-tools.service
    fi
    systemctl is-active --quiet "$pkg.service"
    echo "$pkg is running."
}

serial_console() {
    local dev=/dev/ttyS0 unit=serial-getty@ttyS0.service
    echo 'Proxmox guest login console. First add Serial Port 0 (socket) on the VM hardware page.'
    echo 'A ttyS0 device alone does not prove that Proxmox has a socket.'
    echo 'Only continue if serial0 is dedicated to the login console.'
    [[ -c $dev ]] || { fail 'Missing /dev/ttyS0. Add serial0 and fully stop/start the VM.'; return 1; }
    ask 'Enable a persistent serial login prompt on ttyS0?' || return 0
    systemctl enable --now "$unit"
    systemctl is-active --quiet "$unit"
    echo 'Open xterm.js in Proxmox and press Enter. No GRUB or display changes were made.'
}

static_ip() {
    local tool="$work/static-ip.sh" local_copy="$script_dir/technitium/static-ip.sh"
    local revision=7a8e3319d80f5a893fc421d5cddeef37b5bfc3b9
    local hash=5f2d9710d47e06a50f99364528838661294260d2b187ea230a300ac56193c590
    local url="https://raw.githubusercontent.com/egySTARx/meemscripts/$revision/debian/technitium/static-ip.sh"
    echo 'IPv4: one ifupdown Ethernet uplink, regular resolv.conf, no cloud-init.'
    echo 'After APPLY, reconnect and run as root within 180s: python3 /run/meem-ip/confirm'
    echo 'Do not reboot while a trial is pending.'
    command -v ifquery >/dev/null || { fail 'ifupdown required. No network manager will be replaced.'; return 1; }
    if [[ -f $local_copy ]]; then
        cp -- "$local_copy" "$tool"
    else
        echo 'Standalone setup: download the pinned TechnoMeeM IPv4 helper and verify SHA-256.'
        packages curl ca-certificates
        curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 60 "$url" -o "$tool"
    fi
    printf '%s  %s\n' "$hash" "$tool" | sha256sum --check --status || {
        fail 'IPv4 helper checksum mismatch. Stopped before running it.'
        return 1
    }
    packages python3 iputils-arping
    bash "$tool"
}

# Generate a candidate in a private directory. Debian includes sshd_config.d
# early, so scoped Match blocks belong at the very end of sshd_config.
render_ssh() {
    python3 -I - "$@" <<'PY'
import ipaddress
import pathlib
import re
import sys

path, mode, scope = sys.argv[1:]
begin = '# BEGIN MeemScripts root access'
end = '# END MeemScripts root access'
src = pathlib.Path(path).read_text()
if begin in src or end in src:
    if src.count(begin) != 1 or src.count(end) != 1 or not src.endswith(end + '\n'):
        sys.exit('Managed section moved or changed. Review sshd_config manually.')
    src = src.split(begin, 1)[0]
# Avoid silently overriding (or being overridden by) custom access rules.
def check_rules(contents, main=False):
    for line in contents.splitlines():
        if re.match(r'(?i)^\s*Match(?:\s|=)', line):
            sys.exit('Existing SSH Match rules detected. Review them manually.')
        if re.match(r'(?i)^\s*Include(?:\s|=)', line):
            if not main or line.split()[1:] != ['/etc/ssh/sshd_config.d/*.conf']:
                sys.exit('Custom SSH Includes detected. Review them manually.')

check_rules(src, main=True)
for extra in pathlib.Path(path).parent.joinpath('sshd_config.d').glob('*.conf'):
    check_rules(extra.read_text())
if mode not in ('allow', 'keys'):
    sys.exit('Unsupported SSH mode.')
print(src.rstrip('\n'))
print(begin)
if mode == 'allow':
    if scope == 'ALL':
        print('Match User root')
    else:
        try:
            net = ipaddress.ip_network(scope, strict=True)
        except ValueError:
            sys.exit('Enter an IP address or a canonical network, e.g. 192.0.2.0/24.')
        if net.prefixlen == 0 or net.is_multicast or '%' in scope:
            sys.exit('Invalid management range. Only ALL explicitly opens all sources.')
        print(f'Match User root Address {net}')
    print('    PermitRootLogin yes')
    print('    PasswordAuthentication yes')
    print('    PermitEmptyPasswords no')
if mode == 'keys' or scope != 'ALL':
    # First matching value wins. Deny password logins from all other sources.
    print('Match User root')
    # Preserve the server's root key policy outside the selected scope.
    print('    PasswordAuthentication no')
    print('    KbdInteractiveAuthentication no')
print(end)
PY
}

ssh_probe() {
    local config=$1 address=$2 mode=$3 result
    result=$(/usr/sbin/sshd -T -f "$config" -C "user=root,host=localhost,addr=$address") || return 1
    if [[ $mode == allow ]]; then
        grep -qx 'permitrootlogin yes' <<<"$result" &&
        grep -qx 'passwordauthentication yes' <<<"$result" &&
        grep -qx 'permitemptypasswords no' <<<"$result" &&
        grep -Eq '^authenticationmethods (any|password)( |$)' <<<"$result"
    else
        grep -qx 'kbdinteractiveauthentication no' <<<"$result" &&
        grep -qx 'passwordauthentication no' <<<"$result"
    fi
}

# This file and its copies live in a root-only directory. It is also run by
# a transient timer, independently of the operator's terminal and process.
make_recovery() {
    cat > "$1/recover" <<'RECOVERY'
#!/bin/bash
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
cd -- "$(dirname -- "$0")"
exec 8>lock
flock 8
if [[ ! -f pending ]]; then
    [[ ${1:-} != keep ]] || { echo 'Trial already closed.' >&2; exit 1; }
    exit 0
fi
if [[ ${1:-} == keep ]]; then
    cmp -s candidate /etc/ssh/sshd_config || exit 1
    rm -f pending
    echo 'SSH settings confirmed.'
    exit 0
fi
if cmp -s before /etc/ssh/sshd_config; then
    :
elif cmp -s candidate /etc/ssh/sshd_config; then
    stage=$(mktemp /etc/ssh/.meem-restore.XXXXXXXX)
    trap 'rm -f -- "$stage"' EXIT
    cp -p before "$stage"
    /usr/sbin/sshd -t -f "$stage"
    mv -fT "$stage" /etc/ssh/sshd_config
else
    echo "SSH configuration changed externally. Inspect $PWD/before manually." >&2
    exit 1
fi
/usr/sbin/sshd -t
systemctl reload ssh.service
rm -f pending
echo 'Previous SSH configuration restored.'
RECOVERY
}

ssh_access() {
    local mode=$1 config=/etc/ssh/sshd_config scope=NONE probe=127.0.0.1
    local saved response unit source client other root_state file
    if [[ $mode == allow ]]; then
        echo 'WARNING: root passwords expose a privileged login. Prefer SSH keys or restrict this to a management IP/VPN.'
        client=${SSH_CONNECTION:-}
        client=${client%% *}
        if [[ -n $client ]]; then echo "Current SSH client: $client"; fi
        read -r -p 'Management IP or CIDR (ALL = every source, Enter cancels): ' scope
        [[ -n $scope ]] || return 0
        if [[ $scope == ALL ]]; then
            echo 'This permits root passwords even from the Internet if SSH is reachable.'
        fi
        read -r -p 'Type ENABLE to continue: ' response
        [[ $response == ENABLE ]] || return 0
    else
        ask 'Disable root password and keyboard-interactive login? Test a key or sudo session first.' || return 0
    fi
    if [[ $mode == allow && $scope != ALL ]]; then
        packages python3
        render_ssh /dev/null "$mode" "$scope" >/dev/null
    fi
    echo "Installing OpenSSH Server may start the SSH listener with Debian defaults."
    packages openssh-server python3
    if ! systemctl is-active --quiet ssh.service; then
        if systemctl is-active --quiet ssh.socket; then
            fail 'Socket-activated SSH detected. Review service activation manually.'
            return 1
        fi
        ask 'Start and enable the Debian SSH service?' || return 0
        systemctl enable --now ssh.service
    fi
    [[ -f $config && ! -L $config ]] || { fail 'Expected a regular sshd_config.'; return 1; }
    /usr/sbin/sshd -t
    for file in /root/meem-ssh.*/pending; do
        [[ ! -e $file ]] || { fail "Unresolved SSH trial: $file"; return 1; }
    done
    saved=$(mktemp -d /root/meem-ssh.XXXXXXXX)
    cp -p "$config" "$saved/before"
    cp -p "$config" "$saved/candidate"
    render_ssh "$config" "$mode" "$scope" > "$saved/candidate"
    /usr/sbin/sshd -t -f "$saved/candidate"
    if [[ $mode == allow && $scope != ALL ]]; then
        source=$(python3 -I -c 'import ipaddress,sys; print(ipaddress.ip_network(sys.argv[1])[0])' "$scope")
        probe=$source
        other=$(python3 -I -c 'import ipaddress,sys; print("::1" if ipaddress.ip_network(sys.argv[1]).version == 4 else "127.0.0.1")' "$scope")
        ssh_probe "$saved/candidate" "$other" keys || { fail 'Existing rules conflict with the IP restriction.'; return 1; }
    fi
    ssh_probe "$saved/candidate" "$probe" "$mode" || {
        fail 'Existing SSH policy conflicts with this choice. No config was replaced.'
        return 1
    }
    if [[ $mode == allow ]]; then
        root_state=$(passwd -S root | awk '{print $2}')
        if [[ $root_state != P ]]; then
            echo 'Root has no usable password. Setting one also changes local login and is NOT rolled back.'
            ask 'Set a root password using passwd?' || return 0
            passwd root
            [[ $(passwd -S root | awk '{print $2}') == P ]] || return 1
        fi
    fi
    if cmp -s "$saved/before" "$saved/candidate"; then
        echo 'SSH configuration already matches.'
        return 0
    fi

    echo "Backup: $saved/before"
    echo 'Test a NEW login in another terminal. Without KEEP the SSH policy reverts within 180 seconds.'
    echo 'Do not reboot during this test. Packages, service activation and passwords are separate.'
    ask 'Apply the SSH configuration temporarily?' || return 0
    make_recovery "$saved"
    unit="meem-ssh-${saved##*.}"
    stage=$(mktemp /etc/ssh/.meem-stage.XXXXXXXX)
    trap 'rm -f -- "$stage"' EXIT
    cp -p "$saved/candidate" "$stage"
    touch "$saved/pending"
    if ! systemd-run --unit="$unit" --on-active=180s --timer-property=AccuracySec=1s \
            /bin/bash "$saved/recover"; then
        rm -f "$saved/pending"
        fail 'Could not schedule SSH recovery.'
        return 1
    fi
    (
        flock 8
        [[ -f $saved/pending ]] && cmp -s "$saved/before" "$config" || exit 1
        mv -fT "$stage" "$config"
    ) 8>"$saved/lock"
    if ! /usr/sbin/sshd -t || ! systemctl reload ssh.service; then
        bash "$saved/recover"
        fail 'SSH reload failed.'
        return 1
    fi
    if read -r -t 145 -p 'New login works? Type KEEP to confirm, or Enter to restore: ' response &&
        [[ $response == KEEP ]]; then
        bash "$saved/recover" keep
    else
        bash "$saved/recover"
    fi
    systemctl stop "$unit.timer" 2>/dev/null || :
}

clock_setup() {
    local zone
    timedatectl status
    read -r -p 'Time zone, e.g. Asia/Riyadh or Africa/Cairo (Enter keeps current): ' zone
    if [[ -n $zone ]]; then
        timedatectl list-timezones | grep -Fx -- "$zone" >/dev/null || { fail 'Unknown time zone.'; return 1; }
        if ask "Apply $zone?"; then timedatectl set-timezone "$zone"; fi
    fi
    if ask 'Enable system time synchronization via timedatectl?'; then
        timedatectl set-ntp true
        timedatectl show -p NTP -p NTPSynchronized
    fi
}

action() {
    case "$1" in
        1) status_report ;;
        2) packages curl wget nano sudo ca-certificates ;;
        3) ssh_access allow ;;
        4) ssh_access keys ;;
        5) static_ip ;;
        6) serial_console ;;
        7) guest_tools "$(platform)" ;;
        8) guest_tools kvm ;;
        9) guest_tools vmware ;;
        10) clock_setup ;;
        11) packages iproute2 iputils-ping dnsutils traceroute tcpdump ethtool lsof rsync tmux htop ;;
        *) fail 'Invalid selection.' ;;
    esac
}

main() {
    set -euo pipefail
    export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C
    umask 077
    case ${1:-} in
        -h|--help) usage; return ;;
        --status|'') ;;
        *) usage >&2; return 2 ;;
    esac
    # shellcheck source=/dev/null
    . /etc/os-release
    if [[ ${1:-} == --status ]]; then status_report; return; fi
    (( EUID == 0 )) || { fail 'Use su - or sudo bash setup.sh'; return 1; }
    [[ $ID == debian && $VERSION_ID =~ ^1[23]$ && -d /run/systemd/system ]] ||
        { fail 'Requires Debian 12 or 13 with systemd.'; return 1; }
    if command -v pveversion >/dev/null || systemd-detect-virt --quiet --container; then
        fail 'Run inside a Debian VM or bare-metal server, not on a Proxmox host or in a container.'
        return 1
    fi
    [[ -t 0 && -t 1 ]] || { fail 'Use an interactive terminal. Save the script before running.'; return 1; }
    script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
    exec 9>/run/meem-setup.lock
    flock -n 9 || { fail 'Setup already running.'; return 1; }
    work=$(mktemp -d /run/meem-setup.XXXXXXXX)
    trap 'rm -rf -- "$work"' EXIT
    local choice rc
    while :; do
        if [[ -L /run/meem-ip || -e /run/meem-ip ]]; then
            echo 'IPv4 trial pending. Verify access, then run as root: python3 /run/meem-ip/confirm'
            return 0
        fi
        printf '\nTechnoMeeM | Debian %s | VM: %s\n' "$VERSION_ID" "$(platform)"
        cat <<'MENU'
  1   Inspect server and installed tools
  2   Install essentials (curl wget nano sudo ca-certificates)
  3   Allow SSH root password login (optional, scoped)
  4   Disable SSH root password login
  5   Static IPv4, gateway and DNS (ifupdown)
  6   Proxmox xterm.js serial login (ttyS0)
  7   Guest agent: detect VM automatically
  8   QEMU Guest Agent (Proxmox/KVM)
  9   VMware Tools (open-vm-tools)
 10   Time zone and time synchronization
 11   Optional network and diagnostic tools
  0   Exit
MENU
        read -r -p 'Select one action: ' choice || return 0
        case "$choice" in 0|q|Q) return 0 ;; '') continue ;; esac
        # A failed command aborts just the selected task, including APT failures.
        # Testing the action in an "if" would disable Bash errexit in its body.
        set +e
        (set -e; action "$choice")
        rc=$?
        set -e
        if (( rc != 0 )); then printf 'Action stopped or cancelled (exit %s).\n' "$rc" >&2; fi
    done
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    main "$@"
fi
