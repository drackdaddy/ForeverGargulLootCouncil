--[[
    Panel - the vote window shown during a session.
      - Council member: click a row to vote, click it again to retract.
      - Master looter: sees the tally; hovering a row shows the voters.
      - Raider (public votes): read-only tally.
    Right-click anywhere closes it (Gargul's RollerUI convention); drag to move,
    drag the bottom-right grabber to scale. While shown, a ticker re-inspects
    candidates whose gear is still unknown (see Gear).

    Events: none
    SavedVariables: panelPos, panelScale
]]

local _, ns = ...;

local Panel = {};
ns.Panel = Panel;

local MAX_ROWS = 15;
local ROW_HEIGHT = 18;
local FRAME_WIDTH = 490;
local MIN_SCALE, MAX_SCALE = 0.65, 1.8;
local GEAR_RETRY_TICK = 5; -- seconds

-- Layout inside the dialog backdrop (insets 11/12/12/11)
local CONTENT_X = 14;
local ROW_RIGHT = -14;
local CONTENT_TOP = -16;                  -- window title
local ITEM_TOP = CONTENT_TOP - 18;        -- rolled item
local STATUS_TOP = ITEM_TOP - 16;         -- vote status
local HEADER_TOP = ITEM_TOP - 27;         -- column headers
local ROWS_TOP = HEADER_TOP - ROW_HEIGHT; -- first candidate row

-- Column x offsets within a row; the Player column is wide enough for two-part Forever names
local COL_CHECK = 0;
local COL_NAME, NAME_WIDTH = 16, 110;
local COL_NOTE, NOTE_SIZE = 128, 12;
local COL_PICK, PICK_WIDTH = 144, 70;     -- bracket name, clipped so it never overlaps the roll
local COL_PICKROLL, PICKROLL_WIDTH = COL_PICK + PICK_WIDTH, 26;
local COL_GEAR1, COL_GEAR2, ICON_SIZE = 244, 262, 16;
local COL_MAJOR, MAJOR_WIDTH = 282, 28;
local COL_SETBONUS, SETBONUS_WIDTH = 314, 36;
local COL_COUNT = 354;

-- { x, width (nil = to the row's right edge), justify, label, tooltip }
local HEADER_COLUMNS = {
    { COL_NAME, NAME_WIDTH, "LEFT", "Player",
        "Who rolled. A yellow * means they whispered a note (!note <text>) - hover the row to read it." },
    { COL_PICK, PICK_WIDTH + PICKROLL_WIDTH, "LEFT", "Roll", "Roll button pressed and roll value." },
    { COL_GEAR1, COL_GEAR2 + ICON_SIZE - COL_GEAR1, "CENTER", "Gear", "What they currently have equipped in that slot. Hover for details." },
    { COL_MAJOR, MAJOR_WIDTH, "CENTER", "Last", "Days since their last major-upgrade award. Hover for the item." },
    { COL_SETBONUS, SETBONUS_WIDTH, "CENTER", "Set", "Green +set = this award would unlock a set bonus for them. Hover for details." },
    { COL_COUNT, nil, "RIGHT", "Votes", "Council votes received." },
};

local UNKNOWN_ICON = "Interface/Icons/INV_Misc_QuestionMark";
local EMPTY_SLOT_ICON = "Interface/PaperDoll/UI-Backpack-EmptySlot";
local NOTE_MARK = "|cffFFF569*|r";

local frame, rows, retryTicker;

local function classColor(class)
    local color = class and RAID_CLASS_COLORS[class];
    if (color) then return color.r, color.g, color.b; end
    return 0.9, 0.9, 0.9;
end

--- Item name in its quality colour, for the "Token redeems into:" tooltip.
local function colorizeItemName(name, quality)
    local color = ITEM_QUALITY_COLORS[quality or 1];
    if (not color) then return name; end
    return color.hex .. name .. "|r";
end

local function hideTooltip()
    GameTooltip:Hide();
end

--- Shared by child widgets that would otherwise swallow the right-click.
local function closeOnRightClick(_, button)
    if (button == "RightButton") then Panel:hide(); end
end

--- Up to two worn item links for the slot(s) of itemLink, via Gargul's own slot matching.
local function relevantGearFor(candidate, itemLink)
    if (not candidate.raw or not itemLink or itemLink == "") then return {}; end
    return ns.GL.RollOff:getRelevantGearForPlayer(candidate.raw, itemLink) or {};
end

--- Gear icons the item needs: 2 for weapons, rings and trinkets, otherwise 1.
--- Mirrors the slot logic in Gargul's getRelevantGearForPlayer, which has no
--- standalone "how many slots" helper.
local function relevantSlotCount(itemLink)
    local GL = ns.GL;
    if (not itemLink or itemLink == "") then return 1; end

    local itemID = GL:getItemIDFromLink(itemLink) or GL:itemIDFromDehydratedLink(itemLink);
    local inventoryType = itemID and select(4, GL.GetItemInfoInstant(itemID));
    local slots = inventoryType and GL.Data.Constants.ItemSlotTable[inventoryType];
    if (not slots) then return 1; end

    for _, slot in ipairs(slots) do
        if (slot == 16 or slot == 17) then return 2; end -- weapons: always show both hands
    end
    return math.min(2, #slots);
end

--- Show a worn item, or a placeholder: gray "?" = no gear data yet,
--- red empty slot = gear data received and the slot is confirmed empty.
--- The token guards against a slow item load landing after the row was reused.
local function setGearIcon(button, dehydratedLink, gearUnknown)
    button.gearToken = (button.gearToken or 0) + 1;
    local token = button.gearToken;
    button.itemLink = nil;

    if (not dehydratedLink or dehydratedLink == "") then
        button.gearState = gearUnknown and "unknown" or "empty";
        button.icon:SetTexture(gearUnknown and UNKNOWN_ICON or EMPTY_SLOT_ICON);
        if (gearUnknown) then
            button.icon:SetVertexColor(0.55, 0.55, 0.55);
        else
            button.icon:SetVertexColor(0.9, 0.45, 0.45);
        end
        return;
    end

    button.gearState = "item";
    button.icon:SetTexture(UNKNOWN_ICON);
    button.icon:SetVertexColor(0.55, 0.55, 0.55);

    local GL = ns.GL;
    GL:hydrateItemLink(dehydratedLink, function (fullLink)
        if (button.gearToken ~= token or not fullLink) then return; end
        button.itemLink = fullLink;

        GL:onItemLoadDo(fullLink, function (Details)
            if (button.gearToken ~= token or not Details) then return; end
            button.icon:SetTexture(Details.icon or UNKNOWN_ICON);
            button.icon:SetVertexColor(1, 1, 1);
        end);
    end);
end

local function savePosition()
    local point, _, _, x, y = frame:GetPoint();
    if (point) then
        ns.db.panelPos = { point = point, x = x, y = y };
    end
end

--- Bottom-right grabber that scales the whole panel instead of reflowing the
--- fixed column grid, keeping the top-left corner where it is on screen.
local function buildResizeGrabber()
    local grabber = CreateFrame("Button", nil, frame);
    grabber:SetSize(16, 16);
    grabber:SetPoint("BOTTOMRIGHT", -4, 4);
    grabber:SetNormalTexture("Interface/ChatFrame/UI-ChatIM-SizeGrabber-Up");
    grabber:SetPushedTexture("Interface/ChatFrame/UI-ChatIM-SizeGrabber-Down");
    grabber:SetHighlightTexture("Interface/ChatFrame/UI-ChatIM-SizeGrabber-Highlight");

    grabber:SetScript("OnMouseDown", function (self, button)
        if (button ~= "LeftButton") then
            closeOnRightClick(self, button);
            return;
        end

        self:SetScript("OnUpdate", function ()
            local uiScale = UIParent:GetEffectiveScale();
            local left, top = frame:GetLeft(), frame:GetTop();
            if (not left or not top) then return; end

            local cursorX = GetCursorPosition() / uiScale;
            local leftInUI = left * frame:GetEffectiveScale() / uiScale;
            local newScale = math.min(MAX_SCALE, math.max(MIN_SCALE, (cursorX - leftInUI) / FRAME_WIDTH));
            if (math.abs(newScale - frame:GetScale()) <= 0.001) then return; end

            local screenX, screenY = left * frame:GetEffectiveScale(), top * frame:GetEffectiveScale();
            frame:SetScale(newScale);
            -- SetPoint offsets use the frame's own effective scale, so divide by the new one
            local effective = frame:GetEffectiveScale();
            frame:ClearAllPoints();
            frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", screenX / effective, screenY / effective);
        end);
    end);

    grabber:SetScript("OnMouseUp", function (self)
        self:SetScript("OnUpdate", nil);
        ns.db.panelScale = frame:GetScale();
        savePosition();
    end);
end

local function buildHeader()
    local header = CreateFrame("Frame", nil, frame);
    header:SetHeight(ROW_HEIGHT);
    header:SetPoint("TOPLEFT", CONTENT_X, HEADER_TOP);
    header:SetPoint("TOPRIGHT", ROW_RIGHT, HEADER_TOP);

    for _, Column in ipairs(HEADER_COLUMNS) do
        local x, width, justify, label, tooltip = unpack(Column);

        local cell = CreateFrame("Button", nil, header);
        cell:SetHeight(ROW_HEIGHT);
        cell:SetPoint("LEFT", x, 0);
        if (width) then
            cell:SetWidth(width);
        else
            cell:SetPoint("RIGHT", -2, 0);
        end

        cell.label = cell:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall");
        cell.label:SetAllPoints();
        cell.label:SetJustifyH(justify);
        cell.label:SetTextColor(0.6, 0.6, 0.6);
        cell.label:SetText(label);

        cell:SetScript("OnEnter", function (self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
            GameTooltip:AddLine(tooltip, 1, 1, 1, true);
            GameTooltip:Show();
        end);
        cell:SetScript("OnLeave", hideTooltip);
        cell:SetScript("OnMouseDown", closeOnRightClick);
    end
end

local function gearIconOnEnter(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
    if (self.itemLink) then
        GameTooltip:SetHyperlink(self.itemLink);
    elseif (self.gearState == "empty") then
        GameTooltip:AddLine("Slot is empty", 1, 0.55, 0.55);
        GameTooltip:AddLine("Gear data received - nothing equipped in this slot.", 0.8, 0.8, 0.8, true);
    else
        GameTooltip:AddLine("Gear unknown", 1, 1, 1);
        GameTooltip:AddLine("No gear data for this player yet (their broadcast hasn't arrived and inspect hasn't succeeded). Retried automatically while this panel is open.", 0.8, 0.8, 0.8, true);
    end
    GameTooltip:Show();
end

--- A fixed-width text cell that can carry its own tooltip.
local function createCellButton(row, x, width)
    local button = CreateFrame("Button", nil, row);
    button:SetSize(width, ROW_HEIGHT);
    button:SetPoint("LEFT", x, 0);
    button.text = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
    button.text:SetAllPoints();
    button.text:SetJustifyH("CENTER");
    button:SetScript("OnLeave", hideTooltip);
    button:SetScript("OnMouseDown", closeOnRightClick);
    return button;
end

local function createGearButton(row, x)
    local button = CreateFrame("Button", nil, row);
    button:SetSize(ICON_SIZE, ICON_SIZE);
    button:SetPoint("LEFT", x, 0);
    button.icon = button:CreateTexture(nil, "ARTWORK");
    button.icon:SetAllPoints();
    button:SetScript("OnEnter", gearIconOnEnter);
    button:SetScript("OnLeave", hideTooltip);
    button:SetScript("OnMouseDown", closeOnRightClick);
    return button;
end

local function rowOnEnter(self)
    local session = ns.Session;
    if (not session or not self.candidate) then return; end

    local tally = session.tallies[self.candidate];
    -- The master looter sees voter names even when voting is anonymous
    local showVoters = tally and #tally.voters > 0 and (not session.anonymous or session.isInitiator);
    local note = session.notes[self.candidate];
    if (not showVoters and not note) then return; end

    GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
    GameTooltip:AddLine(self.display, 1, 1, 1);
    if (showVoters) then
        GameTooltip:AddLine("Votes: " .. table.concat(tally.voters, ", "), 0.54, 0.93, 1, true);
    end
    if (note) then
        GameTooltip:AddLine("Note: " .. note, 1, 1, 1, true);
    end
    GameTooltip:Show();
end

local function majorAwardOnEnter(self)
    local award = self:GetParent().majorAwardInfo;
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
    if (award and award.itemLink and award.itemLink:find("|H")) then
        GameTooltip:SetHyperlink(award.itemLink);
        GameTooltip:AddLine(("Awarded %dd ago%s"):format(award.days, award.rollType and (" - " .. award.rollType) or ""), 1, 1, 1);
    else
        GameTooltip:AddLine("No major award recorded", 1, 1, 1);
    end
    GameTooltip:Show();
end

local function setBonusOnEnter(self)
    local gain = self:GetParent().setGain;
    if (not gain) then return; end

    GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
    if (gain.bonusText) then
        if (gain.tokenVariantName) then
            GameTooltip:AddLine(("Token: %s"):format(colorizeItemName(gain.tokenVariantName, gain.tokenVariantQuality)), 1, 1, 1, true);
        end
        GameTooltip:AddLine(("Would gain %s (%d/%d):"):format(gain.setName, gain.newCount, gain.total), 1, 1, 1, true);
        GameTooltip:AddLine(gain.bonusText, 0.2, 1, 0.2, true);
    else
        GameTooltip:AddLine("Token redeems into:", 1, 1, 1, true);
        for _, variant in ipairs(gain.tokenVariants) do
            GameTooltip:AddLine(("%s - %s (%d/%d)"):format(colorizeItemName(variant.name, variant.quality),
                variant.setName, variant.equippedCount, variant.total), 0.9, 0.9, 0.9, true);
        end
    end
    GameTooltip:Show();
end

local function buildRow(index)
    local row = CreateFrame("Button", nil, frame);
    local y = ROWS_TOP - (index - 1) * ROW_HEIGHT;
    row:SetHeight(ROW_HEIGHT);
    row:SetPoint("TOPLEFT", CONTENT_X, y);
    row:SetPoint("TOPRIGHT", ROW_RIGHT, y);

    local highlight = row:CreateTexture(nil, "HIGHLIGHT");
    highlight:SetAllPoints();
    highlight:SetColorTexture(1, 1, 1, 0.08);

    row.myVote = row:CreateTexture(nil, "ARTWORK");
    row.myVote:SetSize(12, 12);
    row.myVote:SetPoint("LEFT", COL_CHECK, 0);
    row.myVote:SetTexture("Interface/RaidFrame/ReadyCheck-Ready");

    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
    row.name:SetPoint("LEFT", COL_NAME, 0);
    row.name:SetWidth(NAME_WIDTH);
    row.name:SetJustifyH("LEFT");
    row.name:SetWordWrap(false);

    row.note = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
    row.note:SetPoint("LEFT", COL_NOTE, 0);
    row.note:SetWidth(NOTE_SIZE);
    row.note:SetJustifyH("CENTER");

    local pickClip = CreateFrame("Frame", nil, row);
    pickClip:SetPoint("LEFT", COL_PICK, 0);
    pickClip:SetSize(PICK_WIDTH, ROW_HEIGHT);
    pickClip:SetClipsChildren(true);
    row.pick = pickClip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
    row.pick:SetPoint("LEFT", 0, 0);
    row.pick:SetJustifyH("LEFT");
    row.pick:SetWordWrap(false);

    row.pickRoll = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
    row.pickRoll:SetPoint("LEFT", COL_PICKROLL, 0);
    row.pickRoll:SetWidth(PICKROLL_WIDTH);
    row.pickRoll:SetJustifyH("RIGHT");

    row.gear1 = createGearButton(row, COL_GEAR1);
    row.gear2 = createGearButton(row, COL_GEAR2);

    row.majorAward = createCellButton(row, COL_MAJOR, MAJOR_WIDTH);
    row.majorAward:SetScript("OnEnter", majorAwardOnEnter);

    row.setBonus = createCellButton(row, COL_SETBONUS, SETBONUS_WIDTH);
    row.setBonus:SetScript("OnEnter", setBonusOnEnter);

    row.count = row:CreateFontString(nil, "OVERLAY", "GameFontNormal");
    row.count:SetPoint("LEFT", COL_COUNT, 0);
    row.count:SetPoint("RIGHT", -2, 0);
    row.count:SetJustifyH("RIGHT");

    row:SetScript("OnClick", function (self)
        if (self.candidate and ns.iAmCouncil()) then
            ns.castVote(self.candidate);
        end
    end);
    row:SetScript("OnEnter", rowOnEnter);
    row:SetScript("OnLeave", hideTooltip);
    row:SetScript("OnMouseDown", closeOnRightClick);

    return row;
end

local function buildFrame()
    -- Blizzard dialog-box art, matching Gargul's own windows
    frame = CreateFrame("Frame", nil, UIParent, "BackdropTemplate");
    frame:SetSize(FRAME_WIDTH, 80);
    frame:SetScale(ns.db.panelScale or 1);
    frame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    });
    frame:SetMovable(true);
    frame:EnableMouse(true);
    frame:SetClampedToScreen(true);
    frame:SetFrameStrata("HIGH");
    frame:RegisterForDrag("LeftButton");
    frame:SetScript("OnDragStart", frame.StartMoving);
    frame:SetScript("OnDragStop", function (self)
        self:StopMovingOrSizing();
        savePosition();
    end);
    frame:SetScript("OnMouseDown", closeOnRightClick);

    local pos = ns.db.panelPos;
    if (pos) then
        frame:SetPoint(pos.point, UIParent, pos.point, pos.x, pos.y);
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 320, 60);
    end

    -- Plain text (no mouse-enabled widget), so dragging works through the title
    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal");
    title:SetPoint("TOP", 0, CONTENT_TOP);
    title:SetText("|cffFFF569Loot Council|r");

    -- The item tooltip shows only over the item text; refresh() sizes the button to it
    frame.itemButton = CreateFrame("Button", nil, frame);
    frame.itemButton:SetPoint("TOPLEFT", CONTENT_X, ITEM_TOP);
    frame.itemButton:SetSize(4, 14);
    frame.itemText = frame.itemButton:CreateFontString(nil, "OVERLAY", "GameFontNormal");
    frame.itemText:SetAllPoints();
    frame.itemText:SetJustifyH("LEFT");
    frame.itemText:SetWordWrap(false);
    frame.itemButton:SetScript("OnEnter", function (self)
        local session = ns.Session;
        if (session and session.itemLink and session.itemLink:find("|H")) then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
            GameTooltip:SetHyperlink(session.itemLink);
            GameTooltip:Show();
        end
    end);
    frame.itemButton:SetScript("OnLeave", hideTooltip);
    frame.itemButton:SetScript("OnMouseDown", closeOnRightClick);

    frame.status = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall");
    frame.status:SetPoint("TOPLEFT", CONTENT_X, STATUS_TOP);
    frame.status:SetPoint("TOPRIGHT", ROW_RIGHT, STATUS_TOP);
    frame.status:SetJustifyH("LEFT");
    frame.status:SetTextColor(0.7, 0.7, 0.7);

    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton");
    close:SetPoint("TOPRIGHT", -6, -6);
    close:SetSize(24, 24);
    close:SetScript("OnClick", function () Panel:hide(); end);

    buildResizeGrabber();
    buildHeader();

    rows = {};
    for index = 1, MAX_ROWS do
        rows[index] = buildRow(index);
    end
end

--- Fill one row from a candidate entry.
local function fillRow(row, candidate, session)
    row.candidate = candidate.name;
    row.display = candidate.display;
    row.name:SetText(candidate.display);
    row.name:SetTextColor(classColor(candidate.class));
    row.note:SetText(session.notes[candidate.name] and NOTE_MARK or "");

    if (candidate.classification and candidate.rollAmount) then
        row.pick:SetText(("|cff8aecff%s|r"):format(candidate.classification));
        row.pickRoll:SetText(("|cff8aecff%d|r"):format(candidate.rollAmount));
    else
        row.pick:SetText("|cff555555-|r");
        row.pickRoll:SetText("");
    end

    -- Set check first: for a token it picks the candidate's class variant,
    -- and that variant's slot (the token has none) drives the gear icons
    local gain = ns.setBonusGain(candidate, session.itemLink);
    row.setGain = gain;
    row.setBonus.text:SetText((gain and gain.bonusText) and "|cff33ff33+set|r" or "");

    local compareLink = (gain and (gain.chosenLink or (gain.tokenVariants and gain.tokenVariants[1].link)))
        or session.itemLink;
    local relevantGear = relevantGearFor(candidate, compareLink);
    local gearUnknown = ns.Gear.unknownFor(candidate);
    setGearIcon(row.gear1, relevantGear[1], gearUnknown);
    if (relevantSlotCount(compareLink) >= 2) then
        setGearIcon(row.gear2, relevantGear[2], gearUnknown);
        row.gear2:Show();
    else
        row.gear2:Hide();
    end

    local award = ns.lastMajorAward(candidate.name);
    row.majorAwardInfo = award;
    row.majorAward.text:SetText(award and ("%dd"):format(award.days) or "|cff555555-|r");

    local tally = session.tallies[candidate.name];
    local count = tally and tally.count or 0;
    row.count:SetText(count > 0 and ("|cff8aecff%d|r"):format(count) or "|cff555555-|r");
    row.myVote:SetShown(session.myVote == candidate.name);
end

function Panel:refresh()
    local session = ns.Session;
    if (not frame or not frame:IsShown() or not session) then return; end

    frame.itemText:SetText(session.itemLink or "|cff999999No item|r");
    local maxItemWidth = FRAME_WIDTH - CONTENT_X - 32;
    frame.itemButton:SetWidth(math.max(4, math.min(frame.itemText:GetStringWidth() + 4, maxItemWidth)));

    local candidates = session.testCandidates or ns.candidates();
    table.sort(candidates, function (a, b)
        local countA = session.tallies[a.name] and session.tallies[a.name].count or 0;
        local countB = session.tallies[b.name] and session.tallies[b.name].count or 0;
        if (countA ~= countB) then return countA > countB; end
        return a.name < b.name;
    end);

    if (#candidates == 0) then
        frame.status:SetText("Waiting for rolls...");
    elseif (ns.iAmCouncil()) then
        frame.status:SetText(session.myVote
            and ("Your vote: |cff44ff44%s|r  (click to change)"):format(ns.prettyName(session.myVote))
            or "|cffFFF569Click a name to vote|r");
    else
        frame.status:SetText("Council votes" .. (session.anonymous and " (anonymous)" or ""));
    end

    local shown = math.min(#candidates, MAX_ROWS);
    for index, row in ipairs(rows) do
        if (index <= shown) then
            fillRow(row, candidates[index], session);
            row:Show();
        else
            row.candidate = nil;
            row:Hide();
        end
    end

    frame:SetHeight(-ROWS_TOP + math.max(shown, 1) * ROW_HEIGHT + 20);
end

function Panel:show()
    if (not frame) then buildFrame(); end
    frame:Show();
    self:refresh();

    if (not retryTicker) then
        retryTicker = C_Timer.NewTicker(GEAR_RETRY_TICK, function ()
            if (ns.Session) then
                ns.Gear.retryMissing();
                Panel:refresh();
            end
        end);
    end
end

function Panel:hide()
    if (frame) then frame:Hide(); end
    if (retryTicker) then
        retryTicker:Cancel();
        retryTicker = nil;
    end
end

function Panel:toggle()
    if (frame and frame:IsShown()) then
        self:hide();
    elseif (ns.Session) then
        self:show();
    else
        print("|cff8aecffGLC|r no active vote session.");
    end
end
