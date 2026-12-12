describe("Window resize persistence", function()
    local VS, popup

    before_each(function()
        local name
        name, VS = CreateAddonContext()
        for _, module in ipairs({ "Core", "Appearance", "SliderWidgets", "Presets", "PopupFrame" }) do
            assert(loadfile("VolumeSliders/" .. module .. ".lua"))(name, VS)
        end
        _G.VolumeSlidersMMDB = VS.DEFAULT_DB
        VolumeSlidersMMDB.appearance.windowWidth = 500
        VolumeSlidersMMDB.appearance.windowHeight = 600
        popup = VS:CreateOptionsFrame()
    end)

    it("initializes window size from appearance", function()
        assert.equal(500, popup:GetWidth())
        assert.equal(600, popup:GetHeight())
    end)

    it("saves dimensions when the bottom-right handle stops", function()
        local handle = _G.VolumeSlidersResizeBottomRight
        handle:GetScript("OnDragStart")(handle)
        assert.equal("BOTTOMRIGHT", popup.isResizing)
        popup:SetSize(800, 900)
        handle:GetScript("OnDragStop")(handle)
        assert.equal(800, VolumeSlidersMMDB.appearance.windowWidth)
        assert.equal(900, VolumeSlidersMMDB.appearance.windowHeight)
    end)

    it("ignores resize attempts while locked", function()
        VolumeSlidersMMDB.toggles.isLocked = true
        for _, edge in ipairs({"Left", "Right", "Bottom", "BottomLeft", "BottomRight"}) do
            local handle = _G["VolumeSlidersResize" .. edge]
            handle:GetScript("OnDragStart")(handle)
            assert.is_nil(popup.isResizing)
        end
    end)
end)
