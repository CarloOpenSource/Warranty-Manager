# Warranty Manager

A modern, privacy-focused Flutter application designed to help you organize and track all your product warranties, purchase receipts, and expiration dates in one secure place.

[![License](https://img.shields.io/github/license/CarloOpenSource/Warranty-Manager)](https://github.com/CarloOpenSource/Warranty-Manager/blob/main/LICENSE) 
[![Latest Stable Release](https://img.shields.io/github/v/release/CarloOpenSource/Warranty-Manager?label=Stable)](https://github.com/CarloOpenSource/Warranty-Manager/releases/latest)

## Features
- **Offline-First:** All your data stays strictly on your local device. No account or cloud login required.
- **Privacy-Focused:** No tracking, no ads, no analytics. The app only goes online for the optional features listed under [Privacy](#privacy-policy).
- **Warranty Tracking:** Easily manage purchase dates, warranty expiration, and receipts.
- **Receipt & Image Storage:** Keep photos of receipts and products attached directly to each warranty item.
- **Optional Offline OCR:** Analyze photos of receipts and documents locally on your device, without sending anything to a server. The recognition models are not bundled with the app: you choose during first setup (or later in the settings) whether to download them, and which ones, so the app stays small.
- **Easy Editing:** Manage, update, or edit existing warranty entries seamlessly.
- **Multi-Language Support:** Fully localized interface (German, English, French, and Spanish).

## Download & Installation
You don't need to build the app from source! 
1. Head over to the **[Releases Page](https://github.com/CarloOpenSource/Warranty-Manager/releases)**.
2. Download the `.apk` file that matches your device (see the table below).
3. Install it on your Android device (you may need to allow installing apps from your browser or file manager).

### Which file do I need?

| File | For which devices | Offline OCR |
|---|---|---|
| `app-arm64-v8a-release.apk` | Almost all phones and tablets since about 2017 (**recommended**) | Yes |
| `app-armeabi-v7a-release.apk` | Old 32-bit ARM devices | No |
| `app-x86_64-release.apk` | Emulators and Chromebooks | No |

Not sure? Choose **arm64-v8a**. If the installation fails with "App not installed", the file does not match your device, and you can safely try another one.

> **Important:** Once installed, stay with the same file for updates. Android does not allow installing a lower version code over a higher one, so switching between the files can force you to uninstall the app (and lose your local data). The built-in updater automatically downloads the file that matches your device, so the safest way to update is to use it.

### Offline OCR models
The OCR models are published separately in the release tagged [`ocr-models-v1`](https://github.com/CarloOpenSource/Warranty-Manager/releases/tag/ocr-models-v1). You do not need to download them manually: the app offers the download on first start and in the OCR settings, shows the size of each package, and lets you update or delete them at any time.

## Screenshots
### Dark Mode
<p align="center">  
  <img src="https://github.com/user-attachments/assets/e29549eb-c5f5-44cb-a8c7-7fa9f1b28b0a" height="400" alt="Main Screen Dark">  
  &nbsp;&nbsp;  
  <img src="https://github.com/user-attachments/assets/3f0d36ad-83f6-4732-86f2-7e94bfac008a" height="400" alt="Expiry Screen Dark">  
  &nbsp;&nbsp;  
  <img src="https://github.com/user-attachments/assets/bcda510f-b000-483a-a5f0-b2695f3f32e0" height="400" alt="Detail Screen Dark">  
  &nbsp;&nbsp;  
  <img src="https://github.com/user-attachments/assets/2a77cfd0-9da1-42e9-8104-59969e862ba9" height="400" alt="Setting Screen Dark">  
</p>

### Light Mode
<p align="center">  
  <img src="https://github.com/user-attachments/assets/d6107094-2c93-46c2-b9a2-0e5ba4880ad4" height="400" alt="Main Screen Light">  
  &nbsp;&nbsp;  
  <img src="https://github.com/user-attachments/assets/1a384d3a-596a-4b75-bbed-0d75e725ecb7" height="400" alt="Expiry Screen Light">  
  &nbsp;&nbsp;  
  <img src="https://github.com/user-attachments/assets/6e4d0de8-c37d-4bf8-9d20-df5074a2e67d" height="400" alt="Detail Screen Light">  
  &nbsp;&nbsp;  
  <img src="https://github.com/user-attachments/assets/d21999c1-7a4d-4158-9a77-296ffd2c5e7d" height="400" alt="Setting Screen Light">  
</p>

## Build Instructions for PC Users
1. Clone the repository:
   ```bash
   git clone https://github.com/CarloOpenSource/Warranty-Manager.git
   ```
   
2. Navigate into the directory:
   ```bash
   cd Warranty-Manager
   ```

3. Get dependencies:
   ```bash
   flutter pub get
   ```

4. Run the app:
   ```bash
   flutter run
   ```

Debug builds (including on `x86_64` emulators) run without OCR, because the native OCR libraries are only available for `arm64-v8a`.
   
## Building a Release

Releases are built as one APK per CPU architecture:

```bash
flutter build apk --release --split-per-abi
```

This creates three files in `build/app/outputs/flutter-apk/`:

- `app-arm64-v8a-release.apk` (includes the native ONNX Runtime/OCR libraries)
- `app-armeabi-v7a-release.apk` (no OCR)
- `app-x86_64-release.apk` (no OCR)

The OCR models are **not** part of the APK. They are uploaded once as assets of a separate release (`ocr-models-v1`) together with the manifest `ocr_models.json`. See [`tool/ocr_models/README.md`](tool/ocr_models/README.md) for the exact steps. If you use a different tag, adjust the URLs in the manifest and `OcrModelManager.manifestUrl`.

Notes for maintainers:
- Always publish all three APKs with the same version. Their version codes contain an ABI offset (`+1000` for `armeabi-v7a`, `+2000` for `arm64-v8a`, `+4000` for `x86_64`), so users cannot switch between them without uninstalling.
- Keep the file names as generated by Flutter. The in-app updater selects the matching asset by name.
- Only the APK is built (no App Bundle/AAB).

**System Requirements:** Android 7.0+ (API 24). Offline OCR additionally requires a 64-bit ARM device (`arm64-v8a`, which covers practically all current phones and tablets). On 32-bit and `x86_64` devices the app works fully, just without OCR.

## Project Structure

| Path | What it contains |
|---|---|
| `lib/main.dart` | App entry point and the home screen |
| `lib/screens/` | All screens (add, detail, edit, expiry, settings, splash, …) |
| `lib/screens/settings/` | Settings sub-screens: colors, gestures, notifications, OCR, widgets, updates, … |
| `lib/screens/tutorial/` | Onboarding tutorial |
| `lib/services/` | App services: settings, notifications, calendar sync, startup checks, updates |
| `lib/services/ocr/` | Offline OCR pipeline: engine, spellchecker, entity extraction, model management |
| `lib/ui/` | Shared UI building blocks: design tokens, grouped cards, animations, snackbars |
| `lib/utils/` | Helpers without UI: ABI detection, version, connectivity, reminder widget, crop helper |
| `lib/translations/` | DE/EN/FR/ES string maps |
| `test/` | Unit tests plus receipt fixtures in `test/fixtures/receipts/` |
| `tool/` | Developer scripts: OCR model packaging (`tool/ocr_models/`), image optimization, 16KB page-size check |
| `packages/flutter_paddle_ocr_v5/` | Local fork of the Paddle OCR plugin (built with 16KB-page linking) |
| `android/` | Native Android side, including the home-screen reminder widget in Kotlin |
| `web/` | Web build target (GitHub Pages deployment) |
| `assets/` | Logo, fonts, license texts, OCR/spellcheck dictionaries |

The app currently targets **Android and web only** (see `.github/workflows/`). Other platform folders (`ios`, `macos`, `windows`, `linux`) are not part of the build and can be regenerated with `flutter create --platforms=<platform> .` if ever needed.

## Privacy Policy
Warranty Manager does not collect, store, or transmit any personal data. All information entered into the application, including photos and OCR results, remains stored and processed locally on your device.

The app only connects to the internet for two optional features, both of which download public files from GitHub and send no personal data:
- checking for and downloading app updates, and
- downloading the optional OCR models.

#### Full Privacy Policy:
[Read Privacy Policy on Google Sites](https://sites.google.com/view/privacy-policy-warrantymanager/home)

Developed with ❤️ by CarloOpenSource