--[[
  Fisch | Grandpa Horseshoe Crab | HARPOON ONLY
  START = go to the pocket and hunt. STOP = quit.
]]

local Players = game:GetService("Players")
local VIM     = game:GetService("VirtualInputManager")

local LP  = Players.LocalPlayer
local CAM = workspace.CurrentCamera

local CFG = {
    StopDist      = 13,
    MaxTargetDist = 240,
    Reload        = 0.7,
    MaxShots      = 3,
    PullTimeout   = 12,
    PullIdleEnd   = 2.5,
    PullInterval  = 0.045,
    MoveThreshold = 3,
    Blacklist     = 20,
    PocketSpot    = Vector3.new(-1660, -228, -2900),
    SafeSpot      = Vector3.new(-1625, -205, -2785),
}

local running = false
local busy = false
local pulling = false
local caught = 0
local blacklist = {}
local holdPoint = nil
local fireBtnName = nil
local lastPos = {}
local baseVis = {}
local Lbl = nil
local Gui = nil

local function status(s)
    if Lbl then Lbl.Text = s end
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

local function ours(o)
    return Gui ~= nil and o:IsDescendantOf(Gui)
end

local function visChain(o)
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

local function prime()
    lastPos = {}
    for _, d in ipairs(LP.PlayerGui:GetDescendants()) do
        if d:IsA("GuiObject") then lastPos[d] = d.AbsolutePosition end
    end
end

