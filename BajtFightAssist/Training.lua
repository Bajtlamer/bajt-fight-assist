-- Bajt's Fight Assist: training logic without frames. Reads the class trainer, counts ranks to train and old ranks on
-- the action bars, alerts on an old rank cast and finds the nearest trainer. See docs/plan-trainer-ranks.md.
local ADDON, BFA = ...
local T = {}
BFA.Training = T

-- Client functions the feature depends on, reported by /bfa probe.
local PROBES = {
    "C_Map.SetUserWaypoint", "UiMapPoint.CreateFromCoordinates", "C_SuperTrack.SetSuperTrackedUserWaypoint",
    "C_Map.GetWorldPosFromMapPos", "WorldMapFrame.AddDataProvider", "GetTrainerServiceInfo",
    "GetTrainerServiceLevelReq", "GameTooltip.SetTrainerService", "GetActionInfo", "GetMacroSpell", "IsPlayerSpell",
    "IsTradeskillTrainer",
}

-- Resolve a dotted global name without erroring on a missing parent.
local function Resolve(name)
    local v = _G
    for part in name:gmatch("[^%.]+") do
        if type(v) ~= "table" then return nil end
        local ok, nxt = pcall(function() return v[part] end)
        if not ok then return nil end
        v = nxt
    end
    return v
end

function T.Probe()
    local out = {}
    for _, name in ipairs(PROBES) do
        out[#out + 1] = { name = name, ok = type(Resolve(name)) == "function" }
    end
    return out
end
