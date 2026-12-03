local _, ns = ...

local Board = {}
ns.Board = Board

local ROW_H = 20
local WIDTH = 270

local panel, header, statsText, bars, scrollChild, emptyText, countText, prevButton, nextButton
local rows = {}
local viewing -- puzzle number being shown

-- Class colors for names, from the guild roster.
local classByName = {}
local function updateRoster()
    if not IsInGuild() then return end
    for i = 1, GetNumGuildMembers() do
        local name, _, _, _, _, _, _, _, _, _, classFile = GetGuildRosterInfo(i)
        if name and classFile then classByName[name] = classFile end
    end
end

local function coloredName(key)
    local short = ns.ShortName(key)
    local class = classByName[key]
    local color = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if color then return color:WrapTextInColorCode(short) end
    return short
end

-- A row of colored squares as a texture escape, for tooltips.
local function squares(rowPattern)
    local out = {}
    for c = 1, 5 do
        local col = ns.StateColor(tonumber(rowPattern:sub(c, c)))
        out[c] = ("|TInterface\\Buttons\\WHITE8X8:12:12:0:0:8:8:0:8:0:8:%d:%d:%d|t"):format(
            col[1] * 255, col[2] * 255, col[3] * 255)
    end
    return table.concat(out, " ")
end

-- Personal stats -----------------------------------------------------------

local function refreshStats()
    local s = ns.charDB.stats
    local pct = s.played > 0 and math.floor(s.won / s.played * 100 + 0.5) or 0
    statsText:SetText(("Played |cffffffff%d|r   Win |cffffffff%d%%|r   Streak |cffffffff%d|r   Best |cffffffff%d|r")
        :format(s.played, pct, ns.CurrentStreak(), s.maxStreak))
    local most = 1
    for i = 1, ns.MAX_GUESSES do most = math.max(most, s.dist[i] or 0) end
    local g = ns.CurrentGame()
    for i = 1, ns.MAX_GUESSES do
        local n = s.dist[i] or 0
        local bar = bars[i]
        bar.fill:SetWidth(math.max(18, (WIDTH - 60) * n / most))
        bar.count:SetText(n)
        local col = (g.done and g.won and #g.guesses == i) and ns.StateColor(2) or { 0.3, 0.3, 0.32 }
        bar.fill:SetColorTexture(col[1], col[2], col[3])
    end
end

-- Guild results ------------------------------------------------------------

local function getRow(i)
    if rows[i] then return rows[i] end
    local r = CreateFrame("Button", nil, scrollChild)
    r:SetSize(WIDTH - 50, ROW_H)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
    r.rank = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    r.rank:SetPoint("LEFT", 2, 0)
    r.rank:SetWidth(22)
    r.rank:SetJustifyH("RIGHT")
    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    r.name:SetPoint("LEFT", 30, 0)
    r.name:SetPoint("RIGHT", -50, 0)
    r.name:SetJustifyH("LEFT")
    r.score = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    r.score:SetPoint("RIGHT", -6, 0)
    local hl = r:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.08)
    r:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(coloredName(self.player))
        GameTooltip:AddLine(("#%d  %s"):format(viewing, ns.ScoreText(self.result.s)), 1, 1, 1)
        local p = self.result.p
        for k = 1, #p / 5 do
            GameTooltip:AddLine(squares(p:sub(k * 5 - 4, k * 5)))
        end
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rows[i] = r
    return r
end

