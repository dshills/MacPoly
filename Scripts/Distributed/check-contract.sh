#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
out="$PWD/.build/distributed-rendering"
mkdir -p "$out"
swiftc -swift-version 6 -module-cache-path "$out/cache" Sources/PolyJobs/DistributedScene.swift \
    Scripts/Distributed/ContractTests.swift -o "$out/contract"
cmake -S Workers/Portable -B "$out/portable" -DCMAKE_BUILD_TYPE=Release
cmake --build "$out/portable"
ctest --test-dir "$out/portable" --output-on-failure
run=$(mktemp -d "$out"/contract.XXXXXXXX)
"$out/contract" "$run/first" --generate
"$out/contract" "$run/second" --generate
diff -r "$run/first" "$run/second"
diff -r Fixtures/Distributed/Chart "$run/first"
"$out/portable/macpoly-portable" "$run/first" "$run/chart.rgba"
"$out/contract" "$run/second" "$run/chart.rgba"
swift -module-cache-path "$out/cache" Scripts/Distributed/SamplerVectors.swift
