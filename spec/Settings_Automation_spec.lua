-------------------------------------------------------------------------------
-- spec/Settings_Automation_spec.lua
-------------------------------------------------------------------------------

describe("VolumeSliders Settings Automation Module", function()
    local VS

    before_each(function()
        VS = {
            session = { activeRegistry = { manual = {} }, manualActivationTimes = {} },
            AddTooltip = function() end,
            Presets = { RefreshEventState = spy.new(function() end) },
            Fishing = { Initialize = spy.new(function() end) },
            LFGQueue = { Initialize = spy.new(function() end) },
        }
        _G.VolumeSlidersMMDB = {
            automation = {
                enableTriggers = true,
                enableFishingVolume = true,
                enableLfgVolume = true,
                presets = {
                    { name = "Test Preset", priority = 5, zones = {"Oribos"}, volumes = {}, ignored = {}, mutes = {}, modes = {} }
                },
                activeManualPresets = {}
            },
            channels = { ["Sound_MasterVolume"] = true }
        }

        -- Load dependencies
        local fCore = assert(loadfile("VolumeSliders/Core.lua"))
        fCore("VolumeSliders", VS)

        local fWidgets = assert(loadfile("VolumeSliders/SliderWidgets.lua"))
        fWidgets("VolumeSliders", VS)

        local fAuto = assert(loadfile("VolumeSliders/Settings_Automation.lua"))
        fAuto("VolumeSliders", VS)
    end)

    it("CreateAutomationSettingsContents should initialize UI components", function()
        local parent = CreateFrame("Frame")
        VS:CreateAutomationSettingsContents(parent)

        assert.is_not_nil(_G.VSAutomationSettingsScrollFrame)
        assert.is_not_nil(_G.VSAutomationSettingsContentFrame)

        -- Verify dropdowns were attached to VS
        assert.is_not_nil(VS.fishingDropdown)
        assert.is_not_nil(VS.lfgDropdown)
    end)

    it("RefreshAutomationProfiles should update dropdown text", function()
        local parent = CreateFrame("Frame")
        VS:CreateAutomationSettingsContents(parent)

        _G.VolumeSlidersMMDB.automation.fishingPresetIndex = 1
        VS:RefreshAutomationProfiles()

        assert.equal("Test Preset", VS.fishingDropdown:GetDefaultText())
    end)

    it("persists the system default audio checkbox and refreshes device event registration", function()
        local checkbox
        local followTooltip
        local fontStrings = {}
        local origCreateFrame = _G.CreateFrame
        _G.CreateFrame = function(frameType, name, parent, template)
            local f = origCreateFrame(frameType, name, parent, template)
            if name == "VSAutomationSettingsContentFrame" then
                local origCreateFS = f.CreateFontString
                f.CreateFontString = function(self, ...)
                    local fs = origCreateFS(self, ...)
                    table.insert(fontStrings, fs)
                    return fs
                end
            end
            return f
        end
        VS.AddTooltip = function(_, frame, tooltip)
            if tooltip:find("/vsrefresh", 1, true) then
                checkbox = frame
                followTooltip = tooltip
            end
        end
        VS:CreateAutomationSettingsContents(origCreateFrame("Frame"))
        _G.CreateFrame = origCreateFrame

        assert.is_not_nil(checkbox)
        assert.is_truthy(followTooltip:find("Voice Chat", 1, true))
        assert.is_false(checkbox:GetChecked())

        local foundNote = false
        for _, fs in ipairs(fontStrings) do
            if fs:GetText() == "Requires WoW Audio set to System Default in Settings" then
                foundNote = true
                break
            end
        end
        assert.is_true(foundNote)

        checkbox:SetChecked(true)
        checkbox:GetScript("OnClick")(checkbox)

        assert.is_true(_G.VolumeSlidersMMDB.automation.followSystemDefaultAudio)
        assert.spy(VS.Presets.RefreshEventState).was_called(1)
    end)

    it("RefreshAutomationProfiles should update dropdown menu states", function()
        local parent = CreateFrame("Frame")
        VS:CreateAutomationSettingsContents(parent)

        -- In our mock setup, SetupMenu is called during RefreshAutomationProfiles
        VS:RefreshAutomationProfiles()
        assert.is_not_nil(VS.fishingDropdown)
        assert.is_not_nil(VS.lfgDropdown)
    end)
end)

