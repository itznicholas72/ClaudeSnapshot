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

sections.bags = function(db)
  db.bags = {}
  local numSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  for bag = 0, 4 do
    for slot = 1, (numSlots(bag) or 0) do
      local link, count
      if C_Container and C_Container.GetContainerItemInfo then
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info then link, count = info.hyperlink, info.stackCount end
      else
        local _, c, _, _, _, _, l = GetContainerItemInfo(bag, slot)
        link, count = l, c
      end
      local d = itemData(link, count)
      if d then d.bag, d.bagSlot = bag, slot; table.insert(db.bags, d) end
    end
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
  if GetNumTalentTabs and GetTalentTabInfo then
    for t = 1, GetNumTalentTabs() do
      local r = {GetTalentTabInfo(t)}
      local tabName, spent = nil, nil
      for _, v in ipairs(r) do
        if type(v) == "string" and not tabName then tabName = v end
        if type(v) == "number" then spent = v end
      end
      db.talents[tabName or tostring(t)] = spent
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

local order = {"character","equipped","bags","skills","talents","quests"}

local function snap()
  local db = { time = date("%Y-%m-%d %H:%M:%S"), errors = {} }
  for _, k in ipairs(order) do
    local ok, err = pcall(sections[k], db)
    if not ok then db.errors[k] = tostring(err) end
  end
  ClaudeSnapshotDB = db
  return db
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGOUT")
f:SetScript("OnEvent", function() pcall(snap) end)

SLASH_CLAUDESNAP1 = "/snap"
SlashCmdList.CLAUDESNAP = function()
  local db = snap()
  local n = db.bags and #db.bags or 0
  print("|cff66ccffClaude Snapshot:|r saved " .. n .. " bag items. Type /reload to write it to disk.")
  for k, e in pairs(db.errors) do print("|cffff5555Claude Snapshot (" .. k .. "):|r " .. e) end
end
