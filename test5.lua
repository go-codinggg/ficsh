--[[
  Fisch | Grandpa Horseshoe Crab Auto-Spear (Desolate Pocket)
  Executor: Delta (Android) / any

  EDITS vs v1:
  - Harpoons only (rods + spears rejected, best gun auto-picked)
  - Grandpa Horseshoe Crab ONLY (boat model filtered)
  - Auto-pull always on
  - Miss retry + blacklist, anchor during pull, health/death recovery
]]

local Players = game:GetService("Players")
local VIM     = game:GetService("VirtualInputManager")

local LP  = Players.LocalPlayer
local CAM = workspace.CurrentCamera

--=====================================================================
-- CONFIG
--=====================================================================
local CFG = {
    AutoTravel       = true,
    TeleportToTarget = true,
    StopDist         = 13,
    MaxTargetDist    = 420,
    FireCooldown     = 0.55,
    ReloadTime       = 0.7,
    MaxShots         = 3,
    PullTimeout      = 13,
    PullInterval     = 0.04,
    PullEmptyLimit   = 3,
    BlacklistTime    = 20,
    MinHealth        = 0.3,
    WatchdogSecs     = 45,
    Highlight        = true,

    PocketSpot = Vector3.new(-1660, -228, -2900),
    SafeSpot   = Vector3.new(-1625, -205, -2785),

    -- harpoon guns only, best first
    HarpoonList = {
        "trident striker", "cusk-shot", "relic piercer", "crystal crasher",
        "great dream waker", "halibut harpoon gun", "clickbait chaser",
        "frost biter", "breeze guster", "titanic scalder", "steady harpoon gun",
        "scrap-cannon", "fungal harpoon gun", "sightless oracle",
    },
}

--=====================================================================
-- STATE
--=====================================================================
local state = {
    Running = false, Busy = false, Status = "Idle",
    Caught = 0, Shots = 0, LastProgress = os.clock(),
}
local blacklist = {}
local highlighted = {}
local holdPoint = nil
local Gui = nil

local function setStatus(s)
    state.Status = s
    if state.Lbl then state.Lbl.Text = s end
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
    clickAt(p.X + s.X * 0.5, p.Y + s.Y * 0.5)
    return true
end

local function isOnScreen(o)
    local p, v = o.AbsolutePosition, CAM.ViewportSize
    return p.X > -30 and p.Y > -30 and p.X < v.X and p.Y < v.Y
end

local function isOurs(o)
    return Gui ~= nil and o:IsDescendantOf(Gui)
end

--=====================================================================
-- HARPOON (HARPOONS ONLY)
--=====================================================================
local function scoreHarpoon(name)
    local n = name:lower()
    if n:find("rod", 1, true) then return nil end
    if n:find("spear", 1, true) then return nil end
    for i, p in ipairs(CFG.HarpoonList) do
        if n:find(p, 1, true) then return i end
    end
    if n:find("harpoon", 1, true) then return 99 end
    return nil
end

local function findHarpoon()
    local best, bestScore
    for _, cont in ipairs({ LP:FindFirstChild("Backpack"), LP.Character }) do
        if cont then
            for _, t in ipairs(cont:GetChildren()) do
                if t:IsA("Tool") then
                    local s = scoreHarpoon(t.Name)
                    if s and (not bestScore or s < bestScore) then
                        best, bestScore = t, s
                    end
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
        if h.Parent ~= char then pcall(function() h.Parent = char end) end
        task.wait(0.15)
    end
    return h
end

--=====================================================================
-- TARGETING (GRANDPA ONLY)
--=====================================================================
local function normName(s)
    return (s:lower():gsub("[%s_%-%(%)]", ""))
end

local function isGrandpa(o)
    local n = normName(o.Name)
    if n:find("boat", 1, true) then return false end
    if n:find("grandpahorseshoecrab", 1, true) then return true end
    if n:find("grandpa", 1, true) and n:find("crab", 1, true) then return true end
    return false
end

local function infoOf(o)
    if o:IsA("BasePart") then return o.Position, o.AssemblyLinearVelocity end
    local ok, cf = pcall(function() return (o:GetBoundingBox()) end)
    if ok and cf then
        local part = o.PrimaryPart or o:FindFirstChildWhichIsA("BasePart", true)
        return cf.Position, part and part.AssemblyLinearVelocity or Vector3.zero
    end
end

