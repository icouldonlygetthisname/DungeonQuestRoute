local ADDON, ns = ...

local ROW_H = 20
local LIST_W, QUEST_W, LIST_H = 230, 440, 370

local frame, dungeonRows, questRows, selected, routeButton
local entranceCheck
local ticked = {} -- dungeons ticked for the route (by name)

local COLORS = {
	available = "|cffffd100", -- yellow: go get it
	chain = "|cffff9933", -- orange: get the earlier step
	chainlog = "|cff33ccff", -- blue: earlier step is in your log
	inlog = "|cff33ff33", -- green: have it
	done = "|cff888888",
	level = "|cffff4444",
	otherdungeon = "|cffff4444", -- red: the chain goes through another dungeon's quest
}

local function Skip()
	DungeonQuestRouteDB.skip = DungeonQuestRouteDB.skip or {}
	return DungeonQuestRouteDB.skip
end

local function GiverText(g)
	return g.map and ("from " .. g.name .. (g.tips and g.tips[1] and (" - " .. g.tips[1]) or ""))
		or g.why == "item" and ("starts from " .. g.name)
		or g.why == "inside" and ("inside the dungeon: " .. g.name)
		or ("no known spot: " .. g.name)
end

local function StatusText(id, st)
	local Q = ns.Q
	local name = Q(id, "name") or ("Quest " .. id)
	local lvl = tonumber(Q(id, "questLevel")) or 0
	local c = COLORS[st.status] or "|cffffffff"
	local tail
	if st.status == "available" then
		tail = GiverText(ns.Giver(id))
	elseif st.status == "chain" then
		tail = "first get " .. (Q(st.step, "name") or st.step) .. ", " .. GiverText(ns.Giver(st.step))
	elseif st.status == "chainlog" then
		local n = ns.Next(st.step)
		tail = "finish " .. (Q(st.step, "name") or st.step)
			.. (n and (n.complete and (" - turn in" .. (n.npc and (" at " .. n.name) or "") .. (n.tips and n.tips[1] and (" - " .. n.tips[1]) or ""))
				or (" - objective" .. (n.objective and (": " .. n.name .. (n.via and (" (" .. n.via.text .. ")") or "") .. (n.tips and n.tips[1] and (" - " .. n.tips[1]) or "")) or " (game marker)"))) or " - objective location unknown, check the quest log")
	elseif st.status == "inlog" then
		tail = "in log"
	elseif st.status == "done" then
		tail = "done"
	elseif st.status == "otherdungeon" then
		tail = "needs " .. (Q(st.step, "name") or st.step) .. " in " .. st.dungeon .. " first"
			.. (st.level and (" (level " .. st.level .. ")") or "") .. (st.inlog and ", in your log" or "")
	elseif st.status == "level" then
		tail = "needs level " .. st.level .. (st.step and (" (" .. (Q(st.step, "name") or st.step) .. ")") or "")
	end
	return string.format("%s[%d] %s|r |cffaaaaaa- %s|r", c, lvl, name, tail or "")
end

