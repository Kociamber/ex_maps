#!/usr/bin/env bash
# Builds a minimal host release that depends on ex_maps by path, boots it as a daemon
# and asserts it starts ex_maps without pulling in wx.
# Usage: scripts/ci/host_release_smoke.sh  (WORK_DIR overrides the temporary directory)
set -euo pipefail

boot_timeout_seconds=15
repo_dir="$(cd "$(dirname "$0")/../.." && pwd)"
work_dir="${WORK_DIR:-$(mktemp -d)}"
host_dir="$work_dir/host"

export MIX_ENV=prod
export RELEASE_NODE="ex_maps_smoke_$$"
export EX_MAPS_PATH="$repo_dir"

rm -rf "$host_dir"
cd "$work_dir"
mix new host --sup
cd "$host_dir"

perl -0pi -e 's/defp deps do\n    \[\n/defp deps do\n    [\n      {:ex_maps, path: "$ENV{EX_MAPS_PATH}"},\n/' mix.exs
grep -q '{:ex_maps, path:' mix.exs || { echo "FAIL: could not add the ex_maps path dependency" >&2; exit 1; }

mix deps.get
mix release --overwrite

bin=_build/prod/rel/host/bin/host

stop_release() {
  "$bin" stop >/dev/null 2>&1 || true
}
trap stop_release EXIT

"$bin" daemon

booted=false
for _ in $(seq 1 "$boot_timeout_seconds"); do
  if "$bin" pid >/dev/null 2>&1; then
    booted=true
    break
  fi
  sleep 1
done

if [ "$booted" != true ]; then
  echo "FAIL: release did not answer 'pid' within ${boot_timeout_seconds}s" >&2
  cat _build/prod/rel/host/tmp/log/erlang.log.* >&2 2>/dev/null || true
  exit 1
fi

"$bin" rpc 'List.keymember?(Application.started_applications(), :ex_maps, 0) || raise "ex_maps is not started"'
echo "OK: release booted (pid $("$bin" pid)) and ex_maps is started"

"$bin" stop
trap - EXIT

wx_entries=$(grep -c '{wx,' _build/prod/rel/host/releases/*/host.rel || true)
if [ "$wx_entries" != "0" ]; then
  echo "FAIL: host.rel lists wx ($wx_entries entries)" >&2
  exit 1
fi

echo "OK: host.rel has no wx entry"