local function getTargets()
    local out, seen = {}, {}
    local char = LP.Character
    for _, d in ipairs(workspace:GetDescendants()) do
        if (d:IsA("Model") or d:IsA("BasePart")) and not (char and d:IsDescendantOf(char)) then
            local hit = isGrandpa(d)
            if not hit and d:IsA("BasePart") and d.Parent and d.Parent:IsA("Model") then
                hit = isGrandpa(d.Parent)
            end
            if hit then
                local root = d
                if d:IsA("BasePart") and d.Parent and d.Parent:IsA("Model") then root = d.Parent end
                if not seen[root] then
                    local exp = blacklist[root]
                    if not exp or exp < os.clock() then
                        blacklist[root] = nil
                        local pos, vel = infoOf(root)
                        if pos then
                            seen[root] = true
                            table.insert(out, { model = root, pos = pos, vel = vel })
                        end
                    end
                end
            end
        end
    end
    return out
end

local function bestTarget(hrp)
    local best, bestD
    for _, t in ipairs(getTargets()) do
        local d = (t.pos - hrp.Position).Magnitude
        if d <= CFG.MaxTargetDist and (not bestD or d < bestD) then best, bestD = t, d end
    end
    return best
end

local function refresh(t)
    local pos, vel = infoOf(t.model)
    if not pos then return false end
    t.pos = pos
    if vel then t.vel = vel end
    return t.model.Parent ~= nil
end

local function highlight(model)
    if not CFG.Highlight or highlighted[model] then return end
    local h = Instance.new("Highlight")
    h.FillColor = Color3.fromRGB(255, 150, 40)
    h.FillTransparency = 0.55
    h.OutlineColor = Color3.fromRGB(255, 90, 0)
    h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    h.Parent = model
    highlighted[model] = h
end

local function clearHighlights()
    for m, h in pairs(highlighted) do
        if h and h.Parent then h:Destroy() end
    end
    highlighted = {}
end

--=====================================================================
-- AIM / FIRE
--=====================================================================
local function aimAt(t)
    local lead = t.vel * 0.3
    if lead.Magnitude > 28 then lead = lead.Unit * 28 end
    local aim = t.pos + lead
    CAM.CFrame = CFrame.lookAt(CAM.CFrame.Position, aim)
    return aim
end

local function findFireButton()
    local pg = LP:FindFirstChild("PlayerGui")
    if not pg then return end
    for _, g in ipairs(pg:GetDescendants()) do
        if g:IsA("GuiButton") and g.Visible and isOnScreen(g) and not isOurs(g) then
            local n = g.Name:lower()
            local txt = g:IsA("TextButton") and g.Text:lower() or ""
            local isFire = n:find("fire") or n:find("shoot") or txt:find("fire")
            local isPull = n:find("pull") or txt:find("pull")
            if isFire and not isPull then return g end
        end
    end
end

local function fire(t)
    state.Shots += 1
    local aim = aimAt(t)
    task.wait(0.06)
    local btn = findFireButton()
    if btn then
        clickGui(btn)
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
        if tool then pcall(function() tool:Activate() end) end
    end
end

--=====================================================================
-- PULL MINIGAME
--=====================================================================
local function findPullButtons(strict)
    local pg = LP:FindFirstChild("PlayerGui")
    local out = {}
    if not pg then return out end
    local v = CAM.ViewportSize
    for _, g in ipairs(pg:GetDescendants()) do
        if g:IsA("GuiButton") and g.Visible and isOnScreen(g) and not isOurs(g) then
            local n = g.Name:lower()
            local txt = g:IsA("TextButton") and g.Text:lower() or ""
            local hit = n:find("pull") or txt:find("pull")
            if not hit and not strict then
                local s = g.AbsoluteSize
                local area = s.X * s.Y
                if area > 400 and area < v.X * v.Y * 0.15 then hit = true end
            end
            if hit then table.insert(out, g) end
        end
    end
    return out
end

local function doPull(t)
    local t0, empty, side, repin = os.clock(), 0, 1, os.clock()
    local _, hrp = getChar()
    if hrp then pcall(function() hrp.Anchored = true end) end

    while state.Running and os.clock() - t0 < CFG.PullTimeout do
        local _, root = getChar()
        if root and holdPoint and os.clock() - repin > 1 then
            pcall(function() root.CFrame = CFrame.new(holdPoint) end)
            repin = os.clock()
        end

        if not refresh(t) then break end
        if root and (t.pos - root.Position).Magnitude > 95 then break end

        local btns = findPullButtons(true)
        if #btns == 0 then btns = findPullButtons(false) end

        if #btns > 0 then
            empty = 0
            for _, b in ipairs(btns) do clickGui(b) end
        else
            empty += CFG.PullInterval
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
    state.LastProgress = os.clock()
