--[[
    Init - addon namespace, shared name helpers, event dispatch, SavedVariables
    defaults and slash commands.

    Every feature registers its events through ns.RegisterEvent, so the addon
    has a single event frame. Features that need the SavedVariables or Gargul
    register an ns.OnLoad callback, which runs once defaults are in place.

    Events: ADDON_LOADED
    SavedVariables: ForeverGargulLootCouncilDB (all defaults are set here)
]]

local addonName, ns = ...;

local DEFAULTS = {
    council = {},           -- council member names as typed in settings
    anonymous = false,      -- hide who voted for whom (the master looter still sees it)
    publicVotes = true,     -- everyone in the group sees the live tally
    announceOnAward = true, -- post a vote summary to group chat on award (public votes only)
    majorBrackets = "BiS,Upg", -- roll brackets that count as a "major" award for the Last column
    awardMeta = {},         -- award checksum -> final tallies, for off-game loot history tooling
    -- panelPos / panelScale are written by the panel when first moved or resized
};

-- ─── Names ──────────────────────────────────────────────────────────────────
-- Forever names are two words ("Asha Brightvale") and realmless. Every key in
-- the addon (votes, rolls, notes, council) is the lowercased short name so that
-- names from rolls, whispers and addon messages always compare equal.

--- Lookup key for a player name.
---@param name string|nil
---@return string key lowercase short name, "" for nil/empty input
function ns.shortName(name)
    if (not name or name == "") then return ""; end
    return Ambiguate(name, "short"):lower();
end

--- Display form of a name or key: every word capitalised, so the key
--- "asha brightvale" reads "Asha Brightvale".
---@param name string|nil
---@return string
function ns.prettyName(name)
    local short = Ambiguate(name or "", "short");
    return (short:gsub("(%S)(%S*)", function (first, rest)
        return first:upper() .. rest:lower();
    end));
end

---@return string key of the local player
function ns.myName()
    return ns.shortName(UnitName("player"));
end

-- ─── Event dispatch ─────────────────────────────────────────────────────────

local eventFrame = CreateFrame("Frame");
local handlers = {};
local loadCallbacks = {};

--- Register a handler for a WoW event; handlers receive the event payload.
---@param event string
---@param handler function
function ns.RegisterEvent(event, handler)
    if (not handlers[event]) then
        handlers[event] = {};
        eventFrame:RegisterEvent(event);
    end
    tinsert(handlers[event], handler);
end

--- Run fn once this addon has loaded and its SavedVariables are ready.
---@param fn function
function ns.OnLoad(fn)
    tinsert(loadCallbacks, fn);
end

eventFrame:SetScript("OnEvent", function (_, event, ...)
    for _, handler in ipairs(handlers[event]) do
        handler(...);
    end
end);

ns.RegisterEvent("ADDON_LOADED", function (name)
    if (name ~= addonName) then return; end

    -- Gargul is a hard dependency in the TOC, so it has always loaded first
    ns.GL = _G.Gargul;

    ForeverGargulLootCouncilDB = ForeverGargulLootCouncilDB or {};
    for key, value in pairs(DEFAULTS) do
        if (ForeverGargulLootCouncilDB[key] == nil) then
            ForeverGargulLootCouncilDB[key] = value;
        end
    end
    ns.db = ForeverGargulLootCouncilDB;

    for _, fn in ipairs(loadCallbacks) do
        fn();
    end
end);

-- ─── Slash commands ─────────────────────────────────────────────────────────
-- /glc         open the Loot Council section in Gargul's settings
-- /glc panel   toggle the vote panel (only while a session is active)
-- /glc test    local dummy session to try the panel
-- /glc end     force-end the local session

SLASH_FOREVERGARGULLOOTCOUNCIL1 = "/glc";
SlashCmdList.FOREVERGARGULLOOTCOUNCIL = function (msg)
    msg = (msg or ""):lower():trim();
    if (msg == "panel") then
        ns.Panel:toggle();
    elseif (msg == "test") then
        ns.startTestSession();
    elseif (msg == "end") then
        ns.endSession();
    else
        ns.GL.Interface.Settings.Overview:draw("LootCouncil");
    end
end;
