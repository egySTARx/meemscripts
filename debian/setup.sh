#!/bin/bash
# TechnoMeeM | Debian Server Setup
# meem-toolkit: managed executable v2
# Sourceable helpers for offline tests. Commands are dispatched by main().

usage() {
    cat <<'HELP'
TechnoMeeM Server Toolkit | Debian 12 and 13
  bash setup.sh --install   Install or update /usr/local/bin/meem
  meem                      Open menu or review a pending IPv4 trial
  meem status               Read-only inventory
  meem confirm              Save a tested IPv4 trial
  meem rollback             Restore the previous IPv4 configuration
  meem --uninstall          Remove only this launcher
  meem --help               Show this help

Use root or sudo for changes. Do not reboot during trials.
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
        for svc in ssh ssh.socket serial-getty@ttyS0 open-vm-tools qemu-guest-agent fail2ban docker apt-daily-upgrade.timer; do
            state=$(systemctl is-active "$svc" 2>/dev/null || :)
            printf '  %-25s %s\n' "$svc" "${state:-unknown}"
        done
        timedatectl show -p Timezone -p NTPSynchronized 2>/dev/null || :
    fi
    free -h || :
    df -h / || :
    if installed ufw && (( EUID == 0 )); then ufw status || :; fi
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
    local revision=714e0d6f9ca945ff37f62d726a59356974eb6ec6
    local hash=a599cf38dac0be57e611b6ebdbf0ceb2dc0bdea620082cc9a5b53dfd94db00a1
    local url="https://raw.githubusercontent.com/egySTARx/meemscripts/$revision/debian/technitium/static-ip.sh"
    echo 'IPv4: one ifupdown Ethernet uplink, regular resolv.conf, no cloud-init.'
    if managed_launcher /usr/local/bin/meem && [[ -x /usr/local/bin/meem ]]; then
        export MEEM_TOOLKIT=1
        echo 'Reconnect to the new IP within 3 minutes, then run: meem confirm'
    else
        unset MEEM_TOOLKIT
        echo 'Not installed. After reconnecting run: python3 /run/meem-ip/confirm'
    fi
    echo 'Do not reboot while a trial is pending.'
    command -v ifquery >/dev/null || { fail 'ifupdown required. No network manager will be replaced.'; return 1; }
    if [[ -f $local_copy && $script_dir != /usr/local/bin ]]; then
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


# Deployment and network recovery
managed_launcher() {
    [[ -f $1 && ! -L $1 ]] && grep -qx '# meem-toolkit: managed executable v2' "$1"
}

install_meem() {
    local src=$1 dest=$2 tmp
    if [[ -e $dest || -L $dest ]]; then
        managed_launcher "$dest" || { fail "Unrelated file at $dest. No changes."; return 1; }
        if cmp -s "$src" "$dest" && [[ -x $dest ]]; then
            echo 'The meem command is already installed.'
            return 0
        fi
    fi
    managed_launcher "$src" || { fail 'Cannot identify the toolkit source.'; return 1; }
    tmp=$(mktemp "$dest.XXXXXXXX")
    if ! install -m 0755 -- "$src" "$tmp" || ! /bin/bash -n "$tmp" || ! mv -fT "$tmp" "$dest"; then
        rm -f -- "$tmp"
        fail 'Installation failed.'
        return 1
    fi
    echo "Installed $dest | Run: meem"
}

ip_trial() {
    local task=$1 worker=/run/meem-ip/confirm dir
    [[ -L /run/meem-ip && -f $worker && ! -L $worker ]] || {
        fail 'No pending IPv4 change.'
        return 1
    }
    dir=$(readlink -f /run/meem-ip)
    [[ $dir =~ ^/root/meem-ip-[a-zA-Z0-9_-]+$ && $(stat -c '%u:%a' "$dir") == 0:700 ]] ||
        { fail 'Unexpected IPv4 worker location or permissions.'; return 1; }
    if [[ $task == menu ]]; then
        printf '\nIPv4 trial | Verify access before saving\n'
        ip -br -4 addr
        ip -4 route show default
        read -r -p 'Save this address? [y] save  [r] restore  [Enter] wait: ' task
    fi
    trial_action "$task" "$dir"
}

trial_action() {
    local task=$1 dir=$2
    case $task in
        confirm|y|Y) /usr/bin/python3 -I "$dir/confirm" confirm ;;
        rollback|r|R) /usr/bin/python3 -I "$dir/confirm" rollback ;;
        *) echo 'No action. The automatic recovery timer is still in effect.' ;;
    esac
}

