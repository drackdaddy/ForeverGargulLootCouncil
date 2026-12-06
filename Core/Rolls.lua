--[[
    Rolls - who rolled during the current session, and with which bracket.

    Gargul classifies each /roll against the LOCAL client's roll brackets and
    drops ranges that match none of them, so council members whose settings
    differ from the master looter's saw wrong or missing labels. The master
    looter's brackets travel with Gargul's roll-off broadcast
    (CurrentRollOff.SupportedRolls) and are identical on every client, so rolls
    are tracked and classified here against those instead. Only group members
    count and only a player's first roll stands.

    Roll messages that arrive as secret values (chat lockdown) are ignored.

    Events: CHAT_MSG_SYSTEM
    SavedVariables: none
]]

local _, ns = ...;

--- Bracket name for a roll range, or the raw range when none matches.
---@param low number
---@param high number
---@return string
local function classifyRoll(low, high)
    local GL = ns.GL;
    local Current = GL.RollOff.CurrentRollOff;
    local Brackets = (Current and Current.SupportedRolls) or GL.Settings:get("RollTracking.Brackets", {});

    for _, Bracket in pairs(Brackets) do
        -- tonumber: boosted-roll brackets carry string bounds
        if (low == tonumber(Bracket[2]) and high == tonumber(Bracket[3])) then
            return tostring(Bracket[1]);
        end
    end

    return ("%d-%d"):format(low, high);
end

--- Find the group member a roll message belongs to.
---@param roller string name as printed in the roll message
---@return table|nil Gargul group member entry
local function groupMemberFor(roller)
    local GL = ns.GL;
    local formatted = GL:formatPlayerName(roller);
    for _, Player in pairs(GL.User:groupMembers()) do
        if (GL:iEquals(formatted, Player.name)) then
            return Player;
        end
    end
end

ns.RegisterEvent("CHAT_MSG_SYSTEM", function (message)
    local session = ns.Session;
    if (not session or issecretvalue(message)) then return; end

    local GL = ns.GL;
    for roller, roll, low, high in message:gmatch(GL.RollOff.rollPattern) do
        local key = ns.shortName(roller);
        roll, low, high = tonumber(roll), tonumber(low), tonumber(high);

        if (key ~= "" and roll and low and high and not session.rolls[key]) then
            local Player = groupMemberFor(roller);
            if (Player) then
                session.rolls[key] = {
                    name = key,
                    display = ns.prettyName(roller),
                    class = Player.class and Player.class:upper() or nil,
                    -- Gargul's own name caution: only qualify names it knows are unique
                    raw = GL:nameIsUnique(Player.name) and GL:formatPlayerName(Player.fqn) or roller,
                    classification = classifyRoll(low, high),
                    rollAmount = roll,
                };
                ns.Panel:refresh();
            end
        end
    end
end);

--- Everyone to list in the panel: our own tracked rolls first, then rolls
--- Gargul tracked before our session existed (e.g. after a /reload), then
--- anyone who received votes without a tracked roll.
---@return table[] candidate entries { name, display, class, raw, classification, rollAmount }
function ns.candidates()
    local session = ns.Session;
    local seen, list = {}, {};

    for key, Candidate in pairs(session.rolls) do
        seen[key] = true;
        tinsert(list, Candidate);
    end

    local Current = ns.GL.RollOff.CurrentRollOff;
    for _, Roll in ipairs(Current and Current.Rolls or {}) do
        local key = ns.shortName(Roll.player);
        if (key ~= "" and not seen[key]) then
            seen[key] = true;
            tinsert(list, {
                name = key,
                display = ns.prettyName(Roll.player),
                class = Roll.class and Roll.class:upper() or nil,
                raw = Roll.player, -- Gargul's formatted name, needed for its gear lookups
                classification = Roll.classification,
                rollAmount = Roll.amount,
            });
        end
    end

    for key in pairs(session.tallies) do
        if (not seen[key]) then
            tinsert(list, { name = key, display = ns.prettyName(key) });
        end
    end

    return list;
end
