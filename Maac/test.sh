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
  Sources/Hairline/Overlay/HairlineStyle.swift Sources/Hairline/Calendar/*.swift \
  Tests/CalendarGroupingTests.swift -o build/calendar-grouping-tests
build/calendar-grouping-tests

# Test the production agenda models using an entirely synthetic provider.
xcrun swiftc -swift-version 5 -parse-as-library -framework SwiftUI -framework EventKit \
  Sources/Diagnostics.swift Sources/Hairline/Diagnostics/HairlineLog.swift \
  Sources/Hairline/Overlay/HairlineStyle.swift Sources/Hairline/Calendar/*.swift \
  Tests/AgendaRefreshTests.swift -o build/agenda-refresh-tests
build/agenda-refresh-tests

xcrun swiftc -swift-version 5 Sources/Hairline/Media/MediaCommands.swift \
  Tests/MediaCommandsTests.swift -o build/media-command-tests
build/media-command-tests

xcrun swiftc -swift-version 5 -parse-as-library -framework AppKit -framework ApplicationServices -framework Carbon \
  Sources/MendShortcutRegistry.swift Sources/Diagnostics.swift Sources/WindowSnapConfiguration.swift Sources/WindowSnap.swift Tests/WindowSnapGeometryTests.swift \
  -o build/window-snap-geometry-tests
build/window-snap-geometry-tests

# Visual layouts and workspace persistence, no real user window operations.
xcrun swiftc -swift-version 5 -parse-as-library -framework AppKit Sources/WindowSnapConfiguration.swift Tests/WindowSnapConfigurationTests.swift -o build/window-snap-configuration-tests
build/window-snap-configuration-tests
xcrun swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0" -sdk "$(xcrun --show-sdk-path)" -framework AppKit -framework SwiftUI -framework ApplicationServices Sources/WindowSnapWorkspaces.swift Tests/WindowSnapWorkspacesTests.swift -o build/window-snap-workspaces-tests
build/window-snap-workspaces-tests

# Responsive classic Launchpad geometry (logical display points).
xcrun swiftc -swift-version 5 -parse-as-library \
  Sources/ClassicLaunchpadState.swift Sources/ClassicLaunchpadLayout.swift Tests/ClassicLaunchpadLayoutTests.swift \
  -o build/classic-launchpad-layout-tests
build/classic-launchpad-layout-tests

# Pure modular layout, visibility and deadline timer policies.
xcrun swiftc -swift-version 5 -parse-as-library Sources/Hairline/Settings/HairlineModules.swift Sources/Hairline/Overlay/PanelState.swift Tests/HairlineModulesTests.swift -o build/hairline-modules-tests
build/hairline-modules-tests

# Retracted Hairline HUD and timer priority policy.
xcrun swiftc -swift-version 5 -parse-as-library Sources/Hairline/Settings/HairlineModules.swift Sources/Hairline/Overlay/PanelState.swift Sources/Hairline/Overlay/HairlineHUD.swift Tests/HairlineHUDBridgeTests.swift -o build/hairline-hud-tests
build/hairline-hud-tests

# Shelf persistence only accesses isolated synthetic temporary files.
xcrun swiftc -swift-version 5 -parse-as-library Sources/Hairline/Shelf/ShelfPersistence.swift Tests/ShelfPersistenceTests.swift -o build/shelf-persistence-tests
build/shelf-persistence-tests

# Panel interaction and logical screen geometry policies.
xcrun swiftc -swift-version 5 -parse-as-library Sources/Hairline/Settings/HairlineInteraction.swift Sources/Hairline/Overlay/PanelState.swift Tests/HairlineInteractionTests.swift -o build/hairline-interaction-tests
build/hairline-interaction-tests

# Radiaal's model, action validation and visual geometry; no real actions executed.
xcrun swiftc -swift-version 5 -parse-as-library -framework SwiftUI -framework AppKit -framework ApplicationServices -framework Carbon \
  Sources/MendShortcutRegistry.swift Sources/MendNativePicker.swift Sources/RadialConfiguration.swift Sources/RadialSettings.swift Sources/Launcher.swift Tests/RadialConfigurationTests.swift \
  -target "$(uname -m)-apple-macosx14.0" -sdk "$(xcrun --show-sdk-path)" -o build/radial-configuration-tests
build/radial-configuration-tests

# Dock preview layout and configuration (no actual window actions).
xcrun swiftc -swift-version 5 -parse-as-library Sources/DockPreviewOptions.swift Tests/DockPreviewTests.swift -o build/dock-preview-tests
build/dock-preview-tests

# Extended Dock geometry and settings, isolated from the real Dock.
xcrun swiftc -swift-version 5 -parse-as-library Sources/ExtendedDockOptions.swift Tests/ExtendedDockTests.swift -o build/extended-dock-tests
build/extended-dock-tests

# Native picker scope and visual menu-bar settings model, no real UI actions.
xcrun swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0" -framework AppKit Sources/MendNativePicker.swift Tests/MendPickerScopesTests.swift -o build/native-picker-scopes-tests
build/native-picker-scopes-tests
xcrun swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0" -framework AppKit -framework SwiftUI -framework UniformTypeIdentifiers -framework Carbon Sources/MendShortcutRegistry.swift Sources/MenuBarConfiguration.swift Sources/Diagnostics.swift Sources/VisibilityRestriction.swift Sources/MenuBar.swift Tests/MenuBarSettingsTests.swift -o build/menu-bar-settings-tests
build/menu-bar-settings-tests

# BackForth settings persistence and gesture threshold.
xcrun swiftc -swift-version 5 -parse-as-library Sources/BackForthPreferences.swift Tests/BackForthPreferencesTests.swift -o build/backforth-preferences-tests
build/backforth-preferences-tests

# BackForth wheel preferences, discrete/continuous routing and bounded smoothing.
xcrun swiftc -swift-version 5 -parse-as-library -framework AppKit -framework ApplicationServices Sources/BackForthScroll.swift Tests/BackForthScrollTests.swift -o build/backforth-scroll-tests
build/backforth-scroll-tests

# Global shortcut conflict policy. No actual hotkeys or windows.
xcrun swiftc -swift-version 5 -parse-as-library -framework AppKit -framework Carbon Sources/MendShortcutRegistry.swift Tests/MendShortcutRegistryTests.swift -o build/mend-shortcut-registry-tests
build/mend-shortcut-registry-tests

# Desktop widget scenes, persistence and multi-monitor geometry.
xcrun swiftc -swift-version 5 -parse-as-library -framework AppKit Sources/MendDesktopSceneModel.swift Sources/MendDesktopSceneStore.swift Tests/DesktopSceneTests.swift -o build/desktop-scene-tests
build/desktop-scene-tests

# Desktop and Hairline share one deadline timer; tests use isolated defaults.
xcrun swiftc -swift-version 5 -parse-as-library -framework AppKit -framework SwiftUI Sources/Hairline/Settings/HairlineModules.swift Sources/Hairline/Overlay/PanelState.swift Sources/Hairline/Overlay/HairlineRuntime.swift Sources/MendDesktopSceneModel.swift Tests/SharedDesktopTimerTests.swift -o build/shared-desktop-timer-tests
build/shared-desktop-timer-tests

print "Testing Keep Awake policy"
xcrun swiftc -swift-version 5 -parse-as-library Sources/KeepAwakePolicy.swift Tests/KeepAwakePolicyTests.swift -o build/keep-awake-policy-tests
build/keep-awake-policy-tests

# OneFocus preferences, display formatting and user-initiated clearing; isolated defaults.
xcrun swiftc -swift-version 5 -parse-as-library Sources/OneFocus.swift Tests/OneFocusTests.swift -o build/one-focus-tests
build/one-focus-tests

# Global Dock visibility preference, no changes to the running app or Dock.
xcrun swiftc -swift-version 5 -parse-as-library Sources/MendDockVisibility.swift Tests/MendDockVisibilityTests.swift -o build/mend-dock-visibility-tests
build/mend-dock-visibility-tests

# 64-bit network rates, units, preference encoding and alert debounce.
xcrun swiftc -swift-version 5 -parse-as-library Sources/SystemMonitorPolicy.swift Sources/SystemMonitorNetwork.swift Tests/SystemMonitorPolicyTests.swift -o build/system-monitor-policy-tests
build/system-monitor-policy-tests

# Live smoke test: no settings changes or system actions; sample native read-only collectors.
xcrun swiftc -swift-version 5 -parse-as-library Sources/SystemMonitorPolicy.swift Sources/SystemMonitorNetwork.swift Sources/SystemMonitor.swift Tests/SystemSamplerSmokeTests.swift -o build/system-sampler-smoke-tests
build/system-sampler-smoke-tests

# Lateral Panel migration, stable screen targeting, geometry, visibility and safe references.
xcrun swiftc -swift-version 5 -parse-as-library Sources/MendLateralPanelModel.swift Sources/MendLateralPanelStore.swift Tests/MendLateralPanelTests.swift -o build/lateral-panel-tests
build/lateral-panel-tests

# Uninstaller candidate safety (synthetic files only).
xcrun swiftc -swift-version 5 -parse-as-library Sources/MendUninstallerScanner.swift Tests/MendUninstallerTests.swift -o build/mend-uninstaller-tests
build/mend-uninstaller-tests

# Hardware-independent audio and brightness policy.
xcrun swiftc -swift-version 5 -parse-as-library Sources/MendAudioDisplayPolicy.swift Tests/MendAudioDisplayPolicyTests.swift -o build/audio-display-policy-tests
build/audio-display-policy-tests

# Bounded real PCM gain ring, synthetic buffers only.
xcrun swiftc -swift-version 5 -parse-as-library Sources/MendAudioRenderRing.swift Tests/MendAudioRenderRingTests.swift -o build/audio-render-ring-tests
build/audio-render-ring-tests

# Refresh demand and display probe gating.
xcrun swiftc -swift-version 5 -parse-as-library Sources/MendAudioDisplayPolicy.swift Tests/MendAudioDisplayRefreshPolicyTests.swift -o build/audio-display-refresh-tests
build/audio-display-refresh-tests
python3 measure-mend-comparison.py --self-test

# Local-only tutorial navigation and version gate
xcrun swiftc -swift-version 5 -parse-as-library Sources/MendOnboardingState.swift Tests/MendOnboardingTests.swift -o build/onboarding-tests
build/onboarding-tests
