-- Claude Snapshot: dumps character info to SavedVariables (written on /reload or logout)
ClaudeSnapshotDB = ClaudeSnapshotDB or {}

local GetItemInfo = GetItemInfo or (C_Item and C_Item.GetItemInfo)
local GetItemStats = (C_Item and C_Item.GetItemStats) or GetItemStats

local function itemData(link, count)
  if not link then return nil end
  local d = { link = link, name = link:match("%[(.-)%]"), count = (count and count > 1) and count or nil }
  if GetItemInfo then
    local name, _, quality, ilvl, reqLevel, itype, isub, _, equipLoc, _, sellPrice, _, _, bindType = GetItemInfo(link)
    d.name = name or d.name
    d.quality, d.ilvl, d.req, d.type, d.subtype = quality, ilvl, reqLevel, itype, isub
    d.slot = (equipLoc and equipLoc ~= "") and equipLoc or nil
    d.sell, d.bind = sellPrice, bindType
    if GetItemStats and d.slot then
      local ok, stats = pcall(GetItemStats, link)
      if ok and stats and next(stats) then d.stats = stats end
    end
  end
  return d
end

local sections = {}

sections.character = function(db)
  db.name, db.realm = UnitName("player"), GetRealmName()
  db.level, db.class, db.race = UnitLevel("player"), UnitClass("player"), UnitRace("player")
  db.gold = GetMoney() / 10000
  db.zone = GetRealZoneText and GetRealZoneText()
  db.health, db.mana = UnitHealthMax("player"), UnitPowerMax("player")
  db.stats = {}
  for i, s in ipairs({"Strength","Agility","Stamina","Intellect","Spirit"}) do
    local _, eff = UnitStat("player", i); db.stats[s] = eff
  end
end

sections.equipped = function(db)
  db.equipped = {}
  local slots = {"Head","Neck","Shoulder","Shirt","Chest","Waist","Legs","Feet","Wrist","Hands",
    "Finger0","Finger1","Trinket0","Trinket1","Back","MainHand","SecondaryHand","Ranged","Tabard"}
  for _, s in ipairs(slots) do
    local ok, id = pcall(GetInventorySlotInfo, s .. "Slot")
    local link = ok and id and GetInventoryItemLink("player", id)
    if link then db.equipped[s] = itemData(link) end
  end
end

local bankOpen = false

local function readBags(list, bagIDs)
  local numSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  for _, bag in ipairs(bagIDs) do
    local okN, nSlots = pcall(numSlots, bag)
    for slot = 1, ((okN and nSlots) or 0) do
      local link, count
      if C_Container and C_Container.GetContainerItemInfo then
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info then link, count = info.hyperlink, info.stackCount end
      else
        local _, c, _, _, _, _, l = GetContainerItemInfo(bag, slot)
        link, count = l, c
      end
      local d = itemData(link, count)
      if d then d.bag, d.bagSlot = bag, slot; table.insert(list, d) end
    end
  end
end

sections.bags = function(db)
  db.bags = {}
  readBags(db.bags, {0, 1, 2, 3, 4})
end

-- bank can only be read while the bank window is open; otherwise keep the last bank read
sections.bank = function(db)
  if bankOpen then
    db.bank = {}
    readBags(db.bank, {-1, 5, 6, 7, 8, 9, 10, 11, 12})
    db.bankTime = db.time
  else
    local old = type(ClaudeSnapshotDB) == "table" and ClaudeSnapshotDB[UnitName("player") or "?"]
    if type(old) == "table" then db.bank, db.bankTime = old.bank, old.bankTime end
  end
end

sections.skills = function(db)
  db.skills = {}
  if GetNumSkillLines and GetSkillLineInfo then
    for i = 1, GetNumSkillLines() do
      local name, header, _, rank, _, _, max = GetSkillLineInfo(i)
      if name and not header then db.skills[name] = rank .. "/" .. max end
    end
  elseif GetProfessions and GetProfessionInfo then
    for _, idx in pairs({GetProfessions()}) do
      local name, _, rank, max = GetProfessionInfo(idx)
      if name then db.skills[name] = rank .. "/" .. max end
    end
  end
end

