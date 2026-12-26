--════════════════════════════════════════════════════════════════
--  FISCH AUTOFARM v2.2  ▸  Delta (Android)
--  loadstring-ready · measured spot routing · multi-signal verify
--════════════════════════════════════════════════════════════════

if getgenv then
    local prev = getgenv().__fischV22
    if prev and prev.destroy then pcall(prev.destroy) end
end

local Players = game:GetService("Players")
local VIM     = game:GetService("VirtualInputManager")
local UIS     = game:GetService("UserInputService")
local HS      = game:GetService("HttpService")
local LP      = Players.LocalPlayer
local PGUI    = LP:WaitForChild("PlayerGui")

local function cam() return workspace.CurrentCamera end
local function rnd(a, b) return a + math.random() * (b - a) end

--────────────────────────────────────────────────────────────────
--  CONFIG
--────────────────────────────────────────────────────────────────
local DEFAULTS = {
    sellEvery = 15, humanize = 1, autoSell = true, autoRod = true,
    antiAfk = true, minigame = true, snap = true, autoSpot = true,
    levelGoal = 0, tolerance = 3, recheck = 20, biteTimeout = 13,
    castTimeout = 1.6, minigameWindow = 9, sellAttempts = 3,
    stallReset = 45, sellCooldown = 60,
}

local LIMITS = {
    sellEvery = { 3, 200 }, humanize = { 0, 2 }, levelGoal = { 0, 500 },
    tolerance = { 0, 15 }, recheck = { 8, 120 }, biteTimeout = { 5, 25 },
    castTimeout = { 0.8, 4 }, minigameWindow = { 3, 20 },
    sellAttempts = { 1, 6 }, stallReset = { 20, 180 }, sellCooldown = { 10, 300 },
}

local C = {}
for k, v in pairs(DEFAULTS) do C[k] = v end

local function validate()
    for k, range in pairs(LIMITS) do
        C[k] = math.clamp(math.floor((tonumber(C[k]) or DEFAULTS[k]) + 0.5), range[1], range[2])
    end
    C.humanize = math.clamp(tonumber(C.humanize) or 1, 0, 2)
    for _, k in ipairs({ "autoSell", "autoRod", "antiAfk", "minigame", "snap", "autoSpot" }) do
        C[k] = C[k] and true or false
    end
end

--────────────────────────────────────────────────────────────────
--  STATE
--────────────────────────────────────────────────────────────────
local S = {
    running = false, paused = false, gen = 0, epoch = 0, status = "idle",
    catches = 0, misses = 0, unknowns = 0, failedCasts = 0, sells = 0,
    sellFails = 0, respawns = 0, levelUps = 0, switches = 0, sinceSell = 0,
    sellFailStreak = 0, sessionStart = os.clock(), lastProgress = os.clock(),
    skipSellUntil = 0, lastRecheck = 0, goalHit = false, coins = nil,
    spot = nil, rod = "—", level = nil, history = {},
    uiMoved = false, uiPos = nil,
}

