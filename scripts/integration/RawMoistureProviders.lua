-- Raw environmental moisture adapters for the Derwen Farming integration API.
-- External mods remain the owners of their physical readings. Sheep Pasture
-- Welfare only adapts those public readings into a common read-only contract.

local MOD_ID = "FS25_SheepPastureWelfare"
local CAPABILITY = "environment.moisture.raw"

local function clamp(value, minimum, maximum)
    value = tonumber(value) or minimum
    if value < minimum then return minimum end
    if value > maximum then return maximum end
    return value
end

local function getSharedRoot()
    local root = _G
    local meta = getmetatable(_G)
    if meta ~= nil and type(meta.__index) == "table" then
        root = meta.__index
    end
    return root
end

local function getModVersion(modName, fallback)
    if g_modManager ~= nil and type(g_modManager.getModByName) == "function" then
        local ok, mod = pcall(g_modManager.getModByName, g_modManager, modName)
        if ok and type(mod) == "table" then
            return tostring(mod.version or mod.modVersion or fallback or "detected")
        end
    end
    return tostring(fallback or "detected")
end

local function getCustomEnvironment(modName)
    local root = getSharedRoot()
    local environment = rawget(root, modName)
    if type(environment) == "table" then
        return environment
    end
    environment = rawget(_G, modName)
    if type(environment) == "table" then
        return environment
    end
    return nil
end

