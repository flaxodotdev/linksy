#!/bin/sh
# Build linksy for all supported platforms.
# Produces binaries in dist/<target>/bin/linksy
set -e

cd "$(dirname "$0")"
rm -rf dist
mkdir -p dist

TARGETS="aarch64-macos x86_64-macos aarch64-linux x86_64-linux"

for target in $TARGETS; do
    echo "==> Building $target ..."
    zig build -Doptimize=ReleaseSafe -Dtarget="$target" --prefix "dist/$target"
    echo "    -> dist/$target/bin/linksy"
done

echo ""
echo "Done. Binaries:"
for target in $TARGETS; do
    if [ -f "dist/$target/bin/linksy" ]; then
        size=$(ls -l "dist/$target/bin/linksy" | awk '{print $5}')
        printf "  %-18s %s bytes\n" "$target" "$size"
    else
        printf "  %-18s FAILED\n" "$target"
    fi
done
