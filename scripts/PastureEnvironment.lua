-- Gameplay response to a read-only RWSM sample. No hydrology/traffic writes.
function SheepPastureWelfare:getPastureEnvironmentFactors(profile)
    local state = profile.rwsmEnvironment
    if self.wetnessProviderMode == "manual" or not self.weatherWetnessEnabled
        or profile.wetnessSource ~= "RealisticWaterSoilManagement.raw" or state == nil then
        local wetness = self.clamp(tonumber(profile.effectiveWetness or profile.wetness) or 0, 0, 1)
        local weather = g_currentMission ~= nil and g_currentMission.environment ~= nil and g_currentMission.environment.weather or nil
        local temperature = nil
        if weather ~= nil and type(weather.getCurrentTemperature) == "function" then
            local ok, value = pcall(weather.getCurrentTemperature, weather)
            if ok then temperature = tonumber(value) end
        end
        local warmth = temperature == nil and 1 or self.clamp(temperature / 8, 0, 1)
        local condition = wetness >= 0.55 and 0 or (wetness >= 0.40 and 0.35 or (wetness >= 0.25 and 0.70 or 1))
        local ground = wetness >= 0.55 and 0 or (wetness >= 0.40 and 0.25 or (wetness >= 0.25 and 0.625 or 1))
        return {sourceLabel = "Weather and ground conditions", softness = wetness,
            wearMultiplier = wetness >= 0.55 and 1.5 or 1,
            grassRecovery = warmth * (1 - self.clamp((wetness - 0.80) / 0.20, 0, 1)),
            conditionRecovery = condition * warmth, poachingRecovery = ground * warmth}
    end
    local clamp = self.clamp
    local wetness = clamp(state.effectiveWetness01 or state.rawWetness01 or 0, 0, 1)
    local saturation = clamp(state.surfaceSaturation01 or state.saturation01 or wetness, 0, 1.25)
    local rootSaturation = clamp(state.rootSaturation01 or saturation, 0, 1.25)
    local surface = clamp(state.surfaceWetnessMemory01 or 0, 0, 1)
    local bearing = clamp(state.bearingCapacity01 or 1, 0.05, 1)
    local rain = math.max(0, state.precipitationRateMMH or 0)
    local drying = math.max(0, state.surfaceDryingPotentialMMH or 0)
    local wetHours = math.max(0, state.waterlogHours or 0)
    -- Saturation is physical soil water; traffic wetness includes remembered mud.
    -- Memory/weak bearing can slow recovery, but cannot alone make moderate soil
    -- fully saturated or stop all recovery. These are PW response weights.
    local softness = math.max(clamp((saturation - 0.55) / 0.45, 0, 1),
        0.25 * clamp((surface - 0.35) / 0.55, 0, 1),
        0.35 * clamp((0.80 - bearing) / 0.60, 0, 1))
    local aeration = 1 - clamp((rootSaturation - 0.80) / 0.25, 0, 1)
    local surfaceAeration = 1 - clamp((saturation - 0.80) / 0.25, 0, 1)
    local waterlogging = 1 - clamp(wetHours / 48, 0, 1) * 0.75
    local temperature = tonumber(state.airTemperatureC)
    local warmth = temperature == nil and 1 or clamp(temperature / 8, 0, 1)
    local heat = temperature == nil and 1 or (1 - clamp((temperature - 28) / 12, 0, 1) * 0.75)
    local available = tonumber(state.rootAvailableWater01 or state.availableWater01)
    local water = available == nil and 1 or clamp(available / 0.40, 0, 1)
    local growth = water * aeration * waterlogging * warmth * heat
    local surfaceRecovery = (1 - softness) * surfaceAeration * waterlogging * warmth
        * (1 - clamp(rain / 2, 0, 1)) * (0.75 + 0.25 * clamp(drying / 0.5, 0, 1))
    return {
        sourceLabel = "RWSM ground and weather",
        softness = softness,
        wearMultiplier = 1 + 0.5 * softness,
        grassRecovery = growth,
        conditionRecovery = math.min(growth, surfaceRecovery),
        poachingRecovery = surfaceRecovery
    }
end

-- UI values keep saturation, plant-available water and millimetres distinct.
function SheepPastureWelfare:getPastureMoistureText(profile)
    local state = profile ~= nil and profile.rwsmEnvironment or nil
    if profile == nil then return "Surface condition: unavailable", "Root-zone moisture: unavailable" end
    if profile.wetnessSource ~= "RealisticWaterSoilManagement.raw" or state == nil
        or self.wetnessProviderMode == "manual" or not self.weatherWetnessEnabled then
        return string.format("Surface wetness estimate: %.0f%%", (profile.effectiveWetness or profile.wetness or 0) * 100),
            "Root-zone moisture: unavailable"
    end
    local memory = tonumber(state.surfaceWetnessMemory01)
    local condition = memory == nil and "Unknown" or (memory < 0.18 and "Dry"
        or (memory < 0.42 and "Slightly moist" or (memory < 0.68 and "Moist" or "Wet")))
    local saturation = state.surfaceSaturation01 or state.saturation01
    local surface = "Surface (0-10 cm): " .. condition
    if saturation ~= nil then surface = surface .. string.format(" | %.0f%% saturated", saturation * 100) end
    if state.surfaceWaterMM ~= nil then surface = surface .. string.format(" | %.1f mm water", state.surfaceWaterMM) end
    local root = "Root zone (10-30 cm): "
    if state.rootWaterMM ~= nil then root = root .. string.format("%.1f mm water", state.rootWaterMM)
    else root = root .. "water reading unavailable" end
    if state.rootAvailableWater01 ~= nil then
        root = root .. string.format(" | %.0f%% available water", state.rootAvailableWater01 * 100)
    end
    return surface, root
end
