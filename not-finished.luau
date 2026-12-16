-- ============================================================
--   WCUE Hub v2.5 | Morph Stealer (FIXED - Actually Saves)
-- ============================================================

pcall(function()
    for _, g in pairs(game:GetService("CoreGui"):GetChildren()) do
        if g.Name == "Luna" or g.Name == "LunaUI" then g:Destroy() end
    end
end)
if getgenv()._wcue_clickConn then pcall(function() getgenv()._wcue_clickConn:Disconnect() end) end
if getgenv()._wcue_hoverThread then pcall(function() task.cancel(getgenv()._wcue_hoverThread) end) end
if getgenv()._wcue_charConn then pcall(function() getgenv()._wcue_charConn:Disconnect() end) end

local Luna = loadstring(game:HttpGet(
    "https://raw.githubusercontent.com/Nebula-Softworks/Luna-Interface-Suite/refs/heads/master/source.lua",
    true))()

local Window = Luna:CreateWindow({
    Name = "WCUE Hub", Subtitle = "v2.5  ·  Real Morph Stealer",
    LogoID = "82795327169782",
    LoadingEnabled = true, LoadingTitle = "WCUE Hub", LoadingSubtitle = "Loading...",
    ConfigSettings = { ConfigFolder = "WCUEHub" },
    KeySystem = true,
    KeySettings = {
        Title = "WCUE Hub – Key Required", Subtitle = "Authentication",
        Note = "Join Discord for key.", SaveInRoot = false, SaveKey = true,
        Key = {"WCUEONTOP"},
        SecondAction = { Enabled = true, Type = "Discord", Parameter = "2Fn9NBhce" }
    }
})
Window:CreateHomeTab({ SupportedExecutors = {"Synapse X","KRNL","Fluxus","Delta","Solara","Codex"}, DiscordInvite = "2Fn9NBhce", Icon = 1 })

local RS = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer
local UIS = game:GetService("UserInputService")
local Camera = workspace.CurrentCamera
local Mouse = LocalPlayer:GetMouse()
local HttpService = game:GetService("HttpService")

local MSL = nil
task.spawn(function()
    pcall(function() MSL = require(RS:WaitForChild("ModuleScriptLookup", 20)) end)
end)

local Snapshot = nil
local AutoApply = true
local UnlockActive = false
local StolenMorph = nil

local function unlockAll()
    if not MSL then return end
    pcall(function()
        local COH = require(MSL.ClientOwnershipHandler)
        COH.DoesClientOwnGamepass = function() return true end
        COH.Internal_DoesClientOwnGamepass = function() return true end
        COH.HandlerIsReady = true
        COH.GamepassOwnershipCache = setmetatable({}, {__index = function() return true end})
    end)
end

local function snapshotEditorRig()
    if not MSL then
        Luna:Notification({ Title = "Error", Icon = "error", ImageSource = "Material", Content = "MSL not found" })
        return
    end
    local ok = pcall(function()
        local MorphingUI = require(MSL.MorphingUI)
        local rig = MorphingUI.rig
        if not rig or not rig.Parent then error("no rig") end
        Snapshot = {}
        local count = 0
        for _, p in pairs(rig:GetDescendants()) do
            if p:IsA("BasePart") and p.Transparency < 1 then
                Snapshot[p.Name] = { Color = p.Color, Trans = p.Transparency }
                count += 1
            end
        end
        Luna:Notification({ Title = "Snapshot Saved", Icon = "camera_enhance", ImageSource = "Material",
            Content = count .. " visible parts captured!" })
    end)
    if not ok then
        Luna:Notification({ Title = "Error", Icon = "error", ImageSource = "Material",
            Content = "Open the editor first, equip your stuff, THEN snapshot!" })
    end
end

