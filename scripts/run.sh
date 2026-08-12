#!/bin/zsh
set -euo pipefail

script_dir=${0:A:h}
app_bundle=$($script_dir/build-app.sh)
open -na "$app_bundle" --args "$@"
