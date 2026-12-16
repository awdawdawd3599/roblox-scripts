-- knockout-auto-timing.luau
-- Knockout Legends: automatically hits PERFECT on shot meters.
-- WindUI panel with an ON/OFF switch and a timing offset slider.
--
-- Timing logic is copied from the game's own dev auto-shot inside MeterUI.
-- It uses the game's Meter.timeTo() prediction and the real press()/release()
-- functions, so the lock travels through the same path as a genuine shot.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local localPlayer = Players.LocalPlayer
local playerScripts = localPlayer:WaitForChild("PlayerScripts")
local MeterUI = require(playerScripts:WaitForChild("Client"):WaitForChild("MeterUI"))
local Meter = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Meter"))

----- Lifecycle -----
-- Running the script again stops the previous copy first.
local env = getgenv()
if env.KnockoutAutoTiming then
	env.KnockoutAutoTiming.stop()
end

local STATE = {}
do
	local running = true
	local connections = {}
	local cleanups = {}

	function STATE.alive()
		return running
	end

	function STATE.connect(signal, callback)
		table.insert(connections, signal:Connect(callback))
	end

	function STATE.onCleanup(callback)
		table.insert(cleanups, callback)
	end

	env.KnockoutAutoTiming = {
		stop = function()
			running = false
			for _, connection in connections do
				connection:Disconnect()
			end
			for _, callback in cleanups do
				callback()
			end
			env.KnockoutAutoTiming = nil
		end,
	}
end

----- Config -----
local ENABLED = true
local TIMING_OFFSET = 0
local TOGGLE_KEY = Enum.KeyCode.Insert
local POLL_INTERVAL = 0.02

----- State -----
local handled = {}
local lastMeterId = nil
local shotsLocked = 0

----- Helpers -----
local function currentState()
	if type(MeterUI.testCurrent) ~= "function" then
		return nil
	end
	local ok, result = pcall(MeterUI.testCurrent)
	if ok and type(result) == "table" then
		return result
	end
	return nil
end

-- Exact time from press to the perfect band, mirrored from the game's
-- Meter.timeTo() and its own dev auto-shot formula.
local function perfectHoldTime(stage, offset)
	local target = math.clamp((tonumber(stage.center) or 0.85) + offset, 0.02, 1)
	local ease = tonumber(stage.ease) or 1
	local t = (1 - (1 - target) ^ (1 / ease)) * (tonumber(stage.cycle) or 1.4) / 2

	if stage.pingPong then
		t += tonumber(stage.phase) or 0
	end
	if target >= 1 and not stage.pingPong then
		t += 0.15
	end
	return math.max(t, 0)
end

local function doShot(meter, stage)
	shotsLocked += 1
	local idx = meter.idx or 1
	local holdTime = perfectHoldTime(stage, TIMING_OFFSET)

	if stage.mode == "hold" then
		if meter.pressAt then
			-- The player is already holding the button. Just release at the
			-- right moment -- do NOT press again or the game ignores it.
			local waited = os.clock() - tonumber(meter.pressAt)
			if waited < holdTime then
				task.wait(holdTime - waited)
			end
		else
			-- Game's own dev auto-shot: settle, press, then release on target.
			task.wait(0.35)
			if type(MeterUI.testPress) == "function" then
				MeterUI.testPress()
			end
			task.wait(0.06)
			task.wait(math.max(holdTime - 0.06, 0))
		end

		if type(MeterUI.testRelease) == "function" then
			MeterUI.testRelease()
		end
	else
		-- Tap-style meter: the press itself locks, using time since stageStart.
		local want = 0
		local ok, predicted = pcall(Meter.timeTo, stage,
			math.clamp((tonumber(stage.center) or 0.85) + TIMING_OFFSET, 0.02, 1))
		if ok and tonumber(predicted) then
			want = tonumber(predicted)
		end
		local elapsed = os.clock() - (tonumber(meter.stageStart) or os.clock())
		if elapsed < want then
			task.wait(want - elapsed)
		end
		if type(MeterUI.testPress) == "function" then
			MeterUI.testPress()
		end
	end

	print(string.format(
		"[AutoTiming] stage %d locked after %.3fs at center %.3f (#%d)",
		idx, holdTime, tonumber(stage.center) or 0.85, shotsLocked
	))