sections.talents = function(db)
  db.talents = {}
  db.talentApi = {
    GetNumTalentTabs = type(GetNumTalentTabs), GetTalentTabInfo = type(GetTalentTabInfo),
    GetNumTalents = type(GetNumTalents), GetTalentInfo = type(GetTalentInfo),
    C_ClassTalents = type(C_ClassTalents), C_Traits = type(C_Traits),
    C_SpecializationInfo = type(C_SpecializationInfo), UnitCharacterPoints = type(UnitCharacterPoints),
  }
  if UnitCharacterPoints then
    local ok, free = pcall(UnitCharacterPoints, "player")
    if ok then db.talentPointsFree = free end
  end
  -- Classic-style talent trees
  if GetNumTalentTabs and GetNumTalentTabs() > 0 then
    for t = 1, GetNumTalentTabs() do
      local tab = { talents = {} }
      local r = { GetTalentTabInfo(t) }
      for _, v in ipairs(r) do
        if type(v) == "string" and not tab.name then tab.name = v end
        if type(v) == "number" then tab.spentGuess = v end
      end
      local n = GetNumTalents and GetNumTalents(t) or 0
      local spent = 0
      for i = 1, n do
        local name, _, tier, column, rank, maxRank = GetTalentInfo(t, i)
        if name and rank and rank > 0 then
          table.insert(tab.talents, name .. " " .. rank .. "/" .. (maxRank or "?"))
          spent = spent + rank
        end
      end
      tab.spent = spent
      db.talents[tab.name or tostring(t)] = tab
    end
  -- Modern talent trees (loadout system)
  elseif C_ClassTalents and C_Traits and C_ClassTalents.GetActiveConfigID then
    local configID = C_ClassTalents.GetActiveConfigID()
    local info = configID and C_Traits.GetConfigInfo(configID)
    local treeID = info and info.treeIDs and info.treeIDs[1]
    if treeID then
      for _, nodeID in ipairs(C_Traits.GetTreeNodes(treeID)) do
        local node = C_Traits.GetNodeInfo(configID, nodeID)
        if node and node.activeRank and node.activeRank > 0 and node.activeEntry then
          local entry = C_Traits.GetEntryInfo(configID, node.activeEntry.entryID)
          local def = entry and entry.definitionID and C_Traits.GetDefinitionInfo(entry.definitionID)
          local spellName = def and def.spellID and ((C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(def.spellID)) or (GetSpellInfo and GetSpellInfo(def.spellID)))
          table.insert(db.talents, (spellName or ("node " .. nodeID)) .. " " .. node.activeRank .. "/" .. (node.maxRanks or "?"))
        end
      end
    end
  end
end

sections.quests = function(db)
  db.quests = {}
  if GetQuestLogTitle then
    for i = 1, (GetNumQuestLogEntries and GetNumQuestLogEntries() or 40) do
      local title, level, _, isHeader, _, complete = GetQuestLogTitle(i)
      if title and not isHeader then
        table.insert(db.quests, { title = title, level = level, done = (complete == 1) or nil })
      end
    end
  elseif C_QuestLog and C_QuestLog.GetInfo then
    for i = 1, (C_QuestLog.GetNumQuestLogEntries() or 0) do
      local q = C_QuestLog.GetInfo(i)
      if q and not q.isHeader then
        local done = C_QuestLog.IsComplete and q.questID and C_QuestLog.IsComplete(q.questID) or nil
        table.insert(db.quests, { title = q.title, level = q.level, done = done or nil })
      end
    end
  end
end

local order = {"character","equipped","bags","bank","skills","talents","quests"}

local function snap()
  local db = { time = date("%Y-%m-%d %H:%M:%S"), errors = {} }
  for _, k in ipairs(order) do
    local ok, err = pcall(sections[k], db)
    if not ok then db.errors[k] = tostring(err) end
  end
  -- ignore empty reads (game not fully loaded / logging out)
  if not db.health or db.health == 0 then return db, false end
  -- keep one entry per character (account-wide file)
  if type(ClaudeSnapshotDB) ~= "table" or ClaudeSnapshotDB.bags then ClaudeSnapshotDB = {} end
  for k, v in pairs(ClaudeSnapshotDB) do  -- drop old bad keys like "Name-"
    if type(v) == "table" and (v.health == 0 or k:sub(-1) == "-") then ClaudeSnapshotDB[k] = nil end
  end
  ClaudeSnapshotDB[db.name or "?"] = db
  return db, true
end

-- auto-snapshot shortly after login and when gear/bags change (never at logout)
local pending = false
local function queue(delay)
  if pending or not C_Timer then return end
  pending = true
  C_Timer.After(delay, function() pending = false; pcall(snap) end)
end
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
f:RegisterEvent("BAG_UPDATE_DELAYED")
f:RegisterEvent("PLAYER_LEVEL_UP")
f:RegisterEvent("BANKFRAME_OPENED")
f:RegisterEvent("BANKFRAME_CLOSED")
f:RegisterEvent("PLAYERBANKSLOTS_CHANGED")
f:SetScript("OnEvent", function(_, ev)
  if ev == "BANKFRAME_OPENED" then
    bankOpen = true
    if C_Timer then C_Timer.After(1, function() pcall(snap) end) else pcall(snap) end
    return
  elseif ev == "BANKFRAME_CLOSED" then
    pcall(snap)  -- final read while slots are still available
    bankOpen = false
    return
  end
  queue(ev == "PLAYER_ENTERING_WORLD" and 5 or 2)
end)

