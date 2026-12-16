-- "Choose the Stronger Anime!" Character Value Overlay
-- Watches the auction card (DraftUI.HUD.ObjectCard), looks the character up
-- in the game's own Characters database, and shows tier/value/verdict,
-- including whether the current bid is under- or overpriced.
-- Toggle: RightControl

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local draft = ReplicatedStorage:WaitForChild("Draft")
local chars = require(draft:WaitForChild("Characters"))

local TIER_INFO = {
	["X"]  = { color = Color3.fromRGB(255, 90, 90),   verdict = "GOD TIER — BID EVERYTHING" },
	["S+"] = { color = Color3.fromRGB(255, 150, 40),  verdict = "META — BID BIG" },
	["S"]  = { color = Color3.fromRGB(255, 210, 60),  verdict = "STRONG — BID" },
	["A"]  = { color = Color3.fromRGB(120, 255, 120), verdict = "GOOD — FAIR BID" },
	["B"]  = { color = Color3.fromRGB(120, 220, 255), verdict = "OKAY — SMALL BID" },
	["C"]  = { color = Color3.fromRGB(170, 170, 220), verdict = "WEAK — CHEAP ONLY" },
	["D"]  = { color = Color3.fromRGB(150, 150, 160), verdict = "BAD — PASS" },
	["E"]  = { color = Color3.fromRGB(130, 130, 140), verdict = "BAD — PASS" },
	["F"]  = { color = Color3.fromRGB(110, 110, 120), verdict = "TRASH — PASS" },
	["G"]  = { color = Color3.fromRGB(90, 90, 100),   verdict = "TRASH — PASS" },
}
local DEFAULT_INFO = { color = Color3.fromRGB(200, 200, 200), verdict = "UNKNOWN" }

local enabled = true
local lastErr = nil
local panel, line1, line2
local lastName = nil
local lastPriceText = nil

-- the game rebuilds its UI between lots, so resolve fresh every tick
local function resolve()
	local pg = Players.LocalPlayer:FindFirstChild("PlayerGui")
	local gui = pg and pg:FindFirstChild("DraftUI")
	local hud = gui and gui:FindFirstChild("HUD")
	local card = hud and hud:FindFirstChild("ObjectCard")
	if not (card and card:FindFirstChild("ObjectName") and hud:FindFirstChild("PricePanel")) then
		return nil
	end
	return {
		card = card,
		name = card.ObjectName,
		price = hud.PricePanel:FindFirstChild("AmountLabel"),
	}
end

local function buildPanel(parent)
	if panel and panel.Parent == parent then
		return
	end
	if panel then
		panel:Destroy()
	end
	local stale = parent:FindFirstChild("CharValueOverlay")
	if stale then
		stale:Destroy()
	end
	panel = Instance.new("Frame")
	panel.Name = "CharValueOverlay"
	panel.AnchorPoint = Vector2.new(0.5, 0)
	panel.Position = UDim2.new(0.5, 0, 0, 4)
	panel.Size = UDim2.new(1, -10, 0, 56)
	panel.BackgroundColor3 = Color3.fromRGB(12, 14, 18)
	panel.BackgroundTransparency = 0.1
	panel.BorderSizePixel = 0
	panel.ZIndex = 60
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = panel
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2
	stroke.Color = Color3.fromRGB(255, 210, 60)
	stroke.Parent = panel

	line1 = Instance.new("TextLabel")
	line1.BackgroundTransparency = 1
	line1.Position = UDim2.new(0, 8, 0, 4)
	line1.Size = UDim2.new(1, -16, 0.5, 0)
	line1.Font = Enum.Font.GothamBlack
	line1.TextSize = 22
	line1.TextScaled = false
	line1.TextXAlignment = Enum.TextXAlignment.Center
	line1.TextColor3 = Color3.fromRGB(255, 255, 255)
	line1.ZIndex = 61
	line1.Parent = panel

	line2 = Instance.new("TextLabel")
	line2.BackgroundTransparency = 1
	line2.Position = UDim2.new(0, 8, 0.5, 0)
	line2.Size = UDim2.new(1, -16, 0.5, -6)
	line2.Font = Enum.Font.GothamBold
	line2.TextSize = 16
	line2.TextXAlignment = Enum.TextXAlignment.Center
	line2.TextColor3 = Color3.fromRGB(200, 200, 200)
	line2.ZIndex = 61
	line2.Parent = panel

	panel.Parent = parent
end

local function parsePrice(text)
	if type(text) ~= "string" then
		return nil
	end
	local n = text:match("%$?([%d,]+)")
	if n then
		n = tonumber((n:gsub(",", "")))
	end
	return n
end

-- exact name match first, then fuzzy substring
local function lookup(name)
	if type(name) ~= "string" or #name == 0 then
		return nil
	end
	local n = name:lower()
	local best, bestLen
	for _, c in pairs(chars) do
		local cn = (c.name or c.display or ""):lower()
		if cn == n then
			return c
		end
		if cn:find(n, 1, true) or n:find(cn, 1, true) then
			if not bestLen or #cn < bestLen then
				best, bestLen = c, #cn
			end
		end
	end
	return best
end

local function update()
	if not enabled then
		return
	end
	local ui = resolve()
	if not ui then
		if panel then
			panel.Visible = false
		end
		lastName, lastPriceText = nil, nil
		return
	end
	local name = ui.name.Text
	local priceText = ui.price and ui.price.Text or ""
	if name == lastName and priceText == lastPriceText and panel and panel.Parent == ui.card then
		return
	end
	lastName = name
	lastPriceText = priceText

	if type(name) ~= "string" or #name == 0 then
		if panel then
			panel.Visible = false
		end
		return
	end
	local c = lookup(name)
	buildPanel(ui.card)
	panel.Visible = true
	if not c then
		line1.Text = "? " .. name
		line1.TextColor3 = Color3.fromRGB(200, 200, 200)
		line2.Text = "not in database"
		line2.TextColor3 = Color3.fromRGB(160, 160, 160)
		return
	end
	local tier = tostring(c.tier or "?")
	local info = TIER_INFO[tier] or DEFAULT_INFO
	local value = tonumber(c.value) or tonumber(c.worth) or 0
	line1.Text = string.format("%s  %s  |  VALUE %d", tier, (c.name or c.display or name), value)
	line1.TextColor3 = info.color
	local price = parsePrice(priceText)
	local priceNote
	if price then
		if value - price >= 8 then
			priceNote = string.format("steal — bid up to ~$%d", value - 2)
		elseif price > value then
			priceNote = "overpriced — PASS"
		elseif price >= value - 4 then
			priceNote = "fair price — be careful"
		else
			priceNote = "decent price"
		end
	end
	line2.Text = info.verdict .. (priceNote and ("  |  $" .. price .. " → " .. priceNote) or "")
	line2.TextColor3 = info.color
end

task.spawn(function()
	while true do
		task.wait(0.25)
		local ok, err = pcall(update)
		lastErr = ok and nil or tostring(err)
		_G.CVO_DEBUG = { ticks = (_G.CVO_DEBUG and _G.CVO_DEBUG.ticks or 0) + 1, enabled = enabled, lastName = lastName, err = lastErr }
	end
end)

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.RightControl then
		enabled = not enabled
		if panel then
			panel.Visible = enabled
		end
		if not enabled then
			lastName, lastPriceText = nil, nil
		end
	end
end)

return "Character value overlay loaded"
