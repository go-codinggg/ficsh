--[[
  Fisch | Grandpa Horseshoe Crab | HARPOON ONLY
  START: into the crab, shoot, auto-pull, repeat. STOP: quit.
]]

local Players = game:GetService("Players")
local VIM     = game:GetService("VirtualInputManager")

local LP  = Players.LocalPlayer
local CAM = workspace.CurrentCamera

local running, busy, pulling = false, false, false
local caught = 0
local blacklist = {}
local baseVis, lastPos = {}, {}
local fireBtnName, Lbl, Gui = nil, nil, nil
local POCKET = Vector3.new(-1660, -228, -2900)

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
    task.wait(0.02)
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

local function snapshot()
    baseVis = {}
    for _, d in ipairs(LP.PlayerGui:GetDescendants()) do
        if d:IsA("GuiObject") then baseVis[d] = d.Visible end
    end
end

-- QTE button: label first, then appeared, then moved
local function qte()
    local out = {}
    local v = CAM.ViewportSize
    for _, d in ipairs(LP.PlayerGui:GetDescendants()) do
        if d:IsA("GuiButton") and not ours(d) and visChain(d) and onScreen(d) then
            local s = d.AbsoluteSize
            if s.X >= 10 and s.Y >= 10 and s.X <= v.X * 0.7 and s.Y <= v.Y * 0.7 then
                local n = d.Name:lower()
                local txt = d:IsA("TextButton") and d.Text:lower() or ""
                local labeled = n:find("pull") or txt:find("pull")
                local appeared = baseVis[d] == nil or baseVis[d] == false
                local p = d.AbsolutePosition
                local prev = lastPos[d]
                lastPos[d] = p
                local moved = prev ~= nil and (p - prev).Magnitude >= 2
                if labeled or appeared or moved then
                    out[#out + 1] = { obj = d, size = s, sure = labeled }
                end
            else
                lastPos[d] = nil
            end
        end
    end
    table.sort(out, function(a, b)
        if a.sure ~= b.sure then return a.sure end
        return a.size.X * a.size.Y < b.size.X * b.size.Y
    end)
    return out
end

local function anySure()
    for _, c in ipairs(qte()) do
        if c.sure then return true end
    end
    return false
end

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
        task.wait(0.1)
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
                local tr = tier(root)
                local exp = blacklist[root]
                if tr and (not exp or exp < os.clock()) then
                    blacklist[root] = nil
                    local pos, vel = info(root)
                    if pos then
                        local dist = (pos - hrp.Position).Magnitude
                        if dist <= 300 then
                            seen[root] = true
                            local score = tr * 500 + dist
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
    return best
end

local function refresh(t)
    local pos, vel = info(t.model)
    if not pos then return false end
    t.pos = pos
    if vel then t.vel = vel end
    return t.model.Parent ~= nil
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
    local aim = t.pos + (t.vel * 0.2)
    CAM.CFrame = CFrame.lookAt(CAM.CFrame.Position, aim)
    task.wait(0.06)
    local b = fireBtn()
    if b then
        clickGui(b)
    else
        local sp, vis = CAM:WorldToViewportPoint(aim)
        if vis then clickAt(sp.X, sp.Y) else
            local v = CAM.ViewportSize
            clickAt(v.X * 0.5, v.Y * 0.45)
        end
    end
    local char = getChar()
    if char then
        local tool = char:FindFirstChildOfClass("Tool")
        if tool then pcall(function() tool:Activate() end) end
    end
end

local function pull(t)
    if pulling then return end
    pulling = true
    local start, idle, repin = os.clock(), 0, os.clock()
    local cool = {}

    while running and os.clock() - start < 15 do
        local _, root = getChar()
        if root and t and os.clock() - repin > 0.35 then
            refresh(t)
            pcall(function() root.CFrame = CFrame.new(t.pos) end)
            repin = os.clock()
        end

        local c = qte()
        if #c == 0 then
            idle = idle + 0.05
            if idle > 2.5 then break end
        else
            idle = 0
            local now = os.clock()
            for _, o in ipairs(c) do
                local l = cool[o.obj]
                if not l or now - l > 0.06 then
                    cool[o.obj] = now
                    clickGui(o.obj)
                end
            end
        end
        task.wait(0.05)
    end
    pulling = false
end

local function travel()
    local _, hrp = getChar()
    if not hrp then return end
    status("Going to the pocket")
    hrp.AssemblyLinearVelocity = Vector3.zero
    hrp.CFrame = CFrame.new(POCKET)
    task.wait(0.5)
end

local function step()
    local char, hrp, hum = getChar()
    if not char then
        status("Dead - waiting")
        local t0 = os.clock()
        while running and os.clock() - t0 < 25 and not getChar() do task.wait(0.5) end
        if running then
            task.wait(1.5)
            travel()
        end
        return
    end

    if not equip() then
        status("No harpoon in bag")
        task.wait(0.8)
        return
    end

    if (hrp.Position - POCKET).Magnitude > 900 then
        busy = true; travel(); busy = false
        return
    end

    -- manual shot: only trust a real PULL label
    if anySure() and not pulling then
        status("Pulling")
        pull(nil)
        caught += 1
        return
    end

    local t = pick(hrp)
    if not t then
        status("Searching...")
        task.wait(0.3)
        return
    end

    busy = true
    hrp.AssemblyLinearVelocity = Vector3.zero
    pcall(function() hrp.CFrame = CFrame.new(t.pos) end)
    task.wait(0.1)
    equip()
    learnFire()

    local got = false
    for shot = 1, 3 do
        if not running then break end
        if not refresh(t) then break end
        pcall(function() hrp.CFrame = CFrame.new(t.pos) end)
        status(("Shooting %d/3"):format(shot))
        fire(t)

        local t0 = os.clock()
        local hooked = false
        while os.clock() - t0 < 1.2 do
            if anySure() then hooked = true break end
            task.wait(0.04)
        end

        if hooked then
            status("Pulling")
            pull(t)
            caught += 1
            status("Caught " .. caught)
            got = true
            task.wait(0.5)
            equip()
            break
        end
        task.wait(0.7)
    end

    if not got then blacklist[t.model] = os.clock() + 20 end
    busy = false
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

-- GUI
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
    snapshot()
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
    local _, hrp, hum = getChar()
    if hum and hrp then hum:MoveTo(hrp.Position) end
end)

print("[GHC] loaded - press START")