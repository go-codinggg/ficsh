--[[
    ┌──────────────────────────────────────────────────────────────┐
    │  FISCH · GRANDPA HORSESHOE CRAB AUTO-SPEAR  (Desolate Pocket) │
    │  Target: Secret fish · 80,000 base XP per catch               │
    │  Executor: Delta (Android) / any executor with VIM            │
    │                                                              │
    │  HOW IT WORKS                                                │
    │  1. Auto-travels you into the Desolate Pocket water          │
    │  2. Scans for roamer models (Grandpa Horseshoe Crab only     │
    │     by default)                                              │
    │  3. Teleports to spear range, aims the camera dead on the    │
    │     hitbox, fires the harpoon                                │
    │  4. Auto-completes the PULL minigame by clicking the moving  │
    │     buttons (falls back to alternating screen taps)          │
    │                                                              │
    │  REQUIREMENTS                                                │
    │  · Harpoon gun (or any spear) in your BACKPACK               │
    │  · Advanced Diving Gear equipped — the pocket is deep water  │
    └──────────────────────────────────────────────────────────────┘
]]

local Players      = game:GetService("Players")
local VIM          = game:GetService("VirtualInputManager")
local Collection   = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")

local LP  = Players.LocalPlayer
local CAM = workspace.CurrentCamera

--=====================================================================
-- CONFIG
--=====================================================================
local CFG = {
    HuntMode        = "GrandpaOnly",   -- "GrandpaOnly" | "AnyRoamer"
    AutoTravel      = true,            -- auto-tp into the pocket on start
    TeleportToTarget= true,            -- false = swim with Humanoid:MoveTo
    StopDist        = 14,              -- studs to stand off from the crab
    MaxTargetDist   = 450,
    FireCooldown    = 0.55,            -- delay between shots (harpoon reload)
    PullTimeout     = 13,              -- max seconds per pull minigame
    PullInterval    = 0.045,           -- click spam rate during minigame
    AutoEquip       = true,
    Highlight       = true,

    PocketSpot      = Vector3.new(-1660, -228, -2900),  -- Desolate Pocket water
    HarpoonKeywords = { "harpoon", "spear", "trident" },

    TargetPatterns  = { "grandpa horseshoe crab" },
    RoamerNames     = {
        "grandpa horseshoe crab","horseshoe crab","banditfish","barbed shark",
        "midnight axolotl","emperor jellyfish","blue galapagos octopus",
        "lumilotl","phantom ray","cockatoo squid","slate tuna","mine turkey",
    },
}

--=====================================================================
-- STATE / HELPERS
--=====================================================================
local state = { Running = false, Busy = false, Status = "Idle", Caught = 0 }
local highlighted = {}

local function setStatus(s)
    state.Status = s
    if state.Lbl then state.Lbl.Text = s end
end

local function getChar()
    local c = LP.Character
    if c and c:FindFirstChild("HumanoidRootPart") and c:FindFirstChildOfClass("Humanoid") then
        return c, c.HumanoidRootPart, c:FindFirstChildOfClass("Humanoid")
    end
end

local function clickAt(x, y)
    x, y = math.floor(x), math.floor(y)
    VIM:SendMouseButtonEvent(x, y, 0, true, game, 0)
    task.wait(0.03)
    VIM:SendMouseButtonEvent(x, y, 0, false, game, 0)
end

local function clickGui(obj)
    if not obj or not obj.Visible then return end
    local pos, size = obj.AbsolutePosition, obj.AbsoluteSize
    if size.X < 3 or size.Y < 3 then return end
    clickAt(pos.X + size.X / 2, pos.Y + size.Y / 2)
end

local function isOnScreen(obj)
    local p = obj.AbsolutePosition
    local s = CAM.ViewportSize
    return p.X > -30 and p.Y > -30 and p.X < s.X and p.Y < s.Y
end

