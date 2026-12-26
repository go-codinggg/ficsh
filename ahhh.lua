--[[
  Fisch | Grandpa Horseshoe Crab ONLY | HARPOON
  Auto: go into the crab, shoot, pull, repeat. Refills oxygen and returns.
  START: run. STOP: quit. SET OXY: save refill point here. HOP: new server.

  Panel builds immediately, game waits are non-fatal, errors show in red.
  AFK: auto-starts after load/hop/rejoin, auto-rejoins on kick or disconnect.
]]

print("[GHC] exec start")

local Players         = game:GetService("Players")
local VIM             = game:GetService("VirtualInputManager")
local RunService      = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")
local HttpService     = game:GetService("HttpService")

local LP = Players.LocalPlayer
local t0 = os.clock()
while not LP and os.clock() - t0 < 15 do task.wait(0.1); LP = Players.LocalPlayer end
if not LP then warn("[GHC] no LocalPlayer"); return end

local PG = LP:FindFirstChildOfClass("PlayerGui")
t0 = os.clock()
while not PG and os.clock() - t0 < 15 do
    task.wait(0.1)
    PG = LP:FindFirstChildOfClass("PlayerGui")
end
if not PG then warn("[GHC] no PlayerGui"); return end
print("[GHC] player ready")

local Lbl, OxyLbl, Gui, frame
local start, hop

local function onErr(e)
    e = tostring(e)
    print("[GHC] ERROR: " .. e)
    pcall(function()
        if Lbl then
            Lbl.Text = "ERR " .. e:sub(1, 40)
            Lbl.TextColor3 = Color3.fromRGB(255, 90, 90)
        end
    end)
end

