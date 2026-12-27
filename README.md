<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/readme/mend-modern-dark.png">
    <img src="docs/readme/mend-modern-light.png" alt="Mend — Less clutter. More Mac." width="100%">
  </picture>
</p>

<p align="center"><b>One Mac app. A more personal desktop.</b><br>Native window tools, launchers, desktop widgets and everyday controls. Enable only what you need.</p>
<p align="center"><a href="https://github.com/dariusrobu/Mend/releases"><b>Downloads</b></a> · <a href="#meet-mend">Features</a> · <a href="#build-from-source">Build from source</a> · <a href="https://github.com/dariusrobu/Mend/issues">Feedback</a></p>

> **Development preview — Build 42.** This branch contains the new feature set and performance work. The currently published beta is an earlier build; its download does not contain every feature below. Hardware and real-world interaction testing are ongoing.

## Meet Mend

Your Mac should work the way you do. Rather than running a separate utility for every small improvement, Mend brings them together in a native, modular app. Start with one tool and tailor the rest at your own pace.

| Feature | What it does |
| --- | --- |
| **Hairline** | A top-edge hub for your agenda, media, timer and file shelf, with configurable compact indicators. |
| **Radiaal** | Open apps, files, folders and actions with a directional gesture; an optional second layer keeps extra actions close. |
| **Dock** | Preview and switch windows, with media controls for supported players. Add a separate Extended Dock for your own shortcuts. |
| **BackForth** | Mouse-side-button actions, gestures and horizontal scrolling. |
| **Snap** | Arrange windows with visual snapping, shortcuts and saved workspaces, without automatic tiling. |
| **LaunchGrid** | A familiar searchable app grid, custom folders and multi-display layouts. |
| **Menuu** | Organize menu bar apps into visible and hidden groups on supported macOS versions. |
| **Widgets** | Place useful clocks, timers, calendars, reminders, quick launchers and other widgets on your desktop. |
| **Edge** | An optional screen-edge panel for quick access and system information. |
| **OneFocus** | Keep one priority in sight, in your own accent color. |
| **Awake** | Prevent idle sleep for a chosen duration or configured rule. |
| **Pulse** | View system CPU, memory, network and supported hardware metrics. |
| **Audio Mixer** | Adjust supported app audio sessions and output volume independently. |
| **Display Brightness** | Separate hardware brightness for compatible displays; optional software dimming for unsupported connections, including DisplayLink. |
| **Uninstaller** | Review related application files before moving selected items to the Trash. |

## Built to stay out of your way

- **Modular:** turn tools on or off individually.
- **Native:** Swift, AppKit and SwiftUI, without a browser-based desktop shell.
- **Performance-minded:** demand-driven data collection, shared providers, bounded caches, and released hidden panels. Build 42 includes targeted CPU and memory optimizations; comparable real-world benchmarks are still pending.
- **Visual configuration:** see what you are configuring rather than memorize a collection of shortcuts.

## Install

Mend targets macOS 14 (Sonoma) or later, on Apple silicon and Intel. Some features require a newer macOS version or compatible hardware.

1. Open [Releases](https://github.com/dariusrobu/Mend/releases), download the DMG for the desired published beta, and open it.
2. Drag **Mend.app** to **Applications**, then open it.
3. Click the **M** menu bar icon to open settings and enable the tools you want.

The development build is not notarized. If macOS blocks a trusted build, see [Apple's instructions](https://support.apple.com/en-us/102445). Quit older standalone BackForth, Menuu, Radiaal, Hairline and OneFocus apps before using their integrated counterparts.

## Permissions and compatibility

Grant permissions only for the tools you enable. Accessibility / Device Control and Data Access is needed for system-wide window and input actions. Optional Screen Recording enables window thumbnails. Calendar and Reminders access is needed for agenda features; optional Location enables local weather via Open-Meteo. Audio control may require macOS audio capture permission and compatible app sessions. Menuu requires supported macOS visibility APIs and Mend installed in Applications. DisplayLink software dimming changes the rendered image, not the physical backlight. Not all devices expose every system metric.

## Build from source

Install Xcode, CMake and Python 3 and clone with submodules:

```sh
git clone --recurse-submodules --branch develop/b42-performance https://github.com/dariusrobu/Mend.git
cd Mend/Maac
zsh test.sh
zsh build.sh
open build/Mend.app
```

Run `zsh create-dmg.sh` to package a locally signed development DMG. The pinned MediaRemote Adapter submodule must be present. The build targets both arm64 and x86_64. Optional benchmark script: `python3 measure-mend-comparison.py --help`.

## Feedback

Tell us what you were trying to do, what happened, your macOS version, Mac architecture and Mend build. Use [GitHub Issues](https://github.com/dariusrobu/Mend/issues). Review diagnostics for personal information before sharing. All features are under active development.

## Credits

Mend brings together BackForth, Menuu, Radiaal, Hairline and OneFocus. It uses [Open-Meteo](https://open-meteo.com/) for weather and bundles [MediaRemote Adapter](https://github.com/ungive/mediaremote-adapter), licensed under BSD 3-Clause.
