#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
clang $(gnustep-config --objc-flags) -fobjc-arc -fobjc-arc-exceptions \
  -I. -IGSPS Tests/Rendering.m \
  GSPS/PSInterpreter.m GSPS/PSGraphicsState.m GSPS/PSRenderView.m \
  -o "$build/check" $(gnustep-config --gui-libs) -lz
if [ -z "${DISPLAY:-}" ] && command -v xvfb-run >/dev/null; then
  xvfb-run -a "$build/check"
else
  "$build/check"
fi
