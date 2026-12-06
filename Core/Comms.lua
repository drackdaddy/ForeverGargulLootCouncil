--[[
    Comms - addon-message transport for the vote protocol.

    Every message is  cmd SEP part SEP total SEP header {SEP entry}.
    Payloads that do not fit in one 255-byte addon message (long council lists,
    tallies with voter names) are split into numbered parts and reassembled per
    sender before the command handler runs.

    All sends go through one FIFO queue. While the boss-fight chat lockdown is
    active, or when the server reports the per-prefix throttle, the queue
    pauses and retries a second later instead of dropping the message.

    Messages that arrive as secret values (chat lockdown) are ignored unread.

    Events: CHAT_MSG_ADDON
    SavedVariables: none
]]

local _, ns = ...;

local Comms = {};
ns.Comms = Comms;

local PREFIX = "FGLC";
local SEP = "\001";
local MAX_BYTES = 255;
local RETRY_DELAY = 1; -- seconds; the throttle allowance regains one message per second

--- Longest single entry callers may pass; leaves room for the part header.
Comms.MAX_ENTRY = 180;

-- SendAddonMessage results that mean "try again shortly" rather than "never".
-- Looked up by name so a renamed enum member is skipped instead of breaking the load.
local RETRY_RESULTS = {};
for _, name in ipairs({ "AddonMessageThrottle", "ChannelThrottle", "AddOnMessageLockdown" }) do
    local value = Enum.SendAddonMessageResult[name];
    if (value) then
        RETRY_RESULTS[value] = true;
    end
end

local handlerFor = {}; -- cmd -> function (senderKey, header, entries)
local queue = {};      -- { text, chatType, target }
local retryPending = false;

-- ─── Sending ────────────────────────────────────────────────────────────────

local flush;

local function scheduleRetry()
    if (retryPending) then return; end
    retryPending = true;
    C_Timer.After(RETRY_DELAY, function ()
        retryPending = false;
        flush();
    end);
end

--- Send queued messages in order until the queue is empty or the server asks
--- us to wait. Messages failing for any other reason are dropped.
flush = function ()
    while (queue[1]) do
        if (C_ChatInfo.InChatMessagingLockdown()) then
            scheduleRetry();
            return;
        end

        local message = queue[1];
        local result = C_ChatInfo.SendAddonMessage(PREFIX, message.text, message.chatType, message.target);
        if (RETRY_RESULTS[result]) then
            scheduleRetry();
            return;
        end
        tremove(queue, 1);
    end
end

--- Split cmd/header/entries into as few wire messages as possible.
---@param cmd string one-letter command
---@param header string single field, must not contain SEP
---@param entries string[] each at most Comms.MAX_ENTRY bytes
---@return string[] messages
local function encode(cmd, header, entries)
    -- 3 separators plus room for three-digit part and total numbers
    local budget = MAX_BYTES - (#cmd + #header + 3 + 6);
    local parts, current, size = {}, {}, 0;

    for _, entry in ipairs(entries) do
        local cost = #entry + 1; -- separator in front of every entry
        if (size + cost > budget and #current > 0) then
            tinsert(parts, current);
            current, size = {}, 0;
        end
        tinsert(current, entry);
        size = size + cost;
    end
    tinsert(parts, current); -- always one part, even with no entries

    local messages = {};
    for index, list in ipairs(parts) do
        local text = table.concat({ cmd, index, #parts, header }, SEP);
        if (#list > 0) then
            text = text .. SEP .. table.concat(list, SEP);
        end
        messages[index] = text;
    end
    return messages;
end

local function enqueue(cmd, header, entries, chatType, target)
    for _, text in ipairs(encode(cmd, header or "", entries or {})) do
        tinsert(queue, { text = text, chatType = chatType, target = target });
    end
    flush();
end

--- Send to the whole raid or party; does nothing when not grouped.
function Comms.toGroup(cmd, header, entries)
    local chatType = (IsInRaid() and "RAID") or (IsInGroup() and "PARTY") or nil;
    if (chatType) then
        enqueue(cmd, header, entries, chatType);
    end
end

--- Whisper one player (target may be a key or a full name).
function Comms.toPlayer(cmd, header, entries, target)
    enqueue(cmd, header, entries, "WHISPER", Ambiguate(target, "short"));
end

-- ─── Receiving ──────────────────────────────────────────────────────────────

local pending = {}; -- sender SEP cmd -> { header, entries, nextPart }

--- Register the handler for one command.
---@param cmd string
---@param handler function (senderKey, header, entries)
function Comms.on(cmd, handler)
    handlerFor[cmd] = handler;
end

local function split(text)
    local fields = {};
    for field in (text .. SEP):gmatch("(.-)" .. SEP) do
        tinsert(fields, field);
    end
    return fields;
end

ns.OnLoad(function ()
    C_ChatInfo.RegisterAddonMessagePrefix(PREFIX);
end);

ns.RegisterEvent("CHAT_MSG_ADDON", function (prefix, text, _, sender)
    if (issecretvalue(prefix) or issecretvalue(text) or issecretvalue(sender)) then return; end
    if (prefix ~= PREFIX) then return; end

    local fields = split(text);
    local cmd, part, total, header = fields[1], tonumber(fields[2]), tonumber(fields[3]), fields[4];
    local handler = handlerFor[cmd];
    if (not handler or not part or not total or not header) then return; end

    local key = sender .. SEP .. cmd;
    local buffer = pending[key];
    if (part == 1) then
        buffer = { header = header, entries = {} };
        pending[key] = buffer;
    elseif (not buffer or buffer.nextPart ~= part) then
        pending[key] = nil; -- a part went missing: drop the whole payload
        return;
    end

    for index = 5, #fields do
        tinsert(buffer.entries, fields[index]);
    end
    buffer.nextPart = part + 1;

    if (part == total) then
        pending[key] = nil;
        handler(ns.shortName(sender), buffer.header, buffer.entries);
    end
end);
