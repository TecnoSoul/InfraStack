#!/bin/bash
#=============================================================================
# InfraStack - Virtualmin slowness diagnosis
# Part of InfraStack sysadmin infrastructure toolkit
#
# Description: Finds where response time goes on a Virtualmin server.
#   Changes no configuration. It requests each site's home page once or twice,
#   and creates one small PHP file under /run to read OPcache status.
# Usage: infrastack hosting diagnose [site-prefix ...]
#   Prefixes select sites for a traffic breakdown (default: the 4 busiest).
# Author: TecnoSoul
#=============================================================================
export LC_ALL=C PATH=$PATH:/usr/sbin:/sbin
[ "$(id -u)" = 0 ] || { echo "Run as root"; exit 1; }
FOCUS=("$@")
LOGS=/var/log/virtualmin
T=$(mktemp -d /run/ts-slow.XXXXXX); chmod 755 "$T"; trap 'rm -rf "$T"' EXIT
sec() { printf '\n== %s\n' "$*"; }

sec "1. host $(hostname -s)  $(date '+%F %T %z')"
uptime
free -m | sed -n 1,3p
echo "pressure (share of time tasks were stalled, avg10/60/300):"
for r in cpu memory io; do printf '  %-7s' $r; head -1 /proc/pressure/$r 2>/dev/null || echo n/a; done
echo "vmstat, 5 s:"; vmstat 1 6 2>/dev/null | sed '3d'
echo "resolvers: $(awk '/^nameserver/{printf "%s ",$2}' /etc/resolv.conf)"
for h in api.wordpress.org downloads.wordpress.org; do
  s=$(date +%s%N); getent ahostsv4 $h >/dev/null; rc=$?
  echo "  lookup $h: $(( ($(date +%s%N)-s)/1000000 )) ms (rc $rc)"
done

sec "2. response time per site, in seconds (first byte)"
echo "php = / asked directly to local Apache; static = a WordPress CSS file, no PHP;"
echo "public = / through the public DNS name, the way WordPress calls itself"
IP=${IP:-$(hostname -I | awk '{print $1}')}
get() { curl -sk -o /dev/null -m 15 -w '%{time_starttransfer} %{http_code}' "$@"; }
apache2ctl -S 2>/dev/null | awk '/port 443 namevhost/{print $4}' |
  grep -vE '^(www|webmail|admin|mail|autoconfig|autodiscover|localhost)(\.|$)' | sort -u > "$T/v"
echo "$(wc -l < "$T/v") HTTPS sites, local address $IP"
while read -r d; do
  p=$(get --resolve "$d:443:$IP" "https://$d/")
  s=$(get --resolve "$d:443:$IP" "https://$d/wp-includes/css/dashicons.min.css")
  [ "${s#* }" = 200 ] || s="-"
  u=$(get "https://$d/")
  echo "$p $d ${s%% *} $u"
done < "$T/v" | sort -rn | awk 'BEGIN{printf "%8s %4s %8s %8s %4s  %s\n","php","code","static","public","code","site"}
  {printf "%8.3f %4s %8s %8.3f %4s  %s\n",$1,$2,$4,$5,$6,$3}'
echo "(code 000 = no answer within 15 s, or the connection failed)"

sec "3. Apache"
apache2ctl -M 2>/dev/null | grep -oE 'mpm_[a-z]+|http2|remoteip|status|php[0-9_.]*_module' | paste -sd' '
grep -rhE '^\s*(MaxRequestWorkers|ThreadsPerChild|ServerLimit|KeepAliveTimeout|Timeout|HostnameLookups)\b' /etc/apache2/apache2.conf /etc/apache2/mods-enabled /etc/apache2/conf-enabled 2>/dev/null | sed 's/^\s*/  /'
echo "  connections to 80/443: $(ss -Htn state established '( sport = :80 or sport = :443 )' | wc -l)"
echo "  worker limit reached, retained error logs: $(zgrep -hcE 'MaxRequestWorkers' /var/log/apache2/error.log* 2>/dev/null | awk '{s+=$1}END{print s+0}')"
echo "  last PHP timeouts / refused by site (retained logs):"
grep -lE 'AH01075|AH01071.*timed|AH02454|AH01079' $LOGS/*error_log /var/log/apache2/error.log 2>/dev/null |
  while read -r f; do echo "   $(grep -cE 'AH01075|AH01071.*timed|AH02454|AH01079' "$f") ${f##*/}"; done | sort -rn | head -10

