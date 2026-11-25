-- Bajt's Fight Assist: trainer icons on the world map and the game's waypoint on the nearest trainer.
-- The pin template is in TrainerMap.xml (loaded after this file). Every map function is checked before use.
local ADDON, BFA = ...
local P = { providerAdded = false }
BFA.TrainerMap = P
local T = BFA.Training

local TEMPLATE = "BajtFightAssistTrainerPinTemplate"
local FALLBACK_ICON = "Interface\\Icons\\Ability_Stealth"

---------------------------------------------------------------------------
-- Pin
---------------------------------------------------------------------------
BajtFightAssistTrainerPinMixin = CreateFromMixins and MapCanvasPinMixin and CreateFromMixins(MapCanvasPinMixin) or {}
local Pin = BajtFightAssistTrainerPinMixin

function Pin:OnLoad()
    if self.UseFrameLevelType then self:UseFrameLevelType("PIN_FRAME_LEVEL_AREA_POI") end
    if self.SetScalingLimits then self:SetScalingLimits(1, 1.0, 1.2) end
    self:SetScript("OnEnter", function(pin)
        local e = pin.trainer
        if not e or not GameTooltip then return end
        GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
        GameTooltip:SetText(e.name)
        GameTooltip:AddLine(BFA.TrainingUI.Zone(e.mapID), 1, 1, 1)
        GameTooltip:AddLine(e.confirmed and "confirmed" or "not confirmed yet", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    self:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
end

function Pin:OnAcquired(trainer)
    self.trainer = trainer
    self:SetPosition(trainer.x, trainer.y)
    local class = select(2, UnitClass("player"))
    local coords = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class]
    if coords then
        self.Icon:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
        self.Icon:SetTexCoord(unpack(coords))
    else
        self.Icon:SetTexture(FALLBACK_ICON)
    end
end

---------------------------------------------------------------------------
-- Data provider
---------------------------------------------------------------------------
local provider

local function NewProvider()
    local p = CreateFromMixins(MapCanvasDataProviderMixin)
    function p:RemoveAllData() self:GetMap():RemoveAllPinsByTemplate(TEMPLATE) end
    function p:RefreshAllData()
        local map = self:GetMap()
        map:RemoveAllPinsByTemplate(TEMPLATE)
        local id = map:GetMapID()
        for _, e in ipairs(T.Trainers()) do
            if e.mapID == id and e.x and e.y then map:AcquirePin(TEMPLATE, e) end
        end
    end
    return p
end

function P.Setup()
    if provider or not T.Def() then return end
    -- The map pin methods may load after this file: copy what the mixin still lacks.
    if MapCanvasPinMixin then
        for k, v in pairs(MapCanvasPinMixin) do if Pin[k] == nil then Pin[k] = v end end
    end
    if not (WorldMapFrame and WorldMapFrame.AddDataProvider and CreateFromMixins and MapCanvasDataProviderMixin) then
        BFA:Log("Train", "world map data provider not available")
        return
    end
    local ok, err = pcall(function()
        provider = NewProvider()
        WorldMapFrame:AddDataProvider(provider)
    end)
    P.providerAdded = ok
    if not ok then
        provider = nil
        BFA:Log("Train", "world map data provider failed: " .. tostring(err))
    end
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
