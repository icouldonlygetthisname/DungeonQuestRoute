local ADDON, ns = ...

-- Accepts and hands in this addon's quests (dungeon quests and every step of their chains) when you talk to the
-- NPC or click the object. Never picks a reward when there is a choice. Hold Shift to do it yourself.

local function On()
	return DungeonQuestRouteDB and DungeonQuestRouteDB.autoQuest ~= false and not IsShiftKeyDown()
end

-- How far above your level a quest may be and still be taken for you (Rot and Regret, level 49, is a Maraudon
-- run in the middle of a level 43 chain: that's your call, not the addon's).
local MAX_ABOVE = 5

local function Ours(id, title, taking)
	if not ns.Relevant(id, title) then
		return false
	end
	local level = type(id) == "number" and id > 0 and tonumber(ns.Q(id, "questLevel"))
	-- a transmog run is for coming back overleveled: every level is fine then
	return not (taking and level and not ns.TransmogRun() and level > UnitLevel("player") + MAX_ABOVE)
end

local f = CreateFrame("Frame")

-- Talking to an NPC with a gossip window: hand in finished ones first, then take new ones.
local function Gossip()
	local G = C_GossipInfo
	if not G then
		return
	end
	for _, q in ipairs(G.GetActiveQuests and G.GetActiveQuests() or {}) do
		if q.isComplete and Ours(q.questID, q.title) then
			return G.SelectActiveQuest(q.questID)
		end
	end
	for _, q in ipairs(G.GetAvailableQuests and G.GetAvailableQuests() or {}) do
		if Ours(q.questID, q.title, true) then
			return G.SelectAvailableQuest(q.questID)
		end
	end
end

-- The older greeting window (an NPC with several quests and no gossip text).
local function Greeting()
	local active = GetNumActiveQuests and GetNumActiveQuests() or 0
	for i = 1, active do
		local title, isComplete = GetActiveTitle(i)
		local id = GetActiveQuestID and GetActiveQuestID(i)
		if isComplete and Ours(id, title) then
			---@diagnostic disable-next-line: redundant-parameter
			return SelectActiveQuest(i) -- takes the greeting index (Blizzard's QuestFrame does the same)
		end
	end
	for i = 1, GetNumAvailableQuests and GetNumAvailableQuests() or 0 do
		local id = GetAvailableQuestInfo and select(5, GetAvailableQuestInfo(i))
		local title = GetAvailableTitle and GetAvailableTitle(i)
		if Ours(id, title, true) then
			---@diagnostic disable-next-line: redundant-parameter
			return SelectAvailableQuest(i)
		end
	end
end

f:RegisterEvent("GOSSIP_SHOW")
f:RegisterEvent("QUEST_GREETING")
f:RegisterEvent("QUEST_DETAIL")
f:RegisterEvent("QUEST_PROGRESS")
f:RegisterEvent("QUEST_COMPLETE")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:SetScript("OnEvent", function(self, event)
	if event == "PLAYER_ENTERING_WORLD" then
		-- read QuestieDB in the background so the quest list is ready before the first NPC
		self:UnregisterEvent("PLAYER_ENTERING_WORLD")
		C_Timer.After(5, function()
			ns.Load()
		end)
		return
	end
	if not On() or ns.state ~= "ready" then
		return
	end
	local id = GetQuestID and GetQuestID()
	local title = GetTitleText and GetTitleText()
	if event == "GOSSIP_SHOW" then
		Gossip()
	elseif event == "QUEST_GREETING" then
		Greeting()
	elseif event == "QUEST_DETAIL" then
		if Ours(id, title, true) then
			AcceptQuest()
		end
	elseif event == "QUEST_PROGRESS" then
		if Ours(id, title) and IsQuestCompletable() then
			CompleteQuest()
		end
	elseif event == "QUEST_COMPLETE" then
		if Ours(id, title) then
			local choices = GetNumQuestChoices and GetNumQuestChoices() or 0
			if choices <= 1 then
				GetQuestReward(choices)
			else
				ns.Print("Pick your reward for " .. (title or "this quest") .. ".")
				-- say which choices are looks you haven't collected yet
				for i = 1, choices do
					local link = GetQuestItemLink and GetQuestItemLink("choice", i)
					local item = link and tonumber(link:match("item:(%d+)"))
					if item and ns.LookCollected(item) == false then
						ns.Print("  new look: " .. link)
					end
				end
			end
		end
	end
end)
