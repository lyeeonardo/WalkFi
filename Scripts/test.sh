#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dir="$PWD/build/checks"
mkdir -p "$dir"
flags=(-swift-version 5 -target "$(uname -m)-apple-macosx13.0" -module-cache-path "$PWD/build/cache" -D TESTING)
core=(Sources/{Configuration,Radio,Probes,Session,Archive,SpeedResults,Diagnostics,SpeedEngine}.swift)
swiftc "${flags[@]}" "${core[@]}" Tests/Check.swift -o "$dir/check"
"$dir/check" "$dir"
swiftc "${flags[@]}" Sources/*.swift Tests/DiagnosticsCheck.swift -o "$dir/diagnostics"
for language in en zh; do
    WALKFI_TEST_LANG="$language" "$dir/diagnostics"
done
/usr/bin/python3 -I Tests/OfflineTransfer.py
swiftc "${flags[@]}" Sources/*.swift Tests/SpeedCheck.swift -o "$dir/session"
"$dir/session" "$dir"
if [[ "${1:-}" == "--loopback" ]]; then
    swiftc "${flags[@]}" "${core[@]}" Tests/IperfLoopback.swift -o "$dir/iperf"
    "$dir/iperf"
fi
