#!/bin/bash
# TechnoMeeM | Dedicated Debian 12/13 DNS server. Fresh installation, or resume this installer.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
for arg in "$@"; do
case "$arg" in
  -h|--help) echo "As root: bash install-technitium.sh [--routers] [--resume]. Use --resume only after an interrupted run of this installer."; exit ;;
  --routers|--resume) ;;
  *) echo "Unknown option. Use --help." >&2; exit 2 ;;
esac
done
(( EUID == 0 )) || { echo 'Run as root (su -).' >&2; exit 1; }
. /etc/os-release
[[ $ID == debian && $VERSION_ID =~ ^1[23]$ && -d /run/systemd/system ]] || { echo 'Requires Debian 12/13 and systemd.' >&2; exit 1; }
[[ ! -L /run/meem-ip && ! -e /run/meem-ip ]] || { echo 'First confirm the IP: python3 /run/meem-ip/confirm'; exit 1; }
[[ -f /etc/resolv.conf && ! -L /etc/resolv.conf ]] || { echo 'Requires a regular resolv.conf.' >&2; exit 1; }
for service in NetworkManager systemd-resolved systemd-networkd firewalld ufw; do
  if systemctl is-active --quiet "$service"; then echo "Unsupported on this dedicated-server setup: $service"; exit 1; fi
done
if [[ $VERSION_ID == 13 ]]; then libs=(libicu76 libssl3t64); else libs=(libicu72 libssl3); fi
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends curl ca-certificates procps python3 nftables iproute2 \
  bind9-dnsutils tar gzip passwd libc6 libgcc-s1 libgssapi-krb5-2 libstdc++6 tzdata zlib1g "${libs[@]}"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cat > "$tmp/setup.py" <<'PY'
import fcntl, getpass, http.client, ipaddress, json, os, re, shutil, subprocess, sys, tempfile, time
from pathlib import Path
from urllib.parse import urlencode

STATE = Path('/root/meem-technitium')
RULES = Path('/etc/meem-technitium.nft')
NFT = Path('/etc/nftables.conf')
UNIT = Path('/etc/systemd/system/dns.service')
DROP = Path(str(UNIT)+'.d/30-meem.conf')
DNS = Path('/etc/resolv.conf')
VENDOR = 'https://download.technitium.com/dns/install.sh'
INCLUDE = f'include "{RULES}"'

def require(value, message):
    if not value:
        raise ValueError(message)

def run(*args, **kw):
    return subprocess.run(args, check=True, text=True, **kw)

def output(*args):
    return run(*args, stdout=subprocess.PIPE).stdout

def write(path, text):
    fd, name = tempfile.mkstemp(dir=path.parent)
    try:
        with os.fdopen(fd,'w') as f:
            f.write(text)
            os.fchmod(f.fileno(), path.stat().st_mode & 0o777 if path.exists() else 0o644)
            f.flush()
            os.fsync(f.fileno())
        os.replace(name,path)
    finally:
        Path(name).unlink(missing_ok=True)

def networks(raw):
    nets = [ipaddress.IPv4Network(s,strict=True) for s in raw.replace(',',' ').split()]
    require(nets and all(n.prefixlen >= 8 and 0 < n.network_address.packed[0] < 224
                         and not n.network_address.is_loopback for n in nets),
            'Provide explicit IPv4 networks (/8 or narrower) or single hosts.')
    return list(ipaddress.collapse_addresses(nets))

def csv(nets):
    return ','.join(str(n) for n in nets)

def server_ips():
    return [a['local'] for dev in json.loads(output('ip','-j','-4','addr','show'))
            for a in dev['addr_info'] if a.get('scope') == 'global']

HOOK = Path('/etc/network/if-up.d/meem-technitium')

def bridge(ip):
    for dev in json.loads(output('ip','-j','-4','addr','show')):
        for a in dev['addr_info']:
            if a['local']==ip:
                nic=dev['ifname']
                require(re.fullmatch(r'[a-zA-Z0-9][a-zA-Z0-9_.-]{0,14}',nic) and HOOK.parent.is_dir()
                        and nic+'='+nic in Path('/run/network/ifstate').read_text().splitlines(),
                        'Router mode requires an active ifupdown interface.')
                return nic,ipaddress.IPv4Interface(f"{ip}/{a['prefixlen']}")
    raise ValueError('Could not detect the bridge subnet.')

