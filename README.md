<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/readme/mend-modern-dark.png">
    <img src="docs/readme/mend-modern-light.png" alt="Mend — Less clutter. More Mac." width="100%">
  </picture>
</p>

<h1 align="center">Make your Mac yours.</h1>
<p align="center">A native, modular macOS toolkit for the little things you do hundreds of times a day.<br>One app. Your choice of tools. Less clutter.</p>

<p align="center">
  <a href="https://github.com/dariusrobu/Mend/releases"><b>Download Mend</b></a> ·
  <a href="#meet-mend">Explore features</a> ·
  <a href="#getting-started">Get started</a> ·
  <a href="https://github.com/dariusrobu/Mend/issues">Give feedback</a>
</p>

<p align="center">macOS 14+ · Apple silicon &amp; Intel · Native Swift · Beta</p>

<p align="center">
  <a href="docs/readme/demo/mend-demo.mp4"><img src="docs/readme/demo/preview.gif" alt="Mend in action — desktop widgets, Hairline, LaunchGrid and Radiaal" width="100%"></a>
  <br><a href="docs/readme/demo/mend-demo.mp4"><b>Watch the 14-second demo (MP4)</b></a>
</p>

> **Source snapshot: v0.3.2.1, Build 51.** Published installers may be older than this source snapshot. Build 51 improves edge snapping reliability by validating window identity during drag and again before placement. Repeated snapping tests passed on the development setup; please report any remaining multi-display regressions.

> **Beta development build.** Mend is under active development. Some tools depend on your macOS version, connected hardware, and granted permissions. Check the release notes before downloading.

## Meet Mend

A desktop that works the way you do. Start with one feature, add others as you need them, and configure each visually. No need to install or run a separate utility for every small improvement.

### Move faster

| Tool | What you can do |
| --- | --- |
| **Radiaal** | Open apps, files, folders and actions with a directional gesture. An optional outer layer adds more shortcuts. |
| **LaunchGrid** | Bring back a familiar, searchable full-screen app grid with folders and automatic display-aware layouts. |
| **Dock** | Preview and switch between windows, control supported media players, and optionally minimize windows from the Dock. |
| **Extended Dock** | Add your own dock-like shortcut bar alongside the native Dock, with configurable placement, magnification and overflow behavior. |
| **BackForth** | Customize side buttons and mouse gestures for navigation, desktop switching and scrolling. |
| **Snap** | Drag windows to screen edges, choose layouts, use shortcuts, and save window arrangements. No automatic tiling. |

### See what matters

| Tool | What you can do |
| --- | --- |
| **Hairline** | Keep your agenda, reminders, Now Playing, timer, file shelf and system glance close in a compact glass interface. Choose which modules appear. |
| **Widgets** | Build your desktop with clocks, calendars, reminders, timers, quick launchers, countdowns and other useful widgets. |
| **OneFocus** | Keep a single priority in sight, with your own accent color. |
| **Menuu** | Group, hide and reveal menu bar icons on supported macOS versions. |
| **Edge** | Open an optional screen-edge panel for quick tools and information. |

### Take control

| Tool | What you can do |
| --- | --- |
| **Awake** | Keep your Mac awake temporarily or using configured rules. |
| **Pulse** | See CPU, memory, network and supported hardware metrics. |
| **Audio Mixer** | Control supported application audio sessions independently and choose an output device. |
| **Display Brightness** | Adjust compatible physical displays or enable software dimming on unsupported connections. |
| **Uninstaller** | Review associated application files, including supported caches, before moving the selected files to the Trash. |

## See it in action

<p align="center"><img src="docs/readme/demo/desktop.jpg" width="100%" alt="Mend desktop with clock, weather and calendar widgets"></p>

| Hairline | Radiaal |
| --- | --- |
| <img src="docs/readme/demo/hairline.jpg" width="100%" alt="Compact Hairline glass panel"> | <img src="docs/readme/demo/radiaal.jpg" width="100%" alt="Four-direction Radiaal launcher"> |
| Agenda, media and system information at a glance. | Open your favorites with a directional gesture. |

