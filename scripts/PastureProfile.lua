-- FS25_SheepPastureWelfare
-- Author: Derwen Modding
-- v0.9.0.0
--
-- Stores and refreshes the pasture profile assigned to each owned sheep husbandry.
-- v0.3 adds dynamic refresh values: stocking pressure, basic poaching risk,
-- welfare score, condition bands, recommendation text and daily condition movement.
-- v0.5 records wetness source/debug data for weather-driven wetness.
-- v0.5.1 uses geographically neutral wetness tuning by default.
-- v0.6 adds grazing/resting state and a wetness x stocking pressure condition model.
-- v0.6.1 adds no formula changes; it supports cleaner wetness test runs from the manager.
-- v0.6.2 is a wording/recommendation pass only; no core formula changes.
-- v0.7.0 adds meadow food capacity debug values for gameplay pasture availability caps.
-- v0.7.1 adds before/after/raw meadow cap diagnostics.
-- v0.7.2 is a polish pass for meadow-cap recommendations and list output.
-- v0.8.0 supports the first simple in-game pasture information panel.
-- v0.8.1 supports the automatic HUD info-layer display.
-- v0.9.0 feeds the first read-only management screen draft.
-- v0.9.5 adds saved drainage improvement state.
-- v0.9.6 stores supplementary feed priority debug state.
-- v0.9.7 stores RLRM health pressure debug state.
-- v1.1.0.6 stores provider-normalised and drainage-adjusted wetness separately.
-- v1.1.0.7 separates instantaneous poaching pressure from accumulated poaching damage and calendar-normalises pasture recovery.
-- v1.1.0.8 adds residual-sward pressure for virtual grazing providers and uses central tuning values.
-- v1.1.0.15 applies combined natural/built shelter to direct wet-weather welfare exposure.
-- v1.1.1.0 is the quiet community-test packaging of the validated shelter system.

PastureProfile = {}
PastureProfile_mt = Class(PastureProfile)

function PastureProfile.new(placeable, customMt)
    local self = setmetatable({}, customMt or PastureProfile_mt)

    self.placeable = placeable
    self.placeableId = PastureProfile.getPlaceableId(placeable)
    self.farmId = PastureProfile.getOwnerFarmId(placeable)
    self.name = PastureProfile.getPlaceableName(placeable)

    -- Long-term pasture ceiling.
    self.maxCondition = 0.75

    -- Current pasture state, which can recover up to maxCondition.
    self.currentCondition = 0.75

    -- Dynamic weather and shelter values.
    self.wetness = 0.0
    self.wetnessSource = "initial"
    self.lastWetnessDelta = 0.0
    self.wetnessChangeReason = "No wetness change calculated yet."
    self.shelterScore = 0.0
    self.naturalShelterScore = 0.0
    self.naturalShelterAvailable = false
    self.naturalShelterSource = nil
    self.builtShelterAreaSqm = 0.0
    self.builtShelterCapacity = 0.0
    self.builtShelterCapacityAvailable = false
    self.shelterDataAvailable = false
    self.shelterWeatherProtection = 0.0
    self.weatherExposure = 0.0
    self.wetnessPenaltyBeforeShelter = 0.0
    self.wetnessPenaltyAfterShelter = 0.0
    self.shelterWelfareBenefit = 0.0
    self.shelterScanCompleted = false
    self.shelterScanReason = "not scanned"
    self.shelterScanSource = nil
    self.shelterLastScanDay = -1
    self.shelterLastScanHour = -1
    self.drainageLevel = 0.0
    self.normalisedWetness = 0.0
    self.effectiveWetness = 0.0
    self.lastDrainageCost = 0
    self.lastDrainageGain = 0.0
    self.lastDrainageMaxGain = 0.0
    self.stockingPressure = 0.0
    self.externalStockingPressure = nil
    self.standardSheepEquivalents = 0.0
    self.sustainableGrazingDaysRemaining = 0.0
    self.dailyFoodDemandLitres = 0.0
    self.dailyFoodDemandSource = "unknown"
    self.foragePressure = 0.0
    self.residualSwardRatio = 1.0
    self.residualSwardPressure = 0.0
    self.residualSwardBand = "Not available"
    self.hasResidualSwardData = false
    self.physicalForageRemainingLitres = 0.0
    self.physicalForageCapacityLitres = 0.0
    self.lastSwardConditionDamageMonthly = 0.0
    self.overallPressure = 0.0
    self.groundSuitabilityFactor = 1.0
    self.safeCapacity = 0
    -- Accumulated surface damage shown to the player. Instantaneous wet-ground
    -- hoof pressure is kept separately so poaching can build and recover over time.
    self.poachingRisk = 0.0
    self.poachingPressure = 0.0
    self.lastPoachingDelta = 0.0
    self.lastPoachingMonthlyRate = 0.0
    self.poachingChangeReason = "No poaching change calculated yet."
    self.welfareScore = 1.0
    self.supplementaryFoodCurrent = 0.0
    self.supplementaryFeedProtectingMeadow = false

    -- Daily condition movement debug data.
    self.lastConditionDelta = 0.0
    self.lastConditionMonthlyRate = 0.0
    self.conditionChangeReason = "No condition change calculated yet."
    self.daysSinceConditionUpdate = 0
    self.daysPerPeriodAtLastUpdate = 1

    self.numSheep = 0
    self.capacity = 0

    self.conditionBand = "Unknown"
    self.stockingBand = "Unknown"
    self.poachingBand = "Unknown"
    self.welfareBand = "Unknown"
    self.recommendation = "No recommendation available yet."
    self.statusText = "Status not calculated yet."
    self.adviceText = "Advice not calculated yet."

    -- v0.7 meadow capacity cap debug values. These do not edit visible grass yet;
    -- they describe/clamp the husbandry meadow food available to the animals.
    self.meadowFoodCurrent = 0.0
    self.meadowFoodCapacity = 0.0
    self.meadowAllowedFood = 0.0
    self.meadowCapacityFactor = 1.0
    self.lastMeadowAdjustment = 0.0
    self.meadowFoodBefore = 0.0
    self.meadowFoodAfter = 0.0
    self.meadowRawFoodCurrent = 0.0
    self.meadowRawFoodCapacity = 0.0
    self.meadowCapReason = "Meadow capacity not calculated yet."

    -- v0.6 pressure model values. These are debug-visible because the current
    -- goal is testing whether the pasture model feels right before animal effects.
    self.grazingState = "Unknown"
    self.pressureScore = 0.0
    self.conditionVulnerability = 0.0

    self.createdAtDay = 0
    self.lastUpdatedDay = 0
    self.lastRefreshHour = -1

    -- Saved-data marker to help testing/debugging.
    self.loadedFromSave = false

    return self
end