def wizard(server):
    count=int(input('Number of MikroTik routers (include bridged EoIP): '))
    require(1<=count<=256,'Invalid count.')
    routes={}
    for i in range(1,count+1):
        gw=ipaddress.IPv4Address(input(f'Router {i} bridge IP (without prefix): ').strip())
        require(gw in server.network and gw not in routes.values() and
                gw not in (server.ip,server.network.network_address,server.network.broadcast_address),
                'Enter a unique router IP on the same LAN as the server.')
        raw=input(f'All customer CIDRs behind {gw} (space or comma separated): ')
        for field in raw.replace(',',' ').split():
            net=networks(field)[0]
            require(not net.overlaps(server.network) and not any(net.overlaps(n) for n in routes),
                    f'Overlapping or repeated customer network: {net}')
            routes[net]=gw
        require(gw in routes.values(),'Enter at least one network per router.')
    print('ALL lets every subscriber reach the HTTPS sign-in page. Router IPs get DNS only.')
    choice=input('HTTPS sources: ALL or trusted IPs/CIDRs: ').strip()
    if choice=='ALL':
        admin=list(routes)
        extra=input('Extra management IPs (optional, Enter to skip): ').strip()
        if extra:
            admin+=networks(extra)
    else:
        admin=networks(choice)
    hosts=[ipaddress.IPv4Network(g) for g in set(routes.values())]
    allowed=list(ipaddress.collapse_addresses(list(routes)+hosts+admin))
    for net,gw in routes.items():
        print(f'  {net} via {gw}')
    return routes,allowed,list(ipaddress.collapse_addresses(admin))

def exports(ip,routes,admin):
    files={}
    for gw in dict.fromkeys(routes.values()):
        lines=[f'# Review on {gw} only. Apply after return routes are active.',
               '{','  :local masq [/ip firewall nat find where chain=srcnat and action=masquerade and disabled=no and dynamic=no]',
               '  :if ([:len $masq] = 0) do={ :error "No active static masquerade rule" }',
               '  :local anchor [:pick $masq 0]']
        for net,hop in routes.items():
            if hop!=gw:
                continue
            web=any(net.overlaps(m) for m in admin)
            for proto,ports in [('udp','53'),('tcp','53,53443' if web else '53')]:
                tag=f'Meem {ip} {net} {proto} {ports}'
                lines += [f'  :if ([:len [/ip firewall nat find where comment="{tag}"]] = 0) do={{',
                          f'    /ip firewall nat add chain=srcnat action=accept src-address={net} dst-address={ip} protocol={proto} dst-port={ports} place-before=$anchor comment="{tag}"',
                          '  }']
        files[f'router-{gw}.rsc']='\n'.join(lines+['}',''])
    return files

def check_routes(nic,routes):
    missing=dict(routes)
    for row in json.loads(output('ip','-j','-4','route','show','table','main')):
        if row.get('dst','default')=='default':
            continue
        old=ipaddress.IPv4Network(row['dst'])
        for net,gw in routes.items():
            if old.overlaps(net):
                require(old==net and row.get('gateway')==str(gw) and row.get('dev')==nic,
                        f'Route conflict: {old} and {net}. Review ip -4 route.')
                missing.pop(net,None)
    return missing

def hook(nic,routes):
    lines=['#!/bin/sh','set -eu',f'[ "$IFACE" = "{nic}" ] && [ "$ADDRFAM" = inet ] || exit 0']
    for net,gw in routes.items():
        lines+=[f'if [ -z "$(ip -4 route show exact {net})" ]; then',
                f'    ip -4 route add {net} via {gw} dev {nic} proto static','fi']
    return '\n'.join(lines)+'\n'

