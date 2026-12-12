-------------------------------------------------------------------------------
-- Core.lua
--
-- Addon bootstrapping, library retrieval, layout constants, lookup tables,
-- and shared helper functions.
--
-- This is the first addon file loaded (after libraries). It creates the
-- shared addon table that all other modules receive via the (...) varargs,
-- and exposes constants and utilities they depend on.
--
-- Author:  Sheldon Michaels
-- Version Source: VolumeSliders.toc / CHANGELOG.md
-- License: All Rights Reserved (Non-commercial use permitted)
-- luacheck: globals PlaySound PlaySoundFile StopSound C_Timer GetCVar SetCVar IsControlKeyDown math math_floor math_max math_min math_ceil tonumber tostring pairs ipairs LibStub VolumeSlidersMMDB
-------------------------------------------------------------------------------

-------------------------------------------------------------------------------
-- Localized Globals (Optimization 2)
--
-- Caching frequently-used Lua and WoW globals as file-scope locals avoids
-- repeated _G table lookups on every call.
-------------------------------------------------------------------------------
local math_floor = math.floor
local math_max   = math.max
local math_min   = math.min
local math_ceil  = math.ceil
local math_log   = math.log
local math_abs   = math.abs
local tonumber   = tonumber
local tostring   = tostring
local string_format = string.format
local pairs      = pairs
local ipairs     = ipairs
local GetCVar    = GetCVar
local SetCVar    = SetCVar
local PlaySound  = PlaySound
local PlaySoundFile = PlaySoundFile
local StopSound  = StopSound

-------------------------------------------------------------------------------
-- Addon Bootstrapping
-------------------------------------------------------------------------------

-- The vararg (...) passed to every addon file is (addonName, addonTable).
-- WoW provides the same addonTable to every file listed in the TOC, making
-- it the standard mechanism for sharing state across modules.
local _addonName, VS = ...

-- Retrieve broker libraries used for minimap icon and data-broker display.
VS.LDB     = LibStub("LibDataBroker-1.1", true)
VS.LDBIcon = LibStub("LibDBIcon-1.0", true)

-- Setup Global Binding Strings
_G.BINDING_HEADER_VOLUMESLIDERS = "Volume Sliders"
_G.BINDING_NAME_VOLUMESLIDERS_TOGGLE = "Toggle Volume Sliders Window"
_G.BINDING_NAME_VOLUMESLIDERS_MUTE_MASTER = "Toggle Master Mute"

-------------------------------------------------------------------------------
-- Saved Variables
-------------------------------------------------------------------------------

-- VolumeSlidersMMDB is declared as a SavedVariable in the TOC file.
-- We initialize it as an empty table here so it exists on first load.
-- The full namespaced schema defaults are applied during PLAYER_LOGIN in Init.lua.
VolumeSlidersMMDB = VolumeSlidersMMDB or {}

-------------------------------------------------------------------------------
-- Module-Level State
-------------------------------------------------------------------------------

-- The VS.session table houses all transient runtime state that should NEVER
-- be saved to the database (e.g., dynamic layout flags, automation caches).
VS.session = {
    layoutDirty = true,
    
    -- UNIFIED STATE STACK:
    -- Baselines use 0–1 except for the native 0–100 mic sensitivity threshold.
    baselineVolumes = {},
    -- baselineMutes[channel] = user intended enabled state ("0" or "1")
    baselineMutes = {},
    -- manualOverrides[channel] = true (preset should ignore this channel)
    manualOverrides = {},
    -- manualActivationTimes[presetIndex] orders toggles across frames and logins.
    manualActivationTimes = {},
    -- registry[type][id] = preset object (flattened during evaluation)
    activeRegistry = {},
    -- Semaphore to prevent recursive infinite loops in CVAR_UPDATE handler.
    isSettingInternal = false,
    -- Effective values from internal writes, keyed by audio CVar for delayed notifications.
    internalAudioCVarValues = {},
    -- Hardware restart flag to gate CVAR_UPDATE during device switches.
    isHardwareColdBoot = false,
    -- Distinguishes background System Default preset-restoration recovery from explicit device recovery.
    isRestorePresetRecovery = false,
    -- Timestamp of the last user-initiated audio CVar write (guards against SetCVar->SOUND_DEVICE_UPDATE echoes).
    lastAudioCvarWriteAt = nil,

    -- PERFORMANCE CACHE:
    -- Tracks changes to the set of active presets to avoid redundant string work.
    presetRegistryVersion = 0,
    cachedPresetNames = nil,
    cachedCombinedString = nil,

    -- HARDWARE RECOVERY HANDLES:
    -- Trackers and Timers for the sound system restart gate.
    recoveryTicker = nil,
    recoverySafetyTimer = nil,

    -- DEBOUNCED SOUND TIMERS
    soundDebounceTimers = {},
}

-------------------------------------------------------------------------------
-- Shared Runtime References
-------------------------------------------------------------------------------