function PastureProfile:getDebugText()
    return string.format(
        ("PastureProfile{name='%s', placeableId='%s', farmId=%s, sheep=%d/%d safe=%d sse=%.2f, state='%s', current=%.0f%% (%s), "
            .. "max=%.0f%%, stocking=%.0f%% (%s), ground=%.0f%% forage=%.0f%% sward=%.0f%% remaining=%.0f%%/%s overall=%.0f%%, wetness=%.0f%% "
            .. "normalisedWetness=%.0f%% effectiveWetness=%.0f%% drainage=%.0f%% source=%s delta=%+.1f%%, poaching=%.0f%% target=%.0f%% "
            .. "change=%+.2f%%/month (%s), welfare=%.0f%% (%s), meadow=%.0f/%.0fl allowed=%.0fl factor=%.0f%% before=%.0fl after=%.0fl "
            .. "adjust=%+.0fl, trend=%+.2f%%/month, reason='%s', loadedFromSave=%s}"),
        tostring(self.name),
        tostring(self.placeableId),
        tostring(self.farmId),
        self.numSheep or 0,
        self.capacity or 0,
        self.safeCapacity or self.capacity or 0,
        self.standardSheepEquivalents or self.numSheep or 0,
        tostring(self.grazingState or "Unknown"),
        (self.currentCondition or 0) * 100,
        tostring(self.conditionBand or "Unknown"),
        (self.maxCondition or 0) * 100,
        (self.stockingPressure or 0) * 100,
        tostring(self.stockingBand or "Unknown"),
        (self.pressureScore or 0) * 100,
        (self.foragePressure or 0) * 100,
        (self.residualSwardPressure or 0) * 100,
        (self.residualSwardRatio or 1) * 100,
        tostring(self.residualSwardBand or "Not available"),
        (self.overallPressure or self.pressureScore or 0) * 100,
        (self.wetness or 0) * 100,
        (self.normalisedWetness or self.wetness or 0) * 100,
        (self.effectiveWetness or self.normalisedWetness or self.wetness or 0) * 100,
        (self.drainageLevel or 0) * 100,
        tostring(self.wetnessSource or "unknown"),
        (self.lastWetnessDelta or 0) * 100,
        (self.poachingRisk or 0) * 100,
        (self.poachingPressure or 0) * 100,
        (self.lastPoachingMonthlyRate or 0) * 100,
        tostring(self.poachingChangeReason or ""),
        (self.welfareScore or 0) * 100,
        tostring(self.welfareBand or "Unknown"),
        self.meadowFoodCurrent or 0,
        self.meadowFoodCapacity or 0,
        self.meadowAllowedFood or 0,
        (self.meadowCapacityFactor or 0) * 100,
        self.meadowFoodBefore or 0,
        self.meadowFoodAfter or 0,
        self.lastMeadowAdjustment or 0,
        (self.lastConditionMonthlyRate or self.lastConditionDelta or 0) * 100,
        tostring(self.conditionChangeReason or ""),
        tostring(self.loadedFromSave == true)
    )
end

function PastureProfile:getListText(index)
    return string.format(
        ("[%d] %s | Farm %s | Sheep %d/%d | State %s | Condition %.1f%%/%s max %.0f%% | Wetness %.0f%%/%s | Drainage %.0f%% | Poaching "
            .. "%.0f%%/%s | Welfare %.0f%%/%s | Meadow %.0f/%.0fl cap %.0f%% allowed %.0fl | Trend %+.2f%%/month | %s"),
        index or 0,
        tostring(self.name),
        tostring(self.farmId),
        self.numSheep or 0,
        self.capacity or 0,
        tostring(self.grazingState or "Unknown"),
        (self.currentCondition or 0) * 100,
        tostring(self.conditionBand or "Unknown"),
        (self.maxCondition or 0) * 100,
        (self.wetness or 0) * 100,
        tostring(self.wetnessSource or "unknown"),
        (self.drainageLevel or 0) * 100,
        (self.poachingRisk or 0) * 100,
        tostring(self.poachingBand or "Unknown"),
        (self.welfareScore or 0) * 100,
        tostring(self.welfareBand or "Unknown"),
        self.meadowFoodCurrent or 0,
        self.meadowFoodCapacity or 0,
        (self.meadowCapacityFactor or 0) * 100,
        self.meadowAllowedFood or 0,
        (self.lastConditionMonthlyRate or self.lastConditionDelta or 0) * 100,
        tostring(self.recommendation or "")
    )
end

function PastureProfile:updateBasicAnimalCounts()
    if self.isVirtualPasture == true then
        self.numSheep = math.max(0, math.floor(tonumber(self.externalNumSheep) or tonumber(self.numSheep) or 0))
        self.capacity = math.max(1, math.floor((tonumber(self.externalCapacity) or tonumber(self.capacity) or 1) + 0.5))
        self.standardSheepEquivalents = math.max(0, tonumber(self.externalStandardSheepEquivalents) or self.numSheep)
        self.sustainableGrazingDaysRemaining = math.max(0, tonumber(self.externalSustainableGrazingDaysRemaining) or 0)
        return
    end

    local placeable = self.placeable

    self.numSheep = 0
    self.capacity = 0

    if placeable == nil then
        return
    end

    -- Giants exposes these as registered functions on the placeable.
    if placeable.getMaxNumOfAnimals ~= nil then
        self.capacity = placeable:getMaxNumOfAnimals() or 0
    elseif placeable.getNumOfFreeAnimalSlots ~= nil and placeable.getNumOfAnimals ~= nil then
        self.capacity = (placeable:getNumOfAnimals() or 0) + (placeable:getNumOfFreeAnimalSlots() or 0)
    else
        local spec = placeable.spec_husbandryAnimals
        if spec ~= nil then
            self.capacity = spec.maxNumAnimals or spec.baseMaxNumAnimals or spec.configMaxNumAnimals or spec.capacity or 0
        end
    end

    if placeable.getNumOfAnimals ~= nil then
        self.numSheep = placeable:getNumOfAnimals() or 0
        return
    end

    local spec = placeable.spec_husbandryAnimals
    if spec == nil then
        return
    end

    if spec.clusterSystem ~= nil and spec.clusterSystem.getClusters ~= nil then
        local clusters = spec.clusterSystem:getClusters()
        if clusters ~= nil then
            for _, cluster in ipairs(clusters) do
                if cluster.getNumAnimals ~= nil then
                    self.numSheep = self.numSheep + (cluster:getNumAnimals() or 0)
                elseif cluster.numAnimals ~= nil then
                    self.numSheep = self.numSheep + cluster.numAnimals
                end
            end
        end
    elseif spec.numAnimals ~= nil then
        self.numSheep = spec.numAnimals
    end
end