# System identity and operators
valid_hostname() {
    [[ $1 =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ && ${1,,} != localhost && ! $1 =~ ^[0-9]+$ ]]
}

render_hosts() {
    awk -v old="$1" -v name="$2" '
        $1 == "127.0.1.1" {
            if (++seen > 1 || ($2 != old && $2 != name)) exit 2
            $2 = name
        }
        { print }
        END { if (!seen) print "127.0.1.1", name }
    ' "$3"
}

change_hostname() {
    local old name backup
    old=$(hostname)
    read -r -p "New short hostname (current: $old): " name
    valid_hostname "$name" || { fail 'Use a single 1-63 character DNS label.'; return 1; }
    [[ $name != "$old" ]] || return 0
    [[ -f /etc/hosts && ! -L /etc/hosts && ! -e /etc/cloud/cloud.cfg ]] ||
        { fail 'Managed hosts file or cloud-init. Change the name at its source.'; return 1; }
    render_hosts "$old" "$name" /etc/hosts > "$work/hosts" || {
        fail 'Custom 127.0.1.1 mapping. Review /etc/hosts manually.'
        return 1
    }
    ask "Set hostname to $name and update the local 127.0.1.1 mapping?" || return 0
    backup=$(mktemp -d /root/meem-host.XXXXXXXX)
    cp -p /etc/hosts "$backup/hosts"
    echo "Hosts backup: $backup/hosts"
    if ! cat "$work/hosts" > /etc/hosts || ! hostnamectl set-hostname "$name"; then
        cat "$backup/hosts" > /etc/hosts
        fail 'Could not apply the hostname. Verify hostnamectl status.'
        return 1
    fi
    hostnamectl --static
}

new_admin() {
    local user
    read -r -p 'New local administrator username: ' user
    [[ $user =~ ^[a-z][a-z0-9_-]{0,30}$ ]] || { fail 'Invalid username.'; return 1; }
    if getent passwd "$user" >/dev/null || [[ -e /home/$user || -L /home/$user ]]; then
        fail 'Existing user or home. Existing accounts are never promoted.'
        return 1
    fi
    ask "Create $user with full sudo rights after setting a password?" || return 0
    packages sudo
    useradd --create-home --home-dir "/home/$user" --shell /bin/bash -- "$user"
    if ! passwd "$user"; then
        fail "Password not set. Account created without sudo. Review: passwd -S $user"
        return 1
    fi
    usermod -aG sudo "$user"
    echo "Test a new login as $user and run sudo -v before changing SSH."
}

# Write as the target user, never as root inside another user's writable home.
append_key() {
    local user=$1 home=$2 key=$3
    runuser -u "$user" -- env -i PATH=/usr/bin:/bin /bin/bash -eu -c '
        umask 077
        cd -- "$1"
        [[ ! -L .ssh ]]
        mkdir -p .ssh
        cd .ssh
        [[ ! -L authorized_keys && ( ! -e authorized_keys || -f authorized_keys ) ]]
        chmod 700 .
        exec 7>>authorized_keys
        flock 7
        chmod 600 authorized_keys
        if grep -Fq -- "$3" authorized_keys; then
            echo "Key already present."
        else
            if [[ -s authorized_keys ]]; then printf "\n" >&7; fi
            printf "%s\n" "$2" >&7
            echo "Public key added. Test a separate login."
        fi
    ' meem "$home" "$key" "${key#* }"
}

