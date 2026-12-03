-- Pure game logic: no WoW API calls here, so tests/ can run it with plain Lua 5.1.
local _, ns = ...

ns.WORD_LEN = 5
ns.MAX_GUESSES = 6
ns.FAIL_SCORE = 7 -- stored score for a loss ("X/6")

-- Puzzle #1 is this realm date. Everyone in the guild gets the same number on the same day.
ns.EPOCH_Y, ns.EPOCH_M, ns.EPOCH_D = 2026, 12, 1

-- Answers and guesses ------------------------------------------------------

local answers, valid

local function decodeAnswers()
    answers, valid = {}, {}
    local enc = ns.ANSWERS_ENC
    for i = 0, ns.ANSWER_COUNT - 1 do
        local w = {}
        for j = 0, 4 do
            local c = enc:byte(i * 5 + j + 1) - 97
            w[j + 1] = string.char(97 + (c - i * 7 - j * 3) % 26)
        end
        local word = table.concat(w)
        answers[i + 1] = word
        valid[word] = true
    end
    local g = ns.GUESSES_STR
    for k = 1, #g, 5 do
        valid[g:sub(k, k + 4)] = true
    end
    -- Free the encoded strings; the tables above are all we need.
    ns.ANSWERS_ENC, ns.GUESSES_STR = nil, nil
end

function ns.InitWords()
    if not answers then decodeAnswers() end
end

function ns.IsValidWord(word)
    return valid[word] == true
end

function ns.AnswerFor(puzzle)
    return answers[(puzzle - 1) % #answers + 1]
end

function ns.AnswerCount()
    return #answers
end

-- Dates --------------------------------------------------------------------

-- Days since 1970-01-01 for a proleptic Gregorian date (Howard Hinnant's algorithm).
function ns.DaysFromCivil(y, m, d)
    if m <= 2 then y = y - 1 end
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local mp = (m + 9) % 12
    local doy = math.floor((153 * mp + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

function ns.PuzzleNumberFor(y, m, d)
    return ns.DaysFromCivil(y, m, d) - ns.DaysFromCivil(ns.EPOCH_Y, ns.EPOCH_M, ns.EPOCH_D) + 1
end

-- Scoring ------------------------------------------------------------------

-- Returns a 5-character string of digits: 2 = right spot, 1 = in word, 0 = not in word.
-- Handles repeated letters the standard way: exact matches claim letters first.
function ns.Score(guess, answer)
    local res, remaining = {}, {}
    for i = 1, 5 do
        local a = answer:sub(i, i)
        if guess:sub(i, i) == a then
            res[i] = 2
        else
            res[i] = 0
            remaining[a] = (remaining[a] or 0) + 1
        end
    end
    for i = 1, 5 do
        if res[i] == 0 then
            local g = guess:sub(i, i)
            if (remaining[g] or 0) > 0 then
                res[i] = 1
                remaining[g] = remaining[g] - 1
            end
        end
    end
    return table.concat(res)
end

-- A result is a score (1-6, or 7 for a loss) and the concatenated row patterns.
function ns.IsValidResult(score, pattern)
    score = tonumber(score)
    if not score or score < 1 or score > ns.FAIL_SCORE or score % 1 ~= 0 then return false end
    if type(pattern) ~= "string" or pattern:find("[^012]") then return false end
    local rows = math.min(score, ns.MAX_GUESSES)
    if #pattern ~= rows * 5 then return false end
    local last = pattern:sub(-5)
    if score <= ns.MAX_GUESSES then
        if last ~= "22222" then return false end
        -- Only the final row may be a full match.
        for r = 1, rows - 1 do
            if pattern:sub(r * 5 - 4, r * 5) == "22222" then return false end
        end
    else
        for r = 1, rows do
            if pattern:sub(r * 5 - 4, r * 5) == "22222" then return false end
        end
    end
    return true
end

function ns.ScoreText(score)
    return (score == ns.FAIL_SCORE and "X" or tostring(score)) .. "/" .. ns.MAX_GUESSES
end

-- Raid target icons for guild chat: triangle (green) = right spot, star (yellow) = in the
-- word, skull = not in the word. The short {rtN} codes keep a 6-guess loss under the
-- 255-character chat limit ("{triangle}" is twice as long).
local SHARE_ICONS = { ["2"] = "{rt4}", ["1"] = "{rt1}", ["0"] = "{rt8}" }

-- Spoiler-free text for guild chat, e.g. "Guild Wordle #12 2/6: {rt8}{rt1}... {rt4}{rt4}..."
function ns.ShareText(puzzle, score, pattern)
    local rows = {}
    for r = 1, #pattern / 5 do
        rows[r] = pattern:sub(r * 5 - 4, r * 5):gsub("[012]", SHARE_ICONS)
    end
    return ("Guild Wordle #%d %s: %s"):format(puzzle, ns.ScoreText(score), table.concat(rows, " "))
end

-- Compare dotted version strings: returns true if a is newer than b.
function ns.IsNewerVersion(a, b)
    local pa, pb = {}, {}
    for n in tostring(a):gmatch("%d+") do pa[#pa + 1] = tonumber(n) end
    for n in tostring(b):gmatch("%d+") do pb[#pb + 1] = tonumber(n) end
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then return x > y end
    end
    return false
end