local function applyToCharacter()
    if not MSL then return end
    if not Snapshot then return end
    local char = LocalPlayer.Character
    if not char or not char:FindFirstChild("HumanoidRootPart") then return end
    local MV = require(MSL.MorphVerification)
    local sourceParts = MV.FullRigSourceParts
    local scale = 1
    local srcChest = sourceParts["Chest"]
    local charChest = char:FindFirstChild("Chest")
    if srcChest and charChest then scale = charChest.Size.Y / srcChest.Size.Y end
    local existing = {}
    for _, p in pairs(char:GetChildren()) do
        if p:IsA("BasePart") then existing[p.Name] = p end
    end
    for name, part in pairs(existing) do
        if sourceParts[name] and not Snapshot[name] and part.Transparency < 1 and name ~= "HumanoidRootPart" then
            part.Transparency = 1
        end
    end
    for name, data in pairs(Snapshot) do
        local charPart = existing[name]
        if charPart then
            charPart.Transparency = data.Trans; charPart.Color = data.Color
        else
            local src = sourceParts[name]
            if src then
                local srcWeld = src:FindFirstChildOfClass("Weld") or src:FindFirstChildOfClass("Motor6D")
                if srcWeld and srcWeld.Part0 and srcWeld.Part1 then
                    local bodyName = (srcWeld.Part0 == src) and srcWeld.Part1.Name or srcWeld.Part0.Name
                    local targetBody = existing[bodyName]
                    if targetBody then
                        local clone = src:Clone(); clone:ClearAllChildren()
                        clone.Transparency = data.Trans; clone.Color = data.Color
                        clone.Size = src.Size * scale; clone.CanCollide = false; clone.Massless = true; clone.Anchored = false
                        local w = Instance.new("Weld")
                        if srcWeld.Part0 == src then w.Part0 = clone; w.Part1 = targetBody
                        else w.Part0 = targetBody; w.Part1 = clone end
                        w.C0 = srcWeld.C0 + (srcWeld.C0.Position * (scale - 1)); w.C1 = srcWeld.C1
                        w.Parent = clone; clone.Parent = char
                    end
                end
            end
        end
    end
    Luna:Notification({ Title = "Applied", Icon = "check_circle", ImageSource = "Material", Content = "Snapshot applied!" })
end

local function scanPlayerCharacter(player)
    local char = player.Character
    if not char then return nil, 0 end
    local data = {}
    local count = 0
    for _, part in pairs(char:GetDescendants()) do
        if part:IsA("BasePart") and part.Name ~= "HumanoidRootPart" then
            data[part.Name] = {
                Transparency = part.Transparency,
                Color = { R = math.floor(part.Color.R * 255 + 0.5), G = math.floor(part.Color.G * 255 + 0.5), B = math.floor(part.Color.B * 255 + 0.5) },
            }
            count += 1
        end
    end
    return data, count
end

local function getPlayerFromPart(part)
    local current = part
    while current and current ~= workspace do
        for _, p in pairs(Players:GetPlayers()) do
            if p.Character and p.Character == current then return p end
        end
        current = current.Parent
    end
    return nil
end

local function applyMorphToEditor(partData)
    if not MSL then
        Luna:Notification({ Title = "Error", Icon = "error", ImageSource = "Material", Content = "MSL not found" })
        return false
    end
    unlockAll()
    local ok, err = pcall(function()
        local MorphingUI = require(MSL.MorphingUI)
        local rig = MorphingUI.rig
        if not rig or not rig.Parent then error("Open the cat editor first!") end

        local RigConversion = require(MSL.RigConversion):new()
        local RigIDManager = require(MSL.RigIDManager)

        local unequipped = 0
        for _, part in pairs(rig:GetDescendants()) do
            if part:IsA("BasePart") and part.Name ~= "HumanoidRootPart" then
                part.Transparency = 1
                unequipped += 1
            end
        end

        local equipped = 0
        for _, part in pairs(rig:GetDescendants()) do
            if part:IsA("BasePart") then
                local d = partData[part.Name]
                if d and d.Transparency < 1 then
                    part.Color = Color3.fromRGB(d.Color.R, d.Color.G, d.Color.B)
                    part.Transparency = d.Transparency
                    equipped += 1
                end
            end
        end

        local datatable = RigConversion:RigToDatatable(rig)

        local SaveCommunicator = RS:FindFirstChild("SaveCommunicator", true)
        if not SaveCommunicator then error("SaveCommunicator not found!") end

        local breed = MorphingUI.Breed or "Forest Cat"
        local size = MorphingUI.Size or "Warrior"
        if typeof(breed) ~= "string" then breed = "Forest Cat" end
        if typeof(size) ~= "string" then size = "Warrior" end

        local BLP = rig:FindFirstChild("BLP", true)
        SaveCommunicator:FireServer(datatable, "Temp", "N/A", breed, size, BLP and {
            Name = BLP.Name,
            Size = BLP.Size,
            FootplantingData = BLP:GetAttribute("FootplantingDebugCheck")
        } or {})

        Luna:Notification({
            Title = "Morph Saved to Server!",
            Icon = "check_circle", ImageSource = "Material",
            Content = "Unequipped " .. unequipped .. " old parts.\nEquipped " .. equipped .. " stolen parts.\nSaved to server! Exit editor to see it in-game."
        })
    end)
    if not ok then
        Luna:Notification({ Title = "Error", Icon = "error", ImageSource = "Material", Content = tostring(err) })
        return false
    end
    return true
