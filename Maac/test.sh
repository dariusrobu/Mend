#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p build/ModuleCache
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"

xcrun swiftc -swift-version 5 Sources/Hairline/Overlay/PanelState.swift Tests/PanelStateTests.swift \
  -o build/panel-state-tests
build/panel-state-tests

xcrun swiftc -swift-version 5 -parse-as-library -framework SwiftUI -framework EventKit \
  Sources/Diagnostics.swift Sources/Hairline/Diagnostics/HairlineLog.swift \
  Sources/Hairline/Overlay/HairlineStyle.swift Sources/Hairline/Calendar/Calendar.swift \
  Tests/CalendarGroupingTests.swift -o build/calendar-grouping-tests
build/calendar-grouping-tests

xcrun swiftc -swift-version 5 Sources/Hairline/Media/MediaCommands.swift \
  Tests/MediaCommandsTests.swift -o build/media-command-tests
build/media-command-tests

xcrun swiftc -swift-version 5 -parse-as-library -framework AppKit -framework ApplicationServices \
  Sources/Diagnostics.swift Sources/WindowSnap.swift Tests/WindowSnapGeometryTests.swift \
  -o build/window-snap-geometry-tests
build/window-snap-geometry-tests
