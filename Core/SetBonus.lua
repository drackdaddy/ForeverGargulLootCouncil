--[[
    SetBonus - the "Set" column: would this award unlock a set bonus?

    Set membership and bonus text come from the item's tooltip data
    (C_TooltipInfo), matched with the client's own ITEM_SET_NAME and
    ITEM_SET_BONUS_GRAY format strings so it works in every locale.

    Tier pieces handed out as tokens carry no set line of their own. When
    AtlasLoot Forever (folder AtlasLootClassic) is installed, its token table
    says which class-specific items a token turns into, and those go through the
    same scan. On Forever, AtlasLoot loads its Classic-era token data (Zul'Gurub,
    Ahn'Qiraj and similar); tokens it does not list simply show no badge.

    Events: none
    SavedVariables: none
]]

local _, ns = ...;

local ITEM_LOADING = {}; -- sentinel: a load for this link is already in flight
local setInfoCache = {}; -- dehydrated link -> false | ITEM_LOADING | { setName, total, bonuses }
local setNamePattern, setBonusPattern;
local refreshQueued = false;

-- ─── Tooltip scan ───────────────────────────────────────────────────────────

local function escapePattern(text)
    return (text:gsub("[%(%)%.%%%+%-%*%?%[%]%^%$]", "%%%0"));
end

--- Turn a Blizzard "%s (%d/%d)"-style format string into an anchored Lua
--- pattern with %s/%d as captures.
local function formatToPattern(fmt)
    local pattern = escapePattern(fmt);
    pattern = pattern:gsub("%%%%s", "(.+)");
    pattern = pattern:gsub("%%%%d", "(%%d+)");
    return "^" .. pattern .. "$";
end

--- Set name, size and per-threshold bonus text of a loaded item.
---@param itemLink string
---@return table|false { setName, total, bonuses = { [threshold] = text } }
local function scanItemSetInfo(itemLink)
    local data = C_TooltipInfo.GetHyperlink(itemLink);
    if (not data or not data.lines) then return false; end

    setNamePattern = setNamePattern or formatToPattern(ITEM_SET_NAME);
    setBonusPattern = setBonusPattern or formatToPattern(ITEM_SET_BONUS_GRAY);

    local setName, total;
    local bonuses = {};
    for _, line in ipairs(data.lines) do
        local text = line.leftText;
        if (text) then
            if (not setName) then
                local name, _, size = text:match(setNamePattern);
                if (name and size) then
                    setName, total = name, tonumber(size);
                end
            end

            local threshold, bonusText = text:match(setBonusPattern);
            if (threshold) then
                bonuses[tonumber(threshold)] = bonusText;
            end
        end
    end

    return setName and { setName = setName, total = total, bonuses = bonuses } or false;
end

--- Set info for a full or dehydrated item link, cached for the play session.
--- Returns false while the item loads (the panel refreshes once it lands) and
--- for items that are not set pieces.
---@param link string|nil
---@return table|false
local function itemSetInfo(link)
    local GL = ns.GL;
    if (not link or link == "") then return false; end

    local key = GL:dehydrateItemLink(link) or link;
    local cached = setInfoCache[key];
    if (cached == ITEM_LOADING) then
        return false;
    elseif (cached ~= nil) then
        return cached;
    end

    -- GL:onItemLoadDo resolves item IDs and full links, not the bare
    -- "item:12345:..." strings Gargul keeps for worn gear, so resolve the ID first.
    local itemID = GL:getItemIDFromLink(link) or GL:itemIDFromDehydratedLink(link);
    if (not itemID) then
        setInfoCache[key] = false;
        return false;
    end

    setInfoCache[key] = ITEM_LOADING;
    GL:onItemLoadDo(itemID, function (Details)
        setInfoCache[key] = (Details and scanItemSetInfo(Details.link or link)) or false;

        -- Deferred and coalesced: onItemLoadDo fires synchronously for cached
        -- items, which would re-enter Panel:refresh() once per item mid-refresh.
        if (not refreshQueued) then
            refreshQueued = true;
            C_Timer.After(0, function ()
                refreshQueued = false;
                ns.Panel:refresh();
            end);
        end
    end);

    return false;
end

-- ─── Shared set math ────────────────────────────────────────────────────────

--- How many of the candidate's worn items belong to setName.
local function equippedCountFor(gear, setName)
    local count = 0;
    for _, link in pairs(gear or {}) do
        local info = itemSetInfo(link);
        if (info and info.setName == setName) then
            count = count + 1;
        end
    end
    return count;
end

--- Does wearing itemLink replace a piece of the same set (net 0) rather than
--- add one (net +1)? Only when every non-empty relevant slot is already in-set.
local function replacesSetPiece(candidate, itemLink, setName)
    local replaces, hasRelevant = true, false;
    for _, link in pairs(ns.GL.RollOff:getRelevantGearForPlayer(candidate.raw, itemLink) or {}) do
        if (link ~= "") then
            hasRelevant = true;
            local info = itemSetInfo(link);
            if (not (info and info.setName == setName)) then
                replaces = false;
            end
        end
    end
    return hasRelevant and replaces;
end

--- First bonus threshold crossed going from `from` to `to` pieces.
---@return number|nil threshold
---@return string|nil bonusText
local function crossedBonus(bonuses, from, to)
    for threshold, bonusText in pairs(bonuses) do
        if (from < threshold and threshold <= to) then
            return threshold, bonusText;
        end
    end
end

--- Gargul's cached worn gear for a candidate, or nil when unknown.
local function wornGear(candidate)
    local RollOff = ns.GL.RollOff;
    local key = RollOff:gearPlayerKey(candidate.raw);
    return key and RollOff.EquippedGearByPlayer[key];
end

-- ─── AtlasLoot tokens ───────────────────────────────────────────────────────

--- Item IDs a token turns into for one class, or {} when AtlasLoot is not
--- installed or does not list the token as a class token. Entries that only
--- point at another token (a plain number) or are not class tokens are skipped.
---@param tokenItemID number
---@param class string|nil uppercase class token, e.g. "PRIEST"
---@return number[]
local function classTokenItemIDs(tokenItemID, class)
    local AtlasLoot = _G.AtlasLoot;
    local Token = AtlasLoot and AtlasLoot.Data and AtlasLoot.Data.Token;
    if (not Token or not class) then return {}; end

    local tokenData = Token.GetTokenData(tokenItemID);
    if (type(tokenData) ~= "table") then return {}; end

    local itemIDs = {};
    for _, id in ipairs(Token.GetClassItemsForToken(tokenItemID, class) or {}) do
        if (type(id) == "number") then -- AtlasLoot mixes {itemID, count} pairs into some tables
            tinsert(itemIDs, id);
        end
    end
    return itemIDs;
end

--- Set-bonus check for a token: the candidate's variant is the class item
--- whose set they already wear the most pieces of.
---@return table|nil badge { setName, newCount, total, bonusText, tokenVariantName, tokenVariantQuality, chosenLink }
---       or list { tokenVariants = {...}, chosenLink } for the tooltip fallback
local function tokenSetBonusGain(candidate, tokenItemLink)
    local GL = ns.GL;
    local tokenItemID = GL:getItemIDFromLink(tokenItemLink) or GL:itemIDFromDehydratedLink(tokenItemLink);
    if (not tokenItemID) then return nil; end

    local itemIDs = classTokenItemIDs(tokenItemID, candidate.class);
    if (#itemIDs == 0) then return nil; end

    local gear = wornGear(candidate);
    local variants, chosen = {}, nil;

    for _, itemID in ipairs(itemIDs) do
        local dehydrated = "item:" .. itemID;
        local info = itemSetInfo(dehydrated);
        if (info) then
            local link = GL:hydrateItemLink(dehydrated) or dehydrated;
            local name, _, quality = GL.GetItemInfo(link);
            local variant = {
                link = link,
                name = name or dehydrated,
                quality = quality or 1,
                setName = info.setName,
                total = info.total,
                bonuses = info.bonuses,
                equippedCount = equippedCountFor(gear, info.setName),
            };
            tinsert(variants, variant);

            if (variant.equippedCount >= 1 and (not chosen or variant.equippedCount > chosen.equippedCount)) then
                chosen = variant;
            end
        end
    end

    if (#variants == 0) then return nil; end -- still loading, or no variant is a set piece

    if (chosen) then
        -- The token has no slot of its own, so compare against the variant's slot
        local newCount = replacesSetPiece(candidate, chosen.link, chosen.setName)
            and chosen.equippedCount or chosen.equippedCount + 1;
        local _, bonusText = crossedBonus(chosen.bonuses, chosen.equippedCount, newCount);
        if (bonusText) then
            return {
                setName = chosen.setName,
                newCount = newCount,
                total = chosen.total,
                bonusText = bonusText,
                tokenVariantName = chosen.name,
                tokenVariantQuality = chosen.quality,
                chosenLink = chosen.link,
            };
        end
    end

    return { tokenVariants = variants, chosenLink = chosen and chosen.link or nil };
end

-- ─── Public check ───────────────────────────────────────────────────────────

--- Would awarding itemLink to this candidate unlock a new set bonus?
--- nil when it would not, when the item is not (yet known to be) a set piece
--- or AtlasLoot token, or when the candidate's gear is unknown.
---@param candidate table needs .raw and .class
---@param itemLink string
---@return table|nil see tokenSetBonusGain for the shapes
function ns.setBonusGain(candidate, itemLink)
    if (not candidate.raw or not itemLink or itemLink == "") then return nil; end

    local rolledInfo = itemSetInfo(itemLink);
    if (not rolledInfo) then
        return tokenSetBonusGain(candidate, itemLink);
    end

    local gear = wornGear(candidate);
    if (not gear) then return nil; end

    local equippedCount = equippedCountFor(gear, rolledInfo.setName);
    local newCount = replacesSetPiece(candidate, itemLink, rolledInfo.setName)
        and equippedCount or equippedCount + 1;
    local _, bonusText = crossedBonus(rolledInfo.bonuses, equippedCount, newCount);
    if (not bonusText) then return nil; end

    return { setName = rolledInfo.setName, newCount = newCount, total = rolledInfo.total, bonusText = bonusText };
end
