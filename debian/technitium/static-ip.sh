#!/bin/bash
# TechnoMeeM | Debian 12/13, standard ifupdown server, one routed NIC.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
case "${1:-}" in
  -h|--help) echo "Run as root: bash static-ip.sh [--preview]. After reconnecting run: python3 /run/meem-ip/confirm"; exit ;;
  ""|--preview) ;;
  *) echo "Unknown option. Use --help." >&2; exit 2 ;;
esac
(( EUID == 0 )) || { echo "Run as root (su -)." >&2; exit 1; }
. /etc/os-release
[[ $ID == debian && $VERSION_ID =~ ^1[23]$ && -d /run/systemd/system ]] || { echo "Requires Debian 12/13 with systemd." >&2; exit 1; }
for cmd in ifquery ifup ifdown systemd-run ip; do
  command -v "$cmd" >/dev/null || { echo "Missing $cmd. Only standard ifupdown is supported." >&2; exit 1; }
done
if ! command -v python3 >/dev/null || ! command -v arping >/dev/null; then
  [[ ${1:-} != --preview ]] || { echo "Preview needs python3 and iputils-arping." >&2; exit 1; }
  echo "Installing python3 and iputils-arping for address checks."
  apt-get update
  apt-get install -y --no-install-recommends python3 iputils-arping
fi
dpkg-query -W -f='${db:Status-Status}' iputils-arping 2>/dev/null | grep -qx installed || {
  echo 'Need iputils-arping (Debian arping variants use different flags).' >&2; exit 1;
}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cat > "$tmp/network.py" <<'PY'
#!/usr/bin/python3
import fcntl, json, os, re, shutil, subprocess, sys, tempfile, time
from ipaddress import IPv4Address, IPv4Interface
from pathlib import Path

MAIN = Path('/etc/network/interfaces')
DNS = Path('/etc/resolv.conf')
PENDING = Path('/run/meem-ip')
HERE = Path(__file__).resolve().parent

def run(*args, **kw):
    return subprocess.run(args, check=True, text=True, **kw)

def output(*args):
    return run(*args, stdout=subprocess.PIPE).stdout

def require(ok, msg):
    if not ok:
        raise ValueError(msg)

def check_ip(s):
    a = IPv4Address(s)
    require(0 < a.packed[0] < 224 and not a.is_loopback and not a.is_link_local,
            f'Not a unicast address: {a}')
    return a

def validate(addr, gateway, dns):
    require('/' in addr and addr.split('/')[-1].isdigit(), 'Use IP/prefix, e.g. 192.0.2.10/24')
    ip = IPv4Interface(addr)
    net = ip.network
    gw = check_ip(gateway)
    require(1 <= net.prefixlen <= 30, 'Only /1 through /30 LAN networks are supported.')
    require(gw in net and gw != check_ip(str(ip.ip)), 'Use a different gateway on this subnet.')
    for a in (ip.ip, gw):
        require(a not in (net.network_address, net.broadcast_address), 'Network or broadcast address.')
    require(1 <= len(dns) <= 3, 'Enter 1 to 3 DNS addresses.')
    for s in dns:
        require(check_ip(s) != ip.ip, 'Use an existing external DNS before installation.')
    return ip

def render(src, nic, ip, gw):
    lines = src.splitlines(keepends=True)
    target = matches = starts = 0
    result = []
    seen = set()
    for line in lines:
        words = line.split()
        if not words or words[0].startswith('#'):
            result.append(line)
            continue
        key = words[0]
        require(not line.rstrip().endswith(chr(92)) and key not in ('mapping','inherits'),
                'Complex interfaces configuration. Stopped.')
        if key == 'source' or key == 'source-directory':
            require(words in [['source','/etc/network/interfaces.d/*'],
                              ['source-directory','/etc/network/interfaces.d']], 'Custom includes unsupported.')
        if key in ('auto','allow-auto','allow-hotplug') and nic in words[1:]:
            starts += 1
        if key in ('auto','source','source-directory','iface','no-auto-down','no-scripts') or key.startswith('allow-'):
            target = False
        if key == 'iface' and words[1:3] == [nic,'inet']:
            require(len(words) == 4 and words[3] in ('dhcp','static'), 'Only DHCP or static IPv4 supported.')
            target = True
            matches += 1
            result.append(f'iface {nic} inet static\n    address {ip}\n    gateway {gw}\n')
        elif target:
            require(key in ('address','netmask','broadcast','network','gateway','dns-nameservers')
                    and key not in seen, f'Custom or repeated option: {key}. Stopped.')
            seen.add(key)
        else:
            result.append(line)
    require(matches == 1 and starts >= 1, 'Need one DHCP/static stanza with auto or allow-hotplug in /etc/network/interfaces.')
    return ''.join(result)

