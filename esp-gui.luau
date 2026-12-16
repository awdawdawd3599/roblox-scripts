-- ESP + Control GUI (works across the current game)
-- Categories: Players, Enemies (NPCs), Grabbable items, Interactables (prompts)
-- Auto-detects new/despawned objects (events + sweep), only shows what you enable.
-- RightShift = show/hide GUI. Panel is draggable.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local localPlayer = Players.LocalPlayer
local camera = workspace.CurrentCamera

---------------------------------------------------------------- config
local CATEGORIES = {
	{ id = "players",  name = "Players",    color = Color3.fromRGB(80, 170, 255), on = false },
	{ id = "enemies",  name = "Enemies",    color = Color3.fromRGB(255, 70, 70),  on = true },
	{ id = "grabs",    name = "Items (Grab)", color = Color3.fromRGB(90, 255, 120), on = true },
	{ id = "prompts",  name = "Interactables", color = Color3.fromRGB(255, 200, 60), on = false },
}
local SETTINGS = {
	master = true,
	distance = true,
	maxDist = 1000,
	labelSize = 14,
}

---------------------------------------------------------------- state
local applied = {} -- [instance] = { hl = Highlight, bb = BillboardGui, cat = id }
local catById = {}
for _, cat in ipairs(CATEGORIES) do
	catById[cat.id] = cat
end

---------------------------------------------------------------- matching
local function characterOf(model)
	if model:IsA("Model") then
		return model:FindFirstChildOfClass("Humanoid") and model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
	end
	return nil
end

-- returns category id if this instance should get ESP, else nil
local function classify(inst)
	-- players
	if inst:IsA("Model") then
		local plr = Players:GetPlayerFromCharacter(inst)
		if plr and plr ~= localPlayer and inst:FindFirstChildOfClass("Humanoid") then
			return "players"
		end
		-- enemies: humanoid models not owned by a player
		if not plr and inst:FindFirstChildOfClass("Humanoid") and not inst:FindFirstChildWhichIsA("Player") then
			local top = inst
			-- ignore our own character parts / accessories
			if top.Parent == workspace or (top.Parent and top.Parent.Parent == workspace) then
				return "enemies"
			end
		end
	end
	-- grabbable items: prompt whose action starts with Grab
	if inst:IsA("ProximityPrompt") then
		local act = inst.ActionText or ""
		if act:lower():sub(1, 4) == "grab" then
			-- Handle->Tool or Model/Part
			local target = inst.Parent
			while target and target.Parent and target.Parent ~= workspace and not target:IsA("Model") and not target:IsA("Tool") do
				target = target.Parent
			end
			return target and "grabs" or nil, target
		end
		return "prompts", inst.Parent -- interactable prompt anchor
	end
	return nil
end

---------------------------------------------------------------- visuals
local function makeLabel(text, color)
	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.new(0, 140, 0, 24)
	bb.StudsOffset = Vector3.new(0, 2.6, 0)
	bb.AlwaysOnTop = true
	bb.MaxDistance = SETTINGS.maxDist
	local tl = Instance.new("TextLabel")
	tl.Size = UDim2.new(1, 0, 1, 0)
	tl.BackgroundTransparency = 0.35
	tl.BackgroundColor3 = Color3.fromRGB(10, 10, 14)
	tl.Font = Enum.Font.GothamBold
	tl.TextSize = SETTINGS.labelSize
	tl.TextColor3 = color
	tl.TextStrokeTransparency = 0.6
	tl.Text = text
	tl.Parent = bb
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 4)
	c.Parent = tl
	return bb, tl
end

local function applyESP(inst, catId, anchorOverride)
	if applied[inst] or not SETTINGS.master then
		return
	end
	local cat = catById[catId]
	if not cat or not cat.on then
		return
	end
	local anchor = anchorOverride or characterOf(inst) or inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart", true)
	if not anchor or not anchor:IsA("BasePart") and not anchor:IsA("Attachment") then
		if not (anchor and anchor:IsA("Attachment")) then
			return
		end
	end
	local entry = { cat = catId }
	local isChar = catId == "players" or catId == "enemies"
	if isChar and inst:IsA("Model") then
		local hl = Instance.new("Highlight")
		hl.FillColor = cat.color
		hl.FillTransparency = 0.65
		hl.OutlineColor = cat.color
		hl.OutlineTransparency = 0
		hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		hl.Adornee = inst
		hl.Parent = inst
		entry.hl = hl
	end
	local bb, tl = makeLabel(inst.Name, cat.color)
	bb.Adornee = anchor
	bb.Parent = anchor:IsA("Attachment") and anchor.Parent or anchor
	entry.bb = bb
	entry.tl = tl
	applied[inst] = entry
end

local function removeESP(inst)
	local entry = applied[inst]
	if not entry then
		return
	end
	applied[inst] = nil
	if entry.hl then
		entry.hl:Destroy()
	end
	if entry.bb then
		entry.bb:Destroy()
	end
end

local function refreshOne(inst)
	local catId, anchor = classify(inst)
	if applied[inst] then
		local keep = catId and SETTINGS.master and catById[catId].on
		if not keep then
			removeESP(inst)
		else
			applied[inst].tl.TextColor3 = catById[catId].color
			applied[inst].hl.FillColor = catById[catId].color
			applied[inst].hl.OutlineColor = catById[catId].color
		end
		return
	end
	if catId and SETTINGS.master and catById[catId].on then
		applyESP(inst, catId, anchor)
	end
