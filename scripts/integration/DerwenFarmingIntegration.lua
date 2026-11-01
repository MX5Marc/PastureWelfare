-- Sheep Pasture Welfare Derwen Farming integration provider.
-- Sheep Pasture Welfare remains the authoritative owner of condition, wetness,
-- poaching, pressure and welfare. Contract v2 adds stable source references and
-- a guarded session-sync method while retaining the existing direct API fallback.

local MOD_ID = "FS25_SheepPastureWelfare"
local MOD_VERSION = tostring(SheepPastureWelfare ~= nil and SheepPastureWelfare.VERSION or "unknown")

local function getManager()
    if SheepPastureWelfare ~= nil then
        return SheepPastureWelfare
    end
    if g_currentMission ~= nil then
        return g_currentMission.SheepPastureWelfare
    end
    return nil
end

local function copyPolygon(polygon)
    local result = {}
    for _, point in ipairs(polygon or {}) do
        local x = tonumber(point ~= nil and point.x)
        local z = tonumber(point ~= nil and point.z)
        if x ~= nil and z ~= nil then
            result[#result + 1] = {x = x, z = z}
        end
    end
    return result
end

local FACT_KEYS = {
    "farmId", "fieldId", "paddockId", "isPaddock", "locationType",
    "areaHa", "forageAreaSqm", "originX", "originY", "originZ",
    "sheepCount", "baseOutdoorCapacity", "dailyFoodDemandLitres",
    "dailyFoodDemandSource", "sustainableForageRemainingLitres",
    "sustainableForageBudgetLitres", "remainingFeedLitres", "totalFeedLitres",
    "baseTotalFeedLitres", "physicalForageRemainingLitres",
    "remainingPhysicalForageLitres", "physicalForageCapacityLitres",
    "gateSecure", "grazingPausedByGate", "hasVegetationSurvey", "shelterScore",
    "spwProfileId", "spwCondition", "spwRawWetness", "spwNormalisedWetness",
    "spwWetness", "spwWetnessSource", "spwDrainage", "spwPoaching",
    "spwWelfare", "spwShelter", "spwCapacityFactor",
    "spwGroundSuitabilityFactor", "standardSheepEquivalents",
    "baseOutdoorCapacity", "recommendedMaxAnimals", "physicalStockingRatio",
    "groundPressure", "foragePressure", "grazingPressure"
}

local function copySessionFacts(source)
    local result = {}
    source = type(source) == "table" and source or {}
    for _, key in ipairs(FACT_KEYS) do
        result[key] = source[key]
    end
    result.storedClusters = source.storedClusters
    result.polygon = copyPolygon(source.polygon)
    if type(source.vegetationProfile) == "table" then
        result.vegetationProfile = {
            shelterScore = tonumber(source.vegetationProfile.shelterScore)
        }
    end
    return result
end

local function copyValue(value, seen)
    if type(value) ~= "table" then
        return value
    end
    seen = seen or {}
    if seen[value] ~= nil then
        return seen[value]
    end
    local result = {}
    seen[value] = result
    for key, child in pairs(value) do
        result[copyValue(key, seen)] = copyValue(child, seen)
    end
    return result
end

local function normaliseSource(context)
    context = type(context) == "table" and context or {}
    local source = type(context.source) == "table" and context.source or context
    local facts = copySessionFacts(context.facts or context.session)
    local sourceType = tostring(source.sourceType or context.sourceType or "")
    local sourceId = source.sourceId
    if sourceId == nil then sourceId = context.sourceId end
    local farmId = tonumber(source.farmId or context.farmId or facts.farmId) or 0
    local providerId = tostring(context.providerId or "")

    if sourceType == "GOLDEN_HOOF_FIELD" then
        providerId = "GoldenHoof"
        facts.fieldId = tonumber(sourceId) or tonumber(facts.fieldId) or 0
        facts.isPaddock = false
        facts.locationType = "field"
        sourceId = facts.fieldId
    elseif sourceType == "FREEFORM_PASTURE" or sourceType == "FREEFORM_PADDOCK" or sourceType == "FREEFORM_FIELD" then
        providerId = "FreeformPastures"
        local isPaddock = sourceType == "FREEFORM_PADDOCK"
            or facts.isPaddock == true
            or facts.locationType == "paddock"
            or tonumber(facts.fieldId) ~= nil and tonumber(facts.fieldId) < 0
        if isPaddock then
            local paddockId = math.abs(tonumber(sourceId) or tonumber(facts.paddockId) or tonumber(facts.fieldId) or 0)
            facts.paddockId = paddockId
            if tonumber(facts.fieldId) == nil then facts.fieldId = -paddockId end
            facts.isPaddock = true
            facts.locationType = "paddock"
            sourceId = paddockId
        else
            facts.fieldId = tonumber(sourceId) or tonumber(facts.fieldId) or 0
            facts.isPaddock = false
            facts.locationType = "field"
            sourceId = facts.fieldId
        end
        sourceType = "FREEFORM_PASTURE"
    elseif providerId == "GoldenHoof" then
        sourceType = "GOLDEN_HOOF_FIELD"
        sourceId = tonumber(sourceId) or tonumber(facts.fieldId) or 0
        facts.fieldId = sourceId
        facts.isPaddock = false
        facts.locationType = "field"
    elseif providerId == "FreeformPastures" then
        sourceType = "FREEFORM_PASTURE"
        local isPaddock = facts.isPaddock == true or facts.locationType == "paddock" or (tonumber(facts.fieldId) or 0) < 0
        if isPaddock then
            sourceId = math.abs(tonumber(sourceId) or tonumber(facts.paddockId) or tonumber(facts.fieldId) or 0)
            facts.paddockId = sourceId
            facts.isPaddock = true
            facts.locationType = "paddock"
        else
            sourceId = tonumber(sourceId) or tonumber(facts.fieldId) or 0
            facts.fieldId = sourceId
            facts.isPaddock = false
            facts.locationType = "field"
        end
    end

    facts.farmId = farmId
    local sourceReference = {
        sourceType = sourceType,
        sourceId = sourceId,
        farmId = farmId,
        providerId = providerId,
        locationType = facts.locationType
    }
    return providerId, facts, sourceReference
end

local function findProfile(manager, context)
    if manager == nil then
        return nil, nil
    end
    context = type(context) == "table" and context or {}

    if type(context.profile) == "table" then
        return context.profile, nil
    end
    if context.placeable ~= nil and type(manager.getProfileForPlaceable) == "function" then
        return manager:getProfileForPlaceable(context.placeable), nil
    end

    local providerId, facts, sourceReference = normaliseSource(context)
    if (providerId == "GoldenHoof" or providerId == "FreeformPastures")
        and type(manager.getVirtualPastureIdentity) == "function" then
        local profileId = manager:getVirtualPastureIdentity(providerId, facts)
        local profile = nil
        if type(manager.profilesByPlaceableId) == "table" then
            profile = manager.profilesByPlaceableId[tostring(profileId)]
        end
        if profile == nil and type(manager.virtualProfilesById) == "table" then
            profile = manager.virtualProfilesById[tostring(profileId)]
        end
        if profile ~= nil then
            return profile, sourceReference
        end
    end

    local profileId = context.profileId or context.areaId
    if profileId ~= nil and type(manager.profilesByPlaceableId) == "table" then
        return manager.profilesByPlaceableId[tostring(profileId)], sourceReference
    end
    return nil, sourceReference
end

local function enrichSnapshot(snapshot, sourceReference)
    if type(snapshot) ~= "table" then
        return nil
    end
    local result = copyValue(snapshot)
    result.found = true
    result.source = "SheepPastureWelfare"
    if sourceReference ~= nil then
        result.sourceReference = copyValue(sourceReference)
    end
    return result
end

local function getSnapshot(context)
    local manager = getManager()
    if manager == nil then
        return nil
    end
    context = type(context) == "table" and context or {}

    local profile, sourceReference = findProfile(manager, context)
    if profile ~= nil and type(manager.getGrazingProfileSnapshot) == "function" then
        local snapshot = manager:getGrazingProfileSnapshot(profile)
        if snapshot ~= nil then
            snapshot.name = tostring(profile.name or "Pasture")
            snapshot.isVirtualPasture = profile.isVirtualPasture == true
            snapshot.virtualProviderId = profile.virtualProviderId
            snapshot.virtualPastureKey = profile.virtualPastureKey
        end
        return enrichSnapshot(snapshot, sourceReference)
    end

    local providerId, facts, resolvedReference = normaliseSource(context)
    if (providerId == "GoldenHoof" or providerId == "FreeformPastures")
        and type(manager.getGrazingSessionSnapshot) == "function" then
        return enrichSnapshot(manager:getGrazingSessionSnapshot(providerId, facts), resolvedReference)
    end
    return nil
end

local welfareProvider = {}

function welfareProvider:isAvailable(context)
    local manager = getManager()
    return manager ~= nil and manager.isLoaded == true
end

function welfareProvider:getPastureProfile(context)
    return getSnapshot(context)
end

function welfareProvider:getPastureState(context)
    return getSnapshot(context)
end

function welfareProvider:syncPastureState(context)
    local manager = getManager()
    if manager == nil or type(manager.registerOrUpdateGrazingSession) ~= "function" then
        return nil
    end
    local providerId, facts, sourceReference = normaliseSource(context)
    if providerId ~= "GoldenHoof" and providerId ~= "FreeformPastures" then
        error("unsupported pasture source reference")
    end
    local snapshot = manager:registerOrUpdateGrazingSession(providerId, facts)
    return enrichSnapshot(snapshot, sourceReference)
end

function welfareProvider:getCondition(context)
    local snapshot = getSnapshot(context)
    return snapshot ~= nil and snapshot.condition or nil
end

function welfareProvider:getWelfare(context)
    local snapshot = getSnapshot(context)
    return snapshot ~= nil and snapshot.welfare or nil
end

function welfareProvider:getPressure(context)
    local snapshot = getSnapshot(context)
    if snapshot == nil then
        return nil
    end
    return {
        profileId = snapshot.profileId,
        overall = snapshot.overallPressure or snapshot.stockingPressure or 0,
        stocking = snapshot.stockingLoad or 0,
        ground = snapshot.groundPressure or 0,
        forage = snapshot.foragePressure or 0,
        poaching = snapshot.poachingPressure or snapshot.poaching or 0,
        groundSuitabilityFactor = snapshot.groundSuitabilityFactor or 1,
        sourceReference = copyValue(snapshot.sourceReference)
    }
end

function welfareProvider:getMoistureInterpretation(context)
    local snapshot = getSnapshot(context)
    if snapshot == nil then
        return nil
    end
    return {
        profileId = snapshot.profileId,
        rawWetness = snapshot.rawWetness or snapshot.wetness or 0,
        normalisedWetness = snapshot.normalisedWetness or snapshot.wetness or 0,
        effectiveWetness = snapshot.effectiveWetness or snapshot.wetness or 0,
        source = snapshot.wetnessSource or "unknown",
        drainage = snapshot.drainage or 0,
        sourceReference = copyValue(snapshot.sourceReference)
    }
end

if g_derwenFarming ~= nil then
    g_derwenFarming:registerMod(MOD_ID, MOD_VERSION, {
        displayName = "Sheep Pasture Welfare",
        integrationStage = "grazingAreaContractV1"
    })
    g_derwenFarming:registerCapabilityOwner("pasture.welfare", MOD_ID, 1, {
        description = "Authoritative read-only pasture welfare snapshots"
    })
    g_derwenFarming:registerCapabilityOwner("pasture.condition", MOD_ID, 2, {
        description = "Authoritative pasture state by stable source reference, including guarded session synchronisation"
    })
    g_derwenFarming:registerCapabilityOwner("pasture.moistureInterpretation", MOD_ID, 1, {
        description = "Authoritative normalised and drainage-adjusted pasture wetness"
    })
    g_derwenFarming:registerProvider({
        capability = "pasture.welfare",
        providerId = "SheepPastureWelfare.welfare",
        ownerMod = MOD_ID,
        providerVersion = MOD_VERSION,
        contractVersion = 1,
        priority = 100,
        implementation = welfareProvider,
        metadata = {readOnly = true, authoritative = true, serverMutation = false}
    })
    g_derwenFarming:registerProvider({
        capability = "pasture.condition",
        providerId = "SheepPastureWelfare.condition",
        ownerMod = MOD_ID,
        providerVersion = MOD_VERSION,
        contractVersion = 2,
        priority = 100,
        implementation = welfareProvider,
        metadata = {
            readOnlySnapshots = true,
            authoritative = true,
            serverMutation = true,
            sourceReference = true,
            acceptedSourceTypes = {"GOLDEN_HOOF_FIELD", "FREEFORM_PASTURE"}
        }
    })
    g_derwenFarming:registerProvider({
        capability = "pasture.moistureInterpretation",
        providerId = "SheepPastureWelfare.moisture",
        ownerMod = MOD_ID,
        providerVersion = MOD_VERSION,
        contractVersion = 1,
        priority = 100,
        implementation = welfareProvider,
        metadata = {readOnly = true, authoritative = true, serverMutation = false}
    })
end