--=====================================================================
-- HARPON / EQUIP
--=====================================================================
local function findHarpoon()
    local char = LP.Character
    local containers = { LP:FindFirstChild("Backpack"), char }
    for _, cont in ipairs(containers) do
        if cont then
            for _, t in ipairs(cont:GetChildren()) do
                if t:IsA("Tool") then
                    local n = t.Name:lower()
                    for _, kw in ipairs(CFG.HarpoonKeywords) do
                        if n:find(kw, 1, true) then return t end
                    end
                end
            end
        end
    end
end

local function ensureEquipped()
    local char = getChar()
    if not char then return nil end
    local h = findHarpoon()
    if not h then return nil end
    if h.Parent ~= char then
        if CFG.AutoEquip then
            local hum = char:FindFirstChildOfClass("Humanoid")
            if hum then pcall(function() hum:EquipTool(h) end) end
            task.wait(0.2)
        end
    end
    return h
end

--=====================================================================
-- TARGETING
--=====================================================================
local function nameMatches(name)
    local n = name:lower()
    if CFG.HuntMode == "GrandpaOnly" then
        for _, p in ipairs(CFG.TargetPatterns) do
            if n:find(p, 1, true) then return true end
        end
        return false
    end
    for _, p in ipairs(CFG.RoamerNames) do
        if n:find(p, 1, true) then return true end
    end
    return false
end

local function bounds(model)
    local ok, cf, size = pcall(function() return model:GetBoundingBox() end)
    if ok and cf then return cf.Position, size end
    local part = model:FindFirstChildWhichIsA("BasePart", true)
    if part then return part.Position, part.Size end
end

local function getTargets()
    local out, char = {}, LP.Character
    for _, d in ipairs(workspace:GetDescendants()) do
        if d:IsA("Model") and not (char and d:IsDescendantOf(char)) then
            local tagged = pcall(Collection.HasTag, Collection, d, "Roamer")
            if nameMatches(d.Name) or (tagged and Collection:HasTag(d, "Roamer")) then
                local pos = bounds(d)
                if pos then table.insert(out, { model = d, pos = pos }) end
            end
        end
    end
    return out
end

local function bestTarget()
    local char, hrp = getChar()
    if not char then return nil end
    local best, bestD
    for _, t in ipairs(getTargets()) do
        local d = (t.pos - hrp.Position).Magnitude
        if d <= CFG.MaxTargetDist and (not bestD or d < bestD) then
            best, bestD = t, d
        end
    end
    return best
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
-- AIM + FIRE
--=====================================================================
local function aimAt(pos)
    CAM.CFrame = CFrame.lookAt(CAM.CFrame.Position, pos)
    task.wait(0.06)
end

local function findFireButton()
    local pg = LP:FindFirstChild("PlayerGui")
    if not pg then return end
    for _, g in ipairs(pg:GetDescendants()) do
        if g:IsA("GuiButton") and g.Visible and isOnScreen(g) then
            local n = g.Name:lower()
            if (n:find("fire") or n:find("shoot") or n:find("harpoon")) and not n:find("pull") then
                return g
            end
        end
    end
end

local function fire()
    local tool = ensureEquipped()
    local btn = findFireButton()
    if btn then
        clickGui(btn)
    else
        local vp = CAM.ViewportSize
        clickAt(vp.X / 2, vp.Y / 2)
    end
    if tool then pcall(function() tool:Activate() end) end
end

--=====================================================================
-- PULL MINIGAME
--=====================================================================
local function findPullButtons(strict)
    local pg = LP:FindFirstChild("PlayerGui")
    local out = {}
    if not pg then return out end
    for _, g in ipairs(pg:GetDescendants()) do
        if g:IsA("GuiButton") and g.Visible and isOnScreen(g) then
            local n = g.Name:lower()
            local txt = g:IsA("TextButton") and g.Text:lower() or ""
            local ok
            if strict then
                ok = n:find("pull") or txt:find("pull")
            else
                ok = n:find("pull") or txt:find("pull") or n:find("harpoon") or n:find("hit")
            end
            if ok then table.insert(out, g) end
        end
    end
    return out
end

