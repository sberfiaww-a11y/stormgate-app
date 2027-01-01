"""Проверки tool/release.py: python -m unittest tool/release_test.py"""
import base64
import json
import re
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import release  # noqa: E402


def decoded(value: str) -> str:
    return re.sub(r"\\u([0-9a-f]{4})", lambda found: chr(int(found[1], 16)), value)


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
            "SOURCE_URL": "https://github.com/example/app", "SEASON_WINTER": "false"})
        self.assertEqual(release.defines({}, "1.2.3")[1], ["API_BASE", "BOT_USERNAME", "SOURCE_URL"])

    def test_season_is_opt_in(self):
        self.assertEqual(release.defines({}, "1.2.3")[0]["SEASON_WINTER"], "false")
        self.assertEqual(release.defines({"SEASON_WINTER": "true"}, "1.2.3")[0]["SEASON_WINTER"], "true")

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