-- pull buttons are found by movement
local function qte()
    local out = {}
    local v = CAM.ViewportSize
    for _, d in ipairs(LP.PlayerGui:GetDescendants()) do
        if d:IsA("GuiObject") and not ours(d) then
            local s = d.AbsoluteSize
            if s.X >= 10 and s.Y >= 10 and s.X <= v.X * 0.55 and s.Y <= v.Y * 0.55
                and visChain(d) and onScreen(d) then
                local p = d.AbsolutePosition
                local prev = lastPos[d]
                lastPos[d] = p
                if prev and (p - prev).Magnitude >= CFG.MoveThreshold then
                    out[#out + 1] = { obj = d, size = s }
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

-- harpoons only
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

local function equip()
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

local function norm(s)
    return (s:lower():gsub("[%s_%-%(%)]", ""))
end

local function tier(o)
    local n = norm(o.Name)
    if n:find("boat", 1, true) then return nil end
    if n:find("grandpahorseshoecrab", 1, true) then return 0 end
    if n:find("grandpa", 1, true) and n:find("crab", 1, true) then return 0 end
    if n:find("horseshoecrab", 1, true) then return 1 end
    if n:find("crab", 1, true) then return 1 end
    return nil
end

local function info(o)
    if o:IsA("BasePart") then return o.Position, o.AssemblyLinearVelocity end
    local ok, cf = pcall(function() return (o:GetBoundingBox()) end)
    if ok and cf then
        local p = o.PrimaryPart or o:FindFirstChildWhichIsA("BasePart", true)
        return cf.Position, p and p.AssemblyLinearVelocity or Vector3.zero
    end
end

local function pick(hrp)
    local best, bestScore
    local char = LP.Character
    local seen = {}
    for _, d in ipairs(workspace:GetDescendants()) do
        if (d:IsA("Model") or d:IsA("BasePart")) and not (char and d:IsDescendantOf(char)) then
            local root = d
            if d:IsA("BasePart") and d.Parent and d.Parent:IsA("Model") then root = d.Parent end
            if not seen[root] then
                local t = tier(root)
                if t then
                    local exp = blacklist[root]
                    if not exp or exp < os.clock() then
                        blacklist[root] = nil
                        local pos, vel = info(root)
                        if pos then
                            local dist = (pos - hrp.Position).Magnitude
                            if dist <= CFG.MaxTargetDist then
                                seen[root] = true
                                local score = t * 1000 + dist
                                if not bestScore or score < bestScore then
                                    best = { model = root, pos = pos, vel = vel or Vector3.zero }
                                    bestScore = score
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return best
end

local function refresh(t)
    local pos, vel = info(t.model)
    if not pos then return false end
    t.pos = pos
    if vel then t.vel = vel end
    return t.model.Parent ~= nil
end

local function snapshot()
    baseVis = {}
    for _, d in ipairs(LP.PlayerGui:GetDescendants()) do
        if d:IsA("GuiObject") then baseVis[d] = visChain(d) end
    end
end

local function fireBtn()
    if not fireBtnName then return nil end
    for _, d in ipairs(LP.PlayerGui:GetDescendants()) do
        if d:IsA("GuiButton") and d.Name == fireBtnName and d.Visible and onScreen(d) then
            return d
        end
    end
end

local function learnFire()
    if fireBtnName then return end
    snapshot()
    if not equip() then return end
    task.wait(0.4)
    for _, d in ipairs(LP.PlayerGui:GetDescendants()) do
        if d:IsA("GuiButton") and d.Visible and onScreen(d) and not ours(d) then
            if baseVis[d] ~= true then
                fireBtnName = d.Name
                print("[GHC] fire = " .. d.Name)
                return
            end
        end
    end
end

local function fire(t)
    local aim
    if t then
        local lead = t.vel * 0.3
        if lead.Magnitude > 28 then lead = lead.Unit * 28 end
        aim = t.pos + lead
        CAM.CFrame = CFrame.lookAt(CAM.CFrame.Position, aim)
    else
        aim = CAM.CFrame.Position + CAM.CFrame.LookVector * 50
    end
    task.wait(0.07)
    local b = fireBtn()
    if b then
        clickGui(b)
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

local function pull()
    if pulling then return end
    pulling = true
    local start, idle, repin = os.clock(), 0, os.clock()
    local cool = {}
    while running and os.clock() - start < CFG.PullTimeout do
        local _, root = getChar()
        if root and holdPoint and os.clock() - repin > 1 then
            pcall(function() root.CFrame = CFrame.new(holdPoint) end)
            repin = os.clock()
        end
        local c = qte()
        if #c == 0 then
            idle = idle + CFG.PullInterval
            if idle > CFG.PullIdleEnd then break end
        else
            idle = 0
            local now = os.clock()
            for _, o in ipairs(c) do
                local l = cool[o.obj]
                if not l or now - l > 0.1 then
                    cool[o.obj] = now
                    clickGui(o.obj)
                end
            end
        end
        task.wait(CFG.PullInterval)
    end
    pulling = false
end

local function travel()
    local _, hrp = getChar()
    if not hrp then return end
    status("Going to the pocket")
    hrp.AssemblyLinearVelocity = Vector3.zero
    hrp.CFrame = CFrame.new(CFG.PocketSpot)
    task.wait(0.5)
end

local function retreat()
    local _, hrp = getChar()
    if not hrp then return end
    status("Healing")
    hrp.CFrame = CFrame.new(CFG.SafeSpot)
    local t0 = os.clock()
    while running and os.clock() - t0 < 14 do
        local _, _, hum = getChar()
        if not hum or hum.Health / hum.MaxHealth > 0.85 then break end
        task.wait(0.4)
    end
end

local function respawnWait()
    status("Recovering")
    local t0 = os.clock()
    while running and os.clock() - t0 < 25 do
        if getChar() then break end
        task.wait(0.5)
    end
    if running then
        task.wait(1.5)
        local _, hrp = getChar()
        if hrp then hrp.CFrame = CFrame.new(CFG.PocketSpot) end
    end
end

local function hunt(t)
    local char, hrp = getChar()
    if not char then return false end

    local stop = CFG.StopDist
    local ok, cf = pcall(function() return (t.model:GetBoundingBox()) end)
    if ok and cf then
        local _, size = t.model:GetBoundingBox()
        stop = math.clamp(size.Magnitude * 0.5 + 7, 10, 26)
    end

    local dir = hrp.Position - t.pos
    if dir.Magnitude < 1 then dir = Vector3.new(0, 0, 1) end
    local spot = t.pos + dir.Unit * stop + Vector3.new(0, 3, 0)
    hrp.AssemblyLinearVelocity = Vector3.zero
    pcall(function() hrp.CFrame = CFrame.new(spot) end)
    holdPoint = spot

    if not equip() then
        status("No harpoon in bag")
        return false
    end
    learnFire()

    for shot = 1, CFG.MaxShots do
        if not running then return false end
        if not refresh(t) then break end
        status(("Shot %d/%d"):format(shot, CFG.MaxShots))
        fire(t)

        local t0 = os.clock()
        local hooked = false
        while os.clock() - t0 < 1.2 do
            if #qte() > 0 then hooked = true break end
            task.wait(0.04)
        end

        if hooked then
            status("Pulling")
            pull()
            caught += 1
            status("Caught " .. caught)
            task.wait(CFG.Reload)
            equip()
            return true
        end
        task.wait(CFG.Reload)
    end

    blacklist[t.model] = os.clock() + CFG.Blacklist
    return false
end

local function step()
    local char, hrp, hum = getChar()
    if not char then
        busy = true; respawnWait(); busy = false
        return
    end
    if not equip() then
        status("No harpoon in bag")
        task.wait(0.8)
        return
    end
    if hum.Health / hum.MaxHealth < 0.3 then
        busy = true; retreat(); busy = false
        return
    end
    if (hrp.Position - CFG.PocketSpot).Magnitude > 900 then
        busy = true; travel(); busy = false
        return
    end
    -- manual shot gets pulled too
    if #qte() > 0 and not pulling then
        holdPoint = hrp.Position
        status("Pulling")
        pull()
        caught += 1
        return
    end
    local t = pick(hrp)
    if t then
        busy = true
        local ok, err = pcall(hunt, t)
        if not ok then status("Err: " .. tostring(err)) end
        busy = false
        holdPoint = nil
    else
        status("Searching...")
        task.wait(0.3)
    end
end

local function loop()
    while running do
        task.wait(0.1)
        if not busy and not pulling then
            local ok, err = pcall(step)
            if not ok then print("[GHC] " .. tostring(err)) end
        end
    end
end

-- GUI: START and STOP only
local gui = Instance.new("ScreenGui")
gui.Name = "GHC_Auto"
gui.ResetOnSpawn = false
gui.DisplayOrder = 99
gui.Parent = LP.PlayerGui
Gui = gui

local frame = Instance.new("Frame")
frame.Size = UDim2.fromOffset(200, 150)
frame.Position = UDim2.new(0, 18, 0, 90)
frame.BackgroundColor3 = Color3.fromRGB(16, 16, 20)
frame.BackgroundTransparency = 0.08
frame.BorderSizePixel = 0
frame.Active = true
frame.Draggable = true
frame.Parent = gui
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 10)

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, 0, 0, 28)
title.BackgroundTransparency = 1
title.Font = Enum.Font.GothamBold
title.TextSize = 13
title.TextColor3 = Color3.fromRGB(255, 165, 60)
title.Text = "GHC HARPOON"
title.Parent = frame

