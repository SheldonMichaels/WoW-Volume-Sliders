local assert = require("luassert")

describe("Follow System Default Audio", function()
    local VS, cvars, frame, registeredEvents, restarts, availableDevices, delayedEcho
    local originalGetCVar, originalSetCVar, originalRestartSound, originalMovieFrame, originalGetAvailableOutputDevices
    local deviceEvent = "VOICE_CHAT_OUTPUT_DEVICES_UPDATED"

    local function FireEvent(event, ...)
        if registeredEvents[event] then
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
        _G.VolumeSlidersMMDB = { automation = {}, hardware = { deviceVolumes = {} }, voice = {} }
        cvars = { Sound_OutputDriverIndex = "0", Sound_OutputDriverName = "System Default" }
        registeredEvents = {}
        restarts = 0
        delayedEcho = false
        SetDefaultDevice("dev-speakers")

        originalGetCVar, originalSetCVar = _G.GetCVar, _G.SetCVar
        originalRestartSound, originalMovieFrame = _G.Sound_GameSystem_RestartSoundSystem, _G.MovieFrame
        originalGetAvailableOutputDevices = _G.C_VoiceChat.GetAvailableOutputDevices
        _G.C_VoiceChat.GetAvailableOutputDevices = function() return availableDevices end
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
                _G.C_Timer.After(0.05, function() FireEvent(deviceEvent) end)
            else
                FireEvent(deviceEvent)
            end
        end

        VS = {}
        assert(loadfile("VolumeSliders/Core.lua"))("VolumeSliders", VS)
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
        VS:CancelHardwareRecovery()
        _G.GetCVar, _G.SetCVar = originalGetCVar, originalSetCVar
        _G.Sound_GameSystem_RestartSoundSystem, _G.MovieFrame = originalRestartSound, originalMovieFrame
        _G.C_VoiceChat.GetAvailableOutputDevices = originalGetAvailableOutputDevices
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

    it("does not loop when a delayed device notification arrives after restart", function()
        delayedEcho = true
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

    it("skips restarting when the default switches back before the debounce completes", function()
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

    it("pauses automatic refresh when no usable default device ID is available", function()
        EnableSync()

        availableDevices = nil
        FireEvent(deviceEvent)
        _G.AdvanceTime(1.0)
        assert.are.equal(0, restarts)

        availableDevices = {}
        FireEvent(deviceEvent)
        _G.AdvanceTime(1.0)
        assert.are.equal(0, restarts)

        availableDevices = { { deviceID = "dev-speakers", isSystemDefault = false } }
        FireEvent(deviceEvent)
        _G.AdvanceTime(1.0)
        assert.are.equal(0, restarts)
    end)

    it("seeds on the first usable default device ID without restarting", function()
        availableDevices = nil
        EnableSync()

        SetDefaultDevice("dev-speakers")
        FireEvent(deviceEvent)
        _G.AdvanceTime(1.0)
        assert.are.equal(0, restarts)

        SetDefaultDevice("dev-headset")
        FireEvent(deviceEvent)
        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)
    end)

    it("ignores updates when disabled or when an explicit device is selected", function()
        VS.Presets:RefreshEventState()
        assert.is_nil(registeredEvents[deviceEvent])
        SetDefaultDevice("dev-headset")
        FireEvent(deviceEvent)

        EnableSync()
        cvars.Sound_OutputDriverIndex = "2"
        SetDefaultDevice("dev-usb")
        FireEvent(deviceEvent)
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
    end)

    it("keeps the pending refresh when an older callback fires after re-enabling sync", function()
        EnableSync()
        SetDefaultDevice("dev-headset")
        FireEvent(deviceEvent)
        _G.AdvanceTime(0.25)

        _G.VolumeSlidersMMDB.automation.followSystemDefaultAudio = false
        VS.Presets:RefreshEventState()
        EnableSync()
        SetDefaultDevice("dev-usb")
        FireEvent(deviceEvent)
        _G.AdvanceTime(0.25)

        local originalAfter = _G.C_Timer.After
        local extraTimers = 0
        _G.C_Timer.After = function(...)
            extraTimers = extraTimers + 1
            originalAfter(...)
        end
        FireEvent(deviceEvent)
        _G.C_Timer.After = originalAfter
        _G.AdvanceTime(1)

        assert.are.equal(0, extraTimers)
        assert.are.equal(1, restarts)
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
