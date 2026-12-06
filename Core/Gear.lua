--[[
    Gear - keeps the panel's Gear column filled.

    Worn gear reaches each client through the roller's own Gargul broadcast,
    with Gargul's inspect as fallback. Both fail now and then: gear messages get
    lost in loot-time addon traffic, and an inspect fired right after the kill
    (players still out of range) caches an empty "no gear" result that Gargul
    never retries. Two bounded fixes:
      - the master looter shares their first-hand gear copy with everyone
        (Gargul's shareEquippedGear) shortly after rolls and when rolling closes;
      - while the panel is open, candidates whose gear is still unknown are
        re-inspected through Gargul's queue, up to GEAR_RETRY_LIMIT times.

    Events: none (driven by Session and the panel's ticker)
    SavedVariables: none
]]

local _, ns = ...;

local Gear = {};
ns.Gear = Gear;

local GEAR_RETRY_INTERVAL = 8; -- seconds between re-inspects of one candidate
local GEAR_RETRY_LIMIT = 3;    -- re-inspects per candidate per session
local SHARE_COOLDOWN = 5;      -- Gargul's own share throttle, in seconds

local shareTimer;

--- Share the master looter's gear copy now, or once Gargul's cooldown has passed.
local function shareNow()
    local session = ns.Session;
    local RollOff = ns.GL.RollOff;
    if (not session or not session.isInitiator) then return; end
    if (not RollOff:userCanShareEquippedGear() or not RollOff:sharableGearPayload()) then return; end

    local last = RollOff.lastGearShareAt;
    if (last and GetTime() - last < SHARE_COOLDOWN) then
        Gear.scheduleShare(SHARE_COOLDOWN + 0.1 - (GetTime() - last));
        return;
    end

    RollOff:shareEquippedGear();
end

--- (Re)start the debounced gear share.
---@param delay number seconds
function Gear.scheduleShare(delay)
    Gear.cancelShare();
    shareTimer = C_Timer.NewTimer(delay, function ()
        shareTimer = nil;
        shareNow();
    end);
end

function Gear.cancelShare()
    if (shareTimer) then
        shareTimer:Cancel();
        shareTimer = nil;
    end
end

--- Is this candidate's gear still unknown on this client? Gargul's empty
--- "inspect failed" table counts as unknown: a raider is never naked.
---@param candidate table needs .raw
---@return boolean unknown
---@return string|nil playerKey Gargul's gear cache key
function Gear.unknownFor(candidate)
    if (not candidate.raw) then return false, nil; end

    local RollOff = ns.GL.RollOff;
    local key = RollOff:gearPlayerKey(candidate.raw);
    if (not key) then return false, nil; end

    local gear = RollOff.EquippedGearByPlayer[key];
    return (type(gear) ~= "table" or next(gear) == nil), key;
end

--- One bounded re-inspect pass over candidates with unknown gear.
function Gear.retryMissing()
    local session = ns.Session;
    local RollOff = ns.GL.RollOff;
    local now = GetTime();

    for _, candidate in ipairs(ns.candidates()) do
        local unknown, key = Gear.unknownFor(candidate);
        if (unknown and key) then
            local state = session.gearRetries[candidate.name] or { count = 0, at = 0 };
            if (state.count < GEAR_RETRY_LIMIT and now - state.at >= GEAR_RETRY_INTERVAL) then
                state.count = state.count + 1;
                state.at = now;
                session.gearRetries[candidate.name] = state;

                -- Clear the cached failure so Gargul's queue lets the player through
                -- again; only empty tables are ever cleared, never real gear data.
                RollOff.EquippedGearByPlayer[key] = nil;
                RollOff:queueInspectIfNeeded(candidate.raw);
            end
        end
    end
end
