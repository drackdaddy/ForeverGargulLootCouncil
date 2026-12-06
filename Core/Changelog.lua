--[[
    Changelog - in-game release notes, newest first. Shown at the bottom of
    the Loot Council section in Gargul's settings (/glc).
    Keep each entry identical to its section in CHANGELOG.md.

    Events: none
    SavedVariables: none
]]

local _, ns = ...;

ns.Changelog = {
    {
        version = "2.0.0",
        date = "2026-12-06",
        notes = [[
Added
- World of Warcraft: Forever support (interface 16001). This version is Forever-only.
- AtlasLoot Forever support: the Set column resolves the Classic-era tier tokens AtlasLoot Forever knows about to your class's set piece.

Changed
- Renamed to ForeverGargulLootCouncil. Settings are stored fresh (ForeverGargulLootCouncilDB), so re-enter your council list once.
- Two-part Forever names are shown correctly ("Asha Brightvale") and the Player column is wider.
- Long council lists and vote tallies are split across several addon messages instead of failing silently.
- Addon messages queue up and wait out Blizzard's message throttle and the boss-fight chat lockdown instead of being dropped.
- Vote summaries are skipped, not errored, if you award during a boss fight.

Removed
- The Att (attendance) column, which was never implemented.

Fixed
- No Lua errors when someone whispers !note or rolls while a boss fight's chat lockdown is active; those messages are ignored.
]],
    },
};
