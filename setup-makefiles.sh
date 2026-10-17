#!/bin/bash
# Gera os makefiles de vendor/samsung/lt02wifi a partir do proprietary-files.txt.
set -e

DEVICE=lt02wifi
VENDOR=samsung
INITIAL_COPYRIGHT_YEAR=2026

MY_DIR="${BASH_SOURCE%/*}"
[[ -d "$MY_DIR" ]] || MY_DIR="$PWD"
LINEAGE_ROOT="$MY_DIR"/../../..

HELPER="$LINEAGE_ROOT"/vendor/lineage/build/tools/extract_utils.sh
[ -f "$HELPER" ] || { echo "extract_utils.sh não encontrado em $HELPER"; exit 1; }
. "$HELPER"

setup_vendor "$DEVICE" "$VENDOR" "$LINEAGE_ROOT"
write_headers
write_makefiles "$MY_DIR"/proprietary-files.txt
write_footers