-- Reference to the broker frame that was most recently clicked (used to
-- anchor the popup relative to the broker icon's position on screen).
VS.brokerFrame = nil

-- Lookup table mapping CVar name => slider widget. Populated during
-- CreateOptionsFrame() and used to sync slider positions when CVars change
-- externally (e.g., via the Blizzard Sound settings panel).
VS.sliders = {}

-----------------------------------------
-- UI Layout Constants
--
-- These values define the dimensions and spacing of the popup frame and its
-- child elements. They are used to compute the overall frame size so that
-- changes to slider count or spacing automatically propagate.
-----------------------------------------

-- Insets of the SettingsFrameTemplate's NineSlice border. Content is placed
-- inside these margins to avoid overlapping the frame's decorative edges.
VS.TEMPLATE_CONTENT_OFFSET_LEFT   = 7
VS.TEMPLATE_CONTENT_OFFSET_RIGHT  = 3
VS.TEMPLATE_CONTENT_OFFSET_TOP    = 18
VS.TEMPLATE_CONTENT_OFFSET_BOTTOM = 3

-- Each slider occupies a column of this width.
VS.SLIDER_COLUMN_WIDTH = 60

-- Padding around the content area inside the NineSlice border.
VS.CONTENT_PADDING_X      = 20
VS.SLIDER_PADDING_X       = 10  -- Tighter inset for slider columns only
VS.CONTENT_PADDING_TOP    = 15
VS.CONTENT_PADDING_BOTTOM = 15

-- Resize constraints — floors for dynamic layout during window resize.
VS.MIN_SLIDER_SPACING_TITLED   = -5   -- Floor when titles are shown (wider columns)
VS.MIN_SLIDER_SPACING_UNTITLED = -20  -- Floor when titles are hidden (narrower columns)
VS.MIN_SLIDER_TRACK_HEIGHT = 60  -- Minimum px for slider track height

-- Default window dimensions (initial size before user resizes).
VS.DEFAULT_WINDOW_WIDTH  = 375
VS.DEFAULT_WINDOW_HEIGHT = 440

-----------------------------------------
-- Lookup Tables
-----------------------------------------

-- (VS.CVAR_TO_VAR removed: V2 schema natively maps channels securely into db.channels)

-- Maps each volume CVar to its corresponding enable/disable CVar.
-- Used by Presets.lua to apply per-channel mute overrides.
-- Voice Chat channels are excluded (they use a DB-backed soft-mute system).
VS.CHANNEL_MUTE_CVAR = {
    ["Sound_MasterVolume"]            = "Sound_EnableAllSound",
    ["Sound_SFXVolume"]               = "Sound_EnableSFX",
    ["Sound_MusicVolume"]             = "Sound_EnableMusic",
    ["Sound_AmbienceVolume"]          = "Sound_EnableAmbience",
    ["Sound_DialogVolume"]            = "Sound_EnableDialog",
    ["Sound_EncounterWarningsVolume"] = "Sound_EnableEncounterWarningsSounds",
    ["Sound_GameplaySFX"]             = "Sound_EnableGameplaySFX",
    ["Sound_PingVolume"]              = "Sound_EnablePingSounds",
}

-- Default ordering of sliders in the popup panel.  Saved to the user's
-- database on first load and persisted across sessions.
VS.DEFAULT_CVAR_ORDER = {
    "Sound_MasterVolume",
    "Sound_SFXVolume",
    "Sound_MusicVolume",
    "Sound_AmbienceVolume",
    "Sound_DialogVolume",
    "Sound_GameplaySFX",
    "Sound_PingVolume",
    "Sound_EncounterWarningsVolume",
    "Voice_ChatVolume",
    "Voice_ChatDucking",
    "Voice_MicVolume",
    "Voice_MicSensitivity",
}

-- Default ordering of footer elements in the popup panel.
VS.DEFAULT_FOOTER_ORDER = {
    "showZoneTriggers",
    "showFishingSplash",
    "showLfgPop",
    "showCharacter",
    "showBackground",
    "showEmoteSounds",
    "showOutput",
    "showVoiceMode",
}

-- Base defaults retain schemaVersion 9; Init.lua migrations stamp schema 12.
-- See docs/DATA_SCHEMA.md for the current persisted schema.
-------------------------------------------------------------------------------
--- @class VolumeSlidersAutomation
--- @field persistedBaseline table<string, number|string>
--- @field lastAppliedState table<string, number|string>
--- @field presets table
--- @field activeManualPresets table<number, number>
--- @field enableDeviceVolumes boolean
--- @field enableTriggers boolean
--- @field enableFishingVolume boolean
--- @field enableLfgVolume boolean
--- @field followSystemDefaultAudio boolean
--- @field fishingPresetIndex integer|nil
--- @field lfgPresetIndex integer|nil

--- @class VolumeSlidersDB
--- @field schemaVersion integer
--- @field appearance table
--- @field layout table
--- @field toggles table
--- @field channels table
--- @field minimap table
--- @field hardware table
--- @field automation VolumeSlidersAutomation
--- @field voice table

VS.DEFAULT_DB = {
    schemaVersion = 9,
    
    appearance = {
        bgColor = { r = 0.05, g = 0.05, b = 0.05, a = 0.95 },
        knobStyle = "Diamond",
        arrowStyle = "GoldPlusMinus",
        titleColor = "White",
        valueColor = "Gold",
        highColor = "White",
        lowColor = "White",
        windowWidth = VS.DEFAULT_WINDOW_WIDTH,
        windowHeight = VS.DEFAULT_WINDOW_HEIGHT,
        sampleSound = 856,
        sampleSoundMinimap = 856,
        volumeDisplayFormat = "percentage",
    },
    
    layout = {
        maxFooterCols = 3,
        limitFooterCols = true,
        sliderOrder = {}, -- Populated deeply below
        footerOrder = {}, -- Populated deeply below
        customX = nil,
        customY = nil,
        mouseActions = { sliders = {}, scrollWheel = {} },
    },
    
    toggles = {
        showTitle = true,
        showValue = true,
        showHigh = false,
        showUpArrow = true,
        showSlider = true,
        showDownArrow = true,
        showLow = false,
        showMute = true,
        showWarnings = true,
        showBackground = true,
        showCharacter = false,
        showOutput = false,
        showPresetsDropdown = true,
        showLfgPop = true,
        showZoneTriggers = false,
        showFishingSplash = false,
        showHelpText = true,
        showMinimapTooltip = true,
        showVoiceMode = false,
        showEmoteSounds = false,
        persistentWindow = false,
        isLocked = false,
        playSampleSound = false,
        playSampleSoundMinimap = false,
    },
    
    channels = {
        ["Sound_MasterVolume"] = true,
        ["Sound_SFXVolume"] = true,
        ["Sound_MusicVolume"] = true,
        ["Sound_AmbienceVolume"] = true,
        ["Sound_DialogVolume"] = true,
        ["Sound_GameplaySFX"] = false,
        ["Sound_PingVolume"] = false,
        ["Sound_EncounterWarningsVolume"] = false,
        ["Voice_ChatVolume"] = false,
        ["Voice_ChatDucking"] = false,
        ["Voice_MicVolume"] = false,
        ["Voice_MicSensitivity"] = false,
    },
    
    minimap = {
        minimapPos = 180,
        hide = false,
        minimalistMinimap = nil, -- Smart auto-detect on first boot
        bindToMinimap = true,
        minimalistOffsetX = -35,
        minimalistOffsetY = -5,
        minimapIconLocked = true,
        useCustomTint = false,
        mouseActions = {
            { trigger = "Scroll", effect = "SCROLL_VOLUME", stringTarget = "Sound_MasterVolume", numStep = 0.05 }
        },
        minimapTooltipOrder = {
            { type = "OutputDevice" },
            { type = "MouseActions" },
            { type = "ChannelVolume", channel = "Sound_MasterVolume" },
            { type = "ActivePresets" }
        },
    },
    
    hardware = {
        deviceVolumes = {},
    },
    
    automation = {
        persistedBaseline = {},
        lastAppliedState = {},
        presets = {},
        activeManualPresets = {},
        enableTriggers = false,
        enableFishingVolume = false,
        enableLfgVolume = false,
        enableDeviceVolumes = true,
        followSystemDefaultAudio = false,
        fishingPresetIndex = 0,
        lfgPresetIndex = 0,
    },
    
    voice = {},
}

-- The factory defaults use names, while the settings dropdowns save numeric IDs.
-- Resolve at read time so both existing representations remain valid.
local styleIDs = { Diamond = 1, Silver = 2, GoldPlusMinus = 1, Gold = 1, White = 2 }

--- Returns the numeric selection shared by the renderer and the settings menus.
-- @param key string Appearance setting name.
-- @return number
function VS:GetStyleID(key)
    local value = VolumeSlidersMMDB.appearance[key]
    return tonumber(value) or styleIDs[value] or styleIDs[self.DEFAULT_DB.appearance[key]]
end

local function copyArray(arr)
    local newArr = {}
    for i, v in ipairs(arr) do newArr[i] = v end
    return newArr
end
VS.DEFAULT_DB.layout.sliderOrder = copyArray(VS.DEFAULT_CVAR_ORDER)
VS.DEFAULT_DB.layout.footerOrder = copyArray(VS.DEFAULT_FOOTER_ORDER)

-----------------------------------------
-- Helper Functions
-----------------------------------------

--- Plays a sample sound based on user settings, debounced to prevent spamming.
--- @param channel string The CVar audio channel being adjusted.
--- @param volume number The new volume level (used for context if needed).
--- @param isMinimap boolean Optional. If true, uses minimap-specific chime settings.
function VS:PlaySampleSound(channel, volume, isMinimap)
    local db = VolumeSlidersMMDB
    local toggleKey = isMinimap and "playSampleSoundMinimap" or "playSampleSound"
    local soundKey = isMinimap and "sampleSoundMinimap" or "sampleSound"

    if not db.toggles[toggleKey] then return end

    local soundToPlay = db.appearance[soundKey]
    local sess = self.session

    if sess.soundDebounceTimers[channel] then
        sess.soundDebounceTimers[channel]:Cancel()
    end

    sess.soundDebounceTimers[channel] = C_Timer.NewTimer(0.15, function()
        local channelMap = {
            ["Sound_MasterVolume"] = "Master",
            ["Sound_SFXVolume"] = "SFX",
            ["Sound_MusicVolume"] = "Music",
            ["Sound_AmbienceVolume"] = "Ambience",
            ["Sound_DialogVolume"] = "Dialog"
        }
        local playbackChannel = channelMap[channel] or "Master"

        local isString = type(soundToPlay) == "string" and not tonumber(soundToPlay)
        local willPlay, handle
        
        -- Stop the previously playing sample sound, if any
        if sess.activeSoundHandle then
            StopSound(sess.activeSoundHandle)
            sess.activeSoundHandle = nil
        end

        if isString then
            willPlay, handle = PlaySoundFile(soundToPlay, playbackChannel)
        else
            local id = tonumber(soundToPlay)
            if id then
                -- PlaySound returns willPlay, soundHandle. If it doesn't play, we can try FileDataID fallback.
                willPlay, handle = PlaySound(id, playbackChannel)
                if not willPlay then
                    willPlay, handle = PlaySoundFile(id, playbackChannel)
                end
            end
        end

        -- Save the handle and schedule a hard cutoff after 5 seconds to prevent endless looping
        if willPlay and handle then
            sess.activeSoundHandle = handle
            if sess.soundCutoffTimer then
                sess.soundCutoffTimer:Cancel()
            end
            sess.soundCutoffTimer = C_Timer.NewTimer(5.0, function()
                if sess.activeSoundHandle == handle then
                    StopSound(handle)
                    sess.activeSoundHandle = nil
                end
            end)
        end
    end)
end

--- Read the current master volume from the CVar.
-- @return number In the range [0, 1]. Falls back to 1 (full volume) if the CVar is missing or unparseable.
function VS:GetMasterVolume()
    local volStr = GetCVar("Sound_MasterVolume") or "1"
    return tonumber(volStr) or 1
end

--- Return a human-readable string for a normalized volume value.
-- @param value number Volume level in the range [0, 1].
-- @return string Example: "75%", "0.75", or "-2.5 dB".
function VS:FormatVolumeValue(value)
    local vol = math_max(0, math_min(1, tonumber(value) or 0))
    local db = VolumeSlidersMMDB
    local format = db and db.appearance and db.appearance.volumeDisplayFormat or "percentage"

    if format == "decimal" then
        return string_format("%.2f", vol)
    elseif format == "decibel" then
        if vol <= 0 then
            return "-∞ dB"
        end
        return string_format("%.1f dB", 20 * (math_log(vol) / math_log(10)))
    end

    return tostring(math_floor(vol * 100 + 0.5)) .. "%"
end

--- Return a human-readable display string for the current master volume.
-- @return string Example: "75%"
function VS:GetVolumeText()
    return self:FormatVolumeValue(self:GetMasterVolume())
end

--- Reads a channel offered by the minimap wheel and volume tooltip.
-- @param channel string Game sound CVar or voice input/output channel.
-- @return number? Current volume in [0, 1], or nil when unavailable.
-- @return function? Voice setter accepting a percentage; game sound uses SetCVar.
function VS:GetScrollableVolume(channel)
    if channel == "Voice_ChatVolume" then
        local percent = C_VoiceChat.GetOutputVolume()
        return percent and percent / 100, C_VoiceChat.SetOutputVolume
    elseif channel == "Voice_MicVolume" then
        local percent = C_VoiceChat.GetInputVolume()
        return percent and percent / 100, C_VoiceChat.SetInputVolume
    end
    return tonumber(GetCVar(channel))
end

--- Adjust a volume channel by one increment in the given direction.
-- @param delta number Positive = volume up, negative = volume down.
-- @param customStep? number Optional. Force a specific increment.
-- @param cvar? string Optional. The audio channel CVar to adjust. Defaults to "Sound_MasterVolume".
function VS:AdjustVolume(delta, customStep, cvar)
    local targetCVar = cvar or "Sound_MasterVolume"
    local increment = customStep
    
    local current, setVoiceVolume = self:GetScrollableVolume(targetCVar)
    local voice = VolumeSlidersMMDB.voice
    local muted = setVoiceVolume and voice["MuteState_" .. targetCVar]
    if setVoiceVolume and current == nil then return end
    if muted then current = (voice["SavedVol_" .. targetCVar] or 0) / 100 end
    current = current or 1

    -- Logic: If no custom step is provided, use dynamic increments based on volume level and modifiers.
    if not increment then
        increment = 0.05
        -- User Experience: Use a finer step (1%) at low volumes to allow precise adjustment.
        if current < 0.2 then
            increment = 0.01
        end
        -- Modifier: Force fine adjustment if Control is held.
        if IsControlKeyDown() then
            increment = 0.01
        end
    end

    -- Apply the delta direction.
    if delta > 0 then
        current = current + increment
    else
        current = current - increment
    end

    -- Adjust the saved unmute level without opening a muted microphone.
    current = math_max(0, math_min(1, current))
    if setVoiceVolume then
        local percent = math_floor(current * 100 + 0.5)
        current = percent / 100
        voice["SavedVol_" .. targetCVar] = percent
        if not muted then setVoiceVolume(percent) end
    else
        if targetCVar == "Sound_MasterVolume" and self.session.isHardwareColdBoot then
            self:CancelHardwareRecovery()
        end
        self:MarkAudioCvarWrite()
        SetCVar(targetCVar, current)
    end

    -- Broker Sync: Update the DataBroker text ONLY if we adjusted the Master Volume.
    if targetCVar == "Sound_MasterVolume" and VS.VolumeSlidersObject then
        VS.VolumeSlidersObject.text = self:GetVolumeText()
    end

    -- UI Sync: If the popup panel is open, push the new value into the specific slider widget.
    if VS.sliders and VS.sliders[targetCVar] then
        VS.sliders[targetCVar]:RefreshValue()
    end

    -- Unified State Sync: Keep the baseline informed of manual user adjustments.
    if not muted then self:SyncBaseline(targetCVar, current) end

    -- Sample Sound: Play a test chime if enabled.
    if self.PlaySampleSound then
        self:PlaySampleSound(targetCVar, current, true)
    end
end

--- Records the timestamp of a user-initiated audio CVar change so hardware listeners
--- can distinguish manual volume/mute edits from real device switches.
function VS:MarkAudioCvarWrite()
    if self.session then
        self.session.lastAudioCvarWriteAt = GetTime()
    end
end

--- Writes an audio CVar without treating its notifications as user edits.
-- @param name string The audio volume or mute CVar.
-- @param value number|string The value to apply to the client.
function VS:SetInternalAudioCVar(name, value)
    local sess = self.session
    local wasSettingInternal = sess.isSettingInternal
    sess.isSettingInternal = true
    self:MarkAudioCvarWrite()
    SetCVar(name, value)
    sess.internalAudioCVarValues[name] = tonumber(GetCVar(name))
    sess.isSettingInternal = wasSettingInternal
end

--- Centralized dispatcher for synchronizing the volume baseline and manual overrides.
-- @param channel string CVar name or Voice Chat identifier.
-- @param value number|string Normalized level, native mic sensitivity (0–100), or enable flag ("0"/"1").
-- @param isVoiceMuteToggle boolean Optional. True if this call originated from a Voice Chat mute checkbox.
function VS:SyncBaseline(channel, value, isVoiceMuteToggle)
    local sess = self.session
    -- A confirmed user edit supersedes the last internal write for this CVar.
    sess.internalAudioCVarValues[channel] = nil
    local targetChannel = channel
    local isMuteCVar = false

    -- Check if this is a mute CVar and map it back to the parent channel
    for volChan, muteChan in pairs(self.CHANNEL_MUTE_CVAR) do
        if muteChan == channel then
            targetChannel = volChan
            isMuteCVar = true
            break
        end
    end

    if isMuteCVar then
        local strValue = tostring(value)
        sess.baselineMutes[targetChannel] = strValue
        local db = VolumeSlidersMMDB
        if db then
            db.automation = db.automation or {}
            db.automation.persistedBaseline = db.automation.persistedBaseline or {}
            db.automation.persistedBaseline[targetChannel .. "_Mute"] = strValue
        end
    else
        sess.baselineVolumes[targetChannel] = tonumber(value) or 1
        local db = VolumeSlidersMMDB
        if db then
            db.automation = db.automation or {}
            db.automation.persistedBaseline = db.automation.persistedBaseline or {}
            db.automation.persistedBaseline[targetChannel] = sess.baselineVolumes[targetChannel]
        end
    end

    if not self.Presets or not self.Presets:HasActivePresets() then return end

    if not isMuteCVar and not isVoiceMuteToggle then
        sess.manualOverrides[targetChannel] = true
    end

    self.Presets:EvaluateAllPresets(targetChannel, isMuteCVar)
end

--- Safely cancels any active hardware recovery tickers and clears gating flags.
-- Use this when a user initiates a manual volume adjustment to give them
-- immediate priority over the automated resilience system.
function VS:CancelHardwareRecovery()
    local sess = self.session
    if sess.recoveryTicker then
        sess.recoveryTicker:Cancel()
        sess.recoveryTicker = nil
    end
    if sess.recoverySafetyTimer then
        sess.recoverySafetyTimer:Cancel()
        sess.recoverySafetyTimer = nil
    end
    sess.isHardwareColdBoot = false
    sess.isRestorePresetRecovery = false

    -- [UI] Ensure the Master slider is unlocked
    if self.SetMasterSliderLocked then
        self:SetMasterSliderLocked(false)
    end
end

--- Centralized hardware recovery logic for sound system restarts.
-- This function handles the "Cold Boot" gate and ensures the volume is correctly
-- restored after a hardware output change (manual or engine-initiated).
-- @param targetVolume number? Optional. The volume to restore (0.0-1.0).
-- @param optionalDeviceName string? Optional. The name of the device being switched to.
-- @param restorePresetState boolean? Reapply the current volume and mute stack after a default-device refresh.
function VS:StartHardwareRecovery(targetVolume, optionalDeviceName, restorePresetState)
    local sess = self.session
    local db = VolumeSlidersMMDB

    -- [ENFORCEMENT LOOP PROTECTION]
    -- On some systems, SetCVar calls can trigger a SOUND_DEVICE_UPDATE event.
    -- Ignore re-entrant device events. A manual selection or an external switch away from
    -- System Default can supersede an active recovery.
    if sess.recoveryTicker then
        local canSupersede = targetVolume ~= nil
            or (sess.isRestorePresetRecovery and not restorePresetState and GetCVar("Sound_OutputDriverIndex") ~= "0")
        if not canSupersede then return end
        self:CancelHardwareRecovery()
    end

    -- [RESILIENCE] Shared cleanup: tear down any pending safety nets before starting.
    if sess.recoverySafetyTimer then sess.recoverySafetyTimer:Cancel(); sess.recoverySafetyTimer = nil end

    -- [GATING] Enable the hardware cold boot flag to ignore engine-initiated CVAR_UPDATEs.
    sess.isHardwareColdBoot = true
    sess.isRestorePresetRecovery = (restorePresetState == true)

    -- [UI] Lock the Master slider and show the "Switching..." indicator.
    if self.SetMasterSliderLocked then
        self:SetMasterSliderLocked(true)
    end

    -- Determine target volume if not provided (handles external switches via Blizzard UI).
    local target = targetVolume
    if not target and not restorePresetState then
        local currentDevice = optionalDeviceName or GetCVar("Sound_OutputDriverName")
        if db.automation.enableDeviceVolumes and db.hardware.deviceVolumes[currentDevice] then
            target = db.hardware.deviceVolumes[currentDevice]
        else
            target = sess.baselineVolumes["Sound_MasterVolume"] or self:GetMasterVolume()
        end
    end

    -- Device memory supplies the new base level beneath active presets.
    -- SyncBaseline would treat this as a slider override and defeat those presets.
    if not restorePresetState and db.automation.enableDeviceVolumes and tonumber(target) then
        sess.baselineVolumes.Sound_MasterVolume = tonumber(target)
        db.automation.persistedBaseline = db.automation.persistedBaseline or {}
        db.automation.persistedBaseline.Sound_MasterVolume = tonumber(target)
    end

    -- Persistent UI and CVar application tracker.
    local function Apply()
        if restorePresetState then
            if GetCVar("Sound_OutputDriverIndex") == "0" then
                self.Presets:EvaluateAllPresets()
            end
            return
        end

        if self.Presets and self.Presets:HasActivePresets() then
            -- Re-evaluate on each tick in case an active boost ends during the switch.
            self.Presets:EvaluateAllPresets()
            return
        end

        sess.isSettingInternal = true
        local targetNum = tonumber(target)
        local currentNum = tonumber(GetCVar("Sound_MasterVolume"))
        if targetNum and (not currentNum or math_abs(currentNum - targetNum) > 1e-4) then
            self:SetInternalAudioCVar("Sound_MasterVolume", targetNum)
        end

        -- Force UI Sync
        if self.sliders and self.sliders["Sound_MasterVolume"] then
            local slider = self.sliders["Sound_MasterVolume"]
            slider.isRefreshing = true
            slider:SetValue(1 - target)
            -- Force the text update even if isSwitching is true to ensure
            -- the UI doesn't get stuck at 100% if the engine wins a race.
            slider.valueText:SetText(self:FormatVolumeValue(target))
            slider.isRefreshing = false
        end
        if self.VolumeSlidersObject then
            self.VolumeSlidersObject.text = self:FormatVolumeValue(target)
        end
        if self.UpdateMiniMapVolumeIcon then
            self:UpdateMiniMapVolumeIcon()
        end
        sess.isSettingInternal = false
    end

    -- [ENFORCEMENT] Aggressively re-apply volume over 2 seconds to overcome engine resets.
    local count = 0
    sess.recoveryTicker = C_Timer.NewTicker(0.5, function()
        count = count + 1
        Apply()
        if count >= 4 then
            self:CancelHardwareRecovery()
            Apply() -- Final sync
        end
    end)

    -- [SAFETY] Fallback timer to ensure the gate is ALWAYS cleared even if error occurs.
    sess.recoverySafetyTimer = C_Timer.NewTimer(5.0, function()
        self:CancelHardwareRecovery()
    end)
end


--- Toggle the master mute state by flipping the Sound_EnableAllSound CVar.
-- Also updates the minimap icon texture and the Master slider's mute checkbox.
function VS:VolumeSliders_ToggleMute()
    local soundEnabled = GetCVar("Sound_EnableAllSound")
    VS:MarkAudioCvarWrite()
    if soundEnabled == "1" then
        SetCVar("Sound_EnableAllSound", 0)
        VS:SyncBaseline("Sound_EnableAllSound", "0")
    else
        SetCVar("Sound_EnableAllSound", 1)
        VS:SyncBaseline("Sound_EnableAllSound", "1")
    end
    VS:UpdateMiniMapVolumeIcon()

    -- UI Sync: Update the checkbox state in the popup frame if visible.
    if VS.sliders and VS.sliders["Sound_MasterVolume"] and VS.sliders["Sound_MasterVolume"].muteCheck then
        local isEnabled = GetCVar("Sound_EnableAllSound") == "1"
        VS.sliders["Sound_MasterVolume"].muteCheck:SetChecked(not isEnabled)
    end
end

-----------------------------------------
-- UI Utility Functions
-----------------------------------------

--- Safely identifies "secret" or protected values introduced in the Midnight (12.x) expansion.
--- Addons cannot directly compare or manipulate these values in an unprotected context.
--- @param value any The value to check.
--- @return boolean True if the value is "secret", false otherwise.
function VS:IsSecret(value)
    if issecretvalue then
        return issecretvalue(value)
    end
    return false
end

--- Disable the HoverBackgroundTemplate that ships with SettingsCheckboxTemplate.
---
--- The template anchors a white overlay texture to $parent.$parent (the
--- grandparent frame), which causes the entire popup background to flash
--- white when the cursor enters any checkbox.  We hide that overlay and
--- clear the enter/leave scripts that toggle it.
---
--- @param check  CheckButton  The checkbox frame to patch.
function VS:DisableCheckboxHoverBackground(check)
    if check.HoverBackground then
        check.HoverBackground:Hide()
        check.HoverBackground:SetParent(nil)
    end
    check:SetScript("OnEnter", nil)
    check:SetScript("OnLeave", nil)
end

--- Set a texture to display a Blizzard atlas rotated 90° clockwise.
---
--- Blizzard's slider atlas assets are designed for horizontal use.  This
--- addon repurposes them for vertical sliders by rotating the texture
--- coordinates.  The function:
---   1. Retrieves the atlas sub-region from the master texture.
---   2. Remaps the four UV corners so the image renders rotated 90° CW.
---   3. Swaps width/height so the rotated piece has the correct dimensions.
---
--- @param tex        Texture   The texture object to modify.
--- @param atlasName  string    Blizzard atlas identifier (e.g., "Minimal_SliderBar_Left").
--- @return boolean   true on success, false if the atlas was not found.
function VS:SetAtlasRotated90CW(tex, atlasName)
    local info = C_Texture.GetAtlasInfo(atlasName)
    if not info then return false end

    -- Atlas sub-region corners in normalized texture-space.
    local L, R = info.leftTexCoord, info.rightTexCoord
    local T, B = info.topTexCoord, info.bottomTexCoord

    -- Apply the atlas texture file, then remap UVs for a 90° CW rotation.
    tex:SetTexture(info.file)
    tex:SetTexCoord(
        L, B,   -- Upper-left  ← original Bottom-left
        R, B,   -- Upper-right ← original Bottom-right
        L, T,   -- Lower-left  ← original Top-left
        R, T    -- Lower-right ← original Top-right
    )

    -- Swap dimensions: original width becomes height and vice-versa.
    tex:SetSize(info.height, info.width)
    return true
end

-------------------------------------------------------------------------------
-- UI Helpers
-------------------------------------------------------------------------------

--- Shared helper to attach a simple tooltip to a frame.
--- @param frame Frame The widget receiving the tooltip.
--- @param text string The tooltip content.
function VS:AddTooltip(frame, text)
    frame:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(text, nil, nil, nil, nil, true)
        GameTooltip:Show()
    end)
    frame:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
