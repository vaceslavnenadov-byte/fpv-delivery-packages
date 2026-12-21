"""Добавляет в Firefox ESR только сертификат локального сайта этой тестовой ВМ."""
import json
import os
from pathlib import Path
import socket
import ssl
import stat
import subprocess
import tempfile

HOST = "fpv.dc.fpv.local"
CERT = Path("/usr/local/share/ca-certificates/fpv-site.crt")
POLICY = Path("/etc/firefox/policies/policies.json")
DISTRIBUTION = Path("/usr/lib/firefox-esr/distribution/policies.json")
STATE = Path("/var/lib/fpv-lab-debian13")


def verify_site():
    if not (STATE / "managed").is_file():
        raise ValueError("На этой ВМ не найден стенд lab-debian13.")
    info = CERT.lstat()
    if not stat.S_ISREG(info.st_mode) or info.st_uid != 0 or info.st_mode & 0o022:
        raise ValueError(f"Проверьте владельца и права {CERT}. Ожидается root и режим 0644.")
    pem = CERT.read_text(encoding="ascii")
    if pem.count("-----BEGIN ") != 1 or "-----BEGIN CERTIFICATE-----" not in pem:
        raise ValueError("Ожидается один сертификат сайта.")
    constraints = subprocess.check_output(
        ["openssl", "x509", "-in", str(CERT), "-noout", "-ext", "basicConstraints"],
        text=True,
    )
    if "CA:FALSE" not in constraints:
        raise ValueError("Сертификаты центров сертификации не поддерживаются.")
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.load_verify_locations(cadata=pem)
    with socket.create_connection(("127.0.0.1", 443), timeout=5) as conn:
        with context.wrap_socket(conn, server_hostname=HOST) as tls:
            if tls.getpeercert(binary_form=True) != ssl.PEM_cert_to_DER_cert(pem):
                raise ValueError("Сертификат nginx отличается от локального сертификата.")
            if tls.getpeercert().get("subjectAltName") != (("DNS", HOST),):
                raise ValueError(f"Сертификат должен быть выдан только для {HOST}.")


def add_cert(config):
    if not isinstance(config, dict):
        raise ValueError("Ожидается объект JSON в файле политик.")
    section = config
    for name in ("policies", "Certificates"):
        section = section.setdefault(name, {})
        if not isinstance(section, dict):
            raise ValueError(f"Некорректный раздел {name} в файле политик Firefox.")
    files = section.setdefault("Install", [])
    if not isinstance(files, list) or not all(isinstance(item, str) for item in files):
        raise ValueError("Ожидается массив путей в Certificates.Install.")
    if str(CERT) in files:
        return False
    files.append(str(CERT))
    return True


def update_policy(path):
    if path.is_symlink():
        raise ValueError(f"Политика {path} управляется через символьную ссылку. Проверьте её вручную.")
    previous = path.read_bytes() if path.exists() else None
    config = json.loads(previous) if previous is not None else {}
    if not add_cert(config):
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    mode = 0o644
    if previous is not None:
        info = path.stat()
        if info.st_uid != 0 or info.st_mode & 0o022:
            raise ValueError(f"Проверьте владельца и права {path}.")
        mode = stat.S_IMODE(info.st_mode)
        with tempfile.NamedTemporaryFile(dir=STATE, prefix="policies-before-", delete=False) as backup:
            backup.write(previous)
            print("Резервная копия политик Firefox —", backup.name)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
        out.write((json.dumps(config, ensure_ascii=False, indent=2) + "\n").encode())
        if previous is not None:
            os.fchown(out.fileno(), info.st_uid, info.st_gid)
        os.fchmod(out.fileno(), mode)
    os.replace(out.name, path)


def main():
    if os.geteuid() != 0:
        raise SystemExit("Используйте su - root для настройки Firefox.")
    os.umask(0o022)
    verify_site()
    # Firefox сначала читает системный файл, затем файл дистрибутива.
    # Не создаём системный файл поверх настроек дистрибутива.
    path = POLICY if POLICY.exists() or not DISTRIBUTION.exists() else DISTRIBUTION
    update_policy(path)
    print("Сертификат сайта проверен. Политика Firefox —", path)
    print(f"Полностью закройте Firefox и откройте https://{HOST}/ заново.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"Настройка Firefox остановлена. {error}") from None
