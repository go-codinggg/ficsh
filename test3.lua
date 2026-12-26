--[[
    ┌────────────────────────────────────────────────────────────────────┐
    │  FISCH · GRANDPA HORSESHOE CRAB · ADAPTIVE HARPOON HUNTER v3       │
    │  Desolate Pocket · Secret · 80,000 base XP                         │
    │                                                                    │
    │  DESIGN: nothing important is hardcoded by name.                   │
    │  · Harpoons found by name keywords OR stat attributes              │
    │  · Fire button LEARNED by diffing PlayerGui on equip               │
    │  · Pull buttons LEARNED by diffing PlayerGui at minigame start     │
    │    (clicks new GuiObjects, so class/name doesn't matter)           │
    │  · 4 stacked fire strategies with miss verification                │
    │  · Waypoint patrol so StreamingEnabled can't hide crabs            │
    │  · Anchor during pull, blacklist, watchdog, death + drown recover  │
    │                                                                    │
    │  SETUP: harpoon gun in bag · Advanced Diving Gear · stand in pocket│
    │  Then: CALIBRATE once (it fires a test shot), then START.          │
    └────────────────────────────────────────────────────────────────────┘
]]

--==================== GUARDS ====================
local Players = game:GetService("Players")
local VIM     = game:GetService("VirtualInputManager")
local VU      = game:GetService("VirtualUser")
local RS      = game:GetService("ReplicatedStorage")
local LP      = Players.LocalPlayer
local CAM     = workspace.CurrentCamera

if getgenv().GHC then pcall(function() getgenv().GHC.Stop() end) end
local TOKEN = { id = tick() }
getgenv().GHC = TOKEN

--==================== CONFIG ====================
local CFG = {
    AutoTravel     = true,
    Patrol         = true,
    AnchorOnPull   = true,
    ESP            = true,
    BaseStopDist   = 13,
    MaxTargetDist  = 420,
    Lead           = 0.3,
    Reload         = 0.7,
    MaxShots       = 4,
    PullTimeout    = 12,
    PullInterval   = 0.035,
    PullEmptyLimit = 2.5,
    RepinEvery     = 1.0,
    MinHealth      = 0.3,
    BlacklistTime  = 20,
    WatchdogSecs   = 45,
    Dwell          = 2.4,

    PocketSpot = Vector3.new(-1660, -228, -2900),
    SafeSpot   = Vector3.new(-1625, -205, -2785),
    Waypoints  = {
        Vector3.new(-1560, -232, -2800), Vector3.new(-1600, -232, -2700),
        Vector3.new(-1700, -232, -2700), Vector3.new(-1780, -232, -2850),
        Vector3.new(-1790, -232, -3000), Vector3.new(-1710, -232, -3110),
        Vector3.new(-1600, -232, -3110), Vector3.new(-1540, -232, -2950),
        Vector3.new(-1660, -300, -2900), Vector3.new(-1750, -300, -3020),
        Vector3.new(-1560, -300, -3020),
    },

    -- learned values
    HarpoonName    = nil,
    FireButtonName = nil,
}

local CFG_PATH = "GHC_config.json"
pcall(function()
    if isfile and isfile(CFG_PATH) and readfile then
        local d = game:GetService("HttpService"):JSONDecode(readfile(CFG_PATH))
        for k, v in pairs(d) do if CFG[k] ~= nil then CFG[k] = v end end
    end
end)

local function saveCfg()
    pcall(function()
        writefile(CFG_PATH, game:GetService("HttpService"):JSONEncode({
            HarpoonName = CFG.HarpoonName,
            FireButtonName = CFG.FireButtonName,
        }))
    end)
end

--==================== STATE ====================
local S = {
    Running = false, Busy = false, Status = "idle",
    Catches = 0, Shots = 0, Wp = 1, LastProgress = tick(),
    AnchorPart = nil,
}
local blacklist, esp, holdPoint = {}, {}, nil
local HUD

local function alive() return S.Running and getgenv().GHC == TOKEN end

local function log(s)
    s = tostring(s)
    print("[GHC] " .. s)
    if HUD and HUD.Log then
        local line = Instance.new("TextLabel")
        line.Size = UDim2.new(1, 0, 0, 12)
        line.BackgroundTransparency = 1
        line.Font = Enum.Font.Code
        line.TextSize = 9
        line.TextXAlignment = Enum.TextXAlignment.Left
        line.TextColor3 = Color3.fromRGB(150, 220, 160)
        line.Text = ("%s  %s"):format(os.date("%H:%M:%S"), s)
        line.Parent = HUD.Log
        HUD.Log.CanvasSize = UDim2.fromOffset(0, #HUD.Log:GetChildren() * 13)
        HUD.Log.CanvasPosition = Vector2.new(0, math.huge)
        if #HUD.Log:GetChildren() > 120 then
            HUD.Log:GetChildren()[1]:Destroy()
        end
    end
end

local function setStatus(s)
    S.Status = s
    if HUD and HUD.Status then HUD.Status.Text = s end
end

local function notify(t)
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification",
            { Title = "GHC v3", Text = t, Duration = 3 })
    end)