function PastureProfile:refreshDynamicValues(manager)
    -- A failed or non-authoritative refresh must not leave fresh evidence.
    self.refreshStamp = nil
    manager = manager or SheepPastureWelfare
    local tuning = manager ~= nil and manager.TUNING or {}
    local wetnessTuning = tuning.wetness or {}
    local stockingTuning = tuning.stocking or {}
    local poachingTuning = tuning.poaching or {}
    local welfareTuning = tuning.welfare or {}
    local shelterTuning = tuning.shelter or {}
    local groundTuning = tuning.groundPressure or {}

    self:updateBasicAnimalCounts()

    if self.isVirtualPasture == true then
        self.standardSheepEquivalents = math.max(0, tonumber(self.externalStandardSheepEquivalents) or self.numSheep or 0)
    elseif manager ~= nil and type(manager.calculateProfileStandardSheepEquivalents) == "function" then
        self.standardSheepEquivalents = math.max(0, tonumber(manager:calculateProfileStandardSheepEquivalents(self)) or self.numSheep or 0)
    else
        self.standardSheepEquivalents = math.max(0, tonumber(self.numSheep) or 0)
    end

    -- Roof geometry is scanned only when the environment changes. The live
    -- shelter percentage is cheap to recalculate whenever the flock changes.
    if manager ~= nil and type(manager.updateShelterScoreForProfile) == "function" then
        manager:updateShelterScoreForProfile(self)
    end

    if self.capacity ~= nil and self.capacity > 0 then
        self.stockingPressure = manager.clamp((self.standardSheepEquivalents or 0) / self.capacity, 0.0, tonumber(stockingTuning.maximumLoad) or 3.0)
    else
        self.stockingPressure = 0.0
    end

    local stocking = self.stockingPressure or 0
    local wetness = self.wetness or 0
    local drainage = manager.clamp(self.drainageLevel or 0.0, 0.0, 1.0)
    local normalisedWetness = wetness
    if manager ~= nil and type(manager.normaliseProviderWetness) == "function" then
        normalisedWetness = manager:normaliseProviderWetness(wetness, self.wetnessSource)
    end
    local drainageReduction = tonumber(wetnessTuning.drainageReductionAtFull) or 0.45
    local effectiveWetness = manager.clamp(normalisedWetness * (1.0 - (drainage * drainageReduction)), 0.0, 1.0)
    local environment = manager.getPastureEnvironmentFactors ~= nil and manager:getPastureEnvironmentFactors(self) or nil
    if environment ~= nil then
        -- RWSM already models the physical ground. Do not apply a second virtual drainage discount.
        effectiveWetness = normalisedWetness
    end
    local condition = self.currentCondition or 0.75

    self.normalisedWetness = normalisedWetness
    self.effectiveWetness = effectiveWetness
    self.grazingState = PastureProfile.getGrazingState(stocking, self.numSheep or 0)
    local groundStocking = stocking * (manager.getProfileGroundImpactFactor ~= nil and manager:getProfileGroundImpactFactor(self) or 1)
    self.pressureScore = PastureProfile.calculatePressureScore(groundStocking, effectiveWetness, self.numSheep or 0)
    self.conditionVulnerability = manager.clamp(1.0 - condition, 0.0, 1.0)

    local stockingExcess = math.max(0, groundStocking - (tonumber(stockingTuning.overloadStart) or 1.0))
    local wetPressure = effectiveWetness * (self.pressureScore or 0)
    local conditionWeakness = self.conditionVulnerability or 0
    self.poachingPressure = manager.clamp(
        (wetPressure * (tonumber(poachingTuning.wetPressureWeight) or 0.72))
        + (stockingExcess * (tonumber(poachingTuning.stockingExcessWeight) or 0.24))
        + (conditionWeakness * (tonumber(poachingTuning.conditionWeaknessWeight) or 0.10)),
        0.0,
        1.0)
    self.poachingRisk = manager.clamp(self.poachingRisk or 0.0, 0.0, 1.0)
    if environment ~= nil then
        self.poachingPressure = (self.numSheep or 0) > 0 and manager.clamp(
            math.max(self.poachingPressure, environment.softness * manager.clamp(groundStocking, 0, 1.5)), 0, 1) or 0
    end

    if manager ~= nil and manager.updateMeadowDebugForProfile ~= nil then
        manager:updateMeadowDebugForProfile(self)
    end
    if manager ~= nil and manager.updateSupplementaryFeedDebug ~= nil then
        manager:updateSupplementaryFeedDebug(self)
    end

    if manager ~= nil and type(manager.calculateForagePressure) == "function" then
        local foragePressure, forageDays, dailyDemand, demandSource = manager:calculateForagePressure(self)
        local forageMaximum = tuning.forage ~= nil and tonumber(tuning.forage.maximumPressure) or 1.6
        self.foragePressure = manager.clamp(foragePressure or 0, 0.0, forageMaximum or 1.6)
        self.sustainableGrazingDaysRemaining = math.max(0, tonumber(forageDays) or 0)
        self.dailyFoodDemandLitres = math.max(0, tonumber(dailyDemand) or 0)
        self.dailyFoodDemandSource = tostring(demandSource or "unknown")
    else
        self.foragePressure = 0.0
    end

    if manager ~= nil and type(manager.calculateResidualSwardPressure) == "function" then
        local ratio, swardPressure, swardBand, available, remaining, capacity = manager:calculateResidualSwardPressure(self)
        self.residualSwardRatio = manager.clamp(tonumber(ratio) or 1, 0, 1)
        self.residualSwardPressure = manager.clamp(tonumber(swardPressure) or 0, 0, 1)
        self.residualSwardBand = tostring(swardBand or "Not available")
        self.hasResidualSwardData = available == true
        self.physicalForageRemainingLitres = math.max(0, tonumber(remaining) or 0)
        self.physicalForageCapacityLitres = math.max(0, tonumber(capacity) or 0)
    else
        self.residualSwardRatio = 1.0
        self.residualSwardPressure = 0.0
        self.residualSwardBand = "Not available"
        self.hasResidualSwardData = false
        self.physicalForageRemainingLitres = 0.0
        self.physicalForageCapacityLitres = 0.0
    end

    if manager ~= nil and type(manager.calculateGroundSuitabilityFactor) == "function" then
        self.groundSuitabilityFactor = manager:calculateGroundSuitabilityFactor(self)
    else
        self.groundSuitabilityFactor = 1.0
    end
    if (self.capacity or 0) > 0 then
        self.safeCapacity = math.max(1, math.floor((self.capacity or 0) * (self.groundSuitabilityFactor or 1) + 0.5))
    else
        self.safeCapacity = 0
    end

    local safeCapacityPressure = 0
    if (self.numSheep or 0) > 0 and (self.safeCapacity or 0) > 0 then
        safeCapacityPressure = (self.standardSheepEquivalents or 0) / self.safeCapacity
    end
    self.overallPressure = manager.clamp(
        math.max(self.pressureScore or 0, self.foragePressure or 0, safeCapacityPressure),
        0.0,
        tonumber(groundTuning.maximum) or 1.6)

    local stockingPenalty = 0.0
    for _, entry in ipairs(welfareTuning.stockingPenalties or {}) do
        if stocking > (tonumber(entry.threshold) or math.huge) then
            stockingPenalty = tonumber(entry.penalty) or 0
            break
        end
    end

    local poachingPenalty = (self.poachingRisk or 0) * (tonumber(welfareTuning.poachingWeight) or 0.28)
    local wetnessPenaltyFactor = manager.clamp(
        (tonumber(welfareTuning.wetnessBase) or 0.025) + (stocking * (tonumber(welfareTuning.wetnessStockingWeight) or 0.065)),
        tonumber(welfareTuning.wetnessMinimum) or 0.02,
        tonumber(welfareTuning.wetnessMaximum) or 0.13)

    -- Shelter protects the animals from direct weather exposure; it does not dry
    -- the pasture or reduce wet-ground poaching and condition damage. This keeps
    -- covered housing valuable without allowing a roof to erase land consequences.
    local maximumShelterProtection = manager.clamp(tonumber(shelterTuning.weatherProtectionAtFullShelter) or 0.75, 0.0, 1.0)
    local shelterProtection = 0.0
    if (self.numSheep or 0) > 0 and self.shelterDataAvailable == true then
        shelterProtection = manager.clamp((self.shelterScore or 0) * maximumShelterProtection, 0.0, maximumShelterProtection)
    end
    local weatherExposure = manager.clamp(effectiveWetness * (1.0 - shelterProtection), 0.0, 1.0)
    local wetnessPenaltyBeforeShelter = effectiveWetness * wetnessPenaltyFactor
    local wetnessPenalty = weatherExposure * wetnessPenaltyFactor

    self.shelterWeatherProtection = shelterProtection
    self.weatherExposure = weatherExposure
    self.wetnessPenaltyBeforeShelter = wetnessPenaltyBeforeShelter
    self.wetnessPenaltyAfterShelter = wetnessPenalty
    self.shelterWelfareBenefit = math.max(0.0, wetnessPenaltyBeforeShelter - wetnessPenalty)

    local foragePenalty = math.max(0, (self.foragePressure or 0) - (tonumber(welfareTuning.forageFreeAllowance) or 0.35))
        * (tonumber(welfareTuning.forageWeight) or 0.18)

    -- Residual sward is deliberately not a direct welfare penalty. Animals may
    -- still have adequate supplementary nutrition while the land is overgrazed.
    self.welfareScore = manager.clamp(condition - stockingPenalty - poachingPenalty - wetnessPenalty - foragePenalty, 0.0, 1.0)

    self.conditionBand = PastureProfile.getBand(self.currentCondition)
    self.stockingBand = PastureProfile.getStockingBand(self.stockingPressure)
    self.poachingBand = PastureProfile.getRiskBand(self.poachingRisk)
    self.welfareBand = PastureProfile.getBand(self.welfareScore)

    self.recommendation = self:buildRecommendation()

    self.lastUpdatedDay = manager:getCurrentDay()
    self.lastRefreshHour = manager:getCurrentHour()

    -- Runtime evidence of this model refresh, independent of legacy save metadata.
    local mission = g_currentMission
    local missionEnvironment = mission and mission.environment
    if missionEnvironment and type(mission.getIsServer) == "function" and mission:getIsServer() then
        local day = missionEnvironment.currentMonotonicDay
        local hour = missionEnvironment.currentHour
        local calendarDay = missionEnvironment.currentDay
        if type(day) == "number" and day >= 1 and day % 1 == 0
            and type(hour) == "number" and hour >= 0 and hour < 24 and hour % 1 == 0
            and type(calendarDay) == "number" and calendarDay >= 1 and calendarDay % 1 == 0 then
            self.refreshStamp = {day=day, hour=hour, calendarDay=calendarDay, ownerFarmId=self.farmId}
        end
    end
