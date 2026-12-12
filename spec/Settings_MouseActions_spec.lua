-------------------------------------------------------------------------------
-- spec/Settings_MouseActions_spec.lua
-------------------------------------------------------------------------------

describe("VolumeSliders Settings MouseActions Module", function()
    local VS

    before_each(function()
        VS = {
            AddTooltip = function() end,
            RefreshMouseActionsUI = function() end, -- Will be overwritten by module
        }
        _G.VolumeSlidersMMDB = {
            layout = {
                mouseActions = {
                    sliders = {
                        { trigger = "LeftButton", effect = "ADJUST_5" }
                    },
                    scrollWheel = {
                        { trigger = "None", effect = "ADJUST_1" }
                    }
                }
            },
            minimap = {
                mouseActions = {
                    { trigger = "LeftButton", effect = "TOGGLE_WINDOW" }
                }
            },
            automation = {
                presets = {
                    { name = "Test Preset" }
                }
            }
        }

        -- Load dependencies
        local fCore = assert(loadfile("VolumeSliders/Core.lua"))
        fCore("VolumeSliders", VS)

        local fMouse = assert(loadfile("VolumeSliders/Settings_MouseActions.lua"))
        fMouse("VolumeSliders", VS)
    end)

    local function buildAndFindRows()
        local create = _G.CreateFrame
        local rows = {}
        _G.CreateFrame = function(...)
            local frame = create(...)
            table.insert(rows, frame)
            return frame
        end
        VS:CreateMouseActionsSettingsContents(create("Frame"))
        _G.CreateFrame = create
        return rows
    end

    it("preserves the mouse button when editing a compound modifier", function()
        local binding = VolumeSlidersMMDB.layout.mouseActions.sliders[1]
        binding.trigger = "Shift+Alt+RightButton"
        for _, row in ipairs(buildAndFindRows()) do
            if row.key == "sliders" and row.effId == binding.effect then
                assert.equal("Right Click", row.btnDrop:GetDefaultText())
                row.modDrop:GenerateMenu()
                row.modDrop:SelectMenuButton(3)
                assert.equal("Ctrl+RightButton", binding.trigger)
                return
            end
        end
        error("Missing slider action")
    end)

    it("rejects duplicate wheel bindings even for two volume actions", function()
        local actions = {
            { trigger = "Scroll", effect = "SCROLL_VOLUME", stringTarget = "Sound_MasterVolume" },
            { trigger = "Shift+Scroll", effect = "SCROLL_VOLUME", stringTarget = "Sound_MusicVolume" }
        }
        VolumeSlidersMMDB.minimap.mouseActions = actions
        for _, row in ipairs(buildAndFindRows()) do
            local button = row.captureBtn
            if button and button:GetText() == "Shift+Scroll" then
                button:GetScript("OnClick")(button, "LeftButton")
                button:GetScript("OnMouseWheel")(button, 1)
                assert.equal("Shift+Scroll", actions[2].trigger)
                assert.is_false(button.isCapturing)
                return
            end
        end
        error("Missing minimap action")
    end)

    it("CreateMouseActionsSettingsContents should initialize UI components", function()
        local parent = CreateFrame("Frame")
        VS:CreateMouseActionsSettingsContents(parent)

        assert.is_not_nil(_G.VSMouseActionsSettingsScrollFrame)
        assert.is_not_nil(_G.VSMouseActionsSettingsContentFrame)
    end)

    it("RefreshMouseActionsUI should update dropdown default text", function()
        local parent = CreateFrame("Frame")
        VS:CreateMouseActionsSettingsContents(parent)

        -- In our module, RefreshMouseActionsUI is set on VS
        assert.is_not_nil(VS.RefreshMouseActionsUI)

        -- Trigger refresh (already called at end of Init)
        VS.RefreshMouseActionsUI()
        assert.are.equal("ADJUST_5", _G.VolumeSlidersMMDB.layout.mouseActions.sliders[1].effect)
        assert.are.equal("TOGGLE_WINDOW", _G.VolumeSlidersMMDB.minimap.mouseActions[1].effect)
    end)

    it("RefreshMouseActionsUI is idempotent for existing bindings", function()
        local parent = CreateFrame("Frame")
        VS:CreateMouseActionsSettingsContents(parent)

        VS.RefreshMouseActionsUI()
        VS.RefreshMouseActionsUI()

        assert.are.equal(1, #_G.VolumeSlidersMMDB.layout.mouseActions.sliders)
        assert.are.equal(1, #_G.VolumeSlidersMMDB.layout.mouseActions.scrollWheel)
        assert.are.equal(1, #_G.VolumeSlidersMMDB.minimap.mouseActions)
    end)
end)
