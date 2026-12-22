"""Copyright 2026 TechnoMeeM | https://technomeem.com"""
import argparse, csv, re, urllib.request, io
from pathlib import Path

URL = "https://gist.githubusercontent.com/stas-sl/eecfbf3ba2497d1171dcb28cc0fb73ee/raw/speedtest-servers.csv"
def build(stream, countries):
    hosts = set()
    for row in csv.DictReader(stream):
        if countries and row["cc"].upper() not in countries:
            continue
        host, _, port = (row.get("host") or "").lower().rpartition(":")
        if port not in ("8080", "5060") or len(host) > 253:
            continue
        if re.fullmatch(r"(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}",host):
            hosts.add(host)
    if not hosts:
        raise ValueError("No valid hostnames in selection")
    return sorted(hosts)

if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("countries", nargs="*", help="ISO codes, omit for global")
    p.add_argument("--csv", help="Local reviewed CSV with cc and host columns")
    args = p.parse_args()
    if args.csv:
        raw = Path(args.csv).read_bytes()
    else:
        with urllib.request.urlopen(URL, timeout=45) as response:
            raw = response.read(16000001)
    if len(raw)>16000000:
        raise ValueError("Input too large")
    hosts = build(io.StringIO(raw.decode("utf-8-sig")), {c.upper() for c in args.countries})
    with open("servers.rsc","w",encoding="ascii") as out:
        print("# TechnoMeeM | technomeem.com - Review DNS names before import",file=out)
        for h in hosts:
            print(f'/ip firewall address-list add list=TMM-SERVERS address={h} comment="TMM-OOKLA CSV | technomeem.com"',file=out)
    print(len(hosts),"hosts. Review servers.rsc and router capacity before import.")
