#!/bin/bash
# Extrai os blobs do proprietary-files.txt para vendor/samsung/lt02wifi.
# uso: ./extract-files.sh [adb | <dump com system/>]
#   ex.: ./extract-files.sh ~/Arquivo/Android/lt02wifi/stock/T210XXBNI1
set -e

DEVICE=lt02wifi
VENDOR=samsung

MY_DIR="${BASH_SOURCE%/*}"
[[ -d "$MY_DIR" ]] || MY_DIR="$PWD"
LINEAGE_ROOT="$MY_DIR"/../../..

HELPER="$LINEAGE_ROOT"/vendor/lineage/build/tools/extract_utils.sh
[ -f "$HELPER" ] || { echo "extract_utils.sh não encontrado em $HELPER"; exit 1; }
. "$HELPER"

if [ $# -eq 0 ]; then
    SRC=adb
elif [ $# -eq 1 ]; then
    SRC=$1
else
    echo "uso: $0 [adb | <dump com system/>]"
    exit 1
fi

setup_vendor "$DEVICE" "$VENDOR" "$LINEAGE_ROOT"
extract "$MY_DIR"/proprietary-files.txt "$SRC"

"$MY_DIR"/setup-makefiles.sh
