local ADDON, ns = ...

-- Dungeon quests from QuestieDB (LibQuestieDB, contract 2), grouped by dungeon, with what this character still
-- needs to do to have each one in the log. The route itself goes to Shortest Path Forever's public API.

local CONTRACT = 2
local OWNER = "DungeonQuestRoute"
local MAX_STOPS = 60
local CHAIN_DEPTH = 20

local lib, zone
ns.dungeons = nil -- list of { name, areas = {areaID=true}, entrance = {map,x,y}?, quests = {questID,...}, minLevel }
ns.state = "idle" -- idle | loading | ready | missing | failed

local function Print(msg)
	DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99Dungeon Quest Route:|r " .. tostring(msg))
end
ns.Print = Print

local function Table(value)
	return type(value) == "table" and value or nil
end

-- QuestieDB keeps most zone tables as Lua source ("return {...}"); dungeons is a real table.
local function Source(value)
	if type(value) == "table" then
		return value
	end
	local chunk = type(value) == "string" and loadstring(value)
	if not chunk then
		return nil
	end
	setfenv(chunk, {})
	local ok, result = pcall(chunk)
	return ok and type(result) == "table" and result or nil
end

---------------------------------------------------------------------------------------------------------------------
-- QuestieDB access
---------------------------------------------------------------------------------------------------------------------

local function Fit()
	local l = rawget(_G, "LibQuestieDB")
	if type(l) ~= "table" or type(l.RequireContract) ~= "function" then
		return false, "missing"
	end
	local ok, fits = pcall(l.RequireContract, CONTRACT)
	if not (ok and fits) then
		return false, "failed", "contract"
	end
	local support = l.Support
	if not (type(support) == "table" and type(support.Get) == "function") then
		return false, "failed", "no Support"
	end
	local ok2, zoneDB = pcall(support.Get, "ZoneDB")
	local private = ok2 and type(zoneDB) == "table" and Table(zoneDB.private)
	if not private then
		return false, "failed", "no ZoneDB"
	end
	local area, dungeons = Source(private.areaIdToUiMapId), Source(private.dungeons)
	if not (area and dungeons) then
		return false, "failed", "no zone or dungeon table"
	end
	if not (Table(l.Quest) and Table(l.Npc) and Table(l.Object)) then
		return false, "failed", "no Quest/Npc/Object entity"
	end
	lib = l
	zone = {
		area = area,
		areaOverride = Source(private.areaIdToUiMapIdOverride) or {},
		parent = Source(private.subZoneToParentZone) or {},
		parentOverride = Source(private.subZoneToParentZoneOverride) or {},
		dungeons = dungeons,
	}
	return true
end

