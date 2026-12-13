# Warranty Manager

A modern, privacy-focused Flutter application designed to help you organize and track all your product warranties, purchase receipts, and expiration dates in one secure place.

[![License](https://img.shields.io/badge/License-yellow.svg)](https://github.com/CarloOpenSource/Warranty-Manager/blob/main/LICENSE) 
[![Latest Stable Release](https://img.shields.io/github/v/release/CarloOpenSource/Warranty-Manager?label=Stable)](https://github.com/CarloOpenSource/Warranty-Manager/releases/latest)

## Features
- **Offline-First:** All your data stays strictly on your local device. No account or cloud login required.
- **Privacy-Focused:** No tracking, no ads, no external servers.
- **Warranty Tracking:** Easily manage purchase dates, warranty expiration, and receipts.
- **Receipt & Image Storage:** Keep photos of receipts and products attached directly to each warranty item.
- **Easy Editing:** Manage, update, or edit existing warranty entries seamlessly.
- **Multi-Language Support:** Fully localized interface (German, English, French, and Spanish).

## Download & Installation
You don't need to build the app from source! 
1. Head over to the **[Releases Page](https://github.com/CarloOpenSource/Warranty-Manager/releases)**.
2. Download the latest `.apk` file.
3. Install it on your Android device.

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
   
## Building a Release

Releases are built exclusively for 64-bit ARM (`arm64-v8a`), as the native PaddleOCR libraries on Android are only available for this ABI:

```bash
flutter build apk --release
```

The `arm64` restriction is applied automatically during release builds (via packaging excludes in `android/app/build.gradle.kts`). Alternatively, if packaging excludes do not take effect, append `--target-platform android-arm64`. Debug builds (`flutter run`, including on `x86_64` emulators) remain unaffected.

The build outputs are located in `build/app/outputs/flutter-apk/` (`app-release.apk`) and `build/app/outputs/bundle/release/` (`app-release.aab`).

**System Requirements:** Android 7.0+ (API 24) and a 64-bit ARM device. 32-bit devices (`armeabi-v7a`) and `x86_64` emulators are not supported for release builds.

## Roadmap
- [ ] **Offline AI OCR:** Automatically analyze photos locally to extract and fill in warranty details.
- [x] **Custom Notification:** Allow users to customize their Notifications.
- [x] **Calendar Export Integration:** Allow users export purchase and expiration dates.
- [x] **Custom Accent Color:** Allow users to customize and choose their preferred app theme accent color.

## Privacy Policy
Warranty Manager does not collect, store, or transmit any personal data. All information entered into the application remains stored locally on your device.

#### Full Privacy Policy:
[Read Privacy Policy on Google Sites](https://sites.google.com/view/privacy-policy-warrantymanager/home)

Developed with ❤️ by CarloOpenSource
