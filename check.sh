#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p build
check_swift() {
    local suite="$1"
    shift
    xcrun swiftc -swift-version 6 -warnings-as-errors -module-cache-path "${TMPDIR:-/tmp}/XiaoliSwiftModules" \
        "$suite.swift" "${suite}Tests.swift" "$@" -o "build/${suite}Tests"
    "./build/${suite}Tests"
}
check_swift Motion PuffMetal.swift
check_swift PhotoSnack
check_swift ChatAPI
check_swift ChatSettings ChatAPI.swift
check_swift ChatStore
check_swift ChatBrain ChatAPI.swift ChatStore.swift
