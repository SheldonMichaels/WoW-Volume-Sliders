-------------------------------------------------------------------------------
-- spec/PresetShifting_spec.lua
-- Verifies preset saves and index shifts through the real settings handlers.
-------------------------------------------------------------------------------

local assert = require("luassert")
require("spec.setup")

describe("Preset shifting integration", function()
    local master = "Sound_MasterVolume"
    local VS, db, automation, presetFrame
    local previousMaster, previousMute
    local previousRealZone, previousSubZone, previousMinimapZone

    local function loadFrameModule(name, addonTable)
        local createFrame = _G.CreateFrame
        local frame
        _G.CreateFrame = function(...)
            frame = createFrame(...)
            return frame
        end
        loadfile("VolumeSliders/" .. name .. ".lua")("VolumeSliders", addonTable)
        _G.CreateFrame = createFrame
        return frame
    end

    local function loadPresetEngine()
        local addonName, addonTable = CreateAddonContext()
        loadfile("VolumeSliders/Core.lua")(addonName, addonTable)
        return addonTable, loadFrameModule("Presets", addonTable)
    end

    local function restoreAtLogin()
        local fresh = loadPresetEngine()
        fresh.InitializeSettings = function() end
        fresh.LDBIcon = LibStub("LibDBIcon-1.0")

        local loginFrame = loadFrameModule("Init", fresh)
        loginFrame:GetScript("OnEvent")(loginFrame, "PLAYER_LOGIN")
        return fresh
    end

    local function selectPreset(index)
        VS.automationPresetDropdown:SelectMenuButton(index + 1) -- first item is "Create New Preset"
    end

    local function click(button)
        button:GetScript("OnClick")(button)
    end

    local function setMaster(value)
        local slider = _G.VSPresetSliderMaster
        slider:GetScript("OnValueChanged")(slider, 1 - value)
    end

    local function activatePreset(index)
        _G.AdvanceTime(1)
        assert.is_true(VS.Presets:TogglePreset(automation.presets[index], index))
        return _G.GetTime()
    end

    before_each(function()
        previousMaster = GetCVar(master)
        previousMute = GetCVar("Sound_EnableAllSound")
        previousRealZone, previousSubZone, previousMinimapZone = GetRealZoneText, GetSubZoneText, GetMinimapZoneText
        SetCVar(master, 1)
        SetCVar("Sound_EnableAllSound", 1)
        _G.GetRealZoneText = function() return "Goldshire" end
        _G.GetSubZoneText = function() return "" end
        _G.GetMinimapZoneText = _G.GetSubZoneText

        db = {
            schemaVersion = 12,
            automation = {
                fishingPresetIndex = 2,
                lfgPresetIndex = 4,
                enableFishingVolume = true,
                enableLfgVolume = true,
                persistedBaseline = { [master] = 1 },
                presets = {},
            },
            channels = { [master] = true },
            minimap = {
                mouseActions = {
                    { trigger = "Ctrl+LeftButton", effect = "TOGGLE_PRESET", stringTarget = "2" },
                    { trigger = "Alt+LeftButton", effect = "TOGGLE_PRESET", stringTarget = "4" },
                },
            },
            toggles = {},
            layout = {},
            appearance = {},
            voice = {},
            hardware = {},
        }
        automation = db.automation
        for i, volume in ipairs({0.40, 0.60, 0.70, 0.80}) do
            automation.presets[i] = {
                name = "Preset " .. i, priority = i * 10, zones = {}, volumes = { [master] = volume },
                ignored = {}, mutes = {}, modes = {}, showInDropdown = true,
            }
        end
        _G.VolumeSlidersMMDB = db

        VS, presetFrame = loadPresetEngine()
        VS.session.baselineVolumes[master] = 1
        VS.session.baselineMutes[master] = "1"

        loadfile("VolumeSliders/SliderWidgets.lua")("VolumeSliders", VS)
        loadfile("VolumeSliders/Settings_Automation.lua")("VolumeSliders", VS)
        VS:CreateAutomationSettingsContents(CreateFrame("Frame"))
    end)

    after_each(function()
        SetCVar(master, previousMaster)
        SetCVar("Sound_EnableAllSound", previousMute)
        _G.GetRealZoneText, _G.GetSubZoneText, _G.GetMinimapZoneText = previousRealZone, previousSubZone, previousMinimapZone
    end)

    it("lets a new manual toggle win when a restored timestamp exceeds current uptime", function()
        automation.activeManualPresets = { [2] = GetTime() + 100000 }
        local fresh = restoreAtLogin()
        assert.is_true(fresh.Presets:TogglePreset(automation.presets[1], 1))
        assert.equal(0.40, tonumber(GetCVar(master)))
        restoreAtLogin()
        assert.equal(0.40, tonumber(GetCVar(master)))
    end)

    it("keeps a zone tweak and unsaved edits when changing list order", function()
        automation.presets[1].zones = { "Goldshire" }
        automation.enableTriggers = true
        VS.Presets:RefreshEventState()
        VS:SyncBaseline(master, 0.55)
        selectPreset(1)
        VS.automationInputName:SetText("Draft")
        click(VS.automationBtnMoveDownPreset)
        assert.equal("Preset 1", VS.automationPresetDropdown:GetDefaultText())
        assert.equal("Draft", VS.automationInputName:GetText())
        assert.equal("Preset 1", automation.presets[2].name)
        assert.equal(0.55, tonumber(GetCVar(master)))
        assert.is_true(VS.session.manualOverrides[master])
        selectPreset(1)
        _G.StaticPopupDialogs.VolumeSlidersDeletePresetConfirm.OnAccept()
        assert.equal(0.55, tonumber(GetCVar(master)))
    end)

    it("moves legacy string keys along with the preset through a reload", function()
        local timestamp = activatePreset(2)
        automation.activeManualPresets = { ["2"] = timestamp }
        selectPreset(2)
        click(VS.automationBtnMoveUpPreset)
        local fresh = restoreAtLogin()
        assert.equal("Preset 2", fresh.Presets:GetActiveTriggersString())
        assert.equal(0.6, tonumber(GetCVar(master)))
        assert.same({ [1] = timestamp }, automation.activeManualPresets)
    end)

    it("keeps a restored string-keyed manual preset off after another login", function()
        automation.activeManualPresets = { ["2"] = 10 }
        local fresh = restoreAtLogin()
        assert.is_false(fresh.Presets:TogglePreset(automation.presets[2], 2))
        fresh = restoreAtLogin()
        assert.is_nil(fresh.session.activeRegistry.manual[2])
    end)

    it("keeps both manual toggles and their order after an in-place save and login", function()
        local t1, t2 = activatePreset(1), activatePreset(2)
        selectPreset(2)
        click(VS.automationBtnSavePreset)

        assert.same({ [1] = t1, [2] = t2 }, VS.session.manualActivationTimes)
        assert.same({ [1] = t1, [2] = t2 }, automation.activeManualPresets)
        assert.equal(automation.presets[1], VS.session.activeRegistry.manual[1])
        assert.equal(automation.presets[2], VS.session.activeRegistry.manual[2])

        local fresh = restoreAtLogin()
        assert.same({ [1] = t1, [2] = t2 }, fresh.session.manualActivationTimes)
        assert.equal(0.60, tonumber(GetCVar(master)))
        assert.is_false(fresh.Presets:TogglePreset(automation.presets[2], 2))
        assert.equal(0.40, tonumber(GetCVar(master)))
    end)

    it("applies an active preset's saved edit immediately, including for a copied preset", function()
        selectPreset(1)
        click(VS.automationBtnCopyPreset)
        VS.automationInputName:SetText("Copy")
        setMaster(0.60)
        click(VS.automationBtnSavePreset)
        assert.equal("Copy", automation.presets[5].name)
        assert.equal(0.40, automation.presets[1].volumes[master])

        local timestamp = activatePreset(5)
        selectPreset(5)
        setMaster(0.75)
        assert.equal(0.60, tonumber(GetCVar(master)))
        click(VS.automationBtnSavePreset)

        assert.equal(0.75, automation.presets[5].volumes[master])
        assert.equal(0.75, tonumber(GetCVar(master)))
        assert.equal(automation.presets[5], VS.session.activeRegistry.manual[5])
        assert.equal(timestamp, VS.session.manualActivationTimes[5])
        assert.equal(timestamp, automation.activeManualPresets[5])
    end)

    it("applies save and toggle-off even after delayed CVar notifications for preset writes", function()
        local registered = {}
        function presetFrame:RegisterEvent(event) registered[event] = true end
        function presetFrame:UnregisterEvent(event) registered[event] = nil end
        function presetFrame:UnregisterAllEvents() wipe(registered) end

        local function notifyMaster(value)
            assert.is_true(registered.CVAR_UPDATE)
            presetFrame:GetScript("OnEvent")(presetFrame, "CVAR_UPDATE", master, value)
        end

        automation.followSystemDefaultAudio = true
        VS.Presets:RefreshEventState()
        activatePreset(1)
        notifyMaster("0.400000")
        activatePreset(2)
        notifyMaster("0.600000")

        selectPreset(2)
        setMaster(0.57)
        click(VS.automationBtnSavePreset)
        assert.equal(0.57, tonumber(GetCVar(master)))
        notifyMaster("0.570000")

        assert.is_false(VS.Presets:TogglePreset(automation.presets[2], 2))
        assert.equal(0.40, tonumber(GetCVar(master)))
        assert.equal(1, automation.persistedBaseline[master])

        SetCVar(master, 0.35)
        notifyMaster("0.350000")
        assert.equal(0.35, automation.persistedBaseline[master])
        assert.is_true(VS.session.manualOverrides[master])
    end)

    it("shifts every reference when a new preset is inserted before existing ones", function()
        local two, four = automation.presets[2], automation.presets[4]
        local t2, t4 = activatePreset(2), activatePreset(4)
        -- PLAYER_LOGIN also accepts older saved activations keyed by strings.
        automation.activeManualPresets["4"] = t4
        automation.activeManualPresets[4] = nil
        VS.Presets:SetStateActive("fishing", true)
        VS.Presets:SetStateActive("lfg", true)

        selectPreset(0)
        VS.automationInputListOrder:SetText("1")
        click(VS.automationBtnSavePreset)

        assert.equal(two, automation.presets[3])
        assert.equal(four, automation.presets[5])
        assert.equal(3, automation.fishingPresetIndex)
        assert.equal(5, automation.lfgPresetIndex)
        assert.equal(two, VS.session.activeRegistry.fishing[3])
        assert.equal(four, VS.session.activeRegistry.lfg[5])
        assert.same({ [3] = two, [5] = four }, VS.session.activeRegistry.manual)
        assert.same({ [3] = t2, [5] = t4 }, VS.session.manualActivationTimes)
        assert.same({ [3] = t2, [5] = t4 }, automation.activeManualPresets)
        assert.equal("3", db.minimap.mouseActions[1].stringTarget)
        assert.equal("5", db.minimap.mouseActions[2].stringTarget)
    end)

    it("uses the final valid slot for an out-of-range list order", function()
        local timestamp = activatePreset(2)
        selectPreset(2)
        VS.automationInputListOrder:SetText("99")
        setMaster(0.75)
        click(VS.automationBtnSavePreset)

        assert.equal("Preset 2", automation.presets[4].name)
        assert.equal(4, automation.fishingPresetIndex)
        assert.equal(3, automation.lfgPresetIndex)
        assert.equal("4", db.minimap.mouseActions[1].stringTarget)
        assert.equal("3", db.minimap.mouseActions[2].stringTarget)
        assert.equal("4", VS.automationInputListOrder:GetText())
        assert.same({ [4] = automation.presets[4] }, VS.session.activeRegistry.manual)
        assert.same({ [4] = timestamp }, VS.session.manualActivationTimes)
        assert.same({ [4] = timestamp }, automation.activeManualPresets)
        assert.equal(0.75, tonumber(GetCVar(master)))
    end)

    it("shifts references when saving a move while retaining manual precedence", function()
        local t2, t4 = activatePreset(2), activatePreset(4)
        selectPreset(2)
        VS.automationInputListOrder:SetText("4")
        setMaster(0.90)
        click(VS.automationBtnSavePreset)

        assert.equal(4, automation.fishingPresetIndex)
        assert.equal(3, automation.lfgPresetIndex)
        assert.same({ [4] = t2, [3] = t4 }, automation.activeManualPresets)
        assert.equal("4", db.minimap.mouseActions[1].stringTarget)
        assert.equal("3", db.minimap.mouseActions[2].stringTarget)
        assert.equal(0.80, tonumber(GetCVar(master)))
        assert.is_false(VS.Presets:TogglePreset(automation.presets[3], 3))
        assert.equal(0.90, tonumber(GetCVar(master)))
    end)

    it("cleans deleted references and shifts downstream indexes on delete", function()
        activatePreset(2)
        local t4 = activatePreset(4)
        selectPreset(2)
        _G.StaticPopupDialogs.VolumeSlidersDeletePresetConfirm.OnAccept()

        assert.is_nil(automation.fishingPresetIndex)
        assert.equal(3, automation.lfgPresetIndex)
        assert.same({ [3] = t4 }, automation.activeManualPresets)
        assert.is_nil(db.minimap.mouseActions[1].stringTarget)
        assert.equal("3", db.minimap.mouseActions[2].stringTarget)
    end)

    local function useSingleMutingPreset()
        local preset = automation.presets[1]
        preset.volumes[master] = 0.30
        preset.mutes[master] = true
        automation.presets = { preset }
        return preset
    end

    local function deleteOnlyActivePreset()
        assert.equal(0.30, tonumber(GetCVar(master)))
        assert.equal("0", GetCVar("Sound_EnableAllSound"))
        selectPreset(1)
        _G.StaticPopupDialogs.VolumeSlidersDeletePresetConfirm.OnAccept()
        assert.same({}, automation.presets)
        assert.same({ volume = 1, enabled = "1" }, {
            volume = tonumber(GetCVar(master)), enabled = GetCVar("Sound_EnableAllSound"),
        })
    end

    it("restores baseline volume and mute when deleting the last active zone preset", function()
        local preset = useSingleMutingPreset()
        preset.zones = { "Goldshire" }
        automation.enableTriggers = true
        VS.Presets:RefreshEventState()
        assert.equal(preset, VS.session.activeRegistry.zone[1])

        deleteOnlyActivePreset()
        assert.same({}, VS.session.activeRegistry.zone)
    end)

    it("restores baseline volume and mute when deleting the last active manual preset", function()
        useSingleMutingPreset()
        activatePreset(1)

        deleteOnlyActivePreset()
        assert.same({}, VS.session.activeRegistry.manual)
        assert.same({}, VS.session.manualActivationTimes)
        assert.same({}, automation.activeManualPresets)
    end)
end)
