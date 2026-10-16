#!/bin/bash
# Gera os makefiles de vendor/samsung/lt02wifi a partir do proprietary-files.txt.
set -e

DEVICE=lt02wifi
VENDOR=samsung
INITIAL_COPYRIGHT_YEAR=2026

MY_DIR="${BASH_SOURCE%/*}"
[[ -d "$MY_DIR" ]] || MY_DIR="$PWD"
CM_ROOT="$MY_DIR"/../../..

HELPER="$CM_ROOT"/vendor/cm/build/tools/extract_utils.sh
[ -f "$HELPER" ] || { echo "extract_utils.sh não encontrado em $HELPER"; exit 1; }
. "$HELPER"

setup_vendor "$DEVICE" "$VENDOR" "$CM_ROOT"
write_headers
write_makefiles "$MY_DIR"/proprietary-files.txt
write_footers