end

--=====================================================================
-- TRAVEL / RECOVERY
--=====================================================================
local function travel()
    local _, hrp = getChar()
    if not hrp then return end
    setStatus("Travelling to Desolate Pocket")
    hrp.AssemblyLinearVelocity = Vector3.zero
    hrp.CFrame = CFrame.new(CFG.PocketSpot)
    task.wait(0.5)
end

local function retreat()
    local _, hrp = getChar()
    if not hrp then return end
    setStatus("Low HP - retreating")
    hrp.AssemblyLinearVelocity = Vector3.zero
    hrp.CFrame = CFrame.new(CFG.SafeSpot)
    local t0 = os.clock()
    while state.Running and os.clock() - t0 < 14 do
        local _, _, hum = getChar()
        if not hum or hum.Health / hum.MaxHealth > 0.85 then break end
        task.wait(0.4)
    end
end

local function recoverDeath()
    setStatus("Died - recovering")
    local t0 = os.clock()
    while state.Running and os.clock() - t0 < 25 do
        if getChar() then break end
        task.wait(0.5)
    end
    if state.Running then
        task.wait(1.5)
        local _, hrp = getChar()
        if hrp then hrp.CFrame = CFrame.new(CFG.PocketSpot) end
    end
end

--=====================================================================
-- HUNT STEP
--=====================================================================
local function huntTarget(t)
    local char, hrp = getChar()
    if not char then return false end
    highlight(t.model)

    local stop = CFG.StopDist
    local okB, cf = pcall(function() return (t.model:GetBoundingBox()) end)
    if okB and cf then
        local _, size = t.model:GetBoundingBox()
        stop = math.clamp(size.Magnitude * 0.5 + 7, 10, 26)
    end

    if CFG.TeleportToTarget then
        local dir = hrp.Position - t.pos
        if dir.Magnitude < 1 then dir = Vector3.new(0, 0, 1) end
        local spot = t.pos + dir.Unit * stop + Vector3.new(0, 3, 0)
        hrp.AssemblyLinearVelocity = Vector3.zero
        pcall(function() hrp.CFrame = CFrame.new(spot) end)
        holdPoint = spot
    else
        local _, _, hum = getChar()
        hum:MoveTo(t.pos)
        task.wait(1.2)
        holdPoint = hrp.Position
    end

    if not ensureEquipped() then
        setStatus("No harpoon gun in bag")
        return false
    end

    for shot = 1, CFG.MaxShots do
        if not state.Running then return false end
        if not refresh(t) then break end

        setStatus(("Firing %d/%d"):format(shot, CFG.MaxShots))
        fire(t)

        local t0 = os.clock()
        local hooked = false
        while os.clock() - t0 < 0.9 do
            if #findPullButtons(true) > 0 or #findPullButtons(false) > 0 then
                hooked = true
                break
            end
            task.wait(0.05)
        end

        if hooked then
            setStatus("Auto-pulling")
            doPull(t)
            state.Caught += 1
            setStatus(("Pulls: %d | Hunting"):format(state.Caught))
            task.wait(CFG.FireCooldown)
            ensureEquipped()
            return true
        end
        task.wait(CFG.ReloadTime)
    end

    blacklist[t.model] = os.clock() + CFG.BlacklistTime
    return false
end

--=====================================================================
-- MAIN LOOP
--=====================================================================
local function mainLoop()
    while state.Running do
        task.wait(0.12)
        if not state.Busy then
            local char, hrp, hum = getChar()
            if not char then
                state.Busy = true; recoverDeath(); state.Busy = false
            elseif not ensureEquipped() then
                setStatus("No harpoon gun in bag")
                task.wait(0.8)
            elseif hum.Health / hum.MaxHealth < CFG.MinHealth then
                state.Busy = true; retreat(); state.Busy = false
            elseif CFG.AutoTravel and (hrp.Position - CFG.PocketSpot).Magnitude > 900 then
                state.Busy = true; travel(); state.Busy = false
            elseif os.clock() - state.LastProgress > CFG.WatchdogSecs then
                state.LastProgress = os.clock()
                blacklist = {}
                state.Busy = true; travel(); state.Busy = false
            else
                local t = bestTarget(hrp)
                if t then
                    state.Busy = true
                    local ok, err = pcall(huntTarget, t)
                    if not ok then setStatus("Error: " .. tostring(err)) end
                    state.Busy = false
                    holdPoint = nil
                else
                    setStatus("Searching roamers...")
                    task.wait(0.35)
                end
            end
        end
    end
