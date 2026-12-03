-- Run from the repo root:  lua5.1 tests/run.lua
-- Loads the addon against a stubbed WoW API: unit-tests the logic, then simulates
-- two guildies playing and syncing over the addon channel.

local ADDON_DIR = "GuildWordle/"
local failures, passed = 0, 0

local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failures = failures + 1
        print("FAIL: " .. msg .. "\n" .. debug.traceback("", 2))
    end
end
local function eq(a, b, msg) check(a == b, ("%s (expected %s, got %s)"):format(msg, tostring(b), tostring(a))) end

------------------------------------------------------------------------------
-- WoW API stubs. Each simulated client gets its own globals table.
------------------------------------------------------------------------------

local bus = {}     -- guild addon channel: list of clients
local clock = 0
local timers = {}  -- { at, fn, interval, cancelled }

local function addTimer(delay, fn, interval)
    local t = { at = clock + delay, fn = fn, interval = interval }
    t.Cancel = function(self) self.cancelled = true end
    timers[#timers + 1] = t
    return t
end

local function advance(seconds)
    local stop = clock + seconds
    while true do
        table.sort(timers, function(a, b) return a.at < b.at end)
        local t = timers[1]
        if not t or t.at > stop then break end
        table.remove(timers, 1)
        clock = t.at
        if not t.cancelled then
            t.fn(t)
            if t.interval and not t.cancelled then
                t.at = clock + t.interval
                timers[#timers + 1] = t
            end
        end
    end
    clock = stop
end

-- A frame stub: any method call works; scripts and events are recorded.
local function newFrame(env, name)
    local f = { scripts = {}, events = {}, shown = true, propagate = false, width = 100, height = 100 }
    local methods = {
        SetScript = function(self, k, fn) self.scripts[k] = fn end,
        GetScript = function(self, k) return self.scripts[k] end,
        RegisterEvent = function(self, e) self.events[e] = true; env.__eventFrames[#env.__eventFrames + 1] = self end,
        Show = function(self)
            if not self.shown then
                self.shown = true
                if self.scripts.OnShow then self.scripts.OnShow(self) end
            end
        end,
        Hide = function(self)
            if self.shown then
                self.shown = false
                if self.scripts.OnHide then self.scripts.OnHide(self) end
            end
        end,
        SetShown = function(self, v) if v then self:Show() else self:Hide() end end,
        IsShown = function(self) return self.shown end,
        SetText = function(self, t) self.text = t end,
        GetText = function(self) return self.text end,
        SetEnabled = function(self, v) self.enabled = v end,
        SetPropagateKeyboardInput = function(self, v) self.propagate = v end,
        SetHeight = function(self, h) self.height = h end,
        SetWidth = function(self, w) self.width = w end,
        SetSize = function(self, w, h) self.width, self.height = w, h end,
        GetHeight = function(self) return self.height end,
        GetPoint = function() return "CENTER", nil, "CENTER", 0, 0 end,
        CreateFontString = function() return newFrame(env) end,
        CreateTexture = function() return newFrame(env) end,
        Click = function(self) if self.scripts.OnClick then self.scripts.OnClick(self) end end,
    }
    if name then env[name] = f end
    return setmetatable(f, { __index = function(_, k) return methods[k] or function() end end })
end

local function newClient(playerName, guild)
    local env = setmetatable({}, { __index = _G })
    env.__eventFrames = {}
    env.__printed = {}
    env.__chat = {}
    env.__online = true
    env._G = env

    function env.fire(event, ...)
        for _, f in ipairs(env.__eventFrames) do
            if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
        end
    end

    env.CreateFrame = function(_, name) local f = newFrame(env, name); f.shown = name == nil; return f end
    env.UIParent = newFrame(env)
    env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) table.insert(env.__printed, m) end }
    env.print = function(...) table.insert(env.__printed, table.concat({ ... }, " ")) end
    env.C_Timer = {
        After = function(d, fn) addTimer(d, function() fn() end) end,
        NewTimer = function(d, fn) return addTimer(d, function(t) fn(t) end) end,
        NewTicker = function(d, fn) return addTimer(d, function(t) fn(t) end, d) end,
    }
    env.GetTime = function() return clock end
    env.GetServerTime = function() return env.__now end
    env.C_DateAndTime = {
        GetCurrentCalendarTime = function()
            local t = os.date("!*t", env.__now)
            return { year = t.year, month = t.month, monthDay = t.day }
        end,
    }
    env.date = os.date
    env.UnitFullName = function() return playerName, "Realm" end
    env.UnitName = function() return playerName end
    env.GetNormalizedRealmName = function() return "Realm" end
    env.Ambiguate = function(n) return (n:gsub("%-Realm$", "")) end
    env.GetGuildInfo = function() return guild end
    env.IsInGuild = function() return guild ~= nil end
    env.GetNumGuildMembers = function() return 0 end
    env.InCombatLockdown = function() return env.__combat end
    env.IsControlKeyDown = function() return false end
    env.IsAltKeyDown = function() return false end
    env.SendChatMessage = function(msg, chan) table.insert(env.__chat, { msg = msg, chan = chan }) end
    env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
    env.strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
    env.SlashCmdList = {}
    env.C_AddOns = { GetAddOnMetadata = function(_, k) return k == "Version" and env.__version or nil end }
    env.__version = "1.0.0"
    env.C_GuildInfo = { GuildRoster = function() end }
    env.GameTooltip = newFrame(env)
    env.RAID_CLASS_COLORS = {}
    env.unpack = unpack
    env.C_ChatInfo = {
        RegisterAddonMessagePrefix = function() return true end,
        SendAddonMessage = function(prefix, msg, chan)
            assert(#msg <= 255, "addon message too long: " .. #msg)
            if env.__blockComms then return 9 end
            for _, other in ipairs(bus) do
                if other.__online then
                    other.fire("CHAT_MSG_ADDON", prefix, msg, chan, playerName .. "-Realm")
                end
            end
            return 0
        end,
    }

    local ns = {}
    local toc = io.open(ADDON_DIR .. "GuildWordle.toc"):read("*a")
    for file in toc:gmatch("\n([%w_]+%.lua)") do
        local chunk = assert(loadfile(ADDON_DIR .. file))
        setfenv(chunk, env)
        chunk("GuildWordle", ns)
    end
    env.ns = ns
    bus[#bus + 1] = env
    return env, ns
end

local function login(env)
    env.fire("ADDON_LOADED", "GuildWordle")
    env.fire("PLAYER_ENTERING_WORLD", true, false)
end

local DAY = 86400
local START = os.time({ year = 2026, month = 12, day = 3, hour = 12 }) -- puzzle #3 (local-time base; fine for tests)

------------------------------------------------------------------------------
-- Unit tests: logic
------------------------------------------------------------------------------

do
    local env, ns = newClient("Solo", nil)
    env.__now = START
    bus = {}
    login(env)

    eq(ns.Score("crane", "crane"), "22222", "exact match")
    eq(ns.Score("abcde", "fghij"), "00000", "no match")
    eq(ns.Score("eerie", "there"), "10102", "duplicate letters: extra Es")
    eq(ns.Score("speed", "abide"), "00101", "duplicate letters: one E present")
    eq(ns.Score("llama", "hello"), "11000", "duplicate Ls both present")
    eq(ns.Score("lolly", "hello"), "01220", "duplicate Ls: both exact, third absent")

    eq(ns.PuzzleNumberFor(2026, 12, 1), 1, "epoch is puzzle 1")
    eq(ns.PuzzleNumberFor(2026, 12, 31), 31, "end of December")
    eq(ns.PuzzleNumberFor(2027, 1, 1), 32, "year rollover")
    eq(ns.PuzzleNumberFor(2028, 3, 1) - ns.PuzzleNumberFor(2028, 2, 28), 2, "leap year")
    eq(ns.DaysFromCivil(1970, 1, 1), 0, "unix epoch")

    check(ns.AnswerCount() > 1500, "answer list decoded")
    local seen, dupes = {}, 0
    for n = 1, ns.AnswerCount() do
        local w = ns.AnswerFor(n)
        check(#w == 5 and not w:find("[^a-z]"), "answer is 5 lowercase letters: " .. w)
        check(ns.IsValidWord(w), "answer is a valid guess: " .. w)
        if seen[w] then dupes = dupes + 1 end
        seen[w] = true
    end
    eq(dupes, 0, "no duplicate answers")
    eq(ns.AnswerFor(1), ns.AnswerFor(1 + ns.AnswerCount()), "answers cycle")
    check(ns.IsValidWord("crane") and ns.IsValidWord("zymic"), "guess list loaded")
    check(not ns.IsValidWord("xqzvk"), "nonsense rejected")

    check(ns.IsValidResult(1, "22222"), "valid 1/6")
    check(ns.IsValidResult(3, "010000120022222"), "valid 3/6")
    check(ns.IsValidResult(7, ("01000"):rep(6)), "valid X/6")
    check(not ns.IsValidResult(3, "0100001200"), "wrong length")
    check(not ns.IsValidResult(2, "2222222222"), "solved twice")
    check(not ns.IsValidResult(7, ("22222"):rep(6)), "loss that was solved")
    check(not ns.IsValidResult(2, "01000x2222"), "bad characters")
    check(not ns.IsValidResult(0, ""), "score 0")

    eq(ns.ShareText(12, 2, "0120022222"),
        "Guild Wordle #12 2/6: {rt8}{rt1}{rt4}{rt8}{rt8} {rt4}{rt4}{rt4}{rt4}{rt4}", "share text uses raid icons")
    eq(ns.ShareText(12, 7, ("00000"):rep(6)), "Guild Wordle #12 X/6: " .. ("{rt8}"):rep(5) .. (" " .. ("{rt8}"):rep(5)):rep(5), "share text loss")
    check(#ns.ShareText(99999, 7, ("01201"):rep(6)) <= 255, "longest share text fits in chat")

    check(ns.IsNewerVersion("1.0.1", "1.0.0"), "newer patch")
    check(ns.IsNewerVersion("1.10", "1.9"), "numeric compare")
    check(not ns.IsNewerVersion("1.0", "1.0.0"), "equal versions")
end

------------------------------------------------------------------------------
-- Simulation: two guildies
------------------------------------------------------------------------------

bus = {}
local alice, A = newClient("Alice", "Good Guild")
local bob, B = newClient("Bob", "Good Guild")
alice.__now, bob.__now = START, START
login(alice)
login(bob)
advance(10)

local today = A.Today()
eq(today, 3, "Dec 3 is puzzle 3")
eq(B.Today(), today, "both clients agree on the puzzle")
local answer = A.AnswerFor(today)

-- Alice plays through the UI: open it, type with the keyboard, press Enter.
alice.SlashCmdList.GUILDWORDLE("")
local frame = alice.GuildWordleFrame
check(frame and frame:IsShown(), "game window opens")

local function typeWord(word)
    for c in word:gmatch(".") do frame.scripts.OnKeyDown(frame, c:upper()) end
    frame.scripts.OnKeyDown(frame, "ENTER")
end

-- A bad word is rejected and doesn't use a guess.
typeWord("xqzvk")
eq(#A.CurrentGame().guesses, 0, "invalid word doesn't count")
for _ = 1, 5 do frame.scripts.OnKeyDown(frame, "BACKSPACE") end
check(frame.propagate == false, "letters are captured, not passed to keybinds")
frame.scripts.OnKeyDown(frame, "F1")
check(frame.propagate == true, "other keys pass through")

-- Pick a wrong guess that's in the list, then the answer.
local wrong = A.AnswerFor(today + 1)
if wrong == answer then wrong = A.AnswerFor(today + 2) end
typeWord(wrong)
eq(#A.CurrentGame().guesses, 1, "first guess recorded")
frame.scripts.OnKeyDown(frame, "A")
frame.scripts.OnKeyDown(frame, "BACKSPACE")
typeWord(answer)
local g = A.CurrentGame()
check(g.done and g.won, "Alice solved it")
eq(A.GameScore(g), 2, "in 2 guesses")
eq(A.charDB.stats.streak, 1, "streak started")
eq(A.charDB.stats.dist[2], 1, "distribution updated")
advance(5)

-- Bob heard Alice's result live and got an announcement.
local r = B.ResultsFor(today)["Alice-Realm"]
check(r and r.s == 2, "Bob received Alice's result")
local announced = false
for _, m in ipairs(bob.__printed) do if m:find("Alice finished #3: 2/6") then announced = true end end
check(announced, "Bob saw the announcement")

-- More guesses after finishing are refused.
local ok = A.SubmitGuess(answer)
check(not ok, "can't play twice")

-- Share posts spoiler-free text to guild chat.
alice.SlashCmdList.GUILDWORDLE("share")
eq(alice.__chat[1] and alice.__chat[1].chan, "GUILD", "shared to guild")
check(alice.__chat[1] and not alice.__chat[1].msg:lower():find(answer), "share has no spoiler")

-- Board shows both players' results once Bob loses.
for _ = 1, 6 do
    local w = B.AnswerFor(today + 10)
    B.SubmitGuess(w ~= answer and w or B.AnswerFor(today + 11))
end
local bg = B.CurrentGame()
check(bg.done and not bg.won, "Bob ran out of guesses")
eq(B.charDB.stats.streak, 0, "loss resets streak")
advance(5)
eq(A.ResultsFor(today)["Bob-Realm"].s, 7, "Alice got Bob's loss")

alice.SlashCmdList.GUILDWORDLE("board")
check(alice.GuildWordleBoard and alice.GuildWordleBoard:IsShown(), "board opens")

-- Carol logs in late and syncs today's results from the others.
local carol, C = newClient("Carol", "Good Guild")
carol.__now = START
login(carol)
advance(30)
check(C.ResultsFor(today)["Alice-Realm"], "Carol synced Alice's result")
check(C.ResultsFor(today)["Bob-Realm"], "Carol synced Bob's result")

-- Messages sent while comms are blocked (e.g. in a raid encounter) are retried.
local dave, D = newClient("Dave", "Good Guild")
dave.__now = START
login(dave)
advance(30)
dave.__blockComms = true
D.SubmitGuess(answer)
advance(5)
check(not A.ResultsFor(today)["Dave-Realm"], "blocked message not delivered yet")
dave.__blockComms = false
advance(3)
check(A.ResultsFor(today)["Dave-Realm"], "blocked message delivered once unblocked")

-- Results from offline-at-the-time players arrive via login re-announce.
local erin, E = newClient("Erin", "Good Guild")
erin.__now = START
login(erin)
advance(15)
alice.__online = false
E.SubmitGuess(answer)
advance(5)
alice.__online = true
check(not A.ResultsFor(today)["Erin-Realm"], "Alice missed Erin while offline")
login(alice)
advance(30)
check(A.ResultsFor(today)["Erin-Realm"], "Alice synced Erin after logging back in")

-- Forged or malformed messages are ignored.
alice.fire("CHAT_MSG_ADDON", "GWordle1", "R;3;1;22220", "GUILD", "Mallory-Realm")
alice.fire("CHAT_MSG_ADDON", "GWordle1", "S;3;Mallory-Realm,9,22222", "GUILD", "Bob-Realm")
alice.fire("CHAT_MSG_ADDON", "GWordle1", "garbage", "GUILD", "Bob-Realm")
alice.fire("CHAT_MSG_ADDON", "GWordle1", "R;3;1;22222", "WHISPER", "Mallory-Realm")
check(not A.ResultsFor(today)["Mallory-Realm"], "malformed results ignored")

-- Next day: new puzzle, streak continues on a win.
for _, env in ipairs({ alice, bob }) do env.__now = START + DAY end
advance(31)
eq(A.Today(), today + 1, "day rolled over")
local g2 = A.CurrentGame()
check(not g2.done and #g2.guesses == 0, "fresh game on the new day")
A.SubmitGuess(A.AnswerFor(today + 1))
eq(A.charDB.stats.streak, 2, "streak continues")
eq(A.CurrentStreak(), 2, "current streak shown")
alice.__now = START + 3 * DAY
eq(A.CurrentStreak(), 0, "streak shown as broken after a missed day")

-- Combat closes the window.
alice.__now = START + DAY
alice.SlashCmdList.GUILDWORDLE("")
if not frame:IsShown() then alice.SlashCmdList.GUILDWORDLE("") end
check(frame:IsShown(), "window open before combat")
alice.__combat = true
alice.fire("PLAYER_REGEN_DISABLED")
check(not frame:IsShown(), "combat closes the window")
alice.SlashCmdList.GUILDWORDLE("")
check(not frame:IsShown(), "can't open in combat")
alice.__combat = false

-- Changing guilds clears the old guild's results.
alice.GetGuildInfo = function() return "Other Guild" end
alice.fire("PLAYER_GUILD_UPDATE")
check(next(A.db.results) == nil, "guild change wipes results")

-- Relay replies are packed and never exceed the message size limit.
bus = {}
local big, Big = newClient("Big", "Good Guild")
big.__now = START
login(big)
advance(10)
for i = 1, 40 do
    Big.RecordResult(Big.Today(), ("Longcharactername%02d Tuffknuckles-Realm"):format(i), 7, ("01201"):rep(6))
end
local sent = 0
local origSend = big.C_ChatInfo.SendAddonMessage
big.C_ChatInfo.SendAddonMessage = function(p, m, c) sent = sent + 1; return origSend(p, m, c) end
big.fire("CHAT_MSG_ADDON", "GWordle1", "Q;3;1.0.0", "GUILD", "Someone-Realm")
advance(60)
check(sent > 1 and sent < 20, "40 results packed into a few messages (" .. sent .. ")")

print(("%d passed, %d failed"):format(passed, failures))
os.exit(failures == 0 and 0 or 1)
