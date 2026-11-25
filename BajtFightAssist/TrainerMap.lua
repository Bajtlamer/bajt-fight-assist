-- Bajt's Fight Assist: trainer icons on the world map and the game's waypoint on the nearest trainer.
-- WoW Forever has the map data provider but no MapCanvasPinTemplate, so the icons are our own small frames placed on
-- the map canvas (no XML template). Every map function is checked before use.
local ADDON, BFA = ...
local P = { providerAdded = false }
BFA.TrainerMap = P
local T = BFA.Training

local SIZE = 16
local FALLBACK_ICON = "Interface\\Icons\\Ability_Stealth"

---------------------------------------------------------------------------
-- Icons
---------------------------------------------------------------------------
local function OnEnter(icon)
    local e = icon.trainer
    if not e or not GameTooltip then return end
    GameTooltip:SetOwner(icon, "ANCHOR_RIGHT")
    GameTooltip:SetText(e.name)
    GameTooltip:AddLine(BFA.TrainingUI.Zone(e.mapID), 1, 1, 1)
    GameTooltip:AddLine(e.confirmed and "confirmed" or "not confirmed yet", 0.6, 0.6, 0.6)
    GameTooltip:Show()
end

local function OnLeave() if GameTooltip then GameTooltip:Hide() end end

local function NewIcon(canvas)
    local f = CreateFrame("Button", nil, canvas)
    f:SetSize(SIZE, SIZE)
    f:SetFrameLevel((canvas.GetFrameLevel and canvas:GetFrameLevel() or 1) + 20)
    local tex = f:CreateTexture(nil, "ARTWORK")
    tex:SetAllPoints()
    local coords = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[select(2, UnitClass("player"))]
    if coords then
        tex:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
        tex:SetTexCoord(unpack(coords))
    else
        tex:SetTexture(FALLBACK_ICON)
    end
    f:SetScript("OnEnter", OnEnter)
    f:SetScript("OnLeave", OnLeave)
    return f
end

---------------------------------------------------------------------------
-- Data provider
---------------------------------------------------------------------------
local provider

local function NewProvider()
    local p = CreateFromMixins(MapCanvasDataProviderMixin)
    p.icons = {}
    function p:RemoveAllData()
        for _, icon in ipairs(self.icons) do
            icon.trainer = nil
            icon:Hide()
        end
    end
    function p:RefreshAllData()
        self:RemoveAllData()
        local map = self:GetMap()
        local canvas = map:GetCanvas()
        local w, h = canvas:GetSize()
        -- The canvas zooms; keep the icons the same size on screen.
        local scale = map.GetCanvasScale and map:GetCanvasScale() or 1
        local id = map:GetMapID()
        local n = 0
        for _, e in ipairs(T.Trainers()) do
            if e.mapID == id and e.x and e.y then
                n = n + 1
                local icon = self.icons[n]
                if not icon then
                    icon = NewIcon(canvas)
                    self.icons[n] = icon
                end
                icon.trainer = e
                icon:SetScale(1 / scale)
                icon:ClearAllPoints()
                icon:SetPoint("CENTER", canvas, "TOPLEFT", e.x * w * scale, -e.y * h * scale)
                icon:Show()
            end
        end
        local summary = "map icons: " .. n .. " on map " .. tostring(id)
        if summary ~= self.lastSummary then
            self.lastSummary = summary
            BFA:Log("Train", summary)
        end
    end
    function p:OnCanvasScaleChanged() self:RefreshAllData() end
    function p:OnMapChanged() self:RefreshAllData() end
    return p
end

-- Adds the data provider once. Called at login and again from Find trainer, in case the map code loads later.
function P.Setup()
    if provider or not T.Def() then return end
    if not (WorldMapFrame and WorldMapFrame.AddDataProvider and CreateFromMixins and MapCanvasDataProviderMixin) then
        BFA:Log("Train", "world map data provider not available")
        return
    end
    local ok, err = pcall(function()
        local p = NewProvider()
        WorldMapFrame:AddDataProvider(p)
        provider = p
    end)
    P.providerAdded = ok
    if not ok then BFA:Log("Train", "world map data provider failed: " .. tostring(err)) end
end

function P.Refresh()
    if provider and provider.GetMap and provider:GetMap() then
        local ok, err = pcall(provider.RefreshAllData, provider)
        if not ok then BFA:Log("Train", "map refresh failed: " .. tostring(err)) end
    end
end

---------------------------------------------------------------------------
-- Find trainer
---------------------------------------------------------------------------
local noticeSaid = false

local function SetWaypoint(e)
    if not (C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates and C_SuperTrack
        and C_SuperTrack.SetSuperTrackedUserWaypoint) then
        return false
    end
    if C_Map.CanSetUserWaypointOnMap and C_Map.CanSetUserWaypointOnMap(e.mapID) == false then return false end
    local ok, err = pcall(function()
        C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(e.mapID, e.x, e.y))
        C_SuperTrack.SetSuperTrackedUserWaypoint(true)
    end)
    if not ok then BFA:Log("Train", "waypoint failed: " .. tostring(err)) end
    return ok
end

function P.Go()
    P.Setup()
    local msg
    if #T.Trainers() == 0 then
        msg = "No known trainer for your class and faction."
    else
        local e, _, where = T.Nearest()
        if not e then
            msg = "Your position is unknown here. See /bfa train for the list."
        else
            local label = BFA.TrainingUI.TrainerLabel(e)
            if SetWaypoint(e) then
                msg = "Waypoint set: " .. label
            elseif P.providerAdded then
                msg = "Marked on the world map: " .. label
                if not noticeSaid then
                    noticeSaid = true
                    BFA:Say("No waypoint here, the trainers are shown on the world map.")
                end
            else
                msg = label
            end
            BFA:Log("Train", string.format("find trainer: %s (%s)", label, tostring(where)))
        end
    end
    BFA:Say(msg)
    return msg
end

BFA:OnLogin(function() P.Setup() end)
