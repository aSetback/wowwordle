# Guild Wordle

A daily five-letter word puzzle for World of Warcraft: Forever, shared with your whole guild.

- **One word a day for the whole guild.** The word is chosen from the realm date, so everyone
  gets the same puzzle and it changes at realm midnight. No server or internet needed.
- **Guild leaderboard.** When you finish, your result (score and colour pattern, never the
  letters) goes to guildies who have the addon. Anyone who logs in later picks up the day's
  results from whoever is online.
- **Personal stats.** Games played, win %, current and best streak, and guess distribution
  (per character).
- **Share button.** Posts a spoiler-free summary to guild chat using raid icons:
  triangle = right spot, star = in the word, skull = not in the word, one row per guess.
  `Guild Wordle #12 2/6: {rt8}{rt1}{rt4}{rt8}{rt8} {rt4}{rt4}{rt4}{rt4}{rt4}`

## Install

1. Download the latest zip (or run `tools/package.sh`).
2. Unzip it so the folder ends up at
   `World of Warcraft\_forever_\Interface\AddOns\GuildWordle\` (the folder that contains `GuildWordle.toc`).
3. Restart the game or `/reload`.

If the addon shows as "out of date", check your client's interface number with
`/run print((select(4, GetBuildInfo())))` and update the `## Interface:` line in
`GuildWordle.toc` (it ships with `16001`).

## Play

- `/wordle` opens the game (or click it in the addons button by the minimap).
- Type with your keyboard or click the on-screen keys. **Enter** submits, **Backspace** deletes,
  **Esc** closes. While the window is open, letter keys go to the game instead of your keybinds.
- Click **Guild Board** to see today's results; use the arrows to look at previous days.
  Hover a name to see their colour grid.

| Command | |
|---|---|
| `/wordle` | Open or close the game |
| `/wordle board` | Open the guild leaderboard |
| `/wordle share` | Post your result to guild chat |
| `/wordle announce` | Toggle "X finished #12: 4/6" chat messages |
| `/wordle contrast` | Toggle high-contrast (colourblind) colours |

## Good to know

- Only guildies with the addon installed appear on the board.
- The window closes when you enter combat (WoW doesn't let addons manage keyboard input in combat).
  Your game is saved, so just reopen it afterwards.
- Results sent during content where addon messages are blocked are retried automatically.
- Everyone needs the **same version** for the same daily word. You'll get a chat message if a
  guildie has a newer version.
- Results are kept for 30 days.
- It's on the honour system: the word list is in the addon files, so someone determined could
  find the answer. Don't spoil it for everyone!

## How it works

| File | |
|---|---|
| `Words.lua` | Generated answer list (shuffled and lightly obfuscated) and valid-guess list |
| `Logic.lua` | Scoring, dates and result validation (pure Lua, unit-tested) |
| `Core.lua` | Saved data, today's game, stats, slash commands |
| `Comm.lua` | Guild addon messages, the send queue and login sync |
| `UI.lua` | Game window and on-screen keyboard |
| `Board.lua` | Guild leaderboard and personal stats |

The addon uses the hidden guild addon channel (prefix `GWordle1`):

- `R;puzzle;score;pattern` is sent by a player when they finish (and again at login).
- `Q;puzzle;version` is sent at login to ask "what results do you have for today?"
- `S;puzzle;name,score,pattern;...` is the reply. Each online guildie waits a random moment and
  only sends results nobody else has already sent, so replies don't flood the channel.

A pattern is one digit per letter (`2` right spot, `1` in the word, `0` not in the word), five per
guess. A score of `7` means a loss (X/6).

## Development

```bash
lua5.1 tests/run.lua    # unit tests + a simulated multi-player guild against stubbed WoW APIs
tools/package.sh        # builds dist/GuildWordle-<version>.zip
```

See [tools/README.md](tools/README.md) to regenerate the word lists.