local function doPull()
    local t0, empty, side = os.clock(), 0, 1
    while state.Running and os.clock() - t0 < CFG.PullTimeout do
        local btns = findPullButtons(true)
        if #btns == 0 then btns = findPullButtons(false) end

        if #btns > 0 then
            empty = 0
            for _, b in ipairs(btns) do clickGui(b) end
        else
            empty = empty + CFG.PullInterval
            if empty > 3 then break end
            -- alternating tap fallback (mobile minigame style)
            local vp = CAM.ViewportSize
            clickAt(vp.X * (side == 1 and 0.28 or 0.72), vp.Y * 0.5)
            side = -side
        end
        task.wait(CFG.PullInterval)
    end
end

--=====================================================================
-- TRAVEL / HUNT STEP
--=====================================================================
local function travel()
    local char, hrp = getChar()
    if not char then return end
    hrp.AssemblyLinearVelocity = Vector3.zero
    hrp.CFrame = CFrame.new(CFG.PocketSpot)
    setStatus("Traveled to Desolate Pocket")
    task.wait(0.6)
end

local function huntTarget(t)
    local char, hrp, hum = getChar()
    if not char or not t.model.Parent then return end

    highlight(t.model)

    local center = t.pos
    if CFG.TeleportToTarget then
        local dir = (hrp.Position - center)
        if dir.Magnitude < 1 then dir = Vector3.new(0, 0, 1) end
        hrp.AssemblyLinearVelocity = Vector3.zero
        pcall(function() hrp.CFrame = CFrame.new(center + dir.Unit * CFG.StopDist) end)
    else
        hum:MoveTo(center)
        local t0 = os.clock()
        while os.clock() - t0 < 4 and (hrp.Position - center).Magnitude > CFG.StopDist + 4 do
            task.wait(0.1)
        end
    end

    task.wait(0.1)
    ensureEquipped()
    aimAt(center)
    setStatus("Firing at " .. t.model.Name)
    fire()
    task.wait(0.22)

    setStatus("Pulling")
    doPull()

    state.Caught += 1
    setStatus(("Pulls: %d  |  Hunting"):format(state.Caught))
    task.wait(CFG.FireCooldown)
end

--=====================================================================
-- MAIN LOOP
--=====================================================================
local function mainLoop()
    while true do
        task.wait(0.12)
        if not state.Running or state.Busy then continue end

        local char, hrp = getChar()
        if not char then
            setStatus("No character")
            continue
        end

        if not ensureEquipped() then
            setStatus("No harpoon / spear in bag")
            task.wait(1)
            continue
        end

        -- out of pocket? go back
        if CFG.AutoTravel and (hrp.Position - CFG.PocketSpot).Magnitude > 900 then
            travel()
            continue
        end

        local t = bestTarget()
        if t then
            state.Busy = true
            local ok, err = pcall(huntTarget, t)
            if not ok then setStatus("Step error: " .. tostring(err)) end
            state.Busy = false
        else
            setStatus("Searching roamers…")
            task.wait(0.35)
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
    title.Text = "GHC AUTO-SPEAR"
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
        setStatus("Starting…")
        if CFG.AutoTravel then task.spawn(travel) end
    end)

    button("STOP", 90, Color3.fromRGB(150, 45, 45), function()
        state.Running = false
        setStatus("Stopped")
        local _, hrp, hum = getChar()
        if hum then hum:MoveTo(hrp.Position) end
    end)

    button("MODE: Grandpa only", 124, Color3.fromRGB(45, 60, 120), function(self)
        if CFG.HuntMode == "GrandpaOnly" then
            CFG.HuntMode = "AnyRoamer"
            self.Text = "MODE: Any roamer"
        else
            CFG.HuntMode = "GrandpaOnly"
            self.Text = "MODE: Grandpa only"
        end
    end)

    button("TO POCKET", 156, Color3.fromRGB(70, 70, 85), function()
        task.spawn(travel)
    end)

    button("CLEAR ESP", 188, Color3.fromRGB(70, 70, 85), function()
        clearHighlights()
    end)
end

buildGui()
task.spawn(mainLoop)
print("[GHC Auto-Spear] loaded — press START")