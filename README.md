# NEXORA — Flutter Android project

## Implemented in this source build
- Android-first Flutter app, five-tab navigation, premium dark/light themes; no red accents or ads.
- SQLite persistence for tasks, classes, exams, subjects, chapters, reminders, assignments and notes.
- Add/edit/delete planner records, task completion and priorities.
- One-shot local reminder scheduling; class alert 10 minutes before and assignment alert 1 hour before.
- Focus timer with session history and study analytics.
- Offline assistant: pending tasks, study time, today/tomorrow timetable, simple task creation.
- JSON backup export/share and restore; clear-data confirmation.
- Optional FastAPI AI gateway scaffold with server-only API key.

## Important: incomplete production items
This is a broad functional development build, **not a fully completed production app**.
The following remain incomplete: recurring notification scheduling, robust reboot rescheduling verification,
automatic adaptive study plan generation, AI gateway integration into the Flutter chat UI, natural-language
date parsing, attachments, cloud sync/authentication, encrypted backup and end-to-end device testing.
No APK was built or tested here because Flutter/Android SDK are unavailable in this execution environment.

## Setup
Install Flutter stable and Android Studio. From the project root:
```bash
flutter doctor
flutter create --platforms=android .
```
Then replace `android/app/src/main/AndroidManifest.xml` with the contents of
`android_template/AndroidManifest.xml`, and run:
```bash
flutter pub get
flutter analyze
flutter test
flutter run
```
Build APK:
```bash
flutter build apk --release
```
Output: `build/app/outputs/flutter-apk/app-release.apk`

Optional backend instructions: see `backend/README.md`. Keep API keys on the server only.


## Low-data option: build APK in GitHub Actions
You do not need to download the 1.5 GB Flutter SDK or Android Studio on your PC.
1. Create a GitHub repository and upload this project source.
2. Open the repository's **Actions** tab.
3. Select **Build NEXORA Android APK** and choose **Run workflow** (or push to `main`).
4. Open the completed workflow run and download the `NEXORA-Android-APK` artifact.
The build runs on GitHub's hosted machine. Your data use is mainly the source upload
and the final APK download. This workflow still needs a successful build; inspect its
logs if compilation fails.
