<p align="center">
  <img src="./Maac/Assets/MendMonogramIcon.png" alt="Mend app icon" width="160" />
</p>

# Mend

Mend puts window tools, app launchers, and desktop widgets in one Mac app. Start with one feature and turn on the others when you need them.

## Why Mend?

I built Mend because I was running a separate Mac utility for every little thing. Mend brings five of mine together: BackForth for mouse shortcuts, Menuu for menu bar cleanup, Radiaal for app launching, Hairline for media, your agenda and a file shelf, and OneFocus for keeping one priority in sight. It also adds window snapping and desktop widgets, so you can set up more of your Mac from one place.

## Download and install

**[Download Mend for macOS](https://github.com/dariusrobu/Mend/releases/download/v0.3.2.1/Mend-0.3.2.1.dmg)**

This is a beta for **macOS 14 (Sonoma) or later**. The download contains one app for both Apple silicon and Intel Macs. Some features have additional requirements listed below.

1. Download **Mend-0.3.2.1.dmg**. If you're on the GitHub release page, look under **Assets**. You don't need the source ZIP or Xcode.
2. Open the DMG and drag **Mend.app** onto the **Applications** shortcut inside it. Don't drag the DMG itself.
3. Open **Applications → Mend**. Look for the **M** icon in the menu bar. You can eject the disk image after installing.

### First launch

This build is locally signed, not signed with an Apple Developer ID or notarized. macOS may stop it from opening on the first attempt. Only if you downloaded it from this repository and trust the download, follow [Apple's instructions](https://support.apple.com/en-us/102445): try opening the app, then check **System Settings → Privacy & Security → Open Anyway**.

## Get started

Click **M** at the top of the screen. Choose **Desktop** for widgets and wallpapers, **Hairline** for the top-edge panel, or **Permissions & Privacy** if a shortcut or window control doesn't respond.

| Feature | How to use it |
| --- | --- |
| Window snapping | Drag a window to the left or right edge. Move onto a tile in the selector to preview a size, then release to place it. Drag into a corner for a quarter-screen layout. Move away from the edge to cancel. |
| Radiaal launcher | Hold **⌘ Command + ⇧ Shift** briefly, move toward one of the six apps, then release to open it. Pick those apps under **M → Launcher → Customize launcher…** |
| Classic Launchpad | Click Mend in the Dock or press **⌘⇧L**. Type an app name to search, click an app to open it, use the arrows to change pages, or press **Esc** to close. |
| Dock window previews | Under **M → Mouse & Windows**, enable Dock window previews. Hover over a running app's Dock icon, then click a window to bring it forward. Screen Recording is optional and adds thumbnails. |
| Mouse shortcuts | With a mouse that has side buttons, **M4** goes back; hold it while scrolling for horizontal scroll. **M5** goes forward; hold it and move sideways to switch desktops or up for Mission Control. Use **M → Mouse & Windows → Reverse mouse buttons** if the buttons are swapped. |
| Menu bar cleanup | Under **M → Menu Bar → Choose menu bar apps…**, select the items you want to hide. Toggle them from the menu or the eye button when it appears. Hiding requires a supported macOS 27 configuration and a copy of Mend running from **Applications**. |
| Hairline | Hover over the thin indicator at the top center of the chosen display, or use **M → Hairline → Open Hairline**. View Now Playing, weather, and a seven-day agenda. Pick a day, then scroll through its events and due reminders. Drop files onto the Shelf and drag them out when you need them; the Shelf is hidden when empty. Use **Hairline Settings…** to adjust the panel. |
| Desktop widgets | Open **M → Desktop → Desktop Settings…**. Enable Clock, Calendar, Now Playing, Batteries, or Weather, then choose a size and screen position. **Next Event** is an option under Calendar and uses your system calendars. |
| Lateral Panel | Under **Desktop Settings… → Lateral Panel**, enable the panel and choose the screen edge, vertical position, and size. **Quick Launch** displays the apps you add. **System Glance** displays the metrics you choose, including storage. Enable either section or both. |
| Light and dark wallpapers | In **Desktop Settings… → Wallpapers**, choose a local image for Light and Dark. Turn on **Follow System** to switch wallpapers with the Mac's appearance. Mend does not need an Unsplash account. |
| One Thing | Use **M → OneFocus → Edit One Thing…** to keep one priority next to Mend in the menu bar. Use **Clear One Thing** to remove it. |
| System Monitor | Open **M** for CPU, RAM, and GPU readings. Open the monitor submenu for busy processes, network traffic, and estimated power when available. Network readings show recent traffic, not the maximum speed of your internet connection. |
| Keep Mac Awake | Choose a duration in **M → Keep Mac Awake**: 30 minutes, one hour, two hours, or until stopped. This prevents idle system sleep while Mend is running; it doesn't override lid-close sleep. |

## Permissions

Grant access only for features you use. You can change these permissions later in **System Settings → Privacy & Security**.

- **Accessibility** (called **Device Control and Data Access** on some macOS versions): window controls, global shortcuts, mouse gestures, and Dock window selection.
- **Screen Recording:** optional; enables Dock preview thumbnails. Without it, the window list can still show titles and app icons.
- **Calendars and Reminders:** show the relevant data in Hairline; calendar events also power the desktop's Next Event option. Hairline reads reminders rather than editing them.
- **Location:** optional; used to request the local forecast from Open-Meteo. If you don't want to use your location for weather, leave Weather off.
- **Bluetooth:** optional; helps the Batteries widget read supported accessories. Not every connected device reports its battery level.

## Update, troubleshoot, or uninstall

- **Update:** Quit Mend, open the new DMG, and replace **Mend.app** in **Applications**. Open the new copy.
- **Duplicate shortcuts or panels:** Quit standalone BackForth, Menuu, Radiaal, Hairline, and OneFocus before trying Mend. If you already have Maac installed, make sure you're launching **Mend.app** rather than the older copy.
- **A control doesn't respond:** Check **M → Permissions & Privacy** and make sure you're granting access to the copy in **Applications**.
- **Report a bug:** Include your macOS version, whether your Mac uses Intel or Apple silicon, the Mend version, and steps to reproduce it. Find the local log under **M → Diagnostics → Open Diagnostics Log…**. Review it for private information before sharing.
- **Uninstall:** Choose **M → Quit Mend**, then move **Mend.app** from **Applications** to the Trash. This does not remove any saved preferences.

## Build from source

You only need these steps if you want to work on the code. Install Xcode, CMake, and Python 3 first. The build looks for Xcode in `/Applications/Xcode.app` unless you set `DEVELOPER_DIR`.

```sh
git clone --recurse-submodules https://github.com/dariusrobu/Mend.git
cd Mend/Maac
zsh build.sh
open build/Mend.app
```

If you already cloned without submodules, run `git submodule update --init --recursive` from the repository root. The automatic GitHub source ZIP does not include the adapter submodule.

Run `zsh test.sh` from `Maac` for the local tests. Run `zsh create-dmg.sh` to build the app and package a disk image in `Maac/build/`.

## Credits

Mend combines BackForth, Menuu, Radiaal, Hairline, and OneFocus. It uses [Open-Meteo](https://open-meteo.com/) for weather and bundles [MediaRemote Adapter](https://github.com/ungive/mediaremote-adapter) with its BSD 3-Clause license.

<details>
<summary>Verify the download (optional)</summary>

Run `shasum -a 256 ~/Downloads/Mend-0.3.2.1.dmg` and compare the result with:

```text
4dcc5b888eaeeeb250eec8ea4c54d94f2a9211343c57ee93aa183b2910e91e9f
```

</details>
