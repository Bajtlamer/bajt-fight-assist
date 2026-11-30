-- Bajt's Fight Assist: training window, chat reminder, minimap number and the events that drive the training logic.
-- Logic lives in Training.lua; nothing here updates during combat except the old rank alert (Training.OnCast).
local ADDON, BFA = ...
local U = {}
BFA.TrainingUI = U
local T = BFA.Training

local NAME = "BajtFightAssistTraining"
local WIDTH = 440
local LINE = 16
local MAX_LINES = 40
local MAX_BOXES = 12

---------------------------------------------------------------------------
-- Text helpers
---------------------------------------------------------------------------
function U.Money(copper)
    copper = copper or 0
    if GetCoinText then return GetCoinText(copper, " ") end
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. "g" end
    if s > 0 then parts[#parts + 1] = s .. "s" end
    if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
    return table.concat(parts, " ")
end

local function Plural(n, one, many) return n .. " " .. (n == 1 and one or many) end

-- Chat reminder: at most ROWS spells per list, spell names in gold.
local ROWS = 8
local NAME_COLOR = "|cffffd100"

local function Zone(mapID)
    local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
    return info and info.name or ("map " .. tostring(mapID))
end
U.Zone = Zone

local function TrainerLabel(e)
    return e.name .. ", " .. Zone(e.mapID) .. (e.confirmed and "" or " (not confirmed yet)")
end
U.TrainerLabel = TrainerLabel

local function ClassName()
    return (UnitClass("player"))
end

---------------------------------------------------------------------------
-- Recompute and publish
---------------------------------------------------------------------------
local frame

local function Publish()
    local r = T.result
    if BFA.Minimap and BFA.Minimap.SetCount then
        BFA.Minimap.SetCount(r and (#r.trainable + #r.stale) or nil)
    end
    if frame and frame:IsShown() then U.Refresh() end
end

-- A level gained but not yet reminded about (the recompute may wait for the end of combat).
local pendingLevel

local function AfterRecompute()
    Publish()
    if pendingLevel and T.result and T.result.level >= pendingLevel then
        pendingLevel = nil
        U.Remind("level")
    end
end

function U.Update()
    T.Recompute(pendingLevel)
    if not T.dirty then AfterRecompute() end
end

---------------------------------------------------------------------------
-- Chat reminder: once per login, once per level gained, only when there is something to do
---------------------------------------------------------------------------
local remindedLogin, remindedLevel = false, nil

function U.ResetReminders() remindedLogin, remindedLevel = false, nil end

function U.Remind(reason)
    local r = T.result
    if not r then return nil end
    if reason == "login" then
        if remindedLogin then return nil end
        remindedLogin = true
    elseif remindedLevel == r.level then
        return nil
    end
    remindedLevel = r.level
    if #r.trainable + #r.stale == 0 then return nil end
    local lines = {}
    local function Rows(list, fmt)
        for i, e in ipairs(list) do
            if i > ROWS then
                lines[#lines + 1] = "    and " .. (#list - ROWS) .. " more, see /bfa train"
                break
            end
            lines[#lines + 1] = fmt(e)
        end
    end
    if #r.trainable > 0 then
        lines[#lines + 1] = Plural(#r.trainable, "new rank", "new ranks") .. " to train, total " .. U.Money(r.cost) .. ":"
        Rows(r.trainable, function(e)
            return string.format("    %s%s|r  Rank %d  (level %d)  %s", NAME_COLOR, e.family, e.rank, e.level, U.Money(e.cost))
        end)
    end
    if #r.stale > 0 then
        lines[#lines + 1] = Plural(#r.stale, "old rank", "old ranks") .. " on your action bars:"
        Rows(r.stale, function(e)
            return string.format("    %s%s|r  bar has Rank %d, you know Rank %d", NAME_COLOR, e.family, e.barRank, e.knownRank)
        end)
    end
    lines[#lines + 1] = "Details and Find trainer: /bfa train"
    BFA:Say(lines[1])
    for i = 2, #lines do DEFAULT_CHAT_FRAME:AddMessage(lines[i]) end
    BFA:Log("SAY", table.concat(lines, " | ", 2))
    return table.concat(lines, "\n")
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local lines, boxes = {}, {}

local function Build()
    local f = CreateFrame("Frame", NAME, UIParent, "BasicFrameTemplateWithInset")
    f:SetFrameStrata("DIALOG")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
    f:SetPoint("CENTER")
    f:SetSize(WIDTH, 200)
    local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", 0, -6)
    f.title = title
    for i = 1, MAX_LINES do
        local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetJustifyH("LEFT")
        fs:SetWidth(WIDTH - 40)
        fs:Hide()
        lines[i] = fs
    end
    for i = 1, MAX_BOXES do
        local cb = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
        cb:SetSize(20, 20)
        cb:Hide()
        boxes[i] = cb
    end
    local find = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    find:SetSize(120, 22)
    find:SetText("Find trainer")
    find:SetScript("OnClick", function()
        -- The window would cover the trainer icon on the map.
        f:Hide()
        if BFA.TrainerMap then BFA.TrainerMap.Go() else BFA:Say("Trainer map is not available.") end
    end)
    f.find = find
    f:SetScript("OnShow", function() U.Refresh() end)
    if UISpecialFrames then table.insert(UISpecialFrames, NAME) end
    f:Hide()
    return f
end

-- Fill the window. Each entry: text, optional colour { r, g, b }, optional checkbox { checked, onClick }.
local function Render(entries)
    local y = -32
    local box = 0
    for i, fs in ipairs(lines) do
        local e = entries[i]
        if e then
            local indent = e.box and 34 or (e.indent and 24 or 14)
            fs:ClearAllPoints()
            fs:SetPoint("TOPLEFT", frame, "TOPLEFT", indent, y)
            fs:SetText(e.text)
            local c = e.color or { 1, 1, 1 }
            fs:SetTextColor(c[1], c[2], c[3])
            fs:Show()
            if e.box and box < MAX_BOXES then
                box = box + 1
                local cb = boxes[box]
                cb:ClearAllPoints()
                cb:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, y + 4)
                cb:SetChecked(e.box.checked)
                cb:SetScript("OnClick", e.box.onClick)
                cb:Show()
            end
            y = y - LINE - (e.gap or 0)
        else
            fs:Hide()
        end
    end
    for i = box + 1, MAX_BOXES do boxes[i]:Hide() end
    frame.find:ClearAllPoints()
    frame.find:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 14, 12)
    frame:SetSize(WIDTH, -y + 52)
end

local GOLD, GREY, WARN = { 1, 0.82, 0 }, { 0.6, 0.6, 0.6 }, BFA.COLORS.warn

local function NearestLines(entries)
    local t, yd, where = T.Nearest()
    if where == "here" then
        entries[#entries + 1] = { text = string.format("Nearest: %s, %d yd", TrainerLabel(t), math.floor(yd + 0.5)), color = GOLD }
    elseif where == "map" then
        entries[#entries + 1] = { text = "Nearest on this map: " .. TrainerLabel(t), color = GOLD }
    elseif where == "other" then
        entries[#entries + 1] = { text = "On another continent: " .. TrainerLabel(t), color = GOLD }
    else
        local list = T.Trainers()
        if #list == 0 then
            entries[#entries + 1] = { text = "No known trainer for your class and faction.", color = GREY }
            return
        end
        entries[#entries + 1] = { text = "Your position is unknown here. Trainers:", color = GOLD }
        for _, e in ipairs(list) do
            if #entries >= MAX_LINES then break end
            entries[#entries + 1] = { text = TrainerLabel(e), indent = true }
        end
    end
end

function U.Refresh()
    if not frame then return end
    local class = ClassName()
    local r = T.result
    local entries = {}
    local captured = T.Def() and BFA.db.training[T.Def().class]
    frame.title:SetText(string.format("Training (%s, level %s)", tostring(class), tostring(UnitLevel("player"))))
    if T.Def() then
        -- The rank warning switch, also here so it is found next to the ranks it warns about.
        entries[#entries + 1] = { text = "Spell rank warning in fights (floating text and chat)", gap = 4,
            box = { checked = BFA.db.oldRankFloat == true, onClick = function(self)
                BFA.Config.SetFlag("oldRankFloat", self:GetChecked() and true or false)
            end } }
    end
    if not T.Def() then
        entries[#entries + 1] = { text = "Your class module has no training data yet.", color = GREY }
    elseif not r then
        entries[#entries + 1] = { text = "Visit any " .. tostring(class) .. " trainer once to read the spell list.", color = GOLD, gap = 6 }
    else
        if captured and captured.captured then
            entries[#entries + 1] = { text = "Spell list read " .. date("%d %b %Y", captured.captured), color = GREY, gap = 4 }
        end
        entries[#entries + 1] = { text = string.format("To train (%d)   total %s   you have %s", #r.trainable, U.Money(r.cost),
            U.Money(GetMoney and GetMoney() or 0)), color = GOLD }
        for _, e in ipairs(r.trainable) do
            entries[#entries + 1] = { text = string.format("%s   Rank %d   level %d   %s", e.family, e.rank, e.level,
                U.Money(e.cost)), indent = true }
        end
        entries[#entries + 1] = { text = string.format("Old rank on action bars (%d)", #r.stale), color = GOLD }
        for _, e in ipairs(r.stale) do
            local family = e.family
            entries[#entries + 1] = { text = string.format("%s   bar has Rank %d, you know Rank %d   (tick: keep low rank)",
                family, e.barRank, e.knownRank), color = WARN, box = { checked = false, onClick = function(self)
                    T.SetIgnored(family, self:GetChecked() and true or false)
                    U.Update()
                end } }
        end
        local kept = {}
        for family in pairs(T.knownRank or {}) do if T.IsIgnored(family) then kept[#kept + 1] = family end end
        table.sort(kept)
        for _, family in ipairs(kept) do
            entries[#entries + 1] = { text = family .. "   low rank kept on purpose", color = GREY, box = { checked = true,
                onClick = function(self)
                    T.SetIgnored(family, self:GetChecked() and true or false)
                    U.Update()
                end } }
        end
        entries[#entries + 1] = { text = "Next ranks", color = GOLD }
        for _, e in ipairs(r.nextRanks) do
            entries[#entries + 1] = { text = string.format("%s   Rank %d   level %d", e.family, e.rank, e.level), indent = true }
        end
    end
    if T.Def() then
        entries[#entries].gap = 6
        NearestLines(entries)
    end
    while #entries > MAX_LINES do table.remove(entries) end
    Render(entries)
end

function U.Toggle()
    if not frame then frame = Build() end
    if frame:IsShown() == true then frame:Hide() else frame:Show() U.Refresh() end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function After(seconds, fn)
    if C_Timer and C_Timer.After then C_Timer.After(seconds, fn) else fn() end
end

-- WoW Forever fills the trainer list a moment after the window opens: retry an empty read while the window is open.
local RETRIES = 3
local trainerOpen = false
local visit = 0

local function TryCapture(attempt, myVisit)
    if not trainerOpen or myVisit ~= visit then return end
    local def = T.Def()
    if not def then return end
    local ok, reason = T.Capture(def.class)
    if ok then
        U.Update()
        if BFA.TrainerMap then BFA.TrainerMap.Refresh() end
    elseif reason == "empty" then
        if attempt > RETRIES then
            BFA:Log("Train", "trainer list still empty after " .. RETRIES .. " retries")
        elseif C_Timer and C_Timer.After then
            C_Timer.After(0.5 * attempt, function() TryCapture(attempt + 1, myVisit) end)
        end
    end
end

function U.OnEvent(event, arg1, arg2, arg3)
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        if arg1 == "player" then T.OnCast(arg3) end
    elseif event == "PLAYER_REGEN_DISABLED" then
        T.OnCombatStart()
    elseif event == "PLAYER_REGEN_ENABLED" then
        local wasDirty = T.dirty
        T.OnCombatEnd(pendingLevel)
        if wasDirty then AfterRecompute() end
    elseif event == "TRAINER_SHOW" then
        trainerOpen = true
        visit = visit + 1
        TryCapture(1, visit)
    elseif event == "TRAINER_CLOSED" then
        trainerOpen = false
    elseif event == "PLAYER_LEVEL_UP" then
        pendingLevel = tonumber(arg1) or ((UnitLevel("player") or 0) + 0)
        U.Update()
    else
        U.Update()
    end
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "UNIT_SPELLCAST_SUCCEEDED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "TRAINER_SHOW",
    "TRAINER_CLOSED",
    "PLAYER_LEVEL_UP", "SPELLS_CHANGED", "LEARNED_SPELL_IN_TAB", "ACTIONBAR_SLOT_CHANGED", "UPDATE_MACROS" }) do
    -- WoW Forever does not know every event (LEARNED_SPELL_IN_TAB raises); skip and log those.
    local ok = pcall(ev.RegisterEvent, ev, e)
    if not ok then BFA:Log("Train", "event not available in this client: " .. e) end
end
ev:SetScript("OnEvent", function(_, event, ...)
    if not BFA.db or not T.Def() then return end
    local ok, err = pcall(U.OnEvent, event, ...)
    if not ok then BFA:Log("Train", event .. " error: " .. tostring(err)) end
end)

BFA:OnLogin(function()
    After(3, function()
        if not T.Def() then return end
        local ok, err = pcall(function()
            U.Update()
            U.Remind("login")
        end)
        if not ok then BFA:Log("Train", "login error: " .. tostring(err)) end
    end)
end)