end

function PastureProfile:getPoachingRecoveryRatePerMonth(manager)
    manager = manager or SheepPastureWelfare
    local tuning = manager ~= nil and manager.TUNING ~= nil and manager.TUNING.poaching or {}
    local wetness = self.effectiveWetness or self.wetness or 0
    local pressure = self.pressureScore or 0
    local hasAnimals = (self.numSheep or 0) > 0
    local environment = manager.getPastureEnvironmentFactors ~= nil and manager:getPastureEnvironmentFactors(self) or nil
    if environment ~= nil then
        local rate = hasAnimals and (tonumber(tuning.occupiedDryRecovery) or 0.0125)
            or (tonumber(tuning.restedDryRecovery) or 0.08)
        if hasAnimals and pressure >= (tonumber(tuning.occupiedPressureLimit) or 0.75) then rate = 0 end
        return rate * environment.poachingRecovery, (environment.sourceLabel or "Ground and weather") .. " recovery"
    end

    if not hasAnimals then
        if wetness < (tonumber(tuning.restedDryWetness) or 0.25) then
            return tonumber(tuning.restedDryRecovery) or 0.08, "rested dry-ground recovery"
        elseif wetness < (tonumber(tuning.restedDampWetness) or 0.40) then
            return tonumber(tuning.restedDampRecovery) or 0.05, "rested damp-ground recovery"
        elseif wetness < (tonumber(tuning.restedWetLimit) or 0.55) then
            return tonumber(tuning.restedWetRecovery) or 0.02, "rested slow wet-ground recovery"
        end
        return 0.0, "rested but too wet to recover"
    end

    local occupiedPressureLimit = tonumber(tuning.occupiedPressureLimit) or 0.75
    if wetness >= (tonumber(tuning.occupiedWetnessLimit) or 0.50) or pressure >= occupiedPressureLimit then
        return 0.0, "occupied ground cannot recover"
    end

    if pressure < (tonumber(tuning.occupiedLightPressure) or 0.50) then
        if wetness < (tonumber(tuning.occupiedDryWetness) or 0.35) then
            return tonumber(tuning.occupiedDryRecovery) or 0.0125, "limited occupied recovery"
        end
        return tonumber(tuning.occupiedDampRecovery) or 0.006, "very limited occupied recovery"
    end

    if pressure < occupiedPressureLimit and wetness < (tonumber(tuning.occupiedDampWetness) or 0.40) then
        local lightPressure = tonumber(tuning.occupiedLightPressure) or 0.50
        local fraction = manager.clamp((occupiedPressureLimit - pressure) / math.max(0.001, occupiedPressureLimit - lightPressure), 0.0, 1.0)
        return (tonumber(tuning.occupiedMinimalRecovery) or 0.005) * fraction, "minimal occupied recovery"
    end

    return 0.0, "occupied ground cannot recover"
end

function PastureProfile:applyCalendarScaledPoachingChange(manager, monthFraction)
    local tuning = manager ~= nil and manager.TUNING ~= nil and manager.TUNING.poaching or {}
    local oldPoaching = manager.clamp(self.poachingRisk or 0.0, 0.0, 1.0)
    local targetPressure = manager.clamp(self.poachingPressure or 0.0, 0.0, 1.0)
    local monthlyRate = 0.0
    local actualDelta = 0.0
    local reason = "stable"

    if targetPressure > oldPoaching + 0.0001 then
        local responsePerMonth = tonumber(tuning.accumulationNormal) or 0.45
        local wetness = self.effectiveWetness or self.wetness or 0
        local groundPressure = self.pressureScore or 0

        if wetness >= (tonumber(tuning.severeWetness) or 0.85) or groundPressure >= (tonumber(tuning.severeGroundPressure) or 1.0) then
            responsePerMonth = tonumber(tuning.accumulationSevere) or 0.60
        elseif wetness < (tonumber(tuning.lightWetness) or 0.45) or groundPressure < (tonumber(tuning.lightGroundPressure) or 0.50) then
            responsePerMonth = tonumber(tuning.accumulationLight) or 0.30
        end

        monthlyRate = (targetPressure - oldPoaching) * responsePerMonth
        local stepFraction = 1.0 - math.pow(1.0 - responsePerMonth, manager.clamp(monthFraction, 0.0, 1.0))
        actualDelta = (targetPressure - oldPoaching) * stepFraction
        reason = "wet-ground damage accumulating"
    else
        local recoveryRate, recoveryReason = self:getPoachingRecoveryRatePerMonth(manager)
        if PastureTerrainWear and PastureTerrainWear.hasBare(self) then
            recoveryRate = math.min(recoveryRate, 0.05)
        end
        local recoverable = math.max(0.0, oldPoaching - targetPressure)
        monthlyRate = -math.min(recoveryRate, recoverable)
        actualDelta = -math.min(recoverable, recoveryRate * monthFraction)
        reason = recoveryReason
    end

    self.poachingRisk = manager.clamp(oldPoaching + actualDelta, 0.0, 1.0)
    self.lastPoachingDelta = self.poachingRisk - oldPoaching
    self.lastPoachingMonthlyRate = monthlyRate
    self.poachingChangeReason = reason
end

