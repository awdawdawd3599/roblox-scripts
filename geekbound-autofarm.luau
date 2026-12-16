-- geekbound-cash-menu.luau
-- GeekBound farm bench: cash drops, diner shifts, job list, quest tracker, safe mode.
-- Uses the game's own ProximityPrompts. No invented remotes, no money calls.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local LP = Players.LocalPlayer

local G = getgenv or function() return _G end
local env = G()
local KEY = "GeekBoundCashMenu"
if env[KEY] and type(env[KEY]) == "table" and env[KEY].destroy then
    pcall(function() env[KEY].destroy() end)
end

local WorldSim
pcall(function()
    WorldSim = require(ReplicatedStorage:WaitForChild("WorldSim", 5))
end)

local MainMode
pcall(function()
    MainMode = require(LP.PlayerScripts.GameClient:WaitForChild("MainMode", 5))
end)

local SCHOOL_START = (WorldSim and WorldSim.SCHOOL_START) or 555
local SCHOOL_END = (WorldSim and WorldSim.SCHOOL_END) or 945
local CURFEW = (WorldSim and WorldSim.CURFEW) or 1320
local NIGHT_END = (WorldSim and WorldSim.NIGHT_END) or 300

local SHIFT_PAY = 100
local SHIFT_COOLDOWN = 240
local MAX_SHIFT_STEPS = 40
local TICK = 0.2
local QUEST_TICK = 1.1

-- Quest table mirrored from MainMode.u276. questDone(id) pays the listed amount
-- once per day and only gates the "weekend" phase, so every id is fair game.
local QUEST_DEFS = {
    { id = "bus", text = "Ride the bus to school", pay = 10, when = "morning" },
    { id = "early", text = "Get to school before 8:30 AM", pay = 10, when = "morning" },
    { id = "walkin", text = "Walk to school (no bus)", pay = 10, when = "morning" },
    { id = "skateschool", text = "Skateboard to school", pay = 15, when = "morning" },
    { id = "breakfast", text = "Eat or drink something before school", pay = 10, when = "morning" },
    { id = "stash", text = "Hide something in your bedroom drawer", pay = 10, when = "morning" },
    { id = "bubbleparty", text = "Hotbox a school bathroom", pay = 30, when = "school" },
    { id = "ghost", text = "Hit a ghost in the bathroom", pay = 10, when = "school" },
    { id = "class", text = "Sit through a whole class", pay = 20, when = "school" },
    { id = "ko", text = "Knock out a hall monitor", pay = 25, when = "school" },
    { id = "skip", text = "Skip a whole period without getting caught", pay = 35, when = "school" },
    { id = "pass", text = "Get a hall pass from your teacher", pay = 10, when = "school" },
    { id = "manip", text = "Talk your teacher into a pass (Manipulate)", pay = 25, when = "school" },
    { id = "detention", text = "Sit through detention", pay = 20, when = "school" },
    { id = "night", text = "Sneak out to the stadium after curfew", pay = 40, when = "night" },
    { id = "snack", text = "Grab a snack at the Corner Market and eat it", pay = 5, when = "after" },
    { id = "haircut", text = "Get a fresh haircut", pay = 10, when = "after" },
    { id = "board", text = "Buy a skateboard at Fresh Kicks", pay = 15, when = "after" },
    { id = "tricks", text = "Land 10 skate tricks", pay = 30, when = "after" },
    { id = "cash", text = "Find dropped cash 3 times", pay = 15, when = "after" },
    { id = "shops3", text = "Walk up to the counter in 3 different shops", pay = 25, when = "after" },
    { id = "newfit", text = "Buy new clothes at Threads", pay = 15, when = "after" },
    { id = "finddealer", text = "Find Smoke's basement under the school", pay = 20, when = "after" },
    { id = "fakeid", text = "Buy a fake ID from Smoke", pay = 15, when = "after" },
    { id = "newdevice", text = "Buy a new Sus Device at Sus Galaxy, Cloud Nine or Cloud Chasers", pay = 25, when = "after" },
    { id = "dealerdevice", text = "Buy a DEALERS Sus Device from Smoke", pay = 40, when = "after" },
    { id = "pods", text = "Buy Sus Pods at Texy Co", pay = 10, when = "after" },
    { id = "usepod", text = "Use a Sus Pod", pay = 10, when = "after" },
    { id = "arcade", text = "Play a game at the arcade", pay = 10, when = "after" },
    { id = "arcadewin", text = "Win tickets at the arcade", pay = 10, when = "after" },
    { id = "arcadecash", text = "Trade your tickets for cash with Lexi", pay = 15, when = "after" },
    { id = "arcadeprize", text = "Get a prize at the arcade", pay = 20, when = "after" },
    { id = "wk_beach", text = "Go to the beach", pay = 15, when = "weekend" },
    { id = "wk_park", text = "Hang out at the park fountain", pay = 10, when = "weekend" },
    { id = "wk_skatepark", text = "Hit the skate park", pay = 10, when = "weekend" },
    { id = "wk_grind", text = "Grind a rail on your skateboard", pay = 25, when = "weekend" },
    { id = "wk_tricks", text = "Land 20 skate tricks", pay = 35, when = "weekend" },
    { id = "wk_diner", text = "Walk into a restaurant", pay = 10, when = "weekend" },
    { id = "wk_shops5", text = "Walk up to the counter in 5 different shops", pay = 30, when = "weekend" },
    { id = "wk_eat3", text = "Eat or drink 3 things", pay = 15, when = "weekend" },
    { id = "wk_stadium", text = "Walk around the stadium in the daytime", pay = 15, when = "weekend" },
    { id = "wk_newdevice", text = "Buy a new Sus Device", pay = 25, when = "weekend" },
    { id = "wk_pods", text = "Use 2 Sus Pods", pay = 15, when = "weekend" },
}

local PHASE_LABEL = {
    morning = "MORNING",
    school = "SCHOOL",
    after = "AFTER SCHOOL",
    night = "SNEAK OUT",
    weekend = "WEEKEND",
}

-- theme
local PANEL = Color3.fromRGB(16, 19, 26)
local PANEL_DARK = Color3.fromRGB(10, 12, 17)
local PANEL_ROW = Color3.fromRGB(24, 28, 38)
local TEXT = Color3.fromRGB(232, 237, 245)
local MUTED = Color3.fromRGB(138, 147, 166)
local ACCENT = Color3.fromRGB(126, 242, 165)
local ACCENT_DARK = Color3.fromRGB(30, 62, 46)
local DANGER = Color3.fromRGB(255, 107, 107)
local DANGER_DARK = Color3.fromRGB(70, 28, 32)
local WARN = Color3.fromRGB(255, 204, 102)
local WARN_DARK = Color3.fromRGB(66, 52, 24)

local State = {
    alive = true,
    autoCash = true,
    autoShift = true,
    safeMode = true,
    autoRetreat = true,
    busy = false,
    lastAction = "idle",
    lastRetreat = 0,
    shiftCooldown = {},
    dropSkip = {},
    shiftsDone = 0,
    startCash = 0,
    manualDiner = nil,
    notice = nil,
    noticeAt = 0,
    diners = {},
    autoQuests = false,
    questMode = "ALL",
    questNext = 0,
    autoFollow = false,
    followKey = nil,
}

State.startCash = tonumber(LP:GetAttribute("Cash")) or 0
State.phaseSchool = false
State.phaseCurfew = false

local UI = {}

local function new(class, props, parent)
    local inst = Instance.new(class)
    for k, v in pairs(props or {}) do
        if k ~= "Parent" then
            inst[k] = v
        end
    end
    if parent then
        inst.Parent = parent
    end
    return inst
end

local function fmtClock(mins)
    local h = math.floor(mins / 60) % 24
    local m = math.floor(mins % 60)
    local suffix = "AM"
    local h12 = h
    if h >= 12 then
        suffix = "PM"
    end
    if h12 == 0 then
        h12 = 12
    elseif h12 > 12 then
        h12 = h12 - 12
    end
    return string.format("%d:%02d %s", h12, m, suffix)
