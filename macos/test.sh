#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/public-ip-check-test.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -swift-version 6 -module-cache-path "$scratch/modules" \
  Sources/PublicIP/{Lookup,AddressMonitor}.swift tests/Verify.swift -o "$scratch/verify"
"$scratch/verify" ../tests/fixtures/lookup.json
