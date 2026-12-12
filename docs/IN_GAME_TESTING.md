# In-Game Test Checklist

Use this checklist on the target WoW Retail or WoW Forever (16001) client. Record results separately for each client tested.

Record the addon commit/version, WoW version/build and interface number, locale, UI scale, other enabled addons, audio devices, and test date. Back up SavedVariables before testing upgrades; keep backups and screenshots in ignored local storage.

## v3.13.1 maintenance results · 2026-12-12

The Retail run started on `f34db11` and continued with the tooltip fix in `68b39c2`. The test environment was WoW 12.1.7 build 71423, interface 120107, enUS, UI scale 0.90, with other addons including BugSack enabled. SavedVariables were backed up first. The maintainer tested dragging and resizing by hand. Supervised clicks and a temporary local panel exercised the other addon controls and checked the saved values.

| Client | 1. Popup | 2. Bindings | 3. Presets | 4. Device / voice | 5. Queue |
| --- | --- | --- | --- | --- | --- |
| Retail | Passed | Passed | Passed | Outputs passed, mic partial | Passed |
| Forever | Not run | Not run | Not run | Not run | Not run |

1. **Popup.** The unlocked popup moved and resized. Locking snapped it below the minimap and prevented both actions. The lock tooltip initially stayed stale after unlocking. The fix refreshed it on click and passed a retest. Two minimalist speaker clicks closed and reopened the popup. Dialog shifted from 50% to 45% and back without affecting the other controls. A blue background at 72% opacity and the gold stepper buttons survived reload.
2. **Bindings.** Changing Shift to Ctrl preserved right-click. Resetting the icon position preserved the test tint and 125% scale. Enabling LFG Pop Boost in the popup and disabling it in Automation updated both controls.
3. **Presets.** Moving a zone preset down preserved a 40% Dialog override, the selection and an unsaved name. Moving a manual preset up and reloading preserved its 30% Dialog setting and the 50% baseline. Restoring the seven original presets and reloading produced the same saved values as the backup.
4. **Audio.** The popup output selector switched between EX5 speakers and a Dell display. A Music-only preset left Master at 10%. A 20% Master boost survived the switch to the display, then released to its 15% baseline. Switching back restored 10% on the speakers. With memory disabled, the display retained 10%. The maintainer heard both devices. The test restored System Default at 32% and the original device table. WoW returned no microphone level. The unavailable mic ignored mute. A separate slider using a simulated zero input stayed at zero after mute and unmute despite a previous value of 80. Live microphone and two-person voice checks remain untested.
5. **Queue.** The maintainer heard a real Dungeon Finder invitation. Master rose from 15% to 32% and returned to 15%. A local copy of the proposal handlers received simulated events and sound notifications in Retail. It used the live preset engine and WoW timers. An unrelated ready check had no effect. Failure and success restored Dialog. A second proposal stayed active past the first 4.5-second deadline and restored at its own deadline.

### Cleanup and limits

The live boost passed. A separate cleanup check nine seconds after the invitation failed. It combined multiple conditions, including the absence of a pending invitation, without recording which one failed. After removing the test code, all 29 installed files matched the release candidate. Reload showed System Default, 32% Master, all seven starting levels and mute states, no active presets and no BugSack errors.

A comparison of the saved values found only the popup coordinates moved by the maintainer and `lastAppliedState.Sound_MasterVolume` at 15%, the last level applied by the preset engine. The saved baseline was 32%. The original presets, shortcuts, device levels and automation settings matched the backup. The [full checklist](#full-checklist) records remaining gaps for Retail. Forever has not been tested.

### Offline results

- Luacheck reported zero warnings and errors across 47 files. All 209 Busted examples passed in normal order, shuffled with seed 31415 and under coverage. LuaCov measured 90.55% across the modules in `.luacov`.
- The shuffled run previously produced 34 errors from mock timers carrying over between tests.
- With 20 presets and one active, 50 mocked edits to Music or Master took 50 slider refreshes per channel, down from 600. Each edit still evaluated presets. Neither run rebuilt the menu or repositioned the minimap icon. These counts measure UI calls. In-game frame rate remains unmeasured.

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
| Volume and mute | Adjust each enabled channel, mute and unmute it, then use Blizzard sound settings. Values and labels stay synchronized; unrelated channels do not change. | Partial. Dialog steppers only. |
| Overlapping presets | Activate overlapping automatic/manual presets, adjust a channel, then deactivate presets in reverse order. Compare restoration and mute behavior with `PRESET_BEHAVIOR.md`. | Not run |
| Reload and logout | Reload/logout with active manual presets and muted channels. Confirm active state and baseline restoration match the documented contract. | Partial. Active manual preset survived reload. Muted logout still pending. |
| Output devices | Switch between two devices with distinct stored master levels; repeat with memory disabled and during a preset. Confirm intended levels return after restart and other channels remain correct. | Partial. Live switches passed. Restart with saved device levels pending. |
| Follow System Default Audio | Enable the option under Automation and set WoW's Game Sound Output to System Default. With two devices connected, switch the Windows default, return to WoW, and listen after five seconds. If it stayed on the old device or went silent, run `/vsrefresh` and record where game sound plays. Record automatic and manual results separately. Repeat with Voice Chat available and unavailable. | Not run |
| Audio device recovery | Plug and unplug a headset or disable and enable a device. Confirm audio follows reported changes without looping and active presets and mutes survive. Repeat with follow-default off and with a device explicitly selected, including via Blizzard's settings during recovery. A refresh requested during a cinematic should wait until it ends. | Not run |
| Fishing | Start, cancel and finish casts; enter combat during a cast; disable automation while active. Temporary boosts restore correctly and do not unmute manually muted channels. | Not run |
| LFG | Exercise queue pop, accept, decline, timeout and unrelated ready checks. Boost only for LFG proposals and restore afterward. | Partial. Live invitation, boost and return passed. Rapid requeue and unrelated ready check simulated. Live acceptance untested. |
| Minimap | Test standard/minimalist styles, bound/detached positioning, lock, dragging, clamp mode, scale, tint and both fades; reload and move/resize the minimap. Confirm click, scroll and tooltip behavior. | Partial. Minimalist clicks and position reset passed. |
| Settings/window | Resize, reorder sliders/footer items, toggle visibility, lock/unlock, use Escape/click-away and addon compartment. Inspect clipping at multiple UI scales. | Partial. Lock, resize, style and reload passed at one scale. |
| Voice/PTT | With a second participant, test voice sliders, soft mute and PTT press/release/leave behavior. Confirm the previous voice mode returns. | Partial. Unavailable input and simulated zero only. |
| Combat and integrations | Repeat key interactions in and out of combat, first with only Volume Sliders, then supported minimap/broker addons. Record Lua errors, blocked actions and visual differences. | Not run |

Mark each row pass, partial, fail or not run and attach reproduction steps for failures. A partial checklist must identify untested features. Update compatibility declarations only after target-client results have been reviewed.
