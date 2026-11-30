-- Bajt's Fight Assist: trainer icons on the world map, the nearest trainer ringed in red. No game waypoint: its gold
-- pin covers the trainer icon.
-- WoW Forever has the map data provider but no MapCanvasPinTemplate, so the icons are our own small frames placed on
-- the map canvas (no XML template). Every map function is checked before use.
local ADDON, BFA = ...
local P = { providerAdded = false }
BFA.TrainerMap = P
local T = BFA.Training

local SIZE = 16
-- The trainer Find trainer picked keeps its icon unchanged; a red ring of small squares is drawn just outside the
-- icon's edge, so it never covers the icon. Plain colour, no texture file: works for every class.
local RING_DOTS = 56
local RING_DOT = 2
local RING_GAP = 4 -- pixels between the icon's edge and the ring
local RING_COLOR = { 1, 0.1, 0.1 }
-- Light blinking: the ring's alpha swings between RING_ALPHA_MIN and 1 once per RING_PERIOD seconds.
local RING_PERIOD = 1.2
local RING_ALPHA_MIN = 0.35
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
    if P.target == e.npc then GameTooltip:AddLine("Nearest trainer for your new ranks", 1, 0.82, 0) end
    GameTooltip:AddLine(e.confirmed and "confirmed" or "not confirmed yet", 0.6, 0.6, 0.6)
    GameTooltip:Show()
end

local function OnLeave() if GameTooltip then GameTooltip:Hide() end end

local function NewRing(f)
    local dots = {}
    local radius = SIZE / 2 + RING_GAP + RING_DOT / 2
    for i = 1, RING_DOTS do
        local a = 2 * math.pi * i / RING_DOTS
        local d = f:CreateTexture(nil, "OVERLAY")
        d:SetSize(RING_DOT, RING_DOT)
        d:SetPoint("CENTER", f, "CENTER", radius * math.cos(a), radius * math.sin(a))
        if d.SetColorTexture then
            d:SetColorTexture(RING_COLOR[1], RING_COLOR[2], RING_COLOR[3], 1)
        else
            d:SetTexture(RING_COLOR[1], RING_COLOR[2], RING_COLOR[3], 1)
        end
        d:Hide()
        dots[i] = d
    end
    local ring = { shown = false, t = 0 }
    function ring:SetAlpha(a)
        self.alpha = a
        for _, d in ipairs(dots) do d:SetAlpha(a) end
    end
    local function Pulse(_, elapsed)
        ring.t = (ring.t + (elapsed or 0)) % RING_PERIOD
        local wave = (1 + math.cos(2 * math.pi * ring.t / RING_PERIOD)) / 2
        ring:SetAlpha(RING_ALPHA_MIN + (1 - RING_ALPHA_MIN) * wave)
    end
    ring.Pulse = Pulse
    function ring:Show()
        self.shown = true
        for _, d in ipairs(dots) do d:Show() end
        f:SetScript("OnUpdate", Pulse)
    end
    function ring:Hide()
        self.shown = false
        for _, d in ipairs(dots) do d:Hide() end
        f:SetScript("OnUpdate", nil)
    end
    return ring
end

local function NewIcon(canvas)
    local f = CreateFrame("Button", nil, canvas)
    f:SetSize(SIZE, SIZE)
    f:SetFrameLevel((canvas.GetFrameLevel and canvas:GetFrameLevel() or 1) + 20)
    f.ring = NewRing(f)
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
                if P.target == e.npc then icon.ring:Show() else icon.ring:Hide() end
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
-- Earlier versions set the game waypoint on the trainer; its gold pin hides the trainer icon. Clear it when it still
-- stands on a trainer (a waypoint the player set elsewhere is kept).
local function ClearOldWaypoint()
    if not (C_Map and C_Map.HasUserWaypoint and C_Map.GetUserWaypoint and C_Map.ClearUserWaypoint) then return end
    local ok, err = pcall(function()
        if not C_Map.HasUserWaypoint() then return end
        local wp = C_Map.GetUserWaypoint()
        local pos = wp and wp.position
        local x, y = nil, nil
        if pos and pos.GetXY then x, y = pos:GetXY() elseif pos then x, y = pos.x, pos.y end
        if not (wp and x and y) then return end
        for _, e in ipairs(T.Trainers()) do
            if e.mapID == wp.uiMapID and math.abs(e.x - x) < 0.001 and math.abs(e.y - y) < 0.001 then
                C_Map.ClearUserWaypoint()
                BFA:Log("Train", "old trainer waypoint cleared: " .. tostring(e.name))
                return
            end
        end
    end)
    if not ok then BFA:Log("Train", "waypoint check failed: " .. tostring(err)) end
end

-- Opens the world map on the trainer's zone. Not during combat: the map panel may be blocked there.
local function OpenMap(e)
    if not (WorldMapFrame and WorldMapFrame.SetMapID) then return false end
    if InCombatLockdown and InCombatLockdown() then return false end
    local ok, err = pcall(function()
        if not WorldMapFrame:IsShown() then
            if ShowUIPanel then ShowUIPanel(WorldMapFrame) else WorldMapFrame:Show() end
        end
        WorldMapFrame:SetMapID(e.mapID)
    end)
    if not ok then BFA:Log("Train", "open map failed: " .. tostring(err)) end
    P.Refresh()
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
            P.target = e.npc
            ClearOldWaypoint()
            OpenMap(e)
            if P.providerAdded then
                msg = "Marked on the world map: " .. label
            else
                msg = label
            end
            BFA:Log("Train", string.format("find trainer: %s (%s), needs level %s, teaches to %s", label,
                tostring(where), tostring(T.NeedLevel()), tostring(e.teachesTo)))
        end
    end
    BFA:Say(msg)
    return msg
end

BFA:OnLogin(function()
    P.Setup()
    ClearOldWaypoint()
end)