local function main()
    local POCKET  = Vector3.new(-1660, -228, -2900)
    local REACH   = 300
    local LEAD    = 0.18
    local HOOKWIN = 2.2

    local OXY_LOW, OXY_FULL = 0.28, 0.90
    local HP_LOW = 0.45
    local ONLY_GRANDPA = true

    local running, busy, pulling, refilling = false, false, false, false
    local hopping, rejoining = false, false
    local caught = 0
    local blacklist = {}
    local REFILL = nil
    local oxyCooldown = 0
    local oxySrc, oxyKind, oxyMax = nil, nil, 0

    local function cam()
        return workspace.CurrentCamera
    end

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

    local function info(o)
        if not o or not o.Parent then return nil end
        if o:IsA("BasePart") then return o.Position, o.AssemblyLinearVelocity end
        local ok, cf = pcall(function() return o:GetBoundingBox() end)
        if ok and cf then
            local p = o.PrimaryPart or o:FindFirstChildWhichIsA("BasePart", true)
            return cf.Position, p and p.AssemblyLinearVelocity or Vector3.zero
        end
    end

    local function norm(s) return (s:lower():gsub("[%s_%-%(%)]", "")) end

    local function tier(o)
        local n = norm(o.Name)
        if n:find("boat", 1, true) then return nil end
        if n:find("grandpahorseshoecrab", 1, true) then return 0 end
        if n:find("grandpa", 1, true) and n:find("crab", 1, true) then return 0 end
        if ONLY_GRANDPA then return nil end
        if n:find("horseshoecrab", 1, true) then return 1 end
        if n:find("crab", 1, true) then return 1 end
        return nil
    end

    local function pin(hrp, pos)
        pcall(function()
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.CFrame = CFrame.new(pos)
            hrp.AssemblyLinearVelocity = Vector3.zero
        end)
    end

    -- ===== aim =====
    local aimOn, aimModel, aimPoint = false, nil, nil

    pcall(function() RunService:UnbindFromRenderStep("GHC_AIM") end)
    RunService:BindToRenderStep("GHC_AIM", Enum.RenderPriority.Camera.Value + 1, function()
        if not aimOn or not aimModel or not aimModel.Parent then return end
        local C = cam()
        if not C then return end
        local p, v = info(aimModel)
        if not p then return end
        aimPoint = p + (v or Vector3.zero) * LEAD
        C.CFrame = CFrame.lookAt(C.CFrame.Position, aimPoint)
    end)

    local function aimStop()
        aimOn, aimModel, aimPoint = false, nil, nil
    end

    -- ===== input =====
    local function panelRect()
        if not frame or not frame.Parent then return nil end
        local p, s = frame.AbsolutePosition, frame.AbsoluteSize
        return { x1 = p.X, y1 = p.Y, x2 = p.X + s.X, y2 = p.Y + s.Y }
    end

    local function inPanel(x, y)
        local r = panelRect()
        return r and x >= r.x1 and x <= r.x2 and y >= r.y1 and y <= r.y2
    end

    local function holdAt(x, y, dur)
        x, y = math.floor(x), math.floor(y)
        local covered = inPanel(x, y)
        if covered and frame then frame.Active = false end
        VIM:SendMouseMoveEvent(x, y, game)
        task.wait(0.012)
        VIM:SendMouseButtonEvent(x, y, 0, true, game, 0)
        task.wait(dur or 0.1)
        VIM:SendMouseButtonEvent(x, y, 0, false, game, 0)
        if covered and frame then frame.Active = true end
    end

    local function clearPoint(o)
        local p, s = o.AbsolutePosition, o.AbsoluteSize
        local C = cam()
        local v = C and C.ViewportSize or Vector2.new(1280, 720)
        local tries = {
            Vector2.new(p.X + s.X * 0.5,  p.Y + s.Y * 0.5),
            Vector2.new(p.X + s.X * 0.82, p.Y + s.Y * 0.5),
            Vector2.new(p.X + s.X * 0.18, p.Y + s.Y * 0.5),
            Vector2.new(p.X + s.X * 0.5,  p.Y + s.Y * 0.82),
            Vector2.new(p.X + s.X * 0.5,  p.Y + s.Y * 0.18),
        }
        for _, c in ipairs(tries) do
            if c.X >= 0 and c.Y >= 0 and c.X <= v.X and c.Y <= v.Y and not inPanel(c.X, c.Y) then
                return c
            end
        end
        return tries[1]
    end

    local function clickGui(o)
        if not o or not o.Parent then return false end
        local s = o.AbsoluteSize
        if s.X < 8 or s.Y < 8 then return false end
        local pt = clearPoint(o)
        holdAt(pt.X, pt.Y, 0.05)
        return true
    end

    local function onScreen(o)
        local C = cam()
        if not C then return false end
        local p, v = o.AbsolutePosition, C.ViewportSize
        return p.X > -20 and p.Y > -20 and p.X < v.X and p.Y < v.Y
    end

    local function ours(o) return Gui ~= nil and o:IsDescendantOf(Gui) end

    local function visChain(o)
        local n = o
        while n and n ~= PG do
            if n:IsA("ScreenGui") then
                if not n.Enabled then return false end
            elseif n:IsA("GuiObject") then
                if not n.Visible then return false end
            end
            n = n.Parent
        end
        return true
    end

    local function pullBtn()
        local best, bestArea
        for _, d in ipairs(PG:GetDescendants()) do
            if d:IsA("GuiButton") and not ours(d) and visChain(d) and onScreen(d) then
                local n   = d.Name:lower()
                local txt = d:IsA("TextButton") and d.Text:lower() or ""
                if n:find("pull") or txt:find("pull") then
                    local s = d.AbsoluteSize
                    if s.X >= 10 and s.Y >= 10 then
                        local a = s.X * s.Y
                        if not bestArea or a < bestArea then best, bestArea = d, a end
                    end
                end
            end
        end
        return best
    end

    local function anySure() return pullBtn() ~= nil end

    -- ===== oxygen =====
    local function discoverOxy()
        for _, d in ipairs(PG:GetDescendants()) do
            if not ours(d) and visChain(d) then
                local n = d.Name:lower()
                if n:find("oxy") then
                    if d:IsA("TextLabel") or d:IsA("TextButton") then return d, "text" end
                    if d:IsA("Frame") then return d, "bar" end
                end
            end
        end
        for _, d in ipairs(PG:GetDescendants()) do
            if not ours(d) and visChain(d) and (d:IsA("TextLabel") or d:IsA("TextButton")) then
                local t = d.Text:lower()
                if t:find("oxy") or t:find("o2") then return d, "text" end
            end
        end
    end

    local function scanHolder(h)
        if not h then return nil end
        for _, v in ipairs(h:GetChildren()) do
            if (v:IsA("NumberValue") or v:IsA("IntValue")) and v.Name:lower():find("oxy") then
                oxyMax = math.max(oxyMax, v.Value)
                if oxyMax > 0 then return math.clamp(v.Value / oxyMax, 0, 1) end
            end
        end
        local a = h:GetAttribute("Oxygen") or h:GetAttribute("oxygen") or h:GetAttribute("O2")
        if type(a) == "number" then
            oxyMax = math.max(oxyMax, a)
            if oxyMax > 0 then return math.clamp(a / oxyMax, 0, 1) end
        end
    end

    local function readOxy()
        if not oxySrc or not oxySrc.Parent then
            oxySrc, oxyKind = discoverOxy()
            oxyMax = 0
            if oxySrc and oxyKind == "bar" and oxySrc.Parent and oxySrc.Parent:IsA("GuiObject") then
                oxyMax = math.max(oxyMax, oxySrc.Parent.AbsoluteSize.X)
            end
        end
        if oxySrc then
            if oxyKind == "text" then
                local raw = oxySrc.Text
                local n = tonumber((raw:gsub("[^%d%.]", "")))
                if n then
                    if raw:find("%%") then return math.clamp(n / 100, 0, 1) end
                    oxyMax = math.max(oxyMax, n)
                    if oxyMax > 0 then return math.clamp(n / oxyMax, 0, 1) end
                end
            else
                local w = oxySrc.AbsoluteSize.X
                oxyMax = math.max(oxyMax, w)
                if oxyMax > 0 then return math.clamp(w / oxyMax, 0, 1) end
            end
        end
        local v = scanHolder(LP.Character)
        if v then return v end
        return scanHolder(LP)
    end

    -- ===== refill persistence =====
    local function saveRefill()
        if not REFILL then return end
        pcall(function()
            writefile("ghc_refill.txt", ("%f,%f,%f"):format(REFILL.X, REFILL.Y, REFILL.Z))
        end)
    end

    pcall(function()
        if isfile and isfile("ghc_refill.txt") then
            local s = readfile("ghc_refill.txt")
            local x, y, z = s:match("([%-%d%.]+),([%-%d%.]+),([%-%d%.]+)")
            if x then REFILL = Vector3.new(tonumber(x), tonumber(y), tonumber(z)) end
        end
    end)

    local function goRefill()
        if refilling then return end
        refilling = true
        aimStop()
        local target = REFILL or (POCKET + Vector3.new(0, 220, 0))
        local deadline = os.clock() + 50
        local blindUntil = nil

        while running and os.clock() < deadline do
            local _, r = getChar()
            if not r then break end
            pin(r, target)
            local o = readOxy()
            if o then
                blindUntil = nil
                status(("Refilling %d%%"):format(math.floor(o * 100 + 0.5)))
                if o >= OXY_FULL then break end
            else
                blindUntil = blindUntil or (os.clock() + 10)
                status("Refilling (no sensor)")
                if os.clock() >= blindUntil then break end
            end
            task.wait(0.25)
        end
        task.wait(0.5)
        refilling = false
    end

    -- ===== harpoon =====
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

    local function pick(hrp)
        local best, bestScore
        local char = LP.Character
        local seen = {}
        local now = os.clock()
        for _, d in ipairs(workspace:GetDescendants()) do
            if (d:IsA("Model") or d:IsA("BasePart")) and not (char and d:IsDescendantOf(char)) then
                local root = d
                if d:IsA("BasePart") and d.Parent and d.Parent:IsA("Model") then root = d.Parent end
                if not seen[root] then
                    local tr  = tier(root)
                    local exp = blacklist[root]
                    if exp and exp < now then blacklist[root] = nil; exp = nil end
                    if tr and not exp then
                        local pos = info(root)
                        if pos then
                            local dist = (pos - hrp.Position).Magnitude
                            if dist <= REACH then
                                seen[root] = true
                                local score = tr * 500 + dist
                                if not bestScore or score < bestScore then
                                    best = { model = root, pos = pos }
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
        local pos = info(t.model)
        if not pos then return false end
        t.pos = pos
        return true
    end

    local function fire(t)
        local C = cam()
        if not C then aimStop() return end

        aimModel, aimOn = t.model, true
        RunService.RenderStepped:Wait()
        RunService.RenderStepped:Wait()

        local sp, vis = C:WorldToViewportPoint(aimPoint or t.pos)
        if vis then
            holdAt(sp.X, sp.Y, 0.1)
        else
            local v = C.ViewportSize
            holdAt(v.X * 0.5, v.Y * 0.5, 0.1)
        end

        local char = getChar()
        local tool = char and char:FindFirstChildOfClass("Tool")
        if tool then pcall(function() tool:Activate() end) end
    end

    local function pull(t)
        if pulling then return end
        pulling = true
        local started, lastPin, lastClick, idle = os.clock(), 0, 0, 0
        local obj = nil

        while running and os.clock() - started < 15 do
            local _, root = getChar()

            if t and root and os.clock() - lastPin > 0.3 then
                if refresh(t) then pin(root, t.pos) end
                lastPin = os.clock()
            end

            local fresh = pullBtn()
            if fresh then obj = fresh end
            if obj and not obj.Parent then obj = nil end

            local target = fresh or obj
            if target then
                idle = 0
                if os.clock() - lastClick > 0.07 then
                    lastClick = os.clock()
                    clickGui(target)
                end
            else
                idle = idle + 0.05
                if idle > 2.5 then break end
            end
            task.wait(0.04)
        end
        pulling = false
    end

    local function travel()
        local _, hrp = getChar()
        if not hrp then return end
        status("Back to the pocket")
        pin(hrp, POCKET)
        task.wait(0.5)
        pin(hrp, POCKET)
    end

    local function step()
        local char, hrp, hum = getChar()
        if not char then
            status("Dead - waiting")
            local w0 = os.clock()
            while running and os.clock() - w0 < 25 and not getChar() do task.wait(0.5) end
            if running then task.wait(1.5) travel() end
            return
        end

        if os.clock() > oxyCooldown and not pulling then
            local o = readOxy()
            if (o and o <= OXY_LOW) or (hum and hum.Health / hum.MaxHealth < HP_LOW) then
                goRefill()
                if running then
                    travel()
                    oxyCooldown = os.clock() + 4
                end
                return
            end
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

        if anySure() and not pulling then
            status("Pulling")
            pull(nil)
            return
        end

        local t = pick(hrp)
        if not t then
            status("Searching grandpa...")
            task.wait(0.3)
            return
        end

        busy = true

        local got = false
        for shot = 1, 3 do
            if not running then break end
            if not refresh(t) then break end

            pin(hrp, t.pos)
            task.wait(0.08)
            equip()

            status(("Shooting %d/3"):format(shot))
            fire(t)

            local w0 = os.clock()
            local hooked = false
            while os.clock() - w0 < HOOKWIN do
                if anySure() then hooked = true break end
                task.wait(0.04)
            end

            if hooked then
                status("Pulling")
                pull(t)
                caught += 1
                status("Caught " .. caught)
                got = true
                task.wait(0.4)
                equip()
                break
            end
            task.wait(0.4)
        end

        aimStop()
        if not got then blacklist[t.model] = os.clock() + 20 end
        busy = false
    end

    local function loop()
        while running do
            task.wait(0.1)
            if OxyLbl then
                local o = readOxy()
                OxyLbl.Text = o and ("OXY " .. math.floor(o * 100 + 0.5) .. "%") or "OXY ?"
            end
            if not busy and not pulling then
                local ok, err = pcall(step)
                if not ok then print("[GHC] " .. tostring(err)) end
            end
        end
    end

    start = function()
        if running then return end
        running = true
        caught = 0
        oxyCooldown = 0
        oxySrc, oxyKind, oxyMax = nil, nil, 0
        status("Starting")
        task.spawn(function()
            equip()
            task.wait(0.3)
            travel()
        end)
        task.spawn(loop)
    end

    hop = function()
        if hopping or rejoining then return end
        hopping = true
        status("Hopping")
        local ok = pcall(function()
            local url = ("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100")
                :format(game.PlaceId)
            local data = HttpService:JSONDecode(game:HttpGet(url))
            local mine, target = game.JobId, nil
            for _, s in ipairs(data.data or {}) do
                local cap = s.maxPlayers or 0
                local play = s.playing or cap
                if s.id ~= mine and play < cap then target = s.id break end
            end
            if not target then error("no open server") end
            TeleportService:TeleportToPlaceInstance(game.PlaceId, target, LP)
        end)
        if not ok then
            status("Hop failed - rejoining")
            task.wait(1)
            pcall(function() TeleportService:Teleport(game.PlaceId, LP) end)
        end
        hopping = false
    end

    LP.CharacterAdded:Connect(function()
        blacklist = {}
        aimStop()
    end)

    Players.PlayerRemoving:Connect(function(p)
        if p ~= LP or rejoining then return end
        rejoining = true
        task.wait(1.5)
        for _ = 1, 3 do
            local ok = pcall(function() TeleportService:Teleport(game.PlaceId, LP) end)
            if ok then break end
            task.wait(2)
        end
    end)

    -- ===== GUI (built first, no game dependency) =====
    local old = PG:FindFirstChild("GHC_Auto")
    if old then old:Destroy() end

    local gui = Instance.new("ScreenGui")
    gui.Name = "GHC_Auto"
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 99
    gui.Parent = PG
    Gui = gui

    frame = Instance.new("Frame")
    frame.Size = UDim2.fromOffset(180, 218)
    frame.Position = UDim2.new(0, 12, 0, 78)
    frame.BackgroundColor3 = Color3.fromRGB(16, 16, 20)
    frame.BackgroundTransparency = 0.08
    frame.BorderSizePixel = 0
    frame.Active = true
    frame.Draggable = true
    frame.Parent = gui
    Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 10)

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, 0, 0, 26)
    title.BackgroundTransparency = 1
    title.Font = Enum.Font.GothamBold
    title.TextSize = 13
    title.TextColor3 = Color3.fromRGB(255, 165, 60)
    title.Text = "GHC HARPOON"
    title.Parent = frame

    Lbl = Instance.new("TextLabel")
    Lbl.Size = UDim2.new(1, -16, 0, 18)
    Lbl.Position = UDim2.new(0, 8, 0, 26)
    Lbl.BackgroundTransparency = 1
    Lbl.Font = Enum.Font.Gotham
    Lbl.TextSize = 11
    Lbl.TextXAlignment = Enum.TextXAlignment.Left
    Lbl.TextColor3 = Color3.fromRGB(200, 200, 200)
    Lbl.Text = "Booting"
    Lbl.Parent = frame

    OxyLbl = Instance.new("TextLabel")
    OxyLbl.Size = UDim2.new(1, -16, 0, 16)
    OxyLbl.Position = UDim2.new(0, 8, 0, 44)
    OxyLbl.BackgroundTransparency = 1
    OxyLbl.Font = Enum.Font.GothamBold
    OxyLbl.TextSize = 11
    OxyLbl.TextXAlignment = Enum.TextXAlignment.Left
    OxyLbl.TextColor3 = Color3.fromRGB(90, 200, 255)
    OxyLbl.Text = "OXY ?"
    OxyLbl.Parent = frame

    local function mk(text, y, col, cb)
        local b = Instance.new("TextButton")
        b.Size = UDim2.new(1, -16, 0, 28)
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

    mk("START", 64, Color3.fromRGB(36, 130, 60), function() start() end)

    mk("STOP", 96, Color3.fromRGB(150, 45, 45), function()
        running = false
        pulling = false
        refilling = false
        aimStop()
        status("Stopped")
        local _, hrp, hum = getChar()
        if hum and hrp then hum:MoveTo(hrp.Position) end
    end)

    mk("SET OXY", 128, Color3.fromRGB(45, 70, 130), function()
        local _, hrp = getChar()
        if not hrp then status("No character") return end
        REFILL = hrp.Position
        saveRefill()
        status("Refill point saved")
    end)

    mk("HOP", 160, Color3.fromRGB(110, 60, 140), function() hop() end)

    local note = Instance.new("TextLabel")
    note.Size = UDim2.new(1, -16, 0, 16)
    note.Position = UDim2.new(0, 8, 0, 194)
    note.BackgroundTransparency = 1
    note.Font = Enum.Font.Gotham
    note.TextSize = 10
    note.TextXAlignment = Enum.TextXAlignment.Left
    note.TextColor3 = Color3.fromRGB(120, 120, 130)
    note.Text = REFILL and "refill: saved" or "refill: default (surface)"
    note.Parent = frame

    status("Idle - press START")
    print("[GHC] panel ready")

    -- ===== non-fatal waits, then auto-start =====
    task.spawn(function()
        local c0 = os.clock()
        while not workspace.CurrentCamera and os.clock() - c0 < 20 do task.wait(0.2) end

        local g0 = os.clock()
        while not game:IsLoaded() and os.clock() - g0 < 60 do task.wait(0.5) end

        if game.PlaceId == 0 then
            status("Menu - join a game")
            return
        end

        local a0 = os.clock()
        while not getChar() and os.clock() - a0 < 60 do task.wait(1) end

        if not running then
            status("Auto-start")
            start()
        end
    end)
end

local ok, err = xpcall(main, function(e)
    return tostring(e) .. "\n" .. debug.traceback()
end)
if not ok then
    onErr(err)
    warn(err)
end
print("[GHC] exec done")