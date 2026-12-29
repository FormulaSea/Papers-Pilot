# Studylantern — Android app (Flutter)

The app was called PaperPilot until 1.9.0; the package id (`org.paperpilot.paperpilot`), the repository and the release file names keep that name so installed apps keep updating.

A native Flutter app with the Studylantern studio design: a left rail on tablets and a bottom bar on phones, one task per screen, one question at a time, 3 themes plus accent colours, profile icons, and ink annotation on notes and scratchpads.

It uses the same `/api` endpoints as the website and signs in with the same session cookie, so accounts, progress, packs and drawings are shared between the site and the app.

## 1. Server

The app talks to **https://ibpaperpilot.onrender.com** (set in `lib/config.dart` as `kDefaultServer`). Students don't see or change it on the sign-in screen.

The free Render server goes to sleep after a while, so the first request can take up to a minute. The app starts waking it as soon as it opens, waits longer before giving up, and shows "Waking up the server…" on sign-in while it waits.

## 2. Build and release

- **Releases for students:** Actions → **Release** → Run workflow. It builds a signed APK, publishes it on GitHub Releases, and students' apps offer the update. Bump only the **patch** number (`1.14.0` → `1.14.1`) for bug fixes or light tweaks — reserve **minor** bumps (`1.14.x` → `1.15.0`) for substantial new features. Full steps and version rules: **RELEASING.md**.
- **Test builds:** every push to `main` runs **Check build** and uploads a test APK (throwaway key — for testing only).
- **On a computer:** with the current stable Flutter, run `flutter create . --org org.paperpilot --project-name paperpilot --platforms android`, `flutter pub get`, then `flutter run`. `flutter create .` only adds the missing Android scaffolding and keeps `lib/`, `pubspec.yaml` and `AndroidManifest.xml`.

## What's in the app

Five tabs: **Today · Practice · Cards · Notes · You** (left rail on tablets).

- **Today:** greeting and streak, one announcement, today's plan, the next topic, quick starts (mistake drill, cards due, keep reading) and your subjects.
- **Practice:** the question bank. The **Pack** button in its toolbar opens the pack builder (with "← Questions" to come back).
  - **Questions:** search, a filter sheet, removable filter chips, question cards (or full questions with "Scroll"), the pack bar and "Start one at a time". Studylantern originals (questions written for the site) are drawn from their structured content: stem, figure, parts and markscheme.
  - **One question:** previous/next and progress at the top; Markscheme, Scratchpad and ⋯ (pack, save, note) at the bottom. Self-marking (Full marks / Partly / Missed it) appears once the markscheme is open, error tags after Partly or Missed it, then **Next question**.
  - **Packs:** pick → review (drag to reorder, remove) → make the PDF, plus your PDFs and saved packs.
- **Cards:** the website's exam cards in markscheme wording, by kind or topic, with Flip and Write it modes and Again / Hard / Good / Easy.
- **Notes:** opens on a library (one book per subject, Continue reading, Up next, More in the library); a book shows that subject's shelf of notebooks. The reader has annotation with the dark ink toolbar (palm rejection), page colour, text size, offline saving and margin notes, and reopens on the page you stopped at.
- **You:** profile and sync, streak week, mastery numbers, exam countdown, topics to work on, mistake drill, activity grid and topic breakdown. The gear opens **Settings** (profile icon, names, theme and accent, subjects, study plan and exam dates, password, log out).

The admin console and data export stay on the website.

### Subject drawings

Subject banners and note covers are the website's pictures made of small lights. `python3 tool/web_art/lights.py ../markyield` copies them to `assets/lights/` and `assets/note_lights/` and rewrites `lib/widgets/light_art_data.dart`.

The line drawings of topics are the website's own too, rendered to WebP files in `assets/art/` (light and dark) by `tool/web_art/render.py`, because flutter_svg can't draw their arrow markers, hatching, shadows and theme variables. After the website's drawings change, run it against a checkout of the web repo (needs node and Python Playwright with Chromium):

```
python3 tool/web_art/render.py ../markyield
```

It rewrites the topic drawings in `assets/art/` and `lib/widgets/subject_art_assets.dart`.

The tooth of the paper in the note reader (`assets/paper.webp`) is drawn by `python3 tool/web_art/paper.py`.

The language courses' facts and texts (`assets/languages.json`, `assets/lang_texts/`) come from the website with `node tool/web_art/languages.js ../markyield`.

The lanterns that replaced the paper plane (loading mark, tour route, sky lantern, profile pictures) are copied from the website as SVG strings by `node tool/web_art/lanterns.js ../markyield`, which rewrites `lib/widgets/lantern_art.dart`; the widgets that use them are in `lib/widgets/lanterns.dart`.

The iPhone app gets the same drawings from `python3 tool/web_art/ios_art.py ../markyield` (run it after the tools above; it still expects the website's older line banners and has to be changed before the next run): pictures in `PaperPilot-iOS/PaperPilot/Resources/Art`, line icons in `Assets.xcassets/Web`, and the tables in `UI/WebArtData.swift`.

## Backend notes
The app works with today's API. A few extras make some parts complete — see "Mobile app additions" in the backend change list doc:
- `avatar` on the profile (until then the icon is kept on the phone)
- `done` on each `today_schedule` block (marks stops on the flight path)
- `due_count` from `/api/concept-cards` and `next_intervals` per card ("next in 3 days")
