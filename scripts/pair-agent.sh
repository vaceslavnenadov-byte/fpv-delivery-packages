#!/bin/bash
# Локальная ВМ lab-debian13. Ключ читается из терминала и не передаётся в аргументах процессов.
set +x
set -Eeuo pipefail
umask 077
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
die() { echo "$*" >&2; exit 1; }
[[ $EUID -eq 0 && -f /var/lib/fpv-lab-debian13/managed ]] || die 'Нужны root и установленный стенд lab-debian13.'
[[ -t 0 ]] || die 'Откройте интерактивный терминал.'
[[ -d /etc/fpv-agent && ! -L /etc/fpv-agent ]] || die 'Не установлен fpv-drone-agent.'
grep -qxF 'FPV_AGENT_SERVER=https://fpv.dc.fpv.local' /etc/default/fpv-agent || die 'Проверьте адрес локального сервера в /etc/default/fpv-agent.'
grep -qxF 'FPV_DRONE_KEY_FILE=/etc/fpv-agent/key' /etc/default/fpv-agent || die 'В настройках модуля указан другой путь к ключу.'
keyfile=/etc/fpv-agent/key
if [[ -e "$keyfile" ]]; then
    read -r -p 'Модуль уже настроен. Заменить ключ на этой ВМ? [да/нет] ' reply
    [[ "$reply" == да ]] || exit 0
fi
read -r -s -p 'Вставьте новый ключ модуля и нажмите Enter. Ввод скрыт. ' key
echo
[[ "$key" =~ ^fpvd_[A-Za-z0-9_-]{43}$ ]] || die 'Проверьте формат ключа. Файл не изменён.'
printf 'Authorization: Drone %s\n' "$key" | curl -q --silent --show-error --fail --max-time 8 \
    --noproxy '*' --resolve fpv.dc.fpv.local:443:127.0.0.1 --header @- \
    https://fpv.dc.fpv.local/drone-link/v1/ping | python3 -c 'import json,sys,uuid; uuid.UUID(json.load(sys.stdin)["drone_id"])' 2>/dev/null || die 'Сервер не подтвердил ключ. Файл не изменён.'
tmp=$(mktemp /etc/fpv-agent/.pair.XXXXXXXX)
trap 'unlink "$tmp" 2>/dev/null || true' EXIT
printf '%s\n' "$key" > "$tmp"
unset key
chown fpv-agent:fpv-agent "$tmp"
chmod 0600 "$tmp"
mv -T "$tmp" "$keyfile"
trap - EXIT
systemctl restart fpv-agent
systemctl is-active --quiet fpv-agent || die 'Проверьте состояние службы fpv-agent.'
echo 'Ключ принят. В кабинете техника откройте «Мой парк» → «Подключение» → «Подключить дрон».'
