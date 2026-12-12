-------------------------------------------------------------------------------
-- Presets.lua
--
-- Logic for Automation Presets (formerly Zone Triggers). Registers for zone
-- change events, evaluates presets by priority, and dynamically adjusts
-- volume levels.
--
-- DESIGN PATTERNS:
-- 1. O(1) Lookup: Zones are mapped to preset IDs in a hash table for speed.
-- 2. Priority Stack: Overlapping presets (e.g. Zone + Fishing) are sorted
--    by user-defined priority before application.
-- 3. Manual Preset Stack: Toggling off reveals the remaining presets and baseline.
--
-- Author: Sheldon Michaels
-- License: All Rights Reserved (Non-commercial use permitted)
-------------------------------------------------------------------------------

local _, VS = ...

-- Expose a central table for preset logic and state
VS.Presets = {}

-------------------------------------------------------------------------------
-- Localized Globals
-------------------------------------------------------------------------------
local GetRealZoneText = GetRealZoneText
local GetSubZoneText = GetSubZoneText
local GetMinimapZoneText = GetMinimapZoneText
local GetCVar = GetCVar
local pairs = pairs
local ipairs = ipairs
local type = type
local table_sort = table.sort
local string_lower = string.lower
local math_max = math.max
local math_min = math.min
local math_abs = math.abs

-------------------------------------------------------------------------------
-- Module State
-------------------------------------------------------------------------------

-- Frame for listening to zone transitions and audio changes.
local DEFAULT_AUDIO_DEBOUNCE = 0.5
local DEFAULT_AUDIO_ECHO_SUPPRESSION = 0.75
local AMBIGUOUS_RESTART_WINDOW = 8.0
local AMBIGUOUS_RESTART_LIMIT = 2
local AMBIGUOUS_LOCKOUT_DURATION = 6.0
-- An ID change can revert before debounce. Confirmed hardware changes and
-- explicit requests must still run when the voice device list disappears.
local refreshPriority = { event = 1, id = 2, hardware = 3, manual = 4 }

local presetFrame = CreateFrame("Frame")
local monitorAudioDevices = false
local pendingRefreshReason
local defaultDeviceTicker
local lastDefaultDeviceID = nil
local lastDriverSignature = nil
local suppressDefaultRefreshUntil = -1
local ambiguousRestartTimes = {}
local ambiguousLockoutUntil = -1
local driverCheckDeadline
local defaultAudioGeneration = 0

local MANAGED_CVARS = {}
if VS.DEFAULT_CVAR_ORDER then
    for _, channel in ipairs(VS.DEFAULT_CVAR_ORDER) do
        if not channel:find("^Voice_") then
            MANAGED_CVARS[channel] = channel
        end
    end
end
if VS.CHANNEL_MUTE_CVAR then
    for channel, muteCvar in pairs(VS.CHANNEL_MUTE_CVAR) do
        MANAGED_CVARS[muteCvar] = channel
    end
end

-- Lookup table for O(1) matching: activeZones[lowerZoneName] = {presetIndex1, presetIndex2, ...}
local activeZones = {}
-- Track active automation states (e.g., "fishing", "lfg").
-- These are set externally by Fishing.lua and LFGQueue.lua.
local activeStates = {}
local lastEvaluationHadActivePresets = false

-- Tracks manually toggled presets for the current session.
-- Registry Structure: VS.session.activeRegistry[type][id] = presetObject
-- Priority: Manual (Layer 2) > Automation (Layer 1) > Baseline (Layer 0)

-------------------------------------------------------------------------------
-- Logic Implementation
-------------------------------------------------------------------------------

--- Sort function for presets based on priority.
--- Lower numbers equal higher priority. Sorting descending (>) pushes
--- highest priority to the end of the array so they are applied last and win.
--- @param a table The first preset object.
--- @param b table The second preset object.
--- @return boolean True if a should sort before b (higher numeric priority value).
local function SortPresetsByPriority(a, b)
    local pA = a.priority or 0
    local pB = b.priority or 0
    return pA > pB
end

