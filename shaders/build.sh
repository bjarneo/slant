#!/bin/bash
# Compile the shaders. Run this after a change to a .frag file.
set -euo pipefail
cd "$(dirname "$0")"
for shader in *.frag; do
  /usr/lib/qt6/bin/qsb --glsl "100 es,120,150" --hlsl 50 --msl 12 -O -o "$shader.qsb" "$shader"
done