end

----- UI (WindUI) -----
local uiContainer = Instance.new("ScreenGui")
uiContainer.Name = "AutoTimingUI"
uiContainer.ResetOnSpawn = false
uiContainer.DisplayOrder = 999
uiContainer.Parent = gethui() or game:GetService("CoreGui")

local function liftUI()
	-- WindUI sets its own ScreenGui DisplayOrder to -99999, which buries
	-- the panel behind the game's UI. Force everything we own to the top.
	if not uiContainer.Parent then
		return
	end
	uiContainer.DisplayOrder = 999
	for _, child in uiContainer:GetDescendants() do
		if child:IsA("ScreenGui") then
			child.DisplayOrder = 999
		end
	end
end

local timingToggle = nil
local ok, WindUI = pcall(function()
	return loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()
end)

if ok and type(WindUI) == "table" then
	pcall(function() WindUI:SetParent(uiContainer) end)

	local window = WindUI:CreateWindow({
		Title = "Auto Timing",
		Icon = "target",
		Author = "Knockout Legends",
		Size = UDim2.fromOffset(340, 250),
		Theme = "Dark",
		Resizable = false,
		HideSearchBar = true,
	})

	local tab = window:Tab({ Title = "Shooting", Icon = "crosshair" })

	timingToggle = tab:Toggle({
		Title = "Auto Timing",
		Desc = "Hit PERFECT on every shot meter",
		Value = ENABLED,
		Callback = function(state)
			ENABLED = state
			handled = {}
			lastMeterId = nil
			print("[AutoTiming] " .. (ENABLED and "ON" or "OFF"))
		end,
	})

	tab:Slider({
		Title = "Timing Offset",
		Desc = "Positive = release later",
		Value = { Min = -0.05, Max = 0.05, Default = 0 },
		Step = 0.005,
		Callback = function(value)
			TIMING_OFFSET = value
		end,
	})

	if type(tab.Button) == "function" then
		tab:Button({
			Title = "Reset shots counter",
			Callback = function()
				shotsLocked = 0
			end,
		})
	end

	task.defer(liftUI)
	task.delay(1, liftUI)
else
	warn("[AutoTiming] WindUI failed to load, running console-only. Error: " .. tostring(WindUI))
end

----- Keyboard toggle -----
STATE.connect(UserInputService.InputBegan, function(input, gameProcessed)
	if gameProcessed or input.KeyCode ~= TOGGLE_KEY then
		return
	end
	ENABLED = not ENABLED
	handled = {}
	lastMeterId = nil
	if timingToggle then
		pcall(function() timingToggle:Set(ENABLED) end)
	end
	print("[AutoTiming] " .. (ENABLED and "ON" or "OFF"))
end)

STATE.onCleanup(function()
	uiContainer:Destroy()
	print("[AutoTiming] stopped (" .. shotsLocked .. " shots locked)")
end)

print("[AutoTiming] loaded - WindUI panel + INSERT toggle. Shoot when the meter appears.")

----- Main loop -----
while STATE.alive() do
	if ENABLED then
		local meter = currentState()
		if meter and not meter.locked and meter.pressAt == nil and meter.gatherAt == nil then
			if meter.id ~= lastMeterId then
				lastMeterId = meter.id
				handled = {}
			end

			local idx = meter.idx or 1
			local stage = meter.stages and meter.stages[idx]
			local key = tostring(meter.id) .. ":" .. tostring(idx)

			if stage and handled[key] ~= true then
				handled[key] = true
				task.spawn(function()
					-- The game's dev auto-shot lets hold meters settle first.
					-- Tap meters must be pressed at an exact time since stageStart,
					-- so they cannot take that extra delay.
					if stage.mode == "hold" then
						task.wait(0.35)
					end
					if STATE.alive() and ENABLED then
						local live = currentState()
						if live == meter and not live.locked and live.pressAt == nil then
							doShot(live, live.stages[live.idx] or stage)
						end
					end
				end)
			end
		end
	end
	task.wait(POLL_INTERVAL)
end