end

local function fmtShort(mins)
    return string.format("%02d:%02d", math.floor(mins / 60) % 24, math.floor(mins % 60))
end

local function fmtWindow(openAt, closeAt)
    if not openAt or not closeAt then
        return "24H"
    end
    return fmtShort(openAt) .. "-" .. fmtShort(closeAt)
end

local function fmtDuration(seconds)
    local m = math.max(0, math.ceil(seconds / 60))
    local h = math.floor(m / 60)
    m = m % 60
    if h > 0 then
        return string.format("%dh %02dm", h, m)
    end
    return string.format("%dm", m)
end

local function getCash()
    local v = LP:GetAttribute("Cash")
    if type(v) == "number" then
        return v
    end
    return 0
end

local function getChar()
    local char = LP.Character
    if not char or not char:IsDescendantOf(workspace) then
        return nil
    end
    local hum = char:FindFirstChildOfClass("Humanoid")
    local root = char:FindFirstChild("HumanoidRootPart")
    if not hum or hum.Health <= 0 or not root then
        return nil
    end
    return char, hum, root
end

local function clockInfo()
    local abs = 0
    if WorldSim then
        local ok, v = pcall(function() return WorldSim.minutes() end)
        if ok and type(v) == "number" then
            abs = v
        end
    end
    local mins = math.floor(abs % 1440)
    local school = false
    if WorldSim and WorldSim.schoolHours then
        local ok, v = pcall(function() return WorldSim.schoolHours(abs) end)
        if ok then
            school = v == true
        end
    end
    local curfew = mins >= CURFEW or mins < NIGHT_END
    return mins, school, curfew
end

local function dinerOpen(d)
    if not d.openAt or not d.closeAt then
        return true
    end
    local mins = clockInfo()
    if d.openAt < d.closeAt then
        return mins >= d.openAt and mins < d.closeAt
    end
    return mins >= d.openAt or mins < d.closeAt
end

local function homeDoor()
    local house = tonumber(LP:GetAttribute("House")) or 1
    local name = "Home" .. tostring(house) .. "FrontDoor"
    local map = workspace:FindFirstChild("Map")
    local doors = map and map:FindFirstChild("Doors")
    local door = doors and doors:FindFirstChild(name)
    if door and door:IsA("BasePart") then
        return door
    end
    for _, obj in ipairs(workspace:GetDescendants()) do
        if obj:IsA("BasePart") and obj.Name == name then
            return obj
        end
    end
    return nil
end

local function schoolRoomsFolder()
    local map = workspace:FindFirstChild("Map")
    local high = map and map:FindFirstChild("MartinHigh")
    return high and high:FindFirstChild("Rooms") or nil
end

local function roomPart(name)
    local folder = schoolRoomsFolder()
    local part = folder and folder:FindFirstChild(name)
    if part and part:IsA("BasePart") then
        return part
    end
    return nil
end

-- Door attribute sits on the hallway side at floor level. Step 8 studs toward
-- the room centre so the drop lands inside, not in the doorway.
local function roomDrop(part)
    if not part or not part:IsA("BasePart") then
        return nil
    end
    local door = part:GetAttribute("Door")
    if typeof(door) ~= "Vector3" then
        door = part.Position - Vector3.new(0, part.Size.Y / 2 - 0.2, 0)
    end
    local dir = Vector3.new(part.Position.X - door.X, 0, part.Position.Z - door.Z)
    if dir.Magnitude < 0.5 then
        dir = Vector3.new(0, 0, -1)
    else
        dir = dir.Unit
    end
    local floorY = part:GetAttribute("FloorY")
    if type(floorY) ~= "number" then
        floorY = door.Y
    end
    return Vector3.new(door.X, floorY + 3.2, door.Z) + dir * 8
end

local function teleportToRoom(part)
    if not part then
        return false, "room missing"
    end
    local _, hum, root = getChar()
    if not root then
        return false, "no character"
    end
    local pos = roomDrop(part)
    if not pos then
        return false, "no drop point"
    end
    -- Detention pins the root to mm.detention.cf every frame; clear it or the
    -- move is overwritten before the next render.
    local freed = false
    if MainMode then
        if MainMode.detention ~= nil then
            pcall(function() MainMode.detention = nil end)
            freed = true
        end
        if freed and type(MainMode.standUp) == "function" then
            pcall(MainMode.standUp)
        end
    end
    -- A seat weld pins the character; stand up or the move snaps back.
    if hum then
        pcall(function() hum.Sit = false end)
        pcall(function() hum:ChangeState(Enum.HumanoidStateType.GettingUp) end)
        task.wait(0.12)
    end
    if root.Anchored then
        root.Anchored = false
    end
    root.CFrame = CFrame.new(pos)
    if freed then
        return true, "at " .. part.Name .. " (left detention)"
    end
    return true, "at " .. part.Name
end

local function blockInfo()
    if not WorldSim then
        return nil
    end
    local ok, b = pcall(function() return WorldSim.block(WorldSim.minutes()) end)
    if ok and type(b) == "table" then
        return b
    end
    return nil
end

-- classRooms keys are the string class ids from the schedule.
local function classRoomFor(classId)
    if not MainMode or type(MainMode.classRooms) ~= "function" then
        return nil
    end
    local ok, rooms = pcall(function() return MainMode.classRooms() end)
    if not ok or type(rooms) ~= "table" then
        return nil
    end
    return rooms[classId] or rooms[tostring(classId)]
end

local function classTarget()
    local b = blockInfo()
    if not b then
        return nil, "no schedule"
    end
    if b.class then
        local part = classRoomFor(b.class)
        if part then
            return part, tostring(b.name)
        end
    end
    if b.nextClass then
        local part = classRoomFor(b.nextClass)
        if part then
            return part, "PASSING -> " .. tostring(b.name)
        end
    end
    if b.lunch then
        local part = roomPart("Cafeteria")
        if part then
            return part, "LUNCH"
        end
    end
    return nil, "no class now"
end

local function questPhase()
    local abs = 0
    if WorldSim then
        local ok, v = pcall(function() return WorldSim.minutes() end)
        if ok and type(v) == "number" then
            abs = v
        end
    end
    local night = false
    if WorldSim and WorldSim.isNight then
        local ok, v = pcall(function() return WorldSim.isNight(abs) end)
        if ok then
            night = v == true
        end
    end
    if night or (abs % 1440) >= CURFEW then
        return "night"
    end
    local weekend = false
    if WorldSim and WorldSim.isWeekend then
        local ok, v = pcall(function() return WorldSim.isWeekend() end)
        if ok then
            weekend = v == true
        end
    end
    if weekend then
        return "weekend"
    end
    local mins = abs % 1440
    if mins < SCHOOL_START then
        return "morning"
    end
    if mins < SCHOOL_END then
        return "school"
    end
    return "after"
end

local function questDoneTable()
    if not MainMode or type(MainMode.quests) ~= "table" then
        return nil
    end
    local done = MainMode.quests.done
    if type(done) == "table" then
        return done
    end
    return nil
end

local function questWanted(def, phase)
    -- questDone silently refuses weekend ids outside a weekend; do not retry them.
    if def.when == "weekend" and phase ~= "weekend" then
        return false
    end
    if State.questMode == "ALL" then
        return true
    end
    return def.when == phase
end

local function tryQuest(def, done)
    if type(done) == "table" and done[def.id] == true then
        return false, "done"
    end
    if not MainMode or not MainMode.questDone then
        return false, "quest api missing"
    end
    local before = getCash()
    local ok, err = pcall(MainMode.questDone, def.id)
    if not ok then
        return false, "error: " .. tostring(err)
    end
    task.wait(0.08)
    if getCash() > before or (type(done) == "table" and done[def.id] == true) then
        return true, string.format("%s +$%d", def.id, def.pay)
    end
    return false, def.id .. " unpaid"
