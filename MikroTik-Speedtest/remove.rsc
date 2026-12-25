# Copyright (c) 2026 TechnoMeeM | https://technomeem.com
/system scheduler remove [find where name="TMM-ORDER"]
/queue simple remove [find where name~"^TMM-(OOKLA|FAST)\$"]
/ip firewall mangle remove [find where comment~"^TMM-(OOKLA|FAST|LINE)"]
/ip firewall nat remove [find where comment~"^TMM-LINE"]
/ip route remove [find where comment~"^TMM-LINE"]
:if ([:pick [/system resource get version] 0 1] = "7") do={ :local c [:parse "/routing table remove [find where comment~\"^TMM-LINE\"]"]; $c }
/ip firewall address-list remove [find where list~"^TMM-(CLIENTS|SERVERS|SITES|WORLD-|FAST-)" and dynamic=no and comment~"^TMM-(OOKLA|FAST|LINE)"]
/ip firewall address-list remove [find where list="TMM-FAST-USERS"]
:put "TechnoMeeM Speedtest | removed"
