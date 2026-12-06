--[[
    Session - one council vote per Gargul roll-off.

    Wire protocol (see Comms for framing):
      S  master looter -> group       header "<anonymous 0/1><public 0/1>", entries = council names
      V  councilor -> master looter   header = candidate key (cast vote)
      U  councilor -> master looter   retract vote
      T  master looter -> group, or council whispers when votes are private
                                      entries = "candidate=count[;voter;voter...]"
      E  master looter -> group       session over (sent on award)

    The master looter's client is authoritative: it collects votes, rebuilds
    the tally and shares it at most once per TALLY_DEBOUNCE.

    Events: Gargul GL.ROLLOFF_STARTED, GL.ROLLOFF_ROLL_ACCEPTED,
            GL.ROLLOFF_STOPPED, GL.ROLLOFF_GEAR_RECEIVED, GL.ITEM_AWARDED
    SavedVariables: council, anonymous, publicVotes, announceOnAward, awardMeta
]]

local _, ns = ...;

local Comms = ns.Comms;

local TALLY_DEBOUNCE = 0.5;   -- seconds; one tally message per burst of votes
local GEAR_SHARE_AFTER_ROLL = 3;  -- lets the roller's own gear broadcast land first
local GEAR_SHARE_AFTER_STOP = 2;
local ANNOUNCE_MAX_BYTES = 255;

--[[ ns.Session while a vote is running:
    isInitiator   this client is the master looter who started it
    mlName        key of the master looter (votes are whispered there)
    anonymous, public
    council       set of council keys
    itemLink      item being rolled
    votes         councilor key -> candidate key (master looter only)
    tallies       candidate key -> { count, voters = { display names } }
    rolls         candidate key -> entry (see Rolls)
    gearRetries   candidate key -> { count, at } (see Gear)
    notes         candidate key -> note text (see Notes)
    myVote        candidate key this client voted for
]]
ns.Session = nil;

local tallyTimer;

local function newSession(isInitiator, mlName, anonymous, public, council)
    local Current = ns.GL.RollOff.CurrentRollOff;
    ns.Session = {
        isInitiator = isInitiator,
        mlName = mlName,
        anonymous = anonymous,
        public = public,
        council = council,
        itemLink = Current and Current.itemLink,
        votes = {},
        tallies = {},
        rolls = {},
        gearRetries = {},
        notes = {},
    };
end

function ns.endSession()
    ns.Session = nil;
    if (tallyTimer) then
        tallyTimer:Cancel();
        tallyTimer = nil;
    end
    ns.Gear.cancelShare();
    ns.Panel:hide();
end

---@return boolean
function ns.iAmCouncil()
    local session = ns.Session;
    return session and session.council[ns.myName()] or false;
end

--- The saved council as a set of keys.
local function councilSet()
    local set = {};
    for _, name in ipairs(ns.db.council) do
        set[ns.shortName(name)] = true;
    end
    return set;
end

-- ─── Tallies (master looter) ────────────────────────────────────────────────

local function recomputeTallies()
    local tallies = {};
    for councilor, candidate in pairs(ns.Session.votes) do
        tallies[candidate] = tallies[candidate] or { count = 0, voters = {} };
        tallies[candidate].count = tallies[candidate].count + 1;
        tinsert(tallies[candidate].voters, ns.prettyName(councilor));
    end
    ns.Session.tallies = tallies;
end