end

--==================== INPUT ====================
local function clickAt(x, y)
    x, y = math.floor(x), math.floor(y)
    local done = pcall(function() VU:ClickButton1(Vector2.new(x, y)) end)
    if not done then
        pcall(function()
            VIM:SendMouseButtonEvent(x, y, 0, true, game, 0)
            task.wait(0.02)
            VIM:SendMouseButtonEvent(x, y, 0, false, game, 0)
        end)
    end
end

local function clickObj(o)
    if not o or not o.Visible or o.AbsoluteSize.X < 4 then return false end
    local p, s = o.AbsolutePosition, o.AbsoluteSize
    clickAt(p.X + s.X / 2, p.Y + s.Y / 2)
    return true
end

local function onScreen(o)
    local p, v = o.AbsolutePosition, CAM.ViewportSize
    return p.X > -30 and p.Y > -30 and p.X < v.X and p.Y < v.Y
end

local function ourGui(o)
    return HUD and HUD.Gui and o:IsDescendantOf(HUD.Gui)
end

local function snapshotGui()
    local set = {}
    for _, d in ipairs(LP.PlayerGui:GetDescendants()) do set[d] = true end
    return set
end

local function diffGui(snap)
    local out = {}
    for _, d in ipairs(LP.PlayerGui:GetDescendants()) do
        if not snap[d] and d:IsA("GuiObject") and d.Visible and not ourGui(d) and onScreen(d) then
            table.insert(out, d)
        end
    end
    table.sort(out, function(a, b)
        return (a.AbsoluteSize.X * a.AbsoluteSize.Y) > (b.AbsoluteSize.X * b.AbsoluteSize.Y)
    end)
    return out
end

local function tweenTo(hrp, target)
    hrp.AssemblyLinearVelocity = Vector3.zero
    local start = hrp.CFrame
    for i = 1, 3 do
        if not alive() then return end
        hrp.CFrame = start:Lerp(CFrame.new(target), i / 3)
        task.wait(0.04)
    end
    hrp.CFrame = CFrame.new(target)
end

local function getChar()
    local c = LP.Character
    if not c then return end
    local hrp = c:FindFirstChild("HumanoidRootPart")
    local hum = c:FindFirstChildOfClass("Humanoid")
    if hrp and hum and hum.Health > 0 then return c, hrp, hum end
end

--==================== HARPOON ====================
local function toolContainers()
    local t = {}
    local bp = LP:FindFirstChild("Backpack")
    if bp then table.insert(t, bp) end
    if LP.Character then table.insert(t, LP.Character) end
    for _, d in ipairs(LP:GetDescendants()) do
        if d:IsA("Folder") and (d.Name:lower():find("equip") or d.Name:lower():find("bag")
            or d.Name:lower():find("inventor")) then
            table.insert(t, d)
        end
    end
    return t
end

