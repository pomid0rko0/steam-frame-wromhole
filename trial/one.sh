#!/usr/bin/env bash
# A trial of issue #77, not for main. one.sh <name>: pictures KS of BenchPixels' flight (way WAY, eyes HMD), every PARTS-th from PART, on lavapipe:
# every pixel next to a body's colour and one in 16 of the others judged by half a pixel. Into out/<name>.log
set -u
cd "$(dirname "$0")/.."; ROOT=$PWD
. tools/env.sh
test_session || exit 2
export XDG_DATA_HOME=$TEST_TMP/u.$1; mkdir -p "$XDG_DATA_HOME" out
cd godot; import_scripts || exit 2
shaders_in "$SHADERS" "$XDG_DATA_HOME"
godot_x "../out/$1.log" "${LIMIT:-18000}" --path . --resolution 160x90 -s res://tests/zz_dense.gd
grep -qa '^DENSE drawn' "../out/$1.log" || { tail -c 3000 "../out/$1.log"; exit 1; }
shaders_out "$SHADERS" "$XDG_DATA_HOME"
grep -a '^DENSE drawn\|^DENSE of' "../out/$1.log" | cut -c1-500
