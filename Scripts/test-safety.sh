#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"
mkdir -p .build
swiftc Sources/SkydiveMac/Safety.swift Tests/SafetyChecks.swift -o .build/SafetyChecks
.build/SafetyChecks