function PastureProfile:applyDailyConditionChange(manager, elapsedDays)
    manager = manager or SheepPastureWelfare
    local tuning = manager ~= nil and manager.TUNING or {}
    local conditionTuning = tuning.condition or {}
    local swardTuning = tuning.sward or {}
    local groundTuning = tuning.groundPressure or {}

    self:refreshDynamicValues(manager)

    local daysPerPeriod = 1
    if manager ~= nil and type(manager.getDaysPerPeriod) == "function" then
        daysPerPeriod = math.max(1, tonumber(manager:getDaysPerPeriod()) or 1)
    end
    elapsedDays = math.max(0, elapsedDays or 1)
    local monthFraction = elapsedDays / daysPerPeriod
    self.daysPerPeriodAtLastUpdate = daysPerPeriod

    self:applyCalendarScaledPoachingChange(manager, monthFraction)

    local oldCondition = self.currentCondition or 0.75
    local maxCondition = self.maxCondition or 0.75
    local stocking = self.stockingPressure or 0
    local wetness = self.effectiveWetness or self.wetness or 0
    local pressure = self.pressureScore or 0
    local poaching = self.poachingRisk or 0
    local swardPressure = self.hasResidualSwardData == true and (self.residualSwardPressure or 0) or 0
    local recoveryGap = math.max(0, maxCondition - oldCondition)
    local environment = manager.getPastureEnvironmentFactors ~= nil and manager:getPastureEnvironmentFactors(self) or nil

    local monthlyDelta = 0.0
    local reasons = {}
    self.lastSwardConditionDamageMonthly = 0.0

    local recoveryMultiplier = 1.0
    if self.hasResidualSwardData == true and (self.numSheep or 0) > 0 then
        recoveryMultiplier = manager.clamp(1.0 - (swardPressure * (tonumber(swardTuning.occupiedRecoverySuppression) or 1.0)), 0.0, 1.0)
    end

    if (self.numSheep or 0) <= 0 then
        if environment ~= nil then
            monthlyDelta = manager.clamp(
                (tonumber(conditionTuning.restedRecoveryBase) or 0.010)
                + recoveryGap * (tonumber(conditionTuning.restedRecoveryGapWeight) or 0.020),
                0, tonumber(conditionTuning.restedRecoveryMaximum) or 0.020) * environment.conditionRecovery
            table.insert(reasons, (environment.sourceLabel or "Ground and weather") .. " recovery")
        elseif wetness < (tonumber(conditionTuning.restedWetnessLimit) or 0.55) then
            local wetFactor = 1.0
            if wetness >= (tonumber(conditionTuning.restedDampWetness) or 0.40) then
                wetFactor = tonumber(conditionTuning.restedDampFactor) or 0.35
            elseif wetness >= (tonumber(conditionTuning.restedDryWetness) or 0.25) then
                wetFactor = tonumber(conditionTuning.restedMoistFactor) or 0.70
            end
            local recovery = manager.clamp(
                (tonumber(conditionTuning.restedRecoveryBase) or 0.010)
                + (recoveryGap * (tonumber(conditionTuning.restedRecoveryGapWeight) or 0.020)),
                0.0,
                tonumber(conditionTuning.restedRecoveryMaximum) or 0.020) * wetFactor
            monthlyDelta = monthlyDelta + recovery
            table.insert(reasons, wetness < (tonumber(conditionTuning.restedDryWetness) or 0.25) and "resting recovery" or "resting recovery slowed by wet ground")
        else
            table.insert(reasons, "resting but too wet for condition recovery")
        end
    end

    if (self.numSheep or 0) > 0 then
        local stockingDamageStart = tonumber(conditionTuning.stockingDamageStart) or 0.90
        if stocking > stockingDamageStart then
            local stockingDamage = (stocking - stockingDamageStart) * (tonumber(conditionTuning.stockingDamageWeight) or 0.008)
            monthlyDelta = monthlyDelta - stockingDamage
            table.insert(reasons, "stocking pressure")
        end

        local wetDamageStart = tonumber(conditionTuning.wetDamageStart) or 0.35
        if wetness > wetDamageStart then
            local wetPressureDamage = (wetness - wetDamageStart)
                * manager.clamp(pressure, 0.0, tonumber(groundTuning.maximum) or 1.6)
                * (tonumber(conditionTuning.wetDamageWeight) or 0.012)
            if wetPressureDamage > 0 then
                monthlyDelta = monthlyDelta - wetPressureDamage
                table.insert(reasons, "wetness x ground pressure")
            end
        end

        local poachingDamageStart = tonumber(conditionTuning.poachingDamageStart) or 0.30
        if poaching > poachingDamageStart then
            local poachingDamage = (poaching - poachingDamageStart) * (tonumber(conditionTuning.poachingDamageWeight) or 0.010)
            monthlyDelta = monthlyDelta - poachingDamage
            table.insert(reasons, "accumulated poaching damage")
        end

        if self.hasResidualSwardData == true and swardPressure > 0 then
            local stockingReference = math.max(0.05, tonumber(swardTuning.stockingReference) or 0.85)
            local stockingFactor = manager.clamp(
                stocking / stockingReference,
                tonumber(swardTuning.minimumStockingFactor) or 0.25,
                tonumber(swardTuning.maximumStockingFactor) or 1.50)
            local swardDamage = swardPressure
                * (tonumber(swardTuning.maximumMonthlyConditionDamage) or 0.012)
                * stockingFactor
            self.lastSwardConditionDamageMonthly = swardDamage
            monthlyDelta = monthlyDelta - swardDamage
            table.insert(reasons, "residual sward depletion")
        end
    end

    -- Grazing always wears ground, even when dry/light stocking previously recovered.
    -- Cover multiplies wear continuously from 1x at 15% to 3x at bare ground.
    local wearMultiplier = 1
    if (self.numSheep or 0) > 0 then
        local ratio = self.hasResidualSwardData and self.residualSwardRatio or 1
        wearMultiplier = (1 + 2 * manager.clamp((0.15 - ratio) / 0.15, 0, 1))
            * (environment ~= nil and environment.wearMultiplier or (wetness >= 0.55 and 1.5 or 1))
        local baseWear = 0.004 * manager.clamp(stocking, 0.1, 1.5)
        monthlyDelta = (math.min(0, monthlyDelta) - baseWear) * wearMultiplier
        table.insert(reasons, string.format("grazing wear x%.2f", wearMultiplier))
    end
    local maximumMonthlyChange = (tonumber(conditionTuning.maximumMonthlyChange) or 0.020) * wearMultiplier
    monthlyDelta = manager.clamp(monthlyDelta, -maximumMonthlyChange, maximumMonthlyChange)
    local actualDelta = monthlyDelta * monthFraction

    self.currentCondition = manager.clamp(oldCondition + actualDelta, tonumber(conditionTuning.minimum) or 0.05, maxCondition)
    self.lastConditionDelta = self.currentCondition - oldCondition
    self.lastConditionMonthlyRate = monthlyDelta
    self.daysSinceConditionUpdate = (self.daysSinceConditionUpdate or 0) + elapsedDays

    if #reasons == 0 then
        self.conditionChangeReason = "stable"
    else
        self.conditionChangeReason = table.concat(reasons, ", ")
    end

    self:refreshDynamicValues(manager)
end

