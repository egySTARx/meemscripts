#!/usr/bin/python3
"""Add one private IPv4 DNS source to an existing Meem Technitium setup. No web access changes."""
import fcntl
import getpass
import http.client
import ipaddress
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from urllib.parse import urlencode

RULES = Path('/etc/meem-technitium.nft')
NFT = '/usr/sbin/nft'
V4 = ipaddress.IPv4Network

def check(ok, message):
    if not ok:
        raise ValueError(message)

def api(path, token=None, **params):
    headers = {'Content-Type':'application/x-www-form-urlencoded'}
    if token:
        headers['Authorization'] = 'Bearer ' + token
    conn = http.client.HTTPConnection('127.0.0.1', 5380, timeout=15)
    try:
        conn.request('POST', '/api/'+path, urlencode(params), headers)
        resp = conn.getresponse()
        check(resp.status == 200, f'{path}: HTTP {resp.status}')
        body = json.load(resp)
        check(body.get('status')=='ok', f"{path}: {body.get('status')}. Check permissions, password and 2FA.")
        return body
    finally:
        conn.close()

def get_acl(token):
    cfg = api('settings/get',token)['response']
    check(cfg['recursion']=='UseSpecifiedNetworkACL','Not in custom ACL mode. No policy change attempted.')
    acl = cfg['recursionNetworkACL']
    check(isinstance(acl,list) and acl and all(isinstance(x,str) and not x.startswith('!') for x in acl),
          'Empty ACL or explicit denies. Review manually.')
    return acl

def normalize(acl):
    return list(ipaddress.collapse_addresses(V4(x) for x in acl))

def rules(net):
    return [f'ip saddr {net} {p} dport 53 accept comment "meem-dns-{net}-{p}"' for p in ('udp','tcp')]

def render(old,net):
    anchor='    iifname "lo" accept\n'
    check(old.count(anchor)==1 and 'table inet meem_technitium' in old and
          'udp dport 53 drop' in old and 'tcp dport { 53, 5380, 53443 } drop' in old and
          'udp dport 53 accept' in old,'Unexpected firewall or setup unfinished. No changes.')
    lines=['    '+x+'\n' for x in rules(net)]
    return old.replace(anchor,anchor+''.join(x for x in lines if x not in old.splitlines(True)))

def nft(*args):
    subprocess.run([NFT,*args],check=True,stdout=subprocess.DEVNULL)

def apply(net,token):
    check(not RULES.is_symlink() and RULES.is_file(),'Missing regular Meem rules file.')
    live=subprocess.check_output([NFT,'list','chain','inet','meem_technitium','input'],text=True)
    check('udp dport 53 accept' in live,'Live firewall is not ready.')
    old=RULES.read_text()
    new=render(old,net)
    acl=get_acl(token)
    current=normalize(acl)
    desired=normalize(acl+[str(net)])
    with tempfile.TemporaryDirectory(dir=RULES.parent,prefix='.meem-dns-') as td:
        trial=Path(td)/'trial.nft'
        trial.write_text(new)
        shutil.copymode(RULES,trial)
        nft('-c','-f',str(trial))
        delta=Path(td)/'insert.nft'
        delta.write_text(''.join('insert rule inet meem_technitium input '+x+'\n'
                                 for x in rules(net) if x not in live))
        if delta.stat().st_size:
            nft('-c','-f',str(delta))
        backup=Path(tempfile.mkdtemp(prefix='meem-dns-backup-',dir='/root'))
        shutil.copy2(RULES,backup/RULES.name)
        (backup/'recursion-acl.json').write_text(json.dumps(acl))
        print('Backup:',backup)
        changed = False
        try:
            if current!=desired:
                check(get_acl(token)==acl,'ACL changed concurrently. Retry.')
                api('settings/set',token,recursionNetworkACL=','.join(map(str,desired)))
                changed=True
            check(normalize(get_acl(token))==desired,'ACL verification failed.')
            check(RULES.read_text()==old,'Firewall file changed concurrently. Retry.')
            os.replace(trial,RULES)
            try:
                if delta.stat().st_size:
                    nft('-f',str(delta))
            except BaseException:
                shutil.copy2(backup/RULES.name,trial)
                os.replace(trial,RULES)
                raise
        except BaseException:
            if changed:
                api('settings/set',token,recursionNetworkACL=','.join(acl))
            raise
    print(f'DNS allowed from {net} on TCP/UDP 53. Existing web rules preserved.')

def main():
    check(os.geteuid()==0,'Run as root.')
    check(len(sys.argv)==2,'Usage: python3 allow-dns.py PRIVATE_IPV4_CIDR')
    net=V4(sys.argv[1],strict=True)
    check(any(net.subnet_of(V4(x)) for x in ('10.0.0.0/8','172.16.0.0/12','192.168.0.0/16')),
          'Use an RFC1918 IPv4 network.')
    check(sys.stdin.isatty(),'Interactive terminal required.')
    with open('/run/meem-technitium.lock','a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        password=getpass.getpass('Technitium admin password: ')
        otp=getpass.getpass('2FA code (Enter if disabled): ').strip()
        creds={'user':'admin','pass':password}
        if otp:
            creds['totp']=otp
        token=api('user/login',**creds)['token']
        try:
            apply(net,token)
        finally:
            try:
                api('user/logout',token)
            except Exception:
                print('Warning: check active sessions in Technitium.',file=sys.stderr)

if __name__=='__main__':
    try:
        main()
    except (OSError,ValueError,KeyError,TypeError,http.client.HTTPException,subprocess.CalledProcessError) as e:
        sys.exit(f'Stopped: {e}')
