# FPV Delivery · тестовая ВМ на Debian 13 amd64

**[Команды установки, обновления, восстановления nginx и настройки Firefox ESR](docs/install-from-scratch.md)**

Ветка `lab-debian13` содержит три пакета версии `0.1.0-48~lab8` и установщик для отдельной ВМ.
За основу взяты [шаги 1–8 и 14 исходного руководства](https://github.com/vaceslavnenadov-byte/fpv-delivery-platform/blob/54fb71e22fc1a697a9cba6e3cd7436d1f844b983/docs/install-from-scratch.md).
Нужны интернет, systemd и права администратора. Если sudo не установлен, уберите префикс `sudo` и введите пароль root. Оба репозитория общедоступны.
[Проверка связи с сервером, стенд на ВМ и БК с Linux](docs/module-connection.md) доступны через «Мой парк».
[3D-симулятор полёта и измерение задержки](docs/flight-tests.md) доступны в тестовой ВМ.
Тестовый режим использует локальный каталог пользователей. Ввод с пульта доступен для проверки в браузере.
Команд полёта нет.

## Первая установка

Откройте терминал обычного пользователя на чистой ВМ **Debian 13 amd64** с рабочим столом.
Вставьте всю строку и при запросе введите пароль пользователя Debian для `sudo`.

```bash
sudo su - root -c 'export GIT_TERMINAL_PROMPT=0 DEBIAN_FRONTEND=noninteractive && apt-get update --error-on=any && apt-get install -y --no-install-recommends git ca-certificates && git clone --depth 1 -b lab-debian13 https://github.com/vaceslavnenadov-byte/fpv-delivery-packages.git /opt/fpv-packages && bash /opt/fpv-packages/scripts/install-vm.sh' && fpv-shortcuts
```

Команда сама установит Git и сертификаты, скачает публичную ветку `lab-debian13` с GitHub,
запустит установщик и создаст ярлыки. Вход в GitHub и ручная загрузка файлов не нужны.
Для загрузки нужны интернет и доступ к репозиториям Debian и GitHub.

Скрипт предназначен для отдельной ВМ без существующей установки FPV, других сайтов и действующих баз FPV.
Он использует `/opt/fpv-packages` для пакетов и `/opt/fpv-src` для исходных скриптов APT и документации.
В `/opt/fpv-src` находится публичная исходная версия 0.1.0-47. Устанавливаются новые пакеты из `/opt/fpv-packages/debian/fpv`.
Скрипт проверяет контрольные суммы, подписывает локальный репозиторий в `/srv/packages`, подключает его к APT,
создаёт базы PostgreSQL `fpv` и `fpv_archive`, применяет миграции и запускает службы.
Сайт nginx слушает только 127.0.0.1. Добавляются запись в /etc/hosts и локальный самоподписанный сертификат,
отключается стандартная ссылка nginx на сайт default. Настройки стенда сохраняются при перезагрузке.
Установщик проверяет сертификат nginx и добавляет его в политику Firefox ESR для этой ВМ.
Если Firefox был открыт, полностью закройте браузер и запустите его заново.

Откройте **https://fpv.dc.fpv.local** в браузере внутри ВМ. При первом запуске сохраните случайный пароль из терминала
для `admin`, `technician`, `operator`, `operator2`, `customer`, `coordinator` и `recruiter`.
Проверьте контроллер в «Мой парк» → «Подключение». Для доступа оператора подайте тестовую заявку в профиле
и подтвердите её под `recruiter` в разделе «Допуск операторов». Далее откройте «Проверка пульта».
Для 3D-симулятора ключ не нужен. Для проверки модуля ВМ [привяжите fpv-agent](docs/module-connection.md).

## Если установка остановилась на проверке HTTPS

Если три службы показывают `active`, но на шаге 5 появляется `curl: (7)` для порта 443,
проверьте конфигурацию и перезапустите nginx. После успешной проверки команда создаст ярлыки.

```bash
sudo su - root -c 'nginx -t && systemctl restart nginx' && curl --noproxy '*' -fsS https://fpv.dc.fpv.local/health/ready && fpv-shortcuts
```

Это сохраняет базу и пароль первого запуска. Если сайт недоступен, проверьте журнал
командой `sudo su - root -c 'tail -n 20 /var/log/nginx/error.log'`.

## Обновление этого стенда

Перед обновлением сделайте снимок ВМ. Сохраняйте базы, каталог /etc/fpv/secrets и файлы данных вместе.

```bash
sudo su - root -c 'cd /opt/fpv-packages && GIT_TERMINAL_PROMPT=0 git pull --ff-only && bash scripts/install-vm.sh' && fpv-shortcuts
```

Установщик обновляет пакеты FPV через APT до версии, указанной в скрипте. Существующий пароль и ключи сохраняются.
При сбое после клонирования устраните причину и повторите команду обновления. Полное обновление Debian не выполняется.
Проверить состояние можно командами `systemctl is-active fpv-api fpv-worker nginx` и
`curl -fsS https://fpv.dc.fpv.local/health/ready`.

# fpv-delivery-packages

Репозиторий дополнительных пакетов, локальных артефактов и зависимостей для установки
платформы гражданской доставки FPV на Debian 13 «trixie». Версионируется независимо от основного
репозитория `fpv-delivery-platform`; основной репозиторий ссылается на конкретный тег
(`fpv_packages_ref` в `deploy/ansible/group_vars/all.yml`, сейчас `v2026.10.1`).

## Состав

| Каталог | Содержимое |
|---|---|
| `debian/trixie/packages.manifest` | системные пакеты Debian 13 по группам узлов с допустимыми версиями |
| `debian/extra/` | внутренние .deb организации (только при наличии законного источника; сейчас пусто) |
| `python/requirements-ansible.txt` | ansible-core 2.21.5 и зависимости — версии и хеши SHA-256 |
| `python/requirements-backend.txt` | зависимости backend — версии и хеши SHA-256 |
| `python/requirements-s3.txt` | необязательные зависимости S3-хранилища (boto3) |
| `python/wheels/` | wheel-пакеты для изолированной сети (формируются `scripts/fetch-wheels.sh`, в git не хранятся) |
| `ansible/collections/` | архивы ansible.posix 2.2.2 и community.postgresql 4.2.0 + `SHA256SUMS` + `PROVENANCE.md` |
| `scripts/` | `verify.sh` (целостность и отсутствие секретов), `fetch-wheels.sh`, `check-debian13.sh` |
| `SHA256SUMS` | контрольные суммы всех файлов репозитория |
| `CHANGELOG.md` | журнал изменений |

Секреты, пароли, ключи, токены, персональные данные и образы с конфиденциальной информацией
в репозиторий не помещаются (проверяется `scripts/verify.sh`).

## Публикация новой версии

1. Обновить манифесты/требования; для Python — `uv pip compile --upgrade --python-version 3.13.5 --generate-hashes`.
2. Проверить совместимость с Debian 13: `scripts/check-debian13.sh` в контейнере `debian:13` с доступом к зеркалу.
3. Пересчитать суммы: `sha256sum` (см. раздел «Контрольные суммы»), выполнить `scripts/verify.sh`.
4. Записать изменения в `CHANGELOG.md`, обновить `VERSION`, создать подписанный тег `vYYYY.MM.N`.
5. В основном репозитории изменить `fpv_packages_ref` и пересобрать комплект.

## Контрольные суммы

```bash
git ls-files | grep -v '^SHA256SUMS$' | sort | xargs sha256sum > SHA256SUMS
scripts/verify.sh
```

## Изолированная сеть

```bash
scripts/fetch-wheels.sh                 # на узле с доступом к PyPI/внутреннему индексу
# каталог python/wheels/ переносится вместе с комплектом; install.sh --offline
# устанавливает только из него (pip --no-index --require-hashes)
```

Пакеты Debian — из внутреннего зеркала ЦОД (`fpv_apt_source: mirror`), см. `debian/README.md`.

## Возврат к предыдущей версии

Основной репозиторий собирает комплект с явным тегом пакетов. Для возврата:
`git checkout v<предыдущая>` в этом репозитории, вернуть `fpv_packages_ref`, пересобрать комплект
(`build-bundle.sh` проверяет совпадение версии и контрольные суммы) и выполнить установку повторно;
журнал установки сохраняется в `/tmp/ancible/logs/` и `/var/log/fpv/ansible/`.
