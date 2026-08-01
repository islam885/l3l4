# L3/L4-защита ноды (20.29.50.98)

Дополняет вашу текущую L7-защиту (Cloudflare + nginx guards + attack-stats-api),
которая живёт на origin (94.131.83.55) и прикрывает только HTTP(S)-трафик через CF.

**Проблема, которую это закрывает:** 2022 (SFTP wings), 8080 (панель/API) и
25565 (сам Minecraft) торчат на ноде напрямую, мимо Cloudflare — L7-guard'ы
их не видят вообще. Сейчас это прикрыто только плоским `ufw allow`, без
рейт-лимитов и без автобана. Этот пакет закрывает именно этот пробел.

## Что внутри

| Файл | Назначение |
|---|---|
| `00-sysctl-hardening.conf` | SYN cookies, conntrack, backlog-тюнинг |
| `01-nftables.conf` | Основной руллсет: whitelist, автобан, rate/connlimit по портам |
| `02-l4-autoban-watch.sh` | Cron-скрипт: лог банов + снапшот нагрузки (для дашборда) |
| `03-fail2ban-filter-wings-sftp.conf` | Фильтр брутфорса SFTP — **шаблон, см. предупреждение ниже** |
| `04-fail2ban-jail-wings-sftp.local` | Джейл для 2022 |
| `05-fail2ban-action-nft-blackhole.conf` | Баны fail2ban идут в тот же nft-сет, что и автобан — единый чёрный список на все порты |
| `install.sh` | Ставит всё разом, отключает ufw |

## Логика защиты 25565 (самое важное)

1. **Concurrent limit**: не больше 6 одновременных соединений с одного IP
   (`ct count over 6`) — режет ботов, которые держат десятки коннектов.
2. **Rate limit**: не больше 15 новых TCP-подключений/сек с одного IP —
   режет частые реконнекты/скан.
3. **Flood-detect → глобальный бан**: если с одного IP больше 40 новых
   соединений/сек — IP улетает в `blackhole` на 1 час **сразу для всех
   портов**, не только 25565.

То же самое (с другими порогами) — на 2022 и 8080.

Пороги (6 конн, 15/сек, 40/сек и т.д.) — стартовые, под "спокойный" сервер.
Если у вас легитимно много игроков за одним NAT/прокси (интернет-кафе,
хостинг-прокси игроков) — поднимите `ct count over N` для 25565, иначе
будете резать своих же.

## Установка

```bash
scp -r l4-ddos-pyrodactyl root@20.29.50.98:/root/
ssh root@20.29.50.98
cd /root/l4-ddos-pyrodactyl
sudo bash install.sh
```

**До установки** проверьте/поправьте в `01-nftables.conf` секцию `whitelist`
(сейчас там ваши админ/нода/origin IP из топологии — если они изменятся,
обновить нужно здесь).

## После установки — обязательно проверить

```bash
# правила загрузились
nft list ruleset

# порты реально слушаются и доступны
nc -zv <нода> 25565
nc -zv <нода> 2022

# банлист пуст на старте
nft list set inet filter blackhole
```

fail2ban-джейл для SFTP **выключен по смыслу**, пока вы не сверите regex
в `wings-sftp.conf` с реальным логом:

```bash
journalctl -u wings --since "-2h" | grep -iE "sftp|auth|fail"
```

Если формат другой — поправьте `failregex` под него, иначе джейл просто
не будет находить совпадений (это безопасный дефолт — лучше не работает,
чем банит по кривому паттерну).

## Откат

```bash
nft flush ruleset
systemctl start ufw
```

## Если понадобится Bedrock (UDP 19132)

В `01-nftables.conf` в секцию Minecraft добавить:

```
set bedrock_rl { type ipv4_addr; flags dynamic; timeout 30s; }
udp dport 19132 update @bedrock_rl { ip saddr limit rate 20/second } accept
udp dport 19132 counter drop
```

## Мониторинг

```bash
tail -f /var/log/l4-autoban.log     # баны + STATS-снапшоты раз в минуту
watch -n2 'nft list set inet filter blackhole'
fail2ban-client status wings-sftp
```

Хотите — можно докрутить `l4-autoban-watch.sh`, чтобы он пушил STATS-строки
в тот же attack-stats-api (порт 4090), и на дашборде увидите нагрузку по
25565/2022/8080 рядом с текущими req/s/429/403 с nginx — единая картина
по всей топологии.
