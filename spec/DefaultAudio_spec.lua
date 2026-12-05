local assert = require("luassert")

describe("Follow System Default Audio", function()
    local VS, cvars, frame, registeredEvents, restarts
    local originalGetCVar, originalSetCVar, originalRestartSound, originalMovieFrame
    local deviceEvent = "VOICE_CHAT_OUTPUT_DEVICES_UPDATED"

    local function FireEvent(event, ...)
        if registeredEvents[event] then
            frame:GetScript("OnEvent")(frame, event, ...)
        end
    end

    before_each(function()
        _G.VolumeSlidersMMDB = { automation = {}, hardware = { deviceVolumes = {} }, voice = {} }
        cvars = { Sound_OutputDriverIndex = "0", Sound_OutputDriverName = "System Default" }
        registeredEvents = {}
        restarts = 0

        originalGetCVar, originalSetCVar = _G.GetCVar, _G.SetCVar
        originalRestartSound, originalMovieFrame = _G.Sound_GameSystem_RestartSoundSystem, _G.MovieFrame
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
            FireEvent(deviceEvent)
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
        assert.is_nil(registeredEvents.ZONE_CHANGED)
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

    it("ignores updates when disabled or when an explicit device is selected", function()
        VS.Presets:RefreshEventState()
        assert.is_nil(registeredEvents[deviceEvent])
        FireEvent(deviceEvent)

        EnableSync()
        cvars.Sound_OutputDriverIndex = "2"
        FireEvent(deviceEvent)
        _G.AdvanceTime(0.5)

        assert.are.equal(0, restarts)
        assert.are.equal("2", cvars.Sound_OutputDriverIndex)
    end)

    it("rechecks the selected device and setting before restarting", function()
        EnableSync()
        FireEvent(deviceEvent)
        cvars.Sound_OutputDriverIndex = "2"
        _G.AdvanceTime(0.5)
        assert.are.equal(0, restarts)

        cvars.Sound_OutputDriverIndex = "0"
        FireEvent(deviceEvent)
        _G.VolumeSlidersMMDB.automation.followSystemDefaultAudio = false
        VS.Presets:RefreshEventState()
        _G.AdvanceTime(0.5)
        assert.are.equal(0, restarts)
        assert.is_nil(registeredEvents[deviceEvent])
    end)

    it("defers a refresh until a cinematic ends", function()
        EnableSync()
        local moviePlaying = true
        _G.MovieFrame = { IsShown = function() return moviePlaying end }
        FireEvent(deviceEvent)
        _G.AdvanceTime(0.5)
        assert.are.equal(0, restarts)

        moviePlaying = false
        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)
    end)

    it("uses the volume for a manual device selection during automatic recovery", function()
        EnableSync()
        FireEvent(deviceEvent)
        _G.AdvanceTime(0.5)
        assert.are.equal(1, restarts)

        cvars.Sound_OutputDriverIndex = "2"
        VS:StartHardwareRecovery(0.4, "Headset")
        _G.AdvanceTime(2)

        assert.are.equal("2", cvars.Sound_OutputDriverIndex)
        assert.are.equal("0.4", cvars.Sound_MasterVolume)
    end)
end)