local function isHarpoon(tool)
    local n = tool.Name:lower()
    if n:find("rod", 1, true) then return false end
    if n:find("spear", 1, true) then return false end
    if n:find("harpoon", 1, true) then return true end
    if CFG.HarpoonName and tool.Name == CFG.HarpoonName then return true end
    for _, a in ipairs({ "Power", "Range", "ReloadTime", "Velocity", "Accuracy", "Resilience" }) do
        if tool:GetAttribute(a) ~= nil then return true end
    end
    return false
end

local function findHarpoon()
    for _, cont in ipairs(toolContainers()) do
        for _, t in ipairs(cont:GetChildren()) do
            if t:IsA("Tool") and isHarpoon(t) then return t end
        end
    end
end

local function ensureEquipped()
    local char = getChar()
    if not char then return end
    local h = findHarpoon()
    if not h then return nil end
    if h.Parent ~= char then
        if h.Parent ~= LP.Character then
            local hum = char:FindFirstChildOfClass("Humanoid")
            if hum then pcall(function() hum:EquipTool(h) end) end
            if h.Parent ~= char then pcall(function() h.Parent = char end) end
            task.wait(0.15)
        end
    end
    CFG.HarpoonName = h.Name
    return h
end

--==================== TARGETS ====================
local function norm(s) return (s:lower():gsub("[%s_%-%(%)]", "")) end

local function isTarget(obj)
    local n = norm(obj.Name)
    if n:find("boat", 1, true) then return false end
    if n:find("grandpahorseshoecrab", 1, true) then return true end
    if n:find("grandpa", 1, true) and n:find("crab", 1, true) then return true end
    return false
end

local function partInfo(obj)
    if obj:IsA("BasePart") then
        return obj.Position, obj.AssemblyLinearVelocity, obj
    end
    local ok, cf, size = pcall(function() return obj:GetBoundingBox() end)
    if ok and cf then
        local p = obj.PrimaryPart or obj:FindFirstChildWhichIsA("BasePart", true)
        return cf.Position, (p and p.AssemblyLinearVelocity) or Vector3.zero, obj
    end
end

local function collect()
    local out, char = {}, LP.Character
    local seen = {}
    for _, d in ipairs(workspace:GetDescendants()) do
        if not (char and d:IsDescendantOf(char)) and (d:IsA("Model") or d:IsA("BasePart")) then
            local hit = isTarget(d)
            if not hit and d:IsA("BasePart") and d.Parent and d.Parent:IsA("Model") then
                hit = isTarget(d.Parent)
            end
            if hit then
                local root = d:IsA("Model") and d or (d.Parent and d.Parent:IsA("Model") and d.Parent or d)
                if not seen[root] then
                    local exp = blacklist[root]
                    if not exp or exp < tick() then
                        blacklist[root] = nil
                        local pos, vel = partInfo(root)
                        if pos then
                            seen[root] = true
                            table.insert(out, { obj = root, pos = pos, vel = vel or Vector3.zero })
                        end
                    end
                end
            end
        end
    end
    return out
end

local function nearest(hrp)
    local best, bestD
    for _, t in ipairs(collect()) do
        local d = (t.pos - hrp.Position).Magnitude
        if d <= CFG.MaxTargetDist and (not bestD or d < bestD) then best, bestD = t, d end
    end
    return best
end

local function refresh(t)
    local pos, vel = partInfo(t.obj)
    if pos then t.pos, t.vel = pos, vel or Vector3.zero end
    return t.obj.Parent ~= nil and pos ~= nil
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
    for m, h in pairs(esp) do if h and h.Parent then h:Destroy() end end
    esp = {}
end

--==================== FIRE ====================
local function aimPos(t)
    local lead = t.vel * CFG.Lead
    if lead.Magnitude > 28 then lead = lead.Unit * 28 end
    return t.pos + lead
end

local function learnFireButton()
    local snap = snapshotGui()
    task.wait(0.5)
    local cands = diffGui(snap)
    for _, c in ipairs(cands) do
        if c:IsA("GuiButton") then
            CFG.FireButtonName = c.Name
            log("learned fire button: " .. c.Name)
            saveCfg()
            return c
        end
    end
    return nil
end

