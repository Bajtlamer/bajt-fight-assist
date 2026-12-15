-- Bajt's Fight Assist: hide the game's own aura icons on nameplates when our indicators replace them.
-- A class module asks with hideGameAuras = true (Priest: its DoT indicators show the seconds left); the player's
-- choice (db.hideGameAuras true/false, nil = the module's choice) wins. Only the alpha is changed, never the frame
-- itself, and every call is guarded: a plate the client forbids is left alone.
local ADDON, BFA = ...

local G = {}
BFA.GameAuras = G

local KEYS = { "BuffFrame", "AurasFrame" } -- Classic nameplates, newer clients
local hooked = setmetatable({}, { __mode = "k" })
local busy = false

function G.Wanted()
    local v = BFA.db and BFA.db.hideGameAuras
    if v ~= nil then return v and true or false end
    for _, def in pairs(BFA.modules or {}) do
        if type(def) == "table" and def.hideGameAuras then return true end
    end
    return false
end

local function Set(frame, alpha)
    busy = true
    pcall(frame.SetAlpha, frame, alpha)
    busy = false
end

local function ApplyPlate(plate)
    local uf = type(plate) == "table" and plate.UnitFrame
    if type(uf) ~= "table" then return end
    local hide = G.Wanted()
    for _, key in ipairs(KEYS) do
        local f = uf[key]
        if type(f) == "table" and f.SetAlpha then
            -- The game may set the alpha again when it refreshes the auras: put it back while hiding is wanted.
            if hide and not hooked[f] and hooksecurefunc then
                hooked[f] = pcall(hooksecurefunc, f, "SetAlpha", function(self, a)
                    if not busy and a ~= 0 and G.Wanted() then Set(self, 0) end
                end)
            end
            if hide or hooked[f] then Set(f, hide and 0 or 1) end
        end
    end
end

function G.Apply(unit)
    local ok, plate = pcall(function()
        return C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit)
    end)
    if ok and plate then pcall(ApplyPlate, plate) end
end

function G.ApplyAll()
    local ok, plates = pcall(function() return C_NamePlate and C_NamePlate.GetNamePlates and C_NamePlate.GetNamePlates() end)
    if not ok or type(plates) ~= "table" then return end
    for _, plate in ipairs(plates) do pcall(ApplyPlate, plate) end
end

-- value: true (hide), false (show), nil (the class module decides)
function G.Set(value)
    BFA.db.hideGameAuras = value
    BFA:Log("Config", "hideGameAuras = " .. tostring(value))
    G.ApplyAll()
end

function G.OnEvent(event, unit)
    if event == "NAME_PLATE_UNIT_ADDED" then G.Apply(unit) end
end

local ev = CreateFrame("Frame")
pcall(ev.RegisterEvent, ev, "NAME_PLATE_UNIT_ADDED")
ev:SetScript("OnEvent", function(_, event, unit) G.OnEvent(event, unit) end)
BFA:OnLogin(G.ApplyAll)