local function refreshList()
    local today = ns.Today()
    header:SetText(viewing == today and ("Today  #%d"):format(viewing) or ("Puzzle #%d"):format(viewing))
    nextButton:SetEnabled(viewing < today)
    prevButton:SetEnabled(ns.db.results[viewing - 1] ~= nil)

    local list = {}
    for player, result in pairs(ns.ResultsFor(viewing)) do
        list[#list + 1] = { player = player, result = result }
    end
    table.sort(list, function(a, b)
        if a.result.s ~= b.result.s then return a.result.s < b.result.s end
        return a.player < b.player
    end)

    local me = ns.PlayerKey()
    local rank, prevScore = 0, nil
    for i, entry in ipairs(list) do
        local r = getRow(i)
        if entry.result.s ~= prevScore then rank = i end
        prevScore = entry.result.s
        r.player, r.result = entry.player, entry.result
        r.rank:SetText(entry.result.s == ns.FAIL_SCORE and "-" or rank .. ".")
        r.name:SetText(coloredName(entry.player) .. (entry.player == me and " |cff888888(you)|r" or ""))
        r.score:SetText(ns.ScoreText(entry.result.s))
        if entry.result.s == ns.FAIL_SCORE then
            r.score:SetTextColor(0.6, 0.6, 0.6)
        else
            local col = ns.StateColor(2)
            r.score:SetTextColor(col[1] + 0.2, col[2] + 0.2, col[3] + 0.2)
        end
        r:Show()
    end
    for i = #list + 1, #rows do rows[i]:Hide() end
    scrollChild:SetHeight(math.max(1, #list * ROW_H))

    emptyText:SetShown(#list == 0)
    local solved = 0
    for _, e in ipairs(list) do
        if e.result.s ~= ns.FAIL_SCORE then solved = solved + 1 end
    end
    countText:SetText(#list > 0 and ("%d played, %d solved"):format(#list, solved) or "")
end

function Board.Refresh()
    if not panel or not panel:IsShown() then return end
    refreshStats()
    refreshList()
end

-- Building -----------------------------------------------------------------

local function build()
    local main = ns.UI.Frame()
    panel = CreateFrame("Frame", "GuildWordleBoard", main, "BasicFrameTemplateWithInset")
    panel:SetSize(WIDTH, main:GetHeight())
    panel:SetPoint("TOPLEFT", main, "TOPRIGHT", 2, 0)
    panel:EnableMouse(true)
    panel:Hide()

    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    title:SetPoint("TOP", 0, -5)
    title:SetText("Guild Board")

    -- Personal stats
    local mine = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    mine:SetPoint("TOPLEFT", 14, -34)
    mine:SetText("Your stats")
    statsText = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    statsText:SetPoint("TOPLEFT", 14, -52)

    bars = {}
    for i = 1, ns.MAX_GUESSES do
        local y = -70 - (i - 1) * 17
        local label = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetPoint("TOPLEFT", 16, y - 2)
        label:SetText(i)
        local fill = panel:CreateTexture(nil, "ARTWORK")
        fill:SetPoint("TOPLEFT", 30, y)
        fill:SetHeight(14)
        local count = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        count:SetPoint("RIGHT", fill, "RIGHT", -4, 0)
        bars[i] = { fill = fill, count = count }
    end

    -- Guild results for a day, with arrows to look back
    local top = -70 - ns.MAX_GUESSES * 17 - 14
    header = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    header:SetPoint("TOP", 0, top)

    prevButton = CreateFrame("Button", nil, panel)
    prevButton:SetSize(24, 24)
    prevButton:SetPoint("TOPLEFT", 14, top + 5)
    prevButton:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up")
    prevButton:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down")
    prevButton:SetDisabledTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Disabled")
    prevButton:SetScript("OnClick", function()
        viewing = viewing - 1
        refreshList()
    end)

    nextButton = CreateFrame("Button", nil, panel)
    nextButton:SetSize(24, 24)
    nextButton:SetPoint("TOPRIGHT", -14, top + 5)
    nextButton:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
    nextButton:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Down")
    nextButton:SetDisabledTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Disabled")
    nextButton:SetScript("OnClick", function()
        viewing = viewing + 1
        refreshList()
    end)

    local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 14, top - 24)
    scroll:SetPoint("BOTTOMRIGHT", -34, 40)
    scrollChild = CreateFrame("Frame", nil, scroll)
    scrollChild:SetSize(WIDTH - 50, 1)
    scroll:SetScrollChild(scrollChild)

    emptyText = panel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyText:SetPoint("TOP", scroll, "TOP", 10, -20)
    emptyText:SetWidth(WIDTH - 60)
    emptyText:SetText("No results yet.\nGuildies with the addon show up here when they finish.")

    countText = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    countText:SetPoint("BOTTOM", 0, 20)

    panel:SetScript("OnShow", function()
        viewing = ns.Today()
        if IsInGuild() and C_GuildInfo and C_GuildInfo.GuildRoster then C_GuildInfo.GuildRoster() end
        refreshStats()
        refreshList()
    end)
end

function Board.Show()
    if not panel then build() end
    panel:Show()
end

function Board.Toggle()
    if not panel then build() end
    panel:SetShown(not panel:IsShown())
end

ns.On("RESULTS_UPDATED", function(puzzle)
    if panel and panel:IsShown() and (puzzle == nil or puzzle == viewing) then refreshList() end
end)
ns.On("GAME_FINISHED", function() Board.Refresh() end)
ns.On("SETTINGS_CHANGED", function() Board.Refresh() end)
ns.On("DAY_CHANGED", function()
    if panel and panel:IsShown() then
        viewing = ns.Today()
        Board.Refresh()
    end
end)

local roster = CreateFrame("Frame")
roster:RegisterEvent("GUILD_ROSTER_UPDATE")
roster:SetScript("OnEvent", function()
    updateRoster()
    if panel and panel:IsShown() then refreshList() end
end)
