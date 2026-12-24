# Face scan: Flutter app

Android and iOS version of the prototype in the parent folder. **Wellness prototype, not a medical device.**

```
flutter pub get
flutter test
flutter run --release        # on a connected phone; simulators have no usable camera
```

Android 9 or newer, iOS 15 or newer. iOS needs a Mac with Xcode and a signing team chosen in `ios/Runner.xcworkspace`.
Every push to `main` builds an Android APK under **Actions → App → facescan-android**.

## Structure

| Path | Role |
|---|---|
| `packages/face_camera` | Native camera and face tracking. Sends only average skin colours to Dart |
| `lib/vitals/scan_session.dart` | Coaching messages, exposure lock, when to record or restart |
| `lib/vitals/scan_controller.dart` | Runs a scan from camera start to result |
| `lib/vitals/engine.dart` | `VitalsEngine`: implement it to swap in a licensed SDK or AI model |
| `lib/vitals/dsp.dart` | Signal processing. Tests check it against `../js/dsp.js` |
| `lib/report.dart` | Result rows and PDF |

## Privacy

Nothing is stored or uploaded. Android release builds have no internet permission, which also blocks
MediaPipe's usage logging. iOS uses Apple's own face tracking.

## Before publishing

- Replace the debug signing key in `android/app/build.gradle.kts`.
- Confirm the app ID `com.researchverseai.facescan`; it cannot change after the first store release.
- Add an app icon, privacy policy and the stores' health declarations.