-- ===== Auction House recorder =====
-- Saves what you browse at the AH (account-wide, newest search wins per item) so Claude can pick upgrades.
local function ahStore()
  ClaudeSnapshotAH = type(ClaudeSnapshotAH) == "table" and ClaudeSnapshotAH or {}
  ClaudeSnapshotAH.items = ClaudeSnapshotAH.items or {}
  return ClaudeSnapshotAH
end

local function ahRecord(key, rec)
  local st = ahStore()
  rec.seen = date("%Y-%m-%d %H:%M")
  st.items[key] = rec
  st.updated = rec.seen
end

local recordListing  -- defined below

-- Modern AH (C_AuctionHouse): browse results give one row per item (+suffix) with the lowest price
local function ahModernBrowse()
  if not (C_AuctionHouse and C_AuctionHouse.GetBrowseResults) then return end
  for _, r in ipairs(C_AuctionHouse.GetBrowseResults() or {}) do
    local k = r.itemKey
    if k and k.itemID then
      local info = C_AuctionHouse.GetItemKeyInfo and C_AuctionHouse.GetItemKeyInfo(k)
      local name = info and info.itemName
      local _, _, quality, ilvl, req, itype, isub, _, equipLoc = GetItemInfo(k.itemID)
      local lvl = UnitLevel("player") or 60
      local q = (info and info.quality) or quality or 0
      if not equipLoc or equipLoc == "" or q < 2 or (req and (req > lvl + 3 or req < lvl - 12)) then
        -- skip non-gear and out-of-range items
      else
      ahRecord(k.itemID .. ":" .. (k.itemSuffix or 0), {
        name = name, itemID = k.itemID, suffix = k.itemSuffix, quality = (info and info.quality) or quality,
        ilvl = k.itemLevel or ilvl, req = req, type = itype, subtype = isub,
        slot = (equipLoc and equipLoc ~= "") and equipLoc or nil,
        minPrice = r.minPrice, qty = r.totalQuantity,
      })
      end
    end
  end
end

-- Modern AH: clicking into an item lists individual auctions, which carry full item links (stats)
local function ahModernItem(itemKey)
  if not (C_AuctionHouse and C_AuctionHouse.GetNumItemSearchResults and itemKey) then return end
  local n = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
  for i = 1, n do
    local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
    if r and r.itemLink then
      recordListing(r.itemLink, r.quantity, r.buyoutAmount or r.bidAmount, nil)
    end
  end
end

-- Keep only gear this character could use now or soon
local function wantGear(d, usable)
  if not d or not d.slot or d.slot == "INVTYPE_NON_EQUIP_IGNORE" or d.slot == "INVTYPE_TABARD" or d.slot == "INVTYPE_BODY" then return false end
  if (d.quality or 0) < 2 then return false end            -- green or better
  local lvl = UnitLevel("player") or 60
  if d.req and (d.req > lvl + 3 or d.req < lvl - 12) then return false end
  return usable ~= false
end

recordListing = function(link, count, buyout, usable)
  local d = itemData(link, count)
  if not wantGear(d, usable) then return end
  d.minPrice = buyout
  local key = (link:match("item:([%-%d:]+)") or link)
  local st = ahStore()
  local old = st.items[key]
  if old and old.minPrice and buyout and buyout >= old.minPrice then
    old.usableBy = old.usableBy or {}; old.usableBy[UnitName("player")] = true
    return
  end
  d.usableBy = (old and old.usableBy) or {}
  d.usableBy[UnitName("player")] = true
  ahRecord(key, d)
end

-- Retry stats for items that weren't cached yet
local function fillMissingStats(pass)
  local missing = 0
  for _, d in pairs(ahStore().items) do
    if d.link and not d.stats then
      local fresh = itemData(d.link)
      if fresh.stats then d.stats = fresh.stats; d.req = d.req or fresh.req; d.subtype = d.subtype or fresh.subtype
      else missing = missing + 1 end
    end
  end
  if missing > 0 and pass < 5 and C_Timer then C_Timer.After(3, function() fillMissingStats(pass + 1) end)
  elseif pass > 0 then print("|cff66ccffClaude Snapshot:|r AH scan done (" .. missing .. " items still without stats). /reload to save.") end
end