--- Get current volume for a channel (Standard CVar or Voice API).
--- Abstract away the difference between standard string-based CVars and Voice API.
--- @param channel string The CVar or Voice API channel string identifier.
--- @return number The current channel volume/ducking level/sensitivity.
local function GetCurrentVolume(channel)
    if channel == "Voice_ChatVolume" then
        return (C_VoiceChat.GetOutputVolume() or 100) / 100
    elseif channel == "Voice_ChatDucking" then
        return C_VoiceChat.GetMasterVolumeScale() or 1
    elseif channel == "Voice_MicVolume" then
        return (C_VoiceChat.GetInputVolume() or 100) / 100
    elseif channel == "Voice_MicSensitivity" then
        return C_VoiceChat.GetVADSensitivity() or 0
    end
    return tonumber(GetCVar(channel)) or 1
end

--- Set volume for a channel (Standard CVar or Voice API).
--- Applies the calculated value back to the World of Warcraft engine.
--- @param channel string The CVar or Voice API channel string identifier.
--- @param volume number The volume/ducking level/sensitivity to set.
local function SetCurrentVolume(channel, volume)
    if channel == "Voice_ChatVolume" then
        C_VoiceChat.SetOutputVolume(volume * 100)
    elseif channel == "Voice_ChatDucking" then
        C_VoiceChat.SetMasterVolumeScale(volume)
    elseif channel == "Voice_MicVolume" then
        C_VoiceChat.SetInputVolume(volume * 100)
    elseif channel == "Voice_MicSensitivity" then
        C_VoiceChat.SetVADSensitivity(volume)
    else
        VS:SetInternalAudioCVar(channel, volume)
    end
end

--- Refresh the popup and broker after a stack change or a single external edit.
local function RefreshUI(editedChannel, muteEdited)
    -- A baseline edit cannot change the active preset list or another channel.
    if editedChannel then
        local slider = VS.sliders and VS.sliders[editedChannel]
        if slider and slider.RefreshValue then slider:RefreshValue() end
        if slider and slider.RefreshMute then slider:RefreshMute() end
        if editedChannel ~= "Sound_MasterVolume" then return end
    end
    if not editedChannel and VS.sliders then
        for _, slider in pairs(VS.sliders) do
            if slider.RefreshValue then slider:RefreshValue() end
            if slider.RefreshMute then slider:RefreshMute() end
        end
    end
    if VS.VolumeSlidersObject then
        VS.VolumeSlidersObject.text = VS:GetVolumeText()
    end
    if (not editedChannel or muteEdited) and VS.UpdateMiniMapVolumeIcon then
        VS:UpdateMiniMapVolumeIcon()
    end
    if not editedChannel and VS.RefreshPopupLabel then
        VS:RefreshPopupLabel()
    end
end

--- Registers an active preset in the session stack and triggers evaluation.
-- @param registryType string The category of preset ("zone", "lfg", "fishing", "manual").
-- @param id string|number Unique identifier for the instance (e.g. preset index).
-- @param presetObj table|nil The preset data, or nil to unregister.
function VS.Presets:RegisterActivePreset(registryType, id, presetObj)
    local sess = VS.session
    sess.activeRegistry[registryType] = sess.activeRegistry[registryType] or {}
    sess.activeRegistry[registryType][id] = presetObj
    
    -- Invalidate the label cache
    sess.presetRegistryVersion = (sess.presetRegistryVersion or 0) + 1
    
    self:EvaluateAllPresets()
end

--- Checks the live registry, including manual toggles and temporary boosts.
-- @return boolean
function VS.Presets:HasActivePresets()
    for _, entries in pairs(VS.session.activeRegistry) do
        if next(entries) then return true end
    end
    return false
end

