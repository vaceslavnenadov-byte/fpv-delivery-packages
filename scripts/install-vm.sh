#!/bin/bash
# Debian 13 amd64, одна тестовая ВМ, вариант Б из docs/install-from-scratch.md.
set -Eeuo pipefail
umask 022
export PATH=/usr/sbin:/usr/bin:/sbin:/bin GIT_TERMINAL_PROMPT=0 DEBIAN_FRONTEND=noninteractive
die() { echo "FPV: $*" >&2; exit 1; }
trap 'echo "Установка остановилась на строке $LINENO. После исправления повторите запуск scripts/install-vm.sh." >&2' ERR
[[ $EUID -eq 0 ]] || die 'Требуются права root через su - root.'
[[ $(cat /etc/debian_version) == 13* && $(dpkg --print-architecture) == amd64 ]] || die 'Нужна Debian 13 amd64.'
self=$(realpath "$0")
cd /opt/fpv-packages
[[ $self == "$PWD/scripts/install-vm.sh" ]] || die 'Используйте копию в /opt/fpv-packages.'
[[ $(git branch --show-current) == lab-debian13 ]] || die 'Ожидается ветка lab-debian13.'
if [[ ${1:-} != --locked ]]; then
    exec flock --nonblock --close /run/fpv-vm-install.lock bash "$self" --locked