end

-----------------------------------------
-- Mouse Action Processors
-----------------------------------------

--- Construct a trigger string based on held modifiers and interaction type.
-- Used to match user inputs against the mouseActions database.
-- @param button? string The mouse button clicked (e.g., "LeftButton").
-- @param delta? number Optional scroll wheel delta.
-- @return string? The trigger string (e.g., "Shift+Scroll") or nil if no input found.
function VS:GetActiveTriggerString(button, delta)
    local isShift = IsShiftKeyDown()
    local isCtrl = IsControlKeyDown()
    local isAlt = IsAltKeyDown()

    local mods = ""
    if isShift and isCtrl and isAlt then mods = "Shift+Ctrl+Alt+"
    elseif isShift and isCtrl then mods = "Shift+Ctrl+"
    elseif isShift and isAlt then mods = "Shift+Alt+"
    elseif isCtrl and isAlt then mods = "Ctrl+Alt+"
    elseif isShift then mods = "Shift+"
    elseif isCtrl then mods = "Ctrl+"
    elseif isAlt then mods = "Alt+"
    end

    if delta then
        return mods .. "Scroll"
    elseif button then
        return mods .. button
    end
    return nil
end

--- Process a mouse interaction on the minimap button.
-- @param triggerStr string The modifier+input string to look up.
-- @param clickedFrame Frame The frame that received the click (to anchor the popup).
-- @param delta? number Optional scroll wheel delta.
-- @return boolean True if an action was found and processed, false otherwise.
function VS:ProcessMinimapAction(triggerStr, clickedFrame, delta)
    local db = VolumeSlidersMMDB
    if not db.minimap.mouseActions then return false end

    for _, action in ipairs(db.minimap.mouseActions) do
        if action.trigger == triggerStr and action.effect then
            local eff = action.effect
            if eff == "TOGGLE_WINDOW" then
                VS.brokerFrame = clickedFrame
                VolumeSliders_ToggleWindow()
            elseif eff == "MUTE_MASTER" then
                VolumeSliders_ToggleMuteMaster()
            elseif eff == "OPEN_SETTINGS" then
                if VS.settingsCategory and VS.settingsCategory.ID then
                    Settings.OpenToCategory(VS.settingsCategory.ID)
                else
                    Settings.OpenToCategory("Volume Sliders")
                end
            elseif eff == "RESET_POSITION" then
                db.layout.customX, db.layout.customY = nil, nil
                VS.brokerFrame = clickedFrame or VS.brokerFrame
                VS:Reposition()
            elseif eff == "TOGGLE_TRIGGERS" then
                db.automation.enableTriggers = not db.automation.enableTriggers
                if VS.Presets and VS.Presets.RefreshEventState then VS.Presets:RefreshEventState() end
                if VS.RefreshAutomationChecks then
                    VS:RefreshAutomationChecks()
                elseif VS.triggerCheck then
                    VS.triggerCheck:SetChecked(db.automation.enableTriggers)
                end
                PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
            elseif eff == "SCROLL_VOLUME" then
                local channel = action.stringTarget or "Sound_MasterVolume"
                local step = action.numStep or 0.05
                if delta then
                    VS:AdjustVolume(delta, step, channel)
                end
            elseif eff == "TOGGLE_PRESET" then
                local idx = tonumber(action.stringTarget)
                if idx and db.automation.presets[idx] then
                    if VS.Presets and VS.Presets.TogglePreset then
                        VS.Presets:TogglePreset(db.automation.presets[idx], idx)
                        PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
                    end
                end
            end
            VS:RefreshMinimapTooltip()
            return true
        end
    end
    return false
