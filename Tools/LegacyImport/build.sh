#!/bin/sh
set -eu
umask 077
[ "$#" -eq 1 ] || { echo 'Usage: build.sh OUTPUT-DIRECTORY' >&2; exit 2; }
root=$(cd "$(dirname "$0")/../.." && pwd)
out=$1
mkdir -p "$out/generated" "$out/modules"
model="$root/Core/Persistence/SouvieShelfModel.xcdatamodeld"
xcrun momc --action generate --swift-version 5.0 "$model" "$out/generated"
xcrun momc "$model" "$out/SouvieShelfModel.momd"
xcrun swiftc -swift-version 5 -module-cache-path "$out/modules" "$out/generated/"*.swift \
    "$root/Shared/Models/CivilDay.swift" "$root/Core/Repositories/LegacyImportRepository.swift" \
    "$root/Tools/LegacyImport/main.swift" -o "$out/legacy-shelf"