sec "4. PHP-FPM pools"
echo "mem = real memory (PSS). cpu% = share of one core used over the workers' life."
echo "full = times the pool hit max_children (retained logs). wait = requests queued now."
# real memory and cpu per pool
for p in $(pgrep -f 'php-fpm: pool '); do
  n=$(tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | sed -n 's/^php-fpm: pool \([^ ]*\).*/\1/p'); [ -n "$n" ] || continue
  m=$(awk '/^Pss:/{print $2}' /proc/$p/smaps_rollup 2>/dev/null)
  echo "$n ${m:-0} $(ps -o cputimes=,etimes= -p "$p")"
done | awk 'NF==4{n[$1]++;m[$1]+=$2;c[$1]+=$3;if($4>e[$1])e[$1]=$4}
  END{for(k in n)print k,n[k],int(m[k]/1024),c[k],e[k]}' > "$T/ps"
zgrep -hoE '\[pool [^]]+\] server reached (pm\.)?max_children' /var/log/php*-fpm.log* 2>/dev/null |
  sed -E 's/\[pool ([^]]+)\].*/\1/' | sort | uniq -c > "$T/full"
for i in 1 2 3 4 5; do ss -xlnH | awk '$3>0{print $5,$3}'; ss -tlnH | awk '$2>0{print $4,$2}'; sleep 1; done |
  awk '$2>q[$1]{q[$1]=$2}END{for(k in q)print k,q[k]}' > "$T/q"
for f in /etc/php/*/fpm/pool.d/*.conf; do
  v=${f#/etc/php/}; v=${v%%/*}
  awk -v v="$v" -v T="$T" '
    BEGIN{while((getline l < (T"/ps"))>0){split(l,a," ");P[a[1]]=l}
          while((getline l < (T"/full"))>0){split(l,a," ");F[a[2]]=a[1]}
          while((getline l < (T"/q"))>0){split(l,a," ");Q[a[1]]=a[2]}}
    /^[ \t]*[;#]/||/^[ \t]*$/{next}
    /^\[/{gsub(/[\[\]]/,"");name=$1;next}
    {k=$0;sub(/[ \t]*=.*/,"",k);gsub(/[ \t]/,"",k);x=$0;sub(/^[^=]*=[ \t]*/,"",x);sub(/[ \t]+$/,"",x);d[k]=x}
    END{split(P[name],a," ");
      printf "%d %-18s %-4s %-9s %5s %5s %7d %7d %6.1f %5d %5d  %s\n",a[3],d["user"],v,d["pm"],d["pm.max_children"],(d["pm.max_requests"]==""?0:d["pm.max_requests"]),a[2],a[3],(a[5]?100*a[4]/a[5]:0),F[name],Q[d["listen"]],name}' "$f"
done | sort -rn | cut -d' ' -f2- |
  awk 'BEGIN{printf "%-18s %-4s %-9s %5s %5s %7s %7s %6s %5s %5s  %s\n","user","php","pm","max","reqs","workers","mem MB","cpu%","full","wait","pool"}{print}'
awk '{n+=$2;m+=$3}END{printf "total: %d workers, %d MB real memory\n",n,m}' "$T/ps"
for u in $(systemctl list-units --type=service --plain --no-legend 'php*-fpm*' | awk '{print $1}') mariadb.service; do
  echo "$u: $(systemctl show "$u" -p MemoryCurrent,MemoryMax,OOMPolicy,OOMScoreAdjust,NRestarts | paste -sd' ')"
done

