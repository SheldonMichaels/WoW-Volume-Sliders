# In-Game Test Checklist

Use this checklist on the target WoW Retail or WoW Forever (16001) client. Record results separately for each client tested.

Record the addon commit/version, WoW version/build and interface number, locale, UI scale, other enabled addons, audio devices, and test date. Back up SavedVariables before testing upgrades; keep backups and screenshots in ignored local storage.

## 2026-12-11 maintenance handoff

**Awaiting in-game checks on Retail and Forever.** The changes are on `dev/maintenance-audio-ui`, based on `eb1b247`. The TOC still reads 3.13.0. Verify the installed addon uses the branch files before testing, since the version alone cannot distinguish them from the published release.

Start with [quick checks 1–3](#quick-maintenance-checks) in one session. Try check 4 with the appropriate devices and check 5 during normal play. Record the commit, build and any failed step below. If audio behaves unexpectedly, note the selected output, active presets, and Master level before and after the switch.

| Client | Commit / build | 1. Popup | 2. Bindings | 3. Presets | 4. Device / voice | 5. Queue | Notes |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Retail | — | Not run | Not run | Not run | Not run | Not run | — |
| Forever | — | Not run | Not run | Not run | Not run | Not run | — |

### Offline results

- `luacheck VolumeSliders spec` reported zero warnings and errors across 47 files.
- `busted . --verbose` and `busted . --verbose --shuffle --seed=31415` each passed all 208 examples. The same shuffled run previously produced 34 errors from mock timers carrying over between tests.
- With 20 presets and one active, 50 mocked edits to Music or Master took 50 slider refreshes per channel, down from 600. Each edit still evaluated presets. Neither run rebuilt the menu or repositioned the minimap icon. These counts measure UI calls. In-game frame rate remains unmeasured.

### Decisions to verify

- Resizing uses the two sides, bottom edge and lower corners. The title bar stays clear and the window lock applies to all five handles.
- A device remembers its underlying Master level even while a temporary preset changes the audible level. A muted microphone or voice output at zero should stay at zero on unmute.
- Reordering a preset should preserve references, unsaved edits and the user's volume overrides. See [preset behavior](PRESET_BEHAVIOR.md) and [saved variables](DATA_SCHEMA.md). No schema migration is needed.

## Quick maintenance checks

Use comfortable, low volume levels. Run the checks relevant to the change and record the client build. Leave other rows marked as untested.

1. **Popup and controls.** Set a distinctive background and opacity. After `/reload`, check the background and stepper arrows. Click the minimalist icon twice to open and close. Lock the popup and try dragging an edge, then unlock and resize.
2. **Bindings and toggles.** Change Shift + right-click to Ctrl + right-click. Confirm the button stays the same. Toggle LFG Boost in the popup and verify the Automation panel agrees. Reset the minimalist icon position and check that tint and scale stay intact.
3. **Presets.** Adjust a slider under an active zone preset and move that preset down in the list. The slider and selected name should stay put. Toggle a manual preset, move it, then reload and check the same preset is active.
4. **Device and voice, when available.** With per-device memory enabled, switch between two outputs with distinct low Master levels. Toggle a music-only preset and confirm Master stays put. Repeat during a Master boost and confirm the selected output’s level returns afterward. With the microphone at zero, mute and unmute it and check it remains at zero.
5. **Next queue pop.** Check that an LFG boost ends normally. If another proposal arrives right away, the previous timer should leave the new boost alone.

## Full checklist

| Check | Procedure and expected result | Result |
| --- | --- | --- |
| Fresh install | Start with a separate clean configuration. Login, open settings and popup, reload; defaults initialize and persist without Lua errors. | Not run |
| Upgrade | Load a backed-up older configuration. Login and reload; preset bindings, layout, custom minimap settings and volumes remain intact; schema matches the current version in the [saved-variable contract](DATA_SCHEMA.md). | Not run |
| Volume and mute | Adjust each enabled channel, mute and unmute it, then use Blizzard sound settings. Values and labels stay synchronized; unrelated channels do not change. | Not run |
| Overlapping presets | Activate overlapping automatic/manual presets, adjust a channel, then deactivate presets in reverse order. Compare restoration and mute behavior with `PRESET_BEHAVIOR.md`. | Not run |
| Reload and logout | Reload/logout with active manual presets and muted channels. Confirm active state and baseline restoration match the documented contract. | Not run |
| Output devices | Switch between two devices with distinct stored master levels; repeat with memory disabled and during a preset. Confirm intended levels return after restart and other channels remain correct. | Not run |
| Follow System Default Audio | Enable the option under Automation and set WoW's Game Sound Output to System Default. With two devices connected, switch the Windows default, return to WoW, and listen after five seconds. If it stayed on the old device or went silent, run `/vsrefresh` and record where game sound plays. Record automatic and manual results separately. Repeat with Voice Chat available and unavailable. | Not run |
| Audio device recovery | Plug and unplug a headset or disable and enable a device. Confirm audio follows reported changes without looping and active presets and mutes survive. Repeat with follow-default off and with a device explicitly selected, including via Blizzard's settings during recovery. A refresh requested during a cinematic should wait until it ends. | Not run |
| Fishing | Start, cancel and finish casts; enter combat during a cast; disable automation while active. Temporary boosts restore correctly and do not unmute manually muted channels. | Not run |
| LFG | Exercise queue pop, accept, decline, timeout and unrelated ready checks. Boost only for LFG proposals and restore afterward. | Not run |
| Minimap | Test standard/minimalist styles, bound/detached positioning, lock, dragging, clamp mode, scale, tint and both fades; reload and move/resize the minimap. Confirm click, scroll and tooltip behavior. | Not run |
| Settings/window | Resize, reorder sliders/footer items, toggle visibility, lock/unlock, use Escape/click-away and addon compartment. Inspect clipping at multiple UI scales. | Not run |
| Voice/PTT | With a second participant, test voice sliders, soft mute and PTT press/release/leave behavior. Confirm the previous voice mode returns. | Not run |
| Combat and integrations | Repeat key interactions in and out of combat, first with only Volume Sliders, then supported minimap/broker addons. Record Lua errors, blocked actions and visual differences. | Not run |

Mark each row pass, fail, or not run and attach reproduction steps for failures. A partial checklist must identify untested features. Update compatibility declarations only after target-client results have been reviewed.
