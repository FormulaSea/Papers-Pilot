#!/usr/bin/env python3
"""Configure Firebase Google Services Gradle plugin for Android after `flutter create .`.

- If GOOGLE_SERVICES_JSON is set in the environment (raw JSON or base64-encoded JSON),
  validates and writes `android/app/google-services.json`.
- Declares `com.google.gms.google-services` in `android/settings.gradle(.kts)`.
- Conditionally applies `com.google.gms.google-services` in `android/app/build.gradle(.kts)`
  ONLY when `google-services.json` is present, so local/fork builds without the secret still compile.
Safe to run twice.
"""
import base64
import json
import os
import re
import sys
from pathlib import Path

GOOGLE_SERVICES_VERSION = "4.6.0"
APP_CONFIG = Path("android/app/google-services.json")


def materialize_config() -> bool:
    raw = os.environ.get("GOOGLE_SERVICES_JSON", "").strip()
    if not raw:
        return APP_CONFIG.exists()
    text = raw
    if not text.startswith("{"):
        try:
            text = base64.b64decode(text).decode("utf-8")
        except Exception as exc:
            sys.exit(f"GOOGLE_SERVICES_JSON is neither valid JSON nor valid base64: {exc}")
    try:
        parsed = json.loads(text)
    except Exception as exc:
        sys.exit(f"GOOGLE_SERVICES_JSON is not valid JSON: {exc}")
    if not isinstance(parsed, dict) or "project_info" not in parsed or "client" not in parsed:
        sys.exit("GOOGLE_SERVICES_JSON does not look like a Firebase google-services.json file")
    APP_CONFIG.parent.mkdir(parents=True, exist_ok=True)
    APP_CONFIG.write_text(json.dumps(parsed, indent=2) + "\n", encoding="utf-8")
    print(f"{APP_CONFIG}: written from GOOGLE_SERVICES_JSON secret")
    return True


def patch_settings_kts(path: Path) -> None:
    s = path.read_text(encoding="utf-8")
    if "com.google.gms.google-services" in s:
        print(f"{path}: already patched")
        return
    m = re.search(r"(plugins\s*\{)", s)
    if not m:
        sys.exit(f"{path}: couldn't find plugins {{")
    decl = f'\n    id("com.google.gms.google-services") version "{GOOGLE_SERVICES_VERSION}" apply false'
    s = s[: m.end()] + decl + s[m.end() :]
    path.write_text(s, encoding="utf-8")
    print(f"{path}: google-services plugin declared ({GOOGLE_SERVICES_VERSION})")


def patch_settings_groovy(path: Path) -> None:
    s = path.read_text(encoding="utf-8")
    if "com.google.gms.google-services" in s:
        print(f"{path}: already patched")
        return
    m = re.search(r"(plugins\s*\{)", s)
    if not m:
        sys.exit(f"{path}: couldn't find plugins {{")
    decl = f"\n    id 'com.google.gms.google-services' version '{GOOGLE_SERVICES_VERSION}' apply false"
    s = s[: m.end()] + decl + s[m.end() :]
    path.write_text(s, encoding="utf-8")
    print(f"{path}: google-services plugin declared ({GOOGLE_SERVICES_VERSION})")


def patch_app_kts(path: Path) -> None:
    s = path.read_text(encoding="utf-8")
    if "com.google.gms.google-services" in s:
        print(f"{path}: already patched")
        return
    snippet = (
        '\nif (file("google-services.json").exists()) {\n'
        '    apply(plugin = "com.google.gms.google-services")\n'
        "}\n"
    )
    s = s.rstrip() + "\n" + snippet
    path.write_text(s, encoding="utf-8")
    print(f"{path}: conditional google-services apply added")


def patch_app_groovy(path: Path) -> None:
    s = path.read_text(encoding="utf-8")
    if "com.google.gms.google-services" in s:
        print(f"{path}: already patched")
        return
    snippet = (
        "\nif (file('google-services.json').exists()) {\n"
        "    apply plugin: 'com.google.gms.google-services'\n"
        "}\n"
    )
    s = s.rstrip() + "\n" + snippet
    path.write_text(s, encoding="utf-8")
    print(f"{path}: conditional google-services apply added")


def main() -> None:
    has_cfg = materialize_config()
    settings_kts = Path("android/settings.gradle.kts")
    settings_groovy = Path("android/settings.gradle")
    app_kts = Path("android/app/build.gradle.kts")
    app_groovy = Path("android/app/build.gradle")

    if settings_kts.exists():
        patch_settings_kts(settings_kts)
    elif settings_groovy.exists():
        patch_settings_groovy(settings_groovy)
    else:
        sys.exit("No android/settings.gradle(.kts) — run `flutter create .` first")

    if app_kts.exists():
        patch_app_kts(app_kts)
    elif app_groovy.exists():
        patch_app_groovy(app_groovy)
    else:
        sys.exit("No android/app/build.gradle(.kts) — run `flutter create .` first")

    print(f"Firebase Android config present: {has_cfg}")


if __name__ == "__main__":
    main()