end

--- Process a mouse action on a slider widget (excluding scroll).
-- @param triggerStr string The modifier+input string to look up.
-- @return number? The increment step if found, or nil.
function VS:ProcessSliderAction(triggerStr)
    local db = VolumeSlidersMMDB
    if not db.layout.mouseActions or not db.layout.mouseActions.sliders then return nil end

    for _, action in ipairs(db.layout.mouseActions.sliders) do
        if action.trigger == triggerStr and action.effect then
            local eff = action.effect
            if eff == "ADJUST_1" then return 0.01 end
            if eff == "ADJUST_5" then return 0.05 end
            if eff == "ADJUST_10" then return 0.10 end
            if eff == "ADJUST_15" then return 0.15 end
            if eff == "ADJUST_20" then return 0.20 end
            if eff == "ADJUST_25" then return 0.25 end
        end
    end
    return nil
end

--- Process a scroll wheel action on a slider widget.
-- @param triggerStr string The modifier+input string to look up.
-- @return number? The increment step if found, or nil.
function VS:ProcessScrollAction(triggerStr)
    local db = VolumeSlidersMMDB
    if not db.layout.mouseActions or not db.layout.mouseActions.scrollWheel then return nil end

    for _, action in ipairs(db.layout.mouseActions.scrollWheel) do
        if action.trigger == triggerStr and action.effect then
            local eff = action.effect
            if eff == "ADJUST_1" then return 0.01
            elseif eff == "ADJUST_5" then return 0.05
            elseif eff == "ADJUST_10" then return 0.10
            elseif eff == "ADJUST_15" then return 0.15
            elseif eff == "ADJUST_20" then return 0.20
            elseif eff == "ADJUST_25" then return 0.25
            end
        end
    end
    return nil
