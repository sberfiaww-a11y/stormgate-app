"""Проверяет помощника Windows на настоящем ядре: запуск, системный прокси, остановка, обрыв связи и снятый процесс.

    python tool/try_helper.py build/windows/x64/runner/Release/StormGateCore.exe dist/configs/subscription_full-windows-proxy-lan.json

Меняет системный прокси текущего пользователя и возвращает его, поэтому предназначен для сборочной машины.
Режим TUN здесь не проверяется: он отключил бы сборочную машину от сети. Узлы в образце учебные, наружу ничего не идёт.
"""
import json
import secrets
import socket
import subprocess
import sys
import time
from pathlib import Path


def proxy_state() -> tuple[int, str]:
    import winreg

    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Internet Settings") as key:
        def value(name, default):
            try:
                return winreg.QueryValueEx(key, name)[0]
            except FileNotFoundError:
                return default
        return value("ProxyEnable", 0), value("ProxyServer", "")


def free_port() -> int:
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


def listens(port: int) -> bool:
    with socket.socket() as probe:
        probe.settimeout(1)
        return probe.connect_ex(("127.0.0.1", port)) == 0


def expect(condition: bool, text: str) -> None:
    if not condition:
        raise SystemExit(f"Ошибка: {text}")
    print(f"  {text}")


class Session:
    def __init__(self, helper: list[str], sample: dict):
        self.control, self.proxy = free_port(), free_port()
        sample["inbounds"][0]["listen_port"] = self.proxy
        sample["experimental"]["clash_api"]["external_controller"] = f"127.0.0.1:{self.control}"
        token = secrets.token_hex(24)
        with socket.create_server(("127.0.0.1", 0)) as gate:
            gate.settimeout(15)
            self.process = subprocess.Popen([
                *helper, f"--port={gate.getsockname()[1]}", f"--token={token}", "--mode=proxy", f"--control={self.control}",
                f"--proxy={self.proxy}", "--lan=1"])
            self.link = gate.accept()[0]
        self.link.settimeout(30)
        self.lines = self.link.makefile("r", encoding="utf-8", errors="replace")
        expect(self.lines.readline().strip() == f"HELLO {token}", "помощник назвал одноразовый ключ")
        body = json.dumps(sample).encode()
        self.link.sendall(b"%d\n" % len(body) + body)

    def wait_for(self, word: str) -> None:
        for line in self.lines:
            line = line.strip()
            if line == word:
                return
            print(f"    {line}")
            if line.startswith("FAILED"):
                break
        raise SystemExit(f"Ошибка: не пришло {word}")

    def started(self) -> None:
        self.wait_for("STARTED")
        expect(listens(self.control) and listens(self.proxy), "ядро слушает управление и прокси")
        expect(proxy_state() == (1, f"127.0.0.1:{self.proxy}"), "системный прокси указывает на ядро")

    def finished(self, before: tuple[int, str]) -> None:
        self.process.wait(15)
        for _ in range(50):
            if not listens(self.control) and not listens(self.proxy):
                break
            time.sleep(0.1)
        expect(not listens(self.control) and not listens(self.proxy), "ядро остановлено")
        now = proxy_state()
        expect(now[0] == before[0] and now[1] != f"127.0.0.1:{self.proxy}", "прежний прокси вернулся")

    def drop(self) -> None:
        """Обрыв, как при падении приложения. Файл поверх сокета держал бы соединение открытым."""
        self.lines.close()
        self.link.close()


def main(helper: list[str], sample: Path) -> None:
    config = json.loads(sample.read_text("utf-8"))
    before = proxy_state()

    print("Остановка по просьбе приложения")
    session = Session(helper, config)
    session.started()
    session.link.sendall(b"STOP\n")
    session.wait_for("STOPPED")
    session.finished(before)
    expect(session.process.returncode == 0, "помощник завершился без ошибки")
    session.drop()

    print("Приложение упало")
    session = Session(helper, config)
    session.started()
    session.drop()
    session.finished(before)

    print("Сняли самого помощника")
    session = Session(helper, config)
    session.started()
    session.process.kill()
    session.process.wait(15)
    subprocess.run([*helper, "--restore-proxy"], check=True, timeout=15)
    session.finished(before)
    session.drop()

    print("Подменённое ядро")
    core = Path(helper[-1]).parent / "core" / "sing-box.exe"
    if core.is_file():
        original = core.read_bytes()
        core.write_bytes(original + b"\0")
        try:
            session = Session(helper, config)
            expect("FAILED core-file" in session.lines.read(), "помощник отказался запускать чужой файл")
            session.process.wait(15)
            session.drop()
        finally:
            core.write_bytes(original)

    print("Опасная конфигурация")
    bad = json.loads(json.dumps(config))
    bad["log"]["output"] = r"C:\Windows\Temp\stormgate-forbidden.log"
    session = Session(helper, bad)
    expect("FAILED core-config" in session.lines.read(), "помощник отклонил запись файла из конфигурации")
    session.process.wait(15)
    session.drop()
    print("Готово")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main([sys.argv[1]], Path(sys.argv[2]))