local function TickedList()
	local list = {}
	for _, d in ipairs(ns.dungeons or {}) do
		if ticked[d.name] then
			list[#list + 1] = d
		end
	end
	return list
end

local function UpdateRouteButton()
	local n = #TickedList()
	if n > 0 then
		routeButton:SetText(string.format("Route %d dungeon%s", n, n == 1 and "" or "s"))
	else
		routeButton:SetText("Route this dungeon")
	end
end

local function QuestRow(i)
	local r = questRows[i]
	if r then
		return r
	end
	r = CreateFrame("Frame", nil, frame.questChild)
	r:SetSize(QUEST_W - 30, ROW_H)
	r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
	r.check = CreateFrame("CheckButton", nil, r, "UICheckButtonTemplate")
	r.check:SetSize(20, 20)
	r.check:SetPoint("LEFT", 0, 0)
	r.check:SetScript("OnClick", function(self)
		Skip()[r.id] = (not self:GetChecked()) or nil
	end)
	r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	r.text:SetPoint("LEFT", 22, 0)
	r.text:SetPoint("RIGHT", 0, 0)
	r.text:SetJustifyH("LEFT")
	r.text:SetWordWrap(false)
	r:EnableMouse(true)
	r:SetScript("OnEnter", function(self)
		if self.tipLines then
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			for i, l in ipairs(self.tipLines) do
				if i == 1 then
					GameTooltip:AddLine(l)
				else
					GameTooltip:AddLine(l, 1, 1, 1, true)
				end
			end
			GameTooltip:Show()
		end
	end)
	r:SetScript("OnLeave", GameTooltip_Hide)
	questRows[i] = r
	return r
end

local function ShowQuests()
	for _, r in ipairs(questRows) do
		r:Hide()
	end
	if not selected then
		frame.questTitle:SetText("Pick a dungeon")
		return
	end
	ns.RefreshLog()
	local rows, need = {}, 0
	for _, id in ipairs(selected.quests) do
		local st = ns.Status(id)
		if st.status ~= "hidden" then
			rows[#rows + 1] = { id = id, st = st, lvl = tonumber(ns.Q(id, "questLevel")) or 0 }
		end
	end
	table.sort(rows, function(a, b)
		if a.lvl ~= b.lvl then
			return a.lvl < b.lvl
		end
		return a.id < b.id
	end)
	local skip = Skip()
	for i, row in ipairs(rows) do
		local r = QuestRow(i)
		r.id = row.id
		local text = StatusText(row.id, row.st)
		local looks
		if ns.TransmogRun() then
			if not ns.rewards then
				looks = "|cff888888(reading rewards...)|r"
			else
				local new, total, unknown = ns.Looks(row.id)
				if new > 0 then
					looks = string.format("|cffa335ee+%d new look%s|r", new, new == 1 and "" or "s")
				elseif unknown > 0 then
					looks = "|cff888888(looks loading)|r"
				elseif total > 0 then
					looks = "|cff888888looks collected|r"
				else
					looks = "|cff888888no gear|r"
				end
			end
		end
		r.text:SetText(looks and (looks .. " " .. text) or text)
		-- hover: the step's directions in full
		r.tipLines = nil
		if row.st.status == "chainlog" then
			local n = ns.Next(row.st.step)
			if n then
				r.tipLines = {}
				if n.via then
					r.tipLines[#r.tipLines + 1] = "First: " .. n.via.text .. (n.via.tip and (" - " .. n.via.tip) or "")
				end
				r.tipLines[#r.tipLines + 1] = n.name
				for _, t in ipairs(n.tips or {}) do
					r.tipLines[#r.tipLines + 1] = t
				end
			end
		elseif row.st.pickup then
			local g = ns.Giver(row.st.pickup)
			if g.tips or g.via then
				r.tipLines = { g.name }
				if g.via then
					r.tipLines[#r.tipLines + 1] = "First: " .. g.via.text .. (g.via.tip and (" - " .. g.via.tip) or "")
				end
				for _, t in ipairs(g.tips or {}) do
					r.tipLines[#r.tipLines + 1] = t
				end
			end
		end
		if ns.TransmogRun() and ns.rewards and ns.rewards[row.id] then
			local _, _, _, list = ns.Looks(row.id)
			r.tipLines = r.tipLines or { ns.Q(row.id, "name") or ("Quest " .. row.id) }
			r.tipLines[#r.tipLines + 1] = " "
			r.tipLines[#r.tipLines + 1] = "Rewards:"
			for _, it in ipairs(list) do
				local name = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(it.item)) or ("item " .. it.item)
				local mark = it.collected == false and "|cffa335ee new look|r" or it.collected and "|cff888888 collected|r" or ""
				r.tipLines[#r.tipLines + 1] = name .. mark
			end
		end
		-- a tick box only where there is a giver to route to
		local g = row.st.pickup and ns.Giver(row.st.pickup)
			or row.st.status == "chainlog" and ns.Next(row.st.step)
		if g and g.map then
			r.check:Show()
			r.check:SetChecked(not skip[row.id])
			if not skip[row.id] then
				need = need + 1
			end
		else
			r.check:Hide()
		end
		r:Show()
	end
	if #rows == 0 then
		local r = QuestRow(1)
		r.check:Hide()
		r.text:SetText("|cffaaaaaaNo quests for this character.|r")
		r:Show()
	end
	frame.questTitle:SetText(string.format("%s  |cffaaaaaa(%d to pick up)|r", selected.name, need))
	frame.questChild:SetHeight(math.max(1, #rows * ROW_H))
end

local function Select(d)
	selected = d
	for _, b in ipairs(dungeonRows) do
		b.sel:SetShown(b.dungeon == d)
	end
	ShowQuests()
end

local function BuildDungeonList()
	for i, d in ipairs(ns.dungeons or {}) do
		local b = dungeonRows[i]
		if not b then
			b = CreateFrame("Button", nil, frame.listChild)
			b:SetSize(LIST_W - 30, ROW_H)
			b:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
			b.check = CreateFrame("CheckButton", nil, b, "UICheckButtonTemplate")
			b.check:SetSize(20, 20)
			b.check:SetPoint("LEFT", 0, 0)
			b.check:SetScript("OnClick", function(self)
				ticked[b.dungeon.name] = self:GetChecked() or nil
				UpdateRouteButton()
			end)
			b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			b.text:SetPoint("LEFT", 22, 0)
			b.text:SetJustifyH("LEFT")
			b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
			b.sel = b:CreateTexture(nil, "BACKGROUND")
			b.sel:SetAllPoints()
			b.sel:SetColorTexture(1, 0.82, 0, 0.18)
			b.sel:Hide()
			b:SetScript("OnClick", function(self)
				Select(self.dungeon)
			end)
			dungeonRows[i] = b
		end
		b.dungeon = d
		b.check:SetChecked(ticked[d.name] == true)
		local count = ""
		if ns.TransmogRun() and ns.rewards then
			if i == 1 then ns.RefreshLog() end
			local n = 0
			for _, q in ipairs(d.quests) do
				local st = ns.Status(q)
				if st.status ~= "done" and st.status ~= "hidden" and ns.Looks(q) > 0 then
					n = n + 1
				end
			end
			count = n > 0 and string.format("  |cffa335ee(%d)|r", n) or "  |cff888888(-)|r"
		end
		b.text:SetText(string.format("|cffaaaaaa%2d|r  %s%s", d.minLevel or 0, d.name, count))
		b:Show()
	end
	frame.listChild:SetHeight(math.max(1, #(ns.dungeons or {}) * ROW_H))
	UpdateRouteButton()
end

local function Scroll(parent, w, h)
	local sf = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
	sf:SetSize(w - 26, h)
	local child = CreateFrame("Frame", nil, sf)
	child:SetSize(w - 26, 1)
	sf:SetScrollChild(child)
	return sf, child
end

local function Create()
	frame = CreateFrame("Frame", "DungeonQuestRouteFrame", UIParent, "BasicFrameTemplateWithInset")
	frame:SetSize(LIST_W + QUEST_W + 30, LIST_H + 110)
	frame:SetPoint("CENTER")
	frame:SetMovable(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	frame:SetFrameStrata("HIGH")
	frame:SetClampedToScreen(true)
	tinsert(UISpecialFrames, "DungeonQuestRouteFrame")
	frame.TitleText:SetText("Dungeon Quest Route")

	local hint = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("TOPLEFT", 14, -30)
	hint:SetText("Tick dungeons to route together. Click a name to see its quests.")

	local tmog = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
	tmog:SetSize(22, 22)
	tmog:SetPoint("TOPRIGHT", -120, -26)
	tmog:SetChecked(ns.TransmogRun())
	tmog:SetScript("OnClick", function(self)
		DungeonQuestRouteDB.transmog = self:GetChecked() and true or false
		BuildDungeonList()
		ShowQuests()
	end)
	tmog:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Transmog run")
		GameTooltip:AddLine("For coming back overleveled: shows which quest rewards are looks you haven't collected, routes only quests with something new, follows chains through other dungeons (stopping at their entrance) and auto-accepts quests of any level.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	tmog:SetScript("OnLeave", GameTooltip_Hide)
	local tmogLabel = tmog:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	tmogLabel:SetPoint("LEFT", tmog, "RIGHT", 2, 0)
	tmogLabel:SetText("|cffa335eeTransmog run|r")

	local list
	list, frame.listChild = Scroll(frame, LIST_W, LIST_H)
	list:SetPoint("TOPLEFT", 10, -50)

	frame.questTitle = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	frame.questTitle:SetPoint("TOPLEFT", LIST_W + 16, -50)
	local quests
	quests, frame.questChild = Scroll(frame, QUEST_W, LIST_H - 24)
	quests:SetPoint("TOPLEFT", LIST_W + 12, -74)

	local legend = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	legend:SetPoint("BOTTOMLEFT", 14, 42)
	legend:SetText(COLORS.available .. "to pick up|r   " .. COLORS.chain .. "chain step first|r   "
		.. COLORS.chainlog .. "chain in progress|r   " .. COLORS.inlog .. "in log|r   "
		.. COLORS.level .. "level too low|r   " .. COLORS.done .. "done|r")

	routeButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	routeButton:SetSize(160, 24)
	routeButton:SetPoint("BOTTOMRIGHT", -12, 10)
	routeButton:SetScript("OnClick", function()
		local list = TickedList()
		if #list == 0 and selected then
			list = { selected }
		end
		if #list == 0 then
			return ns.Print("Pick a dungeon first.")
		end
		ns.Route(list, entranceCheck:GetChecked(), Skip())
	end)

	local cancel = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	cancel:SetSize(90, 24)
	cancel:SetPoint("RIGHT", routeButton, "LEFT", -6, 0)
	cancel:SetText("Stop route")
	cancel:SetScript("OnClick", ns.Cancel)

	local clear = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	clear:SetSize(90, 24)
	clear:SetPoint("RIGHT", cancel, "LEFT", -6, 0)
	clear:SetText("Untick all")
	clear:SetScript("OnClick", function()
		wipe(ticked)
		BuildDungeonList()
	end)

	entranceCheck = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
	entranceCheck:SetSize(24, 24)
	entranceCheck:SetPoint("BOTTOMLEFT", 12, 10)
	entranceCheck:SetChecked(DungeonQuestRouteDB.entrance ~= false)
	entranceCheck:SetScript("OnClick", function(self)
		DungeonQuestRouteDB.entrance = self:GetChecked() and true or false
	end)
	local label = entranceCheck:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	label:SetPoint("LEFT", entranceCheck, "RIGHT", 2, 0)
	label:SetText("End at the dungeon entrance")

	local autoCheck = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
	autoCheck:SetSize(24, 24)
	autoCheck:SetPoint("LEFT", label, "RIGHT", 12, 0)
	autoCheck:SetChecked(DungeonQuestRouteDB.autoQuest ~= false)
	autoCheck:SetScript("OnClick", function(self)
		DungeonQuestRouteDB.autoQuest = self:GetChecked() and true or false
	end)
	autoCheck:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Auto accept and hand in")
		GameTooltip:AddLine("Only dungeon quests and the steps of their chains. Never picks a reward when there's a choice. Hold Shift at the NPC to do it yourself.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	autoCheck:SetScript("OnLeave", GameTooltip_Hide)
	local autoLabel = autoCheck:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	autoLabel:SetPoint("LEFT", autoCheck, "RIGHT", 2, 0)
	autoLabel:SetText("Auto accept / hand in")

	local resumeCheck = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
	resumeCheck:SetSize(24, 24)
	resumeCheck:SetPoint("TOPRIGHT", -265, -26) -- beside Transmog run; the bottom row is full
	resumeCheck:SetChecked(DungeonQuestRouteDB.resume == true)
	resumeCheck:SetScript("OnClick", function(self)
		DungeonQuestRouteDB.resume = self:GetChecked() and true or false
	end)
	resumeCheck:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Continue after reload")
		GameTooltip:AddLine("If a route was running when you reloaded or logged out, start it again when you log back in. Only while RestedXP and Zygor are shut (not loaded, or their guide window hidden).", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	resumeCheck:SetScript("OnLeave", GameTooltip_Hide)
	local resumeLabel = resumeCheck:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	resumeLabel:SetPoint("LEFT", resumeCheck, "RIGHT", 2, 0)
	resumeLabel:SetText("Continue after reload")

	frame:RegisterEvent("QUEST_LOG_UPDATE")
	frame:RegisterEvent("QUEST_TURNED_IN")
	frame:SetScript("OnEvent", function(self)
		if self:IsShown() and selected then
			ShowQuests()
		end
	end)
	dungeonRows, questRows = {}, {}
	ns.onRewards = function()
		if frame:IsShown() and ns.dungeons then
			BuildDungeonList()
			ShowQuests()
		end
	end
end

local function Open(arg)
	if not frame then
		Create()
	end
	frame:Show()
	if ns.state ~= "ready" then
		frame.questTitle:SetText("Reading QuestieDB...")
	end
	ns.Load(function()
		if ns.state == "missing" then
			frame.questTitle:SetText("|cffff4444QuestieDB is not installed or enabled.|r")
			return
		elseif ns.state == "failed" then
			frame.questTitle:SetText("|cffff4444This QuestieDB version can't be read (" .. tostring(ns.failReason) .. ").|r")
			return
		end
		BuildDungeonList()
		local d = ns.Find(arg) or selected
		if not d then
			-- the dungeon of the zone you're in, else the last one at or below your level
			local level = UnitLevel("player")
			for _, x in ipairs(ns.dungeons) do
				if x.name == GetRealZoneText() then
					d = x
					break
				end
			end
			if not d then
				for _, x in ipairs(ns.dungeons) do
					if x.minLevel <= level then
						d = x
					end
				end
			end
		end
		Select(d)
	end)
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(_, _, name)
	if name == ADDON then
		DungeonQuestRouteDB = DungeonQuestRouteDB or {}
	end
end)

SLASH_DUNGEONQUESTROUTE1 = "/dqr"
SLASH_DUNGEONQUESTROUTE2 = "/dungeonquests"
SlashCmdList.DUNGEONQUESTROUTE = function(msg)
	msg = strtrim(msg or "")
	if msg == "stop" then
		return ns.Cancel()
	end
	if msg == "plan" then
		-- what Route would send, without sending it
		ns.Load(function()
			local list = TickedList and #TickedList() > 0 and TickedList() or { selected or ns.Find(GetRealZoneText()) }
			if not list[1] then
				return ns.Print("Pick a dungeon in /dqr first.")
			end
			local plan = ns.Plan(list, Skip())
			for i, s in ipairs(plan.stops) do
				local info = C_Map.GetMapInfo(s.map)
				ns.Print(string.format("%d. %s%s - %s %.1f, %.1f - %s", i, s.chain and "[chain] " or "", s.giver,
					info and info.name or s.map, s.x * 100, s.y * 100, table.concat(s.quests, "; ")))
			end
			for _, s in ipairs(plan.skipped) do
				ns.Print("  not routed: " .. s.name .. " (" .. tostring(s.why) .. ")")
			end
			if not plan.stops[1] then
				ns.Print("No stops.")
			end
		end)
		return
	end
	if msg:sub(1, 6) == "route " or msg == "route" then
		local name = strtrim(msg:sub(7))
		ns.Load(function()
			local d = ns.Find(name ~= "" and name or GetRealZoneText()) or selected
			if d then
				ns.Route({ d }, DungeonQuestRouteDB.entrance ~= false, Skip())
			else
				ns.Print("Which dungeon? /dqr route <name>")
			end
		end)
		return
	end
	if frame and frame:IsShown() and msg == "" then
		frame:Hide()
	else
		Open(msg)
	end
end