local subs = {}
local function on(fn) subs[#subs + 1] = fn; return fn end
local function notify() for _, fn in ipairs(subs) do pcall(fn, S) end end

local function log(msg, kind)
    S.history[#S.history + 1] = { msg = msg, kind = kind or "info" }
    if #S.history > 30 then table.remove(S.history, 1) end
    notify()
end

local function setStatus(msg) S.status = msg; notify() end

-- forward declaration: checkGoal() runs before Core methods exist
local Core = {}

--────────────────────────────────────────────────────────────────
--  UTILS
--────────────────────────────────────────────────────────────────
local function vpCenter()
    local c = cam()
    local vs = c and c.ViewportSize or Vector2.new(1280, 720)
    return math.floor(vs.X * 0.5), math.floor(vs.Y * 0.5)
end

local function click(down)
    local x, y = vpCenter()
    if C.humanize > 0 then
        x = x + math.floor(math.random(-28, 28) * C.humanize)
        y = y + math.floor(math.random(-18, 18) * C.humanize)
    end
    pcall(function()
        VIM:SendMouseMoveEvent(x, y, game, 0)
        VIM:SendMouseButtonEvent(x, y, 0, down, game, 0)
    end)
end

local function humanWait(a, b)
    if C.humanize == 0 then task.wait(a)
    else task.wait(rnd(a, b) * (0.65 + C.humanize * 0.35)) end
end

local function hrp()
    local ch = LP.Character
    return ch and ch:FindFirstChild("HumanoidRootPart")
end

local function alive(epoch) return S.running and S.epoch == epoch end

--────────────────────────────────────────────────────────────────
--  STAT READERS
--────────────────────────────────────────────────────────────────
local function readStat(keys)
    local ls = LP:FindFirstChild("leaderstats")
    if ls then
        for _, c in ipairs(ls:GetChildren()) do
            local n = c.Name:lower()
            for _, k in ipairs(keys) do
                if n:find(k) then
                    local v = tonumber(c.Value) or tonumber(c.Text)
                    if v then return v end
                end
            end
        end
    end
    for _, holder in ipairs({ LP, LP.Character }) do
        if holder then
            for _, k in ipairs(keys) do
                local v = holder:GetAttribute(k)
                if typeof(v) == "number" then return v end
            end
        end
    end
    return nil
end

local function readLevel()
    local v = readStat({ "level", "lvl" })
    if v then return v end
    local out
    pcall(function()
        for _, d in ipairs(PGUI:GetDescendants()) do
            if d:IsA("TextLabel") and d.Visible then
                local m = d.Text:match("[Ll]v%.?%s*(%d+)") or d.Text:match("[Ll]evel%s*(%d+)")
                if m then out = tonumber(m); break end
            end
        end
    end)
    return out
end

local function coins() return readStat({ "coin", "cash", "money", "gold" }) end
local function xp()    return readStat({ "xp", "exp" }) end

local function refreshCoins()
    local c = coins()
    if c then S.coins = c end
    return c
end

local function inventoryCount()
    local bp = LP:FindFirstChild("Backpack")
    local n = 0
    if bp then
        for _, c in ipairs(bp:GetChildren()) do
            if c:IsA("Tool") then n += 1 end
        end
    end
    return n
end

-- toast/notification scan used by both catch and sell verification
local TOASTS = {
    catch = { "caught", "you caught", "landed" },
    sell   = { "sold", "sell complete", "received" },
}

local function findToast(kind)
    local words = TOASTS[kind]
    local hit = nil
    pcall(function()
        for _, d in ipairs(PGUI:GetDescendants()) do
            if d:IsA("TextLabel") and d.Visible and #d.Text < 90 then
                local t = d.Text:lower()
                for _, w in ipairs(words) do
                    if t:find(w) then hit = d.Text; break end
                end
            end
        end
    end)
    return hit
end

--────────────────────────────────────────────────────────────────
--  LOCATION DATABASE + MEASURED PERFORMANCE
--────────────────────────────────────────────────────────────────
local SPOTS = {
    ["Moosewood Shallows"] = { lvl = 1,  xp = 10,  risk = 0, pos = Vector3.new(340, 6, 210),        sell = Vector3.new(300, 8, 160) },
    ["Moosewood Pier"]     = { lvl = 2,  xp = 14,  risk = 0, pos = Vector3.new(410, 5, 120),        sell = Vector3.new(300, 8, 160) },
    ["Roslit Bay Reef"]    = { lvl = 6,  xp = 26,  risk = 1, pos = Vector3.new(-1440, 6, 1050),     sell = Vector3.new(-1420, 8, 980) },
    ["Roslit Deep Edge"]   = { lvl = 9,  xp = 34,  risk = 2, pos = Vector3.new(-1560, 6, 1180),     sell = Vector3.new(-1420, 8, 980) },
    ["Sunstone Quarry"]    = { lvl = 12, xp = 46,  risk = 1, pos = Vector3.new(1480, 10, -1450),    sell = Vector3.new(1440, 12, -1400) },
    ["Terrapin Coast"]     = { lvl = 15, xp = 56,  risk = 1, pos = Vector3.new(660, 8, -1840),      sell = Vector3.new(620, 10, -1800) },
    ["Snowcap Shelf"]      = { lvl = 18, xp = 68,  risk = 2, pos = Vector3.new(2440, 12, 1320),     sell = Vector3.new(2400, 14, 1260) },
    ["Snowcap Ice Hole"]   = { lvl = 21, xp = 78,  risk = 3, pos = Vector3.new(2580, 16, 1420),     sell = Vector3.new(2400, 14, 1260) },
    ["Mushgrove Swamp"]    = { lvl = 24, xp = 90,  risk = 2, pos = Vector3.new(-1780, 8, -1420),    sell = Vector3.new(-1740, 10, -1380) },
    ["Forsaken Shores"]    = { lvl = 27, xp = 102, risk = 3, pos = Vector3.new(-2860, 10, 940),     sell = Vector3.new(-2820, 12, 900) },
    ["Vertigo Trench"]     = { lvl = 30, xp = 116, risk = 3, pos = Vector3.new(-3120, 40, 1480),    sell = Vector3.new(-2820, 12, 900) },
    ["Cursed Shipwreck"]   = { lvl = 33, xp = 130, risk = 4, pos = Vector3.new(-3240, 12, 1720),    sell = Vector3.new(-2820, 12, 900) },
    ["Ancient Isle"]       = { lvl = 36, xp = 146, risk = 3, pos = Vector3.new(3120, 14, -2320),    sell = Vector3.new(3080, 16, -2280) },
    ["Ancient Ruins Pool"] = { lvl = 39, xp = 160, risk = 4, pos = Vector3.new(3280, 20, -2460),    sell = Vector3.new(3080, 16, -2280) },
    ["Frigid Caverns"]     = { lvl = 42, xp = 176, risk = 4, pos = Vector3.new(1980, 60, 2760),     sell = Vector3.new(1940, 62, 2720) },
    ["Brine Pool"]         = { lvl = 45, xp = 192, risk = 4, pos = Vector3.new(-1240, -460, 2100),  sell = Vector3.new(-1200, -458, 2060) },
    ["The Depths"]         = { lvl = 48, xp = 210, risk = 5, pos = Vector3.new(-1240, -520, 2240),  sell = Vector3.new(-1200, -518, 2200) },
    ["Abyssal Shelf"]      = { lvl = 52, xp = 230, risk = 5, pos = Vector3.new(-1380, -560, 2380),  sell = Vector3.new(-1200, -518, 2200) },
    ["Keepers Altar"]      = { lvl = 56, xp = 252, risk = 5, pos = Vector3.new(420, 90, 3180),      sell = Vector3.new(380, 92, 3140) },
    ["Volcanic Vents"]     = { lvl = 60, xp = 276, risk = 6, pos = Vector3.new(1560, 34, -3180),    sell = Vector3.new(1520, 36, -3140) },
    ["Frozen Abyss"]       = { lvl = 65, xp = 300, risk = 6, pos = Vector3.new(2760, -180, 3040),   sell = Vector3.new(2720, -178, 3000) },
}

for _, d in pairs(SPOTS) do d.perf = { xp = 0, sec = 0, n = 0, misses = 0 } end

local function currentSpot() return S.spot and SPOTS[S.spot] or nil end

-- static weight, adjusted by observed yield once enough samples exist
local function scoreOf(spot)
    if not spot then return 0 end
    local base = (spot.xp or 10) * (1 - (spot.risk or 0) * 0.12)
    local p = spot.perf
    if not p or p.n < 2 or p.sec <= 0 then return base end

    local rate = p.xp / p.sec
    local sumRate, count = 0, 0
    for _, d in pairs(SPOTS) do
        local q = d.perf
        if q and q.n >= 2 and q.sec > 0 then
            sumRate += q.xp / q.sec
            count += 1
        end
    end
    if count == 0 or sumRate == 0 then return base end

    local relative = rate / (sumRate / count)
    local missRate = p.misses / math.max(p.n + p.misses, 1)
    local measured = base * relative * (1 - missRate * 0.5)
    local weight = math.min(p.n / 6, 1)
    return base * (1 - weight) + measured * weight
end

local function recordPerf(name, xpGain, seconds, missed)
    local d = name and SPOTS[name]
    if not d then return end
    local p = d.perf
    p.sec += seconds
    if xpGain and xpGain > 0 then p.xp += xpGain end
    if missed then p.misses += 1 else p.n += 1 end
end

local function pickBest(level)
    if not level then return nil end
    local best, bestScore = nil, -1
    for name, d in pairs(SPOTS) do
        if (d.lvl or 1) <= level + C.tolerance then
            local s = scoreOf(d)
            if s > bestScore then best, bestScore = name, s end
        end
    end
    return best, bestScore
end

local function autoSpotTick()
    if not C.autoSpot or S.paused then return end
    if os.clock() - S.lastRecheck < C.recheck then return end
    S.lastRecheck = os.clock()
    if not S.level then return end

    local best, bestScore = pickBest(S.level)
    if not best or best == S.spot then return end

    local cur = currentSpot()
    if cur and scoreOf(cur) >= bestScore * 1.15 then return end

    S.spot = best
    S.switches += 1
    log("auto → " .. best .. " (lv " .. S.level .. ")", "good")
    notify()
end

local function checkGoal()
    if C.levelGoal <= 0 or not S.level then return end
    if S.level >= C.levelGoal and not S.goalHit then
        S.goalHit = true
        log("goal lv " .. C.levelGoal .. " reached — stopping", "good")
        if Core.stop then Core.stop() end
    elseif S.level < C.levelGoal then
        S.goalHit = false
    end
end

--────────────────────────────────────────────────────────────────
--  MOVEMENT
--────────────────────────────────────────────────────────────────
local function teleport(pos)
    local root = hrp()
    if not root then return end
    local target = pos
    if C.snap then
        local rp = RaycastParams.new()
        rp.FilterType = Enum.RaycastFilterType.Exclude
        rp.FilterDescendantsInstances = { LP.Character }
        local hit = workspace:Raycast(pos + Vector3.new(0, 150, 0), Vector3.new(0, -450, 0), rp)
        if hit then target = hit.Position + Vector3.new(0, 4, 0) end
    end
    root.AssemblyLinearVelocity = Vector3.zero
    root.CFrame = CFrame.new(target) * CFrame.Angles(0, math.rad(math.random(0, 359)), 0)
    task.delay(1.3, function()
        local r = hrp()
        if r and (r.Position - target).Magnitude > 180 then r.CFrame = CFrame.new(target) end
    end)
end

local function ensureAtSpot()
    local spot = currentSpot()
    local root = hrp()
    if not spot or not root then return end
    if (root.Position - spot.pos).Magnitude > 70 then
        setStatus("travelling")
        teleport(spot.pos)
        humanWait(1.0, 1.6)
    end
end

--────────────────────────────────────────────────────────────────
--  RODS
--────────────────────────────────────────────────────────────────
local ROD_RANK = {
    ["Rod Of The Exalted One"] = 100, ["Rod of the Exalted One"] = 100,
    ["Rod Of The Depths"] = 95, ["Rod of the Depths"] = 95,
    ["Rod Of The Zenith"] = 92, ["Serpent's Fang"] = 90, ["Aurora Rod"] = 88,
    ["Kraken Rod"] = 85, ["Trident Rod"] = 82, ["Midas Rod"] = 78,
    ["Destiny Rod"] = 74, ["Frostfang"] = 70, ["Steady Rod"] = 60,
    ["Carbon Rod"] = 50, ["Fast Rod"] = 45, ["Training Rod"] = 30,
    ["Flimsy Rod"] = 20, ["Old Rod"] = 15, ["Bamboo Rod"] = 10,
}

local function equippedRod()
    local ch = LP.Character
    return ch and ch:FindFirstChildOfClass("Tool")
end

local function ensureRod()
    local rod = equippedRod()
    if rod then S.rod = rod.Name; return rod end
    if not C.autoRod then return nil end
    local bp = LP:FindFirstChild("Backpack")
    if not bp then return nil end
    local best, score = nil, -1
    for _, item in ipairs(bp:GetChildren()) do
        if item:IsA("Tool") then
            local s = ROD_RANK[item.Name] or 0
            if s > score then best, score = item, s end
        end
    end
    if best then
        pcall(function() LP.Character.Humanoid:EquipTool(best) end)
        task.wait(0.45)
        rod = equippedRod()
        if rod then S.rod = rod.Name end
    end
    return rod
end

--────────────────────────────────────────────────────────────────
--  BITE
--────────────────────────────────────────────────────────────────
local function findBobber()
    for _, d in ipairs(workspace:GetChildren()) do
        if d:IsA("BasePart") then
            local n = d.Name:lower()
            if n:find("bobber") or n:find("float") or n:find("bob") then return d end
        end
    end
end

local function hasBang()
    local hit = false
    pcall(function()
        for _, d in ipairs(PGUI:GetDescendants()) do
            if d:IsA("TextLabel") and d.Visible and d.Text == "!" then hit = true; break end
        end
    end)
    return hit
end

local function waitForBite(epoch)
    local deadline = os.clock() + C.biteTimeout
    local bob = findBobber()
    local last = bob and bob.Position
    while os.clock() < deadline do
        if not alive(epoch) then return false end
        if hasBang() then return true end
        if bob and bob.Parent then
            local p = bob.Position
            if last and (p - last).Magnitude > 0.35 then return true end
            last = p
        end
        task.wait(0.06)
    end
    return false
end

--────────────────────────────────────────────────────────────────
--  MINIGAME
--────────────────────────────────────────────────────────────────
local function baselineSnapshot()
    local set = {}
    pcall(function()
        for _, d in ipairs(PGUI:GetDescendants()) do
            if d:IsA("GuiObject") and d.Visible then set[d] = true end
        end
    end)
    return set
end

local function collectCandidates(baseline)
    local out = {}
    pcall(function()
        for _, d in ipairs(PGUI:GetDescendants()) do
            if d:IsA("GuiObject") and d.Visible and not baseline[d]
               and d.AbsoluteSize.Y > 6 and d.AbsoluteSize.X > 1 then
                out[#out + 1] = d
            end
        end
    end)
    return out
end

local function classify(cands)
    if #cands < 2 then return nil end
    local samples = {}
    for i = 1, #cands do samples[i] = {} end
    for _ = 1, 8 do
        for i, c in ipairs(cands) do
            if c.Parent then samples[i][#samples[i] + 1] = c.AbsolutePosition end
        end
        task.wait(0.045)
    end
    local function travel(i)
        local t, s = 0, samples[i]
        for j = 2, #s do t += (s[j] - s[j - 1]).Magnitude end
        return t
    end
    local markerIdx, bestTravel = nil, 0
    for i = 1, #cands do
        local t = travel(i)
        if t > bestTravel then bestTravel, markerIdx = t, i end
    end
    if not markerIdx or bestTravel < 4 then return nil end

    local marker = cands[markerIdx]
    local mX = marker.AbsolutePosition.X + marker.AbsoluteSize.X * 0.5
    local mTop = marker.AbsolutePosition.Y
    local mBot = mTop + marker.AbsoluteSize.Y

    local zone, bestScore = nil, math.huge
    for i, c in ipairs(cands) do
        if i ~= markerIdx and c.Parent and travel(i) < bestTravel * 0.4 then
            local dx = math.abs((c.AbsolutePosition.X + c.AbsoluteSize.X * 0.5) - mX)
            local overlap = math.min(mBot, c.AbsolutePosition.Y + c.AbsoluteSize.Y)
                          - math.max(mTop, c.AbsolutePosition.Y)
            if dx < 45 and overlap > -25 then
                local s = dx * 2 - overlap
                if s < bestScore then bestScore, zone = s, c end
            end
        end
    end
    return marker, zone
end

local function nameFallback()
    local marker, zone
    pcall(function()
        for _, d in ipairs(PGUI:GetDescendants()) do
            if d:IsA("GuiObject") and d.Visible then
                local n = d.Name:lower()
                if not zone and (n:find("zone") or n:find("green") or n:find("target")) then zone = d
                elseif not marker and (n:find("moving") or n:find("marker") or n:find("cursor")) then marker = d end
            end
        end
    end)
    if marker and zone then return marker, zone end
end

local function track(marker, zone, epoch)
    local holding = false
    local function setHold(v)
        if v ~= holding then holding = v; click(v) end
    end
    local prevY = marker.AbsolutePosition.Y
    local deadline = os.clock() + C.minigameWindow
    while os.clock() < deadline and alive(epoch) and not S.paused do
        if not (marker.Parent and zone.Parent) then break end
        local my = marker.AbsolutePosition.Y + marker.AbsoluteSize.Y * 0.5
        local vel = my - prevY
        prevY = my
        local top = zone.AbsolutePosition.Y + 2
        local bot = zone.AbsolutePosition.Y + zone.AbsoluteSize.Y - 2
        local predicted = my + vel * 3
        if predicted > bot then setHold(true)
        elseif predicted < top then setHold(false) end
        task.wait(0.045)
    end
    setHold(false)
end

local function rhythmFallback(epoch)
    local deadline = os.clock() + 5
    while os.clock() < deadline and alive(epoch) do
        click(true) task.wait(rnd(0.25, 0.4))
        click(false) task.wait(rnd(0.1, 0.2))
    end
end

-- returns true if the encounter UI actually went away
local function playMinigame(baseline, epoch)
    local cands
    local deadline = os.clock() + 1.4
    while os.clock() < deadline do
        cands = collectCandidates(baseline)
        if #cands >= 2 then break end
        task.wait(0.05)
    end
    if not cands or #cands < 2 then
        if alive(epoch) then rhythmFallback(epoch) end
        return false
    end
    local marker, zone = classify(cands)
    if not (marker and zone) then marker, zone = nameFallback() end
    if marker and zone then track(marker, zone, epoch) else rhythmFallback(epoch) end
    return not (marker and marker.Parent)
end

--────────────────────────────────────────────────────────────────
--  SELL
--────────────────────────────────────────────────────────────────
local SELL_WORDS = { "sell", "merchant", "shop", "vendor", "trader", "store" }

local function merchantPrompts()
    local root = hrp()
    local list = {}
    if not root then return list end
    pcall(function()
        for _, d in ipairs(workspace:GetDescendants()) do
            if d:IsA("ProximityPrompt") and d.Enabled then
                local host = d.Parent
                if host and host:IsA("BasePart") then
                    local blob = ((d.ObjectText or "") .. " " .. (d.ActionText or "") .. " " .. host.Name):lower()
                    local matched = false
                    for _, w in ipairs(SELL_WORDS) do
                        if blob:find(w) then matched = true; break end
                    end
                    local dist = (host.Position - root.Position).Magnitude
                    if matched and dist < 45 then list[#list + 1] = { prompt = d, dist = dist } end
                end
            end
        end
    end)
    table.sort(list, function(a, b) return a.dist < b.dist end)
    return list
end

local function findSellButton()
    local best, bestScore
    pcall(function()
        for _, d in ipairs(PGUI:GetDescendants()) do
            if (d:IsA("TextButton") or d:IsA("ImageButton")) and d.Visible then
                local t = ((d.Text or "") .. " " .. d.Name):lower()
                local score = 0
                if t:find("sell all") or t:find("sellall") then score = 3
                elseif t:find("sell") then score = 1 end
                if score > 0 and (not bestScore or score > bestScore) then best, bestScore = d, score end
            end
        end
    end)
    return best
end

local function attemptSell()
    local spot = currentSpot()
    if spot and spot.sell then
        teleport(spot.sell)
        humanWait(0.7, 1.1)
    end
    local prompts = merchantPrompts()
    if #prompts == 0 then return false, "no merchant prompt" end
    for i = 1, math.min(2, #prompts) do
        pcall(fireproximityprompt, prompts[i].prompt)
        task.wait(0.3)
    end

    local coinBefore = refreshCoins()
    local invBefore = inventoryCount()
    local btn = findSellButton()
    if not btn then return false, "no sell button" end
    local labelBefore = btn.Text
    pcall(firesignal, btn.MouseButton1Click)

    -- any of four independent signals counts as success
    local deadline = os.clock() + 3
    local sawToast, sawInvDrop = false, false
    while os.clock() < deadline do
        local now = coins()
        if now and coinBefore and now > coinBefore then
            refreshCoins()
            return true, nil, true
        end
        if findToast("sell") then sawToast = true end
        if inventoryCount() < invBefore then sawInvDrop = true end
        if sawToast or sawInvDrop then return true, nil, true end
        if not btn.Parent then return true, nil, false end
        if btn.Text ~= labelBefore and btn.Text ~= "" then return true, nil, false end
        task.wait(0.15)
    end

    if coinBefore == nil then return true, nil, false end
    return false, "no sell signal"
end

local function sellAll()
    if os.clock() < S.skipSellUntil then return end
    setStatus("selling")
    for attempt = 1, C.sellAttempts do
        local ok, why, verified = attemptSell()
        if ok then
            S.sells += 1
            S.sellFailStreak = 0
            S.sinceSell = 0
            log(verified and "sold + verified" or "sold (weak signal)", "good")
            notify()
            return
        end
        S.sellFailStreak += 1
        log("sell " .. attempt .. "/" .. C.sellAttempts .. ": " .. tostring(why), "bad")
        humanWait(0.6, 1.2)
    end
    S.sellFails += 1
    if S.sellFailStreak >= 3 then
        S.skipSellUntil = os.clock() + C.sellCooldown
        log("sell paused " .. C.sellCooldown .. "s", "bad")
    end
end

--────────────────────────────────────────────────────────────────
--  CAST + OUTCOME RESOLUTION
--────────────────────────────────────────────────────────────────
local function cast()
    if not ensureRod() then return false, "no rod" end
    click(true) task.wait(0.07) click(false)
    local deadline = os.clock() + C.castTimeout
    while os.clock() < deadline do
        if findBobber() then return true end
        task.wait(0.08)
    end
    return false, "cast failed"
end

-- long, multi-signal window; "unknown" instead of a false miss
local function resolveOutcome(before, epoch, encounterEnded)
    local deadline = os.clock() + (encounterEnded and 4 or 6)
    local sawToast = false
    while os.clock() < deadline do
        if not alive(epoch) then return "unknown" end
        local c = coins()
        if c and before.coins and c > before.coins then
            refreshCoins()
            return "catch"
        end
        local x = xp()
        if x and before.xp and x > before.xp then return "catch" end
        if inventoryCount() > before.inv then return "catch" end
        if findToast("catch") then sawToast = true end
        if sawToast then return "catch" end
        task.wait(0.15)
    end
    if before.coins == nil and before.xp == nil then return "unknown" end
    return "miss"
end

--────────────────────────────────────────────────────────────────
--  STEP + LOOP
--────────────────────────────────────────────────────────────────
local function step(epoch)
    autoSpotTick()
    checkGoal()
    if not alive(epoch) then return end
    if not currentSpot() then setStatus("no spot selected"); task.wait(0.5); return end

    ensureAtSpot()
    local before = { coins = refreshCoins(), xp = xp(), inv = inventoryCount() }
    local spotName = S.spot
    local started = os.clock()

    setStatus("casting")
    local ok, why = cast()
    if not ok then
        S.failedCasts += 1
        setStatus(why or "cast failed")
        log(why or "cast failed", "bad")
        if S.failedCasts % 3 == 0 then teleport(currentSpot().pos) end
        humanWait(0.6, 1.2)
        return
    end

    setStatus("waiting for bite")
    if not waitForBite(epoch) then
        setStatus("no bite — recast")
        click(true) task.wait(0.07) click(false)
        S.lastProgress = os.clock()
        humanWait(0.4, 0.9)
        return
    end

    S.lastProgress = os.clock()
    setStatus("reeling")
    local baseline = baselineSnapshot()
    click(true) task.wait(0.07) click(false)
    humanWait(0.35, 0.7)
    local ended = C.minigame and playMinigame(baseline, epoch) or false

    local outcome = resolveOutcome(before, epoch, ended)
    local elapsed = os.clock() - started
    local xpNow = xp()
    local xpGain = (xpNow and before.xp) and (xpNow - before.xp) or nil

    if outcome == "catch" then
        S.catches += 1
        S.sinceSell += 1
        S.lastProgress = os.clock()
        recordPerf(spotName, xpGain, elapsed, false)
        local lvl = readLevel()
        if lvl then
            if S.level and lvl > S.level then
                S.levelUps += 1
                log("LEVEL UP → " .. lvl, "good")
                S.lastRecheck = 0
            end
            S.level = lvl
        end
        setStatus("caught " .. S.catches)
        if C.autoSell and S.sinceSell >= C.sellEvery then sellAll() end
    elseif outcome == "miss" then
        S.misses += 1
        recordPerf(spotName, xpGain, elapsed, true)
        setStatus("missed catch")
    else
        S.unknowns += 1
        setStatus("outcome unknown")
    end
    refreshCoins()
    notify()
    humanWait(0.6, 1.8)
end

local function loop(gen, epoch)
    while S.running and S.gen == gen do
        if S.paused then task.wait(0.25); continue end
        if S.epoch ~= epoch then epoch = S.epoch end
        if os.clock() - S.lastProgress > C.stallReset then
            S.lastProgress = os.clock()
            log("stalled — hard reset", "bad")
            local spot = currentSpot()
            if spot then teleport(spot.pos) end
            humanWait(1.0, 1.6)
        end
        local ok, err = pcall(step, epoch)
        if not ok then log("error: " .. tostring(err), "bad"); humanWait(0.8, 1.4) end
    end
end

function Core.start()
    if S.running then return end
    validate()
    if C.autoSpot then
        S.level = readLevel()
        local best = pickBest(S.level)
        if best then S.spot = best end
    end
    if not S.spot then setStatus("pick a spot or set a level"); return end
    S.gen += 1
    S.epoch += 1
    S.running = true
    S.paused = false
    S.goalHit = false
    S.lastProgress = os.clock()
    S.lastRecheck = 0
    S.failedCasts = 0
    refreshCoins()
    log("started at " .. tostring(S.spot), "good")
    task.spawn(loop, S.gen, S.epoch)
    notify()
end

function Core.stop()
    S.running = false
    S.paused = false
    S.gen += 1
    S.epoch += 1
    click(false)
    setStatus("idle")
    log("stopped")
end

function Core.togglePause()
    if not S.running then return end
    S.paused = not S.paused
    if S.paused then click(false) end
    setStatus(S.paused and "paused" or "resumed")
end

function Core.stats()
    local mins = (os.clock() - S.sessionStart) / 60
    local perHour = mins > 0.05 and (S.catches / (mins / 60)) or 0
    local total = S.catches + S.misses
    return {
        catches = S.catches, misses = S.misses, unknowns = S.unknowns,
        failedCasts = S.failedCasts, sells = S.sells, sellFails = S.sellFails,
        respawns = S.respawns, levelUps = S.levelUps, switches = S.switches,
        level = S.level, coins = S.coins,
        accuracy = total > 0 and math.floor(S.catches / total * 100) or 0,
        catchesPerHour = math.floor(perHour), minutes = mins,
        xpKnown = S.level ~= nil,
    }
end

--────────────────────────────────────────────────────────────────
--  RESPAWN — full fishing-state reset
--────────────────────────────────────────────────────────────────
local conns = {}
local charConns = {}

local function resetFishingState()
    click(false)
    S.failedCasts = 0
    S.lastProgress = os.clock()
    S.lastRecheck = 0
    S.epoch += 1
    S.level = readLevel()
    refreshCoins()
    task.wait()
end

LP.CharacterAdded:Connect(function(char)
    S.respawns += 1
    log("respawned — state reset", "bad")
    resetFishingState()

    for _, c in ipairs(charConns) do pcall(function() c:Disconnect() end) end
    charConns = {}

    local hum = char:WaitForChild("Humanoid", 10)
    if hum then
        charConns[#charConns + 1] = hum.Died:Connect(function()
            setStatus("died — respawning")
            resetFishingState()
        end)
    end
    char:WaitForChild("HumanoidRootPart", 10)
    task.wait(1.2)
    if S.running and currentSpot() then
        teleport(currentSpot().pos)
        humanWait(0.8, 1.4)
    end
    notify()
end)

conns[#conns + 1] = LP.Idled:Connect(function()
    if not C.antiAfk then return end
    pcall(function()
        VIM:SendKeyEvent(true, "W", false, game)
        task.wait(0.15)
        VIM:SendKeyEvent(false, "W", false, game)
        local x, y = vpCenter()
        VIM:SendMouseMoveEvent(x + 3, y + 3, game, 0)
    end)
end)

--────────────────────────────────────────────────────────────────
--  PERSISTENCE
--────────────────────────────────────────────────────────────────
local FILE = "fisch_af_v22.json"

local function save()
    if not writefile then return end
    pcall(function()
        local custom = {}
        for name, d in pairs(SPOTS) do
            if d.custom then
                custom[name] = {
                    lvl = d.lvl, xp = d.xp,
                    pos = { d.pos.X, d.pos.Y, d.pos.Z },
                    sell = d.sell and { d.sell.X, d.sell.Y, d.sell.Z } or nil,
                }
            end
        end
        writefile(FILE, HS:JSONEncode({
            config = C, custom = custom, spot = S.spot,
            uiMoved = S.uiMoved, uiPos = S.uiPos,
        }))
    end)
end

local function load()
    if not (readfile and isfile and isfile(FILE)) then return end
    pcall(function()
        local data = HS:JSONDecode(readfile(FILE))
        for k, v in pairs(data.config or {}) do
            if DEFAULTS[k] ~= nil then C[k] = v end
        end
        for name, d in pairs(data.custom or {}) do
            SPOTS[name] = {
                custom = true, lvl = d.lvl or 1, xp = d.xp or 10, risk = 0,
                pos = Vector3.new(d.pos[1], d.pos[2], d.pos[3]),
                sell = d.sell and Vector3.new(d.sell[1], d.sell[2], d.sell[3]) or nil,
                perf = { xp = 0, sec = 0, n = 0, misses = 0 },
            }
        end
        if data.spot and SPOTS[data.spot] then S.spot = data.spot end
        S.uiMoved = data.uiMoved and true or false
        S.uiPos = data.uiPos
    end)
end

load()
validate()

--════════════════════════════════════════════════════════════════
--  UI
--════════════════════════════════════════════════════════════════
local UI = {}
local gui, root, scaleObj
local destroyed = false

local BG, PANEL = Color3.fromRGB(15, 17, 21), Color3.fromRGB(24, 27, 33)
local ACC, TXT = Color3.fromRGB(0, 205, 145), Color3.fromRGB(232, 236, 240)
local MUT, RED, DIM = Color3.fromRGB(140, 148, 158), Color3.fromRGB(230, 80, 90), Color3.fromRGB(96, 103, 113)

local function mk(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end

local function build()
    local old = PGUI:FindFirstChild("FischFarmV22")
    if old then old:Destroy() end

    gui = mk("ScreenGui", {
        Name = "FischFarmV22", ResetOnSpawn = false,
        IgnoreGuiInset = true, DisplayOrder = 999,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    }, PGUI)

    scaleObj = mk("UIScale", { Scale = 1 }, gui)
    root = mk("Frame", {
        Size = UDim2.new(0, 300, 0, 494),
        Position = S.uiPos and UDim2.new(S.uiPos[1], S.uiPos[2], S.uiPos[3], S.uiPos[4])
            or UDim2.new(0, 14, 0, 90),
        BackgroundColor3 = BG, BorderSizePixel = 0,
    }, gui)
    mk("UICorner", { CornerRadius = UDim.new(0, 10) }, root)
    mk("UIStroke", { Color = Color3.fromRGB(48, 54, 64), Thickness = 1 }, root)

    local header = mk("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundColor3 = PANEL, BorderSizePixel = 0 }, root)
    mk("UICorner", { CornerRadius = UDim.new(0, 10) }, header)
    mk("TextLabel", {
        Size = UDim2.new(1, -100, 1, 0), Position = UDim2.new(0, 12, 0, 0),
        BackgroundTransparency = 1, Font = Enum.Font.GothamBold, TextSize = 12,
        TextColor3 = ACC, TextXAlignment = Enum.TextXAlignment.Left, Text = "FISCH ▸ AUTOFARM v2.2",
    }, header)

    local pauseBtn = mk("TextButton", {
        Size = UDim2.new(0, 26, 0, 26), Position = UDim2.new(1, -92, 0, 4),
        BackgroundColor3 = Color3.fromRGB(36, 40, 48), Text = "II",
        Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = TXT,
    }, header)
    mk("UICorner", { CornerRadius = UDim.new(0, 6) }, pauseBtn)

    local minBtn = mk("TextButton", {
        Size = UDim2.new(0, 26, 0, 26), Position = UDim2.new(1, -62, 0, 4),
        BackgroundColor3 = Color3.fromRGB(36, 40, 48), Text = "–",
        Font = Enum.Font.GothamBold, TextSize = 15, TextColor3 = TXT,
    }, header)
    mk("UICorner", { CornerRadius = UDim.new(0, 6) }, minBtn)

    local closeBtn = mk("TextButton", {
        Size = UDim2.new(0, 26, 0, 26), Position = UDim2.new(1, -32, 0, 4),
        BackgroundColor3 = Color3.fromRGB(36, 40, 48), Text = "×",
        Font = Enum.Font.GothamBold, TextSize = 15, TextColor3 = RED,
    }, header)
    mk("UICorner", { CornerRadius = UDim.new(0, 6) }, closeBtn)

    local body = mk("Frame", {
        Size = UDim2.new(1, -16, 1, -44), Position = UDim2.new(0, 8, 0, 40),
        BackgroundTransparency = 1,
    }, root)
    mk("UIListLayout", { Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder }, body)

    local statusBox = mk("Frame", { Size = UDim2.new(1, 0, 0, 58), BackgroundColor3 = PANEL, BorderSizePixel = 0 }, body)
    mk("UICorner", { CornerRadius = UDim.new(0, 8) }, statusBox)
    local statLbl = mk("TextLabel", {
        Size = UDim2.new(1, -16, 1, 0), Position = UDim2.new(0, 8, 0, 0),
        BackgroundTransparency = 1, Font = Enum.Font.Code, TextSize = 11,
        TextColor3 = MUT, TextXAlignment = Enum.TextXAlignment.Left,
        TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Center, Text = "idle",
    }, statusBox)

    local ctl = mk("Frame", { Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1 }, body)
    mk("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 5) }, ctl)
    local startBtn = mk("TextButton", {
        Size = UDim2.new(0.42, -3, 1, 0), BackgroundColor3 = ACC, Text = "START",
        Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = Color3.fromRGB(8, 20, 16), BorderSizePixel = 0,
    }, ctl)
    mk("UICorner", { CornerRadius = UDim.new(0, 8) }, startBtn)
    local stopBtn = mk("TextButton", {
        Size = UDim2.new(0.29, -3, 1, 0), BackgroundColor3 = Color3.fromRGB(38, 42, 50), Text = "STOP",
        Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = TXT, BorderSizePixel = 0,
    }, ctl)
    mk("UICorner", { CornerRadius = UDim.new(0, 8) }, stopBtn)
    local sellBtn = mk("TextButton", {
        Size = UDim2.new(0.29, -3, 1, 0), BackgroundColor3 = Color3.fromRGB(38, 42, 50), Text = "SELL",
        Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = TXT, BorderSizePixel = 0,
    }, ctl)
    mk("UICorner", { CornerRadius = UDim.new(0, 8) }, sellBtn)

    local statsLbl = mk("TextLabel", {
        Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = PANEL, BorderSizePixel = 0,
        Font = Enum.Font.Code, TextSize = 10, TextColor3 = MUT, TextWrapped = true, Text = "",
    }, body)
    mk("UICorner", { CornerRadius = UDim.new(0, 6) }, statsLbl)

    local rodLbl = mk("TextLabel", {
        Size = UDim2.new(1, 0, 0, 20), BackgroundColor3 = PANEL, BorderSizePixel = 0,
        Font = Enum.Font.Code, TextSize = 10, TextColor3 = TXT,
        TextXAlignment = Enum.TextXAlignment.Left, Text = "  rod: —",
    }, body)
    mk("UICorner", { CornerRadius = UDim.new(0, 5) }, rodLbl)

    local targetLbl = mk("TextLabel", {
        Size = UDim2.new(1, 0, 0, 20), BackgroundColor3 = Color3.fromRGB(20, 23, 28), BorderSizePixel = 0,
        Font = Enum.Font.Code, TextSize = 10, TextColor3 = ACC,
        TextXAlignment = Enum.TextXAlignment.Left, Text = "  target: —",
    }, body)
    mk("UICorner", { CornerRadius = UDim.new(0, 5) }, targetLbl)

    local function toggle(label, key, order)
        local f = mk("Frame", {
            Size = UDim2.new(1, 0, 0, 24), BackgroundColor3 = PANEL,
            BorderSizePixel = 0, LayoutOrder = order,
        }, body)
        mk("UICorner", { CornerRadius = UDim.new(0, 5) }, f)
        mk("TextLabel", {
            Size = UDim2.new(1, -54, 1, 0), Position = UDim2.new(0, 9, 0, 0),
            BackgroundTransparency = 1, Font = Enum.Font.Gotham, TextSize = 11,
            TextColor3 = TXT, TextXAlignment = Enum.TextXAlignment.Left, Text = label,
        }, f)
        local box = mk("TextButton", {
            Size = UDim2.new(0, 32, 0, 15), Position = UDim2.new(1, -40, 0.5, -7),
            BackgroundColor3 = C[key] and ACC or Color3.fromRGB(52, 58, 68),
            Text = "", BorderSizePixel = 0, AutoButtonColor = false,
        }, f)
        mk("UICorner", { CornerRadius = UDim.new(1, 0) }, box)
        local dot = mk("Frame", {
            Size = UDim2.new(0, 11, 0, 11),
            Position = C[key] and UDim2.new(1, -13, 0, 2) or UDim2.new(0, 2, 0, 2),
            BackgroundColor3 = Color3.fromRGB(240, 244, 248), BorderSizePixel = 0,
        }, box)
        mk("UICorner", { CornerRadius = UDim.new(1, 0) }, dot)
        box.MouseButton1Click:Connect(function()
            C[key] = not C[key]
            box.BackgroundColor3 = C[key] and ACC or Color3.fromRGB(52, 58, 68)
            dot.Position = C[key] and UDim2.new(1, -13, 0, 2) or UDim2.new(0, 2, 0, 2)
            if key == "autoSpot" and C[key] then S.lastRecheck = 0 end
        end)
    end
    toggle("Auto spot by level", "autoSpot", 1)
    toggle("Auto sell", "autoSell", 2)
    toggle("Auto equip best rod", "autoRod", 3)
    toggle("Anti-AFK", "antiAfk", 4)
    toggle("Minigame assist", "minigame", 5)
    toggle("Snap to ground", "snap", 6)

    local settings = mk("Frame", {
        Size = UDim2.new(1, 0, 0, 92), BackgroundColor3 = Color3.fromRGB(20, 23, 28),
        BorderSizePixel = 0, LayoutOrder = 7,
    }, body)
    mk("UICorner", { CornerRadius = UDim.new(0, 6) }, settings)
    mk("TextLabel", {
        Size = UDim2.new(1, -10, 0, 14), Position = UDim2.new(0, 9, 0, 2),
        BackgroundTransparency = 1, Font = Enum.Font.GothamBold, TextSize = 9,
        TextColor3 = MUT, TextXAlignment = Enum.TextXAlignment.Left, Text = "SETTINGS",
    }, settings)

    local function stepper(label, key, y, suffix)
        mk("TextLabel", {
            Size = UDim2.new(0, 140, 0, 16), Position = UDim2.new(0, 9, 0, y),
            BackgroundTransparency = 1, Font = Enum.Font.Gotham, TextSize = 10,
            TextColor3 = TXT, TextXAlignment = Enum.TextXAlignment.Left, Text = label,
        }, settings)
        local val = mk("TextLabel", {
            Size = UDim2.new(0, 46, 0, 16), Position = UDim2.new(1, -98, 0, y),
            BackgroundTransparency = 1, Font = Enum.Font.Code, TextSize = 10,
            TextColor3 = ACC, Text = (C[key] == 0 and "off") or (tostring(C[key]) .. (suffix or "")),
        }, settings)
        local function shift(delta)
            C[key] = math.clamp(C[key] + delta, LIMITS[key][1], LIMITS[key][2])
            val.Text = (key == "levelGoal" and C[key] == 0) and "off" or (tostring(C[key]) .. (suffix or ""))
        end
        for i, spec in ipairs({ { "-", -1, 0 }, { "+", 1, 1 } }) do
            local b = mk("TextButton", {
                Size = UDim2.new(0, 20, 0, 16), Position = UDim2.new(1, -56 + (spec[3] * 22), 0, y),
                BackgroundColor3 = Color3.fromRGB(42, 47, 56), Text = spec[1],
                Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = TXT, BorderSizePixel = 0,
            }, settings)
            mk("UICorner", { CornerRadius = UDim.new(0, 4) }, b)
            b.MouseButton1Click:Connect(function() shift(spec[2]) end)
        end
    end
    stepper("Level goal", "levelGoal", 18)
    stepper("Level headroom", "tolerance", 38)
    stepper("Sell every", "sellEvery", 56, " fish")
    stepper("Humanize", "humanize", 74)

    mk("TextLabel", {
        Size = UDim2.new(1, 0, 0, 14), BackgroundTransparency = 1,
        Font = Enum.Font.GothamBold, TextSize = 9, TextColor3 = MUT,
        TextXAlignment = Enum.TextXAlignment.Left, Text = "LOCATION", LayoutOrder = 8,
    }, body)

    local list = mk("ScrollingFrame", {
        Size = UDim2.new(1, 0, 0, 84), BackgroundColor3 = PANEL, BorderSizePixel = 0,
        ScrollBarThickness = 3, LayoutOrder = 9,
        CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollBarImageColor3 = Color3.fromRGB(70, 78, 90),
    }, body)
    mk("UICorner", { CornerRadius = UDim.new(0, 6) }, list)
    mk("UIListLayout", { Padding = UDim.new(0, 2) }, list)

    local function redrawList()
        if destroyed then return end
        for _, c in ipairs(list:GetChildren()) do
            if c:IsA("TextButton") then c:Destroy() end
        end
        local names = {}
        for n in pairs(SPOTS) do names[#names + 1] = n end
        table.sort(names, function(a, b) return (SPOTS[a].lvl or 1) < (SPOTS[b].lvl or 1) end)
        for i, name in ipairs(names) do
            local d = SPOTS[name]
            local sel = S.spot == name
            local locked = S.level ~= nil and (d.lvl or 1) > S.level + C.tolerance
            local b = mk("TextButton", {
                Size = UDim2.new(1, -6, 0, 19),
                BackgroundColor3 = sel and ACC or Color3.fromRGB(32, 36, 43),
                Text = string.format("  [%d] %s", d.lvl or 1, name),
                Font = Enum.Font.Gotham, TextSize = 10,
                TextColor3 = sel and Color3.fromRGB(8, 20, 16) or (locked and DIM or TXT),
                TextXAlignment = Enum.TextXAlignment.Left, BorderSizePixel = 0, LayoutOrder = i,
            }, list)
            mk("UICorner", { CornerRadius = UDim.new(0, 4) }, b)
            b.MouseButton1Click:Connect(function()
                S.spot = name
                redrawList()
                if not S.running then
                    local spot = SPOTS[name]
                    if spot then teleport(spot.pos) end
                end
                save()
            end)
        end
    end
    redrawList()

    local addBtn = mk("TextButton", {
        Size = UDim2.new(1, 0, 0, 22), BackgroundColor3 = Color3.fromRGB(38, 42, 50),
        Text = "+ save current position", Font = Enum.Font.Gotham, TextSize = 10,
        TextColor3 = TXT, BorderSizePixel = 0, LayoutOrder = 10,
    }, body)
    mk("UICorner", { CornerRadius = UDim.new(0, 6) }, addBtn)
    addBtn.MouseButton1Click:Connect(function()
        local r = hrp()
        if not r then return end
        local n = "custom " .. os.date("%H:%M:%S")
        local inherit = currentSpot()
        SPOTS[n] = {
            custom = true, lvl = S.level or 1,
            xp = inherit and inherit.xp or 10, risk = 0,
            pos = r.Position, sell = inherit and inherit.sell or nil,
            perf = { xp = 0, sec = 0, n = 0, misses = 0 },
        }
        S.spot = n
        redrawList()
        save()
        log("saved spot: " .. n, "good")
    end)

    local delBtn = mk("TextButton", {
        Size = UDim2.new(1, 0, 0, 20), BackgroundColor3 = Color3.fromRGB(38, 42, 50),
        Text = "− delete selected custom", Font = Enum.Font.Gotham, TextSize = 10,
        TextColor3 = RED, BorderSizePixel = 0, LayoutOrder = 11,
    }, body)
    mk("UICorner", { CornerRadius = UDim.new(0, 6) }, delBtn)
    delBtn.MouseButton1Click:Connect(function()
        if S.spot and SPOTS[S.spot] and SPOTS[S.spot].custom then
            SPOTS[S.spot] = nil
            S.spot = nil
            redrawList()
            save()
        end
    end)

    local logLbl = mk("TextLabel", {
        Size = UDim2.new(1, 0, 0, 40), BackgroundColor3 = Color3.fromRGB(18, 20, 25),
        BorderSizePixel = 0, Font = Enum.Font.Code, TextSize = 9, TextColor3 = MUT,
        TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
        TextWrapped = true, Text = "", LayoutOrder = 12,
    }, body)
    mk("UICorner", { CornerRadius = UDim.new(0, 5) }, logLbl)

    startBtn.MouseButton1Click:Connect(function() Core.start() end)
    stopBtn.MouseButton1Click:Connect(function() Core.stop() end)
    pauseBtn.MouseButton1Click:Connect(function() Core.togglePause() end)
    sellBtn.MouseButton1Click:Connect(function() task.spawn(sellAll) end)
    closeBtn.MouseButton1Click:Connect(function() UI.destroy() end)

    local collapsed = false
    minBtn.MouseButton1Click:Connect(function()
        collapsed = not collapsed
        body.Visible = not collapsed
        root.Size = collapsed and UDim2.new(0, 300, 0, 34) or UDim2.new(0, 300, 0, 494)
        minBtn.Text = collapsed and "+" or "–"
    end)

    -- drag: remembers that the user moved it
    local dragging, dragStart, startPos
    header.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            dragging, dragStart, startPos = true, i.Position, root.Position
        end
    end)
    UIS.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            local d = i.Position - dragStart
            root.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
            S.uiMoved = true
            S.uiPos = { root.Position.X.Scale, root.Position.X.Offset, root.Position.Y.Scale, root.Position.Y.Offset }
        end
    end)
    UIS.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
            if dragging then save() end
            dragging = false
        end
    end)

    local lastLevel
    local render = on(function(st)
        if destroyed then return end
        if st.level ~= lastLevel then
            lastLevel = st.level
            redrawList()
        end
        local s = Core.stats()
        local mins, secs = math.floor(s.minutes), math.floor((s.minutes % 1) * 60)
        local lvText = s.xpKnown and ("lv " .. tostring(st.level)) or "lv n/a"
        statLbl.Text = string.format(
            "%s\n%s · %s · %d%% acc\n%d/h · %02d:%02d",
            st.status, lvText, st.paused and "PAUSED" or (st.running and "RUNNING" or "IDLE"),
            s.accuracy, s.catchesPerHour, mins, secs)
        statLbl.TextColor3 = st.paused and ACC or MUT
        statsLbl.Text = string.format("catches %d · miss %d · unk %d · fail %d\nswitch %d · respawn %d · lvup %d",
            s.catches, s.misses, s.unknowns, s.failedCasts, s.switches, s.respawns, s.levelUps)
        rodLbl.Text = "  rod: " .. st.rod

        if C.autoSpot then
            local best = pickBest(st.level)
            targetLbl.Text = best and ("  auto target: " .. best) or "  auto target: waiting on level"
        else
            targetLbl.Text = "  auto target: manual"
        end
        local lines = {}
        for i = #st.history, math.max(1, #st.history - 3), -1 do
            lines[#lines + 1] = st.history[i].msg
        end
        logLbl.Text = table.concat(lines, "\n")
    end)

    -- scale only changes size; position is left alone once the user has dragged
    local function applyScale()
        local vs = cam() and cam().ViewportSize or Vector2.new(1280, 720)
        scaleObj.Scale = math.clamp(vs.Y / 900, 0.68, 1.05)
        if not S.uiMoved then
            root.Position = UDim2.new(0, 10, 0, math.clamp(vs.Y * 0.08, 54, 110))
        end
    end
    applyScale()
    table.insert(conns, cam():GetPropertyChangedSignal("ViewportSize"):Connect(applyScale))
    table.insert(conns, render)
end

function UI.destroy()
    if destroyed then return end
    destroyed = true
    Core.stop()
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    for _, c in ipairs(charConns) do pcall(function() c:Disconnect() end) end
    save()
    if gui then gui:Destroy() end
    if getgenv then getgenv().__fischV22 = nil end
end

local ok, err = pcall(build)
if not ok then warn("[fisch v2.2] UI failed: " .. tostring(err)); return end

if getgenv then getgenv().__fischV22 = { destroy = UI.destroy } end

S.level = readLevel()
refreshCoins()
if not S.spot then
    S.spot = pickBest(S.level) or "Moosewood Shallows"
end
setStatus("ready · " .. tostring(S.spot))
log("loaded · lv " .. tostring(S.level or "?"))
notify()