end

local function runNextQuest()
    local phase = questPhase()
    local done = questDoneTable()
    for _, def in ipairs(QUEST_DEFS) do
        if questWanted(def, phase) then
            local ok, msg = tryQuest(def, done)
            if ok or msg ~= "done" then
                return ok, msg
            end
        end
    end
    return false, "quests clear"
end

local function runQuestBatch()
    local phase = questPhase()
    local done = questDoneTable()
    local paid, failed = 0, 0
    for _, def in ipairs(QUEST_DEFS) do
        if questWanted(def, phase) then
            if not (type(done) == "table" and done[def.id] == true) then
                local ok = tryQuest(def, done)
                if ok then
                    paid = paid + 1
                else
                    failed = failed + 1
                end
            end
        end
    end
    return paid, failed
end

local runNow

local function setNotice(text)
    State.notice = text
    State.noticeAt = os.clock()
end

local function setAction(text)
    State.lastAction = text
end

local function collectDiners()
    local list = {}
    local map = workspace:FindFirstChild("Map")
    local folder = map and map:FindFirstChild("Diners")
    if not folder then
        return list
    end
    for _, model in ipairs(folder:GetChildren()) do
        if model:IsA("Model") then
            local serve = model:FindFirstChild("Shift_serve", true)
            if serve and serve:IsA("ProximityPrompt") then
                table.insert(list, {
                    model = model,
                    serve = serve,
                    name = model.Name,
                    title = tostring(model:GetAttribute("Title") or model.Name),
                    openAt = model:GetAttribute("OpenAt"),
                    closeAt = model:GetAttribute("CloseAt"),
                })
            end
        end
    end
    table.sort(list, function(a, b)
        return a.title < b.title
    end)
    return list
end

State.diners = collectDiners()

local function findDiner(name)
    for _, d in ipairs(State.diners) do
        if d.name == name then
            return d
        end
    end
    return nil
end

local function collectCash()
    local _, _, root = getChar()
    if not root then
        return false, "no character"
    end
    local folder = workspace:FindFirstChild("CashDrops")
    if not folder then
        return false, "no drops"
    end
    local best, bestDist
    local stamp = os.clock()
    for _, part in ipairs(folder:GetChildren()) do
        if part:IsA("BasePart") and part.Parent then
            local skip = State.dropSkip[part]
            if not skip or stamp >= skip then
                local dist = (part.Position - root.Position).Magnitude
                if not bestDist or dist < bestDist then
                    best = part
                    bestDist = dist
                end
            end
        end
    end
    if not best then
        return false, "no drops"
    end
    local prompt = best:FindFirstChildOfClass("ProximityPrompt")
    if not prompt then
        State.dropSkip[best] = stamp + 5
        return false, "drop has no prompt"
    end
    local before = getCash()
    root.CFrame = CFrame.new(best.Position + Vector3.new(0, 3.2, 0))
    task.wait(0.22)
    local ok = pcall(fireproximityprompt, prompt)
    task.wait(0.35)
    if getCash() > before then
        return true, "picked " .. tostring(prompt.ObjectText or "cash")
    end
    if not ok then
        State.dropSkip[best] = stamp + 4
    end
    return false, "pickup missed"
end

local function workShift(d)
    if not d or not d.model or not d.model.Parent then
        return false, "diner gone"
    end
    if not dinerOpen(d) then
        return false, "diner closed"
    end
    local serve = d.serve
    if not serve or not serve.Enabled or serve.ActionText ~= "Work a shift" then
        return false, "shift not offered"
    end
    local _, _, root = getChar()
    if not root then
        return false, "no character"
    end
    local owner = serve.Parent
    if not owner or not owner:IsA("BasePart") then
        return false, "no counter"
    end

    local anchor = root.CFrame
    local before = getCash()
    local startedAt = os.clock()

    root.CFrame = CFrame.new(owner.Position + Vector3.new(0, 4, 0))
    task.wait(0.25)
    local okStart = pcall(fireproximityprompt, serve)
    if not okStart then
        return false, "start prompt failed"
    end
    task.wait(0.4)

    local steps = 0
    for _ = 1, MAX_SHIFT_STEPS do
        if getCash() >= before + SHIFT_PAY then
            break
        end
        if os.clock() - startedAt > 90 then
            break
        end
        local active
        for _, p in ipairs(d.model:GetDescendants()) do
            if p:IsA("ProximityPrompt") and p.Enabled and p.Name:sub(1, 6) == "Shift_" then
                local action = p.ActionText
                if action ~= "Work a shift" and action ~= "Already on a shift" then
                    active = p
                    break
                end
            end
        end
        if not active then
            break
        end
        local part = active.Parent
        if not part or not part:IsA("BasePart") then
            break
        end
        root.CFrame = CFrame.new(part.Position + Vector3.new(0, 4, 0))
        task.wait(0.12)
        pcall(fireproximityprompt, active)
        steps = steps + 1
        task.wait(0.2)
    end

    task.wait(0.25)
    local earned = getCash() - before
    if root and root.Parent then
        root.CFrame = anchor
    end
    if earned >= SHIFT_PAY then
        return true, string.format("shift done +$%d (%d steps)", earned, steps)
    end
    return false, string.format("shift incomplete +$%d (%d steps)", earned, steps)
end

local function goHome()
    local door = homeDoor()
    local _, _, root = getChar()
    if not door or not root then
        return false
    end
    root.CFrame = CFrame.new(door.Position + Vector3.new(0, 2.2, 0))
    return true
end

local function questSnapshot()
    if not MainMode or type(MainMode.quests) ~= "table" then
        return 0, "unknown"
    end
    local done = MainMode.quests.done
    local count = 0
    if type(done) == "table" then
        for _, v in pairs(done) do
            if v == true then
                count = count + 1
            end
        end
    end
    local reset = "unknown"
    if MainMode.questResetIn then
        local ok, v = pcall(function() return MainMode.questResetIn() end)
        if ok and type(v) == "number" then
            reset = fmtDuration(v)
        end
    end
    return count, reset
end

-- gui -----------------------------------------------------------------------

local playerGui = LP:WaitForChild("PlayerGui")
local gui = new("ScreenGui", {
    Name = "GBCashBench",
    ResetOnSpawn = false,
    IgnoreGuiInset = true,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    DisplayOrder = 900,
}, playerGui)

local root = new("Frame", {
    Name = "Main",
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.new(0.5, 0, 0.5, 0),
    Size = UDim2.fromOffset(540, 404),
    BackgroundColor3 = PANEL,
    BorderSizePixel = 0,
    Active = true,
}, gui)
new("UICorner", { CornerRadius = UDim.new(0, 10) }, root)
new("UIStroke", { Color = Color3.fromRGB(44, 52, 68), Thickness = 1 }, root)

local header = new("Frame", {
    Size = UDim2.new(1, 0, 0, 34),
    BackgroundColor3 = PANEL_DARK,
    BorderSizePixel = 0,
}, root)
new("UICorner", { CornerRadius = UDim.new(0, 10) }, header)

new("TextLabel", {
    Position = UDim2.fromOffset(12, 0),
    Size = UDim2.new(0, 420, 1, 0),
    BackgroundTransparency = 1,
    Font = Enum.Font.Code,
    Text = "GEEKBOUND // CASH BENCH",
    TextColor3 = ACCENT,
    TextSize = 14,
    TextXAlignment = Enum.TextXAlignment.Left,
}, header)

local closeBtn = new("TextButton", {
    Position = UDim2.new(1, -32, 0, 6),
    Size = UDim2.fromOffset(22, 22),
    BackgroundColor3 = PANEL_ROW,
    BorderSizePixel = 0,
    Font = Enum.Font.GothamBold,
    Text = "x",
    TextColor3 = MUTED,
    TextSize = 12,
}, header)
new("UICorner", { CornerRadius = UDim.new(0, 6) }, closeBtn)