def resolv(src, dns):
    rest = ''.join(l for l in src.splitlines(keepends=True) if not re.match(r'^\s*nameserver\s', l))
    return ''.join(f'nameserver {s}\n' for s in dns) + rest

def atomic(path, data):
    fd, name = tempfile.mkstemp(dir=path.parent)
    try:
        with os.fdopen(fd, 'wb') as f:
            f.write(data)
            os.fchmod(f.fileno(), path.stat().st_mode & 0o777)
            f.flush()
            os.fsync(f.fileno())
        os.replace(name, path)
    finally:
        Path(name).unlink(missing_ok=True)

def current(nic):
    items = json.loads(output('ip','-j','-4','addr','show','dev',nic))
    return [f"{a['local']}/{a['prefixlen']}" for i in items for a in i['addr_info'] if a['scope']=='global']

def routes():
    return json.loads(output('ip','-j','-4','route','show','default'))

def verify(p):
    require(current(p['nic']) == [p['addr']], 'Unexpected active address.')
    require(any(r.get('dev') == p['nic'] and r.get('gateway') == p['gw'] for r in routes()),
            'Default gateway missing.')

def restore(p):
    nic = p['nic']
    subprocess.run(['timeout','30','ifdown','--force','-i',str(HERE/'trial'),nic], check=False)
    atomic(MAIN, (HERE/'interfaces.old').read_bytes())
    atomic(DNS, (HERE/'resolv.old').read_bytes())
    run('timeout','90','ifup','--force',nic)
    PENDING.unlink()
    print('Previous settings restored.')

