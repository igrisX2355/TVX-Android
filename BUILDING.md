# Build

Install Flutter, Android SDK command line tools, Java, the Android ARM64 NDK, Python 3 and LLVM. Put `aapt2`, `llvm-readelf` and `llvm-nm` on PATH. Run `flutter pub get`, `flutter analyze` and `flutter test` before packaging.

## Protected ARM64 release

Set `TVX_API_ORIGIN` privately to your HTTPS origin without a path (the CI job uses the repository secret of that name). Never commit the deployment origin, credentials, signing material, logs or symbol files. The app connects directly, so obfuscation cannot hide the origin from someone inspecting the APK. Do not ship server secrets.

```sh
git fetch --no-tags --prune origin '+refs/heads/*:refs/tvx-audit/heads/*' '+refs/tags/*:refs/tvx-audit/tags/*'
python3 tool/check_public_history.py HEAD
sh tool/build_release.sh "$HOME/.tvx-private/$(git rev-parse HEAD)"
```

Scan the actual proposed public commit, not a private development branch. The scanner checks known host and credential patterns; also review the diff. Use a fresh private directory for every build. The script enables Dart obfuscation, saves separate debug symbols and the Dart and R8 maps, and checks the final native libraries. Keep this directory privately backed up for crash reports. CI discards it with the runner and uploads only the verified APK.

Before distributing `build/app/outputs/flutter-apk/app-release.apk`, verify the expected version and certificate with `aapt2 dump badging` and `apksigner verify --verbose --print-certs`. The current prerelease uses the existing local debug signing key for upgrade compatibility; a fresh CI key cannot update local builds. Also run `python3 tool/check_android_alignment.py` on the APK and smoke-test the embedded runtime on a device.

The Android app bundles the runtime components and licenses under assets/. TVX history and live quotes require network access.

## Termux

Use Termux's native AAPT2 binary for ARM64 release builds. Run from the project root:

```sh
mkdir -p .dart_tool/build-tmp
env \
  "ORG_GRADLE_PROJECT_android.aapt2FromMavenOverride=$PREFIX/bin/aapt2" \
  "LD_LIBRARY_PATH=$PREFIX/lib" \
  "TMPDIR=$PWD/.dart_tool/build-tmp" \
  sh tool/build_release.sh "$HOME/.tvx-private/$(git rev-parse HEAD)"
```