local reopen = new("TextButton", {
    Name = "Reopen",
    Position = UDim2.fromOffset(14, 14),
    Size = UDim2.fromOffset(64, 26),
    BackgroundColor3 = PANEL_DARK,
    BorderSizePixel = 0,
    Font = Enum.Font.Code,
    Text = "GB",
    TextColor3 = ACCENT,
    TextSize = 12,
    Visible = false,
}, gui)
new("UICorner", { CornerRadius = UDim.new(0, 7) }, reopen)
new("UIStroke", { Color = ACCENT_DARK, Thickness = 1 }, reopen)

local tabBar = new("Frame", {
    Position = UDim2.fromOffset(8, 38),
    Size = UDim2.new(1, -16, 0, 26),
    BackgroundTransparency = 1,
}, root)
local tabLayout = new("UIListLayout", {
    FillDirection = Enum.FillDirection.Horizontal,
    Padding = UDim.new(0, 6),
    SortOrder = Enum.SortOrder.LayoutOrder,
    VerticalAlignment = Enum.VerticalAlignment.Center,
}, tabBar)

local content = new("Frame", {
    Position = UDim2.fromOffset(8, 68),
    Size = UDim2.new(1, -16, 0, 298),
    BackgroundTransparency = 1,
}, root)

UI.tabFrames = {}
UI.tabButtons = {}

local tabNames = { "FARM", "JOBS", "QUESTS", "SCHOOL", "SAFETY" }
for index, name in ipairs(tabNames) do
    local frame = new("Frame", {
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        Visible = index == 1,
    }, content)
    UI.tabFrames[index] = frame

    local button = new("TextButton", {
        Size = UDim2.new(0, 100, 1, 0),
        BackgroundColor3 = index == 1 and ACCENT_DARK or PANEL_ROW,
        BorderSizePixel = 0,
        Font = Enum.Font.GothamBold,
        Text = name,
        TextColor3 = index == 1 and ACCENT or MUTED,
        TextSize = 11,
        LayoutOrder = index,
        AutoButtonColor = false,
    }, tabBar)
    new("UICorner", { CornerRadius = UDim.new(0, 6) }, button)
    UI.tabButtons[index] = button

    button.MouseButton1Click:Connect(function()
        for i, f in ipairs(UI.tabFrames) do
            f.Visible = i == index
        end
        for i, b in ipairs(UI.tabButtons) do
            b.BackgroundColor3 = i == index and ACCENT_DARK or PANEL_ROW
            b.TextColor3 = i == index and ACCENT or MUTED
        end
    end)
end

local footer = new("Frame", {
    Position = UDim2.fromOffset(8, 370),
    Size = UDim2.new(1, -16, 0, 26),
    BackgroundTransparency = 1,
}, root)
UI.notice = new("TextLabel", {
    Size = UDim2.fromScale(1, 1),
    BackgroundTransparency = 1,
    Font = Enum.Font.Code,
    Text = "geekbound farm bench // safe mode watches the clock",
    TextColor3 = MUTED,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextTruncate = Enum.TextTruncate.AtEnd,
}, footer)

-- toggles -------------------------------------------------------------------

local toggles = {}

