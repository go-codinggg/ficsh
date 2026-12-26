--[[
  Fisch | Grandpa Horseshoe Crab | HARPOON ONLY (Desolate Pocket)
  Delta (Android)

  WHY THE LAST ONE FAILED
  - QTE buttons are pre-created and repositioned, not spawned.
    An existence diff never sees them as "new".
  - Auto-pull was chained to the script's own shot, so a manual
    shot never triggered it.

  FIX
  - QTE detected by MOTION: any small GuiObject whose screen position
    moved between polls is a pull button. Naming/visibility irrelevant.
  - Puller runs in its own watcher thread for the whole session, so it
    fires on manual shots as well as scripted ones.
]]

local Players = game:GetService("Players")
local VIM     = game:GetService("VirtualInputManager")

local LP  = Players.LocalPlayer
local CAM = workspace.CurrentCamera

local CFG = {
    AutoTravel       = true,
    TeleportToTarget = true,
    StopDist         = 13,
    MaxTargetDist    = 240,
    FireCooldown     = 0.5,
    ReloadTime       = 0.7,
    MaxShots         = 3,
    PullTimeout      = 12,
    PullIdleEnd      = 2.5,
    PullInterval     = 0.045,
    MoveThreshold    = 3,
    BlacklistTime    = 20,
    MinHealth        = 0.3,
    WatchdogSecs     = 40,
    Highlight        = true,
    PocketSpot       = Vector3.new(-1660, -228, -2900),
    SafeSpot         = Vector3.new(-1625, -205, -2785),
}

local state = {
    Running = false, Busy = false, Pulling = false,
    Caught = 0, Shots = 0, LastProgress = os.clock(),
}
local blacklist, highlighted = {}, {}
local holdPoint, Gui, fireBtnName = nil, nil, nil

local function setStatus(s)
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
    task.wait(0.022)
    VIM:SendMouseButtonEvent(x, y, 0, false, game, 0)
end

local function clickGui(o)
    if not o then return false end
    local p, s = o.AbsolutePosition, o.AbsoluteSize
    if s.X < 8 or s.Y < 8 then return false end
    clickAt(p.X + s.X * 0.5, p.Y + s.Y * 0.5)
    return true
end

local function onScreen(o)
    local p, v = o.AbsolutePosition, CAM.ViewportSize
    return p.X > -20 and p.Y > -20 and p.X < v.X and p.Y < v.Y
end

local function isOurs(o)
    return Gui ~= nil and o:IsDescendantOf(Gui)
end

-- effective visibility: own flag + every ancestor + ScreenGui.Enabled
local function visibleChain(o)
    local n = o
    while n and n ~= LP.PlayerGui do
        if n:IsA("ScreenGui") then
            if not n.Enabled then return false end
        elseif n:IsA("GuiObject") then
            if not n.Visible then return false end
        end
        n = n.Parent
    end
    return true
end

--=====================================================================
-- QTE DETECTION BY MOTION
--=====================================================================
local lastPos = {}

local function qteCandidates()
    local out = {}
    local v = CAM.ViewportSize
    local capX, capY = v.X * 0.55, v.Y * 0.55

    for _, d in ipairs(LP.PlayerGui:GetDescendants()) do
        if d:IsA("GuiObject") and not isOurs(d) then
            local s = d.AbsoluteSize
            if s.X >= 10 and s.Y >= 10 and s.X <= capX and s.Y <= capY then
                if visibleChain(d) and onScreen(d) then
                    local p = d.AbsolutePosition
                    local prev = lastPos[d]
                    lastPos[d] = p
                    if prev then
                        local moved = (p - prev).Magnitude
                        if moved >= CFG.MoveThreshold then
                            table.insert(out, { obj = d, pos = p, size = s })
                        end
                    end
                else
                    lastPos[d] = nil
                end
            else
                lastPos[d] = nil
            end
        end
    end
    table.sort(out, function(a, b)
        return a.size.X * a.size.Y < b.size.X * b.size.Y
    end)
    return out
end

local function primePositions()
    lastPos = {}
    for _, d in ipairs(LP.PlayerGui:GetDescendants()) do
        if d:IsA("GuiObject") then lastPos[d] = d.AbsolutePosition end
    end
end

--=====================================================================
-- PULLER
--=====================================================================
local function doPull(t)
    if state.Pulling then return end
    state.Pulling = true
    local start, idle, repin = os.clock(), 0, os.clock()
    local cooldown = {}

    while state.Running and os.clock() - start < CFG.PullTimeout do
        local _, root = getChar()
        if root and holdPoint and os.clock() - repin > 1 then
            pcall(function() root.CFrame = CFrame.new(holdPoint) end)
            repin = os.clock()
        end

        local cands = qteCandidates()
        if #cands == 0 then
            idle = idle + CFG.PullInterval
            if idle > CFG.PullIdleEnd then break end
        else
            idle = 0
            local now = os.clock()
            for _, c in ipairs(cands) do
                local last = cooldown[c.obj]
                if not last or now - last > 0.1 then
                    cooldown[c.obj] = now
                    clickGui(c.obj)
                end
            end
        end
        task.wait(CFG.PullInterval)
    end

    state.Pulling = false
    state.LastProgress = os.clock()
