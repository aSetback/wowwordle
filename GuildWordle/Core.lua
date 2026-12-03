local ADDON, ns = ...

local GetMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
ns.VERSION = (GetMeta and GetMeta(ADDON, "Version")) or "0"

local CHAT_TAG = "|cff6aaa64[Guild Wordle]|r "
function ns.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage(CHAT_TAG .. msg)
end

-- Tiny event bus between files --------------------------------------------

local listeners = {}
function ns.On(event, fn)
    listeners[event] = listeners[event] or {}
    table.insert(listeners[event], fn)
end
function ns.Fire(event, ...)
    for _, fn in ipairs(listeners[event] or {}) do fn(...) end
end

-- Dates --------------------------------------------------------------------

-- Realm date, so everyone on the realm rolls over to the next puzzle together.
function ns.Today()
    if C_DateAndTime and C_DateAndTime.GetCurrentCalendarTime then
        local t = C_DateAndTime.GetCurrentCalendarTime()
        if t and t.year and t.year > 2000 then
            return ns.PuzzleNumberFor(t.year, t.month, t.monthDay)
        end
    end
    local t = date("!*t", GetServerTime())
    return ns.PuzzleNumberFor(t.year, t.month, t.day)
end

-- Identity -----------------------------------------------------------------

-- Full "Name-Realm", matching the sender format of CHAT_MSG_ADDON.
function ns.PlayerKey()
    local name, realm = UnitFullName("player")
    realm = realm or GetNormalizedRealmName()
    if realm and realm ~= "" then return name .. "-" .. realm end
    return name
end

function ns.ShortName(key)
    return Ambiguate(key, "guild")
end

-- Saved data ---------------------------------------------------------------
-- GuildWordleDB (account): guild results, settings, window position.
-- GuildWordleCharDB (character): today's game and personal stats.

local KEEP_DAYS = 30

local function initDB()
    GuildWordleDB = GuildWordleDB or {}
    local db = GuildWordleDB
    db.results = db.results or {}
    db.settings = db.settings or {}
    if db.settings.announce == nil then db.settings.announce = true end
    if db.settings.contrast == nil then db.settings.contrast = false end
    ns.db = db

    GuildWordleCharDB = GuildWordleCharDB or {}
    local c = GuildWordleCharDB
    c.stats = c.stats or { played = 0, won = 0, streak = 0, maxStreak = 0, dist = { 0, 0, 0, 0, 0, 0 } }
    ns.charDB = c
end

local function pruneResults()
    local cutoff = ns.Today() - KEEP_DAYS
    for puzzle in pairs(ns.db.results) do
        if puzzle < cutoff then ns.db.results[puzzle] = nil end
    end
end

-- Results are shared across the account; wipe them if this character's guild differs,
-- so two guilds' boards never mix.
local function checkGuild()
    local guild = GetGuildInfo("player")
    if not guild then return end
    local key = guild .. "-" .. (GetNormalizedRealmName() or "")
    if ns.db.guild ~= key then
        ns.db.guild = key
        wipe(ns.db.results)
        ns.Fire("RESULTS_UPDATED")
    end
end

-- Returns true if this was new information.
function ns.RecordResult(puzzle, player, score, pattern)
    puzzle, score = tonumber(puzzle), tonumber(score)
    if not puzzle or not player or player == "" then return false end
    if not ns.IsValidResult(score, pattern) then return false end
    if puzzle < ns.Today() - KEEP_DAYS or puzzle > ns.Today() + 1 then return false end
    local day = ns.db.results[puzzle]
    if not day then
        day = {}
        ns.db.results[puzzle] = day
    end
    local old = day[player]
    if old and old.s == score and old.p == pattern then return false end
    day[player] = { s = score, p = pattern }
    ns.Fire("RESULTS_UPDATED", puzzle)
    return true
end

function ns.ResultsFor(puzzle)
    return ns.db.results[puzzle] or {}
end

-- Today's game -------------------------------------------------------------

function ns.CurrentGame()
    local today = ns.Today()
    local g = ns.charDB.game
    if not g or g.puzzle ~= today then
        g = { puzzle = today, guesses = {}, patterns = {}, done = false, won = false }
        ns.charDB.game = g
    end
    return g
end

function ns.ResultPattern(game)
    return table.concat(game.patterns)
end

function ns.GameScore(game)
    return game.won and #game.guesses or ns.FAIL_SCORE
end

-- The streak shown to the player: broken if the last win wasn't today or yesterday.
function ns.CurrentStreak()
    local s = ns.charDB.stats
    if s.lastWon and s.lastWon >= ns.Today() - 1 then return s.streak end
    return 0
