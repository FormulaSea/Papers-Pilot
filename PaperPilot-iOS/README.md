# PaperPilot for iPhone

A native SwiftUI app that talks to the same server as the website and the Android app.
No third-party packages. iOS 16 or later, iPhone and iPad.

## Open it on a Mac

1. Install Xcode 16 or later.
2. Open `PaperPilot-iOS/PaperPilot.xcodeproj`.
3. Pick an iPhone simulator and press Run.

To run on a real iPhone, select the PaperPilot target, open Signing & Capabilities and
choose your team. A free Apple ID works for your own phone for 7 days at a time. Sending
it to students (TestFlight or the App Store) needs a paid Apple Developer account.

The bundle id is `org.paperpilot.paperpilot`. Don't change it once the app is in students' hands.

## Try it without an account

Add launch arguments in the scheme (Product > Scheme > Edit Scheme > Run > Arguments):

```
-PPDemo YES
```

This fills the app with sample data and never contacts the server. Optional extras:
`-PPScreen today|questions|question|timed|flashcards|packs|notes|reader|you|topic|settings|login`
and `-PPTheme light|ivory|midnight|plum`.

## What the build check does

`.github/workflows/ios.yml` builds the app for the simulator on a Mac runner, opens every
screen with sample data in light, dark and large-text settings, and pushes the screenshots
to the `ios-shots` branch. Nothing is signed.

## Where things are

- `App/` entry point and the tab bar
- `Core/` server calls, session, models, shared state, sample data
- `Theme/` the four themes, accents and fonts
- `UI/` shared components and the brand drawings
- `Screens/` Sign in, Today, Practice (Questions, Flashcards, Packs), Notes, You, Settings

Files added under `PaperPilot/` are picked up by Xcode automatically.

## Also in the app

- Maths is typeset with KaTeX, bundled in `Resources/KaTeX` (MIT licence), so it works offline.
- Handwriting on notes and the question scratchpad use the website's own stroke format and sync with it.
- Offline: the last answer to every read is kept per account, note PDFs can be saved, and
  marking done without a connection is queued and sent later. Signing out deletes all of it.
- The recovery key and password change use the same key scheme as the website (`Core/ZKVault.swift`).
  `-PPCryptoTest YES` prints the results for fixed inputs; the build check compares them with known answers.

## Different from Android

- Offline keeps what you have opened plus the notes you save; it does not download the whole question bank.
- Reminders are one daily notification scheduled on the phone, not the server-written coach messages.
- The Android in-app updater has no iPhone equivalent; updates come through TestFlight or the App Store.