public_key() {
    local user entry home uid kind data key
    read -r -p 'Local username for this public key: ' user
    [[ $user =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { fail 'Invalid username.'; return 1; }
    entry=$(getent -s files passwd "$user") || { fail 'No such local user.'; return 1; }
    IFS=: read -r _ _ uid _ _ home _ <<< "$entry"
    [[ ( $user == root && $home == /root ) || ( $uid -ge 1000 && $uid -lt 65534 && $home == /home/* ) ]] ||
        { fail 'Use root or a regular local login account.'; return 1; }
    packages openssh-client
    echo 'Paste ONE OpenSSH public key (.pub). Never paste a private key.'
    read -r kind data _
    [[ $kind =~ ^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521))$ && $data =~ ^[a-zA-Z0-9+/]+=*$ ]] ||
        { fail 'Expected an OpenSSH public key without options.'; return 1; }
    key="$kind $data"
    printf '%s\n' "$key" > "$work/key.pub"
    ssh-keygen -l -f "$work/key.pub"
    ask "Trust this fingerprint for $user? Existing keys will be kept." || return 0
    append_key "$user" "$home" "$key"
}

valid_port() {
    [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && (( 10#$1 <= 65535 ))
}

ssh_ports() {
    local p ports=''
    if [[ -x /usr/sbin/sshd ]]; then
        ports=$(/usr/sbin/sshd -T | awk '$1 == "port" {print $2}') || return 1
    fi
    if [[ -n ${SSH_CONNECTION:-} ]]; then
        p=${SSH_CONNECTION##* }
        valid_port "$p" || return 1
        ports+=$'\n'"$p"
    fi
    [[ -n $ports ]] || ports=22
    printf '%s\n' "$ports" | awk 'NF && !seen[$1]++ {print $1}'
}

protect_ssh() {
    local file=/etc/fail2ban/jail.d/99-meem-sshd.local ports
    [[ -x /usr/sbin/sshd ]] || { fail 'Install and activate OpenSSH first.'; return 1; }
    ports=$(ssh_ports | paste -sd, -)
    echo "SSH ports: $ports | 5 failures in 10 minutes -> 10-minute ban."
    ask 'Install Fail2Ban and enable the SSH jail with the systemd journal?' || return 0
    packages fail2ban python3-systemd nftables
    printf '[sshd]\nenabled = true\nbackend = systemd\nport = %s\nbanaction = nftables-multiport\nmaxretry = 5\nfindtime = 10m\nbantime = 10m\n' "$ports" > "$work/jail"
    local created=no
    if [[ -e $file || -L $file ]]; then
        cmp -s "$file" "$work/jail" || { fail "Review the existing $file before changing it."; return 1; }
    else
        install -m 0644 "$work/jail" "$file"
        created=yes
    fi
    if ! fail2ban-client -t || ! systemctl enable --now fail2ban ||
        ! timeout 10 bash -c 'until fail2ban-client ping >/dev/null 2>&1; do sleep 0.3; done' || ! fail2ban-client reload ||
        ! fail2ban-client status sshd; then
        if [[ $created == yes ]]; then rm -f "$file"; fail2ban-client reload || :; fi
        fail 'Review journalctl -u fail2ban and existing jail overrides.'
        return 1
    fi
}

security_updates() {
    local target=/etc/apt/apt.conf.d/99meem-security
    echo 'Daily APT refresh and Debian security upgrades only. Automatic reboot off.'
    echo 'This replaces the effective unattended origin list. Review any custom policy first.'
    ask 'Enable daily security updates?' || return 0
    packages unattended-upgrades
    cat > "$work/updates" <<'APT'
APT::Periodic::Enable "1";
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
#clear Unattended-Upgrade::Allowed-Origins;
#clear Unattended-Upgrade::Origins-Pattern;
Unattended-Upgrade::Origins-Pattern {
    "origin=Debian,codename=${distro_codename}-security,label=Debian-Security";
};
Unattended-Upgrade::Automatic-Reboot "false";
APT
    if [[ -e $target || -L $target ]]; then
        cmp -s "$target" "$work/updates" || { fail "Refusing to overwrite $target"; return 1; }
    else
        apt-config -c "$work/updates" dump >/dev/null
        install -m 0644 "$work/updates" "$target"
    fi
    systemctl enable --now apt-daily.timer apt-daily-upgrade.timer
    systemctl list-timers 'apt-daily*'
    echo 'Verify allowed origins with: unattended-upgrade --dry-run --debug'
}

# UFW: add rules to an active instance or stage a first activation.
firewall() {
    local status cmd p proto addr ports ssh_client ssh_source unit reply rules
    echo 'Docker-published ports may bypass UFW. Check host forwarding rules separately.'
    if systemctl is-active --quiet firewalld || systemctl is-active --quiet nftables; then
        fail 'Another firewall service is active. Keep its existing policy.'
        return 1
    fi
    packages ufw python3
    status=$(ufw status verbose)
    echo "$status"
    read -r -p '[1] Enable with SSH protection  [2] Add allow rule  [Enter] back: ' cmd
    case $cmd in
        2)
            read -r -p 'Port (1-65535): ' p
            valid_port "$p" || { fail 'Invalid port.'; return 1; }
            read -r -p 'Protocol [tcp/udp]: ' proto
            [[ $proto == tcp || $proto == udp ]] || { fail 'Invalid protocol.'; return 1; }
            read -r -p 'Source IP or CIDR (type ALL for any source): ' addr
            if [[ $addr == ALL ]]; then addr=any; else addr=$(network_source "$addr"); fi
            ask "Allow $proto/$p from $addr?" || return 0
            ufw allow proto "$proto" from "$addr" to any port "$p"
            ufw show added
            return ;;
        1) ;;
        *) return 0 ;;
    esac
    [[ $status == 'Status: inactive'* ]] || { fail 'Only a previously inactive UFW can be trialed.'; return 1; }
    if systemctl is-active --quiet docker; then
        fail 'Docker is running. Review forwarding policy before enabling UFW manually.'
        return 1
    fi
    if command -v nft >/dev/null; then
        rules=$(nft list tables)
        if [[ -n $rules ]]; then
            printf 'Existing nftables tables:\n%s\n' "$rules"
            ask 'Have you checked for conflicting custom firewall rules?' || return 0
        fi
    fi
    ports=$(ssh_ports)
    ssh_client=${SSH_CONNECTION:-}
    ssh_client=${ssh_client%% *}
    echo "Detected SSH ports: $(paste -sd, - <<< "$ports")"
    echo "Current SSH source if known: ${ssh_client:-unknown}"
    ufw show added
    echo 'First enable may interrupt traffic. Stage service rules with option 2 first.'
    echo 'A timed rollback disables UFW. Rules remain saved on disk.'
    read -r -p 'SSH admin IP/CIDR (ALL for any source, Enter cancels): ' ssh_source
    [[ -n $ssh_source ]] || return 0
    if [[ $ssh_source == ALL ]]; then
        ssh_source=any
    else
        ssh_source=$(network_source "$ssh_source")
        if [[ -n $ssh_client ]]; then
            python3 -I -c 'import ipaddress as i, sys
if i.ip_address(sys.argv[1]) not in i.ip_network(sys.argv[2]):
    sys.exit("The current SSH client is outside the proposed network.")' "$ssh_client" "$ssh_source"
        fi
    fi
    ask "Allow SSH from $ssh_source and test UFW (deny in / allow out)?" || return 0
    while read -r p; do
        valid_port "$p" || return 1
        ufw allow proto tcp from "$ssh_source" to any port "$p"
    done <<< "$ports"
    ufw default deny incoming
    ufw default allow outgoing
    unit="meem-ufw-$BASHPID"
    systemd-run --unit="$unit" --on-active=180s --timer-property=AccuracySec=1s /usr/sbin/ufw --force disable
    ufw --force enable
    ufw status verbose
    echo 'Test a fresh SSH connection now. Do not reboot.'
    if read -r -t 140 -p 'Type KEEP to keep UFW active, Enter to disable: ' reply && [[ $reply == KEEP ]]; then
        systemctl stop "$unit.timer"
        ufw status verbose
    else
        ufw --force disable
        systemctl stop "$unit.timer" || :
    fi
}

network_source() {
    python3 -I -c 'import ipaddress,sys
try:
    n = ipaddress.ip_network(sys.argv[1], strict=True)
    if n.prefixlen == 0 or n.is_multicast or "%" in sys.argv[1]:
        raise ValueError
    print(n)
except ValueError:
    sys.exit("Expected one unicast address or canonical subnet.")' "$1"
}

suggest_swap() {
    if (( $1 <= 2048 )); then echo 2048
    elif (( $1 <= 8192 )); then echo 4096
    else echo 8192; fi
}

create_swap() {
    local path=/meem.swap ram size free_mb suggested fs backup temp
    swapon --show
    if [[ -n $(swapon --noheadings --show=NAME) ]] || grep -Eq '^[^#[:space:]][^[:space:]]*[[:space:]]+[^[:space:]]+[[:space:]]+swap([[:space:]]|$)' /etc/fstab; then
        echo 'Swap already active or configured. No additional swap created.'
        return 0
    fi
    fs=$(findmnt -no FSTYPE -T /)
    [[ $fs == ext4 || $fs == xfs ]] || { fail 'Automatic swap creation supports ext4 and XFS only.'; return 1; }
    [[ -f /etc/fstab && ! -L /etc/fstab && ! -e $path && ! -L $path ]] ||
        { fail 'Check /etc/fstab and /meem.swap before proceeding.'; return 1; }
    ram=$(awk '/^MemTotal:/ {print int($2/1024)}' /proc/meminfo)
    suggested=$(suggest_swap "$ram")
    free_mb=$(df -Pm / | awk 'NR==2 {print $4}')
    printf 'RAM: %s MiB | free disk: %s MiB\n' "$ram" "$free_mb"
    read -r -p "Swap in MiB, 256-16384 [$suggested]: " size
    size=${size:-$suggested}
    [[ $size =~ ^[1-9][0-9]{2,4}$ ]] && (( size >= 256 && size <= 16384 && size + 2048 <= free_mb )) ||
        { fail 'Invalid size or less than 2 GiB would remain free.'; return 1; }
    ask "Create $path ($size MiB) and enable it at boot?" || return 0
    backup=$(mktemp -d /root/meem-swap.XXXXXXXX)
    cp -p /etc/fstab "$backup/fstab"
    echo "Backup: $backup/fstab"
    temp=$(mktemp /etc/.meem-fstab.XXXXXXXX)
    cp -p /etc/fstab "$temp"
    printf '\n%s none swap sw 0 0\n' "$path" >> "$temp"
    local swap_tmp
    swap_tmp=$(mktemp /.meem-swap.XXXXXXXX)
    if ! dd if=/dev/zero of="$swap_tmp" bs=1M count="$size" status=progress || ! ln "$swap_tmp" "$path"; then
        rm -f "$swap_tmp" "$temp"
        fail "Could not allocate $path."
        return 1
    fi
    rm -f "$swap_tmp"
    chmod 600 "$path"
    if ! mkswap "$path" || ! swapon "$path"; then
        rm -f "$temp" "$path"
        fail 'Swap activation failed. fstab was not changed.'
        return 1
    fi
    if ! cmp -s /etc/fstab "$backup/fstab" || ! mv -fT "$temp" /etc/fstab; then
        swapoff "$path" && rm -f "$path"
        rm -f "$temp"
        fail 'Could not persist swap. Check swapon --show.'
        return 1
    fi
    systemctl daemon-reload
    swapon --show
}

docker_setup() {
    local pkg
    local -a deps=(docker.io docker-compose)
    for pkg in docker-ce docker-ce-cli containerd.io docker-compose-plugin podman-docker; do
        if installed "$pkg"; then
            fail "Existing $pkg detected. Do not mix Docker distributions."
            return 1
        fi
    done
    if [[ $VERSION_ID == 13 ]]; then
        deps+=(docker-cli)
    else
        echo 'Debian 12 provides the older standalone docker-compose command.'
    fi
    echo 'Docker modifies packet forwarding. Published ports may bypass UFW.'
    ask 'Install Docker and Compose from Debian and start Docker?' || return 0
    packages "${deps[@]}"
    systemctl enable --now docker
    docker --version
    docker compose version || docker-compose version
}

connection_test() {
    local speed
    echo 'External connection test: DNS, HTTPS and ICMP to speed.cloudflare.com.'
    ask 'Contact Cloudflare for diagnostics?' || return 0
    packages curl ca-certificates iputils-ping
    ip -4 route show default
    getent ahostsv4 speed.cloudflare.com | awk 'NR==1 {print "DNS: " $1}' || echo 'No IPv4 DNS response.'
    ping -c 3 -W 2 speed.cloudflare.com || echo 'No ping reply. ICMP may be filtered.'
    local -a opts=(-q -fsS --connect-timeout 6 --max-time 40 -o /dev/null)
    curl "${opts[@]}" -w 'HTTPS %{http_code} | DNS %{time_namelookup}s | first byte %{time_starttransfer}s\n' \
        'https://speed.cloudflare.com/__down?bytes=0'
    ask 'Measure one HTTP transfer each way (10 MB download + 2 MB zero-data upload)?' || return 0
    speed=$(curl "${opts[@]}" -w '%{speed_download}' 'https://speed.cloudflare.com/__down?bytes=10000000')
    awk -v s="$speed" 'BEGIN {printf "Download  %.2f Mbps\n", s*8/1000000}'
    speed=$(head -c 2000000 /dev/zero | curl "${opts[@]}" -w '%{speed_upload}' \
        -H 'Content-Type: application/octet-stream' --data-binary @- 'https://speed.cloudflare.com/__up')
    awk -v s="$speed" 'BEGIN {printf "Upload    %.2f Mbps\n", s*8/1000000}'
}

# Console UI. ANSI colour only on terminals; plain text works on a serial console.
console_style() {
    accent='' bold='' dim='' ok='' warn='' reset=''
    if [[ -t 1 && ${TERM:-dumb} != dumb && ! -v NO_COLOR ]]; then
        accent=$'\033[1;36m'; bold=$'\033[1m'; dim=$'\033[2m'
        ok=$'\033[1;32m'; warn=$'\033[1;33m'; reset=$'\033[0m'
    fi
}

menu_group() {
    local i
    printf '\n%s  %s%s\n' "$accent" "$1" "$reset"
    shift
    i=0
    while (( $# )); do
        printf '  %s%2s%s  %-28s' "$bold" "$1" "$reset" "$2"
        shift 2
        (( ++i ))
        if (( width < 72 || i % 2 == 0 || $# == 0 )); then printf '\n'; fi
    done
}

dashboard() {
    local width host vm addr usage avail
    width=$(tput cols 2>/dev/null || echo 80)
    [[ $width =~ ^[0-9]+$ ]] || width=80
    host=$(hostname 2>/dev/null || cat /proc/sys/kernel/hostname)
    vm=$(platform)
    addr=$(ip -o -4 addr show scope global 2>/dev/null | awk 'NR==1 {print $2 "  " $4}') || addr=''
    usage=$(df -h / | awk 'NR==2 {print $5}')
    avail=$(awk '/^MemAvailable:/ {printf "%.1f", $2/1048576}' /proc/meminfo)
    if [[ -n $accent ]]; then printf '\033[2J\033[H'; fi
    printf '\n  %sTechnoMeeM%s   %sSERVER TOOLKIT%s  %sv2.0%s\n' "$accent" "$reset" "$bold" "$reset" "$dim" "$reset"
    printf '  %s%s%s  /  Debian %s  /  %s\n' "$bold" "$host" "$reset" "$VERSION_ID" "$vm"
    printf '  %s%s%s    RAM avail: %s GiB    Disk used: %s\n' "$ok" "${addr:-No IPv4}" "$reset" "$avail" "$usage"
    menu_group 'SYSTEM' 1 'Server status' 2 'Essential packages' 12 'Hostname' 10 'Time zone & NTP' 18 'Swap file' 17 'Security updates'
    menu_group 'NETWORK & ACCESS' 5 'Static IPv4 & DNS' 20 'Internet speed & latency' 3 'Allow root SSH password' 4 'Disable root SSH password' 13 'New sudo user' 14 'Add SSH public key' 15 'Fail2Ban for SSH' 16 'UFW firewall'
    menu_group 'VIRTUALIZATION & TOOLS' 6 'Proxmox xterm.js' 7 'Auto-detect guest agent' 8 'QEMU Guest Agent' 9 'VMware Tools' 19 'Docker & Compose' 11 'Network tools'
    printf '\n  %s0%s   Exit       %sEnter%s   Refresh       %sh%s   Help\n\n' "$bold" "$reset" "$bold" "$reset" "$bold" "$reset"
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
        12) change_hostname ;;
        13) new_admin ;;
        14) public_key ;;
        15) protect_ssh ;;
        16) firewall ;;
        17) security_updates ;;
        18) create_swap ;;
        19) docker_setup ;;
        20) connection_test ;;
        h|H) usage ;;
        *) fail 'Invalid selection.' ;;
    esac
}

main() {
    set -euo pipefail
    export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C
    umask 077
    local task=${1:-menu} dest=/usr/local/bin/meem self choice rc
    (( $# <= 1 )) || { usage >&2; return 2; }
    case $task in
        -h|--help|help) usage; return ;;
        menu|status|--status|confirm|rollback|--install|--uninstall) ;;
        *) usage >&2; return 2 ;;
    esac
    # shellcheck source=/dev/null
    . /etc/os-release
    if [[ $task == --status || $task == status ]]; then status_report; return; fi
    (( EUID == 0 )) || { fail 'Run as root (su -) or with sudo.'; return 1; }
    [[ $ID == debian && $VERSION_ID =~ ^1[23]$ && -d /run/systemd/system ]] ||
        { fail 'Requires Debian 12 or 13 with systemd.'; return 1; }
    if command -v pveversion >/dev/null || systemd-detect-virt --quiet --container; then
        fail 'Use a Debian guest or bare-metal server, not a Proxmox host or container.'
        return 1
    fi

    # The worker already uses its own lock. A reconnect must not be blocked by
    # the old menu's file descriptor surviving an interrupted SSH connection.
    if [[ $task == confirm || $task == rollback ]]; then ip_trial "$task"; return; fi
    if [[ -L /run/meem-ip || -e /run/meem-ip ]]; then
        if [[ $task == menu ]]; then ip_trial menu; return; fi
        fail 'Finish the IPv4 trial before changing the launcher.'
        return 1
    fi

    self=$(readlink -f -- "${BASH_SOURCE[0]}")
    script_dir=$(dirname -- "$self")
    exec 9>/run/meem-setup.lock
    flock -n 9 || { fail 'Setup already running.'; return 1; }
    if [[ $task == --install ]]; then
        if [[ ! -d /usr/local/bin ]]; then install -d -m 0755 /usr/local/bin; fi
        install_meem "$self" "$dest"
        return
    fi
    [[ -t 0 && -t 1 ]] || { fail 'Use an interactive terminal. Save the script before running.'; return 1; }
    if [[ $task == --uninstall ]]; then
        managed_launcher "$dest" || { fail 'No managed launcher found.'; return 1; }
        if ask 'Remove only /usr/local/bin/meem? Server settings and packages will stay.'; then
            rm -- "$dest"
        fi
        return 0
    fi
    if [[ $self != "$dest" ]] && ! cmp -s "$self" "$dest"; then
        if ask 'Install or update the permanent command "meem" in /usr/local/bin?'; then
            if [[ ! -d /usr/local/bin ]]; then install -d -m 0755 /usr/local/bin; fi
            install_meem "$self" "$dest"
        fi
    fi
    work=$(mktemp -d /run/meem-setup.XXXXXXXX)
    trap 'rm -rf -- "$work"' EXIT
    console_style
    while :; do
        dashboard
        read -r -p "  ${accent}meem${reset} > " choice || return 0
        case "$choice" in 0|q|Q) return 0 ;; '') continue ;; esac
        printf '\n'
        set +e
        (set -e; action "$choice")
        rc=$?
        set -e
        if [[ -L /run/meem-ip || -e /run/meem-ip ]]; then
            if managed_launcher "$dest"; then echo 'Reconnect to the new IP and run: meem confirm'; fi
            return 0
        fi
        if (( rc != 0 )); then
            printf '\n  %sStopped or cancelled (code %s).%s\n' "$warn" "$rc" "$reset"
        fi
        read -r -p '  Press Enter to return to the menu... ' || return 0
    done
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    main "$@"
fi