<p align="center"><img src="docs/readme/demo/launchgrid.jpg" width="100%" alt="LaunchGrid full-screen application launcher"></p>

## Designed to get out of your way

- **Modular by design.** Enable only the tools you want. Change your mind any time.
- **Native macOS.** Built with Swift, AppKit and SwiftUI, rather than a browser-based desktop shell.
- **Visual setup.** An interactive onboarding guides you through your chosen tools; each feature has its own visual settings.
- **Performance matters.** Demand-driven sampling, shared providers, bounded caches and inactive panel cleanup reduce unnecessary work. In a short 40-second idle observation on an Apple silicon Mac, Build 49 recorded 0.0% CPU across eight samples and approximately 147 MiB memory. This is not a guaranteed result; workload, modules, displays and hardware affect usage. Longer controlled measurements are ongoing.

## Getting started

1. Download the appropriate beta from [GitHub Releases](https://github.com/dariusrobu/Mend/releases).
2. Open the DMG and drag **Mend.app** to **Applications**.
3. Launch Mend and select the tools you want during onboarding. You can reopen settings from the **M** menu bar icon.
4. Grant only the permissions needed by the features you enable.

**Updating:** quit Mend, replace Mend.app in Applications and reopen it. Updates retain the same preference domain. Do not remove your settings unless you explicitly want a clean start.

The development build is not notarized. If macOS blocks a build you trust, see [Apple's instructions](https://support.apple.com/en-us/102445). Quit older standalone BackForth, Menuu, Radiaal, Hairline and OneFocus apps before using their integrated counterparts.

## Compatibility and permissions

Mend targets macOS 14 Sonoma or later on Apple silicon and Intel. Specific tools may depend on newer APIs or available hardware.

| Permission / limitation | Why it matters |
| --- | --- |
| Accessibility / Device Control and Data Access | Global mouse actions, shortcuts, window management and Dock controls. |
| Screen Recording (optional) | Real window thumbnails in the Dock. |
| Calendar and Reminders (optional) | Agenda and reminder features. |
| Location (optional) | Local weather through Open-Meteo. |
| Audio capture (where needed) | Supported per-app audio sessions. |
| Menu bar visibility APIs | Menuu needs a compatible macOS version and installation in Applications. |
| Display hardware | Hardware brightness depends on the display connection. Software dimming changes the image rather than the physical backlight. |

## Build from source

Install Xcode, CMake and Python 3, then clone with the pinned submodule:

```sh
git clone --recurse-submodules https://github.com/dariusrobu/Mend.git
cd Mend/Maac
zsh test.sh
zsh build.sh
open build/Mend.app
```

Run `zsh create-dmg.sh` to package a locally signed development DMG. The build targets arm64 and x86_64. The pinned MediaRemote Adapter submodule must be present. Optional benchmark script: `python3 measure-mend-comparison.py --help`.

## Feedback

Have an idea or found a bug? [Open an issue](https://github.com/dariusrobu/Mend/issues). Include your macOS version, Mac architecture, Mend version and steps to reproduce. Review any diagnostics for personal information before sharing. Beta feedback is especially welcome for multi-display layouts, desktop gestures and window management.

## License

Mend’s original code is **source-available under the [MIT License with the Commons Clause v1.0 condition](LICENSE)**. Personal and internal professional use, modification, and free redistribution are permitted subject to the license terms. Selling Mend, or a product or service whose value derives entirely or substantially from Mend, requires separate permission from the licensor. This is not an OSI-approved open-source license. Separately licensed third-party components retain their own terms; MediaRemote Adapter remains BSD 3-Clause.

## Credits

Mend brings together BackForth, Menuu, Radiaal, Hairline and OneFocus. It uses [Open-Meteo](https://open-meteo.com/) for weather and bundles [MediaRemote Adapter](https://github.com/ungive/mediaremote-adapter), licensed under BSD 3-Clause.
