#!/usr/bin/env bash
# Offline tests. No package writes, real networking, host service changes or root needed.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
for script in *.sh debian/*.sh debian/technitium/*.sh tests/*.sh; do bash -n "$script"; done
bash debian/setup.sh --help >/dev/null
if bash debian/setup.sh --invalid >/dev/null 2>&1; then exit 1; fi
# shellcheck source=../debian/setup.sh
source debian/setup.sh
printf '%s\n' 'Include /etc/ssh/sshd_config.d/*.conf' 'PasswordAuthentication no' > "$tmp/original"
render_ssh "$tmp/original" allow 192.0.2.0/24 > "$tmp/candidate"
grep -qx 'Match User root Address 192.0.2.0/24' "$tmp/candidate"
grep -qx '    PasswordAuthentication yes' "$tmp/candidate"
grep -qx '    KbdInteractiveAuthentication no' "$tmp/candidate"
render_ssh "$tmp/candidate" allow 192.0.2.0/24 > "$tmp/repeat"
cmp "$tmp/candidate" "$tmp/repeat"
render_ssh "$tmp/candidate" keys NONE > "$tmp/keys"
if grep -q 'PermitRootLogin yes' "$tmp/keys"; then exit 1; fi
render_ssh "$tmp/original" allow ALL > "$tmp/global"
[[ $(grep -c '^Match' "$tmp/global") == 1 ]]
render_ssh "$tmp/original" allow 2001:db8::1 > "$tmp/v6"
grep -qx 'Match User root Address 2001:db8::1/128' "$tmp/v6"
for bad in '*' '1.1.1.2/24' '0.0.0.0/0' '192.0.2.257' '::/0' $'10.0.0.1\nMatch all'; do
    if render_ssh "$tmp/original" allow "$bad" >/dev/null 2>&1; then exit 1; fi
done
printf 'Match User ops\n    PermitTTY no\n' > "$tmp/custom"
if render_ssh "$tmp/custom" keys NONE >/dev/null 2>&1; then exit 1; fi
printf 'Port 2222\n' >> "$tmp/repeat"
if render_ssh "$tmp/repeat" keys NONE >/dev/null 2>&1; then exit 1; fi
echo 'PASS  syntax, SSH rendering, scope, existing rules and repeated runs'

# Exercise the real OpenSSH parser when available. Use an ephemeral key and no host includes.
if [[ -x /usr/sbin/sshd && -d /run/sshd ]]; then
    ssh-keygen -q -t ed25519 -N '' -f "$tmp/key"
    printf 'HostKey %s/key\nPasswordAuthentication no\n' "$tmp" > "$tmp/base"
    render_ssh "$tmp/base" allow 192.0.2.0/24 > "$tmp/live"
    /usr/sbin/sshd -t -f "$tmp/live"
    ssh_probe "$tmp/live" 192.0.2.10 allow
    ssh_probe "$tmp/live" 198.51.100.3 keys
    /usr/sbin/sshd -T -f "$tmp/live" -C user=nobody,host=localhost,addr=192.0.2.10 > "$tmp/normal"
    grep -qx 'passwordauthentication no' "$tmp/normal"
    echo 'PASS  OpenSSH parser and effective settings'
else
    echo 'SKIP  real sshd checks require openssh-server and /run/sshd'
fi

# Sandbox the timer helper. Never invoke it with system paths in a test.
make_recovery "$tmp"
bash -n "$tmp/recover"
python3 - "$tmp" <<'PY'
from pathlib import Path
import sys
d = Path(sys.argv[1])
s = (d/'recover').read_text()
s = s.replace('/etc/ssh/', str(d) + '/').replace('/usr/sbin/sshd', 'true')
s = s.replace('systemctl reload ssh.service', 'touch reloaded')
assert '/etc/ssh' not in s and 'systemctl' not in s
(d/'sandbox').write_text(s)
PY
cp "$tmp/original" "$tmp/before"
cp "$tmp/candidate" "$tmp/sshd_config"
touch "$tmp/pending"
bash "$tmp/sandbox"
cmp "$tmp/before" "$tmp/sshd_config"
[[ -e $tmp/reloaded && ! -e $tmp/pending ]]
cp "$tmp/candidate" "$tmp/sshd_config"
touch "$tmp/pending"
bash "$tmp/sandbox" keep
bash "$tmp/sandbox"
cmp "$tmp/candidate" "$tmp/sshd_config"
touch "$tmp/pending"
echo changed > "$tmp/sshd_config"
if bash "$tmp/sandbox" 2>/dev/null; then exit 1; fi
grep -qx changed "$tmp/sshd_config"
echo 'PASS  recovery, confirmation, protection against concurrent edits'

(
    ask() { return 0; }
    installed() { [[ $1 == curl || -e $tmp/apt-done ]]; }
    apt-get() {
        echo "$*" >> "$tmp/apt-calls"
        if [[ $1 == install ]]; then touch "$tmp/apt-done"; fi
    }
    packages curl wget nano sudo
    packages curl wget nano sudo
    [[ $(wc -l < "$tmp/apt-calls") == 2 ]]
    grep -qx 'install -y --no-install-recommends --no-remove wget nano sudo' "$tmp/apt-calls"
)
(
    packages() { echo "$*" >> "$tmp/pkg"; }
    systemctl() { echo "$*" >> "$tmp/units"; }
    ask() { return 0; }
    guest_tools vmware
    guest_tools kvm
    grep -qx 'open-vm-tools' "$tmp/pkg"
    grep -qx 'qemu-guest-agent' "$tmp/pkg"
    grep -qx 'enable --now open-vm-tools.service' "$tmp/units"
    if guest_tools none 2>/dev/null; then exit 1; fi
)
echo 'PASS  mocked package selection and VM agent selection'

helper=debian/technitium/static-ip.sh
expected=$(sed -n 's/^    local hash=//p' debian/setup.sh)
printf '%s  %s\n' "$expected" "$helper" | sha256sum -c -
python3 - "$helper" <<'PY'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
body = path.read_text().split("<<'PY'\n", 1)[1].split("\nPY\n", 1)[0]
ns = dict(__name__="test", __file__=str(path))
exec(compile(body, str(path), "exec"), ns)
addr = ns['validate']('192.0.2.10/24','192.0.2.1',['192.0.2.2'])
src = "auto lo\niface lo inet loopback\nallow-hotplug ens18\niface ens18 inet dhcp\n"
candidate = ns['render'](src, 'ens18', addr, '192.0.2.1')
assert 'address 192.0.2.10/24' in candidate and 'iface lo inet loopback' in candidate
assert ns['render'](candidate,'ens18',addr,'192.0.2.1') == candidate
for ip, gw in [('192.0.2.0/24','192.0.2.1'),('192.0.2.10/24','198.51.100.1'),
               ('192.0.2.10/24','192.0.2.10'), ('192.0.2.255/24','192.0.2.1')]:
    try:
        ns['validate'](ip,gw,['192.0.2.2'])
    except ValueError:
        continue
    raise AssertionError(ip)
print('PASS  static IPv4 validation and idempotence')
PY
