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


def proxy_state() -> tuple[int, str, str, str]:
    import winreg

    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Internet Settings") as key:
        def value(name, default):
            try:
                return winreg.QueryValueEx(key, name)[0]
            except FileNotFoundError:
                return default
        return (value("ProxyEnable", 0), value("ProxyServer", ""),
                value("ProxyOverride", ""), value("AutoConfigURL", ""))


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
        expect(proxy_state()[:2] == (1, f"127.0.0.1:{self.proxy}"), "системный прокси указывает на ядро")

    def finished(self, before: tuple[int, str, str, str]) -> None:
        # STOPPED must be terminal even while the client keeps its socket
        # open. Keep the same deadline; do not hide a watcher hang via drop().
        try:
            self.process.wait(15)
        except subprocess.TimeoutExpired:
            raise SystemExit("Helper did not exit within 15 seconds after cleanup") from None
        for _ in range(50):
            if not listens(self.control) and not listens(self.proxy):
                break
            time.sleep(0.1)
        expect(not listens(self.control) and not listens(self.proxy), "ядро остановлено")
        now = proxy_state()
        expect(now == before, "прежний сервер, флаги, исключения и PAC вернулись")

    def drop(self) -> None:
        """Обрыв, как при падении приложения. Файл поверх сокета держал бы соединение открытым."""
        self.lines.close()
        self.link.close()


def spoiled(config: dict) -> dict[str, str]:
    """Отличия от того, что собирает приложение. Каждое помощник обязан отклонить."""
    text = json.dumps(config, ensure_ascii=False)

    def changed(edit) -> str:
        copy = json.loads(text)
        edit(copy)
        return json.dumps(copy, ensure_ascii=False)

    return {
        "незнакомое поле": changed(lambda c: c["log"].update(output="stormgate.log")),
        "незнакомый раздел": changed(lambda c: c.update(services=[])),
        "узел незнакомого вида": changed(lambda c: c["outbounds"].append({"type": "other", "tag": "x"})),
        "вид узла не строкой": changed(lambda c: c["outbounds"].append({"type": ["direct"], "tag": "x"})),
        "прокси на всех адресах": changed(lambda c: c["inbounds"][0].update(listen="0.0.0.0")),
        "управление на всех адресах": changed(lambda c: c["experimental"]["clash_api"].update(external_controller=":9090")),
        "повтор поля": text.replace('"log": {', '"log": {"level": "warn", ', 1),
        "экранированное имя": text.replace('"log"', '"\\u006cog"', 1),
        "комментарий": text.replace("{", "{ /* */ ", 1),
        "лишняя запятая": text[:-1] + ",}",
        "данные после конца": text + "{}",
        "глубокая вложенность": '{"log": ' + "[" * 40 + "]" * 40 + "}",
        "обрыв": text[:-1],
        "пустой ввод": "",
    }


def check_shape(helper: list[str], sample: Path) -> None:
    def accepted(text: str) -> bool:
        return subprocess.run([*helper, "--check"], input=text.encode(), timeout=15).returncode == 0

    samples = sorted(sample.parent.glob("*-windows-*.json"))
    expect(len(samples) > 1 and all(accepted(path.read_text("utf-8")) for path in samples), f"приняты все образцы приложения: {len(samples)}")
    config = json.loads(sample.read_text("utf-8"))
    for name, text in spoiled(config).items():
        expect(text != json.dumps(config, ensure_ascii=False) and not accepted(text), f"отклонено: {name}")


def main(helper: list[str], sample: Path) -> None:
    print("Форма конфигурации")
    check_shape(helper, sample)
    config = json.loads(sample.read_text("utf-8"))
    before = proxy_state()

    print("Остановка по просьбе приложения")
    session = Session(helper, config)
    session.started()
    # The helper must recognize a STOP split across independent TCP reads.
    session.link.sendall(b"ST")
    time.sleep(0.1)
    session.link.sendall(b"OP\n")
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