Lbl = Instance.new("TextLabel")
Lbl.Size = UDim2.new(1, -16, 0, 20)
Lbl.Position = UDim2.new(0, 8, 0, 30)
Lbl.BackgroundTransparency = 1
Lbl.Font = Enum.Font.Gotham
Lbl.TextSize = 11
Lbl.TextXAlignment = Enum.TextXAlignment.Left
Lbl.TextColor3 = Color3.fromRGB(200, 200, 200)
Lbl.Text = "Idle"
Lbl.Parent = frame

local function mk(text, y, col, cb)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, -16, 0, 32)
    b.Position = UDim2.new(0, 8, 0, y)
    b.BackgroundColor3 = col
    b.BorderSizePixel = 0
    b.Font = Enum.Font.GothamMedium
    b.TextSize = 13
    b.TextColor3 = Color3.new(1, 1, 1)
    b.Text = text
    b.Parent = frame
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
    b.MouseButton1Click:Connect(cb)
end

mk("START", 58, Color3.fromRGB(36, 130, 60), function()
    if running then return end
    running = true
    caught = 0
    prime()
    status("Starting")
    task.spawn(function()
        equip()
        task.wait(0.4)
        learnFire()
        travel()
    end)
    task.spawn(loop)
end)

mk("STOP", 96, Color3.fromRGB(150, 45, 45), function()
    running = false
    pulling = false
    status("Stopped")
    holdPoint = nil
    local _, hrp, hum = getChar()
    if hum and hrp then hum:MoveTo(hrp.Position) end
end)

print("[GHC] loaded - press START")