--[[
	Geekville autofarm
	Built against PlaceId 70636944406019, PlaceVersion 485.

	* Walks (or rides your skateboard) everywhere with pathfinding, steering round walls, cars,
	  police cars, NPCs and players as it goes. The game's server reverts teleports, and this
	  script does not try to get around that or any other check.
	* Presses the game's own prompts and buttons, the way you would.
	* Never buys anything and never targets other players.

	Controls (none of them need the mouse):
	  Right Ctrl      show / hide the menu. While it is open the mouse is freed and shown,
	                  even if the game locks it to the centre or hides it.
	  F6              start / stop farming
	  Up / Down       move the highlight in the menu      Enter  press the highlighted item
	  Left / Right    switch tab
	  W A S D         while held, you steer instead of the farm
	getgenv().GVFarm.destroy() (or More > Unload script) removes everything.
	Settings and the window position are saved to geekville_autofarm_settings.json.
]]

local BUILD = { PlaceId = 70636944406019, PlaceVersion = 485 }

if game.PlaceId ~= BUILD.PlaceId then
	warn("[GVFarm] This script is only for Geekville (place " .. BUILD.PlaceId .. ").")
	return
end

local env = getgenv()
if env.GVFarm then
	pcall(env.GVFarm.destroy)
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local PathfindingService = game:GetService("PathfindingService")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local VirtualUser = game:GetService("VirtualUser")
local VirtualInputManager = game:GetService("VirtualInputManager")
local HttpService = game:GetService("HttpService")
local ContextActionService = game:GetService("ContextActionService")

local lp = Players.LocalPlayer

local SusWorld = ReplicatedStorage:WaitForChild("SusWorld", 15)
local SusJobs = ReplicatedStorage:WaitForChild("SusJobs", 15)
local SusQuests = ReplicatedStorage:WaitForChild("SusQuests", 15)
local SusDevices = ReplicatedStorage:WaitForChild("SusDevices", 15)
local DeviceRemotes = SusDevices:WaitForChild("Remotes", 15)

local Clock = require(SusWorld.Clock)
local School = require(SusWorld.School)
local QuestConfig = require(SusQuests.Config)
local DeviceConfig = require(SusDevices.Config)

local JobEvent, JobInput = SusJobs.JobEvent, SusJobs.JobInput
local SchoolEvent, SchoolInput = SusWorld.SchoolEvent, SusWorld.SchoolInput
local QuestEvent, QuestInput = SusQuests.QuestEvent, SusQuests.QuestInput

local JOBS = { "Burger", "GeekEats", "Delivery", "None" }
local JOB_LABEL = { Burger = "Byte Burger", GeekEats = "GeekEats", Delivery = "Parcel Co.", None = "No job" }

-- World positions read from the PlaceVersion 485 instances.
-- Only used to walk towards an area that has not streamed in yet.
local FALLBACK = {
	BurgerBoard = Vector3.new(826, 5, 160),
	Grill = Vector3.new(794, 4, 148),
	Build = Vector3.new(811, 4, 148),
	Serve = Vector3.new(812, 5, 157),
	DepotBoard = Vector3.new(844, 5, 170),
	Pickup = Vector3.new(854, 4, 164),
	EatsPickup = Vector3.new(358, 5, 23),
	Snack = Vector3.new(907, 4, 274),
	Cafeteria = Vector3.new(901, 3, 266),
	Room1 = Vector3.new(752, 3, 322),
	Room2 = Vector3.new(812, 3, 322),
	Room3 = Vector3.new(872, 3, 322),
}

local settings = {
	running = false,
	job = "Burger",
	quests = true,
	deviceQuests = true,
	school = true,
	claim = true,
	curfew = true,
	antiAfk = true,
	skate = true, -- ride the skateboard on long trips
	sneakOut = true, -- when grounded, leave through the bedroom window if a trip needs to
	followCam = true, -- turn the camera to face where the farm is going
	hardUnlock = true, -- stop the game re-locking/hiding the mouse while the menu is open
	cursorDot = true, -- draw our own cursor dot while the menu is open
}

local SETTINGS_FILE = "geekville_autofarm_settings.json"
local SAVED_FIELDS = { "job", "quests", "deviceQuests", "school", "claim", "curfew", "antiAfk", "skate", "sneakOut", "followCam", "hardUnlock", "cursorDot" }
local windowSpot = nil -- { x, y } in pixels, nil = default spot

pcall(function()
	if not (isfile and isfile(SETTINGS_FILE)) then
		return
	end
	local data = HttpService:JSONDecode(readfile(SETTINGS_FILE))
	for _, field in SAVED_FIELDS do
		if data[field] ~= nil and type(data[field]) == type(settings[field]) then
			settings[field] = data[field]
		end
	end
	if not table.find(JOBS, settings.job) then
		settings.job = "Burger"
	end
	local spot = data.window
	if type(spot) == "table" and type(spot[1]) == "number" and type(spot[2]) == "number" then
		windowSpot = { spot[1], spot[2] }
	end
end)

local function saveSettings()
	pcall(function()
		if not writefile then
			return
		end
		local data = {}
		for _, field in SAVED_FIELDS do
			data[field] = settings[field]
		end
		data.window = windowSpot
		writefile(SETTINGS_FILE, HttpService:JSONEncode(data))
	end)
end

local alive = true
local run = 0 -- bumped on every start/stop so whatever is in progress gives up
local status = "Idle"
local history = {}
local connections = {}

local function log(message)
	if message == status then
		return
	end
	status = message
	table.insert(history, os.date("%H:%M:%S ") .. message)
	if #history > 80 then
		table.remove(history, 1)
	end
end

local function connect(signal, fn)
	table.insert(connections, signal:Connect(fn))
end

---------------------------------------------------------------------- basics

local function cancelled(token, interrupt)
	return token ~= run or (interrupt ~= nil and interrupt())
end

local function sleep(seconds, token)
	local untilTime = os.clock() + seconds
	while os.clock() < untilTime do
		if token ~= run then
			return false
		end
		task.wait(0.1)
	end
	return token == run
end

local function waitFor(predicate, timeout, token)
	local untilTime = os.clock() + timeout
	repeat
		if token ~= run then
			return false
		end
		if predicate() then
			return true
		end
		task.wait(0.1)
	until os.clock() > untilTime
	return false
end

local function character()
	local c = lp.Character
	local h = c and c:FindFirstChildOfClass("Humanoid")
	local r = c and c:FindFirstChild("HumanoidRootPart")
	if h and r and h.Health > 0 then
		return c, h, r
	end
	return nil
end

local function flat(v)
	return Vector3.new(v.X, 0, v.Z)
end

local function distanceTo(position)
	local _, _, r = character()
	return r and flat(r.Position - position).Magnitude or math.huge
end

local function money()
	local stats = lp:FindFirstChild("leaderstats")
	local value = stats and stats:FindFirstChild("Geekbucks")
	return value and value.Value or 0
end

local function promptPosition(prompt)
	local p = prompt.Parent
	if p:IsA("Attachment") then
		return p.WorldPosition
	end
	if p:IsA("BasePart") then
		return p.Position
	end
	if p:IsA("PVInstance") then
		return p:GetPivot().Position
	end
	-- parented to a Folder or similar: use the nearest part/model above it
	local holder = p:FindFirstAncestorWhichIsA("PVInstance")
	return holder and holder:GetPivot().Position or Vector3.zero
end

---------------------------------------------------------------------- walking

local function homePlot()
	local map = workspace:FindFirstChild("Map")
	local residential = map and map:FindFirstChild("Residential")
	local plots = residential and residential:FindFirstChild("Plots")
	return plots and plots:FindFirstChild(("Plot%02d"):format(lp:GetAttribute("HomePlot") or 0))
end

local function homePrompt(name, ancestor)
	local plot = homePlot()
	if not plot then
		return nil
	end
	for _, d in plot:GetDescendants() do
		if d:IsA("ProximityPrompt") and d.Name == name and (not ancestor or d:FindFirstAncestor(ancestor)) then
			return d
		end
	end
	return nil
end

-- devices out in public get you fined; a board is only kept out while we are riding it on purpose
local function stowRiskyTools(keepBoard)
	local c, h = character()
	if not c then
		return
	end
	for _, tool in c:GetChildren() do
		if tool:IsA("Tool") and (tool:GetAttribute("DeviceType") or (tool:GetAttribute("Skateboard") and not keepBoard)) then
			h:UnequipTools()
			return
		end
	end
end