def apply_routes(nic,routes,files,resume):
    body=hook(nic,routes)
    existing=os.path.lexists(HOOK)
    if existing:
        require(resume and not HOOK.is_symlink() and HOOK.read_text()==body,
                'Existing return route hook differs. Review it first.')
    added=[]
    created=False
    try:
        for net,gw in check_routes(nic,routes).items():
            args=[str(net),'via',str(gw),'dev',nic,'proto','static']
            run('ip','-4','route','add',*args)
            added.append(args)
        if not existing:
            write(HOOK,body)
            created=True
        HOOK.chmod(0o755)
        for name,data in files.items():
            write(STATE/name,data)
    except BaseException:
        if created:
            HOOK.unlink(missing_ok=True)
        for args in reversed(added):
            subprocess.run(['ip','-4','route','del',*args],check=False)
        raise

def tls_probe():
    import hashlib,ssl,socket
    # Local certificate inspection only. No login or credentials on this connection.
    ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname=False
    ctx.verify_mode=ssl.CERT_NONE
    for _ in range(30):
        try:
            with socket.create_connection(('127.0.0.1',53443),timeout=3) as sock:
                with ctx.wrap_socket(sock,server_hostname='localhost') as tls:
                    print('Console certificate SHA-256:',hashlib.sha256(tls.getpeercert(binary_form=True)).hexdigest())
                    return
        except OSError:
            time.sleep(1)
    raise ValueError('HTTPS is not listening on TCP 53443.')

def upstream(raw, local):
    a = ipaddress.IPv4Address(raw)
    require(0 < a.packed[0] < 224 and not a.is_loopback and not a.is_link_local and str(a) not in local,
            'Use an independent upstream server. Do not forward DNS to yourself.')
    return str(a)

def firewall(allowed=None, mgmt=None, secure=False):
    ports='53443' if secure else '{ 5380, 53443 }'
    permit = ''
    if allowed:
        permit = f'''    ip saddr {{ {csv(allowed)} }} udp dport 53 accept
    ip saddr {{ {csv(allowed)} }} tcp dport 53 accept
    ip saddr {{ {csv(mgmt)} }} tcp dport {ports} accept
'''
    return '''table inet meem_technitium
delete table inet meem_technitium
table inet meem_technitium {
  chain input {
    type filter hook input priority -10; policy accept;
    iifname "lo" accept
''' + permit + '''    tcp dport { 53, 5380, 53443 } drop
    udp dport 53 drop
  }
}
'''

def load_rules(text):
    tmp = Path(__file__).parent/'check.nft'
    tmp.write_text(text)
    run('nft','-c','-f',str(tmp))
    write(RULES,text)
    run('nft','-f',str(RULES))

def protect():
    load_rules(firewall())
    if INCLUDE not in NFT.read_text().splitlines():
        test = Path(__file__).parent/'boot.nft'
        test.write_text(NFT.read_text()+'\n'+INCLUDE+'\n')
        run('nft','-c','-f',str(test))
        write(NFT,test.read_text())
    run('nft','-c','-f',str(NFT))
    run('systemctl','enable','nftables.service')
    DROP.parent.mkdir(exist_ok=True)
    write(DROP,'''[Unit]
After=nftables.service
[Service]
LimitNOFILE=65536
ExecStartPre=+/usr/sbin/nft -f /etc/meem-technitium.nft
''')
    run('systemctl','daemon-reload')

def api(path, token=None, **values):
    headers = {'Content-Type':'application/x-www-form-urlencoded'}
    if token:
        headers['Authorization'] = 'Bearer '+token
    conn = http.client.HTTPConnection('127.0.0.1',5380,timeout=10)
    try:
        conn.request('POST','/api/'+path,urlencode(values),headers)
        response = conn.getresponse()
        require(response.status == 200, f'HTTP {response.status} at {path}')
        data = json.load(response)
        require(data.get('status') == 'ok', f'API failed: {path}. Check credentials and dns.service logs.')
        return data
    finally:
        conn.close()

def settings(allowed, upstreams):
    return dict(recursion='UseSpecifiedNetworkACL',recursionNetworkACL=csv(allowed),
                forwarders=','.join(upstreams),forwarderProtocol='Udp',concurrentForwarding='false',
                forwarderTimeout='1000',forwarderRetries='1',serveStale='true',serveStaleTtl='259200',
                serveStaleAnswerTtl='30',serveStaleResetTtl='30',cacheMaximumEntries='200000',
                qpmPrefixLimitsIPv4='32|3000|3000|24|100000|100000',loggingType='File',
                logQueries='false',maxLogFileDays='7',maxStatFileDays='30')