local function fireButton()
    if not CFG.FireButtonName then return nil end
    for _, d in ipairs(LP.PlayerGui:GetDescendants()) do
        if d:IsA("GuiButton") and d.Name == CFG.FireButtonName and d.Visible and onScreen(d) then
            return d
        end
    end
end

local function remoteCandidates()
    local out = {}
    for _, d in ipairs(RS:GetDescendants()) do
        local n = d.Name:lower()
        if (d:IsA("RemoteEvent") or d:IsA("RemoteFunction"))
            and (n:find("harpoon") or n:find("spear") or n:find("shoot") or n:find("fire")) then
            table.insert(out, d)
        end
    end
    return out
end

local function minigameOpen(snap)
    return #diffGui(snap) > 0
end

local function shoot(t)
    S.Shots += 1
    local aim = aimPos(t)
    CAM.CFrame = CFrame.lookAt(CAM.CFrame.Position, aim)
    task.wait(0.06)

    local btn = fireButton()
    if btn then clickObj(btn) else
        local sp, vis = CAM:WorldToViewportPoint(aim)
        if vis then clickAt(sp.X, sp.Y) else
            local v = CAM.ViewportSize
            clickAt(v.X / 2, v.Y / 2)
        end
    end

    local char = getChar()
    local tool = char and char:FindFirstChildOfClass("Tool")
    if tool then pcall(function() tool:Activate() end) end

    if not btn then
        for _, r in ipairs(remoteCandidates()) do
            pcall(function()
                if r:IsA("RemoteEvent") then r:FireServer(aim) end
            end)
        end
    end
end

--==================== PULL ====================
local function anchor(on)
    local _, hrp = getChar()
    if not hrp then return end
    pcall(function() hrp.Anchored = on end)
end

local function autoPull(t)
    local snap = snapshotGui()
    local t0, empty, side, repin = tick(), 0, 1, tick()
    anchor(true)

    while alive() and tick() - t0 < CFG.PullTimeout do
        local _, hrp = getChar()
        if hrp and holdPoint and tick() - repin > CFG.RepinEvery then
            pcall(function() hrp.CFrame = CFrame.new(holdPoint) end)
            repin = tick()
        end

        if not refresh(t) then break end
        if hrp and (t.pos - hrp.Position).Magnitude > 95 then break end

        local targets = diffGui(snap)
        local clicked = false
        for _, o in ipairs(targets) do
            if clickObj(o) then clicked = true end
        end

        if not clicked then
            empty += CFG.PullInterval
            if empty > CFG.PullEmptyLimit then break end
            local v = CAM.ViewportSize
            clickAt(v.X * (side == 1 and 0.27 or 0.73), v.Y * 0.5)
            side = -side
        else
            empty = 0
        end
        task.wait(CFG.PullInterval)
    end

    anchor(false)
    S.LastProgress = tick()
end

--==================== RECOVERY ====================
local function retreat()
    local _, hrp = getChar()
    if not hrp then return end
    setStatus("low hp — retreat")
    log("retreating to heal")
    tweenTo(hrp, CFG.SafeSpot)
    local t0 = tick()
    while alive() and tick() - t0 < 14 do
        local _, _, hum = getChar()
        if not hum or hum.Health / hum.MaxHealth > 0.85 then break end
        task.wait(0.4)
    end
end

local function recoverDeath()
    setStatus("dead — recovering")
    log("died, waiting for respawn")
    local t0 = tick()
    while alive() and tick() - t0 < 25 do
        if getChar() then break end
        task.wait(0.5)
    end
    if alive() then
        task.wait(1.5)
        local _, hrp = getChar()
        if hrp then tweenTo(hrp, CFG.PocketSpot) end
    end
end

local function travel()
    local _, hrp = getChar()
    if not hrp then return end
    setStatus("travelling to pocket")
    tweenTo(hrp, CFG.PocketSpot)
    task.wait(0.4)
end

