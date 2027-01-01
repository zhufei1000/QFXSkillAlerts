-- Standalone button effects from QFXAddonManager_Config/UI/Animations.lua.
-- Load with the editor and resolve all six presets from this addon's own media.
local addonName = ...
local UI = QFXSkillAlertsNS.UI
local W = UI.Renderer.Widgets
local media = "Interface\\AddOns\\" .. addonName .. "\\Media\\"
local M = {}
UI.Animations = M

-- All sheets use the same 8x8 grid and transparent overscan. Only bind a
-- texture when a control actually requests its preset. Width/height describe
-- the frame baked by prepare_manager_animations.py, independent of UI scale.
local function Sheet(name, duration, width, height)
    local file = "motion-" .. name
    return { wide = file .. ".blp", compact = file .. "-compact.blp",
        square = file .. "-square.blp", circle = file .. "-circle.blp",
        columns = 8, rows = 8, duration = duration,
        scaleX = 1 + 16 / (width or 108), scaleY = 1 + 14 / (height or 24) }
end
-- The two opposing sparks exchange places after half a revolution.
local reloadPeriod = 1.92
local presets = {
    reload   = Sheet("reload", reloadPeriod / 2, 90, 24),
    settings = Sheet("settings", 2.56, 110, 20),
    prism    = Sheet("prism", 2.56),
    eclipse  = Sheet("eclipse", 1.92, 110, 20),
    amethyst = Sheet("amethyst", 3.84),
    tide     = Sheet("tide", 2.56),
}
local visible, pool, attached = {}, {}, {}
local dragging, reduced = false, false
local flipBookUnavailable = false

local function Allowed()
    return not dragging and not reduced and W:MotionAllowed()
end

local function RefreshVisible()
    local animate = Allowed()
    for _, update in pairs(visible) do update(animate) end
end

function M:SetDragging(active)
    if dragging == active then return end
    dragging = active
    RefreshVisible()
end

-- Bind once when the standalone window is constructed.
function M:BindWindow(frame)
    frame:HookScript("OnDragStart", function() self:SetDragging(true) end)
    frame:HookScript("OnDragStop", function() self:SetDragging(false) end)
    frame:HookScript("OnHide", function() dragging = false end)
    if hooksecurefunc then
        hooksecurefunc(W, "SetMotionEnabled", RefreshVisible)
    end
    local glow = rawget(_G, "QFXGlow")
    if glow and glow.GetStatus and glow.SetReducedMotion and hooksecurefunc then
        local function SyncReducedMotion()
            reduced = glow:GetStatus().reducedMotion
            RefreshVisible()
        end
        hooksecurefunc(glow, "SetReducedMotion", SyncReducedMotion)
        SyncReducedMotion()
    end
end

local function Bind(owner, update)
    local function Show()
        visible[owner] = update
        update(Allowed())
    end
    owner:HookScript("OnShow", Show)
    owner:HookScript("OnHide", function()
        visible[owner] = nil
        update(false)
    end)
    if owner:IsVisible() then Show() end
end

-- Scale the transparent margins with the artwork so the bright path follows
-- the control edge. Portrait rectangles reuse the landscape sheets.
local function Fit(effect, width, height)
    local spec, texture = effect.spec, effect.texture
    local short, long = math.min(width, height), math.max(width, height)
    if short <= 0 then
        texture:Hide()
        return false
    end
    local layout, vertical = "square", false
    if effect.circle then
        layout = "circle"
        width, height = short * 4/3, short * 4/3
    elseif long >= short * 3 then
        layout, vertical = "wide", height > width
        width, height = long * spec.scaleX, short * spec.scaleY
    elseif long >= short * 1.45 then
        layout, vertical = "compact", height > width
        width, height = long * (84/68), short * (48/32)
    else
        width, height = width * 4/3, height * 4/3
    end
    if effect.layout ~= layout then
        texture:SetTexture(media .. spec[layout], "CLAMP", "CLAMP", "TRILINEAR")
        effect.layout = layout
    end
    texture:SetSize(width, height)
    if effect.vertical ~= vertical then
        texture:SetRotation(vertical and math.pi / 2 or 0)
        effect.vertical = vertical
    end
    texture:Show()
    return true
end

local function FitButton(effect, button)
    local width, height = button:GetWidth(), button:GetHeight()
    if effect.width ~= width or effect.height ~= height then
        effect.width, effect.height = width, height
        effect.ready = Fit(effect, width, height)
    end
end