def configure(password, allowed, upstreams, secure=False):
    for _ in range(60):
        try:
            status = api('status')
            break
        except (OSError,http.client.HTTPException):
            time.sleep(1)
    else:
        raise ValueError('Web console did not start. See journalctl -u dns.service.')
    default = status['hasDefaultCredentials']
    token = None

    def login(secret):
        return api('user/login',**{'user':'admin','pass':secret})['token']
    try:
        token = login('admin' if default else password)
        if default:
            api('user/changePassword',token,**{'pass':'admin','newPass':password})
            try:
                api('user/logout',token)
            except ValueError:
                pass  # Password change may already invalidate this session.
            token = login(password)
        require(api('status')['hasDefaultCredentials'] is False, 'Default credentials still active.')
        payload=settings(allowed,upstreams)
        if secure:
            payload.update(webServiceEnableTls='true',webServiceUseSelfSignedTlsCertificate='true',
                           webServiceHttpToTlsRedirect='false',webServiceTlsPort='53443')
        api('settings/set',token,**payload)
        if secure:
            tls_probe()
        active = api('settings/get',token)['response']
        if secure:
            require(active['webServiceEnableTls'] and active['webServiceTlsPort']==53443,
                    'Check HTTPS settings.')
        require(active['recursion']=='UseSpecifiedNetworkACL' and
                networks(','.join(active['recursionNetworkACL'])) == allowed,
                'Recursion ACL mismatch.')
        require(active['forwarders']==upstreams and active['concurrentForwarding'] is False,
                'Forwarder readback mismatch.')
        require(active['cacheMaximumEntries']==200000 and active['serveStale'] is True
                and active['logQueries'] is False,'Cache or query logging mismatch.')
    finally:
        if token:
            try:
                api('user/logout',token)
            except (OSError,ValueError,http.client.HTTPException):
                print('Warning: could not end the API session.',file=sys.stderr)

def probe(ip, tcp=False):
    result = output('dig','+time=5','+tries=1','+short','+tcp' if tcp else '+notcp',
                    '+ignore','@'+ip,'example.com','A')
    require(any(re.fullmatch(r'(?:[0-9]{1,3}\.){3}[0-9]{1,3}',s) and ipaddress.IPv4Address(s)
                for s in result.splitlines()),'No example.com A answer via '+ip)