end

-- runs forever while started: catches manual shots too
local function qteWatcher()
    while state.Running do
        task.wait(0.04)
        if not state.Pulling and not state.Busy then
            local char = getChar()
            local tool = char and char:FindFirstChildOfClass("Tool")
            if tool and findHarpoon() then
                if #qteCandidates() > 0 then
                    local _, hrp = getChar()
                    if hrp then holdPoint = hrp.Position end
                    setStatus("QTE - pulling")
                    doPull(nil)
                end
            end
        end
    end
end

--=====================================================================
-- HARPOON
--=====================================================================
local HARPOONS = {
    "harpoon", "trident striker", "cusk-shot", "relic piercer",
    "crystal crasher", "great dream waker", "clickbait chaser",
    "frost biter", "breeze guster", "titanic scalder", "steady harpoon",
    "scrap-cannon", "sightless oracle",
}

local function findHarpoon()
    for _, cont in ipairs({ LP:FindFirstChild("Backpack"), LP.Character }) do
        if cont then
            for _, t in ipairs(cont:GetChildren()) do
                if t:IsA("Tool") then
                    local n = t.Name:lower()
                    if not n:find("rod", 1, true) and not n:find("spear", 1, true) then
                        for _, k in ipairs(HARPOONS) do
                            if n:find(k, 1, true) then return t end
                        end
                    end
                end
            end
        end
    end
end

local function ensureEquipped()
    local char = getChar()
    if not char then return end
    local h = findHarpoon()
    if not h then return nil end
    if h.Parent ~= char then
        local hum = char:FindFirstChildOfClass("Humanoid")
        if hum then pcall(function() hum:EquipTool(h) end) end
        task.wait(0.12)
    end
    return h
end

--=====================================================================
-- FIRE BUTTON (learned by appearance)
--=====================================================================
local baseVisible = {}

local function snapshot()
    baseVisible = {}
    for _, d in ipairs(LP.PlayerGui:GetDescendants()) do
        if d:IsA("GuiObject") then baseVisible[d] = visibleChain(d) end
    end
end

local function learnFireButton()
    if fireBtnName then return end
    snapshot()
    if not ensureEquipped() then return end
    task.wait(0.4)
    for _, d in ipairs(LP.PlayerGui:GetDescendants()) do
        if d:IsA("GuiButton") and d.Visible and onScreen(d) and not isOurs(d) then
            if baseVisible[d] ~= true then
                fireBtnName = d.Name
                print("[GHC] fire button = " .. d.Name)
                return
            end
        end
    end
end

local function fireButton()
    if not fireBtnName then return nil end
    for _, d in ipairs(LP.PlayerGui:GetDescendants()) do
        if d:IsA("GuiButton") and d.Name == fireBtnName and d.Visible and onScreen(d) then
            return d
        end
    end
end

--=====================================================================
-- TARGETING
--=====================================================================
local function normName(s)
    return (s:lower():gsub("[%s_%-%(%)]", ""))
end

local function tierOf(o)
    local n = normName(o.Name)
    if n:find("boat", 1, true) then return nil end
    if n:find("grandpahorseshoecrab", 1, true) then return 0 end
    if n:find("grandpa", 1, true) and n:find("crab", 1, true) then return 0 end
    if n:find("horseshoecrab", 1, true) then return 1 end
    if n:find("crab", 1, true) then return 1 end
    return nil
end

local function infoOf(o)
    if o:IsA("BasePart") then return o.Position, o.AssemblyLinearVelocity end
    local ok, cf = pcall(function() return (o:GetBoundingBox()) end)
    if ok and cf then
        local p = o.PrimaryPart or o:FindFirstChildWhichIsA("BasePart", true)
        return cf.Position, p and p.AssemblyLinearVelocity or Vector3.zero
    end
end

local function getTargets(hrp)
    local out, seen = {}, {}
    local char = LP.Character
    for _, d in ipairs(workspace:GetDescendants()) do
        if (d:IsA("Model") or d:IsA("BasePart")) and not (char and d:IsDescendantOf(char)) then
            local root = d
            if d:IsA("BasePart") and d.Parent and d.Parent:IsA("Model") then root = d.Parent end
            if not seen[root] then
                local tier = tierOf(root)
                if tier then
                    local exp = blacklist[root]
                    if not exp or exp < os.clock() then
                        blacklist[root] = nil
                        local pos, vel = infoOf(root)
                        if pos and (pos - hrp.Position).Magnitude <= CFG.MaxTargetDist then
                            seen[root] = true
                            table.insert(out, { model = root, pos = pos, vel = vel or Vector3.zero, tier = tier })
                        end
                    end
                end
            end
        end
    end
    return out
end

local function bestTarget(hrp)
    local best, bestScore
    for _, t in ipairs(getTargets(hrp)) do
        local score = t.tier * 1000 + (t.pos - hrp.Position).Magnitude
        if not bestScore or score < bestScore then best, bestScore = t, score end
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