end

local function sweep()
	for inst in pairs(applied) do
		if not inst.Parent or not inst:IsDescendantOf(workspace) then
			removeESP(inst)
		end
	end
	for _, inst in ipairs(workspace:GetDescendants()) do
		refreshOne(inst)
	end
end

-- live updates: new objects get ESP immediately, removed ones get cleaned up
workspace.DescendantAdded:Connect(function(inst)
	task.defer(refreshOne, inst)
end)
workspace.DescendantRemoving:Connect(function(inst)
	if applied[inst] then
		removeESP(inst)
	end
end)

-- label distance updater
RunService.Heartbeat:Connect(function()
	if not SETTINGS.master then
		return
	end
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local cp = cam.CFrame.Position
	for inst, entry in pairs(applied) do
		local anchor = entry.bb and entry.bb.Adornee
		if anchor and anchor:IsA("BasePart") then
			local d = (anchor.Position - cp).Magnitude
			local base = inst.Name
			if SETTINGS.distance then
				entry.tl.Text = string.format("%s [%d]", base, math.floor(d + 0.5))
			else
				entry.tl.Text = base
			end
		end
	end
end)

---------------------------------------------------------------- GUI
local gui = Instance.new("ScreenGui")
gui.Name = "ESP_GUI"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = localPlayer:WaitForChild("PlayerGui")

local main = Instance.new("Frame")
main.Size = UDim2.new(0, 210, 0, 0)
main.Position = UDim2.new(0, 12, 0.25, 0)
main.BackgroundColor3 = Color3.fromRGB(14, 16, 22)
main.BackgroundTransparency = 0.08
main.BorderSizePixel = 0
main.Active = true
main.Draggable = true
main.Selectable = true
main.Parent = gui
local mainCorner = Instance.new("UICorner")
mainCorner.CornerRadius = UDim.new(0, 10)
mainCorner.Parent = main
local stroke = Instance.new("UIStroke")
stroke.Thickness = 1.5
stroke.Color = Color3.fromRGB(90, 95, 120)
stroke.Parent = main

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 4)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent = main
local pad = Instance.new("UIPadding")
pad.PaddingLeft = UDim.new(0, 8)
pad.PaddingRight = UDim.new(0, 8)
pad.PaddingTop = UDim.new(0, 8)
pad.PaddingBottom = UDim.new(0, 8)
pad.Parent = main

local function makeButton(text, order, height)
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(1, 0, 0, height or 26)
	btn.BackgroundColor3 = Color3.fromRGB(28, 32, 44)
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 14
	btn.TextColor3 = Color3.fromRGB(235, 235, 245)
	btn.Text = text
	btn.LayoutOrder = order
	btn.AutoButtonColor = true
	btn.Parent = main
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 6)
	c.Parent = btn
	return btn
end

local title = makeButton("ESP  (RightShift hides)", 0, 26)
title.BackgroundColor3 = Color3.fromRGB(36, 40, 58)

local masterBtn = makeButton("", 1)
local distBtn = makeButton("", 2)

local catButtons = {}
for i, cat in ipairs(CATEGORIES) do
	local btn = makeButton("", i + 2)
	catButtons[cat.id] = btn
end

local function refreshGui()
	masterBtn.Text = SETTINGS.master and "ESP: ON" or "ESP: OFF"
	masterBtn.BackgroundColor3 = SETTINGS.master and Color3.fromRGB(40, 120, 70) or Color3.fromRGB(90, 40, 40)
	distBtn.Text = "Distances: " .. (SETTINGS.distance and "ON" or "OFF")
	for _, cat in ipairs(CATEGORIES) do
		local btn = catButtons[cat.id]
		btn.Text = (cat.on and "[x] " or "[ ] ") .. cat.name
		btn.TextColor3 = cat.on and cat.color or Color3.fromRGB(150, 150, 160)
	end
end

masterBtn.MouseButton1Click:Connect(function()
	SETTINGS.master = not SETTINGS.master
	if not SETTINGS.master then
		for inst in pairs(applied) do
			removeESP(inst)
		end
	else
		task.spawn(sweep)
	end
	refreshGui()
end)

distBtn.MouseButton1Click:Connect(function()
	SETTINGS.distance = not SETTINGS.distance
	refreshGui()
end)

for _, cat in ipairs(CATEGORIES) do
	catButtons[cat.id].MouseButton1Click:Connect(function()
		cat.on = not cat.on
		refreshGui()
		task.spawn(function()
			if cat.on then
				sweep()
			else
				for inst in pairs(applied) do
					if applied[inst].cat == cat.id then
						removeESP(inst)
					end
				end
			end
		end)
	end)
end

-- auto-size to content
task.spawn(function()
	while gui.Parent do
		task.wait(0.5)
		pcall(function()
			local h = layout.AbsoluteContentSize.Y + 16
			main.Size = UDim2.new(0, 210, 0, h)
		end)
	end
end)

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.RightShift then
		gui.Enabled = not gui.Enabled
	end
end)

refreshGui()
task.spawn(sweep)
task.spawn(function()
	while true do
		task.wait(2)
		if SETTINGS.master then
			pcall(sweep)
		end
	end
end)

return "ESP + GUI loaded — RightShift to toggle panel"
