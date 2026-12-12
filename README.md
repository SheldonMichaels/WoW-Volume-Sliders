# Volume Sliders

Quick-access vertical volume sliders for every WoW sound channel, right from your minimap.

![WoW Retail](https://img.shields.io/badge/WoW%20Retail-12.1.7-blue)
![WoW Forever](https://img.shields.io/badge/WoW%20Forever-1.60.1-blue)
![License](https://img.shields.io/badge/license-All%20Rights%20Reserved-lightgrey)

<p align="center">
  <img src="docs/screenshot.png" alt="Volume Sliders popup window" width="400">
</p>

## Installation

**CurseForge (recommended)**
[curseforge.com/wow/addons/volume-sliders](https://www.curseforge.com/wow/addons/volume-sliders)

**Manual**
1. Download or clone this repository.
2. Copy the inner `VolumeSliders/` folder into your WoW addons directory:
   ```
   - Retail: World of Warcraft/_retail_/Interface/AddOns/
   - Forever: World of Warcraft/_forever_/Interface/AddOns/
   ```
3. Restart WoW or type `/reload` in chat.

## Quick Reference

| Action | Result |
|--------|--------|
| **Left-click** minimap icon | Open / close the slider panel |
| **Right-click** minimap icon | Toggle master mute |
| **Scroll wheel** on minimap icon | Adjust volume for a mapped channel |
| **Hold left-click** on a minimap icon | Temporarily switch Push-to-Talk to Open Mic |
| **Scroll over a slider** | Fine adjustment (1% by default) |
| **▲ / ▼ arrows** on sliders | Snap to nearest 5 % |
| **Click outside** or **Escape** | Close the panel |

## Features

### Sliders & Sound Control
- **12 vertical volume sliders** covering Master, Effects, Music, Ambience, Dialog, Warnings, Gameplay, Pings, Voice Chat, Voice Ducking, Mic Volume, and Mic Sensitivity. Stepper arrows snap to 5% boundaries by default. All channels except Voice Ducking and Mic Sensitivity include mute controls.
- **Output device selector** with automatic per-device volume memory, plus a one-click Positional Audio toggle ("Sound at Character").
- **Follow System Default Audio** under Automation follows device changes WoW reports when Game Sound Output is set to **System Default**. If sound stays on the old speakers or headset, type `/vsrefresh` in chat.

### Minimap Integration
- **Two icon styles** — classic ringed button or a minimalist speaker that auto-fades when idle.
- **Drag-and-drop tooltip builder** — choose which data rows appear on hover (volume levels, active presets, output device, etc.) and reorder them freely. Tooltips refresh live as you scroll or click.
- **Configurable scroll-wheel channels** with `Shift` / `Ctrl` / `Alt` modifier bindings for quick multi-channel control.

### Presets & Automation
- **Savable volume presets** with Absolute, Floor (minimum), and Ceiling (maximum) modes for granular control over how values are applied.
- **Manual toggle presets** — apply from the dropdown or minimap hotkey; press again to restore your original volumes. Presets support opt-in per-channel muting.
- **Context-aware automation** — zone-based presets activate on entry and revert on exit; LFG queue-pop and fishing-cast presets fire automatically and restore when the event ends.

### Window & Appearance
- **2D resizable window** — drag edges or corners; sliders and footer elements reflow automatically.
- **Custom backgrounds** — adjust window color and opacity via the native Blizzard color picker.
- **Volume display formats** — show values as percentages, decimals, or decibels across sliders and minimap displays.
- **Lock, persist, or auto-close** — anchor the window to the icon, choose a custom position, or keep it open when clicking outside.

### Ecosystem
- Fully integrated with the WoW 10.x+ **Addon Compartment** menu.
- **LibDataBroker** compatible — works with Titan Panel, ChocolateBar, ElvUI data texts, and similar display addons.

## Roadmap

Have an idea or want to see what's planned?
Browse the [open issues](https://github.com/SheldonMichaels/WoW-Volume-Sliders/issues) — feature requests and bug reports all live there.

Want to fix a bug or add a feature? The [contributor guide](CONTRIBUTING.md) walks you or your coding assistant through setup, testing, and opening a pull request from a fork.

## Development Docs

- [Contributing](CONTRIBUTING.md)
- [Security Policy](SECURITY.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Testing Infrastructure](docs/TESTING_INFRA.md)
- [CI and Release](docs/CI_AND_RELEASE.md)
- [AI Agent Guide](AGENTS.md)
- [In-Game Test Checklist](docs/IN_GAME_TESTING.md)

## Libraries

This addon bundles the following libraries (included in `Libs/`):

- [LibStub](https://www.wowace.com/projects/libstub)
- [CallbackHandler-1.0](https://www.wowace.com/projects/callbackhandler)
- [LibDataBroker-1.1](https://www.wowace.com/projects/libdatabroker-1-1)
- [LibDBIcon-1.0](https://www.wowace.com/projects/libdbicon-1-0)

## License

All Rights Reserved © 2026 Sheldon Michaels — free for personal, non-commercial use. See [LICENSE](LICENSE) for details.