sec "5. OPcache and Xdebug, per PHP version (shared by every site on that version)"
cat > "$T/o.php" <<'PHP'
<?php
$s = function_exists('opcache_get_status') ? @opcache_get_status(false) : null;
$out = ['xdebug' => extension_loaded('xdebug') ? 'LOADED mode='.ini_get('xdebug.mode') : 'no'];
if (!$s) { $out['opcache'] = 'off or not readable'; }
else {
  $m = $s['memory_usage']; $t = $s['opcache_statistics'];
  $out += ['used_MB' => round($m['used_memory']/1048576), 'free_MB' => round($m['free_memory']/1048576),
    'wasted_pct' => round($m['current_wasted_percentage'],1), 'FULL' => $s['cache_full'],
    'keys' => $t['num_cached_keys'].'/'.$t['max_cached_keys'], 'hit_pct' => round($t['opcache_hit_rate'],2),
    'misses' => $t['misses'], 'oom_restarts' => $t['oom_restarts'], 'hash_restarts' => $t['hash_restarts'],
    'interned_free_KB' => round(($s['interned_strings_usage']['free_memory'] ?? 0)/1024),
    'validate' => ini_get('opcache.validate_timestamps').'/'.ini_get('opcache.revalidate_freq').'s'];
}
echo json_encode($out);
PHP
chmod 644 "$T/o.php"
cat > "$T/f.py" <<'PY'
import socket, struct, sys
addr, script = sys.argv[1:3]
if addr.startswith('/'):
    s = socket.socket(socket.AF_UNIX); s.settimeout(5); s.connect(addr)
else:
    h, _, p = addr.rpartition(':'); s = socket.create_connection((h.strip('[]') or '127.0.0.1', int(p)), 5)
def rec(t, b): return struct.pack('!BBHHBx', 1, t, 1, len(b), 0) + b
def kv(k, v):
    f = lambda n: bytes([n]) if n < 128 else struct.pack('!I', n | 1 << 31)
    return f(len(k)) + f(len(v)) + k.encode() + v.encode()
env = dict(SCRIPT_FILENAME=script, SCRIPT_NAME='/o.php', REQUEST_METHOD='GET', REQUEST_URI='/o.php',
           SERVER_PROTOCOL='HTTP/1.1', GATEWAY_INTERFACE='CGI/1.1', QUERY_STRING='')
s.sendall(rec(1, struct.pack('!HB5x', 1, 0)) + rec(4, b''.join(kv(k, v) for k, v in env.items())) + rec(4, b'') + rec(5, b''))
f = s.makefile('rb'); out = b''
while True:
    h = f.read(8)
    if len(h) < 8: break
    _, t, _, n, pad = struct.unpack('!BBHHBx', h); b = f.read(n); f.read(pad)
    if t == 6: out += b
    if t == 3: break
body = out.partition(b'\r\n\r\n')[2].decode('utf8', 'replace').strip()
if not body.startswith('{'): sys.exit(1)
print(body)
PY
for d in /etc/php/*/fpm; do
  v=${d#/etc/php/}; v=${v%/fpm}; ok=
  pgrep -f "php-fpm: master process \($d/" >/dev/null || continue
  for f in $(ls "$d"/pool.d/www.conf "$d"/pool.d/*.conf 2>/dev/null | head -6); do
    l=$(sed -n 's/^\s*listen\s*=\s*//p' "$f" | head -1); [ -n "$l" ] || continue
    r=$(python3 -I "$T/f.py" "$l" "$T/o.php" 2>/dev/null) && { echo "PHP $v: $r"; ok=1; break; }
  done
  [ -n "$ok" ] || echo "PHP $v: could not read status from its first pools"
done

