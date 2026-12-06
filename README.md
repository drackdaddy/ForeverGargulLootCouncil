# Forever Gargul Loot Council

Lightweight loot-council voting on top of [Gargul](https://www.curseforge.com/wow/addons/gargul)
roll-offs, for **World of Warcraft: Forever** (interface 16001).

If your raid already runs Gargul for rolls, soft-res or loot priorities, this
adds council voting to the workflow you know: no separate session windows, no
parallel loot system, no retraining your raiders.

**Only the master looter and council members need this addon.** Raiders keep
stock Gargul: they roll as usual, and can attach a note to their roll by
whispering `!note <text>` (or `!n <text>`) to the master looter.

Nothing inside Gargul is modified; the addon only uses the API and event bus
Gargul exposes through `_G.Gargul`.

## Requirements

- Gargul with Forever support (8.1.0 or newer).
- Optional: [AtlasLoot Forever](https://www.curseforge.com/wow/addons/atlasloot-forever)
  (folder `AtlasLootClassic`), for set-bonus previews on tier tokens.

## How a vote runs

1. The master looter starts a normal Gargul roll-off. If a council is
   configured, every client with this addon gets a **Loot Council panel**
   listing everyone who rolled (a player's first roll stands).
2. Council members click a row to vote (click again to retract). Votes are
   hidden addon whispers to the master looter.
3. The master looter's client tallies the votes and shares them (at most every
   half second): raid-wide when **Public votes** is on, otherwise to the
   council only.
4. Raider notes whispered to the master looter show as a yellow `*` on the row
   (hover to read) and are forwarded to the council (and the raid, when public).
5. Awarding the item through Gargul ends the session everywhere, optionally
   posts a vote summary to group chat, and stores the final tallies in
   `ForeverGargulLootCouncilDB.awardMeta`, keyed by Gargul's award checksum so
   off-game loot history tools can join them.

## The panel

| Column | Meaning |
|---|---|
| Player | Roller, class-colored. Yellow `*` = whispered a note (hover the row). |
| Roll | Roll button pressed (bracket) + roll value. |
| Gear | What they have equipped in the item's slot(s); hover for tooltips. Tokens resolve to the candidate's class variant. Gray `?` = no gear data yet (retried automatically); red empty-slot icon = slot confirmed empty. |
| Last | Days since their last **major** award (see Major upgrade brackets). Hover shows the item. |
| Set | Green `+set` when this award would unlock a set bonus for them; hover for the bonus text. Tier tokens are resolved through AtlasLoot Forever when installed. |
| Votes | Council votes received. Hover shows voter names (master looter always; others unless anonymous). |

Right-click anywhere closes the panel. Drag the bottom-right grabber to scale it
(0.65-1.8x). Position and scale are saved.

## Settings

A **Loot Council** section inside Gargul's settings window (`/glc` opens it):

- **Public votes** - everyone in the raid sees the live tally; off = only the
  master looter and council see votes.
- **Anonymous voting** - only counts are shown (the master looter can still
  hover to see voters).
- **Announce votes when awarding** - vote summary to group chat on award
  (public votes only).
- **Major upgrade brackets** - comma-separated roll-bracket names (default
  `BiS,Upg`) that count as a major award for the Last column.
- **Council members** - one name per line or comma-separated, using full
  Forever names (`Asha Brightvale`). The list is sent with every roll-off start.

The bottom of the section shows the changelog.

## Slash commands

- `/glc` - open the settings section
- `/glc panel` - toggle the panel (only while a session is active)
- `/glc test` - local dummy session to try the panel
- `/glc end` - force-end the local session

## Blizzard restrictions

Forever uses the Midnight-era addon rules. During a boss encounter addons may
not send chat or addon messages, and incoming chat arrives as secret values.
This addon never reads those messages: notes and rolls whispered mid-fight are
ignored, and outgoing addon messages wait in a queue until the lockdown ends.
The same queue waits out Blizzard's addon-message throttle.

## Wire protocol

Addon prefix `FGLC`. Every message is `cmd SEP part SEP total SEP header {SEP entry}`
with `SEP` = `\001`; payloads longer than one message are split into numbered parts.

| Cmd | Direction | Header / entries |
|---|---|---|
| `S` | master looter -> group | header `<anonymous 0/1><public 0/1>`; entries = council names - starts a session |
| `V` | councilor -> master looter (whisper) | header = candidate - cast vote |
| `U` | councilor -> master looter (whisper) | retract vote |
| `T` | master looter -> group, or council whispers | entries = `candidate=count[;voter;voter...]` |
| `N` | master looter -> council whispers (+group when public) | header = candidate; entry = note text (150-byte cap) |
| `E` | master looter -> group | session over (sent on award) |

## Files

Load order as in `ForeverGargulLootCouncil.toc`:

- `Core/Init.lua` - namespace, name helpers, event dispatch, SavedVariables defaults, slash commands
- `Core/Changelog.lua` - in-game changelog
- `Core/Comms.lua` - message framing, send queue, reassembly
- `Core/Rolls.lua` - roll tracking and the candidate list
- `Core/Awards.lua` - Last column (last major award)
- `Core/Gear.lua` - gear sharing and re-inspects
- `Core/SetBonus.lua` - Set column, including AtlasLoot tokens
- `Core/Session.lua` - sessions, votes, tallies, Gargul events, test session
- `Core/Notes.lua` - `!note` whispers
- `UI/Panel.lua` - the vote panel
- `UI/Settings.lua` - the settings section

SavedVariables `ForeverGargulLootCouncilDB`: `council`, `anonymous`,
`publicVotes`, `announceOnAward`, `majorBrackets`, `awardMeta`, `panelPos`,
`panelScale`.

## Releases

Merging to `main` with a new `## Version:` in the TOC publishes a GitHub release
(zip folder `ForeverGargulLootCouncil`) and a Discord post, using that version's
section of `CHANGELOG.md`.
