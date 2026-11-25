-- Bajt's Fight Assist: trainer icons on the world map and the game's waypoint on the nearest trainer.
-- Pins use the game's base pin template (MapCanvasPinTemplate) when this client has it; WoW Forever may not, then the
-- world map shows no trainer icons and Find trainer uses the waypoint or names the trainer. Every map function is
-- checked before use.
local ADDON, BFA = ...
local P = { providerAdded = false }
BFA.TrainerMap = P
local T = BFA.Training

local TEMPLATE = "MapCanvasPinTemplate"
local FALLBACK_ICON = "Interface\\Icons\\Ability_Stealth"

---------------------------------------------------------------------------
-- Pins
---------------------------------------------------------------------------
local function TemplateAvailable()
    if C_XMLUtil and C_XMLUtil.GetTemplateInfo then return C_XMLUtil.GetTemplateInfo(TEMPLATE) ~= nil end
    return MapCanvasPinMixin ~= nil
end

local function OnEnter(pin)
    local e = pin.trainer
    if not e or not GameTooltip then return end
    GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
    GameTooltip:SetText(e.name)
    GameTooltip:AddLine(BFA.TrainingUI.Zone(e.mapID), 1, 1, 1)
    GameTooltip:AddLine(e.confirmed and "confirmed" or "not confirmed yet", 0.6, 0.6, 0.6)
    GameTooltip:Show()
end

local function OnLeave() if GameTooltip then GameTooltip:Hide() end end

-- Dress a base template pin as a trainer icon. The pin returns to a shared pool when removed, so Undress clears it.
local function Dress(pin, e)
    pin.trainer = e
    pin:SetSize(16, 16)
    if not pin.bfaIcon then pin.bfaIcon = pin:CreateTexture(nil, "ARTWORK") end
    local icon = pin.bfaIcon
    icon:SetAllPoints()
    local coords = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[select(2, UnitClass("player"))]
    if coords then
        icon:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
        icon:SetTexCoord(unpack(coords))
    else
        icon:SetTexture(FALLBACK_ICON)
    end
    icon:Show()
    pin:SetScript("OnEnter", OnEnter)
    pin:SetScript("OnLeave", OnLeave)
    pin:SetPosition(e.x, e.y)
end

local function Undress(pin)
    pin.trainer = nil
    if pin.bfaIcon then pin.bfaIcon:Hide() end
    pin:SetScript("OnEnter", nil)
    pin:SetScript("OnLeave", nil)
end

---------------------------------------------------------------------------
-- Data provider
---------------------------------------------------------------------------
local provider

local function NewProvider()
    local p = CreateFromMixins(MapCanvasDataProviderMixin)
    p.pins = {}
    function p:RemoveAllData()
        local map = self:GetMap()
        for _, pin in ipairs(self.pins) do
            Undress(pin)
            map:RemovePin(pin)
        end
        self.pins = {}
    end
    function p:RefreshAllData()
        self:RemoveAllData()
        local map = self:GetMap()
        local id = map:GetMapID()
        for _, e in ipairs(T.Trainers()) do
            if e.mapID == id and e.x and e.y then
                local pin = map:AcquirePin(TEMPLATE)
                if pin then
                    Dress(pin, e)
                    self.pins[#self.pins + 1] = pin
                end
            end
        end
    end
    return p
end

-- Adds the data provider once. Called at login and again from Find trainer, in case the map code loads later.
function P.Setup()
    if provider or not T.Def() then return end
    if not (WorldMapFrame and WorldMapFrame.AddDataProvider and CreateFromMixins and MapCanvasDataProviderMixin) then
        BFA:Log("Train", "world map data provider not available")
        return
    end
    if not TemplateAvailable() then
        BFA:Log("Train", TEMPLATE .. " not available, no trainer icons on the world map")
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