sec "6. traffic per site today (from access logs)"
D=$(date +%d/%b/%Y); H1=$(date +%d/%b/%Y:%H); H0=$(date -d '1 hour ago' +%d/%b/%Y:%H)
for f in "$LOGS"/*_access_log; do
  [ -s "$f" ] || continue
  n=${f##*/}
  tail -n 400000 "$f" | grep -F "[$D" | awk -v s="${n%_access_log}" -v a="[$H1" -v b="[$H0" '
    {t++; if(index($0,a)||index($0,b))h++; if(!($1 in I))u++; I[$1]++
     if($0~/"POST [^ ]*(wp-login|xmlrpc)\.php/)l++; if($0~/admin-ajax\.php/)j++; if($0~/wp-cron\.php/)c++
     split($7,q,"?"); if(q[1]!~/\.(css|js|png|jpe?g|gif|svg|webp|avif|woff2?|ttf|ico|mp3|mp4|map|txt|xml)$/)y++}
    END{for(k in I)if(I[k]>m){m=I[k];w=k} if(t)printf "%d %d %d %d %d %d %d %s(%d) %s\n",y,t,h,l,j,c,u,w,m,s}'
done | sort -rn | tee "$T/top" | head -25 | awk 'BEGIN{printf "%8s %8s %8s %8s %7s %7s %6s  %-28s %s\n","dynamic","total","last~2h","login","ajax","wpcron","IPs","busiest IP(hits)","site"}
  {printf "%8d %8d %8d %8d %7d %7d %6d  %-28s %s\n",$1,$2,$3,$4,$5,$6,$7,$8,$9}'
echo "login = POST to wp-login.php or xmlrpc.php. dynamic = everything that is not a static file."
[ ${#FOCUS[@]} -gt 0 ] || mapfile -t FOCUS < <(head -4 "$T/top" | awk '{print $NF}')
for p in "${FOCUS[@]}"; do
  for f in "$LOGS"/"$p"*_access_log; do
    [ -s "$f" ] || continue
    echo; echo "-- ${f##*/}: top paths / top user agents today"
    tail -n 400000 "$f" | grep -F "[$D" > "$T/l"
    awk '{split($7,q,"?");print $6,q[1],$9}' "$T/l" | tr -d '"' | cut -c1-90 | sort | uniq -c | sort -rn | head -8
    awk -F'"' '{print substr($6,1,100)}' "$T/l" | sort | uniq -c | sort -rn | head -6
  done
done

sec "7. MariaDB"
if M=$(mariadb -N -B -e "select 1" 2>&1); then
  mariadb -N -B -e "select 'data+index GB', round(sum(data_length+index_length)/1073741824,2) from information_schema.tables where engine='InnoDB'
    union all select 'MyISAM/Aria tables', count(*) from information_schema.tables where engine in ('MyISAM','Aria') and table_schema not in ('mysql','sys','information_schema','performance_schema');
    show global variables where variable_name in ('innodb_buffer_pool_size','max_connections','slow_query_log','long_query_time','query_cache_type','query_cache_size','tmp_table_size','skip_name_resolve','innodb_flush_log_at_trx_commit');
    show global status where variable_name in ('Uptime','Questions','Slow_queries','Threads_running','Threads_connected','Max_used_connections','Innodb_buffer_pool_reads','Innodb_buffer_pool_read_requests','Innodb_buffer_pool_wait_free','Created_tmp_tables','Created_tmp_disk_tables','Aborted_connects','Table_locks_waited','Innodb_row_lock_time_avg')" |
    awk -F'\t' '{printf "  %-36s %s\n",$1,$2}'
  echo "queries running over 1 s, 5 samples (user, seconds, state):"
  for i in 1 2 3 4 5; do mariadb -N -B -e "select user,time,state from information_schema.processlist where command='Query' and time>1"; sleep 1; done
else echo "no access as root: $M"; fi

sec "8. Netdata, OOM and failed services"
systemctl show netdata -p ActiveState,Result,ExecMainStartTimestamp,NRestarts | paste -sd' '
journalctl -u netdata --since '-14 days' --no-pager -o short-iso 2>/dev/null |
  grep -iE 'systemd\[1\]|fatal|killed|signal|no space' | grep -viE 'cron' | tail -12 | cut -c1-200
echo "OOM kills in the kernel log, 14 days: $(journalctl -k --since '-14 days' --no-pager 2>/dev/null | grep -ciE 'out of memory|oom-kill')"
echo "failed units: $(systemctl --failed --plain --no-legend | awk '{print $1}' | paste -sd' ')"
df -h -x tmpfs -x devtmpfs -x overlay | sed 's/^/  /'

sec "9. brute-force protection"
fail2ban-client status 2>/dev/null | tail -1
fail2ban-client status wordpress-auth 2>&1 | grep -E 'Total|File list|does not exist' | head -4
