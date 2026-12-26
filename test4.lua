--[[
  FISCH - GRANDPA HORSESHOE CRAB - HARPOON ONLY AUTO-HUNTER
  Executor: Delta (Android)
  Target: Grandpa Horseshoe Crab ONLY (Secret, 80k XP, Desolate Pocket)

  CHANGES FROM v1
  - Harpoons only. Rods and spears are rejected.
  - Auto-pull always on, no toggle.
  - Grandpa only, boat model filtered out.
  - Fire verification: no PULL prompt = miss, retry, then blacklist.
  - Handles the crab being a Model OR a MeshPart.
  - Anti-drown retreat, death recovery, stuck watchdog.
  - Stats + on-screen log.

  NEEDED: harpoon gun in BACKPACK, Advanced Diving Gear equipped.
]]

local Players = game:GetService("Players")
local VIM     = game:GetService("VirtualInputManager")
local VU      = game:GetService("VirtualUser")

local LP  = Players.LocalPlayer
local CAM = workspace.CurrentCamera

--==================== CONFIG ====================
local CFG = {
    AutoTravel       = true,
    TeleportToTarget = true,
    BaseStopDist     = 13,
    MaxTargetDist    = 420,
    ReloadTime       = 0.7,
    MaxShots         = 3,
    PullTimeout      = 12,
    PullInterval     = 0.035,
    PullEmptyLimit   = 2.5,
    RepinEvery       = 1.0,
    TargetTimeout    = 25,
    BlacklistTime    = 20,
    MinHealth        = 0.3,
    WatchdogSecs     = 45,
    ESP              = true,

    PocketSpot = Vector3.new(-1660, -228, -2900),
    SafeSpot   = Vector3.new(-1625, -205, -2785),

    -- best first
    HarpoonList = {
        "trident striker", "cusk-shot", "relic piercer", "crystal crasher",
        "great dream waker", "halibut harpoon gun", "clickbait chaser",
        "frost biter", "breeze guster", "titanic scalder", "steady harpoon gun",
        "scrap-cannon", "fungal harpoon gun", "sightless oracle",
    },
}

--==================== STATE ====================
local S = {
    Running = false,
    Busy = false,
    Status = "Idle",
    Catches = 0,
    Shots = 0,
    LastProgress = os.clock(),
}

local blacklist = {}
local esp = {}
local holdPoint = nil
local Lbl = nil
local LogBox = nil
local HudGui = nil

local function alive()
    return S.Running
end

local function setStatus(t)
    S.Status = t
    if Lbl then Lbl.Text = t end
end

local function log(t)
    t = tostring(t)
    print("[GHC] " .. t)
    if LogBox then
        local line = Instance.new("TextLabel")
        line.Size = UDim2.new(1, 0, 0, 12)
        line.BackgroundTransparency = 1
        line.Font = Enum.Font.Code
        line.TextSize = 9
        line.TextXAlignment = Enum.TextXAlignment.Left
        line.TextColor3 = Color3.fromRGB(150, 215, 160)
        line.Text = t
        line.Parent = LogBox
        local n = #LogBox:GetChildren()
        LogBox.CanvasSize = UDim2.fromOffset(0, n * 13)
        if n > 90 then
            local kids = LogBox:GetChildren()
            kids[1]:Destroy()
        end
    end
end

local function getChar()
    local c = LP.Character
    if not c then return nil end
    local hrp = c:FindFirstChild("HumanoidRootPart")
    local hum = c:FindFirstChildOfClass("Humanoid")
    if hrp and hum and hum.Health > 0 then
        return c, hrp, hum
    end
    return nil
end

local function clickAt(x, y)
    x = math.floor(x)
    y = math.floor(y)
    local ok = pcall(function()
        VU:ClickButton1(Vector2.new(x, y))
    end)
    if not ok then
        pcall(function()
            VIM:SendMouseButtonEvent(x, y, 0, true, game, 0)
            task.wait(0.02)
            VIM:SendMouseButtonEvent(x, y, 0, false, game, 0)
        end)
    end
end

local function clickObj(o)
    if not o or not o.Visible then return false end
    local p = o.AbsolutePosition
    local s = o.AbsoluteSize
    if s.X < 6 or s.Y < 6 then return false end
    clickAt(p.X + s.X * 0.5, p.Y + s.Y * 0.5)
    return true
end

local function onScreen(o)
    local p = o.AbsolutePosition
    local v = CAM.ViewportSize
    return p.X > -30 and p.Y > -30 and p.X < v.X and p.Y < v.Y
end

local function isOurs(o)
    if not HudGui then return false end
    return o:IsDescendantOf(HudGui)
