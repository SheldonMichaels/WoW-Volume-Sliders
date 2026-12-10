-------------------------------------------------------------------------------
-- Init.lua
--
-- Addon initialization (PLAYER_LOGIN) and Addon Compartment integration.
--
-- Fires once after the player enters the world, enforces saved-variable
-- defaults, registers the minimap icon, and wires the addon compartment
-- click handler.
--
-- Author:  Sheldon Michaels
-- License: All Rights Reserved (Non-commercial use permitted)
-------------------------------------------------------------------------------

local _, VS = ...

-------------------------------------------------------------------------------
-- Localized Globals
-------------------------------------------------------------------------------
local ipairs    = ipairs
local pairs     = pairs
local tonumber  = tonumber
local type      = type
local GetCVar   = GetCVar
local table_insert = table.insert
local table_remove = table.remove
local table_sort   = table.sort

-----------------------------------------
-- Addon Initialization (PLAYER_LOGIN)
--
-- Fires once, after the player has entered the world and all addons are loaded.
-----------------------------------------
local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("PLAYER_LOGIN")

-------------------------------------------------------------------------------
-- Structural Merge
--
-- Deep-merges missing keys from the VS.DEFAULT_DB blueprint into the active db.
-- Because V2 introduces layered namespaces, this is recursive to ensure
-- tables like `db.layout` or `db.appearance` exist even if new keys are added.
--
-- @param target table The active user database (VolumeSlidersMMDB).
-- @param source table The template defaults (VS.DEFAULT_DB).
-------------------------------------------------------------------------------
local function MergeTable(target, source)
    for k, v in pairs(source) do
        if type(v) == "table" then
            -- If the source value is an array, we treat it as an atomic list.
            -- We do not deep-merge arrays to prevent re-inserting deleted items
            -- or re-shuffling user-defined orders.
            if v[1] ~= nil then
                if target[k] == nil then
                    target[k] = v -- Copy the entire default array
                end
            else
                -- Source is a dictionary (namespaces like 'layout' or 'appearance')
                if type(target[k]) ~= "table" then
                    target[k] = {}
                end
                MergeTable(target[k], v)
            end
        elseif target[k] == nil then
            target[k] = v
        end
    end
end

-------------------------------------------------------------------------------
-- CopyDefaultFooterOrder
--
-- Returns a fresh contiguous array copy of `VS.DEFAULT_FOOTER_ORDER`.
-- Used when migrations or normalization must replace a sparse or invalid list.
--
-- @return table
-------------------------------------------------------------------------------
local function CopyDefaultFooterOrder()
    local out = {}
    for i = 1, #VS.DEFAULT_FOOTER_ORDER do
        out[i] = VS.DEFAULT_FOOTER_ORDER[i]
    end
    return out
end