end

local function patchCharacterWithMorph(partData)
    local char = LocalPlayer.Character
    if not char or not char:FindFirstChild("HumanoidRootPart") then return end
    if not MSL then return end
    pcall(function()
        local MV = require(MSL.MorphVerification)
        local sourceParts = MV.FullRigSourceParts
        local scale = 1
        local srcChest = sourceParts["Chest"]
        local charChest = char:FindFirstChild("Chest")
        if srcChest and charChest then scale = charChest.Size.Y / srcChest.Size.Y end
        local existing = {}
        for _, p in pairs(char:GetDescendants()) do
            if p:IsA("BasePart") then existing[p.Name] = p end
        end
        local patched, hidden, cloned = 0, 0, 0
        for name, part in pairs(existing) do
            if sourceParts[name] and name ~= "HumanoidRootPart" then
                local d = partData[name]
                if d then
                    part.Color = Color3.fromRGB(d.Color.R, d.Color.G, d.Color.B)
                    part.Transparency = d.Transparency; patched += 1
                elseif part.Transparency < 1 then
                    part.Transparency = 1; hidden += 1
                end
            end
        end
        for name, d in pairs(partData) do
            if d.Transparency < 1 and not existing[name] then
                local src = sourceParts[name]
                if src then
                    local srcWeld = src:FindFirstChildOfClass("Weld") or src:FindFirstChildOfClass("Motor6D")
                    if srcWeld and srcWeld.Part0 and srcWeld.Part1 then
                        local bodyName = (srcWeld.Part0 == src) and srcWeld.Part1.Name or srcWeld.Part0.Name
                        local targetBody = existing[bodyName]
                        if targetBody then
                            local clone = src:Clone(); clone:ClearAllChildren()
                            clone.Transparency = d.Transparency
                            clone.Color = Color3.fromRGB(d.Color.R, d.Color.G, d.Color.B)
                            clone.Size = src.Size * scale; clone.CanCollide = false; clone.Massless = true; clone.Anchored = false
                            local w = Instance.new("Weld")
                            if srcWeld.Part0 == src then w.Part0 = clone; w.Part1 = targetBody
                            else w.Part0 = targetBody; w.Part1 = clone end
                            w.C0 = srcWeld.C0 + (srcWeld.C0.Position * (scale - 1)); w.C1 = srcWeld.C1
                            w.Parent = clone; clone.Parent = char; cloned += 1
                        end
                    end
                end
            end
        end
        Luna:Notification({ Title = "Patched", Icon = "check_circle", ImageSource = "Material",
            Content = patched.." colored, "..hidden.." hidden, "..cloned.." cloned" })
    end)
end

local MainTab = Window:CreateTab({ Name = "Main", Icon = "dashboard", ImageSource = "Material", ShowTitle = true })
MainTab:CreateSection("WCUE Unlock")
MainTab:CreateToggle({
    Name = "Unlock All (Persistent)", Description = "Bypass gamepass checks. Re-applies on respawn.",
    CurrentValue = false,
    Callback = function(v)
        UnlockActive = v
        if v then unlockAll()
            Luna:Notification({ Title = "Unlocked", Icon = "check_circle", ImageSource = "Material", Content = "Gamepasses unlocked (client-side)." })
        end
    end
}, "WCUE_UnlockAll")

MainTab:CreateDivider()
MainTab:CreateSection("Gamepass Outfit (Client-Sided)")
MainTab:CreateParagraph({
    Title = "How to use",
    Content = "1. Turn on 'Unlock All'\n2. Open editor, equip gamepass items\n3. 'Snapshot Editor Outfit'\n4. Spawn in game → auto-applies\n\nClient-sided only - only you see gamepass items."
})
MainTab:CreateButton({ Name = "1. Snapshot Editor Outfit", Description = "Capture editor outfit (with gamepass items).", Callback = snapshotEditorRig })
MainTab:CreateButton({ Name = "2. Apply Outfit In-Game", Description = "Apply snapshot (client-sided).", Callback = applyToCharacter })
MainTab:CreateToggle({ Name = "Auto-Apply on Respawn", CurrentValue = true, Callback = function(v) AutoApply = v end }, "WCUE_AutoApply")