--- Wire entries for the current tally. Voter names are left off an entry that
--- would not fit in a single message; the count is always sent.
local function tallyEntries(session)
    local entries = {};
    for candidate, tally in pairs(session.tallies) do
        local entry = candidate .. "=" .. tally.count;
        if (not session.anonymous) then
            local withVoters = entry .. ";" .. table.concat(tally.voters, ";");
            if (#withVoters <= Comms.MAX_ENTRY) then
                entry = withVoters;
            end
        end
        tinsert(entries, entry);
    end
    return entries;
end

local function broadcastTallies()
    local session = ns.Session;
    if (not session or not session.isInitiator) then return; end

    local entries = tallyEntries(session);
    if (session.public) then
        Comms.toGroup("T", "", entries);
    else
        local me = ns.myName();
        for councilor in pairs(session.council) do
            if (councilor ~= me) then
                Comms.toPlayer("T", "", entries, councilor);
            end
        end
    end
end

local function scheduleTallyBroadcast()
    if (tallyTimer) then return; end
    tallyTimer = C_Timer.NewTimer(TALLY_DEBOUNCE, function ()
        tallyTimer = nil;
        broadcastTallies();
    end);
end

--- Record a vote on the master looter's client. candidate nil = retract.
local function registerVote(councilor, candidate)
    local session = ns.Session;
    if (not session or not session.isInitiator or not session.council[councilor]) then return; end

    session.votes[councilor] = candidate;
    recomputeTallies();
    ns.Panel:refresh();
    scheduleTallyBroadcast();
end

-- ─── Voting (council member) ────────────────────────────────────────────────

--- Called by the panel when a council member clicks a candidate row;
--- clicking the current vote again retracts it.
---@param candidate string candidate key
function ns.castVote(candidate)
    local session = ns.Session;
    if (not session or not ns.iAmCouncil()) then return; end

    session.myVote = (session.myVote ~= candidate) and candidate or nil;

    if (session.isInitiator) then
        registerVote(ns.myName(), session.myVote);
    elseif (session.myVote) then
        Comms.toPlayer("V", session.myVote, nil, session.mlName);
    else
        Comms.toPlayer("U", "", nil, session.mlName);
    end
    ns.Panel:refresh();
end

-- ─── Incoming messages ──────────────────────────────────────────────────────

Comms.on("S", function (sender, header, names)
    if (sender == ns.myName()) then return; end

    local anonymous, public = header:match("^(%d)(%d)$");
    if (not anonymous) then return; end

    local council = {};
    for _, name in ipairs(names) do
        council[ns.shortName(name)] = true;
    end

    local isPublic = public == "1";
    if (not council[ns.myName()] and not isPublic) then
        ns.endSession(); -- private votes and not on the council: nothing to show
        return;
    end

    -- Same-item re-roll keeps the rolls and notes already tracked
    local previous = ns.Session;
    local Current = ns.GL.RollOff.CurrentRollOff;
    local keep = previous and not previous.isInitiator and previous.itemLink
        and previous.itemLink == (Current and Current.itemLink);

    newSession(false, sender, anonymous == "1", isPublic, council);
    if (keep) then
        ns.Session.rolls = previous.rolls;
        ns.Session.notes = previous.notes;
    end
    ns.Panel:show();
end);

Comms.on("V", function (sender, candidate)
    registerVote(sender, ns.shortName(candidate));
end);

Comms.on("U", function (sender)
    registerVote(sender, nil);
end);

Comms.on("T", function (sender, _, entries)
    local session = ns.Session;
    if (not session or sender == ns.myName()) then return; end

    local tallies = {};
    for _, entry in ipairs(entries) do
        local fields = { strsplit(";", entry) };
        local candidate, count = fields[1]:match("^(.-)=(%d+)$");
        if (candidate) then
            tallies[ns.shortName(candidate)] = { count = tonumber(count), voters = { select(2, unpack(fields)) } };
        end
    end
    session.tallies = tallies;
    ns.Panel:refresh();
end);

Comms.on("E", function (sender)
    if (sender ~= ns.myName()) then
        ns.endSession();
    end
end);

-- ─── Gargul roll-off events ─────────────────────────────────────────────────

local function onRollOffStarted()
    local Current = ns.GL.RollOff.CurrentRollOff or {};
    local session = ns.Session;

    if (not ns.GL.RollOff:startedByMe()) then
        -- Someone else started a roll: our own session is over, and a spectator
        -- session on another item is stale until their "S" arrives
        if (session and (session.isInitiator or session.itemLink ~= Current.itemLink)) then
            ns.endSession();
        end
        return;
    end

    local db = ns.db;
    if (#db.council == 0) then return; end -- no council configured: stay silent

    -- Same-item re-roll keeps existing votes (as Gargul keeps rolls)
    if (not (session and session.isInitiator and session.itemLink == Current.itemLink)) then
        newSession(true, ns.myName(), db.anonymous, db.publicVotes, councilSet());
    end

    Comms.toGroup("S", (db.anonymous and "1" or "0") .. (db.publicVotes and "1" or "0"), db.council);
    ns.Panel:show();
end

--- Group-chat summary of the votes, e.g. "Council votes on [item]: Asha Brightvale 3 (...)".
--- Skipped during the chat lockdown, when addons may not send chat.
local function announceVotes(session, itemLink)
    local channel = (IsInRaid() and "RAID") or (IsInGroup() and "PARTY") or nil;
    if (not channel or C_ChatInfo.InChatMessagingLockdown()) then return; end

    local sorted = {};
    for candidate, tally in pairs(session.tallies) do
        tinsert(sorted, { name = ns.prettyName(candidate), count = tally.count, voters = tally.voters });
    end
    table.sort(sorted, function (a, b) return a.count > b.count; end);

    local parts = {};
    for _, entry in ipairs(sorted) do
        if (session.anonymous) then
            tinsert(parts, ("%s %d"):format(entry.name, entry.count));
        else
            tinsert(parts, ("%s %d (%s)"):format(entry.name, entry.count, table.concat(entry.voters, ", ")));
        end
    end

    local message = ("Council votes on %s: %s"):format(itemLink, table.concat(parts, " | "));
    C_ChatInfo.SendChatMessage(message:sub(1, ANNOUNCE_MAX_BYTES), channel);
end

local function onItemAwarded(_, AwardEntry)
    local session = ns.Session;
    if (not session or not session.isInitiator) then return; end

    local db = ns.db;
    if (db.announceOnAward and db.publicVotes and next(session.tallies)) then
        announceVotes(session, (AwardEntry and AwardEntry.itemLink) or session.itemLink or "item");
    end

    -- Final tallies keyed by Gargul's award checksum, for off-game loot history tooling
    if (AwardEntry and AwardEntry.checksum) then
        local tallies = {};
        for candidate, tally in pairs(session.tallies) do
            tallies[candidate] = { count = tally.count, voters = { unpack(tally.voters) } };
        end
        db.awardMeta[AwardEntry.checksum] = {
            itemLink = AwardEntry.itemLink,
            winner = AwardEntry.awardedTo,
            timestamp = AwardEntry.timestamp,
            tallies = tallies,
        };
    end

    Comms.toGroup("E");
    ns.endSession();
end

ns.OnLoad(function ()
    local Events = ns.GL.Events;
    Events:register("FGLCRollOffStarted", "GL.ROLLOFF_STARTED", onRollOffStarted);
    Events:register("FGLCRollAccepted", "GL.ROLLOFF_ROLL_ACCEPTED", function ()
        if (ns.Session and ns.Session.isInitiator) then
            ns.Gear.scheduleShare(GEAR_SHARE_AFTER_ROLL);
        end
        ns.Panel:refresh();
    end);
    Events:register("FGLCRollOffStopped", "GL.ROLLOFF_STOPPED", function ()
        if (ns.Session and ns.Session.isInitiator) then
            ns.Gear.scheduleShare(GEAR_SHARE_AFTER_STOP);
        end
    end);
    Events:register("FGLCGearReceived", "GL.ROLLOFF_GEAR_RECEIVED", function ()
        ns.Panel:refresh();
    end);
    Events:register("FGLCItemAwarded", "GL.ITEM_AWARDED", onItemAwarded);
end);

-- ─── Test session (/glc test) ───────────────────────────────────────────────

local TEST_ITEM_ID = 16921; -- Halo of Transcendence (Onyxia's Lair, set item)

function ns.startTestSession()
    local me = ns.myName();
    newSession(true, me, ns.db.anonymous, ns.db.publicVotes, { [me] = true });

    local session = ns.Session;
    -- raw names are deliberately not group members, so the Gear column shows "?"
    session.testCandidates = {
        { name = "asha brightvale", display = "Asha Brightvale", class = "PRIEST", raw = "Asha Brightvale", classification = "BiS", rollAmount = 97 },
        { name = "thalen brightvale", display = "Thalen Brightvale", class = "WARRIOR", raw = "Thalen Brightvale", classification = "Upg", rollAmount = 81 },
        { name = "mira stonehollow", display = "Mira Stonehollow", class = "MAGE", raw = "Mira Stonehollow", classification = "Free", rollAmount = 54 },
    };
    session.notes["thalen brightvale"] = "Wants it for the off-spec set, cleared it with raid lead.";

    ns.GL:onItemLoadDo(TEST_ITEM_ID, function (Details)
        if (ns.Session == session and Details) then
            session.itemLink = Details.link;
            ns.Panel:refresh();
        end
    end);

    ns.Panel:show();
    print("|cff8aecffGLC|r test session started - click rows to vote, |cffFFF569/glc end|r to close.");
end
