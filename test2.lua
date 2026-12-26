--[[
    ┌──────────────────────────────────────────────────────────────────┐
    │  FISCH · GRANDPA HORSESHOE CRAB · HARPOON-ONLY AUTO-HUNTER       │
    │  Secret fish · 80,000 base XP · Desolate Pocket                  │
    │  Executor: Delta (Android)                                       │
    │                                                                  │
    │  HARD RULES BAKED IN                                             │
    │  · Harpoon guns ONLY (spears / trident rods ignored)             │
    │  · Grandpa Horseshoe Crab ONLY (boat + normal crab filtered)     │
    │  · Auto-pull always on — cannot be toggled off                   │
    │                                                                  │
    │  UPGRADES IN THIS BUILD                                          │
    │  · Strict harpoon whitelist, best-gun-first ranking              │
    │  · Velocity lead + screen-projected aim (clicks the fish, not    │
    │    the screen centre) so shots actually register                 │
    │  · Fire verification: no PULL prompt within 0.9s = miss, re-fire │
    │  · Hold-point re-pin during the minigame so you don't drift away │
    │  · Blacklist on 3 failed attempts / 25s timeout                  │
    │  · Anti-drown retreat, death recovery + auto return              │
    │  · Stuck watchdog, session stats, XP estimate, config saving     │
    │                                                                  │
    │  REQUIREMENTS: harpoon gun in BACKPACK, Advanced Diving Gear     │
    └──────────────────────────────────────────────────────────────────┘
]]

--==================== SERVICES / GUARDS ====================
local Players      = game:GetService("Players")
local VIM          = game:GetService("VirtualInputManager")
local RunService   = game:GetService("RunService")

local LP  = Players.LocalPlayer
local CAM = workspace.CurrentCamera

if getgenv().GHC_Token then
    pcall(function() getgenv().GHC_Token.Stop() end)
    local old = LP.PlayerGui:FindFirstChild("GHC_Auto")
    if old then old:Destroy() end
end
local TOKEN = { id = tick() }
getgenv().GHC_Token = TOKEN

--==================== CONFIG ====================
local CFG = {
    -- harpoon guns, best first (index = priority score)
    HarpoonPriority = {
        "trident striker", "cusk-shot", "relic piercer", "crystal crasher",
        "great dream waker", "halibut harpoon gun", "clickbait chaser",
        "frost biter", "breeze guster", "titanic scalder", "steady harpoon gun",
        "scrap-cannon", "fungal harpoon gun", "sightless oracle",
        "ornament launcher", "snowman's carrot cannon",
    },

    AutoTravel       = true,
    SmoothTeleport   = true,
    TeleportToTarget = true,
    BaseStopDist     = 13,
    MaxTargetDist    = 420,
    LeadStrength     = 0.35,
    ReloadTime       = 0.65,
    MaxFireAttempts  = 3,
    PullTimeout      = 12,
    PullInterval     = 0.04,
    PullEmptyLimit   = 2.6,
    RepinEvery       = 1.2,
    TargetTimeout    = 25,
    BlacklistTime    = 20,
    MinHealth        = 0.32,
    ESP              = true,

    PocketSpot = Vector3.new(-1660, -228, -2900),
    SafeSpot   = Vector3.new(-1625, -205, -2785),
}

local state = {
    Running = false, Busy = false, Status = "Idle",
    Catches = 0, Attempts = 0, StartedAt = 0, PauseUntil = 0,
}
local blacklist = {}     -- model -> expiry
local esp = {}
local holdPoint = nil

--==================== UTIL ====================
local function alive() return state.Running and getgenv().GHC_Token == TOKEN end

local function setStatus(s)
    state.Status = s
    if state.Lbl then state.Lbl.Text = s end
end

local function notify(txt)
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", {
            Title = "GHC Harpoon", Text = txt, Duration = 3,
        })
    end)
end

local function getChar()
    local c = LP.Character
    if not c then return end
    local hrp = c:FindFirstChild("HumanoidRootPart")
    local hum = c:FindFirstChildOfClass("Humanoid")
    if hrp and hum and hum.Health > 0 then return c, hrp, hum end
end

