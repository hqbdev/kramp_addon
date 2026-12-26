local _, ns = ...

local COLS, ICON, GAP, PAD, TOP = 9, 34, 6, 12, 120
local WIDTH = PAD * 2 + COLS * ICON + (COLS - 1) * GAP

local panel

-- Everything the addon knows, plus anything else mined or chosen before.
local function Choices()
    local list, seen = {}, {}
    local function Add(id)
        if not seen[id] and ns.GetIcon(id) then
            seen[id] = true
            list[#list + 1] = id
        end
    end
    for _, id in ipairs(ns.KNOWN) do Add(id) end
    for _, id in ipairs(ns.Pinned()) do Add(id) end
    for id in pairs(ns.CurrentSession().items) do Add(id) end
    return list
end

local function CreateCell(i)
    local cell = CreateFrame("Button", nil, panel)
    cell:SetSize(ICON, ICON)
    cell:SetPoint("TOPLEFT", PAD + (i - 1) % COLS * (ICON + GAP), -TOP - math.floor((i - 1) / COLS) * (ICON + GAP))
    cell.edge = ns.Background(cell, 0, 0, 0, 1)
    cell.icon = cell:CreateTexture(nil, "ARTWORK")
    cell.icon:SetPoint("TOPLEFT", 2, -2)
    cell.icon:SetPoint("BOTTOMRIGHT", -2, 2)
    cell.icon:SetTexCoord(ns.CROP, 1 - ns.CROP, ns.CROP, 1 - ns.CROP)
    cell.place = cell:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    cell.place:SetPoint("BOTTOMRIGHT", -3, 3)
    cell:SetScript("OnClick", function(self) ns.TogglePin(self.id) end)
    cell:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink("item:" .. self.id)
        GameTooltip:Show()
    end)
    cell:SetScript("OnLeave", GameTooltip_Hide)
    return cell
end

function ns.RefreshSettings()
    if not panel or not panel:IsShown() then return end
    local place = {}
    for i, id in ipairs(ns.Pinned()) do place[id] = i end

    local list = Choices()
    for i = 1, math.max(#list, #panel.cells) do
        local id = list[i]
        local cell = panel.cells[i] or CreateCell(i)
        panel.cells[i] = cell
        cell.id = id
        cell:SetShown(id ~= nil)
        if id then
            cell.icon:SetTexture(ns.GetIcon(id))
            cell.icon:SetDesaturated(not place[id])
            cell.icon:SetAlpha(place[id] and 1 or 0.5)
            cell.edge:SetColorTexture(place[id] and 1 or 0, place[id] and 0.6 or 0, place[id] and 0.2 or 0, 1)
            cell.place:SetText(place[id] or "")
        end
    end
    panel.show:SetChecked(not ns.IsHidden())
    panel.lock:SetChecked(ns.IsLocked())
    panel.size:SetText(("Size %d%%"):format(ns.Scale() * 100 + 0.5))
    panel.info:SetText(("Click up to %d items for the big tiles, in order. Chosen: %d"):format(
        ns.MAX_PINNED, #ns.Pinned()))
    panel:SetHeight(TOP + math.ceil(#list / COLS) * (ICON + GAP) + 32)
end

local function CreateCheck(label, x, onClick)
    local check = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    check:SetSize(24, 24)
    check:SetPoint("TOPLEFT", x, -34)
    check:SetScript("OnClick", onClick)
    local text = check:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("LEFT", check, "RIGHT", 2, 0)
    text:SetText(label)
    return check
end

local function CreateButton(label, tip, width, onClick)
    local button = ns.HeaderButton(panel, label, tip, onClick)
    button:SetSize(width, 20)
    ns.Background(button, 1, 0.6, 0.2, 0.2)
    return button
end

local function Build()
    panel = CreateFrame("Frame", "KrampSettingsFrame", UIParent)
    panel:Hide()
    panel:SetSize(WIDTH, 200)
    panel:SetPoint("CENTER")
    panel:SetFrameStrata("DIALOG")
    panel:SetMovable(true)
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
    ns.Background(panel, 0.05, 0.05, 0.06, 0.96)
    UISpecialFrames[#UISpecialFrames + 1] = "KrampSettingsFrame"   -- closes with Escape
    panel.cells = {}

    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", PAD, -10)
    title:SetText("Kramp settings")
    title:SetTextColor(1, 0.6, 0.2)
    local close = ns.HeaderButton(panel, "x", "Close", function() panel:Hide() end)
    close:SetPoint("TOPRIGHT", -PAD, -9)
    panel.info = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.info:SetPoint("TOPLEFT", PAD, -99)
    panel.info:SetWidth(WIDTH - PAD * 2)
    panel.info:SetJustifyH("LEFT")
    panel.info:SetWordWrap(false)

    panel.show = CreateCheck("Show window", PAD - 4, function()
        ns.SetShown(ns.IsHidden())
    end)
    panel.lock = CreateCheck("Lock window", 126, ns.ToggleLock)
    local smaller = CreateButton("-", "Smaller", 20, function() ns.Rescale(ns.Scale() - 0.1) end)
    smaller:SetPoint("TOPRIGHT", -PAD - 92, -36)
    local bigger = CreateButton("+", "Bigger", 20, function() ns.Rescale(ns.Scale() + 0.1) end)
    bigger:SetPoint("TOPRIGHT", -PAD, -36)
    panel.size = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.size:SetPoint("LEFT", smaller, "RIGHT")
    panel.size:SetPoint("RIGHT", bigger, "LEFT")

    local width = (WIDTH - PAD * 2 - GAP * 2) / 3
    local actions = {
        { "Report", "All sessions and zones", function() ns.ToggleReport() end },
        { "New session", "Saves the current one if it lasted 5 minutes or more",
            function() StaticPopup_Show("KRAMP_RESET") end },
        { "Move to middle", "Brings the window back to the middle of the screen", ns.Center },
    }
    for i, action in ipairs(actions) do
        CreateButton(action[1], action[2], width, action[3])
            :SetPoint("TOPLEFT", PAD + (i - 1) * (width + GAP), -68)
    end

    local reset = CreateButton("Default items", "Thorium Ore, Arcane Crystal, Dense Stone, Pitchblende", 110,
        function() ns.ResetPins() end)
    reset:SetPoint("BOTTOM", 0, 8)
end

function ns.ToggleSettings()
    if not ns.HasMining() then
        DEFAULT_CHAT_FRAME:AddMessage("|cffff9933Kramp:|r This character does not have Mining.")
        return
    end
    if not panel then Build() end
    panel:SetShown(not panel:IsShown())
    ns.RefreshSettings()
end
