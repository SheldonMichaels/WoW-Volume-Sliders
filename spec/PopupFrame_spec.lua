local assert = require("luassert")
local spy = require("luassert.spy")

require("spec.setup")

describe("PopupFrame behavioral tests", function()
    local master = "Sound_MasterVolume"
    local VS, presetFrame, brokerFrame, automation, zone
    local previousCount, previousName, previousDriver
    local pendingMasterUpdates
    local previousSetCVar, previousMaster, previousGetTime
    local previousRealZone, previousSubZone, previousMinimapZone

    local function loadEventModule(name, addonTable)
        local createFrame = _G.CreateFrame
        local frame
        _G.CreateFrame = function(...)
            frame = createFrame(...)
            frame.events = {}
            function frame:RegisterEvent(event) self.events[event] = true end
            function frame:UnregisterEvent(event) self.events[event] = nil end
            function frame:UnregisterAllEvents() wipe(self.events) end
            return frame
        end
        assert(loadfile("VolumeSliders/" .. name .. ".lua"))("VolumeSliders", addonTable)
        _G.CreateFrame = createFrame
        return frame
    end

    local function fireEvent(frame, event, ...)
        assert.is_true(frame.events[event])
        frame:GetScript("OnEvent")(frame, event, ...)
    end

    local function fireMasterUpdate(value)
        fireEvent(presetFrame, "CVAR_UPDATE", master, value)
        fireEvent(brokerFrame, "CVAR_UPDATE", master, value)
    end

    local function loadMasterBroker()
        VS.LDB = LibStub("LibDataBroker-1.1")
        brokerFrame = loadEventModule("MinimapBroker", VS)

        local slider = VS.sliders[master]
        function slider:SetValue(value)
            if self.value == value then return end
            self.value = value
            self:GetScript("OnValueChanged")(self, value, false)
        end

        VS.Presets:RefreshEventState()
        VS.container:Show()
        return slider
    end

    before_each(function()
        _G.VolumeSlidersMMDB = {
            schemaVersion = 5,
            toggles = {
                persistentWindow = false,
                isLocked = false,
            },
            appearance = {
                bgColor = { r = 0.2, g = 0.3, b = 0.4, a = 0.25 }
            },
            channels = {}, layout = {}, voice = {}, minimap = {}, automation = { presets = {} }, hardware = {}
        }
        automation = _G.VolumeSlidersMMDB.automation
        zone = "Stormwind City"
        previousRealZone, previousSubZone, previousMinimapZone = GetRealZoneText, GetSubZoneText, GetMinimapZoneText
        _G.GetRealZoneText = function() return zone end
        _G.GetSubZoneText = function() return "" end
        _G.GetMinimapZoneText = _G.GetSubZoneText

        brokerFrame, pendingMasterUpdates = nil, nil
        previousCount, previousName = Sound_GameSystem_GetNumOutputDrivers, Sound_GameSystem_GetOutputDriverNameByIndex
        previousDriver = GetCVar("Sound_OutputDriverIndex")
        previousGetTime = GetTime
        previousSetCVar, previousMaster = SetCVar, GetCVar(master)
        _G.SetCVar = function(name, value)
            local oldValue = GetCVar(name)
            previousSetCVar(name, value)
            local newValue = GetCVar(name)
            if brokerFrame and name == master and newValue ~= oldValue then
                if pendingMasterUpdates then
                    table.insert(pendingMasterUpdates, newValue)
                else
                    fireMasterUpdate(newValue)
                end
            end
        end

        local addonName = "VolumeSliders"
        local addonTable = {
            sliders = {},
        }

        -- Mocking shared logic for PopupFrame loading
        local coreChunk = loadfile("VolumeSliders/Core.lua")
        coreChunk(addonName, addonTable)

        assert(loadfile("VolumeSliders/Appearance.lua"))(addonName, addonTable)
        local widgetsChunk = loadfile("VolumeSliders/SliderWidgets.lua")
        widgetsChunk(addonName, addonTable)

        -- We need to mock some dependencies for PopupFrame.lua
        addonTable.LDB = { RegisterCallback = function() end }
        addonTable.LDBIcon = { Register = function() end }

        presetFrame = loadEventModule("Presets", addonTable)

        local popupChunk = assert(loadfile("VolumeSliders/PopupFrame.lua"))
        popupChunk(addonName, addonTable)

        VS = addonTable
        VS:CreateOptionsFrame()
    end)

    after_each(function()
        _G.SetCVar = previousSetCVar
        _G.GetTime = previousGetTime
        _G.Sound_GameSystem_GetNumOutputDrivers, _G.Sound_GameSystem_GetOutputDriverNameByIndex = previousCount, previousName
        SetCVar("Sound_OutputDriverIndex", previousDriver)
        SetCVar(master, previousMaster)
        _G.GetRealZoneText, _G.GetSubZoneText, _G.GetMinimapZoneText = previousRealZone, previousSubZone, previousMinimapZone
    end)

    it("anchors first opens from the key binding and compartment without a previous broker click", function()
        loadEventModule("Init", VS)
        VolumeSliders_ToggleWindow()
        assert.is_true(VS.container:IsShown())
        assert.equal("CENTER", VS.container.points[1] and VS.container.points[1].point)
        VolumeSliders_ToggleWindow()
        VolumeSliders_OnAddonCompartmentClick("VolumeSliders", CreateFrame("Button"))
        assert.is_true(VS.container:IsShown())
        assert.equal("CENTER", VS.container.points[1] and VS.container.points[1].point)
    end)

    it("resets a dragged popup to the clicked broker without moving the minimap icon", function()
        local db = VolumeSlidersMMDB
        VS.RefreshMinimapTooltip = function() end
        db.minimap.mouseActions = { { trigger = "MiddleButton", effect = "RESET_POSITION" } }
        db.layout.customX, db.layout.customY = 120, 240
        db.minimap.minimalistOffsetX = 80
        VS.minimalistButton = CreateFrame("Button")
        VS.minimalistButton:SetPoint("CENTER", Minimap, "CENTER", 80, 0)
        VS:Reposition()
        assert.equal(120, VS.container.points[1].x)
        local broker = CreateFrame("Button")
        VS:ProcessMinimapAction("MiddleButton", broker)
        assert.is_nil(db.layout.customX)
        assert.is_nil(db.layout.customY)
        assert.equal(broker, VS.container.points[1].relFrame)
        assert.equal(80, VS.minimalistButton.points[1].x)
        assert.equal(80, db.minimap.minimalistOffsetX)
        assert.is_nil(db.minimalistOffsetX)
        loadEventModule("Init", VS)
        VolumeSliders_ToggleWindow()
        assert.equal(broker, VS.container.points[1].relFrame)
    end)

    it("toggles zone automation and its popup checkbox through a minimap binding", function()
        local db = VolumeSlidersMMDB
        VS.RefreshMinimapTooltip = function() end
        db.minimap.mouseActions = { { trigger = "MiddleButton", effect = "TOGGLE_TRIGGERS" } }
        automation.presets = { { name = "City", zones = { zone }, volumes = {} } }
        automation.enableTriggers = false
        for _, enabled in ipairs({ true, false }) do
            VS:ProcessMinimapAction("MiddleButton", CreateFrame("Button"))
            assert.equal(enabled, automation.enableTriggers)
            assert.equal(enabled, VS.triggerCheck:GetChecked())
            assert.equal(enabled and "City" or "None", VS.Presets:GetActiveTriggersString())
            assert.is_nil(db.enableTriggers)
        end
    end)

    it("should close on outside click when persistentWindow is false", function()
        _G.VolumeSlidersMMDB.toggles.persistentWindow = false
        VS.container:Show()
        assert.is_true(VS.container:IsShown())

        -- Find the OnEvent handler
        local handler = VS.container:GetScript("OnEvent")
        assert.is_function(handler)

        -- Mock mouse outside container (rect 0,0 to 100,100)
        VS.container:SetSize(100, 100)
        _G.IsMouseOver = function(frame) return frame == _G.UIParent end

        handler(VS.container, "GLOBAL_MOUSE_DOWN")
        assert.is_false(VS.container:IsShown())
    end)

    it("should stay open on outside click when persistentWindow is true", function()
        _G.VolumeSlidersMMDB.toggles.persistentWindow = true
        VS.container:Show()

        local handler = VS.container:GetScript("OnEvent")
        _G.IsMouseOver = function(frame) return frame == _G.UIParent end

        handler(VS.container, "GLOBAL_MOUSE_DOWN")
        assert.is_true(VS.container:IsShown())
    end)

    it("keeps lock button label synchronized with db.toggles.isLocked", function()
        local lockBtn = _G.VolumeSlidersFrameLockButton
        assert.is_not_nil(lockBtn)
        assert.are.equal("Unlocked", lockBtn:GetText())
        assert.is_false(_G.VolumeSlidersMMDB.toggles.isLocked)

        local onClick = lockBtn:GetScript("OnClick")
        assert.is_function(onClick)
        onClick(lockBtn)

        assert.is_true(_G.VolumeSlidersMMDB.toggles.isLocked)
        assert.are.equal("Locked", lockBtn:GetText())

        onClick(lockBtn)
        assert.is_false(_G.VolumeSlidersMMDB.toggles.isLocked)
        assert.are.equal("Unlocked", lockBtn:GetText())
    end)

    it("refreshes the lock tooltip on click only while the button owns it", function()
        local button = _G.VolumeSlidersFrameLockButton
        local tooltip = _G.GameTooltip
        local owner, text
        finally(function() _G.GameTooltip = tooltip end)
        _G.GameTooltip = {
            SetOwner = function(_, frame) owner = frame end,
            GetOwner = function() return owner end,
            SetText = function(_, value) text = value end,
            Show = function() end,
        }
        button:GetScript("OnClick")(button)
        button:GetScript("OnEnter")(button)
        assert.matches("Window Locked", text)
        button:GetScript("OnClick")(button)
        assert.matches("Window Unlocked", text)
        owner, text = VS.container, "Unrelated"
        button:GetScript("OnClick")(button)
        assert.equal("Unrelated", text)
    end)

    it("applies the saved color and opacity on first construction", function()
        assert.same({0.2, 0.3, 0.4, 0.25}, {VS.windowBg.r, VS.windowBg.g, VS.windowBg.b, VS.windowBg.a})
    end)

    it("lets the minimalist icon close the popup on mouse up", function()
        loadMasterBroker()
        VS:CreateMinimalistButton()
        local button = VS.minimalistButton
        button.IsMouseOver = function() return true end
        VS.container:GetScript("OnEvent")(VS.container, "GLOBAL_MOUSE_DOWN", "LeftButton")
        assert.is_true(VS.container:IsShown())
        button:GetScript("OnMouseUp")(button, "LeftButton")
        assert.is_false(VS.container:IsShown())
    end)

    it("should flag layout dirty on size changed", function()
        local flagSpy = spy.on(VS, "FlagLayoutDirty")
        local onSizeChanged = VS.container:GetScript("OnSizeChanged")
        assert.is_function(onSizeChanged)

        onSizeChanged(VS.container, 500, 500)
        assert.spy(flagSpy).was_called()
    end)

    it("updates the preset label through actual menu selections", function()
        automation.presets = { { name = "Test Preset", volumes = { [master] = 0.5 } } }
        VS.RefreshPopupDropdown()
        VS.presetDropdown:SelectMenuButton(2)
        assert.equal("Test Preset", VS.presetDropdown.Text:GetText())
        VS.presetDropdown:SelectMenuButton(2)
        assert.equal("Presets", VS.presetDropdown.Text:GetText())
    end)

    it("updates the popup preset label immediately on entering and leaving a matching zone", function()
        automation.enableTriggers = true
        automation.presets = { { name = "Goldshire preset", zones = { "Goldshire" }, volumes = {} } }
        VS.Presets:RefreshEventState()
        VS.container:Show()
        assert.equal("Presets", VS.presetDropdown.Text:GetText())

        zone = "Goldshire"
        fireEvent(presetFrame, "ZONE_CHANGED_NEW_AREA")
        assert.equal("Goldshire preset", VS.Presets:GetActiveTriggersString())
        assert.equal("Goldshire preset", VS.presetDropdown.Text:GetText())

        zone = "Stormwind City"
        fireEvent(presetFrame, "ZONE_CHANGED_NEW_AREA")
        assert.equal("None", VS.Presets:GetActiveTriggersString())
        assert.equal("Presets", VS.presetDropdown.Text:GetText())
    end)

    it("restores Master on zone exit when a preset write notifies the minimap broker", function()
        automation.enableTriggers = true
        automation.presets = {
            { name = "Goldshire preset", zones = { "Goldshire" }, volumes = { [master] = 0.69 } },
        }
        local slider = loadMasterBroker()
        SetCVar(master, 0.16)
        assert.equal("16%", slider.valueText:GetText())
        assert.equal(0.16, automation.persistedBaseline[master])

        zone = "Goldshire"
        fireEvent(presetFrame, "ZONE_CHANGED_NEW_AREA")
        assert.equal("69%", slider.valueText:GetText())
        assert.equal(0.69, tonumber(GetCVar(master)))
        assert.equal(0.16, automation.persistedBaseline[master])

        zone = "Stormwind City"
        fireEvent(presetFrame, "ZONE_CHANGED_NEW_AREA")
        assert.equal("16%", slider.valueText:GetText())
        assert.equal(0.16, tonumber(GetCVar(master)))
    end)

    it("restores stacked Master presets after both delayed notifications", function()
        local first = { name = "40% Master", volumes = { [master] = 0.4 } }
        local second = { name = "60% Master", volumes = { [master] = 0.6 } }
        automation.presets = { first, second }
        SetCVar(master, 1)
        VS:SyncBaseline(master, 1)
        local slider = loadMasterBroker()

        local now = GetTime()
        _G.GetTime = function() return now end
        local delayed = {}
        pendingMasterUpdates = delayed
        VS.Presets:TogglePreset(first, 1)
        assert.equal(0.4, tonumber(GetCVar(master)))
        now = now + 1
        VS.Presets:TogglePreset(second, 2)
        assert.equal(0.6, tonumber(GetCVar(master)))
        assert.same({ "0.4", "0.6" }, delayed)
        pendingMasterUpdates = nil

        for _, value in ipairs(delayed) do
            fireMasterUpdate(value)
        end

        VS.Presets:TogglePreset(second, 2)
        assert.equal(0.4, tonumber(GetCVar(master)))
        assert.equal("40%", slider.valueText:GetText())
        VS.Presets:TogglePreset(first, 1)
        assert.equal(1, tonumber(GetCVar(master)))
        assert.equal("100%", slider.valueText:GetText())
        assert.equal(1, automation.persistedBaseline[master])
    end)

    it("preserves genuine external Master edits while refreshing the slider and broker", function()
        SetCVar(master, 1)
        local slider = loadMasterBroker()
        local externalVolume = 0.7325

        SetCVar(master, externalVolume)

        assert.equal(externalVolume, tonumber(GetCVar(master)))
        assert.equal(externalVolume, VS.session.baselineVolumes[master])
        assert.equal(externalVolume, automation.persistedBaseline[master])
        assert.equal(1 - externalVolume, slider.value)
        assert.equal("73%", slider.valueText:GetText())
        assert.equal("73%", VS.VolumeSlidersObject.text)
    end)

    it("tracks idle external music changes and master mute in the popup and icon", function()
        loadMasterBroker()
        local music = "Sound_MusicVolume"
        local oldMusic, oldMute = GetCVar(music), GetCVar("Sound_EnableAllSound")
        VS.UpdateMiniMapVolumeIcon = spy.new(function() end)
        SetCVar(music, 0.85)
        fireEvent(presetFrame, "CVAR_UPDATE", music, "0.85")
        SetCVar("Sound_EnableAllSound", 0)
        fireEvent(presetFrame, "CVAR_UPDATE", "Sound_EnableAllSound", "0")
        SetCVar(music, oldMusic)
        SetCVar("Sound_EnableAllSound", oldMute)
        assert.equal("85%", VS.sliders[music].valueText:GetText())
        assert.is_true(VS.sliders[master].muteCheck:GetChecked())
        assert.spy(VS.UpdateMiniMapVolumeIcon).was_called(1)
    end)

    it("updates the popup preset label when fishing starts and stops", function()
        automation.enableFishingVolume = true
        automation.fishingPresetIndex = 1
        automation.presets = { { name = "Fishing", volumes = {} } }

        local previousUnitAffectingCombat = UnitAffectingCombat
        _G.UnitAffectingCombat = function() return false end
        local fishingFrame = loadEventModule("Fishing", VS)
        _G.UnitAffectingCombat = previousUnitAffectingCombat
        VS.Fishing:Initialize()

        assert.equal("Presets", VS.presetDropdown.Text:GetText())
        fireEvent(fishingFrame, "UNIT_SPELLCAST_CHANNEL_START", "player", "cast", 131474)
        assert.equal("Fishing", VS.presetDropdown.Text:GetText())
        fireEvent(fishingFrame, "UNIT_SPELLCAST_CHANNEL_STOP", "player")
        assert.equal("Presets", VS.presetDropdown.Text:GetText())
    end)

    it("updates the popup preset label when an LFG proposal starts and ends", function()
        automation.enableLfgVolume = true
        automation.lfgPresetIndex = 1
        automation.presets = { { name = "LFG", volumes = {} } }

        local previousGetLFGProposal = GetLFGProposal
        _G.GetLFGProposal = function() return true end
        local lfgFrame = loadEventModule("LFGQueue", VS)
        _G.GetLFGProposal = previousGetLFGProposal
        VS.LFGQueue:Initialize()

        assert.equal("Presets", VS.presetDropdown.Text:GetText())
        fireEvent(lfgFrame, "LFG_PROPOSAL_SHOW")
        assert.equal("LFG", VS.presetDropdown.Text:GetText())
        fireEvent(lfgFrame, "LFG_PROPOSAL_DONE")
        assert.equal("Presets", VS.presetDropdown.Text:GetText())
    end)

    it("recalculates the preset label on window resize (OnSizeChanged)", function()
        -- 1. Setup mocks
        local preset = { name = "Resizing", volumes = {} }
        _G.VolumeSlidersMMDB.automation.presets = { preset }
        VS.Presets:RegisterActivePreset("manual", 1, preset)

        local setTextSpy = spy.on(VS.presetDropdown, "SetText")

        -- 2. Simulate OnSizeChanged
        local onSizeChanged = VS.container:GetScript("OnSizeChanged")
        assert.is_not_nil(onSizeChanged)

        onSizeChanged(VS.container, 300, 200)

        -- 3. Verify SetText was called (it should have picked up our preset name)
        assert.spy(setTextSpy).was_called_with(VS.presetDropdown, "Resizing")

        setTextSpy:revert()
    end)

    it("keeps the headset baseline when a boost ends or a music-only preset starts", function()
        local db = VolumeSlidersMMDB
        automation.enableDeviceVolumes = true
        db.hardware.deviceVolumes = { Headset = 0.25 }
        _G.Sound_GameSystem_GetNumOutputDrivers = function() return 2 end
        _G.Sound_GameSystem_GetOutputDriverNameByIndex = function(index)
            return index == 0 and "Speakers" or "Headset"
        end
        SetCVar("Sound_OutputDriverIndex", 0)
        VS:SyncBaseline(master, 0.75)
        local boost = {name = "Boost", volumes = { [master] = 0.95 }}
        VS.Presets:TogglePreset(boost, 1)
        local dropdown = VS.outputDropdown
        dropdown:GetScript("OnClick")(dropdown)
        local headset = dropdown.list.buttons[2]
        headset:GetScript("OnClick")(headset)
        _G.AdvanceTime(2)
        assert.equal(0.75, db.hardware.deviceVolumes.Speakers)
        assert.equal(0.25, automation.persistedBaseline[master])
        assert.equal(0.95, tonumber(GetCVar(master)))
        VS.Presets:TogglePreset(boost, 1)
        assert.equal(0.25, tonumber(GetCVar(master)))
        VS.Presets:TogglePreset({name = "Music", volumes = {Sound_MusicVolume = 0.3}}, 2)
        assert.equal(0.25, tonumber(GetCVar(master)))
    end)

    it("refreshes just the edited slider without rebuilding menus or repositioning the icon", function()
        local preset = { name = "Boost", volumes = { [master] = 0.75 } }
        automation.presets = {preset}
        VS.Presets:TogglePreset(preset, 1)
        local build = spy.on(VS.presetDropdown, "GenerateMenu")
        local refresh = spy.on(VS.sliders[master], "RefreshValue")
        VS.UpdateMiniMapVolumeIcon = spy.new(function() end)
        local slider = VS.sliders.Sound_MusicVolume
        slider:GetScript("OnValueChanged")(slider, 0.65)
        assert.equal("35%", slider.valueText:GetText())
        assert.spy(refresh).was_not_called()
        local masterSlider = VS.sliders[master]
        masterSlider:GetScript("OnValueChanged")(masterSlider, 0.6)
        assert.equal("40%", masterSlider.valueText:GetText())
        assert.spy(build).was_not_called()
        assert.spy(VS.UpdateMiniMapVolumeIcon).was_not_called()
        assert.equal("Boost", VS.presetDropdown.Text:GetText())
    end)

    it("restores the Master slider value text when SetMasterSliderLocked unlocks", function()
        local master = VS.sliders["Sound_MasterVolume"]
        assert.is_not_nil(master)
        assert.is_function(VS.SetMasterSliderLocked)

        _G.SetCVar("Sound_MasterVolume", "0.45")
        VS:SetMasterSliderLocked(true)
        assert.is_true(master.isSwitching)
        assert.are.equal("|cff888888Switching...|r", master.valueText:GetText())

        VS:SetMasterSliderLocked(false)
        assert.is_false(master.isSwitching)
        assert.are.equal("45%", master.valueText:GetText())
    end)

    it("keeps the Master knob at the requested value during an ordinary drag", function()
        local master = VS.sliders["Sound_MasterVolume"]
        local previousVolume = _G.GetCVar("Sound_MasterVolume")
        _G.SetCVar("Sound_MasterVolume", "0.45")
        function master:SetValue(value)
            self.value = value
            self:GetScript("OnValueChanged")(self, value)
        end

        master:SetValue(0.25)

        local appliedVolume = _G.GetCVar("Sound_MasterVolume")
        _G.SetCVar("Sound_MasterVolume", previousVolume)
        assert.are.equal("0.75", appliedVolume)
        assert.are.equal(0.25, master.value)
        assert.are.equal("75%", master.valueText:GetText())
    end)
end)