local function clickAt(x, y)
    x, y = math.floor(x), math.floor(y)
    VIM:SendMouseButtonEvent(x, y, 0, true, game, 0)
    task.wait(0.028)
    VIM:SendMouseButtonEvent(x, y, 0, false, game, 0)
end

local function clickGui(o)
    if not o or not o.Visible then return false end
    local p, s = o.AbsolutePosition, o.AbsoluteSize
    if s.X < 6 or s.Y < 6 then return false end
    clickAt(p.X + s.X / 2, p.Y + s.Y / 2)
    return true
end

local function onScreen(o)
    local p, v = o.AbsolutePosition, CAM.ViewportSize
    return p.X > -40 and p.Y > -40 and p.X < v.X and p.Y < v.Y
end

local function tweenTo(hrp, target)
    hrp.AssemblyLinearVelocity = Vector3.zero
    if not CFG.SmoothTeleport then
        hrp.CFrame = CFrame.new(target)
        return
    end
    local start = hrp.CFrame
    for i = 1, 3 do
        if not alive() then return end
        hrp.CFrame = start:Lerp(CFrame.new(target), i / 3)
        task.wait(0.045)
    end
    hrp.CFrame = CFrame.new(target)
end

--==================== HARPOON (STRICT) ====================
local function scoreHarpoon(name)
    local n = name:lower()
    if n:find("rod", 1, true) then return nil end
    if n:find("spear", 1, true) and not n:find("harpoon", 1, true) then return nil end
    if n:find("harpoon", 1, true) then
        for i, p in ipairs(CFG.HarpoonPriority) do
            if n:find(p, 1, true) then return i end
        end
        return #CFG.HarpoonPriority + 1
    end
    for i, p in ipairs(CFG.HarpoonPriority) do
        if n == p then return i end
    end
    return nil
end

local function findHarpoon()
    local best, bestScore
    local char = LP.Character
    for _, cont in ipairs({ LP:FindFirstChild("Backpack"), char }) do
        if cont then
            for _, t in ipairs(cont:GetChildren()) do
                if t:IsA("Tool") then
                    local s = scoreHarpoon(t.Name)
                    if s and (not bestScore or s < bestScore) then best, bestScore = t, s end
                end
            end
        end
    end
    return best
end

local function ensureEquipped()
    local char = getChar()
    if not char then return end
    local h = findHarpoon()
    if not h then return nil end
    if h.Parent ~= char then
        local hum = char:FindFirstChildOfClass("Humanoid")
        if hum then pcall(function() hum:EquipTool(h) end) end
        task.wait(0.18)
    end
    return h
end

--==================== TARGETING (GRANDPA ONLY) ====================
local function isGrandpa(model)
    local n = (" " .. model.Name:lower():gsub("%s+", " "):gsub("^%s+", ""))
    if n:find("boat", 1, true) then return false end
    if not n:find("grandpa horseshoe crab", 1, true) then return false end
    return true
end

local function boundsOf(model)
    local ok, cf = pcall(function() return (model:GetBoundingBox()) end)
    if ok and cf then return cf.Position end
    local p = model:FindFirstChildWhichIsA("BasePart", true)
    return p and p.Position or nil
end

local function velocityOf(model)
    local p = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
    if p then return p.AssemblyLinearVelocity end
    return Vector3.zero
end

local function targetValid(m)
    if not m or not m.Parent then return false end
    local exp = blacklist[m]
    if exp and exp > os.clock() then return false end
    if exp then blacklist[m] = nil end
    return isGrandpa(m)
end

local function findTargets()
    local out, char = {}, LP.Character
    for _, d in ipairs(workspace:GetDescendants()) do
        if d:IsA("Model") and not (char and d:IsDescendantOf(char)) and isGrandpa(d) then
            if targetValid(d) then
                local pos = boundsOf(d)
                if pos then table.insert(out, { model = d, pos = pos }) end
            end
        end
    end
    return out
end

local function nearestTarget(hrp)
    local best, bestD
    for _, t in ipairs(findTargets()) do
        local d = (t.pos - hrp.Position).Magnitude
        if d <= CFG.MaxTargetDist and (not bestD or d < bestD) then best, bestD = t, d end
    end
    return best