end

local function finishGame(g)
    g.done = true
    local s = ns.charDB.stats
    s.played = s.played + 1
    if g.won then
        s.won = s.won + 1
        s.dist[#g.guesses] = (s.dist[#g.guesses] or 0) + 1
        s.streak = (s.lastWon == g.puzzle - 1) and (s.streak + 1) or 1
        s.lastWon = g.puzzle
        s.maxStreak = math.max(s.maxStreak, s.streak)
    else
        s.streak = 0
    end
    local score, pattern = ns.GameScore(g), ns.ResultPattern(g)
    ns.RecordResult(g.puzzle, ns.PlayerKey(), score, pattern)
    ns.Comm.SendResult(g.puzzle, score, pattern)
    ns.Fire("GAME_FINISHED", g)
end

-- Returns ok, errorMessage.
function ns.SubmitGuess(word)
    local g = ns.CurrentGame()
    if g.done then return false, "You've already played today. Come back tomorrow!" end
    word = (word or ""):lower()
    if #word ~= ns.WORD_LEN then return false, "Not enough letters" end
    if word:find("[^a-z]") then return false, "Letters only" end
    if not ns.IsValidWord(word) then return false, "Not in word list" end
    local pattern = ns.Score(word, ns.AnswerFor(g.puzzle))
    table.insert(g.guesses, word)
    table.insert(g.patterns, pattern)
    if pattern == "22222" then
        g.won = true
        finishGame(g)
    elseif #g.guesses >= ns.MAX_GUESSES then
        finishGame(g)
    end
    ns.Fire("GAME_UPDATED", g)
    return true
end

-- Events -------------------------------------------------------------------

local lastPuzzle
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("PLAYER_GUILD_UPDATE")
frame:RegisterEvent("PLAYER_REGEN_DISABLED")
frame:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "ADDON_LOADED" and arg1 == ADDON then
        initDB()
        ns.InitWords()
        ns.Fire("LOADED")
    elseif event == "PLAYER_ENTERING_WORLD" then
        local isLogin, isReload = arg1, arg2
        if isLogin or isReload then
            -- Guild info and the realm calendar aren't reliable right at login.
            C_Timer.After(8, function()
                checkGuild()
                pruneResults()
                lastPuzzle = ns.Today()
                ns.Comm.LoginSync()
            end)
            C_Timer.NewTicker(30, function()
                local today = ns.Today()
                if lastPuzzle and today ~= lastPuzzle then
                    lastPuzzle = today
                    pruneResults()
                    ns.Fire("DAY_CHANGED", today)
                end
            end)
        end
    elseif event == "PLAYER_GUILD_UPDATE" then
        checkGuild()
    elseif event == "PLAYER_REGEN_DISABLED" then
        ns.Fire("COMBAT_STARTED")
    end
end)

-- Slash commands -----------------------------------------------------------

local function help()
    ns.Print("Commands:")
    print("  /wordle - open or close the game")
    print("  /wordle board - open the guild leaderboard")
    print("  /wordle share - post your result to guild chat")
    print("  /wordle announce - toggle chat messages when guildies finish")
    print("  /wordle contrast - toggle high-contrast (colorblind) colors")
end

SLASH_GUILDWORDLE1 = "/wordle"
SLASH_GUILDWORDLE2 = "/gwordle"
SlashCmdList.GUILDWORDLE = function(msg)
    local cmd = strtrim(msg or ""):lower()
    if cmd == "" then
        ns.UI.Toggle()
    elseif cmd == "board" then
        ns.UI.Show()
        ns.Board.Show()
    elseif cmd == "share" then
        ns.Share()
    elseif cmd == "announce" then
        ns.db.settings.announce = not ns.db.settings.announce
        ns.Print("Guild finish announcements " .. (ns.db.settings.announce and "on." or "off."))
    elseif cmd == "contrast" then
        ns.db.settings.contrast = not ns.db.settings.contrast
        ns.Print("High-contrast colors " .. (ns.db.settings.contrast and "on." or "off."))
        ns.Fire("SETTINGS_CHANGED")
    else
        help()
    end
end

function ns.Share()
    local g = ns.CurrentGame()
    if not g.done then
        ns.Print("Finish today's puzzle first.")
        return
    end
    if not IsInGuild() then
        ns.Print("You're not in a guild.")
        return
    end
    SendChatMessage(ns.ShareText(g.puzzle, ns.GameScore(g), ns.ResultPattern(g)), "GUILD")
end

-- Addon compartment (the addons button by the minimap), set in the .toc.
function GuildWordle_OnCompartmentClick()
    ns.UI.Toggle()
end
