-- auto-money-getter.luau
-- The Wild West - bank gold / money / doors / vendor / TNT automation.
-- Movement rides PlayerModule.moveFunction, the same input path Roblox replicates.
-- Gameplay mutations ride the game's own ObjectAction protocol and native item methods.
-- State packets are sanitized in the game's own ReplicatedState applier.
-- No synthetic damage tables, no invented remotes, no guessed payloads.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local UserInputService = game:GetService("UserInputService")
local Players = game:GetService("Players")
local PathfindingService = game:GetService("PathfindingService")

local Global = require(ReplicatedStorage.SharedModules.Global) :: any
local ActionTypes = require(ReplicatedStorage.SharedModules.Data.ObjectActionTypes) :: any

local G = getgenv or function() return _G end
local env = G()
local KEY = "AutoMoneyGetter"

if env[KEY] and env[KEY].alive then
    pcall(function() env[KEY]:cleanup() end)
end
env[KEY] = nil

local log; local aliveWait; local tick
local installMover; local restoreMover; local moveTo
local installSurvivability; local restoreSurvivability; local forceSurvivalState
local setNoclip; local applyNoclip

local MOVER = {
    control = nil,
    original = nil,
    path = nil,
    index = 1,
    destination = nil,
    stopDistance = 4,
    lastJump = 0,
}

local FORCED_STATE = {
    Health = 100,
    Dead = false,
    GodMode = true,
    Ragdolled = false,
    TiedUp = false,
}

local SURVIVAL = {
    enabled = true,
    installed = false,
    env = nil,
    original = nil,
    previous = nil,
    packets = 0,
    forced = 0,
}

local NOCLIP = {
    enabled = false,
    model = nil,
    parts = {},
    connection = nil,
    heartbeat = nil,
    targetY = nil,
}

local STATE = {
    alive = true,
    running = true,
    threads = {},
    uiThreads = {},
    connections = {},
    window = nil,
    toggle = nil,
    survivalToggle = nil,
    noclipToggle = nil,
    noclip = NOCLIP,
    mover = MOVER,
    status = nil,
    windui = nil,
    activationId = 0,
    lastAction = 0,
    lastLoot = {},
    lastDoor = {},
    lastTNT = 0,
    lastTarget = "idle",
    lastResult = "starting",
    activePrompts = 0,
}

local function stopThreads()
    for _, thread in ipairs(STATE.threads) do
        pcall(task.cancel, thread)
    end
    table.clear(STATE.threads)
end

function STATE:notify(title, content)
    if not self.windui then return end
    pcall(function()
        self.windui:Notify({
            Title = title,
            Content = content,
            Duration = 3,
            Icon = "info",
        })
    end)
end

function STATE:start()
    if not self.alive or self.running then return end
    self.running = true
    self.lastResult = "resumed"
    stopThreads()
    installMover()
    table.insert(self.threads, task.spawn(function()
        while self.alive and self.running do
            local ok, err = pcall(tick)
            if not ok then self.lastResult = "error: " .. tostring(err) end
            if not aliveWait(0.25) then break end
        end
    end))
    self:notify("Auto Money Getter", "Enabled")
    log("running")
end

function STATE:stop()
    if not self.alive or not self.running then return end
    self.running = false
    stopThreads()
    restoreMover()
    self.lastResult = "stopped"
    self:notify("Auto Money Getter", "Disabled")
    log("stopped")
end

function STATE:cleanup()
    if not self.alive then return end
    self.running = false
    self.alive = false
    stopThreads()
    for _, thread in ipairs(self.uiThreads) do
        pcall(task.cancel, thread)
    end
    table.clear(self.uiThreads)
    for _, conn in ipairs(self.connections) do
        pcall(function() conn:Disconnect() end)
    end
    table.clear(self.connections)
    setNoclip(false)
    restoreSurvivability()
    restoreMover()
    if self.window then pcall(function() self.window:Destroy() end) end
    self.window = nil
    self.toggle = nil
    self.survivalToggle = nil
    self.noclipToggle = nil
    self.status = nil
    self.windui = nil
    if env[KEY] == self then env[KEY] = nil end
    print("[auto-money] stopped")
