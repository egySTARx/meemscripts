# Copyright (c) 2026 TechnoMeeM | https://technomeem.com
# Remove only TechnoMeeM objects. Manual entries are retained.
/queue simple remove [find where name="TMM-OOKLA" and comment="TMM-OOKLA | technomeem.com"]
/ip firewall mangle remove [find where comment~"^TMM-OOKLA .*technomeem.com"]
/ip firewall address-list remove [find where list="TMM-CLIENTS" and comment="TMM-OOKLA clients | technomeem.com"]
/ip firewall address-list remove [find where list~"^TMM-WORLD-" and dynamic=no and comment="TMM-OOKLA global | technomeem.com"]
/ip firewall address-list remove [find where list="TMM-SERVERS" and dynamic=no and comment="TMM-OOKLA CSV | technomeem.com"]
