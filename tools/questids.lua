local dir = arg[1]
dofile(arg[2] .. "/cborlib.lua")
-- zone tables
local mods = {}
local function mod(n) mods[n] = mods[n] or { private = {} } return mods[n] end
mod("Expansions").Current, mod("Expansions").Wotlk, mod("Expansions").Cata = 1, 3, 4
QuestieLoader = { ImportModule = function(_, n) return mod(n) end, CreateModule = function(_, n) return mod(n) end }
function UnitFactionGroup() return "Horde" end
for _, f in ipairs({ "dungeons", "areaIdToUiMapId", "subZoneToParentZone" }) do dofile(dir .. "/support/Forever/Zones/" .. f .. ".lua") end
local p = mod("ZoneDB").private
local function Source(v) if type(v) == "table" then return v end local c = loadstring(v) setfenv(c, {}) return c() end
local area, parent, dungeons = Source(p.areaIdToUiMapId), Source(p.subZoneToParentZone), Source(p.dungeons)
local over = p.areaIdToUiMapIdOverride and Source(p.areaIdToUiMapIdOverride) or {}
local pover = p.subZoneToParentZoneOverride and Source(p.subZoneToParentZoneOverride) or {}
local function MapFor(a) local m = over[a] or area[a] if m then return m end local pa = pover[a] or parent[a] return pa and (over[pa] or area[pa]) end
local dArea, dName = {}, {}
for id, e in pairs(dungeons) do dArea[id] = e[1] for _, alt in ipairs(e[2] or {}) do dArea[alt] = e[1] end end
-- rows
local rows = { Quest = {}, Npc = {}, Object = {}, Item = {} }
for line in io.lines(dir .. "/QuestieDB_Forever.toc") do
  local k, id, f, v = line:match('^## X%-(%a+)%-(%d+)%-(%w+): (.*)$')
  if k and rows[k] then id = tonumber(id) rows[k][id] = rows[k][id] or {} rows[k][id][f] = v end
end
local cache = {}
local function F(kind, id, f)
  local r = rows[kind][id] if not r then return nil end
  local key = kind .. id .. f
  if cache[key] == nil then
    local v = r[tostring(f)]
    if v then local ok, val = pcall(cbor, unb64(v), 1) cache[key] = ok and val or false
    else
      local s = r.S and select(2, pcall(cbor, unb64(r.S), 1))
      if type(s) == 'table' then
        -- scalar row: name first, then [index]=value
        if f == 1 then cache[key] = s[1] or false else cache[key] = s[f] == nil and false or s[f] end
      else cache[key] = false end
    end
  end
  return cache[key] or nil
end
local function Spots(kind, id, field)
  local out, inside = 0, 0
  local sp = F(kind, id, field)
  if type(sp) ~= 'table' then return 0, 0 end
  for a, pts in pairs(sp) do
    if dArea[a] then inside = inside + 1
    elseif MapFor(a) then for _, q in ipairs(pts) do if type(q[1]) == 'number' and q[1] >= 0 then out = out + 1 end end end
  end
  return out, inside
end
local NPC_SPAWNS, OBJ_SPAWNS = 7, 4
-- dungeon quests and their chains
local todo, seen, list = {}, {}, {}
for id, r in pairs(rows.Quest) do
  local z = F("Quest", id, 17)
  if type(z) == 'number' and dArea[z] then todo[#todo + 1] = { id = id, dungeon = dArea[z] } end
end
while #todo > 0 do
  local t = table.remove(todo)
  if not seen[t.id] and rows.Quest[t.id] then
    seen[t.id] = true
    list[#list + 1] = t
    for _, f in ipairs({ 12, 13 }) do
      local pre = F("Quest", t.id, f)
      if type(pre) == 'table' then for _, x in ipairs(pre) do todo[#todo + 1] = { id = x, dungeon = t.dungeon, chain = true } end end
    end
  end
end
table.sort(list, function(a, b) if a.dungeon ~= b.dungeon then return a.dungeon < b.dungeon end return a.id < b.id end)
local function name(kind, id) local n = F(kind, id, 1) return type(n) == 'string' and n or (kind .. id) end
local problems = 0
for _, t in ipairs(list) do
  local id, issues = t.id, {}
  local obj = F("Quest", id, 10)
  local entries = {}
  if type(obj) == 'table' then
    for _, row in ipairs(type(obj[1]) == 'table' and obj[1] or {}) do local n, i = Spots("Npc", row[1], NPC_SPAWNS) n = n + i entries[#entries+1] = { n = (row[2] ~= 'nil' and row[2]) or name("Npc", row[1]), spots = n } end
    for _, row in ipairs(type(obj[2]) == 'table' and obj[2] or {}) do local n, i = Spots("Object", row[1], OBJ_SPAWNS) n = n + i entries[#entries+1] = { n = (row[2] ~= 'nil' and row[2]) or name("Object", row[1]), spots = n } end
    for _, row in ipairs(type(obj[3]) == 'table' and obj[3] or {}) do
      local n = 0
      local nd, od = F("Item", row[1], 2), F("Item", row[1], 3)
      for _, x in ipairs(type(nd) == 'table' and nd or {}) do local a, b = Spots("Npc", x, NPC_SPAWNS) n = n + a + b end
      for _, x in ipairs(type(od) == 'table' and od or {}) do local a, b = Spots("Object", x, OBJ_SPAWNS) n = n + a + b end
      entries[#entries+1] = { n = (row[2] ~= 'nil' and row[2]) or name("Item", row[1]), spots = n, item = true }
    end
  end
  local seenN = {}
  for _, e in ipairs(entries) do
    if seenN[e.n] then issues[#issues+1] = "same-name objectives '" .. e.n .. "'" end
    seenN[e.n] = true
    if e.spots == 0 then issues[#issues+1] = "no location for objective '" .. e.n .. "'" end
  end
  local starts = F("Quest", id, 2)
  local sn, si = 0, 0
  if type(starts) == 'table' then
    for _, x in ipairs(type(starts[1]) == 'table' and starts[1] or {}) do local a, b = Spots("Npc", x, NPC_SPAWNS) sn, si = sn + a, si + b end
    for _, x in ipairs(type(starts[2]) == 'table' and starts[2] or {}) do local a, b = Spots("Object", x, OBJ_SPAWNS) sn, si = sn + a, si + b end
    if type(starts[3]) == 'table' and starts[3][1] then sn = sn + 1 end
  end
  if sn == 0 and si == 0 then issues[#issues+1] = "no location for quest giver" end
  local fin = F("Quest", id, 3)
  local fnn, fi = 0, 0
  if type(fin) == 'table' then
    for _, x in ipairs(type(fin[1]) == 'table' and fin[1] or {}) do local a, b = Spots("Npc", x, NPC_SPAWNS) fnn, fi = fnn + a, fi + b end
    for _, x in ipairs(type(fin[2]) == 'table' and fin[2] or {}) do local a, b = Spots("Object", x, OBJ_SPAWNS) fnn, fi = fnn + a, fi + b end
  end
  if fnn == 0 and fi == 0 then issues[#issues+1] = "no location for turn-in" end
  if #issues > 0 then
    problems = problems + 1
    -- (issues not printed)
  end
end
local o = io.open(arg[3], "w") for _, t in ipairs(list) do o:write(t.id, string.char(10)) end o:close()
