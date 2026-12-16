--!strict
-- SonariaOptimizer
-- Client-side distance LOD for Creatures of Sonaria.
--
-- The local player's creature is never modified. Other creatures keep full
-- quality while nearby, stop casting shadows at medium range, and then drop
-- surface detail, tiny parts, and effects at long range.
--
-- Usage (executor console):
--   __SonariaOptimizer:setEnabled(false)
--   __SonariaOptimizer:setDistances(120, 280)
--   __SonariaOptimizer:setFarCulling(true)
--   __SonariaOptimizer:setEffectCulling(true)
--   print(__SonariaOptimizer:getStats())
--   __SonariaOptimizer:destroy()

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Workspace = workspace
local player = Players.LocalPlayer

if not player then
	return
end

local CONFIG = {
	MID_DISTANCE = 120,
	FAR_DISTANCE = 280,
	HYSTERESIS = 16,
	UPDATE_INTERVAL = 0.2,
	CULL_SHADOWS = true,
	CULL_EFFECTS = true,
	CULL_SURFACE_DETAIL = true,
	CULL_TINY_PARTS = true,
	DETAIL_MAX_SIZE = 2,
	DETAIL_MODEL_FRACTION = 0.12,
	DETAIL_MIN_MODEL_SIZE = 6,
}

local TIER_NEAR = 0
local TIER_MID = 1
local TIER_FAR = 2

local TARGET_TAGS = { "Character", "Creature", "NPC", "Animal" }

local EFFECT_CLASSES = {
	ParticleEmitter = true,
	Beam = true,
	Trail = true,
	PointLight = true,
	SpotLight = true,
	SurfaceLight = true,
	Highlight = true,
	BillboardGui = true,
	SurfaceGui = true,
	Fire = true,
	Smoke = true,
	Sparkles = true,
}

local RESTORE_PROPERTIES = { "CastShadow", "Enabled", "Transparency", "LocalTransparencyModifier" }

type OriginalRecord = { [string]: any }
type TrackedModel = {
	tier: number,
	connection: RBXScriptConnection?,
	removingConnection: RBXScriptConnection?,
	modelSize: number,
	sizeCheckedAt: number,
}

local environment = (typeof(getgenv) == "function" and getgenv()) or _G
local previous = environment.__SonariaOptimizer
if type(previous) == "table" and type(previous.destroy) == "function" then
	pcall(previous.destroy, previous)
end

-- Original values are remembered per instance so the game's own mixed
-- Precise/Performance setup is restored exactly when a creature comes close.
local originals: { [Instance]: OriginalRecord } = setmetatable({}, { __mode = "k" }) :: any
local tracked: { [Model]: TrackedModel } = {}

local enabled = true
local destroyed = false
local nextScanAt = 0
local lastErrorReported = false

local stats = {
	creatures = 0,
	near = 0,
	mid = 0,
	far = 0,
	lastScan = 0,
}

local function remember(instance: Instance, property: string, value: any)
	local record = originals[instance]
	if not record then
		record = {}
		originals[instance] = record
	end
	if record[property] == nil then
		record[property] = value
	end
end

local function restoreProperty(instance: Instance, property: string)
	local record = originals[instance]
	if not record then
		return
	end
	local value = record[property]
	if value == nil then
		return
	end
	record[property] = nil
	pcall(function()
		(instance :: any)[property] = value
	end)
	if next(record) == nil then
		originals[instance] = nil
	end
end

local function setProperty(instance: Instance, property: string, value: any)
	remember(instance, property, (instance :: any)[property])
	pcall(function()
		(instance :: any)[property] = value
	end)
end

local function isLocalModel(model: Model): boolean
	local character = player.Character
	if not character then
		return false
	end
	if model == character then
		return true
	end
	return model:IsDescendantOf(character) or character:IsDescendantOf(model)
end

