#!/bin/bash
#=============================================================================
# InfraStack - Follow-up to hosting diagnose
# Part of InfraStack sysadmin infrastructure toolkit
#
# Description: Read-only: CPU by user, requests from given IPs, Netdata at boot,
#   and sites whose public name does not answer from the server.
# Usage: infrastack hosting followup [<site> <ip> ...]
# Author: TecnoSoul
#=============================================================================
export LC_ALL=C PATH=$PATH:/usr/sbin:/sbin
D=$(date +%d/%b/%Y)
echo "== CPU by user over 10 s ($(nproc) cores; 100 = one core)"
top -b -d 10 -n 2 -w 200 | awk '/^top -/{n++} n==2&&$1~/^[0-9]+$/{c[$2" "$12]+=$9} END{for(k in c)if(c[k]>=1)printf "%7.1f  %s\n",c[k],k}' | sort -rn | head -15
echo "== Netdata starts at boot: $(systemctl is-enabled netdata 2>&1); journal goes back to $(journalctl --no-pager -o short-iso -n +1 2>/dev/null | head -1 | cut -c1-19); boot $(uptime -s)"
while [ $# -ge 2 ]; do
  l=/var/log/virtualmin/$1_access_log; ip=$2; shift 2
  echo "== $ip on ${l##*/} today: hits, method, path, status"
  grep -F "$ip " "$l" | grep -F "[$D" | awk -v ip="$ip" '$1==ip' > /dev/shm/ts-more.$$
  awk '{split($7,q,"?");print $6,q[1],$9}' /dev/shm/ts-more.$$ | tr -d '"' | cut -c1-100 | sort | uniq -c | sort -rn | head -8
  awk -F'"' '{print substr($6,1,110)}' /dev/shm/ts-more.$$ | sort | uniq -c | sort -rn | head -4
  rm -f /dev/shm/ts-more.$$
done
echo "== sites whose public name does not answer from here"
apache2ctl -S 2>/dev/null | awk '/port 443 namevhost/{print $4}' | grep -vE '^(www|webmail|admin|mail|autoconfig|autodiscover|localhost)(\.|$)' | sort -u |
while read -r d; do curl -sk -o /dev/null -m 10 "https://$d/"; r=$?; [ $r = 0 ] || echo "  $d: curl error $r, resolves to: $(getent ahostsv4 "$d" | awk 'NR==1{print $1}')"; done
