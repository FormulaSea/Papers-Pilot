# Releasing PaperPilot

Every release is a signed APK on a GitHub Release. Students' apps check that page, show "Update available" on Today, download the APK, verify it and open Android's installer. Nobody needs a computer to ship a release — it runs from the GitHub website or app.

## One-time setup

### 1. Put the code on GitHub
Create a **public** repository (for example `paperpilot-app`) and upload this folder. Public is what lets students' phones download updates without a login. The code holds no passwords: the signing key lives in GitHub Secrets, and the school server address is already public.

> Want the code private? Then the app can't read GitHub's release files. Host `latest.json` and the APK on the school server instead, and build with `--dart-define=PP_UPDATE_URL=https://ibpaperpilot.onrender.com/<path>/latest.json` (backend list item 6.10).

### 2. Add the signing key as four secrets
Repository → **Settings → Secrets and variables → Actions → New repository secret**. Add:

| Name | Value |
| --- | --- |
| `PP_KEYSTORE_BASE64` | the long text from `PaperPilot-signing-secrets.txt` |
| `PP_KEYSTORE_PASSWORD` | the password from that file |
| `PP_KEY_PASSWORD` | the same password |
| `PP_KEY_ALIAS` | `paperpilot` |

**Keep `paperpilot-release.jks` and the secrets file somewhere safe, offline, forever** (a USB stick and a password manager). If the key is lost, no future version can install over the app — every student would have to uninstall and reinstall. Never put it in the repository.

Prefer to make your own key? Before the first release, run `tool/make_keystore.sh` on a computer with Java and use its output instead.

## Shipping a release

1. Make your changes and push them to `main`. The **Check build** workflow builds a test APK to make sure nothing is broken (test APKs are for you only — never send them to students).
2. Go to **Actions → Release → Run workflow** and fill in:
   - **version** — higher than the last one, following strict semantic versioning (see **Version numbers** below): bump the **patch** number (`1.14.0` → `1.14.1`) for bug fixes, polish, or light tweaks; bump the **minor** number (`1.14.x` → `1.15.0`) only for substantial new user-facing features.
   - **notes** — one or two lines students will see, e.g. "Fixes sign-in on some phones."
   - **required** — tick only if older apps must not keep running (for example after an API change they can't handle).
3. Wait about 10 minutes. The workflow checks the version, builds and signs the APK, checks the signature and publishes **PaperPilot 1.0.2** under Releases with the APK and `latest.json`.

Pushing a tag such as `v1.0.2` from a computer does the same.

## What students see
- Within a few hours (or when they reopen the app) an **Update available** card appears on Today, with your notes. **Update now** downloads the APK, checks its fingerprint and opens Android's installer.
- The first time, Android asks them to **allow installs from PaperPilot** — they switch it on once.
- With **required** ticked, older apps show a full-screen "Please update" instead of the app.
- Settings → App shows the version and a manual **Check for updates**.

## First install
Share the always-newest link: `https://github.com/FormulaSea/Papers-Pilot/releases/latest/download/PaperPilot.apk`. Students open it on their phone and it downloads the newest APK; they allow their browser to install it. Don't share links with a version in them, or test builds from the Actions page — those go out of date.

**Moving from the old test builds:** builds made before this setup used a throwaway key, so they can't update to signed releases. Students on them uninstall once and install from the Release page; after that, updates install over the top.

## Version numbers
`1.2.3` becomes build number `10203`. Android only installs a higher build number, so versions must always go up; the workflow refuses a version that isn't higher than the last release.

Follow strict semantic versioning (`MAJOR.MINOR.PATCH`) and keep the middle (`MINOR`) number meaningful:
- **Patch (`x.y.Z`, e.g. `1.14.0` → `1.14.1`):** bug fixes, layout/UI polish, copy or asset updates, test/sync hardening, and small incremental improvements. **Do not** bump the minor number for light changes or bug-fix batches.
- **Minor (`x.Y.0`, e.g. `1.14.x` → `1.15.0`):** reserved for substantial new user-facing features or major new screens/workflows.
- **Major (`X.0.0`):** reserved for breaking milestones or full generational releases.

Batch smaller fixes together before cutting a release so students are not prompted to update repeatedly for tiny changes.