function PastureProfile:buildRecommendation()
    local stocking = self.stockingPressure or 0
    local wetness = self.wetness or 0
    local poaching = self.poachingRisk or 0
    local welfare = self.welfareScore or 0
    local condition = self.currentCondition or 0
    local trend = self.lastConditionMonthlyRate or self.lastConditionDelta or 0
    local state = self.grazingState or "Unknown"
    local numSheep = self.numSheep or 0

    local meadowCapacity = self.meadowFoodCapacity or self.meadowRawFoodCapacity or 0
    local meadowCurrent = self.meadowFoodCurrent or self.meadowRawFoodCurrent or 0
    local meadowFactor = self.meadowCapacityFactor or 1.0
    local hasMeadow = meadowCapacity > 0.01
    local meadowFill = 1.0

    if hasMeadow then
        meadowFill = SheepPastureWelfare.clamp(meadowCurrent / meadowCapacity, 0.0, 1.0)
    end

    local meadowRestricted = hasMeadow and meadowFactor < 0.90
    local meadowSeverelyRestricted = hasMeadow and meadowFactor < 0.65
    local meadowLow = hasMeadow and meadowFill < 0.35

    local status = "Status: " .. tostring(state)
    local advice = "Advice: Pasture is currently suitable for these animals."

    if numSheep <= 0 then
        if wetness >= 0.70 and condition < 0.60 then
            status = "Status: Resting but saturated"
            advice = "Advice: Keep animals off until wetness drops and condition improves."
        elseif wetness >= 0.70 then
            status = "Status: Resting on very wet ground"
            advice = "Advice: Avoid restocking until the pasture has dried."
        elseif condition < 0.55 then
            status = "Status: Resting weak pasture"
            advice = "Advice: Keep rested so condition and meadow availability can recover."
        elseif trend > 0.002 then
            status = "Status: Resting and recovering"
            advice = "Advice: Keep rested if you want condition to recover further."
        else
            status = "Status: Resting"
            advice = "Advice: Pasture is stable with no grazing pressure."
        end
    elseif meadowLow and stocking >= 0.55 then
        status = "Status: Meadow food running low"
        advice = "Advice: Supplement with hay or grass, or move animals before grazing pressure builds."
    elseif poaching >= 0.60 and wetness >= 0.70 and stocking >= 0.85 then
        status = "Status: Saturated ground under heavy ground pressure"
        advice = "Advice: Move animals or rest this pasture; rapid condition loss is likely."
    elseif poaching >= 0.60 then
        status = "Status: High poaching risk"
        advice = "Advice: Reduce grazing pressure until the sward and ground recover."
    elseif meadowSeverelyRestricted and stocking >= 0.55 then
        status = "Status: Grazing capacity is heavily restricted"
        advice = "Advice: Supplement feed or move animals until pasture condition recovers."
    elseif meadowRestricted and stocking >= 0.85 then
        status = "Status: Meadow grazing is restricted"
        advice = "Advice: Provide supplementary feed or reduce stocking if the cap remains low."
    elseif wetness >= 0.70 and stocking >= 0.85 then
        status = "Status: Full grazing on very wet ground"
        advice = "Advice: Avoid increasing stock numbers and consider moving animals if wetness persists."
    elseif stocking > 1.25 and wetness > 0.45 then
        status = "Status: Overstocked on wet ground"
        advice = "Advice: Reduce stock numbers or split animals across another pasture."
    elseif stocking > 1.25 then
        status = "Status: Overstocked"
        advice = "Advice: Reduce stock numbers or add another pasture before condition declines."
    elseif trend < -0.010 then
        status = "Status: Condition falling quickly"
        advice = "Advice: Rest the pasture or reduce pressure soon."
    elseif trend < -0.004 then
        status = "Status: Condition declining"
        advice = "Advice: Reduce pressure or rest the pasture if this trend continues."
    elseif meadowRestricted then
        status = "Status: Meadow availability reduced"
        advice = "Advice: Pasture can recover, but grazing capacity is currently below full strength."
    elseif condition < 0.55 and trend < 0 then
        status = "Status: Weak pasture under pressure"
        advice = "Advice: Rest or repair before adding more animals."
    elseif condition < 0.60 then
        status = "Status: Pasture condition is marginal"
        advice = "Advice: Keep stocking conservative and allow recovery where possible."
    elseif trend > 0.004 then
        status = "Status: Recovering under current management"
        advice = "Advice: Current pressure looks sustainable while conditions remain similar."
    elseif stocking > 1.00 then
        status = "Status: Slightly above comfortable capacity"
        advice = "Advice: Monitor condition and avoid wet-weather pressure."
    elseif stocking >= 0.85 and wetness >= 0.45 then
        status = "Status: Full grazing on damp ground"
        advice = "Advice: Manageable for now, but watch poaching if wetness rises."
    elseif stocking < 0.55 and wetness >= 0.65 then
        status = "Status: Light grazing on wet ground"
        advice = "Advice: Low stocking is limiting damage, but avoid increasing pressure."
    elseif stocking < 0.55 then
        status = "Status: Light grazing"
        advice = "Advice: Pasture pressure is low and should remain manageable."
    elseif welfare < 0.45 then
        status = "Status: Welfare pressure is high"
        advice = "Advice: Reduce stocking, rest the pasture, or improve conditions."
    else
        status = "Status: Managed grazing"
        advice = "Advice: Pasture is currently suitable for these animals."
    end

    self.statusText = status
    self.adviceText = advice

    return status .. " | " .. advice
end

function PastureProfile.getBand(value)
    value = value or 0

    if value >= 0.90 then
        return "Excellent"
    elseif value >= 0.75 then
        return "Good"
    elseif value >= 0.55 then
        return "Fair"
    elseif value >= 0.40 then
        return "Poor"
    end

    return "Severe"
end

function PastureProfile.getRiskBand(value)
    value = value or 0

    if value >= 0.75 then
        return "High"
    elseif value >= 0.45 then
        return "Medium"
    elseif value >= 0.20 then
        return "Low"
    end

    return "Very Low"
end

function PastureProfile.getStockingBand(value)
    value = value or 0

    if value >= 1.50 then
        return "Overstocked"
    elseif value >= 1.10 then
        return "High"
    elseif value >= 0.85 then
        return "Full"
    elseif value > 0 then
        return "Light"
    end

    return "Empty"
end
function PastureProfile.getGrazingState(stocking, numSheep)
    stocking = stocking or 0
    numSheep = numSheep or 0
    local tuning = SheepPastureWelfare ~= nil and SheepPastureWelfare.TUNING ~= nil and SheepPastureWelfare.TUNING.stocking or {}

    if numSheep <= 0 or stocking <= 0 then
        return "Resting"
    elseif stocking < (tonumber(tuning.stateLight) or 0.55) then
        return "Light grazing"
    elseif stocking < (tonumber(tuning.stateManaged) or 0.85) then
        return "Managed grazing"
    elseif stocking <= (tonumber(tuning.stateFull) or 1.00) then
        return "Full grazing"
    elseif stocking <= (tonumber(tuning.stateHeavy) or 1.25) then
        return "Heavy grazing"
    end

    return "Overstocked"
end

function PastureProfile.calculatePressureScore(stocking, wetness, numSheep)
    stocking = stocking or 0
    wetness = wetness or 0
    numSheep = numSheep or 0

    if numSheep <= 0 or stocking <= 0 then
        return 0.0
    end

    local allTuning = SheepPastureWelfare ~= nil and SheepPastureWelfare.TUNING or {}
    local stockingTuning = allTuning.stocking or {}
    local tuning = allTuning.groundPressure or {}
    local overloadStart = tonumber(stockingTuning.overloadStart) or 1.0
    local pressure = stocking
    if stocking > overloadStart then
        pressure = overloadStart + ((stocking - overloadStart) * (tonumber(stockingTuning.overloadAdditionalFactor) or 0.60))
    end

    local dry = tonumber(tuning.wetnessDry) or 0.30
    local damp = tonumber(tuning.wetnessDamp) or 0.50
    local wet = tonumber(tuning.wetnessWet) or 0.70
    local veryWet = tonumber(tuning.wetnessVeryWet) or 0.85
    local multiplierDry = tonumber(tuning.multiplierDry) or 1.00
    local multiplierDamp = tonumber(tuning.multiplierDamp) or 1.15
    local multiplierWet = tonumber(tuning.multiplierWet) or 1.50
    local multiplierVeryWet = tonumber(tuning.multiplierVeryWet) or 1.90
    local multiplierSaturated = tonumber(tuning.multiplierSaturated) or 2.20

    local wetMultiplier = multiplierDry
    if wetness <= dry then
        wetMultiplier = multiplierDry
    elseif wetness <= damp then
        local fraction = (wetness - dry) / math.max(0.001, damp - dry)
        wetMultiplier = multiplierDry + ((multiplierDamp - multiplierDry) * fraction)
    elseif wetness <= wet then
        local fraction = (wetness - damp) / math.max(0.001, wet - damp)
        wetMultiplier = multiplierDamp + ((multiplierWet - multiplierDamp) * fraction)
    elseif wetness <= veryWet then
        local fraction = (wetness - wet) / math.max(0.001, veryWet - wet)
        wetMultiplier = multiplierWet + ((multiplierVeryWet - multiplierWet) * fraction)
    else
        local fraction = (wetness - veryWet) / math.max(0.001, 1.0 - veryWet)
        wetMultiplier = multiplierVeryWet + ((multiplierSaturated - multiplierVeryWet) * fraction)
    end

    return SheepPastureWelfare.clamp(pressure * wetMultiplier, 0.0, tonumber(tuning.maximum) or 1.6)
end

