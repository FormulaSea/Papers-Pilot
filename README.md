# PaperPilot — Android app (Flutter)

A native Flutter app with the PaperPilot studio design: a left rail on tablets and a bottom bar on phones, one task per screen, one question at a time, 3 themes plus accent colours, profile icons, and ink annotation on notes and scratchpads.

It uses the same `/api` endpoints as the website and signs in with the same session cookie, so accounts, progress, packs and drawings are shared between the site and the app.

## 1. Server

The app talks to **https://ibpaperspilot.onrender.com** (set in `lib/config.dart` as `kDefaultServer`). Students don't see or change it on the sign-in screen.

The free Render server goes to sleep after a while, so the first request can take up to a minute. The app starts waking it as soon as it opens, waits longer before giving up, and shows "Waking up the server…" on sign-in while it waits.

## 2. Build and release

- **Releases for students:** Actions → **Release** → Run workflow. It builds a signed APK, publishes it on GitHub Releases, and students' apps offer the update. One-time setup and the full steps: **RELEASING.md**.
- **Test builds:** every push to `main` runs **Check build** and uploads a test APK (throwaway key — for testing only).
- **On a computer:** with the current stable Flutter, run `flutter create . --org org.paperpilot --project-name paperpilot --platforms android`, `flutter pub get`, then `flutter run`. `flutter create .` only adds the missing Android scaffolding and keeps `lib/`, `pubspec.yaml` and `AndroidManifest.xml`.

## What's in the app

Four tabs: **Today · Practice · Notes · You** (left rail on tablets).

- **Today:** greeting and streak, one announcement, today's plan drawn as a flight path, the next topic as a boarding pass, quick starts (mistake drill, flashcards due, keep reading) and your subjects.
- **Practice:** Questions, Flashcards and Packs as tabs.
  - **Questions:** search, a filter sheet, removable filter chips, question cards (or full questions with "Scroll"), the pack bar and "Start one at a time".
  - **One question:** previous/next and progress at the top; Markscheme, Scratchpad and ⋯ (pack, save, note) at the bottom. Self-marking appears once the markscheme is open, error tags after Partly / Review again, then **Next question**.
  - **Flashcards:** Paper 1 MCQs or concept cards with flip and Again / Hard / Good / Easy.
  - **Packs:** pick → review (drag to reorder, remove) → make the PDF, plus your PDFs and saved packs.
- **Notes:** search, subject chips, Continue reading, folding units. The reader has annotation with the dark ink toolbar (palm rejection), page colour, text size, offline saving and margin notes, and reopens on the page you stopped at.
- **You:** profile and sync, streak week, mastery numbers, exam countdown, topics to work on, mistake drill, activity grid and topic breakdown. The gear opens **Settings** (profile icon, names, theme and accent, subjects, study plan and exam dates, password, log out).

The admin console and data export stay on the website.

## Backend notes
The app works with today's API. A few extras make some parts complete — see "Mobile app additions" in the backend change list doc:
- `avatar` on the profile (until then the icon is kept on the phone)
- `done` on each `today_schedule` block (marks stops on the flight path)
- `due_count` from `/api/concept-cards` and `next_intervals` per card ("next in 3 days")
