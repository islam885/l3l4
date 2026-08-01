#!/usr/bin/env bash
#
# /opt/l4-autoban/watch.sh
# Сама блокировка уже происходит внутри nftables (см. 01-nftables.conf,
# сеты blackhole / mc_conn / sftp_conn). Этот скрипт — только видимость:
# пишет в лог новые баны + текущую нагрузку по conntrack на 25565/2022,
# чтобы можно было скормить в attack-stats-api / дашборд как и с nginx.
#
# Ставится в cron: * * * * * root /opt/l4-autoban/watch.sh >> /var/log/l4-autoban.log 2>&1

set -euo pipefail

LOG=/var/log/l4-autoban.log
STATE=/var/lib/l4-autoban/known_bans
mkdir -p "$(dirname "$STATE")"
touch "$STATE"

ts() { date '+%Y-%m-%d %H:%M:%S'; }

# --- 1. новые записи в blackhole -> в лог (once) ---
current_bans=$(nft -a list set inet filter blackhole 2>/dev/null \
  | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' || true)

if [ -n "$current_bans" ]; then
  while IFS= read -r ip; do
    [ -z "$ip" ] && continue
    if ! grep -qxF "$ip" "$STATE"; then
      echo "$(ts) BAN  $ip" >> "$LOG"
      echo "$ip" >> "$STATE"
    fi
  done <<< "$current_bans"
fi

# --- 2. чистим known_bans от того, что уже вывалилось из сета (TTL истёк) ---
if [ -s "$STATE" ]; then
  tmp=$(mktemp)
  while IFS= read -r ip; do
    if echo "$current_bans" | grep -qxF "$ip"; then
      echo "$ip" >> "$tmp"
    else
      echo "$(ts) EXPIRE $ip" >> "$LOG"
    fi
  done < "$STATE"
  mv "$tmp" "$STATE"
fi

# --- 3. снапшот нагрузки (conntrack) для дашборда ---
mc_conns=$(conntrack -L -p tcp --dport 25565 2>/dev/null | wc -l || echo 0)
sftp_conns=$(conntrack -L -p tcp --dport 2022 2>/dev/null | wc -l || echo 0)
panel_conns=$(conntrack -L -p tcp --dport 8080 2>/dev/null | wc -l || echo 0)
banned_count=$(wc -l < "$STATE" | tr -d ' ')

echo "$(ts) STATS mc=$mc_conns sftp=$sftp_conns panel=$panel_conns banned=$banned_count" >> "$LOG"