local function isTinyDetail(instance: BasePart, modelSize: number): boolean
	if not CONFIG.CULL_TINY_PARTS then
		return false
	end
	if modelSize < CONFIG.DETAIL_MIN_MODEL_SIZE then
		return false
	end

	local size = instance.Size
	local largest = math.max(size.X, size.Y, size.Z)
	local limit = math.min(CONFIG.DETAIL_MAX_SIZE, modelSize * CONFIG.DETAIL_MODEL_FRACTION)
	return largest <= limit
end

local function applyInstance(instance: Instance, tier: number, modelSize: number)
	if instance:IsA("BasePart") then
		if tier >= TIER_MID and CONFIG.CULL_SHADOWS then
			setProperty(instance, "CastShadow", false)
		else
			restoreProperty(instance, "CastShadow")
		end

		if tier >= TIER_FAR and isTinyDetail(instance, modelSize) then
			-- Local-only hide. The server, collisions, and the creature itself
			-- are untouched, and it is restored as soon as the player is close.
			setProperty(instance, "LocalTransparencyModifier", 1)
		else
			restoreProperty(instance, "LocalTransparencyModifier")
		end
	end

	if EFFECT_CLASSES[instance.ClassName] then
		if tier >= TIER_FAR and CONFIG.CULL_EFFECTS then
			setProperty(instance, "Enabled", false)
		else
			restoreProperty(instance, "Enabled")
		end
	end

	if (instance:IsA("Texture") or instance:IsA("Decal")) and CONFIG.CULL_SURFACE_DETAIL then
		if tier >= TIER_FAR then
			-- Keep the base mesh colour, but skip the extra scale/detail layer
			-- while the creature is far away.
			setProperty(instance, "Transparency", 1)
		else
			restoreProperty(instance, "Transparency")
		end
	end
end

local function restoreInstance(instance: Instance)
	if originals[instance] then
		for _, property in ipairs(RESTORE_PROPERTIES) do
			restoreProperty(instance, property)
		end
	end
end

local function restoreModel(model: Model)
	for _, descendant in ipairs(model:GetDescendants()) do
		restoreInstance(descendant)
	end
end

local function applyModel(model: Model, entry: TrackedModel, tier: number)
	entry.tier = tier
	if tier == TIER_NEAR then
		restoreModel(model)
		return
	end
	for _, descendant in ipairs(model:GetDescendants()) do
		applyInstance(descendant, tier, entry.modelSize)
	end
end

local function getModelPosition(model: Model): Vector3?
	local root = model:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root.Position
	end

	local ok, pivot = pcall(function()
		return model:GetPivot().Position
	end)
	if ok and typeof(pivot) == "Vector3" then
		return pivot
	end
	return nil
end

local function getModelSize(model: Model): number
	-- Use the largest visible part instead of GetExtentsSize so an oversized
	-- invisible hitbox cannot make the whole visible creature look "tiny".
	local largest = 0
	for _, descendant in ipairs(model:GetDescendants()) do
		if descendant:IsA("BasePart") and descendant.Transparency < 0.98 then
			local size = descendant.Size
			largest = math.max(largest, size.X, size.Y, size.Z)
		end
	end
	return largest
end

local function getReferencePosition(): Vector3?
	local camera = Workspace.CurrentCamera
	if camera then
		return camera.CFrame.Position
	end

	local character = player.Character
	if character then
		local root = character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			return root.Position
		end
		local ok, pivot = pcall(function()
			return character:GetPivot().Position
		end)
		if ok and typeof(pivot) == "Vector3" then
			return pivot
		end
	end
	return nil
end

local function resolveTier(distance: number, current: number): number
	local nearEnter = CONFIG.MID_DISTANCE + CONFIG.HYSTERESIS
	local nearExit = CONFIG.MID_DISTANCE - CONFIG.HYSTERESIS
	local farEnter = CONFIG.FAR_DISTANCE + CONFIG.HYSTERESIS
	local farExit = CONFIG.FAR_DISTANCE - CONFIG.HYSTERESIS

	if current == TIER_NEAR then
		if distance > farEnter then
			return TIER_FAR
		elseif distance > nearEnter then
			return TIER_MID
		end
		return TIER_NEAR
	elseif current == TIER_MID then
		if distance > farEnter then
			return TIER_FAR
		elseif distance < nearExit then
			return TIER_NEAR
		end
		return TIER_MID
	end

	if distance < nearExit then
		return TIER_NEAR
	elseif distance < farExit then
		return TIER_MID
	end
	return TIER_FAR
