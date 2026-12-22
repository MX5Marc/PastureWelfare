-- FS25_SheepPastureWelfare
-- Author: Derwen Modding
-- Covered shelter detection and cached live shelter scoring.
-- Geometry scans update shelterScore; the combined score reduces direct wet-weather welfare exposure.
-- Ground wetness, poaching, pasture condition and their associated damage remain unchanged.

local function spwShelterClamp(value, minimum, maximum)
    value = tonumber(value) or minimum
    if value < minimum then return minimum end
    if value > maximum then return maximum end
    return value
end

local function spwShelterSafeLower(value)
    return string.lower(tostring(value or ""))
end

local function spwShelterAddUniqueFlag(flags, seen, value)
    value = tonumber(value)
    if value ~= nil and value > 0 and seen[value] ~= true then
        seen[value] = true
        flags[#flags + 1] = value
    end
end

function SheepPastureWelfare:getShelterBand(value)
    value = spwShelterClamp(value or 0, 0, 1)
    if value >= 0.75 then return "Excellent" end
    if value >= 0.50 then return "Good" end
    if value >= 0.25 then return "Limited" end
    return "Poor"
end

function SheepPastureWelfare:getShelterDiagnosticTuning()
    self.TUNING = self.TUNING or {}
    self.TUNING.shelter = self.TUNING.shelter or {}
    local tuning = self.TUNING.shelter

    if tuning.coveredAreaFactor == nil then tuning.coveredAreaFactor = 0.40 end
    if tuning.weatherProtectionAtFullShelter == nil then tuning.weatherProtectionAtFullShelter = 0.75 end
    if tuning.automaticRescanDelayMs == nil then tuning.automaticRescanDelayMs = 1250 end
    if tuning.placeableSettlingDelayMs == nil then tuning.placeableSettlingDelayMs = 2500 end
    if tuning.baseSampleSpacing == nil then tuning.baseSampleSpacing = 2.50 end
    if tuning.coverageCellSize == nil then tuning.coverageCellSize = 2.50 end
    if tuning.maximumSamples == nil then tuning.maximumSamples = 900 end
    if tuning.targetedSampleSpacing == nil then tuning.targetedSampleSpacing = 2.0 end
    if tuning.targetedSampleRadius == nil then tuning.targetedSampleRadius = 4.0 end
    if tuning.maximumTargetPlaceables == nil then tuning.maximumTargetPlaceables = 40 end
    if tuning.minimumRoofHeight == nil then tuning.minimumRoofHeight = 1.40 end
    if tuning.maximumRoofHeight == nil then tuning.maximumRoofHeight = 14.0 end
    if tuning.minimumHorizontalNormal == nil then tuning.minimumHorizontalNormal = 0.20 end
    if tuning.minimumReportedCandidateArea == nil then tuning.minimumReportedCandidateArea = 2.0 end
    if tuning.maximumHusbandryHalfExtent == nil then tuning.maximumHusbandryHalfExtent = 80.0 end
    if tuning.husbandryBoundsPadding == nil then tuning.husbandryBoundsPadding = 4.0 end

    return tuning
end

function SheepPastureWelfare:getShelterDiagnosticEligibility(profile)
    if profile == nil then
        return false, "nil profile"
    end

    if profile.isVirtualPasture ~= true then
        if profile.placeable == nil then
            return false, "standard profile has no husbandry placeable"
        end
        return true, "standard husbandry"
    end

    local providerId = tostring(profile.virtualProviderId or "unknown")
    if providerId == "GoldenHoof" then
        return false, "Golden Hoof field excluded"
    end
    if providerId ~= "FreeformPastures" then
        return false, "unsupported virtual provider " .. providerId
    end

    local locationType = tostring(profile.externalLocationType or "")
    local isPaddock = profile.externalIsPaddock == true or locationType == "paddock"
    if not isPaddock then
        return false, "Freeform field excluded"
    end
    if type(profile.externalPasturePolygon) ~= "table" or #profile.externalPasturePolygon < 3 then
        return false, "Freeform paddock has no live polygon; re-scan or re-sync the paddock"
    end

    return true, "Freeform paddock"
end

function SheepPastureWelfare:getShelterDiagnosticCollisionMask()
    if CollisionFlag == nil then
        return nil
    end

    local flags = {}
    local seen = {}
    spwShelterAddUniqueFlag(flags, seen, CollisionFlag.STATIC_OBJECT)
    spwShelterAddUniqueFlag(flags, seen, CollisionFlag.BUILDING)
    spwShelterAddUniqueFlag(flags, seen, CollisionFlag.BUILDINGS)
    spwShelterAddUniqueFlag(flags, seen, CollisionFlag.PLACEABLE)
    -- Include trees so the diagnostic can explicitly report and reject canopy hits.
    spwShelterAddUniqueFlag(flags, seen, CollisionFlag.TREE)

    if #flags == 0 then
        return nil
    end

    local mask = flags[1]
    for i = 2, #flags do
        if bit32 ~= nil and bit32.bor ~= nil then
            mask = bit32.bor(mask, flags[i])
        else
            mask = mask + flags[i]
        end
    end
    return mask
end

function SheepPastureWelfare:getShelterTerrainHeight(x, z)
    local terrainNode = g_terrainNode or (g_currentMission ~= nil and g_currentMission.terrainRootNode or nil)
    if terrainNode ~= nil and terrainNode ~= 0 and getTerrainHeightAtWorldPos ~= nil then
        local ok, y = pcall(getTerrainHeightAtWorldPos, terrainNode, x, 0, z)
        if ok and tonumber(y) ~= nil then
            return tonumber(y)
        end
    end
    return 0
end

function SheepPastureWelfare:getShelterOwningObject(nodeId)
    if nodeId == nil or nodeId == 0 then
        return nil, nil
    end

    local nodeToObject = g_currentMission ~= nil and g_currentMission.nodeToObject or nil
    local current = nodeId
    for _ = 1, 16 do
        if nodeToObject ~= nil and nodeToObject[current] ~= nil then
            return nodeToObject[current], current
        end
        if getParent == nil then break end
        local ok, parent = pcall(getParent, current)
        if not ok or parent == nil or parent == 0 or parent == current then break end
        current = parent
    end
    return nil, nil
end

function SheepPastureWelfare:getShelterNodeName(nodeId)
    if nodeId == nil or nodeId == 0 or getName == nil then return "" end
    local ok, value = pcall(getName, nodeId)
    return ok and tostring(value or "") or ""
end

function SheepPastureWelfare:getShelterObjectName(object)
    if object == nil then return "unowned collision" end
    if object.getName ~= nil then
        local ok, value = pcall(object.getName, object)
        if ok and value ~= nil and tostring(value) ~= "" then return tostring(value) end
    end
    if object.name ~= nil and tostring(object.name) ~= "" then return tostring(object.name) end
    if object.storeItem ~= nil and object.storeItem.name ~= nil then return tostring(object.storeItem.name) end
    return tostring(object.typeName or object.className or "unnamed object")
end

function SheepPastureWelfare:getShelterObjectFilename(object)
    if object == nil then return "" end
    return tostring(object.xmlFilename or object.configFileName or object.i3dFilename or "")
end

function SheepPastureWelfare:getShelterObjectKey(object, hitObjectId)
    if object ~= nil then
        return tostring(object.uniqueId or object.id or object.rootNode or object.nodeId or object)
    end
    return "node:" .. tostring(hitObjectId or 0)
end

function SheepPastureWelfare:getShelterIsTreeHit(hitObjectId, object, nodeName)
    if hitObjectId ~= nil and hitObjectId ~= 0 and getSplitType ~= nil then
        local ok, splitType = pcall(getSplitType, hitObjectId)
        if ok and tonumber(splitType) ~= nil and tonumber(splitType) ~= 0 then
            return true, "split-shape tree"
        end
    end

    local text = spwShelterSafeLower(table.concat({
        nodeName or "",
        self:getShelterObjectName(object),
        self:getShelterObjectFilename(object)
    }, " "))
    for _, token in ipairs({"tree", "bush", "hedge", "foliage", "branch", "trunk", "canopy"}) do
        if text:find(token, 1, true) ~= nil then
            return true, "tree/vegetation name"
        end
    end
    return false, nil
end

function SheepPastureWelfare:getShelterIsNodeWithinHusbandry(profile, nodeId)
    local placeable = profile ~= nil and profile.placeable or nil
    if placeable == nil or nodeId == nil or nodeId == 0 then return false end

    local roots = {}
    local function addRoot(node)
        if node ~= nil and node ~= 0 then roots[node] = true end
    end
    addRoot(placeable.rootNode)
    addRoot(placeable.nodeId)
    for _, component in pairs(placeable.components or {}) do
        addRoot(component ~= nil and component.node or nil)
    end

    local current = nodeId
    for _ = 1, 24 do
        if roots[current] == true then return true end
        if getParent == nil then break end
        local ok, parent = pcall(getParent, current)
        if not ok or parent == nil or parent == 0 or parent == current then break end
        current = parent
    end
    return false
end

function SheepPastureWelfare:getShelterHitClassification(profile, hit)
    local tuning = self:getShelterDiagnosticTuning()
    local height = tonumber(hit.heightAboveTerrain) or 0
    local normalY = math.abs(tonumber(hit.ny) or 0)
    local owner = hit.owner
    local nodeName = hit.nodeName or ""
    local objectName = self:getShelterObjectName(owner)
    local filename = self:getShelterObjectFilename(owner)
    local text = spwShelterSafeLower(table.concat({nodeName, objectName, filename}, " "))
    local isTree, treeReason = self:getShelterIsTreeHit(hit.hitObjectId, owner, nodeName)

    if isTree then
        return false, treeReason, false
    end
    if height < (tonumber(tuning.minimumRoofHeight) or 1.4) then
        return false, "hit below roof height", false
    end
    if height > (tonumber(tuning.maximumRoofHeight) or 14) then
        return false, "hit above roof height", false
    end
    if normalY < (tonumber(tuning.minimumHorizontalNormal) or 0.2) then
        return false, "mostly vertical surface", false
    end

    local sameHusbandry = profile ~= nil and profile.placeable ~= nil
        and (owner == profile.placeable
            or (owner ~= nil and (owner.placeable == profile.placeable or owner.husbandry == profile.placeable))
            or self:getShelterIsNodeWithinHusbandry(profile, hit.hitObjectId))
    local buildingKeyword = false
    for _, token in ipairs({"roof", "shed", "barn", "stable", "shelter", "building", "husbandry", "sheep", "animalpen", "animal_pen"}) do
        if text:find(token, 1, true) ~= nil then
            buildingKeyword = true
            break
        end
    end
    local looksLikePlaceable = owner ~= nil and (owner.rootNode ~= nil or owner.spec_placeable ~= nil or owner.xmlFilename ~= nil or owner.configFileName ~= nil)

    if sameHusbandry then
        return true, "collision belongs to this husbandry", true
    end
    if profile ~= nil and profile.isVirtualPasture == true and buildingKeyword then
        return true, "named building/roof inside Freeform paddock", true
    end
    if profile ~= nil and profile.isVirtualPasture == true and looksLikePlaceable then
        return true, "placeable roof inside Freeform paddock", true
    end
    if buildingKeyword then
        return true, "nearby named building; husbandry association unconfirmed", false
    end
    if looksLikePlaceable then
        return true, "nearby placeable roof; association unconfirmed", false
    end

    return false, "horizontal overhead collision with no building owner", false
end

function SheepPastureWelfare:probeShelterRoofAt(profile, x, z)
    if raycastClosest == nil then
        return nil, "raycastClosest unavailable"
    end
    local mask = self:getShelterDiagnosticCollisionMask()
    if mask == nil then
        return nil, "no supported collision flags"
    end

    local terrainY = self:getShelterTerrainHeight(x, z)
    local tuning = self:getShelterDiagnosticTuning()
    local startY = terrainY + 0.75
    local rayLength = (tonumber(tuning.maximumRoofHeight) or 14) + 4
    local result = {
        hit = nil,
        shelterRaycastCallback = function(context, hitObjectId, hx, hy, hz, distance, nx, ny, nz, subShapeIndex, shapeId, isLast)
            context.hit = {
                hitObjectId = hitObjectId,
                x = hx,
                y = hy,
                z = hz,
                distance = distance,
                nx = nx,
                ny = ny,
                nz = nz,
                subShapeIndex = subShapeIndex,
                shapeId = shapeId,
                isLast = isLast
            }
            return false
        end
    }

    local ok, err = pcall(raycastClosest, x, startY, z, 0, 1, 0, rayLength, "shelterRaycastCallback", result, mask)
    if not ok then
        return nil, "raycast error: " .. tostring(err)
    end
    if result.hit == nil then
        return nil, "no overhead collision"
    end

    local hit = result.hit
    hit.terrainY = terrainY
    hit.heightAboveTerrain = (tonumber(hit.y) or terrainY) - terrainY
    hit.nodeName = self:getShelterNodeName(hit.hitObjectId)
    hit.owner, hit.ownerNode = self:getShelterOwningObject(hit.hitObjectId)
    hit.accepted, hit.reason, hit.strongAssociation = self:getShelterHitClassification(profile, hit)
    return hit, nil
end

local function spwShelterPointInPolygon(x, z, polygon)
    if type(polygon) ~= "table" or #polygon < 3 then return false end
    local inside = false
    local j = #polygon
    for i = 1, #polygon do
        local xi = tonumber(polygon[i].x) or 0
        local zi = tonumber(polygon[i].z) or 0
        local xj = tonumber(polygon[j].x) or 0
        local zj = tonumber(polygon[j].z) or 0
        local intersects = ((zi > z) ~= (zj > z))
        if intersects then
            local denominator = zj - zi
            if math.abs(denominator) < 0.000001 then denominator = denominator < 0 and -0.000001 or 0.000001 end
            local boundaryX = (xj - xi) * (z - zi) / denominator + xi
            if x < boundaryX then inside = not inside end
        end
        j = i
    end
    return inside
end

function SheepPastureWelfare:getShelterFreeformBounds(profile)
    local polygon = profile ~= nil and profile.externalPasturePolygon or nil
    if type(polygon) ~= "table" or #polygon < 3 then return nil end
    local minX, maxX = math.huge, -math.huge
    local minZ, maxZ = math.huge, -math.huge
    for _, point in ipairs(polygon) do
        local x = tonumber(point.x)
        local z = tonumber(point.z)
        if x ~= nil and z ~= nil then
            minX = math.min(minX, x)
            maxX = math.max(maxX, x)
            minZ = math.min(minZ, z)
            maxZ = math.max(maxZ, z)
        end
    end
    if minX == math.huge then return nil end
    return {minX = minX, maxX = maxX, minZ = minZ, maxZ = maxZ, source = "Freeform polygon"}
end

function SheepPastureWelfare:addShelterBoundsNode(bounds, node, state, depth)
    if node == nil or node == 0 then return end
    state = state or {seen = {}, count = 0}
    depth = depth or 0
    if state.seen[node] == true or state.count >= 1600 or depth > 14 then return end
    state.seen[node] = true
    state.count = state.count + 1

    -- GIANTS shape-bound helpers only accept Shape entities. pcall does not stop the
    -- engine from logging a script error when a TransformGroup, light, sound or
    -- trigger node is passed, so verify the class before calling either helper.
    local isShape = false
    if getHasClassId ~= nil and ClassIds ~= nil and ClassIds.SHAPE ~= nil then
        local okClass, hasShapeClass = pcall(getHasClassId, node, ClassIds.SHAPE)
        isShape = okClass and hasShapeClass == true
    end

    local addedShapeBounds = false
    if isShape and getShapeWorldBoundingSphere ~= nil then
        local ok, x, _, z, radius = pcall(getShapeWorldBoundingSphere, node)
        radius = tonumber(radius)
        if ok and tonumber(x) ~= nil and tonumber(z) ~= nil and radius ~= nil and radius > 0.02 and radius < 200 then
            bounds.minX = math.min(bounds.minX, x - radius)
            bounds.maxX = math.max(bounds.maxX, x + radius)
            bounds.minZ = math.min(bounds.minZ, z - radius)
            bounds.maxZ = math.max(bounds.maxZ, z + radius)
            bounds.hasValue = true
            addedShapeBounds = true
        end
    end

    -- Retain compatibility with any engine build exposing a direct world AABB helper.
    if isShape and not addedShapeBounds and getWorldBoundingBox ~= nil then
        local ok, minX, _, minZ, maxX, _, maxZ = pcall(getWorldBoundingBox, node)
        if ok and tonumber(minX) ~= nil and tonumber(maxX) ~= nil and tonumber(minZ) ~= nil and tonumber(maxZ) ~= nil
            and maxX > minX and maxZ > minZ and (maxX - minX) < 400 and (maxZ - minZ) < 400 then
            bounds.minX = math.min(bounds.minX, minX)
            bounds.maxX = math.max(bounds.maxX, maxX)
            bounds.minZ = math.min(bounds.minZ, minZ)
            bounds.maxZ = math.max(bounds.maxZ, maxZ)
            bounds.hasValue = true
        end
    end

    if getWorldTranslation ~= nil then
        local ok, x, _, z = pcall(getWorldTranslation, node)
        if ok and tonumber(x) ~= nil and tonumber(z) ~= nil then
            bounds.minX = math.min(bounds.minX, x)
            bounds.maxX = math.max(bounds.maxX, x)
            bounds.minZ = math.min(bounds.minZ, z)
            bounds.maxZ = math.max(bounds.maxZ, z)
            bounds.hasValue = true
        end
    end

    if getNumOfChildren ~= nil and getChildAt ~= nil then
        local ok, count = pcall(getNumOfChildren, node)
        if ok then
            for index = 0, (tonumber(count) or 0) - 1 do
                local okChild, child = pcall(getChildAt, node, index)
                if okChild then
                    self:addShelterBoundsNode(bounds, child, state, depth + 1)
                end
            end
        end
    end
end

function SheepPastureWelfare:getShelterHusbandryNavArea(profile)
    local spec = profile ~= nil and profile.placeable ~= nil and profile.placeable.spec_husbandryAnimals or nil
    local navigationMesh = spec ~= nil and spec.navigationMesh or nil
    if navigationMesh ~= nil and getNavMeshSurfaceArea ~= nil then
        local ok, area = pcall(getNavMeshSurfaceArea, navigationMesh)
        if ok and tonumber(area) ~= nil then return math.max(0, tonumber(area)) end
    end
    return 0
end

function SheepPastureWelfare:getShelterHusbandryBounds(profile)
    local placeable = profile ~= nil and profile.placeable or nil
    if placeable == nil then return nil end
    local tuning = self:getShelterDiagnosticTuning()
    local bounds = {minX = math.huge, maxX = -math.huge, minZ = math.huge, maxZ = -math.huge, hasValue = false}

    local nodeState = {seen = {}, count = 0}
    self:addShelterBoundsNode(bounds, placeable.rootNode or placeable.nodeId, nodeState, 0)
    for _, component in pairs(placeable.components or {}) do
        self:addShelterBoundsNode(bounds, component ~= nil and component.node or nil, nodeState, 0)
    end
    for _, point in ipairs(self:getProfileInfoReferencePoints(profile) or {}) do
        if tonumber(point.x) ~= nil and tonumber(point.z) ~= nil then
            bounds.minX = math.min(bounds.minX, point.x)
            bounds.maxX = math.max(bounds.maxX, point.x)
            bounds.minZ = math.min(bounds.minZ, point.z)
            bounds.maxZ = math.max(bounds.maxZ, point.z)
            bounds.hasValue = true
        end
    end

    local rootX, rootZ = self:getPlaceablePositionXZ(placeable)
    if not bounds.hasValue and rootX ~= nil and rootZ ~= nil then
        bounds.minX, bounds.maxX = rootX, rootX
        bounds.minZ, bounds.maxZ = rootZ, rootZ
        bounds.hasValue = true
    end
    if not bounds.hasValue then return nil end

    local navArea = self:getShelterHusbandryNavArea(profile)
    local centreX = (bounds.minX + bounds.maxX) * 0.5
    local centreZ = (bounds.minZ + bounds.maxZ) * 0.5
    local currentWidth = math.max(1, bounds.maxX - bounds.minX)
    local currentDepth = math.max(1, bounds.maxZ - bounds.minZ)
    local targetSide = navArea > 0 and math.max(18, math.sqrt(navArea) * 1.55) or 24
    local halfWidth = math.max(currentWidth * 0.5 + (tuning.husbandryBoundsPadding or 4), targetSide * 0.5)
    local halfDepth = math.max(currentDepth * 0.5 + (tuning.husbandryBoundsPadding or 4), targetSide * 0.5)
    local maximumHalf = tonumber(tuning.maximumHusbandryHalfExtent) or 80
    halfWidth = math.min(halfWidth, maximumHalf)
    halfDepth = math.min(halfDepth, maximumHalf)

    return {
        minX = centreX - halfWidth,
        maxX = centreX + halfWidth,
        minZ = centreZ - halfDepth,
        maxZ = centreZ + halfDepth,
        source = "husbandry placeable envelope",
        navArea = navArea
    }
end

function SheepPastureWelfare:getShelterDiagnosticBounds(profile)
    if profile ~= nil and profile.isVirtualPasture == true then
        return self:getShelterFreeformBounds(profile)
    end
    return self:getShelterHusbandryBounds(profile)
end

function SheepPastureWelfare:getIsShelterSampleInside(profile, x, z)
    if profile ~= nil and profile.isVirtualPasture == true then
        return spwShelterPointInPolygon(x, z, profile.externalPasturePolygon)
    end
    -- The diagnostic husbandry pass deliberately scans the whole husbandry envelope.
    -- Indoor navigation areas are often outside the outdoor contour polygon.
    return true
end

function SheepPastureWelfare:getIsShelterSampleInOutdoorContour(profile, x, z)
    if profile == nil or profile.isVirtualPasture == true then return nil end
    local polygon = self:getPastureTerrainWearPolygon(profile, 0)
    if polygon ~= nil and polygon.getIsPosInside ~= nil then
        local ok, inside = pcall(polygon.getIsPosInside, polygon, x, z)
        if ok then return inside == true end
    end
    return nil
end

function SheepPastureWelfare:getRedTapeSpaceGatherer()
    local rt = g_currentMission ~= nil and g_currentMission.RedTape or nil
    local gatherers = rt ~= nil and rt.InfoGatherer ~= nil and rt.InfoGatherer.gatherers or nil
    if type(gatherers) == "table" then
        for _, gatherer in pairs(gatherers) do
            if gatherer ~= nil and type(gatherer.getDesirableSpace) == "function" then
                if self.redTapeShelterIntegrationReported ~= true then
                    self.redTapeShelterIntegrationReported = true
                    print("[SPW Shelter] Red Tape spacing provider detected; using FarmGatherer:getDesirableSpace")
                end
                return gatherer
            end
        end
    end
    return nil
end

function SheepPastureWelfare:getShelterLivingSpacePerAnimal(ageMonths, animalTypeIndex)
    local gatherer = self:getRedTapeSpaceGatherer()
    animalTypeIndex = animalTypeIndex or (AnimalType ~= nil and AnimalType.SHEEP or nil)
    if gatherer ~= nil and animalTypeIndex ~= nil then
        local ok, value = pcall(gatherer.getDesirableSpace, gatherer, animalTypeIndex, ageMonths)
        if ok and tonumber(value) ~= nil and tonumber(value) > 0 then
            return tonumber(value), "Red Tape getDesirableSpace"
        end
    end
    if AnimalType ~= nil and AnimalType.COW ~= nil and animalTypeIndex == AnimalType.COW then
        -- Standalone gameplay tuning, not a statutory housing-space claim.
        local ageRatio = spwShelterClamp((tonumber(ageMonths) or 0) / 24, 0, 1)
        return 2.0 + 4.0 * ageRatio, "SPW cattle fallback"
    end
    local ageRatio = spwShelterClamp((tonumber(ageMonths) or 0) / 12, 0, 1)
    return 1.0 + (2.5 - 1.0) * ageRatio, "SPW Red Tape-compatible fallback"
end

function SheepPastureWelfare:getShelterRequiredArea(profile)
    local coveredFactor = tonumber(self:getShelterDiagnosticTuning().coveredAreaFactor) or 0.40
    local livingArea = 0
    local animalCount = 0
    local sourceCounts = {}

    for _, animal in ipairs(self:getProfileAnimalEntries(profile) or {}) do
        local count = math.max(0, tonumber(self:getAnimalEntryCount(animal)) or 0)
        local age = math.max(0, tonumber(self:getAnimalEntryAgeMonths(animal)) or 0)
        local typeIndex = animal.animalTypeIndex or (profile.placeable ~= nil and self:getAnimalTypeIndex(profile.placeable) or nil)
        local areaEach, source = self:getShelterLivingSpacePerAnimal(age, typeIndex)
        livingArea = livingArea + count * areaEach
        animalCount = animalCount + count
        sourceCounts[source] = (sourceCounts[source] or 0) + count
    end

    if animalCount <= 0 and tonumber(profile ~= nil and profile.numSheep) ~= nil and profile.numSheep > 0 then
        local typeIndex = profile.placeable ~= nil and self:getAnimalTypeIndex(profile.placeable) or nil
        local adultAge = AnimalType ~= nil and AnimalType.COW ~= nil and typeIndex == AnimalType.COW and 24 or 12
        local areaEach, source = self:getShelterLivingSpacePerAnimal(adultAge, typeIndex)
        livingArea = profile.numSheep * areaEach
        animalCount = profile.numSheep
        sourceCounts[source .. " (adult fallback)"] = animalCount
    end

    local sources = {}
    for source, count in pairs(sourceCounts) do
        sources[#sources + 1] = string.format("%s:%d", source, count)
    end
    table.sort(sources)

    return livingArea * coveredFactor, livingArea, animalCount, table.concat(sources, ", ")
end

function SheepPastureWelfare:getShelterFreeformTargetPlaceables(profile)
    if profile == nil or profile.isVirtualPasture ~= true or type(profile.externalPasturePolygon) ~= "table" then
        return {}
    end

    local placeableSystem = g_currentMission ~= nil and g_currentMission.placeableSystem or nil
    local placeables = placeableSystem ~= nil and placeableSystem.placeables or nil
    if placeables == nil and placeableSystem ~= nil and placeableSystem.getPlaceables ~= nil then
        local ok, value = pcall(placeableSystem.getPlaceables, placeableSystem)
        if ok then placeables = value end
    end

    local results = {}
    for _, placeable in pairs(placeables or {}) do
        if placeable ~= nil and placeable.isDeleted ~= true and placeable.isDeleting ~= true then
            local x, z = self:getPlaceablePositionXZ(placeable)
            if x ~= nil and z ~= nil and spwShelterPointInPolygon(x, z, profile.externalPasturePolygon) then
                local name = self:getShelterObjectName(placeable)
                local filename = self:getShelterObjectFilename(placeable)
                local text = spwShelterSafeLower(name .. " " .. filename)
                local priority = 1
                for _, token in ipairs({"roof", "shed", "barn", "stable", "shelter", "building", "husbandry", "animalpen", "animal_pen"}) do
                    if text:find(token, 1, true) ~= nil then priority = 0 break end
                end
                if priority > 0 then
                    for _, token in ipairs({"fence", "gate", "post", "wire", "wall"}) do
                        if text:find(token, 1, true) ~= nil then priority = 2 break end
                    end
                end
                results[#results + 1] = {placeable = placeable, x = x, z = z, name = name, priority = priority}
            end
        end
    end

    table.sort(results, function(a, b)
        if a.priority == b.priority then return tostring(a.name) < tostring(b.name) end
        return (a.priority or 1) < (b.priority or 1)
    end)
    local maximum = tonumber(self:getShelterDiagnosticTuning().maximumTargetPlaceables) or 40
    while #results > maximum do table.remove(results) end
    return results
end

function SheepPastureWelfare:addShelterDiagnosticSample(stats, profile, x, z, representedArea, source)
    if stats == nil or x == nil or z == nil then return false end
    local sampleKey = string.format("%d:%d", math.floor(x * 10 + 0.5), math.floor(z * 10 + 0.5))
    stats.sampledKeys = stats.sampledKeys or {}
    if stats.sampledKeys[sampleKey] == true then return false end
    stats.sampledKeys[sampleKey] = true

    if not self:getIsShelterSampleInside(profile, x, z) then return false end
    stats.insideSamples = stats.insideSamples + 1
    if source == "targeted" then stats.targetedSamples = (stats.targetedSamples or 0) + 1 end

    local outdoor = self:getIsShelterSampleInOutdoorContour(profile, x, z)
    if outdoor ~= nil then
        stats.outdoorKnownSamples = stats.outdoorKnownSamples + 1
        if outdoor then stats.outdoorSamples = stats.outdoorSamples + 1 end
    end

    local hit = self:probeShelterRoofAt(profile, x, z)
    if hit == nil then return true end

    stats.overheadHits = stats.overheadHits + 1
    if hit.accepted ~= true then
        local reason = tostring(hit.reason or "rejected")
        stats.rejectionReasons[reason] = (stats.rejectionReasons[reason] or 0) + 1
        return true
    end

    stats.acceptedHits = stats.acceptedHits + 1
    if hit.strongAssociation == true then
        stats.strongHits = stats.strongHits + 1
    end

    local candidateKey = self:getShelterObjectKey(hit.owner, hit.hitObjectId)
    local candidate = stats.candidates[candidateKey]
    if candidate == nil then
        candidate = {
            key = candidateKey,
            ownerName = self:getShelterObjectName(hit.owner),
            filename = self:getShelterObjectFilename(hit.owner),
            nodeNames = {},
            samples = 0,
            strongSamples = 0,
            representedArea = 0,
            strongRepresentedArea = 0,
            rawRepresentedArea = 0,
            rawStrongRepresentedArea = 0,
            assignedCells = 0,
            assignedStrongCells = 0,
            minHeight = math.huge,
            maxHeight = -math.huge,
            totalHeight = 0,
            reasons = {},
            sources = {}
        }
        stats.candidates[candidateKey] = candidate
    end

    candidate.samples = candidate.samples + 1
    if hit.strongAssociation == true then
        candidate.strongSamples = candidate.strongSamples + 1
    end
    candidate.minHeight = math.min(candidate.minHeight, hit.heightAboveTerrain or 0)
    candidate.maxHeight = math.max(candidate.maxHeight, hit.heightAboveTerrain or 0)
    candidate.totalHeight = candidate.totalHeight + (hit.heightAboveTerrain or 0)
    candidate.nodeNames[hit.nodeName ~= "" and hit.nodeName or "unnamed shape"] = true
    candidate.reasons[hit.reason or "accepted"] = true
    candidate.sources[source or "grid"] = true

    local cellSize = math.max(0.5, tonumber(stats.coverageCellSize) or 2.5)
    local originX = tonumber(stats.coverageOriginX) or 0
    local originZ = tonumber(stats.coverageOriginZ) or 0
    local cellX = math.floor((x - originX) / cellSize)
    local cellZ = math.floor((z - originZ) / cellSize)
    local cellKey = string.format("%d:%d", cellX, cellZ)

    stats.coverageCells = stats.coverageCells or {}
    local cell = stats.coverageCells[cellKey]
    if cell == nil then
        cell = {hits = 0, strongHits = 0, owners = {}}
        stats.coverageCells[cellKey] = cell
    end
    cell.hits = cell.hits + 1
    if hit.strongAssociation == true then cell.strongHits = cell.strongHits + 1 end

    local ownerCell = cell.owners[candidateKey]
    if ownerCell == nil then
        ownerCell = {hits = 0, strongHits = 0}
        cell.owners[candidateKey] = ownerCell
    end
    ownerCell.hits = ownerCell.hits + 1
    if hit.strongAssociation == true then ownerCell.strongHits = ownerCell.strongHits + 1 end
    return true
end

function SheepPastureWelfare:finaliseShelterDiagnosticAreas(stats)
    local cellArea = math.max(0.25, tonumber(stats.coverageCellArea) or 6.25)
    stats.acceptedCellCount = 0
    stats.strongCellCount = 0
    stats.rawAcceptedArea = 0
    stats.rawStrongArea = 0

    for _, candidate in pairs(stats.candidates or {}) do
        candidate.assignedCells = 0
        candidate.assignedStrongCells = 0
        candidate.rawRepresentedArea = 0
        candidate.rawStrongRepresentedArea = 0
        candidate.representedArea = 0
        candidate.strongRepresentedArea = 0
    end

    for _, cell in pairs(stats.coverageCells or {}) do
        local bestKey = nil
        local bestStrong = -1
        local bestHits = -1
        for candidateKey, ownerCell in pairs(cell.owners or {}) do
            local strong = tonumber(ownerCell.strongHits) or 0
            local hits = tonumber(ownerCell.hits) or 0
            if strong > bestStrong or (strong == bestStrong and hits > bestHits) then
                bestKey = candidateKey
                bestStrong = strong
                bestHits = hits
            end
        end

        if bestKey ~= nil then
            stats.acceptedCellCount = stats.acceptedCellCount + 1
            local candidate = stats.candidates[bestKey]
            if candidate ~= nil then
                candidate.assignedCells = candidate.assignedCells + 1
                candidate.rawRepresentedArea = candidate.rawRepresentedArea + cellArea
            end

            if (tonumber(cell.strongHits) or 0) > 0 then
                stats.strongCellCount = stats.strongCellCount + 1
                if candidate ~= nil then
                    candidate.assignedStrongCells = candidate.assignedStrongCells + 1
                    candidate.rawStrongRepresentedArea = candidate.rawStrongRepresentedArea + cellArea
                end
            end
        end
    end

    stats.rawAcceptedArea = stats.acceptedCellCount * cellArea
    stats.rawStrongArea = stats.strongCellCount * cellArea
    stats.acceptedArea = stats.rawAcceptedArea
    stats.strongArea = stats.rawStrongArea
    stats.areaCap = nil
    stats.areaCapReason = nil

    local navArea = tonumber(stats.bounds ~= nil and stats.bounds.navArea) or 0
    if stats.profile ~= nil and stats.profile.isVirtualPasture ~= true and navArea > 0 then
        stats.areaCap = navArea
        stats.areaCapReason = "husbandry navigation area"
        stats.acceptedArea = math.min(stats.acceptedArea, navArea)
        stats.strongArea = math.min(stats.strongArea, navArea)
    end

    local acceptedScale = stats.rawAcceptedArea > 0 and stats.acceptedArea / stats.rawAcceptedArea or 1
    local strongScale = stats.rawStrongArea > 0 and stats.strongArea / stats.rawStrongArea or 1
    for _, candidate in pairs(stats.candidates or {}) do
        candidate.representedArea = candidate.rawRepresentedArea * acceptedScale
        candidate.strongRepresentedArea = candidate.rawStrongRepresentedArea * strongScale
    end
end

function SheepPastureWelfare:addShelterTargetedSamples(stats, profile)
    local tuning = self:getShelterDiagnosticTuning()
    local spacing = tonumber(tuning.targetedSampleSpacing) or 2.0
    local radius = tonumber(tuning.targetedSampleRadius) or 4.0
    local targets = {}

    if profile ~= nil and profile.isVirtualPasture == true then
        for _, entry in ipairs(self:getShelterFreeformTargetPlaceables(profile)) do
            targets[#targets + 1] = entry
        end
    else
        local placeable = profile ~= nil and profile.placeable or nil
        local x, z = self:getPlaceablePositionXZ(placeable)
        if x ~= nil and z ~= nil then targets[#targets + 1] = {x = x, z = z, name = self:getShelterObjectName(placeable)} end
        for _, point in ipairs(self:getProfileInfoReferencePoints(profile) or {}) do
            if point.x ~= nil and point.z ~= nil then
                targets[#targets + 1] = {x = point.x, z = point.z, name = tostring(point.source or "husbandry reference")}
            end
            if #targets >= 30 then break end
        end
    end

    stats.targetNames = {}
    local representedArea = spacing * spacing
    for _, target in ipairs(targets) do
        stats.targetNames[#stats.targetNames + 1] = tostring(target.name or "unnamed")
        local dx = -radius
        while dx <= radius + 0.001 do
            local dz = -radius
            while dz <= radius + 0.001 do
                self:addShelterDiagnosticSample(stats, profile, target.x + dx, target.z + dz, representedArea, "targeted")
                dz = dz + spacing
            end
            dx = dx + spacing
        end
    end
    return #targets
end


function SheepPastureWelfare:getShelterPolygonSignature(polygon)
    if type(polygon) ~= "table" or #polygon < 3 then return nil end
    local parts = {}
    local count = 0
    for _, point in ipairs(polygon) do
        local x = tonumber(point ~= nil and point.x)
        local z = tonumber(point ~= nil and point.z)
        if x ~= nil and z ~= nil then
            count = count + 1
            parts[#parts + 1] = string.format("%d:%d", math.floor(x * 10 + 0.5), math.floor(z * 10 + 0.5))
        end
    end
    if count < 3 then return nil end
    return tostring(count) .. "|" .. table.concat(parts, "|")
end

function SheepPastureWelfare:updateShelterScoreForProfile(profile)
    if profile == nil then return 0 end

    local natural = spwShelterClamp(profile.naturalShelterScore or 0, 0, 1)
    local builtArea = math.max(0, tonumber(profile.builtShelterAreaSqm) or 0)
    if profile.isVirtualPasture == true then
        local eligible = self:getShelterDiagnosticEligibility(profile)
        if eligible ~= true then builtArea = 0 end
    end
    local requiredArea, fullLivingArea, animalCount, capacitySource = self:getShelterRequiredArea(profile)
    local builtCapacity = requiredArea > 0 and spwShelterClamp(builtArea / requiredArea, 0, 1) or nil
    local combined = builtCapacity ~= nil
        and spwShelterClamp(1 - ((1 - natural) * (1 - builtCapacity)), 0, 1)
        or natural

    profile.builtShelterCapacity = builtCapacity or 0
    profile.builtShelterCapacityAvailable = builtCapacity ~= nil
    profile.shelterRequiredAreaSqm = requiredArea
    profile.shelterLivingAreaSqm = fullLivingArea
    profile.shelterCapacityAnimalCount = animalCount
    profile.shelterCapacitySource = capacitySource
    profile.shelterScore = combined
    profile.shelterDataAvailable = profile.naturalShelterAvailable == true or profile.shelterScanCompleted == true
    profile.shelterSource = profile.shelterScanCompleted == true and "natural + cached built shelter" or profile.naturalShelterSource

    return combined
end

function SheepPastureWelfare:applyShelterScanResult(profile, stats, reason)
    if profile == nil or stats == nil or stats.skipped == true then return false end

    profile.builtShelterAreaSqm = math.max(0, tonumber(stats.strongArea) or 0)
    profile.builtShelterRawAreaSqm = math.max(0, tonumber(stats.rawStrongArea) or profile.builtShelterAreaSqm)
    profile.shelterScanCompleted = true
    profile.shelterScanReason = tostring(reason or "scan")
    profile.shelterScanSource = tostring(stats.bounds ~= nil and stats.bounds.source or "unknown")
    profile.shelterLastScanDay = self:getCurrentDay()
    profile.shelterLastScanHour = self:getCurrentHour()
    profile.shelterBuildingDetected = stats.detected == true
    self:updateShelterScoreForProfile(profile)
    return true
end

function SheepPastureWelfare:getIsShelterAuthority()
    if g_currentMission == nil or g_currentMission.getIsServer == nil then return true end
    return g_currentMission:getIsServer()
end

function SheepPastureWelfare:scanAndCacheShelterProfiles(reason, verbose)
    -- Geometry is deterministic and cached locally for husbandry UI. The server
    -- remains authoritative for Freeform session snapshots and welfare effects.
    local scanned, skipped = 0, 0
    for index, profile in ipairs(self.profileList or {}) do
        local result = self:scanShelterDiagnosticProfile(profile, index, {
            verbose = verbose == true,
            apply = true,
            reason = reason or "automatic scan"
        })
        if result ~= nil and result.skipped ~= true then
            scanned = scanned + 1
        else
            skipped = skipped + 1
        end
    end

    if verbose == true or self.debugEnabled == true then
        print(string.format("[SPW Shelter] cached scan complete reason=%s scanned=%d skipped=%d", tostring(reason), scanned, skipped))
    end
    return scanned, skipped
end

function SheepPastureWelfare:beginShelterShutdown(reason)
    if self.shelterShutdownStarted == true then return false end

    self.shelterShutdownStarted = true
    self.pendingShelterRescan = false
    self.pendingShelterRescanTimer = 0
    self.pendingShelterRescanReason = nil
    self.pendingShelterRescanEventCount = 0
    self.pendingPastureRegistrationRefresh = false
    self.pendingPastureRegistrationRefreshTimer = 0
    self.pendingPastureRegistrationRefreshReason = nil

    if self.debugEnabled then
        print(string.format("[SPW Shelter] mission shutdown detected; pending rescans cancelled reason=%s", tostring(reason or "mission delete")))
    end
    return true
end

function SheepPastureWelfare:getIsShelterShuttingDown()
    if self.shelterShutdownStarted == true then return true end
    local mission = g_currentMission
    if mission == nil then return true end
    if mission.SheepPastureWelfare ~= nil and mission.SheepPastureWelfare ~= self then return true end
    if mission.isExitingGame == true or mission.isDeleting == true or mission.isDeleted == true then return true end
    return false
end

function SheepPastureWelfare:scheduleShelterRescan(reason, placeable, delayMs, lifecycleEvent)
    if self.missionStarted ~= true or self:getIsShelterShuttingDown() then return false end

    if placeable ~= nil and self:isShelterRelevantPlaceable(placeable) ~= true then
        return false
    end

    local tuning = self:getShelterDiagnosticTuning()
    local defaultDelay = lifecycleEvent == true
        and (tonumber(tuning.placeableSettlingDelayMs) or 2500)
        or (tonumber(tuning.automaticRescanDelayMs) or 1250)
    local resolvedReason = tostring(reason or "placeable changed")
    local wasPending = self.pendingShelterRescan == true
    local previousReason = self.pendingShelterRescanReason

    self.pendingShelterRescan = true
    self.pendingShelterRescanTimer = math.max(250, tonumber(delayMs) or defaultDelay)
    self.pendingShelterRescanReason = resolvedReason
    if lifecycleEvent == true then
        if wasPending and previousReason == resolvedReason then
            self.pendingShelterRescanEventCount = math.max(1, tonumber(self.pendingShelterRescanEventCount) or 1) + 1
        else
            self.pendingShelterRescanEventCount = 1
        end
    else
        self.pendingShelterRescanEventCount = 0
    end

    if self.debugEnabled and not wasPending then
        print(string.format("[SPW Shelter] queued cached rescan reason=%s delay=%dms", resolvedReason, math.floor(self.pendingShelterRescanTimer + 0.5)))
    end
    return true
end

function SheepPastureWelfare:isShelterRelevantPlaceable(placeable)
    if placeable == nil then return true end
    if placeable.spec_husbandryAnimals ~= nil then return true end

    local text = spwShelterSafeLower(self:getShelterObjectName(placeable) .. " " .. self:getShelterObjectFilename(placeable))
    for _, token in ipairs({"fence", "gate", "post", "wire", "hedge", "tree", "bush", "light", "sign", "marker"}) do
        if text:find(token, 1, true) ~= nil then return false end
    end
    return true
end

function SheepPastureWelfare:installShelterPlaceableHooks()
    if Utils == nil or Utils.appendedFunction == nil then return end

    if FSBaseMission ~= nil and FSBaseMission.delete ~= nil and Utils.prependedFunction ~= nil and FSBaseMission.__spwShelterMissionDeleteHooked ~= true then
        FSBaseMission.delete = Utils.prependedFunction(FSBaseMission.delete, function(mission)
            local manager = mission ~= nil and mission.SheepPastureWelfare or nil
            if manager ~= nil and manager.beginShelterShutdown ~= nil then
                manager:beginShelterShutdown("FSBaseMission.delete")
            end
        end)
        FSBaseMission.__spwShelterMissionDeleteHooked = true
    end

    local function schedule(placeable)
        local manager = g_currentMission ~= nil and g_currentMission.SheepPastureWelfare or nil
        if manager ~= nil then
            manager:scheduleShelterRescan("placeable lifecycle settled", placeable, nil, true)
        end
    end

    if PlaceableSystem ~= nil and PlaceableSystem.addPlaceable ~= nil and PlaceableSystem.__spwShelterAddHooked ~= true then
        PlaceableSystem.addPlaceable = Utils.appendedFunction(PlaceableSystem.addPlaceable, function(_, placeable)
            schedule(placeable)
        end)
        PlaceableSystem.__spwShelterAddHooked = true
    end

    if PlaceableSystem ~= nil and PlaceableSystem.removePlaceable ~= nil and PlaceableSystem.__spwShelterRemoveHooked ~= true then
        PlaceableSystem.removePlaceable = Utils.appendedFunction(PlaceableSystem.removePlaceable, function(_, placeable)
            schedule(placeable)
        end)
        PlaceableSystem.__spwShelterRemoveHooked = true
    end

    if Placeable ~= nil and Placeable.finalizePlacement ~= nil and Placeable.__spwShelterFinalizeHooked ~= true then
        Placeable.finalizePlacement = Utils.appendedFunction(Placeable.finalizePlacement, function(placeable)
            schedule(placeable)
        end)
        Placeable.__spwShelterFinalizeHooked = true
    end

    if Placeable ~= nil and Placeable.onDelete ~= nil and Placeable.__spwShelterDeleteHooked ~= true then
        Placeable.onDelete = Utils.appendedFunction(Placeable.onDelete, function(placeable)
            schedule(placeable)
        end)
        Placeable.__spwShelterDeleteHooked = true
    end

    self.shelterPlaceableHooksInstalled = true
    if self.debugEnabled then
        print("[SPW Shelter] settled placeable lifecycle and mission-shutdown hooks installed")
    end
end

function SheepPastureWelfare:scanShelterDiagnosticProfile(profile, profileIndex, options)
    options = options or {}
    local verbose = options.verbose ~= false
    local function log(message) if verbose then print(message) end end
    local eligible, eligibilityReason = self:getShelterDiagnosticEligibility(profile)
    local name = tostring(profile ~= nil and profile.name or "Unknown")
    local provider = profile ~= nil and profile.isVirtualPasture == true and tostring(profile.virtualProviderId or "unknown") or "husbandry"

    log(string.format("[SPW Shelter] ---- profile %s: %s ----", tostring(profileIndex or "?"), name))
    log(string.format("[SPW Shelter] provider=%s eligible=%s reason=%s", provider, tostring(eligible), tostring(eligibilityReason)))
    if not eligible then
        return {eligible = false, skipped = true, reason = eligibilityReason}
    end

    local bounds = self:getShelterDiagnosticBounds(profile)
    if bounds == nil then
        log("[SPW Shelter] result=SKIPPED reason=no usable scan bounds")
        return {eligible = true, skipped = true, reason = "no scan bounds"}
    end

    local tuning = self:getShelterDiagnosticTuning()
    local width = math.max(0.1, bounds.maxX - bounds.minX)
    local depth = math.max(0.1, bounds.maxZ - bounds.minZ)
    local boundsArea = width * depth
    local spacing = math.max(tonumber(tuning.baseSampleSpacing) or 2.5, math.sqrt(boundsArea / math.max(1, tonumber(tuning.maximumSamples) or 900)))
    local cellArea = spacing * spacing

    local stats = {
        eligible = true,
        skipped = false,
        profile = profile,
        bounds = bounds,
        spacing = spacing,
        coverageCellSize = math.max(0.5, tonumber(tuning.coverageCellSize) or 2.5),
        coverageCellArea = math.max(0.25, (tonumber(tuning.coverageCellSize) or 2.5) ^ 2),
        coverageOriginX = bounds.minX,
        coverageOriginZ = bounds.minZ,
        coverageCells = {},
        insideSamples = 0,
        outdoorSamples = 0,
        outdoorKnownSamples = 0,
        overheadHits = 0,
        acceptedHits = 0,
        strongHits = 0,
        acceptedArea = 0,
        strongArea = 0,
        candidates = {},
        rejectionReasons = {},
        sampledKeys = {},
        targetedSamples = 0,
        targetNames = {}
    }

    local x = bounds.minX + spacing * 0.5
    while x <= bounds.maxX do
        local z = bounds.minZ + spacing * 0.5
        while z <= bounds.maxZ do
            self:addShelterDiagnosticSample(stats, profile, x, z, cellArea, "grid")
            z = z + spacing
        end
        x = x + spacing
    end

    local targetedPlaceables = self:addShelterTargetedSamples(stats, profile)
    self:finaliseShelterDiagnosticAreas(stats)

    local requiredCoveredArea, fullLivingArea, animals, capacitySource = self:getShelterRequiredArea(profile)
    local capacityPreview = requiredCoveredArea > 0 and spwShelterClamp(stats.strongArea / requiredCoveredArea, 0, 1) or nil
    local naturalShelter = spwShelterClamp(profile ~= nil and profile.naturalShelterScore or 0, 0, 1)
    local combinedShelterPreview = capacityPreview ~= nil
        and spwShelterClamp(1 - ((1 - naturalShelter) * (1 - capacityPreview)), 0, 1)
        or naturalShelter
    local detected = stats.strongArea >= (tonumber(tuning.minimumReportedCandidateArea) or 2)

    log(string.format(
        "[SPW Shelter] bounds=%s min=(%.1f,%.1f) max=(%.1f,%.1f) size=%.1fx%.1fm navArea=%.1fm2 spacing=%.2fm cell=%.2fm2",
        tostring(bounds.source or "unknown"), bounds.minX, bounds.minZ, bounds.maxX, bounds.maxZ, width, depth, tonumber(bounds.navArea) or 0, spacing, cellArea
    ))
    log(string.format(
        "[SPW Shelter] samples=%d targeted=%d targets=%d outdoorContour=%d/%d overheadHits=%d acceptedRays=%d strongRays=%d uniqueCells=%d strongUniqueCells=%d",
        stats.insideSamples, stats.targetedSamples, targetedPlaceables, stats.outdoorSamples, stats.outdoorKnownSamples,
        stats.overheadHits, stats.acceptedHits, stats.strongHits, stats.acceptedCellCount or 0, stats.strongCellCount or 0
    ))
    log(string.format(
        "[SPW Shelter] coverageCell=%.2fm rawUniqueArea=%.1fm2 rawStrongArea=%.1fm2 accessibleArea=%.1fm2 accessibleStrongArea=%.1fm2",
        tonumber(stats.coverageCellSize) or 2.5, tonumber(stats.rawAcceptedArea) or 0, tonumber(stats.rawStrongArea) or 0,
        tonumber(stats.acceptedArea) or 0, tonumber(stats.strongArea) or 0
    ))
    if stats.areaCap ~= nil then
        log(string.format(
            "[SPW Shelter] areaCap=%.1fm2 reason=%s rawStrong=%.1fm2 cappedStrong=%.1fm2",
            tonumber(stats.areaCap) or 0, tostring(stats.areaCapReason or "unknown"), tonumber(stats.rawStrongArea) or 0, tonumber(stats.strongArea) or 0
        ))
    end
    log(string.format(
        "[SPW Shelter] flock=%d RedTapeLivingArea=%.1fm2 coveredRequirement(%.0f%%)=%.1fm2 capacityPreview=%s source=%s",
        animals, fullLivingArea, (tonumber(tuning.coveredAreaFactor) or 0.40) * 100, requiredCoveredArea,
        capacityPreview ~= nil and string.format("%.0f%%", capacityPreview * 100) or "n/a", capacitySource ~= "" and capacitySource or "no animals"
    ))
    log(string.format(
        "[SPW Shelter] naturalShelter=%.0f%% builtShelterPreview=%s combinedShelterPreview=%.0f%% formula=1-((1-natural)*(1-built))",
        naturalShelter * 100, capacityPreview ~= nil and string.format("%.0f%%", capacityPreview * 100) or "n/a", combinedShelterPreview * 100
    ))
    local maximumWeatherProtection = spwShelterClamp(tonumber(tuning.weatherProtectionAtFullShelter) or 0.75, 0, 1)
    local weatherProtectionPreview = animals > 0 and combinedShelterPreview * maximumWeatherProtection or 0
    local effectiveWetnessPreview = spwShelterClamp(profile ~= nil and (profile.effectiveWetness or profile.wetness) or 0, 0, 1)
    local weatherExposurePreview = spwShelterClamp(effectiveWetnessPreview * (1 - weatherProtectionPreview), 0, 1)
    local welfareTuning = self.TUNING ~= nil and self.TUNING.welfare or {}
    local stockingPreview = math.max(0, tonumber(profile ~= nil and profile.stockingPressure) or 0)
    local wetnessPenaltyFactorPreview = spwShelterClamp(
        (tonumber(welfareTuning.wetnessBase) or 0.025) + (stockingPreview * (tonumber(welfareTuning.wetnessStockingWeight) or 0.065)),
        tonumber(welfareTuning.wetnessMinimum) or 0.02,
        tonumber(welfareTuning.wetnessMaximum) or 0.13)
    local rawWetnessPenaltyPreview = effectiveWetnessPreview * wetnessPenaltyFactorPreview
    local shelteredWetnessPenaltyPreview = weatherExposurePreview * wetnessPenaltyFactorPreview
    log(string.format(
        ("[SPW Shelter] welfareWeather effectiveWetness=%.0f%% shelterProtection=%.0f%% exposedWetness=%.0f%% "
            .. "wetnessPenalty=%.2f%%->%.2f%% welfareBenefit=+%.2f%% maxProtectionAtFullShelter=%.0f%% groundEffects=unchanged"),
        effectiveWetnessPreview * 100, weatherProtectionPreview * 100, weatherExposurePreview * 100,
        rawWetnessPenaltyPreview * 100, shelteredWetnessPenaltyPreview * 100,
        math.max(0, rawWetnessPenaltyPreview - shelteredWetnessPenaltyPreview) * 100,
        maximumWeatherProtection * 100
    ))

    local ordered = {}
    for _, candidate in pairs(stats.candidates) do ordered[#ordered + 1] = candidate end
    table.sort(ordered, function(a, b)
        if a.strongSamples == b.strongSamples then return a.samples > b.samples end
        return a.strongSamples > b.strongSamples
    end)

    if #ordered == 0 then
        log("[SPW Shelter] candidates=none")
    else
        for index, candidate in ipairs(ordered) do
            local names = {}
            for nodeName in pairs(candidate.nodeNames) do names[#names + 1] = nodeName end
            table.sort(names)
            local reasons = {}
            for reason in pairs(candidate.reasons) do reasons[#reasons + 1] = reason end
            table.sort(reasons)
            local sources = {}
            for source in pairs(candidate.sources or {}) do sources[#sources + 1] = source end
            table.sort(sources)
            log(string.format(
                ("[SPW Shelter] candidate[%d] owner='%s' xml='%s' rays=%d strongRays=%d cells=%d strongCells=%d area=%.1fm2 rawArea=%.1fm2 "
                    .. "avgHeight=%.2fm range=%.2f-%.2fm nodes=%s association=%s sources=%s"),
                index, tostring(candidate.ownerName), tostring(candidate.filename), candidate.samples, candidate.strongSamples,
                candidate.assignedCells or 0, candidate.assignedStrongCells or 0, candidate.strongRepresentedArea or 0, candidate.rawStrongRepresentedArea or 0,
                candidate.totalHeight / math.max(1, candidate.samples), candidate.minHeight, candidate.maxHeight,
                table.concat(names, ","), table.concat(reasons, ","), table.concat(sources, ",")
            ))
        end
    end

    local rejected = {}
    for reason, count in pairs(stats.rejectionReasons) do rejected[#rejected + 1] = string.format("%s:%d", reason, count) end
    table.sort(rejected)
    if #rejected > 0 then log("[SPW Shelter] rejected=" .. table.concat(rejected, ", ")) end
    log(string.format("[SPW Shelter] result=%s live shelter cache=%s", detected and "BUILDING CANDIDATE DETECTED" or "NO STRONG BUILDING CANDIDATE",
        options.apply == true and "updated" or "unchanged"))

    stats.detected = detected
    stats.requiredCoveredArea = requiredCoveredArea
    stats.capacityPreview = capacityPreview
    stats.naturalShelter = naturalShelter
    stats.combinedShelterPreview = combinedShelterPreview
    if options.apply == true then
        self:applyShelterScanResult(profile, stats, options.reason or "diagnostic scan")
        stats.capacityPreview = profile.builtShelterCapacityAvailable == true and profile.builtShelterCapacity or nil
        stats.combinedShelterPreview = profile.shelterScore or combinedShelterPreview
    end
    return stats
end

function SheepPastureWelfare:consoleCommandDebugShelter(profileSelector)
    print("[SPW Shelter] ================================================")
    print(string.format("[SPW Shelter] Live covered shelter diagnostic v%s", tostring(self.VERSION or "1.1.1.0")))
    print("[SPW Shelter] Scope: standard husbandries + Freeform paddocks only; Golden Hoof and all Freeform fields are excluded")
    print("[SPW Shelter] Roof cache and live shelterScore will be updated; shelter reduces direct wet-weather welfare exposure only")

    local selector = spwShelterSafeLower(profileSelector)
    local selectedIndex = tonumber(profileSelector)
    local scanned = 0
    local skipped = 0
    local detected = 0

    for index, profile in ipairs(self.profileList or {}) do
        local shouldScan = selector == "" or selector == "all" or (selectedIndex ~= nil and math.floor(selectedIndex) == index)
        if shouldScan then
            local result = self:scanShelterDiagnosticProfile(profile, index, {verbose = true, apply = true, reason = "manual diagnostic"})
            if result ~= nil and result.skipped ~= true then
                scanned = scanned + 1
                if result.detected == true then detected = detected + 1 end
            else
                skipped = skipped + 1
            end
        end
    end

    if selectedIndex ~= nil and self.profileList[math.floor(selectedIndex)] == nil then
        return string.format("SheepPastureWelfare: profile index %d not found", math.floor(selectedIndex))
    end

    print(string.format("[SPW Shelter] complete scanned=%d skipped=%d buildingCandidates=%d", scanned, skipped, detected))
    print("[SPW Shelter] ================================================")
    return string.format("SheepPastureWelfare: shelter diagnostics complete, scanned=%d candidates=%d; see log", scanned, detected)
end

function SheepPastureWelfare:consoleCommandProbeRoof()
    local x, z = self:getPlayerPositionXZ()
    if x == nil or z == nil then return "SheepPastureWelfare: player position unavailable" end

    local nearestProfile = nil
    local nearestDistance = math.huge
    for _, profile in ipairs(self.profileList or {}) do
        local eligible = self:getShelterDiagnosticEligibility(profile)
        if eligible then
            local bounds = self:getShelterDiagnosticBounds(profile)
            if bounds ~= nil then
                local cx = math.max(bounds.minX, math.min(x, bounds.maxX))
                local cz = math.max(bounds.minZ, math.min(z, bounds.maxZ))
                local dx, dz = x - cx, z - cz
                local distance = math.sqrt(dx * dx + dz * dz)
                if distance < nearestDistance then
                    nearestDistance = distance
                    nearestProfile = profile
                end
            end
        end
    end

    local hit, reason = self:probeShelterRoofAt(nearestProfile, x, z)
    print(string.format("[SPW Shelter] player roof probe position=(%.2f,%.2f) nearestProfile=%s", x, z, tostring(nearestProfile ~= nil and nearestProfile.name or "none")))
    if hit == nil then
        print("[SPW Shelter] player roof probe result=NO HIT reason=" .. tostring(reason))
        return "SheepPastureWelfare: no overhead roof collision; see log"
    end

    print(string.format(
        "[SPW Shelter] player roof probe hit node='%s' owner='%s' xml='%s' height=%.2fm normalY=%.3f accepted=%s strong=%s reason=%s",
        tostring(hit.nodeName), self:getShelterObjectName(hit.owner), self:getShelterObjectFilename(hit.owner),
        tonumber(hit.heightAboveTerrain) or 0, tonumber(hit.ny) or 0, tostring(hit.accepted == true), tostring(hit.strongAssociation == true), tostring(hit.reason)
    ))
    return "SheepPastureWelfare: overhead collision probed; see log"
end
