--[[
    Awards - the "Last" column: days since a candidate's last major award,
    read from Gargul's own award history.

    An award is major when its roll bracket is one of the configured "Major
    upgrade brackets", or - for manual awards without a bracket - when it was
    not flagged as off-spec.

    Events: none
    SavedVariables: majorBrackets
]]

local _, ns = ...;

--- Configured major brackets as a lowercase lookup set.
local function majorBracketSet()
    local set = {};
    for bracket in ns.db.majorBrackets:gmatch("[^,]+") do
        bracket = bracket:trim():lower();
        if (bracket ~= "") then
            set[bracket] = true;
        end
    end
    return set;
end

--- The candidate's most recent major award.
---@param key string lowercase short name
---@return table|nil { days, itemLink, timestamp, rollType }
function ns.lastMajorAward(key)
    local majors = majorBracketSet();
    local best;

    for _, Entry in pairs(ns.GL.DB:get("AwardHistory", {})) do
        if (type(Entry) == "table" and Entry.awardedTo and ns.shortName(Entry.awardedTo) == key) then
            local isMajor;
            if (Entry.winningRollType) then
                isMajor = majors[tostring(Entry.winningRollType):lower()] or false;
            else
                isMajor = not Entry.OS;
            end

            local timestamp = tonumber(Entry.timestamp);
            if (isMajor and timestamp and (not best or timestamp > best.timestamp)) then
                best = { timestamp = timestamp, itemLink = Entry.itemLink, rollType = Entry.winningRollType };
            end
        end
    end

    if (not best) then return nil; end

    best.days = math.max(0, math.floor((GetServerTime() - best.timestamp) / 86400));
    return best;
end
