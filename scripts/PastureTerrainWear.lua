-- Contained pasture wear footprints shared by ordinary and virtual pastures.
PastureTerrainWear = {}
local Wear = PastureTerrainWear
Wear.MAX_PATCHES = 320
local PAINT_BUDGET = 32
local RECOVERY_BUDGET = 12
local SEVERE_POACHING = 0.80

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

-- Equal-area, disjoint tiles make target coverage independent of patch overlap.
local function segmentHitsBox(a, b, minX, maxX, minZ, maxZ)
    local first, last = 0, 1
    local function clip(start, finish, low, high)
        local delta = finish - start
        if delta == 0 then return start >= low and start <= high end
        local enter, leave = (low - start) / delta, (high - start) / delta
        first = math.max(first, math.min(enter, leave))
        last = math.min(last, math.max(enter, leave))
        return first <= last
    end
    return clip(a.x, b.x, minX, maxX) and clip(a.z, b.z, minZ, maxZ)
end

function Wear.containsTile(geometry, record)
    local x, z = record.x, record.z
    if not Wear.contains(geometry, x, z, 0) then return false end
    local margin = record.radius + 0.10
    local previous = geometry.points[#geometry.points]
    for _, point in ipairs(geometry.points) do
        if segmentHitsBox(previous, point, x-margin, x+margin, z-margin, z+margin) then return false end
        previous = point
    end
    return true
end

local function tileKey(record)
    return string.format("%.3f:%.3f:%.3f", record.x, record.z, record.radius)
end

function Wear.tiles(geometry, hotspotX, hotspotZ)
    local width, length = geometry.maxX - geometry.minX, geometry.maxZ - geometry.minZ
    -- Snap to binary-exact quarters so XML round trips preserve tile identity.
    local step = math.max(1, math.ceil(math.max(math.sqrt(width * length / 256), width / 40, length / 40) * 4) / 4)
    local originX, originZ = math.ceil((geometry.minX + 0.15) * 4) / 4, math.ceil((geometry.minZ + 0.15) * 4) / 4
    local focusX, focusZ = hotspotX or (geometry.minX + width * 0.36), hotspotZ or (geometry.minZ + length * 0.43)
    local tiles = {}
    for col = 0, math.floor((geometry.maxX - originX) / step) - 1 do
        for row = 0, math.floor((geometry.maxZ - originZ) / step) - 1 do
            local x, z = originX + (col + 0.5) * step, originZ + (row + 0.5) * step
            local record = {x=x,z=z,radius=step/2,footprintVersion=2}
            if Wear.containsTile(geometry, record) then
                local hotspot = ((x-focusX)/width)^2 + ((z-focusZ)/length)^2
                local interior = ((x-geometry.minX)/width-0.69)^2 + ((z-geometry.minZ)/length-0.66)^2
                record.rank = math.min(hotspot, interior + 0.10) + ((col * 37 + row * 19) % 23) * 0.003
                record.key = tileKey(record)
                tiles[#tiles+1] = record
            end
        end
    end
    table.sort(tiles, function(a,b) if a.rank == b.rank then return a.key < b.key end return a.rank < b.rank end)
    return tiles
end

local function covers(vertices, x, z)
    local inside, previous = false, #vertices - 2
    for index = 1, #vertices, 3 do
        local ax, az, bx, bz = vertices[previous], vertices[previous+2], vertices[index], vertices[index+2]
        if (az > z) ~= (bz > z) and x < ax + (bx-ax)*(z-az)/(bz-az) then inside = not inside end
        previous = index
    end
    return inside
end

-- Prior saves can contain irregular or overlapping wear. Estimate its union
-- over intersected tiles once, and keep new footprints clear of that wear.
local function legacyShare(tile, legacy)
    local candidates = {}
    for _, patch in ipairs(legacy) do
        local extent = patch.record.radius
        if math.abs(tile.x-patch.record.x) < tile.radius+extent
            and math.abs(tile.z-patch.record.z) < tile.radius+extent then
            candidates[#candidates+1] = patch
        end
    end
    if #candidates == 0 then return 0, false end
    local covered = 0
    for col = -2, 2 do
        for row = -2, 2 do
            local x, z = tile.x + col*tile.radius/2.5, tile.z + row*tile.radius/2.5
            for _, patch in ipairs(candidates) do
                if covers(patch.vertices, x, z) then covered = covered + 1; break end
            end
        end
    end
    return covered/25, true
end

function Wear.vertices(record, y)
    if record.footprintVersion == 2 then
        local x, z, r = record.x, record.z, record.radius
        return {x-r,y,z-r, x+r,y,z-r, x+r,y,z+r, x-r,y,z+r}
    end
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

function Wear.hasBare(profile)
    for _, record in ipairs(profile.terrainWearPatchRecords or {}) do
        if record.bare then return true end
    end
    return false
end

local function grassFruits(profile)
    local fruits = {}
    if profile.isVirtualPasture then
        for _, name in ipairs({"GRASS", "MEADOW"}) do
            local fruit = g_fruitTypeManager:getFruitTypeByName(name)
            if fruit and isGrass(fruit) then fruits[#fruits+1] = fruit end
        end
    elseif manager:getControlledGrassProfile(profile.placeable) then
        for _, info in ipairs(profile.placeable.spec_husbandryMeadow.fruitTypeInfos) do
            if isGrass(info.fruitType) then fruits[#fruits+1] = info.fruitType end
        end
    end
    return fruits
end

-- State zero is deliberately outside the filter, so bare terrain is never
-- seeded by wear. Recovery counts emerged grass only, but severe wear
-- can still clear sown grass before it emerges.
local function grassCoverage(polygon, fruits, clear)
    local measured, cover = false, 0
    for _, fruit in ipairs(fruits) do
        local channels = fruit.numStateChannels
        local modifier
        if clear then
            if not DensityMapModifier or not DensityIndexCompareMode or not fruit.terrainDataPlaneId
                or not channels or channels <= 0 then return nil end
            modifier = DensityMapModifier.new(fruit.terrainDataPlaneId, fruit.startStateChannel, channels, g_terrainNode)
            if not modifier then return nil end
            modifier:setNewTypeIndexMode(DensityIndexCompareMode.ZERO)
        else
            modifier = fruit:getModifier()
        end
        if modifier and channels and channels > 0 then
            polygon:applyToModifier(modifier)
            local filter = DensityMapFilter.new(modifier)
            filter:setValueCompareParams(DensityValueCompareType.BETWEEN, 1, 2^channels - 1)
            if clear then modifier:executeSet(0, filter) end
            local _, pixels, total = modifier:executeGet(filter)
            local sownPixels = 0
            if not clear then
                local invisible = fruit:getGrowthStateByName("invisible")
                if finite(invisible) and invisible > 0 and invisible < 2^channels then
                    filter:setValueCompareParams(DensityValueCompareType.EQUAL, invisible)
                    _, sownPixels = modifier:executeGet(filter)
                end
            end
            modifier:clearPolygonPoints()
            if not finite(pixels) or not finite(sownPixels) or not finite(total) or total <= 0 then return nil end
            measured = true
            cover = math.max(cover, (pixels - sownPixels) / total)
        end
    end
    return measured and cover or nil
end

local function hasSownMeadow(polygon, fruits)
    for _, fruit in ipairs(fruits or {}) do
        if string.upper(fruit.name) == "MEADOW" then
            local invisible = fruit:getGrowthStateByName("invisible")
            local modifier = fruit:getModifier()
            if not finite(invisible) or invisible <= 0 or not modifier then return nil end
            local filter = DensityMapFilter.new(modifier)
            filter:setValueCompareParams(DensityValueCompareType.EQUAL, invisible)
            polygon:applyToModifier(modifier)
            local _, pixels = modifier:executeGet(filter)
            modifier:clearPolygonPoints()
            if finite(pixels) then return pixels > 0 end
            return nil
        end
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

local function jobFor(profile, record, layer)
    local y = getTerrainHeightAtWorldPos(g_terrainNode, record.x, 0, record.z)
    if not finite(y) then return nil end
    local vertices = Wear.vertices(record, y)
    local polygon = densityPolygon(vertices)
    if footprintOwned(profile, record, vertices) and not hasCrop(polygon) then
        return {record=record, layer=layer, vertices=vertices, polygon=polygon}
    end
end

-- Clip the saved scar to the convex work strip, in world coordinates.
local function clipScar(record, strip)
    local vertices = Wear.vertices(record, 0)
    local cross = (strip[2].x-strip[1].x)*(strip[4].z-strip[1].z)
        - (strip[2].z-strip[1].z)*(strip[4].x-strip[1].x)
    if math.abs(cross) < 0.00001 then return nil end
    local sign = cross > 0 and 1 or -1
    for index, a in ipairs(strip) do
        if #vertices < 9 then return nil end
        local b = strip[index % #strip + 1]
        local dx, dz = b.x-a.x, b.z-a.z
        local previousX, previousZ = vertices[#vertices-2], vertices[#vertices]
        local previousSide = sign*(dx*(previousZ-a.z)-dz*(previousX-a.x))
        local clipped = {}
        for point = 1, #vertices, 3 do
            local x, z = vertices[point], vertices[point+2]
            local side = sign*(dx*(z-a.z)-dz*(x-a.x))
            if (side >= 0) ~= (previousSide >= 0) then
                local fraction = previousSide/(previousSide-side)
                clipped[#clipped+1] = previousX+fraction*(x-previousX)
                clipped[#clipped+1] = 0
                clipped[#clipped+1] = previousZ+fraction*(z-previousZ)
            end
            if side >= 0 then
                clipped[#clipped+1], clipped[#clipped+2], clipped[#clipped+3] = x, 0, z
            end
            previousX, previousZ, previousSide = x, z, side
        end
        vertices = clipped
    end
    if #vertices >= 9 then return vertices end
end

local function emptyScarGeometry(self, profile)
    if not hasAuthority(self, profile) then return nil, false end
    if profile.isVirtualPasture then
        local facts, complete = virtualFacts(self, profile)
        if facts and facts.count == 0 then
            return Wear.geometry(profile, nil, facts.source.polygon), false
        end
        return nil, not facts and complete and profile.terrainWearResting == true
    end
    if profile.placeable.getNumOfAnimals and profile.placeable:getNumOfAnimals() == 0 then
        return Wear.geometry(profile, self:getPastureTerrainWearPolygon(profile)), false
    end
    return nil, false
end

local function repairGeometry(self, profile)
    local wetness = profile.effectiveWetness or profile.wetness
    if profile.terrainWearPending or not finite(wetness) or wetness < 0 or wetness >= 0.55
        or not finite(profile.poachingRisk) or profile.poachingRisk < 0 or profile.poachingRisk >= 0.30 then
        return nil, false
    end
    return emptyScarGeometry(self, profile)
end

local function meadowFruit(profile)
    for _, fruit in ipairs(grassFruits(profile)) do
        if string.upper(fruit.name) == "MEADOW" and fruit.terrainDataPlaneId
            and fruit.numStateChannels and fruit.numStateChannels > 0 then return fruit end
    end
end

local function offFieldFilter()
    local system = g_currentMission.fieldGroundSystem
    if not system or not FieldDensityMap then return nil end
    local map, start, channels = system:getDensityMapData(FieldDensityMap.GROUND_TYPE)
    if not map then return nil end
    local filter = DensityMapFilter.new(map, start, channels)
    filter:setValueCompareParams(DensityValueCompareType.EQUAL, 0)
    return filter
end

local function stageSeedFinish(self, profile, record, vertices)
    local ground = g_groundTypeManager
    local layer = ground and ground.terrainLayerMapping and ground.terrainLayerMapping.DIRTDARK
    if not finite(layer) or layer < 0 then return end
    local jobs = self.seedFinishJobs or {}
    if #jobs >= 96 then return end
    jobs[#jobs+1] = {profile=profile, record=record, vertices=vertices, layer=layer}
    self.seedFinishJobs = jobs
end

local function seedFinishCandidate(self, job, field)
    local profile, record = job.profile, job.record
    if profile.terrainWearPending or not record.bare then return false end
    local geometry, ended = emptyScarGeometry(self, profile)
    if not ended and (not geometry or not Wear.containsTile(geometry, record)) then return false end
    if not footprintOwned(profile, record, Wear.vertices(record, 0)) then return false end
    local tracked = false
    for _, current in ipairs(profile.terrainWearPatchRecords or {}) do
        if current == record then tracked = true; break end
    end
    if not tracked then return false end
    local polygon = densityPolygon(job.vertices)
    polygon:applyToModifier(field)
    local density, _, total = field:executeGet()
    field:clearPolygonPoints()
    if density ~= 0 or not finite(total) or total <= 0 or hasCrop(polygon)
        or not hasSownMeadow(polygon, grassFruits(profile)) then return false end
    for index = 1, #job.vertices, 3 do
        local y = getTerrainHeightAtWorldPos(g_terrainNode, job.vertices[index], 0, job.vertices[index+2])
        if not finite(y) then return false end
        job.vertices[index+1] = y
    end
    return true
end

local function flushSeedFinish(self)
    if not self.seedFinishJobs or self.seedFinishPending then return end
    local queue = g_terrainDeformationQueue
    if not self.isLoaded or not g_currentMission or not g_currentMission:getIsServer()
        or not queue or not TerrainDeformation or not FieldDensityMap then return end
    -- Wait for an idle queue so the fresh field and ownership checks apply
    -- immediately before this paint batch can start.
    if queue.currentJob or queue.jobQueue[1] then return end
    local staged = self.seedFinishJobs
    self.seedFinishJobs = nil
    local system = g_currentMission.fieldGroundSystem
    if not system then return end
    local map, start, channels = system:getDensityMapData(FieldDensityMap.GROUND_TYPE)
    if not map then return end
    local field = DensityMapModifier.new(map, start, channels, g_terrainNode)
    local jobs, profiles = {}, {}
    for _, job in ipairs(staged) do
        if seedFinishCandidate(self, job, field) then
            jobs[#jobs+1] = job
            profiles[job.profile] = true
        end
    end
    if #jobs == 0 then return end
    local deformation = TerrainDeformation.new(g_terrainNode)
    if not deformation then return end
    local pending = {deformation=deformation, jobs=jobs, profiles=profiles, mission=g_currentMission}
    local queued, failure = pcall(function()
        deformation:enablePaintingMode()
        for _, job in ipairs(jobs) do deformation:addPolygonalArea(job.vertices, job.layer, false) end
        pending.id = queue:queueJob(deformation, false, "onSeedFinishPainted", self, pending)
    end)
    if queued then
        self.seedFinishPending = pending
    else
        deformation:delete()
        error(failure)
    end
end

function manager:flushAgriSeedFinish()
    local ok, failure = pcall(flushSeedFinish, self)
    if not ok then print("SPW overseeded soil paint failed: " .. tostring(failure)) end
end

function manager:onSeedFinishPainted(result, _, blocked, pending)
    pending.deformation:delete()
    if self.seedFinishPending ~= pending then return end
    self.seedFinishPending = nil
    if pending.mission ~= g_currentMission or not self.isLoaded then return end
    if result == TerrainDeformation.STATE_SUCCESS then
        for _, job in ipairs(pending.jobs) do job.record.seedFinish = true end
    else
        print(string.format("SPW overseeded soil paint rejected result=%s polygons=%d blocked=%s",
            tostring(result), #pending.jobs, tostring(blocked)))
    end
end

function manager:clearAgriSeedFinish()
    self.seedFinishJobs = nil
    local pending = self.seedFinishPending
    self.seedFinishPending = nil
    if pending and g_terrainDeformationQueue and g_terrainDeformationQueue:cancelJob(pending.id) then
        pending.deformation:delete()
    end
end

local function meadowWriter(profile)
    local fruit = meadowFruit(profile)
    if not fruit then return nil end
    local state = fruit:getGrowthStateByName("invisible")
    if not finite(state) or state < 1 or state >= 2^fruit.numStateChannels then return nil end
    local modifier = DensityMapModifier.new(fruit.terrainDataPlaneId, fruit.startStateChannel,
        fruit.numStateChannels, g_terrainNode)
    modifier:setNewTypeIndexMode(DensityIndexCompareMode.UPDATE)
    local empty = DensityMapFilter.new(modifier)
    empty:setValueCompareParams(DensityValueCompareType.EQUAL, 0)
    empty:setTypeIndexCompareMode(DensityTypeCompareType.ALWAYS)
    local other = g_fruitTypeManager:getFruitTypeByName("GRASS")
    local otherEmpty
    if other and other.terrainDataPlaneId and other.terrainDataPlaneId ~= fruit.terrainDataPlaneId
        and other.numStateChannels and other.numStateChannels > 0 then
        otherEmpty = DensityMapFilter.new(other.terrainDataPlaneId, other.startStateChannel, other.numStateChannels)
        otherEmpty:setValueCompareParams(DensityValueCompareType.EQUAL, 0)
        otherEmpty:setTypeIndexCompareMode(DensityTypeCompareType.ALWAYS)
    end
    return modifier, empty, state, otherEmpty
end

function manager:repairAgri290Strip(farm, x, z, wx, wz, hx, hz)
    if not farm or farm <= 0 or not g_fruitTypeManager or not DensityMapPolygon
        or not DensityTypeCompareType or not DensityIndexCompareMode
        or not FieldDensityMap or not g_currentMission or not g_currentMission.fieldGroundSystem
        or not finite(x) or not finite(z) or not finite(wx) or not finite(wz)
        or not finite(hx) or not finite(hz) then return 0 end
    local ex, ez = wx+hx-x, wz+hz-z
    local strip = {{x=x,z=z}, {x=wx,z=wz}, {x=ex,z=ez}, {x=hx,z=hz}}
    local minX, maxX = math.min(x,wx,hx,ex), math.max(x,wx,hx,ex)
    local minZ, maxZ = math.min(z,wz,hz,ez), math.max(z,wz,hz,ez)
    local offField, restored = nil, 0
    for _, profile in ipairs(self.profileList or {}) do
        if profile.farmId == farm then
            local checked, geometry, ended, modifier, empty, state, otherEmpty
            for _, record in ipairs(profile.terrainWearPatchRecords or {}) do
                local r = record.radius
                if record.bare and record.x+r > minX and record.x-r < maxX
                    and record.z+r > minZ and record.z-r < maxZ then
                    if not checked then
                        geometry, ended = repairGeometry(self, profile)
                        if geometry or ended then modifier, empty, state, otherEmpty = meadowWriter(profile) end
                        checked = true
                    end
                    if not modifier then break end
                    if ended or Wear.containsTile(geometry, record) then
                        local vertices = clipScar(record, strip)
                        if vertices and footprintOwned(profile, record, Wear.vertices(record, 0)) then
                            local polygon = densityPolygon(vertices)
                            if not hasCrop(polygon) then
                                if not offField then
                                    offField = offFieldFilter()
                                    if not offField then return restored end
                                end
                                polygon:applyToModifier(modifier)
                                local _, pixels
                                if otherEmpty then
                                    _, pixels = modifier:executeSetWithStats(state, empty, offField, otherEmpty)
                                else
                                    _, pixels = modifier:executeSetWithStats(state, empty, offField)
                                end
                                modifier:clearPolygonPoints()
                                restored = restored + (pixels or 0)
                                if finite(pixels) and pixels > 0 then stageSeedFinish(self, profile, record, vertices) end
                            end
                        end
                    end
                end
            end
        end
    end
    return restored
end

local function emergeScars(profile, geometry, ended, fruit, sown, emerged, offField)
    local modifier = DensityMapModifier.new(fruit.terrainDataPlaneId, fruit.startStateChannel,
        fruit.numStateChannels, g_terrainNode)
    local filter = DensityMapFilter.new(modifier)
    filter:setValueCompareParams(DensityValueCompareType.EQUAL, sown)
    local total, tiles, sownPixels, cropBlocks = 0, 0, 0, 0
    for _, record in ipairs(profile.terrainWearPatchRecords or {}) do
        if record.bare and (ended or Wear.containsTile(geometry, record)) then
            local vertices = Wear.vertices(record, 0)
            if footprintOwned(profile, record, vertices) then
                local polygon = densityPolygon(vertices)
                polygon:applyToModifier(modifier)
                local _, pixels = modifier:executeGet(filter, offField)
                tiles = tiles + 1
                if finite(pixels) and pixels > 0 then
                    sownPixels = sownPixels + pixels
                    if hasCrop(polygon) then
                        cropBlocks = cropBlocks + 1
                    else
                        local _, changed = modifier:executeSetWithStats(emerged, filter, offField)
                        total = total + (changed or 0)
                    end
                end
                modifier:clearPolygonPoints()
            end
        end
    end
    return total, tiles, sownPixels, cropBlocks
end

local function finishPastureGrowth(self, period, hasQueuedGrowth)
    if not self.missionStarted or not g_currentMission or not g_currentMission:getIsServer()
        or not GrowthMode or not g_fruitTypeManager then return "mission-or-growth-api-unavailable" end
    local mode = g_currentMission.missionInfo.growthMode
    local meadow = g_fruitTypeManager:getFruitTypeByName("MEADOW")
    if not meadow or not meadow.numStateChannels or meadow.numStateChannels <= 0 then return "meadow-unavailable" end
    local sown = meadow:getGrowthStateByName("invisible")
    local emerged = meadow:getGrowthStateByName("greenSmall")
    if not finite(sown) or not finite(emerged) or sown <= 0 or emerged <= 0 or sown == emerged
        or math.max(sown, emerged) >= 2^meadow.numStateChannels then return "invalid-meadow-states" end
    local growth
    if mode == GrowthMode.SEASONAL then
        local seasonal = meadow:getSeasonalGrowthData()
        growth = seasonal and seasonal.periods and seasonal.periods[period]
    elseif mode == GrowthMode.DAILY then
        growth = meadow:getNonSeasonalGrowthData()
    else
        self.agriEmergenceDue = nil
        return "growth-mode-ineligible mode=" .. tostring(mode)
    end
    local nextState = growth and growth.growthMapping and growth.growthMapping[sown]
    print(string.format("SPW pasture growth mapping mode=%s sown=%s next=%s emerged=%s",
        tostring(mode), tostring(sown), tostring(nextState), tostring(emerged)))
    if nextState == emerged then
        self.agriEmergenceDue = true
    end
    local growthSystem = g_currentMission.growthSystem
    if hasQueuedGrowth or (growthSystem and growthSystem:getIsGrowingInProgress()) then
        return "native-growth-in-progress"
    end
    if not self.agriEmergenceDue then return "period-does-not-germinate" end
    self.agriEmergenceDue = nil
    local offField = offFieldFilter()
    if not offField then return "field-mask-unavailable" end
    local sites = 0
    for _, profile in ipairs(self.profileList or {}) do
        if Wear.hasBare(profile) then
            sites = sites + 1
            local site = profile.name or profile.placeableId
            local geometry, ended = emptyScarGeometry(self, profile)
            if meadowFruit(profile) ~= meadow then
                print(string.format("SPW pasture emergence site=%s status=no-supported-meadow", site))
            elseif not geometry and not ended then
                print(string.format("SPW pasture emergence site=%s status=no-verified-empty-footprint", site))
            else
                local count, tiles, pixels, cropBlocks = emergeScars(profile, geometry, ended, meadow, sown, emerged, offField)
                print(string.format("SPW pasture emergence site=%s tiles=%d sownOffField=%d cropBlockedTiles=%d emerged=%d",
                    site, tiles, pixels, cropBlocks, count))
            end
        end
    end
    return sites > 0 and "scars-checked" or "no-bare-scars"
end

function manager:onPasturePeriodChanged(period)
    print("SPW pasture calendar period=" .. tostring(period))
end

function manager:onPastureGrowthFinished(period, hasQueuedGrowth)
    print(string.format("SPW pasture growth finished period=%s queued=%s", tostring(period), tostring(hasQueuedGrowth)))
    local ok, outcome = pcall(finishPastureGrowth, self, period, hasQueuedGrowth)
    if ok then
        print("SPW pasture growth outcome=" .. outcome)
    else
        print("SPW pasture emergence failed: " .. tostring(outcome))
    end
end

local function endedRecovery(profile, records, restoreLayer, target, limit)
    local jobs, covered = {}, 0
    for _, record in ipairs(records) do
        if record.footprintVersion == 2 then covered = covered + (record.radius*2)^2 end
    end
    local keep = profile.terrainWearCoverageArea and target*profile.terrainWearCoverageArea
    for index = #records, 1, -1 do
        if #jobs >= limit then break end
        local record = records[index]
        local tile = record.footprintVersion == 2
        local area = (record.radius*2)^2
        if not record.bare and ((tile and ((keep and covered-area >= keep-area/2) or target == 0))
            or (record.footprintVersion == 1 and target < 0.30)) then
            local job = jobFor(profile, record, restoreLayer)
            if job then
                jobs[#jobs+1] = job
                if tile then covered = covered - area end
            end
        end
    end
    return jobs
end

-- A bare scar is a record of missing grass. Restore its surface from measured
-- emergence, independently of the pasture's stock, wetness and poaching target.
local function bareRecoveryJobs(profile, records, geometry, restoreLayer, fruits)
    local jobs = {}
    for _, record in ipairs(records) do
        if #jobs >= PAINT_BUDGET then break end
        if record.bare then
            local inside = not geometry
                or (record.footprintVersion == 2 and Wear.containsTile(geometry, record))
                or (record.footprintVersion == 1 and Wear.contains(geometry, record.x, record.z, record.radius))
            local job = inside and jobFor(profile, record, restoreLayer)
            if job and (grassCoverage(job.polygon, fruits, false) or 0) >= 0.60 then
                job.restoreBare = true
                jobs[#jobs+1] = job
            end
        end
    end
    return jobs
end

local function addBareSurfaceJobs(self, profile, records, jobs, geometry, wetness, fruits)
    if not finite(wetness) then return end
    local queued = {}
    for _, job in ipairs(jobs) do queued[job.existing or job.record] = true end
    for _, record in ipairs(records) do
        if #jobs >= PAINT_BUDGET then break end
        if record.bare and not queued[record] and (record.footprintVersion == 2 or record.seedFinish)
            and (not geometry or Wear.containsTile(geometry, record)) then
            local patchType, layer
            if wetness < 0.45 and record.patchType == "animalMud" then
                patchType, layer = "dirt", self.terrainWearResolvedDirtLayer
            elseif wetness >= 0.60 and record.patchType == "dirt" then
                patchType, layer = "animalMud", self.terrainWearResolvedAnimalMudLayer
            end
            if record.seedFinish and layer == nil then
                patchType = record.patchType
                if patchType == "animalMud" then
                    layer = self.terrainWearResolvedAnimalMudLayer
                else
                    layer = self.terrainWearResolvedDirtLayer
                end
            end
            if layer ~= nil then
                local job = jobFor(profile, record, layer)
                if job and (not record.seedFinish or hasSownMeadow(job.polygon, fruits) == false) then
                    job.retexture = patchType
                    jobs[#jobs+1] = job
                end
            end
        end
    end
end

local function coverageJobs(self, profile, geometry, records, target, wetness, restoreLayer, day, fruits, budget)
    local x, z = loadingPoint(profile)
    local tiles = Wear.tiles(geometry, x, z)
    local old, legacy = {}, {}
    for _, record in ipairs(records) do
        if record.footprintVersion == 2 then old[tileKey(record)] = record end
    end
    local grid = {}
    for _, tile in ipairs(tiles) do grid[tile.key] = true end
    for _, record in ipairs(records) do
        if record.footprintVersion ~= 2 or not grid[tileKey(record)] then
            legacy[#legacy+1] = {record=record, vertices=Wear.vertices(record, 0)}
        end
    end

    local eligible, covered, area = {}, 0, 0
    for _, tile in ipairs(tiles) do
        local job = jobFor(profile, tile)
        if job then
            job.existing = old[tile.key]
            local share
            share, job.legacyBlocked = legacyShare(tile, legacy)
            covered = covered + (job.existing and 1 or share)
            eligible[#eligible+1] = job
            area = area + (tile.radius*2)^2
        end
    end
    local goal = math.floor(target*#eligible + 0.5)
    local jobs, recovering = {}, covered > goal + 0.5
    local mudShare = self.terrainWearResolvedMudLayer and self.clamp((wetness - 0.45)/0.45,0,1) or 0
    local severe = target >= SEVERE_POACHING and self.terrainWearResolvedAnimalMudLayer ~= nil
    local function paintType(record)
        if severe then return "animalMud", self.terrainWearResolvedAnimalMudLayer end
        if ((record.x*0.173 + record.z*0.117) % 1) < mudShare then
            return "mud", self.terrainWearResolvedMudLayer
        end
        return "dirt", self.terrainWearResolvedDirtLayer
    end
    local recoveryLimit = math.min(RECOVERY_BUDGET, budget)
    if recovering then
        for index = #eligible, 1, -1 do
            local job = eligible[index]
            if job.existing and not job.existing.bare and not job.legacyBlocked and covered - 1 >= goal - 0.5 then
                job.record, job.layer = job.existing, restoreLayer
                jobs[#jobs+1] = job
                covered = covered - 1
                if #jobs >= recoveryLimit then break end
            end
        end
    elseif covered < goal - 0.5 then
        local limit = math.min(budget, Wear.MAX_PATCHES - #records)
        for _, job in ipairs(eligible) do
            if #jobs >= limit or covered >= goal - 0.5 then break end
            if not job.existing and not job.legacyBlocked then
                local record = job.record
                record.patchType, job.layer = paintType(record)
                record.severity, record.day = target, day
                job.clearGrass = severe and #fruits > 0
                jobs[#jobs+1] = job
                covered = covered + 1
            end
        end
    end

    -- When older patches prevent further expansion, clear their original
    -- footprints in bounded batches before filling those tiles next pass.
    local migrating = not recovering and #jobs == 0 and covered < goal - 0.5
    if goal == 0 or migrating or (recovering and #jobs == 0) then
        recovering = true
        for _, patch in ipairs(legacy) do
            if #jobs >= recoveryLimit then break end
            local record = patch.record
            local inside = record.footprintVersion == 2 and Wear.containsTile(geometry, record)
                or record.footprintVersion ~= 2 and Wear.contains(geometry, record.x, record.z, record.radius)
            if inside and not record.bare then
                local job = jobFor(profile, record, restoreLayer)
                if job then
                    jobs[#jobs+1] = job
                end
            end
        end
    end
    if not recovering then
        for _, job in ipairs(eligible) do
            if #jobs >= budget then break end
            if job.existing and not job.legacyBlocked and not job.existing.bare then
                local patchType, layer = paintType(job.record)
                local clear = severe and #fruits > 0
                if job.existing.patchType ~= patchType or clear then
                    job.layer, job.retexture, job.clearGrass = layer, patchType, clear
                    jobs[#jobs+1] = job
                end
            end
        end
    end
    return jobs, recovering, area, #eligible, goal
end

function manager:applyTerrainWearForProfile(profile, force)
    if not profile or not hasAuthority(self, profile) or profile.terrainWearPending
        or (self.seedFinishPending and self.seedFinishPending.profiles[profile])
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
    if not finite(count) or count < 0 or not finite(profile.poachingRisk) then return false end
    local target = self.clamp(profile.poachingRisk, 0, 1)
    local restoreLayer = self:getPastureMeadowRecoveryTerrainLayer(profile) or self.terrainWearResolvedRecoveryLayer
    if restoreLayer == nil then return false end
    local fruits = grassFruits(profile)
    local bareJobs = bareRecoveryJobs(profile, records, geometry, restoreLayer, fruits)
    local budget = PAINT_BUDGET - #bareJobs
    local jobs, recovering, area, eligible, goal = {}, false
    if ended then
        jobs, recovering = endedRecovery(profile, records, restoreLayer, target, math.min(RECOVERY_BUDGET, budget)), true
    elseif budget > 0 then
        jobs, recovering, area, eligible, goal = coverageJobs(self, profile, geometry, records, target,
            wetness, restoreLayer, day, fruits, budget)
    end
    for _, job in ipairs(bareJobs) do jobs[#jobs+1] = job end
    addBareSurfaceJobs(self, profile, records, jobs, geometry, profile.effectiveWetness or profile.wetness, fruits)
    if force and eligible then
        print(string.format("SheepPastureWelfare: %s target %.0f%% (%d/%d eligible tiles), %d %s queued",
            tostring(profile.name or profile.placeableId), target*100, goal, eligible, #jobs,
            recovering and "recovery tiles" or "wear tiles"))
    end
    if #jobs == 0 then return false end

    local deformation = TerrainDeformation.new(g_terrainNode)
    if not deformation then return false end
    local pending = {deformation = deformation, profile = profile, mission = g_currentMission,
        jobs = jobs, recovering = recovering, day = day, dirt = dirt, mud = mud, area = area, fruits = fruits}
    local queued, failure = pcall(function()
        deformation:enablePaintingMode()
        for _, job in ipairs(jobs) do
            deformation:addPolygonalArea(job.vertices, job.layer, false)
        end
        pending.jobId = g_terrainDeformationQueue:queueJob(deformation, false, "onPastureWearFinished", self, pending)
    end)
    if not queued then
        deformation:delete()
        print("Warning: Pasture Welfare could not queue pasture wear: " .. tostring(failure))
        return false
    end
    profile.terrainWearPending = pending
    return true
end

local function clearShortGrass(polygon)
    local foliage = g_currentMission and g_currentMission.foliageSystem
    if not foliage or not foliage.getDensityMapData or not DensityMapModifier or not DensityIndexCompareMode then return end
    local plane, first, channels, state = foliage:getDensityMapData("grassShort")
    if not plane or plane == 0 or not state or state <= 0 then return end
    local modifier = DensityMapModifier.new(plane, first, channels, g_terrainNode)
    if not modifier then return end
    polygon:applyToModifier(modifier)
    local filter = DensityMapFilter.new(modifier)
    filter:setValueCompareParams(DensityValueCompareType.EQUAL, state)
    modifier:setNewTypeIndexMode(DensityIndexCompareMode.ZERO)
    modifier:executeSet(0, filter)
    modifier:clearPolygonPoints()
end

local function completionBounds(jobs)
    local minX, minZ, maxX, maxZ = math.huge, math.huge, -math.huge, -math.huge
    for _, job in ipairs(jobs) do
        local vertices = job.vertices
        for index = 1, #vertices, 3 do
            minX, maxX = math.min(minX, vertices[index]), math.max(maxX, vertices[index])
            minZ, maxZ = math.min(minZ, vertices[index+2]), math.max(maxZ, vertices[index+2])
        end
    end
    return string.format("x=%.2f..%.2f z=%.2f..%.2f", minX, maxX, minZ, maxZ)
end

local function completionLog(pending, result, blocked, applied, layerHits, sampled, trackSoft, bare)
    local rejected = #pending.jobs - applied
    local status = applied == #pending.jobs and "applied" or (applied > 0 and "partial" or "rejected")
    print(string.format("SheepPastureWelfare: terrain wear completion site=%s batch=%s status=%s result=%s applied=%d rejected=%d bare=%d layerSamples=%d/%d trackSoft=%d %s blocked=%s",
        tostring(pending.profile.name or pending.profile.placeableId), tostring(pending.jobId), status, tostring(result),
        applied, rejected, bare, layerHits, sampled, trackSoft, completionBounds(pending.jobs), tostring(blocked or "")))
end

function manager:onPastureWearFinished(result, _, blocked, pending)
    pending.deformation:delete()
    local profile = pending.profile
    profile.terrainWearPending = nil
    if result ~= TerrainDeformation.STATE_SUCCESS or g_currentMission ~= pending.mission
        or not hasAuthority(self, profile) then
        completionLog(pending, result, blocked, 0, 0, 0, 0, 0)
        return
    end

    local stillOwned = not profile.isVirtualPasture or virtualFacts(self, profile) ~= nil
    local records = profile.terrainWearPatchRecords or {}
    local recovered = {}
    local layerHits, sampled, trackSoft, bare, grassRestored = 0, 0, 0, 0, 0
    for _, job in ipairs(pending.jobs) do
        local record = job.existing or job.record
        if getTerrainLayerAtWorldPos then
            local ok, weight = pcall(getTerrainLayerAtWorldPos, g_terrainNode, job.layer, record.x, 0, record.z)
            if ok and finite(weight) then
                sampled = sampled + 1
                local hit = weight > 0
                if not hit and getTerrainLayerSubLayer then
                    local subOK, sub = pcall(getTerrainLayerSubLayer, g_terrainNode, job.layer, 0)
                    if subOK and finite(sub) and sub >= 0 and sub ~= job.layer then
                        local weightOK, subWeight = pcall(getTerrainLayerAtWorldPos,
                            g_terrainNode, sub, record.x, 0, record.z)
                        hit = weightOK and finite(subWeight) and subWeight > 0
                    end
                end
                if hit then layerHits = layerHits + 1 end
            end
        end
        -- The native callback accepts or rejects the batch. Layer weights are
        -- a diagnostic sample, especially for combined terrain layers.
        if job.restoreBare or (pending.recovering and not job.retexture) then
            recovered[record] = true
            if job.restoreBare then grassRestored = grassRestored + 1 end
        else
            if job.retexture then
                record.patchType = job.retexture
                record.seedFinish = nil
            else
                records[#records + 1] = record
            end
            if record.patchType == "animalMud" and getTerrainAttributesAtWorldPos then
                local ok, _, _, _, softness = pcall(getTerrainAttributesAtWorldPos,
                    g_terrainNode, record.x, 0, record.z, true, true, true, true, false)
                if ok and finite(softness) and softness > 0 then trackSoft = trackSoft + 1 end
            end
            if stillOwned and not record.bare then
                local ok, failure = pcall(function()
                    if not footprintOwned(profile, record, job.vertices) or hasCrop(job.polygon) then return end
                    if job.clearGrass then
                        clearShortGrass(job.polygon)
                        if grassCoverage(job.polygon, pending.fruits, true) == 0 then
                            record.bare = true
                            bare = bare + 1
                        end
                    else
                        trimGrass(profile, job.polygon)
                    end
                end)
                if not ok then print("Warning: Pasture Welfare could not trim worn grass: " .. tostring(failure)) end
            end
        end
    end
    for index = #records, 1, -1 do
        if recovered[records[index]] then table.remove(records, index) end
    end
    completionLog(pending, result, blocked, #pending.jobs, layerHits, sampled, trackSoft, bare)
    if grassRestored > 0 then
        print(string.format("SheepPastureWelfare: grass surface restored site=%s patches=%d",
            tostring(profile.name or profile.placeableId), grassRestored))
    end
    profile.terrainWearPatchRecords = records
    profile.terrainWearCoverageArea = pending.area or profile.terrainWearCoverageArea
    profile.lastTerrainWearPaintDay = pending.day
    profile.lastTerrainWearDirtSeverity = pending.dirt
    profile.lastTerrainWearMudSeverity = pending.mud
    profile.lastTerrainWearBucket = math.floor(math.max(pending.dirt, pending.mud) * 10)
end