def worker(action):
    with open(HERE/'lock','a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if PENDING.resolve() != HERE:
            require(action == 'rollback', 'Trial already closed.')
            return
        p = json.loads((HERE/'params').read_text())
        if action == 'rollback':
            restore(p)
        elif action == 'apply':
            if MAIN.read_bytes() != (HERE/'interfaces.old').read_bytes():
                PENDING.unlink()
                raise ValueError('Configuration changed before trial.')
            try:
                run('timeout','40','ifdown',p['nic'])
                run('timeout','40','ifup','-i',str(HERE/'trial'),p['nic'])
                verify(p)
                (HERE/'ready').touch()
            except Exception:
                restore(p)
                raise
        elif action == 'confirm':
            require((HERE/'ready').exists(), 'Trial is not ready.')
            verify(p)
            require(MAIN.read_bytes() == (HERE/'interfaces.old').read_bytes(), 'Configuration changed.')
            atomic(DNS, (HERE/'resolv.new').read_bytes())
            atomic(MAIN, (HERE/'trial').read_bytes())
            PENDING.unlink()
            subprocess.run(['systemctl','stop',p['unit']+'-undo.timer'], check=False)
            print('Static IPv4 and DNS saved. Backup:', HERE)

def setup(preview):
    require(not PENDING.is_symlink() and not PENDING.exists(), 'Pending trial. Confirm it or wait for rollback.')
    for service in ('NetworkManager','systemd-networkd','systemd-resolved','dhcpcd','connman'):
        require(subprocess.run(['systemctl','is-active','--quiet',service]).returncode != 0,
                f'{service} active. Refusing to mix network managers.')
    require(not Path('/etc/cloud/cloud.cfg').exists(), 'cloud-init detected. Configure networking at its source.')
    for f in (DNS, MAIN):
        require(f.is_file() and not f.is_symlink() and not os.path.ismount(f), f'Need regular file: {f}')
    require(not any(Path('/etc/network/interfaces.d').glob('*')), 'Custom interfaces.d files detected. Stopped.')
    require(not Path('/etc/systemd/system/dns.service').exists(), 'Run this before installing Technitium.')
    defaults = routes()
    require(len(defaults)==1 and 'gateway' in defaults[0], 'Need one existing IPv4 default gateway.')
    run('ip','-br','-4','addr')
    default = defaults[0]['dev']
    nic = input(f'Interface [{default}]: ').strip() or default
    require(nic == default and re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_-]{0,14}',nic),
            'Choose the primary Ethernet interface on a single-uplink server.')
    device = Path('/sys/class/net') / nic
    require((device/'type').read_text().strip() == '1' and not (device/'master').exists()
            and not any((device/x).exists() for x in ('bridge','bonding','wireless')),
            'Select a plain Ethernet device.')
    old = current(nic)
    require(len(old) == 1 and nic+'='+nic in Path('/run/network/ifstate').read_text().splitlines(),
            'Need one active IPv4 address managed by ifupdown.')
    src, names = MAIN.read_text(), DNS.read_text()
    require('cloud-init' not in src.lower(), 'Generated configuration detected.')
    addr = input(f'New IPv4/prefix [{old[0]}]: ').strip() or old[0]
    gw = input(f"Gateway [{defaults[0]['gateway']}]: ").strip() or defaults[0]['gateway']
    dns = input('Working DNS IPs before installation (space separated): ').split()
    ip = validate(addr,gw,dns)
    candidate = render(src,nic,ip,gw)
    with tempfile.NamedTemporaryFile(mode='w') as test:
        test.write(candidate)
        test.flush()
        run('ifquery','-i',test.name,nic,stdout=subprocess.DEVNULL)
        run('ifup','-n','--force','-i',test.name,nic,stdout=subprocess.DEVNULL)
    if addr.split('/')[0] != old[0].split('/')[0]:
        run('arping','-D','-I',nic,'-c','3',str(ip.ip))
    print(f'{nic}: {old[0]} -> {ip} | gateway {gw} | DNS {" ".join(dns)}')
    print('Reserve the IP outside the DHCP pool. ARP cannot detect offline devices.')
    if preview:
        print(candidate)
        return
    print('SSH may disconnect. Reconnect to', ip.ip, 'and confirm as root within 3 minutes:')
    confirm = ('meem confirm' if os.environ.get('MEEM_TOOLKIT') == '1'
               else 'python3 /run/meem-ip/confirm')
    print('    ' + confirm)
    print('Without confirmation, the old profile is restored. Do not reboot during the trial.')
    if input('Start the temporary IP trial? [y/N] ').strip().lower() not in ('y', 'yes', 'apply'):
        return
    d = Path(tempfile.mkdtemp(prefix='meem-ip-',dir='/root'))
    unit = 'meem-ip-'+str(time.time_ns())
    (d/'params').write_text(json.dumps(dict(nic=nic, addr=str(ip), gw=gw, unit=unit)))
    (d/'interfaces.old').write_text(src)
    (d/'resolv.old').write_text(names)
    (d/'trial').write_text(candidate)
    (d/'resolv.new').write_text(resolv(names,dns))
    shutil.copyfile(__file__,d/'confirm')
    PENDING.symlink_to(d)
    print('Backup:', d, flush=True)
    try:
        run('systemd-run','--unit='+unit+'-undo','--on-active=180s','--timer-property=AccuracySec=1s',
            '--property=RemainAfterExit=yes',
            '/usr/bin/python3',str(d/'confirm'),'rollback')
    except Exception:
        PENDING.unlink()
        raise
    run('systemd-run','--unit='+unit+'-apply','--property=RemainAfterExit=yes','/usr/bin/python3',str(d/'confirm'),'apply')
    print('Check the new connection, then run:', confirm)

if __name__ == '__main__':
    try:
        if Path(__file__).name == 'confirm':
            worker(sys.argv[1] if len(sys.argv)>1 else 'confirm')
        else:
            setup('--preview' in sys.argv)
    except (ValueError,OSError,subprocess.CalledProcessError,EOFError) as e:
        sys.exit(f'Stopped: {e}')
PY
python3 "$tmp/network.py" "$@" </dev/tty
