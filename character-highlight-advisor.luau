--!strict
-- CharacterHighlightAdvisor.luau
-- Tells you the best place ("parent") to put a Highlight for every character
-- in Ruby Says!, then optionally applies it there.
--
-- WHY THE CHARACTER MODEL IS THE BEST PLACE:
--   A Highlight colours every BasePart that is a DESCENDANT of its parent.
--   Parent it to the top-level character Model -> the whole body lights up.
--   Parent it to HumanoidRootPart -> only 1 part is highlighted.
--   Parent it to Workspace -> every part in the map is highlighted.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

----- Config -----
local APPLY_HIGHLIGHTS = false -- set true to actually create the Highlights
local FILL_COLOR = Color3.fromRGB(0, 170, 255)
local OUTLINE_COLOR = Color3.fromRGB(255, 255, 255)
local FILL_TRANSPARENCY = 0.7
local OUTLINE_TRANSPARENCY = 0

----- Helpers -----
local function fullPath(instance: Instance): string
	local names: { string } = {}
	local current: Instance? = instance
	while current and current ~= game do
		table.insert(names, 1, current.Name)
		current = current.Parent
	end
	return table.concat(names, ".")
end

local function countBaseParts(model: Model): number
	local count = 0
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			count += 1
		end
	end
	return count
end

local function advise(model: Model, label: string)
	local partCount = countBaseParts(model)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local rootPart = model:FindFirstChild("HumanoidRootPart")

	print(string.format(
		"[Highlight] %s\n  BEST PLACE : %s\n  covers %d BaseParts | Humanoid: %s | HumanoidRootPart: %s\n  avoid: %s (1 part) and Workspace (whole map)",
		label,
		fullPath(model),
		partCount,
		if humanoid then "yes" else "no",
		if rootPart then fullPath(rootPart) else "none",
		if rootPart then fullPath(rootPart) else "a body part"
	))

	if APPLY_HIGHLIGHTS then
		local existing = model:FindFirstChildOfClass("Highlight")
		if not existing then
			local highlight = Instance.new("Highlight")
			highlight.Name = "CharacterHighlight"
			highlight.FillColor = FILL_COLOR
			highlight.OutlineColor = OUTLINE_COLOR
			highlight.FillTransparency = FILL_TRANSPARENCY
			highlight.OutlineTransparency = OUTLINE_TRANSPARENCY
			highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
			highlight.Parent = model
			print("  -> applied Highlight at " .. fullPath(highlight))
		else
			print("  -> already highlighted: " .. fullPath(existing))
		end
	end
end

----- Report -----
print("=== Character Highlight Placement Report ===")

for _, player in Players:GetPlayers() do
	local character = player.Character
	if character then
		advise(character, player.Name .. " (real character)")
	end

	-- This game also keeps cosmetic stand-ins at the table.
	local standIns = Workspace:FindFirstChild("TableStandIns")
	if standIns then
		for _, standIn in standIns:GetChildren() do
			if standIn:IsA("Model") and standIn:GetAttribute("TableStandIn") == player.UserId then
				advise(standIn, player.Name .. " (table stand-in)")
			end
		end
	end
end

print("=== Rule: one Highlight on the ROOT MODEL of each character ===")