end

local function moveTo(hrp, target)
    hrp.AssemblyLinearVelocity = Vector3.zero
    local from = hrp.CFrame
    local i = 1
    while i <= 3 do
        if not alive() then return end
        hrp.CFrame = from:Lerp(CFrame.new(target), i / 3)
        task.wait(0.04)
        i = i + 1
    end
    hrp.CFrame = CFrame.new(target)
end

--==================== HARPOON ====================
local function scoreHarpoon(name)
    local n = string.lower(name)
    if string.find(n, "rod", 1, true) then return nil end
    if string.find(n, "spear", 1, true) then return nil end
    local i = 1
    while i <= #CFG.HarpoonList do
        if string.find(n, CFG.HarpoonList[i], 1, true) then return i end
        i = i + 1
    end
    if string.find(n, "harpoon", 1, true) then return 99 end
    return nil
end

local function findHarpoon()
    local best = nil
    local bestScore = nil
    local bags = { LP:FindFirstChild("Backpack"), LP.Character }
    local b = 1
    while b <= #bags do
        local bag = bags[b]
        if bag then
            local kids = bag:GetChildren()
            local k = 1
            while k <= #kids do
                local t = kids[k]
                if t:IsA("Tool") then
                    local sc = scoreHarpoon(t.Name)
                    if sc and (bestScore == nil or sc < bestScore) then
                        best = t
                        bestScore = sc
                    end
                end
                k = k + 1
            end
        end
        b = b + 1
    end
    return best
end

local function ensureEquipped()
    local char = getChar()
    if not char then return nil end
    local h = findHarpoon()
    if not h then return nil end
    if h.Parent ~= char then
        local hum = char:FindFirstChildOfClass("Humanoid")
        if hum then
            pcall(function() hum:EquipTool(h) end)
        end
        if h.Parent ~= char then
            pcall(function() h.Parent = char end)
        end
        task.wait(0.15)
    end
    return h
end

--==================== TARGETS ====================
local function normName(s)
    local n = string.lower(s)
    n = string.gsub(n, "[%s_%-%(%)]", "")
    return n
end

local function isGrandpa(obj)
    local n = normName(obj.Name)
    if string.find(n, "boat", 1, true) then return false end
    if string.find(n, "grandpahorseshoecrab", 1, true) then return true end
    if string.find(n, "grandpa", 1, true) and string.find(n, "crab", 1, true) then
        return true
    end
    return false
end

local function infoOf(obj)
    if obj:IsA("BasePart") then
        return obj.Position, obj.AssemblyLinearVelocity
    end
    local ok, cf = pcall(function()
        local c = obj:GetBoundingBox()
        return c
    end)
    if ok and cf then
        local part = obj.PrimaryPart or obj:FindFirstChildWhichIsA("BasePart", true)
        local vel = Vector3.zero
        if part then vel = part.AssemblyLinearVelocity end
        return cf.Position, vel
    end
    return nil, nil
end

