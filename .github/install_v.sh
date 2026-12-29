#!/bin/sh
# Builds V_COMMIT of V into the folder given, with V in C at VC_COMMIT. The Makefile of V
# alone would take the newest V in C, which may not build an older V.
set -eu
dir="$1"
git clone -q --filter=blob:none https://github.com/vlang/v "$dir"
git -C "$dir" checkout -q "$V_COMMIT"
git clone -q --filter=blob:none https://github.com/vlang/vc "$dir/vc"
git -C "$dir/vc" checkout -q "$VC_COMMIT"
make -C "$dir" latest_tcc
make -C "$dir" local=1
"$dir/v" version