local function patrol()
    local _, hrp = getChar()
    if not hrp then return end
    S.Wp = (S.Wp % #CFG.Waypoints) + 1
    local wp = CFG.Waypoints[S.Wp]
    tweenTo(hrp, wp)
    setStatus(("patrol %d/%d"):format(S.Wp, #CFG.Waypoints))
    task.wait(CFG.Dwell)
end

--==================== HUNT ====================
local function hunt(t)
    local char, hrp = getChar()
    if not char then return false end
    espOn(t.obj)

    local stop = CFG.BaseStopDist
    local okB, _, size = pcall(function() return t.obj:GetBoundingBox() end)
    if okB and size then stop = math.clamp(size.Magnitude * 0.5 + 7, 10, 26) end

    local dir = hrp.Position - t.pos
    if dir.Magnitude < 1 then dir = Vector3.new(0, 0, 1) end
    local spot = t.pos + dir.Unit * stop + Vector3.new(0, 3, 0)
    tweenTo(hrp, spot)
    holdPoint = spot

    if not ensureEquipped() then
        log("no harpoon equipped")
        return false
    end
    if not CFG.FireButtonName then learnFireButton() end

    for shot = 1, CFG.MaxShots do
        if not alive() then return false end
        if not refresh(t) then break end
        local snap = snapshotGui()
        setStatus(("shot %d/%d"):format(shot, CFG.MaxShots))
        shoot(t)

        local t0 = tick()
        while tick() - t0 < 0.9 do
            if minigameOpen(snap) then
                setStatus("auto-pulling")
                autoPull(t)
                S.Catches += 1
                log("caught #" .. S.Catches)
                notify("Caught #" .. S.Catches)
                task.wait(CFG.Reload)
                ensureEquipped()
                return true
            end
            task.wait(0.05)
        end
        task.wait(CFG.Reload)
    end

    blacklist[t.obj] = tick() + CFG.BlacklistTime
    log("blacklisted (no hook)")
    return false
end

--==================== LOOP ====================
local function loop()
    while alive() do
        task.wait(0.1)
        if S.Busy then continue end

        local char, hrp, hum = getChar()
        if not char then
            S.Busy = true; recoverDeath(); S.Busy = false; continue
        end

        if not ensureEquipped() then
            setStatus("no harpoon gun in bag")
            task.wait(0.8)
            continue
        end

        if hum.Health / hum.MaxHealth < CFG.MinHealth then
            S.Busy = true; retreat(); S.Busy = false; continue
        end

        if CFG.AutoTravel and (hrp.Position - CFG.PocketSpot).Magnitude > 900 then
            S.Busy = true; travel(); S.Busy = false; continue
        end

        if tick() - S.LastProgress > CFG.WatchdogSecs then
            log("watchdog: resetting")
            S.LastProgress = tick()
            blacklist = {}
            if CFG.Patrol then
                S.Busy = true; travel(); patrol(); S.Busy = false
            end
            continue
        end

        local t = nearest(hrp)
        if t then
            S.Busy = true
            local ok, err = pcall(hunt, t)
            if not ok then log("hunt error: " .. tostring(err)) end
            S.Busy = false
            holdPoint = nil
        elseif CFG.Patrol then
            S.Busy = true; patrol(); S.Busy = false
        else
            setStatus("scanning…")
            task.wait(0.4)
        end
    end
end

--==================== HUD ====================
local function buildHud()
    local gui = Instance.new("ScreenGui")
    gui.Name = "GHC_HUD"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 300
    gui.Parent = LP.PlayerGui
    HUD = { Gui = gui }

    local f = Instance.new("Frame")
    f.Size = UDim2.fromOffset(258, 300)
    f.Position = UDim2.new(0, 12, 0, 70)
    f.BackgroundColor3 = Color3.fromRGB(12, 12, 15)
    f.BackgroundTransparency = 0.05
    f.BorderSizePixel = 0
    f.Active = true
    f.Draggable = true
    f.Parent = gui
    Instance.new("UICorner", f).CornerRadius = UDim.new(0, 9)

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, 0, 0, 24)
    title.BackgroundTransparency = 1
    title.Font = Enum.Font.GothamBold
    title.TextSize = 11
    title.TextColor3 = Color3.fromRGB(255, 145, 45)
    title.Text = "GHC v3 · HARPOON ONLY"
    title.Parent = f

    HUD.Status = Instance.new("TextLabel")
    HUD.Status.Size = UDim2.new(1, -12, 0, 16)
    HUD.Status.Position = UDim2.new(0, 6, 0, 24)
    HUD.Status.BackgroundTransparency = 1
    HUD.Status.Font = Enum.Font.Code
    HUD.Status.TextSize = 10
    HUD.Status.TextXAlignment = Enum.TextXAlignment.Left
    HUD.Status.TextColor3 = Color3.fromRGB(210, 210, 215)
    HUD.Status.Text = "idle"
    HUD.Status.Parent = f

    HUD.Stats = Instance.new("TextLabel")
    HUD.Stats.Size = UDim2.new(1, -12, 0, 14)
    HUD.Stats.Position = UDim2.new(0, 6, 0, 40)
    HUD.Stats.BackgroundTransparency = 1
    HUD.Stats.Font = Enum.Font.Code
    HUD.Stats.TextSize = 10
    HUD.Stats.TextXAlignment = Enum.TextXAlignment.Left
    HUD.Stats.TextColor3 = Color3.fromRGB(120, 220, 140)
    HUD.Stats.Text = "caught 0 · shots 0"
    HUD.Stats.Parent = f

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
        return b
    end

    mk("START", 0, 60, Color3.fromRGB(30, 126, 56), function()
        if S.Running then return end
        S.Running = true
        S.Catches, S.Shots, S.LastProgress = 0, 0, tick()
        log("started")
        task.spawn(loop)
    end)

    mk("STOP", 62, 60, Color3.fromRGB(148, 40, 40), function()
        S.Running = false
        anchor(false)
        espClear()
        holdPoint = nil
        setStatus("stopped")
        log("stopped")
    end)

    mk("CALIBRATE", 124, 74, Color3.fromRGB(44, 54, 108), function()
        task.spawn(function()
            log("calibrating…")
            local h = ensureEquipped()
            if not h then log("CALIBRATE: no harpoon in bag") return end
            log("harpoon: " .. h.Name)
            learnFireButton()
            saveCfg()
            log("calibration done")
            notify("Calibrated: " .. h.Name)
        end)
    end)

    mk("PATROL", 200, 52, Color3.fromRGB(56, 56, 72), function()
        task.spawn(patrol)
    end)

    mk("COPY LOG", 0, 74, Color3.fromRGB(56, 56, 72), function()
        local t = {}
        for _, c in ipairs(HUD.Log:GetChildren()) do table.insert(t, c.Text) end
        pcall(function() setclipboard(table.concat(t, "\n")) end)
        log("log copied")
    end)

    mk("ESP", 76, 40, Color3.fromRGB(56, 56, 72), function()
        CFG.ESP = not CFG.ESP
        if not CFG.ESP then espClear() end
        log("esp " .. tostring(CFG.ESP))
    end)

    mk("POCKET", 118, 60, Color3.fromRGB(56, 56, 72), function()
        task.spawn(travel)
    end)

    local scroll = Instance.new("ScrollingFrame")
    scroll.Size = UDim2.new(1, -12, 1, -112)
    scroll.Position = UDim2.new(0, 6, 0, 86)
    scroll.BackgroundColor3 = Color3.fromRGB(6, 6, 8)
    scroll.BorderSizePixel = 0
    scroll.ScrollBarThickness = 3
    scroll.CanvasSize = UDim2.fromOffset(0, 300)
    scroll.Parent = f
    Instance.new("UICorner", scroll).CornerRadius = UDim.new(0, 4)
    HUD.Log = scroll

    task.spawn(function()
        while gui.Parent do
            HUD.Stats.Text = ("caught %d · shots %d · xp ~%d")
                :format(S.Catches, S.Shots, S.Catches * 80000)
            task.wait(0.5)
        end
    end)
end

--==================== BOOT ====================
TOKEN.Stop = function()
    S.Running = false
    anchor(false)
    espClear()
end

buildHud()
log("v3 loaded · harpoon + diving gear, then CALIBRATE then START")
notify("v3 loaded — CALIBRATE first")
if CFG.HarpoonName then log("cached harpoon: " .. CFG.HarpoonName) end