--- Calculates the target volume state and applies it to CVars.
-- @param editedChannel string? Restrict a baseline edit to its channel. Registry changes use all channels.
-- @param muteEdited boolean? A Master mute edit also changes the minimap icon.
function VS.Presets:EvaluateAllPresets(editedChannel, muteEdited)
    if VS.session.isSettingInternal then return end
    VS.session.isSettingInternal = true

    local sess = VS.session
    local db = VolumeSlidersMMDB
    
    -- Check if registry is empty -> Wipe Manual Overrides (The Kill-Switch)
    local anyActive = self:HasActivePresets()
    lastEvaluationHadActivePresets = anyActive

    if not anyActive then
        for k in pairs(sess.manualOverrides) do sess.manualOverrides[k] = nil end
    end

    -- 1. Initialize target state from Baseline (User's last intended setting)
    local channels = editedChannel and {editedChannel} or VS.DEFAULT_CVAR_ORDER
    local targetState = {}
    local targetMutes = {}
    for _, channel in ipairs(channels) do
        targetState[channel] = sess.baselineVolumes[channel] or 1
        targetMutes[channel] = sess.baselineMutes[channel] or "1"
    end

    -- 2. Flatten and Sort active presets
    local presetsToApply = {}
    
    -- Layer 1: Automation (Zones, Fishing, LFG)
    local automationTypes = { "zone", "fishing", "lfg" }
    for _, t in ipairs(automationTypes) do
        if sess.activeRegistry[t] then
            for idx, preset in pairs(sess.activeRegistry[t]) do
                table.insert(presetsToApply, { preset = preset, type = t, idx = idx })
            end
        end
    end
    table_sort(presetsToApply, function(a, b)
        return SortPresetsByPriority(a.preset, b.preset)
    end)

    -- Layer 2: Manual Toggles (Always Highest Priority)
    local manualWrappers = {}
    if sess.activeRegistry["manual"] then
        for idx, preset in pairs(sess.activeRegistry["manual"]) do
            table.insert(manualWrappers, { preset = preset, type = "manual", idx = idx })
        end
    end
    -- Sorting manual toggles relative to each other (Rule 5: Newest Wins)
    table_sort(manualWrappers, function(a, b)
        local timeA = sess.manualActivationTimes[a.idx] or 0
        local timeB = sess.manualActivationTimes[b.idx] or 0
        return timeA < timeB
    end)
    for _, wrapper in ipairs(manualWrappers) do
        table.insert(presetsToApply, wrapper)
    end

    -- 3. Layer volumes and mutes independently over baseline.
    for _, wrapper in ipairs(presetsToApply) do
        local preset = wrapper.preset
        local isTransient = (wrapper.type == "fishing" or wrapper.type == "lfg")
        for channel, presetVal in pairs(preset.volumes) do
            if (not editedChannel or channel == editedChannel) and (not preset.ignored or not preset.ignored[channel]) then
                -- Rule 4: Fishing and LFG bypass slider overrides.
                if not sess.manualOverrides[channel] or isTransient then
                    local mode = preset.modes and preset.modes[channel] or "absolute"
                    local currentVal = targetState[channel]

                    if mode == "floor" then
                        targetState[channel] = math_max(currentVal, presetVal)
                    elseif mode == "ceiling" then
                        targetState[channel] = math_min(currentVal, presetVal)
                    else
                        -- Default: absolute overwrite
                        targetState[channel] = presetVal
                    end
                end

                if preset.mutes and preset.mutes[channel] then
                    targetMutes[channel] = "0"
                elseif wrapper.type == "manual" then
                    -- Rule 1: Clear lower preset mutes while respecting any user mute set since the toggle.
                    targetMutes[channel] = sess.baselineMutes[channel] or "1"
                end
            end
        end
    end

    -- 4. Apply calculated state to the Game Environment
    db.automation.lastAppliedState = db.automation.lastAppliedState or {}
    for _, channel in ipairs(channels) do
        local finalVol = targetState[channel]
        local current = GetCurrentVolume(channel)

        -- Handle Muting (CVars only, Voice is handled via Soft-Mute in UI/DB)
        local muteCvar = VS.CHANNEL_MUTE_CVAR[channel]
        if muteCvar then
            local targetMuteValue = targetMutes[channel]
            local currentMute = GetCVar(muteCvar)
            
            if currentMute ~= targetMuteValue then
                VS:SetInternalAudioCVar(muteCvar, targetMuteValue)
            end
        end
        
        -- Special Handling for Voice Channels: Integrate with Soft-Mute logic.
        if channel:find("^Voice_") then
            -- If user has soft-muted this channel in the UI, we overwrite the preset volume with 0
            if db.voice and db.voice["MuteState_"..channel] then
                finalVol = 0
            end
        end

        if math_abs(current - finalVol) > 1e-4 then
            SetCurrentVolume(channel, finalVol)
        end
        
        db.automation.lastAppliedState[channel] = finalVol
        if muteCvar then
            db.automation.lastAppliedState[channel .. "_Mute"] = GetCVar(muteCvar)
        end
    end

    VS.session.isSettingInternal = false
    RefreshUI(editedChannel, muteEdited)
end

--- Toggles a preset on or off (refactored for Unified State Stack).
-- @param preset table The preset object.
-- @param presetIndex number The index in db.automation.presets.
-- @return boolean True if triggered on, false if off.
function VS.Presets:TogglePreset(preset, presetIndex)
    if not preset then return false end
    
    local sess = VS.session
    local db = VolumeSlidersMMDB
    local isActive = sess.activeRegistry["manual"] and sess.activeRegistry["manual"][presetIndex]
    
    if isActive then
        -- Toggle OFF
        self:RegisterActivePreset("manual", presetIndex, nil)
        sess.manualActivationTimes[presetIndex] = nil
        if db.automation.activeManualPresets then
            -- Login accepts legacy string indices as well as numeric indices.
            for savedIndex in pairs(db.automation.activeManualPresets) do
                if tonumber(savedIndex) == presetIndex then
                    db.automation.activeManualPresets[savedIndex] = nil
                end
            end
        end
        return false
    else
        -- Toggle ON (Rule 1: Iron Fist)
        for channel, _ in pairs(preset.volumes) do
            if not preset.ignored or not preset.ignored[channel] then
                sess.manualOverrides[channel] = nil
                
                -- Decoupled Mutes: Unmute if it's not explicitly muted by the preset
                local shouldMute = preset.mutes and preset.mutes[channel]
                if not shouldMute then
                    local muteCvar = VS.CHANNEL_MUTE_CVAR[channel]
                    if muteCvar then
                        sess.baselineMutes[channel] = "1"
                        db.automation = db.automation or {}
                        db.automation.persistedBaseline = db.automation.persistedBaseline or {}
                        db.automation.persistedBaseline[channel .. "_Mute"] = "1"
                    end
                    if channel:find("^Voice_") then
                        db.voice = db.voice or {}
                        db.voice["MuteState_"..channel] = nil
                    end
                end
            end
        end

        -- GetTime can be lower after a reboot or identical for two clicks in one frame.
        local activationTime = GetTime()
        for _, activeTime in pairs(sess.manualActivationTimes) do
            activationTime = math_max(activationTime, activeTime + 0.001)
        end
        sess.manualActivationTimes[presetIndex] = activationTime
        db.automation.activeManualPresets = db.automation.activeManualPresets or {}
        db.automation.activeManualPresets[presetIndex] = activationTime

        self:RegisterActivePreset("manual", presetIndex, preset)
        return true
    end
end

--- Event handler for all registered zone/login events.
-- Matches current location and active states to the registry.
local function OnPresetEvent()
    local db = VolumeSlidersMMDB
    local presets = db.automation.presets
    -- Deleting the final preset still requires an evaluation to restore the baseline.
    if not presets or (#presets == 0 and not lastEvaluationHadActivePresets) then return end
    
    -- Clear current zone/auto registration in session to recalculate
    local sess = VS.session
    local oldZoneRegistry = sess.activeRegistry.zone or {}

    sess.activeRegistry["zone"] = {}
    sess.activeRegistry["fishing"] = {}
    sess.activeRegistry["lfg"] = {}

    -- 2. Check Area/Zone Triggers
    if db.automation.enableTriggers then
        local realZone, subZone, miniZone = GetRealZoneText(), GetSubZoneText(), GetMinimapZoneText()

        -- Check raw zone values before any string operations on Midnight (12.x).
        if not (VS:IsSecret(realZone) or VS:IsSecret(subZone) or VS:IsSecret(miniZone)) then
            local function AddZoneMatches(zoneStr)
                local ids = activeZones[string_lower(zoneStr or "")]
                if ids then
                    for _, id in ipairs(ids) do
                        if presets[id] then
                            sess.activeRegistry["zone"][id] = presets[id]
                        end
                    end
                end
            end
            AddZoneMatches(realZone)
            AddZoneMatches(subZone)
            AddZoneMatches(miniZone)
        end
        
        -- Rule 2 (Zone Bleed): Clear overrides if a zone preset newly activates
        for idx, preset in pairs(sess.activeRegistry["zone"]) do
            if not oldZoneRegistry[idx] then
                for channel, _ in pairs(preset.volumes) do
                    if not preset.ignored or not preset.ignored[channel] then
                        sess.manualOverrides[channel] = nil
                    end
                end
            end
        end
    end

    -- 3. Check Fishing Automation
    if db.automation.enableFishingVolume and activeStates["fishing"] then
        local fIdx = db.automation.fishingPresetIndex
        if presets[fIdx] then
            sess.activeRegistry["fishing"][fIdx] = presets[fIdx]
        end
    end

    -- 4. Check LFG Automation
    if db.automation.enableLfgVolume and activeStates["lfg"] then
        local lIdx = db.automation.lfgPresetIndex
        if presets[lIdx] then
            sess.activeRegistry["lfg"][lIdx] = presets[lIdx]
        end
    end

    -- Invalidate the label cache before evaluation refreshes the popup.
    sess.presetRegistryVersion = (sess.presetRegistryVersion or 0) + 1
    VS.Presets:EvaluateAllPresets()
end

local function CanRefreshDefaultAudio()
    return VolumeSlidersMMDB.automation.followSystemDefaultAudio == true
        and GetCVar("Sound_OutputDriverIndex") == "0"
end

--- Returns the active OS default output device ID reported by Voice Chat, or nil if unavailable.
local function GetSystemDefaultOutputDeviceID()
    if not C_VoiceChat or not C_VoiceChat.GetAvailableOutputDevices then
        return nil
    end

    local devices = C_VoiceChat.GetAvailableOutputDevices()
    if type(devices) ~= "table" then
        return nil
    end

    for _, device in ipairs(devices) do
        if type(device) == "table" and device.isSystemDefault and device.deviceID ~= nil and device.deviceID ~= "" then
            return device.deviceID
        end
    end

    return nil
end

--- Builds a snapshot string of WoW's output driver list to detect added/removed audio devices.
local function GetOutputDriverSignature()
    if not Sound_GameSystem_GetNumOutputDrivers or not Sound_GameSystem_GetOutputDriverNameByIndex then
        return nil
    end

    local count = Sound_GameSystem_GetNumOutputDrivers() or 0
    local names = {}
    for i = 0, count - 1 do
        names[#names + 1] = tostring(Sound_GameSystem_GetOutputDriverNameByIndex(i) or "")
    end
    return table.concat(names, "\n")
end

local function PruneAmbiguousRestarts(now)
    local cutoff = now - AMBIGUOUS_RESTART_WINDOW
    local writeIdx = 1
    for i = 1, #ambiguousRestartTimes do
        if ambiguousRestartTimes[i] >= cutoff then
            ambiguousRestartTimes[writeIdx] = ambiguousRestartTimes[i]
            writeIdx = writeIdx + 1
        end
    end
    for i = writeIdx, #ambiguousRestartTimes do
        ambiguousRestartTimes[i] = nil
    end
end

local function CanAllowAmbiguousRefresh(now)
    if now < ambiguousLockoutUntil then
        return false
    end
    PruneAmbiguousRestarts(now)
    if #ambiguousRestartTimes >= AMBIGUOUS_RESTART_LIMIT then
        ambiguousLockoutUntil = now + AMBIGUOUS_LOCKOUT_DURATION
        for i = 1, #ambiguousRestartTimes do
            ambiguousRestartTimes[i] = nil
        end
        return false
    end
    return true
end

local function RefreshDefaultAudio(generation)
    if generation ~= defaultAudioGeneration then return end

    if not CanRefreshDefaultAudio() then
        pendingRefreshReason = nil
        return
    end

    local currentDefaultID = GetSystemDefaultOutputDeviceID()
    -- An ID-only request needs a changed device that is still visible after debounce.
    if pendingRefreshReason == "id" and (not currentDefaultID or currentDefaultID == lastDefaultDeviceID) then
        pendingRefreshReason = nil
        return
    end

    -- Let a cinematic or an existing device recovery finish before restarting audio.
    if (_G.CinematicFrame and _G.CinematicFrame:IsShown())
        or (_G.MovieFrame and _G.MovieFrame:IsShown())
        or VS.session.isHardwareColdBoot then
        C_Timer.After(DEFAULT_AUDIO_DEBOUNCE, function() RefreshDefaultAudio(generation) end)
        return
    end

    local now = GetTime()
    if pendingRefreshReason == "event" then
        if not CanAllowAmbiguousRefresh(now) then
            pendingRefreshReason = nil
            return
        end
        ambiguousRestartTimes[#ambiguousRestartTimes + 1] = now
    end

    -- Record state and start the immediate echo-suppression window before restarting so
    -- synchronous or near-immediate echoes from Sound_GameSystem_RestartSoundSystem() do not loop.
    lastDefaultDeviceID = currentDefaultID
    lastDriverSignature = GetOutputDriverSignature()
    suppressDefaultRefreshUntil = now + DEFAULT_AUDIO_ECHO_SUPPRESSION
    pendingRefreshReason = nil

    -- Protect baseline volumes before the restart can emit CVar updates.
    VS:StartHardwareRecovery(nil, nil, true)
    Sound_GameSystem_RestartSoundSystem()
end

local function ScheduleDefaultAudioRefresh(reason)
    if not CanRefreshDefaultAudio() then
        return
    end
    if pendingRefreshReason then
        if refreshPriority[reason] > refreshPriority[pendingRefreshReason] then
            pendingRefreshReason = reason
        end
        return
    end
    if reason == "event" and not CanAllowAmbiguousRefresh(GetTime()) then
        return
    end
    local generation = defaultAudioGeneration
    pendingRefreshReason = reason
    C_Timer.After(DEFAULT_AUDIO_DEBOUNCE, function() RefreshDefaultAudio(generation) end)
end

--- Detects a changed default device ID even when no device event accompanies it.
-- Keep the last usable reading across gaps until a restart or explicit device selection.
local function CheckDefaultDeviceID()
    if not CanRefreshDefaultAudio() then
        lastDefaultDeviceID = nil
        return
    end
    local deviceID = GetSystemDefaultOutputDeviceID()
    if not deviceID then return end
    if lastDefaultDeviceID and deviceID ~= lastDefaultDeviceID then
        ScheduleDefaultAudioRefresh("id")
    else
        lastDefaultDeviceID = deviceID
    end
end

--- Requests the same guarded audio recovery when WoW cannot identify a default change.
function VS.Presets:RequestDefaultAudioRefresh()
    if not CanRefreshDefaultAudio() then
        print("Volume Sliders: Select System Default in WoW audio settings and enable Follow System Default Audio under Automation.")
        return
    end
    ScheduleDefaultAudioRefresh("manual")
end

--- Recheck the first driver-list change seen during this restart's cooldown.
-- Multiple plug/unplug notifications can describe one switch or cancel each other.
local function RecheckDriversAfterCooldown(previousSignature, now)
    local deadline = suppressDefaultRefreshUntil
    if driverCheckDeadline == deadline then return end
    driverCheckDeadline = deadline
    local generation = defaultAudioGeneration
    C_Timer.After(deadline - now, function()
        if generation ~= defaultAudioGeneration or deadline ~= suppressDefaultRefreshUntil then return end
        driverCheckDeadline = nil
        if not CanRefreshDefaultAudio() then return end
        local signature = GetOutputDriverSignature()
        if signature and signature ~= previousSignature then
            ScheduleDefaultAudioRefresh("hardware")
        end
    end)
end

presetFrame:SetScript("OnEvent", function(self, event, name, value)
    if event == "CVAR_UPDATE" then
        if name == "Sound_OutputDriverName" and monitorAudioDevices then
            -- Global Resistance: Hardware switch detected from Blizzard UI or elsewhere.
            VS:StartHardwareRecovery()
        elseif MANAGED_CVARS[name] and not VS.session.isSettingInternal and not VS.session.isHardwareColdBoot then
            local updatedValue = tonumber(value)
            -- A notification may describe a superseded value or arrive after an internal write ends.
            if updatedValue == nil or updatedValue ~= tonumber(GetCVar(name))
                or updatedValue == VS.session.internalAudioCVarValues[name] then
                return
            end
            VS:SyncBaseline(name, updatedValue)
            -- Active presets refresh during evaluation. The broker already handles idle Master volume.
            if name ~= "Sound_MasterVolume" and not VS.Presets:HasActivePresets() then
                local channel = MANAGED_CVARS[name]
                RefreshUI(channel, channel ~= name)
            end
        end
    elseif event == "SOUND_DEVICE_UPDATE" then
        -- [RESILIENCE] Hardware switch/unplug detected from game engine.
        -- Only trigger volume recovery if the output driver has actually changed to avoid
        -- self-triggering loops on systems where SetCVar fires this event.
        local currentDriver = GetCVar("Sound_OutputDriverName")
        local currentSignature = GetOutputDriverSignature()
        local previousSignature = lastDriverSignature
        local signatureChanged = currentSignature ~= nil and previousSignature ~= nil and currentSignature ~= previousSignature
        lastDriverSignature = currentSignature or lastDriverSignature

        if currentDriver ~= VS.session.lastOutputDriver then
            VS.session.lastOutputDriver = currentDriver
            VS:StartHardwareRecovery()
        elseif CanRefreshDefaultAudio() then
            local now = GetTime()
            local recentUserWrite = VS.session.lastAudioCvarWriteAt and (now - VS.session.lastAudioCvarWriteAt) < 0.5
            -- During echo suppression only a distinct driver list warrants a deferred check.
            if now < suppressDefaultRefreshUntil then
                if signatureChanged then RecheckDriversAfterCooldown(previousSignature, now) end
            elseif signatureChanged or (not VS.session.isSettingInternal and not recentUserWrite) then
                ScheduleDefaultAudioRefresh(signatureChanged and "hardware" or "event")
            end
        end
    elseif event == "VOICE_CHAT_OUTPUT_DEVICES_UPDATED" or event == "VOICE_CHAT_ACTIVE_OUTPUT_DEVICE_UPDATED" then
        local currentDefaultID = GetSystemDefaultOutputDeviceID()
        if not CanRefreshDefaultAudio() then
            if currentDefaultID and not pendingRefreshReason then
                lastDefaultDeviceID = currentDefaultID
            end
            return
        end

        local idChanged = currentDefaultID ~= nil and lastDefaultDeviceID ~= nil and currentDefaultID ~= lastDefaultDeviceID
        if idChanged or GetTime() >= suppressDefaultRefreshUntil then
            ScheduleDefaultAudioRefresh(idChanged and "id" or "event")
        end
    else
        OnPresetEvent()
    end
end)

-------------------------------------------------------------------------------
-- Public API
-------------------------------------------------------------------------------

--- Returns a comma-separated string of currently active presets.
function VS.Presets:GetActiveTriggersString()
    local sess = VS.session
    local matchedNames = {}
    
    for _, presets in pairs(sess.activeRegistry) do
        for _, preset in pairs(presets) do
            if preset and preset.name then
                table.insert(matchedNames, preset.name)
            end
        end
    end

    if #matchedNames > 0 then
        return table.concat(matchedNames, ", ")
    end
    return "None"
end

--- Returns the text to be displayed on the preset dropdown button.
-- Dynamically switches to "X Presets Active" if the combined text is too long.
function VS.Presets:GetActivePresetsButtonText()
    local sess = VS.session
    local matchedNames = {}
    local currentVersion = sess.presetRegistryVersion or 0
    
    -- Cache lookup: If the registry hasn't changed, reuse the previous results
    if sess.lastLabelVersion == currentVersion and sess.cachedCombinedString then
        matchedNames = sess.cachedPresetNames or {}
    else
        for _, presets in pairs(sess.activeRegistry) do
            for _, preset in pairs(presets) do
                if preset and preset.name then
                    table.insert(matchedNames, preset.name)
                end
            end
        end
        
        -- Sort names for deterministic label output
        table.sort(matchedNames)
        
        sess.cachedPresetNames = matchedNames
        sess.cachedCombinedString = table.concat(matchedNames, ", ")
        sess.lastLabelVersion = currentVersion
    end

    local count = #matchedNames
    if count == 0 then
        return "Presets"
    elseif count == 1 then
        return matchedNames[1]
    end
    -- Use cached string
    local combined = sess.cachedCombinedString
    
    -- Measure if we have the UI element to test against
    if VS.presetDropdown and VS.presetDropdown.Text then
        local dropdownWidth = VS.presetDropdown:GetWidth()
        if dropdownWidth > 0 then
            -- We leave some padding (e.g. 26px) for the button visuals
            local maxWidth = dropdownWidth - 26
            
            -- Use an unconstrained font string to measure the true width of the text
            -- If we measure against the main Text, GetStringWidth() will just return the bounded width in WoW.
            if not VS.presetMeasureString then
                VS.presetMeasureString = VS.presetDropdown:CreateFontString(nil, "BACKGROUND", "GameFontHighlight")
                VS.presetMeasureString:Hide() -- Keep it hidden, we only use it for math
            end
            
            VS.presetMeasureString:SetText(combined)
            if VS.presetMeasureString:GetStringWidth() > maxWidth then
                return string.format("%d Presets Active", count)
            end
            
            -- If we successfully measured and it fits, return it and skip the fallback limit
            return combined
        end
    end

    -- Fallback/Safety: If it's just too many characters and we can't measure yet
    if #combined > 32 then
        return string.format("%d Presets Active", count)
    end

    return combined
end

--- Toggles an automation state (like "fishing" or "lfg") on or off.
-- Triggers a re-evaluation of all presets.
-- @param stateName string The internal key for the state (e.g. "fishing").
-- @param isActive boolean Whether the state is now engaged.
function VS.Presets:SetStateActive(stateName, isActive)
    activeStates[stateName] = isActive
    self:RefreshEventState()
end

--- Rebuilds the O(1) zone lookup table and registers/unregisters events based
-- on load-on-demand principles to guarantee zero CPU drag when idle.
function VS.Presets:RefreshEventState()
    local db = VolumeSlidersMMDB

    -- Ensure required tables exist
    db.automation.presets = db.automation.presets or {}

    -- Wipe lookup
    for k in pairs(activeZones) do activeZones[k] = nil end

    -- Check if automation is enabled AND if there are any presets that ACTUALLY have zones defined
    local hasZonePresets = false
    if db.automation.presets and #db.automation.presets > 0 then
        for _, preset in ipairs(db.automation.presets) do
            if preset.zones and #preset.zones > 0 then
                hasZonePresets = true
                break
            end
        end
    end

    -- Automation is "active" if zones are being monitored OR if an automation state is triggered
    local anyActiveStates = false
    for _, active in pairs(activeStates) do
        if active then anyActiveStates = true; break end
    end

    local monitorZones = db.automation.enableTriggers and (hasZonePresets or anyActiveStates)
    if monitorZones then
        -- If zone triggers are enabled, build map for presets with zones.
        for i, preset in ipairs(db.automation.presets) do
            if preset.zones and type(preset.zones) == "table" and #preset.zones > 0 then
                for _, z in ipairs(preset.zones) do
                    local lowerZ = string_lower(z)
                    if not activeZones[lowerZ] then
                        activeZones[lowerZ] = {}
                    end
                    table.insert(activeZones[lowerZ], i)
                end
            end
        end

        -- Register events
        presetFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
        presetFrame:RegisterEvent("ZONE_CHANGED")
        presetFrame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
        presetFrame:RegisterEvent("ZONE_CHANGED_INDOORS")
    else
        -- No zone monitoring is needed.
        presetFrame:UnregisterEvent("PLAYER_ENTERING_WORLD")
        presetFrame:UnregisterEvent("ZONE_CHANGED")
        presetFrame:UnregisterEvent("ZONE_CHANGED_NEW_AREA")
        presetFrame:UnregisterEvent("ZONE_CHANGED_INDOORS")
    end

    -- Blizzard volume and mute edits update the baseline even while automation is idle.
    presetFrame:RegisterEvent("CVAR_UPDATE")
    monitorAudioDevices = monitorZones or anyActiveStates or db.automation.followSystemDefaultAudio
    if monitorAudioDevices then
        presetFrame:RegisterEvent("SOUND_DEVICE_UPDATE")
    else
        presetFrame:UnregisterEvent("SOUND_DEVICE_UPDATE")
    end

    if db.automation.followSystemDefaultAudio then
        -- Enable default-device refresh even without zone triggers or presets.
        if VS.session.lastOutputDriver == nil then
            VS.session.lastOutputDriver = GetCVar("Sound_OutputDriverName")
        end
        if not lastDefaultDeviceID then
            lastDefaultDeviceID = GetSystemDefaultOutputDeviceID()
        end
        if not lastDriverSignature then
            lastDriverSignature = GetOutputDriverSignature()
        end
        if not defaultDeviceTicker then
            defaultDeviceTicker = C_Timer.NewTicker(3, CheckDefaultDeviceID)
        end
        presetFrame:RegisterEvent("VOICE_CHAT_OUTPUT_DEVICES_UPDATED")
        presetFrame:RegisterEvent("VOICE_CHAT_ACTIVE_OUTPUT_DEVICE_UPDATED")
    else
        defaultAudioGeneration = defaultAudioGeneration + 1
        pendingRefreshReason = nil
        if defaultDeviceTicker then
            defaultDeviceTicker:Cancel()
            defaultDeviceTicker = nil
        end
        lastDefaultDeviceID = nil
        lastDriverSignature = nil
        driverCheckDeadline = nil
        if not VS.session.isHardwareColdBoot then
            suppressDefaultRefreshUntil = -1
        end
        for i = 1, #ambiguousRestartTimes do
            ambiguousRestartTimes[i] = nil
        end
        ambiguousLockoutUntil = -1
        presetFrame:UnregisterEvent("VOICE_CHAT_OUTPUT_DEVICES_UPDATED")
        presetFrame:UnregisterEvent("VOICE_CHAT_ACTIVE_OUTPUT_DEVICE_UPDATED")
    end

    -- Evaluate immediately
    OnPresetEvent()
end
