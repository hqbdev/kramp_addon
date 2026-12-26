local _, ns = ...

local WIDTH, HEIGHT, PAD = 900, 518, 12   -- wider with more than four item columns
local ITEM_W = 62
local ROWS, ROW_H = 12, 22
local LIST_Y = 96         -- top of the column headers
local DETAIL_ICONS, ICON = 20, 32
local ENOUGH = 1800       -- a zone with less mining time than this is a small sample
local PASSING = 300       -- a zone without nodes and with less time than this was only crossed

local panel
local cache                -- computed rows of the saved sessions
local cacheSize, cacheNewest, cacheTime = 0, nil, 0

local function Text(parent, font, justify)
    local t = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
    t:SetJustifyH(justify or "LEFT")
    return t
end

local function Columns(...)
    local list = { ... }
    for slot = 1, ns.MAX_PINNED do
        list[#list + 1] = { slot = slot, width = ITEM_W }   -- its item is set in LayoutReport
    end
    list[#list + 1] = { key = "profit", width = 80, label = "~Profit" }
    list[#list + 1] = { key = "hourly", width = 80, label = "~Hourly" }
    return list
end

-- The two pages of the report. Each keeps its own sorting, scrolling and selection.
local VIEWS = {
    sessions = {
        label = "Sessions",
        empty = "No sessions yet. Go mine something!",
        sortKey = "ended", sortDown = true, offset = 0,
        columns = Columns(
            { key = "ended", width = 118, label = "Date" },
            { key = "places", width = 168, label = "Location", text = true },
            { key = "elapsed", width = 62, label = "Time" },
            { key = "nodes", width = 52, label = "Nodes" },
            { key = "nodeRate", width = 62, label = "Nodes/h" }),
    },
    zones = {
        label = "Zones",
        empty = "No zones yet. They are recorded from your next node on.",
        sortKey = "hourly", sortDown = true, offset = 0,
        columns = Columns(
            { key = "zone", width = 190, label = "Zone", text = true },
            { key = "elapsed", width = 72, label = "Time" },
            { key = "sessions", width = 70, label = "Sessions" },
            { key = "nodes", width = 62, label = "Nodes" },
            { key = "nodeRate", width = 66, label = "Nodes/h" }),
    },
}
local view = VIEWS.sessions

-- Names of the zones a session mined in, the one with the most nodes first.
local function Places(s)
    local names = {}
    for name, share in pairs(s.zones or {}) do
        if share.nodeCount > 0 then names[#names + 1] = name end
    end
    table.sort(names, function(a, b)
        local x, y = s.zones[a].nodeCount, s.zones[b].nodeCount
        if x ~= y then return x > y end
        return a < b
    end)
    return names
end

-- A row from a session or from a zone's totals; both have the same fields.
local function Describe(s)
    local profit, unpriced = ns.Profit(s.items)
    local row = {
        id = s,            -- what the selection remembers
        source = s,
        elapsed = s.elapsed,
        nodes = s.nodeCount,
        nodeRate = ns.PerHour(s.nodeCount, s.elapsed),
        profit = profit,
        hourly = ns.PerHour(profit, s.elapsed),
        unpriced = unpriced,
    }
    for _, id in ipairs(ns.Pinned()) do row[id] = s.items[id] or 0 end
    return row
end

local function DescribeSession(s, current)
    local row = Describe(s)
    row.current = current
    row.ended = current and math.huge or s.ended
    row.places = table.concat(Places(s), ", ")
    return row
end

-- Prices are looked up again at most once a minute, or when a session is saved.
local function SavedRows()
    local history = ns.History()
    local newest = history[#history]
    if not cache or cacheSize ~= #history or cacheNewest ~= newest or GetTime() - cacheTime > 60 then
        cache = {}
        for i, s in ipairs(history) do cache[i] = DescribeSession(s) end
        cacheSize, cacheNewest, cacheTime = #history, newest, GetTime()
    end
    return cache
end

local function Sort(rows, tiebreak)
    local key, down = view.sortKey, view.sortDown
    table.sort(rows, function(a, b)
        -- A lucky quarter of an hour must not beat a zone you know well.
        if key == "hourly" and a.small ~= b.small then return not a.small end
        local x, y = a[key], b[key]
        if x == y then return tiebreak(a, b) end
        if down then return x > y end
        return x < y
    end)
end

-- The current session always comes first; the saved ones follow in the chosen order.
local function SessionRows(sorted)
    local rows = {}
    for i, row in ipairs(SavedRows()) do rows[i] = row end
    if sorted then Sort(rows, function(a, b) return a.ended > b.ended end) end
    local current = ns.CurrentSession()
    if current.nodeCount > 0 then table.insert(rows, 1, DescribeSession(current, true)) end
    return rows
end

local function Merge(into, from)
    for key, n in pairs(from) do into[key] = (into[key] or 0) + n end
end

-- Totals per zone over all sessions, the current one included.
local function ZoneRows()
    local totals = {}
    local function Add(s)
        for name, share in pairs(s.zones or {}) do
            local t = totals[name]
            if not t then
                t = { elapsed = 0, nodeCount = 0, sessions = 0, items = {}, nodes = {} }
                totals[name] = t
            end
            t.elapsed, t.nodeCount = t.elapsed + share.elapsed, t.nodeCount + share.nodeCount
            if share.nodeCount > 0 or share.elapsed >= PASSING then t.sessions = t.sessions + 1 end
            Merge(t.items, share.items)
            Merge(t.nodes, share.nodes)
        end
    end
    for _, s in ipairs(ns.History()) do Add(s) end
    Add(ns.CurrentSession())

    local rows, best = {}, 0
    for name, t in pairs(totals) do
        if t.nodeCount > 0 or t.elapsed >= PASSING then
            local row = Describe(t)
            row.id, row.zone, row.sessions, row.small = name, name, t.sessions, t.elapsed < ENOUGH
            if not row.small then best = math.max(best, row.hourly) end
            rows[#rows + 1] = row
        end
    end
    for _, row in ipairs(rows) do
        if not row.small and best > 0 then row.heat = row.hourly / best end
    end
    Sort(rows, function(a, b) return a.zone < b.zone end)
    return rows
end

-- Red for nothing, yellow for half of the best zone, green for the best.
local function HeatColor(heat)
    return math.min(1, 2 - heat * 2) * 0.9, math.min(1, heat * 2) * 0.8, 0.1
end

local function CellText(row, column)
    local value = row[column.key]
    if column.key == "ended" then
        return row.current and "|cff66ff66Current|r" or date("%d %b %Y  %H:%M", value)
    elseif column.key == "elapsed" then
        return row.small and "|cff999999" .. ns.Clock(value) .. "|r" or ns.Clock(value)
    elseif column.key == "nodeRate" then
        return ("%.0f"):format(value)
    elseif column.key == "profit" or column.key == "hourly" then
        if row.profit == 0 and row.unpriced > 0 then return "|cff999999no price|r" end
        return ns.Money(value)
    end
    return (value == 0 or value == "") and "|cff666666-|r" or tostring(value)
end

local function RefreshSummary(rows)
    local time, nodes, profit, best = 0, 0, 0, nil
    local hourly = {}
    for _, row in ipairs(rows) do
        time, nodes, profit = time + row.elapsed, nodes + row.nodes, profit + row.profit
        if not row.current then
            hourly[#hourly + 1] = row.hourly
            if row.profit > 0 and (not best or row.hourly > best.hourly) then best = row end
        end
    end
    local values = {
        tostring(#rows),
        ns.Clock(time),
        ("%d  |cff999999%.0f/h|r"):format(nodes, ns.PerHour(nodes, time)),
        ns.Money(profit),
        #hourly > 0 and ns.Money(ns.Median(hourly)) .. "/h" or "-",
        best and ns.Money(best.hourly) .. "/h" or "-",
    }
    for i, box in ipairs(panel.summary) do box.value:SetText(values[i]) end
end

local function Count(n, noun)
    return ("%d %s%s"):format(n, noun, n == 1 and "" or "s")
end

-- One line under the title: where a session went, or how far to trust a zone.
local function DetailNote(row)
    local s = row.source
    if row.zone then
        local sample = ("Sample: %s, %s, %s"):format(ns.Clock(row.elapsed),
            Count(row.nodes, "node"), Count(row.sessions, "session"))
        if row.small then
            sample = sample .. ("   |cffff9933Small sample, not ranked until %d minutes|r"):format(ENOUGH / 60)
        end
        return sample
    end
    local parts = {}
    for i, name in ipairs(Places(s)) do
        local share = s.zones[name]
        parts[i] = ("|cffff9933%s|r %s, %s, %s/h"):format(name, Count(share.nodeCount, "node"),
            ns.Clock(share.elapsed), ns.Money(ns.PerHour(ns.Profit(share.items), share.elapsed)))
    end
    return #parts > 0 and table.concat(parts, "   ") or "|cff999999Location not recorded|r"
end

local function RefreshDetails(row)
    panel.details:SetShown(row ~= nil)
    if not row then return end
    local s = row.source

    local title = row.zone or row.current and "Current session" or date("%A %d %B %Y, %H:%M", row.ended)
    if s.char then title = title .. "  |cff999999" .. s.char .. "|r" end
    panel.details.title:SetText(title)
    panel.details.note:SetText(DetailNote(row))

    local ids = {}
    for id in pairs(s.items) do ids[#ids + 1] = id end
    table.sort(ids, function(a, b)
        local x, y = ns.RANK[a] or 0, ns.RANK[b] or 0
        if x ~= y then return x < y end
        return a < b
    end)
    for i, cell in ipairs(panel.details.cells) do
        local id = ids[i]
        cell.id = id
        cell:SetShown(id ~= nil)
        if id then
            cell.icon:SetTexture(ns.GetIcon(id) or ns.PICKAXE)
            cell.count:SetText(s.items[id])
        end
    end

    local names, parts = {}, {}
    for name in pairs(s.nodes) do names[#names + 1] = name end
    table.sort(names, function(a, b)
        if s.nodes[a] ~= s.nodes[b] then return s.nodes[a] > s.nodes[b] end
        return a < b
    end)
    for i, name in ipairs(names) do parts[i] = ("|cffff9933%d|r %s"):format(s.nodes[name], name) end
    panel.details.nodes:SetText(table.concat(parts, "   "))
end

function ns.RefreshReport()
    if not panel or not panel:IsShown() then return end
    local onZones = view == VIEWS.zones
    local rows = onZones and ZoneRows() or SessionRows(true)
    view.offset = math.max(0, math.min(view.offset, #rows - ROWS))

    -- Rows are rebuilt on every refresh, so the selection follows the session or zone itself.
    local chosen
    for _, row in ipairs(rows) do
        if row.id == view.selected then chosen = row end
    end
    chosen = chosen or rows[1]
    view.selected = chosen and chosen.id

    for _, v in pairs(VIEWS) do
        v.page:SetShown(v == view)
        v.tab.bg:SetColorTexture(1, 0.6, 0.2, v == view and 0.45 or 0.1)
    end
    for i, line in ipairs(view.lines) do
        local row = rows[i + view.offset]
        line.row = row
        line:SetShown(row ~= nil)
        if row then
            for c, column in ipairs(view.columns) do
                if column.key then line.cells[c]:SetText(CellText(row, column)) end
            end
            if row.heat then
                local r, g, b = HeatColor(row.heat)
                line.bg:SetColorTexture(r, g, b, row == chosen and 0.6 or 0.35)
            elseif onZones then
                line.bg:SetColorTexture(0.6, 0.6, 0.6, row == chosen and 0.3 or 0.1)
            else
                local alpha = row == chosen and 0.35 or ((i + view.offset) % 2 == 0 and 0.1 or 0.04)
                line.bg:SetColorTexture(1, 0.6, 0.2, alpha)
            end
        end
    end
    for _, header in ipairs(view.headers) do
        header.mark:SetShown(header.column.key == view.sortKey)
        if view.sortDown then header.mark:SetTexCoord(0, 1, 1, 0) else header.mark:SetTexCoord(0, 1, 0, 1) end
    end
    panel.empty:SetShown(#rows == 0)
    panel.empty:SetText(view.empty)
    panel.range:SetText(#rows > ROWS
        and ("%d-%d of %d, scroll for more"):format(view.offset + 1, view.offset + ROWS, #rows) or "")
    RefreshSummary(onZones and SessionRows() or rows)
    RefreshDetails(chosen)
end

local function CreateHeader(v, column)
    local header = CreateFrame("Button", nil, v.page)
    header:SetSize(column.width, 20)
    header.column = column
    if column.slot then
        header.icon = header:CreateTexture(nil, "ARTWORK")
        header.icon:SetSize(18, 18)
        header.icon:SetPoint("LEFT", 4, 0)
        header.icon:SetTexCoord(ns.CROP, 1 - ns.CROP, ns.CROP, 1 - ns.CROP)
    else
        local label = Text(header, "GameFontNormalSmall")
        label:SetPoint("LEFT", 4, 0)
        label:SetText(column.label)
    end
    header.mark = header:CreateTexture(nil, "OVERLAY")
    header.mark:SetSize(8, 8)
    header.mark:SetPoint("RIGHT", -6, 0)
    header.mark:SetTexture("Interface\\AddOns\\Kramp\\Arrow")
    header:SetScript("OnClick", function()
        if v.sortKey == column.key then
            v.sortDown = not v.sortDown
        else
            v.sortKey, v.sortDown = column.key, not column.text   -- names start at A
        end
        v.offset = 0
        ns.RefreshReport()
    end)
    header:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(column.slot and ns.ItemName(column.key) or column.label)
        GameTooltip:AddLine("Click to sort", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    header:SetScript("OnLeave", GameTooltip_Hide)
    return header
end

local function CreateLine(v, i)
    local line = CreateFrame("Button", nil, v.page)
    line:SetHeight(ROW_H - 1)
    line:SetPoint("TOPLEFT", PAD, -(LIST_Y + 22 + (i - 1) * ROW_H))
    line:SetPoint("RIGHT", -PAD, 0)
    line.bg = ns.Background(line, 1, 0.6, 0.2, 0.05)
    line.cells = {}
    for c, column in ipairs(v.columns) do
        local cell = Text(line)
        cell:SetWidth(column.width - 6)
        cell:SetWordWrap(false)
        line.cells[c] = cell
    end
    line:SetScript("OnClick", function(self)
        v.selected = self.row and self.row.id
        ns.RefreshReport()
    end)
    line:Hide()
    return line
end

local function BuildView(v, tabX)
    v.page = CreateFrame("Frame", nil, panel)
    v.page:SetAllPoints()
    v.headers, v.lines = {}, {}
    for i, column in ipairs(v.columns) do v.headers[i] = CreateHeader(v, column) end
    for i = 1, ROWS do v.lines[i] = CreateLine(v, i) end

    v.tab = CreateFrame("Button", nil, panel)
    v.tab:SetSize(90, 22)
    v.tab:SetPoint("TOPLEFT", tabX, -9)
    v.tab.bg = ns.Background(v.tab, 1, 0.6, 0.2, 0.1)
    local label = Text(v.tab, "GameFontHighlightSmall", "CENTER")
    label:SetPoint("CENTER")
    label:SetText(v.label)
    v.tab:SetScript("OnClick", function()
        view = v
        ns.RefreshReport()
    end)
end

local function BuildSummary()
    panel.summary = {}
    local labels = { "Sessions", "Mining time", "Nodes", "Total ~profit", "Median ~hourly", "Best ~hourly" }
    local gap = 6
    local width = (WIDTH - PAD * 2 - gap * (#labels - 1)) / #labels
    for i, label in ipairs(labels) do
        local box = CreateFrame("Frame", nil, panel)
        box:SetSize(width, 46)
        box:SetPoint("TOPLEFT", PAD + (i - 1) * (width + gap), -40)
        ns.Background(box, 1, 0.6, 0.2, 0.1)
        local name = Text(box, "GameFontDisableSmall")
        name:SetPoint("TOPLEFT", 8, -7)
        name:SetText(label)
        box.value = Text(box, "GameFontHighlight")
        box.value:SetPoint("BOTTOMLEFT", 8, 7)
        panel.summary[i] = box
    end
end

local function BuildDetails()
    local d = CreateFrame("Frame", nil, panel)
    d:SetPoint("BOTTOMLEFT", PAD, 10)
    d:SetSize(WIDTH - PAD * 2, 114)
    ns.Background(d, 1, 1, 1, 0.04)
    d.title = Text(d, "GameFontNormalSmall")
    d.title:SetPoint("TOPLEFT", 8, -7)
    d.note = Text(d)
    d.note:SetPoint("TOPLEFT", 8, -24)
    d.note:SetWidth(WIDTH - PAD * 2 - 16)
    d.note:SetWordWrap(false)
    d.nodes = Text(d)
    d.nodes:SetPoint("BOTTOMLEFT", 8, 8)
    d.nodes:SetWidth(WIDTH - PAD * 2 - 16)
    d.nodes:SetWordWrap(false)
    d.cells = {}
    for i = 1, DETAIL_ICONS do
        local cell = CreateFrame("Frame", nil, d)
        cell:SetSize(ICON, ICON)
        cell:SetPoint("TOPLEFT", 8 + (i - 1) * (ICON + 4), -43)
        cell:EnableMouse(true)
        ns.Background(cell, 0, 0, 0, 1)
        cell.icon = cell:CreateTexture(nil, "ARTWORK")
        cell.icon:SetPoint("TOPLEFT", 1, -1)
        cell.icon:SetPoint("BOTTOMRIGHT", -1, 1)
        cell.icon:SetTexCoord(ns.CROP, 1 - ns.CROP, ns.CROP, 1 - ns.CROP)
        cell.count = Text(cell, "NumberFontNormalSmall", "RIGHT")
        cell.count:SetPoint("BOTTOMRIGHT", -2, 2)
        cell:SetScript("OnEnter", function(self)
            if not self.id then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetHyperlink("item:" .. self.id)
            GameTooltip:Show()
        end)
        cell:SetScript("OnLeave", GameTooltip_Hide)
        d.cells[i] = cell
    end
    panel.details = d
end

-- Gives the item columns the chosen items and closes the gaps the unused ones leave.
function ns.LayoutReport()
    if not panel then return end
    local pinned = ns.Pinned()
    panel:SetWidth(WIDTH + math.max(0, #pinned - #ns.DEFAULT_PINS) * ITEM_W)
    for _, v in pairs(VIEWS) do
        local x, sortable = 0, false
        for c, column in ipairs(v.columns) do
            local header = v.headers[c]
            if column.slot then
                column.key = pinned[column.slot]
                if column.key then header.icon:SetTexture(ns.GetIcon(column.key) or ns.PICKAXE) end
            end
            local used = column.key ~= nil
            header:SetShown(used)
            header:SetPoint("TOPLEFT", PAD + x, -LIST_Y)
            for _, line in ipairs(v.lines) do
                line.cells[c]:SetShown(used)
                line.cells[c]:SetPoint("LEFT", x + 4, 0)
            end
            if used then x = x + column.width end
            sortable = sortable or column.key == v.sortKey
        end
        if not sortable then v.sortKey, v.sortDown = "hourly", true end
    end
    cache = nil   -- the saved rows hold the old items
    ns.RefreshReport()
end

local function Build()
    panel = CreateFrame("Frame", "KrampReportFrame", UIParent)
    panel:Hide()
    panel:SetSize(WIDTH, HEIGHT)
    panel:SetPoint("CENTER")
    panel:SetFrameStrata("HIGH")
    panel:SetToplevel(true)
    panel:SetMovable(true)
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)
    panel:RegisterForDrag("LeftButton")
    panel:SetScript("OnDragStart", panel.StartMoving)
    panel:SetScript("OnDragStop", panel.StopMovingOrSizing)
    panel:EnableMouseWheel(true)
    panel:SetScript("OnMouseWheel", function(_, delta)
        view.offset = view.offset - delta   -- clamped on refresh
        ns.RefreshReport()
    end)
    ns.Background(panel, 0.05, 0.05, 0.06, 0.96)
    UISpecialFrames[#UISpecialFrames + 1] = "KrampReportFrame"   -- closes with Escape

    local icon = panel:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20)
    icon:SetPoint("TOPLEFT", PAD, -10)
    icon:SetTexture(ns.PICKAXE)
    icon:SetTexCoord(ns.CROP, 1 - ns.CROP, ns.CROP, 1 - ns.CROP)
    local title = Text(panel, "GameFontNormalLarge")
    title:SetPoint("LEFT", icon, "RIGHT", 6, 0)
    title:SetText("Kramp mining report")
    title:SetTextColor(1, 0.6, 0.2)
    local close = ns.HeaderButton(panel, "x", "Close", function() panel:Hide() end)
    close:SetPoint("TOPRIGHT", -PAD, -10)

    BuildSummary()
    BuildView(VIEWS.sessions, 230)
    BuildView(VIEWS.zones, 326)
    BuildDetails()

    ns.LayoutReport()

    panel.empty = Text(panel, "GameFontDisable", "CENTER")
    panel.empty:SetPoint("CENTER")
    panel.range = Text(panel, "GameFontDisableSmall", "RIGHT")
    panel.range:SetPoint("RIGHT", close, "LEFT", -12, 0)
end

-- Without a page name it opens the page last used, or closes an open report.
function ns.ToggleReport(name)
    if not panel then Build() end
    local wanted = VIEWS[name] or view
    if panel:IsShown() and wanted == view then
        panel:Hide()
        return
    end
    view = wanted
    if not panel:IsShown() then
        cache = nil
        for _, v in pairs(VIEWS) do v.offset, v.selected = 0, nil end
    end
    panel:Show()
    ns.RefreshReport()
end
