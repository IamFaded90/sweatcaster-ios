#!/bin/sh
# Linux Swift check, not an Apple SDK build. Run inside the existing Swift container.
set -eu
cd /src
zip=Dependencies/Delta/Cores/DeltaCore/External/ZIPFoundation
mkdir -p /tmp/arcade-check
# Reproduce the module-name collision: an older ZIPFoundation API is available
# on the same compiler search path. Production must import our isolated module.
cat > /tmp/arcade-check/ConflictingArchive.swift <<'SWIFT'
import Foundation
public final class Archive {
    public enum AccessMode { case read }
    public init?(url: URL, accessMode: AccessMode) {}
}
SWIFT
swiftc -module-cache-path /tmp/arcade-check/cache -emit-module -module-name ZIPFoundation \
  /tmp/arcade-check/ConflictingArchive.swift -emit-module-path /tmp/arcade-check/ZIPFoundation.swiftmodule
swiftc -Xcc -D_GNU_SOURCE -module-cache-path /tmp/arcade-check/cache -swift-version 5 -emit-library -emit-module -module-name ArcadeZIPFoundation \
  -I "$zip/Sources/CZLib" "$zip"/Sources/ZIPFoundation/*.swift \
  -emit-module-path /tmp/arcade-check/ArcadeZIPFoundation.swiftmodule -o /tmp/arcade-check/libArcadeZIPFoundation.so
swiftc -Xcc -D_GNU_SOURCE -module-cache-path /tmp/arcade-check/cache -swift-version 5 -parse-as-library -I /tmp/arcade-check -I "$zip/Sources/CZLib" -L /tmp/arcade-check -lArcadeZIPFoundation \
  App/ArcadeCatalog.swift App/LibraryItemDeletion.swift App/ArcadeLibrary.swift tools/arcade_storage_checks.swift -o /tmp/arcade-check/checks
LD_LIBRARY_PATH=/tmp/arcade-check /tmp/arcade-check/checks /src/.build/arcade-fixtures
