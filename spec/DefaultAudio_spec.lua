local assert = require("luassert")

describe("Follow System Default Audio", function()
    local VS, cvars, frame, registeredEvents, restarts, availableDevices, outputDrivers, delayedEcho, delayedHardwareEcho, testToken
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
            cvars[name] = tostring(value)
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

        -- After the 3s cooldown expires, a subsequent hardware change triggers another refresh.
        outputDrivers = { "System Default", "Speakers" }
        FireEvent("SOUND_DEVICE_UPDATE")
        _G.AdvanceTime(0.5)
        assert.are.equal(2, restarts)

        _G.AdvanceTime(2)
        assert.are.equal(2, restarts)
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

        FireEvent("CVAR_UPDATE", "Sound_MusicVolume", "0.35")
        FireEvent("CVAR_UPDATE", "Sound_EnableMusic", "0")
        assert.are.equal(0.35, _G.VolumeSlidersMMDB.automation.persistedBaseline.Sound_MusicVolume)
        assert.are.equal("0", _G.VolumeSlidersMMDB.automation.persistedBaseline.Sound_MusicVolume_Mute)
    end)
end)
