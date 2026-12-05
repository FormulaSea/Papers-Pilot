#!/usr/bin/env python3
"""Enable Android core library desugaring in the Gradle file that `flutter create` generates.

Required by `flutter_local_notifications` for Java 8+ time/scheduling APIs across Android versions.
Works with both android/app/build.gradle.kts (Kotlin) and android/app/build.gradle (Groovy).
Safe to run twice.
"""
import re
import sys
from pathlib import Path

groovy = Path("android/app/build.gradle")
kts = Path("android/app/build.gradle.kts")


def patch_kts(path: Path) -> None:
    s = path.read_text()
    changed = False
    if "isCoreLibraryDesugaringEnabled" not in s:
        m = re.search(r"(compileOptions\s*\{)", s)
        if not m:
            sys.exit(f"{path}: couldn't find compileOptions {{")
        s = s[: m.end()] + "\n        isCoreLibraryDesugaringEnabled = true" + s[m.end() :]
        changed = True
    if "desugar_jdk_libs" not in s:
        if re.search(r"^dependencies\s*\{", s, re.M):
            s = re.sub(
                r"(^dependencies\s*\{)",
                '\\1\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")',
                s,
                count=1,
                flags=re.M,
            )
        else:
            s = s.rstrip() + '\n\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")\n}\n'
        changed = True
    if "proguard-rules.pro" not in s:
        m = re.search(r"(release\s*\{)", s)
        if m:
            s = (
                s[: m.end()]
                + '\n            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")'
                + s[m.end() :]
            )
            changed = True
    if changed:
        path.write_text(s)
        print(f"{path}: core library desugaring enabled")
    else:
        print(f"{path}: already patched")


def patch_groovy(path: Path) -> None:
    s = path.read_text()
    changed = False
    if "coreLibraryDesugaringEnabled" not in s:
        m = re.search(r"(compileOptions\s*\{)", s)
        if not m:
            sys.exit(f"{path}: couldn't find compileOptions {{")
        s = s[: m.end()] + "\n        coreLibraryDesugaringEnabled true" + s[m.end() :]
        changed = True
    if "desugar_jdk_libs" not in s:
        if re.search(r"^dependencies\s*\{", s, re.M):
            s = re.sub(
                r"(^dependencies\s*\{)",
                "\\1\n    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.1.4'",
                s,
                count=1,
                flags=re.M,
            )
        else:
            s = s.rstrip() + "\n\ndependencies {\n    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.1.4'\n}\n"
        changed = True
    if "proguard-rules.pro" not in s:
        m = re.search(r"(release\s*\{)", s)
        if m:
            s = (
                s[: m.end()]
                + '\n            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")'
                + s[m.end() :]
            )
            changed = True
    if changed:
        path.write_text(s)
        print(f"{path}: core library desugaring enabled")
    else:
        print(f"{path}: already patched")


if kts.exists():
    patch_kts(kts)
elif groovy.exists():
    patch_groovy(groovy)
else:
    sys.exit("No android/app/build.gradle(.kts) — run `flutter create .` first")