end

env[KEY] = STATE

log = function(message)
    print("[auto-money] " .. tostring(message))
end

aliveWait = function(seconds)
    local left = math.max(0, seconds or 0)
    while left > 0 and STATE.alive and STATE.running do
        local step = math.min(0.05, left)
        task.wait(step)
        left -= step
    end
    return STATE.alive and STATE.running
end

local function signalState(state, key)
    pcall(function() state.StateChanged:Fire(key) end)
    local signal = state.StateChangedSignals and state.StateChangedSignals[key]
    if signal then pcall(function() signal:Fire() end) end
end

local function revertSurvivalState()
    local state = Global.ReplicatedState
    if not state or not SURVIVAL.previous then return end
    for key, value in pairs(SURVIVAL.previous) do
        if state.State[key] ~= value then
            state.State[key] = value
            signalState(state, key)
        end
    end
end

forceSurvivalState = function()
    if not SURVIVAL.enabled then return end
    local state = Global.ReplicatedState
    if not state or not state.State then return end
    for key, value in pairs(FORCED_STATE) do
        if state.State[key] ~= value then
            state.State[key] = value
            signalState(state, key)
        end
    end
end

installSurvivability = function()
    if SURVIVAL.installed then return true end
    local state = Global.ReplicatedState
    if not state or typeof(state.LocalSetState) ~= "function" then
        STATE.lastResult = "replicated state unavailable"
        return false
    end

    local getEnv = getfenv or (debug and debug.getfenv)
    local env = type(getEnv) == "function" and getEnv(state.LocalSetState) or nil
    if type(env) ~= "table" or typeof(env.ApplyChanges) ~= "function" then
        STATE.lastResult = "state applier unavailable"
        return false
    end

    SURVIVAL.env = env
    SURVIVAL.original = env.ApplyChanges
    SURVIVAL.previous = {}
    for key in pairs(FORCED_STATE) do
        SURVIVAL.previous[key] = state.State[key]
    end
    SURVIVAL.installed = true

    env.ApplyChanges = function(target, changes, count)
        if SURVIVAL.enabled and target == state
            and type(changes) == "table" and type(count) == "number" then
            for index = 1, count * 3, 3 do
                if changes[index] == 1 then
                    local key = changes[index + 1]
                    local value = FORCED_STATE[key]
                    if value ~= nil then
                        SURVIVAL.packets += 1
                        if changes[index + 2] ~= value then
                            changes[index + 2] = value
                            SURVIVAL.forced += 1
                        end
                    end
                end
            end
        end

        local ok, err = pcall(SURVIVAL.original, target, changes, count)
        if not ok then warn("[auto-money] state applier error: " .. tostring(err)) end
        if SURVIVAL.enabled and target == state then forceSurvivalState() end
    end

    forceSurvivalState()
    return true
end

restoreSurvivability = function()
    if not SURVIVAL.installed then return end
    if SURVIVAL.env and SURVIVAL.original then
        SURVIVAL.env.ApplyChanges = SURVIVAL.original
    end
    SURVIVAL.installed = false
    SURVIVAL.env = nil
    SURVIVAL.original = nil
    revertSurvivalState()
    SURVIVAL.previous = nil
end

applyNoclip = function(part)
    if not NOCLIP.enabled or not part or not part:IsA("BasePart") then return end
    if NOCLIP.parts[part] == nil then
        NOCLIP.parts[part] = part.CanCollide
    end
    pcall(function() part.CanCollide = false end)
end

local function stopNoclipDriver()
    if not NOCLIP.heartbeat then return end
    pcall(function() NOCLIP.heartbeat:Disconnect() end)
    NOCLIP.heartbeat = nil
end