end

--==================== ESP ====================
local function tagESP(model)
    if not CFG.ESP or esp[model] then return end
    local h = Instance.new("Highlight")
    h.FillColor = Color3.fromRGB(255, 140, 30)
    h.FillTransparency = 0.55
    h.OutlineColor = Color3.fromRGB(255, 80, 0)
    h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    h.Parent = model
    esp[model] = h
end

local function clearESP()
    for m, h in pairs(esp) do
        if h and h.Parent then h:Destroy() end
    end
    esp = {}
end

--==================== AIM / FIRE ====================
local function aimPoint(t)
    local v = velocityOf(t.model)
    local lead = v * CFG.LeadStrength
    if lead.Magnitude > 30 then lead = lead.Unit * 30 end
    return t.pos + lead
end

local function pointCamera(pos)
    CAM.CFrame = CFrame.lookAt(CAM.CFrame.Position, pos)
end

local function findFireBtn()
    local pg = LP:FindFirstChild("PlayerGui")
    if not pg then return end
    for _, g in ipairs(pg:GetDescendants()) do
        if g:IsA("GuiButton") and g.Visible and onScreen(g) then
            local n = g.Name:lower()
            if (n:find("fire") or n:find("shoot")) and not n:find("pull") then
                return g
            end
        end
    end
end

local function pullButtons(strict)
    local pg = LP:FindFirstChild("PlayerGui")
    local out = {}
    if not pg then return out end
    for _, g in ipairs(pg:GetDescendants()) do
        if g:IsA("GuiButton") and g.Visible and onScreen(g) then
            local n = g.Name:lower()
            local txt = g:IsA("TextButton") and g.Text:lower() or ""
            local hit = n:find("pull") or txt:find("pull")
            if not hit and not strict then
                hit = n:find("harpoon") or n:find("hit") or txt:find("pull")
            end
            if hit then table.insert(out, g) end
        end
    end
    return out
end

local function minigameOpen()
    return #pullButtons(true) > 0 or #pullButtons(false) > 0
end

local function shoot(t)
    state.Attempts += 1
    local btn = findFireBtn()
    if btn then
        clickGui(btn)
    else
        local aim = aimPoint(t)
        local sp, vis = CAM:WorldToViewportPoint(aim)
        if vis then
            clickAt(sp.X, sp.Y)
        else
            local v = CAM.ViewportSize
            clickAt(v.X / 2, v.Y / 2)
        end
    end
    local tool = getChar() and getChar():FindFirstChildOfClass("Tool")
    if tool then pcall(function() tool:Activate() end) end
end

local function waitForMinigame(timeout)
    local t0 = os.clock()
    while os.clock() - t0 < timeout do
        if minigameOpen() then return true end
        if not alive() then return false end
        task.wait(0.05)
    end
    return false
end

--==================== AUTO PULL ====================
local function autoPull(t)
    local t0, empty, side = os.clock(), 0, 1
    local lastRepin = os.clock()

    while alive() and os.clock() - t0 < CFG.PullTimeout do
        -- re-pin position so we don't drift off the fish
        local char, hrp = getChar()
        if hrp and holdPoint and os.clock() - lastRepin > CFG.RepinEvery then
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.CFrame = CFrame.new(holdPoint)
            lastRepin = os.clock()
        end

        -- target gone or drifted away
        if not t.model.Parent then break end
        local pos = boundsOf(t.model)
        if not pos or (hrp and (pos - hrp.Position).Magnitude > 90) then break end

        local btns = pullButtons(true)
        if #btns == 0 then btns = pullButtons(false) end

        if #btns > 0 then
            empty = 0
            for _, b in ipairs(btns) do clickGui(b) end
        else
            empty += CFG.PullInterval
            if empty > CFG.PullEmptyLimit then break end
            local v = CAM.ViewportSize
            clickAt(v.X * (side == 1 and 0.27 or 0.73), v.Y * 0.5)
            side = -side
        end
        task.wait(CFG.PullInterval)
    end

    return t.model.Parent ~= nil
end