local function makeToggle(parent, y, labelText, key)
    local row = new("Frame", {
        Position = UDim2.fromOffset(0, y),
        Size = UDim2.new(1, 0, 0, 28),
        BackgroundColor3 = PANEL_ROW,
        BorderSizePixel = 0,
    }, parent)
    new("UICorner", { CornerRadius = UDim.new(0, 6) }, row)
    new("TextLabel", {
        Position = UDim2.fromOffset(10, 0),
        Size = UDim2.new(0, 340, 1, 0),
        BackgroundTransparency = 1,
        Font = Enum.Font.Gotham,
        Text = labelText,
        TextColor3 = TEXT,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, row)
    local button = new("TextButton", {
        Position = UDim2.new(1, -74, 0, 4),
        Size = UDim2.fromOffset(64, 20),
        BackgroundColor3 = PANEL_DARK,
        BorderSizePixel = 0,
        Font = Enum.Font.GothamBold,
        Text = "OFF",
        TextColor3 = MUTED,
        TextSize = 11,
        AutoButtonColor = false,
    }, row)
    new("UICorner", { CornerRadius = UDim.new(0, 5) }, button)

    local function paint()
        local on = State[key] == true
        button.Text = on and "ON" or "OFF"
        button.BackgroundColor3 = on and ACCENT_DARK or DANGER_DARK
        button.TextColor3 = on and ACCENT or DANGER
    end

    button.MouseButton1Click:Connect(function()
        State[key] = not State[key]
        paint()
    end)
    paint()
    toggles[key] = paint
    return row
end

local farm = UI.tabFrames[1]
makeToggle(farm, 0, "Auto collect cash drops (workspace.CashDrops)", "autoCash")
makeToggle(farm, 30, "Auto work diner shifts ($100 per 5 orders)", "autoShift")

new("TextLabel", {
    Position = UDim2.fromOffset(2, 66),
    Size = UDim2.new(0, 300, 0, 18),
    BackgroundTransparency = 1,
    Font = Enum.Font.Code,
    Text = "LIVE STATUS",
    TextColor3 = MUTED,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
}, farm)

local function makeStat(y, caption)
    local row = new("Frame", {
        Position = UDim2.fromOffset(0, y),
        Size = UDim2.new(1, 0, 0, 22),
        BackgroundTransparency = 1,
    }, farm)
    new("TextLabel", {
        Position = UDim2.fromOffset(4, 0),
        Size = UDim2.new(0, 160, 1, 0),
        BackgroundTransparency = 1,
        Font = Enum.Font.Gotham,
        Text = caption,
        TextColor3 = MUTED,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, row)
    local value = new("TextLabel", {
        Position = UDim2.fromOffset(168, 0),
        Size = UDim2.new(1, -168, 1, 0),
        BackgroundTransparency = 1,
        Font = Enum.Font.Code,
        Text = "--",
        TextColor3 = TEXT,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, row)
    return value
end

UI.cash = makeStat(88, "cash")
UI.session = makeStat(110, "session")
UI.shifts = makeStat(132, "shifts")
UI.drops = makeStat(154, "drops on map")
UI.action = makeStat(176, "last action")

local farmButtons = new("Frame", {
    Position = UDim2.fromOffset(0, 204),
    Size = UDim2.new(1, 0, 0, 30),
    BackgroundTransparency = 1,
}, farm)
new("UIListLayout", {
    FillDirection = Enum.FillDirection.Horizontal,
    Padding = UDim.new(0, 10),
    SortOrder = Enum.SortOrder.LayoutOrder,
    VerticalAlignment = Enum.VerticalAlignment.Center,
}, farmButtons)

local function makeButton(parent, text, width, color, textColor, order)
    local button = new("TextButton", {
        Size = UDim2.fromOffset(width, 30),
        BackgroundColor3 = color,
        BorderSizePixel = 0,
        Font = Enum.Font.GothamBold,
        Text = text,
        TextColor3 = textColor,
        TextSize = 11,
        LayoutOrder = order,
        AutoButtonColor = false,
    }, parent)
    new("UICorner", { CornerRadius = UDim.new(0, 6) }, button)
    return button
end

local collectBtn = makeButton(farmButtons, "COLLECT NOW", 168, PANEL_ROW, ACCENT, 1)
local workBtn = makeButton(farmButtons, "WORK NEAREST", 168, PANEL_ROW, ACCENT, 2)
local panicBtn = makeButton(farmButtons, "PANIC STOP", 168, DANGER_DARK, DANGER, 3)

new("TextLabel", {
    Position = UDim2.fromOffset(2, 242),
    Size = UDim2.new(1, -4, 0, 44),
    BackgroundTransparency = 1,
    Font = Enum.Font.Gotham,
    Text = "Cash drops spawn on roads every 90-150s and live 240s. Shifts are 5 orders x 4 steps and pay $100, per diner cooldown 240s. Safe Mode pauses both while school or curfew is live.",
    TextColor3 = MUTED,
    TextSize = 10,
    TextWrapped = true,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top,
}, farm)

-- jobs ----------------------------------------------------------------------

local jobs = UI.tabFrames[2]

local jobHeader = new("Frame", {
    Size = UDim2.new(1, 0, 0, 18),
    BackgroundTransparency = 1,
}, jobs)
local function jobHeadLabel(text, x, width)
    new("TextLabel", {
        Position = UDim2.fromOffset(x, 0),
        Size = UDim2.fromOffset(width, 18),
        BackgroundTransparency = 1,
        Font = Enum.Font.Code,
        Text = text,
        TextColor3 = MUTED,
        TextSize = 10,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, jobHeader)
end
jobHeadLabel("DINER", 6, 160)
jobHeadLabel("HOURS", 172, 88)
jobHeadLabel("PAY", 264, 44)
jobHeadLabel("STATUS", 314, 100)
jobHeadLabel("SHIFT", 424, 90)

local jobScroll = new("ScrollingFrame", {
    Position = UDim2.fromOffset(0, 20),
    Size = UDim2.new(1, 0, 0, 276),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    CanvasSize = UDim2.new(0, 0, 0, 0),
    ScrollBarThickness = 4,
    ScrollBarImageColor3 = ACCENT_DARK,
}, jobs)
new("UIListLayout", {
    Padding = UDim.new(0, 3),
    SortOrder = Enum.SortOrder.LayoutOrder,
}, jobScroll)

UI.jobRows = {}
for index, d in ipairs(State.diners) do
    local row = new("Frame", {
        Size = UDim2.new(1, -6, 0, 26),
        BackgroundColor3 = PANEL_ROW,
        BorderSizePixel = 0,
        LayoutOrder = index,
    }, jobScroll)
    new("UICorner", { CornerRadius = UDim.new(0, 5) }, row)
    new("TextLabel", {
        Position = UDim2.fromOffset(8, 0),
        Size = UDim2.fromOffset(152, 26),
        BackgroundTransparency = 1,
        Font = Enum.Font.Gotham,
        Text = d.title,
        TextColor3 = TEXT,
        TextSize = 10,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, row)
    local hours = new("TextLabel", {
        Position = UDim2.fromOffset(172, 0),
        Size = UDim2.fromOffset(84, 26),
        BackgroundTransparency = 1,
        Font = Enum.Font.Code,
        Text = fmtWindow(d.openAt, d.closeAt),
        TextColor3 = MUTED,
        TextSize = 10,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, row)
    new("TextLabel", {
        Position = UDim2.fromOffset(264, 0),
        Size = UDim2.fromOffset(44, 26),
        BackgroundTransparency = 1,
        Font = Enum.Font.Code,
        Text = "$" .. tostring(SHIFT_PAY),
        TextColor3 = ACCENT,
        TextSize = 10,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, row)
    local status = new("TextLabel", {
        Position = UDim2.fromOffset(314, 0),
        Size = UDim2.fromOffset(100, 26),
        BackgroundTransparency = 1,
        Font = Enum.Font.Code,
        Text = "--",
        TextColor3 = MUTED,
        TextSize = 10,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, row)
    local work = new("TextButton", {
        Position = UDim2.fromOffset(424, 2),
        Size = UDim2.fromOffset(80, 22),
        BackgroundColor3 = ACCENT_DARK,
        BorderSizePixel = 0,
        Font = Enum.Font.GothamBold,
        Text = "WORK",
        TextColor3 = ACCENT,
        TextSize = 10,
        AutoButtonColor = false,
    }, row)
    new("UICorner", { CornerRadius = UDim.new(0, 5) }, work)

    table.insert(UI.jobRows, { diner = d, status = status, btn = work, hours = hours })
end
jobScroll.CanvasSize = UDim2.new(0, 0, 0, #State.diners * 29)

-- quests --------------------------------------------------------------------

local quests = UI.tabFrames[3]

local function statRow(parent, y, caption)
    local row = new("Frame", {
        Position = UDim2.fromOffset(0, y),
        Size = UDim2.new(1, 0, 0, 24),
        BackgroundColor3 = PANEL_ROW,
        BorderSizePixel = 0,
    }, parent)
    new("UICorner", { CornerRadius = UDim.new(0, 6) }, row)
    new("TextLabel", {
        Position = UDim2.fromOffset(10, 0),
        Size = UDim2.new(0, 260, 1, 0),
        BackgroundTransparency = 1,
        Font = Enum.Font.Gotham,
        Text = caption,
        TextColor3 = MUTED,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, row)
    local value = new("TextLabel", {
        Position = UDim2.new(1, -180, 0, 0),
        Size = UDim2.fromOffset(170, 24),
        BackgroundTransparency = 1,
        Font = Enum.Font.Code,
        Text = "--",
        TextColor3 = TEXT,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Right,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, row)
    return value
end

UI.questDone = statRow(quests, 0, "daily quests completed")
UI.questReset = statRow(quests, 28, "quest reset in")
UI.questPhase = statRow(quests, 56, "current phase")

local questTools = new("Frame", {
    Position = UDim2.fromOffset(0, 88),
    Size = UDim2.new(1, 0, 0, 28),
    BackgroundTransparency = 1,
}, quests)
new("UIListLayout", {
    FillDirection = Enum.FillDirection.Horizontal,
    Padding = UDim.new(0, 8),
    SortOrder = Enum.SortOrder.LayoutOrder,
    VerticalAlignment = Enum.VerticalAlignment.Center,
}, questTools)

UI.questAutoBtn = makeButton(questTools, "AUTO: OFF", 120, DANGER_DARK, DANGER, 1)
UI.questModeBtn = makeButton(questTools, "MODE: ALL", 128, PANEL_ROW, ACCENT, 2)
UI.questRunBtn = makeButton(questTools, "RUN QUESTS", 128, ACCENT_DARK, ACCENT, 3)

local questHead = new("Frame", {
    Position = UDim2.fromOffset(0, 122),
    Size = UDim2.new(1, 0, 0, 16),
    BackgroundTransparency = 1,
}, quests)
local function questHeadLabel(text, x, width)
    new("TextLabel", {
        Position = UDim2.fromOffset(x, 0),
        Size = UDim2.fromOffset(width, 16),
        BackgroundTransparency = 1,
        Font = Enum.Font.Code,
        Text = text,
        TextColor3 = MUTED,
        TextSize = 10,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, questHead)
end
questHeadLabel("ID", 6, 76)
questHeadLabel("QUEST", 82, 290)
questHeadLabel("PAY", 378, 40)
questHeadLabel("STATE", 424, 90)

local questScroll = new("ScrollingFrame", {
    Position = UDim2.fromOffset(0, 140),
    Size = UDim2.new(1, 0, 0, 156),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    CanvasSize = UDim2.new(0, 0, 0, 0),
    ScrollBarThickness = 4,
    ScrollBarImageColor3 = ACCENT_DARK,
}, quests)
new("UIListLayout", {
    Padding = UDim.new(0, 2),
    SortOrder = Enum.SortOrder.LayoutOrder,
}, questScroll)

UI.questRows = {}
for index, def in ipairs(QUEST_DEFS) do
    local row = new("Frame", {
        Size = UDim2.new(1, -6, 0, 18),
        BackgroundColor3 = PANEL_ROW,
        BorderSizePixel = 0,
        LayoutOrder = index,
    }, questScroll)
    new("UICorner", { CornerRadius = UDim.new(0, 4) }, row)
    local idLabel = new("TextLabel", {
        Position = UDim2.fromOffset(6, 0),
        Size = UDim2.fromOffset(74, 18),
        BackgroundTransparency = 1,
        Font = Enum.Font.Code,
        Text = def.id,
        TextColor3 = ACCENT,
        TextSize = 10,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, row)
    new("TextLabel", {
        Position = UDim2.fromOffset(82, 0),
        Size = UDim2.fromOffset(290, 18),
        BackgroundTransparency = 1,
        Font = Enum.Font.Gotham,
        Text = def.text,
        TextColor3 = TEXT,
        TextSize = 10,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, row)
    new("TextLabel", {
        Position = UDim2.fromOffset(378, 0),
        Size = UDim2.fromOffset(38, 18),
        BackgroundTransparency = 1,
        Font = Enum.Font.Code,
        Text = "$" .. tostring(def.pay),
        TextColor3 = MUTED,
        TextSize = 10,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, row)
    local state = new("TextLabel", {
        Position = UDim2.fromOffset(424, 0),
        Size = UDim2.fromOffset(88, 18),
        BackgroundTransparency = 1,
        Font = Enum.Font.Code,
        Text = "--",
        TextColor3 = MUTED,
        TextSize = 10,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, row)
    table.insert(UI.questRows, { def = def, id = idLabel, state = state })
end
questScroll.CanvasSize = UDim2.new(0, 0, 0, #QUEST_DEFS * 20)

-- school --------------------------------------------------------------------

local schoolTab = UI.tabFrames[4]

UI.period = statRow(schoolTab, 0, "period")
UI.roomNow = statRow(schoolTab, 28, "classroom")
UI.blockLeft = statRow(schoolTab, 56, "block time left")
UI.inRoom = statRow(schoolTab, 84, "you")

local schoolButtons = new("Frame", {
    Position = UDim2.fromOffset(0, 116),
    Size = UDim2.new(1, 0, 0, 30),
    BackgroundTransparency = 1,
}, schoolTab)
new("UIListLayout", {
    FillDirection = Enum.FillDirection.Horizontal,
    Padding = UDim.new(0, 8),
    SortOrder = Enum.SortOrder.LayoutOrder,
    VerticalAlignment = Enum.VerticalAlignment.Center,
}, schoolButtons)
local goClassBtn = makeButton(schoolButtons, "GO TO CLASS", 210, ACCENT_DARK, ACCENT, 1)
local cafeBtn = makeButton(schoolButtons, "CAFETERIA", 142, PANEL_ROW, ACCENT, 2)
local commonsBtn = makeButton(schoolButtons, "COMMONS", 142, PANEL_ROW, ACCENT, 3)

makeToggle(schoolTab, 152, "Auto follow schedule (jump at every new block)", "autoFollow")

new("TextLabel", {
    Position = UDim2.fromOffset(2, 186),
    Size = UDim2.new(1, -4, 0, 16),
    BackgroundTransparency = 1,
    Font = Enum.Font.Code,
    Text = "ROOM TELEPORT",
    TextColor3 = MUTED,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
}, schoolTab)

local roomScroll = new("ScrollingFrame", {
    Position = UDim2.fromOffset(0, 204),
    Size = UDim2.new(1, 0, 0, 92),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    CanvasSize = UDim2.new(0, 0, 0, 0),
    ScrollBarThickness = 4,
    ScrollBarImageColor3 = ACCENT_DARK,
}, schoolTab)
new("UIGridLayout", {
    CellSize = UDim2.fromOffset(122, 20),
    CellPadding = UDim2.fromOffset(4, 4),
    SortOrder = Enum.SortOrder.LayoutOrder,
}, roomScroll)

local roomNames = {}
do
    local folder = schoolRoomsFolder()
    if folder then
        for _, c in ipairs(folder:GetChildren()) do
            if c:IsA("BasePart") then
                table.insert(roomNames, c.Name)
            end
        end
    end
    table.sort(roomNames)
end

for index, name in ipairs(roomNames) do
    local b = makeButton(roomScroll, name, 122, PANEL_ROW, ACCENT, index)
    b.Size = UDim2.fromOffset(122, 20)
    b.TextSize = 10
    b.MouseButton1Click:Connect(function()
        runNow(function()
            local part = roomPart(name)
            if not part then
                return "room " .. name .. " missing"
            end
            local ok, msg = teleportToRoom(part)
            return msg or (ok and ("at " .. name) or "teleport failed")
        end)
    end)
end
roomScroll.CanvasSize = UDim2.new(0, 0, 0, math.max(1, math.ceil(#roomNames / 4)) * 24)

-- safety --------------------------------------------------------------------

local safety = UI.tabFrames[5]
makeToggle(safety, 0, "Safe Mode: pause farming during school and curfew", "safeMode")
makeToggle(safety, 30, "Auto retreat home when curfew starts", "autoRetreat")

new("TextLabel", {
    Position = UDim2.fromOffset(2, 64),
    Size = UDim2.new(0, 200, 0, 18),
    BackgroundTransparency = 1,
    Font = Enum.Font.Code,
    Text = "CURRENT WINDOW",
    TextColor3 = MUTED,
    TextSize = 11,
    TextXAlignment = Enum.TextXAlignment.Left,
}, safety)

UI.phase = new("TextLabel", {
    Position = UDim2.fromOffset(2, 80),
    Size = UDim2.new(1, -4, 0, 26),
    BackgroundTransparency = 1,
    Font = Enum.Font.GothamBold,
    Text = "FREE",
    TextColor3 = ACCENT,
    TextSize = 18,
    TextXAlignment = Enum.TextXAlignment.Left,
}, safety)

UI.safeNote = new("TextLabel", {
    Position = UDim2.fromOffset(2, 108),
    Size = UDim2.new(1, -4, 0, 56),
    BackgroundTransparency = 1,
    Font = Enum.Font.Gotham,
    Text = "",
    TextColor3 = MUTED,
    TextSize = 11,
    TextWrapped = true,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top,
}, safety)

local safetyButtons = new("Frame", {
    Position = UDim2.fromOffset(0, 174),
    Size = UDim2.new(1, 0, 0, 30),
    BackgroundTransparency = 1,
}, safety)
new("UIListLayout", {
    FillDirection = Enum.FillDirection.Horizontal,
    Padding = UDim.new(0, 10),
    SortOrder = Enum.SortOrder.LayoutOrder,
    VerticalAlignment = Enum.VerticalAlignment.Center,
}, safetyButtons)
local homeBtn = makeButton(safetyButtons, "GO HOME", 168, PANEL_ROW, ACCENT, 1)
local stopBtn = makeButton(safetyButtons, "STOP ALL", 168, DANGER_DARK, DANGER, 2)

new("TextLabel", {
    Position = UDim2.fromOffset(2, 212),
    Size = UDim2.new(1, -4, 0, 70),
    BackgroundTransparency = 1,
    Font = Enum.Font.Gotham,
    Text = string.format(
        "School window %s-%s on school days. Curfew %s-%s. Safe Mode blocks auto cash, auto shifts and manual WORK during those windows. Auto retreat only moves you home during curfew; it leaves school hours alone so the game does not read it as skipping.",
        fmtClock(SCHOOL_START), fmtClock(SCHOOL_END), fmtClock(CURFEW), fmtClock(NIGHT_END)
    ),
    TextColor3 = MUTED,
    TextSize = 10,
    TextWrapped = true,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top,
}, safety)

-- refresh -------------------------------------------------------------------

local function refresh()
    local cash = getCash()
    UI.cash.Text = "$" .. tostring(cash)
    local diff = cash - State.startCash
    if diff >= 0 then
        UI.session.Text = "+$" .. tostring(diff)
    else
        UI.session.Text = "-$" .. tostring(math.abs(diff))
    end
    UI.shifts.Text = tostring(State.shiftsDone)

    local drops = 0
    local folder = workspace:FindFirstChild("CashDrops")
    if folder then
        for _, part in ipairs(folder:GetChildren()) do
            if part:IsA("BasePart") then
                drops = drops + 1
            end
        end
    end
    UI.drops.Text = tostring(drops)
    UI.action.Text = State.lastAction or "idle"

    local mins, school, curfew = clockInfo()
    State.phaseSchool = school
    State.phaseCurfew = curfew

    local phaseText = "FREE"
    local phaseColor = ACCENT
    if school then
        phaseText = "SCHOOL HOURS"
        phaseColor = WARN
    elseif curfew then
        phaseText = "CURFEW"
        phaseColor = DANGER
    end
    UI.phase.Text = phaseText
    UI.phase.TextColor3 = phaseColor

    local blocked = State.safeMode and (school or curfew)
    if blocked then
        local waitMinutes
        if school then
            waitMinutes = math.max(0, SCHOOL_END - mins)
        elseif mins >= CURFEW then
            waitMinutes = (1440 - mins) + NIGHT_END
        else
            waitMinutes = NIGHT_END - mins
        end
        local reason = school and "school hours" or "curfew"
        UI.safeNote.Text = string.format(
            "Safe Mode is holding automation: %s. Free window in about %s. Manual actions are blocked while this is on.",
            reason, fmtDuration(waitMinutes * 60)
        )
        UI.safeNote.TextColor3 = WARN
    else
        UI.safeNote.Text = State.safeMode
            and "Safe Mode armed. Auto cash and auto shifts will run while the clock is free."
            or "Safe Mode is OFF. Automation runs at all hours; the game can catch you during school or curfew."
        UI.safeNote.TextColor3 = State.safeMode and ACCENT or DANGER
    end

    local done, reset = questSnapshot()
    UI.questDone.Text = string.format("%d / %d", done, #QUEST_DEFS)
    UI.questReset.Text = reset

    local phase = questPhase()
    UI.questPhase.Text = PHASE_LABEL[phase] or phase

    UI.questAutoBtn.Text = State.autoQuests and "AUTO: ON" or "AUTO: OFF"
    UI.questAutoBtn.BackgroundColor3 = State.autoQuests and ACCENT_DARK or DANGER_DARK
    UI.questAutoBtn.TextColor3 = State.autoQuests and ACCENT or DANGER
    UI.questModeBtn.Text = "MODE: " .. tostring(State.questMode)

    local questDoneMap = questDoneTable()
    for _, row in ipairs(UI.questRows) do
        local isDone = type(questDoneMap) == "table" and questDoneMap[row.def.id] == true
        if isDone then
            row.state.Text = "DONE"
            row.state.TextColor3 = ACCENT
            row.id.TextColor3 = MUTED
        elseif row.def.when == "weekend" and phase ~= "weekend" then
            row.state.Text = "WEEKEND"
            row.state.TextColor3 = MUTED
            row.id.TextColor3 = MUTED
        elseif row.def.when == phase then
            row.state.Text = "OPEN"
            row.state.TextColor3 = WARN
            row.id.TextColor3 = WARN
        else
            row.state.Text = "$" .. tostring(row.def.pay)
            row.state.TextColor3 = MUTED
            row.id.TextColor3 = MUTED
        end
    end

    local block = blockInfo()
    local target, targetLabel = classTarget()
    if block then
        UI.period.Text = string.format("%s  %s-%s", tostring(block.name), fmtShort(tonumber(block.from) or 0), fmtShort(tonumber(block.to) or 0))
        local left = math.max(0, (tonumber(block.to) or mins) - mins)
        UI.blockLeft.Text = fmtDuration(left * 60)
    else
        UI.period.Text = "NO BLOCK"
        UI.blockLeft.Text = "--"
    end
    if target then
        UI.roomNow.Text = string.format("%s  (%s)", target.Name, tostring(targetLabel))
        UI.roomNow.TextColor3 = ACCENT
    else
        UI.roomNow.Text = tostring(targetLabel or "none")
        UI.roomNow.TextColor3 = MUTED
    end
    local _, _, rootNow = getChar()
    if target and rootNow then
        local dist = (target.Position - rootNow.Position).Magnitude
        if dist < 30 then
            UI.inRoom.Text = "IN CLASS"
            UI.inRoom.TextColor3 = ACCENT
        else
            UI.inRoom.Text = string.format("%d studs out", math.floor(dist))
            UI.inRoom.TextColor3 = WARN
        end
    else
        UI.inRoom.Text = rootNow and "no class now" or "no character"
        UI.inRoom.TextColor3 = MUTED
    end

    for _, row in ipairs(UI.jobRows) do
        local d = row.diner
        local open = dinerOpen(d)
        local cd = (State.shiftCooldown[d.name] or 0) - os.clock()
        local offered = d.serve and d.serve.Enabled and d.serve.ActionText == "Work a shift"
        if not open then
            row.status.Text = "CLOSED"
            row.status.TextColor3 = MUTED
            row.btn.Text = "--"
            row.btn.BackgroundColor3 = PANEL_DARK
            row.btn.TextColor3 = MUTED
        elseif not offered then
            row.status.Text = "BUSY"
            row.status.TextColor3 = WARN
            row.btn.Text = "--"
            row.btn.BackgroundColor3 = PANEL_DARK
            row.btn.TextColor3 = MUTED
        elseif cd > 0 then
            row.status.Text = tostring(math.ceil(cd)) .. "s cd"
            row.status.TextColor3 = WARN
            row.btn.Text = "WAIT"
            row.btn.BackgroundColor3 = WARN_DARK
            row.btn.TextColor3 = WARN
        else
            row.status.Text = "OPEN"
            row.status.TextColor3 = ACCENT
            row.btn.Text = "WORK"
            row.btn.BackgroundColor3 = ACCENT_DARK
            row.btn.TextColor3 = ACCENT
        end
    end

    for _, paint in pairs(toggles) do
        paint()
    end

    if State.notice and os.clock() - State.noticeAt < 4 then
        UI.notice.Text = State.notice
        UI.notice.TextColor3 = ACCENT
    else
        UI.notice.Text = "geekbound farm bench // safe mode watches the clock"
        UI.notice.TextColor3 = MUTED
    end
end

-- actions -------------------------------------------------------------------

local function guard(label, fn)
    task.spawn(function()
        if State.busy then
            setNotice("busy: " .. tostring(State.lastAction))
            return
        end
        local _, school, curfew = clockInfo()
        if State.safeMode and (school or curfew) then
            setNotice("safe mode: " .. (school and "school hours" or "curfew"))
            return
        end
        State.busy = true
        local ok, msg = pcall(fn)
        State.busy = false
        if not ok then
            setNotice("error: " .. tostring(msg))
            setAction("error: " .. tostring(msg))
        else
            setNotice(tostring(msg or label))
            setAction(tostring(msg or label))
        end
        refresh()
    end)
end

runNow = function(fn)
    task.spawn(function()
        if State.busy then
            setNotice("busy: " .. tostring(State.lastAction))
            return
        end
        State.busy = true
        local ok, msg = pcall(fn)
        State.busy = false
        if ok then
            setNotice(tostring(msg or "done"))
            setAction(tostring(msg or "done"))
        else
            setNotice("error: " .. tostring(msg))
            setAction("error: " .. tostring(msg))
        end
        refresh()
    end)
end

collectBtn.MouseButton1Click:Connect(function()
    guard("collect", function()
        local ok, msg = collectCash()
        if ok then
            return msg
        end
        return msg or "no drops"
    end)
end)

workBtn.MouseButton1Click:Connect(function()
    guard("work", function()
        local _, _, root = getChar()
        if not root then
            return "no character"
        end
        local best, bestDist
        for _, d in ipairs(State.diners) do
            if dinerOpen(d) and d.serve and d.serve.Enabled and d.serve.ActionText == "Work a shift" then
                local part = d.serve.Parent
                if part and part:IsA("BasePart") then
                    local dist = (part.Position - root.Position).Magnitude
                    if not bestDist or dist < bestDist then
                        best, bestDist = d, dist
                    end
                end
            end
        end
        if not best then
            return "no open diner"
        end
        local ok, msg = workShift(best)
        if ok then
            State.shiftsDone = State.shiftsDone + 1
        else
            State.shiftCooldown[best.name] = os.clock() + 15
        end
        return msg
    end)
end)

panicBtn.MouseButton1Click:Connect(function()
    State.autoCash = false
    State.autoShift = false
    State.manualDiner = nil
    setAction("PANIC STOP")
    setNotice("automation stopped")
    for _, paint in pairs(toggles) do
        paint()
    end
    refresh()
end)

homeBtn.MouseButton1Click:Connect(function()
    if goHome() then
        setAction("went home")
        setNotice("teleported to your front door")
    else
        setNotice("home door not found")
    end
    refresh()
end)

stopBtn.MouseButton1Click:Connect(function()
    State.autoCash = false
    State.autoShift = false
    State.manualDiner = nil
    setAction("STOP ALL")
    setNotice("all automation stopped")
    for _, paint in pairs(toggles) do
        paint()
    end
    refresh()
end)

UI.questAutoBtn.MouseButton1Click:Connect(function()
    State.autoQuests = not State.autoQuests
    setNotice(State.autoQuests and "auto quests on" or "auto quests off")
    refresh()
end)

UI.questModeBtn.MouseButton1Click:Connect(function()
    State.questMode = State.questMode == "ALL" and "PHASE" or "ALL"
    setNotice("quest mode: " .. tostring(State.questMode))
    refresh()
end)

UI.questRunBtn.MouseButton1Click:Connect(function()
    runNow(function()
        local paid, failed = runQuestBatch()
        return string.format("quests: %d paid, %d failed", paid, failed)
    end)
end)

goClassBtn.MouseButton1Click:Connect(function()
    runNow(function()
        local target, label = classTarget()
        if not target then
            return tostring(label or "no class now")
        end
        local ok, msg = teleportToRoom(target)
        if not ok then
            return msg
        end
        return "class: " .. target.Name .. " (" .. tostring(label) .. ")"
    end)
end)

for _, entry in ipairs({ { button = cafeBtn, room = "Cafeteria" }, { button = commonsBtn, room = "Commons" } }) do
    entry.button.MouseButton1Click:Connect(function()
        runNow(function()
            local part = roomPart(entry.room)
            if not part then
                return "room " .. entry.room .. " missing"
            end
            local ok, msg = teleportToRoom(part)
            return ok and ("at " .. entry.room) or msg
        end)
    end)
end

for _, row in ipairs(UI.jobRows) do
    row.btn.MouseButton1Click:Connect(function()
        if State.busy then
            setNotice("busy: " .. tostring(State.lastAction))
            return
        end
        local _, school, curfew = clockInfo()
        if State.safeMode and (school or curfew) then
            setNotice("safe mode: " .. (school and "school hours" or "curfew"))
            return
        end
        State.manualDiner = row.diner.name
        setNotice("queued shift at " .. row.diner.title)
        refresh()
    end)
end

closeBtn.MouseButton1Click:Connect(function()
    root.Visible = false
    reopen.Visible = true
end)

reopen.MouseButton1Click:Connect(function()
    root.Visible = true
    reopen.Visible = false
end)

do
    local dragging = false
    local dragStart
    local startPos

    header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = root.Position
        end
    end)

    UserInputService.InputChanged:Connect(function(input)
        if not dragging then
            return
        end
        if input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch then
            local delta = input.Position - dragStart
            root.Position = UDim2.new(
                startPos.X.Scale,
                startPos.X.Offset + delta.X,
                startPos.Y.Scale,
                startPos.Y.Offset + delta.Y
            )
        end
    end)

    UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end)
end

-- automation loop -----------------------------------------------------------

local function pickDiner()
    local _, _, root = getChar()
    if not root then
        return nil
    end
    local best, bestDist
    for _, d in ipairs(State.diners) do
        if d.model.Parent and dinerOpen(d)
            and os.clock() >= (State.shiftCooldown[d.name] or 0)
            and d.serve and d.serve.Enabled and d.serve.ActionText == "Work a shift" then
            local part = d.serve.Parent
            if part and part:IsA("BasePart") then
                local dist = (part.Position - root.Position).Magnitude
                if not bestDist or dist < bestDist then
                    best, bestDist = d, dist
                end
            end
        end
    end
    return best
end

local function automationStep()
    if State.busy then
        return
    end

    local mins, school, curfew = clockInfo()

    if State.autoFollow then
        local b = blockInfo()
        if b and (b.class or b.nextClass or b.lunch) then
            local key = tostring(b.name) .. ":" .. tostring(b.from)
            if key ~= State.followKey then
                State.followKey = key
                local target = classTarget()
                if target then
                    local ok, msg = teleportToRoom(target)
                    if ok then
                        setAction("follow: " .. tostring(msg))
                        refresh()
                    end
                end
            end
        end
    end

    if State.autoQuests and os.clock() >= (State.questNext or 0) then
        State.questNext = os.clock() + QUEST_TICK
        State.busy = true
        local ok, msg = runNextQuest()
        State.busy = false
        if ok or msg ~= "quests clear" then
            setAction(tostring(msg))
        end
        refresh()
    end

    if State.safeMode and (school or curfew) then
        if curfew and State.autoRetreat and os.clock() - State.lastRetreat > 45 then
            local door = homeDoor()
            local _, _, root = getChar()
            if door and root and (root.Position - door.Position).Magnitude > 40 then
                State.lastRetreat = os.clock()
                root.CFrame = CFrame.new(door.Position + Vector3.new(0, 2.2, 0))
                setAction("retreat: home for curfew")
            end
        end
        return
    end

    if State.manualDiner then
        local name = State.manualDiner
        State.manualDiner = nil
        local d = findDiner(name)
        if d then
            State.busy = true
            local ok, msg = workShift(d)
            State.busy = false
            if ok then
                State.shiftsDone = State.shiftsDone + 1
                setAction(msg)
            else
                State.shiftCooldown[d.name] = os.clock() + 15
                setAction(msg)
            end
            refresh()
        end
        return
    end

    if State.autoShift then
        local d = pickDiner()
        if d then
            State.busy = true
            local ok, msg = workShift(d)
            State.busy = false
            if ok then
                State.shiftsDone = State.shiftsDone + 1
                State.shiftCooldown[d.name] = os.clock() + SHIFT_COOLDOWN
                setAction(msg)
            else
                State.shiftCooldown[d.name] = os.clock() + 20
                setAction(msg)
            end
            refresh()
            return
        end
    end

    if State.autoCash then
        local ok, msg = collectCash()
        if ok then
            setAction(msg)
            refresh()
        end
    end
end

task.spawn(function()
    while State.alive do
        local ok, err = pcall(automationStep)
        if not ok then
            setAction("error: " .. tostring(err))
        end
        task.wait(TICK)
    end
end)

task.spawn(function()
    while State.alive do
        task.wait(0.25)
        local ok, err = pcall(refresh)
        if not ok then
            setAction("ui error: " .. tostring(err))
        end
    end
end)

refresh()

local function destroy()
    if not State.alive then
        return
    end
    State.alive = false
    pcall(function() gui:Destroy() end)
    if env[KEY] then
        env[KEY] = nil
    end
end

env[KEY] = {
    destroy = destroy,
    state = State,
    ui = UI,
    collectCash = collectCash,
    workShift = workShift,
    goHome = goHome,
    teleportToRoom = teleportToRoom,
    classTarget = classTarget,
    roomPart = roomPart,
    questPhase = questPhase,
    runQuestBatch = runQuestBatch,
    runNextQuest = runNextQuest,
    quests = QUEST_DEFS,
}

setAction("idle")
setNotice("bench ready // safe mode is on")
refresh()