local function startNoclipDriver()
    if NOCLIP.heartbeat or not NOCLIP.enabled then return end
    local character = Global.PlayerCharacter
    if not character or not character.RootPart then return end
    NOCLIP.heartbeat = Global:BindToHeartbeat(
        "AutoMoney Noclip",
        9000000001,
        function(delta)
            if not STATE.alive or not NOCLIP.enabled then return end
            local root = Global.PlayerCharacter and Global.PlayerCharacter.RootPart
            local targetY = NOCLIP.targetY
            if not root or not targetY then return end
            local deltaY = targetY - root.Position.Y
            if math.abs(deltaY) <= 0.05 then return end
            local step = math.min(
                math.abs(deltaY),
                40 * math.clamp(tonumber(delta) or 0.016, 0, 0.05)
            )
            local position = Vector3.new(
                root.Position.X,
                root.Position.Y + (deltaY > 0 and step or -step),
                root.Position.Z
            )
            local rotation = root.CFrame - root.CFrame.Position
            pcall(function()
                root.CFrame = CFrame.new(position) * rotation
            end)
        end
    )
end

setNoclip = function(enabled)
    enabled = enabled == true
    if NOCLIP.enabled == enabled and (not enabled or NOCLIP.connection) then return end

    if NOCLIP.connection then
        pcall(function() NOCLIP.connection:Disconnect() end)
        NOCLIP.connection = nil
    end
    stopNoclipDriver()

    if not enabled then
        for part, collide in pairs(NOCLIP.parts) do
            pcall(function()
                if part and part.Parent then part.CanCollide = collide end
            end)
        end
        table.clear(NOCLIP.parts)
        NOCLIP.model = nil
        NOCLIP.targetY = nil
        NOCLIP.enabled = false
        return
    end

    local character = Global.PlayerCharacter
    local model = character and (character.Model
        or (character.RootPart and character.RootPart.Parent))
    if not model then
        NOCLIP.enabled = true
        NOCLIP.targetY = character and character.RootPart
            and character.RootPart.Position.Y or nil
        startNoclipDriver()
        return
    end

    NOCLIP.enabled = true
    NOCLIP.targetY = character.RootPart and character.RootPart.Position.Y or nil
    NOCLIP.model = model
    for _, part in ipairs(model:GetDescendants()) do
        applyNoclip(part)
    end
    NOCLIP.connection = model.DescendantAdded:Connect(function(part)
        applyNoclip(part)
    end)
    startNoclipDriver()
end

local function refreshNoclip()
    if not NOCLIP.enabled then return end
    local character = Global.PlayerCharacter
    local model = character and (character.Model
        or (character.RootPart and character.RootPart.Parent))
    if not model or model == NOCLIP.model then return end
    setNoclip(false)
    setNoclip(true)
end

local LOOT_NAMES = {
    RobBankGold = true,
    RobBankMoney = true,
    HighTierSafeRobbed = true,
}

local DOOR_NAMES = {
    KickDoor = true,
    CivKickDoor = true,
    BankDoorUnlock = true,
}

local KICK_NAMES = {
    KickDoor = true,
    CivKickDoor = true,
}

local SELL_NAMES = {
    GeneralShop = true,
    GunShop = true,
    SneakyShaneShop = true,
    ManorGeneralShop = true,
    BlackMarketShop = true,
    FortHenryShop = true,
    FortSpencerShop = true,
    FortHighlandsShop = true,
    SellAllLoot = true,
}

local function slotFor(actionType)
    if SELL_NAMES[actionType] then return "Secondary" end
    return "Primary"
end

-- OnControlLost writes u297 into Human.WalkSpeed. Index 3 is that value on
-- this place version; the character module decompiles to upvalues u288/u295/u297.
local function restoreSpeedState(value)
    local character = Global.PlayerCharacter
    if not character or typeof(character.OnControlLost) ~= "function" then return end
    pcall(function() debug.setupvalue(character.OnControlLost, 3, value) end)
end

