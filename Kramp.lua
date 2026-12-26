local ADDON, ns = ...

local PICKAXE = "Interface\\Icons\\INV_Pick_02"
local MINING_SPELL = 2575
local CAST_WINDOW = 10    -- seconds between a mining cast and its loot
local PUSH_WINDOW = 3     -- seconds after node loot in which pushed items count as bonus
local IDLE_LIMIT = 600    -- auto-pause after this long without a node
local MIN_RATE_TIME = 60  -- rates use at least this many seconds, so they don't spike at the start
local SESSION_GAP = 3600  -- a node mined this long after the previous one starts a new session
local MIN_SAVED = 300     -- shorter sessions are not saved to the history
local MIN_COMPARE = 120   -- no arrows before this much mining: the rates jump around too much
local MAX_HISTORY = 200   -- oldest sessions are dropped beyond this
ns.MAX_PINNED = 8         -- big tiles at the top
local MIN_SCALE, MAX_SCALE = 0.5, 2.5

local issecret = issecretvalue or function() return false end
local GetSpellName = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
local GetIcon = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local db, session
local ui
local lastCast, lastTarget, lastNodeLoot = -math.huge, nil, -math.huge
local pending = {}        -- loot slot -> { id, quantity } for the open node
local pendingGUID
local medians             -- cached medians of the saved sessions, nil when stale
local nodeSeen = {}       -- node GUID -> true

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cffff9933Kramp:|r " .. msg)
end

-------------------------------------------------------------------------------
-- Session
-------------------------------------------------------------------------------
local lastZone

-- The zone's name, also inside its caves. Empty for a moment on loading screens.
local function Zone()
    local name = GetRealZoneText()
    if name and not issecret(name) and name ~= "" then lastZone = name end
    return lastZone or UNKNOWN or "Unknown"
end

-- One zone's share of the current session, in the same shape as a session.
local function ZoneShare(name)
    local share = session.zones[name]
    if not share then
        share = { elapsed = 0, nodeCount = 0, items = {}, nodes = {} }
        session.zones[name] = share
    end
    return share
end

-- Closes the current session, saving it to the history when it is long enough to compare with.
local function NewSession()
    -- Time after the last node (the way back to town) is not mining.
    local mined = session and session.elapsed - session.idle or 0
    if mined >= MIN_SAVED then
        local history = db.history
        history[#history + 1] = {
            ended = session.last or time(),
            elapsed = math.floor(mined),
            char = UnitName("player"),
            nodeCount = session.nodeCount,
            items = session.items,
            nodes = session.nodes,
            zones = session.zones,
        }
        while #history > MAX_HISTORY do table.remove(history, 1) end
        medians = nil
    end
    session = { elapsed = 0, idle = 0, state = "ready", items = {}, nodes = {}, nodeCount = 0,
        zones = {}, gap = {} }
    KrampSession = session
    wipe(nodeSeen)
    wipe(pending)
end

local function Expired()
    return session.last and time() - session.last >= SESSION_GAP
end

-- Mining starts a new session and wakes an auto-paused one. A manual pause stays.
local function Activity()
    if session.state == "ready" or session.state == "idle" then
        session.state = "running"
    end
    session.idle = 0
    session.last = time()
    -- The time since the last node was mining after all: give it to the zones it was spent in.
    for name, seconds in pairs(session.gap) do
        local share = ZoneShare(name)
        share.elapsed = share.elapsed + seconds
    end
    wipe(session.gap)
    return session.state == "running"
end

local function Tick(dt)
    if session.state ~= "running" then return end
    session.elapsed = session.elapsed + dt
    session.idle = session.idle + dt
    local zone = Zone()
    session.gap[zone] = (session.gap[zone] or 0) + dt
    if session.idle >= IDLE_LIMIT then
        -- The idle stretch was not mining, so it does not count against the rates.
        -- It stays on the visible clock, which must never jump back.
        session.away = (session.away or 0) + session.idle
        session.elapsed = math.max(0, session.elapsed - session.idle)
        session.idle = 0
        wipe(session.gap)
        session.state = "idle"
    end
end

local function PerHour(n, elapsed)
    return n * 3600 / math.max(elapsed or session.elapsed, MIN_RATE_TIME)
end

