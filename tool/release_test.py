"""Проверки tool/release.py: python -m unittest tool/release_test.py"""
import base64
import json
import os
import re
import shutil
import subprocess
import sys
import textwrap
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import release  # noqa: E402


def decoded(value: str) -> str:
    return re.sub(r"\\u([0-9a-f]{4})", lambda found: chr(int(found[1], 16)), value)


def workflow_job(workflow: str, name: str) -> str:
    """Match a two-space-indented job, without another YAML dependency."""
    return re.search(rf"(?ms)^  {re.escape(name)}:\n(.*?)(?=^  [\w-]+:\n|\Z)", workflow)[1]


def signing_script(job: str) -> str:
    return textwrap.dedent(re.search(r"(?ms)^        run: \|\n(.*?)(?=^      -|\Z)", job)[1])


def shell_path():
    shell = shutil.which("bash")
    if os.name == "nt":
        git = shutil.which("git")
        # Prefer Git for Windows over the WSL launcher: all fixtures use local temporary files.
        if git:
            candidate = Path(git).resolve().parent.parent / "bin/bash.exe"
            if candidate.is_file():
                return str(candidate)
        return None
    return shell


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def test_tag_must_match_the_app_version(self):
        version = release.app_version()
        release.check_tag(version, "")
        release.check_tag(version, f"v{version}")
        with self.assertRaises(release.Problem):
            release.check_tag(version, "v0.0.1")

    def test_changelog_describes_the_current_version(self):
        notes = release.notes_of((release.ROOT / "CHANGELOG.md").read_text("utf-8"), release.app_version())
        self.assertEqual(set(notes), {"ru", "en"})
        with self.assertRaises(release.Problem):
            release.notes_of("## 1.0.0\n\n- ru: Только по-русски\n\n## 0.9.0\n\n- en: Old\n", "1.0.0")

    def test_core_version_is_the_same_everywhere(self):
        text = {name: (release.ROOT / name).read_text("utf-8-sig") for name in (
            "tool/build_libbox.sh", "tool/fetch_core.ps1", ".github/workflows/build.yml", "NOTICE.md", "README.md")}
        version = re.search(r"^version=(\S+)$", text["tool/build_libbox.sh"], re.MULTILINE)[1]
        self.assertRegex(text["tool/build_libbox.sh"], r"(?m)^commit=[0-9a-f]{40}$")
        self.assertIn(f"$version = '{version}'", text["tool/fetch_core.ps1"])
        self.assertIn(f"CORE: sing-box-{version}-linux-amd64", text[".github/workflows/build.yml"])
        self.assertIn(f"/download/v{version}/", text[".github/workflows/build.yml"])
        for name in ("NOTICE.md", "README.md"):
            self.assertIn(version, text[name], name)

    def test_defines_take_addresses_from_the_repository(self):
        values, missing = release.defines({"GITHUB_REPOSITORY": "example/app", "API_BASE": "https://sub.example.com/",
                                           "BOT_USERNAME": "@example_bot", "SEASON_WINTER": "False"}, "1.2.3")
        self.assertEqual(missing, [])
        self.assertEqual(values, {
            "APP_VERSION": "1.2.3", "API_BASE": "https://sub.example.com", "BOT_USERNAME": "example_bot",
            "UPDATE_MANIFEST": "https://github.com/example/app/releases/latest/download/latest.json",
            "UPDATE_DOWNLOAD_ORIGIN": "",
            "SOURCE_URL": "https://github.com/example/app", "SEASON_WINTER": "false"})
        self.assertEqual(release.defines({}, "1.2.3")[1], ["API_BASE", "BOT_USERNAME", "SOURCE_URL"])

    def test_season_is_opt_in(self):
        self.assertEqual(release.defines({}, "1.2.3")[0]["SEASON_WINTER"], "false")
        self.assertEqual(release.defines({"SEASON_WINTER": "true"}, "1.2.3")[0]["SEASON_WINTER"], "true")

    def test_download_base_pins_the_exact_origin_for_the_same_manifest_builder(self):
        for base, origin in (
            ("https://downloads.example.co.uk/releases/v1", "https://downloads.example.co.uk"),
            ("https://downloads.example.co.uk:443/releases", "https://downloads.example.co.uk"),
            ("https://downloads.example.co.uk:8443/releases", "https://downloads.example.co.uk:8443"),
        ):
            with self.subTest(base=base):
                self.assertEqual(release.defines({"DOWNLOAD_BASE": base}, "1.2.3")[0]["UPDATE_DOWNLOAD_ORIGIN"], origin)
        for name in release.BUILDS:
            (self.folder / name).write_bytes(b"fixture")
        for base in (
            "http://downloads.example.co.uk/releases",
            "https://downloads.example.co.uk@another.test/releases",
            "https://@downloads.example.co.uk/releases",
            "https://downloads.example.co.uk./releases",
            "https://downloads.example.co.uk/releases?query=1",
            "https://downloads.example.co.uk/releases#section",
            "https://downloads.example.co.uk/a%2fb",
            "https://downloads.example.co.uk/a/%2e%2e",
            "https://downloads.example.co.uk:0/releases",
        ):
            with self.subTest(base=base), self.assertRaises(release.Problem):
                release.defines({"DOWNLOAD_BASE": base}, "1.2.3")
            with self.subTest(base=base), self.assertRaises(release.Problem):
                release.manifest(self.folder, base, "1.2.3", {})
        data = release.manifest(self.folder, "https://downloads.example.co.uk/releases", "1.2.3", {})
        self.assertEqual(data["android"]["url"], "https://downloads.example.co.uk/releases/" + release.ANDROID)

    def test_wrong_settings_stop_the_build(self):
        for name, value in (("API_BASE", "http://sub.example.com"), ("API_BASE", "https://sub.example.com/token"),
                            ("BOT_USERNAME", "https://t.me/example_bot"), ("SEASON_WINTER", "1"), ("SOURCE_URL", "example.com")):
            with self.subTest(name=name, value=value), self.assertRaises(release.Problem):
                release.defines({name: value}, "1.0.0")

    def test_signing_survives_any_password(self):
        secret = r"  pa\ss=w:or#d!Ю"
        env = {"ANDROID_KEYSTORE_BASE64": base64.encodebytes(b"keystore" * 20).decode(), "ANDROID_KEYSTORE_PASSWORD": secret,
               "ANDROID_KEY_ALIAS": "upload", "ANDROID_KEY_PASSWORD": "simple"}
        self.assertTrue(release.signing(env, self.folder))
        lines = dict(line.split("=", 1) for line in (self.folder / "key.properties").read_text("ascii").splitlines())
        self.assertEqual({name: decoded(value) for name, value in lines.items()}, {
            "storeFile": (self.folder / "release.keystore").resolve().as_posix(), "storePassword": secret,
            "keyAlias": "upload", "keyPassword": "simple"})
        self.assertEqual((self.folder / "release.keystore").read_bytes(), b"keystore" * 20)

    def test_signing_without_a_key(self):
        self.assertFalse(release.signing({}, self.folder))
        self.assertEqual(list(self.folder.iterdir()), [])
        with self.assertRaises(release.Problem) as caught:
            release.signing({"ANDROID_KEYSTORE_PASSWORD": "hidden-value"}, self.folder)
        self.assertNotIn("hidden-value", str(caught.exception))

    def test_local_signing_never_overwrites_existing_files_or_leaves_a_key_on_invalid_password(self):
        env = {"ANDROID_KEYSTORE_BASE64": base64.b64encode(b"synthetic-key").decode(),
               "ANDROID_KEYSTORE_PASSWORD": "fixture", "ANDROID_KEY_ALIAS": "upload", "ANDROID_KEY_PASSWORD": "fixture"}
        for name in ("release.keystore", "key.properties"):
            with self.subTest(existing=name):
                prior = self.folder / name
                prior.write_bytes(b"previous fixture")
                with self.assertRaises(release.Problem):
                    release.signing(env, self.folder)
                self.assertEqual(prior.read_bytes(), b"previous fixture")
                self.assertEqual(list(self.folder.iterdir()), [prior])
                prior.unlink()
        for changes in ({"ANDROID_KEYSTORE_BASE64": " "}, {"ANDROID_KEYSTORE_PASSWORD": "invalid-😀"}):
            with self.subTest(changes=changes), self.assertRaises(release.Problem):
                release.signing(env | changes, self.folder)
        self.assertEqual(list(self.folder.iterdir()), [])

    def test_release_credentials_are_exclusive_to_a_separate_protected_tag_signer(self):
        workflow = (release.ROOT / ".github/workflows/build.yml").read_text("utf-8")
        android = workflow_job(workflow, "android")
        sign = workflow_job(workflow, "android-sign")
        publish = workflow_job(workflow, "release")
        event = "github.event_name == 'push' && github.ref_type == 'tag' && github.ref_protected"
        self.assertIn("if: " + event, sign)
        self.assertIn("if: " + event, publish)
        self.assertIn("environment: android-release", sign)
        self.assertIn("needs: android", sign)
        self.assertNotIn("checkout@", sign)
        self.assertNotIn("flutter-action@", sign)
        self.assertNotIn("actions/cache@", sign)
        self.assertNotIn("secrets.", android)
        self.assertIn("test ! -e android/key.properties", android)
        secrets = re.findall(r"secrets\.(ANDROID_[A-Z0-9_]+)", workflow)
        expected = ["ANDROID_KEYSTORE_BASE64", "ANDROID_KEYSTORE_PASSWORD", "ANDROID_KEY_ALIAS", "ANDROID_KEY_PASSWORD"]
        self.assertCountEqual(secrets, expected)
        self.assertCountEqual(re.findall(r"secrets\.(ANDROID_[A-Z0-9_]+)", sign), expected)
        self.assertIn("vars.ANDROID_SIGNER_SHA256", sign)
        self.assertIn("name: android-test-apks", android)
        self.assertIn("name: android-test-apks", sign)
        self.assertIn("name: StormGate-android", sign)
        self.assertIn("needs: [android-sign, windows]", publish)
        self.assertIn("name: StormGate-android", publish)
        self.assertIn("name: StormGate-windows", publish)
        self.assertNotIn("pattern:", publish)
        self.assertNotIn("name: android-test-apks", publish)
        self.assertIn("draft: true", publish)
        self.assertIn("Get-AuthenticodeSignature", workflow_job(workflow, "windows"))
        self.assertIn("Do not publish before Windows Authenticode", publish)

    @unittest.skipUnless(shell_path(), "POSIX shell or Git for Windows required for signing-script fixture")
    def test_signing_recipe_checks_both_certificates_and_cleans_fixture_keys(self):
        workflow = (release.ROOT / ".github/workflows/build.yml").read_text("utf-8")
        script = signing_script(workflow_job(workflow, "android-sign"))
        # Mock only apksigner. No Android keys, APKs or network are used by this fixture.
        mock_signer = """#!/usr/bin/env bash
set -euo pipefail
mode=$1
shift
case "$mode" in
  sign)
    expected_ks_pass=0
    expected_key_pass=0
    while [[ "$1" = --* ]]; do
      case "$1" in
        --ks)
          grep -q '^fixture-key$' "$2"
          ;;
        --ks-pass)
          test "$2" = "env:ANDROID_KEYSTORE_PASSWORD" && expected_ks_pass=1
          ;;
        --key-pass)
          test "$2" = "env:ANDROID_KEY_PASSWORD" && expected_key_pass=1
          ;;
        --out)
          out=$2
          ;;
      esac
      shift 2
    done
    test "$expected_ks_pass" = 1 && test "$expected_key_pass" = 1
    test -z "${ANDROID_KEYSTORE_BASE64:-}"
    cp "$1" "$out"
    ;;
  verify)
    test "$1" = --print-certs && test -s "$2"
    if [[ "$2" = *arm64* ]]; then
      digest=$FIXTURE_SECOND_DIGEST
    else
      digest=$FIXTURE_FIRST_DIGEST
    fi
    case "$FIXTURE_REPORT_FORMAT" in
      legacy) printf 'Signer #1 certificate SHA-256 digest: %s\\n' "$digest" ;;
      modern) printf 'V2 Signer: certificate SHA-256 digest: %s\\n' "$digest" ;;
      modern-schemes)
        for scheme in V1 V2 V3; do
          printf '%s Signer: certificate SHA-256 digest: %s\\n' "$scheme" "$digest"
        done
        ;;
      missing) echo 'Verified APK' ;;
      source-stamp) printf 'Source Stamp Signer certificate SHA-256 digest: %s\\n' "$digest" ;;
      invalid) exit 8 ;;
      *) exit 9 ;;
    esac
    if [ -n "${FIXTURE_EXTRA:-}" ]; then
      printf '%s\\n' "$FIXTURE_EXTRA"
    fi
    ;;
  *) exit 9 ;;
esac
"""
        digest = "a" * 64
        other = "b" * 64
        for case, changes, ok in (
            ("match", {"ANDROID_SIGNER_SHA256": "AA:" * 31 + "AA"}, True),
            ("modern", {"FIXTURE_REPORT_FORMAT": "modern", "FIXTURE_FIRST_DIGEST": "A" * 64}, True),
            ("modern-schemes", {"FIXTURE_REPORT_FORMAT": "modern-schemes"}, True),
            ("first-wrong", {"FIXTURE_FIRST_DIGEST": other}, False),
            ("second-wrong", {"FIXTURE_SECOND_DIGEST": other}, False),
            ("modern-second-wrong", {"FIXTURE_REPORT_FORMAT": "modern", "FIXTURE_SECOND_DIGEST": other}, False),
            ("two-signers", {"FIXTURE_EXTRA": f"Signer #2 certificate SHA-256 digest: {digest}"}, False),
            ("duplicate-legacy", {"FIXTURE_EXTRA": f"Signer #1 certificate SHA-256 digest: {digest}"}, False),
            ("duplicate-scheme", {"FIXTURE_REPORT_FORMAT": "modern", "FIXTURE_EXTRA": f"V2 Signer: certificate SHA-256 digest: {digest}"}, False),
            ("different-scheme-cert", {"FIXTURE_REPORT_FORMAT": "modern", "FIXTURE_EXTRA": f"V3 Signer: certificate SHA-256 digest: {other}"}, False),
            ("malformed-scheme-cert", {"FIXTURE_REPORT_FORMAT": "modern", "FIXTURE_EXTRA": "V3 Signer: certificate SHA-256 digest: bad"}, False),
            ("unknown-signer", {"FIXTURE_EXTRA": f"Unknown Signer: certificate SHA-256 digest: {digest}"}, False),
            ("mixed-formats", {"FIXTURE_EXTRA": f"V2 Signer: certificate SHA-256 digest: {digest}"}, False),
            ("no-certificate", {"FIXTURE_REPORT_FORMAT": "missing"}, False),
            ("source-stamp-not-app-signer", {"FIXTURE_REPORT_FORMAT": "source-stamp"}, False),
            ("verify-failed", {"FIXTURE_REPORT_FORMAT": "invalid"}, False),
            ("no-pin", {"ANDROID_SIGNER_SHA256": ""}, False),
            ("bad-pin", {"ANDROID_SIGNER_SHA256": "not-digest"}, False),
            ("no-key", {"ANDROID_KEYSTORE_BASE64": None}, False),
        ):
            with self.subTest(case=case):
                folder = self.folder / case
                input_dir = folder / "input"
                input_dir.mkdir(parents=True)
                (folder / "runner").mkdir()
                for name in (release.ANDROID, release.ANDROID_ARM64):
                    (input_dir / name).write_bytes(b"synthetic-apk")
                signer = folder / "sdk/build-tools/1.0/apksigner"
                signer.parent.mkdir(parents=True)
                signer.write_bytes(mock_signer.encode("utf-8"))
                signer.chmod(0o700)
                env = {k: os.environ[k] for k in ("PATH", "SYSTEMROOT", "WINDIR", "COMSPEC", "HOME", "TEMP", "TMP")
                       if k in os.environ}
                env.update(ANDROID_HOME="sdk", RUNNER_TEMP="runner", ANDROID_SIGNER_SHA256=digest,
                           ANDROID_KEYSTORE_BASE64=base64.b64encode(b"fixture-key").decode("ascii"),
                           ANDROID_KEYSTORE_PASSWORD="fixture-password", ANDROID_KEY_ALIAS="fixture-alias",
                           ANDROID_KEY_PASSWORD="fixture-password", FIXTURE_FIRST_DIGEST=digest,
                           FIXTURE_SECOND_DIGEST=digest, FIXTURE_REPORT_FORMAT="legacy", FIXTURE_EXTRA="")
                for name, value in changes.items():
                    if value is None:
                        env.pop(name)
                    else:
                        env[name] = value
                result = subprocess.run([shell_path(), "-c", script], cwd=folder, env=env,
                                        capture_output=True, text=True, encoding="utf8", timeout=20)
                self.assertEqual(result.returncode == 0, ok, result.stdout + result.stderr)
                self.assertEqual(list((folder / "runner").iterdir()), [], "temporary fixture key remained")
                if ok:
                    self.assertEqual({item.name for item in (folder / "dist").iterdir()},
                                     {release.ANDROID, release.ANDROID_ARM64})

    def test_administrative_uninstall_has_no_per_user_cleanup(self):
        installer = (release.ROOT / "windows/installer/stormgate.iss").read_text("utf-8-sig")
        self.assertIn("PrivilegesRequired=admin", installer)
        self.assertIn('Parameters: "--prepare-uninstall"', installer)
        self.assertIn("RemovalNotice", installer)
        self.assertIn("if not UninstallSilent", installer)
        # Inno cannot impersonate the original user at uninstall time. All
        # personal cleanup is an explicit action in the normal-user runner.
        code = installer.split("[Code]", 1)[1]
        self.assertNotRegex(code, r"\b(RegDelete\w*|DelTree|RemoveDir|Exec)\s*\(")
        self.assertNotIn("Root: HKCU", installer)
        self.assertNotIn("{userappdata}", installer)
        self.assertNotIn("{localappdata}", installer)
        runner = (release.ROOT / "windows/runner/system.cpp").read_text("utf-8")
        self.assertIn("ElevatedOrUnknown() || !CoreAbsent()", runner)
        self.assertIn('L"--restore-proxy", true) != "ok"', runner)
        self.assertIn("FILE_ATTRIBUTE_REPARSE_POINT", runner)

    def test_android_notification_stop_persists_opt_out_before_off(self):
        # Source contract for the Android-only service: the notification and
        # system callbacks never travel through the MethodChannel stop wrapper.
        service = (release.ROOT / "android/app/src/main/kotlin/app/stormgate/client/TunnelService.kt").read_text("utf-8")
        self.assertRegex(service, r"ACTION_STOP -> \{\s*close\(null\)")
        close = service.split("private fun close(failure: String?)", 1)[1].split("override fun onRevoke()", 1)[0]
        self.assertIn("val first = shuttingDown.compareAndSet(false, true)", close)
        self.assertLess(close.index("shuttingDown.compareAndSet"), close.index("setWanted(this, false)"))
        worker = close.split("Tunnel.set(Phase.stopping)", 1)[1]
        self.assertIn("val optedOut = !optOutRequested.get() || persistWantedOff(this)", worker)
        self.assertLess(worker.index("persistWantedOff(this)"), worker.index("Tunnel.set(Phase.off"))
        self.assertIn('failure = if (optedOut) failure else "coreFailed"', worker)
        self.assertIn("if (disableRecovery && !persistWantedOff(this))", close.split("Tunnel.set(Phase.stopping)", 1)[0])
        self.assertRegex(service, r"fun persistWantedOff\(context: Context\): Boolean = runCatching \{\s*state\(context\)\.edit\(\)\.putBoolean\(WANTED, false\)\.commit\(\)\s*\}\.getOrDefault\(false\)")

    def test_helper_exit_deadline_never_leaks_its_one_use_argument(self):
        import try_helper

        class IdleProcess:
            def wait(self, timeout):
                self.timeout = timeout
                raise subprocess.TimeoutExpired(["helper", "fixture-private-argument"], timeout)

        session = try_helper.Session.__new__(try_helper.Session)
        session.process = IdleProcess()
        # Mock only a process waiting for exit; no registry, socket or VPN.
        with self.assertRaises(SystemExit) as caught:
            session.finished((0, "", "", ""))
        self.assertEqual(session.process.timeout, 15)
        self.assertNotIn("fixture-private-argument", str(caught.exception))

    def test_native_protocol_fixture_is_in_windows_ci(self):
        workflow = (release.ROOT / ".github/workflows/build.yml").read_text("utf-8")
        windows = workflow_job(workflow, "windows")
        self.assertIn("StormGateNativeProtocolTest.exe", windows)
        self.assertIn("if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }", windows)
        fixture = (release.ROOT / "windows/core_host/protocol_test.cpp").read_text("utf8")
        self.assertIn("NativeReady(true, true, false, true)", fixture)
        self.assertIn("EnableProxyTransaction(failedRestore", fixture)

    def test_manifest_matches_what_the_app_expects(self):
        with self.assertRaises(release.Problem):
            release.manifest(self.folder, "https://example.com/files", "1.2.3", {})
        for name in release.BUILDS:
            (self.folder / name).write_bytes(name.encode())
        data = json.loads(json.dumps(release.manifest(self.folder, "https://example.com/files/", "1.2.3", {"ru": "Да", "en": "Yes"})))
        self.assertEqual(data["version"], "1.2.3")
        self.assertEqual(data["android"]["url"], f"https://example.com/files/{release.ANDROID}")
        self.assertEqual(data["windows"]["size"], len(release.WINDOWS))
        self.assertRegex(data["windows"]["sha256"], r"^[0-9a-f]{64}$")


if __name__ == "__main__":
    unittest.main()