installMover = function()
    if MOVER.original then return true end
    local ok, control = pcall(function()
        return require(Players.LocalPlayer.PlayerScripts.PlayerModule.ControlModule)
    end)
    if not ok or type(control) ~= "table" or typeof(control.moveFunction) ~= "function" then
        STATE.lastResult = "control module unavailable"
        return false
    end

    MOVER.control = control
    MOVER.original = control.moveFunction
    restoreSpeedState(12)

    control.moveFunction = function(player, vector, cameraRelative)
        if not STATE.alive or not STATE.running then
            return MOVER.original(player, Vector3.new(), false)
        end
        local character = Global.PlayerCharacter
        local root = character and character.RootPart
        local human = character and character.Human
        if not root or not human or not MOVER.path then
            return MOVER.original(player, Vector3.new(), false)
        end

        local waypoint = MOVER.path[MOVER.index]
        if not waypoint then
            return MOVER.original(player, Vector3.new(), false)
        end

        local delta = Vector3.new(
            waypoint.Position.X - root.Position.X,
            0,
            waypoint.Position.Z - root.Position.Z
        )
        if delta.Magnitude < 2.5 then
            MOVER.index += 1
            return MOVER.original(player, Vector3.new(), false)
        end

        human.WalkSpeed = 24
        if waypoint.Action == Enum.PathWaypointAction.Jump
            and os.clock() - MOVER.lastJump > 0.4 then
            MOVER.lastJump = os.clock()
            human.Jump = true
            task.defer(function()
                if human then human.Jump = false end
            end)
        end
        return MOVER.original(player, delta.Unit, false)
    end

    log("native mover installed")
    return true
end

restoreMover = function()
    if MOVER.control and MOVER.original then
        pcall(function() MOVER.control.moveFunction = MOVER.original end)
    end
    MOVER.control = nil
    MOVER.original = nil
    MOVER.path = nil
    MOVER.destination = nil
    restoreSpeedState(12)
    local human = Global.PlayerCharacter and Global.PlayerCharacter.Human
    if human then pcall(function() human.WalkSpeed = 12 end) end
end

moveTo = function(destination, stopDistance)
    if not STATE.alive or not STATE.running then return false end
    local character = Global.PlayerCharacter
    local root = character and character.RootPart
    if not root or not destination then return false end
    if not installMover() then return false end

    local waypoints
    if NOCLIP.enabled then
        waypoints = {{
            Position = destination,
            Action = Enum.PathWaypointAction.Walk,
        }}
    else
        local path = PathfindingService:CreatePath({
            AgentRadius = 2,
            AgentHeight = 5,
            AgentCanJump = true,
        })
        local computed, err = pcall(function()
            path:ComputeAsync(root.Position, destination)
        end)
        if not computed or path.Status ~= Enum.PathStatus.Success then
            STATE.lastResult = "path failed: " .. tostring(path.Status or err)
            return false
        end
        waypoints = path:GetWaypoints()
    end

    if #waypoints < 1 then return false end

    MOVER.path = waypoints
    MOVER.index = NOCLIP.enabled and 1 or 2
    MOVER.destination = destination
    MOVER.stopDistance = math.max(2.5, stopDistance or 4)
    if NOCLIP.enabled then NOCLIP.targetY = destination.Y end
    STATE.lastTarget = NOCLIP.enabled and "walking noclip-line" or "walking nid-path"

    local deadline = os.clock() + 45
    while STATE.alive and STATE.running and os.clock() < deadline do
        local currentRoot = character.RootPart
        if not currentRoot then break end
        if (currentRoot.Position - destination).Magnitude <= MOVER.stopDistance then
            MOVER.path = nil
            MOVER.destination = nil
            return true
        end
        if (character.Human and character.Human.WalkSpeed or 0) < 8 then
            restoreSpeedState(12)
        end
        if not aliveWait(0.05) then break end
    end

    MOVER.path = nil
    MOVER.destination = nil
    STATE.lastResult = "walk timeout"
    return false
end

