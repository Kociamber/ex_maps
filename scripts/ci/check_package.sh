#!/usr/bin/env bash
# Builds the Hex package and asserts it ships only code: no priv/ and under 200,000 bytes.
# Usage: scripts/ci/check_package.sh  (WORK_DIR overrides the temporary directory)
set -euo pipefail

max_bytes=200000
repo_dir="$(cd "$(dirname "$0")/../.." && pwd)"
work_dir="${WORK_DIR:-$(mktemp -d)}"
tarball="$work_dir/ex_maps.tar"
unpacked="$work_dir/unpacked"

cd "$repo_dir"
mix hex.build -o "$tarball"

size=$(wc -c < "$tarball" | tr -d ' ')
echo "Package size: $size bytes (limit $max_bytes)"

rm -rf "$unpacked"
mkdir -p "$unpacked/contents"
tar -xf "$tarball" -C "$unpacked"
tar -xzf "$unpacked/contents.tar.gz" -C "$unpacked/contents"

echo "Package files:"
(cd "$unpacked/contents" && find . -type f | sort)

status=0

if [ "$size" -ge "$max_bytes" ]; then
  echo "FAIL: package is $size bytes, limit is $max_bytes" >&2
  status=1
fi

if [ -e "$unpacked/contents/priv" ]; then
  echo "FAIL: package contains priv/" >&2
  status=1
fi

[ "$status" -eq 0 ] && echo "OK: package check passed"
exit "$status"