-------------------------------------------------------------------------------
-- Auction prices (from Auctionator's scans)
-------------------------------------------------------------------------------
local function AuctionatorCall(name, id)
    local api = Auctionator and Auctionator.API and Auctionator.API.v1
    if not (api and api[name]) then return end
    local ok, result = pcall(api[name], ADDON, id)
    return ok and result or nil
end

local function AuctionPrice(id) return AuctionatorCall("GetAuctionPriceByItemID", id) end
local function AuctionAge(id) return AuctionatorCall("GetAuctionAgeByItemID", id) end

local function AfterCut(copper)
    local constants = Auctionator and Auctionator.Constants
    return copper * (constants and constants.AfterAHCut or 0.95)
end

-- What the items bring on the auction house after its cut, and how many kinds have no price.
local function Profit(items)
    local total, unpriced = 0, 0
    for id, n in pairs(items) do
        local price = AuctionPrice(id)
        if price then total = total + price * n else unpriced = unpriced + 1 end
    end
    return AfterCut(total), unpriced
end

-------------------------------------------------------------------------------
-- Comparison with saved sessions
-------------------------------------------------------------------------------
local function Median(list)
    if #list == 0 then return end
    table.sort(list)
    local mid = math.floor(#list / 2)
    if #list % 2 == 1 then return list[mid + 1] end
    return (list[mid] + list[mid + 1]) / 2
end

-- Hourly medians. Old sessions are valued at today's prices, so the profit arrow
-- shows how well you mine and not how the market moved. The big-tile materials
-- are compared only with sessions that mined some of the same node types as this one:
-- a session of low ores says nothing about Thorium.
local function Medians()
    if medians then return medians end
    local nodes, profit, items = {}, {}, {}
    for _, id in ipairs(db.pinned) do items[id] = {} end
    for _, old in ipairs(db.history) do
        nodes[#nodes + 1] = PerHour(old.nodeCount, old.elapsed)
        profit[#profit + 1] = PerHour(Profit(old.items), old.elapsed)
        local alike = false
        for name in pairs(session.nodes) do alike = alike or old.nodes[name] ~= nil end
        if alike then
            for id, list in pairs(items) do list[#list + 1] = PerHour(old.items[id] or 0, old.elapsed) end
        end
    end
    medians = { nodes = Median(nodes), profit = Median(profit), items = {} }
    for id, list in pairs(items) do medians.items[id] = Median(list) end
    return medians
end

-------------------------------------------------------------------------------
-- Smelting
-------------------------------------------------------------------------------
local MINING_LINE = 186

local function MiningSkill()
    if not GetProfessions then return end
    for _, index in pairs({ GetProfessions() }) do
        local _, _, rank, _, _, _, line = GetProfessionInfo(index)
        if line == MINING_LINE then return rank end
    end
end

local function HasMining()
    return not GetProfessions or MiningSkill() ~= nil
end

local function Crafts(smelt, stock)
    local crafts = math.huge
    for id, need in pairs(smelt.ore) do
        crafts = math.min(crafts, math.floor((stock[id] or 0) / need))
    end
    return crafts
end

-- What one craft gains over selling its ore, after the AH cut. Nil without prices.
local function GainPerCraft(smelt)
    local bar = AuctionPrice(smelt.bar)
    if not bar then return end
    local gain = bar * (smelt.makes or 1)
    for id, need in pairs(smelt.ore) do
        local price = AuctionPrice(id)
        if not price then return end
        gain = gain - price * need
    end
    return AfterCut(gain)
end

-- Everything this session's ore can become. Each entry is the most you could make of
-- that bar alone; Iron/Steel and Copper/Tin/Bronze draw on the same ore.
local function Smeltable()
    local list, skill = {}, MiningSkill()
    for _, smelt in ipairs(ns.SMELTS) do
        local crafts = Crafts(smelt, session.items)
        if crafts > 0 then
            local gain = GainPerCraft(smelt)
            list[#list + 1] = {
                smelt = smelt,
                crafts = crafts,
                bars = crafts * (smelt.makes or 1),
                gainEach = gain,
                gain = gain and gain * crafts,
                tooLow = skill ~= nil and skill < smelt.skill,
            }
        end
    end
    return list
end

-- Total gain from smelting only what pays, never spending the same ore twice.
local function BestGain(list)
    local order, stock, total = {}, {}, 0
    for id, n in pairs(session.items) do stock[id] = n end
    for _, entry in ipairs(list) do
        if entry.gainEach and entry.gainEach > 0 and not entry.tooLow then order[#order + 1] = entry end
    end
    table.sort(order, function(a, b) return a.gainEach > b.gainEach end)
    for _, entry in ipairs(order) do
        local crafts = Crafts(entry.smelt, stock)
        for id, need in pairs(entry.smelt.ore) do stock[id] = stock[id] - need * crafts end
        total = total + entry.gainEach * crafts
    end
    return total
end

-------------------------------------------------------------------------------
-- Formatting
-------------------------------------------------------------------------------
local function Clock(s)
    s = math.floor(s)
    return ("%d:%02d:%02d"):format(s / 3600, s / 60 % 60, s % 60)
end

local function Money(c)
    if c >= 10000 then return ("%d|cffffd700g|r"):format(c / 10000) end
    if c >= 100 then return ("%d|cffc7c7cfs|r"):format(c / 100) end
    return ("%d|cffeda55fc|r"):format(c)
end

-------------------------------------------------------------------------------
-- UI
-------------------------------------------------------------------------------
local WIDTH, HEIGHT, PAD = 200, 238, 5
local TAB_Y, TAB_H, FOOTER_H = 24, 18, 36
local SMELT_ROWS, SMELT_H = 6, 25
local ARROW = "Interface\\AddOns\\Kramp\\Arrow"
local CROP = 0.1          -- cuts the rounded border off the item art
local SMALL, COLS, ROWS = 28, 6, 5   -- all rows are only used without big tiles
local TILE_W, TILE_H = (WIDTH - PAD * 3) / 2, 42

local function Background(f, r, g, b, a)
    local t = f:CreateTexture(nil, "BACKGROUND")
    t:SetAllPoints()
    t:SetColorTexture(r, g, b, a)
    return t
end

local function CreateArrow(parent)
    local a = parent:CreateTexture(nil, "OVERLAY")
    a:SetSize(10, 10)
    a:SetTexture(ARROW)
    a:Hide()
    return a
end

-- Green up above the median, red down below it, nothing without a history.
local function SetArrow(arrow, rate, median)
    if not median or session.elapsed < MIN_COMPARE or rate == median then
        arrow:Hide()
        return
    end
    if rate > median then
        arrow:SetTexCoord(0, 1, 0, 1)
        arrow:SetVertexColor(0.25, 1, 0.25)
    else
        arrow:SetTexCoord(0, 1, 1, 0)
        arrow:SetVertexColor(1, 0.25, 0.25)
    end
    arrow:Show()
end

local function Row(left, right)
    GameTooltip:AddDoubleLine(left, right, 1, 0.6, 0.2, 1, 1, 1)
end

local function ItemTooltip(self)
    if not self.id then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink("item:" .. self.id)
    local n = session.items[self.id] or 0
    GameTooltip:AddLine(" ")
    Row("This session", ("%d  (%.0f/h)"):format(n, PerHour(n)))
    local median = Medians().items[self.id]
    if median then Row("Median session", ("%.0f/h"):format(median)) end
    if session.nodeCount > 0 then
        Row("Per node", ("%.2f"):format(n / session.nodeCount))
    end
    local price = AuctionPrice(self.id)
    if price then
        local age = AuctionAge(self.id)
        Row("AH price each", Money(price) .. (age and age > 0 and ("  |cff999999%dd old|r"):format(age) or ""))
        Row("~Profit after AH cut", Money(AfterCut(price * n)))
    else
        Row("AH price", "|cff999999not scanned|r")
    end
    GameTooltip:AddLine(ns.IsPinned(self.id) and "Right-click to remove from the top"
        or "Right-click to show at the top", 0.6, 0.6, 0.6)
    GameTooltip:Show()
end

local function ItemName(id)
    return (GetInfo(id)) or "..."
end

local function SmeltTooltip(self)
    local entry = self.entry
    if not entry then return end
    local smelt = entry.smelt
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink("item:" .. smelt.bar)
    GameTooltip:AddLine(" ")
    for id, need in pairs(smelt.ore) do
        Row(ItemName(id), ("%d of %d mined"):format(need * entry.crafts, session.items[id] or 0))
    end
    if smelt.coal then Row("Coal to buy", smelt.coal * entry.crafts) end
    Row("Mining skill", entry.tooLow and ("|cffff4040%d|r"):format(smelt.skill) or smelt.skill)
    if smelt.forge then Row("Smelt at", smelt.forge) end
    local price = AuctionPrice(smelt.bar)
    Row("Bars on the AH", price and "~" .. Money(AfterCut(price * entry.bars)) or "|cff999999not scanned|r")
    if entry.gain then
        Row("Compared to selling ore", (entry.gain < 0 and "|cffff4040-|r" or "|cff40ff40+|r") .. Money(math.abs(entry.gain)))
        if smelt.coal then GameTooltip:AddLine("The cost of coal is not included.", 0.6, 0.6, 0.6) end
    end
    for _, other in ipairs(Smeltable()) do
        if other.smelt ~= smelt then
            for id in pairs(smelt.ore) do
                if other.smelt.ore[id] then
                    GameTooltip:AddLine("Uses the same ore as " .. ItemName(other.smelt.bar), 1, 0.5, 0.25)
                    break
                end
            end
        end
    end
    GameTooltip:Show()
end

local function StartDrag()
    if not db.locked then ui:StartMoving() end
end

local function StopDrag()
    ui:StopMovingOrSizing()
    local point, _, rel, x, y = ui:GetPoint()
    db.pos = { point, rel, x, y }
end

local function MakeDraggable(f)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", StartDrag)
    f:SetScript("OnDragStop", StopDrag)
end

local function ItemFrame(parent, w, h, iconSize)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(w, h)
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetSize(iconSize - 2, iconSize - 2)
    local edge = f:CreateTexture(nil, "BORDER")
    edge:SetPoint("TOPLEFT", f.icon, -1, 1)
    edge:SetPoint("BOTTOMRIGHT", f.icon, 1, -1)
    edge:SetColorTexture(0, 0, 0, 1)
    f.icon:SetTexCoord(CROP, 1 - CROP, CROP, 1 - CROP)
    MakeDraggable(f)
    f:SetScript("OnEnter", ItemTooltip)
    f:SetScript("OnMouseUp", function(self, button)
        if button == "RightButton" and self.id then
            ns.TogglePin(self.id)
            GameTooltip:Hide()
        end
    end)
    f:SetScript("OnLeave", GameTooltip_Hide)
    return f
end

local function HeaderButton(parent, text, tip, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(16, 16)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.text:SetPoint("CENTER")
    b.text:SetText(text)
    b.tip = tip
    b:SetScript("OnClick", onClick)
    b:SetScript("OnEnter", function(self)
        self.text:SetTextColor(1, 1, 1)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(type(self.tip) == "function" and self.tip() or self.tip)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function(self)
        self.text:SetTextColor(1, 0.82, 0)
        GameTooltip:Hide()
    end)
    return b
end

local function SortedOthers()
    local list = {}
    for id in pairs(session.items) do
        if not ns.IsPinned(id) then list[#list + 1] = id end
    end
    table.sort(list, function(a, b)
        local ra, rb = ns.RANK[a] or 0, ns.RANK[b] or 0   -- unlisted items first: they are new
        if ra ~= rb then return ra < rb end
        return a < b
    end)
    return list
end

local function RefreshHeader()
    local running = session.state == "running"
    ui.time:SetText(Clock(session.elapsed + (session.away or 0)))
    if running then ui.time:SetTextColor(0.4, 1, 0.4) else ui.time:SetTextColor(0.7, 0.7, 0.7) end
    ui.pause.text:SetText(running and "II" or ">")
end

local function RefreshMining()
    local median = Medians()
    for i in ipairs(db.pinned) do
        local tile = ui.tiles[i]
        local n = session.items[tile.id] or 0
        tile.icon:SetTexture(GetIcon(tile.id) or PICKAXE)
        tile.icon:SetDesaturated(n == 0)
        tile.count:SetText(n)
        tile.count:SetAlpha(n == 0 and 0.4 or 1)
        tile.rate:SetText(("%.0f/h"):format(PerHour(n)))
        SetArrow(tile.arrow, PerHour(n), median.items[tile.id])
    end

    local others = SortedOthers()
    for i, cell in ipairs(ui.cells) do
        local id = i <= ui.cellsUsed and others[i] or nil
        cell.id = id
        cell:SetShown(id ~= nil)
        if id then
            cell.icon:SetTexture(GetIcon(id) or PICKAXE)
            cell.count:SetText(session.items[id])
        end
    end
    ui.empty:SetShown(#others == 0)

    local nodeRate = PerHour(session.nodeCount)
    ui.nodes:SetText(("%d nodes  |cff999999%.0f/h|r"):format(session.nodeCount, nodeRate))
    SetArrow(ui.nodesArrow, nodeRate, median.nodes)

    local profit, unpriced = Profit(session.items)
    if profit == 0 and unpriced > 0 then
        ui.profit:SetText("|cff999999No AH prices: scan with Auctionator|r")
        ui.hourly:SetText("")
        ui.profitArrow:Hide()
    else
        local rate = PerHour(profit)
        ui.profit:SetText("~Profit " .. Money(profit))
        ui.hourly:SetText("~Hourly " .. Money(rate))
        SetArrow(ui.profitArrow, rate, median.profit)
    end
end

local function RefreshSmelting(list)
    ui.offset = math.max(0, math.min(ui.offset, #list - SMELT_ROWS))
    for i, row in ipairs(ui.rows) do
        local entry = list[i + ui.offset]
        row.entry = entry
        row:SetShown(entry ~= nil)
        if entry then
            row.icon:SetTexture(GetIcon(entry.smelt.bar) or PICKAXE)
            row.icon:SetDesaturated(entry.tooLow)
            row.name:SetText(("%dx %s"):format(entry.bars, ItemName(entry.smelt.bar)))
            if entry.tooLow then
                row.info:SetText(("|cffff4040needs %d|r"):format(entry.smelt.skill))
            elseif not entry.gain then
                row.info:SetText("|cff999999no price|r")
            elseif entry.gain >= 0 then
                row.info:SetText("|cff40ff40+|r" .. Money(entry.gain))
            else
                row.info:SetText("|cffff4040-|r" .. Money(-entry.gain))
            end
        end
    end
    ui.noSmelt:SetShown(#list == 0)

    if #list > SMELT_ROWS then
        ui.smeltInfo:SetText(("%d-%d of %d  |cff999999scroll for more|r"):format(
            ui.offset + 1, ui.offset + SMELT_ROWS, #list))
    else
        ui.smeltInfo:SetText("|cff999999+/- compared to selling the ore|r")
    end
    ui.smeltGain:SetText("~Best smelting gain " .. Money(BestGain(list)))
end

local function Refresh()
    if not ui or not ui:IsShown() then return end
    local smelting = db.tab == "smelting"
    ui.mining:SetShown(not smelting)
    ui.smelting:SetShown(smelting)
    for name, tab in pairs(ui.tabs) do
        local active = name == (smelting and "smelting" or "mining")
        tab.bg:SetColorTexture(1, 0.6, 0.2, active and 0.35 or 0.08)
        tab.text:SetTextColor(1, active and 1 or 0.82, active and 1 or 0)
    end
    RefreshHeader()
    local list = Smeltable()
    ui.tabs.smelting.text:SetText(#list > 0 and ("Smelting (%d)"):format(#list) or "Smelting")
    if smelting then RefreshSmelting(list) else RefreshMining() end
end

-- Two big tiles to a row; an odd last one gets the full width. More than two rows make
-- the frame taller, fewer leave their space to the small icons.
local function LayoutMining()
    local count = #db.pinned
    for i, tile in ipairs(ui.tiles) do
        tile.id = db.pinned[i]
        tile:SetShown(i <= count)
        tile:SetWidth(i == count and i % 2 == 1 and TILE_W * 2 + PAD or TILE_W)
    end
    local rows = math.ceil(count / 2)
    local top = rows * (TILE_H + PAD)
    local smallRows = 2 + math.floor(math.max(0, 2 - rows) * (TILE_H + PAD) / (SMALL + 2))
    ui.cellsUsed = COLS * smallRows
    local gap = (WIDTH - PAD * 2 - COLS * SMALL) / (COLS - 1)
    for i, cell in ipairs(ui.cells) do
        local col, row = (i - 1) % COLS, math.floor((i - 1) / COLS)
        cell:ClearAllPoints()
        cell:SetPoint("TOPLEFT", PAD + col * (SMALL + gap), -top - row * (SMALL + 2))
    end
    ui.empty:ClearAllPoints()
    ui.empty:SetPoint("TOP", 0, -top - 22)
    ui:SetHeight(HEIGHT + math.max(0, rows - 2) * (TILE_H + PAD))
end

function ns.Pinned() return db.pinned end

function ns.IsPinned(id)
    for i, pinned in ipairs(db.pinned) do
        if pinned == id then return i end
    end
end

local function PinsChanged()
    medians = nil
    LayoutMining()
    Refresh()
    ns.RefreshSettings()
    ns.LayoutReport()
end

function ns.TogglePin(id)
    local index = ns.IsPinned(id)
    if index then
        table.remove(db.pinned, index)
    elseif #db.pinned >= ns.MAX_PINNED then
        Print(("There is room for %d items at the top. Remove one first."):format(ns.MAX_PINNED))
        return
    else
        db.pinned[#db.pinned + 1] = id
    end
    PinsChanged()
end

function ns.ResetPins()
    db.pinned = {}
    for i, id in ipairs(ns.DEFAULT_PINS) do db.pinned[i] = id end
    PinsChanged()
end

local function FooterTooltip(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Mining session")
    local names = {}
    for name in pairs(session.nodes) do names[#names + 1] = name end
    table.sort(names, function(a, b)
        if session.nodes[a] ~= session.nodes[b] then return session.nodes[a] > session.nodes[b] end
        return a < b
    end)
    if #names == 0 then GameTooltip:AddLine("No nodes mined yet.", 0.7, 0.7, 0.7) end
    for _, name in ipairs(names) do
        GameTooltip:AddDoubleLine(name, session.nodes[name], 1, 1, 1, 1, 0.6, 0.2)
    end
    GameTooltip:AddLine(" ")
    Row("Mining time (used for hourly rates)", Clock(session.elapsed))
    local median = Medians()
    if median.nodes then
        Row(("Median of %d sessions"):format(#db.history), ("%.0f nodes/h"):format(median.nodes))
        Row("Median ~profit", Money(median.profit) .. "/h")
    else
        GameTooltip:AddLine("Arrows appear once a session of 5 minutes or more is saved.", 0.6, 0.6, 0.6, true)
    end
    local _, unpriced = Profit(session.items)
    if unpriced > 0 then
        GameTooltip:AddLine(("%d item(s) have no scanned AH price and are not in the profit."):format(unpriced), 1, 0.5, 0.25, true)
    end
    GameTooltip:AddLine("~Profit: Auctionator prices minus the AH cut, deposits not included.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
end

local function TogglePause()
    if session.state == "running" then
        session.state = "paused"
    else
        session.state = "running"
        session.idle = 0
    end
    Refresh()
end

-- Only characters with Mining get the frame, whatever the show/hide setting says.
local function UpdateVisibility()
    local shown = not db.hidden and HasMining()
    if shown ~= ui:IsShown() then ui:SetShown(shown) end
    Refresh()
end

local function SetShown(shown)
    db.hidden = not shown
    UpdateVisibility()
    ns.RefreshSettings()
end

local function ApplyPosition()
    local p = db.pos
    ui:SetScale(db.scale or 1)
    ui:ClearAllPoints()
    if p then
        ui:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        ui:SetPoint("CENTER", UIParent, "CENTER", 300, 0)
    end
end

-- Offsets are in the frame's own scale, so the top left corner is re-anchored to stay put.
local function Rescale(scale)
    local old = ui:GetScale()
    local left, top = ui:GetLeft() * old, ui:GetTop() * old
    scale = math.min(MAX_SCALE, math.max(MIN_SCALE, scale))
    db.scale = scale
    db.pos = { "TOPLEFT", "BOTTOMLEFT", left / scale, top / scale }
    ApplyPosition()
    ns.RefreshSettings()
end

local function CreateGrip()
    local grip = CreateFrame("Button", nil, ui)
    grip:SetSize(14, 14)
    grip:SetPoint("BOTTOMRIGHT", -1, 1)
    grip:SetFrameLevel(ui:GetFrameLevel() + 10)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")

    local function Stop() grip:SetScript("OnUpdate", nil) end
    grip:SetScript("OnMouseDown", function()
        local unit = UIParent:GetEffectiveScale()
        local startX, startY = GetCursorPosition()
        local startScale = ui:GetScale()
        grip:SetScript("OnUpdate", function()
            local x, y = GetCursorPosition()
            local dx, dy = (x - startX) / unit / WIDTH, (startY - y) / unit / HEIGHT
            Rescale(startScale + (dx + dy) / 2)
        end)
    end)
    grip:SetScript("OnMouseUp", Stop)
    grip:SetScript("OnHide", Stop)
    return grip
end

local function ApplyLock()
    ui.grip:SetShown(not db.locked)
    ui.lock:SetNormalTexture(db.locked and "Interface\\Buttons\\LockButton-Locked-Up"
        or "Interface\\Buttons\\LockButton-Unlocked-Up")
end

local function ToggleLock()
    db.locked = not db.locked
    ApplyLock()
    ns.RefreshSettings()
end

StaticPopupDialogs["KRAMP_RESET"] = {
    text = "Start a new mining session? The current one is saved to your history if it lasted 5 minutes or more.",
    button1 = YES,
    button2 = NO,
    OnAccept = function() NewSession(); Refresh() end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

local TAB_W = (WIDTH - PAD * 4 - TAB_H * 2 - 2) / 2   -- leaves room for the two buttons

local function CreateTab(name, label, x)
    local tab = CreateFrame("Button", nil, ui)
    tab:SetSize(TAB_W, TAB_H)
    tab:SetPoint("TOPLEFT", x, -TAB_Y)
    tab.bg = Background(tab, 1, 0.6, 0.2, 0.08)
    tab.text = tab:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    tab.text:SetPoint("CENTER")
    tab.text:SetText(label)
    tab:SetScript("OnClick", function()
        db.tab = name
        Refresh()
    end)
    ui.tabs[name] = tab
end

-- Tab content, from below the tabs to the bottom of the frame.
local function CreatePage()
    local page = CreateFrame("Frame", nil, ui)
    page:SetPoint("TOPLEFT", 0, -(TAB_Y + TAB_H + PAD))
    page:SetPoint("BOTTOMRIGHT")
    return page
end

local function BuildSmelting()
    local page = CreatePage()
    ui.smelting, ui.rows, ui.offset = page, {}, 0
    MakeDraggable(page)
    page:EnableMouseWheel(true)
    page:SetScript("OnMouseWheel", function(_, delta)
        ui.offset = ui.offset - delta   -- clamped on refresh
        Refresh()
    end)
    for i = 1, SMELT_ROWS do
        local row = ItemFrame(page, WIDTH - PAD * 2, SMELT_H - 2, SMELT_H - 3)
        row:SetPoint("TOPLEFT", PAD, -(i - 1) * SMELT_H)
        Background(row, 1, 0.6, 0.2, 0.08)
        row.icon:SetPoint("LEFT", 1, 0)
        row.info = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.info:SetPoint("RIGHT", -4, 0)
        row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.name:SetPoint("LEFT", row.icon, "RIGHT", 5, 0)
        row.name:SetPoint("RIGHT", row.info, "LEFT", -4, 0)
        row.name:SetJustifyH("LEFT")
        row.name:SetWordWrap(false)
        row:SetScript("OnEnter", SmeltTooltip)
        row:Hide()
        ui.rows[i] = row
    end
    ui.noSmelt = page:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    ui.noSmelt:SetPoint("TOP", 0, -60)
    ui.noSmelt:SetText("Nothing to smelt from this session yet")
    ui.smeltInfo = page:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ui.smeltInfo:SetPoint("BOTTOMLEFT", PAD, 20)
    ui.smeltGain = page:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ui.smeltGain:SetPoint("BOTTOMLEFT", PAD, 5)
end

local function BuildUI()
    ui = CreateFrame("Frame", "KrampFrame", UIParent)
    ui:SetSize(WIDTH, HEIGHT)
    ui:SetMovable(true)
    ui:SetClampedToScreen(true)
    MakeDraggable(ui)
    Background(ui, 0.05, 0.05, 0.06, 0.88)

    local icon = ui:CreateTexture(nil, "ARTWORK")
    icon:SetSize(16, 16)
    icon:SetPoint("TOPLEFT", PAD, -4)
    icon:SetTexture(PICKAXE)
    icon:SetTexCoord(CROP, 1 - CROP, CROP, 1 - CROP)

    local title = ui:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    title:SetPoint("LEFT", icon, "RIGHT", 4, 0)
    title:SetText("Kramp")
    title:SetTextColor(1, 0.6, 0.2)

    local close = HeaderButton(ui, "x", "Hide (type /kramp to bring it back)", function() SetShown(false) end)
    close:SetPoint("TOPRIGHT", -PAD, -4)
    local reset = HeaderButton(ui, "", "New session", function() StaticPopup_Show("KRAMP_RESET") end)
    reset:SetNormalTexture("Interface\\Buttons\\UI-RefreshButton")
    reset:SetPoint("RIGHT", close, "LEFT")
    ui.pause = HeaderButton(ui, "II", function()
        if session.state == "running" then return "Pause" end
        if session.state == "paused" then return "Resume" end
        return "Start (or just mine a node)"
    end, TogglePause)
    ui.pause:SetPoint("RIGHT", reset, "LEFT")
    ui.lock = HeaderButton(ui, "", function()
        return db.locked and "Unlock moving and resizing" or "Lock moving and resizing"
    end, ToggleLock)
    ui.lock:SetSize(18, 18)
    ui.lock:SetPoint("RIGHT", ui.pause, "LEFT")

    ui.time = ui:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ui.time:SetPoint("RIGHT", ui.lock, "LEFT", -3, 0)

    ui.tabs = {}
    CreateTab("mining", "Mining", PAD)
    CreateTab("smelting", "Smelting", PAD * 2 + TAB_W)
    local report = HeaderButton(ui, "", "Report: all sessions", function() ns.ToggleReport() end)
    report:SetSize(TAB_H, TAB_H)
    report:SetPoint("TOPRIGHT", -PAD, -TAB_Y)
    report:SetNormalTexture("Interface\\Buttons\\UI-GuildButton-PublicNote-Up")
    local pick = HeaderButton(ui, "", "Settings and top items", function() ns.ToggleSettings() end)
    pick:SetSize(TAB_H, TAB_H)
    pick:SetPoint("RIGHT", report, "LEFT", -2, 0)
    pick:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton")
    BuildSmelting()
    local page = CreatePage()
    ui.mining = page

    -- The chosen materials, big
    ui.tiles = {}
    for i = 1, ns.MAX_PINNED do
        local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
        local t = ItemFrame(page, TILE_W, TILE_H, 34)
        t:SetPoint("TOPLEFT", PAD + col * (TILE_W + PAD), -row * (TILE_H + PAD))
        Background(t, 1, 0.6, 0.2, 0.12)
        t.icon:SetPoint("LEFT", 5, 0)
        t.count = t:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
        t.count:SetPoint("TOPLEFT", t.icon, "TOPRIGHT", 6, -1)
        t.rate = t:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        t.rate:SetPoint("BOTTOMLEFT", t.icon, "BOTTOMRIGHT", 6, 2)
        t.arrow = CreateArrow(t)
        t.arrow:SetPoint("RIGHT", -5, 0)
        ui.tiles[i] = t
    end

    -- Everything else, small
    ui.cells = {}
    for i = 1, COLS * ROWS do
        local c = ItemFrame(page, SMALL, SMALL, SMALL)
        c.icon:SetPoint("CENTER")
        c.count = c:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
        c.count:SetPoint("BOTTOMRIGHT", -1, 1)
        c:Hide()
        ui.cells[i] = c
    end
    ui.empty = page:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    ui.empty:SetText("Other ores, stones and gems")

    local footer = CreateFrame("Frame", nil, page)
    footer:SetPoint("BOTTOMLEFT")
    footer:SetPoint("BOTTOMRIGHT")
    footer:SetHeight(FOOTER_H)
    MakeDraggable(footer)
    footer:SetScript("OnEnter", FooterTooltip)
    footer:SetScript("OnLeave", GameTooltip_Hide)
    ui.nodes = footer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ui.nodes:SetPoint("TOPLEFT", PAD, -3)
    ui.nodesArrow = CreateArrow(footer)
    ui.nodesArrow:SetPoint("LEFT", ui.nodes, "RIGHT", 4, 0)
    ui.profit = footer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ui.profit:SetPoint("BOTTOMLEFT", PAD, 5)
    ui.hourly = footer:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ui.hourly:SetPoint("BOTTOMLEFT", WIDTH / 2 - 8, 5)
    ui.profitArrow = CreateArrow(footer)
    ui.profitArrow:SetPoint("LEFT", ui.hourly, "RIGHT", 4, 0)

    LayoutMining()
    ui.grip = CreateGrip()
    ApplyLock()
    ApplyPosition()
    UpdateVisibility()
end

-------------------------------------------------------------------------------
-- Loot
-------------------------------------------------------------------------------
local function AddItem(id, quantity)
    if not Activity() then return end
    session.items[id] = (session.items[id] or 0) + quantity
    local items = ZoneShare(Zone()).items
    items[id] = (items[id] or 0) + quantity
    Refresh()
end

local function LinkID(link)
    if not link or issecret(link) then return end
    return tonumber(link:match("item:(%d+)"))
end

-- Records what a node holds; items are counted as their slots are looted.
-- Fires again for the same loot on some clients, so it only ever rebuilds.
local function ScanLoot()
    local slots, guid, hasOre, anySource = {}, nil, false, false
    for slot = 1, GetNumLootItems() do
        local source = GetLootSourceInfo(slot)
        anySource = anySource or source ~= nil
        if source and not issecret(source) and source:find("^GameObject") then
            local id = LinkID(GetLootSlotLink(slot))
            local _, _, quantity = GetLootSlotInfo(slot)
            if id and quantity and not issecret(quantity) then
                guid = guid or source
                slots[slot] = { id, math.max(quantity, 1) }
                hasOre = hasOre or ns.NODE_ITEMS[id]
            end
        end
    end

    if not guid then
        -- With fast auto-loot a rescan can find the slots already empty; keep what is
        -- still waiting for its LOOT_SLOT_CLEARED. Only other loot replaces it.
        if anySource then wipe(pending) end
        return
    end

    local now = GetTime()
    local fromCast = now - lastCast <= CAST_WINDOW
    if not (nodeSeen[guid] or fromCast or hasOre) then
        wipe(pending)      -- a chest or other object
        return
    end

    if Expired() then NewSession() end
    if guid ~= pendingGUID then wipe(pending) end
    pendingGUID = guid
    for slot, item in pairs(slots) do pending[slot] = item end
    lastNodeLoot = now
    if not nodeSeen[guid] then
        nodeSeen[guid] = true
        if Activity() then
            local name = fromCast and lastTarget or "Other node"
            session.nodeCount = session.nodeCount + 1
            if not session.nodes[name] then medians = nil end   -- more sessions to compare with
            session.nodes[name] = (session.nodes[name] or 0) + 1
            local share = ZoneShare(Zone())
            share.nodeCount = share.nodeCount + 1
            share.nodes[name] = (share.nodes[name] or 0) + 1
        end
        lastCast, lastTarget = -math.huge, nil
        Refresh()
    end
end

local handlers = {}

function handlers.UNIT_SPELLCAST_SENT(_, target, _, spellID)
    if not spellID or issecret(spellID) then return end
    if spellID == MINING_SPELL or GetSpellName(spellID) == GetSpellName(MINING_SPELL) then
        lastCast = GetTime()
        lastTarget = target and not issecret(target) and target ~= "" and target or nil
    end
end

handlers.LOOT_READY = ScanLoot
handlers.LOOT_OPENED = ScanLoot

function handlers.LOOT_SLOT_CLEARED(slot)
    local item = pending[slot]
    if not item then return end
    pending[slot] = nil
    lastNodeLoot = GetTime()
    AddItem(item[1], item[2])
end

-- Bonus items can be put straight in the bags ("You receive item") without a loot slot.
function handlers.CHAT_MSG_LOOT(msg)
    if not msg or issecret(msg) or GetTime() - lastNodeLoot > PUSH_WINDOW then return end
    local prefix = LOOT_ITEM_PUSHED_SELF and LOOT_ITEM_PUSHED_SELF:match("^(.-)%%s")
    if not prefix or prefix == "" or msg:sub(1, #prefix) ~= prefix then return end
    local id = LinkID(msg)
    if id then AddItem(id, tonumber(msg:match("|h|?r?x(%d+)")) or 1) end
end

-------------------------------------------------------------------------------
-- Commands
-------------------------------------------------------------------------------
function Kramp_OnCompartmentClick()
    if not ui then return end
    if not HasMining() then
        Print("This character does not have Mining.")
        return
    end
    SetShown(not ui:IsShown())
end

SLASH_KRAMP1 = "/kramp"
SlashCmdList.KRAMP = function(input)
    local cmd, arg = (input or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
    if cmd == "" or cmd == "items" then
        ns.ToggleSettings()
    elseif cmd == "toggle" then
        Kramp_OnCompartmentClick()
    elseif cmd == "reset" then
        StaticPopup_Show("KRAMP_RESET")
    elseif cmd == "report" then
        ns.ToggleReport()
    elseif cmd == "zones" then
        ns.ToggleReport("zones")
    elseif cmd == "pause" then
        TogglePause()
    elseif cmd == "lock" then
        ToggleLock()
        Print(db.locked and "Frame locked." or "Frame unlocked.")
    elseif cmd == "scale" and tonumber(arg) then
        Rescale(tonumber(arg))
    elseif cmd == "center" then
        ns.Center()
    else
        Print("/kramp (settings), toggle, report, zones, reset, pause, lock, scale 0.5-2.5, center")
    end
end

-- For Settings.lua
ns.HasMining, ns.SetShown, ns.ToggleLock, ns.Rescale = HasMining, SetShown, ToggleLock, Rescale
function ns.IsHidden() return db.hidden end
function ns.IsLocked() return db.locked end
function ns.Scale() return db.scale or 1 end
function ns.Center()
    db.pos = nil
    ApplyPosition()
end

-- For Report.lua
ns.Clock, ns.Money, ns.PerHour, ns.Profit, ns.Median = Clock, Money, PerHour, Profit, Median
ns.ItemName, ns.GetIcon, ns.Background, ns.HeaderButton = ItemName, GetIcon, Background, HeaderButton
ns.PICKAXE, ns.CROP = PICKAXE, CROP
function ns.CurrentSession() return session end
function ns.History() return db.history end

-------------------------------------------------------------------------------
-- Startup
-------------------------------------------------------------------------------
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(self, event, ...)
    if event ~= "PLAYER_LOGIN" then return handlers[event](...) end

    KrampDB = KrampDB or {}
    db = KrampDB
    db.history = db.history or {}
    db.pinned = db.pinned or { unpack(ns.DEFAULT_PINS) }
    if KrampSession and KrampSession.items then session = KrampSession else NewSession() end
    session.zones, session.gap = session.zones or {}, session.gap or {}   -- sessions from before 1.5
    if Expired() then NewSession() end

    -- Asks the server for uncached items; the ticker below shows them once they arrive.
    for _, id in ipairs(db.pinned) do GetInfo(id) end
    for _, smelt in ipairs(ns.SMELTS) do GetInfo(smelt.bar) end
    BuildUI()
    Refresh()

    self:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player")
    for name in pairs(handlers) do
        if name ~= "UNIT_SPELLCAST_SENT" then self:RegisterEvent(name) end
    end

    local api = Auctionator and Auctionator.API and Auctionator.API.v1
    if api and api.RegisterForDBUpdate then
        pcall(api.RegisterForDBUpdate, ADDON, function()
            medians = nil
            Refresh()
        end)
    end

    local last = GetTime()
    C_Timer.NewTicker(1, function()
        local now = GetTime()
        Tick(now - last)
        last = now
        ns.RefreshReport()
        UpdateVisibility()   -- professions load after login and can be learned or dropped
    end)
end)
