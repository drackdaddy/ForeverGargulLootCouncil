--[[
    Settings - a "Loot Council" section inside Gargul's own settings window
    (/glc opens it). Gargul draws whatever object sits at
    GL.Interface.Settings[<key>] for a sidebar entry, so no Gargul file is changed.
    The section ends with the in-game changelog (see Changelog).

    Events: none
    SavedVariables: publicVotes, anonymous, announceOnAward, majorBrackets, council
]]

local _, ns = ...;

local DEFAULT_MAJOR_BRACKETS = "BiS,Upg";

local function addCheckBox(AceGUI, Parent, label, description, key)
    local CheckBox = AceGUI:Create("CheckBox");
    CheckBox:SetLabel(label);
    CheckBox:SetDescription(description);
    CheckBox:SetValue(ns.db[key]);
    CheckBox:SetFullWidth(true);
    CheckBox:SetCallback("OnValueChanged", function (widget)
        ns.db[key] = ns.GL:toboolean(widget:GetValue());
    end);
    Parent:AddChild(CheckBox);
end

local function addLabel(AceGUI, Parent, text)
    local Label = AceGUI:Create("Label");
    Label:SetFullWidth(true);
    Label:SetText(text);
    Parent:AddChild(Label);
end

local function changelogText()
    local lines = {};
    for _, Entry in ipairs(ns.Changelog) do
        tinsert(lines, ("|cffFFF569%s|r |cff999999(%s)|r\n%s"):format(Entry.version, Entry.date, Entry.notes));
    end
    return table.concat(lines, "\n");
end

local Section = {
    description = "Loot council voting on top of Gargul roll-offs. Add your council members below - when you start a roll-off they get a voting panel and their votes are whispered to you invisibly.\n\nCommands: /glc (settings), /glc panel (toggle panel), /glc test (local test session), /glc end (close the session).",
};

---@param Parent table AceGUI container provided by Gargul
function Section:draw(Parent)
    local GL = ns.GL;
    local AceGUI = GL.AceGUI;
    local db = ns.db;

    addCheckBox(AceGUI, Parent, "Public votes",
        "Everyone in the raid can see the live vote tally. When disabled, only you and the council see votes.",
        "publicVotes");
    addCheckBox(AceGUI, Parent, "Anonymous voting",
        "Only vote counts are shown - not who voted for whom. As master looter you can still hover a candidate to see the voters.",
        "anonymous");
    addCheckBox(AceGUI, Parent, "Announce votes when awarding",
        "Post a vote summary in group chat when you award the item (only when votes are public).",
        "announceOnAward");

    local MajorBracketsBox = AceGUI:Create("EditBox");
    MajorBracketsBox:SetLabel("Major upgrade brackets (comma separated)");
    MajorBracketsBox:SetFullWidth(true);
    MajorBracketsBox:SetText(db.majorBrackets);
    MajorBracketsBox:SetCallback("OnEnterPressed", function (widget)
        local value = widget:GetText():trim();
        db.majorBrackets = value ~= "" and value or DEFAULT_MAJOR_BRACKETS;
        widget:SetText(db.majorBrackets);
        GL:success("Major upgrade brackets saved.");
    end);
    Parent:AddChild(MajorBracketsBox);

    local CouncilBox = AceGUI:Create("MultiLineEditBox");
    CouncilBox:SetLabel(("|cff%sCouncil members - one name per line (or comma separated), e.g. Asha Brightvale:|r"):format(GL:classHexColor("rogue")));
    CouncilBox:SetFullWidth(true);
    CouncilBox:SetNumLines(8);
    CouncilBox:SetText(table.concat(db.council, "\n"));
    CouncilBox:SetCallback("OnEnterPressed", function (widget)
        local council, seen = {}, {};
        for name in widget:GetText():gmatch("[^\n,]+") do
            name = name:trim();
            if (name ~= "" and not seen[ns.shortName(name)]) then
                seen[ns.shortName(name)] = true;
                tinsert(council, name);
            end
        end
        db.council = council;
        GL:success(("Loot council saved (%d members)."):format(#council));
    end);
    Parent:AddChild(CouncilBox);

    addLabel(AceGUI, Parent, "\n|cff999999Press Accept (or Enter) in the box above to save the list. The council is sent along every time you start a roll-off, so members only need this addon installed.|r");
    addLabel(AceGUI, Parent, "\n|cffFFF569What's new|r\n\n" .. changelogText());
end

ns.OnLoad(function ()
    local Settings = ns.GL.Interface.Settings;
    local Sections = Settings.Overview.Sections;

    -- Sidebar entry, placed before Gargul's trailing "Slash Commands" entry
    local insertAt = #Sections + 1;
    for index, Entry in ipairs(Sections) do
        if (Entry[2] == "SlashCommands") then
            insertAt = index;
            break;
        end
    end
    tinsert(Sections, insertAt, { "Loot Council", "LootCouncil" });
    Settings.Overview.SectionIndexes = false; -- Gargul rebuilds the index on its next draw
    Settings.LootCouncil = Section;
end);