local MorphTab = Window:CreateTab({ Name = "Morph", Icon = "pets", ImageSource = "Material", ShowTitle = true })

local MORPH_SAVE_FILE = "WCUEHub/saved_morphs.json"
local SavedMorphs = {}
pcall(function()
    if isfile and isfile(MORPH_SAVE_FILE) then
        SavedMorphs = HttpService:JSONDecode(readfile(MORPH_SAVE_FILE))
    end
end)
local function saveMorphsToFile()
    pcall(function()
        if writefile and makefolder then
            pcall(function() makefolder("WCUEHub") end)
            writefile(MORPH_SAVE_FILE, HttpService:JSONEncode(SavedMorphs))
        end
    end)
end

local ClickSelectActive = false
local HighlightInst = nil

local function stopClickSelect()
    ClickSelectActive = false
    if getgenv()._wcue_clickConn then pcall(function() getgenv()._wcue_clickConn:Disconnect() end) end
    if getgenv()._wcue_escConn then pcall(function() getgenv()._wcue_escConn:Disconnect() end) end
    if getgenv()._wcue_rcConn then pcall(function() getgenv()._wcue_rcConn:Disconnect() end) end
    if getgenv()._wcue_hoverThread then pcall(function() task.cancel(getgenv()._wcue_hoverThread) end) end
    if HighlightInst then pcall(function() HighlightInst:Destroy() end) end
    HighlightInst = nil
end

local function startClickSelect()
    if ClickSelectActive then stopClickSelect() end
    ClickSelectActive = true
    Luna:Notification({ Title = "Click Select", Icon = "mouse", ImageSource = "Material",
        Content = "Click a player's cat. ESC/right-click to cancel." })
    HighlightInst = Instance.new("Highlight")
    HighlightInst.FillColor = Color3.fromRGB(0, 255, 100)
    HighlightInst.FillTransparency = 0.7
    HighlightInst.OutlineColor = Color3.fromRGB(0, 255, 100)
    HighlightInst.Parent = game:GetService("CoreGui")
    getgenv()._wcue_hoverThread = task.spawn(function()
        while ClickSelectActive do
            local pos = UIS:GetMouseLocation()
            local ray = Camera:ViewportPointToRay(pos.X, pos.Y)
            local params = RaycastParams.new()
            params.FilterType = Enum.RaycastFilterType.Blacklist
            params.FilterDescendantsInstances = {LocalPlayer.Character}
            local result = workspace:Raycast(ray.Origin, ray.Direction * 1000, params)
            if result and result.Instance then
                local p = getPlayerFromPart(result.Instance)
                HighlightInst.Adornee = p and p.Character or nil
            else HighlightInst.Adornee = nil end
            task.wait(0.05)
        end
    end)
    getgenv()._wcue_escConn = UIS.InputBegan:Connect(function(input)
        if input.KeyCode == Enum.KeyCode.Escape then
            stopClickSelect()
            Luna:Notification({ Title = "Cancelled", Icon = "close", ImageSource = "Material", Content = "Cancelled." })
        end
    end)
    getgenv()._wcue_rcConn = Mouse.Button2Down:Connect(function()
        stopClickSelect()
        Luna:Notification({ Title = "Cancelled", Icon = "close", ImageSource = "Material", Content = "Cancelled." })
    end)
    getgenv()._wcue_clickConn = Mouse.Button1Down:Connect(function()
        if not ClickSelectActive then return end
        local target = Mouse.Target
        if not target then return end
        local player = getPlayerFromPart(target)
        if not player then
            Luna:Notification({ Title = "Miss", Icon = "warning", ImageSource = "Material", Content = "Not a player's cat!" })
            return
        end
        if player == LocalPlayer then
            Luna:Notification({ Title = "Nope", Icon = "warning", ImageSource = "Material", Content = "That's yours!" })
            return
        end
        local partData, count = scanPlayerCharacter(player)
        if not partData or count == 0 then
            Luna:Notification({ Title = "Error", Icon = "error", ImageSource = "Material", Content = "Couldn't read morph." })
            return
        end
        StolenMorph = { playerName = player.Name, partData = partData, count = count }
        stopClickSelect()
        Luna:Notification({
            Title = "Morph Captured!",
            Icon = "check_circle", ImageSource = "Material",
            Content = count .. " parts from " .. player.Name .. "!\nOpen editor → 'Apply to Editor'"
        })
    end)
end

