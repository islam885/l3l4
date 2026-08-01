#!/usr/bin/env bash
#
# 07-geoblock-optional.sh
#
# NOT included in install.sh по умолчанию. Аналог вашего 02-country-block.conf
# на nginx, только для L4-портов (2022/8080/25565), которые CF/nginx не видят.
#
# ОСТОРОЖНО: если 25565 рассчитан на игроков из разных стран — это отрежет
# часть живой аудитории. На nginx у вас блок CN/HK/US оправдан (веб-мусор/боты),
# но для игрового порта решайте отдельно — кому реально нужен доступ.
#
# Использует тот же источник, что вы уже используете (ipdeny country zones).

set -euo pipefail

# Страны для блока на L4 — правьте под себя. Пусто по умолчанию = ничего не блокирует.
BLOCK_COUNTRIES=()   # например: BLOCK_COUNTRIES=(cn hk)

if [ ${#BLOCK_COUNTRIES[@]} -eq 0 ]; then
  echo "BLOCK_COUNTRIES пуст — редактируйте скрипт перед запуском, иначе делать нечего."
  exit 0
fi

WORKDIR=/etc/nftables.d/geo
mkdir -p "$WORKDIR"

for cc in "${BLOCK_COUNTRIES[@]}"; do
  curl -fsSL "https://www.ipdeny.com/ipblocks/data/countries/${cc}.zone" -o "$WORKDIR/${cc}.zone"
done

{
  echo "table inet geoblock {"
  echo "    set blocked_cc {"
  echo "        type ipv4_addr"
  echo "        flags interval"
  echo "        elements = {"
  for cc in "${BLOCK_COUNTRIES[@]}"; do
    sed 's/$/,/' "$WORKDIR/${cc}.zone"
  done
  echo "        }"
  echo "    }"
  echo "    chain input {"
  echo "        type filter hook input priority -5;"
  echo "        tcp dport { 2022, 8080, 25565 } ip saddr @blocked_cc drop"
  echo "    }"
  echo "}"
} > /etc/nftables.d/geoblock.nft

nft -c -f /etc/nftables.d/geoblock.nft
nft -f /etc/nftables.d/geoblock.nft
echo "Гео-блок загружен для: ${BLOCK_COUNTRIES[*]}"
echo "Не забудьте добавить 'include \"/etc/nftables.d/geoblock.nft\"' в /etc/nftables.conf,"
echo "чтобы правило переживало reboot/nft -f основного руллсета."
