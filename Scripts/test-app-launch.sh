#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"
mkdir -p .build
swiftc Sources/SkydiveMac/Safety.swift \
    Sources/SkydiveMac/ApplicationLauncher.swift \
    Tests/ApplicationLaunchIntegration.swift \
    -o .build/ApplicationLaunchIntegration
.build/ApplicationLaunchIntegration