end

--=====================================================================
-- GUI
--=====================================================================
local function buildGui()
    local old = LP.PlayerGui:FindFirstChild("GHC_Auto")
    if old then old:Destroy() end

    local gui = Instance.new("ScreenGui")
    gui.Name = "GHC_Auto"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 99
    gui.Parent = LP.PlayerGui
    Gui = gui

    local frame = Instance.new("Frame")
    frame.Size = UDim2.fromOffset(232, 214)
    frame.Position = UDim2.new(0, 18, 0, 90)
    frame.BackgroundColor3 = Color3.fromRGB(16, 16, 20)
    frame.BackgroundTransparency = 0.08
    frame.BorderSizePixel = 0
    frame.Active = true
    frame.Draggable = true
    frame.Parent = gui
    Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 10)

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, 0, 0, 30)
    title.BackgroundTransparency = 1
    title.Font = Enum.Font.GothamBold
    title.TextSize = 13
    title.TextColor3 = Color3.fromRGB(255, 165, 60)
    title.Text = "GHC HARPOON ONLY"
    title.Parent = frame

    state.Lbl = Instance.new("TextLabel")
    state.Lbl.Size = UDim2.new(1, -16, 0, 20)
    state.Lbl.Position = UDim2.new(0, 8, 0, 34)
    state.Lbl.BackgroundTransparency = 1
    state.Lbl.Font = Enum.Font.Gotham
    state.Lbl.TextSize = 11
    state.Lbl.TextXAlignment = Enum.TextXAlignment.Left
    state.Lbl.TextColor3 = Color3.fromRGB(200, 200, 200)
    state.Lbl.Text = "Idle"
    state.Lbl.Parent = frame

    local function button(text, y, color, cb)
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(1, -16, 0, 28)
        b.Position = UDim2.new(0, 8, 0, y)
        b.BackgroundColor3 = color
        b.BorderSizePixel = 0
        b.Font = Enum.Font.GothamMedium
        b.TextSize = 12
        b.TextColor3 = Color3.new(1, 1, 1)
        b.Text = text
        b.Parent = frame
        Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
        b.MouseButton1Click:Connect(cb)
        return b
    end

    button("START", 58, Color3.fromRGB(36, 130, 60), function()
        if state.Running then return end
        state.Running = true
        state.Caught = 0
        state.Shots = 0
        state.LastProgress = os.clock()
        setStatus("Starting...")
        task.spawn(function() if CFG.AutoTravel then travel() end end)
        task.spawn(mainLoop)
    end)

    button("STOP", 90, Color3.fromRGB(150, 45, 45), function()
        state.Running = false
        setStatus("Stopped")
        clearHighlights()
        holdPoint = nil
        local _, hrp, hum = getChar()
        if hum and hrp then hum:MoveTo(hrp.Position) end
    end)

    button("TO POCKET", 124, Color3.fromRGB(70, 70, 85), function()
        task.spawn(travel)
    end)

    button("CLEAR ESP", 156, Color3.fromRGB(70, 70, 85), function()
        clearHighlights()
    end)

    local stats = Instance.new("TextLabel")
    stats.Size = UDim2.new(1, -16, 0, 18)
    stats.Position = UDim2.new(0, 8, 0, 190)
    stats.BackgroundTransparency = 1
    stats.Font = Enum.Font.Code
    stats.TextSize = 11
    stats.TextXAlignment = Enum.TextXAlignment.Left
    stats.TextColor3 = Color3.fromRGB(120, 220, 140)
    stats.Text = "caught 0 | xp ~0"
    stats.Parent = frame

    task.spawn(function()
        while gui.Parent do
            stats.Text = ("caught %d | xp ~%d"):format(state.Caught, state.Caught * 80000)
            task.wait(0.5)
        end
    end)
end

buildGui()
task.spawn(mainLoop)
print("[GHC Harpoon Only] loaded - press START")