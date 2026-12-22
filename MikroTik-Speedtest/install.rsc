# Copyright (c) 2026 TechnoMeeM | https://technomeem.com
# Ookla IPv4 diagnostic exception | RouterOS 6.49.x / 7
# EDIT this ONE subnet first. Use a test /32 for the first run.
# Read README.md. SNI is untrusted. For curated-only mode set learnTLS to false.
{
:local tmNet "CHANGE-ME"
:local learnTLS true
:if (($tmNet = "CHANGE-ME") || ($tmNet = "0.0.0.0/0")) do={ :error "Set tmNet to a subscriber IPv4 subnet first" }
:if ([:len [/queue simple find where name="TMM-OOKLA"]] > 0) do={ :error "Already installed" }
:if ([:len [/queue simple find where name="TMST-OPEN"]] > 0) do={ :error "Remove old TMST version first" }
:if ([:len [/ip firewall mangle find where comment~"^TMM-OOKLA"]] > 0) do={ :error "Check old TMM-OOKLA rules" }
:if ([:len [/ip firewall address-list find where list="TMM-CLIENTS"]] > 0) do={ :error "TMM-CLIENTS exists" }
:if ([:len [/ip firewall filter find where action=fasttrack-connection and disabled=no]] > 0) do={ :put "WARNING: check FastTrack exclusions in BOTH directions" }
/ip firewall address-list add list=TMM-CLIENTS address=$tmNet comment="TMM-OOKLA clients | technomeem.com"
:if ($learnTLS) do={
 /ip firewall mangle add chain=prerouting src-address-list=TMM-CLIENTS dst-address-type=unicast protocol=tcp dst-port=8080,5060 tls-host="*.ooklaserver.net" action=add-dst-to-address-list address-list=TMM-AUTO address-list-timeout=5m comment="TMM-OOKLA TLS | technomeem.com"
}
:foreach tmList in={"TMM-SERVERS";"TMM-AUTO"} do={
 :if (($tmList = "TMM-SERVERS") || $learnTLS) do={
  /ip firewall mangle add chain=prerouting src-address-list=TMM-CLIENTS dst-address-list=$tmList protocol=tcp dst-port=8080,5060 packet-mark=no-mark action=mark-packet new-packet-mark=TMM-OOKLA passthrough=yes comment="TMM-OOKLA up | technomeem.com"
  /ip firewall mangle add chain=prerouting src-address-list=$tmList protocol=tcp src-port=8080,5060 packet-mark=no-mark action=mark-packet new-packet-mark=TMM-OOKLA passthrough=yes comment="TMM-OOKLA down | technomeem.com"
 }
}
:local tmPrior [/queue simple find]
/queue simple add name=TMM-OOKLA target=$tmNet packet-marks=TMM-OOKLA max-limit=0/0 comment="TMM-OOKLA | technomeem.com"
:if ([:len $tmPrior] > 0) do={ /queue simple move [find where name="TMM-OOKLA"] [:pick $tmPrior 0] }
:put "TechnoMeeM | Check order after subscriber reconnect and verify counters"
}
