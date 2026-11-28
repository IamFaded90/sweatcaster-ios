#!/bin/sh
# Linux Swift check, not an Apple SDK build. Run inside the existing Swift container.
set -eu
cd /src
zip=Dependencies/Delta/Cores/DeltaCore/External/ZIPFoundation
mkdir -p /tmp/arcade-check
swiftc -Xcc -D_GNU_SOURCE -module-cache-path /tmp/arcade-check/cache -swift-version 5 -emit-library -emit-module -module-name ZIPFoundation \
  -I "$zip/Sources/CZLib" "$zip"/Sources/ZIPFoundation/*.swift \
  -emit-module-path /tmp/arcade-check/ZIPFoundation.swiftmodule -o /tmp/arcade-check/libZIPFoundation.so
swiftc -Xcc -D_GNU_SOURCE -module-cache-path /tmp/arcade-check/cache -swift-version 5 -parse-as-library -I /tmp/arcade-check -I "$zip/Sources/CZLib" -L /tmp/arcade-check -lZIPFoundation \
  App/ArcadeCatalog.swift App/ArcadeLibrary.swift tools/arcade_storage_checks.swift -o /tmp/arcade-check/checks
LD_LIBRARY_PATH=/tmp/arcade-check /tmp/arcade-check/checks /src/.build/arcade-fixtures
