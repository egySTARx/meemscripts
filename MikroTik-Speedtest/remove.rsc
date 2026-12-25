# Copyright (c) 2026 TechnoMeeM | https://technomeem.com
/system scheduler remove [find where name="TMM-ORDER"]
/queue simple remove [find where name~"^TMM-(OOKLA|FAST)\$"]
/ip firewall mangle remove [find where comment~"^TMM-(OOKLA|FAST)"]
/ip firewall address-list remove [find where list~"^TMM-(CLIENTS|SERVERS|WORLD-|FAST-)" and dynamic=no and comment~"^TMM-(OOKLA|FAST)"]
/ip firewall address-list remove [find where list="TMM-FAST-USERS"]