-------------------------------------------------------------------------------
-- NormalizeFooterOrder
--
-- Repairs `db.layout.footerOrder` after login: sparse tables, gaps before
-- later indices, or unknown keys break `ipairs` consumers (`UpdateFooterLayout`,
-- settings Footer Elements list). This function enforces a contiguous array of
-- valid canonical keys, preserving a fully valid user order when possible.
--
-- @param db table The VolumeSlidersMMDB global table.
-------------------------------------------------------------------------------
local function NormalizeFooterOrder(db)
    if not db or not db.layout then return end
    local order = db.layout.footerOrder
    if type(order) ~= "table" then return end

    local valid = {}
    for _, k in ipairs(VS.DEFAULT_FOOTER_ORDER) do
        valid[k] = true
    end

    local ipairsCount = 0
    for _ in ipairs(order) do
        ipairsCount = ipairsCount + 1
    end

    local numericKeys = {}
    for k, v in pairs(order) do
        if type(k) == "number" and type(v) == "string" and valid[v] then
            table_insert(numericKeys, k)
        end
    end
    table_sort(numericKeys)
    local maxIdx = numericKeys[#numericKeys] or 0

    -- Sparse (e.g. only [6] set) or empty: `ipairs` cannot traverse; canonicalize.
    if ipairsCount == 0 then
        db.layout.footerOrder = CopyDefaultFooterOrder()
        return
    end

    -- Holes before a later index (e.g. keys 1..4 and 6 set, 5 missing): ipairs truncates.
    if maxIdx > ipairsCount then
        db.layout.footerOrder = CopyDefaultFooterOrder()
        return
    end

    local compact = {}
    local seen = {}
    for _, k in ipairs(order) do
        if type(k) == "string" and valid[k] and not seen[k] then
            seen[k] = true
            table_insert(compact, k)
        end
    end

    if #compact == 0 then
        db.layout.footerOrder = CopyDefaultFooterOrder()
        return
    end

    for _, k in ipairs(VS.DEFAULT_FOOTER_ORDER) do
        if not seen[k] then
            seen[k] = true
            table_insert(compact, k)
        end
    end

    db.layout.footerOrder = compact
end

-------------------------------------------------------------------------------
-- V1 -> V2 Schema Migration Engine
--
-- Safely routes legacy flat-hierarchy DB keys (from v1.x-v2.16) into their
-- precise V2 namespaced tables (`db.appearance`, `db.channels`, etc.).
-- Operates strictly backwards-compatibly, deleting legacy keys only after routing.
--
-- @param db table The VolumeSlidersMMDB global table.
-------------------------------------------------------------------------------
local function Migrate_V1_to_V2(db)
    if db.schemaVersion and db.schemaVersion >= 2 then return end

    db.appearance = db.appearance or {}
    db.layout = db.layout or {}
    db.toggles = db.toggles or {}
    db.channels = db.channels or {}
    db.minimap = db.minimap or {}
    db.hardware = db.hardware or {}
    db.automation = db.automation or {}
    db.voice = db.voice or {}

    -- 1. Channels
    local cvarMap = {
        showMaster = "Sound_MasterVolume",
        showSFX = "Sound_SFXVolume",
        showMusic = "Sound_MusicVolume",
        showAmbience = "Sound_AmbienceVolume",
        showDialog = "Sound_DialogVolume",
        showGameplay = "Sound_GameplaySFX",
        showPings = "Sound_PingVolume",
        showWarnings = "Sound_EncounterWarningsVolume",
        showVoiceChat = "Voice_ChatVolume",
        showVoiceDucking = "Voice_ChatDucking",
        showMicVolume = "Voice_MicVolume",
        showMicSensitivity = "Voice_MicSensitivity"
    }
    for oldKey, newKey in pairs(cvarMap) do
        if db[oldKey] ~= nil then
            db.channels[newKey] = db[oldKey]
            db[oldKey] = nil
        end
    end

    -- 2. Toggles
    local tNames = { "showTitle", "showValue", "showHigh", "showUpArrow", "showSlider", "showDownArrow", "showLow", "showMute", "showBackground", "showCharacter", "showOutput", "showPresetsDropdown", "showLfgPop", "showZoneTriggers", "showFishingSplash", "showHelpText", "showMinimapTooltip", "showVoiceMode", "persistentWindow", "isLocked" }
    for _, key in ipairs(tNames) do
        if db[key] ~= nil then
            db.toggles[key] = db[key]
            db[key] = nil
        end
    end

    -- 3. Appearance
    if db.bgColorR ~= nil then
        db.appearance.bgColor = { r = db.bgColorR or 0.05, g = db.bgColorG or 0.05, b = db.bgColorB or 0.05, a = db.bgColorA or 0.95 }
        db.bgColorR, db.bgColorG, db.bgColorB, db.bgColorA = nil, nil, nil, nil
    end
    local aNames = { "knobStyle", "arrowStyle", "titleColor", "valueColor", "highColor", "lowColor", "windowWidth", "windowHeight" }
    for _, key in ipairs(aNames) do
        if db[key] ~= nil then
            db.appearance[key] = db[key]
            db[key] = nil
        end
    end

    -- 4. Layout
    if db.sliderOrder then db.layout.sliderOrder = db.sliderOrder; db.sliderOrder = nil end
    if db.maxFooterCols ~= nil then db.layout.maxFooterCols = db.maxFooterCols; db.maxFooterCols = nil end
    if db.limitFooterCols ~= nil then db.layout.limitFooterCols = db.limitFooterCols; db.limitFooterCols = nil end
    if db.customX ~= nil then db.layout.customX = db.customX; db.customX = nil end
    if db.customY ~= nil then db.layout.customY = db.customY; db.customY = nil end

    -- 5. Minimap
    local mNames = { "minimapPos", "hide", "minimalistMinimap", "bindToMinimap", "minimalistOffsetX", "minimalistOffsetY", "minimapIconLocked", "minimapTooltipOrder" }
    for _, key in ipairs(mNames) do
        if db[key] ~= nil then
            db.minimap[key] = db[key]
            db[key] = nil
        end
    end

    -- 6. Hardware
    if db.deviceVolumes then
        db.hardware.deviceVolumes = db.deviceVolumes
        db.deviceVolumes = nil
    end

    -- 7. Automation
    local autoMap = {
        enableTriggers = "enableTriggers",
        enableFishingVolume = "enableFishingVolume",
        enableLfgVolume = "enableLfgVolume",
        fishingPresetIndex = "fishingPresetIndex",
        lfgPresetIndex = "lfgPresetIndex"
    }
    for old, new in pairs(autoMap) do
        if db[old] ~= nil then db.automation[new] = db[old]; db[old] = nil end
    end

    -- Migrate legacy presets logic cleanly
    if db.enableFishingMaster ~= nil or db.enableFishingSFX ~= nil or db.fishingTargetMaster ~= nil or db.fishingTargetSFX ~= nil then
        db.enableFishingMaster, db.enableFishingSFX = nil, nil
        db.fishingTargetMaster, db.fishingTargetSFX = nil, nil
    end
    if db.enableLfgMaster ~= nil or db.enableLfgSFX ~= nil or db.lfgTargetMaster ~= nil or db.lfgTargetSFX ~= nil then
        db.enableLfgMaster, db.enableLfgSFX = nil, nil
        db.lfgTargetMaster, db.lfgTargetSFX = nil, nil
    end
    if db.triggers then db.triggers = nil end
    if db.mouseActions and db.mouseActions.preset then db.mouseActions.preset = nil end

    -- 8. Voice Mute States
    for k, v in pairs(db) do
        if type(k) == "string" and string.sub(k, 1, 16) == "MuteState_Voice_" then
            db.voice[k] = v
        elseif type(k) == "string" and string.sub(k, 1, 15) == "SavedVol_Voice_" then
            db.voice[k] = v
        end
    end
    
    local keysToDelete = {}
    for k, _ in pairs(db) do
        if type(k) == "string" and (string.sub(k, 1, 10) == "MuteState_" or string.sub(k, 1, 9) == "SavedVol_") then
            table.insert(keysToDelete, k)
        end
    end
    for _, k in ipairs(keysToDelete) do
        db[k] = nil
    end

    -- 9. Purge transient session caches
    db.originalVolumes = nil
    db.originalMutes = nil
    db.layoutDirty = nil

    -- 10. Split mouseActions across valid namespaces
    if db.mouseActions then
        if db.mouseActions.sliders or db.mouseActions.scrollWheel then
            db.layout.mouseActions = {
                sliders = db.mouseActions.sliders or {},
                scrollWheel = db.mouseActions.scrollWheel or {}
            }
        end
        if db.mouseActions.minimap then
            db.minimap.mouseActions = db.mouseActions.minimap or {}
        end
        db.mouseActions = nil
    end

    -- 11. Migrate minimap scroll bindings into unified mouse actions
    if db.minimapScrollBindings or db.minimap.minimapScrollBindings then
        local oldBinds = db.minimap.minimapScrollBindings or db.minimapScrollBindings
        db.minimap.mouseActions = db.minimap.mouseActions or {}
        for mod, chan in pairs(oldBinds) do
            if chan and chan ~= "Disabled" then
                local trig = mod == "None" and "Scroll" or mod .. "+Scroll"
                local exists = false
                for _, a in ipairs(db.minimap.mouseActions) do
                    if a.trigger == trig then exists = true; break end
                end
                if not exists then
                    table.insert(db.minimap.mouseActions, {
                        trigger = trig,
                        effect = "SCROLL_VOLUME",
                        stringTarget = chan,
                        numStep = 0.05
                    })
                end
            end
        end
        db.minimapScrollBindings = nil
        db.minimap.minimapScrollBindings = nil
    end

    if db.minimap.mouseActions then
        for _, action in ipairs(db.minimap.mouseActions) do
            if type(action.effect) == "string" and string.match(action.effect, "^PRESET_") then
                local pIdx = string.match(action.effect, "%d+")
                action.effect = "TOGGLE_PRESET"
                action.stringTarget = tostring(pIdx)
            end
        end
    end

    -- 12. Purge legacy hardcoded deadweight
    db.sliderSpacing = nil
    db.sliderHeight = nil

    -- 13. Update legacy preset ignored channels
    local presetsToUpdate = db.automation.presets or db.presets
    if presetsToUpdate then
        for _, preset in ipairs(presetsToUpdate) do
            preset.ignored = preset.ignored or {}
            if type(preset.ignored) == "table" then
                preset.ignored["Sound_GameplaySFX"] = true
                preset.ignored["Sound_PingVolume"] = true
                preset.ignored["Sound_EncounterWarningsVolume"] = true
            end
        end
    end

    -- 14. Nest presets into automation namespace
    if db.presets then
        db.automation.presets = db.presets
        db.presets = nil
    end

    -- 15. Stamp Schema
    db.schemaVersion = 2
end

-------------------------------------------------------------------------------
-- V2 -> V3 Schema Migration Engine
--
-- Initializes the mathematical 'modes' dictionary for presets introduced in
-- the v3.1.0 "Limiters" update.
--
-- @param db table The VolumeSlidersMMDB global table.
-------------------------------------------------------------------------------
local function Migrate_V2_to_V3(db)
    if db.schemaVersion and db.schemaVersion >= 3 then return end

    local presets = db.automation and db.automation.presets
    if presets then
        for _, preset in ipairs(presets) do
            preset.modes = preset.modes or {}
        end
    end

    db.schemaVersion = 3
end

-------------------------------------------------------------------------------
-- V3 -> V4 Schema Migration Engine
--
-- Initializes the persistedBaseline and lastAppliedState tables to support
-- baseline volume preservation across sessions.
--
-- @param db table The VolumeSlidersMMDB global table.
-------------------------------------------------------------------------------
local function Migrate_V3_to_V4(db)
    if db.schemaVersion and db.schemaVersion >= 4 then return end

    db.automation = db.automation or {}
    db.automation.persistedBaseline = db.automation.persistedBaseline or {}
    db.automation.lastAppliedState = db.automation.lastAppliedState or {}

    -- Initial seeding will happen in the PLAYER_LOGIN event below.
    db.schemaVersion = 4
end

local function Migrate_V4_to_V5(db)
    if db.schemaVersion and db.schemaVersion >= 5 then return end

    db.automation = db.automation or {}
    -- Destroy legacy snapshot state
    if db.automation.manualToggleState ~= nil then
        db.automation.manualToggleState = nil
    end

    -- Setup new session persistence map
    db.automation.activeManualPresets = db.automation.activeManualPresets or {}

    db.schemaVersion = 5
end

-------------------------------------------------------------------------------
-- V5 -> V6 Schema Migration Engine
--
-- Enables per-device volume tracking by default for existing users.
--
-- @param db table The VolumeSlidersMMDB global table.
-------------------------------------------------------------------------------
local function Migrate_V5_to_V6(db)
    if db.schemaVersion and db.schemaVersion >= 6 then return end

    db.automation = db.automation or {}
    if db.automation.enableDeviceVolumes == nil then
        db.automation.enableDeviceVolumes = true
    end

    db.schemaVersion = 6
end

-------------------------------------------------------------------------------
-- V6 -> V7 Schema Migration Engine
--
-- Injects the "showEmoteSounds" toggle into the footerOrder array for existing
-- users. The dictionary-level default is handled by MergeTable.
--
-- @param db table The VolumeSlidersMMDB global table.
-------------------------------------------------------------------------------
local function Migrate_V6_to_V7(db)
    if db.schemaVersion and db.schemaVersion >= 7 then return end

    db.layout = db.layout or {}
    if db.layout.footerOrder == nil then
        db.layout.footerOrder = {}
    end
    local fo = db.layout.footerOrder

    -- Inject "showEmoteSounds" if missing. Avoid `table.insert(t, 6, ...)` on empty or short
    -- lists: Lua leaves a gap so `ipairs` yields no rows (sparse `footerOrder` bug).
    local contiguous = 0
    for _ in ipairs(fo) do
        contiguous = contiguous + 1
    end

    local found = false
    for _, key in ipairs(fo) do
        if key == "showEmoteSounds" then
            found = true
            break
        end
    end

    if not found then
        if contiguous == 0 then
            db.layout.footerOrder = CopyDefaultFooterOrder()
        elseif contiguous >= 5 then
            table_insert(fo, 6, "showEmoteSounds")
        else
            table_insert(fo, "showEmoteSounds")
        end
    end

    db.schemaVersion = 7
end

-------------------------------------------------------------------------------
-- V7 -> V8 Schema Migration Engine
--
-- Adds the `playSampleSound` boolean to the `toggles` namespace and the
-- `sampleSound` property to the `appearance` namespace.
--
-- @param db table The VolumeSlidersMMDB global table.
-------------------------------------------------------------------------------
local function Migrate_V7_to_V8(db)
    if db.schemaVersion and db.schemaVersion >= 8 then return end

    db.toggles = db.toggles or {}
    if db.toggles.playSampleSound == nil then
        db.toggles.playSampleSound = false
    end
    if db.toggles.playSampleSoundMinimap == nil then
        db.toggles.playSampleSoundMinimap = false
    end

    db.appearance = db.appearance or {}
    if db.appearance.sampleSound == nil then
        db.appearance.sampleSound = 856 -- SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON
    end
    if db.appearance.sampleSoundMinimap == nil then
        db.appearance.sampleSoundMinimap = 856 -- SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON
    end

    db.schemaVersion = 8
end

-------------------------------------------------------------------------------
-- V8 -> V9 Schema Migration Engine
--
-- Adds the `volumeDisplayFormat` property to the `appearance` namespace.
--
-- @param db table The VolumeSlidersMMDB global table.
-------------------------------------------------------------------------------
local function Migrate_V8_to_V9(db)
    if db.schemaVersion and db.schemaVersion >= 9 then return end

    db.appearance = db.appearance or {}
    if db.appearance.volumeDisplayFormat == nil then
        db.appearance.volumeDisplayFormat = "percentage"
    end

    db.schemaVersion = 9
end

-------------------------------------------------------------------------------
-- V9 -> V10 Schema Migration Engine
--
-- Injects default values for the new `minimap` customization fields.
--
-- @param db table The VolumeSlidersMMDB global table.
-------------------------------------------------------------------------------
local function Migrate_V9_to_V10(db)
    if db.schemaVersion and db.schemaVersion >= 10 then return end

    db.minimap = db.minimap or {}
    if db.minimap.iconScale == nil then db.minimap.iconScale = 1.0 end
    if db.minimap.iconColor == nil then db.minimap.iconColor = { r = 1, g = 1, b = 1, a = 1 } end
    -- Migrate legacy fadeSpeed to split fade in/out (never shipped, dev-only)
    local legacyFade = db.minimap.fadeSpeed
    db.minimap.fadeSpeed = nil -- Remove legacy key
    if db.minimap.fadeInSpeed == nil then db.minimap.fadeInSpeed = legacyFade or 0.1 end
    if db.minimap.fadeOutSpeed == nil then db.minimap.fadeOutSpeed = legacyFade or 0.5 end
    if db.minimap.minimalistClampMode == nil then db.minimap.minimalistClampMode = false end
    if db.minimap.minimalistAngle == nil then db.minimap.minimalistAngle = 225 end
    if db.minimap.minimalistRadius == nil then db.minimap.minimalistRadius = 10 end
    if db.minimap.useCustomTint == nil then db.minimap.useCustomTint = false end

    db.schemaVersion = 10
end

-------------------------------------------------------------------------------
-- V10 -> V11 Schema Migration Engine
--
-- Normalizes legacy default minimap action trigger "None+Scroll" to "Scroll"
-- so unmodified minimap scroll matches VS:GetActiveTriggerString() output.
--
-- @param db table The VolumeSlidersMMDB global table.
-------------------------------------------------------------------------------
local function Migrate_V10_to_V11(db)
    if db.schemaVersion and db.schemaVersion >= 11 then return end

    db.minimap = db.minimap or {}
    local actions = db.minimap.mouseActions
    if type(actions) == "table" then
        local hasScroll = false
        for _, action in ipairs(actions) do
            -- The runtime skips unfinished bindings that have no effect.
            if type(action) == "table" and action.trigger == "Scroll" and action.effect then
                hasScroll = true
                break
            end
        end

        for i = #actions, 1, -1 do
            local action = actions[i]
            if type(action) == "table" and action.trigger == "None+Scroll" then
                if hasScroll then
                    table_remove(actions, i)
                else
                    action.trigger = "Scroll"
                    hasScroll = true
                end
            end
        end
    end

    db.schemaVersion = 11
end

--- Adds the opt-in system default audio refresh preference.
-- @param db table The VolumeSlidersMMDB global table.
local function Migrate_V11_to_V12(db)
    if db.schemaVersion and db.schemaVersion >= 12 then return end

    db.automation = db.automation or {}
    if db.automation.followSystemDefaultAudio == nil then
        db.automation.followSystemDefaultAudio = false
    end
    db.schemaVersion = 12
end

-------------------------------------------------------------------------------
-- Main Event Handler (PLAYER_LOGIN)
--
-- Orchestrates the addon bootstrap sequence:
-- 1. Schema Migration: Routes legacy keys to V2 structures.
-- 2. Default Restoration: Fills in missing keys from the DEFAULT_DB template.
-- 3. Preset Initialization: Injects a default preset if none exist.
-- 4. Icon Registration: Registers the LibDBIcon minimap button.
-- 5. Sub-Module Init: Triggers initialization for Fishing, LFG, and Presets.
-------------------------------------------------------------------------------
initFrame:SetScript("OnEvent", function(self, event)
    local db = VolumeSlidersMMDB

    -- Apply namespaced structural migration if upgrading from V1
    Migrate_V1_to_V2(db)
    Migrate_V2_to_V3(db)
    Migrate_V3_to_V4(db)
    Migrate_V4_to_V5(db)
    Migrate_V5_to_V6(db)
    Migrate_V6_to_V7(db)
    Migrate_V7_to_V8(db)
    Migrate_V8_to_V9(db)
    Migrate_V9_to_V10(db)
    Migrate_V10_to_V11(db)
    Migrate_V11_to_V12(db)
    
    -- Smart Auto-Detection for Minimalist Minimap Icon
    -- We do this BEFORE MergeTable to ensure detection sets the "Smart Default"
    -- before the template fills in the gaps.
    if db.minimap.minimalistMinimap == nil then
        local useStandardIcon = false
        local mapAddOns = {"SexyMap", "ElvUI", "Leatrix_Plus", "BasicMinimap", "HidingBar", "MBB"}
        for _, addonName in ipairs(mapAddOns) do
            if C_AddOns.IsAddOnLoaded(addonName) then
                useStandardIcon = true
                break
            end
        end
        db.minimap.minimalistMinimap = not useStandardIcon
    end

    -- Merge structural defaults safely
    MergeTable(db, VS.DEFAULT_DB)

    -- Repair sparse/gapped `footerOrder` (V7 migration edge cases and legacy bad data).
    NormalizeFooterOrder(db)

    -- Initialize Unified State Stack Baseline
    -- We capture the user's current volume levels as the "baseline" upon which
    -- presets will be layered. This is done early to ensure subsequent
    -- RefreshEventState calls have a valid baseline to work with.
    for _, channel in ipairs(VS.DEFAULT_CVAR_ORDER) do
        local currentCVar
        if channel == "Voice_ChatVolume" then
            currentCVar = (C_VoiceChat.GetOutputVolume() or 100) / 100
        elseif channel == "Voice_ChatDucking" then
            currentCVar = C_VoiceChat.GetMasterVolumeScale() or 1
        elseif channel == "Voice_MicVolume" then
            currentCVar = (C_VoiceChat.GetInputVolume() or 100) / 100
        elseif channel == "Voice_MicSensitivity" then
            currentCVar = C_VoiceChat.GetVADSensitivity() or 0
        else
            currentCVar = tonumber(GetCVar(channel)) or 1
        end
        
        local persisted = db.automation.persistedBaseline and db.automation.persistedBaseline[channel]
        local lastApplied = db.automation.lastAppliedState and db.automation.lastAppliedState[channel]
        
        if persisted then
            if lastApplied and math.abs(currentCVar - lastApplied) < 0.001 then
                VS.session.baselineVolumes[channel] = persisted
            else
                VS.session.baselineVolumes[channel] = currentCVar
            end
        else
            VS.session.baselineVolumes[channel] = currentCVar
        end

        -- Initialize baseline mutes
        local muteCvar = VS.CHANNEL_MUTE_CVAR[channel]
        if muteCvar then
            local currentMute = GetCVar(muteCvar)
            local persistedMute = db.automation.persistedBaseline and db.automation.persistedBaseline[channel .. "_Mute"]
            local lastAppliedMute = db.automation.lastAppliedState and db.automation.lastAppliedState[channel .. "_Mute"]
            
            if persistedMute ~= nil then
                if lastAppliedMute ~= nil and tostring(currentMute) == tostring(lastAppliedMute) then
                    VS.session.baselineMutes[channel] = tostring(persistedMute)
                else
                    VS.session.baselineMutes[channel] = tostring(currentMute)
                end
            else
                VS.session.baselineMutes[channel] = tostring(currentMute)
            end
        end
    end
    
    -- Capture initial hardware state for re-entrancy-safe recovery gating.
    VS.session.lastOutputDriver = GetCVar("Sound_OutputDriverName")
    
    db.automation.persistedBaseline = db.automation.persistedBaseline or {}

    for _, channel in ipairs(VS.DEFAULT_CVAR_ORDER) do
        db.automation.persistedBaseline[channel] = VS.session.baselineVolumes[channel]
        local muteCvar = VS.CHANNEL_MUTE_CVAR[channel]
        if muteCvar then
            db.automation.persistedBaseline[channel .. "_Mute"] = VS.session.baselineMutes[channel]
        end
    end

    -- Preset Default (must be done post-merge if presets array is empty)
    db.automation.presets = db.automation.presets or {}
    if #db.automation.presets == 0 then
        db.automation.presets = {
            {
                name = "Sunwell Silencer",
                priority = 5,
                zones = {"Isle of Quel'Danas"},
                volumes = { ["Sound_AmbienceVolume"] = 0 },
                ignored = {
                    ["Sound_MasterVolume"] = true,
                    ["Sound_SFXVolume"] = true,
                    ["Sound_MusicVolume"] = true,
                    ["Sound_DialogVolume"] = true,
                    ["Sound_GameplaySFX"] = true,
                    ["Sound_PingVolume"] = true,
                    ["Sound_EncounterWarningsVolume"] = true,
                    ["Voice_ChatVolume"] = true,
                    ["Voice_ChatDucking"] = true,
                    ["Voice_MicVolume"] = true,
                    ["Voice_MicSensitivity"] = true
                },
                mutes = {},
                modes = {},
                showInDropdown = true
            }
        }
    end

    -- Repopulate session state for manual presets
    VS.session.activeRegistry.manual = VS.session.activeRegistry.manual or {}
    if db.automation.activeManualPresets then
        for idx, timestamp in pairs(db.automation.activeManualPresets) do
            local numIdx = tonumber(idx)
            -- Apply "Iron Fist" Rule 10 (Registry Integrity) check
            if db.automation.presets and numIdx and db.automation.presets[numIdx] then
                VS.session.activeRegistry.manual[numIdx] = db.automation.presets[numIdx]
                VS.session.manualActivationTimes[numIdx] = tonumber(timestamp)
            else
                -- Orphaned index, clean it up
                db.automation.activeManualPresets[idx] = nil
            end
        end
    end

    -- Register the minimap icon via LibDBIcon.
    -- V2 SCHEMA REF: We strictly pass db.minimap rather than the global db table.
    -- This securely restricts LibDBIcon from independently polluting our database root.
    VS.LDBIcon:Register("Volume Sliders", VS.VolumeSlidersObject, db.minimap)

    -- LibDBIcon names the minimap button "LibDBIcon10_<name>".
    local minimapButton = _G["LibDBIcon10_Volume Sliders"]
    if minimapButton then
        minimapButton:EnableMouseWheel(true)
        minimapButton:EnableMouse(true)
        minimapButton:RegisterForClicks("AnyUp")

        -- Scroll on the minimap icon to adjust volume.
        VS:HookBrokerScroll(minimapButton)

        -- LibDBIcon intercepts OnClick. To enforce our toggle logic we pre-hook it or handle it in OnMouseUp
        -- After any click on the minimap button, refresh the icon texture
        -- in case the mute state changed.
        minimapButton:HookScript("OnMouseUp", function(self, button)
            VS:HandlePTT_OnMouseUp(button)
            VS:UpdateMiniMapVolumeIcon()
        end)

        minimapButton:HookScript("OnMouseDown", function(self, button)
            VS:HandlePTT_OnMouseDown(button)
        end)

        -- Popup visibility is controlled by PopupFrame's GLOBAL_MOUSE_DOWN handler.
    end
    VS.minimapButton = minimapButton

    -- Update the minimap icon to the correct mute state and pre-create the
    -- options frame so it's ready for instant display.
    VS:InitializeSettings()

    _G.SLASH_VOLUMESLIDERSREFRESH1 = "/vsrefresh"
    SlashCmdList.VOLUMESLIDERSREFRESH = function() VS.Presets:RequestDefaultAudioRefresh() end

    if VS.Presets and VS.Presets.RefreshEventState then
        VS.Presets:RefreshEventState()
    end

    if VS.Fishing and VS.Fishing.Initialize then
        VS.Fishing:Initialize()
    end

    if VS.LFGQueue and VS.LFGQueue.Initialize then
        VS.LFGQueue:Initialize()
    end

    VS:UpdateMiniMapButtonVisibility()

    -- This event only needs to fire once.
    self:UnregisterEvent("PLAYER_LOGIN")
end)

-----------------------------------------
-- Addon Compartment Integration
--
-- The Addon Compartment is the built-in dropdown accessible from the minimap
-- button cluster (added in Dragonflight).  The global function name is
-- declared in the TOC via ## AddonCompartmentFunc.
-----------------------------------------

--- Global click handler for the Addon Compartment entry.
--- Toggles the slider panel visibility.
--- @param _addonName string Ignored.
--- @param menuButtonFrame Frame The frame that was clicked in the compartment.
function VolumeSliders_OnAddonCompartmentClick(_addonName, menuButtonFrame)
    VolumeSliders_ToggleWindow()
end

--- Global handlers for Bindings.xml
--- Global toggler for the main slider window.
-- Pre-creates the frame if it does not exist yet.
function VolumeSliders_ToggleWindow()
    if not VS.container then
        VS:CreateOptionsFrame()
    end
    if VS.container:IsShown() then
        VS.container:Hide()
    else
        VS.container:Show()
        if VS.Reposition then VS:Reposition() end
    end
end

function VolumeSliders_ToggleMuteMaster()
    if VS.VolumeSliders_ToggleMute then
        VS:VolumeSliders_ToggleMute()
    end
end