---------------------------------------------------------------------- steering + obstacle radar
-- Walking and riding both steer by setting a direction every frame (Humanoid:Move, called just
-- after the player's own control script), so they react to what the path planner can't see.
-- * Walls the path cuts close to: whisker rays at waist and head height slide you along them
--   (both have to hit, so curbs and stairs don't count as walls).
-- * Cars and police cars (workspace.Traffic): anchored models gliding along fixed routes at
--   about 26 and 36 studs/s, on 25-stud roads with a lane 5.5 studs either side of the middle
--   and 8-stud sidewalks. They have no collision, but walking through traffic gives a bot away,
--   so on foot you wait at the kerb or step out of the lane, and on the board you swing round
--   behind them. Police get a wider berth, and a much wider one after curfew.
-- * NPCs (workspace.SusNPCs, anchored and moved by script) and other players: passed on one side.
-- Measured at PlaceVersion 541.

local STEER_STEP = "GVFarmSteer"
local steerDirection = nil -- nil = leave the humanoid alone; Vector3.zero = stand still (coast on the board)
local travelNote = nil -- what the radar is reacting to right now; shown under the status
local traceLog = nil -- a table while tracing (GVFarm.trace): ride and follow add a line every 0.25 s

do
	local MOVE_KEYS = { Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D }
	RunService:BindToRenderStep(STEER_STEP, Enum.RenderPriority.Input.Value + 1, function()
		if not steerDirection then
			return
		end
		if not UserInputService:GetFocusedTextBox() then
			for _, key in MOVE_KEYS do
				if UserInputService:IsKeyDown(key) then
					return -- you're steering yourself
				end
			end
		end
		local c = lp.Character
		local h = c and c:FindFirstChildOfClass("Humanoid")
		if h then
			h:Move(steerDirection, false)
		end
	end)
end

local function stopSteering()
	steerDirection = nil
	travelNote = nil
	local _, h = character()
	if h then
		h:Move(Vector3.zero, false)
	end
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.RespectCanCollide = true -- cars, NPC limbs and other walk-through parts don't block

local function castFromHere(origin, direction)
	rayParams.FilterDescendantsInstances = { lp.Character }
	return workspace:Raycast(origin, direction, rayParams)
end

local navigate -- (position, desired, speed, onBoard, reach) -> direction, or nil to wait; and a note
local noteTravel -- (note) shows what the radar is reacting to, and logs the traffic ones
do
	local SELF_RADIUS = 1.2
	local tracked, lastSeen, scannedAt = {}, {}, os.clock()
	local shapes = setmetatable({}, { __mode = "k" })
	local passSide = 0 -- the side we're passing people on, kept until they're clear
	local lastNote, lastNoteAt = nil, 0

	-- a car's footprint, measured once: its box relative to the pivot, half width, half length
	local function carShape(car)
		local shape = shapes[car]
		if not shape then
			local box, size = car:GetBoundingBox()
			shape = { offset = car:GetPivot():ToObjectSpace(box), halfWidth = size.X / 2, halfLength = size.Z / 2 }
			shapes[car] = shape
		end
		return shape
	end

	-- everything that moves near you, with a velocity worked out from the previous scan
	local function scan()
		local _, _, r = character()
		local now = os.clock()
		local elapsed = now - scannedAt
		local list, seen = {}, {}
		if r then
			local me = r.Position
			local function track(key, frame, halfWidth, halfLength, isCar, police)
				local position = frame.Position
				if flat(position - me).Magnitude > 160 then
					return
				end
				local before = lastSeen[key]
				local velocity = Vector3.zero
				if before and elapsed > 0.02 and elapsed < 0.7 then
					velocity = flat(position - before) / elapsed
					if velocity.Magnitude > 80 then
						velocity = Vector3.zero -- jumped back to the start of its route
					end
				end
				seen[key] = position
				local look = flat(frame.LookVector)
				look = look.Magnitude > 0.1 and look.Unit or Vector3.new(0, 0, -1)
				table.insert(list, {
					position = flat(position),
					y = position.Y,
					velocity = velocity,
					look = look,
					right = Vector3.new(-look.Z, 0, look.X),
					halfWidth = halfWidth,
					halfLength = halfLength,
					car = isCar,
					police = police,
				})
			end
			local traffic = workspace:FindFirstChild("Traffic")
			if traffic then
				for _, car in traffic:GetChildren() do
					if car:IsA("Model") then
						local shape = carShape(car)
						track(car, car:GetPivot() * shape.offset, shape.halfWidth, shape.halfLength, true, car:GetAttribute("Police") == true)
					end
				end
			end
			local npcs = workspace:FindFirstChild("SusNPCs")
			if npcs then
				for _, npc in npcs:GetChildren() do
					local root = npc:FindFirstChild("HumanoidRootPart")
					if root then
						track(npc, root.CFrame, 1.2, 1.2, false, false)
					end
				end
			end
			for _, player in Players:GetPlayers() do
				local root = player ~= lp and player.Character and player.Character:FindFirstChild("HumanoidRootPart")
				if root then
					track(player, root.CFrame, 1.2, 1.2, false, false)
				end
			end
		end
		tracked, lastSeen, scannedAt = list, seen, now
	end

	task.spawn(function()
		while alive do
			pcall(scan)
			task.wait(steerDirection and 0.1 or 0.5)
		end
	end)

	-- the smallest gap between you and o's footprint over the next `horizon` seconds if you move at
	-- `velocity` and it keeps going; and how many seconds away that is
	local function closest(o, here, velocity, horizon, lag)
		local best, at = math.huge, 0
		for t = 0, horizon, 0.2 do
			local rel = here + velocity * t - (o.position + o.velocity * (t + lag))
			local x = math.max(math.abs(rel:Dot(o.right)) - o.halfWidth, 0)
			local z = math.max(math.abs(rel:Dot(o.look)) - o.halfLength, 0)
			local gap = math.sqrt(x * x + z * z) - SELF_RADIUS
			if gap < best then
				best, at = gap, t
			end
		end
		return best, at
	end

	local WHISKERS = { 0, math.rad(35), -math.rad(35) }

	-- slides a direction along walls close ahead instead of into them
	local function wallSlide(position, direction, reach)
		if reach < 0.5 then
			return direction
		end
		local low, high = position - Vector3.new(0, 1, 0), position + Vector3.new(0, 1.5, 0)
		local push, front = Vector3.zero, nil
		for i, angle in WHISKERS do
			local ray = CFrame.Angles(0, angle, 0):VectorToWorldSpace(direction) * (i == 1 and reach or reach * 0.7)
			local hit = castFromHere(low, ray)
			if hit and math.abs(hit.Normal.Y) < 0.5 and castFromHere(high, ray) then
				local normal = flat(hit.Normal)
				if normal.Magnitude > 0.01 then
					normal = normal.Unit
					push += normal * (1 - hit.Distance / ray.Magnitude)
					if i == 1 then
						front = normal
					end
				end
			end
		end
		if front then
			local along = direction - front * direction:Dot(front)
			if along.Magnitude > 0.1 then
				direction = along.Unit
			end
		end
		local result = direction + push * 0.8
		return result.Magnitude > 0.05 and result.Unit or direction
	end

	-- desired: flat unit vector along the path. speed: how fast you'll go. reach: how far ahead
	-- walls matter (no further than the next waypoint; 0 skips them, e.g. for steps)
	function navigate(position, desired, speed, onBoard, reach)
		local here = flat(position)
		local lag = os.clock() - scannedAt
		local going = desired * speed
		local steer = Vector3.zero
		local hold, escaping, passing, note = false, false, false, nil
		-- out after curfew the police take you home if they see you: give them a much wider berth
		local hour = Clock.Hours()
		local policeMargin = (lp:GetAttribute("SusSneaking") or hour >= 22 or hour < 6) and 12 or 5
		for _, o in tracked do
			if math.abs(o.y - position.Y) > 12 or (o.position - here).Magnitude > (o.car and 140 or 40) then
				continue -- another floor, a bridge, a roof, or far away
			end
			local moving = o.velocity.Magnitude > 2
			local margin
			if o.car and moving then
				margin = o.police and policeMargin or 2.5
			else
				margin = onBoard and 2 or 1 -- people, and cars that have stopped
			end
			local horizon = (o.car and moving) and 2.5 or 1.5
			local gap, at = closest(o, here, going, horizon, lag)
			if gap >= margin then
				continue
			end
			if o.car and moving then
				local along = o.velocity.Unit
				if closest(o, here, Vector3.zero, horizon, lag) < margin then
					-- coming at you where you stand: get out of its lane, sideways
					local away = here - (o.position + o.velocity * lag)
					away -= along * away:Dot(along)
					if away.Magnitude < 0.3 then
						away = Vector3.new(-along.Z, 0, along.X)
						if away:Dot(desired) < 0 then
							away = -away
						end
					end
					steer += away.Unit * 3
					escaping = true
					note = o.police and "Police car coming: moving aside" or "Car coming: moving aside"
				elseif onBoard then
					-- swing round behind it while that's still roughly our way; otherwise wait for it
					local behind = o.position + o.velocity * lag - along * (o.halfLength + 6) - here
					if behind.Magnitude > 1 and behind.Unit:Dot(desired) > 0.3 then
						steer += (behind.Unit - desired) * 1.5
						note = note or (o.police and "Going behind a police car" or "Going behind a car")
					else
						hold = true
						note = note or (o.police and "Waiting for a police car to pass" or "Waiting for a car to pass")
					end
				else
					hold = true
					note = note or (o.police and "Waiting for a police car to pass" or "Waiting for a car to pass")
				end
			else
				-- a person or a stopped car: pass on one side, the same side until clear
				passing = true
				local sideways = Vector3.new(-desired.Z, 0, desired.X)
				if passSide == 0 then
					local towards = o.position + o.velocity * (lag + at) - (here + going * at)
					passSide = sideways:Dot(towards) > 0 and -1 or 1
				end
				local strength = math.clamp((margin - gap) / margin, 0.3, 1) * (at < 0.6 and 2 or 1.2)
				steer += sideways * passSide * strength
				note = note or (o.car and "Going round a stopped car" or "Going round someone")
			end
		end
		if not passing then
			passSide = 0
		end
		local direction = desired + steer
		direction = direction.Magnitude > 0.05 and direction.Unit or desired
		local wallReach = onBoard and 3 + speed * 0.3 or 2.2 + speed * 0.12
		direction = wallSlide(position, direction, math.min(wallReach, reach or math.huge))
		if hold and not escaping then
			return nil, note
		end
		return direction, note
	end

	function noteTravel(note)
		travelNote = note
		local now = os.clock()
		if note and note:find("car") and now - lastNoteAt > 5 and (note ~= lastNote or now - lastNoteAt > 20) then
			lastNote, lastNoteAt = note, now
			table.insert(history, os.date("%H:%M:%S ") .. note)
			if #history > 80 then
				table.remove(history, 1)
			end
		end
	end
end

---------------------------------------------------------------------- path planning
-- Agent sizes to try, widest first. A wide agent keeps clear of walls outdoors, but the school's
-- doorways and desk rows only fit a slim one (measured at PlaceVersion 541: radius 1.0 finds no way
-- out of a classroom, 0.8 does). Board paths get extra room and no jumps; the board turns on the
-- spot, so the narrower board path is fine when the roomy one fails.
-- Roads (Metro.Roads, Asphalt) cost extra: on foot you cross them and keep to the sidewalk, and the
-- board takes the sidewalk when it isn't much longer.
local WALK_RADII = { 1.5, 0.8 }
local BOARD_RADII = { 2.5, 1.5 }

-- partial = accept a path to the closest reachable spot when the exact one can't be reached
-- (a goal inside furniture, a counter, or the skatepark bowl)
local function tryPath(from, to, radius, board, partial)
	local path = PathfindingService:CreatePath({
		AgentRadius = radius,
		AgentHeight = 5,
		AgentCanJump = not board,
		WaypointSpacing = 6,
		SupportPartialPath = partial or nil,
		Costs = { Asphalt = board and 1.5 or 3 },
	})
	local ok = pcall(path.ComputeAsync, path, from, to)
	if not ok then
		return nil
	end
	local status = path.Status
	if status == Enum.PathStatus.Success or (partial and status == Enum.PathStatus.ClosestNoPath) then
		local points = path:GetWaypoints()
		return #points > 1 and points or nil
	end
	return nil
end

-- at most two path calculations, so a hard goal never leaves you standing still for seconds
local function computePath(from, to, wide)
	if wide then
		return tryPath(from, to, BOARD_RADII[1], true, false) or tryPath(from, to, BOARD_RADII[2], true, false)
	end
	return tryPath(from, to, WALK_RADII[1], false, false) or tryPath(from, to, WALK_RADII[2], false, true)
end

local function pathLength(points)
	local total = 0
	for i = 2, #points do
		total += (points[i].Position - points[i - 1].Position).Magnitude
	end
	return total
end

-- walks a path, steering round walls, traffic and people on the way. returns moved, finished
local function follow(points, token, interrupt)
	local moved = false
	local function quit(finished)
		stopSteering()
		return moved, finished
	end
	for i = 2, #points do
		local _, h, r = character()
		if not h then
			return quit(false)
		end
		local point = points[i]
		local target = point.Position
		local climbing = point.Action == Enum.PathWaypointAction.Jump or target.Y - r.Position.Y > 1
		if point.Action == Enum.PathWaypointAction.Jump then
			h.Jump = true
		end
		local segment = flat(target - points[i - 1].Position)
		local giveUp = os.clock() + 3
		local checkAt, last = os.clock() + 0.7, r.Position
		local stuckChecks, waited = 0, 0
		local lastFrame, nextTrace = os.clock(), 0
		while true do
			local offset = flat(target - r.Position)
			-- there, or already past it (dodging can carry you by a waypoint)
			if offset.Magnitude <= 2.5 or (segment.Magnitude > 0.5 and offset:Dot(segment) < 0 and offset.Magnitude < 6) then
				break
			end
			if cancelled(token, interrupt) then
				return quit(false)
			end
			local now = os.clock()
			local frame = now - lastFrame
			lastFrame = now
			if now > giveUp then
				return quit(false)
			end
			local direction, note = navigate(r.Position, offset.Unit, h.WalkSpeed, false, climbing and 0 or offset.Magnitude)
			noteTravel(note)
			if traceLog and now >= nextTrace then
				nextTrace = now + 0.25
				table.insert(traceLog, ("%.2f walk (%.0f,%.0f) wp%d/%d to(%.0f,%.0f) %s %s"):format(
					now, r.Position.X, r.Position.Z, i, #points, target.X, target.Z, direction and "go" or "wait", note or ""))
				if #traceLog > 3000 then
					table.remove(traceLog, 1)
				end
			end
			if direction then
				steerDirection = direction
				if now > checkAt then
					if (r.Position - last).Magnitude < 1.5 then
						stuckChecks += 1
						if stuckChecks >= 2 then
							return quit(false) -- walking into something: let walkTo plan a new path
						end
						h.Jump = true
					else
						stuckChecks = 0
					end
					checkAt, last = now + 0.7, r.Position
				end
			else
				-- letting traffic pass: stand still, and don't count the wait against this waypoint
				steerDirection = Vector3.zero
				waited += frame
				if waited < 12 then
					giveUp += frame
				end
				checkAt, last = now + 0.7, r.Position
			end
			task.wait()
			_, h, r = character()
			if not h then
				return quit(false)
			end
		end
		moved = true
	end
	return quit(true)
end

-- opens a closed door of your own house that is nearby; other doors are left alone
local function openHomeDoor(token, interrupt)
	local plot = homePlot()
	local _, h, r = character()
	if not plot or not h then
		return false
	end
	local best, bestDistance
	for _, d in plot:GetDescendants() do
		if d:IsA("ProximityPrompt") and d.Name == "DoorPrompt" and d.ActionText:find("^Open") and not d.ActionText:find("Locked") then
			local distance = (promptPosition(d) - r.Position).Magnitude
			if distance < 60 and (not bestDistance or distance < bestDistance) then
				best, bestDistance = d, distance
			end
		end
	end
	if not best then
		return false
	end
	if bestDistance > best.MaxActivationDistance - 1 then
		local position = promptPosition(best)
		local near = position + flat(r.Position - position).Unit * 3
		local points = computePath(r.Position, near)
		if points then
			follow(points, token, interrupt)
		else
			h:MoveTo(near)
			sleep(1.5, token)
		end
	end
	fireproximityprompt(best)
	return sleep(0.8, token)
end

---------------------------------------------------------------------- bedroom window
-- Grounded (SusGrounded) means your bedroom door is walled off until 6 AM, but the game puts a
-- prompt on your bedroom window (workspace.SusSneakWindow, at your SusWindowAt attribute;
-- SusWindowIn is the direction into the room). It says "Sneak out" from inside and "Climb in"
-- from outside, and moves you through. Out after curfew, SusSneaking is set and the police take
-- you home if they see you; the parents look in your room every 90 s. (PlaceVersion 541)

local function windowSpots()
	local at, inward = lp:GetAttribute("SusWindowAt"), lp:GetAttribute("SusWindowIn")
	if typeof(at) ~= "Vector3" or typeof(inward) ~= "Vector3" or inward.Magnitude < 0.5 then
		return nil
	end
	inward = flat(inward).Unit
	-- where to stand inside, and outside (SusWindowAt is the middle of the window, about 4 studs
	-- above where your root part is when you stand on the floor)
	local down = Vector3.new(0, 4, 0)
	return at + inward * 2.5 - down, at - inward * 2.5 - down
end

-- climbs through the bedroom window from where you're standing next to it; true once the game
-- has moved you through
local function climbWindow(token)
	local part = workspace:FindFirstChild("SusSneakWindow")
	local prompt = part and part:FindFirstChildOfClass("ProximityPrompt")
	local _, h, r = character()
	if not prompt or not h then
		return false
	end
	local before = r.Position
	fireproximityprompt(prompt)
	return waitFor(function()
		local _, _, now = character()
		return now ~= nil and (now.Position - before).Magnitude > 3
	end, 4, token)
end

-- grounded with the door walled off: cross the bedroom to the window and sneak out
local function sneakOut(token)
	local inside = windowSpots()
	local _, h = character()
	if not inside or not h then
		return false
	end
	log("Grounded: sneaking out of the window")
	h:MoveTo(inside)
	waitFor(function()
		local _, _, r = character()
		return r ~= nil and flat(r.Position - inside).Magnitude < 2
	end, 6, token)
	return climbWindow(token)
end

---------------------------------------------------------------------- skateboard travel
-- Facts from ReplicatedStorage.Skate (PlaceVersion 541):
-- * With no keys held, the Controller steers towards Humanoid.MoveDirection: within ~72 degrees
--   of the board it steers and pushes (full lock at 60), from 72 to 127 it steers without
--   pushing, and further round it brakes. Humanoid:Move always makes MoveDirection full length,
--   so there is no half push: to coast, we send no direction at all.
-- * It turns on the spot (3.1 rad/s standing still, 1.05 at 42 studs/s). A direction behind
--   the board is sent as "100 degrees round to that side" until it faces it, so the board spins
--   round instead of braking.
-- * Pushing tops out at 34 studs/s (walking is 16). Hitting a wall above 30 makes you bail for
--   2 s, so we cruise at 27 and slow down for sharp turns, traffic and the end of the trip.
-- * Humanoid:MoveTo stops setting MoveDirection once the board puts you in PlatformStand, so
--   the steering step above (Humanoid:Move every frame) drives it.
-- * Anything 0.9 to ~3 studs high just ahead (a curb) stops it dead unless you ollie.
-- * Riding puts you in the "Skaters" collision group, which doesn't collide with Default parts:
--   the board's own raycasts decide what you hit.

local SKATE_GET_ON = 50 -- only get on for trips at least this long
local SKATE_GET_OFF = 12 -- get off this far from the goal and walk the rest
local SKATE_CRUISE = 27 -- stay under the 30 studs/s wall-bail speed (first test bailed twice at ~37)
local skateRestUntil = 0 -- after a failed ride, walk for a bit before trying again
local boardIsOurs = false -- true while the script put you on the board

local SkateController
pcall(function()
	SkateController = require(ReplicatedStorage:WaitForChild("Skate", 5):WaitForChild("Controller", 5))
end)

local function findBoard()
	for _, container in { lp.Character, lp.Backpack } do
		if container then
			for _, tool in container:GetChildren() do
				if tool:IsA("Tool") and tool:GetAttribute("Skateboard") then
					return tool
				end
			end
		end
	end
	return nil
end

local function riding()
	local board = findBoard()
	return board ~= nil and board.Parent == lp.Character
end

local function boardState()
	if not SkateController then
		return nil
	end
	local ok, state = pcall(SkateController.GetState)
	return ok and state or nil
end

-- indoors (or under something big): 4 of 5 short rays straight up hit something. Roofs count
-- even when they have no collision.
local function underRoof(position)
	local hits = 0
	rayParams.RespectCanCollide = false
	for _, offset in { Vector3.zero, Vector3.new(6, 0, 0), Vector3.new(-6, 0, 0), Vector3.new(0, 0, 6), Vector3.new(0, 0, -6) } do
		if castFromHere(position + offset, Vector3.new(0, 35, 0)) then
			hits += 1
		end
	end
	rayParams.RespectCanCollide = true
	return hits >= 4
end

local function getOffBoard()
	stopSteering()
	if not boardIsOurs then
		return
	end
	boardIsOurs = false
	local _, h, r = character()
	if h and riding() then
		h:UnequipTools()
		h:MoveTo(r.Position)
		task.wait(0.5)
	end
end

local function restFromBoard(seconds)
	getOffBoard()
	skateRestUntil = os.clock() + seconds
end

local function wantBoard(distance, r)
	if not settings.skate or not SkateController or not findBoard() then
		return false
	end
	if riding() then
		return boardIsOurs and distance > SKATE_GET_OFF
	end
	return distance > SKATE_GET_ON and os.clock() >= skateRestUntil and not underRoof(r.Position)
end

-- turns on the spot to face along the path, then gets on
local function getOnBoard(towards, token)
	local board = findBoard()
	local _, h, r = character()
	if not board or not h then
		return false
	end
	local direction = flat(towards - r.Position)
	if direction.Magnitude > 1 then
		h:MoveTo(r.Position)
		r.CFrame = CFrame.lookAt(r.Position, r.Position + direction.Unit)
		task.wait()
	end
	h:EquipTool(board)
	boardIsOurs = true
	sleep(0.8, token)
	return riding()
end

-- an ollie through the board's own "SkatePop" action (press = start charging, release = pop)
local function ollie(hold)
	local state = boardState()
	if not state or state.mode ~= "ground" then
		return
	end
	local ok = pcall(function()
		ContextActionService:CallFunction("SkatePop", Enum.UserInputState.Begin, nil)
		task.wait(hold)
		ContextActionService:CallFunction("SkatePop", Enum.UserInputState.End, nil)
	end)
	if not ok then
		-- fall back to pressing Space
		VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.Space, false, game)
		task.wait(hold)
		VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.Space, false, game)
	end
end

-- something knee high just ahead that the board would stop dead at, but that isn't a wall
local function curbAhead(state, speed)
	local look, up = state.rot.LookVector, state.rot.UpVector
	local reach = 2 + speed * 0.3
	local low = castFromHere(state.pos + up * 0.9, look * reach)
	if not low or low.Normal:Dot(up) > 0.5 then
		return false
	end
	return castFromHere(state.pos + up * 3.2, look * (reach + 1.5)) == nil
end

-- what to feed the board so it heads along `want` (a flat unit vector) no faster than `limit`
local boardInput
do
	local steerDebt = 0
	function boardInput(state, want, limit)
		local look = flat(state.rot.LookVector)
		if look.Magnitude < 0.2 then
			return want
		end
		look = look.Unit
		local speed = flat(state.vel).Magnitude
		local angle = math.acos(math.clamp(look:Dot(want), -1, 1))
		local side = look:Cross(want).Y > 0 and 1 or -1
		-- slow down for sharp turns; for an about-turn, nearly stop and spin round on the spot
		if angle > 1.3 then
			limit = math.min(limit, 5)
		elseif angle > 0.7 then
			limit = math.min(limit, 13)
		elseif angle > 0.35 then
			limit = math.min(limit, 20)
		end
		if speed <= limit then
			if angle <= 1.2 then
				return want -- steer and push, like holding the stick that way
			end
			-- further round than it pushes: 100 degrees to that side is full lock without pushing
			-- (anything behind the board would brake it instead), so it spins round
			return CFrame.Angles(0, side * math.rad(100), 0):VectorToWorldSpace(look)
		end
		-- too fast, so never push. Full lock without pushing (80 degrees round) on a share of frames
		-- that matches the turn needed; the board smooths its steering, so that averages out to
		-- the right amount. Coast on the other frames, or brake if well over
		steerDebt += math.clamp(angle / math.rad(60), 0, 1)
		if steerDebt >= 1 then
			steerDebt -= 1
			return CFrame.Angles(0, side * math.rad(80), 0):VectorToWorldSpace(look)
		end
		if speed > limit + 3 then
			return -look -- pointing behind the board brakes it
		end
		return Vector3.zero -- no input at all: it coasts
	end
end

-- steep enough between two waypoints to be steps rather than a ramp the board can roll up
local function stepsBetween(a, b)
	local rise = b.Position.Y - a.Position.Y
	return b.Action == Enum.PathWaypointAction.Jump or (rise > 1.5 and rise / math.max(flat(b.Position - a.Position).Magnitude, 0.1) > 0.7)
end

-- rides a path, steering round walls, traffic and people. returns finished, and why it stopped
-- early ("stuck", "steps", "indoors", "bailed") or nil
local function ride(points, goal, token, interrupt)
	local index = 2
	local lastIndex, indexSince = index, os.clock()
	local stalledSince
	local bails, wasBailing = 0, false
	local lastOllie = 0
	local roofCheckAt = os.clock() + 0.5
	local nextTrace = 0
	local deadline = os.clock() + 90
	local function finish(...)
		stopSteering()
		return ...
	end
	while true do
		if cancelled(token, interrupt) or os.clock() > deadline then
			return finish(false, nil)
		end
		local _, h, r = character()
		local state = boardState()
		if not h or not riding() or not state then
			return finish(false, "stuck")
		end
		local position = r.Position
		local left = flat(goal - position).Magnitude
		if left <= SKATE_GET_OFF then
			return finish(true, nil)
		end

		-- after a bail the board gets you back up by itself; give up after a couple
		local bailing = state.mode == "bail" or state.mode == "getup"
		if bailing then
			if not wasBailing then
				bails += 1
				if bails >= 2 then
					return finish(false, "bailed")
				end
			end
			wasBailing = true
			steerDirection = nil
			stalledSince = nil
			indexSince = os.clock()
			task.wait(0.1)
			continue
		end
		wasBailing = false

		-- move on from waypoints we're next to or already past (dodging can carry you round one),
		-- then aim further down the path the faster we go
		local speed = flat(state.vel).Magnitude
		while index < #points do
			local toPoint = flat(points[index].Position - position)
			local leg = flat(points[index].Position - points[index - 1].Position)
			if toPoint.Magnitude < 6 + speed * 0.1 or (toPoint.Magnitude < 25 and toPoint:Dot(leg) < 0) then
				index += 1
			else
				break
			end
		end
		if index ~= lastIndex then
			lastIndex, indexSince = index, os.clock()
		elseif os.clock() - indexSince > 6 then
			return finish(false, "stuck") -- going round and round a point it can't reach
		end
		local aim = index
		while aim < #points and flat(points[aim].Position - position).Magnitude < 8 + speed * 0.35 do
			aim += 1
		end
		for i = math.max(index, 2), aim do
			if stepsBetween(points[i - 1], points[i]) then
				return finish(false, "steps")
			end
		end
		if index == #points and flat(points[index].Position - position).Magnitude < 6 then
			return finish(true, nil)
		end

		local toAim = flat(points[aim].Position - position)
		if toAim.Magnitude > 0.5 then
			local direction, note = navigate(position, toAim.Unit, math.max(speed, 12), true, toAim.Magnitude)
			noteTravel(note)
			local look = flat(state.rot.LookVector)
			look = look.Magnitude > 0.1 and look.Unit or toAim.Unit
			-- ease off towards the end, so getting off doesn't throw you forward
			local limit = math.clamp((left - SKATE_GET_OFF) * 0.9 + 6, 6, SKATE_CRUISE)
			if direction then
				steerDirection = boardInput(state, direction, limit)
			else
				-- letting traffic pass: brake to a stop and wait on the board
				steerDirection = speed > 2 and -look or Vector3.zero
				indexSince = os.clock()
			end
			if traceLog and os.clock() >= nextTrace then
				nextTrace = os.clock() + 0.25
				local function deg(v)
					return v and math.deg(math.acos(math.clamp(look:Dot(v), -1, 1))) or -1
				end
				local out = steerDirection == Vector3.zero and "coast" or ("%.0f"):format(deg(steerDirection))
				table.insert(traceLog, ("%.2f board (%.0f,%.0f) v%.0f lim%.0f wp%d/%d aim(%.0f,%.0f) path%.0f nav%.0f out%s %s"):format(
					os.clock(), position.X, position.Z, speed, limit, index, #points, points[aim].Position.X, points[aim].Position.Z,
					deg(toAim.Unit), deg(direction), out, note or ""))
				if #traceLog > 3000 then
					table.remove(traceLog, 1)
				end
			end

			if speed > 4 and os.clock() - lastOllie > 0.8 and curbAhead(state, speed) then
				lastOllie = os.clock()
				task.spawn(ollie, 0.12)
			end

			-- facing the way we want and pushing, but not moving: something low or narrow is in the way
			if direction and speed < 2.5 and look:Dot(direction) > 0.6 then
				stalledSince = stalledSince or os.clock()
				if os.clock() - stalledSince > 0.6 and os.clock() - lastOllie > 1.5 then
					lastOllie = os.clock()
					task.spawn(ollie, 0.3)
				end
				if os.clock() - stalledSince > 2.5 then
					return finish(false, "stuck")
				end
			else
				stalledSince = nil
			end
		end

		if os.clock() > roofCheckAt then
			roofCheckAt = os.clock() + 0.5
			if underRoof(position) then
				return finish(false, "indoors")
			end
		end
		task.wait()
	end
end

local travelling = 0 -- > 0 while walkTo is moving you; the follow camera uses it
local walkToInner

local function walkTo(goal, range, token, interrupt)
	travelling += 1
	local ok, arrived = pcall(walkToInner, goal, range, token, interrupt)
	travelling -= 1
	if not ok then
		getOffBoard()
		error(arrived, 0)
	end
	return arrived
end

function walkToInner(goal, range, token, interrupt)
	range = range or 5
	local failures = 0
	local boardBlocked = 0
	local deadline = os.clock() + 240
	local arrived = false
	while not cancelled(token, interrupt) and os.clock() < deadline do
		local _, h, r = character()
		if not h then
			break
		end
		if flat(r.Position - goal).Magnitude <= range and math.abs(r.Position.Y - goal.Y) < 9 then
			h:MoveTo(r.Position)
			arrived = true
			break
		end
		if h.Sit then
			h.Sit = false
			h.Jump = true
			sleep(0.6, token)
		end
		local offset = flat(goal - r.Position)
		local before = offset.Magnitude
		local board = wantBoard(before, r)
		stowRiskyTools(board)
		if not board then
			getOffBoard()
		end
		local target = goal
		if failures > 0 and before > 120 then
			target = r.Position + offset.Unit * 100
		end
		local points = computePath(r.Position, target, board)
		if board then
			-- only ride when the board's way (wider, no jumping) isn't the long way round: it's about
			-- 1.7 times walking speed, less the time to get on and off
			local walkPoints = computePath(r.Position, target, false)
			if not points or (walkPoints and pathLength(points) > pathLength(walkPoints) * 1.4) then
				if points then
					log("The board would go the long way round: walking")
				end
				restFromBoard(30)
				board = false
				points = walkPoints
			end
		end
		local progressed = false
		if not points and lp:GetAttribute("SusGrounded") and not lp:GetAttribute("SusSneaking") then
			-- the game walls off your bedroom door until 6 AM; only the window opens
			if settings.sneakOut and sneakOut(token) then
				continue -- out: plan the trip again from outside
			end
			log(settings.sneakOut and "Grounded: couldn't get out of the window" or "Grounded: locked in your room until 6 AM")
			break
		end
		if points then
			local finished
			if board then
				local ready = riding() or getOnBoard(points[math.min(#points, 4)].Position, token)
				local why
				if ready then
					log("Riding the skateboard")
					finished, why = ride(points, goal, token, interrupt)
				else
					why = "couldn't get on"
				end
				if why == "stuck" and boardBlocked < 2 then
					-- blocked: plan a fresh way from here and keep riding
					boardBlocked += 1
					log("Board blocked: finding another way")
				elseif why then
					local REASONS = { stuck = "it kept getting blocked", steps = "steps ahead", indoors = "going indoors", bailed = "bailed" }
					log("Off the board: " .. (REASONS[why] or why) .. ", walking")
					restFromBoard(why == "indoors" and 20 or 8)
				end
				finished = false -- always finish a trip on foot
			else
				-- walking: once you're outdoors with a long way still to go, stop and get the board out
				local nextBoardCheck = os.clock() + 1
				_, finished = follow(points, token, function()
					if interrupt and interrupt() then
						return true
					end
					if os.clock() < nextBoardCheck then
						return false
					end
					nextBoardCheck = os.clock() + 1
					local _, _, here = character()
					return here ~= nil and wantBoard(distanceTo(goal), here)
				end)
			end
			local after = distanceTo(goal)
			if finished and target == goal and after <= range + 5 then
				arrived = not cancelled(token, interrupt)
				break
			end
			progressed = after < before - 2
		else
			progressed = openHomeDoor(token, interrupt)
		end
		if progressed then
			failures = 0
		elseif not cancelled(token, interrupt) then
			failures += 1
			if failures >= 8 then
				log("Can't find a way there")
				break
			end
			_, h, r = character()
			if not h then
				break
			end
			if not riding() then
				-- shake loose on foot (on the board, the next ride turns it round instead)
				h.Jump = true
				h:MoveTo(r.Position + Vector3.new(math.random(-8, 8), 0, math.random(-8, 8)))
				sleep(0.8, token)
			end
		end
	end
	getOffBoard()
	return arrived
end

local function usePrompt(prompt, token, interrupt)
	if not prompt then
		return false
	end
	local range = math.max(3, prompt.MaxActivationDistance - 2.5)
	if not walkTo(promptPosition(prompt), range, token, interrupt) then
		return false
	end
	if not waitFor(function()
		return prompt.Enabled
	end, 3, token) then
		return false
	end
	fireproximityprompt(prompt)
	return true
end

---------------------------------------------------------------------- jobs

local job = { name = nil, task = nil, grill = nil, build = nil }
local jobPrompts = {}

connect(JobEvent.OnClientEvent, function(kind, a, b)
	if kind == "Task" then
		job.name, job.task = a, b
	elseif kind == "Grill" then
		job.grill = a
	elseif kind == "Build" then
		job.build = a
	elseif kind == "Paid" then
		log("Paid " .. tostring(a) .. " GB")
	elseif kind == "Fail" then
		log("Job: " .. tostring(a))
	elseif kind == "End" then
		job.name, job.task = nil, nil
	end
end)

local lastPromptScan = -math.huge

local function findJobPrompt(kind)
	local cached = jobPrompts[kind]
	if cached and cached:IsDescendantOf(workspace) then
		return cached
	end
	-- scanning the whole map is slow; when a prompt isn't streamed in, don't rescan every frame
	if os.clock() - lastPromptScan < 3 then
		return nil
	end
	lastPromptScan = os.clock()
	for _, d in workspace:GetDescendants() do
		if d:IsA("ProximityPrompt") then
			local tag = d:GetAttribute("SusJobPrompt")
			if tag then
				jobPrompts[tag] = d
			end
		end
	end
	cached = jobPrompts[kind]
	if cached and cached:IsDescendantOf(workspace) then
		return cached
	end
	return nil
end

local function useJobPrompt(kind, token, interrupt)
	local prompt = findJobPrompt(kind)
	if not prompt then
		if not walkTo(FALLBACK[kind], 8, token, interrupt) then
			return false
		end
		waitFor(function()
			prompt = findJobPrompt(kind)
			return prompt ~= nil
		end, 4, token)
	end
	return usePrompt(prompt, token, interrupt)
end

local function ensureShift(name, token, interrupt)
	if job.name == name and job.task then
		return true
	end
	-- on a different shift, or on one that started before this script loaded
	if (job.name and job.name ~= name) or (not job.name and lp:GetAttribute("SusJob")) then
		JobInput:FireServer("Quit")
		sleep(1.5, token)
		job.name, job.task = nil, nil
	end
	log("Starting a " .. JOB_LABEL[name] .. " shift")
	if name == "GeekEats" then
		if lp:GetAttribute("SusEatsDriver") ~= true then
			JobInput:FireServer("EatsSignUp")
			sleep(1.5, token)
		end
		JobInput:FireServer("EatsStart")
	elseif not useJobPrompt(name == "Burger" and "BurgerBoard" or "DepotBoard", token, interrupt) then
		return false
	end
	local started = waitFor(function()
		return job.name == name and job.task ~= nil
	end, 6, token)
	if not started then
		sleep(2, token)
	end
	return started
end

local GRILL_STATES = { RAW = true, SIZZLING = true, ["FLIP NOW!"] = true, ["BURNING!"] = true }

local function jobPanel(name, token)
	local hud = lp.PlayerGui:FindFirstChild("SusJobHUD")
	local panel = hud and hud:FindFirstChild(name)
	if panel and waitFor(function()
		return panel.Visible
	end, 3, token) then
		return panel
	end
	return nil
end

-- plays the grill minigame: press FLIP while the game's own meter says "FLIP NOW!"
local function playGrill(token)
	local panel = jobPanel("Grill", token)
	if not panel then
		return
	end
	task.wait(0.3)
	local button = panel:FindFirstChildOfClass("TextButton")
	local meter
	for _, d in panel:GetDescendants() do
		if d:IsA("TextLabel") and GRILL_STATES[d.Text] then
			meter = d
			break
		end
	end
	if not (button and meter) then
		log("Grill screen looks different, can't play it")
		return
	end
	local flips, deadline = 0, os.clock() + 30
	while panel.Visible and flips < 2 and os.clock() < deadline and token == run do
		if meter.Text == "FLIP NOW!" then
			firesignal(button.Activated)
			flips += 1
			task.wait(0.6)
		else
			task.wait()
		end
	end
end

local function playBuild(order, token)
	local panel = jobPanel("Build", token)
	if not panel then
		return
	end
	for _, layer in order.layers do
		if not sleep(0.35, token) then
			return
		end
		local button
		for _, d in panel:GetDescendants() do
			if d:IsA("TextButton") and d.Name == layer then
				button = d
				break
			end
		end
		if not button then
			log("Missing burger button " .. tostring(layer))
			return
		end
		firesignal(button.Activated)
	end
end

local function burgerStep(token, interrupt)
	if not ensureShift("Burger", token, interrupt) then
		return
	end
	local order = job.task
	if not order or order.kind ~= "order" then
		log("Waiting for an order")
		sleep(1, token)
		return
	end
	local function changed(check)
		return function()
			local now = job.task
			return not now or now.id ~= order.id or check(now)
		end
	end
	if order.cooked < order.patties then
		log(("Order #%s: grilling patty %d/%d"):format(tostring(order.id), order.cooked + 1, order.patties))
		job.grill = nil
		if useJobPrompt("Grill", token, interrupt) and waitFor(function()
			return job.grill ~= nil
		end, 4, token) then
			playGrill(token)
			waitFor(changed(function(now)
				return now.cooked > order.cooked
			end), 5, token)
		end
	elseif not order.built then
		log(("Order #%s: building the burger"):format(tostring(order.id)))
		job.build = nil
		if useJobPrompt("Build", token, interrupt) and waitFor(function()
			return job.build ~= nil
		end, 4, token) then
			playBuild(job.build, token)
			waitFor(changed(function(now)
				return now.built
			end), 5, token)
		end
	else
		log(("Order #%s: serving"):format(tostring(order.id)))
		if useJobPrompt("Serve", token, interrupt) then
			waitFor(changed(function()
				return false
			end), 5, token)
		end
	end
	sleep(0.4, token)
end

local function deliveryStep(name, token, interrupt)
	if not ensureShift(name, token, interrupt) then
		return
	end
	local current = job.task
	if not current then
		return
	end
	if current.kind == "pickup" then
		log("Going to pick up")
		if useJobPrompt(name == "GeekEats" and "EatsPickup" or "Pickup", token, interrupt) then
			waitFor(function()
				return job.task ~= current
			end, 5, token)
		end
	elseif current.kind == "deliver" and typeof(current.pos) == "Vector3" then
		log("Delivering to " .. tostring(current.label))
		if walkTo(current.pos, 7, token, interrupt) then
			sleep(0.4, token)
			JobInput:FireServer("Deliver")
			waitFor(function()
				return job.task ~= current
			end, 5, token)
		end
	else
		log("Waiting for an order")
		sleep(1, token)
	end
end

local function jobStep(name, token, interrupt)
	if name == "Burger" then
		burgerStep(token, interrupt)
	elseif name == "GeekEats" or name == "Delivery" then
		deliveryStep(name, token, interrupt)
	end
end

---------------------------------------------------------------------- school

local BANK_FILE = "geekville_quiz_answers.json"
local quiz = { current = nil, bank = {} }
local skippedClass = nil

pcall(function()
	if isfile(BANK_FILE) then
		quiz.bank = HttpService:JSONDecode(readfile(BANK_FILE))
	end
end)

-- facts shown on the game's own lesson boards: { words in the question, text of the right option }
local FACTS = {
	{ "largest ocean", "pacific" },
	{ "longest river", "nile" },
	{ "capital of japan", "tokyo" },
	{ "how many continents", "7" },
	{ "how many oceans", "5" },
	{ "equator", "0" },
	{ "everest", "8,849" },
	{ "highest mountain", "everest" },
	{ "tallest mountain", "everest" },
	{ "h2o", "water" },
	{ "h₂o", "water" },
	{ "value of pi", "3.14" },
	{ "building blocks of life", "cell" },
}

local function solveMath(question)
	local s = question:gsub("×", "*")
	s = s:gsub("÷", "/")
	s = s:gsub("−", "-")
	s = s:gsub("(%d)%s*[xX]%s*(%d)", "%1*%2")
	local added, total = s:match("[xX]%s*%+%s*(%d+)%s*=%s*(%d+)")
	if added then
		return tonumber(total) - tonumber(added)
	end
	local a, op, b = s:match("(%d+%.?%d*)%s*([%+%-%*/])%s*(%d+%.?%d*)")
	if not a then
		return nil
	end
	a, b = tonumber(a), tonumber(b)
	if op == "+" then
		return a + b
	elseif op == "-" then
		return a - b
	elseif op == "*" then
		return a * b
	elseif b ~= 0 then
		return a / b
	end
	return nil
end

local function pickAnswer(q)
	local known = quiz.bank[q.question]
	if known then
		for i, option in q.options do
			if option == known then
				return i, "learned"
			end
		end
	end
	local value = solveMath(q.question)
	if value then
		for i, option in q.options do
			if tonumber((option:match("-?%d+%.?%d*"))) == value then
				return i, "worked out"
			end
		end
	end
	local text = q.question:lower()
	for _, fact in FACTS do
		if text:find(fact[1], 1, true) then
			for i, option in q.options do
				local lower = option:lower()
				if lower == fact[2] or (#fact[2] > 2 and lower:find(fact[2], 1, true)) then
					return i, "fact"
				end
			end
		end
	end
	return math.random(#q.options), "guess"
end

connect(SchoolEvent.OnClientEvent, function(kind, data)
	if kind == "Quiz" and type(data) == "table" then
		quiz.current = data
		if not (settings.running and settings.school) then
			return
		end
		local token = run
		task.delay(1.5, function()
			if token ~= run or quiz.current ~= data then
				return
			end
			local choice, how = pickAnswer(data)
			log(("Test question %s/%s (%s)"):format(tostring(data.index), tostring(data.total), how))
			SchoolInput:FireServer("QuizAnswer", choice)
		end)
	elseif kind == "QuizFeedback" and quiz.current and type(data) == "table" and data.correct then
		local option = quiz.current.options[data.correct]
		if option then
			quiz.bank[quiz.current.question] = option
			pcall(function()
				writefile(BANK_FILE, HttpService:JSONEncode(quiz.bank))
			end)
		end
	end
end)

local function closeQuizScreen()
	local gui = lp.PlayerGui:FindFirstChild("SusQuiz")
	if gui and gui.Enabled then
		gui.Enabled = false
		pcall(function()
			RunService:UnbindFromRenderStep("SusQuizMouse")
		end)
	end
end

local function classKey(period)
	return Clock.Day() .. ":" .. period.Id
end

-- the period you should be walking to or sitting in, if its test isn't done yet
local function classDue()
	if not Clock.IsSchoolDay() then
		return nil
	end
	local hour = Clock.Hours()
	for _, period in School.Periods do
		if hour >= period.From - 0.4 and hour < period.To - 0.35 then
			local key = classKey(period)
			if lp:GetAttribute("SusQuizDone") ~= key and skippedClass ~= key then
				return period
			end
		end
	end
	return nil
end

local function freeSeat(room)
	local east = workspace:FindFirstChild("EastSide")
	local school = east and east:FindFirstChild("School")
	local rooms = school and school:FindFirstChild("Classrooms")
	local classroom = rooms and rooms:FindFirstChild("Classroom" .. room)
	local _, _, r = character()
	if not classroom or not r then
		return nil
	end
	local best, bestDistance
	for _, d in classroom:GetDescendants() do
		if d:IsA("Seat") and d.Name == "StudentSeat" and not d.Occupant then
			local distance = (d.Position - r.Position).Magnitude
			if not bestDistance or distance < bestDistance then
				best, bestDistance = d, distance
			end
		end
	end
	return best
end

local blockedReason -- defined with the scheduler

local function attendClass(period, token)
	local key = classKey(period)
	local room = School.ClassFor(lp.UserId, Clock.Weekday(), period.Id)
	local _, h = character()
	if not h then
		return
	end
	local function blocked()
		return blockedReason() ~= nil
	end
	local seated = h.SeatPart and h.SeatPart.Name == "StudentSeat" and h.SeatPart:FindFirstAncestor("Classroom" .. room)
	if not seated then
		log(period.Name .. ": walking to room " .. (100 + room))
		local seat = freeSeat(room)
		if not seat then
			if not walkTo(FALLBACK["Room" .. room], 8, token, blocked) then
				return
			end
			seat = freeSeat(room)
			if not seat then
				sleep(1, token)
				return
			end
		end
		if not walkTo(seat.Position + Vector3.new(0, 1, 0), 4, token, blocked) then
			return
		end
		log(period.Name .. ": waiting for the bell")
		if not waitFor(function()
			return Clock.Hours() >= period.From
		end, 45, token) then
			return
		end
		local prompt = seat:FindFirstChildWhichIsA("ProximityPrompt", true)
		if seat.Occupant or not prompt then
			return
		end
		fireproximityprompt(prompt)
		if not waitFor(function()
			return h.SeatPart ~= nil
		end, 3, token) then
			return
		end
	end
	log(period.Name .. ": taking the test")
	waitFor(function()
		return lp:GetAttribute("SusQuizDone") == key or Clock.Hours() >= period.To
	end, 90, token)
	if token ~= run then
		return
	end
	if lp:GetAttribute("SusQuizDone") ~= key then
		skippedClass = key
		log(period.Name .. ": no test showed up, moving on")
	end
	sleep(2.5, token)
	closeQuizScreen()
	h.Sit = false
	h.Jump = true
	sleep(0.8, token)
end

---------------------------------------------------------------------- quests

local quests = { state = nil, skipUntil = {}, watch = {} }
local visited, climbed, usedDevices = {}, {}, {}
local inhale = {}
local keysHeld = false

connect(QuestEvent.OnClientEvent, function(kind, data)
	if kind == "State" and type(data) == "table" then
		quests.state = data
	end
end)

connect(DeviceRemotes.InhaleState.OnClientEvent, function(kind, a, b, c, d)
	inhale[kind] = { a, b, c, d, at = os.clock() }
end)

local function syncQuests()
	QuestInput:FireServer("Sync")
end

local function skipQuest(quest, seconds, why)
	quests.skipUntil[quest.id] = os.clock() + seconds
	quests.watch[quest.id] = nil
	log(why)
end

local function claimRewards()
	local state = quests.state
	if not state then
		return
	end
	for _, tab in { "daily", "weekly" } do
		for index, quest in state[tab] or {} do
			if not quest.c and quest.p >= quest.goal then
				QuestInput:FireServer("Claim", tab, index)
				log("Claimed a " .. tab .. " quest")
				task.wait(0.8)
			end
		end
	end
	if state.bonus and state.bonus.ready then
		QuestInput:FireServer("ClaimBonus")
		log("Claimed the daily bonus")
	end
end

local function snackStep(token, interrupt, quest)
	local prompt
	local function find()
		for _, d in workspace:GetDescendants() do
			if d:IsA("ProximityPrompt") and d.ActionText == "Get a snack" then
				prompt = d
				return true
			end
		end
		return false
	end
	if not find() then
		if not walkTo(FALLBACK.Snack, 8, token, interrupt) or not find() then
			return
		end
	end
	if usePrompt(prompt, token, interrupt) then
		sleep(2, token)
		syncQuests()
		skipQuest(quest, 45, "Got a snack")
	end
end

-- used for both the "visit landmarks" and the "walk this far" quests
local function tourStep(token, interrupt)
	local _, _, r = character()
	if not r then
		return
	end
	local best, bestDistance
	for _, landmark in QuestConfig.Landmarks do
		if not visited[landmark[1]] then
			local distance = distanceTo(Vector3.new(landmark[2], 0, landmark[3]))
			if not bestDistance or distance < bestDistance then
				best, bestDistance = landmark, distance
			end
		end
	end
	if not best then
		table.clear(visited)
		return
	end
	log("Walking to " .. best[1])
	local reached = walkTo(Vector3.new(best[2], 4, best[3]), math.max(7, best[4] * 0.5), token, interrupt)
	if reached then
		visited[best[1]] = true
		sleep(2, token)
		syncQuests()
	elseif not cancelled(token, interrupt) then
		visited[best[1]] = true
	end
end

local function towersWithLadders()
	local list = {}
	local metro = workspace:FindFirstChild("Metro")
	local blocks = metro and metro:FindFirstChild("Blocks")
	if not blocks then
		return list
	end
	for _, block in blocks:GetChildren() do
		for _, tower in block:GetChildren() do
			local access = tower:FindFirstChild("RoofAccess")
			local ladder = access and access:FindFirstChild("RoofLadder")
			if ladder then
				table.insert(list, { tower = tower, ladder = ladder })
			end
		end
	end
	return list
end

local function roofStep(token, interrupt, quest)
	local best, bestDistance
	for _, entry in towersWithLadders() do
		if not climbed[entry.tower.Name] then
			local distance = distanceTo(entry.ladder:GetPivot().Position)
			if not bestDistance or distance < bestDistance then
				best, bestDistance = entry, distance
			end
		end
	end
	if not best then
		log("Heading downtown to find a roof ladder")
		if not walkTo(Vector3.new(-100, 4, -560), 15, token, interrupt) then
			skipQuest(quest, 600, "No roof ladder found")
		end
		return
	end
	local ladderFrame, ladderSize = best.ladder:GetBoundingBox()
	local towerFrame, towerSize = best.tower:GetBoundingBox()
	local ladderPosition = ladderFrame.Position
	local top = ladderPosition.Y + ladderSize.Y / 2
	local bottom = ladderPosition.Y - ladderSize.Y / 2
	local toCentre = flat(towerFrame.Position - ladderPosition)
	local inward
	if math.abs(toCentre.X) / towerSize.X > math.abs(toCentre.Z) / towerSize.Z then
		inward = Vector3.new(math.sign(toCentre.X), 0, 0)
	else
		inward = Vector3.new(0, 0, math.sign(toCentre.Z))
	end
	local foot = Vector3.new(ladderPosition.X, bottom + 3, ladderPosition.Z) - inward * 2.5

	log("Walking to " .. best.tower.Name)
	if not walkTo(foot, 2.5, token, interrupt) then
		if not cancelled(token, interrupt) then
			climbed[best.tower.Name] = true
		end
		return
	end
	log("Climbing " .. best.tower.Name)
	local started = os.clock()
	while token == run and os.clock() - started < 40 do
		local _, h, r = character()
		if not h or r.Position.Y > top + 1.5 then
			break
		end
		h:MoveTo(Vector3.new(ladderPosition.X, r.Position.Y, ladderPosition.Z) + inward * 3)
		task.wait(0.1)
	end
	local _, h, r = character()
	if not h or token ~= run then
		return
	end
	h:MoveTo(r.Position + inward * 7)
	sleep(1.2, token)
	climbed[best.tower.Name] = true
	if r.Position.Y < top - 3 then
		log("Couldn't climb " .. best.tower.Name)
		return
	end
	log("On the roof of " .. best.tower.Name)
	sleep(3, token)
	syncQuests()
	-- walk back over the edge by the ladder to get down
	started = os.clock()
	while token == run and os.clock() - started < 12 and r.Position.Y > bottom + 8 do
		h:MoveTo(Vector3.new(ladderPosition.X, r.Position.Y, ladderPosition.Z) - inward * 8)
		h.Jump = os.clock() - started > 2
		task.wait(0.2)
	end
end

local function watcherNearby()
	local _, _, r = character()
	if not r then
		return nil
	end
	local function near(model, range)
		return (model:GetPivot().Position - r.Position).Magnitude < range
	end
	local traffic = workspace:FindFirstChild("Traffic")
	if traffic then
		for _, car in traffic:GetChildren() do
			if car.Name:find("^Police") and near(car, 90) then
				return "police"
			end
		end
	end
	local npcs = workspace:FindFirstChild("SusNPCs")
	if npcs then
		for _, model in npcs:GetChildren() do
			if model:GetAttribute("SusStaff") and near(model, 60) then
				return "school staff"
			end
			if model:GetAttribute("SusParentOf") and near(model, 60) then
				return "a parent"
			end
		end
	end
	return nil
end

local function pickDevice(wantNew)
	local fallback
	for _, container in { lp.Character, lp.Backpack } do
		for _, tool in container:GetChildren() do
			if tool:IsA("Tool") and tool:GetAttribute("DeviceType") and (tool:GetAttribute("Battery") or 100) > 3 then
				if not wantNew or not usedDevices[tool.Name] then
					return tool
				end
				fallback = tool
			end
		end
	end
	if fallback then
		table.clear(usedDevices)
	end
	return fallback
end

local trickIndex, plainIndex = 1, nil
for i, trick in DeviceConfig.Tricks do
	if trick.Plain then
		plainIndex = i
	end
end

local unsafeCount = 0

local function deviceStep(token, interrupt, quest, info)
	local _, h = character()
	if not h then
		return
	end
	local watcher = watcherNearby()
	if watcher then
		stowRiskyTools()
		unsafeCount += 1
		log("Waiting: " .. watcher .. " nearby")
		if unsafeCount == 4 then
			log("Moving somewhere quieter")
			walkTo(Vector3.new(235, 4, -120), 20, token, interrupt)
		elseif unsafeCount > 20 then
			unsafeCount = 0
			skipQuest(quest, 600, "Nowhere safe for device quests right now")
		end
		sleep(2, token)
		return
	end
	unsafeCount = 0

	local tool = pickDevice(info.Stat == "devices")
	if not tool then
		skipQuest(quest, 600, "All devices are empty: charge them at home")
		return
	end
	if tool.Parent ~= lp.Character then
		h:UnequipTools()
		h:EquipTool(tool)
		if not sleep(1.3, token) then
			return
		end
	end

	local started = os.clock()
	log("Using " .. tool.Name .. " (" .. info.Title .. ")")
	tool:Activate()
	sleep(info.Stat == "bigHit" and 2.2 or 1.5, token)
	tool:Deactivate()
	if not waitFor(function()
		return inhale.InhaleResult ~= nil and inhale.InhaleResult.at > started
	end, 3, token) then
		sleep(2, token)
		return
	end
	usedDevices[tool.Name] = true

	local window = inhale.InhaleResult[3]
	local choice = info.Stat == "trick" and trickIndex or plainIndex
	if window and window > 0 and choice then
		sleep(0.3, token)
		local asked = os.clock()
		DeviceRemotes.TrickInput:FireServer("Select", choice)
		if choice == trickIndex and waitFor(function()
			return inhale.TrickBarBegin ~= nil and inhale.TrickBarBegin.at > asked
		end, 3, token) then
			local index, barStart = inhale.TrickBarBegin[1], inhale.TrickBarBegin[2]
			local bar = DeviceConfig.Tricks[index].Bar
			local stopAt = barStart + bar.BarTime * bar.Perfect.Center ^ (1 / (bar.Curve or 1))
			while workspace:GetServerTimeNow() < stopAt and token == run do
				RunService.Heartbeat:Wait()
			end
			DeviceRemotes.TrickInput:FireServer("Stop", workspace:GetServerTimeNow(), workspace.CurrentCamera.CFrame.LookVector)
			if waitFor(function()
				return inhale.TrickResult ~= nil and inhale.TrickResult.at > asked
			end, 3, token) then
				log("Trick: " .. tostring(inhale.TrickResult[1]))
			end
		end
	end
	sleep(2, token)
	syncQuests()
end

local function key(code, down)
	VirtualInputManager:SendKeyEvent(down, code, false, game)
end

local function releaseKeys()
	if not keysHeld then
		return
	end
	keysHeld = false
	for _, code in { Enum.KeyCode.W, Enum.KeyCode.D, Enum.KeyCode.Space } do
		key(code, false)
	end
end

-- skate and ollie quests: ride circles at the skatepark, popping as you go
local function skateStep(token, interrupt, quest)
	local park = Vector3.new(235, 4, -120)
	if distanceTo(park) > 45 then
		log("Walking to the skatepark")
		if not walkTo(park, 20, token, interrupt) then
			return
		end
	end
	local board
	for _, container in { lp.Character, lp.Backpack } do
		for _, tool in container:GetChildren() do
			if tool:IsA("Tool") and tool:GetAttribute("Skateboard") then
				board = tool
			end
		end
	end
	local _, h = character()
	if not board or not h then
		skipQuest(quest, 600, "No skateboard found")
		return
	end
	h:EquipTool(board)
	if not sleep(1.5, token) then
		return
	end
	log("Skating")
	local started = os.clock()
	keysHeld = true
	key(Enum.KeyCode.W, true)
	while os.clock() - started < 20 and not cancelled(token, interrupt) do
		key(Enum.KeyCode.D, true)
		sleep(0.7, token)
		key(Enum.KeyCode.D, false)
		key(Enum.KeyCode.Space, true)
		sleep(0.2, token)
		key(Enum.KeyCode.Space, false)
		sleep(0.9, token)
	end
	releaseKeys()
	h:UnequipTools()
	syncQuests()
end

local DEVICE_STATS = { hit = true, bigHit = true, devices = true, trick = true }

-- quiz is handled by the school routine, minutes by just staying in game,
-- bike and wheelie need an e-bike and are not automated
local HANDLERS = {
	burger = function(token, interrupt)
		burgerStep(token, interrupt)
	end,
	delivery = function(token, interrupt)
		deliveryStep(settings.job == "Delivery" and "Delivery" or "GeekEats", token, interrupt)
	end,
	earn = function(token, interrupt)
		jobStep(settings.job ~= "None" and settings.job or "Burger", token, interrupt)
	end,
	snack = snackStep,
	visit = tourStep,
	walk = tourStep,
	roof = roofStep,
	hit = deviceStep,
	bigHit = deviceStep,
	devices = deviceStep,
	trick = deviceStep,
	skate = skateStep,
	ollie = skateStep,
}

local function nextQuest()
	local state = quests.state
	if not state then
		return nil
	end
	for _, tab in { "daily", "weekly" } do
		for _, quest in state[tab] or {} do
			local info = QuestConfig.ById[quest.id]
			if info and not quest.c and quest.p < quest.goal and HANDLERS[info.Stat]
				and (settings.deviceQuests or not DEVICE_STATS[info.Stat])
				and os.clock() >= (quests.skipUntil[quest.id] or 0) then
				return quest, info
			end
		end
	end
	return nil
end

---------------------------------------------------------------------- scheduler

function blockedReason()
	if not character() then
		return "Waiting to respawn"
	end
	if lp:GetAttribute("SusDetention") then
		return "In detention: waiting it out"
	end
	-- grounded: wait in your room, unless you're already out of the window, or the farm is set to
	-- work through the night (curfew pause off) and may sneak out
	if lp:GetAttribute("SusGrounded") and not lp:GetAttribute("SusSneaking") and not (settings.sneakOut and not settings.curfew) then
		return "Grounded: waiting until morning"
	end
	for _, name in { "SusCaughtScene", "SusParentScene", "SusCutscene" } do
		local gui = lp.PlayerGui:FindFirstChild(name)
		if gui and gui.Enabled then
			return "Cutscene playing"
		end
	end
	return nil
end

local function curfewNow()
	local hour = Clock.Hours()
	return hour >= 21.8 or hour < 6
end

local function atByteBurger()
	local grill = findJobPrompt("Grill")
	return grill ~= nil and distanceTo(promptPosition(grill)) < 40
end

local function homeInside()
	local plot = homePlot()
	local house = plot and plot:FindFirstChild("House")
	return house and house:GetPivot().Position or nil
end

-- inside your house: within the House model's box (with a little slack) and under its roof.
-- (Just "near its middle" missed the far end of the bedroom: 24-28 studs from the pivot.)
local function atHome()
	local plot = homePlot()
	local house = plot and plot:FindFirstChild("House")
	local _, _, r = character()
	if not house or not r then
		return true -- can't tell: don't wander off looking for it
	end
	local box, size = house:GetBoundingBox()
	local rel = box:PointToObjectSpace(r.Position)
	local inBox = math.abs(rel.X) <= size.X / 2 + 2 and math.abs(rel.Z) <= size.Z / 2 + 2 and math.abs(rel.Y) <= size.Y / 2 + 4
	return inBox and underRoof(r.Position)
end

local function goHome(token)
	local door = homePrompt("DoorPrompt", "FrontDoor")
	local inside = homeInside()
	if not door or not inside then
		sleep(2, token)
		return
	end
	local function blocked()
		return blockedReason() ~= nil
	end
	local _, outside = windowSpots()
	if lp:GetAttribute("SusSneaking") and outside then
		-- out after curfew: back in the way you came, through your bedroom window
		if walkTo(outside, 2.5, token, blocked) then
			log("Climbing back in the window")
			climbWindow(token)
		end
		return
	end
	if not walkTo(promptPosition(door), 6, token, blocked) then
		return
	end
	if door.ActionText:find("^Open") and not door.ActionText:find("Locked") then
		fireproximityprompt(door)
		sleep(0.8, token)
	end
	walkTo(inside, 8, token, blocked)
end

local function tick(token)
	local reason = blockedReason()
	if reason then
		releaseKeys()
		log(reason)
		sleep(1.5, token)
		return
	end

	if settings.school then
		local period = classDue()
		if period then
			attendClass(period, token)
			return
		end
	end

	local function interrupt()
		return blockedReason() ~= nil
			or (settings.school and classDue() ~= nil)
			or (settings.curfew and curfewNow() and not atByteBurger())
	end

	if settings.curfew and curfewNow() then
		if settings.job == "Burger" and atByteBurger() then
			burgerStep(token, interrupt)
		elseif not atHome() then
			-- being out after curfew gets you caught; wait it out indoors instead
			log("Curfew: heading home")
			goHome(token)
		else
			log("Curfew: home, waiting until 6 AM")
			sleep(2, token)
		end
		return
	end

	if settings.quests then
		local quest, info = nextQuest()
		if quest then
			local watch = quests.watch[quest.id]
			if not watch or watch.p ~= quest.p then
				quests.watch[quest.id] = { p = quest.p, since = os.clock() }
			elseif os.clock() - watch.since > 360 then
				skipQuest(quest, 600, "No progress on '" .. info.Title .. "', trying it later")
				return
			end
			HANDLERS[info.Stat](token, interrupt, quest, info)
			return
		end
	end

	if settings.job ~= "None" then
		jobStep(settings.job, token, interrupt)
		return
	end

	log("Nothing left to do")
	sleep(2, token)
end

local startMoney = money()
local startedAt = os.clock()

local function stop()
	settings.running = false
	run += 1
	releaseKeys()
	local _, h, r = character()
	if h then
		h:MoveTo(r.Position)
	end
	task.spawn(getOffBoard)
	log("Stopped")
end

local function start()
	run += 1
	settings.running = true
	startMoney = money()
	startedAt = os.clock()
	table.clear(quests.watch)
	table.clear(quests.skipUntil)
	syncQuests()
	log("Started")
end

---------------------------------------------------------------------- walk to

local function npcPosition(name, fallback)
	return function()
		local npcs = workspace:FindFirstChild("SusNPCs")
		local model = npcs and npcs:FindFirstChild(name)
		return model and model:GetPivot().Position or fallback
	end
end

local function fixed(position)
	return function()
		return position
	end
end

local PLACES = {
	{ "My house", function()
		local prompt = homePrompt("DoorPrompt", "FrontDoor")
		return prompt and promptPosition(prompt)
	end },
	{ "My charger", function()
		local prompt = homePrompt("OutletPrompt")
		return prompt and promptPosition(prompt)
	end },
	{ "My classroom", function()
		local period = classDue() or School.Periods[1]
		return FALLBACK["Room" .. School.ClassFor(lp.UserId, Clock.Weekday(), period.Id)]
	end },
	{ "Cafeteria", fixed(FALLBACK.Cafeteria) },
	{ "GeekEats Hub", fixed(FALLBACK.EatsPickup) },
}
for _, landmark in QuestConfig.Landmarks do
	table.insert(PLACES, { landmark[1], fixed(Vector3.new(landmark[2], 4, landmark[3])) })
end
table.insert(PLACES, { "Coil dealer (Sparky)", npcPosition("Sparky", Vector3.new(127, 3, -101)) })
table.insert(PLACES, { "Mod body dealer (Rex)", npcPosition("Rex", Vector3.new(117, 3, -640)) })
table.insert(PLACES, { "Pod dealer (Juno)", npcPosition("Juno", Vector3.new(957, 3, 446)) })
table.insert(PLACES, { "Tip dealer (Marlo)", npcPosition("Marlo", Vector3.new(-140, 3, 585)) })
table.insert(PLACES, { "Sell mods (Alex)", npcPosition("Alex", Vector3.new(-35, 3, -18)) })

local function goTo(name)
	for _, place in PLACES do
		if place[1] == name then
			stop()
			local token = run
			task.spawn(function()
				local position = place[2]()
				if not position then
					log("Can't find " .. name)
					return
				end
				log("Walking to " .. name)
				if walkTo(position, 7, token) then
					log("Arrived: " .. name)
				end
			end)
			return true
		end
	end
	return false
end

---------------------------------------------------------------------- window
-- The whole window is built inside one function: Luau allows at most 200 locals per
-- function, and the farm code above already uses most of the main chunk's.

local destroy -- defined at the bottom
local ui = {} -- what the rest of the script needs from the window

local function buildWindow()

local gui = Instance.new("ScreenGui")
gui.Name = "GVFarm"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true -- so GUI pixels and mouse pixels line up
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 1000
gui.Parent = (gethui and gethui()) or lp:WaitForChild("PlayerGui")

local BACK = Color3.fromRGB(20, 18, 30)
local PANEL = Color3.fromRGB(30, 27, 45)
local ROW = Color3.fromRGB(42, 38, 62)
local OFF = Color3.fromRGB(72, 67, 96)
local ACCENT = Color3.fromRGB(140, 100, 245)
local GOOD = Color3.fromRGB(80, 200, 120)
local BAD = Color3.fromRGB(215, 75, 85)
local TEXT = Color3.fromRGB(245, 243, 255)
local DIM = Color3.fromRGB(165, 158, 195)
local WINDOW_SIZE = Vector2.new(300, 480)

local function make(class, props, parent)
	local object = Instance.new(class)
	for name, value in props do
		object[name] = value
	end
	object.Parent = parent
	return object
end

local function round(object, radius)
	make("UICorner", { CornerRadius = UDim.new(0, radius or 8) }, object)
	return object
end

local function noInput(object)
	pcall(function()
		object.Interactable = false
	end)
	return object
end

local function textLabel(parent, order, size, color, font)
	return make("TextLabel", {
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Text = "",
		Font = font or Enum.Font.Gotham,
		TextSize = size,
		TextColor3 = color,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		LayoutOrder = order,
	}, parent)
end

local window = round(make("Frame", {
	Name = "Window",
	Size = UDim2.fromOffset(WINDOW_SIZE.X, WINDOW_SIZE.Y),
	BackgroundColor3 = BACK,
	BorderSizePixel = 0,
	Active = true,
}, gui), 12)
make("UIStroke", { Color = ACCENT, Transparency = 0.55, Thickness = 1 }, window)
-- lets Roblox's own camera free the mouse in first person while the window is open
make("TextButton", { Size = UDim2.fromOffset(0, 0), BackgroundTransparency = 1, Text = "", Modal = true }, window)

local titleBar = make("Frame", { Size = UDim2.new(1, 0, 0, 40), BackgroundTransparency = 1, Active = true }, window)
local runDot = round(make("Frame", { Position = UDim2.fromOffset(14, 16), Size = UDim2.fromOffset(8, 8), BackgroundColor3 = OFF, BorderSizePixel = 0 }, titleBar), 4)
make("TextLabel", {
	Position = UDim2.fromOffset(30, 0),
	Size = UDim2.new(1, -80, 1, 0),
	BackgroundTransparency = 1,
	Text = "Geekville Farm",
	Font = Enum.Font.GothamBold,
	TextSize = 16,
	TextColor3 = TEXT,
	TextXAlignment = Enum.TextXAlignment.Left,
}, titleBar)
local hideButton = round(make("TextButton", {
	Position = UDim2.new(1, -38, 0, 8),
	Size = UDim2.fromOffset(28, 24),
	BackgroundColor3 = ROW,
	Text = "-",
	Font = Enum.Font.GothamBold,
	TextSize = 16,
	TextColor3 = TEXT,
}, titleBar), 6)

make("TextLabel", {
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 12, 1, -6),
	Size = UDim2.new(1, -24, 0, 16),
	BackgroundTransparency = 1,
	Text = "RCtrl hide  |  F6 start/stop  |  Arrows + Enter",
	Font = Enum.Font.Gotham,
	TextSize = 11,
	TextColor3 = DIM,
	TextXAlignment = Enum.TextXAlignment.Left,
}, window)

-- small button shown while the window is hidden
local pill = round(make("TextButton", {
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 16, 1, -16),
	Size = UDim2.fromOffset(170, 30),
	BackgroundColor3 = BACK,
	Text = "    Farm menu  (RCtrl)",
	Font = Enum.Font.GothamBold,
	TextSize = 12,
	TextColor3 = TEXT,
	Visible = false,
}, gui), 15)
make("UIStroke", { Color = ACCENT, Transparency = 0.55, Thickness = 1 }, pill)
local pillDot = round(make("Frame", { Position = UDim2.fromOffset(14, 11), Size = UDim2.fromOffset(8, 8), BackgroundColor3 = OFF, BorderSizePixel = 0 }, pill), 4)

---------------------------------------------------------------------- pages + keyboard navigation

local pages = {}
local currentPage = 1
local selected = 0 -- index of the highlighted item on the current page, 0 = none
local selection = make("UIStroke", { Color = TEXT, Thickness = 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border })

local tabBar = make("Frame", { Position = UDim2.fromOffset(10, 44), Size = UDim2.new(1, -20, 0, 30), BackgroundTransparency = 1 }, window)
make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, tabBar)

local function select(index, scroll)
	local page = pages[currentPage]
	local count = #page.items
	if count == 0 then
		selected = 0
		selection.Parent = nil
		return
	end
	selected = (index - 1) % count + 1
	local object = page.items[selected].object
	selection.Parent = object
	if scroll then
		local frame = page.frame
		local top = object.AbsolutePosition.Y - frame.AbsolutePosition.Y + frame.CanvasPosition.Y
		local bottom = top + object.AbsoluteSize.Y
		local view = frame.AbsoluteSize.Y
		if top < frame.CanvasPosition.Y then
			frame.CanvasPosition = Vector2.new(0, math.max(0, top - 6))
		elseif bottom > frame.CanvasPosition.Y + view then
			frame.CanvasPosition = Vector2.new(0, bottom - view + 6)
		end
	end
end

local function showPage(index)
	currentPage = index
	for i, page in pages do
		page.frame.Visible = i == index
		page.tab.BackgroundColor3 = i == index and ACCENT or ROW
		page.tab.TextColor3 = i == index and TEXT or DIM
	end
	selected = 0
	selection.Parent = nil
end

for i, name in { "Farm", "Walk to", "More" } do
	local frame = make("ScrollingFrame", {
		Position = UDim2.fromOffset(10, 82),
		Size = UDim2.new(1, -20, 1, -110),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = ACCENT,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
	}, window)
	make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, frame)
	-- room for the highlight outline, which is drawn outside each item
	make("UIPadding", { PaddingTop = UDim.new(0, 3), PaddingBottom = UDim.new(0, 4), PaddingLeft = UDim.new(0, 3), PaddingRight = UDim.new(0, 9) }, frame)
	local tab = round(make("TextButton", {
		Size = UDim2.new(1 / 3, -4, 1, 0),
		BackgroundColor3 = ROW,
		Text = name,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = DIM,
		LayoutOrder = i,
	}, tabBar), 7)
	pages[i] = { frame = frame, tab = tab, items = {} }
	tab.Activated:Connect(function()
		showPage(i)
	end)
end
showPage(1)

local function register(page, object, activate)
	table.insert(page.items, { object = object, activate = activate })
	local index = #page.items
	-- the mouse and the keyboard share one highlight
	object.MouseEnter:Connect(function()
		if pages[currentPage] == page then
			select(index, false)
		end
	end)
end

local function addButton(page, text, order, height, color, onClick)
	local b = round(make("TextButton", {
		Size = UDim2.new(1, 0, 0, height),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Text = text,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = TEXT,
		LayoutOrder = order,
	}, page.frame), 7)
	b.Activated:Connect(onClick)
	register(page, b, onClick)
	return b
end

local function addHeader(page, text, order)
	make("TextLabel", {
		Size = UDim2.new(1, 0, 0, 16),
		BackgroundTransparency = 1,
		Text = string.upper(text),
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = DIM,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Bottom,
		LayoutOrder = order,
	}, page.frame)
end

local function addToggle(page, order, field, text, onChange)
	local row = round(make("TextButton", {
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundColor3 = ROW,
		BorderSizePixel = 0,
		Text = "",
		LayoutOrder = order,
	}, page.frame), 7)
	make("TextLabel", {
		Position = UDim2.fromOffset(10, 0),
		Size = UDim2.new(1, -62, 1, 0),
		BackgroundTransparency = 1,
		Text = text,
		Font = Enum.Font.Gotham,
		TextSize = 13,
		TextColor3 = TEXT,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, row)
	local track = round(make("Frame", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -10, 0.5, 0),
		Size = UDim2.fromOffset(36, 18),
		BorderSizePixel = 0,
	}, row), 9)
	local knob = round(make("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Size = UDim2.fromOffset(14, 14),
		BackgroundColor3 = TEXT,
		BorderSizePixel = 0,
	}, track), 7)
	local function paint()
		local on = settings[field]
		track.BackgroundColor3 = on and ACCENT or OFF
		knob.Position = on and UDim2.new(1, -16, 0.5, 0) or UDim2.new(0, 2, 0.5, 0)
	end
	local function flip()
		settings[field] = not settings[field]
		paint()
		saveSettings()
		if onChange then
			onChange()
		end
	end
	row.Activated:Connect(flip)
	register(page, row, flip)
	paint()
end

local farmPage, walkPage, morePage = pages[1], pages[2], pages[3]

---------------------------------------------------------------------- farm page

local function toggleRunning()
	if settings.running then
		stop()
	else
		start()
	end
end

local function restartIfRunning()
	if settings.running then
		start()
	end
end

local startButton = addButton(farmPage, "START", 1, 40, ACCENT, toggleRunning)
startButton.TextSize = 15

addHeader(farmPage, "Job", 2)
local JOB_SHORT = { Burger = "Burger", GeekEats = "GeekEats", Delivery = "Parcel", None = "None" }
local jobButtons = {}
local function setJob(name)
	if settings.job == name then
		return
	end
	settings.job = name
	saveSettings()
	restartIfRunning()
end
local jobRow = round(make("Frame", { Size = UDim2.new(1, 0, 0, 32), BackgroundColor3 = PANEL, BorderSizePixel = 0, LayoutOrder = 3 }, farmPage.frame), 7)
make("UIPadding", { PaddingTop = UDim.new(0, 3), PaddingBottom = UDim.new(0, 3), PaddingLeft = UDim.new(0, 3), PaddingRight = UDim.new(0, 3) }, jobRow)
make("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, jobRow)
for i, name in JOBS do
	local b = round(make("TextButton", {
		Size = UDim2.new(0.25, -3, 1, 0),
		BackgroundColor3 = ROW,
		Text = JOB_SHORT[name],
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = DIM,
		LayoutOrder = i,
	}, jobRow), 5)
	b.Activated:Connect(function()
		setJob(name)
	end)
	jobButtons[name] = b
end
-- with the keyboard, Enter on the job row moves to the next job
register(farmPage, jobRow, function()
	local index = table.find(JOBS, settings.job) or 1
	setJob(JOBS[index % #JOBS + 1])
end)

addHeader(farmPage, "Routine", 4)
local FARM_TOGGLES = {
	{ "quests", "Do quests", true },
	{ "deviceQuests", "Include device + trick quests", true },
	{ "school", "Go to class and take tests", true },
	{ "claim", "Claim quest rewards", false },
	{ "curfew", "Pause at curfew (10 PM - 6 AM)", true },
	{ "sneakOut", "Sneak out the window when grounded", true },
	{ "skate", "Ride skateboard on long trips", false },
	{ "antiAfk", "Anti-AFK", false },
}
for i, entry in FARM_TOGGLES do
	-- changes to what the routine does restart it so it picks them up straight away
	addToggle(farmPage, 4 + i, entry[1], entry[2], entry[3] and restartIfRunning or nil)
end

addHeader(farmPage, "Status", 20)
local card = round(make("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = PANEL, BorderSizePixel = 0, LayoutOrder = 21 }, farmPage.frame), 7)
make("UIPadding", { PaddingTop = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8), PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }, card)
make("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, card)
local statusLabel = textLabel(card, 1, 13, TEXT, Enum.Font.GothamMedium)
local moneyLabel = textLabel(card, 2, 12, DIM)

addHeader(farmPage, "Quests", 22)
local questLabel = textLabel(farmPage.frame, 23, 12, DIM)
questLabel.RichText = true
questLabel.Text = "Waiting for quest data..."

---------------------------------------------------------------------- walk page

addButton(walkPage, "Stop walking", 0, 30, BAD, stop)
for i, place in PLACES do
	addButton(walkPage, place[1], i, 28, ROW, function()
		goTo(place[1])
	end)
end

---------------------------------------------------------------------- mouse

local MOUSE_STEP = "GVFarmMouse"
local mouseFree = false
local mouseBefore = {} -- what the mouse was set to when the window opened
local gameWants = {} -- what the game tried to set while the window was open
local hookInstalled = false

-- blocks the game's own scripts from re-locking or hiding the mouse while the window is open;
-- what they asked for is remembered and handed back when the window closes
local function installMouseHook()
	if hookInstalled or not (hookmetamethod and checkcaller) then
		return
	end
	hookInstalled = pcall(function()
		local wrap = newcclosure or function(f)
			return f
		end
		local old
		old = hookmetamethod(game, "__newindex", wrap(function(self, property, value)
			if (property == "MouseBehavior" or property == "MouseIconEnabled")
				and mouseFree and alive and settings.hardUnlock
				and self == UserInputService and not checkcaller() then
				gameWants[property] = value
				return
			end
			return old(self, property, value)
		end))
	end)
end

local function setMouseFree(free)
	if free == mouseFree then
		return
	end
	if free then
		mouseBefore.MouseBehavior = UserInputService.MouseBehavior
		mouseBefore.MouseIconEnabled = UserInputService.MouseIconEnabled
		table.clear(gameWants)
		if settings.hardUnlock then
			installMouseHook()
		end
		mouseFree = true
	else
		mouseFree = false
		local behavior = gameWants.MouseBehavior
		if behavior == nil then
			behavior = mouseBefore.MouseBehavior
		end
		local icon = gameWants.MouseIconEnabled
		if icon == nil then
			icon = mouseBefore.MouseIconEnabled
		end
		pcall(function()
			UserInputService.MouseBehavior = behavior
		end)
		pcall(function()
			UserInputService.MouseIconEnabled = icon
		end)
		table.clear(gameWants)
	end
end

local cursorDot = noInput(round(make("Frame", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Size = UDim2.fromOffset(12, 12),
	BackgroundTransparency = 1,
	ZIndex = 50,
	Visible = false,
}, gui), 6))
make("UIStroke", { Color = TEXT, Thickness = 2 }, cursorDot)
noInput(round(make("Frame", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(4, 4),
	BackgroundColor3 = ACCENT,
	BorderSizePixel = 0,
}, cursorDot), 2))

-- runs after the camera and the game's own render steps, so it gets the last word every frame
RunService:BindToRenderStep(MOUSE_STEP, Enum.RenderPriority.Last.Value + 50, function()
	if mouseFree then
		if UserInputService.MouseBehavior ~= Enum.MouseBehavior.Default then
			UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		end
		if not UserInputService.MouseIconEnabled then
			UserInputService.MouseIconEnabled = true
		end
	end
	local showDot = mouseFree and settings.cursorDot
	cursorDot.Visible = showDot
	if showDot then
		local at = UserInputService:GetMouseLocation()
		cursorDot.Position = UDim2.fromOffset(at.X, at.Y)
	end
end)

---------------------------------------------------------------------- follow camera
-- The game forces first person, so without this you keep looking one way while the farm
-- walks another. While the farm is moving you, the camera turns smoothly to face the way
-- you are going. Looking around yourself (moving a locked mouse, right-drag, right stick)
-- pauses it for a few seconds.

local CAMERA_STEP = "GVFarmCamera"
local userLookedAt = 0

connect(UserInputService.InputChanged, function(input)
	local kind = input.UserInputType
	if kind == Enum.UserInputType.MouseMovement then
		if UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter
			or UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then
			userLookedAt = os.clock()
		end
	elseif kind == Enum.UserInputType.Gamepad1 and input.KeyCode == Enum.KeyCode.Thumbstick2 then
		if input.Position.Magnitude > 0.2 then
			userLookedAt = os.clock()
		end
	elseif kind == Enum.UserInputType.Touch then
		userLookedAt = os.clock()
	end
end)

RunService:BindToRenderStep(CAMERA_STEP, Enum.RenderPriority.Camera.Value + 1, function(dt)
	if not settings.followCam or travelling <= 0 or os.clock() - userLookedAt < 3 then
		return
	end
	local camera = workspace.CurrentCamera
	local _, h, r = character()
	if not (camera and h) or camera.CameraType == Enum.CameraType.Scriptable then
		return
	end
	-- the way we are actually moving; fall back to where the farm is steering
	local heading = flat(r.AssemblyLinearVelocity)
	if heading.Magnitude < 3 then
		heading = flat(h.MoveDirection)
		if heading.Magnitude < 0.5 then
			return
		end
	end
	local look = camera.CFrame.LookVector
	local currentYaw = math.atan2(-look.X, -look.Z)
	local targetYaw = math.atan2(-heading.X, -heading.Z)
	local diff = (targetYaw - currentYaw + math.pi) % (2 * math.pi) - math.pi
	local turn = diff * (1 - math.exp(-dt * 3.5))
	-- level the view a little if it is staring at the floor or the sky
	local pitch = math.asin(math.clamp(look.Y, -1, 1))
	local tilt = 0
	if pitch < -0.5 or pitch > 0.35 then
		tilt = (-0.12 - pitch) * (1 - math.exp(-dt * 2))
	end
	-- rotate around the point the camera orbits, so it works in first and third person
	local focus = camera.Focus.Position
	local turned = CFrame.new(focus) * CFrame.Angles(0, turn, 0) * CFrame.new(-focus) * camera.CFrame
	if tilt ~= 0 then
		turned = CFrame.new(focus) * CFrame.fromAxisAngle(turned.RightVector, tilt) * CFrame.new(-focus) * turned
	end
	camera.CFrame = turned
end)

---------------------------------------------------------------------- more page

local function placeWindow()
	local camera = workspace.CurrentCamera
	local view = camera and camera.ViewportSize or Vector2.new(1280, 720)
	local x, y
	if windowSpot then
		x, y = windowSpot[1], windowSpot[2]
	else
		x, y = 16, view.Y / 2 - WINDOW_SIZE.Y / 2
	end
	x = math.clamp(x, 0, math.max(0, view.X - WINDOW_SIZE.X))
	y = math.clamp(y, 0, math.max(0, view.Y - WINDOW_SIZE.Y))
	window.Position = UDim2.fromOffset(math.floor(x), math.floor(y))
end

addHeader(morePage, "View + mouse", 1)
addToggle(morePage, 2, "followCam", "Camera faces where the farm goes", nil)
addToggle(morePage, 3, "hardUnlock", "Force mouse free while open", function()
	if settings.hardUnlock and mouseFree then
		installMouseHook()
	end
end)
addToggle(morePage, 4, "cursorDot", "Show a cursor dot", nil)
addButton(morePage, "Reset window position", 5, 28, ROW, function()
	windowSpot = nil
	placeWindow()
	saveSettings()
end)
addButton(morePage, "Unload script", 6, 28, BAD, function()
	destroy()
end)
addHeader(morePage, "Log", 7)
local logLabel = textLabel(morePage.frame, 8, 11, DIM)

---------------------------------------------------------------------- open / close, dragging, hotkeys

local NAV_ACTION = "GVFarmNav"
local NAV_KEYS = { Enum.KeyCode.Up, Enum.KeyCode.Down, Enum.KeyCode.Left, Enum.KeyCode.Right, Enum.KeyCode.Return, Enum.KeyCode.KeypadEnter }

local function onNav(_, state, input)
	if state == Enum.UserInputState.Begin then
		local items = pages[currentPage].items
		local code = input.KeyCode
		if code == Enum.KeyCode.Down then
			select(selected + 1, true)
		elseif code == Enum.KeyCode.Up then
			select(selected <= 1 and #items or selected - 1, true)
		elseif code == Enum.KeyCode.Left then
			showPage((currentPage - 2) % #pages + 1)
		elseif code == Enum.KeyCode.Right then
			showPage(currentPage % #pages + 1)
		elseif selected > 0 and items[selected] then
			task.spawn(items[selected].activate)
		end
	end
	-- the arrow keys and Enter only drive the menu while it is open
	return Enum.ContextActionResult.Sink
end

local function setOpen(open)
	window.Visible = open
	pill.Visible = not open
	setMouseFree(open)
	if open then
		ContextActionService:BindActionAtPriority(NAV_ACTION, onNav, false, Enum.ContextActionPriority.High.Value + 50, table.unpack(NAV_KEYS))
	else
		ContextActionService:UnbindAction(NAV_ACTION)
		selected = 0
		selection.Parent = nil
	end
end

hideButton.Activated:Connect(function()
	setOpen(false)
end)
pill.Activated:Connect(function()
	setOpen(true)
end)

do
	local dragStart, windowStart
	titleBar.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragStart, windowStart = input.Position, window.Position
		end
	end)
	connect(UserInputService.InputChanged, function(input)
		if dragStart and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local delta = input.Position - dragStart
			window.Position = UDim2.fromOffset(windowStart.X.Offset + delta.X, windowStart.Y.Offset + delta.Y)
		end
	end)
	connect(UserInputService.InputEnded, function(input)
		if dragStart and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
			dragStart = nil
			windowSpot = { window.Position.X.Offset, window.Position.Y.Offset }
			placeWindow() -- keeps it on screen
			saveSettings()
		end
	end)
end

connect(UserInputService.InputBegan, function(input)
	if UserInputService:GetFocusedTextBox() then
		return -- typing in chat
	end
	if input.KeyCode == Enum.KeyCode.RightControl then
		setOpen(not window.Visible)
	elseif input.KeyCode == Enum.KeyCode.F6 then
		toggleRunning()
	end
end)

if workspace.CurrentCamera then
	connect(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"), placeWindow)
end

placeWindow()
setOpen(true)

---------------------------------------------------------------------- refresh

local function escape(text)
	return (tostring(text):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function clockText(seconds)
	seconds = math.floor(seconds)
	return ("%d:%02d:%02d"):format(math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60)
end

local function refreshWindow()
	local running = settings.running
	startButton.Text = running and "STOP  (F6)" or "START  (F6)"
	startButton.BackgroundColor3 = running and BAD or ACCENT
	runDot.BackgroundColor3 = running and GOOD or OFF
	pillDot.BackgroundColor3 = runDot.BackgroundColor3
	for name, b in jobButtons do
		local on = settings.job == name
		b.BackgroundColor3 = on and ACCENT or ROW
		b.TextColor3 = on and TEXT or DIM
	end

	statusLabel.Text = travelNote and (status .. "\n" .. travelNote) or status
	local cash = money()
	local line = "Geekbucks: " .. cash
	if running then
		local earned = cash - startMoney
		line ..= ("     %s%d this run     %s"):format(earned >= 0 and "+" or "", earned, clockText(os.clock() - startedAt))
	end
	moneyLabel.Text = line

	local state = quests.state
	if state then
		local lines = {}
		for _, tab in { "daily", "weekly" } do
			table.insert(lines, ('<font color="#F5F3FF"><b>%s</b></font>'):format(tab == "daily" and "TODAY" or "THIS WEEK"))
			for _, quest in state[tab] or {} do
				local info = QuestConfig.ById[quest.id]
				local entry = ("%s  %d/%d"):format(escape(info and info.Title or quest.id), math.floor(quest.p), quest.goal)
				if quest.c then
					table.insert(lines, ('<font color="#50C878">  %s  done</font>'):format(entry))
				elseif info and not HANDLERS[info.Stat] and info.Stat ~= "quiz" and info.Stat ~= "minutes" then
					table.insert(lines, ('<font color="#6F6890">  %s  (do it yourself)</font>'):format(entry))
				else
					table.insert(lines, ('<font color="#D8D4EE">  %s</font>'):format(entry))
				end
			end
		end
		questLabel.Text = table.concat(lines, "\n")
	end

	if morePage.frame.Visible then
		local recent = {}
		for i = #history, math.max(1, #history - 14), -1 do
			table.insert(recent, history[i])
		end
		logLabel.Text = #recent > 0 and table.concat(recent, "\n") or "Nothing yet"
	end
end

ui.gui = gui
ui.refresh = refreshWindow
ui.setOpen = setOpen
ui.renderSteps = { MOUSE_STEP, CAMERA_STEP }
end -- buildWindow

buildWindow()

---------------------------------------------------------------------- loops

connect(lp.Idled, function()
	if settings.antiAfk then
		VirtualUser:CaptureController()
		VirtualUser:ClickButton2(Vector2.new())
	end
end)

task.spawn(function()
	while alive do
		if settings.running then
			local ok, err = pcall(tick, run)
			if not ok then
				releaseKeys()
				warn("[GVFarm] " .. tostring(err))
				log("Error: " .. tostring(err))
				task.wait(3)
			end
		end
		task.wait(0.2)
	end
end)

task.spawn(function()
	local lastSync = 0
	while alive do
		if os.clock() - lastSync > 20 then
			lastSync = os.clock()
			syncQuests()
		end
		if settings.running and settings.claim then
			pcall(claimRewards)
		end
		task.wait(4)
	end
end)

task.spawn(function()
	while alive do
		pcall(ui.refresh)
		task.wait(0.5)
	end
end)

function destroy()
	if not alive then
		return
	end
	stop()
	ui.setOpen(false) -- hands the mouse back to the game and frees the arrow keys
	alive = false
	stopSteering()
	for _, step in { STEER_STEP, table.unpack(ui.renderSteps) } do
		pcall(function()
			RunService:UnbindFromRenderStep(step)
		end)
	end
	for _, connection in connections do
		connection:Disconnect()
	end
	ui.gui:Destroy()
	env.GVFarm = nil
end

env.GVFarm = {
	settings = settings,
	start = start,
	stop = stop,
	goTo = goTo,
	destroy = destroy,
	history = history,
	status = function()
		return status
	end,
	quests = function()
		return quests.state
	end,
	-- for checking the obstacle radar and travel from the console
	navigate = navigate,
	travelNote = function()
		return travelNote
	end,
	trace = function(on)
		traceLog = on and {} or nil
	end,
	traceLog = function()
		return traceLog
	end,
	-- walks (or rides) to a point; runs in the calling thread, stop() cancels it
	walkTo = function(position, range)
		stop()
		return walkTo(position, range or 4, run)
	end,
	windowSpots = windowSpots,
	climbWindow = function()
		return climbWindow(run)
	end,
}

if game.PlaceVersion ~= BUILD.PlaceVersion then
	log(("Game updated (version %d, built for %d): some things may break"):format(game.PlaceVersion, BUILD.PlaceVersion))
else
	log("Loaded. Press START or F6")
end
