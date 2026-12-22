#!/bin/bash
#=============================================================================
# InfraStack - fail2ban jail for WordPress logins
# Part of InfraStack sysadmin infrastructure toolkit
#
# Description: Bans an IP for a day after 10 POSTs to wp-login.php or xmlrpc.php
#   within 10 minutes. IGNORE="ip ..." adds exceptions.
#   Do not use where sites sit behind Cloudflare unless Apache logs the real IP.
# Usage: infrastack hosting wp-jail              preview who would be banned today
#        infrastack hosting wp-jail --apply      install
#        infrastack hosting wp-jail --rollback   remove
# Author: TecnoSoul
#=============================================================================
set -euo pipefail
export LC_ALL=C
N=10 WINDOW=600 BAN=1d LOGS=/var/log/virtualmin
F=/etc/fail2ban/filter.d/wordpress-auth.conf J=/etc/fail2ban/jail.d/wordpress-auth.local
die() { echo "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "run as root"
command -v fail2ban-client >/dev/null || die "fail2ban is not installed"
GW=$(ip route | awk '/^default/{print $3; exit}')
SKIP="127.0.0.1/8 ::1 $(hostname -I | xargs) $GW 192.0.64.0/18 ${IGNORE:-}"  # 192.0.64.0/18 = Jetpack
case ${1:-} in
'')
  echo "never banned: $SKIP"
  echo "IPs that reach $N login POSTs within $((WINDOW/60)) minutes, today:"
  D=$(date +%d/%b/%Y)
  { grep -hF "[$D" "$LOGS"/*_access_log || true; } | awk -v n=$N -v w=$WINDOW '
    $6=="\"POST" && $7~/\/(wp-login|xmlrpc)\.php/ {split($4,t,":");s=t[2]*3600+t[3]*60+t[4];print $1,s}' |
    sort -k1,1 -k2,2n | awk -v n=$N -v w=$WINDOW '
    $1!=p{c=0;p=$1} {c++;T[$1,c]=$2;A[$1]=c;all++; if(c>=n&&$2-T[$1,c-n+1]<=w)B[$1]=1}
    END{for(k in B){printf "%7d  %s\n",A[k],k|"sort -rn | head -40";b+=A[k];i++} close("sort -rn | head -40")
      printf "%d IPs, which sent %d of today'\''s %d login POSTs. Preview only, add --apply.\n",i,b,all}'
  ;;
--apply)
  [ ! -e "$F" ] && [ ! -e "$J" ] || die "a wordpress-auth filter or jail already exists"
  trap 'rm -f "$F" "$J"; echo "failed, files removed" >&2' ERR
  cat > "$F" <<'X'
[Definition]
failregex = ^<HOST> \S+ \S+ \[[^\]]*\] "POST [^" ?]*/(?:wp-login|xmlrpc)\.php
X
  # backend: Debian defaults to systemd, which ignores logpath
  cat > "$J" <<X
[wordpress-auth]
enabled  = true
backend  = auto
port     = http,https
filter   = wordpress-auth
logpath  = $LOGS/*_access_log
maxretry = $N
findtime = $WINDOW
bantime  = $BAN
ignoreip = $SKIP
X
  fail2ban-client -t >/dev/null
  fail2ban-client reload >/dev/null; sleep 5
  fail2ban-client status wordpress-auth
  trap - ERR
  echo "Unban someone with: fail2ban-client set wordpress-auth unbanip <ip>";;
--rollback) rm -f "$F" "$J"; fail2ban-client reload; echo "removed";;
*) die "unknown option $1";;
esac
