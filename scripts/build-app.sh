#!/bin/zsh
set -euo pipefail

script_dir=${0:A:h}
project_dir=${script_dir:h}
configuration=${CONFIGURATION:-release}
bundle_dir="$project_dir/.build/app/Ultra Live Transcribe.app"
info_plist="$project_dir/Resources/UltraLiveTranscribe-Info.plist"
entitlements="$project_dir/Resources/UltraLiveTranscribe.entitlements"

plutil -lint "$info_plist" >/dev/null
plutil -lint "$entitlements" >/dev/null

cd "$project_dir"
swift build -c "$configuration" --product UltraLiveTranscribe >&2
binary_dir=$(swift build -c "$configuration" --show-bin-path)

expected_bundle="$project_dir/.build/app/Ultra Live Transcribe.app"
if [[ "$bundle_dir" != "$expected_bundle" ]]; then
    print -u2 "Refusing to replace unexpected bundle path: $bundle_dir"
    exit 1
fi

rm -rf "$bundle_dir"
mkdir -p "$bundle_dir/Contents/MacOS" "$bundle_dir/Contents/Resources"
ditto "$binary_dir/UltraLiveTranscribe" "$bundle_dir/Contents/MacOS/UltraLiveTranscribe"
ditto "$info_plist" "$bundle_dir/Contents/Info.plist"
ditto "$project_dir/Resources/Avatar" "$bundle_dir/Contents/Resources/Avatar"
ditto "$project_dir/LICENSE" "$bundle_dir/Contents/Resources/LICENSE.txt"
ditto "$project_dir/THIRD_PARTY_NOTICES.md" "$bundle_dir/Contents/Resources/THIRD_PARTY_NOTICES.md"
ditto "$project_dir/Resources/UltraLiveTranscribeExaSearchExtension.ts" \
    "$bundle_dir/Contents/Resources/UltraLiveTranscribeExaSearchExtension.ts"
chmod 0755 "$bundle_dir/Contents/MacOS/UltraLiveTranscribe"

codesign \
    --force \
    --deep \
    --sign - \
    --timestamp=none \
    --options runtime \
    --entitlements "$entitlements" \
    "$bundle_dir" >/dev/null
codesign --verify --deep --strict "$bundle_dir"
print "$bundle_dir"