-- Full scan, modern AH: processed in small chunks per frame so the game doesn't freeze
local GetItemInfoInstant = GetItemInfoInstant or (C_Item and C_Item.GetItemInfoInstant)
local scanning = false
local function ahReplicate()
  if scanning then return end
  scanning = true
  local n = C_AuctionHouse.GetNumReplicateItems() or 0
  local st = ahStore()
  for k, d in pairs(st.items) do if not d.link then st.items[k] = nil end end  -- old browse-only rows
  st.lastScan = date("%Y-%m-%d %H:%M"); st.scannedBy = UnitName("player")
  local i, CHUNK = 0, 300
  local function step()
    local stop = math.min(i + CHUNK, n)
    for idx = i, stop - 1 do
      local _, _, count, quality, usable, _, _, _, _, buyout, _, _, _, _, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(idx)
      if usable ~= false and (quality or 0) >= 2 and buyout and buyout > 0 and itemID then
        local equipLoc = GetItemInfoInstant and select(4, GetItemInfoInstant(itemID))
        if equipLoc and equipLoc ~= "" then
          local link = C_AuctionHouse.GetReplicateItemLink(idx)
          if link then recordListing(link, count, buyout, usable) end
        end
      end
    end
    i = stop
    if i < n then C_Timer.After(0, step)
    else scanning = false; fillMissingStats(1) end
  end
  step()
end

-- Classic AH (QueryAuctionItems, incl. getAll scans)
local function ahClassicList()
  if not (GetNumAuctionItems and GetAuctionItemLink) then return end
  local n = GetNumAuctionItems("list") or 0
  for i = 1, n do
    local link = GetAuctionItemLink("list", i)
    if link then
      local _, _, count, _, canUse, _, _, _, _, buyout = GetAuctionItemInfo("list", i)
      if buyout and buyout > 0 then recordListing(link, count, buyout, canUse) end
    end
  end
end

local ah = CreateFrame("Frame")
for _, ev in ipairs({"ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_ITEM_LIST_UPDATE", "REPLICATE_ITEM_LIST_UPDATE", "PLAYER_LOGIN"}) do
  pcall(ah.RegisterEvent, ah, ev)
end
ah:SetScript("OnEvent", function(_, ev, arg1)
  if ev == "PLAYER_LOGIN" then
    -- drop stat-less browse rows saved by older versions (they bloat the file)
    if type(ClaudeSnapshotAH) == "table" and type(ClaudeSnapshotAH.items) == "table" then
      for k, d in pairs(ClaudeSnapshotAH.items) do if not d.link then ClaudeSnapshotAH.items[k] = nil end end
    end
  elseif ev == "REPLICATE_ITEM_LIST_UPDATE" then
    local ok, err = pcall(ahReplicate)
    if not ok then print("|cffff5555Claude Snapshot AH:|r " .. tostring(err)) end
  elseif ev == "AUCTION_ITEM_LIST_UPDATE" then pcall(ahClassicList)
  elseif ev == "ITEM_SEARCH_RESULTS_UPDATED" then pcall(ahModernItem, arg1)
  end
end)

local function startScan()
  if C_AuctionHouse and C_AuctionHouse.ReplicateItems then
    C_AuctionHouse.ReplicateItems()
    print("|cff66ccffClaude Snapshot:|r full AH scan requested. If no 'scan done' message within ~1 min, the 15-min cooldown is active (last scan: " .. tostring(ahStore().lastScan) .. ").")
  elseif QueryAuctionItems and CanSendAuctionQuery then
    local _, canAll = CanSendAuctionQuery()
    if canAll then
      QueryAuctionItems("", nil, nil, 0, false, 0, true)
      print("|cff66ccffClaude Snapshot:|r full AH scan started, give it ~30 seconds.")
    else
      print("|cffff5555Claude Snapshot:|r full scan is on cooldown (15 min). Try again later.")
    end
  else
    print("|cffff5555Claude Snapshot:|r this client has no full-scan API.")
  end
end

SLASH_CLAUDEAH1 = "/snapah"
SlashCmdList.CLAUDEAH = function(msg)
  msg = (msg or ""):lower()
  if msg == "clear" then ClaudeSnapshotAH = {}; print("|cff66ccffClaude Snapshot:|r AH records cleared."); return end
  if msg == "scan" then startScan(); return end
  local n = 0
  for _ in pairs(ahStore().items) do n = n + 1 end
  print("|cff66ccffClaude Snapshot:|r " .. n .. " AH items recorded. '/snapah scan' (AH open) scans everything; /reload to save.")
end

SLASH_CLAUDESNAP1 = "/snap"
SlashCmdList.CLAUDESNAP = function()
  local db, ok = snap()
  if not ok then print("|cffff5555Claude Snapshot:|r character data not ready yet, try again in a few seconds."); return end
  local n = db.bags and #db.bags or 0
  print("|cff66ccffClaude Snapshot:|r saved " .. (db.name or "?") .. " (" .. n .. " bag items). Type /reload to write it to disk.")
  for k, e in pairs(db.errors) do print("|cffff5555Claude Snapshot (" .. k .. "):|r " .. e) end
end
