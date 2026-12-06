--[[
    Notes - raiders attach a note to their roll by whispering the master
    looter "!note <text>" (or "!n <text>"). Raiders need no addon for this.

    The master looter's client confirms with one whisper back and forwards the
    note ("N", header = candidate key, entry = text) to every council member,
    and to the whole group when votes are public. Only whispers from current
    group members count. Whispers that arrive as secret values (chat lockdown)
    are ignored unread.

    Events: CHAT_MSG_WHISPER
    SavedVariables: none
]]

local _, ns = ...;

local Comms = ns.Comms;

local MAX_NOTE_BYTES = 150;

--- Note text from a "!note <text>" / "!n <text>" whisper, or nil.
---@param message string
---@return string|nil
local function parseNote(message)
    local lower = message:lower();
    local _, prefixEnd = lower:find("^!note%s+");
    if (not prefixEnd) then
        _, prefixEnd = lower:find("^!n%s+");
    end
    if (not prefixEnd) then return nil; end

    local text = message:sub(prefixEnd + 1):trim();
    return text ~= "" and text:sub(1, MAX_NOTE_BYTES) or nil;
end

local function senderInGroup(sender)
    return (IsInRaid() and UnitInRaid(sender) ~= nil) or (IsInGroup() and UnitInParty(sender)) or false;
end

ns.RegisterEvent("CHAT_MSG_WHISPER", function (message, sender)
    local session = ns.Session;
    if (not session or not session.isInitiator) then return; end
    if (issecretvalue(message) or issecretvalue(sender) or not senderInGroup(sender)) then return; end

    local text = parseNote(message);
    local key = ns.shortName(sender);
    if (not text or key == "") then return; end

    session.notes[key] = text;
    ns.Panel:refresh();

    if (not C_ChatInfo.InChatMessagingLockdown()) then
        C_ChatInfo.SendChatMessage(("[GLC] Note attached to %s"):format(session.itemLink or "the item"), "WHISPER", nil, sender);
    end

    local me = ns.myName();
    for councilor in pairs(session.council) do
        if (councilor ~= me) then
            Comms.toPlayer("N", key, { text }, councilor);
        end
    end
    if (session.public) then
        Comms.toGroup("N", key, { text });
    end
end);

Comms.on("N", function (_, key, entries)
    local session = ns.Session;
    if (session and key ~= "" and entries[1]) then
        session.notes[key] = entries[1];
        ns.Panel:refresh();
    end
end);
