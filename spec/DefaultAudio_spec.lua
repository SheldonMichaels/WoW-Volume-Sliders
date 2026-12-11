local assert = require("luassert")

describe("Follow System Default Audio", function()
    local VS, cvars, frame, registeredEvents, restarts, availableDevices, outputDrivers, delayedEcho, delayedHardwareEcho, testToken, formatCVarValue
    local originalGetCVar, originalSetCVar, originalRestartSound, originalMovieFrame
    local originalGetAvailableOutputDevices, originalGetNumDrivers, originalGetDriverName
    local deviceEvent = "VOICE_CHAT_OUTPUT_DEVICES_UPDATED"
    local activeDeviceEvent = "VOICE_CHAT_ACTIVE_OUTPUT_DEVICE_UPDATED"

    local function FireEvent(event, ...)
        if testToken and registeredEvents[event] then
            frame:GetScript("OnEvent")(frame, event, ...)
        end
    end

    local function SetDefaultDevice(deviceID)
        if not deviceID then
            availableDevices = {}
            return
        end
        availableDevices = {
            { deviceID = "dev-other", name = "Other Output", isSystemDefault = false },
            { deviceID = deviceID, name = deviceID, isSystemDefault = true },
        }
    end

    before_each(function()
        testToken = {}
        _G.VolumeSlidersMMDB = { automation = {}, hardware = { deviceVolumes = {} }, voice = {} }
        cvars = { Sound_OutputDriverIndex = "0", Sound_OutputDriverName = "System Default" }
        registeredEvents = {}
        restarts = 0
        delayedEcho = false
        delayedHardwareEcho = false
        formatCVarValue = nil
        outputDrivers = { "System Default", "Speakers" }
        SetDefaultDevice("dev-speakers")

        originalGetCVar, originalSetCVar = _G.GetCVar, _G.SetCVar
        originalRestartSound, originalMovieFrame = _G.Sound_GameSystem_RestartSoundSystem, _G.MovieFrame
        originalGetAvailableOutputDevices = _G.C_VoiceChat.GetAvailableOutputDevices
        originalGetNumDrivers = _G.Sound_GameSystem_GetNumOutputDrivers
        originalGetDriverName = _G.Sound_GameSystem_GetOutputDriverNameByIndex

        _G.C_VoiceChat.GetAvailableOutputDevices = function() return availableDevices end
        _G.Sound_GameSystem_GetNumOutputDrivers = function() return #outputDrivers end
        _G.Sound_GameSystem_GetOutputDriverNameByIndex = function(idx) return outputDrivers[idx + 1] end
        _G.GetCVar = function(name) return cvars[name] or "1" end
        _G.SetCVar = function(name, value)
            cvars[name] = formatCVarValue and formatCVarValue(name, value) or tostring(value)
            FireEvent("CVAR_UPDATE", name, cvars[name])
        end
        _G.Sound_GameSystem_RestartSoundSystem = function()
            restarts = restarts + 1
            _G.SetCVar("Sound_MasterVolume", 1)
            _G.SetCVar("Sound_MusicVolume", 1)
            _G.SetCVar("Sound_EnableMusic", 1)
            if delayedEcho then
                local token = testToken
                _G.C_Timer.After(0.05, function()
                    if token == testToken then FireEvent(deviceEvent) end
                end)
            else
                FireEvent(deviceEvent)
            end
            if delayedHardwareEcho then
                local token = testToken
                _G.C_Timer.After(0.05, function()
                    if token == testToken then FireEvent("SOUND_DEVICE_UPDATE") end
                end)
            else
                FireEvent("SOUND_DEVICE_UPDATE")
            end
        end

        VS = {}
        assert(loadfile("VolumeSliders/Core.lua"))("VolumeSliders", VS)
        VS.session.lastOutputDriver = "System Default"
        local createFrame = _G.CreateFrame
        _G.CreateFrame = function(...)
            frame = createFrame(...)
            frame.RegisterEvent = function(_, event) registeredEvents[event] = true end
            frame.UnregisterEvent = function(_, event) registeredEvents[event] = nil end
            frame.UnregisterAllEvents = function() registeredEvents = {} end
            return frame
        end
        assert(loadfile("VolumeSliders/Presets.lua"))("VolumeSliders", VS)
        _G.CreateFrame = createFrame
    end)

    after_each(function()
        _G.VolumeSlidersMMDB.automation.followSystemDefaultAudio = false
        VS.Presets:RefreshEventState()
        testToken = nil
        registeredEvents = {}
        VS:CancelHardwareRecovery()
        _G.GetCVar, _G.SetCVar = originalGetCVar, originalSetCVar
        _G.Sound_GameSystem_RestartSoundSystem, _G.MovieFrame = originalRestartSound, originalMovieFrame
        _G.C_VoiceChat.GetAvailableOutputDevices = originalGetAvailableOutputDevices
        _G.Sound_GameSystem_GetNumOutputDrivers = originalGetNumDrivers
        _G.Sound_GameSystem_GetOutputDriverNameByIndex = originalGetDriverName
    end)

    local function EnableSync()
        _G.VolumeSlidersMMDB.automation.followSystemDefaultAudio = true
        VS.Presets:RefreshEventState()
    end

    it("picks up a stable new default ID without a device event and restarts once", function()
        EnableSync()
        SetDefaultDevice("dev-headset")
        _G.AdvanceTime(3)
        _G.AdvanceTime(0.5)
        assert.equal(1, restarts)
        _G.AdvanceTime(9)
        _G.AdvanceTime(0.5)
        assert.equal(1, restarts)
    end)

    it("does not restart on missing, newly available, or disappearing device information", function()
        availableDevices = nil
        EnableSync()
        _G.AdvanceTime(3)
        SetDefaultDevice("dev-speakers")
        _G.AdvanceTime(3)
        _G.AdvanceTime(0.5)
        SetDefaultDevice("dev-headset")
        _G.AdvanceTime(3)
        availableDevices = nil
        _G.AdvanceTime(0.5)
        assert.equal(0, restarts)
    end)

    it("does not restart when voice is unavailable and output drivers stay static without engine events", function()
        availableDevices = nil
        outputDrivers = { "System Default", "Speakers (EX5)", "Dell S2716DG (NVIDIA High Definition Audio)" }
        VS.session.baselineVolumes.Sound_MasterVolume = 0.85
        cvars.Sound_MasterVolume = "0.85"
        EnableSync()

        for _ = 1, 240 do
            _G.AdvanceTime(0.25)
        end

        assert.are.equal(0, restarts)
        assert.are.equal("0", cvars.Sound_OutputDriverIndex)
        assert.are.equal("0.85", cvars.Sound_MasterVolume)
    end)

    it("recognizes a silent switch across a temporary gap in voice device readings", function()
        EnableSync()
        availableDevices = nil
        _G.AdvanceTime(3)
        SetDefaultDevice("dev-headset")
        _G.AdvanceTime(3)
        _G.AdvanceTime(0.5)
        assert.equal(1, restarts)
        availableDevices = nil
        _G.AdvanceTime(3)
        SetDefaultDevice("dev-headset")
        _G.AdvanceTime(3)
        _G.AdvanceTime(0.5)
        assert.equal(1, restarts)
    end)

    for _, hardwareFirst in ipairs({true, false}) do
        it("keeps a changed driver list when voice loses its ID, hardware first = " .. tostring(hardwareFirst), function()
            EnableSync()
            SetDefaultDevice("dev-headset")
            outputDrivers[3] = "Headset"
            if hardwareFirst then FireEvent("SOUND_DEVICE_UPDATE") end
            FireEvent(deviceEvent)
            if not hardwareFirst then FireEvent("SOUND_DEVICE_UPDATE") end
            availableDevices = nil
            _G.AdvanceTime(0.5)
            assert.equal(1, restarts)
            -- Audio already restarted on the new hardware while voice was unavailable.
            SetDefaultDevice("dev-headset")
            _G.AdvanceTime(4)
            _G.AdvanceTime(0.5)
            assert.equal(1, restarts)
        end)
    end

    it("coalesces manual requests without a device event or voice information", function()
        availableDevices = nil
        EnableSync()
        VS.session.baselineVolumes.Sound_MasterVolume = 0.4
        VS.Presets:RequestDefaultAudioRefresh()
        VS.Presets:RequestDefaultAudioRefresh()
        _G.AdvanceTime(0.5)
        _G.AdvanceTime(3)
        assert.equal(1, restarts)
        assert.equal(0.4, tonumber(cvars.Sound_MasterVolume))
    end)

    it("honors a manual request when an overlapping device ID change reverts", function()
        EnableSync()
        SetDefaultDevice("dev-headset")
        FireEvent(deviceEvent)
        VS.Presets:RequestDefaultAudioRefresh()
        SetDefaultDevice("dev-speakers")
        _G.AdvanceTime(0.5)
        assert.equal(1, restarts)
    end)

    it("keeps explicitly selected outputs and cancels the poll when disabled", function()
        EnableSync()
        cvars.Sound_OutputDriverIndex = "2"
        SetDefaultDevice("dev-headset")
        VS.Presets:RequestDefaultAudioRefresh()
        _G.AdvanceTime(3)
        _G.AdvanceTime(0.5)
        assert.equal(0, restarts)
        cvars.Sound_OutputDriverIndex = "0"
        _G.VolumeSlidersMMDB.automation.followSystemDefaultAudio = false
        VS.Presets:RefreshEventState()
        _G.C_VoiceChat.GetAvailableOutputDevices = function() error("unexpected poll after disable") end
        _G.AdvanceTime(6)
        assert.equal(0, restarts)
    end)

    it("coalesces device updates without zone triggers and restores active volumes and mutes", function()
        VS.session.baselineVolumes.Sound_MasterVolume = 0.6
        VS.session.baselineVolumes.Sound_MusicVolume = 0.8
        VS.Presets:RegisterActivePreset("manual", 1, {
            volumes = { Sound_MasterVolume = 0.3, Sound_MusicVolume = 0.2 },
            mutes = { Sound_MusicVolume = true },
        })
        EnableSync()

        assert.is_true(registeredEvents[deviceEvent])
        assert.is_true(registeredEvents[activeDeviceEvent])
        assert.is_true(registeredEvents.CVAR_UPDATE)
        assert.is_true(registeredEvents.SOUND_DEVICE_UPDATE)
        assert.is_nil(registeredEvents.ZONE_CHANGED)

        SetDefaultDevice("dev-headset")
        FireEvent(deviceEvent)
        FireEvent(deviceEvent)
        assert.are.equal(0, restarts)

        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)
        _G.AdvanceTime(2)

        assert.are.equal(1, restarts)
        assert.are.equal("0", cvars.Sound_OutputDriverIndex)
        assert.are.equal("0.3", cvars.Sound_MasterVolume)
        assert.are.equal("0.2", cvars.Sound_MusicVolume)
        assert.are.equal("0", cvars.Sound_EnableMusic)
        assert.are.equal(0.6, VS.session.baselineVolumes.Sound_MasterVolume)
        assert.are.equal(0.8, VS.session.baselineVolumes.Sound_MusicVolume)
    end)

    it("does not loop when delayed voice or hardware notifications arrive after restart", function()
        delayedEcho = true
        delayedHardwareEcho = true
        EnableSync()

        SetDefaultDevice("dev-headset")
        FireEvent(deviceEvent)
        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)

        for _ = 1, 16 do
            _G.AdvanceTime(0.5)
        end

        assert.are.equal(1, restarts)
    end)

    it("refreshes on SOUND_DEVICE_UPDATE when Voice Chat is unavailable and avoids echo loops", function()
        availableDevices = nil
        _G.C_VoiceChat.GetAvailableOutputDevices = function() return nil end
        delayedHardwareEcho = true
        EnableSync()

        outputDrivers = { "System Default", "Speakers", "Headset" }
        FireEvent("SOUND_DEVICE_UPDATE")
        assert.are.equal(0, restarts)

        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)

        for _ = 1, 10 do
            _G.AdvanceTime(0.5)
        end
        assert.are.equal(1, restarts)

        -- After the echo-suppression window and recovery finish, a subsequent hardware change triggers another refresh.
        outputDrivers = { "System Default", "Speakers" }
        FireEvent("SOUND_DEVICE_UPDATE")
        _G.AdvanceTime(0.5)
        assert.are.equal(2, restarts)

        _G.AdvanceTime(2)
        assert.are.equal(2, restarts)
    end)

    describe("driver list changes during restart cooldown", function()
        local function reportHeadset(connected)
            outputDrivers[3] = connected and "Headset" or nil
            FireEvent("SOUND_DEVICE_UPDATE")
        end

        before_each(function()
            availableDevices = nil
            delayedHardwareEcho = true
            EnableSync()
            reportHeadset(true)
            _G.AdvanceTime(0.5)
            assert.equal(1, restarts)
            reportHeadset(false)
        end)

        local function finishCooldown()
            for _ = 1, 4 do _G.AdvanceTime(0.5) end
            assert.equal(1, restarts)
            _G.AdvanceTime(0.5)
        end

        it("reconciles a second hardware change once without another notification", function()
            finishCooldown()
            assert.equal(2, restarts)
            for _ = 1, 12 do _G.AdvanceTime(0.5) end
            assert.equal(2, restarts)
        end)

        it("skips a hardware change that reverted before the cooldown ended", function()
            reportHeadset(true)
            finishCooldown()
            assert.equal(1, restarts)
        end)

        it("respects an explicit driver selected during the cooldown", function()
            cvars.Sound_OutputDriverIndex = "1"
            finishCooldown()
            assert.equal(1, restarts)
        end)

        it("discards an earlier cooldown when the option is disabled and re-enabled", function()
            _G.VolumeSlidersMMDB.automation.followSystemDefaultAudio = false
            VS.Presets:RefreshEventState()
            EnableSync()
            finishCooldown()
            assert.equal(1, restarts)
        end)
    end)

    it("ignores SOUND_DEVICE_UPDATE echoes caused by user or preset CVar writes", function()
        availableDevices = nil
        EnableSync()

        VS:MarkAudioCvarWrite()
        FireEvent("SOUND_DEVICE_UPDATE")
        _G.AdvanceTime(1.0)
        assert.are.equal(0, restarts)

        VS.session.isSettingInternal = true
        FireEvent("SOUND_DEVICE_UPDATE")
        VS.session.isSettingInternal = false
        _G.AdvanceTime(1.0)
        assert.are.equal(0, restarts)
    end)

    it("refreshes on voice device events even when WoW reports a constant default deviceID", function()
        SetDefaultDevice("Default System Device")
        EnableSync()

        FireEvent(deviceEvent)
        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)

        -- Repeat events within the cooldown window do not loop.
        FireEvent(activeDeviceEvent)
        _G.AdvanceTime(1.0)
        assert.are.equal(1, restarts)

        -- Once cooldown passes, active-device updates also trigger a refresh.
        _G.AdvanceTime(2.5)
        FireEvent(activeDeviceEvent)
        _G.AdvanceTime(0.5)
        assert.are.equal(2, restarts)
    end)

    it("skips restarting when a changed default ID switches back before the debounce completes", function()
        EnableSync()

        SetDefaultDevice("dev-headset")
        FireEvent(deviceEvent)
        SetDefaultDevice("dev-speakers")
        FireEvent(deviceEvent)

        _G.AdvanceTime(1.0)
        assert.are.equal(0, restarts)
    end)

    it("queues a real second switch that arrives during recovery until recovery finishes", function()
        EnableSync()

        SetDefaultDevice("dev-headset")
        FireEvent(deviceEvent)
        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)
        assert.is_true(VS.session.isHardwareColdBoot)

        -- User switches back to speakers mid-recovery.
        _G.AdvanceTime(0.5)
        SetDefaultDevice("dev-speakers")
        FireEvent(deviceEvent)

        -- Must wait until the active 2s recovery completes before restarting again.
        _G.AdvanceTime(0.5)
        _G.AdvanceTime(0.5)
        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)
        assert.is_false(VS.session.isHardwareColdBoot)

        _G.AdvanceTime(0.5)
        assert.are.equal(2, restarts)
    end)

    it("ignores updates when disabled or when an explicit device is selected", function()
        VS.Presets:RefreshEventState()
        assert.is_nil(registeredEvents[deviceEvent])
        assert.is_nil(registeredEvents[activeDeviceEvent])
        SetDefaultDevice("dev-headset")
        FireEvent(deviceEvent)

        EnableSync()
        cvars.Sound_OutputDriverIndex = "2"
        SetDefaultDevice("dev-usb")
        FireEvent(deviceEvent)
        FireEvent(activeDeviceEvent)
        FireEvent("SOUND_DEVICE_UPDATE")
        _G.AdvanceTime(0.5)

        assert.are.equal(0, restarts)
        assert.are.equal("2", cvars.Sound_OutputDriverIndex)
    end)

    it("rechecks the selected device and setting before restarting", function()
        EnableSync()
        SetDefaultDevice("dev-headset")
        FireEvent(deviceEvent)
        cvars.Sound_OutputDriverIndex = "2"
        _G.AdvanceTime(0.5)
        assert.are.equal(0, restarts)

        cvars.Sound_OutputDriverIndex = "0"
        SetDefaultDevice("dev-usb")
        FireEvent(deviceEvent)
        _G.VolumeSlidersMMDB.automation.followSystemDefaultAudio = false
        VS.Presets:RefreshEventState()
        _G.AdvanceTime(0.5)
        assert.are.equal(0, restarts)
        assert.is_nil(registeredEvents[deviceEvent])
        assert.is_nil(registeredEvents[activeDeviceEvent])
        assert.is_nil(registeredEvents.SOUND_DEVICE_UPDATE)
        assert.is_true(registeredEvents.CVAR_UPDATE)

        _G.SetCVar("Sound_OutputDriverName", "USB")
        assert.is_false(VS.session.isHardwareColdBoot)
    end)

    it("defers a refresh until a cinematic ends", function()
        EnableSync()
        local moviePlaying = true
        _G.MovieFrame = { IsShown = function() return moviePlaying end }
        SetDefaultDevice("dev-headset")
        FireEvent(deviceEvent)
        _G.AdvanceTime(0.5)
        assert.are.equal(0, restarts)

        moviePlaying = false
        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)
    end)

    it("uses the volume for a manual device selection during automatic recovery", function()
        EnableSync()
        SetDefaultDevice("dev-headset")
        FireEvent(deviceEvent)
        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)

        cvars.Sound_OutputDriverIndex = "2"
        VS:StartHardwareRecovery(0.4, "Headset")
        _G.AdvanceTime(2)

        assert.are.equal("2", cvars.Sound_OutputDriverIndex)
        assert.are.equal("0.4", cvars.Sound_MasterVolume)
    end)

    it("keeps a manual Master wheel adjustment made during device recovery", function()
        cvars.Sound_MasterVolume = "0.70"
        _G.VolumeSlidersMMDB.toggles = {}
        VS:StartHardwareRecovery(0.4, "Headset")
        VS:AdjustVolume(1, 0.05)
        _G.AdvanceTime(2)
        assert.equal(0.75, tonumber(cvars.Sound_MasterVolume))
        assert.equal(0.75, VS.session.baselineVolumes.Sound_MasterVolume)
    end)

    it("lets a Blizzard UI device selection supersede automatic recovery", function()
        _G.VolumeSlidersMMDB.automation.enableDeviceVolumes = true
        _G.VolumeSlidersMMDB.hardware.deviceVolumes["Headset"] = 0.4
        VS.session.baselineVolumes.Sound_MasterVolume = 0.6

        local sliderText = "60%"
        VS.SetMasterSliderLocked = function(_, isLocked)
            sliderText = isLocked and "|cff888888Switching...|r" or VS:FormatVolumeValue(_G.GetCVar("Sound_MasterVolume"))
        end

        EnableSync()
        SetDefaultDevice("dev-headset")
        FireEvent(deviceEvent)
        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)
        assert.are.equal("|cff888888Switching...|r", sliderText)

        -- Simulate selecting Headset in Blizzard's settings mid-recovery.
        cvars.Sound_OutputDriverIndex = "2"
        _G.SetCVar("Sound_OutputDriverName", "Headset")
        _G.AdvanceTime(2)

        assert.are.equal("2", cvars.Sound_OutputDriverIndex)
        assert.are.equal("0.4", cvars.Sound_MasterVolume)
        assert.are.equal("40%", sliderText)
    end)

    it("ignores unrelated CVAR_UPDATE events when sync keeps CVar tracking active", function()
        _G.VolumeSlidersMMDB.automation.persistedBaseline = {}
        EnableSync()

        FireEvent("CVAR_UPDATE", "cameraDistanceMaxZoomFactor", "2.6")
        FireEvent("CVAR_UPDATE", "Sound_ListenerAtCharacter", "0")
        assert.is_nil(_G.VolumeSlidersMMDB.automation.persistedBaseline.cameraDistanceMaxZoomFactor)
        assert.is_nil(_G.VolumeSlidersMMDB.automation.persistedBaseline.Sound_ListenerAtCharacter)

        _G.SetCVar("Sound_MusicVolume", 0.35)
        _G.SetCVar("Sound_EnableMusic", 0)
        assert.are.equal(0.35, _G.VolumeSlidersMMDB.automation.persistedBaseline.Sound_MusicVolume)
        assert.are.equal("0", _G.VolumeSlidersMMDB.automation.persistedBaseline.Sound_MusicVolume_Mute)
    end)

    it("preserves a Blizzard Music volume change when a Master-only preset takes effect while idle", function()
        local preset = { volumes = { Sound_MasterVolume = 0.4 } }
        local automation = _G.VolumeSlidersMMDB.automation
        automation.presets = { preset }
        VS.session.baselineVolumes.Sound_MusicVolume = 0.70
        cvars.Sound_MusicVolume = "0.70"
        VS.Presets:RefreshEventState()

        _G.SetCVar("Sound_MusicVolume", 0.25)
        VS.Presets:TogglePreset(preset, 1)

        assert.are.equal("0.4", cvars.Sound_MasterVolume)
        assert.are.equal("0.25", cvars.Sound_MusicVolume)
        assert.are.equal(0.25, VS.session.baselineVolumes.Sound_MusicVolume)
        assert.are.equal(0.25, automation.persistedBaseline.Sound_MusicVolume)
    end)

    it("preserves Blizzard Music mute and unmute changes while automation is idle", function()
        local preset = { volumes = { Sound_MasterVolume = 0.4 } }
        local automation = _G.VolumeSlidersMMDB.automation
        automation.presets = { preset }
        VS.session.baselineMutes.Sound_MusicVolume = "1"
        VS.Presets:RefreshEventState()

        _G.SetCVar("Sound_EnableMusic", 0)
        VS.Presets:TogglePreset(preset, 1)
        assert.are.equal("0", cvars.Sound_EnableMusic)
        assert.are.equal("0", VS.session.baselineMutes.Sound_MusicVolume)
        assert.are.equal("0", automation.persistedBaseline.Sound_MusicVolume_Mute)

        VS.Presets:TogglePreset(preset, 1)
        _G.SetCVar("Sound_EnableMusic", 1)
        VS.Presets:TogglePreset(preset, 1)
        assert.are.equal("1", cvars.Sound_EnableMusic)
        assert.are.equal("1", VS.session.baselineMutes.Sound_MusicVolume)
        assert.are.equal("1", automation.persistedBaseline.Sound_MusicVolume_Mute)
    end)

    it("ignores delayed notifications for a preset's own volume and mute changes", function()
        VS.session.baselineVolumes.Sound_MusicVolume = 0.7
        VS.session.baselineMutes.Sound_MusicVolume = "1"
        cvars.Sound_MusicVolume = "0.7"
        EnableSync()

        local preset = { volumes = { Sound_MusicVolume = 0.2 }, mutes = { Sound_MusicVolume = true } }
        VS.Presets:TogglePreset(preset, 1)
        assert.are.equal("0.2", cvars.Sound_MusicVolume)
        assert.are.equal("0", cvars.Sound_EnableMusic)
        assert.is_false(VS.session.isSettingInternal)
        FireEvent("CVAR_UPDATE", "Sound_MusicVolume", "0.2")
        FireEvent("CVAR_UPDATE", "Sound_EnableMusic", "0")

        assert.are.equal(0.7, VS.session.baselineVolumes.Sound_MusicVolume)
        assert.are.equal("1", VS.session.baselineMutes.Sound_MusicVolume)
        assert.is_nil(VS.session.manualOverrides.Sound_MusicVolume)
        VS.Presets:TogglePreset(preset, 1)
        assert.are.equal("0.7", cvars.Sound_MusicVolume)
        assert.are.equal("1", cvars.Sound_EnableMusic)
    end)

    it("ignores stale preset notifications after newer Blizzard changes", function()
        EnableSync()
        local preset = { volumes = { Sound_MusicVolume = 0.2 }, mutes = { Sound_MusicVolume = true } }
        VS.Presets:TogglePreset(preset, 1)
        VS.Presets:TogglePreset(preset, 1)

        _G.SetCVar("Sound_MusicVolume", 0.25)
        _G.SetCVar("Sound_EnableMusic", 0)
        _G.SetCVar("Sound_EnableMusic", 1)
        FireEvent("CVAR_UPDATE", "Sound_MusicVolume", "0.2")
        FireEvent("CVAR_UPDATE", "Sound_EnableMusic", "0")

        assert.are.equal(0.25, VS.session.baselineVolumes.Sound_MusicVolume)
        assert.are.equal("1", VS.session.baselineMutes.Sound_MusicVolume)
    end)

    it("ignores CVar notifications during hardware recovery and delayed writes after it finishes", function()
        VS.session.baselineVolumes.Sound_MasterVolume = 0.6
        VS.session.baselineMutes.Sound_MusicVolume = "1"
        EnableSync()
        VS:StartHardwareRecovery(0.4, "Headset")
        assert.is_true(VS.session.isHardwareColdBoot)

        _G.SetCVar("Sound_MasterVolume", 1)
        _G.SetCVar("Sound_EnableMusic", 0)
        assert.are.equal(0.6, VS.session.baselineVolumes.Sound_MasterVolume)
        assert.are.equal("1", VS.session.baselineMutes.Sound_MusicVolume)

        _G.AdvanceTime(2)
        assert.is_false(VS.session.isHardwareColdBoot)
        assert.are.equal("0.4", cvars.Sound_MasterVolume)
        FireEvent("CVAR_UPDATE", "Sound_MasterVolume", "0.4")
        assert.are.equal(0.6, VS.session.baselineVolumes.Sound_MasterVolume)
    end)

    it("queues and performs two restarts for rapid A -> B -> A between plugged-in devices when Voice Chat is unavailable", function()
        availableDevices = nil
        outputDrivers = { "System Default", "Speakers", "Headset" }
        VS.session.baselineVolumes.Sound_MasterVolume = 0.4
        EnableSync()

        FireEvent("SOUND_DEVICE_UPDATE")
        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)
        assert.is_true(VS.session.isHardwareColdBoot)

        -- User switches back ~1s after restart (past 0.75s echo suppression, mid-recovery).
        _G.AdvanceTime(0.5)
        _G.AdvanceTime(0.5)
        FireEvent("SOUND_DEVICE_UPDATE")
        assert.are.equal(1, restarts)

        -- Must wait until 2s recovery completes before the second restart runs.
        _G.AdvanceTime(0.5)
        _G.AdvanceTime(0.5)
        assert.is_false(VS.session.isHardwareColdBoot)
        assert.are.equal(1, restarts)

        _G.AdvanceTime(0.5)
        assert.are.equal(2, restarts)

        _G.AdvanceTime(2.0)
        _G.AdvanceTime(3.0)
        assert.are.equal(2, restarts)
        assert.are.equal("0.4", cvars.Sound_MasterVolume)
    end)

    it("queues and performs two restarts for rapid A -> B -> A when Voice Chat reports a constant placeholder deviceID", function()
        SetDefaultDevice("Default System Device")
        EnableSync()

        FireEvent(deviceEvent)
        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)
        assert.is_true(VS.session.isHardwareColdBoot)

        -- User switches back ~1s after restart while deviceID stays constant.
        _G.AdvanceTime(1.0)
        FireEvent(activeDeviceEvent)
        assert.are.equal(1, restarts)

        _G.AdvanceTime(1.0)
        assert.is_false(VS.session.isHardwareColdBoot)
        assert.are.equal(1, restarts)

        _G.AdvanceTime(0.5)
        assert.are.equal(2, restarts)

        _G.AdvanceTime(5.0)
        assert.are.equal(2, restarts)
    end)

    it("trips the circuit breaker on repeated delayed ambiguous echoes and keeps proven or manual refreshes working", function()
        availableDevices = nil
        local baseRestart = _G.Sound_GameSystem_RestartSoundSystem
        local emitDelayedAmbiguousEcho = true
        _G.Sound_GameSystem_RestartSoundSystem = function()
            baseRestart()
            if emitDelayedAmbiguousEcho then
                local token = testToken
                _G.C_Timer.After(0.8, function()
                    if token == testToken then FireEvent("SOUND_DEVICE_UPDATE") end
                end)
            end
        end
        EnableSync()

        FireEvent("SOUND_DEVICE_UPDATE")
        for _ = 1, 60 do
            _G.AdvanceTime(0.1)
        end

        assert.are.equal(2, restarts)

        -- While locked out (lockout lasts 6s from ~3.8s), an ambiguous event is ignored.
        emitDelayedAmbiguousEcho = false
        FireEvent("SOUND_DEVICE_UPDATE")
        _G.AdvanceTime(0.5)
        assert.are.equal(2, restarts)

        -- Manual requests still bypass the ambiguous circuit breaker during lockout.
        VS.Presets:RequestDefaultAudioRefresh()
        _G.AdvanceTime(0.5)
        assert.are.equal(3, restarts)

        -- After the lockout expires and recovery ends, ambiguous refreshes work again.
        _G.AdvanceTime(4.0)
        FireEvent("SOUND_DEVICE_UPDATE")
        _G.AdvanceTime(0.5)
        assert.are.equal(4, restarts)
    end)

    it("resets circuit-breaker state when followSystemDefaultAudio is toggled off", function()
        availableDevices = nil
        local baseRestart = _G.Sound_GameSystem_RestartSoundSystem
        local emitEcho = true
        _G.Sound_GameSystem_RestartSoundSystem = function()
            baseRestart()
            if emitEcho then
                local token = testToken
                _G.C_Timer.After(0.8, function()
                    if token == testToken then FireEvent("SOUND_DEVICE_UPDATE") end
                end)
            end
        end
        EnableSync()

        FireEvent("SOUND_DEVICE_UPDATE")
        for _ = 1, 60 do
            _G.AdvanceTime(0.1)
        end
        assert.are.equal(2, restarts)

        -- Toggle off and back on during lockout to clear the circuit-breaker state.
        emitEcho = false
        _G.VolumeSlidersMMDB.automation.followSystemDefaultAudio = false
        VS.Presets:RefreshEventState()
        EnableSync()

        FireEvent("SOUND_DEVICE_UPDATE")
        _G.AdvanceTime(0.5)
        assert.are.equal(3, restarts)
    end)

    it("filters a delayed SOUND_DEVICE_UPDATE right after end-of-recovery CVar restore", function()
        availableDevices = nil
        VS.session.baselineVolumes.Sound_MasterVolume = 0.4
        EnableSync()

        -- Path 1: preset/baseline recovery where a CVar drifts late and is restored at end of recovery.
        FireEvent("SOUND_DEVICE_UPDATE")
        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)

        _G.AdvanceTime(1.5)
        assert.is_true(VS.session.isHardwareColdBoot)
        cvars.Sound_MasterVolume = "1"
        _G.AdvanceTime(0.5)
        assert.is_false(VS.session.isHardwareColdBoot)
        assert.are.equal("0.4", cvars.Sound_MasterVolume)

        _G.AdvanceTime(0.1)
        FireEvent("SOUND_DEVICE_UPDATE")
        _G.AdvanceTime(3.0)
        assert.are.equal(1, restarts)

        -- Path 2: direct StartHardwareRecovery with stable mid-recovery ticks and late drift at end of recovery.
        VS:StartHardwareRecovery(0.35, "Headset")
        _G.AdvanceTime(0.5)
        local writeAtTick1 = VS.session.lastAudioCvarWriteAt
        assert.is_not_nil(writeAtTick1)
        _G.AdvanceTime(1.0)
        -- Stable ticks at 1.0s and 1.5s do not refresh lastAudioCvarWriteAt.
        assert.are.equal(writeAtTick1, VS.session.lastAudioCvarWriteAt)

        cvars.Sound_MasterVolume = "1"
        _G.AdvanceTime(0.5)
        assert.is_false(VS.session.isHardwareColdBoot)
        assert.are.equal("0.35", cvars.Sound_MasterVolume)
        assert.is_true(VS.session.lastAudioCvarWriteAt > writeAtTick1)

        _G.AdvanceTime(0.1)
        FireEvent("SOUND_DEVICE_UPDATE")
        _G.AdvanceTime(3.0)
        assert.are.equal(1, restarts)
    end)

    it("filters a delayed SOUND_DEVICE_UPDATE after mid-recovery tick-2 CVar drift correction", function()
        availableDevices = nil
        VS.session.baselineVolumes.Sound_MasterVolume = 0.4
        EnableSync()

        FireEvent("SOUND_DEVICE_UPDATE")
        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)
        assert.is_true(VS.session.isHardwareColdBoot)

        -- Tick 1 (+0.5s) restores baseline; simulate WoW drifting the CVar again before tick 2 (~1.0s).
        _G.AdvanceTime(0.5)
        _G.AdvanceTime(0.4)
        assert.is_true(VS.session.isHardwareColdBoot)
        assert.are.equal("0.4", cvars.Sound_MasterVolume)
        cvars.Sound_MasterVolume = "1"

        -- Tick 2 (+1.0s into recovery, past 0.75s echo suppression) corrects the drift.
        _G.AdvanceTime(0.1)
        assert.are.equal("0.4", cvars.Sound_MasterVolume)

        -- A delayed SOUND_DEVICE_UPDATE ~0.05s later must be filtered by recentUserWrite.
        _G.AdvanceTime(0.05)
        FireEvent("SOUND_DEVICE_UPDATE")

        _G.AdvanceTime(3.0)
        assert.is_false(VS.session.isHardwareColdBoot)
        assert.are.equal(1, restarts)
    end)

    it("treats 32-bit float CVar readbacks as unchanged during recovery and preserves rapid A -> B -> A", function()
        availableDevices = nil
        formatCVarValue = function(_, value)
            if tonumber(value) == 0.4 then
                return "0.40000000596046"
            end
            return tostring(value)
        end

        -- Direct StartHardwareRecovery: ticks 2, 3, and 4 must not rewrite or refresh lastAudioCvarWriteAt.
        VS:StartHardwareRecovery(0.4, "Headset")
        _G.AdvanceTime(0.5)
        local directWriteAtTick1 = VS.session.lastAudioCvarWriteAt
        assert.is_not_nil(directWriteAtTick1)
        assert.are.equal("0.40000000596046", cvars.Sound_MasterVolume)

        _G.AdvanceTime(0.5)
        assert.are.equal(directWriteAtTick1, VS.session.lastAudioCvarWriteAt)
        _G.AdvanceTime(0.5)
        assert.are.equal(directWriteAtTick1, VS.session.lastAudioCvarWriteAt)
        _G.AdvanceTime(0.5)
        assert.is_false(VS.session.isHardwareColdBoot)
        assert.are.equal(directWriteAtTick1, VS.session.lastAudioCvarWriteAt)

        -- Follow System Default Audio rapid A -> B -> A with 32-bit float baseline readback.
        VS.session.baselineVolumes.Sound_MasterVolume = 0.4
        VS.session.lastAudioCvarWriteAt = nil
        cvars.Sound_MasterVolume = "0.40000000596046"
        EnableSync()

        FireEvent("SOUND_DEVICE_UPDATE")
        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)
        assert.is_true(VS.session.isHardwareColdBoot)

        _G.AdvanceTime(0.5)
        local presetWriteAtTick1 = VS.session.lastAudioCvarWriteAt
        assert.is_not_nil(presetWriteAtTick1)
        assert.are.equal("0.40000000596046", cvars.Sound_MasterVolume)

        _G.AdvanceTime(0.5)
        assert.are.equal(presetWriteAtTick1, VS.session.lastAudioCvarWriteAt)

        FireEvent("SOUND_DEVICE_UPDATE")
        _G.AdvanceTime(0.5)
        _G.AdvanceTime(0.5)
        assert.is_false(VS.session.isHardwareColdBoot)
        assert.are.equal(1, restarts)

        _G.AdvanceTime(0.5)
        assert.are.equal(2, restarts)

        _G.AdvanceTime(2.0)
        assert.are.equal(2, restarts)
        assert.are.equal("0.40000000596046", cvars.Sound_MasterVolume)
    end)
end)
