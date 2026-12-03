local _, ns = ...

local UI = {}
ns.UI = UI

local TILE, GAP = 50, 6
local KEY_W, KEY_H, KEY_GAP, WIDE_KEY = 28, 40, 4, 44
local WHITE = "Interface\\Buttons\\WHITE8X8"

-- Colors -------------------------------------------------------------------

local PALETTES = {
    normal = { [2] = { 0.33, 0.55, 0.31 }, [1] = { 0.71, 0.62, 0.23 } },
    contrast = { [2] = { 0.96, 0.47, 0.23 }, [1] = { 0.52, 0.75, 0.98 } },
}
local ABSENT = { 0.23, 0.23, 0.24 }
local EMPTY_BG = { 0.07, 0.07, 0.08 }
local EMPTY_EDGE = { 0.23, 0.23, 0.24 }
local TYPED_EDGE = { 0.55, 0.55, 0.57 }
local KEY_BG = { 0.45, 0.46, 0.48 }

function ns.StateColor(state)
    if state == 0 then return ABSENT end
    local p = ns.db and ns.db.settings.contrast and PALETTES.contrast or PALETTES.normal
    return p[state]
end

-- State --------------------------------------------------------------------

local frame, tiles, keys, message, shareButton
local typed = "" -- letters of the guess in progress
local messageTimer

local function showMessage(text, seconds)
    message:SetText(text or "")
    if messageTimer then messageTimer:Cancel() end
    messageTimer = nil
    if text and seconds then
        messageTimer = C_Timer.NewTimer(seconds, function() message:SetText("") end)
    end
end

local function setTile(tile, letter, state, typedEdge)
    tile.letter:SetText(letter and letter:upper() or "")
    if state then
        local c = ns.StateColor(state)
        tile:SetBackdropColor(c[1], c[2], c[3])
        tile:SetBackdropBorderColor(c[1], c[2], c[3])
    else
        tile:SetBackdropColor(unpack(EMPTY_BG))
        tile:SetBackdropBorderColor(unpack(typedEdge and TYPED_EDGE or EMPTY_EDGE))
    end
end

function UI.Refresh()
    if not frame then return end
    local g = ns.CurrentGame()
    frame.title:SetText(("Guild Wordle #%d"):format(g.puzzle))

    local best = {} -- best state seen for each letter, for the keyboard
    for r = 1, ns.MAX_GUESSES do
        local guess, pattern = g.guesses[r], g.patterns[r]
        for c = 1, 5 do
            local tile = tiles[r][c]
            if guess then
                local letter, state = guess:sub(c, c), tonumber(pattern:sub(c, c))
                setTile(tile, letter, state)
                if not best[letter] or state > best[letter] then best[letter] = state end
            elseif r == #g.guesses + 1 and not g.done then
                local letter = typed:sub(c, c)
                setTile(tile, letter ~= "" and letter or nil, nil, letter ~= "")
            else
                setTile(tile, nil, nil)
            end
        end
    end

    for letter, key in pairs(keys) do
        local state = best[letter]
        local col = state and ns.StateColor(state) or KEY_BG
        key:SetBackdropColor(col[1], col[2], col[3])
    end

    shareButton:SetEnabled(g.done)
end

-- Input --------------------------------------------------------------------

function UI.Input(key)
    local g = ns.CurrentGame()
    if g.done then
        showMessage("Come back tomorrow for a new word!", 3)
        return
    end
    if key == "ENTER" then
        local ok, err = ns.SubmitGuess(typed)
        if ok then
            typed = ""
        else
            showMessage(err, 2)
        end
    elseif key == "BACK" then
        typed = typed:sub(1, -2)
    elseif #typed < ns.WORD_LEN then
        typed = typed .. key:lower()
    end
    UI.Refresh()
end

local function onKeyDown(self, key)
    local handled = true
    if key == "ESCAPE" then
        self:Hide()
    elseif key == "ENTER" then
        UI.Input("ENTER")
    elseif key == "BACKSPACE" or key == "DELETE" then
        UI.Input("BACK")
    elseif key:match("^%u$") and not (IsControlKeyDown() or IsAltKeyDown()) then
        UI.Input(key)
    else
        handled = false
    end
    -- Let movement keys, keybinds etc. through. Can't change this in combat,
    -- which is why the window closes when combat starts.
    if not InCombatLockdown() then self:SetPropagateKeyboardInput(not handled) end
end

-- Building -----------------------------------------------------------------

local function makeBackdropFrame(parent, ftype)
    local f = CreateFrame(ftype or "Frame", nil, parent, "BackdropTemplate")
    f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 2 })
    return f
end

local function makeKey(parent, label, value, width)
    local b = makeBackdropFrame(parent, "Button")
    b:SetSize(width, KEY_H)
    b:SetBackdropBorderColor(0, 0, 0, 0.6)
    local text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("CENTER")
    text:SetText(label)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.15)
    b:SetScript("OnClick", function() UI.Input(value) end)
    return b