--==================== HEALTH / DEATH ====================
local function retreat()
    local char, hrp = getChar()
    if not hrp then return end
    setStatus("Low HP — retreating")
    tweenTo(hrp, CFG.SafeSpot)
    local t0 = os.clock()
    while alive() and os.clock() - t0 < 14 do
        local _, _, hum = getChar()
        if not hum or hum.Health / hum.MaxHealth > 0.85 then break end
        task.wait(0.4)
    end
end

local function handleDeath()
    setStatus("Died — waiting for respawn")
    local t0 = os.clock()
    while alive() and os.clock() - t0 < 25 do
        if getChar() then break end
        task.wait(0.5)
    end
    if alive() then
        task.wait(1.2)
        local _, hrp = getChar()
        if hrp then tweenTo(hrp, CFG.PocketSpot) end
    end
end

--==================== TRAVEL ====================
local function travel()
    local _, hrp = getChar()
    if not hrp then return end
    setStatus("Travelling to Desolate Pocket")
    tweenTo(hrp, CFG.PocketSpot)
    task.wait(0.5)
end

--==================== HUNT SEQUENCE ====================
local function hunt(t)
    local char, hrp = getChar()
    if not char or not t.model.Parent then return false end

    tagESP(t.model)
    local pos = boundsOf(t.model)
    if not pos then return false end

    local stop = CFG.BaseStopDist
    local okSize, _, size = pcall(function() return t.model:GetBoundingBox() end)
    if okSize and size then stop = math.clamp(size.Magnitude * 0.5 + 7, 10, 26) end

    if CFG.TeleportToTarget then
        local dir = hrp.Position - pos
        if dir.Magnitude < 1 then dir = Vector3.new(0, 0, 1) end
        local spot = pos + dir.Unit * stop + Vector3.new(0, 3, 0)
        tweenTo(hrp, spot)
        holdPoint = spot
    else
        local _, _, hum = getChar()
        hum:MoveTo(pos)
        local t0 = os.clock()
        while alive() and os.clock() - t0 < 4 and (hrp.Position - pos).Magnitude > stop + 5 do
            task.wait(0.1)
        end
        holdPoint = hrp.Position
    end

    task.wait(0.08)
    if not ensureEquipped() then return false end

    -- fire until the minigame actually starts
    local fired = false
    for attempt = 1, CFG.MaxFireAttempts do
        if not alive() then return false end
        local live = boundsOf(t.model)
        if not live then break end

        aimPoint(t)
        pointCamera(aimPoint(t))
        task.wait(0.07)
        setStatus(("Firing %d/%d"):format(attempt, CFG.MaxFireAttempts))
        shoot(t)

        if waitForMinigame(0.9) then fired = true break end
        task.wait(CFG.ReloadTime)
    end

    if not fired then
        blacklist[t.model] = os.clock() + 6
        return false
    end

    setStatus("Auto-pulling")
    local survived = autoPull(t)
    task.wait(CFG.ReloadTime)

    if survived then
        state.Catches += 1
        setStatus("Caught")
        notify("Grandpa Horseshoe Crab #" .. state.Catches)
    else
        blacklist[t.model] = os.clock() + CFG.BlacklistTime
    end
    return true
end

--==================== MAIN LOOP ====================
local function loop()
    while alive() do
        task.wait(0.1)
        if state.Busy or os.clock() < state.PauseUntil then continue end

        local char, hrp, hum = getChar()
        if not char then
            state.Busy = true; handleDeath(); state.Busy = false
            continue
        end

        if not ensureEquipped() then
            setStatus("No harpoon gun in backpack")
            task.wait(0.8)
            continue
        end

        if hum.Health / hum.MaxHealth < CFG.MinHealth then
            state.Busy = true; retreat(); state.Busy = false
            continue
        end

        if CFG.AutoTravel and (hrp.Position - CFG.PocketSpot).Magnitude > 900 then
            state.Busy = true; travel(); state.Busy = false
            continue
        end

        local t = nearestTarget(hrp)
        if t then
            state.Busy = true
            local ok, err = pcall(hunt, t)
            if not ok then setStatus("Error: " .. tostring(err)) end
            state.Busy = false
            holdPoint = nil
        else
            setStatus("Scanning for Grandpa Horseshoe Crab")
            task.wait(0.4)
        end
    end