fi
sha256sum --strict --quiet -c SHA256SUMS
(cd debian/fpv && sha256sum --strict -c SHA256SUMS)
VER='0.1.0-48~lab5'
debs=(debian/fpv/fpv-{platform,drone-agent,desktop}_"$VER"_*.deb)
[[ ${#debs[@]} == 3 ]] || die 'Нужны три пакета одной версии.'
for deb in "${debs[@]}"; do
    [[ $(dpkg-deb -f "$deb" Version) == "$VER" ]] || die "Неожиданная версия $deb."
done
MARK=/var/lib/fpv-lab-debian13
if [[ ! -e $MARK/managed ]]; then
    for target in /etc/fpv/fpv.env /etc/fpv/secrets/database_url /etc/fpv-agent/key /srv/packages /etc/ssl/private/fpv.key /etc/ssl/fpv/fpv.crt /usr/local/share/ca-certificates/fpv-site.crt /etc/apt/sources.list.d/fpv-local.sources /etc/nginx/sites-enabled/fpv-lab.conf; do
        [[ ! -e $target ]] || die "Уже существует $target. Для автоматической установки нужна отдельная ВМ."
    done
elif [[ -e /etc/fpv/fpv.env && -s /etc/fpv/secrets/database_url ]]; then
    grep -qx FPV_ENVIRONMENT=development /etc/fpv/fpv.env || die 'Стенд переключён из режима разработки.'
    grep -qx FPV_DIRECTORY_PROVIDER=static /etc/fpv/fpv.env || die 'Настроен другой каталог пользователей.'
fi

echo '1/5. Системные пакеты и публичные исходники'
apt-get update --error-on=any
apt-get install --no-install-recommends --no-remove -y git curl gnupg openssl ca-certificates dpkg-dev apt-utils \
    python3 python3-venv postgresql-17 nginx ffmpeg firefox-esr xdg-utils xdg-user-dirs libglib2.0-bin v4l-utils zenity
if [[ ! -d /opt/fpv-src/.git ]]; then
    git clone --depth 1 -b claude/complex-system-development-ucubxt \
        https://github.com/vaceslavnenadov-byte/fpv-delivery-platform.git /opt/fpv-src
fi
(cd /opt/fpv-src/packaging/debian && sha256sum -c <<'HASHES'
3f232f514575809a9fcd97b55f743adb0386206e2c27acfdac2b6466922a0ff1  make-apt-repo.sh
0e7d8c9e209e2c96a85db17a5c9bb1b110e2b517eb4960e120c876b8cbdfa6ac  fpv-local.sources
HASHES
)
systemctl enable --now postgresql
pg_isready -q -p 5432 || die 'Нет локального PostgreSQL на порту 5432. Проверьте pg_lsclusters.'
sql() { runuser -u postgres -- psql -X -v ON_ERROR_STOP=1 -p 5432 -d postgres -Atq "$@"; }
if [[ ! -e $MARK/managed ]]; then
    used=$(sql -c "SELECT 1 FROM pg_roles WHERE rolname='fpv_app' UNION SELECT 1 FROM pg_database WHERE datname IN ('fpv','fpv_archive')")
    [[ -z $used ]] || die 'В PostgreSQL уже существуют данные FPV. Автоматическая установка отменена.'
    install -d -m 700 "$MARK"
    touch "$MARK/managed"
fi
echo '2/5. Подписанный локальный репозиторий и три пакета FPV'
export GNUPGHOME="$MARK/gnupg"
install -d -m 700 "$GNUPGHOME"
key='FPV Local Repo'
gpg --list-keys "$key" >/dev/null 2>&1 || gpg --batch --passphrase '' --quick-gen-key "$key" rsa4096 sign 3y
bash /opt/fpv-src/packaging/debian/make-apt-repo.sh /srv/packages --key "$key" "${debs[@]}"
install -m 0644 /srv/packages/fpv-local.gpg /usr/share/keyrings/fpv-local.gpg
install -m 0644 /opt/fpv-src/packaging/debian/fpv-local.sources /etc/apt/sources.list.d/fpv-local.sources
apt-get update --error-on=any
apt-get install -y --no-remove "fpv-platform=$VER" "fpv-drone-agent=$VER" "fpv-desktop=$VER"

echo '3/5. Каталог тестовых пользователей и PostgreSQL'
conf=/etc/fpv/fpv.env
secrets=/etc/fpv/secrets
catalog=/var/lib/fpv/dev-directory.json
sed -i 's/^FPV_ENVIRONMENT=.*/FPV_ENVIRONMENT=development/;s/^FPV_DIRECTORY_PROVIDER=.*/FPV_DIRECTORY_PROVIDER=static/' "$conf"
grep -q '^FPV_STATIC_DIRECTORY_FILE=' "$conf" || echo "FPV_STATIC_DIRECTORY_FILE=$catalog" >> "$conf"
grep -qx "FPV_STATIC_DIRECTORY_FILE=$catalog" "$conf" || die 'Нестандартное расположение каталога пользователей.'
if [[ ! -s $catalog ]]; then
    unset FPV_DEV_PASSWORD
    first_login=$(fpv-cli dev-directory --out "$catalog")
    trap 'printf "%s\n" "$first_login"' EXIT
fi
if [[ ! -s $secrets/database_url ]]; then
    dbpw=$(openssl rand -hex 24)
    printf 'postgresql+psycopg://fpv_app:%s@127.0.0.1:5432/fpv' "$dbpw" > "$secrets/database_url"
    chown root:fpv "$secrets/database_url"
    chmod 640 "$secrets/database_url"
fi
url=$(cat "$secrets/database_url")
[[ $url =~ ^postgresql\+psycopg://fpv_app:([0-9a-f]{48})@127\.0\.0\.1:5432/fpv$ ]] || die 'Неизвестная конфигурация БД.'
dbpw=${BASH_REMATCH[1]}
if [[ -z $(sql -c "SELECT 1 FROM pg_roles WHERE rolname='fpv_app'") ]]; then
    sql <<< "CREATE ROLE fpv_app LOGIN PASSWORD '$dbpw'"
fi
for base in fpv fpv_archive; do
    owner=$(sql -c "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname='$base'")
    if [[ -z $owner ]]; then
        sql -c "CREATE DATABASE $base OWNER fpv_app"
    elif [[ $owner != fpv_app ]]; then
        die "Другой владелец $base."
    fi
done
if [[ ! -s $secrets/messenger_archive_url ]]; then
    install -m 0640 -o root -g fpv /dev/null "$secrets/messenger_archive_url"
    printf '%s_archive' "$url" > "$secrets/messenger_archive_url"
fi
unset dbpw url
fpv-migrate
fpv-migrate --check
systemctl enable fpv-api fpv-worker
systemctl restart fpv-api fpv-worker

echo '4/5. Локальный сайт HTTPS'
host=fpv.dc.fpv.local
if ! grep -Eq '^127\.0\.0\.1[[:space:]]+fpv\.dc\.fpv\.local([[:space:]]|$)' /etc/hosts; then
    printf '\n127.0.0.1 %s\n' "$host" >> /etc/hosts
fi
crt=/etc/ssl/fpv/fpv.crt
priv=/etc/ssl/private/fpv.key
mkdir -p /etc/ssl/fpv
if [[ ! -s $crt || ! -s $priv ]] || ! openssl x509 -in "$crt" -checkend 604800 -noout; then
    openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=$host" \
        -addext "subjectAltName=DNS:$host" -addext 'basicConstraints=critical,CA:FALSE' \
        -keyout "$priv" -out "$crt"
    chmod 600 "$priv"
fi
install -m 0644 "$crt" /usr/local/share/ca-certificates/fpv-site.crt
update-ca-certificates
available=/etc/nginx/sites-available
enabled=/etc/nginx/sites-enabled
sed -E 's/listen (80|443)\b/listen 127.0.0.1:\1/g' "$available/fpv-platform.conf" > "$available/fpv-lab.conf"
if [[ $(readlink -f "$enabled/default") == "$available/default" && -L $enabled/default ]]; then
    unlink "$enabled/default"
fi
ln -sfn "$available/fpv-lab.conf" "$enabled/fpv-lab.conf"
nginx -t
# Стандартный сайт Debian уже занял 0.0.0.0:80. При reload старый сокет
# мешает открыть 127.0.0.1:80, хотя nginx -t и отправка сигнала успешны.
systemctl enable nginx
systemctl restart nginx
echo '5/5. Проверка состояния'
systemctl is-active fpv-api fpv-worker nginx
check() {
    for _ in {1..15}; do
        if curl --noproxy '*' --fail --silent --max-time 8 "$@"; then return 0; fi
        sleep 2
    done
    curl --noproxy '*' --fail --silent --show-error --max-time 8 "$@"
}
if ! ready=$(check "https://$host/health/ready"); then
    die "Не удалось проверить https://$host/health/ready. Проверьте /var/log/nginx/error.log и journalctl -u fpv-api -n 30."
fi
python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except json.JSONDecodeError:
    sys.exit("Сервер вернул пустой или некорректный ответ на /health/ready.")
print(data)
if not isinstance(data, dict) or data.get("status") != "ok":
    sys.exit("Сервер сообщил, что пока не готов к работе.")
' <<< "$ready"
check -o /dev/null "https://$host/operator/controller"
check -o /dev/null "https://$host/operator/simulator"
python3 -I scripts/firefox-trust.py
echo "Готово. Версия $VER. Откройте https://$host в браузере этой ВМ."
echo 'Пользователи — admin, technician, recruiter, operator, operator2, coordinator, customer.'
echo 'Случайный пароль выводится при создании каталога. Повторный запуск сохраняет его.'
