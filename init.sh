#!/usr/bin/env bash

DIR=$(realpath "$0") && DIR=${DIR%/*}
cd "$DIR"
set -ex

if [ -d "conf/.git" ]; then
  git -C conf pull --ff-only
elif [ ! -e "conf" ]; then
  origin_url=$(git remote get-url origin)
  conf_url="${MOONCF_CONF_URL:-${origin_url%.git}.conf.git}"
  git clone --depth=1 "$conf_url" conf
fi
