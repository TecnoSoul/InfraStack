#!/bin/bash
#=============================================================================
# InfraStack - Release idle PHP-FPM workers
# Part of InfraStack sysadmin infrastructure toolkit
#
# Description: Switches the pools of quiet sites to pm = ondemand.
# Usage: infrastack hosting fpm-quiet <user> ...           preview
#        infrastack hosting fpm-quiet --apply <user> ...   apply
#        infrastack hosting fpm-quiet --rollback           restore the last change
#   Sites are matched by the start of the pool's Unix user.
# Options: --children N (only ever lowers a limit)  --idle 60s  --requests 500  --slowlog 5s
# Author: TecnoSoul
#=============================================================================
set -euo pipefail
export PATH=$PATH:/usr/sbin:/sbin
ETC=${FPM_ETC:-/etc/php}; BK=${FPM_BACKUP:-/root/fpm-quiet-backup}
CH=9999 IDLE=60s REQ=500 SLOW='' MODE=preview; WANT=()
die() { echo "ERROR: $*" >&2; exit 1; }
while [ $# -gt 0 ]; do case $1 in
  --apply) MODE=apply;; --rollback) MODE=rollback;;
  --children) CH=${2:?}; shift;; --idle) IDLE=${2:?}; shift;;
  --requests) REQ=${2:?}; shift;; --slowlog) SLOW=${2:?}; shift;;
  -*) die "unknown option $1";; *) WANT+=("$1");; esac; shift; done
[ "$(id -u)" = 0 ] || die "run as root"
[[ $CH =~ ^[1-9][0-9]*$ && $REQ =~ ^[0-9]+$ && $IDLE =~ ^[0-9]+[smh]?$ && $SLOW =~ ^([0-9]+[smh]?)?$ ]] || die "bad option value"

ver() { local v=${1#"$ETC"/}; echo "${v%%/*}"; }
val() { sed -nE "s/^[[:space:]]*${2//./\\.}[[:space:]]*=[[:space:]]*//p" "$1" | tail -1; }
# test every version first, reload only if all pass
check() { local v; for v in "$@"; do "php-fpm$v" -t 2>&1 | grep -v NOTICE || true; "php-fpm$v" -t >/dev/null 2>&1 || return 1; done; }
reload() { local v; for v in "$@"; do systemctl reload "php$v-fpm" && echo "reloaded php$v-fpm"; done; }
restore() { # restore <backup dir>
  local f; while read -r f; do cp -p "$1$f" "$f"; done < "$1/files"; }

if [ $MODE = rollback ]; then
  last=$(ls -1d "$BK"/*/ 2>/dev/null | tail -1) || true; last=${last%/}
  [ -n "$last" ] || die "no backup in $BK"
  mapfile -t V < <(while read -r f; do ver "$f"; done < "$last/files" | sort -u)
  restore "$last"; check "${V[@]}" || die "restored files fail the config test, nothing reloaded"
  reload "${V[@]}"; mv "$last" "$BK/.done-${last##*/}"; echo "restored from $last"; exit 0
fi
[ ${#WANT[@]} -gt 0 ] || die "name at least one site user"

FILES=()
for w in "${WANT[@]}"; do
  hit=
  for f in "$ETC"/*/fpm/pool.d/*.conf; do
    u=$(val "$f" user); [[ $u == "$w"* && $u != www-data ]] || continue
    hit=1; [[ " ${FILES[*]-} " == *" $f "* ]] || FILES+=("$f")
  done
  [ -n "$hit" ] || die "no FPM pool has a user starting with '$w'"
done

edit() { # edit <file> <user> : print the new pool file
  local ch=$CH cur; cur=$(val "$1" pm.max_children)
  if [[ $cur =~ ^[0-9]+$ && $cur -lt $ch ]]; then ch=$cur; fi # never raise the limit
  awk -v ch="$ch" -v idle="$IDLE" -v req="$REQ" -v slow="$SLOW" -v log_="/var/log/php$(ver "$1")-fpm-slow-$2.log" '
    BEGIN{n=split("pm|pm.max_children|pm.process_idle_timeout|pm.max_requests",K,"|")
      V["pm"]="ondemand";V["pm.max_children"]=ch;V["pm.process_idle_timeout"]=idle;V["pm.max_requests"]=req
      if(slow!=""){K[++n]="slowlog";V["slowlog"]=log_;K[++n]="request_slowlog_timeout";V["request_slowlog_timeout"]=slow}}
    {k=$0;sub(/=.*/,"",k);gsub(/[ \t]/,"",k)
     if(k in V){if(!(k in S)){print k" = "V[k];S[k]=1};next}
     print}
    END{for(i=1;i<=n;i++)if(!(K[i] in S))print K[i]" = "V[K[i]]}' "$1"; }

W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
for f in "${FILES[@]}"; do
  u=$(val "$f" user); echo "--- $u  PHP $(ver "$f")  $f"
  [ "$(grep -cE '^[[:space:]]*\[' "$f")" = 1 ] || die "$f has more than one pool, edit it by hand"
  edit "$f" "$u" > "$W/$(echo "$f" | tr / _)"
  n=$W/$(echo "$f" | tr / _)
  if cmp -s "$f" "$n"; then echo "  already set"; else diff "$f" "$n" | grep '^[<>]' || true; fi
done
[ $MODE = apply ] || { echo; echo "Preview only. Add --apply to make these changes."; exit 0; }

mapfile -t V < <(for f in "${FILES[@]}"; do ver "$f"; done | sort -u)
check "${V[@]}" || die "the current config already fails its test, nothing changed"
B=$BK/$(date +%Y%m%d-%H%M%S); mkdir -p "$B"; chmod 700 "$BK"
for f in "${FILES[@]}"; do mkdir -p "$B$(dirname "$f")"; cp -p "$f" "$B$f"; echo "$f" >> "$B/files"; done
for f in "${FILES[@]}"; do cat "$W/$(echo "$f" | tr / _)" > "$f"; done
if ! check "${V[@]}"; then restore "$B"; rm -rf "$B"; die "config test failed, original files restored, nothing reloaded"; fi
reload "${V[@]}"
echo "Done. Backup in $B. Undo with: infrastack hosting fpm-quiet --rollback"