-- Probe the complete native setup once on first use. A client can expose
-- animation groups without the FlipBook type or all of its setters.
local function CreateFlipBook(texture, spec)
    local group = texture:CreateAnimationGroup()
    if not group or not group.Play or not group.Stop or not group.IsPlaying then return end
    group:SetLooping("REPEAT")
    local flip = group:CreateAnimation("FlipBook")
    if not flip then return end
    flip:SetOrder(1)
    flip:SetFlipBookRows(spec.rows)
    flip:SetFlipBookColumns(spec.columns)
    flip:SetFlipBookFrames(spec.rows * spec.columns)
    flip:SetFlipBookFrameWidth(0)
    flip:SetFlipBookFrameHeight(0)
    flip:SetDuration(spec.duration)
    return group, flip
end

local function CreateButtonEffect(button, spec)
    local frame = W:LayoutFrame("Frame", nil, button)
    frame:Hide()
    frame:EnableMouse(false)
    local texture = W.NoSnap(frame:CreateTexture(nil, "OVERLAY"))
    -- The baked sheet stores light intensity in alpha, including its soft halo.
    texture:SetBlendMode("ADD")
    texture:SetPoint("CENTER", frame, "CENTER")
    local ok, group, flip = pcall(CreateFlipBook, texture, spec)
    if not ok or not flip then
        -- Leave the probe hidden and unbound. Never retry on every refresh.
        flipBookUnavailable = true
        return nil
    end
    local effect = { frame = frame, texture = texture, group = group, flip = flip, spec = spec,
        vertical = false }
    local function Update(animate)
        if frame:IsVisible() then FitButton(effect, frame:GetParent()) end
        if animate and effect.ready then
            if group:IsPlaying() then return end
            texture:SetTexCoord(0, 1, 0, 1)
            group:Play()
        else
            group:Stop()
            texture:SetTexCoord(0, 1 / spec.columns, 0, 1 / spec.rows)
        end
    end
    effect.update = Update
    frame:SetScript("OnSizeChanged", function()
        if frame:IsVisible() then Update(Allowed()) end
    end)
    Bind(frame, Update)
    return effect
end

-- Pool by preset. A long browsing session reuses the same settings overlay.
function M:SetButton(button, name, enabled, shape)
    local spec = assert(presets[name], "Unknown QFX button animation")
    local effect = attached[button]
    if effect and (not enabled or effect.spec ~= spec) then
        attached[button] = nil
        effect.frame:Hide()
        effect.frame:ClearAllPoints()
        local spare = pool[effect.spec]
        spare[#spare + 1] = effect
        effect = nil
    end
    if not enabled then return end
    if effect then
        local circle = shape == "circle"
        if effect.circle ~= circle then
            effect.circle, effect.width = circle, nil
        end
        if not effect.frame:IsShown() then effect.frame:Show() end
        if effect.frame:IsVisible() then
            local animate = Allowed()
            if effect.ready and not effect.texture:IsShown() then effect.texture:Show() end
            if effect.width ~= button:GetWidth() or effect.height ~= button:GetHeight()
                or (effect.ready and animate ~= effect.group:IsPlaying()) then
                effect.update(animate)
            end
        end
        return effect
    end
    if flipBookUnavailable then return end
    local spare = pool[spec]
    effect = (spare and table.remove(spare)) or CreateButtonEffect(button, spec)
    if not effect then return end
    if not spare then pool[spec] = {} end
    effect.circle, effect.width = shape == "circle", nil
    local frame = effect.frame
    if frame:GetParent() ~= button then frame:SetParent(button) end
    frame:SetFrameLevel(button:GetFrameLevel() + 6)
    frame:SetAllPoints(button)
    attached[button] = effect
    -- Have the texture and size ready before the first visible FlipBook frame.
    if button:IsVisible() then FitButton(effect, button) end
    frame:Show()
    if frame:IsVisible() and not visible[frame] then
        -- A parent visibility transition may defer the child's OnShow.
        visible[frame] = effect.update
        effect.update(Allowed())
    end
    return effect
end

function M:GetButtonEffect(button)
    return attached[button]
end

-- Only highlight an enabled control while the pointer is over it.
function M:BindHover(button, name)
    local function Clear() self:SetButton(button, name, false) end
    button:HookScript("OnEnter", function()
        if button:IsEnabled() then self:SetButton(button, name, true) end
    end)
    button:HookScript("OnLeave", Clear)
    button:HookScript("OnDisable", Clear)
    button:HookScript("OnHide", Clear)
end