local function collectTargets()
    local out = {}
    local char = LP.Character
    local seen = {}
    local list = workspace:GetDescendants()
    local i = 1
    while i <= #list do
        local d = list[i]
        local skip = false
        if char then
            if d:IsDescendantOf(char) then skip = true end
        end
        if not skip and (d:IsA("Model") or d:IsA("BasePart")) then
            local hit = isGrandpa(d)
            if not hit and d:IsA("BasePart") and d.Parent and d.Parent:IsA("Model") then
                hit = isGrandpa(d.Parent)
            end
            if hit then
                local root = d
                if d:IsA("BasePart") and d.Parent and d.Parent:IsA("Model") then
                    root = d.Parent
                end
                if not seen[root] then
                    local exp = blacklist[root]
                    if exp == nil or exp < os.clock() then
                        blacklist[root] = nil
                        local pos, vel = infoOf(root)
                        if pos then
                            seen[root] = true
                            out[#out + 1] = { obj = root, pos = pos, vel = vel }
                        end
                    end
                end
            end
        end
        i = i + 1
    end
    return out
end

local function nearestTarget(hrp)
    local best = nil
    local bestD = nil
    local list = collectTargets()
    local i = 1
    while i <= #list do
        local t = list[i]
        local d = (t.pos - hrp.Position).Magnitude
        if d <= CFG.MaxTargetDist and (bestD == nil or d < bestD) then
            best = t
            bestD = d
        end
        i = i + 1
    end
    return best
end

local function refreshTarget(t)
    local pos, vel = infoOf(t.obj)
    if not pos then return false end
    t.pos = pos
    if vel then t.vel = vel end
    return t.obj.Parent ~= nil
end

--==================== ESP ====================
local function espOn(model)
    if not CFG.ESP or esp[model] then return end
    local h = Instance.new("Highlight")
    h.FillColor = Color3.fromRGB(255, 140, 30)
    h.FillTransparency = 0.55
    h.OutlineColor = Color3.fromRGB(255, 70, 0)
    h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    h.Parent = model
    esp[model] = h
end

local function espClear()
    for m, h in pairs(esp) do
        if h and h.Parent then h:Destroy() end
    end
    esp = {}
end

--==================== FIRE ====================
local function fireButton()
    local pg = LP:FindFirstChild("PlayerGui")
    if not pg then return nil end
    local list = pg:GetDescendants()
    local i = 1
    while i <= #list do
        local g = list[i]
        if g:IsA("GuiButton") and g.Visible and onScreen(g) and not isOurs(g) then
            local n = string.lower(g.Name)
            local txt = ""
            if g:IsA("TextButton") then txt = string.lower(g.Text) end
            local isFire = string.find(n, "fire", 1, true)
                or string.find(n, "shoot", 1, true)
                or string.find(txt, "fire", 1, true)
            local isPull = string.find(n, "pull", 1, true)
                or string.find(txt, "pull", 1, true)
            if isFire and not isPull then return g end
        end
        i = i + 1
    end
    return nil
end

local function pullButtons(strict)
    local out = {}
    local pg = LP:FindFirstChild("PlayerGui")
    if not pg then return out end
    local v = CAM.ViewportSize
    local list = pg:GetDescendants()
    local i = 1
    while i <= #list do
        local g = list[i]
        if g:IsA("GuiButton") and g.Visible and onScreen(g) and not isOurs(g) then
            local n = string.lower(g.Name)
            local txt = ""
            if g:IsA("TextButton") then txt = string.lower(g.Text) end
            local hit = string.find(n, "pull", 1, true) or string.find(txt, "pull", 1, true)
            if not hit and not strict then
                local s = g.AbsoluteSize
                local area = s.X * s.Y
                local big = s.X < v.X * 0.8
                if big and area > 400 and area < 90000 then hit = true end
            end
            if hit then out[#out + 1] = g end
        end
        i = i + 1
    end
    return out
end

local function minigameOpen()
    if #pullButtons(true) > 0 then return true end
    if #pullButtons(false) > 0 then return true end
    return false
end

local function aimAt(t)
    local lead = t.vel * 0.3
    if lead.Magnitude > 28 then lead = lead.Unit * 28 end
    local aim = t.pos + lead
    CAM.CFrame = CFrame.lookAt(CAM.CFrame.Position, aim)
    return aim
end

local function shoot(t)
    S.Shots = S.Shots + 1
    local aim = aimAt(t)
    task.wait(0.06)
    local btn = fireButton()
    if btn then
        clickObj(btn)
    else
        local sp, vis = CAM:WorldToViewportPoint(aim)
        if vis then
            clickAt(sp.X, sp.Y)
        else
            local v = CAM.ViewportSize
            clickAt(v.X * 0.5, v.Y * 0.5)
        end
    end
    local char = getChar()
    if char then
        local tool = char:FindFirstChildOfClass("Tool")
        if tool then
            pcall(function() tool:Activate() end)
        end
    end
end

--==================== AUTO PULL ====================
local function autoPull(t)
    local start = os.clock()
    local empty = 0
    local side = 1
    local repin = os.clock()

    local char, hrp = getChar()
    if hrp then pcall(function() hrp.Anchored = true end) end

    while alive() and os.clock() - start < CFG.PullTimeout do
        local _, root = getChar()
        if root and holdPoint and os.clock() - repin > CFG.RepinEvery then
            pcall(function() root.CFrame = CFrame.new(holdPoint) end)
            repin = os.clock()
        end

        if not refreshTarget(t) then break end
        if root and (t.pos - root.Position).Magnitude > 95 then break end

        local btns = pullButtons(true)
        if #btns == 0 then btns = pullButtons(false) end

        if #btns > 0 then
            empty = 0
            local i = 1
            while i <= #btns do
                clickObj(btns[i])
                i = i + 1
            end
        else
            empty = empty + CFG.PullInterval
            if empty > CFG.PullEmptyLimit then break end
            local v = CAM.ViewportSize
            if side == 1 then
                clickAt(v.X * 0.27, v.Y * 0.5)
            else
                clickAt(v.X * 0.73, v.Y * 0.5)
            end
            side = -side
        end
        task.wait(CFG.PullInterval)
    end

    if root then pcall(function() root.Anchored = false end) end
    S.LastProgress = os.clock()
end

--==================== RECOVERY ====================
local function travel()
    local _, hrp = getChar()
    if not hrp then return end
    setStatus("Travelling to pocket")
    moveTo(hrp, CFG.PocketSpot)
    task.wait(0.4)
end

local function retreat()
    local _, hrp = getChar()
    if not hrp then return end
    setStatus("Low HP - retreating")
    log("retreat to heal")
    moveTo(hrp, CFG.SafeSpot)
    local start = os.clock()
    while alive() and os.clock() - start < 14 do
        local _, _, hum = getChar()
        if not hum or hum.Health / hum.MaxHealth > 0.85 then break end
        task.wait(0.4)
    end
end

local function recoverDeath()
    setStatus("Dead - recovering")
    log("died, waiting for respawn")
    local start = os.clock()
    while alive() and os.clock() - start < 25 do
        if getChar() then break end
        task.wait(0.5)
    end
    if alive() then
        task.wait(1.5)
        local _, hrp = getChar()
        if hrp then moveTo(hrp, CFG.PocketSpot) end
    end
end

--==================== HUNT ====================
local function hunt(t)
    local char, hrp = getChar()
    if not char then return false end
    espOn(t.obj)

    local stop = CFG.BaseStopDist
    local ok, _, size = pcall(function()
        local _, s = t.obj:GetBoundingBox()
        return s
    end)
    if ok and size then
        stop = math.clamp(size.Magnitude * 0.5 + 7, 10, 26)
    end

    if CFG.TeleportToTarget then
        local dir = hrp.Position - t.pos
        if dir.Magnitude < 1 then dir = Vector3.new(0, 0, 1) end
        local spot = t.pos + dir.Unit * stop + Vector3.new(0, 3, 0)
        moveTo(hrp, spot)
        holdPoint = spot
    else
        local _, _, hum = getChar()
        hum:MoveTo(t.pos)
        local start = os.clock()
        while alive() and os.clock() - start < 4 do
            if (hrp.Position - t.pos).Magnitude <= stop + 5 then break end
            task.wait(0.1)
        end
        holdPoint = hrp.Position
    end

    task.wait(0.08)
    if not ensureEquipped() then
        log("no harpoon in bag")
        return false
    end

    local shot = 1
    while shot <= CFG.MaxShots do
        if not alive() then return false end
        if not refreshTarget(t) then break end
        setStatus("Shot " .. shot .. "/" .. CFG.MaxShots)
        shoot(t)

        local start = os.clock()
        local hooked = false
        while os.clock() - start < 0.9 do
            if minigameOpen() then
                hooked = true
                break
            end
            task.wait(0.05)
        end

        if hooked then
            setStatus("Auto-pulling")
            autoPull(t)
            S.Catches = S.Catches + 1
            log("Caught #" .. S.Catches)
            task.wait(CFG.ReloadTime)
            ensureEquipped()
            return true
        end
        task.wait(CFG.ReloadTime)
        shot = shot + 1
    end

    blacklist[t.obj] = os.clock() + CFG.BlacklistTime
    log("blacklisted (missed)")
    return false
end

--==================== MAIN LOOP ====================
local function mainLoop()
    while alive() do
        task.wait(0.1)
        if S.Busy then
            -- continue
        else
            local char, hrp, hum = getChar()

            if not char then
                S.Busy = true
                recoverDeath()
                S.Busy = false
            elseif not ensureEquipped() then
                setStatus("No harpoon gun in bag")
                task.wait(0.8)
            elseif hum.Health / hum.MaxHealth < CFG.MinHealth then
                S.Busy = true
                retreat()
                S.Busy = false
            elseif CFG.AutoTravel and (hrp.Position - CFG.PocketSpot).Magnitude > 900 then
                S.Busy = true
                travel()
                S.Busy = false
            elseif os.clock() - S.LastProgress > CFG.WatchdogSecs then
                log("watchdog reset")
                S.LastProgress = os.clock()
                blacklist = {}
                S.Busy = true
                travel()
                S.Busy = false
            else
                local t = nearestTarget(hrp)
                if t then
                    S.Busy = true
                    local ok, err = pcall(hunt, t)
                    if not ok then log("hunt error: " .. tostring(err)) end
                    S.Busy = false
                    holdPoint = nil
                else
                    setStatus("Scanning for Grandpa Horseshoe Crab")
                    task.wait(0.4)
                end
            end
        end
    end
end

--==================== GUI ====================
local function buildGui()
    local old = LP.PlayerGui:FindFirstChild("GHC_HUD")
    if old then old:Destroy() end

    local gui = Instance.new("ScreenGui")
    gui.Name = "GHC_HUD"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 250
    gui.Parent = LP.PlayerGui
    HudGui = gui

    local f = Instance.new("Frame")
    f.Size = UDim2.fromOffset(250, 270)
    f.Position = UDim2.new(0, 14, 0, 80)
    f.BackgroundColor3 = Color3.fromRGB(13, 13, 16)
    f.BackgroundTransparency = 0.05
    f.BorderSizePixel = 0
    f.Active = true
    f.Draggable = true
    f.Parent = gui
    Instance.new("UICorner", f).CornerRadius = UDim.new(0, 9)

    local head = Instance.new("TextLabel")
    head.Size = UDim2.new(1, 0, 0, 24)
    head.BackgroundTransparency = 1
    head.Font = Enum.Font.GothamBold
    head.TextSize = 11
    head.TextColor3 = Color3.fromRGB(255, 145, 45)
    head.Text = "GHC - HARPOON ONLY"
    head.Parent = f

    Lbl = Instance.new("TextLabel")
    Lbl.Size = UDim2.new(1, -12, 0, 16)
    Lbl.Position = UDim2.new(0, 6, 0, 24)
    Lbl.BackgroundTransparency = 1
    Lbl.Font = Enum.Font.Code
    Lbl.TextSize = 10
    Lbl.TextXAlignment = Enum.TextXAlignment.Left
    Lbl.TextColor3 = Color3.fromRGB(215, 215, 220)
    Lbl.Text = "Idle"
    Lbl.Parent = f

    local stats = Instance.new("TextLabel")
    stats.Size = UDim2.new(1, -12, 0, 14)
    stats.Position = UDim2.new(0, 6, 0, 40)
    stats.BackgroundTransparency = 1
    stats.Font = Enum.Font.Code
    stats.TextSize = 10
    stats.TextXAlignment = Enum.TextXAlignment.Left
    stats.TextColor3 = Color3.fromRGB(120, 215, 140)
    stats.Text = "caught 0"
    stats.Parent = f

    local function mk(txt, x, w, col, cb)
        local b = Instance.new("TextButton")
        b.Size = UDim2.fromOffset(w, 24)
        b.Position = UDim2.new(0, 6 + x, 0, 58)
        b.BackgroundColor3 = col
        b.BorderSizePixel = 0
        b.Font = Enum.Font.GothamMedium
        b.TextSize = 10
        b.TextColor3 = Color3.new(1, 1, 1)
        b.Text = txt
        b.Parent = f
        Instance.new("UICorner", b).CornerRadius = UDim.new(0, 5)
        b.MouseButton1Click:Connect(cb)
    end

    mk("START", 0, 58, Color3.fromRGB(30, 126, 56), function()
        if S.Running then return end
        S.Running = true
        S.Catches = 0
        S.Shots = 0
        S.LastProgress = os.clock()
        setStatus("Starting")
        log("started")
        task.spawn(mainLoop)
    end)

    mk("STOP", 60, 58, Color3.fromRGB(148, 40, 40), function()
        S.Running = false
        espClear()
        holdPoint = nil
        local _, hrp, hum = getChar()
        if hum and hrp then hum:MoveTo(hrp.Position) end
        setStatus("Stopped")
        log("stopped")
    end)

    mk("TO POCKET", 120, 74, Color3.fromRGB(50, 56, 108), function()
        task.spawn(travel)
    end)

    mk("CLEAR ESP", 196, 50, Color3.fromRGB(58, 58, 72), function()
        espClear()
    end)

    LogBox = Instance.new("ScrollingFrame")
    LogBox.Size = UDim2.new(1, -12, 1, -96)
    LogBox.Position = UDim2.new(0, 6, 0, 88)
    LogBox.BackgroundColor3 = Color3.fromRGB(6, 6, 8)
    LogBox.BorderSizePixel = 0
    LogBox.ScrollBarThickness = 3
    LogBox.CanvasSize = UDim2.fromOffset(0, 200)
    LogBox.Parent = f
    Instance.new("UICorner", LogBox).CornerRadius = UDim.new(0, 4)

    task.spawn(function()
        while gui.Parent do
            stats.Text = "caught " .. S.Catches .. " | shots " .. S.Shots
            task.wait(0.5)
        end
    end)
end

--==================== BOOT ====================
buildGui()
log("loaded - harpoon + diving gear, then START")
local h0 = findHarpoon()
if h0 then
    log("harpoon detected: " .. h0.Name)
else
    log("no harpoon found in backpack")
end