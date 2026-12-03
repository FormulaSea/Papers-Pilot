#!/usr/bin/env python3
"""Wire the release signing key into the Gradle file that `flutter create` generates.

The key comes from environment variables set by the Release workflow:
  PP_KEYSTORE_PATH, PP_KEYSTORE_PASSWORD, PP_KEY_ALIAS, PP_KEY_PASSWORD
Works with both android/app/build.gradle (Groovy) and build.gradle.kts (Kotlin).
Safe to run twice.
"""
import re
import sys
from pathlib import Path

groovy = Path("android/app/build.gradle")
kts = Path("android/app/build.gradle.kts")

GROOVY_BLOCK = """    signingConfigs {
        release {
            storeFile file(System.getenv("PP_KEYSTORE_PATH") ?: "missing-keystore.jks")
            storePassword System.getenv("PP_KEYSTORE_PASSWORD")
            keyAlias System.getenv("PP_KEY_ALIAS")
            keyPassword System.getenv("PP_KEY_PASSWORD")
        }
    }

"""
KTS_BLOCK = """    signingConfigs {
        create("release") {
            storeFile = file(System.getenv("PP_KEYSTORE_PATH") ?: "missing-keystore.jks")
            storePassword = System.getenv("PP_KEYSTORE_PASSWORD")
            keyAlias = System.getenv("PP_KEY_ALIAS")
            keyPassword = System.getenv("PP_KEY_PASSWORD")
        }
    }

"""


def patch(path: Path, block: str, release_ref: str) -> None:
    s = path.read_text()
    if "PP_KEYSTORE_PATH" in s:
        print(f"{path}: already patched")
        return
    m = re.search(r"^(\s*)buildTypes\s*\{", s, re.M)
    if not m:
        sys.exit(f"{path}: couldn't find buildTypes {{ — Flutter's template changed, update tool/patch_signing.py")
    s = s[: m.start()] + block + s[m.start():]
    s, n = re.subn(r"signingConfig\s*=?\s*signingConfigs(\.debug|\.getByName\(\"debug\"\))", f"signingConfig = {release_ref}", s)
    if n == 0:
        sys.exit(f"{path}: couldn't find the debug signingConfig line — update tool/patch_signing.py")
    path.write_text(s)
    print(f"{path}: release signing wired in")


if kts.exists():
    patch(kts, KTS_BLOCK, 'signingConfigs.getByName("release")')
elif groovy.exists():
    patch(groovy, GROOVY_BLOCK, "signingConfigs.release")
else:
    sys.exit("No android/app/build.gradle(.kts) — run `flutter create .` first")