local function resolveAdornee(prompt)
    local adornee = prompt.Adornee
    if adornee and (adornee:IsA("BasePart") or adornee:IsA("Attachment")) then
        return adornee
    end
    local current = prompt.Parent
    for _ = 1, 6 do
        if not current then break end
        if current:IsA("BasePart") or current:IsA("Attachment") then
            return current
        end
        current = current.Parent
    end
    return prompt
end

local function worldPosition(instance)
    if not instance then return nil end
    if instance:IsA("BasePart") then return instance.Position end
    if instance:IsA("Attachment") then return instance.WorldPosition end
    local ok, pivot = pcall(function() return instance:GetPivot() end)
    if ok and pivot then return pivot.Position end
    return nil
end

local function scanPrompts(filter)
    local results = {}
    local tagged = CollectionService:GetTagged("ObjectActionGroup")
    local cap = math.min(#tagged, 4096)
    for index = 1, cap do
        local prompt = tagged[index]
        if prompt and prompt.Parent then
            local actionType = prompt.Name
            local slot = slotFor(actionType)
            local definition = ActionTypes[actionType]
            local actionInfo = definition and definition[slot]
            local networkId = prompt:GetAttribute("NetworkId")
            if actionInfo and type(networkId) == "number" then
                local disabled = prompt:GetAttribute("Disabled") == true
                    or prompt:GetAttribute(actionType .. "Disabled") == true
                if not disabled then
                    local adornee = resolveAdornee(prompt)
                    local info = {
                        prompt = prompt,
                        actionType = actionType,
                        slot = slot,
                        actionInfo = actionInfo,
                        definition = definition,
                        networkId = networkId,
                        adornee = adornee,
                        pos = worldPosition(adornee),
                        displayDistance = tonumber(prompt:GetAttribute("DisplayDistance")) or 6,
                    }
                    if info.pos and (not filter or filter(info)) then
                        table.insert(results, info)
                    end
                end
            end
        end
    end
    STATE.activePrompts = #results
    return results
end

local function nearest(list)
    local root = Global.PlayerCharacter and Global.PlayerCharacter.RootPart
    local best, bestDistance = nil, math.huge
    for _, info in ipairs(list) do
        if not root then return info end
        local distance = (root.Position - info.pos).Magnitude
        if distance < bestDistance then
            best, bestDistance = info, distance
        end
    end
    return best
end

local function approach(info)
    if not info or not info.pos then return false end
    local root = Global.PlayerCharacter and Global.PlayerCharacter.RootPart
    if not root then return false end
    local stopDistance = math.max(3, info.displayDistance * 0.65)
    if (root.Position - info.pos).Magnitude <= stopDistance then return true end
    return moveTo(info.pos, stopDistance)
end

local function performAction(info)
    if not STATE.alive or not STATE.running then return false end
    local definition = info.definition or ActionTypes[info.actionType]
    local actionInfo = info.actionInfo
    local objectAction = {
        Adornee = info.adornee,
        Instance = info.adornee,
        NetworkId = info.networkId,
        Disabled = false,
        Active = true,
        ObjectActions = definition or {},
    }

    if definition and typeof(definition.ShowCondition) == "function" then
        local ok, allowed = pcall(definition.ShowCondition, objectAction)
        if not ok or allowed == false then return false end
    end

    if typeof(actionInfo.OnStart) == "function" then
        local ok, proceed = pcall(actionInfo.OnStart, objectAction)
        if not ok then
            STATE.lastResult = "OnStart failed: " .. info.actionType
            return false
        end
        if proceed == false then return false end
    end

    if actionInfo.NetworkEvent and info.networkId then
        STATE.activationId += 1
        local activationId = STATE.activationId
        local startTime = Global.SyncedTime:GetTime()
        pcall(function()
            Global.Network:FireServer(
                "ObjectActionStarted",
                info.networkId,
                info.slot,
                startTime,
                activationId
            )
        end)
        STATE.lastTarget = info.actionType .. " nid=" .. info.networkId
        STATE.lastAction = os.clock()
        STATE.lastResult = "started " .. info.actionType

        local duration = math.max(0, tonumber(actionInfo.Duration) or 0)
        if not aliveWait(duration) then
            pcall(function()
                Global.Network:FireServer(
                    "ObjectActionCancelled",
                    activationId,
                    Global.SyncedTime:GetTime()
                )
            end)
            STATE.lastResult = "cancelled " .. info.actionType
            return false
        end

        if typeof(actionInfo.OnFinish) == "function" then
            pcall(actionInfo.OnFinish, objectAction)
        end
        pcall(function()
            Global.Network:FireServer(
                "ObjectActionFinished",
                activationId,
                Global.SyncedTime:GetTime()
            )
        end)
        STATE.lastResult = "finished " .. info.actionType
        if typeof(actionInfo.OnEnd) == "function" then
            task.spawn(function() pcall(actionInfo.OnEnd, objectAction, true) end)
        end
    else
        if not aliveWait(0.12) then return false end
        if typeof(actionInfo.OnFinish) == "function" then
            pcall(actionInfo.OnFinish, objectAction)
        end
        if typeof(actionInfo.OnEnd) == "function" then
            task.spawn(function() pcall(actionInfo.OnEnd, objectAction, true) end)
        end
        STATE.lastResult = "finished " .. info.actionType
    end

    return true
end

local function countItem(itemType)
    local playerData = Global.PlayerData
    if not playerData or typeof(playerData.GetNumItemsOfType) ~= "function" then
        return 0
    end
    local ok, count = pcall(function() return playerData:GetNumItemsOfType(itemType) end)
    return ok and tonumber(count) or 0
end

local function hasSellableLoot()
    local playerData = Global.PlayerData
    local inventory = playerData and playerData.InventoryContainer
    if not inventory then return false end
    for _, item in pairs(inventory.Items or {}) do
        local data = Global.SharedData.PlayerItems[item.Type]
        if data and data.IsLoot then return true end
    end
    return false
end

local function findInventoryItem(itemType)
    local inventory = Global.PlayerData and Global.PlayerData.InventoryContainer
    if not inventory then return nil end
    for _, item in pairs(inventory.Items or {}) do
        if item.Type == itemType then return item end
    end
    return nil
end

local function getVaultTarget()
    for _, vault in ipairs(CollectionService:GetTagged("BankVault")) do
        if vault:GetAttribute("Open") ~= true then
            local vaultDoor = vault:FindFirstChild("VaultDoor")
            local wheel = vaultDoor and vaultDoor:FindFirstChild("Wheel")
            local position = worldPosition(wheel or vaultDoor or vault)
            if position then return position end
        end
    end
    return nil
end

local function placeItemNative(itemType, aimPoint)
    local item = findInventoryItem(itemType)
    if not item then return false end
    pcall(function() Global.PlayerCharacter:EquipItem(item) end)
    if not aliveWait(0.35) then return false end

    local liveItem = nil
    if typeof(Global.PlayerCharacter.GetEquippedItem) == "function" then
        local ok, equipped = pcall(function() return Global.PlayerCharacter:GetEquippedItem() end)
        liveItem = ok and equipped or nil
    end
    if not liveItem or not liveItem.ItemData or liveItem.ItemData.Type ~= itemType then
        return false
    end

    pcall(function() Global.PlaceItem:StopPlacingItem() end)
    pcall(function() liveItem:NetworkActivate("PlaceItemStart", aimPoint) end)
    if not aliveWait(0.7) then return false end
    pcall(function() liveItem:NetworkActivate("PlaceItem") end)
    pcall(function() Global.PlayerCharacter:EquipItem(nil) end)
    return true
end

local function tryTNT()
    local playerData = Global.PlayerData
    if not playerData then return false end
    if countItem("TNTCharge") <= 0 or countItem("Detonator") <= 0 then return false end

    local now = os.clock()
    if now - STATE.lastTNT < 12 then return false end
    local vault = getVaultTarget()
    if not vault then return false end
    if not moveTo(vault, 6) then return false end
    STATE.lastTNT = now

    local aim = vault + Vector3.new(0, 0.5, 0)
    if not placeItemNative("TNTCharge", aim) then return false end
    if not aliveWait(0.5) then return false end
    if not placeItemNative("Detonator", aim + Vector3.new(0, 0.2, 0)) then return false end
    if not aliveWait(0.4) then return false end

    local detonatorPrompt = nearest(scanPrompts(function(info)
        return info.actionType == "Detonator"
    end))
    if detonatorPrompt and approach(detonatorPrompt) then
        return performAction(detonatorPrompt)
    end

    STATE.lastResult = "TNT waiting for Detonator prompt"
    return false
end

local function bankIsOpen()
    local ok, value = pcall(function()
        return Global.ReplicatedState.State.BankOpen == true
    end)
    return ok and value
end

tick = function()
    if not STATE.alive or not STATE.running then return end
    local character = Global.PlayerCharacter
    if not character or not character.RootPart then return end
    if character.IsDead then
        aliveWait(1)
        return
    end
    if (character.Human and character.Human.WalkSpeed or 0) < 8 then
        restoreSpeedState(12)
    end

    if not bankIsOpen() then
        local opens = scanPrompts(function(info)
            return info.actionType == "OpenBank"
        end)
        local target = nearest(opens)
        if target then
            if approach(target) then
                performAction(target)
            end
            return
        end
    end

    if bankIsOpen() then
        local loot = scanPrompts(function(info)
            return LOOT_NAMES[info.actionType] == true
        end)
        local lootNow = os.clock()
        local available = {}
        for _, info in ipairs(loot) do
            if lootNow - (STATE.lastLoot[info.networkId] or 0) > 3 then
                table.insert(available, info)
            end
        end
        local target = nearest(available)
        if target then
            if approach(target) then
                STATE.lastLoot[target.networkId] = lootNow
                performAction(target)
            end
            return
        end
    end

    local doors = scanPrompts(function(info)
        return DOOR_NAMES[info.actionType] == true
    end)
    local now = os.clock()
    for _, door in ipairs(doors) do
        if now - (STATE.lastDoor[door.networkId] or 0) > 2.5 then
            if door.actionType == "BankDoorUnlock" then
                local equipped = nil
                if typeof(character.GetEquippedItem) == "function" then
                    local ok, item = pcall(function() return character:GetEquippedItem() end)
                    equipped = ok and item or nil
                end
                if not equipped or equipped.Name ~= "BankKeys" then continue end
            end
            if approach(door) then
                STATE.lastDoor[door.networkId] = now
                if KICK_NAMES[door.actionType] then
                    local doorModel = door.adornee and door.adornee.Parent
                    local nativeDoor = Global.ClientDoors
                        and typeof(Global.ClientDoors.GetDoor) == "function"
                        and Global.ClientDoors:GetDoor(doorModel)
                    if nativeDoor then
                        pcall(function() character:KickDoor(nativeDoor) end)
                        STATE.lastResult = "kicked door " .. door.networkId
                    else
                        performAction(door)
                    end
                else
                    performAction(door)
                end
                return
            end
        end
    end

    if hasSellableLoot() then
        local shops = scanPrompts(function(info)
            return SELL_NAMES[info.actionType] == true and info.slot == "Secondary"
        end)
        local shop = nearest(shops)
        if shop then
            if approach(shop) then performAction(shop) end
            return
        end
    end

    STATE.lastTarget = "idle"
    tryTNT()
end

local function buildMenu()
    local ok, result = pcall(function()
        return loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()
    end)
    if not ok or type(result) ~= "table" then
        log("WindUI load failed: " .. tostring(result))
        return
    end

    local WindUI = result
    STATE.windui = WindUI

    local window = WindUI:CreateWindow({
        Title = "Wild West - Money Getter",
        Icon = "banknote",
        Author = "native movement + action protocol",
        Folder = "AutoMoneyGetter",
        Size = UDim2.fromOffset(440, 320),
        Theme = "Dark",
        Resizable = false,
        SideBarWidth = 150,
        ToggleKey = Enum.KeyCode.RightShift,
    })
    STATE.window = window

    local tab = window:Tab({
        Title = "Bank Farm",
        Icon = "coins",
    })

    STATE.toggle = tab:Toggle({
        Title = "Auto Money Getter",
        Desc = "Rob banks, kick doors, sell loot, use TNT",
        Icon = "power",
        Value = STATE.running,
        Callback = function(enabled)
            if enabled then STATE:start() else STATE:stop() end
        end,
    })

    STATE.survivalToggle = tab:Toggle({
        Title = "No Damage",
        Desc = "Forces Health, GodMode and Dead after every state packet",
        Icon = "shield",
        Value = SURVIVAL.enabled,
        Callback = function(enabled)
            SURVIVAL.enabled = enabled == true
            if SURVIVAL.enabled then
                forceSurvivalState()
            else
                revertSurvivalState()
            end
        end,
    })

    STATE.noclipToggle = tab:Toggle({
        Title = "Noclip",
        Desc = "Local collision bypass; movement stays on the native input path",
        Icon = "wind",
        Value = NOCLIP.enabled,
        Callback = function(enabled)
            setNoclip(enabled)
        end,
    })

    STATE.status = tab:Paragraph({
        Title = "Status",
        Desc = "Starting...",
        Image = "activity",
        ImageSize = 18,
    })

    tab:Button({
        Title = "Stop And Close Menu",
        Desc = "Ends the script and removes the window",
        Icon = "circle-x",
        Callback = function()
            STATE:cleanup()
        end,
    })

    local statusThread = task.spawn(function()
        while STATE.alive do
            if STATE.status then
                local pd = Global.PlayerData
                local bucks = 0
                if pd and typeof(pd.GetBucks) == "function" then
                    local ok, value = pcall(function() return pd:GetBucks() end)
                    bucks = ok and tonumber(value) or 0
                end
                local state = Global.ReplicatedState
                local desc = string.format(
                    "State: %s | No Damage: %s | Noclip: %s\nTarget: %s\nLast: %s\nActive prompts: %d\nHealth: %s | God: %s | Packets: %d\nBucks: %s | Gold: %d | TNT: %d | Detonator: %d",
                    STATE.running and "ON" or "OFF",
                    SURVIVAL.enabled and "ON" or "OFF",
                    NOCLIP.enabled and "ON" or "OFF",
                    tostring(STATE.lastTarget),
                    tostring(STATE.lastResult),
                    STATE.activePrompts,
                    tostring(state and state.State and state.State.Health or "?"),
                    tostring(state and state.State and state.State.GodMode or "?"),
                    SURVIVAL.packets,
                    tostring(bucks),
                    countItem("GoldBar"),
                    countItem("TNTCharge"),
                    countItem("Detonator")
                )
                pcall(function() STATE.status:SetDesc(desc) end)
            end
            task.wait(1)
        end
    end)
    table.insert(STATE.uiThreads, statusThread)
end

local inputConnection = UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if gameProcessed then return end
    if input.KeyCode == Enum.KeyCode.End then
        STATE:cleanup()
    end
end)
table.insert(STATE.connections, inputConnection)

installSurvivability()
installMover()
buildMenu()
table.insert(STATE.uiThreads, task.spawn(function()
    while STATE.alive do
        if SURVIVAL.enabled then forceSurvivalState() end
        refreshNoclip()
        task.wait(0.2)
    end
end))
log("running; END to stop, RightShift to toggle menu")
table.insert(STATE.threads, task.spawn(function()
    while STATE.alive and STATE.running do
        local ok, err = pcall(tick)
        if not ok then STATE.lastResult = "error: " .. tostring(err) end
        if not aliveWait(0.25) then break end
    end
end))
