#!/bin/zsh
set -euo pipefail

script_dir=${0:A:h}
app_bundle=$($script_dir/build-app.sh)
destination="/Applications/Ultra Live Transcribe.app"

if [[ -w /Applications ]]; then
    if [[ -e "$destination" ]]; then
        rm -rf "$destination"
    fi
    ditto "$app_bundle" "$destination"
    codesign --verify --deep --strict "$destination"
else
    if [[ -e "$destination" ]]; then
        sudo rm -rf "$destination"
    fi
    sudo ditto "$app_bundle" "$destination"
    codesign --verify --deep --strict "$destination"
fi

print "Installed: $destination"
print "Run it from Applications or with: open '$destination'"
