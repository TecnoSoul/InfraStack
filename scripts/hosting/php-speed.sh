#!/bin/bash
#=============================================================================
# InfraStack - Speed up PHP-FPM
# Part of InfraStack sysadmin infrastructure toolkit
#
# Description: Unloads Xdebug from PHP-FPM and gives OPcache more memory.
#   Command-line PHP keeps Xdebug.
# Usage: infrastack hosting php-speed 8.3 8.4                      preview
#        infrastack hosting php-speed --apply 8.3 8.4 [site ...]   apply, timing the sites
#        infrastack hosting php-speed --rollback 8.3 8.4           undo
# Options: --memory MB (1024)
# Author: TecnoSoul
#=============================================================================
set -euo pipefail
export LC_ALL=C PATH=$PATH:/usr/sbin:/sbin
MEM=1024 MODE=preview; V=(); SITES=()
die() { echo "ERROR: $*" >&2; exit 1; }
while [ $# -gt 0 ]; do case $1 in
  --apply) MODE=apply;; --rollback) MODE=rollback;;
  --memory) MEM=${2:?}; shift;; -*) die "unknown option $1";;
  [0-9].[0-9]) V+=("$1");; *) SITES+=("$1");; esac; shift; done
[ "$(id -u)" = 0 ] || die "run as root"
[[ $MEM =~ ^[0-9]+$ && $MEM -ge 64 ]] || die "bad --memory"
[ ${#V[@]} -gt 0 ] || die "name at least one PHP version, e.g. 8.3"
for v in "${V[@]}"; do [ -d "/etc/php/$v/fpm/conf.d" ] || die "PHP-FPM $v is not installed"; done
IP=${IP:-$(hostname -I | awk '{print $1}')}
INI=99-ts-opcache.ini
ini() { echo "/etc/php/$1/fpm/conf.d/$INI"; }
mark() { echo "/etc/php/$1/fpm/.ts-xdebug-was-on"; }
xdebug() { "php-fpm$1" -m 2>/dev/null | grep -ix xdebug >/dev/null; }
memory() { "php-fpm$1" -i 2>/dev/null | awk -F' => ' '/^opcache.memory_consumption/{print $2}'; }
state() { echo "PHP $1: Xdebug $(xdebug "$1" && echo loaded || echo off), OPcache $(memory "$1") MB"; }
undo() { rm -f "$(ini "$1")"; if [ -e "$(mark "$1")" ]; then phpenmod -v "$1" -s fpm xdebug; rm -f "$(mark "$1")"; fi; }
timing() { # median of 7 requests per site, after 5 warm-up requests
  local s; for s in "${SITES[@]}"; do
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
      curl -sk -o /dev/null -m 15 -w '%{time_starttransfer}\n' --resolve "$s:443:$IP" "https://$s/" || true
    done | tail -7 | sort -n | sed -n 4p | sed "s/\$/ s  $s/;s/^/  /"
  done; }

for v in "${V[@]}"; do state "$v"; done
if [ $MODE = preview ]; then
  echo; echo "Would unload Xdebug from FPM and set OPcache to $MEM MB on: ${V[*]}"
  echo "Memory available now: $(free -m | awk '/^Mem/{print $7}') MB. Preview only, add --apply."; exit 0
fi
if [ $MODE = apply ]; then
  for v in "${V[@]}"; do "php-fpm$v" -t >/dev/null 2>&1 || die "PHP $v config already fails its test, nothing changed"; done
  [ ${#SITES[@]} = 0 ] || { echo "before:"; timing; }
  for v in "${V[@]}"; do
    if xdebug "$v"; then phpdismod -v "$v" -s fpm xdebug; touch "$(mark "$v")"; fi
    echo "opcache.memory_consumption=$MEM" > "$(ini "$v")"
  done
  for v in "${V[@]}"; do
    if ! "php-fpm$v" -t >/dev/null 2>&1 || xdebug "$v" || [ "$(memory "$v")" != "$MEM" ]; then
      for x in "${V[@]}"; do undo "$x"; done
      die "PHP $v did not take the change; undone, nothing reloaded"
    fi
  done
else
  for v in "${V[@]}"; do undo "$v"; done
fi
for v in "${V[@]}"; do systemctl reload "php$v-fpm"; systemctl is-active --quiet "php$v-fpm" || die "php$v-fpm is not running, run: infrastack hosting php-speed --rollback ${V[*]}"; state "$v"; done
if [ $MODE = apply ] && [ ${#SITES[@]} -gt 0 ]; then sleep 3; echo "after:"; timing; fi
[ $MODE = rollback ] || echo "Undo with: infrastack hosting php-speed --rollback ${V[*]}"