function PastureProfile:applySavedData(data)
    if data == nil then
        return false
    end

    self.species = data.species == "ALPACA" and "ALPACA" or nil

    if data.maxCondition ~= nil then
        self.maxCondition = SheepPastureWelfare.clamp(data.maxCondition, 0.0, 1.0)
    end

    if data.currentCondition ~= nil then
        self.currentCondition = SheepPastureWelfare.clamp(data.currentCondition, 0.0, self.maxCondition or 1.0)
    end

    if data.wetness ~= nil then
        self.wetness = SheepPastureWelfare.clamp(data.wetness, 0.0, 1.0)
    end

    if data.wetnessSource ~= nil then
        self.wetnessSource = data.wetnessSource
    end

    if data.lastWetnessDelta ~= nil then
        self.lastWetnessDelta = SheepPastureWelfare.clamp(data.lastWetnessDelta, -1.0, 1.0)
    end

    if data.wetnessChangeReason ~= nil then
        self.wetnessChangeReason = data.wetnessChangeReason
    end

    if data.shelterScore ~= nil then
        self.shelterScore = SheepPastureWelfare.clamp(data.shelterScore, 0.0, 1.0)
    end

    if data.drainageLevel ~= nil then
        self.drainageLevel = SheepPastureWelfare.clamp(data.drainageLevel, 0.0, 1.0)
    end

    if data.effectiveWetness ~= nil then
        self.effectiveWetness = SheepPastureWelfare.clamp(data.effectiveWetness, 0.0, 1.0)
    end

    if data.lastDrainageCost ~= nil then
        self.lastDrainageCost = math.max(0, data.lastDrainageCost)
    end

    if data.lastDrainageGain ~= nil then
        self.lastDrainageGain = SheepPastureWelfare.clamp(data.lastDrainageGain, 0.0, 1.0)
    end

    if data.lastDrainageMaxGain ~= nil then
        self.lastDrainageMaxGain = SheepPastureWelfare.clamp(data.lastDrainageMaxGain, 0.0, 1.0)
    end

    if data.stockingPressure ~= nil then
        self.stockingPressure = SheepPastureWelfare.clamp(data.stockingPressure, 0.0, 3.0)
    end

    if data.poachingRisk ~= nil then
        self.poachingRisk = SheepPastureWelfare.clamp(data.poachingRisk, 0.0, 1.0)
    end

    if data.poachingPressure ~= nil then
        self.poachingPressure = SheepPastureWelfare.clamp(data.poachingPressure, 0.0, 1.0)
    end

    if data.lastPoachingDelta ~= nil then
        self.lastPoachingDelta = SheepPastureWelfare.clamp(data.lastPoachingDelta, -1.0, 1.0)
    end

    if data.lastPoachingMonthlyRate ~= nil then
        self.lastPoachingMonthlyRate = SheepPastureWelfare.clamp(data.lastPoachingMonthlyRate, -1.0, 1.0)
    end

    if data.poachingChangeReason ~= nil then
        self.poachingChangeReason = data.poachingChangeReason
    end

    if data.welfareScore ~= nil then
        self.welfareScore = SheepPastureWelfare.clamp(data.welfareScore, 0.0, 1.0)
    end

    if data.lastConditionDelta ~= nil then
        self.lastConditionDelta = SheepPastureWelfare.clamp(data.lastConditionDelta, -1.0, 1.0)
    end

    if data.lastConditionMonthlyRate ~= nil then
        self.lastConditionMonthlyRate = SheepPastureWelfare.clamp(data.lastConditionMonthlyRate, -1.0, 1.0)
    end

    if data.daysPerPeriodAtLastUpdate ~= nil then
        self.daysPerPeriodAtLastUpdate = math.max(1, math.floor(data.daysPerPeriodAtLastUpdate + 0.5))
    end

    if data.daysSinceConditionUpdate ~= nil then
        self.daysSinceConditionUpdate = data.daysSinceConditionUpdate
    end

    if data.conditionChangeReason ~= nil then
        self.conditionChangeReason = data.conditionChangeReason
    end

    if data.grazingState ~= nil then
        self.grazingState = data.grazingState
    end

    if data.pressureScore ~= nil then
        self.pressureScore = SheepPastureWelfare.clamp(data.pressureScore, 0.0, 1.6)
    end

    if data.conditionVulnerability ~= nil then
        self.conditionVulnerability = SheepPastureWelfare.clamp(data.conditionVulnerability, 0.0, 1.0)
    end

    if data.meadowFoodCurrent ~= nil then
        self.meadowFoodCurrent = math.max(0, data.meadowFoodCurrent)
    end

    if data.meadowFoodCapacity ~= nil then
        self.meadowFoodCapacity = math.max(0, data.meadowFoodCapacity)
    end

    if data.meadowAllowedFood ~= nil then
        self.meadowAllowedFood = math.max(0, data.meadowAllowedFood)
    end

    if data.meadowCapacityFactor ~= nil then
        self.meadowCapacityFactor = SheepPastureWelfare.clamp(data.meadowCapacityFactor, 0.0, 1.0)
    end

    if data.lastMeadowAdjustment ~= nil then
        self.lastMeadowAdjustment = data.lastMeadowAdjustment
    end

    if data.meadowFoodBefore ~= nil then
        self.meadowFoodBefore = math.max(0, data.meadowFoodBefore)
    end

    if data.meadowFoodAfter ~= nil then
        self.meadowFoodAfter = math.max(0, data.meadowFoodAfter)
    end

    if data.meadowRawFoodCurrent ~= nil then
        self.meadowRawFoodCurrent = math.max(0, data.meadowRawFoodCurrent)
    end

    if data.meadowRawFoodCapacity ~= nil then
        self.meadowRawFoodCapacity = math.max(0, data.meadowRawFoodCapacity)
    end

    if data.meadowCapReason ~= nil then
        self.meadowCapReason = data.meadowCapReason
    end

    self.lastTerrainWearPaintDay = data.terrainWearDay
    self.terrainWearCoverageArea = data.terrainWearCoverageArea
    self.terrainWearResting = data.terrainWearResting == true or nil
    if type(data.terrainWearPatchRecords) == "table" then
        self.terrainWearPatchRecords = {}
        for _, record in ipairs(data.terrainWearPatchRecords) do
            if record ~= nil and record.x ~= nil and record.z ~= nil then
                table.insert(self.terrainWearPatchRecords, {
                    x = record.x,
                    z = record.z,
                    radius = record.radius or 0.35,
                    patchType = record.patchType or "dirt",
                    severity = record.severity or 0,
                    footprintVersion = record.footprintVersion,
                    bare = record.bare == true or nil,
                    seedFinish = record.bare == true and record.seedFinish == true or nil,
                    day = record.day or 0
                })
            end
        end
    end

    if data.createdAtDay ~= nil then
        self.createdAtDay = data.createdAtDay
    end

    if data.lastUpdatedDay ~= nil then
        self.lastUpdatedDay = data.lastUpdatedDay
    end

    self.loadedFromSave = true
    return true
end

