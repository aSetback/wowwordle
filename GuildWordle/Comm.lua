-- Guild addon-channel messages. Fields are separated by ";".
--   R;puzzle;score;pattern              sender's own result, sent when they finish
--   Q;puzzle;version                    "what results do you have for today?" (sent at login)
--   S;puzzle;name,score,pattern;...     results relayed in reply to a Q (several per message)
local _, ns = ...

local PREFIX = "GWordle1"
local MAX_LEN = 250 -- addon messages are limited to 255 bytes
local Comm = {}
ns.Comm = Comm

-- Send queue ---------------------------------------------------------------
-- The client throttles addon messages per prefix (a small burst, then about one
-- a second), and blocks them during some instanced content. Queue them and retry.

local queue = {}
local tokens, MAX_TOKENS = 5, 5
local lastRefill = 0
local ticker

local function trySend(msg)
    local ok, r = pcall(C_ChatInfo.SendAddonMessage, PREFIX, msg, "GUILD")
    if not ok then return false end
    if r == nil or r == true or r == 0 then return true end
    if Enum and Enum.SendAddonMessageResult and r == Enum.SendAddonMessageResult.Success then return true end
    return false
end

local function pump()
    local now = GetTime()
    tokens = math.min(MAX_TOKENS, tokens + (now - lastRefill))
    lastRefill = now
    while tokens >= 1 and queue[1] do
        local item = queue[1]
        if trySend(item.msg) then
            table.remove(queue, 1)
            tokens = tokens - 1
        else
            item.tries = item.tries + 1
            if item.tries > 300 then table.remove(queue, 1) end -- give up after ~5 minutes
            break
        end
    end
    if not queue[1] and ticker then
        ticker:Cancel()
        ticker = nil
    end
end

local function send(msg)
    if not IsInGuild() then return end
    table.insert(queue, { msg = msg, tries = 0 })
    if not ticker then
        pump()
        if queue[1] then ticker = C_Timer.NewTicker(1, pump) end
    end
end

-- Outgoing -----------------------------------------------------------------

function Comm.SendResult(puzzle, score, pattern)
    send(("R;%d;%d;%s"):format(puzzle, score, pattern))
end

function Comm.LoginSync()
    if not IsInGuild() then return end
    local today = ns.Today()
    send(("Q;%d;%s"):format(today, ns.VERSION))
    -- Re-announce our own result in case we finished while everyone was offline.
    local g = ns.charDB.game
    if g and g.done and g.puzzle == today then
        Comm.SendResult(g.puzzle, ns.GameScore(g), ns.ResultPattern(g))
    end
end

-- Replying to a Q: wait a random moment, then send only what nobody else has
-- sent in the meantime, so a dozen online guildies don't all repeat the same list.
local pending = {} -- [puzzle] = { [player] = true }

local function flushReplies(puzzle)
    local list = pending[puzzle]
    pending[puzzle] = nil
    if not list then return end
    local results = ns.ResultsFor(puzzle)
    local header = ("S;%d"):format(puzzle)
    local msg = header
    for player in pairs(list) do
        local r = results[player]
        if r then
            local entry = (";%s,%d,%s"):format(player, r.s, r.p)
            if #msg + #entry > MAX_LEN then
                send(msg)
                msg = header
            end
            msg = msg .. entry
        end
    end
    if msg ~= header then send(msg) end
end

local function queueReplies(puzzle)
    if pending[puzzle] then return end -- already answering this puzzle
    local list = {}
    local any = false
    for player in pairs(ns.ResultsFor(puzzle)) do
        list[player] = true
        any = true
    end
    if not any then return end
    pending[puzzle] = list
    C_Timer.After(1 + math.random() * 4, function() flushReplies(puzzle) end)
end

local function heard(puzzle, player)
    if pending[puzzle] then pending[puzzle][player] = nil end
end

-- Incoming -----------------------------------------------------------------

local warnedVersion = false

local function onMessage(text, sender)
    local kind, rest = text:match("^(%a);(.*)$")
    if not kind then return end

    if kind == "R" then
        local puzzle, score, pattern = rest:match("^(%d+);(%d+);([012]+)$")
        puzzle, score = tonumber(puzzle), tonumber(score)
        if not puzzle then return end
        heard(puzzle, sender)
        if ns.RecordResult(puzzle, sender, score, pattern)
            and puzzle == ns.Today() and ns.db.settings.announce then
            ns.Print(("%s finished #%d: %s"):format(ns.ShortName(sender), puzzle, ns.ScoreText(score)))
        end
    elseif kind == "S" then
        local puzzle, entries = rest:match("^(%d+)(.*)$")
        puzzle = tonumber(puzzle)
        if not puzzle then return end
        for player, score, pattern in entries:gmatch(";([^;,]+),(%d+),([012]+)") do
            heard(puzzle, player)
            ns.RecordResult(puzzle, player, tonumber(score), pattern)
        end
    elseif kind == "Q" then
        local puzzle, version = rest:match("^(%d+);(.*)$")
        puzzle = tonumber(puzzle)
        if not puzzle then return end
        if not warnedVersion and ns.IsNewerVersion(version, ns.VERSION) then
            warnedVersion = true
            ns.Print(("A guildie has a newer version (%s). Please update!"):format(version))
        end
        queueReplies(puzzle)
    end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("CHAT_MSG_ADDON")
frame:SetScript("OnEvent", function(_, _, prefix, text, channel, sender)
    if prefix ~= PREFIX or channel ~= "GUILD" then return end
    if not ns.db then return end
    -- We receive our own guild messages too.
    if not sender:find("-", 1, true) then sender = sender .. "-" .. (GetNormalizedRealmName() or "") end
    if sender == ns.PlayerKey() then return end
    onMessage(text, sender)
end)

C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
