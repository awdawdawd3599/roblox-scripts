-- RoChess! Best-Move Helper (v2)
-- Picks from the LIVE engine's legal moves only, verified against your color.
-- Uses VortexBot server engine (depth ~19, opponent replies included) with local Bot fallback.
-- Toggle: RightControl. Reload-safe: loading this file deactivates older copies.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Chess = ReplicatedStorage:WaitForChild("Chess")
local Engine = require(Chess:WaitForChild("Engine"))
local Bot = require(Chess:WaitForChild("Bot"))
local VortexBot = require(Chess:WaitForChild("VortexBot"))
local App = require(ReplicatedStorage:WaitForChild("ChessClient"):WaitForChild("App"))

_G.BM_GEN = (_G.BM_GEN or 0) + 1
local MYGEN = _G.BM_GEN

local GREEN = Color3.fromRGB(70, 255, 140)
local YELLOW = Color3.fromRGB(255, 210, 60)

local enabled = true
local thinking = false
local thinkingSince = 0
local lastSessionId = nil
local lastPly = -1
local label = nil

local function boardOk()
	local b = App.board
	return type(b) == "table" and b.frame ~= nil and b.frame.Parent ~= nil
end

local function ensureLabel()
	if not boardOk() then
		return nil
	end
	local frame = App.board.frame
	if label and label.Parent == frame then
		return label
	end
	if label then
		label:Destroy()
	end
	label = Instance.new("TextLabel")
	label.Name = "BestMoveLabel"
	label.AnchorPoint = Vector2.new(0.5, 1)
	label.Position = UDim2.new(0.5, 0, -0.02, -6)
	label.Size = UDim2.new(0.92, 0, 0.075, 0)
	label.BackgroundColor3 = Color3.fromRGB(18, 20, 26)
	label.BackgroundTransparency = 0.25
	label.TextColor3 = GREEN
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.ZIndex = 50
	label.Text = ""
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = label
	label.Parent = frame
	return label
end

local function setLabel(text)
	local lb = ensureLabel()
	if lb then
		lb.Text = text
	end
end

local function clearHighlights()
	local b = App.board
	if type(b) ~= "table" then
		return
	end
	b:setTint("bmFrom", nil)
	b:setTint("bmTo", nil)
	b:setArrow("bmArrow", nil)
end

-- engine boardArray is a1..h8; view indices match unless the board is flipped
local function detectFlipped(arr)
	local b = App.board
	local pos = type(b) == "table" and b.position or nil
	if type(pos) ~= "table" then
		return false
	end
	local same, rev = 0, 0
	for i = 1, 64 do
		local pv = pos[i]
		if pv ~= nil then
			if pv == arr[i] then
				same += 1
			end
			if pv == arr[65 - i] then
				rev += 1
			end
		end
	end
	return rev > same
end

local function sqFR(name)
	return string.byte(name) - 97, tonumber(string.sub(name, 2, 2)) - 1 -- a=0 ... h=7
end

local function viewSq(f, r, flipped)
	if flipped then
		return (7 - r) * 8 + (7 - f) + 1
	end
	return r * 8 + f + 1
end

local function showBest(uci, san, info)
	if not boardOk() then
		return
	end
	local s = App.session
	local b = App.board
	local arr = s.engine:boardArray()
	local flipped = detectFlipped(arr)
	local f1, r1 = sqFR(string.sub(uci, 1, 2))
	local f2, r2 = sqFR(string.sub(uci, 3, 4))
	local fromView, toView = viewSq(f1, r1, flipped), viewSq(f2, r2, flipped)
	b:setTint("bmFrom", fromView, YELLOW, 0.4)
	b:setTint("bmTo", toView, GREEN, 0.4)
	b:setArrow("bmArrow", fromView, toView, GREEN, 0.1)

	local extra = ""
	if type(info) == "table" then
		if info.book then
			extra = "  |  book"
		elseif type(info.score) == "number" then
			extra = string.format("  |  eval %+.2f  depth %s", info.score / 100, tostring(info.depth or "?"))
		end
	end
	setLabel(("Best: %s  (%s)%s"):format(san, uci, extra))
end

local function analyze(s)
	local startFen = s.startFen or Engine.START_FEN
	local persona = { rating = 3000, noise = 0, blunder = 0, time = 2.5 }
	local uci, info = VortexBot.think(startFen, s.ucis, persona, nil)
	if type(uci) ~= "string" then
		uci, info = Bot.think(startFen, s.ucis, persona, nil)
	end
	if type(uci) ~= "string" then
		return nil
	end
	-- hard legality gate against the LIVE engine + my color
	local live = s.engine
	if live == nil or live.side ~= s.myColor then
		return nil
	end
	local legal, legalCount = {}, 0
	for _, m in ipairs(live:legalMoves()) do
		legal[live:moveToUci(m)] = true
		legalCount += 1
	end
	if legalCount == 0 or not legal[uci] then
		return nil
	end
	local ok, san = pcall(function()
		local te = Engine.new(startFen)
		for _, m in ipairs(s.ucis) do
			te:playUci(m)
		end
		local mv = te:moveFromUci(uci)
		return mv and te:moveToSan(mv) or uci
	end)
	return uci, ok and san or uci, info
end

task.spawn(function()
	while _G.BM_GEN == MYGEN do
		task.wait(0.4)
		if thinking and os.clock() - thinkingSince > 20 then
			thinking = false -- watchdog: never get stuck again
		end
		local ok, err = pcall(function()
			local s = App.session
			if enabled and type(s) == "table" and s.engine ~= nil and not s.over then
				local myTurn = s.engine.side == s.myColor
				if s ~= lastSessionId or #s.ucis ~= lastPly then
					lastSessionId = s
					lastPly = #s.ucis
					clearHighlights()
					if myTurn and not thinking then
						thinking = true
						thinkingSince = os.clock()
						task.spawn(function()
							local ok2, err2 = pcall(function()
								local uci, san, info = analyze(s)
								if uci then
									showBest(uci, san, info)
								else
									setLabel("Best: none (no legal moves)")
								end
							end)
							thinking = false
							if not ok2 then
								setLabel("helper: " .. tostring(err2))
							end
						end)
					end
				end
			else
				if lastSessionId ~= nil then
					clearHighlights()
					setLabel("")
				end
				lastSessionId = nil
				lastPly = -1
			end
		end)
		if not ok then
			thinking = false
			setLabel("helper error: " .. tostring(err))
		end
	end
end)

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.RightControl then
		enabled = not enabled
		if enabled then
			lastPly = -1
		else
			clearHighlights()
			setLabel("Best-move helper OFF (RightControl to enable)")
		end
	end
end)

return ("BestMove helper v2 loaded (gen %d)"):format(MYGEN)
