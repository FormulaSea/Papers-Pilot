#!/usr/bin/env python3
"""Wire release signing + optional per-ABI native filtering into Gradle.

Signing comes from environment variables set by the Release workflow:
  PP_KEYSTORE_PATH, PP_KEYSTORE_PASSWORD, PP_KEY_ALIAS, PP_KEY_PASSWORD
Optional strict single-ABI filtering comes from:
  PP_ABI_FILTER (e.g. "arm64-v8a", "armeabi-v7a", "x86_64")
  When unset/empty, all ABIs are packaged (universal APK).
Works with both android/app/build.gradle (Groovy) and build.gradle.kts (Kotlin).
Safe to run twice.
"""
import re
import sys
from pathlib import Path

groovy = Path("android/app/build.gradle")
kts = Path("android/app/build.gradle.kts")

GROOVY_SIGNING_BLOCK = """    signingConfigs {
        release {
            storeFile file(System.getenv("PP_KEYSTORE_PATH") ?: "missing-keystore.jks")
            storePassword System.getenv("PP_KEYSTORE_PASSWORD")
            keyAlias System.getenv("PP_KEY_ALIAS")
            keyPassword System.getenv("PP_KEY_PASSWORD")
        }
    }

"""
KTS_SIGNING_BLOCK = """    signingConfigs {
        create("release") {
            storeFile = file(System.getenv("PP_KEYSTORE_PATH") ?: "missing-keystore.jks")
            storePassword = System.getenv("PP_KEYSTORE_PASSWORD")
            keyAlias = System.getenv("PP_KEY_ALIAS")
            keyPassword = System.getenv("PP_KEY_PASSWORD")
        }
    }

"""

GROOVY_ABI_BLOCK = """        def ppAbiFilter = (providers.environmentVariable("PP_ABI_FILTER").getOrNull() ?: "").trim()
        if (!ppAbiFilter.isEmpty()) {
            ndk {
                abiFilters.clear()
                abiFilters.addAll(ppAbiFilter.split(",").collect { it.trim() }.findAll { !it.isEmpty() })
            }
        }
"""

KTS_ABI_BLOCK = """        val ppAbiFilter = providers.environmentVariable("PP_ABI_FILTER").orNull?.trim().orEmpty()
        if (ppAbiFilter.isNotEmpty()) {
            ndk {
                abiFilters.clear()
                abiFilters.addAll(ppAbiFilter.split(",").map { it.trim() }.filter { it.isNotEmpty() })
            }
        }
"""


def patch(path: Path, signing_block: str, release_ref: str, abi_block: str) -> None:
    s = path.read_text()
    changed = False

    if "PP_KEYSTORE_PATH" not in s:
        m = re.search(r"^(\s*)buildTypes\s*\{", s, re.M)
        if not m:
            sys.exit(f"{path}: couldn't find buildTypes {{ — Flutter's template changed, update tool/patch_signing.py")
        s = s[: m.start()] + signing_block + s[m.start():]
        s, n = re.subn(r"signingConfig\s*=?\s*signingConfigs(\.debug|\.getByName\(\"debug\"\))", f"signingConfig = {release_ref}", s)
        if n == 0:
            sys.exit(f"{path}: couldn't find the debug signingConfig line — update tool/patch_signing.py")
        changed = True
        print(f"{path}: release signing wired in")
    else:
        print(f"{path}: release signing already patched")

    if "PP_ABI_FILTER" not in s:
        m = re.search(r"(^\s*defaultConfig\s*\{[^\n]*\n)", s, re.M)
        if not m:
            sys.exit(f"{path}: couldn't find defaultConfig {{ — Flutter's template changed, update tool/patch_signing.py")
        s = s[: m.end()] + abi_block + s[m.end():]
        changed = True
        print(f"{path}: PP_ABI_FILTER ndk filter wired in")
    else:
        print(f"{path}: PP_ABI_FILTER already patched")

    if changed:
        path.write_text(s)


if kts.exists():
    patch(kts, KTS_SIGNING_BLOCK, 'signingConfigs.getByName("release")', KTS_ABI_BLOCK)
elif groovy.exists():
    patch(groovy, GROOVY_SIGNING_BLOCK, "signingConfigs.release", GROOVY_ABI_BLOCK)
else:
    sys.exit("No android/app/build.gradle(.kts) — run `flutter create .` first")