local function getRWSMApi()
    local root = getSharedRoot()
    local candidates = {}
    local function add(candidate)
        if type(candidate) == "table" then candidates[#candidates + 1] = candidate end
    end
    for _, name in ipairs({"WaterSoilAPI", "RealisticWaterSoilAPI", "WaterSoilManagementAPI"}) do
        add(rawget(_G, name))
        add(rawget(root, name))
    end

    local environmentNames = {
        "FS25_RealisticWaterSoilManagement",
        "RealisticWaterSoilManagement"
    }
    for _, environmentName in ipairs(environmentNames) do
        local environment = getCustomEnvironment(environmentName)
        if environment ~= nil then
            add(rawget(environment, "WaterSoilAPI"))
            add(rawget(environment, "RealisticWaterSoilAPI"))
            add(rawget(environment, "WaterSoilManagementAPI"))
        end
    end

    for _, candidate in ipairs(candidates) do
        if type(candidate) == "table"
            and type(candidate.getSoilStateAtWorldPosition) == "function" then
            return candidate
        end
    end
    return nil
end

local function callApi(api, methodName, ...)
    if type(api) ~= "table" then
        return false, nil, "API unavailable"
    end
    local method = api[methodName]
    if type(method) ~= "function" then
        return false, nil, methodName .. " unavailable"
    end

    local ok, result = pcall(method, ...)
    if ok then
        return true, result, nil
    end

    local firstError = result
    ok, result = pcall(method, api, ...)
    if ok then
        return true, result, nil
    end
    return false, nil, tostring(firstError or result)
end

local function readContextPosition(context)
    context = type(context) == "table" and context or {}
    local x = tonumber(context.worldX or context.x)
    local z = tonumber(context.worldZ or context.z)
    if x == nil or z == nil then
        return nil, nil
    end
    return x, z
end

local function optionalNumber(value, minimum, maximum)
    value = tonumber(value)
    if value == nil or value ~= value or value == math.huge or value == -math.huge then return nil end
    return clamp(value, minimum, maximum)
end

local function copyRWSMState(state, x, z)
    if type(state) ~= "table" then
        return nil
    end

    local water = type(state.water) == "table" and state.water or {}
    local weather = type(state.weather) == "table" and state.weather or {}
    local topography = type(state.topography) == "table" and state.topography or {}
    local traffic = type(state.traffic) == "table" and state.traffic or {}

    local rawWetness = tonumber(water.effectiveWetness01)
        or tonumber(state.effectiveWetness)
        or tonumber(state.soilMoisture)
        or tonumber(state.moisture)
    if rawWetness == nil then
        return nil
    end

    return {
        schema = "derwen-environment-moisture/1",
        providerId = "RealisticWaterSoilManagement.raw",
        providerName = "Realistic Water & Soil Management",
        providerApiVersion = tostring(state.apiVersion or "unknown"),
        sourceSchema = tostring(state.schema or "unknown"),
        x = x,
        z = z,
        rawWetness01 = clamp(rawWetness, 0, 1.20),
        availableWater01 = optionalNumber(water.available01 or state.availableWater, 0, 1.50),
        saturation01 = optionalNumber(water.saturation01 or state.saturation or state.waterSaturation, 0, 1.25),
        effectiveWetness01 = clamp(rawWetness, 0, 1.20),
        surfaceWetnessMemory01 = optionalNumber(
            water.surfaceWetnessMemory01 or state.surfaceWetnessMemory,
            0,
            1
        ),
        surfaceDryingPotentialMMH = math.max(
            0,
            tonumber(water.surfaceDryingPotentialMMH or state.surfaceDryingPotential) or 0
        ),
        precipitationRateMMH = math.max(
            0,
            tonumber(weather.precipitationRateMMH or state.currentRainRateMMH) or 0
        ),
        rainTodayMM = math.max(0, tonumber(weather.rainTodayMM or state.rainTodayMM) or 0),
        rain7DaysMM = math.max(0, tonumber(weather.rain7DaysMM or state.rain7DaysMM) or 0),
        et0DailyMM = math.max(0, tonumber(weather.et0DailyMM or state.et0DailyMM) or 0),
        airTemperatureC = tonumber(weather.airTemperatureC or state.airTemperatureC),
        windSpeed = math.max(0, tonumber(weather.windSpeed or state.windSpeed) or 0),
        humidityPercent = clamp(weather.humidityPercent or state.humidityPercent or 70, 0, 100),
        solar01 = clamp(weather.solar01 or state.solar01, 0, 1.25),
        topographicWetness01 = clamp(topography.wetness01 or state.topographicWetness, 0, 1),
        lowSpotDepthM = math.max(0, tonumber(topography.lowSpotDepthM or state.lowSpotDepthM) or 0),
        waterlogHours = math.max(0, tonumber(topography.waterlogHours or state.waterlogHours) or 0),
        bearingCapacity01 = optionalNumber(traffic.bearingCapacity or state.bearingCapacity, 0.05, 1),
        normalisationProfile = "linearPhysical01",
        smoothingFactor = 1.0,
        authoritativePhysicalSource = true
    }
end

-- The installed WaterSoilAPI omits the deeper water layers. Use the same
-- read-only projection as RWSM's field HUD, never getAtPosition or a write API.
local function addRWSMLayers(snapshot, x, z)
    if snapshot == nil then return nil end
    local root = getSharedRoot()
    local owners = {_G, root}
    for _, name in ipairs({"FS25_RealisticWaterSoilManagement", "RealisticWaterSoilManagement"}) do
        local environment = getCustomEnvironment(name)
        if environment ~= nil then owners[#owners + 1] = environment end
    end
    -- The generic API substitutes zero for missing drying/history fields.
    -- Read history from its owner and drying from the uncoerced soil projection.
    snapshot.rainTodayMM = nil
    snapshot.rain7DaysMM = nil
    snapshot.surfaceDryingPotentialMMH = nil
    snapshot.precipitationHistoryBasis = "calendar-scaled precipitation"
    for _, owner in ipairs(owners) do
        local weather = rawget(owner, "RWSM53WeatherSystem")
        if type(weather) == "table" then
            local function read(method, ...)
                local ok, value = callApi(weather, method, ...)
                return ok and optionalNumber(value, 0, 1000000) or nil
            end
            if snapshot.rainTodayMM == nil then snapshot.rainTodayMM = read("getRainTodayMM") end
            if snapshot.rain7DaysMM == nil then snapshot.rain7DaysMM = read("getRainLastDays", 7) end
            if snapshot.climateDayFactor == nil then snapshot.climateDayFactor = read("getClimateDayFactor") end
        end
    end
    for _, owner in ipairs(owners) do
        local api = rawget(owner, "RWSM85Agronomy")
        if type(api) == "table" and type(api.getReadOnlyStateAtPosition) == "function" then
            local ok, cell = callApi(api, "getReadOnlyStateAtPosition", x, z)
            if ok and type(cell) == "table" then
                local function percent(value, maximum)
                    local number = optionalNumber(value, 0, maximum * 100)
                    return number ~= nil and number / 100 or nil
                end
                snapshot.surfaceDryingPotentialMMH = optionalNumber(cell.surfaceDryingPotential, 0, 1000)
                snapshot.surfaceWaterMM = optionalNumber(cell.surfaceMM, 0, 1000)
                snapshot.rootWaterMM = optionalNumber(cell.rootMM, 0, 1000)
                snapshot.surfaceSaturation01 = percent(cell.surfaceSaturation, 1.25)
                snapshot.rootSaturation01 = percent(cell.rootSaturation, 1.25)
                snapshot.rootAvailableWater01 = percent(cell.root, 1.50)
                snapshot.layerSource = "RWSM HUD read-only soil layers"
                return snapshot
            end
        end
    end
    return snapshot
end

local rwsmProvider = {}

function rwsmProvider:isAvailable(context)
    local api = getRWSMApi()
    if api == nil then
        return false, "WaterSoilAPI not exposed by loaded RWSM environment"
    end
    if type(api.isReady) == "function" then
        local ok, ready, reason = pcall(api.isReady)
        if not ok then
            ok, ready, reason = pcall(api.isReady, api)
        end
        if not ok then
            return false, tostring(ready or reason)
        end
        if ready == false then
            return false, tostring(reason or "WaterSoilAPI not ready")
        end
    end
    return true
end

function rwsmProvider:getMoistureState(context)
    local x, z = readContextPosition(context)
    if x == nil or z == nil then
        return nil
    end

    local api = getRWSMApi()
    local method = type(api) == "table" and type(api.getDetailedSoilStateAtWorldPosition) == "function"
        and "getDetailedSoilStateAtWorldPosition" or "getSoilStateAtWorldPosition"
    local ok, state, errorText = callApi(api, method, x, z)
    if not ok then
        error(errorText or "WaterSoilAPI call failed")
    end

    return addRWSMLayers(copyRWSMState(state, x, z), x, z)
end

local moistureSystemProvider = {}

function moistureSystemProvider:isAvailable(context)
    local system = g_currentMission ~= nil and g_currentMission.MoistureSystem or nil
    if system == nil then
        return false, "g_currentMission.MoistureSystem unavailable"
    end
    if type(system.getMoistureAtPosition) ~= "function" then
        return false, "getMoistureAtPosition unavailable"
    end
    return true
end

function moistureSystemProvider:getMoistureState(context)
    local x, z = readContextPosition(context)
    if x == nil or z == nil then
        return nil
    end

    local system = g_currentMission ~= nil and g_currentMission.MoistureSystem or nil
    if system == nil or type(system.getMoistureAtPosition) ~= "function" then
        return nil
    end

    local ok, moisture = pcall(system.getMoistureAtPosition, system, x, z)
    if not ok then
        error(moisture)
    end
    moisture = tonumber(moisture)
    if moisture == nil then
        return nil
    end

    return {
        schema = "derwen-environment-moisture/1",
        providerId = "MoistureSystem.raw",
        providerName = "Moisture System",
        providerApiVersion = getModVersion("FS25_MoistureSystem", "detected"),
        x = x,
        z = z,
        rawWetness01 = clamp(moisture, 0, 1),
        effectiveWetness01 = clamp(moisture, 0, 1),
        normalisationProfile = "moistureSystemCompressed",
        smoothingFactor = 0.60,
        authoritativePhysicalSource = true
    }
end

if g_derwenFarming ~= nil then
    g_derwenFarming:registerCapabilityOwner(CAPABILITY, MOD_ID, 1, {
        description = "Common read-only adapter contract for raw local environmental moisture readings",
        interpretationOwner = MOD_ID,
        externalSourcesRemainAuthoritative = true
    })

    g_derwenFarming:registerProvider({
        capability = CAPABILITY,
        providerId = "RealisticWaterSoilManagement.raw",
        ownerMod = "FS25_RealisticWaterSoilManagement",
        providerVersion = getModVersion("FS25_RealisticWaterSoilManagement", "1.36.45.0"),
        contractVersion = 1,
        priority = 200,
        implementation = rwsmProvider,
        metadata = {
            adapterOwner = MOD_ID,
            externalApi = "WaterSoilAPI",
            localPhysicalState = true,
            fields = {
                "effectiveWetness", "saturation", "surfaceWetnessMemory",
                "rainfall", "ET0", "surfaceDrying", "topographicWetness"
            }
        }
    })

    g_derwenFarming:registerProvider({
        capability = CAPABILITY,
        providerId = "MoistureSystem.raw",
        ownerMod = "FS25_MoistureSystem",
        providerVersion = getModVersion("FS25_MoistureSystem", "detected"),
        contractVersion = 1,
        priority = 100,
        implementation = moistureSystemProvider,
        metadata = {
            adapterOwner = MOD_ID,
            externalApi = "g_currentMission.MoistureSystem:getMoistureAtPosition",
            localPhysicalState = true,
            fields = {"rawWetness"}
        }
    })
end