function PastureProfile:saveToXMLFile(xmlFile, key)
    if xmlFile == nil or key == nil then
        return
    end

    if self.species == "ALPACA" then xmlFile:setString(key .. "#species", "ALPACA") end
    xmlFile:setString(key .. "#placeableId", tostring(self.placeableId or ""))
    xmlFile:setString(key .. "#name", tostring(self.name or ""))
    xmlFile:setInt(key .. "#farmId", tonumber(self.farmId) or 0)
    xmlFile:setBool(key .. "#isVirtualPasture", self.isVirtualPasture == true)
    xmlFile:setString(key .. "#virtualProviderId", tostring(self.virtualProviderId or ""))
    xmlFile:setString(key .. "#virtualPastureKey", tostring(self.virtualPastureKey or ""))
    xmlFile:setFloat(key .. "#areaHa", tonumber(self.areaHa) or 0)
    xmlFile:setFloat(key .. "#originX", tonumber(self.originX) or 0)
    xmlFile:setFloat(key .. "#originZ", tonumber(self.originZ) or 0)
    xmlFile:setInt(key .. "#externalNumSheep", tonumber(self.externalNumSheep) or tonumber(self.numSheep) or 0)
    xmlFile:setInt(key .. "#externalCapacity", tonumber(self.externalCapacity) or tonumber(self.capacity) or 0)
    xmlFile:setFloat(key .. "#externalFeedCurrent", tonumber(self.externalFeedCurrent) or 0)
    xmlFile:setFloat(key .. "#externalFeedCapacity", tonumber(self.externalFeedCapacity) or 0)
    xmlFile:setBool(key .. "#externalSessionActive", self.externalSessionActive == true)
    xmlFile:setBool(key .. "#externalGateSecure", self.externalGateSecure ~= false)

    xmlFile:setFloat(key .. "#maxCondition", self.maxCondition or 0.75)
    xmlFile:setFloat(key .. "#currentCondition", self.currentCondition or 0.75)
    xmlFile:setFloat(key .. "#wetness", self.wetness or 0.0)
    xmlFile:setString(key .. "#wetnessSource", tostring(self.wetnessSource or "unknown"))
    xmlFile:setFloat(key .. "#lastWetnessDelta", self.lastWetnessDelta or 0.0)
    xmlFile:setString(key .. "#wetnessChangeReason", tostring(self.wetnessChangeReason or ""))
    xmlFile:setFloat(key .. "#shelterScore", self.shelterScore or 0.0)
    xmlFile:setFloat(key .. "#drainageLevel", self.drainageLevel or 0.0)
    xmlFile:setFloat(key .. "#effectiveWetness", self.effectiveWetness or self.wetness or 0.0)
    xmlFile:setFloat(key .. "#lastDrainageCost", self.lastDrainageCost or 0.0)
    xmlFile:setFloat(key .. "#lastDrainageGain", self.lastDrainageGain or 0.0)
    xmlFile:setFloat(key .. "#lastDrainageMaxGain", self.lastDrainageMaxGain or 0.0)
    xmlFile:setFloat(key .. "#stockingPressure", self.stockingPressure or 0.0)
    xmlFile:setFloat(key .. "#poachingRisk", self.poachingRisk or 0.0)
    xmlFile:setFloat(key .. "#poachingPressure", self.poachingPressure or 0.0)
    xmlFile:setFloat(key .. "#lastPoachingDelta", self.lastPoachingDelta or 0.0)
    xmlFile:setFloat(key .. "#lastPoachingMonthlyRate", self.lastPoachingMonthlyRate or 0.0)
    xmlFile:setString(key .. "#poachingChangeReason", tostring(self.poachingChangeReason or ""))
    xmlFile:setFloat(key .. "#welfareScore", self.welfareScore or 1.0)
    xmlFile:setFloat(key .. "#lastConditionDelta", self.lastConditionDelta or 0.0)
    xmlFile:setFloat(key .. "#lastConditionMonthlyRate", self.lastConditionMonthlyRate or 0.0)
    xmlFile:setInt(key .. "#daysPerPeriodAtLastUpdate", tonumber(self.daysPerPeriodAtLastUpdate) or 1)
    xmlFile:setInt(key .. "#daysSinceConditionUpdate", tonumber(self.daysSinceConditionUpdate) or 0)
    xmlFile:setString(key .. "#conditionChangeReason", tostring(self.conditionChangeReason or ""))
    xmlFile:setString(key .. "#grazingState", tostring(self.grazingState or "Unknown"))
    xmlFile:setFloat(key .. "#pressureScore", self.pressureScore or 0.0)
    xmlFile:setFloat(key .. "#conditionVulnerability", self.conditionVulnerability or 0.0)
    xmlFile:setFloat(key .. "#meadowFoodCurrent", self.meadowFoodCurrent or 0.0)
    xmlFile:setFloat(key .. "#meadowFoodCapacity", self.meadowFoodCapacity or 0.0)
    xmlFile:setFloat(key .. "#meadowAllowedFood", self.meadowAllowedFood or 0.0)
    xmlFile:setFloat(key .. "#meadowCapacityFactor", self.meadowCapacityFactor or 1.0)
    xmlFile:setFloat(key .. "#lastMeadowAdjustment", self.lastMeadowAdjustment or 0.0)
    xmlFile:setFloat(key .. "#meadowFoodBefore", self.meadowFoodBefore or 0.0)
    xmlFile:setFloat(key .. "#meadowFoodAfter", self.meadowFoodAfter or 0.0)
    xmlFile:setFloat(key .. "#meadowRawFoodCurrent", self.meadowRawFoodCurrent or 0.0)
    xmlFile:setFloat(key .. "#meadowRawFoodCapacity", self.meadowRawFoodCapacity or 0.0)
    xmlFile:setString(key .. "#meadowCapReason", tostring(self.meadowCapReason or ""))

    if self.terrainWearCoverageArea then xmlFile:setFloat(key .. "#terrainWearCoverageArea", self.terrainWearCoverageArea) end
    if self.terrainWearResting then xmlFile:setBool(key .. "#terrainWearResting", true) end
    if self.lastTerrainWearPaintDay ~= nil then
        xmlFile:setInt(key .. "#terrainWearDay", self.lastTerrainWearPaintDay)
    end
    if type(self.terrainWearPatchRecords) == "table" then
        local maxRecords = math.min(#self.terrainWearPatchRecords, PastureTerrainWear.MAX_PATCHES)
        for i = 1, maxRecords do
            local record = self.terrainWearPatchRecords[i]
            if record ~= nil and record.x ~= nil and record.z ~= nil then
                local patchKey = string.format("%s.terrainWearPatches.patch(%d)", key, i - 1)
                xmlFile:setFloat(patchKey .. "#x", record.x or 0)
                xmlFile:setFloat(patchKey .. "#z", record.z or 0)
                xmlFile:setFloat(patchKey .. "#radius", record.radius or 0.35)
                xmlFile:setString(patchKey .. "#type", tostring(record.patchType or "dirt"))
                xmlFile:setFloat(patchKey .. "#severity", record.severity or 0)
                if record.footprintVersion then
                    xmlFile:setInt(patchKey .. "#footprintVersion", record.footprintVersion)
                end
                if record.bare then
                    xmlFile:setBool(patchKey .. "#bare", true)
                    if record.seedFinish then xmlFile:setBool(patchKey .. "#seedFinish", true) end
                end
                xmlFile:setInt(patchKey .. "#day", tonumber(record.day) or 0)
            end
        end
    end

    xmlFile:setInt(key .. "#createdAtDay", tonumber(self.createdAtDay) or 0)
    xmlFile:setInt(key .. "#lastUpdatedDay", tonumber(self.lastUpdatedDay) or 0)
end

function PastureProfile.getPlaceableId(placeable)
    if placeable == nil then
        return nil
    end

    if placeable.getUniqueId ~= nil then
        local uniqueId = placeable:getUniqueId()
        if uniqueId ~= nil then
            return uniqueId
        end
    end

    if placeable.id ~= nil then
        return placeable.id
    end

    return tostring(placeable)
end

function PastureProfile.getOwnerFarmId(placeable)
    if placeable == nil then
        return nil
    end

    if placeable.getOwnerFarmId ~= nil then
        return placeable:getOwnerFarmId()
    end

    if placeable.ownerFarmId ~= nil then
        return placeable.ownerFarmId
    end

    return nil
end

function PastureProfile.getPlaceableName(placeable)
    if placeable == nil then
        return "Unknown pasture"
    end

    if type(placeable.nameCustom) == "string" and placeable.nameCustom:match("%S") ~= nil then
        return placeable.nameCustom
    end
    if placeable.getName ~= nil then
        local name = placeable:getName()
        if type(name) == "string" and name ~= "" then
            return name
        end
    end

    if placeable.configFileName ~= nil then
        return placeable.configFileName
    end

    return "Sheep pasture"
end