MorphTab:CreateSection("Morph Stealer")
MorphTab:CreateParagraph({
    Title = "How It Works (REAL - Others See It)",
    Content = "1. 'Click Select' → click a player's cat\n2. Open the cat editor\n3. 'Apply to Editor' → unequips your stuff, equips stolen morph, saves directly to server\n4. Exit editor normally → others see it!\n\nGamepass parts get stripped by server. 'Patch Character' fixes those client-side."
})

MorphTab:CreateDivider()
MorphTab:CreateSection("Step 1: Grab")
MorphTab:CreateButton({ Name = "Click Select (Pick a Cat)", Description = "Click this, then click any player's cat.", Callback = startClickSelect })

MorphTab:CreateDivider()
MorphTab:CreateSection("Step 2: Apply")
MorphTab:CreateButton({
    Name = "Apply to Editor (Server Save)",
    Description = "Unequips all → equips stolen morph → saves to server. Others WILL see this.",
    Callback = function()
        if not StolenMorph then
            Luna:Notification({ Title = "Error", Icon = "error", ImageSource = "Material", Content = "No morph captured!" })
            return
        end
        applyMorphToEditor(StolenMorph.partData)
    end
})
MorphTab:CreateButton({
    Name = "Patch Character (Client Fix)",
    Description = "Fix gamepass parts server stripped. Only you see this.",
    Callback = function()
        if not StolenMorph then
            Luna:Notification({ Title = "Error", Icon = "error", ImageSource = "Material", Content = "No morph captured!" })
            return
        end
        patchCharacterWithMorph(StolenMorph.partData)
    end
})

MorphTab:CreateDivider()
MorphTab:CreateSection("Save / Load")
MorphTab:CreateButton({
    Name = "Save Stolen Morph",
    Callback = function()
        if not StolenMorph then
            Luna:Notification({ Title = "Error", Icon = "error", ImageSource = "Material", Content = "No morph captured!" })
            return
        end
        SavedMorphs[StolenMorph.playerName] = StolenMorph.partData
        saveMorphsToFile()
        pcall(function() SavedDropdown:Set(getSavedMorphList()) end)
        Luna:Notification({ Title = "Saved!", Icon = "save", ImageSource = "Material", Content = "Saved " .. StolenMorph.playerName .. "'s morph" })
    end
})

local SelectedSavedMorph = nil
function getSavedMorphList()
    local list = {}
    for name in pairs(SavedMorphs) do table.insert(list, name) end
    if #list == 0 then table.insert(list, "No saved morphs") end
    return list
end

SavedDropdown = MorphTab:CreateDropdown({
    Name = "Saved Morphs", Options = getSavedMorphList(), CurrentOption = {}, MultiSelection = false,
    Callback = function(v) if type(v) == "table" then v = v[1] end; SelectedSavedMorph = v end
}, "WCUE_SavedMorph")

MorphTab:CreateButton({
    Name = "Load Saved → Apply to Editor",
    Callback = function()
        if not SelectedSavedMorph or SelectedSavedMorph == "No saved morphs" then return end
        local data = SavedMorphs[SelectedSavedMorph]
        if not data then return end
        StolenMorph = { playerName = SelectedSavedMorph, partData = data, count = 0 }
        for _ in pairs(data) do StolenMorph.count += 1 end
        applyMorphToEditor(data)
    end
})
MorphTab:CreateButton({
    Name = "Load Saved → Patch Character",
    Callback = function()
        if not SelectedSavedMorph or SelectedSavedMorph == "No saved morphs" then return end
        local data = SavedMorphs[SelectedSavedMorph]
        if not data then return end
        StolenMorph = { playerName = SelectedSavedMorph, partData = data, count = 0 }
        for _ in pairs(data) do StolenMorph.count += 1 end
        patchCharacterWithMorph(data)
    end
})
MorphTab:CreateButton({
    Name = "Delete Saved", Callback = function()
        if not SelectedSavedMorph or SelectedSavedMorph == "No saved morphs" then return end
        SavedMorphs[SelectedSavedMorph] = nil; saveMorphsToFile()
        SavedDropdown:Set(getSavedMorphList()); SelectedSavedMorph = nil
    end
})

getgenv()._wcue_charConn = LocalPlayer.CharacterAdded:Connect(function(char)
    char:WaitForChild("HumanoidRootPart", 10); task.wait(3)
    if UnlockActive then unlockAll() end
    if AutoApply and Snapshot then applyToCharacter() end
    if AutoApply and StolenMorph then patchCharacterWithMorph(StolenMorph.partData) end
end)

Luna:LoadAutoloadConfig()