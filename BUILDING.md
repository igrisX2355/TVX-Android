# Build

Install Flutter, Android SDK command line tools, Java, and the Android ARM64 NDK. From the project root, run flutter pub get, flutter analyze, flutter test, then flutter build apk --release --target-platform android-arm64.

The Android app bundles the runtime components and licenses under assets/. TVX history and live quotes require network access.

## Termux

Use Termux's native AAPT2 binary for ARM64 release builds. Run from the project root:

```sh
mkdir -p .dart_tool/build-tmp
env \
  "ORG_GRADLE_PROJECT_android.aapt2FromMavenOverride=$PREFIX/bin/aapt2" \
  "LD_LIBRARY_PATH=$PREFIX/lib" \
  "TMPDIR=$PWD/.dart_tool/build-tmp" \
  flutter build apk --release --no-pub --target-platform android-arm64
```
