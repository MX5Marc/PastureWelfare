-- Native husbandry grass only. Food, persistence, intake and network state remain GIANTS-owned.
local manager = SheepPastureWelfare
manager.regrowthHealthyDays = 7
manager.recommendedDaysPerPeriod = 5
manager.regrowthMinimumSoilFactor = 0.25

function manager:getControlledGrassProfile(placeable)
    if placeable == nil or not placeable.isServer or not self:isOwnedPlaceable(placeable) then return nil end
    local profile = self:getProfileForPlaceable(placeable)
    local spec = placeable.spec_husbandryMeadow
    if profile == nil or profile.isVirtualPasture or spec == nil or spec.fruitTypeInfos == nil or #spec.fruitTypeInfos == 0 then return nil end
    if spec.pendingCreateTask ~= nil or spec.pendingClearTask ~= nil then return nil end
    -- Mixed crop husbandries retain their native lifecycle in its entirety.
    for _, info in ipairs(spec.fruitTypeInfos) do
        local name = string.upper(tostring(info.fruitType.name))
        if name ~= "GRASS" and name ~= "MEADOW" then return nil end
    end
    if placeable:getOutdoorContourPolygon() == nil then return nil end
    return profile
end

function manager:projectPastureGrass(placeable, restoreGrowth)
    local spec = placeable.spec_husbandryMeadow
    local polygon = DensityMapPolygon.new()
    polygon:updateFromPolygon2D(placeable:getOutdoorContourPolygon())
    for _, info in ipairs(spec.fruitTypeInfos) do
        local fruit = info.fruitType
        local modifier = fruit:getModifier()
        local capacity = spec.capacities[info.fillTypeIndex] or 0
        if modifier ~= nil and capacity > 0 then
            polygon:applyToModifier(modifier)
            local noise = spec.fruitTypeEatFilters[fruit.index]
            spec.spwStableEatFilters = spec.spwStableEatFilters or {}
            if not spec.spwStableEatFilters[fruit.index] then
                -- Stable across reloads and shared by the native grazing visual pass.
                local seed = 0
                local id = tostring(PastureProfile.getPlaceableId(placeable))
                for i = 1, #id do seed = (seed * 31 + string.byte(id, i)) % 10001 end
                noise = PerlinNoiseFilter.new(modifier, 11, 1, 0.5, seed)
                spec.fruitTypeEatFilters[fruit.index] = noise
                spec.spwStableEatFilters[fruit.index] = true
            end
            local ratio = self.clamp((spec.fillLevels[info.fillTypeIndex] or 0) / capacity, 0, 1)
            local threshold = math.ceil((1 - ratio) * spec.eatFilterMaxValue)
            if restoreGrowth and ratio > 0 and threshold < spec.eatFilterMaxValue then
                local eaten = DensityMapFilter.new(modifier)
                eaten:setValueCompareParams(DensityValueCompareType.EQUAL, info.eatenGrowthState)
                -- Reverse the native grazing order: first-eaten patches return last.
                noise:setValueCompareParams(DensityValueCompareType.BETWEEN, threshold + 1, spec.eatFilterMaxValue)
                modifier:executeSet(info.eatableStartGrowthState, eaten, noise)
            end
            spec.dirtyFillLevels[info.fillTypeIndex] = true
        end
    end
    placeable:updateMeadowVisuals()
    placeable:updateMeadowInfo()
    placeable:raiseDirtyFlags(spec.dirtyFlag)
end

-- Seed the existing native filter before the first feeding pass after profile creation.
local originalAssign = manager.assignProfile
function manager:assignProfile(placeable)
    local profile = originalAssign(self, placeable)
    self:installPastureGrowthCallback(placeable)
    self:installPastureBalanceHooks(placeable)
    self:scalePastureFoodCapacity(placeable)
    if self:getControlledGrassProfile(placeable) ~= nil then self:projectPastureGrass(placeable, false) end
    return profile
end

function manager:installPastureGrowthCallback(placeable)
    if not placeable.isServer or placeable.spec_husbandryMeadow == nil
        or placeable.spwGrowthCallbackInstalled or type(placeable.finishMeadowGrowthUpdate) ~= "function" then return end
    local original = placeable.finishMeadowGrowthUpdate
    placeable.finishMeadowGrowthUpdate = function(target, ...)
        if self:getControlledGrassProfile(target) == nil then return original(target, ...) end
        self:projectPastureGrass(target, false)
        target.spec_husbandryMeadow.growthStartFillLevels = nil
        target.spec_husbandryMeadow.growthStartCapacities = nil
    end
    placeable.spwGrowthCallbackInstalled = true
    -- Existing placeables may already hold the original callback in the message centre.
    g_messageCenter:unsubscribe(MessageType.FINISHED_GROWTH_PERIOD, placeable)
    g_messageCenter:subscribe(MessageType.FINISHED_GROWTH_PERIOD, placeable.finishMeadowGrowthUpdate, placeable)
end

function manager:updatePastureRegrowth(hours)
    if g_currentMission == nil or not g_currentMission:getIsServer() then return end
    local growth = g_currentMission.growthSystem
    if growth ~= nil and (growth:getIsGrowingInProgress() or growth:getGrowthMode() == GrowthMode.DISABLED) then return end
    for _, profile in ipairs(self.profileList) do
        local placeable = profile.placeable
        if self:getControlledGrassProfile(placeable) ~= nil then
            local spec = placeable.spec_husbandryMeadow
            local soil = self.clamp((profile.currentCondition or 0.75) / math.max(0.05, profile.maxCondition or 0.75), self.regrowthMinimumSoilFactor, 1)
            -- Seven resting days at the recommended five-day calendar = 1.4 months.
            local calendarHours = math.max(0, hours or 1) * self.recommendedDaysPerPeriod / self:getDaysPerPeriod()
            local stocking = (profile.numSheep or 0) > 0 and self.clamp(profile.stockingPressure or 1, 0, 1) or 0
            local grazingFactor = 1 - 0.9 * stocking
            local fraction = calendarHours * soil * grazingFactor / (24 * self.regrowthHealthyDays)
            local environment = self.getPastureEnvironmentFactors ~= nil and self:getPastureEnvironmentFactors(profile) or nil
            if environment ~= nil then fraction = fraction * environment.grassRecovery end
            local cap = self.meadowCapacityCapEnabled and self:calculateMeadowCapacityFactor(profile) or 1
            local changed = false
            for fillType, capacity in pairs(spec.capacities) do
                local old = spec.fillLevels[fillType] or 0
                local level = math.max(old, math.min(capacity * cap, old + capacity * fraction))
                spec.fillLevels[fillType] = level
                changed = changed or level > old
            end
            if changed then self:projectPastureGrass(placeable, true) end
        end
    end
end

-- Also cover any types registered later; existing types use the instance hook above.
local originalFinish = PlaceableHusbandryMeadow.finishMeadowGrowthUpdate
PlaceableHusbandryMeadow.finishMeadowGrowthUpdate = function(placeable, ...)
    if manager:getControlledGrassProfile(placeable) == nil then return originalFinish(placeable, ...) end
    -- The engine may have advanced grass globally. Reapply native grazing depletion
    -- without crediting the seasonal full-capacity delta to the food store.
    manager:projectPastureGrass(placeable, false)
    placeable.spec_husbandryMeadow.growthStartFillLevels = nil
    placeable.spec_husbandryMeadow.growthStartCapacities = nil
end
