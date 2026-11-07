-- Contained pasture wear footprints shared by ordinary and virtual pastures.
PastureTerrainWear = {}
local Wear = PastureTerrainWear
Wear.MAX_PATCHES = 64

local function finite(value)
    return type(value) == "number" and value > -math.huge and value < math.huge
end

function Wear.geometry(profile, nativePolygon, virtualPolygon)
    local points = {}
    if profile.isVirtualPasture then
        for _, point in ipairs(virtualPolygon or {}) do
            points[#points + 1] = point
        end
    elseif nativePolygon and type(nativePolygon.getVertices) == "function" then
        local vertices = nativePolygon:getVertices()
        for index = 1, #vertices, 2 do
            points[#points + 1] = {x = vertices[index], z = vertices[index + 1]}
        end
    end
    if #points < 3 then return nil end

    local geometry = {points = points, minX = math.huge, minZ = math.huge,
        maxX = -math.huge, maxZ = -math.huge, area = 0}
    local previous = points[#points]
    if not finite(previous.x) or not finite(previous.z) then return nil end
    for _, point in ipairs(points) do
        if not finite(point.x) or not finite(point.z) then return nil end
        geometry.minX = math.min(geometry.minX, point.x)
        geometry.minZ = math.min(geometry.minZ, point.z)
        geometry.maxX = math.max(geometry.maxX, point.x)
        geometry.maxZ = math.max(geometry.maxZ, point.z)
        geometry.area = geometry.area + previous.x * point.z - previous.z * point.x
        previous = point
    end
    geometry.area = math.abs(geometry.area) * 0.5
    if geometry.area < 1 then return nil end
    return geometry
end

function Wear.contains(geometry, x, z, radius)
    local inside = false
    local previous = geometry.points[#geometry.points]
    for _, point in ipairs(geometry.points) do
        local dx, dz = point.x - previous.x, point.z - previous.z
        if (point.z > z) ~= (previous.z > z)
            and x < previous.x + dx * (z - previous.z) / dz then
            inside = not inside
        end
        local lengthSquared = dx * dx + dz * dz
        local fraction = lengthSquared > 0 and ((x - previous.x) * dx + (z - previous.z) * dz) / lengthSquared or 0
        fraction = math.max(0, math.min(1, fraction))
        local offsetX, offsetZ = x - previous.x - dx * fraction, z - previous.z - dz * fraction
        if offsetX * offsetX + offsetZ * offsetZ < (radius + 0.15) ^ 2 then return false end
        previous = point
    end
    return inside
end

local function overlaps(records, x, z, radius)
    for _, record in ipairs(records) do
        if (x - record.x) ^ 2 + (z - record.z) ^ 2 < (radius + record.radius + 0.10) ^ 2 then
            return true
        end
    end
    return false
end

function Wear.plan(geometry, records, day, dirt, mud, hotspotX, hotspotZ)
    local severity = math.max(dirt, mud)
    if severity < 0.15 then return {} end
    local width, length = geometry.maxX - geometry.minX, geometry.maxZ - geometry.minZ
    local scale = math.sqrt(geometry.area)
    local radius = math.max(0.42, math.min(5.5, scale * (0.025 + severity * 0.052),
        math.min(width, length) * 0.20))
    local targetArea = geometry.area * (0.015 + 0.30 * severity ^ 2)
    local estimatedArea = 0
    for _, record in ipairs(records) do estimatedArea = estimatedArea + math.pi * record.radius ^ 2 * 0.78 end

    local plan = {}
    local dailyLimit = math.min(Wear.MAX_PATCHES - #records, math.floor(2 + 10 * severity))
    local seed = day * 0.61803399 + geometry.minX * 0.137 + geometry.minZ * 0.117
    for attempt = 1, 144 do
        if #plan >= dailyLimit or (estimatedArea >= targetArea and (#plan + #records) > 0) then break end
        local x = geometry.minX + ((seed + attempt * 0.754877666) % 1) * width
        local z = geometry.minZ + ((seed + attempt * 0.569840296) % 1) * length
        if hotspotX and hotspotZ and attempt <= 18 and severity < 0.65 then
            local angle = attempt * 2.39996323
            local distance = radius * (1 + attempt * 0.35)
            x, z = hotspotX + math.cos(angle) * distance, hotspotZ + math.sin(angle) * distance
        end
        local patchRadius = radius * (0.74 + ((seed + attempt * 0.41421356) % 1) * 0.26)
        if Wear.contains(geometry, x, z, patchRadius)
            and not overlaps(records, x, z, patchRadius) and not overlaps(plan, x, z, patchRadius) then
            local isMud = mud >= 0.15 and (dirt < 0.15 or ((seed + attempt * 0.3660254) % 1) < mud / (dirt + mud))
            plan[#plan + 1] = {x = x, z = z, radius = patchRadius,
                patchType = isMud and "mud" or "dirt", severity = isMud and mud or dirt, day = day, footprintVersion = 1}
            estimatedArea = estimatedArea + math.pi * patchRadius ^ 2 * 0.78
        end
    end
    return plan
end

function Wear.vertices(record, y)
    local vertices = {}
    -- Quantise the seed to avoid moving edge vertices after XML float round trips.
    local phase = (math.floor(record.x * 10 + 0.5) * 0.013 + math.floor(record.z * 10 + 0.5) * 0.017) % 1
    for step = 0, 9 do
        local angle = (step + phase) * math.pi / 5
        local radius = record.radius * (record.footprintVersion == 1
            and (0.78 + ((phase + step * 0.61803399) % 1) * 0.22) or 1)
        vertices[#vertices + 1] = record.x + math.cos(angle) * radius
        vertices[#vertices + 1] = y
        vertices[#vertices + 1] = record.z + math.sin(angle) * radius
    end
    return vertices
end

local manager = SheepPastureWelfare

local function isGrass(fruit)
    local name = string.upper(fruit.name or "")
    return name == "GRASS" or name == "MEADOW"
end

local function densityPolygon(vertices)
    local polygon = DensityMapPolygon.new()
    for index = 1, #vertices, 3 do
        polygon:addPolygonPoint(vertices[index], vertices[index + 2])
    end
    return polygon
end

-- Skip a whole footprint when it overlaps a seeded crop. This also protects
-- ground under crops planted within a Freeform fence after the pasture rested.
local function hasCrop(polygon)
    for _, fruit in pairs(g_fruitTypeManager:getFruitTypes()) do
        if not isGrass(fruit) and fruit.numStateChannels and fruit.numStateChannels > 0 then
            local modifier = fruit:getModifier()
            if modifier then
                polygon:applyToModifier(modifier)
                -- The density sum excludes empty (state zero) pixels.
                local density = modifier:executeGet()
                modifier:clearPolygonPoints()
                if density == nil or density > 0 then return true end
            end
        end
    end
    return false
end

local function trimFruit(polygon, fruit, low, high, state)
    if not fruit or not isGrass(fruit) or not low or not high or low > high or not state or state < 1 then return end
    local modifier = fruit:getModifier()
    if not modifier then return end
    polygon:applyToModifier(modifier)
    local filter = DensityMapFilter.new(modifier)
    filter:setValueCompareParams(DensityValueCompareType.BETWEEN, low, high)
    modifier:executeSet(state, filter)
    modifier:clearPolygonPoints()
end

local function trimGrass(profile, polygon)
    if profile.isVirtualPasture then
        for _, name in ipairs({"GRASS", "MEADOW"}) do
            local fruit = g_fruitTypeManager:getFruitTypeByName(name)
            if fruit and (fruit.cutState or 0) > 0 and (fruit.minHarvestingGrowthState or 0) > 0 then
                local first, last = fruit.minHarvestingGrowthState, fruit.maxHarvestingGrowthState
                if first and last then trimFruit(polygon, fruit, first, last, fruit.cutState) end
            end
        end
        return
    end
    if not manager:getControlledGrassProfile(profile.placeable) then return end
    for _, info in ipairs(profile.placeable.spec_husbandryMeadow.fruitTypeInfos) do
        trimFruit(polygon, info.fruitType, info.eatableStartGrowthState, info.eatableEndGrowthState, info.eatenGrowthState)
    end
end

local function loadingPoint(profile)
    local placeable = profile.placeable
    local spec = placeable and placeable.spec_animalLoadingTrigger
    local trigger = spec and spec.animalLoadingTrigger
    if trigger and trigger.triggerNode and getWorldTranslation then
        local x, _, z = getWorldTranslation(trigger.triggerNode)
        return x, z
    end
end

local function virtualFacts(self, profile)
    local api = g_derwenFarming
    if not api or type(api.callProvider) ~= "function" then return nil end
    local called, ok, result, providerId = pcall(api.callProvider, api, "pasture.inventory",
        "FreeformPastures.inventory", "listSites", nil, {ownerFarmId = profile.farmId})
    if not called or not ok or providerId ~= "FreeformPastures.inventory"
        or type(result) ~= "table" or result.contractVersion ~= 1
        or result.status ~= "available" or result.ownerFarmId ~= profile.farmId then return nil end
    for _, facts in ipairs(result.sites or {}) do
        local ref, source = facts.observationRef, facts.source
        if facts.ownerFarmId == profile.farmId and facts.kind == "FREEFORM_PASTURE"
            and source and source.farmId == profile.farmId and (source.isPaddock or source.locationType == "paddock")
            and self:getVirtualPastureIdentity("FreeformPastures", source) == profile.placeableId then
            if not ref or ref.providerId ~= "FreeformPastures" or ref.profileId ~= profile.placeableId
                or facts.countStatus ~= "available" or not finite(facts.count) or facts.count < 0 then
                return nil, false
            end
            return facts, true
        end
    end
    return nil, result.complete == true
end

local function footprintOwned(profile, record, vertices)
    if not profile.isVirtualPasture then return true end
    local lands = g_farmlandManager
    if not lands or lands:getOwnerIdAtWorldPosition(record.x, record.z) ~= profile.farmId then return false end
    for index = 1, #vertices, 3 do
        if lands:getOwnerIdAtWorldPosition(vertices[index], vertices[index + 2]) ~= profile.farmId then
            return false
        end
    end
    return true
end

local function hasAuthority(self, profile)
    if not g_currentMission or not g_currentMission:getIsServer() or not self.isLoaded
        or not self.profilesByPlaceableId or self.profilesByPlaceableId[profile.placeableId] ~= profile then return false end
    if profile.isVirtualPasture then
        return profile.virtualProviderId == "FreeformPastures" and profile.farmId and profile.farmId > 0
    end
    return profile.placeable and self:isOwnedPlaceable(profile.placeable)
        and PastureProfile.getOwnerFarmId(profile.placeable) == profile.farmId
end

function manager:applyTerrainWearForProfile(profile, force)
    if not profile or not hasAuthority(self, profile) or profile.terrainWearPending
        or not self:resolveTerrainWearLayers() or not g_fruitTypeManager or not DensityMapPolygon
        or type(getTerrainHeightAtWorldPos) ~= "function" then return false end
    local day = g_currentMission.environment and g_currentMission.environment.currentMonotonicDay
    if not finite(day) or (not force and profile.lastTerrainWearPaintDay == day) then return false end
    local facts, inventoryComplete
    if profile.isVirtualPasture then facts, inventoryComplete = virtualFacts(self, profile) end
    -- Freeform removes the live session after unloading. Only restore footprints
    -- we verified when painting, after an authoritative end-session signal.
    local ended = profile.isVirtualPasture and not facts and inventoryComplete and profile.terrainWearResting
    if profile.isVirtualPasture and not facts and not ended then return false end
    local geometry = Wear.geometry(profile, self:getPastureTerrainWearPolygon(profile), facts and facts.source.polygon)
    if not geometry and not ended then return false end

    local records = profile.terrainWearPatchRecords or {}
    local dirt, mud = self:getTerrainWearSeverity(profile)
    local wetness = profile.effectiveWetness or profile.wetness or 0
    local count = ended and 0 or (facts and facts.count or profile.numSheep)
    if not finite(count) or count < 0 then return false end
    local empty = count == 0
    local recovering = empty and #records > 0 and (profile.poachingRisk or 0) < 0.30 and wetness < 0.62
    if empty and not recovering then return false end

    local restoreLayer = self:getPastureMeadowRecoveryTerrainLayer(profile) or self.terrainWearResolvedRecoveryLayer
    if restoreLayer == nil then return false end
    local proposed, recoveryLayer
    if recovering then
        recoveryLayer = restoreLayer
        proposed = records
    else
        local x, z = loadingPoint(profile)
        proposed = Wear.plan(geometry, records, day, dirt, mud, x, z)
    end

    local jobs = {}
    for _, record in ipairs(proposed) do
        if recovering and #jobs >= 4 then break end
        if (ended and record.footprintVersion == 1)
            or (geometry and Wear.contains(geometry, record.x, record.z, record.radius)) then
            local layer = recoveryLayer or (record.patchType == "mud" and self.terrainWearResolvedMudLayer
                or self.terrainWearResolvedDirtLayer)
            if layer ~= nil then
                local y = getTerrainHeightAtWorldPos(g_terrainNode, record.x, 0, record.z)
                local vertices = Wear.vertices(record, y)
                local polygon = densityPolygon(vertices)
                if footprintOwned(profile, record, vertices) and not hasCrop(polygon) then
                    jobs[#jobs + 1] = {record = record, layer = layer, vertices = vertices, polygon = polygon}
                end
            end
        end
    end
    if #jobs == 0 then return false end

    local deformation = TerrainDeformation.new(g_terrainNode)
    if not deformation then return false end
    local pending = {deformation = deformation, profile = profile, mission = g_currentMission,
        jobs = jobs, recovering = recovering, day = day, dirt = dirt, mud = mud}
    local queued, failure = pcall(function()
        deformation:enablePaintingMode()
        for _, job in ipairs(jobs) do
            deformation:addPolygonalArea(job.vertices, job.layer, false)
        end
        g_terrainDeformationQueue:queueJob(deformation, false, "onPastureWearFinished", self, pending)
    end)
    if not queued then
        deformation:delete()
        print("Warning: Pasture Welfare could not queue pasture wear: " .. tostring(failure))
        return false
    end
    profile.terrainWearPending = pending
    return true
end

function manager:onPastureWearFinished(result, _, _, pending)
    pending.deformation:delete()
    local profile = pending.profile
    profile.terrainWearPending = nil
    if result ~= TerrainDeformation.STATE_SUCCESS or g_currentMission ~= pending.mission
        or not hasAuthority(self, profile) then return end

    local stillOwned = not profile.isVirtualPasture or virtualFacts(self, profile) ~= nil
    local records = profile.terrainWearPatchRecords or {}
    if pending.recovering then
        local recovered = {}
        for _, job in ipairs(pending.jobs) do recovered[job.record] = true end
        for index = #records, 1, -1 do
            if recovered[records[index]] then table.remove(records, index) end
        end
    else
        for _, job in ipairs(pending.jobs) do
            records[#records + 1] = job.record
            if stillOwned then
                local ok, failure = pcall(function()
                    if footprintOwned(profile, job.record, job.vertices) and not hasCrop(job.polygon) then
                        trimGrass(profile, job.polygon)
                    end
                end)
                if not ok then print("Warning: Pasture Welfare could not trim worn grass: " .. tostring(failure)) end
            end
        end
    end
    profile.terrainWearPatchRecords = records
    profile.lastTerrainWearPaintDay = pending.day
    profile.lastTerrainWearDirtSeverity = pending.dirt
    profile.lastTerrainWearMudSeverity = pending.mud
    profile.lastTerrainWearBucket = math.floor(math.max(pending.dirt, pending.mud) * 10)
end
