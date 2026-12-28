set -eu
umask 077
symbols=${1:?Specify a new private symbols directory outside the checkout}
: "${TVX_API_ORIGIN:?Set the private HTTPS origin}"
symbols=$(realpath -m "$symbols")
case "$symbols/" in
  "$PWD/"*) echo 'Symbols must be outside the checkout' >&2; exit 1 ;;
esac
mkdir -p "$(dirname "$symbols")"
mkdir "$symbols"
flutter build apk --release --no-pub --target-platform android-arm64 \
  --obfuscate --split-debug-info="$symbols" \
  --extra-gen-snapshot-options="--save-obfuscation-map=$symbols/app.arm64.map.json" \
  --dart-define="TVX_API_ORIGIN=$TVX_API_ORIGIN"
cp build/app/outputs/mapping/release/mapping.txt "$symbols/"
python3 tool/check_release.py build/app/outputs/flutter-apk/app-release.apk "$symbols"