end

-------------------------------------------------------------------------------
-- Dynamic Tooltip Helper
-------------------------------------------------------------------------------
--- Append descriptive lines to a GameTooltip based on custom mouse action bindings.
-- @param tooltip GameTooltip The tooltip object to append to.
-- @param elementKey "minimap"|"sliders"|"scrollWheel" The component being hovered.
-- @param defaultActions table List of {trigger, effectName} to display if not overridden.
-- @return boolean True if any lines were added, false otherwise.
function VS:AppendActionTooltipLines(tooltip, elementKey, defaultActions)
    local db = VolumeSlidersMMDB
    local customActions = {}
    if elementKey == "minimap" then
        customActions = db.minimap.mouseActions or {}
    elseif elementKey == "sliders" or elementKey == "scrollWheel" then
        customActions = (db.layout.mouseActions and db.layout.mouseActions[elementKey]) or {}
    end
    local overriddenTriggers = {}
    local added = false

    -- Internal helper to map internal effect codes to user-friendly strings.
    local function getEffectName(action, key)
        local eff = action.effect
        
        -- 1. Minimap-Specific Effects
        if key == "minimap" then
            if eff == "TOGGLE_WINDOW" then return "Toggle Slider Window" end
            if eff == "MUTE_MASTER" then return "Toggle Master Mute" end
            if eff == "OPEN_SETTINGS" then return "Open Settings Panel" end
            if eff == "RESET_POSITION" then return "Reset Window Position" end
            if eff == "TOGGLE_TRIGGERS" then return "Toggle Zone Triggers" end
            
            if eff == "TOGGLE_PRESET" then
                local idx = tonumber(action.stringTarget)
                if idx and db.automation.presets and db.automation.presets[idx] then
                    return "Toggle Preset: " .. (db.automation.presets[idx].name or "Unnamed")
                end
            end

            if eff == "SCROLL_VOLUME" then
                local chan = action.stringTarget or "Sound_MasterVolume"
                local step = (action.numStep or 0.05) * 100
                local niceNames = {
                    ["Sound_MasterVolume"] = "Master",
                    ["Sound_SFXVolume"] = "SFX",
                    ["Sound_MusicVolume"] = "Music",
                    ["Sound_AmbienceVolume"] = "Ambience",
                    ["Sound_DialogVolume"] = "Dialog",
                    ["Sound_GameplaySFX"] = "Gameplay",
                    ["Sound_PingVolume"] = "Pings",
                    ["Sound_EncounterWarningsVolume"] = "Warnings"
                }
                return string.format("Adjust %s (%d%%)", niceNames[chan] or "Volume", step)
            end
        end

        -- 2. Layout & Volume Adjustment Effects (shared across components)
        if eff == "ADJUST_1" then return "Change by 1%" end
        if eff == "ADJUST_5" then return "Change by 5%" end
        if eff == "ADJUST_10" then return "Change by 10%" end
        if eff == "ADJUST_15" then return "Change by 15%" end
        if eff == "ADJUST_20" then return "Change by 20%" end
        if eff == "ADJUST_25" then return "Change by 25%" end

        return "Unknown Action"
    end

    -- 1. Print all custom actions and record their triggers to block defaults.
    for _, action in ipairs(customActions) do
        if action.trigger and action.effect then
            tooltip:AddLine(string.format("|cff00ff00%s|r to %s", action.trigger, getEffectName(action, elementKey)))
            overriddenTriggers[action.trigger] = true
            added = true
        end
    end

    -- 2. Print default actions only if their specific trigger was not overridden by a custom one.
    if defaultActions then
        for _, def in ipairs(defaultActions) do
            if not overriddenTriggers[def.trigger] then
                tooltip:AddLine(string.format("|cff00ff00%s|r to %s", def.trigger, def.effectName))
                added = true
            end
        end
    end

    return added
end