describe("Voice controls and preset editor voice settings", function()
    local master, output, mic = "Sound_MasterVolume", "Voice_ChatVolume", "Voice_MicVolume"
    local VS, db
    local previousDB, previousVoiceChat, previousGetCVar, previousSetCVar

    local function savePreset(index)
        local button = VS.automationBtnSavePreset
        button:GetScript("OnClick")(button)
        return db.automation.presets[index]
    end

    before_each(function()
        previousDB, previousVoiceChat = _G.VolumeSlidersMMDB, _G.C_VoiceChat
        previousGetCVar, previousSetCVar = _G.GetCVar, _G.SetCVar

        local cvars = { [master] = "0.8", Sound_PingVolume = "0.25" }
        _G.GetCVar = function(name) return cvars[name] end
        _G.SetCVar = function(name, value) cvars[name] = tostring(value) end

        local voiceOutput, micInput, ducking, sensitivity = 35, 55, 0.6, 40
        _G.C_VoiceChat = setmetatable({
            GetOutputVolume = function() return voiceOutput end,
            SetOutputVolume = function(value) voiceOutput = value end,
            GetInputVolume = function() return micInput end,
            SetInputVolume = function(value) micInput = value end,
            GetMasterVolumeScale = function() return ducking end,
            SetMasterVolumeScale = function(value) ducking = value end,
            GetVADSensitivity = function() return sensitivity end,
            SetVADSensitivity = function(value) sensitivity = value end,
        }, { __index = previousVoiceChat })

        local addonName
        addonName, VS = CreateAddonContext()
        for _, module in ipairs({ "Core", "SliderWidgets", "Presets", "Appearance", "Settings_Automation", "PopupFrame" }) do
            loadfile("VolumeSliders/" .. module .. ".lua")(addonName, VS)
        end
        db = VS.DEFAULT_DB
        _G.VolumeSlidersMMDB = db
        for _, channel in ipairs(VS.DEFAULT_CVAR_ORDER) do
            VS.session.baselineVolumes[channel] = tonumber(GetCVar(channel)) or 1
        end
        VS.session.baselineVolumes[output] = voiceOutput / 100
        VS.session.baselineVolumes[mic] = micInput / 100
        VS.session.baselineVolumes.Voice_ChatDucking = ducking
        VS.session.baselineVolumes.Voice_MicSensitivity = sensitivity
    end)

    after_each(function()
        _G.VolumeSlidersMMDB, _G.C_VoiceChat = previousDB, previousVoiceChat
        _G.GetCVar, _G.SetCVar = previousGetCVar, previousSetCVar
    end)

    it("seeds only the editor channels and leaves voice and mic levels alone when toggled", function()
        VS:CreateOptionsFrame()
        VS:CreateAutomationSettingsContents(CreateFrame("Frame"))
        VS.automationPresetDropdown:SelectMenuButton(1) -- Create New Preset
        local slider = _G.VSPresetSliderMaster
        slider:GetScript("OnValueChanged")(slider, 0.4) -- The slider is inverted
        local saved = savePreset(1)

        VS.presetDropdown:SelectMenuButton(2) -- First preset, after the menu title
        assert.equal(35, C_VoiceChat.GetOutputVolume())
        assert.equal(55, C_VoiceChat.GetInputVolume())
        assert.equal(0.6, C_VoiceChat.GetMasterVolumeScale())
        assert.equal(40, C_VoiceChat.GetVADSensitivity())
        assert.equal(saved, VS.session.activeRegistry.manual[1])
        assert.equal("0.6", GetCVar(master))
        assert.same({
            [master] = 0.6,
            Sound_SFXVolume = 1,
            Sound_MusicVolume = 1,
            Sound_AmbienceVolume = 1,
            Sound_DialogVolume = 1,
            Sound_EncounterWarningsVolume = 1,
            Sound_GameplaySFX = 1,
            Sound_PingVolume = 0.25,
        }, saved.volumes)

        VS.presetDropdown:SelectMenuButton(2)
        assert.is_nil(VS.session.activeRegistry.manual[1])
        assert.equal("0.8", GetCVar(master))
        assert.equal(35, C_VoiceChat.GetOutputVolume())
        assert.equal(55, C_VoiceChat.GetInputVolume())
    end)

    it("moves both inverted voice sliders and preserves their native baseline units", function()
        VS:CreateOptionsFrame()
        db.toggles.playSampleSound = true
        for channel, expected in pairs({ Voice_ChatDucking = 0.25, Voice_MicSensitivity = 25 }) do
            local slider = VS.sliders[channel]
            assert.is_nil(slider.RefreshMute)
            slider:GetScript("OnValueChanged")(slider, 0.25)
            assert.equal("75%", slider.valueText:GetText())
            assert.equal(expected, db.automation.persistedBaseline[channel])
            assert.is_not_nil(VS.session.soundDebounceTimers[channel])
            VS.session.soundDebounceTimers[channel]:Cancel()
            slider:RefreshValue()
            assert.equal("75%", slider.valueText:GetText())
        end
        VS.Presets:EvaluateAllPresets()
        assert.equal(0.25, C_VoiceChat.GetMasterVolumeScale())
        assert.equal(25, C_VoiceChat.GetVADSensitivity())
    end)

    local function scrollVoice(channel, direction)
        db.minimap.mouseActions = {
            { trigger = "Scroll", effect = "SCROLL_VOLUME", stringTarget = channel, numStep = 0.05 },
        }
        assert.is_true(VS:ProcessMinimapAction("Scroll", nil, direction))
        assert.is_nil(GetCVar(channel))
    end

    it("adjusts voice and microphone through minimap bindings before and after opening the popup", function()
        assert(loadfile("VolumeSliders/MinimapBroker.lua"))("VolumeSliders", VS)
        for _, openPopup in ipairs({ false, true }) do
            if openPopup then VS:CreateOptionsFrame() end
            C_VoiceChat.SetOutputVolume(40)
            C_VoiceChat.SetInputVolume(40)
            scrollVoice(output, -1)
            scrollVoice(mic, -1)
            assert.equal(35, C_VoiceChat.GetOutputVolume())
            assert.equal(35, C_VoiceChat.GetInputVolume())
            assert.equal(0.35, db.automation.persistedBaseline[output])
            assert.equal(0.35, db.automation.persistedBaseline[mic])
            if openPopup then
                assert.equal("35%", VS.sliders[output].valueText:GetText())
                assert.equal("35%", VS.sliders[mic].valueText:GetText())
            end
        end
    end)

    it("shows actual voice and microphone levels in configured broker tooltip rows", function()
        assert(loadfile("VolumeSliders/MinimapBroker.lua"))("VolumeSliders", VS)
        db.minimap.minimapTooltipOrder = {
            { type = "ChannelVolume", channel = output }, { type = "ChannelVolume", channel = mic },
        }
        local lines = {}
        VS.VolumeSlidersObject.OnTooltipShow({
            GetOwner = function() end,
            AddLine = function(_, text) table.insert(lines, text) end,
        })
        assert.equal("Voice Chat: |cffffffff35%|r", lines[2])
        assert.equal("Mic Volume: |cffffffff55%|r", lines[3])
    end)

    it("opens the popup and ignores voice edits when the provider returns no level", function()
        C_VoiceChat.GetOutputVolume = function() end
        C_VoiceChat.GetMasterVolumeScale = function() end
        C_VoiceChat.SetOutputVolume = function() error("unavailable voice output") end
        C_VoiceChat.SetMasterVolumeScale = function() error("unavailable ducking") end
        assert(loadfile("VolumeSliders/MinimapBroker.lua"))("VolumeSliders", VS)
        VS:CreateOptionsFrame()
        scrollVoice(output, 1)
        local slider = VS.sliders.Voice_ChatDucking
        slider:GetScript("OnValueChanged")(slider, 0.25)
        assert.is_nil(db.automation.persistedBaseline[output])
        assert.is_nil(db.automation.persistedBaseline.Voice_ChatDucking)
    end)

    it("restores a genuine zero mic or voice level even with a stale saved value", function()
        C_VoiceChat.SetInputVolume(0)
        C_VoiceChat.SetOutputVolume(0)
        db.voice.SavedVol_Voice_ChatVolume = 80
        VS:CreateOptionsFrame()
        for _, channel in ipairs({mic, output}) do
            local check = VS.sliders[channel].muteCheck
            for _, muted in ipairs({true, false}) do
                check:SetChecked(muted)
                check:GetScript("OnClick")(check)
                assert.equal(0, VS:GetScrollableVolume(channel))
                assert.equal(0, db.voice["SavedVol_" .. channel])
            end
        end
    end)

    it("leaves unavailable mic settings unchanged", function()
        C_VoiceChat.GetInputVolume = function() return nil end
        C_VoiceChat.SetInputVolume = function() error("no provider") end
        VS:CreateOptionsFrame()
        VS.session.isHardwareColdBoot = true
        local check = VS.sliders[mic].muteCheck
        check:SetChecked(true)
        check:GetScript("OnClick")(check)
        assert.is_false(check:GetChecked())
        assert.is_nil(db.voice.SavedVol_Voice_MicVolume)
        assert.is_true(VS.session.isHardwareColdBoot)
    end)

    it("syncs footer and settings switches without resetting an unsaved preset", function()
        local setting
        VS.AddTooltip = function(_, control, text)
            if text:find("Dungeon Ready", 1, true) then setting = control end
        end
        VS:CreateOptionsFrame()
        VS:CreateAutomationSettingsContents(CreateFrame("Frame"))
        VS.automationInputName:SetText("Draft")
        VS.lfgCheck:SetChecked(true)
        VS.lfgCheck:GetScript("OnClick")(VS.lfgCheck)
        assert.is_true(setting:GetChecked())
        setting:SetChecked(false)
        setting:GetScript("OnClick")(setting)
        assert.is_false(VS.lfgCheck:GetChecked())
        assert.equal("Draft", VS.automationInputName:GetText())
    end)

    it("adjusts the saved microphone level while soft-muted and restores it on unmute", function()
        assert(loadfile("VolumeSliders/MinimapBroker.lua"))("VolumeSliders", VS)
        VS:CreateOptionsFrame()
        local check = VS.sliders[mic].muteCheck
        check:SetChecked(true)
        check:GetScript("OnClick")(check)
        scrollVoice(mic, 1)
        assert.equal(0, C_VoiceChat.GetInputVolume())
        assert.is_true(check:GetChecked())
        assert.equal(60, db.voice["SavedVol_" .. mic])
        check:SetChecked(false)
        check:GetScript("OnClick")(check)
        assert.equal(60, C_VoiceChat.GetInputVolume())
        assert.equal(0.6, db.automation.persistedBaseline[mic])
    end)

    it("preserves stored voice fields without adding missing ones when editing a preset", function()
        local original = {
            name = "Existing Preset",
            volumes = { [master] = 0.6, [output] = 0.65, [mic] = 0 },
            ignored = { [mic] = true },
            mutes = { [mic] = true },
            modes = { [output] = "floor" },
        }
        db.automation.presets[1] = original
        VS:CreateOptionsFrame()
        VS:CreateAutomationSettingsContents(CreateFrame("Frame"))
        VS.automationPresetDropdown:SelectMenuButton(2) -- Existing Preset
        local slider = _G.VSPresetSliderMaster
        slider:GetScript("OnValueChanged")(slider, 0.3) -- The slider is inverted
        local saved = savePreset(1)

        assert.equal(0.7, saved.volumes[master])
        assert.equal(0.65, saved.volumes[output])
        assert.equal(0, saved.volumes[mic])
        assert.is_nil(saved.volumes.Voice_ChatDucking)
        assert.is_nil(saved.volumes.Voice_MicSensitivity)
        assert.same({ [mic] = true }, saved.ignored)
        assert.same({ [mic] = true }, saved.mutes)
        assert.same({ [output] = "floor" }, saved.modes)

        VS.presetDropdown:SelectMenuButton(2)
        assert.equal(65, C_VoiceChat.GetOutputVolume())
        assert.equal(55, C_VoiceChat.GetInputVolume())
    end)

    it("keeps the mic muted after switching from an existing preset to Create New Preset", function()
        db.automation.presets[1] = { name = "Existing Preset", volumes = { [mic] = 0.75 } }
        db.voice.MuteState_Voice_MicVolume = true
        C_VoiceChat.SetInputVolume(0)
        VS:CreateOptionsFrame()
        VS:CreateAutomationSettingsContents(CreateFrame("Frame"))

        VS.automationPresetDropdown:SelectMenuButton(2) -- Existing Preset
        VS.automationPresetDropdown:SelectMenuButton(1) -- Create New Preset
        local saved = savePreset(2)
        VS.presetDropdown:SelectMenuButton(3) -- Second preset, after the menu title

        assert.equal(saved, VS.session.activeRegistry.manual[2])
        assert.is_true(db.voice.MuteState_Voice_MicVolume)
        assert.equal(0, C_VoiceChat.GetInputVolume())
        assert.is_nil(saved.volumes[mic])
        assert.equal(0.75, db.automation.presets[1].volumes[mic])
    end)
end)
