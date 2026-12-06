local ADDON, ns = ...

local ROW_H = 18
local LIST_W, QUEST_W, HEIGHT = 210, 400, 420

local frame, dungeonRows, questLines, selected
local entranceCheck

local COLORS = {
	available = "|cffffd100", -- yellow: go get it
	chain = "|cffff9933", -- orange: get the earlier step
	chainlog = "|cff33ccff", -- blue: earlier step is in your log
	inlog = "|cff33ff33", -- green: have it
	done = "|cff888888",
	level = "|cffff4444",
}

local function StatusText(id, st)
	local Q = ns.Q
	local name = Q(id, "name") or ("Quest " .. id)
	local lvl = tonumber(Q(id, "questLevel")) or 0
	local c = COLORS[st.status] or "|cffffffff"
	local tail
	if st.status == "available" then
		local g = ns.Giver(id)
		tail = g.map and ("from " .. g.name)
			or g.why == "item" and ("starts from " .. g.name)
			or g.why == "inside" and ("inside: " .. g.name)
			or "pickup unknown"
	elseif st.status == "chain" then
		tail = "first: " .. (Q(st.step, "name") or st.step) .. " (" .. ns.Giver(st.step).name .. ")"
	elseif st.status == "chainlog" then
		tail = "on earlier step: " .. (Q(st.step, "name") or st.step)
	elseif st.status == "inlog" then
		tail = "in log"
	elseif st.status == "done" then
		tail = "done"
	elseif st.status == "level" then
		tail = "needs level " .. st.level .. (st.step and (" (" .. (Q(st.step, "name") or st.step) .. ")") or "")
	end
	return string.format("%s[%d] %s|r |cffaaaaaa- %s|r", c, lvl, name, tail or "")
end

local function ShowQuests()
	for _, l in ipairs(questLines) do
		l:Hide()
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
			if st.pickup then
				need = need + 1
			end
		end
	end
	table.sort(rows, function(a, b)
		if a.lvl ~= b.lvl then
			return a.lvl < b.lvl
		end
		return a.id < b.id
	end)
	frame.questTitle:SetText(string.format("%s  |cffaaaaaa(%d to pick up)|r", selected.name, need))
	for i, r in ipairs(rows) do
		local l = questLines[i]
		if not l then
			l = frame.questChild:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			l:SetJustifyH("LEFT")
			l:SetWidth(QUEST_W - 30)
			l:SetWordWrap(false)
			l:SetPoint("TOPLEFT", 4, -(i - 1) * ROW_H)
			questLines[i] = l
		end
		l:SetText(StatusText(r.id, r.st))
		l:Show()
	end
	if #rows == 0 then
		local l = questLines[1]
		if l then
			l:SetText("|cffaaaaaaNo quests for this character.|r")
			l:Show()
		end
	end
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
			b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			b.text:SetPoint("LEFT", 4, 0)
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
		b.text:SetText(string.format("|cffaaaaaa%2d|r  %s", d.minLevel or 0, d.name))
		b:Show()
	end
	frame.listChild:SetHeight(math.max(1, #(ns.dungeons or {}) * ROW_H))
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
	frame:SetSize(LIST_W + QUEST_W + 30, HEIGHT + 70)
	frame:SetPoint("CENTER")
	frame:SetMovable(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	frame:SetFrameStrata("HIGH")
	frame:SetClampedToScreen(true)
	tinsert(UISpecialFrames, "DungeonQuestRouteFrame")
	if not frame.TitleText then
		frame.TitleText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		frame.TitleText:SetPoint("TOP", 0, -5)
	end
	frame.TitleText:SetText("Dungeon Quest Route")

	local list
	list, frame.listChild = Scroll(frame, LIST_W, HEIGHT)
	list:SetPoint("TOPLEFT", 10, -32)

	frame.questTitle = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	frame.questTitle:SetPoint("TOPLEFT", LIST_W + 16, -32)
	local quests
	quests, frame.questChild = Scroll(frame, QUEST_W, HEIGHT - 22)
	quests:SetPoint("TOPLEFT", LIST_W + 12, -54)

	local route = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	route:SetSize(150, 24)
	route:SetPoint("BOTTOMRIGHT", -12, 10)
	route:SetText("Route pickups")
	route:SetScript("OnClick", function()
		if selected then
			ns.Route(selected, entranceCheck:GetChecked())
		else
			ns.Print("Pick a dungeon first.")
		end
	end)

	local cancel = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	cancel:SetSize(100, 24)
	cancel:SetPoint("RIGHT", route, "LEFT", -6, 0)
	cancel:SetText("Stop route")
	cancel:SetScript("OnClick", ns.Cancel)

	entranceCheck = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
	entranceCheck:SetSize(24, 24)
	entranceCheck:SetPoint("BOTTOMLEFT", 12, 10)
	entranceCheck:SetChecked(DungeonQuestRouteDB.entrance ~= false)
	entranceCheck:SetScript("OnClick", function(self)
		DungeonQuestRouteDB.entrance = self:GetChecked() and true or false
	end)
	local label = entranceCheck:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	label:SetPoint("LEFT", entranceCheck, "RIGHT", 2, 0)
	label:SetText("End the route at the dungeon entrance")

	local legend = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	legend:SetPoint("BOTTOMLEFT", 14, 40)
	legend:SetText(COLORS.available .. "to pick up|r  " .. COLORS.chain .. "chain step first|r  "
		.. COLORS.chainlog .. "chain in progress|r  " .. COLORS.inlog .. "in log|r  "
		.. COLORS.level .. "level too low|r  " .. COLORS.done .. "done|r")

	frame:RegisterEvent("QUEST_LOG_UPDATE")
	frame:RegisterEvent("QUEST_TURNED_IN")
	frame:SetScript("OnEvent", function(self)
		if self:IsShown() and selected then
			ShowQuests()
		end
	end)
	dungeonRows, questLines = {}, {}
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
			-- the dungeon of the zone you're in, else the first one around your level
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
	if msg:sub(1, 6) == "route " or msg == "route" then
		local name = strtrim(msg:sub(7))
		ns.Load(function()
			local d = ns.Find(name ~= "" and name or GetRealZoneText()) or selected
			if d then
				ns.Route(d, DungeonQuestRouteDB.entrance ~= false)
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