end

local function build()
    local width = 5 * TILE + 4 * GAP + 76
    frame = CreateFrame("Frame", "GuildWordleFrame", UIParent, "BasicFrameTemplateWithInset")
    frame:SetSize(width, 600)
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relPoint, x, y = self:GetPoint()
        ns.db.pos = { point, relPoint, x, y }
    end)
    local pos = ns.db.pos
    if pos then
        frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        frame:SetPoint("CENTER", -120, 0)
    end
    frame:Hide()

    frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.title:SetPoint("TOP", 0, -5)

    message = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    message:SetPoint("TOP", 0, -34)

    -- Tile grid
    tiles = {}
    local gridLeft = (width - (5 * TILE + 4 * GAP)) / 2
    for r = 1, ns.MAX_GUESSES do
        tiles[r] = {}
        for c = 1, 5 do
            local t = makeBackdropFrame(frame)
            t:SetSize(TILE, TILE)
            t:SetPoint("TOPLEFT", gridLeft + (c - 1) * (TILE + GAP), -56 - (r - 1) * (TILE + GAP))
            t.letter = t:CreateFontString(nil, "OVERLAY", "GameFontHighlightHuge")
            t.letter:SetPoint("CENTER", 0, 1)
            tiles[r][c] = t
        end
    end

    -- On-screen keyboard
    keys = {}
    local rows = { "qwertyuiop", "asdfghjkl", "zxcvbnm" }
    local keyTop = -56 - ns.MAX_GUESSES * (TILE + GAP) - 8
    for i, letters in ipairs(rows) do
        local rowWidth = #letters * KEY_W + (#letters - 1) * KEY_GAP
        if i == 3 then rowWidth = rowWidth + 2 * (WIDE_KEY + KEY_GAP) end
        local x = (width - rowWidth) / 2
        local y = keyTop - (i - 1) * (KEY_H + KEY_GAP)
        local function place(b, w)
            b:SetPoint("TOPLEFT", x, y)
            x = x + w + KEY_GAP
        end
        if i == 3 then place(makeKey(frame, "Enter", "ENTER", WIDE_KEY), WIDE_KEY) end
        for k = 1, #letters do
            local l = letters:sub(k, k)
            local b = makeKey(frame, l:upper(), l:upper(), KEY_W)
            keys[l] = b
            place(b, KEY_W)
        end
        if i == 3 then place(makeKey(frame, "Del", "BACK", WIDE_KEY), WIDE_KEY) end
    end

    -- Bottom buttons
    local boardButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    boardButton:SetSize(120, 24)
    boardButton:SetPoint("BOTTOMLEFT", 20, 14)
    boardButton:SetText("Guild Board")
    boardButton:SetScript("OnClick", function() ns.Board.Toggle() end)

    shareButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    shareButton:SetSize(120, 24)
    shareButton:SetPoint("BOTTOMRIGHT", -20, 14)
    shareButton:SetText("Share to Guild")
    shareButton:SetScript("OnClick", function() ns.Share() end)

    frame:EnableKeyboard(true)
    frame:SetScript("OnKeyDown", onKeyDown)
    frame:SetScript("OnShow", function(self)
        if InCombatLockdown() then
            ns.Print("You can't play during combat.")
            self:Hide()
            return
        end
        self:SetPropagateKeyboardInput(true)
        UI.Refresh()
        local g = ns.CurrentGame()
        if g.done then
            showMessage(g.won and "Solved! Check the Guild Board." or ("The word was " .. ns.AnswerFor(g.puzzle):upper()))
        else
            showMessage(nil)
        end
    end)
end

function UI.Show()
    if not frame then build() end
    frame:Show()
end

function UI.Toggle()
    if not frame then build() end
    frame:SetShown(not frame:IsShown())
end

function UI.Frame()
    if not frame then build() end
    return frame
end

-- Reactions ----------------------------------------------------------------

local PRAISE = { "Genius!", "Magnificent!", "Impressive!", "Splendid!", "Great!", "Phew!" }

ns.On("GAME_UPDATED", function() UI.Refresh() end)
ns.On("SETTINGS_CHANGED", function() UI.Refresh() end)
ns.On("DAY_CHANGED", function()
    typed = ""
    if frame and frame:IsShown() then
        showMessage("A new word is ready!", 4)
        UI.Refresh()
    end
end)
ns.On("COMBAT_STARTED", function()
    if frame and frame:IsShown() then frame:Hide() end
end)
ns.On("GAME_FINISHED", function(g)
    if not frame then return end
    if g.won then
        showMessage(PRAISE[#g.guesses])
    else
        showMessage("The word was " .. ns.AnswerFor(g.puzzle):upper())
    end
    C_Timer.After(1.5, function()
        if frame:IsShown() then ns.Board.Show() end
    end)
end)