def install(resume,secure=False):
    require(NFT.is_file() and not NFT.is_symlink() and not os.path.ismount(DNS),'Check nftables.conf and resolv.conf.')
    require(not os.path.lexists('/run/meem-ip'), 'IP confirmation pending.')
    if resume:
        require((STATE/'pending').is_file(), 'No interrupted installation to resume.')
    else:
        require(not any(p.exists() for p in (STATE,RULES,DROP,UNIT,Path('/etc/dns'),Path('/opt/technitium/dns'))),
                'Existing installation or backup detected. Use --resume only for an interrupted setup.')
        require(not output('nft','list','tables').strip(), 'Existing nftables tables detected. Use a clean dedicated VM.')
        require(not output('ss','-H','-lntup','( sport = :53 or sport = :5380 or sport = :53443 )').strip(),
                'Port 53, 5380 or 53443 is in use. Inspect ss -lntup.')
    ips = server_ips()
    require(len(ips)==1,'Use a dedicated VM with one global-scope IPv4 address.')
    require(not output('ip','-4','-o','addr','show','dynamic','scope','global').strip(),'Set a static IP first.')
    print('Server:',ips[0], '| Enter source IPs/CIDRs as seen here, after any NAT.')
    if resume:
        require((STATE/'routers-mode').exists()==secure,'Use the same mode when resuming.')
    if secure:
        nic,server=bridge(ips[0])
        print('Bridge / EoIP:',server,nic)
        routes,allowed,mgmt=wizard(server)
        check_routes(nic,routes)
        files=exports(ips[0],routes,mgmt)
        print('Will add persistent routes. Check the return path to your SSH client before INSTALL.')
        require(resume or not os.path.lexists(HOOK),'Existing route hook detected.')
    else:
        mgmt = networks(input('Management IPs/CIDRs (DNS + web, prefer /32): '))
        clients = networks(input('Customer IPs/CIDRs (DNS only): '))
        allowed = list(ipaddress.collapse_addresses(mgmt+clients))
    require(all(n.prefixlen>=8 for n in allowed),'Combined network is too broad.')
    primary = upstream(input('Primary ISP DNS IP: ').strip(), ips)
    secondary = upstream(input('Secondary DNS IP [1.1.1.1]: ').strip() or '1.1.1.1',ips)
    require(primary!=secondary, 'Use two different DNS servers.')
    if secure:
        for addr in (primary,secondary):
            require(all(ipaddress.IPv4Address(addr) not in net for net in routes),
                    'Use forwarders outside customer networks.')
    print('DNS clients:',csv(allowed),'| Admin:',csv(mgmt),'| Forwarders:',primary,secondary)
    print('Probing both forwarders before changing resolver settings ...')
    for address in [primary,secondary]:
        probe(address)
    password = getpass.getpass('Technitium admin password (new or current, 12+ characters): ')
    require(len(password)>=12 and password == getpass.getpass('Repeat password: '),'Short or mismatched password.')
    if input('Type INSTALL to continue: ') != 'INSTALL':
        return
    vendor = Path(__file__).parent/'vendor.sh'
    if not UNIT.exists():
        run('curl','-q','--proto','=https','--proto-redir','=https','-fsSL','--retry','3','--max-time','90',VENDOR,'-o',str(vendor))
        run('bash','-n',str(vendor))
        print('Upstream installer SHA256:',output('sha256sum',str(vendor)).split()[0],flush=True)
    if not resume:
        STATE.mkdir(mode=0o700)
        shutil.copy2(DNS,STATE/'resolv.conf')
        shutil.copy2(NFT,STATE/'nftables.conf')
        if secure:
            (STATE/'routers-mode').touch()
        (STATE/'pending').touch()
    try:
        protect()
        if not UNIT.exists():
            run('bash',str(vendor),stdin=subprocess.DEVNULL)
        require(UNIT.is_file(),'Vendor installer did not create dns.service.')
        run('systemctl','daemon-reload')
        run('systemctl','enable','dns.service')
        run('systemctl','restart','dns.service')
        run('systemctl','is-active','--quiet','dns.service')
        configure(password,allowed,[primary,secondary],secure)
        for tcp in (False,True):
            probe('127.0.0.1',tcp)
        write(DNS,'nameserver 127.0.0.1\n')
        run('timeout','15','getent','ahostsv4','example.com',stdout=subprocess.DEVNULL)
        load_rules(firewall(allowed,mgmt,secure))
        run('nft','-c','-f',str(NFT))
        if secure:
            apply_routes(nic,routes,files,resume)
        (STATE/'pending').unlink()
    except BaseException:
        print('Incomplete. Restoring resolver and attempting to keep DNS and web local only. Check journalctl -u dns, then use --resume.',file=sys.stderr)
        try:
            write(DNS,(STATE/'resolv.conf').read_text())
        finally:
            load_rules(firewall())
        raise
    print('Local UDP/TCP tests passed. Check from allowed and denied devices.')
    if secure:
        print(f'HTTPS console: https://{ips[0]}:53443/ - verify fingerprint before signing in.')
        print(f'Review {STATE}/router-*.rsc on each matching router. No MikroTik was changed.')
        return
    print(f'Admin via trusted management network: http://{ips[0]}:5380/ (prefer an SSH tunnel).')

if __name__ == '__main__':
    try:
        with open('/run/meem-technitium.lock','a') as lock:
            fcntl.flock(lock,fcntl.LOCK_EX | fcntl.LOCK_NB)
            install('--resume' in sys.argv, '--routers' in sys.argv)
    except (OSError,KeyError,ValueError,TypeError,subprocess.CalledProcessError,http.client.HTTPException,EOFError) as e:
        sys.exit(f'Stopped: {e}')
PY
python3 "$tmp/setup.py" "$@" </dev/tty