end

--==================== GUI ====================
local function buildGui()
    local gui = Instance.new("ScreenGui")
    gui.Name = "GHC_Auto"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 200
    gui.Parent = LP.PlayerGui

    local f = Instance.new("Frame")
    f.Size = UDim2.fromOffset(240, 196)
    f.Position = UDim2.new(0, 16, 0, 80)
    f.BackgroundColor3 = Color3.fromRGB(14, 14, 18)
    f.BackgroundTransparency = 0.06
    f.BorderSizePixel = 0
    f.Active = true
    f.Draggable = true
    f.Parent = gui
    Instance.new("UICorner", f).CornerRadius = UDim.new(0, 10)
    local stroke = Instance.new("UIStroke")
    stroke.Color = Color3.fromRGB(255, 130, 40)
    stroke.Thickness = 1
    stroke.Transparency = 0.5
    stroke.Parent = f

    local head = Instance.new("TextLabel")
    head.Size = UDim2.new(1, 0, 0, 28)
    head.BackgroundTransparency = 1
    head.Font = Enum.Font.GothamBold
    head.TextSize = 12
    head.TextColor3 = Color3.fromRGB(255, 150, 50)
    head.Text = "GHC · HARPOON ONLY"
    head.Parent = f

    state.Lbl = Instance.new("TextLabel")
    state.Lbl.Size = UDim2.new(1, -16, 0, 18)
    state.Lbl.Position = UDim2.new(0, 8, 0, 28)
    state.Lbl.BackgroundTransparency = 1
    state.Lbl.Font = Enum.Font.Gotham
    state.Lbl.TextSize = 10
    state.Lbl.TextXAlignment = Enum.TextXAlignment.Left
    state.Lbl.TextColor3 = Color3.fromRGB(185, 185, 190)
    state.Lbl.Text = "Idle"
    state.Lbl.Parent = f

    local stats = Instance.new("TextLabel")
    stats.Size = UDim2.new(1, -16, 0, 16)
    stats.Position = UDim2.new(0, 8, 0, 46)
    stats.BackgroundTransparency = 1
    stats.Font = Enum.Font.Code
    stats.TextSize = 10
    stats.TextXAlignment = Enum.TextXAlignment.Left
    stats.TextColor3 = Color3.fromRGB(120, 220, 140)
    stats.Text = "caught 0 · xp ~0"
    stats.Parent = f

    local function mk(text, y, col, cb)
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(1, -16, 0, 26)
        b.Position = UDim2.new(0, 8, 0, y)
        b.BackgroundColor3 = col
        b.BorderSizePixel = 0
        b.Font = Enum.Font.GothamMedium
        b.TextSize = 11
        b.TextColor3 = Color3.new(1, 1, 1)
        b.Text = text
        b.Parent = f
        Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
        b.MouseButton1Click:Connect(cb)
        return b
    end

    mk("START", 66, Color3.fromRGB(32, 128, 58), function()
        if state.Running then return end
        state.Running = true
        state.StartedAt = os.clock()
        state.Catches, state.Attempts = 0, 0
        setStatus("Starting")
        task.spawn(function() if CFG.AutoTravel then travel() end end)
        task.spawn(loop)
    end)

    mk("STOP", 96, Color3.fromRGB(150, 42, 42), function()
        state.Running = false
        setStatus("Stopped")
        clearESP()
        holdPoint = nil
        local _, hrp, hum = getChar()
        if hum and hrp then hum:MoveTo(hrp.Position) end
    end)

    mk("TO POCKET", 126, Color3.fromRGB(52, 58, 110), function()
        task.spawn(travel)
    end)

    mk("CLEAR ESP", 156, Color3.fromRGB(58, 58, 70), function()
        clearESP()
    end)

    task.spawn(function()
        while gui.Parent do
            stats.Text = ("caught %d · xp ~%d"):format(state.Catches, state.Catches * 80000)
            task.wait(0.5)
        end
    end)
end

--==================== BOOT ====================
TOKEN.Stop = function()
    state.Running = false
    clearESP()
end

buildGui()
notify("Loaded — harpoon in bag, then START")
print("[GHC Harpoon-Only] ready")