end

local function addTarget(list: { Model }, seen: { [Model]: boolean }, model: Instance)
	if not model:IsA("Model") then
		return
	end
	if seen[model] or isLocalModel(model) or not model:IsDescendantOf(Workspace) then
		return
	end
	seen[model] = true
	list[#list + 1] = model
end

local function collectTargets(): { Model }
	local list: { Model } = {}
	local seen: { [Model]: boolean } = {}

	local characters = Workspace:FindFirstChild("Characters")
	if characters then
		for _, child in ipairs(characters:GetChildren()) do
			addTarget(list, seen, child)
		end
	end

	for _, tag in ipairs(TARGET_TAGS) do
		for _, model in ipairs(CollectionService:GetTagged(tag)) do
			addTarget(list, seen, model)
		end
	end

	return list
end

local function ensureTracked(model: Model): TrackedModel
	local entry = tracked[model]
	if entry then
		return entry
	end

	entry = {
		tier = TIER_NEAR,
		connection = nil,
		removingConnection = nil,
		modelSize = 0,
		sizeCheckedAt = 0,
	}
	tracked[model] = entry

	-- Creature models stream in over time, so new parts/effects inherit the
	-- current tier without waiting for the next full scan.
	entry.connection = model.DescendantAdded:Connect(function(descendant)
		if enabled and not destroyed and entry.tier > TIER_NEAR then
			applyInstance(descendant, entry.tier, entry.modelSize)
		end
	end)

	-- If the game reparents a part out of the creature, put it back to normal
	-- instead of leaving a client-only hide/cull attached to it.
	entry.removingConnection = model.DescendantRemoving:Connect(function(descendant)
		restoreInstance(descendant)
	end)

	return entry
end

local function releaseTracked(model: Model, entry: TrackedModel)
	restoreModel(model)
	if entry.connection then
		entry.connection:Disconnect()
		entry.connection = nil
	end
	if entry.removingConnection then
		entry.removingConnection:Disconnect()
		entry.removingConnection = nil
	end
	tracked[model] = nil
end

local function restoreAll()
	for model, entry in pairs(tracked) do
		restoreModel(model)
		entry.tier = TIER_NEAR
	end
end

local function forceRescan()
	restoreAll()
	nextScanAt = 0
end

local function scan()
	local localCharacter = player.Character
	if not localCharacter or not localCharacter:IsDescendantOf(Workspace) then
		restoreAll()
		stats.creatures = 0
		stats.near = 0
		stats.mid = 0
		stats.far = 0
		stats.lastScan = os.clock()
		return
	end

	-- Drop models that were destroyed, moved out of the world, or became the
	-- local character. Their originals are restored before we let them go.
	for model, entry in pairs(tracked) do
		if not model:IsDescendantOf(Workspace) or isLocalModel(model) then
			releaseTracked(model, entry)
		end
	end

	local targets = collectTargets()
	local reference = getReferencePosition()
	local seen: { [Model]: boolean } = {}
	local nearCount = 0
	local midCount = 0
	local farCount = 0

	for _, model in ipairs(targets) do
		seen[model] = true
		local entry = ensureTracked(model)
		local position = getModelPosition(model)

		if reference and position then
			local now = os.clock()
			if now - entry.sizeCheckedAt > 1 then
				local oldSize = entry.modelSize
				entry.modelSize = getModelSize(model)
				entry.sizeCheckedAt = now
				if entry.tier == TIER_FAR and math.abs(entry.modelSize - oldSize) > 0.5 then
					applyModel(model, entry, TIER_FAR)
				end
			end

			local distance = (position - reference).Magnitude
			local tier = resolveTier(distance, entry.tier)
			if tier ~= entry.tier then
				applyModel(model, entry, tier)
			end

			if entry.tier == TIER_NEAR then
				nearCount += 1
			elseif entry.tier == TIER_MID then
				midCount += 1
			else
				farCount += 1
			end
		end
	end

	-- A tag or folder entry can disappear without the model being destroyed.
	-- Restore it immediately instead of leaving it in a reduced state.
	for model, entry in pairs(tracked) do
		if not seen[model] then
			releaseTracked(model, entry)
		end
	end

	stats.creatures = #targets
	stats.near = nearCount
	stats.mid = midCount
	stats.far = farCount
	stats.lastScan = os.clock()
end

local function setEnabled(value: boolean)
	if destroyed then
		return
	end
	enabled = value == true
	if enabled then
		nextScanAt = 0
	else
		restoreAll()
	end
end

local function setDistances(midDistance: number, farDistance: number)
	midDistance = tonumber(midDistance) or CONFIG.MID_DISTANCE
	farDistance = tonumber(farDistance) or CONFIG.FAR_DISTANCE
	midDistance = math.max(40, midDistance)
	farDistance = math.max(midDistance + 40, farDistance)
	CONFIG.MID_DISTANCE = midDistance
	CONFIG.FAR_DISTANCE = farDistance
	forceRescan()
end

local function setEffectCulling(value: boolean)
	CONFIG.CULL_EFFECTS = value == true
	forceRescan()
end

local function setFarCulling(value: boolean)
	local on = value == true
	CONFIG.CULL_EFFECTS = on
	CONFIG.CULL_SURFACE_DETAIL = on
	CONFIG.CULL_TINY_PARTS = on
	forceRescan()
end

local function getStats()
	return {
		enabled = enabled and not destroyed,
		creatures = stats.creatures,
		near = stats.near,
		mid = stats.mid,
		far = stats.far,
		midDistance = CONFIG.MID_DISTANCE,
		farDistance = CONFIG.FAR_DISTANCE,
		lastScan = stats.lastScan,
	}
end

local heartbeatConnection = RunService.Heartbeat:Connect(function()
	if destroyed or not enabled then
		return
	end

	local now = os.clock()
	if now < nextScanAt then
		return
	end
	nextScanAt = now + CONFIG.UPDATE_INTERVAL

	local ok, err = pcall(scan)
	if not ok and not lastErrorReported then
		lastErrorReported = true
		warn("[SonariaOptimizer] scan error:", err)
	end
end)

local characterAddedConnection = player.CharacterAdded:Connect(function()
	nextScanAt = 0
end)

local function destroy()
	if destroyed then
		return
	end
	destroyed = true
	enabled = false
	heartbeatConnection:Disconnect()
	characterAddedConnection:Disconnect()

	for model, entry in pairs(tracked) do
		restoreModel(model)
		if entry.connection then
			entry.connection:Disconnect()
			entry.connection = nil
		end
		if entry.removingConnection then
			entry.removingConnection:Disconnect()
			entry.removingConnection = nil
		end
	end
	tracked = {} :: any
	originals = setmetatable({}, { __mode = "k" }) :: any

	if environment.__SonariaOptimizer == api then
		environment.__SonariaOptimizer = nil
	end
	print("[SonariaOptimizer] disabled - all creatures restored.")
end

local api = {
	setEnabled = setEnabled,
	setDistances = setDistances,
	setEffectCulling = setEffectCulling,
	setFarCulling = setFarCulling,
	getStats = getStats,
	destroy = destroy,
	Destroy = destroy,
}
environment.__SonariaOptimizer = api

scan()
print(string.format(
	"[SonariaOptimizer] active - local creature protected | mid=%d far=%d studs | effects=%s",
	CONFIG.MID_DISTANCE,
	CONFIG.FAR_DISTANCE,
	CONFIG.CULL_EFFECTS and "culled at far" or "kept"
))
print("[SonariaOptimizer] console API: __SonariaOptimizer:setEnabled(false) / :setDistances(120, 280) / :getStats()")