-- uiMapID for a QuestieDB area (or its parent zone's)
local function MapFor(area)
	local map = zone.areaOverride[area] or zone.area[area]
	if map then
		return map
	end
	local parent = zone.parentOverride[area] or zone.parent[area]
	return parent and (zone.areaOverride[parent] or zone.area[parent]) or nil
end

local function Q(id, key)
	local ok, value = pcall(lib.Quest.Get, id, key)
	if ok then
		return value
	end
end
ns.Q = Q

-- Scans every quest once (a slice per frame) and files the ones whose zoneOrSort is a dungeon area.
local scanner
function ns.Load(onDone)
	if ns.state == "ready" then
		return onDone and onDone()
	end
	if ns.state == "loading" then
		ns.onLoaded = onDone or ns.onLoaded
		return
	end
	local ok, why, detail = Fit()
	if not ok then
		ns.state = why
		ns.failReason = detail
		return onDone and onDone()
	end
	ns.state = "loading"
	ns.onLoaded = onDone

	-- dungeons by name (Dire Maul and Stratholme have several entries); area -> dungeon
	local byName, byArea, list = {}, {}, {}
	for areaID, entry in pairs(zone.dungeons) do
		local name = type(entry) == "table" and entry[1]
		if type(name) == "string" then
			local d = byName[name]
			if not d then
				d = { name = name, areas = {}, quests = {} }
				byName[name] = d
				list[#list + 1] = d
			end
			d.areas[areaID] = true
			byArea[areaID] = d
			for _, alt in ipairs(Table(entry[2]) or {}) do
				d.areas[alt] = true
				byArea[alt] = d
			end
			local spot = Table(entry[4]) and entry[4][1]
			if not d.entrance and type(spot) == "table" then
				local map = MapFor(spot[1])
				if map and type(spot[2]) == "number" and type(spot[3]) == "number" then
					d.entrance = { map = map, x = spot[2] / 100, y = spot[3] / 100 }
				end
			end
		end
	end
	ns.byArea = byArea

	local ids = lib.Quest.GetAllIds()
	local i = 0
	scanner = scanner or CreateFrame("Frame")
	scanner:SetScript("OnUpdate", function(self)
		local stop = debugprofilestop() + 8
		while debugprofilestop() < stop do
			i = i + 1
			local id = ids[i]
			if not id then
				self:SetScript("OnUpdate", nil)
				local keep = {}
				for _, d in ipairs(list) do
					if #d.quests > 0 then
						local low
						for _, qid in ipairs(d.quests) do
							local lvl = tonumber(Q(qid, "questLevel")) or tonumber(Q(qid, "requiredLevel"))
							if lvl and lvl > 0 and (not low or lvl < low) then
								low = lvl
							end
						end
						d.minLevel = low or 0
						keep[#keep + 1] = d
					end
				end
				table.sort(keep, function(a, b)
					if a.minLevel ~= b.minLevel then
						return a.minLevel < b.minLevel
					end
					return a.name < b.name
				end)
				ns.dungeons = keep
				ns.state = "ready"
				ns.ScanRewards()
				local cb = ns.onLoaded
				ns.onLoaded = nil
				if cb then
					cb()
				end
				return
			end
			local where = Q(id, "zoneOrSort")
			local d = type(where) == "number" and where > 0 and byArea[where]
			if d then
				d.quests[#d.quests + 1] = id
			end
		end
	end)
end

---------------------------------------------------------------------------------------------------------------------
-- Player state
---------------------------------------------------------------------------------------------------------------------

local inLog = {}
local function RefreshLog()
	wipe(inLog)
	if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
		for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
			local info = C_QuestLog.GetInfo(i)
			if info and info.questID and info.questID > 0 and not info.isHeader then
				inLog[info.questID] = true
			end
		end
	elseif GetNumQuestLogEntries then
		for i = 1, GetNumQuestLogEntries() or 0 do
			local _, _, _, isHeader, _, _, _, questID = GetQuestLogTitle(i)
			if not isHeader and questID then
				inLog[questID] = true
			end
		end
	end
end
ns.RefreshLog = RefreshLog

-- Quests handed in this session: the completed flag can lag QUEST_TURNED_IN, and the re-plan runs right after it.
local turnedIn = {}
ns.turnedIn = turnedIn

local function Done(id)
	if turnedIn[id] then
		return true
	end
	if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
		return C_QuestLog.IsQuestFlaggedCompleted(id)
	end
	return IsQuestFlaggedCompleted and IsQuestFlaggedCompleted(id)
end

local function Faction()
	return UnitFactionGroup("player") == "Alliance" and "A" or "H"
end

-- Can this character ever take the quest (side, race, class)?
local function Eligible(id)
	local races = tonumber(Q(id, "requiredRaces")) or 0
	if races ~= 0 then
		local _, _, raceID = UnitRace("player")
		local mine = raceID and bit.lshift(1, raceID - 1) or 0
		if bit.band(races, mine) == 0 then
			local masks = lib.Enum and lib.Enum.factionRaceMasks
			local side = masks and masks[UnitFactionGroup("player")]
			-- unknown race bit (custom race): fall back to the side's mask
			if not (side and raceID and raceID > 11 and bit.band(races, side) ~= 0) then
				return false
			end
		end
	end
	local classes = tonumber(Q(id, "requiredClasses")) or 0
	if classes ~= 0 then
		local _, _, classID = UnitClass("player")
		if not classID or bit.band(classes, bit.lshift(1, classID - 1)) == 0 then
			return false
		end
	end
	for _, other in ipairs(Table(Q(id, "exclusiveTo")) or {}) do
		if other ~= id and (Done(other) or inLog[other]) then
			return false
		end
	end
	return true
end

-- The first unmet prerequisite of a quest, or nil when all are met.
local function Missing(id)
	local group = Table(Q(id, "preQuestGroup"))
	if group then
		for _, pre in ipairs(group) do
			if not Done(pre) then
				return pre
			end
		end
	end
	local single = Table(Q(id, "preQuestSingle"))
	if single and #single > 0 then
		local fallback
		for _, pre in ipairs(single) do
			if Done(pre) then
				return nil
			end
			if not fallback and Eligible(pre) then
				fallback = pre
			end
		end
		return fallback or single[1]
	end
end

-- What to do for a quest:
--   status = "done" | "inlog" | "hidden" (not for this character) | "level" | "chain" | "chainlog" | "available"
--   pickup = the quest whose giver to visit (the quest itself, or the open step of its chain)
function ns.Status(id)
	if Done(id) then
		return { status = "done" }
	end
	if inLog[id] then
		return { status = "inlog" }
	end
	if not Eligible(id) then
		return { status = "hidden" }
	end
	local level = UnitLevel("player")
	local zone = Q(id, "zoneOrSort")
	local home = ns.byArea and type(zone) == "number" and ns.byArea[zone]
	local step, depth, seen = id, 0, {}
	while depth < CHAIN_DEPTH do
		local pre = Missing(step)
		if not pre or seen[pre] then
			break
		end
		seen[pre] = true
		-- a step that is another dungeon's quest (Rot and Regret, Maraudon, before Agamaggan's Blood) is a dungeon
		-- run of its own: the chain stops there and nothing is routed
		local preZone = Q(pre, "zoneOrSort")
		local other = ns.byArea and type(preZone) == "number" and ns.byArea[preZone]
		if other and other ~= home and not ns.TransmogRun() then
			return {
				status = "otherdungeon",
				step = pre,
				dungeon = other.name,
				level = tonumber(Q(pre, "questLevel")),
				inlog = inLog[pre] or nil,
			}
		end
		if inLog[pre] then
			return { status = "chainlog", step = pre }
		end
		step, depth = pre, depth + 1
	end
	local need = tonumber(Q(step, "requiredLevel")) or 0
	if need > level then
		return { status = "level", level = need, step = step ~= id and step or nil }
	end
	if step ~= id then
		return { status = "chain", step = step, pickup = step }
	end
	return { status = "available", pickup = id }
end

---------------------------------------------------------------------------------------------------------------------
-- Quest givers
---------------------------------------------------------------------------------------------------------------------

local function Spots(entity, giverID)
	local ok, spawns = pcall(entity.Get, giverID, "spawns")
	local out = {}
	for area, points in pairs(ok and Table(spawns) or {}) do
		local map = type(area) == "number" and MapFor(area)
		local inside = type(area) == "number" and ns.byArea[area] ~= nil
		if inside then
			-- instance spawns are often stored as -1,-1: the area alone says "inside"
			out[#out + 1] = { inside = true }
		else
			for _, p in ipairs(Table(points) or {}) do
				local x, y = p[1], p[2]
				if type(x) == "number" and type(y) == "number" and x >= 0 and x <= 100 and y >= 0 and y <= 100 then
					out[#out + 1] = { map = map, x = x / 100, y = y / 100 }
				end
			end
		end
	end
	return out
end

-- Where a giver with no usable spot is: "inside" when its zone is a dungeon.
local function Why(entity, giverID, spots)
	for _, s in ipairs(spots) do
		if s.inside then
			return "inside"
		end
	end
	local ok, zoneID = pcall(entity.Get, giverID, "zoneID")
	if ok and type(zoneID) == "number" and ns.byArea[zoneID] then
		return "inside"
	end
	return "unknown"
end

-- Where to pick up a quest: { name, npc?, map, x, y } or { name, why = "inside" | "item" | "unknown" }
local function Locate(starts)
	starts = Table(starts) or {}
	local mine = Faction()
	local best
	for _, npc in ipairs(Table(starts[1]) or {}) do
		local ok, values = pcall(lib.Npc.GetAll, npc, { "name", "friendlyToFaction" })
		local name, friendly = values and values[1], values and values[2]
		name = type(name) == "string" and name or ("NPC " .. npc)
		if ok and values and (friendly == nil or friendly == "AH" or friendly == mine or friendly == "") then
			local spots = Spots(lib.Npc, npc)
			for _, s in ipairs(spots) do
				if s.map then
					return { name = name, npc = npc, map = s.map, x = s.x, y = s.y }
				end
			end
			best = best or { name = name, why = Why(lib.Npc, npc, spots) }
		end
	end
	for _, obj in ipairs(Table(starts[2]) or {}) do
		local ok, name = pcall(lib.Object.Get, obj, "name")
		name = ok and type(name) == "string" and name or ("Object " .. obj)
		local spots = Spots(lib.Object, obj)
		for _, s in ipairs(spots) do
			if s.map then
				return { name = name, map = s.map, x = s.x, y = s.y }
			end
		end
		best = best or { name = name, why = Why(lib.Object, obj, spots) }
	end
	local items = Table(starts[3])
	if items and items[1] then
		local ok, name = pcall(lib.Item.Get, items[1], "name")
		return { name = ok and name or ("item " .. items[1]), why = "item" }
	end
	return best or { name = "?", why = "unknown" }
end

function ns.Giver(id)
	return Locate(Q(id, "startedBy"))
end

-- Where to go next for a quest in the log: its turn-in when complete, else the game's marker for the next
-- objective. { name, npc?, map, x, y, complete } or nil when nothing is known.
local function ValidPoint(map, x, y)
	return type(map) == "number" and map > 0 and type(x) == "number" and type(y) == "number"
		and x >= 0 and x <= 1 and y >= 0 and y <= 1
end

local function Dist2(a, b)
	if a.map == b.map then
		return (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2
	end
	return 1e3 -- another map: after anything on this one
end

-- The game's objective lines for a quest in the log: { {text, type, finished}, ... }. Forever's client may leave
-- `finished` out (as it does isComplete in the log), so it is worked out from the counts when missing:
-- numFulfilled/numRequired, else the "1/1" in the text.
local function GameObjectives(id)
	local ok, list = pcall(C_QuestLog.GetQuestObjectives, id)
	list = ok and Table(list) or {}
	for _, line in ipairs(list) do
		if type(line) == "table" and line.finished == nil then
			local have, need = tonumber(line.numFulfilled), tonumber(line.numRequired)
			if not (have and need and need > 0) and type(line.text) == "string" then
				have, need = line.text:match("(%d+)%s*/%s*(%d+)")
				have, need = tonumber(have), tonumber(need)
			end
			line.finished = (have and need and need > 0 and have >= need) or false
		end
	end
	return list
end
ns.GameObjectives = GameObjectives

-- Matches QuestieDB's objectives to the game's objective lines, in three passes:
--   1. a name that only one line contains;
--   2. the next line of the same kind ("monster", "object", "item", "event"), in order;
--   3. the next unmatched line, in order.
-- Forever's pylons are all "Shen'dralar Pylon" in QuestieDB while the lines say "Western/Eastern pylon found",
-- so names alone can't tell them apart. Each entry gets .line (the game line) or none.
local function Match(entries, lines)
	local used = {}
	for _, e in ipairs(entries) do
		if type(e.name) == "string" and e.name ~= "" then
			local lower, hits, hit = e.name:lower(), 0, nil
			for i, line in ipairs(lines) do
				if type(line.text) == "string" and line.text:lower():find(lower, 1, true) then
					hits, hit = hits + 1, hit or i
				end
			end
			if hits == 1 and not used[hit] then
				used[hit], e.line = true, lines[hit]
			end
		end
	end
	for _, e in ipairs(entries) do
		if not e.line then
			for i, line in ipairs(lines) do
				if not used[i] and line.type == e.kind then
					used[i], e.line = true, line
					break
				end
			end
		end
	end
	for _, e in ipairs(entries) do
		-- an extra objective ("stand near the rift") is often no line of its own: never give it a stranger's line
		if not e.line and not e.extra then
			for i, line in ipairs(lines) do
				if not used[i] then
					used[i], e.line = true, line
					break
				end
			end
		end
	end
end

local function AddSpots(into, entity, giverID)
	for _, s in ipairs(Spots(entity, giverID)) do
		if s.map then
			into[#into + 1] = { map = s.map, x = s.x, y = s.y }
		end
	end
end

local function AddPoints(into, byArea)
	for area, points in pairs(Table(byArea) or {}) do
		local map = type(area) == "number" and MapFor(area)
		for _, p in ipairs(map and Table(points) or {}) do
			if type(p[1]) == "number" and type(p[2]) == "number" and p[1] >= 0 and p[2] >= 0 then
				into[#into + 1] = { map = map, x = p[1] / 100, y = p[2] / 100 }
			end
		end
	end
end

local function Named(entity, id)
	local ok, name = pcall(entity.Get, id, "name")
	return ok and type(name) == "string" and name or nil
end

-- QuestieDB's objectives of a quest, in its order, each with its spots: { {name, kind, spots}, ... }
local function Objectives(id)
	local entries = {}
	local obj = Table(Q(id, "objectives")) or {}
	for _, row in ipairs(Table(obj[1]) or {}) do -- creatures
		local npc = Table(row) and row[1]
		if npc then
			local e = { name = row[2] or Named(lib.Npc, npc), kind = "monster", spots = {} }
			AddSpots(e.spots, lib.Npc, npc)
			entries[#entries + 1] = e
		end
	end
	for _, row in ipairs(Table(obj[2]) or {}) do -- objects
		local o = Table(row) and row[1]
		if o then
			local e = { name = row[2] or Named(lib.Object, o), kind = "object", spots = {} }
			AddSpots(e.spots, lib.Object, o)
			entries[#entries + 1] = e
		end
	end
	for _, row in ipairs(Table(obj[3]) or {}) do -- items: where they drop
		local item = Table(row) and row[1]
		if item then
			local e = { name = row[2] or Named(lib.Item, item), kind = "item", spots = {} }
			local ok, drops = pcall(lib.Item.GetAll, item, { "npcDrops", "objectDrops" })
			if ok and drops then
				for _, npc in ipairs(Table(drops[1]) or {}) do
					AddSpots(e.spots, lib.Npc, npc)
				end
				for _, o in ipairs(Table(drops[2]) or {}) do
					AddSpots(e.spots, lib.Object, o)
				end
			end
			entries[#entries + 1] = e
		end
	end
	for _, row in ipairs(Table(obj[5]) or {}) do -- kill credit: { {npcIDs}, baseNpc, text }
		local npcs = Table(row) and Table(row[1])
		if npcs then
			local e = { name = row[3] or Named(lib.Npc, row[2] or 0), kind = "monster", spots = {} }
			for _, npc in ipairs(npcs) do
				AddSpots(e.spots, lib.Npc, npc)
			end
			entries[#entries + 1] = e
		end
	end
	local trigger = Table(Q(id, "triggerEnd"))
	if trigger then
		local e = { name = trigger[1], kind = "event", spots = {} }
		AddPoints(e.spots, trigger[2])
		entries[#entries + 1] = e
	end
	-- extra objectives: { spawnList?, icon, text, objectiveIndex, references? }. Kept even without spots so
	-- the order match still lines up; references ({ {"monster", npcID}, {"object", id} }) give spots.
	for _, row in ipairs(Table(Q(id, "extraObjectives")) or {}) do
		if Table(row) then
			local e = { name = row[3], kind = "event", spots = {}, extra = true }
			AddPoints(e.spots, row[1])
			for _, ref in ipairs(Table(row[5]) or {}) do
				if Table(ref) and type(ref[2]) == "number" then
					if ref[1] == "monster" then
						AddSpots(e.spots, lib.Npc, ref[2])
					elseif ref[1] == "object" then
						AddSpots(e.spots, lib.Object, ref[2])
					end
				end
			end
			entries[#entries + 1] = e
		end
	end
	return entries
end

-- Where an objective is first mentioned in the quest text: its full name, else the earliest of its longer words
-- ("Shen'dralar Pylon" -> "pylon"). Quest text tells the order things must be done in ("Acquire the Mana Sieve
-- ... use it to collect Ancient Mana Crystals ... empower the pylons"). math.huge when the text never names it.
local function TextRank(text, e)
	local best = math.huge
	local names = { e.name, e.line and e.line.text }
	for _, name in ipairs(names) do
		if type(name) == "string" and name ~= "" then
			local lower = name:lower():gsub(":.*$", ""):gsub("%d+/%d+", "")
			local at = text:find(lower, 1, true)
			if at and at < best then
				best = at
			end
			for word in lower:gmatch("[%a']+") do
				word = word:gsub("s$", "")
				if #word >= 5 then
					at = text:find(word, 1, true)
					if at and at < best then
						best = at
					end
				end
			end
		end
	end
	return best
end

-- The place to work on next for a quest in the log: of its unfinished objectives with a known spot, the one the
-- quest text names first; among those named at the same point (two pylons), the nearest. nil when none is known.
local function ObjectiveSpot(id)
	local entries = Objectives(id)
	Match(entries, GameObjectives(id))
	-- An extra objective with no line of its own is done once the quest's required items are in the bags
	-- (Powering the Pylons: the Coalesced Mana Crystals gathered at the rift).
	local need = Table(Q(id, "requiredSourceItems"))
	local have = need and need[1] ~= nil
	for _, item in ipairs(need or {}) do
		local count = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(item)) or (GetItemCount and GetItemCount(item)) or 0
		if count < 1 then
			have = false
		end
	end
	for _, e in ipairs(entries) do
		if e.extra and not e.line and have then
			e.line = { finished = true }
		end
	end
	local lines = Table(Q(id, "objectivesText")) or {}
	local parts = {}
	for _, l in ipairs(lines) do
		if type(l) == "string" then
			parts[#parts + 1] = l
		end
	end
	local text = table.concat(parts, " "):lower()
	local here = ns.Here()
	local best, bestRank, bestD
	for _, e in ipairs(entries) do
		if not (e.line and e.line.finished) and e.spots[1] then
			local rank = TextRank(text, e)
			for _, s in ipairs(e.spots) do
				local d = here and Dist2(here, s) or 0
				if not bestRank or rank < bestRank or (rank == bestRank and d < bestD) then
					local label = e.line and type(e.line.text) == "string" and e.line.text ~= "" and e.line.text or e.name
					best = { name = label or "objective", map = s.map, x = s.x, y = s.y, objective = true }
					bestRank, bestD = rank, d
				end
			end
		end
	end
	return best
end

-- Zone name (as the guide data writes it) -> uiMapID, built once from the client's map list.
local mapByName
local function MapByName(name)
	if not mapByName then
		mapByName = {}
		for id = 1, 3000 do
			local info = C_Map.GetMapInfo(id)
			if info and type(info.name) == "string" then
				local old = mapByName[info.name]
				-- prefer a zone map over a continent, dungeon or micro map of the same name
				if not old or (info.mapType == 3 and old.mapType ~= 3) then
					mapByName[info.name] = { id = id, mapType = info.mapType }
				end
			end
		end
	end
	local hit = mapByName[name]
	return hit and hit.id
end

local function ItemCount(item)
	return (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(item)) or (GetItemCount and GetItemCount(item)) or 0
end

-- The next step for a quest in the log from the guide data (ns.GUIDE, Zygor): the first step not done yet.
-- A step with n is done when that quest-log line is; a collect step without n when the bags hold enough, or
-- a later step is already done (the items are used up by then). nil when there is no guide data or no spot.
local function GuideSpot(id)
	local steps = ns.GUIDE and ns.GUIDE[id]
	if not steps then
		return nil
	end
	local lines = GameObjectives(id)
	local function done(i)
		local s = steps[i]
		if s.n then
			return lines[s.n] ~= nil and lines[s.n].finished
		end
		if s.item and ItemCount(s.item) >= (s.count or 1) then
			return true
		end
		for j = i + 1, #steps do
			if steps[j].n and lines[steps[j].n] and lines[steps[j].n].finished then
				return true
			end
		end
		return false
	end
	for i, s in ipairs(steps) do
		if not done(i) then
			local map = s.map and MapByName(s.map)
			if not map then
				return nil
			end
			local spot = { name = s.act, map = map, x = s.x / 100, y = s.y / 100, objective = true, tips = s.tips }
			-- the guide's other spots for this step (several rifts, camps): go to the nearest
			local here = ns.Here()
			for _, m in ipairs(s.markers or {}) do
				local mm = MapByName(m.map)
				local cand = mm and { map = mm, x = m.x / 100, y = m.y / 100 }
				if cand and here and Dist2(here, cand) < Dist2(here, spot) then
					spot.map, spot.x, spot.y = cand.map, cand.x, cand.y
				end
			end
			-- a spot to pass first (stairs up into a building), unless already standing at the goal
			if s.via then
				local vm = MapByName(s.via.map)
				local near = here and Dist2(here, spot) < 0.015 ^ 2
				if vm and not near then
					spot.via = { map = vm, x = s.via.x / 100, y = s.via.y / 100, text = s.via.text, tip = s.via.tip }
				end
			end
			return spot
		end
	end
end


-- A pickup or turn-in NPC with the guide's directions for it: its tips, a spot to pass first, and its spot when
-- QuestieDB has none. kind = "accept" | "turnin".
local function WithGuide(g, id, kind)
	local s = ns.GUIDE and ns.GUIDE[id] and ns.GUIDE[id][kind]
	if not s then
		return g
	end
	local map = MapByName(s.map)
	if not g.map and g.why ~= "item" and g.why ~= "inside" and map then
		g.map, g.x, g.y, g.why = map, s.x / 100, s.y / 100, nil
	end
	if s.tips and s.tips[1] then
		g.tips = s.tips
	end
	if s.via and g.map then
		local vm = MapByName(s.via.map)
		local here = ns.Here()
		local near = here and Dist2(here, g) < 0.015 ^ 2
		if vm and not near then
			g.via = { map = vm, x = s.via.x / 100, y = s.via.y / 100, text = s.via.text, tip = s.via.tip }
		end
	end
	return g
end

local baseGiver = ns.Giver
function ns.Giver(id)
	return WithGuide(baseGiver(id), id, "accept")
end

-- Ready to hand in: the client says so, or every objective line is done, or the quest has nothing to do at all
-- ("Locate Magister Kirandis": no objectives, and Forever's client doesn't call it complete).
local function ReadyToHandIn(id)
	if C_QuestLog.IsComplete and C_QuestLog.IsComplete(id) then
		return true
	end
	local lines = GameObjectives(id)
	if lines[1] then
		for _, line in ipairs(lines) do
			if not line.finished then
				return false
			end
		end
		return true
	end
	local guided = ns.GUIDE and ns.GUIDE[id] and ns.GUIDE[id][1]
	return not guided and #Objectives(id) == 0
end
ns.ReadyToHandIn = ReadyToHandIn
-- Every known spot of the NPCs and objects a quest is handed in to.
local function TurnInSpots(id)
	local fin = Table(Q(id, "finishedBy")) or {}
	local out = {}
	for _, npc in ipairs(Table(fin[1]) or {}) do
		for _, s in ipairs(Spots(lib.Npc, npc)) do
			if s.map then
				out[#out + 1] = s
			end
		end
	end
	for _, o in ipairs(Table(fin[2]) or {}) do
		for _, s in ipairs(Spots(lib.Object, o)) do
			if s.map then
				out[#out + 1] = s
			end
		end
	end
	return out
end

-- The game's own markers for a quest: its next waypoint, then its non-start POIs on the quest's map.
local function GameMarkers(id)
	local out = {}
	if C_QuestLog.GetNextWaypoint then
		local ok, map, x, y = pcall(C_QuestLog.GetNextWaypoint, id)
		if ok and ValidPoint(map, x, y) then
			out[#out + 1] = { map = map, x = x, y = y }
		end
	end
	-- Forever takes the questID; Ketho's stub has no parameters
	---@diagnostic disable-next-line: redundant-parameter
	local qmap = GetQuestUiMapID and GetQuestUiMapID(id)
	if qmap and qmap > 0 and C_QuestLog.GetQuestsOnMap then
		for _, poi in ipairs(C_QuestLog.GetQuestsOnMap(qmap) or {}) do
			if poi.questID == id and not poi.isQuestStart and ValidPoint(qmap, poi.x, poi.y) then
				out[#out + 1] = { map = qmap, x = poi.x, y = poi.y }
			end
		end
	end
	return out
end

-- Where to go next for a quest in the log. Complete: the turn-in (QuestieDB, else the game's marker).
-- Not complete: QuestieDB's nearest unfinished objective, else a game marker that is not the turn-in NPC
-- (for Forever's own quests the game often marks the turn-in while objectives are open, which sent the
-- route to the giver of the next step). nil when no objective spot is known.
function ns.Next(id)
	local complete = ReadyToHandIn(id)
	if complete then
		local g = WithGuide(Locate(Q(id, "finishedBy")), id, "turnin")
		if g.map then
			g.complete = true
			return g
		end
		local m = GameMarkers(id)[1]
		return m and { name = "turn in", map = m.map, x = m.x, y = m.y, complete = true }
	end
	-- the guide's own next step first (right order, landmark tips), else QuestieDB's objective spots
	local spot = GuideSpot(id) or ObjectiveSpot(id)
	if spot then
		return spot
	end
	-- the quest is done inside a dungeon (Rot and Regret, Maraudon): its entrance, held until the objective is done
	local zone = Q(id, "zoneOrSort")
	local inside = ns.byArea and type(zone) == "number" and ns.byArea[zone]
	if inside and inside.entrance then
		local e = inside.entrance
		return { name = "Enter " .. inside.name, map = e.map, x = e.x, y = e.y, objective = true }
	end
	local turnIns = TurnInSpots(id)
	for _, m in ipairs(GameMarkers(id)) do
		local atTurnIn = false
		for _, t in ipairs(turnIns) do
			if t.map == m.map and Dist2(t, m) < 0.03 ^ 2 then
				atTurnIn = true
				break
			end
		end
		if not atTurnIn then
			return { name = "game marker", map = m.map, x = m.x, y = m.y, marker = true }
		end
	end
end

---------------------------------------------------------------------------------------------------------------------
-- Route
---------------------------------------------------------------------------------------------------------------------

local function SPF()
	local spf = rawget(_G, "ShortestPathForever")
	return type(spf) == "table" and Table(spf.API) or nil
end
ns.SPF = SPF

local function WorldPos(p)
	if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then
		return
	end
	local continent, pos = C_Map.GetWorldPosFromMapPos(p.map, CreateVector2D(p.x, p.y))
	if continent and pos then
		return continent, pos:GetXY()
	end
end

-- Seconds (Shortest Path's estimate) or a straight-line stand-in when it has no answer yet.
local function Cost(api, a, b)
	local ok, seconds = pcall(api.Estimate, a.map, a.x, a.y, b.map, b.x, b.y)
	if ok and type(seconds) == "number" then
		return seconds
	end
	local c1, x1, y1 = WorldPos(a)
	local c2, x2, y2 = WorldPos(b)
	if c1 and c2 and c1 == c2 then
		return math.sqrt((x1 - x2) ^ 2 + (y1 - y2) ^ 2) / 7 -- roughly yards at run speed
	end
	return 1e6
end

local function Here()
	local map = C_Map.GetBestMapForUnit("player")
	local pos = map and C_Map.GetPlayerMapPosition(map, "player")
	if pos then
		local x, y = pos:GetXY()
		return { map = map, x = x, y = y }
	end
end
ns.Here = Here

-- Nearest next stop, from where the player stands.
local function Order(api, stops, from)
	from = from or Here()
	if not from then
		return stops
	end
	local left, out = {}, {}
	for i, s in ipairs(stops) do
		left[i] = s
	end
	while #left > 0 do
		local bestI, bestC = 1, math.huge
		for i, s in ipairs(left) do
			local c = Cost(api, from, s)
			if c < bestC then
				bestI, bestC = i, c
			end
		end
		from = table.remove(left, bestI)
		out[#out + 1] = from
	end
	return out
end

-- Builds the pickup list for some dungeons. skip[questID] = true leaves a quest out.
-- Returns { stops = {...}, skipped = { {name, why, giver}, ... } }
function ns.Plan(dungeons, skip)
	RefreshLog()
	skip = skip or {}
	local stops, byGiver, skipped, seen, chain = {}, {}, {}, {}, {}
	for _, d in ipairs(dungeons) do
		for _, id in ipairs(d.quests) do
			local st = ns.Status(id)
			local wanted = ns.WantedForLooks(id) -- a transmog run leaves out quests with nothing new to collect
			if st.status == "chainlog" and wanted and not skip[id] and not seen[st.step] then
				-- an earlier step of the chain is in the log: finish it (objective or turn-in)
				seen[st.step] = true
				chain[st.step] = true
				local n = ns.Next(st.step)
				local qname = Q(st.step, "name") or ("Quest " .. st.step)
				if n then
					local key = n.npc and ("n" .. n.npc) or string.format("%d:%.3f:%.3f", n.map, n.x, n.y)
					local stop = byGiver[key]
					if not stop then
						stop = {
							map = n.map, x = n.x, y = n.y, npc = n.npc, quests = {}, chain = true, hold = true, questID = not n.complete and st.step or nil, tips = n.tips, via = n.via,
							giver = n.objective and (qname .. ": " .. n.name) or n.npc and n.name or (qname .. (n.complete and " (turn in)" or "")),
						}
						byGiver[key] = stop
						stops[#stops + 1] = stop
					end
					stop.quests[#stop.quests + 1] = qname .. (n.complete and " (turn in)" or " (objective)")
				else
					skipped[#skipped + 1] = { name = qname, why = "objective", giver = qname }
				end
			elseif st.pickup and wanted and not skip[id] and not seen[st.pickup] then
				if st.status == "chain" then
					chain[st.pickup] = true
				end
				seen[st.pickup] = true
				local g = ns.Giver(st.pickup)
				local qname = Q(st.pickup, "name") or ("Quest " .. st.pickup)
				if g.map then
					local key = g.npc and ("n" .. g.npc) or string.format("%d:%.3f:%.3f", g.map, g.x, g.y)
					local stop = byGiver[key]
					if not stop then
						stop = { map = g.map, x = g.x, y = g.y, npc = g.npc, giver = g.name, quests = {}, tips = g.tips, via = g.via }
						-- the next step of a chain goes first, like the steps already in the log
						stop.chain = st.status == "chain" or nil
						byGiver[key] = stop
						stops[#stops + 1] = stop
					end
					stop.quests[#stop.quests + 1] = qname
				elseif g.why ~= "inside" then
					skipped[#skipped + 1] = { name = qname, why = g.why, giver = g.name }
				end
			end
		end
	end
	return { stops = stops, skipped = skipped, chain = chain }
end

-- Routes every wanted pickup of the given dungeons, then (optionally) their entrances.
function ns.Route(dungeons, withEntrance, skip, quiet)
	local api = SPF()
	if not api or type(api.NavigateRoute) ~= "function" then
		Print("Shortest Path Forever is not loaded.")
		return
	end
	if InCombatLockdown() then
		Print("Can't plan a route in combat.")
		return
	end
	local nameList = {}
	for _, d in ipairs(dungeons) do
		nameList[#nameList + 1] = d.name
	end
	local names = table.concat(nameList, ", ")
	local plan = ns.Plan(dungeons, skip)
	-- chains already under way first (finish what is in the log), then new pickups from where that ends
	local first, rest = {}, {}
	for _, s in ipairs(plan.stops) do
		if s.chain then
			first[#first + 1] = s
		else
			rest[#rest + 1] = s
		end
	end
	local stops = Order(api, first)
	for _, s in ipairs(Order(api, rest, stops[#stops])) do
		stops[#stops + 1] = s
	end
	local out = {}
	for _, s in ipairs(stops) do
		if #out >= MAX_STOPS - 1 then
			break
		end
		-- a spot the guide passes first (stairs up into a building): its own stop, reached on the way
		if s.via then
			out[#out + 1] = {
				map = s.via.map,
				x = s.via.x,
				y = s.via.y,
				kind = "objective",
				title = s.via.text or "On the way",
				tooltip = s.via.tip,
			}
		end
		local tooltip = table.concat(s.quests, "\n")
		if s.tips and s.tips[1] then
			tooltip = tooltip .. "\n" .. table.concat(s.tips, "\n")
		end
		out[#out + 1] = {
			map = s.map,
			x = s.x,
			y = s.y,
			npc = s.npc,
			kind = s.hold and (s.questID and "objective" or "turnin") or "pickup",
			-- a chain stop stays current until the addon re-plans it (objective done, quest handed in): reaching it
			-- is not finishing it
			hold = s.hold,
			radius = s.hold and 40 or nil,
			questID = s.questID,
			title = s.giver,
			tooltip = tooltip,
		}
	end
	if withEntrance then
		local doors = {}
		for _, d in ipairs(dungeons) do
			if d.entrance then
				doors[#doors + 1] = { map = d.entrance.map, x = d.entrance.x, y = d.entrance.y, name = d.name }
			end
		end
		for _, e in ipairs(Order(api, doors, stops[#stops])) do
			if #out < MAX_STOPS then
				out[#out + 1] = { map = e.map, x = e.x, y = e.y, kind = "dungeon", title = e.name }
			end
		end
	end
	if #stops == 0 then
		Print("Nothing to pick up outside for " .. names .. ".")
		if #out == 0 then
			return
		end
	end
	-- Start afresh: re-sending a route of the same length makes Shortest Path keep its own stop number, so a
	-- changed earlier stop would be skipped (it stayed on stop 2 after stop 1 moved to the Pylon Shard).
	if api.CurrentStop and type(select(2, pcall(api.CurrentStop, OWNER))) == "number" and api.Cancel then
		pcall(api.Cancel, OWNER)
	end
	local ok, started = pcall(api.NavigateRoute, OWNER, out)
	if ok and started then
		ns.active = { dungeons = dungeons, withEntrance = withEntrance, skip = skip, chain = plan.chain }
		Print(string.format("%s %d stop(s) for %s.", quiet and "Re-planned:" or "Routing", #stops, names))
	else
		Print("Shortest Path didn't take the route (still loading, journeys off, or no position). Try again in a moment.")
	end
	if quiet then
		return
	end
	for _, s in ipairs(plan.skipped) do
		local why = s.why == "item" and ("starts from " .. s.giver)
			or s.why == "objective" and "in your log; QuestieDB has no location for its objective"
			or "no known pickup spot"
		Print(string.format("  %s: %s", s.name, why))
	end
end

-- What the chain steps in the log look like now: changes when an objective or a whole step gets done.
local function Signature(chain)
	local parts = {}
	for id in pairs(chain) do
		local done = 0
		for _, line in ipairs(GameObjectives(id)) do
			if line.finished then
				done = done + 1
			end
		end
		local held = 0
		for _, item in ipairs(Table(Q(id, "requiredSourceItems")) or {}) do
			local count = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(item)) or 0
			if count > 0 then
				held = held + 1
			end
		end
		local g = GuideSpot(id)
		parts[#parts + 1] = string.format("%d:%s:%d:%d:%s", id, tostring(ReadyToHandIn(id)), done, held, g and g.name or "")
	end
	table.sort(parts)
	return table.concat(parts, ",")
end

-- Plan the route again while it's ours: after a chain step is handed in or taken, or one of its objectives is done.
local pending
local function Replan()
	local a1 = ns.active
	if not a1 or pending then
		return
	end
	pending = true
	-- Wait a moment: a guide (RestedXP) that Shortest Path follows moves to its next step on the same hand-in
	-- and replaces this route. Decide once that has happened.
	C_Timer.After(1.5, function()
		pending = nil
		if ns.active ~= a1 or InCombatLockdown() then
			return
		end
		local api = SPF()
		local ok, current = false, nil
		if api and api.CurrentStop then
			ok, current = pcall(api.CurrentStop, OWNER)
		end
		if not (ok and type(current) == "number") then
			-- Ours no longer: take it back only when it just ended because of this hand-in (a guide replaced it,
			-- or its last stop was reached). The player clearing it, or an older ending, means leave it be.
			local reason, at
			if api and api.Ended then
				ok, reason, at = pcall(api.Ended, OWNER)
			end
			local recent = ok and type(at) == "number" and GetTime() - at < 10
			if not (recent and (reason == "replaced" or reason == "arrived")) then
				ns.active = nil
				return
			end
		end
		ns.Route(a1.dungeons, a1.withEntrance, a1.skip, true)
	end)
end

local replan = CreateFrame("Frame")
replan:RegisterEvent("QUEST_TURNED_IN")
replan:RegisterEvent("QUEST_ACCEPTED")
replan:RegisterEvent("QUEST_LOG_UPDATE")
replan:RegisterEvent("BAG_UPDATE_DELAYED") -- required items (mana crystals) aren't quest-log lines
replan:RegisterEvent("PLAYER_ENTERING_WORLD") -- off a boat or zeppelin with a loading screen
replan:RegisterEvent("ZONE_CHANGED_NEW_AREA") -- and without one

-- After a boat, zeppelin or portal: RestedXP moves to its next step when you arrive, Shortest Path follows it and our
-- route is gone. Take it back only if ours was still the route being followed when you arrived and a guide replaced
-- it after that. If a guide (or the player) had already taken over before, the route is theirs: leave it.
local arriving
local function Arrived()
	if arriving or not ns.active then
		return
	end
	local api = SPF()
	local ok, current = false, nil
	if api and api.CurrentStop then
		ok, current = pcall(api.CurrentStop, OWNER)
	end
	if not (ok and type(current) == "number") then
		ns.active = nil -- not ours on arrival: don't hijack whatever is being followed
		return
	end
	local arrivedAt = GetTime()
	arriving = true
	C_Timer.After(15, function()
		arriving = nil
	end)
	-- twice: RestedXP may only step on a few seconds after the loading screen
	local function Check()
		local a1 = ns.active
		if not a1 or InCombatLockdown() then
			return
		end
		local api2 = SPF()
		if not (api2 and api2.CurrentStop and api2.Ended) then
			return
		end
		local ok1, now = pcall(api2.CurrentStop, OWNER)
		if ok1 and type(now) == "number" then
			return -- still ours
		end
		local ok2, reason, at = pcall(api2.Ended, OWNER)
		if ok2 and reason == "replaced" and type(at) == "number" and at >= arrivedAt then
			ns.Route(a1.dungeons, a1.withEntrance, a1.skip, true)
		else
			ns.active = nil -- cleared by the player, or finished
		end
	end
	C_Timer.After(4, Check)
	C_Timer.After(15, Check)
end

replan:SetScript("OnEvent", function(_, event, a, b)
	if event == "QUEST_TURNED_IN" and type(a) == "number" then
		turnedIn[a] = true
	end
	if event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
		return Arrived()
	end
	local a1 = ns.active
	if not a1 then
		return
	end
	if event == "QUEST_LOG_UPDATE" or event == "BAG_UPDATE_DELAYED" then
		local sig = Signature(a1.chain)
		if a1.sig == nil then
			a1.sig = sig -- first look since the route started: nothing to compare yet
		elseif sig ~= a1.sig then
			a1.sig = sig
			Replan()
		end
		return
	end
	local questID = event == "QUEST_TURNED_IN" and a or (b or a)
	if a1.chain[questID] then
		Replan()
	end
end)

function ns.Cancel()
	ns.active = nil
	local api = SPF()
	if api and api.Cancel then
		pcall(api.Cancel, OWNER)
	end
end

-- The dungeon the player is in or standing at, by zone text, for /dqr with no argument.
function ns.Find(text)
	if not ns.dungeons then
		return
	end
	text = text and text:lower()
	if text and text ~= "" then
		for _, d in ipairs(ns.dungeons) do
			if d.name:lower() == text then
				return d
			end
		end
		for _, d in ipairs(ns.dungeons) do
			if d.name:lower():find(text, 1, true) then
				return d
			end
		end
	end
end

---------------------------------------------------------------------------------------------------------------------
-- Quests this addon looks after: every dungeon quest and every quest before it in its chain
---------------------------------------------------------------------------------------------------------------------

local relevant, relevantNames
function ns.Relevant(id, title)
	if ns.state ~= "ready" then
		return false
	end
	if not relevant then
		relevant, relevantNames = {}, {}
		local todo = {}
		for _, d in ipairs(ns.dungeons) do
			for _, q in ipairs(d.quests) do
				todo[#todo + 1] = q
			end
		end
		while #todo > 0 do
			local q = table.remove(todo)
			if not relevant[q] then
				relevant[q] = true
				local name = Q(q, "name")
				if type(name) == "string" then
					relevantNames[name] = true
				end
				for _, key in ipairs({ "preQuestGroup", "preQuestSingle" }) do
					for _, pre in ipairs(Table(Q(q, key)) or {}) do
						if type(pre) == "number" then
							todo[#todo + 1] = pre
						end
					end
				end
			end
		end
	end
	if type(id) == "number" and id > 0 then
		return relevant[id] == true
	end
	return type(title) == "string" and relevantNames[title] == true
end

---------------------------------------------------------------------------------------------------------------------
-- Transmog run: quest rewards and whether their looks are collected
---------------------------------------------------------------------------------------------------------------------

function ns.TransmogRun()
	return DungeonQuestRouteDB and DungeonQuestRouteDB.transmog == true
end

-- questID -> { itemID, ... } for every dungeon quest, from QuestieDB's item questRewards; read in the background.
ns.rewards = nil
local rewardScanner
function ns.ScanRewards()
	if ns.rewards or rewardScanner or not (lib and lib.Item) then
		return
	end
	local want = {}
	for _, d in ipairs(ns.dungeons or {}) do
		for _, q in ipairs(d.quests) do
			want[q] = true
		end
	end
	local ok, ids = pcall(lib.Item.GetAllIds)
	if not ok or type(ids) ~= "table" then
		return
	end
	local rewards, i = {}, 0
	rewardScanner = CreateFrame("Frame")
	rewardScanner:SetScript("OnUpdate", function(self)
		local stop = debugprofilestop() + 4
		while debugprofilestop() < stop do
			i = i + 1
			local item = ids[i]
			if not item then
				self:SetScript("OnUpdate", nil)
				ns.rewards = rewards
				if ns.onRewards then
					ns.onRewards()
				end
				return
			end
			local got, quests = pcall(lib.Item.Get, item, "questRewards")
			for _, q in ipairs(got and Table(quests) or {}) do
				if want[q] then
					rewards[q] = rewards[q] or {}
					rewards[q][#rewards[q] + 1] = item
				end
			end
		end
	end)
end

-- true: this look is collected (by any item), false: not yet, nil: not an appearance / can't tell yet.
function ns.LookCollected(item)
	local T = C_TransmogCollection
	if not (T and T.GetItemInfo) then
		return nil
	end
	local _, sourceID = T.GetItemInfo(item)
	if not sourceID then
		if C_Item and C_Item.RequestLoadItemDataByID then
			C_Item.RequestLoadItemDataByID(item) -- may just not be cached yet
		end
		return nil
	end
	if T.PlayerHasTransmogItemModifiedAppearance and T.PlayerHasTransmogItemModifiedAppearance(sourceID) then
		return true
	end
	local info = T.GetSourceInfo and T.GetSourceInfo(sourceID)
	if info and info.isCollected then
		return true
	end
	if info and info.visualID and T.GetAllAppearanceSources then
		for _, other in ipairs(T.GetAllAppearanceSources(info.visualID) or {}) do
			local o = T.GetSourceInfo(other)
			if o and o.isCollected then
				return true
			end
		end
	end
	return false
end

-- A quest's reward looks: new (not collected), total (with a look), unknown (not answerable yet), and the items.
function ns.Looks(id)
	local items = ns.rewards and ns.rewards[id]
	local new, total, unknown, list = 0, 0, 0, {}
	for _, item in ipairs(items or {}) do
		local c = ns.LookCollected(item)
		if c == nil then
			unknown = unknown + 1
		else
			total = total + 1
			if not c then
				new = new + 1
			end
		end
		list[#list + 1] = { item = item, collected = c }
	end
	return new, total, unknown, list
end

-- In a transmog run, is this dungeon quest still worth doing? Everything counts until the rewards are known.
function ns.WantedForLooks(id)
	if not ns.TransmogRun() or not ns.rewards then
		return true
	end
	local new, _, unknown = ns.Looks(id)
	return new > 0 or unknown > 0
end

-- Continue after /reload or logging out (off unless DB.resume is ticked). The route is remembered at logout only while
-- Shortest Path is still following it, and taken up again only while RestedXP and Zygor are shut (not loaded, or
-- their guide window hidden), so it never takes Shortest Path from a guide.
local function Shown(name)
	local f = rawget(_G, name)
	return type(f) == "table" and f.IsShown and f:IsShown()
end

function ns.GuidesShut()
	return not Shown("RXPFrame") and not Shown("ZygorGuidesViewerFrame")
end

local function Resume(tries)
	local db = DungeonQuestRouteDB
	local last = db and db.resume and db.lastRoute
	if not last or ns.active then
		return
	end
	if not ns.GuidesShut() then
		Print("Not continuing your route: RestedXP or Zygor is open. /dqr to route again.")
		return
	end
	local api = SPF()
	if not (api and api.NavigateRoute) or InCombatLockdown() then
		if tries > 0 then
			C_Timer.After(10, function()
				Resume(tries - 1)
			end)
		end
		return
	end
	local want, list = {}, {}
	for _, name in ipairs(last.dungeons or {}) do
		want[name] = true
	end
	for _, d in ipairs(ns.dungeons or {}) do
		if want[d.name] then
			list[#list + 1] = d
		end
	end
	if #list == 0 then
		return
	end
	Print("Continuing your route.")
	ns.Route(list, last.withEntrance, db.skip or {}, true)
end

local session = CreateFrame("Frame")
session:RegisterEvent("PLAYER_LOGOUT") -- /reload too
session:RegisterEvent("PLAYER_ENTERING_WORLD")
session:SetScript("OnEvent", function(self, event, isLogin, isReload)
	local db = DungeonQuestRouteDB
	if not db then
		return
	end
	if event == "PLAYER_LOGOUT" then
		db.lastRoute = nil
		local a1 = ns.active
		local api = SPF()
		if a1 and api and api.CurrentStop then
			local ok, current = pcall(api.CurrentStop, OWNER)
			if ok and type(current) == "number" then
				local names = {}
				for _, d in ipairs(a1.dungeons) do
					names[#names + 1] = d.name
				end
				db.lastRoute = { dungeons = names, withEntrance = a1.withEntrance }
			end
		end
		return
	end
	if not (isLogin or isReload) then
		return
	end
	self:UnregisterEvent("PLAYER_ENTERING_WORLD")
	if db.resume and db.lastRoute then
		-- after the quest list is read (AutoQuest starts that 5s in) and the guides have opened their windows
		-- (polled: a callback to ns.Load would take the place of the window's own)
		local waited = 0
		local function Wait()
			if ns.state == "ready" then
				return Resume(3)
			end
			waited = waited + 2
			if waited < 90 and (ns.state == nil or ns.state == "loading") then
				C_Timer.After(2, Wait)
			end
		end
		C_Timer.After(8, Wait)
	end
end)