local function highlight(m)
    if not CFG.Highlight or highlighted[m] then return end
    local h = Instance.new("Highlight")
    h.FillColor = Color3.fromRGB(255, 150, 40)
    h.FillTransparency = 0.55
    h.OutlineColor = Color3.fromRGB(255, 90, 0)
    h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    h.Parent = m
    highlighted[m] = h
end

local function clearHighlights()
    for m, h in pairs(highlighted) do if h and h.Parent then h:Destroy() end end
    highlighted = {}
end

--=====================================================================
-- FIRE
--=====================================================================
local function fire(t)
    state.Shots += 1
    local aim
    if t then
        local lead = t.vel * 0.3
        if lead.Magnitude > 28 then lead = lead.Unit * 28 end
        aim = t.pos + lead
        CAM.CFrame = CFrame.lookAt(CAM.CFrame.Position, aim)
    else
        aim = CAM.CFrame.LookVector * 50 + CAM.CFrame.Position
    end
    task.wait(0.07)

    local btn = fireButton()
    if btn then
        clickGui(btn)
    else
        local sp, vis = CAM:WorldToViewportPoint(aim)
        if vis then
            clickAt(sp.X, sp.Y)
        else
            local v = CAM.ViewportSize
            clickAt(v.X * 0.5, v.Y * 0.42)
        end
    end

    local char = getChar()
    if char then
        local tool = char:FindFirstChildOfClass("Tool")
        if tool then pcall(function() tool:Activate() end) end
    end
end

--=====================================================================
-- TRAVEL / RECOVERY
--=====================================================================
local function travel()
    local _, hrp = getChar()
    if not hrp then return end
    setStatus("Travelling")
    hrp.AssemblyLinearVelocity = Vector3.zero
    hrp.CFrame = CFrame.new(CFG.PocketSpot)
    task.wait(0.4)
end

local function retreat()
    local _, hrp = getChar()
    if not hrp then return end
    setStatus("Retreating")
    hrp.CFrame = CFrame.new(CFG.SafeSpot)
    local t0 = os.clock()
    while state.Running and os.clock() - t0 < 14 do
        local _, _, hum = getChar()
        if not hum or hum.Health / hum.MaxHealth > 0.85 then break end
        task.wait(0.4)
    end
end

local function recoverDeath()
    setStatus("Recovering")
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
-- HUNT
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
    end

    if not ensureEquipped() then
        setStatus("No harpoon in bag")
        return false
    end
    learnFireButton()

    for shot = 1, CFG.MaxShots do
        if not state.Running then return false end
        if not refresh(t) then break end

        setStatus(("Shot %d/%d - %s"):format(shot, CFG.MaxShots, t.model.Name))
        fire(t)

        -- wait for the watcher to take over the QTE
        local t0 = os.clock()
        local hooked = false
        while os.clock() - t0 < 1.2 do
            if state.Pulling then hooked = true break end
            task.wait(0.04)
        end

        if hooked then
            while state.Pulling and state.Running do task.wait(0.1) end
            state.Caught += 1
            setStatus(("Caught %d"):format(state.Caught))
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
-- LOOP
--=====================================================================
local function mainLoop()
    while state.Running do
        task.wait(0.12)
        if not state.Busy and not state.Pulling then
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
                    if not ok then setStatus("Err: " .. tostring(err)) end
                    state.Busy = false
                    holdPoint = nil
                else
                    setStatus("Scanning...")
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
    frame.Size = UDim2.fromOffset(232, 232)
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
        setStatus("Starting")
        primePositions()
        task.spawn(function()
            ensureEquipped()
            task.wait(0.4)
            learnFireButton()
            travel()
        end)
        task.spawn(mainLoop)
        task.spawn(qteWatcher)
    end)

    button("STOP", 90, Color3.fromRGB(150, 45, 45), function()
        state.Running = false
        state.Pulling = false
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

    button("RESCAN UI", 188, Color3.fromRGB(70, 70, 85), function()
        fireBtnName = nil
        snapshot()
        task.spawn(learnFireButton)
        setStatus("Rescanned UI")
    end)

    local stats = Instance.new("TextLabel")
    stats.Size = UDim2.new(1, -16, 0, 18)
    stats.Position = UDim2.new(0, 8, 0, 218)
    stats.BackgroundTransparency = 1
    stats.Font = Enum.Font.Code
    stats.TextSize = 11
    stats.TextXAlignment = Enum.TextXAlignment.Left
    stats.TextColor3 = Color3.fromRGB(120, 220, 140)
    stats.Text = "caught 0"
    stats.Parent = frame

    task.spawn(function()
        while gui.Parent do
            stats.Text = ("caught %d | xp ~%d | fb:%s")
                :format(state.Caught, state.Caught * 80000, tostring(fireBtnName))
            task.wait(0.5)
        end
    end)
end

buildGui()
print("[GHC] loaded - harpoon in bag, then START")