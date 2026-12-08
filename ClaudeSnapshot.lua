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

SLASH_CLAUDESNAP1 = "/snap"
SlashCmdList.CLAUDESNAP = function()
  local db, ok = snap()
  if not ok then print("|cffff5555Claude Snapshot:|r character data not ready yet, try again in a few seconds."); return end
  local n = db.bags and #db.bags or 0
  print("|cff66ccffClaude Snapshot:|r saved " .. (db.name or "?") .. " (" .. n .. " bag items). Type /reload to write it to disk.")
  for k, e in pairs(db.errors) do print("|cffff5555Claude Snapshot (" .. k .. "):|r " .. e) end
end
