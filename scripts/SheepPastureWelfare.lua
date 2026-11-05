-- FS25_SheepPastureWelfare
-- Author: Derwen Modding
-- v1.0.0 beta
--
-- Diagnostic framework:
--   - scans the Giants husbandry system rather than general placeables
--   - identifies owned sheep husbandries/pastures
--   - assigns one PastureProfile per placeable
--   - adds console commands for testing
--   - prints diagnostic details for every husbandry placeable
--
-- v0.4 adds daily condition movement: stocking, poaching and wetness can now
-- reduce pasture condition, while light/empty/rested pastures can recover.
-- v0.5 adds weather-driven wetness using base-game weather, with optional
-- MoistureSystem sampling when that mod is present.
-- v0.5.1 keeps the default weather model geographically neutral using
-- generic average pasture wetness rates, suitable for maps based anywhere.
-- v0.5.2 makes base-game fallback debug effect-based rather than weather-label based.
-- v0.5.3 adds concise hourly wetness logs and clearer MoistureSystem provider diagnostics.
-- v0.6.0 adds the first pasture pressure model: grazing/resting state, wetness x hoof pressure,
-- and clearer daily condition trend reasons.
-- v0.6.1 adds wetness test-run console commands that temporarily pause provider overwrite.
-- v0.7.0 adds a gameplay meadow-food cap based on pasture condition, wetness and poaching.
-- v0.7.1 adds detailed meadow cap before/after diagnostics and test commands.
-- v0.8.0 adds the first simple in-game pasture information panel.
-- v0.8.1 adds an automatic HUD info-layer box when standing near a sheep pasture.
-- v0.8.5 patches each detected sheep pasture instance's Giants updateInfo(infoTable) chain so SPW rows are added to the real base-game infoTrigger panel
-- in the same base-game pasture info box when the player is inside the pasture info trigger.
-- v0.8.6 simplifies the native pasture info panel to quick-glance rows only, with an urgent warning line when management attention is needed.
-- v0.9.0 adds the first read-only pasture management screen draft.
-- v0.9.1 adds first Giants Animals menu integration by appending pasture welfare rows via husbandry getConditionInfos().
-- v0.9.2 adds a native Animals screen Manage Pasture button for selected sheep pastures.
-- v0.9.3 replaces the temporary info dialog with a larger custom pasture management screen preview, including advice and planned action buttons.
-- v0.9.4.0 adds the first real Giants XML Pasture Management screen opened from the Animals menu Manage Pasture button.
-- v0.9.5.0 adds functional drainage improvement as a paid long-term pasture management action.
-- v0.9.6.0 adds supplementary-feed priority so trough feed protects meadow where possible.
-- v0.9.7.6 adds per-animal RLRM updateHealth instance hooks for cases where AnimalHealth is not visible as a global.
-- v0.9.7.9 softens RLRM foodFactor pressure and prevents pasture pressure from driving live health to zero.
-- v0.9.7.11 prevents SPW from ever increasing RLRM foodFactor; it can only cap/reduce pasture pressure once per day.
-- v0.9.7.12 only applies RLRM pasture health pressure when RLRM original foodFactor is healthy enough to isolate pasture impact.
-- v0.9.7.13 adds RLRM food/meadow diagnostics for tracing what RLRM sees when foodFactor drops.
-- v0.9.7.14 adds a short RLRM meadow-transition guard for high-speed empty/refill timing windows.
-- v0.9.7.17 tightens RLRM safety by only storing healthy last-sane values and pausing pasture pressure below 60 health.
-- v0.9.7.18 adds first-pass automatic terrain dirt/mud wear painting for poor and wet pasture conditions.
-- v0.9.7.21 stores dirt/mud patch positions and targets those same patches for meadow recovery.
-- v0.9.7.22 makes recovery more aggressive and also attempts meadow/grass foliage replanting.
-- v0.9.7.23 switches terrain recovery to GRASS and keeps MEADOW as foliage recovery, so dirt/mud is covered more reliably.
-- v0.9.7.24 uses TerrainDeformation painting mode for recovery so stored dirt/mud patches are covered more reliably.
-- v0.9.7.25 resolves recovery terrain from the pasture's own Giants meadow createTask ground type where available.
-- v0.9.7.26 uses the pasture's own meadow fruit growth state when replanting visible foliage.
-- v0.9.7.27 resolves foliage paint names case-safely and logs the resolved pasture foliage source.
-- v0.9.7.28 clamps terrain and foliage wear/recovery to the pasture outdoor contour polygon.
-- v1.0.0 beta tones recovery back down now terrain and meadow foliage recovery are working.
-- v1.0.1 registers newly placed sheep pastures without requiring save/reload.
-- v1.1.0.6 normalises Moisture System readings onto SPW's effective wetness scale and exposes raw/effective diagnostics.
-- v1.1.0.7 calendar-normalises poaching and condition change across different days-per-month settings.
-- v1.1.0.8 adds provider-reported residual-sward pressure and centralises welfare calibration values.
-- v1.1.0.11 deduplicates roof coverage into unique ground cells and caps husbandry shelter area to the animal navigation area.
-- v1.1.0.12 activates cached built shelter in the live shelter score and automatically rescans after placeable changes.
-- v1.1.0.15 activates shelter-based weather protection in welfare and suppresses all registration callbacks during shutdown.
-- v1.1.1.0 packages the validated shelter system for community testing with quiet routine logging.
-- v1.1.0.14 makes Animals-menu condition-info tagging compatible with Red Tape pairs() iteration.
-- v1.1.0.13 debounces construction lifecycle callbacks and suppresses shelter rescans during mission shutdown.

SheepPastureWelfare = {
    MOD_NAME = g_currentModName or "FS25_SheepPastureWelfare",
    VERSION = "1.3.4.0",
    BUILD_LABEL = "community-test",

    profilesByPlaceableId = {},
    profileList = {},
    virtualProfilesById = {},
    virtualProfileList = {},
    virtualStockingReferencePerHa = 40,
    grazingIntegrationRetryTimer = 0,
    grazingInfoProvidersInstalled = false,

    isLoaded = false,
    debugEnabled = false,
    consoleCommandsAdded = false,

    SAVE_KEY = "sheepPastureWelfare",
    SAVE_FILE_NAME = "sheepPastureWelfare.xml",
    savedProfilesByPlaceableId = {},
    didLoadFromXML = false,

    missionStarted = false,
    lastObservedHour = -1,
    lastObservedDay = -1,
    husbandrySystemHooksRegistered = false,
    pendingPastureRegistrationRefresh = false,
    pendingPastureRegistrationRefreshTimer = 0,
    pendingPastureRegistrationRefreshReason = nil,
    pendingShelterRescan = false,
    pendingShelterRescanTimer = 0,
    pendingShelterRescanReason = nil,
    pendingShelterRescanEventCount = 0,
    shelterShutdownStarted = false,
    redTapeShelterIntegrationReported = false,
    shelterPlaceableHooksInstalled = false,

    -- Wetness provider settings.
    -- auto: use the highest-priority shared raw moisture provider, then the
    -- existing MoistureSystem hook, otherwise base-game weather.
    -- baseGame: always use Giants weather state.
    -- moistureSystem: use the shared/direct MoistureSystem source only.
    -- realisticWaterSoilManagement: use RWSM's WaterSoilAPI only.
    -- manual: do not automatically change wetness; useful for testing.
    wetnessProviderMode = "auto",
    weatherWetnessEnabled = true,

    -- Geographically neutral default tuning. These are deliberately generic
    -- average values so the standalone mod works on maps based anywhere in the
    -- world. Regional/map presets can be added later as optional config, but the
    -- core mod should not assume North Wales, UK, alpine, prairie, etc.
    wetnessTuningName = "genericAverage",
    wetnessDebugMode = "effectBased",
    hourlyWetnessLogEnabled = false,
    -- Meadow food cap settings. v0.7.0 intentionally does not edit visible foliage;
    -- it only limits the husbandry meadow food available to animals while the pasture
    -- is in poor/wet/poached condition. Base-game meadow growth can still add food,
    -- then this cap can clamp it down again until the pasture recovers.
    meadowCapacityCapEnabled = true,
    supplementaryFeedPriorityEnabled = true,
    hourlyMeadowCapLogEnabled = false,

    terrainWearEnabled = true,
    terrainWearDebugEnabled = false,
    terrainWearAutoPaintEnabled = true,
    terrainWearMinDaysBetweenAutoPaint = 3,
    terrainWearMaxStoredPatches = 32,
    terrainWearDirtLayerNames = {"DIRT"},
    terrainWearMudLayerNames = {"MUD"},
    terrainWearRecoveryLayerNames = {"GRASS", "MEADOW"},
    terrainWearRecoveryFoliageNames = {"meadow", "grass", "MEADOW", "GRASS"},
    terrainWearRecoveryFoliageState = 1,
    terrainWearRecoveryPassesRequired = 4,
    terrainWearResolvedDirtLayer = nil,
    terrainWearResolvedDirtLayerName = nil,
    terrainWearResolvedMudLayer = nil,
    terrainWearResolvedMudLayerName = nil,
    terrainWearResolvedRecoveryLayer = nil,
    terrainWearResolvedRecoveryLayerName = nil,
    terrainWearResolvedRecoveryFoliage = nil,
    terrainWearResolvedRecoveryFoliageName = nil,
    terrainWearPainterMode = nil,
    terrainWearRecoveryDeformations = nil,


    -- v0.8 first UI draft. This is intentionally a simple renderText panel for
    -- testing before moving to a full Giants GUI menu/dialog.
    infoPanelVisible = false,
    infoPanelProfileIndex = 1,

    -- v0.9 first pasture management screen draft. This is read-only for now;
    -- actions can be added once the information layout is proven in-game.
    managementScreenVisible = false,
    managementProfileIndex = 1,

    -- v0.9.1 Animals menu integration. This uses the Giants Animals screen data flow
    -- by appending extra condition infos to detected sheep pasture placeables.
    animalsMenuIntegrationEnabled = true,
    animalsMenuButtonHookInstalled = false,
    inGameMenuCloseHookInstalled = false,

    -- v0.8.1 HUD info-layer draft. This uses the base-game InfoDisplay
    -- key/value box style and appears automatically when the player is close
    -- to a recognised owned sheep pasture.
    infoLayerEnabled = true,
    infoLayerRadius = 35.0,
    infoLayerBox = nil,
    -- v0.8.5 uses per-placeable updateInfo(infoTable) patching on detected sheep pastures.
    -- The old separate box/overlay remain available as a fallback for debugging.
    infoLayerUseSeparateBox = false,
    infoLayerOverlayFallbackEnabled = false,
    infoLayerActiveProfile = nil,
    infoLayerActiveDistance = nil,
    infoTriggerHookInstalled = false,

    genericWetnessRates = {
        rain = 0.035,
        thunder = 0.015,
        hail = 0.030,
        snow = 0.018,
        drying = 0.015,
        dryingWinter = 0.008,
        dryingSun = 0.022,
        dryingCloud = 0.010
    },

    -- Core calibration values are kept together so balancing does not require
    -- hunting through the profile calculations. Rates are calendar-month rates
    -- unless explicitly described otherwise.
    TUNING = {
        wetness = {
            drainageReductionAtFull = 0.45
        },
        stocking = {
            maximumLoad = 3.0,
            overloadStart = 1.0,
            overloadAdditionalFactor = 0.60,
            stateLight = 0.55,
            stateManaged = 0.85,
            stateFull = 1.00,
            stateHeavy = 1.25
        },
        groundPressure = {
            maximum = 1.60,
            wetnessDry = 0.30,
            wetnessDamp = 0.50,
            wetnessWet = 0.70,
            wetnessVeryWet = 0.85,
            multiplierDry = 1.00,
            multiplierDamp = 1.15,
            multiplierWet = 1.50,
            multiplierVeryWet = 1.90,
            multiplierSaturated = 2.20
        },
        poaching = {
            wetPressureWeight = 0.72,
            stockingExcessWeight = 0.24,
            conditionWeaknessWeight = 0.10,
            accumulationNormal = 0.45,
            accumulationSevere = 0.60,
            accumulationLight = 0.30,
            severeWetness = 0.85,
            severeGroundPressure = 1.00,
            lightWetness = 0.45,
            lightGroundPressure = 0.50,
            restedDryWetness = 0.25,
            restedDampWetness = 0.40,
            restedWetLimit = 0.55,
            restedDryRecovery = 0.08,
            restedDampRecovery = 0.05,
            restedWetRecovery = 0.02,
            occupiedWetnessLimit = 0.50,
            occupiedPressureLimit = 0.75,
            occupiedLightPressure = 0.50,
            occupiedDryWetness = 0.35,
            occupiedDampWetness = 0.40,
            occupiedDryRecovery = 0.0125,
            occupiedDampRecovery = 0.006,
            occupiedMinimalRecovery = 0.005
        },
        forage = {
            maximumPressure = 1.60,
            plentifulDays = 21,
            comfortableDays = 14,
            adequateDays = 7,
            shortDays = 3,
            criticalDays = 1,
            comfortablePressure = 0.15,
            adequatePressure = 0.40,
            shortPressure = 0.75,
            criticalPressure = 1.10,
            emptyExtraPressure = 0.50
        },
        sward = {
            enabled = true,
            healthyThreshold = 0.30,
            lowThreshold = 0.20,
            depletedThreshold = 0.10,
            severeThreshold = 0.05,
            lowPressure = 0.20,
            depletedPressure = 0.55,
            severePressure = 0.85,
            barePressure = 1.00,
            maximumMonthlyConditionDamage = 0.012,
            stockingReference = 0.85,
            minimumStockingFactor = 0.25,
            maximumStockingFactor = 1.50,
            occupiedRecoverySuppression = 1.00
        },
        shelter = {
            -- Built shelter is measured from cached roofed ground area. Combined
            -- natural/built shelter reduces direct weather exposure only; ground
            -- wetness, poaching and pasture-condition damage remain unchanged.
            coveredAreaFactor = 0.40,
            weatherProtectionAtFullShelter = 0.75,
            automaticRescanDelayMs = 1250,
            baseSampleSpacing = 2.50,
            coverageCellSize = 2.50,
            maximumSamples = 900,
            targetedSampleSpacing = 2.0,
            targetedSampleRadius = 4.0,
            maximumTargetPlaceables = 40,
            minimumRoofHeight = 1.40,
            maximumRoofHeight = 14.0,
            minimumHorizontalNormal = 0.20,
            minimumReportedCandidateArea = 2.0,
            maximumHusbandryHalfExtent = 80.0,
            husbandryBoundsPadding = 4.0
        },
        welfare = {
            stockingPenalties = {
                {threshold = 1.50, penalty = 0.26},
                {threshold = 1.25, penalty = 0.18},
                {threshold = 1.00, penalty = 0.10},
                {threshold = 0.85, penalty = 0.04},
                {threshold = 0.65, penalty = 0.015}
            },
            poachingWeight = 0.28,
            wetnessBase = 0.025,
            wetnessStockingWeight = 0.065,
            wetnessMinimum = 0.02,
            wetnessMaximum = 0.13,
            forageFreeAllowance = 0.35,
            forageWeight = 0.18
        },
        condition = {
            minimum = 0.05,
            maximumMonthlyChange = 0.020,
            restedWetnessLimit = 0.55,
            restedDampWetness = 0.40,
            restedDryWetness = 0.25,
            restedDampFactor = 0.35,
            restedMoistFactor = 0.70,
            restedRecoveryBase = 0.010,
            restedRecoveryGapWeight = 0.020,
            restedRecoveryMaximum = 0.020,
            occupiedRecoveryPressure = 0.50,
            occupiedRecoveryWetness = 0.35,
            occupiedRecoveryPoaching = 0.20,
            occupiedRecoveryBase = 0.0015,
            occupiedRecoveryGapWeight = 0.004,
            occupiedRecoveryMaximum = 0.0025,
            lightStableStocking = 0.55,
            lightStablePressure = 0.60,
            lightStableWetness = 0.40,
            lightStablePoaching = 0.30,
            lightStableRecovery = 0.001,
            stockingDamageStart = 0.90,
            stockingDamageWeight = 0.008,
            wetDamageStart = 0.35,
            wetDamageWeight = 0.012,
            poachingDamageStart = 0.30,
            poachingDamageWeight = 0.010
        },
        groundSuitability = {
            minimumConditionFactor = 0.45,
            minimumOverallFactor = 0.25,
            wetnessDry = 0.30,
            wetnessDamp = 0.50,
            wetnessWet = 0.70,
            wetnessVeryWet = 0.85,
            wetFactorDry = 1.00,
            wetFactorDamp = 0.85,
            wetFactorWet = 0.60,
            wetFactorVeryWet = 0.38,
            wetFactorSaturated = 0.25,
            poachingLow = 0.25,
            poachingMedium = 0.50,
            poachingHigh = 0.75,
            poachingFactorLow = 1.00,
            poachingFactorMedium = 0.85,
            poachingFactorHigh = 0.65,
            poachingFactorSevere = 0.45
        }
    }
}


function SheepPastureWelfare.clamp(value, minValue, maxValue)
    if value == nil then
        return minValue
    end

    return math.max(minValue, math.min(maxValue, value))
end

function SheepPastureWelfare.prerequisitesPresent(specializations)
    return true
end

function SheepPastureWelfare:loadMap()
    self.shelterShutdownStarted = false
    self.pendingShelterRescan = false
    self.pendingShelterRescanTimer = 0
    self.pendingShelterRescanReason = nil
    self.pendingShelterRescanEventCount = 0
    self.redTapeShelterIntegrationReported = false

    if g_currentMission ~= nil then
        g_currentMission.SheepPastureWelfare = self
    end

    self:registerInfoTriggerHook()
    self:registerAnimalsMenuButtonHook()
    self:registerInGameMenuCloseHook()
    self:registerPastureManagementGui()
    self:installGrazingIntegrationHooks()

    if self.debugEnabled then
        print("SheepPastureWelfare: loadMap")
    end
end

function SheepPastureWelfare:deleteMap()
    self:beginShelterShutdown("deleteMap")
    self:unregisterHusbandrySystemHooks()

    if g_currentMission ~= nil and g_currentMission.SheepPastureWelfare == self then
        g_currentMission.SheepPastureWelfare = nil
    end

    self.profilesByPlaceableId = {}
    self.profileList = {}
    self.isLoaded = false
    self.savedProfilesByPlaceableId = {}
    self.didLoadFromXML = false
    self.missionStarted = false
    self.lastObservedHour = -1
    self.lastObservedDay = -1
    self.pendingPastureRegistrationRefresh = false
    self.pendingPastureRegistrationRefreshTimer = 0
    self.pendingPastureRegistrationRefreshReason = nil
    self.pendingShelterRescan = false
    self.pendingShelterRescanTimer = 0
    self.pendingShelterRescanReason = nil
    self.pendingShelterRescanEventCount = 0

    if self.consoleCommandsAdded then
        removeConsoleCommand("spwScan")
        removeConsoleCommand("spwListPastures")
        removeConsoleCommand("spwDebugHusbandries")
        removeConsoleCommand("spwDebugShelter")
        removeConsoleCommand("spwProbeRoof")
        removeConsoleCommand("spwSaveProfiles")
        removeConsoleCommand("spwReloadProfiles")
        removeConsoleCommand("spwRefreshProfiles")
        removeConsoleCommand("spwApplyDailyConditionUpdate")
        removeConsoleCommand("spwSetWetness")
        removeConsoleCommand("spwUpdateWeatherWetness")
        removeConsoleCommand("spwSetWetnessProvider")
        removeConsoleCommand("spwDebugWetnessProvider")
        removeConsoleCommand("spwSetHourlyWetnessLog")
        removeConsoleCommand("spwSetCondition")
        removeConsoleCommand("spwApplyDailyConditionDays")
        removeConsoleCommand("spwRunWetnessTest")
        removeConsoleCommand("spwApplyMeadowCapacity")
        removeConsoleCommand("spwSetMeadowCap")
        removeConsoleCommand("spwSetHourlyMeadowCapLog")
        removeConsoleCommand("spwSetSupplementaryFeedPriority")
        removeConsoleCommand("spwDebugRLRMFood")
        removeConsoleCommand("spwDebugMeadow")
        removeConsoleCommand("spwRunMeadowCapTest")
        removeConsoleCommand("spwSetTerrainWear")
        removeConsoleCommand("spwApplyTerrainWear")
        removeConsoleCommand("spwDebugTerrainWear")
        removeConsoleCommand("spwListTerrainGroundTypes")
        removeConsoleCommand("spwShowInfoPanel")
        removeConsoleCommand("spwNextInfoPasture")
        removeConsoleCommand("spwPreviousInfoPasture")
        removeConsoleCommand("spwSetInfoLayer")
        removeConsoleCommand("spwSetInfoLayerRadius")
        removeConsoleCommand("spwSetInfoLayerOverlay")
        removeConsoleCommand("spwDebugInfoLayerTarget")
        removeConsoleCommand("spwShowManagement")
        removeConsoleCommand("spwOpenManagement")
        removeConsoleCommand("spwCloseManagement")
        removeConsoleCommand("spwNextManagementPasture")
        removeConsoleCommand("spwPreviousManagementPasture")
        self.consoleCommandsAdded = false
    end

    if self.infoLayerBox ~= nil and g_currentMission ~= nil and g_currentMission.hud ~= nil and g_currentMission.hud.infoDisplay ~= nil and g_currentMission.hud.infoDisplay.destroyBox ~= nil then
        g_currentMission.hud.infoDisplay:destroyBox(self.infoLayerBox)
    end
    self.infoLayerBox = nil
    self:uninstallGrazingIntegrationHooks()
    self.virtualProfilesById = {}
    self.virtualProfileList = {}

    if self.debugEnabled then
        print("SheepPastureWelfare: deleteMap")
    end
end

function SheepPastureWelfare:mouseEvent(posX, posY, isDown, isUp, button)
end

function SheepPastureWelfare:keyEvent(unicode, sym, modifier, isDown)
end

function SheepPastureWelfare:update(dt)
    -- Lightweight fallback refresh. This avoids depending on one specific message type
    -- and keeps counts current after buying/selling sheep.
    if not self.missionStarted then
        return
    end

    self.grazingIntegrationRetryTimer = (self.grazingIntegrationRetryTimer or 0) - (dt or 0)
    if self.grazingIntegrationRetryTimer <= 0 then
        self.grazingIntegrationRetryTimer = 5000
        self:installGrazingIntegrationHooks()
    end

    if self.pendingPastureRegistrationRefresh == true then
        self.pendingPastureRegistrationRefreshTimer = (self.pendingPastureRegistrationRefreshTimer or 0) - (dt or 0)
        if self.pendingPastureRegistrationRefreshTimer <= 0 then
            local reason = self.pendingPastureRegistrationRefreshReason or "scheduled"
            self.pendingPastureRegistrationRefresh = false
            self.pendingPastureRegistrationRefreshTimer = 0
            self.pendingPastureRegistrationRefreshReason = nil
            self:refreshRegisteredPasturesAfterPlacement(reason)
        end
    end

    if self.pendingShelterRescan == true then
        self.pendingShelterRescanTimer = (self.pendingShelterRescanTimer or 0) - (dt or 0)
        if self.pendingShelterRescanTimer <= 0 then
            local reason = self.pendingShelterRescanReason or "scheduled"
            local eventCount = math.max(0, tonumber(self.pendingShelterRescanEventCount) or 0)
            self.pendingShelterRescan = false
            self.pendingShelterRescanTimer = 0
            self.pendingShelterRescanReason = nil
            self.pendingShelterRescanEventCount = 0
            if eventCount > 1 then
                reason = string.format("%s (%d coalesced events)", reason, eventCount)
            end
            self:scanAndCacheShelterProfiles(reason, false)
            self:refreshProfiles(false)
        end
    end

    local currentHour = self:getCurrentHour()
    if currentHour ~= nil and (currentHour ~= self.lastObservedHour or self:getCurrentDay() ~= self.lastObservedDay) then
        local elapsedHours = math.max(1, ((self:getCurrentDay() or 0) - (self.lastObservedDay or 0)) * 24 + currentHour - self.lastObservedHour)
        self.lastObservedHour = currentHour
        for _, profile in ipairs(self.profileList) do
            if profile.placeable ~= nil then self:scalePastureFoodCapacity(profile.placeable) end
        end
        local wetnessUpdates = self:updateWeatherDrivenWetness(false, "hourly")
        self:refreshProfiles(false)
        if g_currentMission:getIsServer() then
            for _, profile in ipairs(self.profileList) do
                profile:applyDailyConditionChange(self, elapsedHours / 24)
            end
            self:updatePastureRegrowth(elapsedHours)
            self:updateRestorationJobs(elapsedHours)
        end
        local meadowUpdates = self:applyMeadowCapacityCaps(false, "hourly")

        self:saveToXMLFile()
    end

    local activeProfile, activeDistance = self:getActiveInfoLayerProfile()
    self.infoLayerActiveProfile = activeProfile
    self.infoLayerActiveDistance = activeDistance

    if self.infoLayerUseSeparateBox == true then
        self:updateInfoLayerBox()
    end

    local currentDay = self:getCurrentDay()
    if currentDay ~= nil and currentDay ~= self.lastObservedDay then
        self.lastObservedDay = currentDay
        self:applyMeadowCapacityCaps(false, "daily")
        self:applyTerrainWearForAllProfiles(false, "daily")
        self:saveToXMLFile()
    end
end

function SheepPastureWelfare:draw()
    if renderText == nil then
        return
    end

    if self.infoPanelVisible == true then
        local lines = self:buildInfoPanelLines()
        if lines ~= nil and #lines > 0 then
            local x = 0.025
            local y = 0.835
            local lineHeight = 0.022
            local fontSize = 0.014

            if setTextBold ~= nil then
                setTextBold(true)
            end

            renderText(x, y, fontSize + 0.002, tostring(lines[1] or "Sheep Pasture Welfare"))

            if setTextBold ~= nil then
                setTextBold(false)
            end

            for i = 2, #lines do
                renderText(x, y - ((i - 1) * lineHeight), fontSize, tostring(lines[i]))
            end
        end
    end

    if self.managementScreenVisible == true then
        self:drawManagementScreen()
    end

    self:drawInfoLayerFallbackOverlay()
end

function SheepPastureWelfare:onMissionLoaded()
    self.isLoaded = true

    self:addConsoleCommands()
    self:loadFromXMLFile()

    print(string.format("SheepPastureWelfare: Loaded v%s %s build; waiting for mission start", tostring(self.VERSION), tostring(self.BUILD_LABEL)))

    if g_currentMission ~= nil and g_currentMission.isMissionStarted then
        self:onMissionStarted()
    elseif g_messageCenter ~= nil and MessageType ~= nil and MessageType.CURRENT_MISSION_START ~= nil then
        g_messageCenter:subscribeOneshot(MessageType.CURRENT_MISSION_START, SheepPastureWelfare.onMissionStarted, self)
    else
        -- Fallback for unusual load orders.
        self:onMissionStarted()
    end
end

function SheepPastureWelfare:onMissionStarted()
    self.shelterShutdownStarted = false
    self.pendingShelterRescanEventCount = 0
    print(string.format("SheepPastureWelfare: Mission started v%s; registering sheep pastures and shelter cache", tostring(self.VERSION)))

    if self.debugEnabled then
        self:debugPrintHusbandries()
    end
    self:scanOwnedSheepPastures()
    self:restoreVirtualProfilesFromSavedData()
    self:installGrazingIntegrationHooks()
    self:updateWeatherDrivenWetness(self.debugEnabled == true, "missionStart")
    self:refreshProfiles(false)
    self:applyMeadowCapacityCaps(self.debugEnabled == true, "missionStart")
    if self.debugEnabled then
        self:debugPrintProfiles()
    end
    self:registerHusbandrySystemHooks()
    self:installShelterPlaceableHooks()

    self.missionStarted = true
    self.lastObservedHour = self:getCurrentHour()
    self.lastObservedDay = self:getCurrentDay()
    self:scheduleShelterRescan("missionStart", nil, 1500)
end

function SheepPastureWelfare:addConsoleCommands()
    if self.consoleCommandsAdded then
        return
    end

    if g_dedicatedServer ~= nil then
        return
    end

    addConsoleCommand("spwScan", "Rescan owned sheep pastures for Sheep Pasture Welfare", "consoleCommandScanPastures", self)
    addConsoleCommand("spwListPastures", "List recognised sheep pasture profiles", "consoleCommandListPastures", self)
    addConsoleCommand("spwDebugHusbandries", "Print husbandry detection diagnostics", "consoleCommandDebugHusbandries", self)
    addConsoleCommand("spwDebugShelter", "Rescan and report live built shelter for husbandries and Freeform paddocks: optional profile index", "consoleCommandDebugShelter", self)
    addConsoleCommand("spwProbeRoof", "Probe the collision directly above the player for shelter diagnostics", "consoleCommandProbeRoof", self)
    addConsoleCommand("spwSaveProfiles", "Save Sheep Pasture Welfare profile XML now", "consoleCommandSaveProfiles", self)
    addConsoleCommand("spwReloadProfiles", "Reload Sheep Pasture Welfare profile XML and rescan", "consoleCommandReloadProfiles", self)
    addConsoleCommand("spwRefreshProfiles", "Refresh Sheep Pasture Welfare dynamic profile values", "consoleCommandRefreshProfiles", self)
    addConsoleCommand("spwApplyDailyConditionUpdate", "Apply one Sheep Pasture Welfare daily condition update now", "consoleCommandApplyDailyConditionUpdate", self)
    addConsoleCommand("spwSetWetness", "Set simulated wetness for all sheep pasture profiles, 0-100", "consoleCommandSetWetness", self)
    addConsoleCommand("spwUpdateWeatherWetness", "Apply one weather-driven Sheep Pasture Welfare wetness update now", "consoleCommandUpdateWeatherWetness", self)
    addConsoleCommand("spwSetWetnessProvider", "Set wetness provider: auto, baseGame, moistureSystem, realisticWaterSoilManagement, manual", "consoleCommandSetWetnessProvider", self)
    addConsoleCommand("spwDebugWetnessProvider", "Print current Sheep Pasture Welfare wetness provider diagnostics", "consoleCommandDebugWetnessProvider", self)
    addConsoleCommand("spwSetHourlyWetnessLog", "Enable/disable hourly wetness log: on|off", "consoleCommandSetHourlyWetnessLog", self)
    addConsoleCommand("spwSetCondition", "Set current pasture condition for testing, 0-100", "consoleCommandSetCondition", self)
    addConsoleCommand("spwApplyDailyConditionDays", "Apply several daily condition updates for testing", "consoleCommandApplyDailyConditionDays", self)
    addConsoleCommand("spwRunWetnessTest", "Run forced wetness pressure test: wetness[0-100] optionalDays[1-30]", "consoleCommandRunWetnessTest", self)
    addConsoleCommand("spwApplyMeadowCapacity", "Apply Sheep Pasture Welfare meadow food cap now", "consoleCommandApplyMeadowCapacity", self)
    addConsoleCommand("spwSetMeadowCap", "Enable/disable meadow food cap: on|off", "consoleCommandSetMeadowCap", self)
    addConsoleCommand("spwSetHourlyMeadowCapLog", "Enable/disable hourly meadow cap log: on|off", "consoleCommandSetHourlyMeadowCapLog", self)
    addConsoleCommand("spwSetSupplementaryFeedPriority", "Enable/disable supplementary feed priority: on|off", "consoleCommandSetSupplementaryFeedPriority", self)
    addConsoleCommand("spwDebugRLRMFood", "Print RLRM/basegame food and meadow diagnostics for SPW pastures", "consoleCommandDebugRLRMFood", self)
    addConsoleCommand("spwDebugMeadow", "Print detailed meadow food/cap diagnostics", "consoleCommandDebugMeadow", self)
    addConsoleCommand("spwRunMeadowCapTest", "Run meadow cap test: condition[0-100] optionalWetness[1-100]", "consoleCommandRunMeadowCapTest", self)
    addConsoleCommand("spwSetTerrainWear", "Enable/disable automatic dirt/mud terrain wear: on|off", "consoleCommandSetTerrainWear", self)
    addConsoleCommand("spwApplyTerrainWear", "Apply one terrain dirt/mud wear pass now", "consoleCommandApplyTerrainWear", self)
    addConsoleCommand("spwDebugTerrainWear", "Print terrain dirt/mud wear diagnostics", "consoleCommandDebugTerrainWear", self)
    addConsoleCommand("spwListTerrainGroundTypes", "Print available Giants terrain ground types", "consoleCommandListTerrainGroundTypes", self)
    addConsoleCommand("spwShowInfoPanel", "Show/hide first Sheep Pasture Welfare info panel: on|off|toggle", "consoleCommandShowInfoPanel", self)
    addConsoleCommand("spwNextInfoPasture", "Show next Sheep Pasture Welfare pasture in info panel", "consoleCommandNextInfoPasture", self)
    addConsoleCommand("spwPreviousInfoPasture", "Show previous Sheep Pasture Welfare pasture in info panel", "consoleCommandPreviousInfoPasture", self)
    addConsoleCommand("spwSetInfoLayer", "Enable/disable automatic pasture HUD info layer: on|off", "consoleCommandSetInfoLayer", self)
    addConsoleCommand("spwSetInfoLayerRadius", "Set automatic pasture HUD info layer radius in metres", "consoleCommandSetInfoLayerRadius", self)
    addConsoleCommand("spwSetInfoLayerOverlay", "Enable/disable bottom-right info-layer fallback overlay: on|off", "consoleCommandSetInfoLayerOverlay", self)
    addConsoleCommand("spwDebugInfoLayerTarget", "Print automatic info-layer targeting diagnostics", "consoleCommandDebugInfoLayerTarget", self)
    addConsoleCommand("spwShowManagement", "Show/hide Sheep Pasture Welfare management screen: on|off|toggle", "consoleCommandShowManagement", self)
    addConsoleCommand("spwOpenManagement", "Open Sheep Pasture Welfare management screen", "consoleCommandOpenManagement", self)
    addConsoleCommand("spwCloseManagement", "Close Sheep Pasture Welfare management screen", "consoleCommandCloseManagement", self)
    addConsoleCommand("spwNextManagementPasture", "Show next pasture in Sheep Pasture Welfare management screen", "consoleCommandNextManagementPasture", self)
    addConsoleCommand("spwPreviousManagementPasture", "Show previous pasture in Sheep Pasture Welfare management screen", "consoleCommandPreviousManagementPasture", self)

    self.consoleCommandsAdded = true
end

function SheepPastureWelfare:consoleCommandScanPastures()
    self:scanOwnedSheepPastures()
    self:debugPrintProfiles()
    return string.format("SheepPastureWelfare: scan complete, %d profile(s)", #self.profileList)
end

function SheepPastureWelfare:consoleCommandListPastures()
    self:refreshProfiles(false)
    self:debugPrintProfiles()
    return string.format("SheepPastureWelfare: listed %d profile(s)", #self.profileList)
end

function SheepPastureWelfare:consoleCommandDebugHusbandries()
    self:debugPrintHusbandries()
    return "SheepPastureWelfare: husbandry diagnostics written to log"
end

function SheepPastureWelfare:consoleCommandSaveProfiles()
    self:saveToXMLFile()
    return string.format("SheepPastureWelfare: saved %d profile(s)", #self.profileList)
end

function SheepPastureWelfare:consoleCommandReloadProfiles()
    self:loadFromXMLFile()
    self:scanOwnedSheepPastures()
    self:updateWeatherDrivenWetness(true, "reload")
    self:refreshProfiles(true)
    self:debugPrintProfiles()
    return string.format("SheepPastureWelfare: reloaded and scanned %d profile(s)", #self.profileList)
end

function SheepPastureWelfare:consoleCommandRefreshProfiles()
    self:refreshProfiles(true)
    self:debugPrintProfiles()
    return string.format("SheepPastureWelfare: refreshed %d profile(s)", #self.profileList)
end

function SheepPastureWelfare:consoleCommandApplyDailyConditionUpdate()
    self:applyDailyConditionUpdate(true)
    local meadowUpdates = self:applyMeadowCapacityCaps(true, "consoleDaily")
    self:saveToXMLFile()
    self:debugPrintProfiles()
    return string.format("SheepPastureWelfare: applied daily condition update to %d profile(s), meadow cap adjusted %d profile(s)", #self.profileList, meadowUpdates)
end

function SheepPastureWelfare:consoleCommandSetWetness(value)
    local wetnessPercent = tonumber(value)

    if wetnessPercent == nil then
        return "Usage: spwSetWetness 0-100"
    end

    local wetness = SheepPastureWelfare.clamp(wetnessPercent / 100, 0.0, 1.0)

    for _, profile in ipairs(self.profileList) do
        if profile ~= nil then
            local oldWetness = profile.wetness or 0
            profile.wetness = wetness
            profile.lastWetnessDelta = profile.wetness - oldWetness
            profile.wetnessSource = "manual"
            profile.wetnessChangeReason = "manual console override"
            profile:refreshDynamicValues(self)
        end
    end

    self:saveToXMLFile()
    self:debugPrintProfiles()

    return string.format("SheepPastureWelfare: set simulated wetness to %.0f%% for %d profile(s)", wetness * 100, #self.profileList)
end

function SheepPastureWelfare:consoleCommandUpdateWeatherWetness()
    self:updateWeatherDrivenWetness(true, "console")
    self:saveToXMLFile()
    self:debugPrintProfiles()
    return string.format("SheepPastureWelfare: weather wetness update applied to %d profile(s)", #self.profileList)
end

function SheepPastureWelfare:consoleCommandSetWetnessProvider(mode)
    mode = tostring(mode or "")

    if mode ~= "auto"
        and mode ~= "baseGame"
        and mode ~= "moistureSystem"
        and mode ~= "realisticWaterSoilManagement"
        and mode ~= "rwsm"
        and mode ~= "manual" then
        return "Usage: spwSetWetnessProvider auto|baseGame|moistureSystem|realisticWaterSoilManagement|manual"
    end

    self.wetnessProviderMode = mode

    return string.format(
        "SheepPastureWelfare: wetness provider set to %s; resolved=%s; sharedRawAvailable=%s; moistureSystemDirectAvailable=%s",
        tostring(mode),
        tostring(self:getResolvedWetnessProvider()),
        tostring(self:hasSharedRawMoistureProvider()),
        tostring(self:hasMoistureSystemProvider())
    )
end

function SheepPastureWelfare:consoleCommandDebugWetnessProvider()
    local resolved = self:getResolvedWetnessProvider()
    local sharedRawAvailable = self:hasSharedRawMoistureProvider()
    local rwsmAvailable = self:hasSharedRawMoistureProvider("RealisticWaterSoilManagement.raw")
    local moistureAdapterAvailable = self:hasSharedRawMoistureProvider("MoistureSystem.raw")
    local moistureDirectAvailable = self:hasMoistureSystemProvider()

    print(string.format(
        "SheepPastureWelfare: Wetness provider diagnostics: mode=%s resolved=%s sharedRaw=%s rwsm=%s moistureAdapter=%s moistureDirect=%s hourlyLog=%s",
        tostring(self.wetnessProviderMode),
        tostring(resolved),
        tostring(sharedRawAvailable),
        tostring(rwsmAvailable),
        tostring(moistureAdapterAvailable),
        tostring(moistureDirectAvailable),
        tostring(self.hourlyWetnessLogEnabled == true)
    ))

    return string.format(
        "SheepPastureWelfare: mode=%s resolved=%s rwsm=%s moistureAdapter=%s moistureDirect=%s",
        tostring(self.wetnessProviderMode),
        tostring(resolved),
        tostring(rwsmAvailable),
        tostring(moistureAdapterAvailable),
        tostring(moistureDirectAvailable)
    )
end

function SheepPastureWelfare:consoleCommandSetHourlyWetnessLog(mode)
    mode = tostring(mode or "")

    if mode == "on" or mode == "true" or mode == "1" then
        self.hourlyWetnessLogEnabled = true
    elseif mode == "off" or mode == "false" or mode == "0" then
        self.hourlyWetnessLogEnabled = false
    else
        return "Usage: spwSetHourlyWetnessLog on|off"
    end

    return "SheepPastureWelfare: hourly wetness logging set to " .. tostring(self.hourlyWetnessLogEnabled)
end


function SheepPastureWelfare:consoleCommandSetCondition(value)
    local conditionPercent = tonumber(value)

    if conditionPercent == nil then
        return "Usage: spwSetCondition 0-100"
    end

    local condition = SheepPastureWelfare.clamp(conditionPercent / 100, 0.0, 1.0)

    for _, profile in ipairs(self.profileList) do
        if profile ~= nil then
            profile.currentCondition = SheepPastureWelfare.clamp(condition, 0.05, profile.maxCondition or 1.0)
            profile.lastConditionDelta = 0.0
            profile.lastConditionMonthlyRate = 0.0
            profile.conditionChangeReason = "manual condition override"
            profile:refreshDynamicValues(self)
        end
    end

    self:saveToXMLFile()
    self:debugPrintProfiles()

    return string.format("SheepPastureWelfare: set current condition to %.0f%% for %d profile(s)", condition * 100, #self.profileList)
end

function SheepPastureWelfare:consoleCommandApplyDailyConditionDays(days)
    local numberOfDays = tonumber(days) or 1
    numberOfDays = math.floor(SheepPastureWelfare.clamp(numberOfDays, 1, 30))

    for dayIndex = 1, numberOfDays do
        self:applyDailyConditionUpdate(true)
    end

    self:saveToXMLFile()
    self:debugPrintProfiles()

    return string.format("SheepPastureWelfare: applied %d daily condition update(s) to %d profile(s)", numberOfDays, #self.profileList)
end

function SheepPastureWelfare:consoleCommandRunWetnessTest(wetnessValue, days)
    local wetnessPercent = tonumber(wetnessValue)

    if wetnessPercent == nil then
        return "Usage: spwRunWetnessTest wetness[0-100] optionalDays[1-30]"
    end

    local numberOfDays = tonumber(days) or 1
    numberOfDays = math.floor(SheepPastureWelfare.clamp(numberOfDays, 1, 30))

    local previousProviderMode = self.wetnessProviderMode or "auto"
    local previousWeatherWetnessEnabled = self.weatherWetnessEnabled
    local testWetness = SheepPastureWelfare.clamp(wetnessPercent / 100, 0.0, 1.0)

    -- Temporarily pause provider-driven wetness so MoistureSystem/base-game weather
    -- cannot immediately pull the forced test value back toward live conditions.
    self.wetnessProviderMode = "manual"
    self.weatherWetnessEnabled = false

    print(string.format(
        "SheepPastureWelfare: Wetness test started: forcedWetness=%.0f%% days=%d previousProvider=%s profiles=%d",
        testWetness * 100,
        numberOfDays,
        tostring(previousProviderMode),
        #self.profileList
    ))

    for _, profile in ipairs(self.profileList) do
        if profile ~= nil then
            local oldWetness = profile.wetness or 0
            profile.wetness = testWetness
            profile.lastWetnessDelta = profile.wetness - oldWetness
            profile.wetnessSource = "testManual"
            profile.wetnessChangeReason = string.format("wetness test override %.0f%%", testWetness * 100)
            profile:refreshDynamicValues(self)

            print(string.format(
                "SheepPastureWelfare: Wetness test setup: %s state='%s' sheep=%d/%d oldWetness=%.0f%% newWetness=%.0f%% pressure=%.0f%% poaching=%.0f%% welfare=%.0f%%",
                tostring(profile.name),
                tostring(profile.grazingState or "Unknown"),
                profile.numSheep or 0,
                profile.capacity or 0,
                oldWetness * 100,
                (profile.wetness or 0) * 100,
                (profile.pressureScore or 0) * 100,
                (profile.poachingRisk or 0) * 100,
                (profile.welfareScore or 0) * 100
            ))
        end
    end

    for dayIndex = 1, numberOfDays do
        print(string.format("SheepPastureWelfare: Wetness test daily update %d/%d", dayIndex, numberOfDays))
        self:applyDailyConditionUpdate(true)
        self:applyMeadowCapacityCaps(true, "wetnessTest")
    end

    self:saveToXMLFile()
    self:debugPrintProfiles()

    self.weatherWetnessEnabled = previousWeatherWetnessEnabled
    self.wetnessProviderMode = previousProviderMode

    print(string.format(
        "SheepPastureWelfare: Wetness test finished: restoredProvider=%s resolved=%s moistureSystemAvailable=%s",
        tostring(self.wetnessProviderMode),
        tostring(self:getResolvedWetnessProvider()),
        tostring(self:hasMoistureSystemProvider())
    ))

    return string.format(
        "SheepPastureWelfare: wetness test complete at %.0f%% for %d day(s); provider restored to %s",
        testWetness * 100,
        numberOfDays,
        tostring(previousProviderMode)
    )
end


function SheepPastureWelfare:consoleCommandApplyMeadowCapacity()
    self:refreshProfiles(false)
    local adjustedCount = self:applyMeadowCapacityCaps(true, "console")
    self:saveToXMLFile()
    self:debugPrintProfiles()
    return string.format("SheepPastureWelfare: meadow capacity cap applied, %d profile(s) adjusted", adjustedCount)
end

function SheepPastureWelfare:consoleCommandSetMeadowCap(mode)
    mode = tostring(mode or "")

    if mode == "on" or mode == "true" or mode == "1" then
        self.meadowCapacityCapEnabled = true
    elseif mode == "off" or mode == "false" or mode == "0" then
        self.meadowCapacityCapEnabled = false
    else
        return "Usage: spwSetMeadowCap on|off"
    end

    return "SheepPastureWelfare: meadow capacity cap enabled=" .. tostring(self.meadowCapacityCapEnabled == true)
end

function SheepPastureWelfare:consoleCommandSetHourlyMeadowCapLog(mode)
    mode = tostring(mode or "")

    if mode == "on" or mode == "true" or mode == "1" then
        self.hourlyMeadowCapLogEnabled = true
    elseif mode == "off" or mode == "false" or mode == "0" then
        self.hourlyMeadowCapLogEnabled = false
    else
        return "Usage: spwSetHourlyMeadowCapLog on|off"
    end

    return "SheepPastureWelfare: hourly meadow cap logging set to " .. tostring(self.hourlyMeadowCapLogEnabled == true)
end

function SheepPastureWelfare:consoleCommandSetSupplementaryFeedPriority(mode)
    mode = tostring(mode or "")

    if mode == "on" or mode == "true" or mode == "1" then
        self.supplementaryFeedPriorityEnabled = true
    elseif mode == "off" or mode == "false" or mode == "0" then
        self.supplementaryFeedPriorityEnabled = false
    else
        return "Usage: spwSetSupplementaryFeedPriority on|off"
    end

    return "SheepPastureWelfare: supplementary feed priority enabled=" .. tostring(self.supplementaryFeedPriorityEnabled == true)
end

function SheepPastureWelfare:getRLRMAnimalCurrentHealthValue(animal)
    if animal == nil then
        return nil
    end

    if type(animal.health) == "number" then
        return animal.health
    end

    if animal.getHealthFactor ~= nil then
        local ok, value = pcall(function()
            return animal:getHealthFactor()
        end)

        if ok and type(value) == "number" then
            return value * 100
        end
    end

    if animal.healthFactor ~= nil and type(animal.healthFactor) == "number" then
        return animal.healthFactor * 100
    end

    return nil
end

function SheepPastureWelfare:getFillTypeDisplayName(fillTypeIndex)
    if fillTypeIndex == nil then
        return "nil"
    end

    local name = nil
    if g_fillTypeManager ~= nil then
        if g_fillTypeManager.getFillTypeNameByIndex ~= nil then
            local ok, result = pcall(function()
                return g_fillTypeManager:getFillTypeNameByIndex(fillTypeIndex)
            end)
            if ok then
                name = result
            end
        end

        if name == nil and g_fillTypeManager.fillTypesByIndex ~= nil and g_fillTypeManager.fillTypesByIndex[fillTypeIndex] ~= nil then
            local fillType = g_fillTypeManager.fillTypesByIndex[fillTypeIndex]
            name = fillType.name or fillType.title or fillTypeIndex
        end
    end

    return tostring(name or fillTypeIndex)
end

function SheepPastureWelfare:getTableKeySummary(tbl, maxKeys)
    if tbl == nil then
        return "nil"
    end

    local keys = {}
    local limit = maxKeys or 30

    for key, value in pairs(tbl) do
        if type(value) ~= "function" then
            table.insert(keys, tostring(key) .. ":" .. type(value))
        end

        if #keys >= limit then
            break
        end
    end

    table.sort(keys)

    if #keys == 0 then
        return "none"
    end

    return table.concat(keys, ", ")
end

function SheepPastureWelfare:getFillLevelSummary(fillLevels)
    if fillLevels == nil then
        return "none"
    end

    local entries = {}
    local total = 0

    for fillTypeIndex, level in pairs(fillLevels) do
        local value = tonumber(level) or 0
        total = total + value
        table.insert(entries, string.format("%s[%s]=%.1fl", self:getFillTypeDisplayName(fillTypeIndex), tostring(fillTypeIndex), value))
    end

    table.sort(entries)

    if #entries == 0 then
        return "none total=0.0l"
    end

    return table.concat(entries, "; ") .. string.format(" total=%.1fl", total)
end

function SheepPastureWelfare:getCapacitySummary(capacities)
    if capacities == nil then
        return "none"
    end

    local entries = {}
    local total = 0

    for fillTypeIndex, capacity in pairs(capacities) do
        local value = tonumber(capacity) or 0
        total = total + value
        table.insert(entries, string.format("%s[%s]=%.1fl", self:getFillTypeDisplayName(fillTypeIndex), tostring(fillTypeIndex), value))
    end

    table.sort(entries)

    if #entries == 0 then
        return "none total=0.0l"
    end

    return table.concat(entries, "; ") .. string.format(" total=%.1fl", total)
end

function SheepPastureWelfare:getRLRMFoodDebugSnapshot(profile)
    if profile == nil or profile.placeable == nil then
        return "no pasture profile/placeable"
    end

    local placeable = profile.placeable
    local troughTotal = self:getSupplementaryFoodTotal(placeable)
    local meadowCurrent, meadowCapacity = self:getMeadowFoodTotals(placeable)
    local meadowRawCurrent, meadowRawCapacity = self:getMeadowFoodTotalsRaw(placeable)

    return string.format(
        "trough=%.0fl meadowInfo=%.0f/%.0fl meadowRaw=%.0f/%.0fl meadowCap=%s capFactor=%.0f%% allowed=%.0fl animals=%d/%d water=%s",
        troughTotal or 0,
        meadowCurrent or 0,
        meadowCapacity or 0,
        meadowRawCurrent or 0,
        meadowRawCapacity or 0,
        tostring(self.meadowCapEnabled == true),
        (profile.meadowCapacityFactor or 0) * 100,
        profile.meadowAllowedFood or 0,
        profile.numSheep or 0,
        profile.capacity or 0,
        tostring(self:getWaterDebugValue(placeable))
    )
end

function SheepPastureWelfare:getWaterDebugValue(placeable)
    if placeable == nil then
        return "nil"
    end

    local water = placeable.spec_husbandryWater
    if water ~= nil then
        if water.automaticWaterSupply == true then
            return "automatic supply"
        end
        if water.fillType ~= nil and type(placeable.getHusbandryFillLevel) == "function" then
            local ok, level = pcall(placeable.getHusbandryFillLevel, placeable, water.fillType, nil)
            if ok and type(level) == "number" and level == level and math.abs(level) < math.huge then
                local capacityOk, capacity = false, nil
                if type(placeable.getHusbandryCapacity) == "function" then
                    capacityOk, capacity = pcall(placeable.getHusbandryCapacity, placeable, water.fillType, nil)
                end
                if capacityOk and type(capacity) == "number" and capacity == capacity and math.abs(capacity) < math.huge then
                    return string.format("%.1fl/%.1fl%s", level, capacity, level <= 0 and " (empty)" or "")
                end
                return string.format("%.1fl%s", level, level <= 0 and " (empty)" or "")
            end
        end
    end

    local candidates = {
        "spec_husbandryWater",
        "spec_husbandryWaterPallets",
        "spec_fillUnit"
    }

    for _, specName in ipairs(candidates) do
        local spec = placeable[specName]
        if spec ~= nil then
            if spec.fillLevel ~= nil then
                return string.format("%s.fillLevel=%.1fl", specName, tonumber(spec.fillLevel) or 0)
            end

            if spec.fillLevels ~= nil then
                return specName .. ".fillLevels{" .. self:getFillLevelSummary(spec.fillLevels) .. "}"
            end

            if spec.fillUnits ~= nil then
                local values = {}
                for index, fillUnit in pairs(spec.fillUnits) do
                    table.insert(values, string.format("unit%s=%.1fl/%s", tostring(index), tonumber(fillUnit.fillLevel) or 0, tostring(fillUnit.capacity)))
                end
                table.sort(values)
                return specName .. "{" .. table.concat(values, "; ") .. "}"
            end
        end
    end

    return "not detected"
end

function SheepPastureWelfare:printRLRMFoodDiagnosticsForProfile(profile, profileIndex)
    if profile == nil then return end
    profile:refreshDynamicValues(self)
    self:updateSupplementaryFeedDebug(profile)
    self:updateMeadowDebugForProfile(profile, "food diagnostics", nil, nil, 0, nil, nil)
    print(string.format("SheepPastureWelfare: food diag[%d] %s; %s; animal health and production are provider-owned",
        profileIndex or 0, tostring(profile.name or "Unknown"), self:getRLRMFoodDebugSnapshot(profile)))
    local surfaceText, rootText = self:getPastureMoistureText(profile)
    print("SheepPastureWelfare: soil layers " .. surfaceText .. "; " .. rootText)
    local state = profile.rwsmEnvironment
    if state ~= nil then
        local factors = self:getPastureEnvironmentFactors(profile) or {}
        local function reading(value) return value ~= nil and string.format("%.3f", value) or "unknown" end
        print(string.format("SheepPastureWelfare: soil sample x=%s z=%s source=%s saturation=%s rootSaturation=%s memory=%s bearing=%s rainMMH=%s calendarScaledPrecipTodayMM=%s calendarScaledPrecip7DaysMM=%s dryingMMH=%s grassRecovery=%s groundRecovery=%s",
            reading(state.x), reading(state.z), tostring(state.layerSource or "surface API only"),
            reading(state.surfaceSaturation01 or state.saturation01), reading(state.rootSaturation01),
            reading(state.surfaceWetnessMemory01), reading(state.bearingCapacity01),
            reading(state.precipitationRateMMH), reading(state.rainTodayMM), reading(state.rain7DaysMM),
            reading(state.surfaceDryingPotentialMMH), reading(factors.grassRecovery), reading(factors.poachingRecovery)))
    end
    for index, animal in ipairs(self:getRLRMAnimalsForProfile(profile)) do
        if index > 10 then break end
        local health = self:getRLRMAnimalCurrentHealthValue(animal)
        print(string.format("SheepPastureWelfare: animal[%d] id=%s currentHealth=%s age=%s",
            index, tostring(animal.uniqueId or animal.id or index),
            health ~= nil and string.format("%.1f", health) or "unknown", tostring(animal.age or 0)))
    end
end

function SheepPastureWelfare:consoleCommandDebugRLRMFood()
    self:refreshProfiles(false)

    print("SheepPastureWelfare: ---- RLRM food diagnostics ----")
    print("SheepPastureWelfare: meadowCapEnabled=" .. tostring(self.meadowCapEnabled == true) .. " supplementaryFeedPriorityEnabled=" .. tostring(self.supplementaryFeedPriorityEnabled == true) .. " wetnessProvider=" .. tostring(self.wetnessProviderMode or "nil") .. " resolved=" .. tostring(self.resolvedWetnessProvider or "nil"))

    for index, profile in ipairs(self.profileList or {}) do
        self:printRLRMFoodDiagnosticsForProfile(profile, index)
    end

    return string.format("SheepPastureWelfare: RLRM food diagnostics printed for %d pasture profile(s)", #self.profileList)
end

function SheepPastureWelfare:consoleCommandDebugMeadow()
    self:refreshProfiles(false)

    for _, profile in ipairs(self.profileList) do
        self:updateMeadowDebugForProfile(profile, "debug only", nil, nil, 0, nil, nil)
        self:printDetailedMeadowDebug(profile, "debug")
    end

    return string.format("SheepPastureWelfare: meadow diagnostics written for %d profile(s)", #self.profileList)
end


function SheepPastureWelfare:consoleCommandShowInfoPanel(mode)
    mode = tostring(mode or "toggle")

    if mode == "on" or mode == "true" or mode == "1" then
        self.infoPanelVisible = true
    elseif mode == "off" or mode == "false" or mode == "0" then
        self.infoPanelVisible = false
    elseif mode == "toggle" or mode == "" then
        self.infoPanelVisible = not (self.infoPanelVisible == true)
    else
        return "Usage: spwShowInfoPanel on|off|toggle"
    end

    self:refreshProfiles(false)
    self:ensureInfoPanelProfileIndex()

    return string.format(
        "SheepPastureWelfare: info panel visible=%s profile=%d/%d",
        tostring(self.infoPanelVisible == true),
        self.infoPanelProfileIndex or 1,
        #self.profileList
    )
end

function SheepPastureWelfare:consoleCommandNextInfoPasture()
    self:refreshProfiles(false)

    local count = #self.profileList
    if count <= 0 then
        self.infoPanelProfileIndex = 1
        return "SheepPastureWelfare: no pasture profiles available"
    end

    self.infoPanelVisible = true
    self.infoPanelProfileIndex = (self.infoPanelProfileIndex or 1) + 1
    if self.infoPanelProfileIndex > count then
        self.infoPanelProfileIndex = 1
    end

    return string.format("SheepPastureWelfare: info panel pasture %d/%d", self.infoPanelProfileIndex, count)
end

function SheepPastureWelfare:consoleCommandPreviousInfoPasture()
    self:refreshProfiles(false)

    local count = #self.profileList
    if count <= 0 then
        self.infoPanelProfileIndex = 1
        return "SheepPastureWelfare: no pasture profiles available"
    end

    self.infoPanelVisible = true
    self.infoPanelProfileIndex = (self.infoPanelProfileIndex or 1) - 1
    if self.infoPanelProfileIndex < 1 then
        self.infoPanelProfileIndex = count
    end

    return string.format("SheepPastureWelfare: info panel pasture %d/%d", self.infoPanelProfileIndex, count)
end

function SheepPastureWelfare:ensureInfoPanelProfileIndex()
    local count = #self.profileList

    if count <= 0 then
        self.infoPanelProfileIndex = 1
        return
    end

    if self.infoPanelProfileIndex == nil then
        self.infoPanelProfileIndex = 1
    end

    self.infoPanelProfileIndex = math.floor(self.infoPanelProfileIndex)

    if self.infoPanelProfileIndex < 1 then
        self.infoPanelProfileIndex = 1
    elseif self.infoPanelProfileIndex > count then
        self.infoPanelProfileIndex = count
    end
end

function SheepPastureWelfare:getInfoPanelProfile()
    self:ensureInfoPanelProfileIndex()
    return self.profileList[self.infoPanelProfileIndex or 1]
end

function SheepPastureWelfare:buildInfoPanelLines()
    local lines = {}
    local count = #self.profileList

    table.insert(lines, "Sheep Pasture Welfare")

    if count <= 0 then
        table.insert(lines, "No supported owned pastures detected.")
        table.insert(lines, "Use spwScan after buying or placing a supported pasture.")
        return lines
    end

    self:ensureInfoPanelProfileIndex()

    local profile = self:getInfoPanelProfile()
    if profile == nil then
        table.insert(lines, "No pasture profile selected.")
        return lines
    end

    local meadowCurrent = profile.meadowFoodCurrent or 0
    local meadowCapacity = profile.meadowFoodCapacity or 0
    local meadowAllowed = profile.meadowAllowedFood or 0
    local meadowFactor = profile.meadowCapacityFactor or 1.0
    local sheep = profile.numSheep or 0
    local capacity = profile.capacity or 0

    table.insert(lines, string.format("%d/%d  %s", self.infoPanelProfileIndex or 1, count, tostring(profile.name or "Sheep Pasture")))
    table.insert(lines, string.format("Animals: %d/%d   State: %s", sheep, capacity, tostring(profile.grazingState or "Unknown")))
    table.insert(lines, string.format("Condition: %.0f%% (%s)   Max: %.0f%%", (profile.currentCondition or 0) * 100, tostring(profile.conditionBand or "Unknown"), (profile.maxCondition or 0) * 100))
    table.insert(lines, string.format("Wetness: %.0f%% (%s)   Poaching: %.0f%% (%s)", (profile.wetness or 0) * 100, tostring(profile.wetnessSource or "unknown"), (profile.poachingRisk or 0) * 100, tostring(profile.poachingBand or "Unknown")))
    table.insert(lines, string.format("Welfare: %.0f%% (%s)   Trend: %+.2f%%/month", (profile.welfareScore or 0) * 100, tostring(profile.welfareBand or "Unknown"), self:getProfileConditionMonthlyTrend(profile) * 100))

    if meadowCapacity > 0.01 then
        table.insert(lines, string.format("Meadow: %.0f/%.0fl   Cap: %.0f%%   Allowed: %.0fl", meadowCurrent, meadowCapacity, meadowFactor * 100, meadowAllowed))
    else
        table.insert(lines, "Meadow: not detected on this pasture")
    end

    table.insert(lines, tostring(profile.statusText or "Status: Not calculated"))
    table.insert(lines, tostring(profile.adviceText or "Advice: Not calculated"))
    table.insert(lines, "Console: spwNextInfoPasture / spwPreviousInfoPasture / spwShowInfoPanel off")

    return lines
end



function SheepPastureWelfare:consoleCommandShowManagement(mode)
    mode = tostring(mode or "toggle")

    if mode == "on" or mode == "true" or mode == "1" then
        self.managementScreenVisible = true
    elseif mode == "off" or mode == "false" or mode == "0" then
        self.managementScreenVisible = false
    elseif mode == "toggle" or mode == "" then
        self.managementScreenVisible = not self.managementScreenVisible
    else
        return "Usage: spwShowManagement on|off|toggle"
    end

    if self.managementScreenVisible then
        self:selectActiveManagementProfile()
    end

    return "SheepPastureWelfare: management screen visible = " .. tostring(self.managementScreenVisible == true)
end

function SheepPastureWelfare:consoleCommandOpenManagement()
    self.managementScreenVisible = true
    self:selectActiveManagementProfile()
    return "SheepPastureWelfare: management screen opened"
end

function SheepPastureWelfare:consoleCommandCloseManagement()
    self.managementScreenVisible = false
    return "SheepPastureWelfare: management screen closed"
end

function SheepPastureWelfare:consoleCommandNextManagementPasture()
    if #self.profileList == 0 then
        return "SheepPastureWelfare: no pasture profiles available"
    end

    self.managementProfileIndex = (self.managementProfileIndex or 1) + 1

    if self.managementProfileIndex > #self.profileList then
        self.managementProfileIndex = 1
    end

    local profile = self:getManagementProfile()
    return "SheepPastureWelfare: management pasture " .. tostring(self.managementProfileIndex) .. "/" .. tostring(#self.profileList) .. " " .. tostring(profile ~= nil and profile.name or "")
end

function SheepPastureWelfare:consoleCommandPreviousManagementPasture()
    if #self.profileList == 0 then
        return "SheepPastureWelfare: no pasture profiles available"
    end

    self.managementProfileIndex = (self.managementProfileIndex or 1) - 1

    if self.managementProfileIndex < 1 then
        self.managementProfileIndex = #self.profileList
    end

    local profile = self:getManagementProfile()
    return "SheepPastureWelfare: management pasture " .. tostring(self.managementProfileIndex) .. "/" .. tostring(#self.profileList) .. " " .. tostring(profile ~= nil and profile.name or "")
end

function SheepPastureWelfare:selectActiveManagementProfile()
    local activeProfile = self:getProfileWithActiveInfoTrigger()

    if activeProfile ~= nil then
        for index, profile in ipairs(self.profileList) do
            if profile == activeProfile then
                self.managementProfileIndex = index
                return
            end
        end
    end

    self:ensureManagementProfileIndex()
end

function SheepPastureWelfare:ensureManagementProfileIndex()
    if #self.profileList <= 0 then
        self.managementProfileIndex = 1
        return
    end

    if self.managementProfileIndex == nil or self.managementProfileIndex < 1 then
        self.managementProfileIndex = 1
    elseif self.managementProfileIndex > #self.profileList then
        self.managementProfileIndex = #self.profileList
    end
end

function SheepPastureWelfare:getManagementProfile()
    self:ensureManagementProfileIndex()

    if #self.profileList <= 0 then
        return nil
    end

    return self.profileList[self.managementProfileIndex]
end

function SheepPastureWelfare:getManagementSeverity(profile)
    if profile == nil then
        return "Unknown"
    end

    if self:getInfoPanelNeedsWarning(profile) then
        return "Warning"
    end

    local condition = profile.currentCondition or 1
    local wetness = profile.wetness or 0
    local poaching = profile.poachingRisk or 0
    local meadowFactor = profile.meadowCapacityFactor or 1

    if condition < 0.60 or poaching >= 0.30 or wetness >= 0.65 or meadowFactor < 0.80 then
        return "Watch"
    end

    return "Normal"
end

function SheepPastureWelfare:getPercentText(value)
    return string.format("%.0f%%", (value or 0) * 100)
end

function SheepPastureWelfare:getSignedPercentText(value)
    return string.format("%+.2f%%/month", (value or 0) * 100)
end

function SheepPastureWelfare:addManagementLine(lines, label, value)
    table.insert(lines, string.format("%-18s %s", tostring(label or ""), tostring(value or "")))
end

function SheepPastureWelfare:buildManagementScreenData()
    if #self.profileList <= 0 then
        return nil
    end

    local profile = self:getManagementProfile()
    if profile == nil then
        return nil
    end

    profile:refreshDynamicValues(self)

    local meadowText = "Not detected"
    if (profile.meadowFoodCapacity or 0) > 0.01 then
        meadowText = string.format("%.0f / %.0f l", profile.meadowFoodCurrent or 0, profile.meadowFoodCapacity or 0)
    end

    local statusText = tostring(profile.statusText or "Status not calculated"):gsub("^Status:%s*", "")
    local adviceText = self:buildDetailedAdviceText(profile)

    return {
        profile = profile,
        indexText = string.format("%d/%d", self.managementProfileIndex or 1, #self.profileList),
        conditionText = string.format("%.0f%% %s", (profile.currentCondition or 0) * 100, tostring(profile.conditionBand or "")),
        maxText = string.format("%.0f%%", (profile.maxCondition or 0) * 100),
        trendText = string.format("%+.2f%% per month", self:getProfileConditionMonthlyTrend(profile) * 100),
        wetnessText = string.format("%.0f%%", (profile.wetness or 0) * 100),
        wetnessSourceText = tostring(profile.wetnessSource or "unknown"),
        drainageText = string.format("%.0f%%", (profile.drainageLevel or 0) * 100),
        poachingText = string.format("%.0f%% %s", (profile.poachingRisk or 0) * 100, tostring(profile.poachingBand or "")),
        pressureText = string.format("%.0f%%", (profile.overallPressure or profile.pressureScore or 0) * 100),
        stockingText = string.format("%d/%d", profile.numSheep or 0, profile.safeCapacity or profile.capacity or 0),
        grazingStateText = tostring(profile.grazingState or "Unknown"),
        meadowText = meadowText,
        meadowCapText = string.format("%.0f%%", (profile.meadowCapacityFactor or 0) * 100),
        welfareText = string.format("%.0f%% %s", (profile.welfareScore or 0) * 100, tostring(profile.welfareBand or "")),
        severityText = self:getManagementSeverity(profile),
        statusText = statusText,
        adviceText = adviceText
    }
end


function SheepPastureWelfare:roundMoney(value)
    value = tonumber(value) or 0
    return math.floor(value + 0.5)
end

function SheepPastureWelfare:getRepairPastureQuote(profile)
    if profile == nil then
        return {
            available = false,
            cost = 0,
            conditionGain = 0,
            message = "No pasture selected."
        }
    end

    profile:refreshDynamicValues(self)

    local currentCondition = self.clamp(profile.currentCondition or 0.75, 0.0, 1.0)
    local maxCondition = self.clamp(profile.maxCondition or currentCondition, 0.0, 1.0)
    local deficit = math.max(0.0, maxCondition - currentCondition)

    if deficit < 0.015 then
        return {
            available = false,
            cost = 0,
            conditionGain = 0,
            message = "Repair not needed.\nReduce stocking and supplement feed for natural recovery."
        }
    end

    local poaching = self.clamp(profile.poachingRisk or 0.0, 0.0, 1.0)
    local wetness = self.clamp(profile.wetness or 0.0, 0.0, 1.0)
    local capacity = math.max(tonumber(profile.capacity) or 0, 1)

    local conditionGain = self.clamp(0.08 + (deficit * 0.30), 0.04, 0.16)
    conditionGain = math.min(conditionGain, deficit)

    local cost = 250 + (capacity * 8) + (conditionGain * 6500) + (poaching * 600) + (wetness * 250)
    cost = self:roundMoney(cost)

    return {
        available = conditionGain > 0.005,
        cost = cost,
        conditionGain = conditionGain,
        message = string.format("Cost: ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã¢â‚¬Â ÃƒÂ¢Ã¢â€šÂ¬Ã¢â€žÂ¢ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã‚Â ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â‚¬Å¡Ã‚Â¬ÃƒÂ¢Ã¢â‚¬Å¾Ã‚Â¢ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â¢ÃƒÆ’Ã†â€™Ãƒâ€šÃ‚Â¢ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â‚¬Å¡Ã‚Â¬Ãƒâ€¦Ã‚Â¡ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â¬ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã‚Â¦ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â¡ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã¢â‚¬Â ÃƒÂ¢Ã¢â€šÂ¬Ã¢â€žÂ¢ÃƒÆ’Ã†â€™Ãƒâ€šÃ‚Â¢ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â€šÂ¬Ã…Â¡Ãƒâ€šÃ‚Â¬ÃƒÆ’Ã¢â‚¬Â¦Ãƒâ€šÃ‚Â¡ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â‚¬Å¡Ã‚Â¬Ãƒâ€¦Ã‚Â¡ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã…Â¡ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â£%d | Gain: +%.0f%%\nImproves current condition only.", cost, conditionGain * 100)
    }
end

function SheepPastureWelfare:getRepairPastureActionText(profile)
    local quote = self:getRepairPastureQuote(profile)
    if quote == nil or not quote.available then
        return quote ~= nil and quote.message or "Repair unavailable."
    end

    return quote.message
end

function SheepPastureWelfare:getDrainageImprovementQuote(profile)
    if profile == nil then
        return {
            available = false,
            cost = 0,
            drainageGain = 0,
            maxConditionGain = 0,
            message = "No pasture selected."
        }
    end

    profile:refreshDynamicValues(self)

    local drainageLevel = self.clamp(profile.drainageLevel or 0.0, 0.0, 1.0)
    if drainageLevel >= 0.99 then
        return {
            available = false,
            cost = 0,
            drainageGain = 0,
            maxConditionGain = 0,
            message = "Drainage already at its practical limit."
        }
    end

    local capacity = math.max(tonumber(profile.capacity) or 0, 1)
    local wetness = self.clamp(profile.effectiveWetness or profile.wetness or 0.0, 0.0, 1.0)
    local drainage = self.clamp(profile.drainageLevel or 0.0, 0.0, 1.0)
    local poaching = self.clamp(profile.poachingRisk or 0.0, 0.0, 1.0)
    local currentMax = self.clamp(profile.maxCondition or 0.75, 0.0, 1.0)

    local drainageGain = math.min(0.25, 1.0 - drainageLevel)
    local maxConditionGain = math.min(0.04, math.max(0.0, 0.95 - currentMax))

    local cost = 1800 + (capacity * 55) + (drainageGain * 8000) + (wetness * 900) + (poaching * 700)
    cost = self:roundMoney(cost)

    return {
        available = drainageGain > 0.005,
        cost = cost,
        drainageGain = drainageGain,
        maxConditionGain = maxConditionGain,
        message = string.format("Current: %.0f%% | Upgrade: +%.0f%%\nCost: ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã¢â‚¬Â ÃƒÂ¢Ã¢â€šÂ¬Ã¢â€žÂ¢ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã‚Â ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â‚¬Å¡Ã‚Â¬ÃƒÂ¢Ã¢â‚¬Å¾Ã‚Â¢ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â¢ÃƒÆ’Ã†â€™Ãƒâ€šÃ‚Â¢ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â‚¬Å¡Ã‚Â¬Ãƒâ€¦Ã‚Â¡ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â¬ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã‚Â¦ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â¡ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã¢â‚¬Â ÃƒÂ¢Ã¢â€šÂ¬Ã¢â€žÂ¢ÃƒÆ’Ã†â€™Ãƒâ€šÃ‚Â¢ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â€šÂ¬Ã…Â¡Ãƒâ€šÃ‚Â¬ÃƒÆ’Ã¢â‚¬Â¦Ãƒâ€šÃ‚Â¡ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â‚¬Å¡Ã‚Â¬Ãƒâ€¦Ã‚Â¡ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã…Â¡ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â£%d | Permanent resilience.", drainageLevel * 100, drainageGain * 100, cost)
    }
end

function SheepPastureWelfare:getDrainageActionText(profile)
    local quote = self:getDrainageImprovementQuote(profile)
    if quote == nil or not quote.available then
        return quote ~= nil and quote.message or "Drainage unavailable."
    end

    return quote.message
end

function SheepPastureWelfare:chargePastureManagementCost(profile, amount)
    amount = tonumber(amount) or 0
    if amount <= 0 then
        return true
    end

    local farmId = nil
    if profile ~= nil then
        farmId = profile.farmId
    end

    if farmId == nil or farmId == 0 then
        farmId = g_currentMission ~= nil and g_currentMission:getFarmId() or 1
    end

    local moneyType = nil
    if MoneyType ~= nil then
        moneyType = MoneyType.PROPERTY_MAINTENANCE or MoneyType.OTHER or MoneyType.MISC or MoneyType.NEW_VEHICLES
    end

    if g_currentMission ~= nil and g_currentMission.addMoney ~= nil then
        local ok = pcall(function()
            g_currentMission:addMoney(-amount, farmId, moneyType, true, true)
        end)

        if ok then
            return true
        end
    end

    print(string.format("SheepPastureWelfare: Could not charge pasture management cost ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã¢â‚¬Â ÃƒÂ¢Ã¢â€šÂ¬Ã¢â€žÂ¢ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã‚Â ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â‚¬Å¡Ã‚Â¬ÃƒÂ¢Ã¢â‚¬Å¾Ã‚Â¢ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â¢ÃƒÆ’Ã†â€™Ãƒâ€šÃ‚Â¢ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â‚¬Å¡Ã‚Â¬Ãƒâ€¦Ã‚Â¡ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â¬ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã‚Â¦ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â¡ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã¢â‚¬Â ÃƒÂ¢Ã¢â€šÂ¬Ã¢â€žÂ¢ÃƒÆ’Ã†â€™Ãƒâ€šÃ‚Â¢ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â€šÂ¬Ã…Â¡Ãƒâ€šÃ‚Â¬ÃƒÆ’Ã¢â‚¬Â¦Ãƒâ€šÃ‚Â¡ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â‚¬Å¡Ã‚Â¬Ãƒâ€¦Ã‚Â¡ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã…Â¡ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â£%s", tostring(amount)))
    return false
end

function SheepPastureWelfare:applyPastureRepair(profile)
    if profile == nil then
        return false, "No pasture selected."
    end

    local quote = self:getRepairPastureQuote(profile)
    if quote == nil or not quote.available then
        return false, quote ~= nil and quote.message or "Repair unavailable."
    end

    if not self:chargePastureManagementCost(profile, quote.cost) then
        return false, "Repair could not be charged, so no work was carried out."
    end

    local oldCondition = self.clamp(profile.currentCondition or 0.75, 0.0, profile.maxCondition or 1.0)
    local maxCondition = self.clamp(profile.maxCondition or oldCondition, 0.0, 1.0)
    local newCondition = self.clamp(oldCondition + quote.conditionGain, 0.0, maxCondition)

    profile.currentCondition = newCondition
    profile.lastConditionDelta = newCondition - oldCondition
    profile.lastConditionMonthlyRate = 0.0
    profile.conditionChangeReason = "paid pasture repair"
    profile.lastUpdatedDay = self:getCurrentDay()
    profile:refreshDynamicValues(self)

    if self.applyMeadowCapacityCapForProfile ~= nil then
        self:applyMeadowCapacityCapForProfile(profile)
    end

    if self.saveToXMLFile ~= nil and g_currentMission ~= nil then
        self:saveToXMLFile(g_currentMission.missionInfo)
    end

    local message = string.format("Repair completed for ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã¢â‚¬Â ÃƒÂ¢Ã¢â€šÂ¬Ã¢â€žÂ¢ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã‚Â ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â‚¬Å¡Ã‚Â¬ÃƒÂ¢Ã¢â‚¬Å¾Ã‚Â¢ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â¢ÃƒÆ’Ã†â€™Ãƒâ€šÃ‚Â¢ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â‚¬Å¡Ã‚Â¬Ãƒâ€¦Ã‚Â¡ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â¬ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã‚Â¦ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â¡ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã¢â‚¬Â ÃƒÂ¢Ã¢â€šÂ¬Ã¢â€žÂ¢ÃƒÆ’Ã†â€™Ãƒâ€šÃ‚Â¢ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â€šÂ¬Ã…Â¡Ãƒâ€šÃ‚Â¬ÃƒÆ’Ã¢â‚¬Â¦Ãƒâ€šÃ‚Â¡ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â‚¬Å¡Ã‚Â¬Ãƒâ€¦Ã‚Â¡ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã…Â¡ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â£%d. Condition %.0f%% to %.0f%%.\nKeep stocking pressure and wetness under control.", quote.cost, oldCondition * 100, newCondition * 100)
    print("SheepPastureWelfare: " .. message)
    return true, message
end

function SheepPastureWelfare:applyDrainageImprovement(profile)
    if profile == nil then
        return false, "No pasture selected."
    end

    local quote = self:getDrainageImprovementQuote(profile)
    if quote == nil or not quote.available then
        return false, quote ~= nil and quote.message or "Drainage unavailable."
    end

    if not self:chargePastureManagementCost(profile, quote.cost) then
        return false, "Drainage work could not be charged, so no work was carried out."
    end

    local oldDrainage = self.clamp(profile.drainageLevel or 0.0, 0.0, 1.0)
    local oldMax = self.clamp(profile.maxCondition or 0.75, 0.0, 1.0)
    local newDrainage = self.clamp(oldDrainage + quote.drainageGain, 0.0, 1.0)
    local newMax = self.clamp(oldMax + (quote.maxConditionGain or 0.0), 0.0, 0.95)

    profile.drainageLevel = newDrainage
    profile.maxCondition = newMax
    profile.lastDrainageCost = quote.cost
    profile.lastDrainageGain = quote.drainageGain
    profile.lastDrainageMaxGain = newMax - oldMax
    profile.conditionChangeReason = "paid drainage improvement"
    profile.lastUpdatedDay = self:getCurrentDay()
    profile:refreshDynamicValues(self)

    if self.applyMeadowCapacityCapForProfile ~= nil then
        self:applyMeadowCapacityCapForProfile(profile)
    end

    if self.saveToXMLFile ~= nil and g_currentMission ~= nil then
        self:saveToXMLFile(g_currentMission.missionInfo)
    end

    local message = string.format("Drainage improved for ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã¢â‚¬Â ÃƒÂ¢Ã¢â€šÂ¬Ã¢â€žÂ¢ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã‚Â ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â‚¬Å¡Ã‚Â¬ÃƒÂ¢Ã¢â‚¬Å¾Ã‚Â¢ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â¢ÃƒÆ’Ã†â€™Ãƒâ€šÃ‚Â¢ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â‚¬Å¡Ã‚Â¬Ãƒâ€¦Ã‚Â¡ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â¬ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã‚Â¦ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â¡ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã¢â‚¬Â ÃƒÂ¢Ã¢â€šÂ¬Ã¢â€žÂ¢ÃƒÆ’Ã†â€™Ãƒâ€šÃ‚Â¢ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â€šÂ¬Ã…Â¡Ãƒâ€šÃ‚Â¬ÃƒÆ’Ã¢â‚¬Â¦Ãƒâ€šÃ‚Â¡ÃƒÆ’Ã†â€™Ãƒâ€ Ã¢â‚¬â„¢ÃƒÆ’Ã‚Â¢ÃƒÂ¢Ã¢â‚¬Å¡Ã‚Â¬Ãƒâ€¦Ã‚Â¡ÃƒÆ’Ã†â€™ÃƒÂ¢Ã¢â€šÂ¬Ã…Â¡ÃƒÆ’Ã¢â‚¬Å¡Ãƒâ€šÃ‚Â£%d. Drainage %.0f%% to %.0f%%.\nWetness and poaching pressure will be reduced over time.", quote.cost, oldDrainage * 100, newDrainage * 100)
    print("SheepPastureWelfare: " .. message)
    return true, message
end

function SheepPastureWelfare:buildDetailedAdviceText(profile)
    if profile == nil then
        return "No pasture selected."
    end

    local condition = profile.currentCondition or 1
    local maxCondition = profile.maxCondition or condition
    local wetness = profile.wetness or 0
    local poaching = profile.poachingRisk or 0
    local pressure = profile.pressureScore or 0
    local meadowFactor = profile.meadowCapacityFactor or 1
    local drainage = profile.drainageLevel or 0
    local trend = self:getProfileConditionMonthlyTrend(profile)
    local sheep = profile.numSheep or 0
    local capacity = profile.capacity or 0

    if sheep <= 0 then
        return "This pasture is currently resting. With no animals present, condition should recover naturally unless wet ground persists. Watch wetness and meadow recovery before restocking."
    end

    if self:getSupplementaryFoodTotal(profile.placeable) > 0.01 and meadowFactor < 0.95 then
        return "Supplementary feed is available and will be used before meadow where possible. This helps protect grazing while the pasture recovers. Keep stocking pressure sensible and watch wetness so poaching does not continue."
    end

    if wetness >= 0.85 and poaching >= 0.45 and pressure >= 0.65 then
        return "This pasture is saturated and under heavy ground pressure. Condition and meadow availability may fall quickly. Move some animals, provide supplementary feed, or rest the pasture until the ground dries. Repair work will help current damage, but drainage improvement is the long-term fix if this repeats."
    end

    if poaching >= 0.45 then
        return "Poaching is now high enough to damage pasture quality. Reduce grazing pressure where possible. Short-term repair can recover current condition, but it will not solve repeated wet-ground damage on its own."
    end

    if wetness >= 0.70 then
        return "The pasture is very wet. Avoid pushing stocking levels too hard while it dries, especially in colder months. Watch poaching and meadow cap over the next few days."
    end

    if meadowFactor < 0.75 then
        return "Meadow availability is restricted by pasture condition. The pen may still show grass visually, but grazing value is reduced. Provide supplementary hay or grass, reduce stocking pressure, or rest the pasture."
    end

    if condition < 0.55 then
        return "Pasture condition is poor. Repair can help recover current condition, while resting will reduce further pressure. Improve drainage if wetness is regularly driving the decline."
    end

    if trend < -0.005 then
        return "Condition is falling. Keep an eye on stocking pressure, wetness and poaching. Acting early is cheaper than waiting until the pasture needs major repair."
    end

    if maxCondition < 0.75 then
        return "The pasture is usable but its long-term ceiling is limited. Improvements such as drainage and shelter can make it more resilient over time."
    end

    if drainage > 0.0 then
        return "This pasture is currently manageable. Drainage improvement is reducing wetness pressure, but stocking and prolonged rain can still cause poaching."
    end

    return "This pasture is currently manageable. Keep watching wetness and stocking pressure, especially during prolonged rain or when the flock is near capacity."
end

function SheepPastureWelfare:drawManagementHeading(text, x, y, size)
    if setTextBold ~= nil then
        setTextBold(true)
    end
    renderText(x, y, size, tostring(text or ""))
    if setTextBold ~= nil then
        setTextBold(false)
    end
end

function SheepPastureWelfare:drawManagementRow(label, value, x, y, labelSize, valueX)
    renderText(x, y, labelSize, tostring(label or ""))
    if setTextBold ~= nil then
        setTextBold(true)
    end
    renderText(valueX, y, labelSize, tostring(value or ""))
    if setTextBold ~= nil then
        setTextBold(false)
    end
end

function SheepPastureWelfare:drawWrappedManagementText(text, x, y, size, maxChars, maxLines, lineHeight)
    local raw = tostring(text or "")
    local lines = {}
    local current = ""

    for word in raw:gmatch("%S+") do
        if current == "" then
            current = word
        elseif string.len(current) + string.len(word) + 1 <= maxChars then
            current = current .. " " .. word
        else
            table.insert(lines, current)
            current = word
        end
    end

    if current ~= "" then
        table.insert(lines, current)
    end

    local count = math.min(#lines, maxLines or #lines)
    for i = 1, count do
        renderText(x, y - ((i - 1) * lineHeight), size, lines[i])
    end

    return y - (count * lineHeight)
end

function SheepPastureWelfare:drawManagementActionBox(x, y, w, h, title, body)
    if drawFilledRect ~= nil then
        drawFilledRect(x, y - h, w, h, 0, 0, 0, 0.45)
    end

    self:drawManagementHeading(title, x + 0.008, y - 0.026, 0.012)
    self:drawWrappedManagementText(body, x + 0.008, y - 0.050, 0.009, 32, 4, 0.014)
end

function SheepPastureWelfare:drawManagementPastureList(x, y, w, data)
    self:drawManagementHeading("Pastures", x, y, 0.014)

    if #self.profileList <= 0 then
        renderText(x, y - 0.030, 0.011, "No supported owned pastures detected")
        return
    end

    local rowY = y - 0.034
    local maxRows = math.min(#self.profileList, 8)

    for i = 1, maxRows do
        local profile = self.profileList[i]
        if profile ~= nil then
            profile:refreshDynamicValues(self)
            local selected = i == (self.managementProfileIndex or 1)
            local prefix = selected and "> " or "  "
            local warning = self:getInfoPanelNeedsWarning(profile) and " !" or ""
            local text = string.format("%s%s%s", prefix, tostring(profile.name or "Sheep Pasture"), warning)
            local value = string.format("%.0f%%  %d/%d", (profile.currentCondition or 0) * 100, profile.numSheep or 0, profile.capacity or 0)

            if selected and drawFilledRect ~= nil then
                drawFilledRect(x - 0.006, rowY - 0.006, w, 0.024, 0.25, 0.45, 0.0, 0.45)
            end

            renderText(x, rowY, 0.0105, text)
            renderText(x + 0.015, rowY - 0.016, 0.0095, value)
            rowY = rowY - 0.040
        end
    end

    if #self.profileList > maxRows then
        renderText(x, rowY, 0.0095, "More pastures: use spwNextManagementPasture")
    end
end

function SheepPastureWelfare:drawManagementScreen()
    if renderText == nil then
        return
    end

    local data = self:buildManagementScreenData()

    if drawFilledRect ~= nil then
        drawFilledRect(0.145, 0.080, 0.710, 0.835, 0, 0, 0, 0.82)
        drawFilledRect(0.165, 0.120, 0.170, 0.740, 0, 0, 0, 0.35)
        drawFilledRect(0.355, 0.120, 0.245, 0.740, 0, 0, 0, 0.28)
        drawFilledRect(0.620, 0.120, 0.215, 0.740, 0, 0, 0, 0.28)
    end

    self:drawManagementHeading("Pasture Management", 0.170, 0.885, 0.020)

    if data == nil then
        renderText(0.170, 0.835, 0.012, "No supported owned pastures detected. Use spwScan after buying or placing a supported pasture.")
        return
    end

    local profile = data.profile
    renderText(0.170, 0.858, 0.012, string.format("%s  (%s)", tostring(profile.name or "Sheep Pasture"), data.indexText))

    self:drawManagementPastureList(0.180, 0.815, 0.140, data)

    local x = 0.375
    local y = 0.815
    local row = 0.025
    local labelSize = 0.011
    local valueX = 0.500

    self:drawManagementHeading("Summary", x, y, 0.014)
    y = y - 0.035
    self:drawManagementRow("Overall", data.severityText, x, y, labelSize, valueX)
    y = y - row
    self:drawManagementRow("Condition", data.conditionText, x, y, labelSize, valueX)
    y = y - row
    self:drawManagementRow("Maximum", data.maxText, x, y, labelSize, valueX)
    y = y - row
    self:drawManagementRow("Trend", data.trendText, x, y, labelSize, valueX)
    y = y - row * 1.4

    self:drawManagementHeading("Ground and grazing", x, y, 0.014)
    y = y - 0.035
    self:drawManagementRow("Wetness", data.wetnessText, x, y, labelSize, valueX)
    y = y - row
    self:drawManagementRow("Source", data.wetnessSourceText, x, y, labelSize, valueX)
    y = y - row
    self:drawManagementRow("Poaching", data.poachingText, x, y, labelSize, valueX)
    y = y - row
    self:drawManagementRow("Pressure", data.pressureText, x, y, labelSize, valueX)
    y = y - row
    self:drawManagementRow("Stocking", data.stockingText, x, y, labelSize, valueX)
    y = y - row
    self:drawManagementRow("Grazing", data.grazingStateText, x, y, labelSize, valueX)
    y = y - row * 1.4

    self:drawManagementHeading("Feed and welfare", x, y, 0.014)
    y = y - 0.035
    self:drawManagementRow("Meadow", data.meadowText, x, y, labelSize, valueX)
    y = y - row
    self:drawManagementRow("Meadow cap", data.meadowCapText, x, y, labelSize, valueX)
    y = y - row
    self:drawManagementRow("Welfare", data.welfareText, x, y, labelSize, valueX)

    local ax = 0.640
    local ay = 0.815
    self:drawManagementHeading("Advice", ax, ay, 0.014)
    renderText(ax, ay - 0.032, 0.011, data.statusText)
    local nextY = self:drawWrappedManagementText(data.adviceText, ax, ay - 0.065, 0.0105, 49, 11, 0.017)

    self:drawManagementHeading("Planned actions", ax, nextY - 0.010, 0.014)
    local boxY = nextY - 0.040
    self:drawManagementActionBox(ax, boxY, 0.190, 0.090, "Rest pasture", "Stop grazing pressure and allow natural recovery. No cost. May require supplementary feed or moving animals.")
    self:drawManagementActionBox(ax, boxY - 0.105, 0.190, 0.090, "Repair pasture", "Paid short-term repair to improve current condition and reduce visible damage pressure.")
    self:drawManagementActionBox(ax, boxY - 0.210, 0.190, 0.090, "Improve drainage", "Larger investment to reduce future wetness and poaching risk. Long-term resilience improvement.")

    renderText(0.170, 0.105, 0.010, "Preview screen only: action buttons are not active yet. ESC/back closes the normal menu; use spwCloseManagement if needed.")
end

function SheepPastureWelfare:consoleCommandSetInfoLayer(mode)
    mode = tostring(mode or "")

    if mode == "on" or mode == "true" or mode == "1" then
        self.infoLayerEnabled = true
    elseif mode == "off" or mode == "false" or mode == "0" then
        self.infoLayerEnabled = false
    else
        return "Usage: spwSetInfoLayer on|off"
    end

    return "SheepPastureWelfare: automatic info layer set to " .. tostring(self.infoLayerEnabled == true)
end

function SheepPastureWelfare:consoleCommandSetInfoLayerRadius(radius)
    local radiusNumber = tonumber(radius)

    if radiusNumber == nil then
        return "Usage: spwSetInfoLayerRadius metres"
    end

    self.infoLayerRadius = self.clamp(radiusNumber, 5.0, 150.0)
    return string.format("SheepPastureWelfare: automatic info layer radius set to %.0fm", self.infoLayerRadius or 0)
end


function SheepPastureWelfare:consoleCommandSetInfoLayerOverlay(mode)
    mode = tostring(mode or "")

    if mode == "on" or mode == "true" or mode == "1" then
        self.infoLayerOverlayFallbackEnabled = true
    elseif mode == "off" or mode == "false" or mode == "0" then
        self.infoLayerOverlayFallbackEnabled = false
    else
        return "Usage: spwSetInfoLayerOverlay on|off"
    end

    return "SheepPastureWelfare: info-layer fallback overlay set to " .. tostring(self.infoLayerOverlayFallbackEnabled == true)
end

function SheepPastureWelfare:consoleCommandDebugInfoLayerTarget()
    local profile, distance, source = self:getActiveInfoLayerProfile()

    if profile == nil then
        print("SheepPastureWelfare: Info-layer target: none")
        return "SheepPastureWelfare: Info-layer target: none"
    end

    local text = string.format(
        "SheepPastureWelfare: Info-layer target: %s distance=%.1fm source=%s radius=%.1fm overlay=%s",
        tostring(profile.name or "Sheep Pasture"),
        distance or -1,
        tostring(source or "unknown"),
        self.infoLayerRadius or 0,
        tostring(self.infoLayerOverlayFallbackEnabled == true)
    )

    print(text)
    return text
end

function SheepPastureWelfare:updateInfoLayerBox()
    if self.infoLayerEnabled ~= true then
        return
    end

    if self.missionStarted ~= true then
        return
    end

    local profile, distance = self:getActiveInfoLayerProfile()
    self.infoLayerActiveProfile = profile
    self.infoLayerActiveDistance = distance

    if profile == nil then
        return
    end

    local box = self:getInfoLayerBox()
    if box == nil then
        return
    end

    if box.clear ~= nil then
        box:clear()
    end

    if box.setTitle ~= nil then
        box:setTitle("Sheep Pasture Welfare")
    end

    local meadowCurrent = profile.meadowFoodCurrent or 0
    local meadowCapacity = profile.meadowFoodCapacity or 0
    local meadowAllowed = profile.meadowAllowedFood or 0
    local meadowFactor = profile.meadowCapacityFactor or 1.0
    local meadowText = "not detected"

    if meadowCapacity > 0.01 then
        meadowText = string.format("%.0f/%.0fl cap %.0f%%", meadowCurrent, meadowCapacity, meadowFactor * 100)
    end

    local statusText = tostring(profile.statusText or "Status not calculated")
    statusText = statusText:gsub("^Status:%s*", "")
    local adviceText = tostring(profile.adviceText or "Advice not calculated")
    adviceText = adviceText:gsub("^Advice:%s*", "")

    local isConditionWarning = (profile.currentCondition or 1) < 0.55 or self:getProfileConditionMonthlyTrend(profile) < -0.006
    local isPoachingWarning = (profile.poachingRisk or 0) >= 0.45
    local isMeadowWarning = meadowCapacity > 0.01 and meadowAllowed < (meadowCapacity * 0.75)

    box:addLine("Pasture", tostring(profile.name or "Sheep Pasture"), false)
    box:addLine("Sheep", string.format("%d/%d safe", profile.numSheep or 0, profile.safeCapacity or profile.capacity or 0), false)
    box:addLine("Condition", string.format("%.0f%% %s", (profile.currentCondition or 0) * 100, tostring(profile.conditionBand or "")), isConditionWarning)
    box:addLine("Wetness", string.format("%.0f%%", (profile.wetness or 0) * 100), false)
    box:addLine("Poaching", string.format("%.0f%% %s", (profile.poachingRisk or 0) * 100, tostring(profile.poachingBand or "")), isPoachingWarning)
    box:addLine("Meadow", meadowText, isMeadowWarning)
    box:addLine("Status", statusText, isConditionWarning or isPoachingWarning or isMeadowWarning)
    box:addLine("Advice", adviceText, isConditionWarning or isPoachingWarning or isMeadowWarning)

    if box.showNextFrame ~= nil then
        box:showNextFrame()
    end
end

function SheepPastureWelfare:getInfoLayerBox()
    if self.infoLayerBox ~= nil then
        return self.infoLayerBox
    end

    if g_currentMission == nil or g_currentMission.hud == nil or g_currentMission.hud.infoDisplay == nil then
        return nil
    end

    if InfoDisplayKeyValueBox == nil then
        return nil
    end

    if g_currentMission.hud.infoDisplay.createBox == nil then
        return nil
    end

    self.infoLayerBox = g_currentMission.hud.infoDisplay:createBox(InfoDisplayKeyValueBox)
    return self.infoLayerBox
end




function SheepPastureWelfare:registerPastureManagementGui()
    if self.pastureManagementGuiRegistered == true then
        return true
    end

    if SheepPastureWelfarePastureManagementScreen ~= nil and SheepPastureWelfarePastureManagementScreen.register ~= nil then
        self.pastureManagementGuiRegistered = SheepPastureWelfarePastureManagementScreen.register()
        return self.pastureManagementGuiRegistered == true
    end

    print("SheepPastureWelfare: Pasture Management GUI not registered; screen class unavailable")
    return false
end

function SheepPastureWelfare:registerInGameMenuCloseHook()
    if self.inGameMenuCloseHookInstalled == true then
        return
    end

    if InGameMenu == nil or InGameMenu.onClose == nil then
        return
    end

    local originalOnClose = InGameMenu.onClose

    InGameMenu.onClose = function(menu, ...)
        if SheepPastureWelfare ~= nil then
            SheepPastureWelfare.managementScreenVisible = false
        end

        return originalOnClose(menu, ...)
    end

    self.inGameMenuCloseHookInstalled = true
    print("SheepPastureWelfare: InGameMenu close hook installed")
end

function SheepPastureWelfare:registerAnimalsMenuButtonHook()
    if self.animalsMenuButtonHookInstalled == true then
        return
    end

    if InGameMenuAnimalsFrame == nil or InGameMenuAnimalsFrame.updateMenuButtons == nil then
        print("SheepPastureWelfare: Animals menu Manage Pasture button hook not installed; InGameMenuAnimalsFrame unavailable")
        return
    end

    local originalUpdateMenuButtons = InGameMenuAnimalsFrame.updateMenuButtons

    InGameMenuAnimalsFrame.updateMenuButtons = function(frame, ...)
        originalUpdateMenuButtons(frame, ...)

        if SheepPastureWelfare ~= nil then
            SheepPastureWelfare:appendManagePastureButton(frame)
        end
    end

    self.animalsMenuButtonHookInstalled = true
    print("SheepPastureWelfare: Animals menu Manage Pasture button hook installed")
end

function SheepPastureWelfare:appendManagePastureButton(frame)
    if self.animalsMenuIntegrationEnabled ~= true or frame == nil or frame.menuButtonInfo == nil then
        return
    end

    local husbandry = frame.selectedHusbandry
    if husbandry == nil then
        return
    end

    local profile = self:getProfileForPlaceable(husbandry)
    if profile == nil then
        return
    end

    for _, buttonInfo in ipairs(frame.menuButtonInfo) do
        if buttonInfo ~= nil and buttonInfo.spwManagePastureButton == true then
            return
        end
    end

    local buttonInfo = {
        inputAction = InputAction.MENU_EXTRA_2,
        text = "Manage Pasture",
        callback = function()
            if SheepPastureWelfare ~= nil then
                SheepPastureWelfare:onAnimalsMenuManagePasture(frame)
            end
        end,
        profile = "buttonOk",
        spwManagePastureButton = true
    }

    table.insert(frame.menuButtonInfo, buttonInfo)

    if frame.setMenuButtonInfoDirty ~= nil then
        frame:setMenuButtonInfoDirty()
    end
end

function SheepPastureWelfare:onAnimalsMenuManagePasture(frame)
    local husbandry = frame ~= nil and frame.selectedHusbandry or nil
    local profile = self:getProfileForPlaceable(husbandry)

    if profile == nil then
        print("SheepPastureWelfare: Manage Pasture clicked, but no pasture profile was found for the selected husbandry")
        return
    end

    for index, pastureProfile in ipairs(self.profileList) do
        if pastureProfile == profile then
            self.managementProfileIndex = index
            break
        end
    end

    profile:refreshDynamicValues(self)

    local opened = false

    if SheepPastureWelfarePastureManagementScreen ~= nil and SheepPastureWelfarePastureManagementScreen.show ~= nil then
        opened = SheepPastureWelfarePastureManagementScreen.show(profile) == true
    end

    if opened then
        print(string.format("SheepPastureWelfare: Manage Pasture screen opened for %s", tostring(profile.name or "Sheep Pasture")))
    else
        -- Fallback only: this should not be used in normal testing now that the XML screen is registered.
        local text = self:buildManagementDialogText(profile)
        if InfoDialog ~= nil and InfoDialog.show ~= nil then
            InfoDialog.show(text)
        else
            self.managementScreenVisible = true
        end
        print(string.format("SheepPastureWelfare: Manage Pasture screen unavailable; fallback opened for %s", tostring(profile.name or "Sheep Pasture")))
    end
end

function SheepPastureWelfare:buildManagementDialogText(profile)
    if profile == nil then
        return "No pasture selected."
    end

    local conditionText = string.format("%.0f%% %s", (profile.currentCondition or 0) * 100, tostring(profile.conditionBand or ""))
    local maxText = string.format("%.0f%%", (profile.maxCondition or 0) * 100)
    local surfaceText, rootText = self:getPastureMoistureText(profile)
    local poachingText = string.format("%.0f%% %s", (profile.poachingRisk or 0) * 100, tostring(profile.poachingBand or ""))
    local pressureText = string.format("%.0f%%", (profile.overallPressure or profile.pressureScore or 0) * 100)
    local stockingText = string.format("%d/%d safe (%d base, %s)", profile.numSheep or 0, profile.safeCapacity or profile.capacity or 0, profile.capacity or 0, tostring(profile.grazingState or "Unknown"))
    local trendText = string.format("%+.2f%% per month", self:getProfileConditionMonthlyTrend(profile) * 100)
    local welfareText = profile.alpacaDemandAvailable == false and "Unavailable: native alpaca feed demand" or string.format("%.0f%% %s", (profile.welfareScore or 0) * 100, tostring(profile.welfareBand or ""))
    local meadowText = "not detected"

    if (profile.meadowFoodCapacity or 0) > 0.01 then
        meadowText = string.format("%.0f / %.0f l", profile.meadowFoodCurrent or 0, profile.meadowFoodCapacity or 0)
    end

    local meadowCapText = string.format("%.0f%%", (profile.meadowCapacityFactor or 0) * 100)
    local statusText = tostring(profile.statusText or "Status not calculated"):gsub("^Status:%s*", "")
    local adviceText = tostring(profile.adviceText or "Advice not calculated"):gsub("^Advice:%s*", "")

    return table.concat({
        string.format("%s", tostring(profile.name or "Sheep Pasture")),
        "",
        "Condition",
        "Current: " .. conditionText,
        "Maximum: " .. maxText,
        "Trend: " .. trendText,
        "",
        "Ground and grazing",
        surfaceText,
        rootText,
        "Poaching: " .. poachingText,
        "Pressure: " .. pressureText,
        "Stocking: " .. stockingText,
        "",
        "Feed availability",
        "Meadow: " .. meadowText,
        "Meadow cap: " .. meadowCapText,
        "",
        "Welfare",
        "Score: " .. welfareText,
        "",
        "Status: " .. statusText,
        "Advice: " .. adviceText,
        "",
        "Management actions will be added in a later build."
    }, "\n")
end



function SheepPastureWelfare:patchPlaceableAnimalsMenuInfo(placeable)
    if placeable == nil then
        return false
    end

    if placeable.spwAnimalsMenuPatched == true then
        return true
    end

    local didPatch = false

    if placeable.getConditionInfos ~= nil then
        local originalGetConditionInfos = placeable.getConditionInfos

        placeable.getConditionInfos = function(targetPlaceable, ...)
            local infos = originalGetConditionInfos(targetPlaceable, ...)

            if SheepPastureWelfare ~= nil then
                SheepPastureWelfare:appendAnimalsMenuConditionInfos(targetPlaceable, infos)
            end

            return infos
        end

        didPatch = true
    end

    -- Food details can be added later through getFoodInfos if we need a separate
    -- pasture management section. For now, the base-game meadow row already reflects
    -- the capped meadow value, so condition/wetness/poaching are the useful extras.

    if didPatch then
        placeable.spwAnimalsMenuPatched = true
        print(string.format(
            "SheepPastureWelfare: patched Giants Animals menu infos for %s",
            tostring(PastureProfile.getPlaceableName(placeable))
        ))
    end

    return didPatch
end

function SheepPastureWelfare:patchPlaceableSupplementaryFeedPriority(placeable)
    if placeable == nil then
        return false
    end

    if placeable.spwSupplementaryFeedPriorityPatched == true then
        return true
    end

    if placeable.removeFood == nil then
        print("SheepPastureWelfare: supplementary feed priority hook not installed; placeable.removeFood is nil")
        return false
    end

    local originalRemoveFood = placeable.removeFood

    placeable.removeFood = function(targetPlaceable, absDeltaFillLevel, fillTypeIndex)
        if SheepPastureWelfare ~= nil then
            return SheepPastureWelfare:removeFoodWithSupplementaryPriority(targetPlaceable, originalRemoveFood, absDeltaFillLevel, fillTypeIndex)
        end

        return originalRemoveFood(targetPlaceable, absDeltaFillLevel, fillTypeIndex)
    end

    placeable.spwSupplementaryFeedPriorityPatched = true
    print(string.format(
        "SheepPastureWelfare: patched supplementary feed priority for %s",
        tostring(PastureProfile.getPlaceableName(placeable))
    ))

    return true
end

function SheepPastureWelfare:removeFoodWithSupplementaryPriority(placeable, originalRemoveFood, absDeltaFillLevel, fillTypeIndex)
    if placeable == nil or originalRemoveFood == nil then
        return 0
    end

    local amount = tonumber(absDeltaFillLevel) or 0
    if amount <= 0 then
        return originalRemoveFood(placeable, absDeltaFillLevel, fillTypeIndex)
    end

    local profile = self:getProfileForPlaceable(placeable)
    if profile == nil or self.supplementaryFeedPriorityEnabled ~= true then
        return originalRemoveFood(placeable, absDeltaFillLevel, fillTypeIndex)
    end

    local troughTotal = self:getSupplementaryFoodTotal(placeable)
    if troughTotal <= 0.01 then
        return originalRemoveFood(placeable, absDeltaFillLevel, fillTypeIndex)
    end

    local consumedFromTrough = self:consumeSupplementaryFoodFirst(placeable, amount, fillTypeIndex)
    local remaining = amount - consumedFromTrough

    if remaining <= 0.01 then
        self:updateSupplementaryFeedDebug(profile)
        return consumedFromTrough
    end

    local consumedRemainder = originalRemoveFood(placeable, remaining, fillTypeIndex) or 0
    self:updateSupplementaryFeedDebug(profile)
    return consumedFromTrough + consumedRemainder
end

function SheepPastureWelfare:getSupplementaryFoodTotal(placeable)
    if placeable == nil or placeable.spec_husbandryFood == nil or placeable.spec_husbandryFood.fillLevels == nil then
        return 0
    end

    local total = 0
    for _, fillLevel in pairs(placeable.spec_husbandryFood.fillLevels) do
        total = total + (fillLevel or 0)
    end

    return total
end

function SheepPastureWelfare:consumeSupplementaryFoodFirst(placeable, amount, requestedFillTypeIndex)
    if placeable == nil or amount == nil or amount <= 0 then
        return 0
    end

    local foodSpec = placeable.spec_husbandryFood
    if foodSpec == nil or foodSpec.fillLevels == nil then
        return 0
    end

    local consumed = 0

    local function consumeFillType(fillTypeIndex, wantedAmount)
        if fillTypeIndex == nil or wantedAmount <= 0 then
            return 0
        end

        local current = foodSpec.fillLevels[fillTypeIndex]
        if current == nil or current <= 0 then
            return 0
        end

        local delta = math.min(current, wantedAmount)

        if PlaceableHusbandryFood ~= nil and PlaceableHusbandryFood.removeFood ~= nil then
            delta = PlaceableHusbandryFood.removeFood(placeable, delta, fillTypeIndex) or 0
        else
            foodSpec.fillLevels[fillTypeIndex] = current - delta

            if placeable.isServer and placeable.raiseDirtyFlags ~= nil and foodSpec.dirtyFlagFillLevel ~= nil then
                placeable:raiseDirtyFlags(foodSpec.dirtyFlagFillLevel)
            end

            if placeable.updateFillPlanes ~= nil then
                placeable:updateFillPlanes(fillTypeIndex)
            end

            if placeable.updateFoodPlaces ~= nil then
                placeable:updateFoodPlaces()
            end
        end

        return delta
    end

    consumed = consumed + consumeFillType(requestedFillTypeIndex, amount)

    if consumed >= amount then
        return consumed
    end

    -- GIANTS has already allocated this feeding tick by fill type. Consuming
    -- another type here can steal feed from its later planned withdrawal and
    -- give RLRM a full feeding factor for food that was never removed.
    -- Matching trough feed still takes priority over matching meadow forage.
    return consumed
end

function SheepPastureWelfare:updateSupplementaryFeedDebug(profile)
    if profile == nil then
        return
    end

    local total = self:getSupplementaryFoodTotal(profile.placeable)
    profile.supplementaryFoodCurrent = total
    profile.supplementaryFeedProtectingMeadow = total > 0.01
end

function SheepPastureWelfare:appendAnimalsMenuConditionInfos(placeable, infos)
    if self.animalsMenuIntegrationEnabled ~= true or placeable == nil or infos == nil then
        return
    end

    -- Keep duplicate-prevention metadata on a normal row rather than on the
    -- condition-info array itself. Red Tape iterates this array with pairs(),
    -- so a boolean array property would otherwise be treated as a condition row.
    for _, info in ipairs(infos) do
        if type(info) == "table" and info.spwPastureWelfareAdded == true then
            return
        end
    end

    local profile = self:getProfileForPlaceable(placeable)
    if profile == nil then
        return
    end

    profile:refreshDynamicValues(self)

    local condition = profile.currentCondition or 0
    local wetness = profile.wetness or 0
    local poaching = profile.poachingRisk or 0
    local trend = self:getProfileConditionMonthlyTrend(profile)
    local meadowFactor = profile.meadowCapacityFactor or 1
    local welfare = profile.welfareScore or 1

    local conditionText = string.format("%.0f%% %s", condition * 100, tostring(profile.conditionBand or ""))
    local wetnessText = string.format("%.0f%%", wetness * 100)
    local poachingText = string.format("%.0f%% %s", poaching * 100, tostring(profile.poachingBand or ""))
    local welfareText = profile.alpacaDemandAvailable == false and "Unavailable: native alpaca feed demand" or string.format("%.0f%% %s", welfare * 100, tostring(profile.welfareBand or ""))
    local trendText = string.format("%+.2f%%/month", trend * 100)
    local meadowCapText = string.format("%.0f%%", meadowFactor * 100)

    table.insert(infos, {
        title = "Pasture condition",
        value = condition,
        valueText = conditionText,
        ratio = condition,
        invertedBar = true,
        spwPastureWelfareAdded = true
    })

    table.insert(infos, {
        title = "Pasture wetness",
        value = wetness,
        valueText = wetnessText,
        ratio = wetness,
        invertedBar = false
    })

    if profile.shelterDataAvailable == true and ((profile.numSheep or 0) > 0 or profile.naturalShelterAvailable == true) then
        local shelter = self.clamp(profile.shelterScore or 0, 0, 1)
        table.insert(infos, {
            title = "Shelter",
            value = shelter,
            valueText = string.format("%.0f%% %s", shelter * 100, self:getShelterBand(shelter)),
            ratio = shelter,
            invertedBar = true
        })
    end

    table.insert(infos, {
        title = "Poaching risk",
        value = poaching,
        valueText = poachingText,
        ratio = poaching,
        invertedBar = false
    })

    -- Only add these extra rows when they help explain a warning. This keeps the
    -- Animals screen useful without turning it into the future full management page.
    if self:getInfoPanelNeedsWarning(profile) then
        table.insert(infos, {
            title = "Pasture welfare",
            value = welfare,
            valueText = welfareText,
            ratio = welfare,
            invertedBar = true
        })

        table.insert(infos, {
            title = "Condition trend",
            value = math.min(1, math.abs(trend) * 50),
            valueText = trendText,
            ratio = math.min(1, math.abs(trend) * 50),
            invertedBar = false
        })

        if meadowFactor < 0.80 then
            table.insert(infos, {
                title = "Meadow cap",
                value = meadowFactor,
                valueText = meadowCapText,
                ratio = meadowFactor,
                invertedBar = true
            })
        end
    end

end

function SheepPastureWelfare:registerInfoTriggerHook()
    if self.infoTriggerHookInstalled == true then
        return
    end

    -- Giants' PlaceableInfoTrigger:onDraw() calls self:updateInfo(spec.info).
    -- The actual husbandry rows are added by the placeable instance's
    -- specialization-composed updateInfo(infoTable) method. Base placeable
    -- types are already registered before this mod loads, so patching global
    -- specialization functions after the fact is unreliable. Instead, v0.8.5
    -- patches only the detected sheep pasture instances as they are assigned.
    self.infoTriggerHookInstalled = true
    print("SheepPastureWelfare: Giants infoTrigger integration using per-pasture updateInfo instance patch")
end

function SheepPastureWelfare:patchPlaceableInfoUpdate(placeable)
    if placeable == nil then
        return false
    end

    if placeable.spwInfoUpdatePatched == true then
        return true
    end

    if placeable.updateInfo == nil then
        print("SheepPastureWelfare: Could not patch pasture info panel; placeable.updateInfo is nil")
        return false
    end

    local originalUpdateInfo = placeable.updateInfo

    placeable.updateInfo = function(targetPlaceable, infoTable)
        originalUpdateInfo(targetPlaceable, infoTable)

        if SheepPastureWelfare ~= nil then
            SheepPastureWelfare:appendInfoTriggerLines(targetPlaceable, infoTable)
        end
    end

    placeable.spwInfoUpdatePatched = true
    print(string.format(
        "SheepPastureWelfare: patched Giants updateInfo for %s",
        tostring(PastureProfile.getPlaceableName(placeable))
    ))

    return true
end

function SheepPastureWelfare:appendInfoTriggerLines(placeable, infoTable)
    if self.infoLayerEnabled ~= true or placeable == nil or infoTable == nil then
        return
    end

    local profile = self:getProfileForPlaceable(placeable)
    if profile == nil then
        return
    end

    profile:refreshDynamicValues(self)

    local condition = profile.currentCondition or 0
    local wetness = profile.wetness or 0
    local poaching = profile.poachingRisk or 0
    local trend = self:getProfileConditionMonthlyTrend(profile)
    local meadowFactor = profile.meadowCapacityFactor or 1
    local hasSheep = (profile.numSheep or 0) > 0

    local conditionWarning = condition < 0.55 or trend < -0.006
    local wetnessWarning = wetness >= 0.70
    local poachingWarning = poaching >= 0.45

    table.insert(infoTable, {
        title = "Condition",
        text = string.format("%.0f%% %s", condition * 100, tostring(profile.conditionBand or "")),
        accentuate = conditionWarning
    })

    table.insert(infoTable, {
        title = "Wetness",
        text = string.format("%.0f%%", wetness * 100),
        accentuate = wetnessWarning
    })

    if profile.shelterDataAvailable == true and ((profile.numSheep or 0) > 0 or profile.naturalShelterAvailable == true) then
        local shelter = self.clamp(profile.shelterScore or 0, 0, 1)
        table.insert(infoTable, {
            title = "Shelter",
            text = string.format("%s (%.0f%%)", self:getShelterBand(shelter), shelter * 100),
            accentuate = (profile.numSheep or 0) > 0 and shelter < 0.25
        })
    end

    table.insert(infoTable, {
        title = "Poaching",
        text = string.format("%.0f%% %s", poaching * 100, tostring(profile.poachingBand or "")),
        accentuate = poachingWarning
    })

    if self:getInfoPanelNeedsWarning(profile) then
        table.insert(infoTable, {
            title = "Warning",
            text = "See management screen",
            accentuate = true
        })
    end
end

function SheepPastureWelfare:getInfoPanelNeedsWarning(profile)
    if profile == nil then
        return false
    end

    local condition = profile.currentCondition or 1
    local wetness = profile.wetness or 0
    local poaching = profile.poachingRisk or 0
    local trend = self:getProfileConditionMonthlyTrend(profile)
    local meadowFactor = profile.meadowCapacityFactor or 1
    local welfare = profile.welfareScore or 1
    local numSheep = profile.numSheep or 0

    if poaching >= 0.60 then
        return true
    end

    if condition < 0.45 then
        return true
    end

    if trend < -0.010 then
        return true
    end

    if wetness >= 0.85 and poaching >= 0.35 then
        return true
    end

    if numSheep > 0 and meadowFactor < 0.65 then
        return true
    end

    if numSheep > 0 and welfare < 0.40 then
        return true
    end

    return false
end

function SheepPastureWelfare:getActiveInfoLayerProfile()
    local profile = self:getProfileWithActiveInfoTrigger()
    if profile ~= nil then
        return profile, 0, "infoTrigger"
    end

    local profile, distance, source = self:getNearestProfileToPlayerReferencePoint()

    if profile ~= nil and distance ~= nil and distance <= (self.infoLayerRadius or 35.0) then
        return profile, distance, source
    end

    profile, distance = self:getNearestProfileToPlayer()
    if profile ~= nil and distance ~= nil and distance <= (self.infoLayerRadius or 35.0) then
        return profile, distance, "placeableRoot"
    end

    return nil, nil, nil
end

function SheepPastureWelfare:getProfileWithActiveInfoTrigger()
    if self.infoLayerEnabled ~= true then
        return nil
    end

    for _, profile in ipairs(self.profileList) do
        local placeable = profile ~= nil and profile.placeable or nil
        local spec = placeable ~= nil and placeable.spec_infoTrigger or nil

        if spec ~= nil and spec.showInfo == true then
            return profile
        end
    end

    return nil
end

function SheepPastureWelfare:getNearestProfileToPlayerReferencePoint()
    local playerX, playerZ = self:getPlayerPositionXZ()
    if playerX == nil or playerZ == nil then
        return nil, nil, nil
    end

    local nearestProfile = nil
    local nearestDistance = nil
    local nearestSource = nil

    for _, profile in ipairs(self.profileList) do
        local points = self:getProfileInfoReferencePoints(profile)

        for _, point in ipairs(points) do
            local dx = playerX - point.x
            local dz = playerZ - point.z
            local distance = math.sqrt(dx * dx + dz * dz)

            if nearestDistance == nil or distance < nearestDistance then
                nearestDistance = distance
                nearestProfile = profile
                nearestSource = point.source
            end
        end
    end

    return nearestProfile, nearestDistance, nearestSource
end

function SheepPastureWelfare:getProfileInfoReferencePoints(profile)
    if profile == nil then
        return {}
    end

    if profile.infoLayerReferencePoints ~= nil then
        return profile.infoLayerReferencePoints
    end

    local points = {}
    local placeable = profile.placeable
    local rootNode = nil

    if placeable ~= nil then
        rootNode = placeable.rootNode or placeable.nodeId or placeable.components ~= nil and placeable.components[1] ~= nil and placeable.components[1].node
    end

    local rootX, rootZ = self:getPlaceablePositionXZ(placeable)
    if rootX ~= nil and rootZ ~= nil then
        table.insert(points, {x = rootX, z = rootZ, source = "placeableRoot"})
    end

    if rootNode ~= nil then
        self:collectInfoReferenceNodes(rootNode, points, 0, {count = 0})
    end

    profile.infoLayerReferencePoints = points
    return points
end

function SheepPastureWelfare:collectInfoReferenceNodes(node, points, depth, state)
    if node == nil or depth > 8 or state.count > 250 then
        return
    end

    state.count = state.count + 1

    local name = ""
    if getName ~= nil then
        name = tostring(getName(node) or "")
    end

    local lowerName = string.lower(name)
    local isReference = lowerName:find("trigger") ~= nil
        or lowerName:find("marker") ~= nil
        or lowerName:find("animal") ~= nil
        or lowerName:find("food") ~= nil
        or lowerName:find("feed") ~= nil
        or lowerName:find("water") ~= nil
        or lowerName:find("info") ~= nil
        or lowerName:find("dialog") ~= nil
        or lowerName:find("interaction") ~= nil
        or lowerName:find("meadow") ~= nil

    if isReference and getWorldTranslation ~= nil then
        local x, _, z = getWorldTranslation(node)
        if x ~= nil and z ~= nil then
            table.insert(points, {x = x, z = z, source = name ~= "" and name or "namedNode"})
        end
    end

    if getNumOfChildren ~= nil and getChildAt ~= nil then
        local numChildren = getNumOfChildren(node) or 0
        for i = 0, numChildren - 1 do
            self:collectInfoReferenceNodes(getChildAt(node, i), points, depth + 1, state)
        end
    end
end

function SheepPastureWelfare:drawInfoLayerFallbackOverlay()
    if self.infoLayerEnabled ~= true or self.infoLayerOverlayFallbackEnabled ~= true then
        return
    end

    local profile = self.infoLayerActiveProfile
    if profile == nil then
        return
    end

    local lines = self:buildCompactInfoLayerLines(profile)
    if lines == nil or #lines == 0 then
        return
    end

    local x = 0.745
    local y = 0.295
    local lineHeight = 0.017
    local fontSize = 0.0105

    if setTextAlignment ~= nil and RenderText ~= nil and RenderText.ALIGN_LEFT ~= nil then
        setTextAlignment(RenderText.ALIGN_LEFT)
    end

    if setTextBold ~= nil then
        setTextBold(true)
    end

    renderText(x, y, fontSize + 0.001, tostring(lines[1] or "PASTURE WELFARE"))

    if setTextBold ~= nil then
        setTextBold(false)
    end

    for i = 2, #lines do
        renderText(x, y - ((i - 1) * lineHeight), fontSize, tostring(lines[i]))
    end
end

function SheepPastureWelfare:buildCompactInfoLayerLines(profile)
    if profile == nil then
        return nil
    end

    local meadowText = "Meadow: not detected"
    if (profile.meadowFoodCapacity or 0) > 0.01 then
        meadowText = string.format("Meadow: %.0f/%.0fl  cap %.0f%%", profile.meadowFoodCurrent or 0, profile.meadowFoodCapacity or 0, (profile.meadowCapacityFactor or 0) * 100)
    end

    local statusText = tostring(profile.statusText or "")
    statusText = statusText:gsub("^Status:%s*", "")

    local adviceText = tostring(profile.adviceText or "")
    adviceText = adviceText:gsub("^Advice:%s*", "")

    return {
        "PASTURE WELFARE",
        string.format("Condition: %.0f%% %s   Wetness: %.0f%%", (profile.currentCondition or 0) * 100, tostring(profile.conditionBand or ""), (profile.wetness or 0) * 100),
        string.format("Poaching: %.0f%% %s   Animals: %d/%d", (profile.poachingRisk or 0) * 100, tostring(profile.poachingBand or ""), profile.numSheep or 0, profile.capacity or 0),
        meadowText,
        statusText,
        adviceText
    }
end

function SheepPastureWelfare:getNearestProfileToPlayer()
    local playerX, playerZ = self:getPlayerPositionXZ()
    if playerX == nil or playerZ == nil then
        return nil, nil
    end

    local nearestProfile = nil
    local nearestDistance = nil

    for _, profile in ipairs(self.profileList) do
        local placeable = profile.placeable
        local x, z = self:getPlaceablePositionXZ(placeable)

        if x ~= nil and z ~= nil then
            local dx = playerX - x
            local dz = playerZ - z
            local distance = math.sqrt(dx * dx + dz * dz)

            if nearestDistance == nil or distance < nearestDistance then
                nearestDistance = distance
                nearestProfile = profile
            end
        end
    end

    return nearestProfile, nearestDistance
end

function SheepPastureWelfare:getPlayerPositionXZ()
    local players = {}
    local seenPlayers = {}

    local function addPlayer(player)
        if player ~= nil and seenPlayers[player] ~= true then
            seenPlayers[player] = true
            players[#players + 1] = player
        end
    end

    -- FS25 normally exposes the local player through g_localPlayer. Some game
    -- states and older script paths also expose g_currentMission.player.
    addPlayer(g_localPlayer)
    addPlayer(g_currentMission ~= nil and g_currentMission.player or nil)

    for _, player in ipairs(players) do
        if player.getPosition ~= nil then
            local ok, x, _, z = pcall(player.getPosition, player)
            if ok and tonumber(x) ~= nil and tonumber(z) ~= nil then
                return tonumber(x), tonumber(z)
            end
        end

        if getWorldTranslation ~= nil then
            for _, nodeKey in ipairs({"rootNode", "playerNode", "graphicsRootNode", "cameraNode"}) do
                local node = player[nodeKey]
                if node ~= nil and node ~= 0 then
                    local ok, x, _, z = pcall(getWorldTranslation, node)
                    if ok and tonumber(x) ~= nil and tonumber(z) ~= nil then
                        return tonumber(x), tonumber(z)
                    end
                end
            end
        end
    end

    return nil, nil
end


function SheepPastureWelfare:consoleCommandSetTerrainWear(mode)
    local modeText = tostring(mode or ""):lower()

    if modeText == "on" or modeText == "true" or modeText == "1" then
        self.terrainWearEnabled = true
        self.terrainWearAutoPaintEnabled = true
    elseif modeText == "off" or modeText == "false" or modeText == "0" then
        self.terrainWearEnabled = false
        self.terrainWearAutoPaintEnabled = false
    else
        return "Usage: spwSetTerrainWear on|off"
    end

    return "SheepPastureWelfare: terrain wear enabled=" .. tostring(self.terrainWearEnabled == true)
end

function SheepPastureWelfare:consoleCommandApplyTerrainWear()
    local painted, skipped = self:applyTerrainWearForAllProfiles(true, "console")
    return string.format("SheepPastureWelfare: terrain wear pass complete, painted=%d skipped=%d", painted or 0, skipped or 0)
end

function SheepPastureWelfare:consoleCommandDebugTerrainWear()
    print("SheepPastureWelfare: ---- terrain wear diagnostics ----")
    print("SheepPastureWelfare: enabled=" .. tostring(self.terrainWearEnabled == true) .. " auto=" .. tostring(self.terrainWearAutoPaintEnabled == true) .. " painter=" .. tostring(self.terrainWearPainterMode or "unresolved"))
    self:resolveTerrainWearLayers()
    print("SheepPastureWelfare: dirtLayer=" .. tostring(self.terrainWearResolvedDirtLayerName or "nil") .. " mudLayer=" .. tostring(self.terrainWearResolvedMudLayerName or "nil") .. " recoveryLayer=" .. tostring(self.terrainWearResolvedRecoveryLayerName or "nil") .. " recoveryFoliage=" .. tostring(self.terrainWearResolvedRecoveryFoliageName or "nil"))

    for _, profile in ipairs(self.profileList) do
        if profile ~= nil then
            local dirtSeverity, mudSeverity = self:getTerrainWearSeverity(profile)
            local x, z = self:getTerrainWearCentre(profile)
            local maxCondition = self.clamp(profile.maxCondition or 1, 0.05, 1)
            local conditionRatio = self.clamp((profile.currentCondition or maxCondition) / maxCondition, 0, 1)
            local pastureFoliagePaint, pastureFoliageName, pastureFoliageState = self:getPastureMeadowRecoveryFoliage(profile)
            print(string.format(
                "SheepPastureWelfare: terrain wear profile=%s condition=%.0f%% max=%.0f%% ratio=%.0f%% wetness=%.0f%% poaching=%.0f%% dirt=%.2f mud=%.2f lastDirt=%.2f lastMud=%.2f stored=%d pastureGroundType=%s pastureFoliage=%s:%s centre=%s,%s lastDay=%s lastBucket=%s",
                tostring(profile.placeableName or profile.profileId or "unknown"),
                (profile.currentCondition or 0) * 100,
                maxCondition * 100,
                conditionRatio * 100,
                (profile.wetness or 0) * 100,
                (profile.poaching or 0) * 100,
                dirtSeverity or 0,
                mudSeverity or 0,
                profile.lastTerrainWearDirtSeverity or 0,
                profile.lastTerrainWearMudSeverity or 0,
                self:getStoredTerrainWearPatchCount(profile),
                tostring(self:getPastureMeadowRecoveryGroundType(profile) or "nil"),
                tostring(pastureFoliageName or "nil"),
                tostring(pastureFoliageState or "nil"),
                x ~= nil and string.format("%.1f", x) or "nil",
                z ~= nil and string.format("%.1f", z) or "nil",
                tostring(profile.lastTerrainWearPaintDay),
                tostring(profile.lastTerrainWearBucket)
            ))
        end
    end

    return "SheepPastureWelfare: terrain wear diagnostics written to log"
end

function SheepPastureWelfare:consoleCommandListTerrainGroundTypes()
    print("SheepPastureWelfare: ---- terrain ground types ----")

    if g_groundTypeManager == nil or type(g_groundTypeManager.groundTypeMappings) ~= "table" then
        print("SheepPastureWelfare: terrain ground types unavailable")
        return "SheepPastureWelfare: terrain ground types unavailable"
    end

    local names = {}
    for name, _ in pairs(g_groundTypeManager.groundTypeMappings) do
        table.insert(names, tostring(name))
    end
    table.sort(names)

    for _, name in ipairs(names) do
        local layer = nil
        if g_groundTypeManager.getTerrainLayerByType ~= nil then
            local ok, resolvedLayer = pcall(g_groundTypeManager.getTerrainLayerByType, g_groundTypeManager, name)
            if ok then
                layer = resolvedLayer
            end
        end
        print(string.format("SheepPastureWelfare: groundType=%s layer=%s", name, tostring(layer)))
    end

    return "SheepPastureWelfare: terrain ground types written to log"
end

function SheepPastureWelfare:applyTerrainWearForAllProfiles(force, source)
    if self.terrainWearEnabled ~= true then
        return 0, #self.profileList
    end

    if force ~= true and self.terrainWearAutoPaintEnabled ~= true then
        return 0, #self.profileList
    end

    local painted = 0
    local skipped = 0

    for _, profile in ipairs(self.profileList) do
        if self:applyTerrainWearForProfile(profile, force == true, source or "unknown") then
            painted = painted + 1
        else
            skipped = skipped + 1
        end
    end

    return painted, skipped
end

function SheepPastureWelfare:applyTerrainWearForProfile(profile, force, source)
    if profile == nil then
        return false
    end

    local dirtSeverity, mudSeverity = self:getTerrainWearSeverity(profile)
    local severity = math.max(dirtSeverity or 0, mudSeverity or 0)
    local lastDirtSeverity = profile.lastTerrainWearDirtSeverity or 0
    local lastMudSeverity = profile.lastTerrainWearMudSeverity or 0
    local storedPatchCount = self:getStoredTerrainWearPatchCount(profile)
    local recoverySeverity = self.clamp(math.max(lastDirtSeverity - (dirtSeverity or 0), lastMudSeverity - (mudSeverity or 0)), 0, 1)
    local shouldRecover = storedPatchCount > 0 and (recoverySeverity >= 0.08 or severity < 0.15 or force == true and severity < math.max(lastDirtSeverity, lastMudSeverity))

    if severity < 0.15 and shouldRecover ~= true and force ~= true then
        return false
    end

    local currentDay = self:getCurrentDay() or 0
    local bucket = math.floor(math.max(severity, recoverySeverity) * 10)

    if force ~= true then
        local lastDay = profile.lastTerrainWearPaintDay
        local lastBucket = profile.lastTerrainWearBucket or 0

        if lastDay ~= nil and (currentDay - lastDay) < self.terrainWearMinDaysBetweenAutoPaint and bucket <= lastBucket and shouldRecover ~= true then
            return false
        end
    end

    local x, z = self:getTerrainWearCentre(profile)
    if x == nil or z == nil then
        return false
    end

    local resolved = self:resolveTerrainWearLayers()
    if resolved ~= true then
        if self.terrainWearDebugEnabled == true or force == true then
            print("SheepPastureWelfare: terrain wear skipped; no terrain paint function/layers resolved")
        end
        return false
    end

    local dirtPatches = math.floor(1 + (dirtSeverity or 0) * 3)
    local mudPatches = math.floor(1 + (mudSeverity or 0) * 3)
    local recoveryPatches = math.floor(1 + recoverySeverity * 3)
    local paintedPoints = 0
    local recoveredPoints = 0

    local recoveryLayer = self.terrainWearResolvedRecoveryLayer
    local recoveryLayerName = self.terrainWearResolvedRecoveryLayerName
    if shouldRecover == true then
        local pastureLayer, pastureLayerName = self:getPastureMeadowRecoveryTerrainLayer(profile)
        if pastureLayer ~= nil then
            recoveryLayer = pastureLayer
            recoveryLayerName = pastureLayerName
        end
    end

    local recoveryFoliageNameForLog = self.terrainWearResolvedRecoveryFoliageName
    if shouldRecover == true then
        local _, pastureFoliageName, pastureFoliageState = self:getPastureMeadowRecoveryFoliage(profile)
        if pastureFoliageName ~= nil then
            recoveryFoliageNameForLog = string.format("%s:%s", tostring(pastureFoliageName), tostring(pastureFoliageState or "nil"))
        end
    end

    if shouldRecover == true and recoveryLayer ~= nil then
        local recoverAll = false
        paintedPoints, recoveredPoints = self:recoverStoredTerrainWearPatches(profile, recoveryLayer, recoveryLayerName, recoveryPatches, recoverySeverity, recoverAll)
    else
        if dirtSeverity >= 0.15 then
            paintedPoints = paintedPoints + self:paintTerrainWearPatches(profile, x, z, self.terrainWearResolvedDirtLayer, self.terrainWearResolvedDirtLayerName, dirtPatches, dirtSeverity, "dirt")
        end

        if mudSeverity >= 0.15 then
            paintedPoints = paintedPoints + self:paintTerrainWearPatches(profile, x, z, self.terrainWearResolvedMudLayer, self.terrainWearResolvedMudLayerName, mudPatches, mudSeverity, "mud")
        end
    end

    if paintedPoints > 0 then
        profile.lastTerrainWearPaintDay = currentDay
        profile.lastTerrainWearBucket = bucket
        profile.lastTerrainWearDirtSeverity = dirtSeverity or 0
        profile.lastTerrainWearMudSeverity = mudSeverity or 0

        if self.terrainWearDebugEnabled == true or force == true then
            print(string.format(
                "SheepPastureWelfare: terrain wear painted profile=%s source=%s dirt=%.2f mud=%.2f recovery=%.2f mode=%s points=%d recovered=%d stored=%d terrainLayer=%s foliage=%s centre=%.1f,%.1f",
                tostring(profile.placeableName or profile.profileId or "unknown"),
                tostring(source or "unknown"),
                dirtSeverity or 0,
                mudSeverity or 0,
                recoverySeverity or 0,
                shouldRecover == true and "recovery" or "wear",
                paintedPoints,
                recoveredPoints or 0,
                self:getStoredTerrainWearPatchCount(profile),
                tostring(shouldRecover == true and (recoveryLayerName or "nil") or "wear"),
                tostring(shouldRecover == true and (recoveryFoliageNameForLog or "nil") or "none"),
                x,
                z
            ))
        end

        return true
    end

    return false
end

function SheepPastureWelfare:getTerrainWearSeverity(profile)
    if profile == nil then
        return 0, 0
    end

    local condition = self.clamp(profile.currentCondition or 1, 0, 1)
    local maxCondition = self.clamp(profile.maxCondition or 1, 0.05, 1)
    local conditionRatio = self.clamp(condition / maxCondition, 0, 1)
    local wetness = self.clamp(profile.wetness or 0, 0, 1)
    local poaching = self.clamp(profile.poaching or 0, 0, 1)
    local stocking = self.clamp(profile.stockingPressure or 0, 0, 2)

    local dirtSeverity = 0
    if conditionRatio < 0.55 then
        dirtSeverity = self.clamp((0.55 - conditionRatio) / 0.55, 0, 1)
        dirtSeverity = self.clamp(dirtSeverity + (poaching * 0.25) + (math.max(stocking - 1, 0) * 0.10), 0, 1)
    end

    local mudSeverity = 0
    if wetness > 0.55 then
        mudSeverity = self.clamp((wetness - 0.55) / 0.45, 0, 1)
        mudSeverity = self.clamp(mudSeverity + (poaching * 0.25) + ((1 - conditionRatio) * 0.10), 0, 1)
    end

    return dirtSeverity, mudSeverity
end

function SheepPastureWelfare:getTerrainWearCentre(profile)
    if profile == nil then
        return nil, nil
    end

    local placeable = profile.placeable
    local x, z = self:getPlaceablePositionXZ(placeable)

    if x ~= nil and z ~= nil then
        return x, z
    end

    return nil, nil
end

function SheepPastureWelfare:resolveTerrainWearLayers()
    if self.terrainWearPainterMode ~= nil and self.terrainWearResolvedDirtLayer ~= nil and self.terrainWearResolvedMudLayer ~= nil then
        return true
    end

    local terrainRoot = self:getTerrainRootNode()
    if terrainRoot == nil then
        return false
    end

    if LandscapingSculptEvent == nil or Landscaping == nil or Landscaping.OPERATION == nil or Landscaping.OPERATION.PAINT == nil then
        self.terrainWearPainterMode = nil
        return false
    end

    self.terrainWearResolvedDirtLayer, self.terrainWearResolvedDirtLayerName = self:resolveTerrainWearLayer(self.terrainWearDirtLayerNames)
    self.terrainWearResolvedMudLayer, self.terrainWearResolvedMudLayerName = self:resolveTerrainWearLayer(self.terrainWearMudLayerNames)
    self.terrainWearResolvedRecoveryLayer, self.terrainWearResolvedRecoveryLayerName = self:resolveTerrainWearLayer(self.terrainWearRecoveryLayerNames)
    self.terrainWearResolvedRecoveryFoliage, self.terrainWearResolvedRecoveryFoliageName = self:resolveTerrainWearFoliage(self.terrainWearRecoveryFoliageNames)

    if self.terrainWearResolvedDirtLayer == nil or self.terrainWearResolvedMudLayer == nil then
        self.terrainWearPainterMode = nil
        return false
    end

    self.terrainWearPainterMode = "LandscapingSculptEvent"
    return true
end

function SheepPastureWelfare:getTerrainRootNode()
    if g_currentMission == nil then
        return nil
    end

    return g_currentMission.terrainRootNode or g_currentMission.terrainRoot or g_currentMission.terrainId
end

function SheepPastureWelfare:resolveTerrainWearLayer(names)
    if names == nil or g_groundTypeManager == nil or g_groundTypeManager.getTerrainLayerByType == nil then
        return nil, nil
    end

    for _, name in ipairs(names) do
        local ok, layer = pcall(g_groundTypeManager.getTerrainLayerByType, g_groundTypeManager, name)
        if ok and layer ~= nil then
            return layer, name
        end
    end

    return nil, nil
end
function SheepPastureWelfare:getPastureMeadowRecoveryTerrainLayer(profile)
    local groundTypeName = self:getPastureMeadowRecoveryGroundType(profile)
    if groundTypeName == nil then
        return nil, nil
    end

    local layer, layerName = self:resolveTerrainWearLayer({groundTypeName})
    if layer ~= nil then
        return layer, layerName
    end

    if self.terrainWearDebugEnabled == true then
        print("SheepPastureWelfare: pasture meadow recovery ground type not supported by map: " .. tostring(groundTypeName))
    end

    return nil, nil
end

function SheepPastureWelfare:getPastureMeadowRecoveryGroundType(profile)
    local placeable = profile ~= nil and profile.placeable or nil
    local spec = placeable ~= nil and placeable.spec_husbandryMeadow or nil
    if spec == nil then
        return nil
    end

    local candidates = {
        spec.createTask,
        spec.pendingCreateTask,
        spec.clearTask,
        spec.pendingClearTask
    }

    for _, task in ipairs(candidates) do
        if task ~= nil and task.terrainGroundType ~= nil and task.terrainGroundType ~= "" then
            return task.terrainGroundType
        end
    end

    return nil
end

function SheepPastureWelfare:resolveFoliagePaintByNameVariants(name)
    if name == nil or g_currentMission == nil or g_currentMission.foliageSystem == nil or g_currentMission.foliageSystem.getFoliagePaintByName == nil then
        return nil, nil
    end

    local baseName = tostring(name)
    local candidates = {
        baseName,
        string.lower(baseName),
        string.upper(baseName)
    }

    for _, candidate in ipairs(candidates) do
        local ok, foliagePaint = pcall(g_currentMission.foliageSystem.getFoliagePaintByName, g_currentMission.foliageSystem, candidate)
        if ok and foliagePaint ~= nil and foliagePaint.id ~= nil then
            return foliagePaint, candidate
        end
    end

    return nil, nil
end

function SheepPastureWelfare:getPastureMeadowRecoveryFoliage(profile)
    -- Managed native pastures recover foliage through the hourly grass controller.
    if self.getControlledGrassProfile ~= nil and profile ~= nil and self:getControlledGrassProfile(profile.placeable) ~= nil then
        return nil, nil, nil
    end
    local placeable = profile ~= nil and profile.placeable or nil
    local spec = placeable ~= nil and placeable.spec_husbandryMeadow or nil

    if spec ~= nil and type(spec.fruitTypeInfos) == "table" then
        local bestPaint, bestName, bestState = nil, nil, nil

        for _, fruitTypeInfo in ipairs(spec.fruitTypeInfos) do
            local fruitType = fruitTypeInfo ~= nil and fruitTypeInfo.fruitType or nil
            local names = {}

            if fruitType ~= nil then
                if fruitType.name ~= nil then table.insert(names, fruitType.name) end
                if fruitType.nameUpper ~= nil then table.insert(names, fruitType.nameUpper) end
                if fruitType.nameLower ~= nil then table.insert(names, fruitType.nameLower) end
                if fruitType.nameI18N ~= nil then table.insert(names, fruitType.nameI18N) end

                if fruitType.index ~= nil and g_fruitTypeManager ~= nil and g_fruitTypeManager.getFruitTypeNameByIndex ~= nil then
                    local ok, resolvedName = pcall(g_fruitTypeManager.getFruitTypeNameByIndex, g_fruitTypeManager, fruitType.index)
                    if ok and resolvedName ~= nil then
                        table.insert(names, resolvedName)
                    end
                end
            end

            for _, fruitTypeName in ipairs(names) do
                local foliagePaint, resolvedName = self:resolveFoliagePaintByNameVariants(fruitTypeName)
                if foliagePaint ~= nil then
                    local state = fruitTypeInfo.eatableEndGrowthState or fruitTypeInfo.eatableStartGrowthState or self.terrainWearRecoveryFoliageState or 1
                    local resolvedUpper = string.upper(tostring(resolvedName))

                    if resolvedUpper == "MEADOW" then
                        return foliagePaint, resolvedName, state
                    end

                    if bestPaint == nil then
                        bestPaint = foliagePaint
                        bestName = resolvedName
                        bestState = state
                    end
                end
            end
        end

        if bestPaint ~= nil then
            return bestPaint, bestName, bestState
        end
    end

    return self.terrainWearResolvedRecoveryFoliage, self.terrainWearResolvedRecoveryFoliageName, self.terrainWearRecoveryFoliageState or 1
end


function SheepPastureWelfare:resolveTerrainWearFoliage(names)
    if names == nil then
        return nil, nil
    end

    for _, name in ipairs(names) do
        local foliagePaint, resolvedName = self:resolveFoliagePaintByNameVariants(name)
        if foliagePaint ~= nil then
            return foliagePaint, resolvedName
        end
    end

    return nil, nil
end

function SheepPastureWelfare:paintTerrainWearFoliage(cx, cz, radius, foliagePaint, foliageName, foliageState)
    local terrainRoot = self:getTerrainRootNode()
    if terrainRoot == nil or foliagePaint == nil or foliagePaint.id == nil then
        return 0
    end

    if LandscapingSculptEvent == nil or Landscaping == nil or Landscaping.OPERATION == nil or Landscaping.OPERATION.FOLIAGE == nil then
        return 0
    end

    local y = 0
    if getTerrainHeightAtWorldPos ~= nil then
        local ok, height = pcall(getTerrainHeightAtWorldPos, terrainRoot, cx, 0, cz)
        if ok and height ~= nil then
            y = height
        end
    end

    local brushShape = Landscaping.BRUSH_SHAPE ~= nil and Landscaping.BRUSH_SHAPE.CIRCLE or 1
    local event = LandscapingSculptEvent.new(false, Landscaping.OPERATION.FOLIAGE, cx, y, cz, nil, nil, nil, nil, nil, nil, radius, 1, brushShape, 0, nil, foliagePaint.id, tonumber(foliageState) or 1)

    if event == nil then
        return 0
    end

    if g_client ~= nil and g_client.getServerConnection ~= nil and g_client:getServerConnection() ~= nil then
        g_client:getServerConnection():sendEvent(event)
        return 1
    end

    if g_server ~= nil and g_server.broadcastEvent ~= nil then
        g_server:broadcastEvent(event, false)
        return 1
    end

    return 0
end

function SheepPastureWelfare:getStoredTerrainWearPatchCount(profile)
    if profile == nil or type(profile.terrainWearPatchRecords) ~= "table" then
        return 0
    end

    return #profile.terrainWearPatchRecords
end


function SheepPastureWelfare:getPastureTerrainWearPolygon(profile, margin)
    if profile == nil or profile.placeable == nil then
        return nil
    end

    local placeable = profile.placeable
    local polygon = nil

    if placeable.getOutdoorContourPolygon ~= nil then
        local ok, result = pcall(placeable.getOutdoorContourPolygon, placeable)
        if ok then
            polygon = result
        end
    end

    if polygon == nil and placeable.spec_husbandryAnimals ~= nil then
        polygon = placeable.spec_husbandryAnimals.outdoorContourPolygon
    end

    if polygon ~= nil and margin ~= nil and margin > 0 and polygon.getOffsetPolygon ~= nil then
        local ok, offsetPolygon = pcall(polygon.getOffsetPolygon, polygon, margin)
        if ok and offsetPolygon ~= nil then
            return offsetPolygon
        end
    end

    return polygon
end

function SheepPastureWelfare:getIsTerrainWearPointInsidePasture(profile, x, z, radius)
    if x == nil or z == nil then
        return false
    end

    local margin = math.max((radius or 0) + 0.10, 0)
    local polygon = self:getPastureTerrainWearPolygon(profile, margin)

    if polygon ~= nil and polygon.getIsPosInside ~= nil then
        local ok, inside = pcall(polygon.getIsPosInside, polygon, x, z)
        if ok then
            return inside == true
        end
    end

    -- If Giants does not expose the contour polygon on a mod pasture, keep the old
    -- behaviour rather than blocking terrain wear entirely.
    return true
end

function SheepPastureWelfare:addTerrainWearPatchRecord(profile, x, z, radius, patchType, severity)
    if profile == nil or x == nil or z == nil then
        return
    end

    if type(profile.terrainWearPatchRecords) ~= "table" then
        profile.terrainWearPatchRecords = {}
    end

    local records = profile.terrainWearPatchRecords
    table.insert(records, {
        x = x,
        z = z,
        radius = radius,
        patchType = patchType,
        severity = severity or 0,
        day = self:getCurrentDay() or 0
    })

    local maxRecords = self.terrainWearMaxStoredPatches or 24
    while #records > maxRecords do
        table.remove(records, 1)
    end
end

function SheepPastureWelfare:recoverStoredTerrainWearPatches(profile, layer, layerName, patchCount, severity, recoverAll)
    if profile == nil or layer == nil or type(profile.terrainWearPatchRecords) ~= "table" or #profile.terrainWearPatchRecords == 0 then
        return 0, 0
    end

    local records = profile.terrainWearPatchRecords
    local limit = recoverAll == true and #records or math.min(#records, math.max(1, patchCount or 1))
    local painted = 0
    local recovered = 0
    local passesRequired = self.terrainWearRecoveryPassesRequired or 3
    local recoveryFoliage, recoveryFoliageName, recoveryFoliageState = self:getPastureMeadowRecoveryFoliage(profile)

    for i = limit, 1, -1 do
        local record = records[i]
        if record ~= nil then
            local baseRadius = record.radius or 0.35
            local outerRadius = self.clamp(baseRadius * 1.70, 0.45, 1.45)
            local innerRadius = self.clamp(baseRadius * 1.05, 0.30, 0.95)
            local strength = 0.80

            if not self:getIsTerrainWearPointInsidePasture(profile, record.x, record.z, outerRadius) then
                -- Older builds could store patch centres outside the pasture contour.
                -- Drop those records so new recovery/wear stays contained.
                table.remove(records, i)
            else
                local deformationPainted = self:paintTerrainWearRecoveryWithDeformation(record.x, record.z, outerRadius, layer, layerName)
                if deformationPainted > 0 then
                    painted = painted + deformationPainted
                    painted = painted + self:paintTerrainWearRecoveryWithDeformation(record.x, record.z, innerRadius, layer, layerName)
                else
                    painted = painted + self:paintTerrainWearCircle(record.x, record.z, outerRadius, layer, layerName, strength)
                    painted = painted + self:paintTerrainWearCircle(record.x, record.z, innerRadius, layer, layerName, strength)
                end

                if recoveryFoliage ~= nil then
                    painted = painted + self:paintTerrainWearFoliage(record.x, record.z, outerRadius * 0.95, recoveryFoliage, recoveryFoliageName, recoveryFoliageState or 1)
                end

                record.recoveryPasses = (record.recoveryPasses or 0) + 1
                record.radius = math.max(baseRadius * 0.82, 0.14)
                recovered = recovered + 1

                if recoverAll == true or record.recoveryPasses >= passesRequired then
                    table.remove(records, i)
                end
            end
        end
    end

    return painted, recovered
end

function SheepPastureWelfare:paintTerrainWearRecoveryWithDeformation(cx, cz, radius, layer, layerName)
    if TerrainDeformation == nil or g_terrainDeformationQueue == nil or g_terrainNode == nil or layer == nil then
        return 0
    end

    local y = 0
    if getTerrainHeightAtWorldPos ~= nil then
        local ok, height = pcall(getTerrainHeightAtWorldPos, g_terrainNode, cx, 0, cz)
        if ok and height ~= nil then
            y = height
        end
    end

    local verts = {}
    local segments = 10
    for i = 0, segments - 1 do
        local a = (math.pi * 2 * i) / segments
        table.insert(verts, cx + math.cos(a) * radius)
        table.insert(verts, y)
        table.insert(verts, cz + math.sin(a) * radius)
    end

    local deformation = TerrainDeformation.new(g_terrainNode)
    if deformation == nil then
        return 0
    end

    local ok = pcall(function()
        deformation:enablePaintingMode()
        deformation:addPolygonalArea(verts, layer, false)
    end)

    if not ok then
        if deformation.delete ~= nil then
            deformation:delete()
        end
        return 0
    end

    if self.terrainWearRecoveryDeformations == nil then
        self.terrainWearRecoveryDeformations = {}
    end
    table.insert(self.terrainWearRecoveryDeformations, deformation)

    local queued = pcall(function()
        g_terrainDeformationQueue:queueJob(deformation, false, "onTerrainWearRecoveryDeformationFinished", self, {deformation = deformation, layerName = layerName})
    end)

    if queued then
        return 1
    end

    if deformation.delete ~= nil then
        deformation:delete()
    end
    return 0
end

function SheepPastureWelfare:onTerrainWearRecoveryDeformationFinished(errorCode, displacementVolume, blockedObjectName, callbackArgs)
    local deformation = callbackArgs ~= nil and callbackArgs.deformation or nil

    if deformation == nil and self.terrainWearRecoveryDeformations ~= nil then
        deformation = table.remove(self.terrainWearRecoveryDeformations, 1)
    elseif self.terrainWearRecoveryDeformations ~= nil then
        for i = #self.terrainWearRecoveryDeformations, 1, -1 do
            if self.terrainWearRecoveryDeformations[i] == deformation then
                table.remove(self.terrainWearRecoveryDeformations, i)
                break
            end
        end
    end

    if deformation ~= nil and deformation.delete ~= nil then
        deformation:delete()
    end

    if self.terrainWearDebugEnabled == true then
        print(string.format("SheepPastureWelfare: terrain recovery deformation finished error=%s volume=%s blocked=%s layer=%s", tostring(errorCode), tostring(displacementVolume), tostring(blockedObjectName), tostring(callbackArgs ~= nil and callbackArgs.layerName or "nil")))
    end
end

function SheepPastureWelfare:paintTerrainWearPatches(profile, centreX, centreZ, layer, layerName, patchCount, severity, patchType)
    if layer == nil or patchCount <= 0 then
        return 0
    end

    local seedBase = tonumber(profile.profileId) or tonumber(profile.placeableId) or 1
    local currentDay = self:getCurrentDay() or 0
    local painted = 0
    local attempts = 0
    local maxAttempts = math.max(patchCount * 14, patchCount)

    while painted < patchCount and attempts < maxAttempts do
        attempts = attempts + 1
        local i = attempts
        local angle = ((seedBase * 37 + i * 91 + currentDay * 13) % 628) / 100
        local distance = 5 + (((seedBase * 17 + i * 29 + currentDay * 7) % 180) / 10)
        local offsetX = math.cos(angle) * distance
        local offsetZ = math.sin(angle) * distance
        local radius = 0.25 + (severity * 0.55) + (((seedBase + i * 11) % 5) * 0.025)
        local strength = self.clamp(0.25 + severity * 0.30, 0.20, 0.60)

        if patchType == "mud" then
            distance = 3 + (((seedBase * 23 + i * 31 + currentDay * 5) % 130) / 10)
            offsetX = math.cos(angle) * distance
            offsetZ = math.sin(angle) * distance
            radius = radius * 0.75
            strength = self.clamp(0.30 + severity * 0.35, 0.25, 0.65)
        end

        local px = centreX + offsetX
        local pz = centreZ + offsetZ

        if self:getIsTerrainWearPointInsidePasture(profile, px, pz, radius) then
            local result = self:paintTerrainWearCircle(px, pz, radius, layer, layerName, strength)
            if result > 0 then
                painted = painted + result
                if patchType == "dirt" or patchType == "mud" then
                    self:addTerrainWearPatchRecord(profile, px, pz, radius, patchType, severity)
                end
            end
        end
    end

    if painted < patchCount and (self.terrainWearDebugEnabled == true) then
        print(string.format("SheepPastureWelfare: terrain wear clamped to pasture contour profile=%s type=%s requested=%d painted=%d", tostring(profile.placeableName or profile.profileId or "unknown"), tostring(patchType), patchCount, painted))
    end

    return painted
end

function SheepPastureWelfare:paintTerrainWearCircle(cx, cz, radius, layer, layerName, strength)
    local terrainRoot = self:getTerrainRootNode()
    if terrainRoot == nil or layer == nil then
        return 0
    end

    if self.terrainWearPainterMode ~= "LandscapingSculptEvent" or LandscapingSculptEvent == nil then
        return 0
    end

    local y = 0
    if getTerrainHeightAtWorldPos ~= nil then
        local ok, height = pcall(getTerrainHeightAtWorldPos, terrainRoot, cx, 0, cz)
        if ok and height ~= nil then
            y = height
        end
    end

    local brushShape = Landscaping.BRUSH_SHAPE ~= nil and Landscaping.BRUSH_SHAPE.CIRCLE or 1
    local paintStrength = self.clamp(strength or 1, 0.1, 1)
    local event = LandscapingSculptEvent.new(false, Landscaping.OPERATION.PAINT, cx, y, cz, nil, nil, nil, nil, nil, nil, radius, paintStrength, brushShape, 1, layer)

    if event == nil then
        return 0
    end

    if g_client ~= nil and g_client.getServerConnection ~= nil and g_client:getServerConnection() ~= nil then
        g_client:getServerConnection():sendEvent(event)
        return 1
    end

    if g_server ~= nil and g_server.broadcastEvent ~= nil then
        g_server:broadcastEvent(event, false)
        return 1
    end

    return 0
end

function SheepPastureWelfare:getPlaceablePositionXZ(placeable)
    if placeable == nil then
        return nil, nil
    end

    local node = placeable.rootNode or placeable.nodeId or placeable.components ~= nil and placeable.components[1] ~= nil and placeable.components[1].node

    if node ~= nil and getWorldTranslation ~= nil then
        local x, _, z = getWorldTranslation(node)
        return x, z
    end

    if placeable.getPosition ~= nil then
        local x, _, z = placeable:getPosition()
        return x, z
    end

    return nil, nil
end

function SheepPastureWelfare:consoleCommandRunMeadowCapTest(conditionPercent, wetnessPercent)
    local conditionNumber = tonumber(conditionPercent)
    if conditionNumber == nil then
        return "Usage: spwRunMeadowCapTest condition[0-100] optionalWetness[0-100]"
    end

    local testCondition = self.clamp(conditionNumber / 100, 0.0, 1.0)
    local hasWetness = wetnessPercent ~= nil and tonumber(wetnessPercent) ~= nil
    local testWetness = nil

    if hasWetness then
        testWetness = self.clamp(tonumber(wetnessPercent) / 100, 0.0, 1.0)
    end

    print(string.format(
        "SheepPastureWelfare: Meadow cap test started: condition=%.0f%% wetness=%s",
        testCondition * 100,
        hasWetness and string.format("%.0f%%", testWetness * 100) or "unchanged"
    ))

    for _, profile in ipairs(self.profileList) do
        if profile ~= nil then
            profile.currentCondition = math.min(testCondition, profile.maxCondition or testCondition)

            if hasWetness then
                local oldWetness = profile.wetness or 0
                profile.wetness = testWetness
                profile.lastWetnessDelta = profile.wetness - oldWetness
                profile.wetnessSource = "meadowCapTest"
                profile.wetnessChangeReason = string.format("meadow cap test wetness %.0f%%", testWetness * 100)
            end

            profile:refreshDynamicValues(self)
            self:updateMeadowDebugForProfile(profile, "pre-test state", nil, nil, 0, nil, nil)
            self:printDetailedMeadowDebug(profile, "preTest")
        end
    end

    local adjustedCount = self:applyMeadowCapacityCaps(true, "meadowCapTest")
    self:saveToXMLFile()
    self:debugPrintProfiles()

    return string.format("SheepPastureWelfare: meadow cap test complete, %d profile(s) adjusted", adjustedCount)
end


function SheepPastureWelfare:registerHusbandrySystemHooks()
    if self.husbandrySystemHooksRegistered == true then
        return
    end

    if g_messageCenter == nil or MessageType == nil then
        return
    end

    if MessageType.HUSBANDRY_SYSTEM_ADDED_PLACEABLE ~= nil then
        g_messageCenter:subscribe(MessageType.HUSBANDRY_SYSTEM_ADDED_PLACEABLE, self.onHusbandrySystemAddedPlaceable, self)
    end

    if MessageType.HUSBANDRY_SYSTEM_REMOVED_PLACEABLE ~= nil then
        g_messageCenter:subscribe(MessageType.HUSBANDRY_SYSTEM_REMOVED_PLACEABLE, self.onHusbandrySystemRemovedPlaceable, self)
    end

    self.husbandrySystemHooksRegistered = true
    print("SheepPastureWelfare: Husbandry system placement hooks installed")
end

function SheepPastureWelfare:unregisterHusbandrySystemHooks()
    if self.husbandrySystemHooksRegistered ~= true then
        return
    end

    if g_messageCenter ~= nil and MessageType ~= nil then
        if MessageType.HUSBANDRY_SYSTEM_ADDED_PLACEABLE ~= nil then
            g_messageCenter:unsubscribe(MessageType.HUSBANDRY_SYSTEM_ADDED_PLACEABLE, self)
        end

        if MessageType.HUSBANDRY_SYSTEM_REMOVED_PLACEABLE ~= nil then
            g_messageCenter:unsubscribe(MessageType.HUSBANDRY_SYSTEM_REMOVED_PLACEABLE, self)
        end
    end

    self.husbandrySystemHooksRegistered = false
end

function SheepPastureWelfare:onHusbandrySystemAddedPlaceable(placeable)
    self:schedulePastureRegistrationRefresh("husbandryAdded", placeable)
end

function SheepPastureWelfare:onHusbandrySystemRemovedPlaceable(placeable)
    self:schedulePastureRegistrationRefresh("husbandryRemoved", placeable)
end

function SheepPastureWelfare:schedulePastureRegistrationRefresh(reason, placeable)
    if self.missionStarted ~= true or self.shelterShutdownStarted == true then
        return
    end
    if type(self.getIsShelterShuttingDown) == "function" and self:getIsShelterShuttingDown() then
        return
    end

    self.pendingPastureRegistrationRefresh = true
    self.pendingPastureRegistrationRefreshTimer = 750
    self.pendingPastureRegistrationRefreshReason = reason or "husbandryChanged"

    if self.debugEnabled then
        local name = placeable ~= nil and PastureProfile.getPlaceableName(placeable) or "unknown"
        print(string.format("SheepPastureWelfare: scheduled pasture registration refresh reason=%s placeable='%s'", tostring(self.pendingPastureRegistrationRefreshReason), tostring(name)))
    end
end

function SheepPastureWelfare:refreshRegisteredPasturesAfterPlacement(reason)
    local added = self:registerNewOwnedSheepPastures()
    local removed = self:pruneUnavailablePastureProfiles()

    if added > 0 or removed > 0 then
        self:updateWeatherDrivenWetness(false, reason or "husbandryChanged")
        self:refreshProfiles(false)
        self:applyMeadowCapacityCaps(false, reason or "husbandryChanged")
        self:saveToXMLFile()
        print(string.format("SheepPastureWelfare: pasture registration refreshed reason=%s added=%d removed=%d total=%d", tostring(reason), added, removed, #self.profileList))
    elseif self.debugEnabled then
        print(string.format("SheepPastureWelfare: pasture registration refresh found no changes reason=%s total=%d", tostring(reason), #self.profileList))
    end

    self:scheduleShelterRescan(reason or "husbandryChanged")
end

function SheepPastureWelfare:registerNewOwnedSheepPastures()
    local added = 0
    local placeables = self:getAllHusbandryPlaceables()

    for _, placeable in ipairs(placeables) do
        if self:isOwnedSheepPasture(placeable) then
            local placeableId = PastureProfile.getPlaceableId(placeable)
            if placeableId ~= nil and self.profilesByPlaceableId[placeableId] == nil then
                local profile = self:assignProfile(placeable)
                if profile ~= nil then
                    added = added + 1
                end
            end
        end
    end

    return added
end

function SheepPastureWelfare:pruneUnavailablePastureProfiles()
    local removed = 0
    local retainedList = {}
    local retainedByPlaceableId = {}

    for _, profile in ipairs(self.profileList) do
        local placeable = profile.placeable
        local placeableId = profile.placeableId
        if profile.isVirtualPasture == true and placeableId ~= nil then
            table.insert(retainedList, profile)
            retainedByPlaceableId[placeableId] = profile
        elseif placeable ~= nil and placeableId ~= nil and self:isOwnedSheepPasture(placeable) then
            table.insert(retainedList, profile)
            retainedByPlaceableId[placeableId] = profile
        else
            removed = removed + 1
            if self.debugEnabled then
                print(string.format("SheepPastureWelfare: removed unavailable pasture profile '%s'", tostring(profile.placeableName or profile.profileId or placeableId or "unknown")))
            end
        end
    end

    if removed > 0 then
        self.profileList = retainedList
        self.profilesByPlaceableId = retainedByPlaceableId
    end

    return removed
end

function SheepPastureWelfare:scanOwnedSheepPastures()
    local virtualProfiles = self.virtualProfileList or {}
    self.profilesByPlaceableId = {}
    self.profileList = {}
    self.virtualProfilesById = {}
    self.virtualProfileList = {}

    local placeables = self:getAllHusbandryPlaceables()

    for _, placeable in ipairs(placeables) do
        if self:isOwnedSheepPasture(placeable) then
            self:assignProfile(placeable)
        end
    end

    for _, profile in ipairs(virtualProfiles) do
        if profile ~= nil and profile.placeableId ~= nil then
            self.virtualProfilesById[profile.placeableId] = profile
            self.virtualProfileList[#self.virtualProfileList + 1] = profile
            self.profilesByPlaceableId[profile.placeableId] = profile
            self.profileList[#self.profileList + 1] = profile
        end
    end

    print(string.format(
        "SheepPastureWelfare: Assigned %d sheep pasture profile(s)",
        #self.profileList
    ))
end

function SheepPastureWelfare:getAllHusbandryPlaceables()
    if g_currentMission == nil then return {} end
    local result,seen = {},{}
    local function append(list)
        for _,placeable in pairs(list or {}) do
            if type(placeable)=='table' and placeable.spec_husbandryAnimals~=nil and not seen[placeable]
                and placeable.fpIsFreeformPastureUIProxy~=true and placeable.fpIsFreeformPastureVisualProxy~=true
                and placeable.fpIsFreeformPastureOwner~=true then
                seen[placeable]=true;result[#result+1]=placeable
            end
        end
    end
    -- Empty or still-registering husbandries may only be in the placeable list.
    -- Union both actual sources; do not count visual/storage/menu proxies.
    append(g_currentMission.husbandrySystem and g_currentMission.husbandrySystem.placeables)
    append(g_currentMission.placeableSystem and g_currentMission.placeableSystem.placeables)
    return result
end

function SheepPastureWelfare:isOwnedSheepPasture(placeable)
    if placeable == nil then
        return false
    end

    if placeable.isDeleted or placeable.isDeleting then
        return false
    end

    if not self:isOwnedPlaceable(placeable) then
        return false
    end

    if not self:isHusbandryPlaceable(placeable) then
        return false
    end

    return self:isSheepHusbandry(placeable)
end

function SheepPastureWelfare:isOwnedPlaceable(placeable)
    if type(placeable)~='table' or placeable.isDeleted or placeable.isDeleting or placeable.markedForDeletion or placeable.fpIsFreeformPastureUIProxy==true
        or placeable.fpIsFreeformPastureVisualProxy==true or placeable.fpIsFreeformPastureOwner==true then return false end
    local farmId = PastureProfile.getOwnerFarmId(placeable)

    -- Ignore unowned/map-owned objects where possible.
    if farmId == nil or farmId == 0 then
        return false
    end

    if AccessHandler ~= nil and AccessHandler.EVERYONE ~= nil and farmId == AccessHandler.EVERYONE then
        return false
    end

    if AccessHandler ~= nil and AccessHandler.NOBODY ~= nil and farmId == AccessHandler.NOBODY then
        return false
    end

    return true
end

function SheepPastureWelfare:isHusbandryPlaceable(placeable)
    return placeable.spec_husbandryAnimals ~= nil
end

function SheepPastureWelfare:isSheepHusbandry(placeable)
    local spec = placeable.spec_husbandryAnimals

    if spec == nil then
        return false
    end

    local animalTypeIndex = self:getAnimalTypeIndex(placeable)

    if animalTypeIndex ~= nil and AnimalType ~= nil and AnimalType.SHEEP ~= nil then
        return animalTypeIndex == AnimalType.SHEEP
    end

    -- If AnimalType.SHEEP is not available for some reason, inspect the type data/name.
    if spec.animalType ~= nil then
        if spec.animalType.name ~= nil and string.lower(tostring(spec.animalType.name)):find("sheep") ~= nil then
            return true
        end

        if spec.animalType.configFilename ~= nil and string.lower(tostring(spec.animalType.configFilename)):find("sheep") ~= nil then
            return true
        end
    end

    local filename = placeable.configFileName
    if filename ~= nil and string.lower(filename):find("sheep") ~= nil then
        return true
    end

    return false
end

function SheepPastureWelfare:getAnimalTypeIndex(placeable)
    if placeable == nil then return nil end
    if type(placeable.getAnimalTypeIndex)=='function' then
        local ok,index=pcall(placeable.getAnimalTypeIndex,placeable)
        if ok and type(index)=='number' and index==index and index>0 and index<math.huge and index%1==0 then return index end
    end
    -- A nil native result for an empty/still-loading pen must not hide its
    -- registered species. Only live AnimalSystem descriptors validate fallback.
    local system=g_currentMission and g_currentMission.animalSystem
    if not system or type(system.getTypeByIndex)~='function' then return nil end
    local function registered(index)
        if type(index)~='number' or index%1~=0 or index<1 then return nil end
        local ok,descriptor=pcall(system.getTypeByIndex,system,index)
        if ok and type(descriptor)=='table' and type(descriptor.name)=='string' then return index end
    end
    local spec=placeable.spec_husbandryAnimals
    local food=placeable.spec_husbandryFood
    local index=registered(spec and spec.animalTypeIndex) or registered(food and food.animalTypeIndex)
    if index then return index end
    local descriptor=spec and spec.animalType
    if type(descriptor)=='table' then
        index=registered(descriptor.typeIndex)
        if index then return index end
        if type(descriptor.name)=='string' and type(system.getTypeByName)=='function' then
            local ok,live=pcall(system.getTypeByName,system,descriptor.name)
            if ok and type(live)=='table' then return registered(live.typeIndex) end
        end
    end
    return nil
end

function SheepPastureWelfare:assignProfile(placeable)
    local placeableId = PastureProfile.getPlaceableId(placeable)

    if placeableId == nil then
        print("SheepPastureWelfare: Could not assign profile, missing placeable id")
        return nil
    end

    if self.profilesByPlaceableId[placeableId] ~= nil then
        return self.profilesByPlaceableId[placeableId]
    end

    local profile = PastureProfile.new(placeable)

    profile.createdAtDay = self:getCurrentDay()
    profile.lastUpdatedDay = profile.createdAtDay

    profile:updateBasicAnimalCounts()

    local savedData = self.savedProfilesByPlaceableId[placeableId]
    if savedData ~= nil then
        profile:applySavedData(savedData)
        -- Dynamic values should reflect the current flock size even when condition is loaded from save.
        profile:refreshDynamicValues(self)
    else
        self:initialisePastureCondition(profile)
    end

    self.profilesByPlaceableId[placeableId] = profile
    table.insert(self.profileList, profile)

    self:patchPlaceableInfoUpdate(placeable)
    self:patchPlaceableAnimalsMenuInfo(placeable)
    self:patchPlaceableSupplementaryFeedPriority(placeable)

    if self.debugEnabled then
        print("SheepPastureWelfare: Profile assigned: " .. profile:getDebugText())
    end

    return profile
end

function SheepPastureWelfare:initialisePastureCondition(profile)
    -- v0.1 placeholder.
    -- Later this will consider drainage, shelter, map height, MoistureSystem, etc.
    local baseMaxCondition = 0.75
    local variation = math.random(-5, 5) / 100

    profile.maxCondition = SheepPastureWelfare.clamp(baseMaxCondition + variation, 0.45, 0.95)
    profile.currentCondition = profile.maxCondition

    profile.wetness = 0.0
    profile.shelterScore = 0.0
    profile.naturalShelterScore = 0.0
    profile.naturalShelterAvailable = false
    profile.drainageLevel = profile.drainageLevel or 0.0
    profile.effectiveWetness = 0.0
    profile.stockingPressure = self:calculateInitialStockingPressure(profile)
    profile.poachingRisk = 0.0
    profile.poachingPressure = 0.0
    profile.lastPoachingDelta = 0.0
    profile.lastPoachingMonthlyRate = 0.0
    profile.poachingChangeReason = "initial"
    profile.welfareScore = profile.currentCondition
    profile:refreshDynamicValues(self)
end

function SheepPastureWelfare:calculateInitialStockingPressure(profile)
    if profile == nil then
        return 0
    end

    if profile.capacity == nil or profile.capacity <= 0 then
        return 0
    end

    return SheepPastureWelfare.clamp(profile.numSheep / profile.capacity, 0, 3)
end


function SheepPastureWelfare:refreshProfiles(verbose)
    local refreshedCount = 0

    for _, profile in ipairs(self.profileList) do
        if profile ~= nil then
            profile:refreshDynamicValues(self)
            refreshedCount = refreshedCount + 1
        end
    end

    if verbose then
        print(string.format("SheepPastureWelfare: Refreshed %d pasture profile(s)", refreshedCount))
    end
end

function SheepPastureWelfare:applyDailyConditionUpdate(verbose)
    local updatedCount = 0

    for _, profile in ipairs(self.profileList) do
        if profile ~= nil then
            profile:applyDailyConditionChange(self)
            updatedCount = updatedCount + 1

            if verbose then
                print(string.format(
                    "SheepPastureWelfare: Daily calendar update: %s daysPerMonth=%d state='%s' stocking=%.0f%% wetness=%.0f%% ground=%.0f%% poaching=%.1f%% target=%.1f%% poachingChange=%+.2f%% (monthly=%+.2f%%, %s) conditionChange=%+.3f%% (monthly=%+.2f%%) current=%.1f%% reason='%s'",
                    tostring(profile.name),
                    tonumber(profile.daysPerPeriodAtLastUpdate) or self:getDaysPerPeriod(),
                    tostring(profile.grazingState or "Unknown"),
                    (profile.stockingPressure or 0) * 100,
                    (profile.effectiveWetness or profile.wetness or 0) * 100,
                    (profile.pressureScore or 0) * 100,
                    (profile.poachingRisk or 0) * 100,
                    (profile.poachingPressure or 0) * 100,
                    (profile.lastPoachingDelta or 0) * 100,
                    (profile.lastPoachingMonthlyRate or 0) * 100,
                    tostring(profile.poachingChangeReason or ""),
                    (profile.lastConditionDelta or 0) * 100,
                    self:getProfileConditionMonthlyTrend(profile) * 100,
                    (profile.currentCondition or 0) * 100,
                    tostring(profile.conditionChangeReason or "")
                ))
            end
        end
    end

    if verbose then
        print(string.format("SheepPastureWelfare: Applied daily condition update to %d pasture profile(s)", updatedCount))
    end
end


function SheepPastureWelfare:getRLRMAnimalsForProfile(profile)
    local animals = {}
    for _, animal in pairs(self:getProfileAnimalEntries(profile)) do
        if type(animal.health) == "number" and animal.isDead ~= true
            and (animal.numAnimals == nil or animal.numAnimals > 0) then
            animals[#animals + 1] = animal
        end
    end
    return animals
end

function SheepPastureWelfare:applyMeadowCapacityCaps(verbose, updateContext)
    if g_currentMission ~= nil and not g_currentMission:getIsServer() then return 0 end
    if not self.meadowCapacityCapEnabled then
        if verbose then
            print("SheepPastureWelfare: Meadow capacity cap skipped; disabled")
        end
        return 0
    end

    updateContext = updateContext or "manual"
    local adjustedProfiles = 0

    for _, profile in ipairs(self.profileList) do
        if profile ~= nil then
            local adjustedLitres = self:applyMeadowCapacityCapForProfile(profile)
            if math.abs(adjustedLitres or 0) > 0.01 then
                adjustedProfiles = adjustedProfiles + 1
            end

            if verbose then
                self:printDetailedMeadowDebug(profile, updateContext)
            elseif updateContext == "hourly" and self.hourlyMeadowCapLogEnabled and math.abs(profile.lastMeadowAdjustment or 0) > 0.01 then
                print(string.format(
                    "SheepPastureWelfare: Hourly meadow cap: %s before=%.0fl allowed=%.0fl after=%.0fl delta=%+.0fl factor=%.0f%%",
                    tostring(profile.name),
                    profile.meadowFoodBefore or 0,
                    profile.meadowAllowedFood or 0,
                    profile.meadowFoodAfter or profile.meadowFoodCurrent or 0,
                    profile.lastMeadowAdjustment or 0,
                    (profile.meadowCapacityFactor or 0) * 100
                ))
            end
        end
    end

    return adjustedProfiles
end

function SheepPastureWelfare:applyMeadowCapacityCapForProfile(profile)
    if profile == nil or profile.placeable == nil then
        return 0
    end

    local meadowSpec = profile.placeable.spec_husbandryMeadow
    if meadowSpec == nil or meadowSpec.fillLevels == nil or meadowSpec.capacities == nil then
        self:updateMeadowDebugForProfile(profile, "no meadow spec", 0, 0, 0, 0, 0)
        return 0
    end

    local beforeCurrent, capacity = self:getMeadowFoodTotals(profile.placeable)
    local rawBeforeCurrent, rawCapacity = self:getMeadowFoodTotalsRaw(profile.placeable)
    if capacity <= 0 and rawCapacity > 0 then
        capacity = rawCapacity
    end

    local factor, reason = self:calculateMeadowCapacityFactor(profile)
    local allowed = capacity * factor
    local adjustment = 0

    if capacity > 0 and rawBeforeCurrent > allowed then
        local targetRatio = allowed / rawBeforeCurrent

        for fillTypeIndex, fillLevel in pairs(meadowSpec.fillLevels) do
            local oldLevel = fillLevel or 0
            local newLevel = math.max(0, oldLevel * targetRatio)
            meadowSpec.fillLevels[fillTypeIndex] = newLevel
            adjustment = adjustment + (newLevel - oldLevel)
        end

        if profile.placeable.updateMeadowInfo ~= nil then
            profile.placeable:updateMeadowInfo()
        end

        if profile.placeable.raiseDirtyFlags ~= nil and meadowSpec.dirtyFlag ~= nil then
            profile.placeable:raiseDirtyFlags(meadowSpec.dirtyFlag)
        end
    end

    local afterCurrent = self:getMeadowFoodTotals(profile.placeable)
    self:updateMeadowDebugForProfile(profile, reason, factor, allowed, adjustment, beforeCurrent, afterCurrent)
    return adjustment
end

function SheepPastureWelfare:updateMeadowDebugForProfile(profile, reason, factor, allowed, adjustment, beforeCurrent, afterCurrent)
    if profile == nil then
        return
    end

    local current, capacity
    local rawCurrent, rawCapacity
    if profile.isVirtualPasture == true then
        current = math.max(0, tonumber(profile.externalFeedCurrent) or tonumber(profile.meadowFoodCurrent) or 0)
        capacity = math.max(0, tonumber(profile.externalFeedCapacity) or tonumber(profile.meadowFoodCapacity) or 0)
        rawCurrent = current
        rawCapacity = capacity
    else
        current, capacity = self:getMeadowFoodTotals(profile.placeable)
        rawCurrent, rawCapacity = self:getMeadowFoodTotalsRaw(profile.placeable)
    end
    local calculatedFactor = factor
    local calculatedReason = reason

    if calculatedFactor == nil then
        calculatedFactor, calculatedReason = self:calculateMeadowCapacityFactor(profile)
    end

    if capacity <= 0 and rawCapacity > 0 then
        capacity = rawCapacity
    end

    profile.meadowFoodCurrent = current or rawCurrent or 0
    profile.meadowFoodCapacity = capacity or 0
    profile.meadowCapacityFactor = calculatedFactor or 0
    profile.meadowAllowedFood = allowed or ((capacity or 0) * (profile.meadowCapacityFactor or 0))
    profile.lastMeadowAdjustment = adjustment or 0
    profile.meadowFoodBefore = beforeCurrent or current or rawCurrent or 0
    profile.meadowFoodAfter = afterCurrent or current or rawCurrent or 0
    profile.meadowRawFoodCurrent = rawCurrent or 0
    profile.meadowRawFoodCapacity = rawCapacity or 0
    profile.meadowCapReason = calculatedReason or "meadow cap calculated"
end

function SheepPastureWelfare:printDetailedMeadowDebug(profile, updateContext)
    if profile == nil then
        return
    end

    print(string.format(
        "SheepPastureWelfare: Meadow cap[%s]: %s before=%.0fl allowed=%.0fl after=%.0fl delta=%+.0fl uiCurrent=%.0fl uiCapacity=%.0fl rawCurrent=%.0fl rawCapacity=%.0fl factor=%.0f%% condition=%.0f%% wetness=%.0f%% poaching=%.0f%% stocking=%.0f%% reason='%s'",
        tostring(updateContext or "manual"),
        tostring(profile.name),
        profile.meadowFoodBefore or profile.meadowFoodCurrent or 0,
        profile.meadowAllowedFood or 0,
        profile.meadowFoodAfter or profile.meadowFoodCurrent or 0,
        profile.lastMeadowAdjustment or 0,
        profile.meadowFoodCurrent or 0,
        profile.meadowFoodCapacity or 0,
        profile.meadowRawFoodCurrent or 0,
        profile.meadowRawFoodCapacity or 0,
        (profile.meadowCapacityFactor or 0) * 100,
        (profile.currentCondition or 0) * 100,
        (profile.wetness or 0) * 100,
        (profile.poachingRisk or 0) * 100,
        (profile.stockingPressure or 0) * 100,
        tostring(profile.meadowCapReason or "")
    ))
end

function SheepPastureWelfare:getMeadowFoodTotals(placeable)
    if placeable == nil or placeable.spec_husbandryMeadow == nil then
        return 0, 0
    end

    local meadowSpec = placeable.spec_husbandryMeadow

    if meadowSpec.info ~= nil then
        return meadowSpec.info.value or 0, meadowSpec.info.capacity or 0
    end

    return self:getMeadowFoodTotalsRaw(placeable)
end

function SheepPastureWelfare:getMeadowFoodTotalsRaw(placeable)
    if placeable == nil or placeable.spec_husbandryMeadow == nil then
        return 0, 0
    end

    local meadowSpec = placeable.spec_husbandryMeadow
    local current = 0
    local capacity = 0

    if meadowSpec.fillLevels ~= nil then
        for _, fillLevel in pairs(meadowSpec.fillLevels) do
            current = current + (fillLevel or 0)
        end
    end

    if meadowSpec.capacities ~= nil then
        for _, cap in pairs(meadowSpec.capacities) do
            capacity = capacity + (cap or 0)
        end
    end

    return current, capacity
end

function SheepPastureWelfare:calculateMeadowCapacityFactor(profile)
    if profile == nil then
        return 1.0, "no profile"
    end

    local condition = self.clamp(profile.currentCondition or 0.75, 0.0, 1.0)
    local wetness = self.clamp(profile.effectiveWetness or profile.wetness or 0.0, 0.0, 1.0)
    local drainage = self.clamp(profile.drainageLevel or 0.0, 0.0, 1.0)
    local poaching = self.clamp(profile.poachingRisk or 0.0, 0.0, 1.0)
    local stocking = self.clamp(profile.stockingPressure or 0.0, 0.0, 3.0)

    -- Treat 75% condition as a broadly healthy baseline so existing pastures do
    -- not immediately lose 25% of their meadow food just because the initial max
    -- condition is around 75%. Below that, available meadow is gradually capped.
    local conditionFactor = 1.0
    if condition < 0.75 then
        conditionFactor = 0.15 + ((condition / 0.75) * 0.85)
    end

    local poachingPenalty = poaching * 0.18
    local wetPressurePenalty = 0.0
    if wetness > 0.65 and stocking > 0 then
        wetPressurePenalty = (wetness - 0.65) * self.clamp(stocking, 0.0, 1.5) * 0.12
    end

    local factor = self.clamp(conditionFactor - poachingPenalty - wetPressurePenalty, 0.10, 1.0)
    local reasons = {}

    table.insert(reasons, string.format("condition %.0f%%", condition * 100))

    if poachingPenalty > 0.01 then
        table.insert(reasons, string.format("poaching %.0f%%", poaching * 100))
    end

    if wetPressurePenalty > 0.01 then
        table.insert(reasons, "wet ground under hoof pressure")
    end

    if drainage > 0.01 then
        table.insert(reasons, string.format("drainage %.0f%%", drainage * 100))
    end

    return factor, table.concat(reasons, ", ")
end

function SheepPastureWelfare:updateWeatherDrivenWetness(verbose, updateContext)
    if not self.weatherWetnessEnabled or self.wetnessProviderMode == "manual" then
        if verbose then
            print("SheepPastureWelfare: Weather wetness update skipped; provider mode is manual")
        end
        return 0
    end

    updateContext = updateContext or "manual"

    local provider = self:getResolvedWetnessProvider()

    if provider == nil then
        if verbose then
            print("SheepPastureWelfare: Weather wetness update skipped; no available wetness provider")
        end
        return 0
    end

    local updatedCount = 0

    for _, profile in ipairs(self.profileList) do
        if profile ~= nil then
            local oldWetness = profile.wetness or 0
            local newWetness, reason, resolvedProvider = self:calculateWeatherWetnessForProfile(profile, provider)

            if newWetness ~= nil then
                profile.wetness = SheepPastureWelfare.clamp(newWetness, 0.0, 1.0)
                profile.lastWetnessDelta = profile.wetness - oldWetness
                profile.wetnessSource = resolvedProvider or provider
                profile.wetnessChangeReason = reason or resolvedProvider or provider
                profile:refreshDynamicValues(self)
                updatedCount = updatedCount + 1

                if verbose then
                    print(string.format(
                        "SheepPastureWelfare: Weather wetness update: %s source=%s old=%.0f%% new=%.0f%% delta=%+.1f%% reason='%s'",
                        tostring(profile.name),
                        tostring(profile.wetnessSource or resolvedProvider or provider),
                        oldWetness * 100,
                        (profile.wetness or 0) * 100,
                        (profile.lastWetnessDelta or 0) * 100,
                        tostring(profile.wetnessChangeReason or "")
                    ))
                elseif updateContext == "hourly" and self.hourlyWetnessLogEnabled then
                    print(string.format(
                        "SheepPastureWelfare: Hourly wetness: %s source=%s old=%.0f%% new=%.0f%% delta=%+.1f%% reason='%s'",
                        tostring(profile.name),
                        tostring(profile.wetnessSource or resolvedProvider or provider),
                        oldWetness * 100,
                        (profile.wetness or 0) * 100,
                        (profile.lastWetnessDelta or 0) * 100,
                        tostring(profile.wetnessChangeReason or "")
                    ))
                end
            elseif verbose then
                print(string.format(
                    "SheepPastureWelfare: Weather wetness update skipped for %s using source=%s reason='%s'",
                    tostring(profile.name),
                    tostring(provider),
                    tostring(reason or "no value")
                ))
            end
        end
    end

    return updatedCount
end

function SheepPastureWelfare:normaliseProviderWetness(rawWetness, source)
    local raw = self.clamp(tonumber(rawWetness) or 0, 0, 1)
    local sourceId = string.lower(tostring(source or ""))
    local usesCompressedMoistureSystemScale = string.find(
        sourceId,
        "moisturesystem",
        1,
        true
    ) ~= nil

    if not usesCompressedMoistureSystemScale then
        return raw
    end

    -- Moisture System's practical pasture range is compressed: prolonged rain on
    -- the test map plateaued close to 50%. Map that provider range onto SPW's
    -- 0..1 ground-vulnerability scale while preserving dry and lightly damp values.
    local points = {
        {0.00, 0.00},
        {0.10, 0.10},
        {0.20, 0.25},
        {0.30, 0.42},
        {0.40, 0.60},
        {0.50, 0.75},
        {0.60, 0.86},
        {0.70, 0.93},
        {1.00, 1.00}
    }

    for i = 2, #points do
        local lower = points[i - 1]
        local upper = points[i]
        if raw <= upper[1] then
            local span = upper[1] - lower[1]
            local interpolation = span > 0 and ((raw - lower[1]) / span) or 0
            return self.clamp(
                lower[2] + ((upper[2] - lower[2]) * interpolation),
                0,
                1
            )
        end
    end

    return 1
end

function SheepPastureWelfare:getResolvedWetnessProvider()
    local mode = self.wetnessProviderMode or "auto"

    if mode == "manual" then
        return nil
    end

    if mode == "baseGame" then
        return "baseGame"
    end

    if mode == "moistureSystem" then
        if self:hasSharedRawMoistureProvider("MoistureSystem.raw") then
            return "MoistureSystem.raw"
        end
        if self:hasMoistureSystemProvider() then
            return "moistureSystemDirect"
        end
        return nil
    end

    if mode == "realisticWaterSoilManagement" or mode == "rwsm" then
        if self:hasSharedRawMoistureProvider("RealisticWaterSoilManagement.raw") then
            return "RealisticWaterSoilManagement.raw"
        end
        return nil
    end

    -- Auto mode prefers the richer local physical state. Provider priority is
    -- resolved by the shared registry: RWSM first, Moisture System second.
    if self:hasSharedRawMoistureProvider() then
        return "sharedRawMoisture"
    end

    -- Compatibility fallback while the adapter layer is being proven.
    if self:hasMoistureSystemProvider() then
        return "moistureSystemDirect"
    end

    return "baseGame"
end

function SheepPastureWelfare:hasSharedRawMoistureProvider(providerId)
    if g_derwenFarming == nil then
        return false
    end

    local context = {diagnostic = true, capability = "environment.moisture.raw"}
    if providerId == nil then
        return g_derwenFarming:resolveProvider(
            "environment.moisture.raw",
            context,
            1
        ) ~= nil
    end

    local providers = g_derwenFarming:getProviders("environment.moisture.raw", true)
    for _, entry in ipairs(providers or {}) do
        if entry.providerId == providerId and entry.enabled == true then
            if g_derwenFarming:_providerSupports(entry, context) then
                return true
            end
        end
    end
    return false
end

function SheepPastureWelfare:hasMoistureSystemProvider()
    return g_currentMission ~= nil
        and g_currentMission.MoistureSystem ~= nil
        and g_currentMission.MoistureSystem.getMoistureAtPosition ~= nil
end

function SheepPastureWelfare:calculateWeatherWetnessForProfile(profile, provider)
    profile.rwsmEnvironment = nil -- never retain a failed or replaced provider snapshot
    if provider == "sharedRawMoisture"
        or provider == "MoistureSystem.raw"
        or provider == "RealisticWaterSoilManagement.raw" then
        local preferredProvider = provider ~= "sharedRawMoisture" and provider or nil
        local wetness, reason, resolvedProvider = self:calculateSharedRawMoistureWetness(
            profile,
            preferredProvider
        )
        if wetness ~= nil then
            return wetness, reason, resolvedProvider
        end

        -- Preserve the established integration as a compatibility fallback.
        if self:hasMoistureSystemProvider() then
            return self:calculateMoistureSystemWetness(profile)
        end

        if (self.wetnessProviderMode or "auto") == "auto" then
            local fallbackWetness, fallbackReason = self:calculateBaseGameWeatherWetness(profile)
            return fallbackWetness, fallbackReason, "baseGame"
        end
        return nil, reason or "shared raw moisture provider unavailable", resolvedProvider
    end

    if provider == "moistureSystem" or provider == "moistureSystemDirect" then
        return self:calculateMoistureSystemWetness(profile)
    end

    if provider == "baseGame" then
        local wetness, reason = self:calculateBaseGameWeatherWetness(profile)
        return wetness, reason, "baseGame"
    end

    return nil, "unknown provider", provider
end

function SheepPastureWelfare:calculateSharedRawMoistureWetness(profile, preferredProviderId)
    if g_derwenFarming == nil then
        return nil, "shared integration API unavailable", preferredProviderId
    end

    local x, z = self:getProfileWorldPosition(profile)
    if x == nil or z == nil then
        return nil, "missing pasture position", preferredProviderId
    end

    local context = {
        x = x,
        z = z,
        worldX = x,
        worldZ = z,
        profileId = profile ~= nil and profile.placeableId or nil,
        farmId = profile ~= nil and profile.farmId or nil
    }

    local ok, state, providerId, errorText
    if preferredProviderId ~= nil then
        ok, state, providerId, errorText = g_derwenFarming:callProvider(
            "environment.moisture.raw",
            preferredProviderId,
            "getMoistureState",
            nil,
            context
        )
    else
        ok, state, providerId, errorText = g_derwenFarming:call(
            "environment.moisture.raw",
            "getMoistureState",
            nil,
            context
        )

        -- If the preferred RWSM provider failed during the call rather than its
        -- availability check, try the second registered external provider once.
        if not ok and providerId ~= "MoistureSystem.raw" then
            local fallbackOk, fallbackState, fallbackProviderId, fallbackError =
                g_derwenFarming:callProvider(
                    "environment.moisture.raw",
                    "MoistureSystem.raw",
                    "getMoistureState",
                    nil,
                    context
                )
            if fallbackOk then
                ok = fallbackOk
                state = fallbackState
                providerId = fallbackProviderId
                errorText = nil
            elseif errorText == nil then
                errorText = fallbackError
            end
        end
    end

    if not ok or type(state) ~= "table" then
        return nil, tostring(errorText or "raw moisture provider returned no state"), providerId
    end

    local rawWetness = tonumber(state.rawWetness01)
        or tonumber(state.effectiveWetness01)
        or tonumber(state.saturation01)
    if rawWetness == nil then
        return nil, "raw moisture snapshot contained no wetness value", providerId
    end

    if providerId == "RealisticWaterSoilManagement.raw" then
        profile.rwsmEnvironment = state
        -- Preserve traffic/memory readings in the snapshot, but drive pasture
        -- wetness from actual surface saturation, consistently with the soil HUD.
        rawWetness = tonumber(state.surfaceSaturation01) or tonumber(state.saturation01) or rawWetness
    end
    rawWetness = self.clamp(rawWetness, 0, 1)
    local oldWetness = profile.wetness or rawWetness
    local smoothingFactor = self.clamp(tonumber(state.smoothingFactor) or 0.60, 0.05, 1)
    local newWetness = oldWetness + ((rawWetness - oldWetness) * smoothingFactor)
    local drainage = self.clamp(profile.drainageLevel or 0, 0, 1)

    local providerName = tostring(state.providerName or providerId or "raw moisture provider")
    local details = string.format("%s local wetness %.0f%%", providerName, rawWetness * 100)
    if providerId == "RealisticWaterSoilManagement.raw" then
        details = string.format(
            "%s surface saturation %.0f%% (API saturation %.0f%%, surface memory %.0f%%)",
            providerName,
            rawWetness * 100,
            self.clamp(tonumber(state.saturation01) or rawWetness, 0, 1) * 100,
            self.clamp(tonumber(state.surfaceWetnessMemory01) or 0, 0, 1) * 100
        )
    end

    if drainage > 0.01 and providerId ~= "RealisticWaterSoilManagement.raw" then
        details = details .. "; drainage applies to effective wetness"
    end

    return newWetness, details, providerId
end

function SheepPastureWelfare:calculateMoistureSystemWetness(profile)
    if not self:hasMoistureSystemProvider() then
        return nil, "MoistureSystem unavailable"
    end

    local x, z = self:getProfileWorldPosition(profile)
    if x == nil or z == nil then
        return nil, "missing pasture position"
    end

    local moisture = g_currentMission.MoistureSystem:getMoistureAtPosition(x, z)
    if moisture == nil then
        return nil, "MoistureSystem returned nil"
    end

    moisture = SheepPastureWelfare.clamp(moisture, 0.0, 1.0)

    local drainage = SheepPastureWelfare.clamp(profile.drainageLevel or 0.0, 0.0, 1.0)

    -- Keep profile.wetness as the smoothed raw provider reading. Provider
    -- normalisation and drainage are applied once, later, to effectiveWetness.
    local oldWetness = profile.wetness or moisture
    local newWetness = oldWetness + ((moisture - oldWetness) * 0.60)

    if drainage > 0.01 then
        return newWetness,
            string.format("MoistureSystem direct sample %.0f%%; drainage applies to effective wetness", moisture * 100),
            "moistureSystemDirect"
    end

    return newWetness,
        string.format("MoistureSystem direct sample %.0f%%", moisture * 100),
        "moistureSystemDirect"
end

function SheepPastureWelfare:calculateBaseGameWeatherWetness(profile)
    local oldWetness = profile.wetness or 0
    local weatherInfo = self:getBaseGameWeatherInfo()

    local delta = 0.0
    local effects = {}
    local effectClass = "drying"

    local rates = self.genericWetnessRates or {}

    -- The fallback provider deliberately focuses on pasture effect, not exact
    -- weather labels. EasyDevControls/Giants weather names do not always map
    -- cleanly to what the player sees, but the pasture only needs to know
    -- whether conditions are adding wetness, drying it, or slowing drying.
    if weatherInfo.isRaining then
        delta = delta + (rates.rain or 0.035)
        table.insert(effects, "wetting: rain signal")
    end

    if weatherInfo.isThunder then
        delta = delta + (rates.thunder or 0.015)
        table.insert(effects, "wetting: heavy rain signal")
    end

    if weatherInfo.isHailing then
        delta = delta + (rates.hail or 0.030)
        table.insert(effects, "wetting: hail signal")
    end

    if weatherInfo.isSnowing then
        delta = delta + (rates.snow or 0.018)
        table.insert(effects, "snow/frozen wetness signal")
    end

    if delta > 0 then
        effectClass = "wetting"

        -- Saturated ground still gets wetter during bad weather, but less sharply.
        if oldWetness > 0.75 then
            delta = delta * 0.55
            table.insert(effects, "saturation reduced")
        elseif oldWetness > 0.55 then
            delta = delta * 0.75
            table.insert(effects, "high wetness reduced")
        end
    else
        local drying = rates.drying or 0.015

        if weatherInfo.isWinter then
            drying = rates.dryingWinter or 0.008
            effectClass = "slowDrying"
            table.insert(effects, "slow drying: winter/cold season")
        elseif weatherInfo.isSunOn then
            drying = rates.dryingSun or 0.022
            effectClass = "drying"
            table.insert(effects, "drying: sun/clear signal")
        else
            effectClass = "drying"
            table.insert(effects, "drying: generic dry conditions")
        end

        delta = delta - drying
    end

    local drainage = SheepPastureWelfare.clamp(profile.drainageLevel or 0.0, 0.0, 1.0)
    if drainage > 0.01 then
        if delta > 0 then
            delta = delta * (1.0 - (drainage * 0.45))
            table.insert(effects, string.format("drainage %.0f%% reduced wetting", drainage * 100))
        elseif delta < 0 then
            delta = delta * (1.0 + (drainage * 0.35))
            table.insert(effects, string.format("drainage %.0f%% helped drying", drainage * 100))
        end
    end

    local newWetness = SheepPastureWelfare.clamp(oldWetness + delta, 0.0, 1.0)

    local reason = string.format(
        "base-game effect=%s, %s, tuning=%s",
        tostring(effectClass),
        table.concat(effects, ", "),
        tostring(self.wetnessTuningName or "genericAverage")
    )

    return newWetness, reason
end

function SheepPastureWelfare:getBaseGameWeatherInfo()
    local info = {
        weatherType = nil,
        weatherTypeName = "unknown",
        isRaining = false,
        isSnowing = false,
        isHailing = false,
        isThunder = false,
        isCloudy = false,
        isSunOn = false,
        isWinter = false
    }

    if g_currentMission == nil or g_currentMission.environment == nil then
        return info
    end

    local environment = g_currentMission.environment
    local weather = environment.weather

    info.isSunOn = environment.isSunOn == true
    info.isWinter = Season ~= nil and Season.WINTER ~= nil and environment.currentSeason == Season.WINTER

    if weather ~= nil then
        if weather.getIsRaining ~= nil then
            info.isRaining = weather:getIsRaining() == true
        end

        if weather.getCurrentWeatherType ~= nil then
            info.weatherType = weather:getCurrentWeatherType()
        end
    end

    if WeatherType ~= nil and info.weatherType ~= nil then
        if WeatherType.RAIN ~= nil and info.weatherType == WeatherType.RAIN then
            info.isRaining = true
        end

        if WeatherType.THUNDER ~= nil and info.weatherType == WeatherType.THUNDER then
            info.isRaining = true
            info.isThunder = true
        end

        if WeatherType.SNOW ~= nil and info.weatherType == WeatherType.SNOW then
            info.isSnowing = true
        end

        if WeatherType.HAIL ~= nil and info.weatherType == WeatherType.HAIL then
            info.isHailing = true
        end

        if WeatherType.CLOUDY ~= nil and info.weatherType == WeatherType.CLOUDY then
            info.isCloudy = true
        end

        if WeatherType.PARTIALLY_CLOUDY ~= nil and info.weatherType == WeatherType.PARTIALLY_CLOUDY then
            info.isCloudy = true
        end
    end

    info.weatherTypeName = self:getWeatherTypeName(info.weatherType)

    return info
end

function SheepPastureWelfare:getWeatherTypeName(weatherType)
    if weatherType == nil or WeatherType == nil then
        return tostring(weatherType)
    end

    if WeatherType.SUN ~= nil and weatherType == WeatherType.SUN then
        return "SUN"
    elseif WeatherType.PARTIALLY_CLOUDY ~= nil and weatherType == WeatherType.PARTIALLY_CLOUDY then
        return "PARTIALLY_CLOUDY"
    elseif WeatherType.CLOUDY ~= nil and weatherType == WeatherType.CLOUDY then
        return "CLOUDY"
    elseif WeatherType.RAIN ~= nil and weatherType == WeatherType.RAIN then
        return "RAIN"
    elseif WeatherType.SNOW ~= nil and weatherType == WeatherType.SNOW then
        return "SNOW"
    elseif WeatherType.HAIL ~= nil and weatherType == WeatherType.HAIL then
        return "HAIL"
    elseif WeatherType.TWISTER ~= nil and weatherType == WeatherType.TWISTER then
        return "TWISTER"
    elseif WeatherType.THUNDER ~= nil and weatherType == WeatherType.THUNDER then
        return "THUNDER"
    end

    return tostring(weatherType)
end

function SheepPastureWelfare:getProfileWorldPosition(profile)
    if profile == nil then
        return nil, nil
    end

    if profile.isVirtualPasture == true then
        return tonumber(profile.originX), tonumber(profile.originZ)
    end

    if profile.placeable == nil then
        return nil, nil
    end

    local placeable = profile.placeable
    local node = placeable.rootNode

    if node == nil and placeable.components ~= nil and placeable.components[1] ~= nil then
        node = placeable.components[1].node
    end

    if node ~= nil and node ~= 0 then
        local x, _, z = getWorldTranslation(node)
        return x, z
    end

    return nil, nil
end

function SheepPastureWelfare:getDaysPerPeriod()
    local mission = g_currentMission
    local environment = mission ~= nil and mission.environment or nil
    local missionInfo = mission ~= nil and mission.missionInfo or nil

    local daysPerPeriod = tonumber(environment ~= nil and environment.daysPerPeriod or nil)
        or tonumber(environment ~= nil and environment.plannedDaysPerPeriod or nil)
        or tonumber(missionInfo ~= nil and missionInfo.plannedDaysPerPeriod or nil)
        or tonumber(missionInfo ~= nil and missionInfo.daysPerPeriod or nil)
        or 1

    return math.max(1, math.floor(daysPerPeriod + 0.5))
end

function SheepPastureWelfare:getProfileConditionMonthlyTrend(profile)
    if profile == nil then
        return 0.0
    end

    local monthly = tonumber(profile.lastConditionMonthlyRate)
    if monthly ~= nil then
        return monthly
    end

    local daysPerPeriod = math.max(1, tonumber(profile.daysPerPeriodAtLastUpdate) or self:getDaysPerPeriod())
    return (tonumber(profile.lastConditionDelta) or 0.0) * daysPerPeriod
end

function SheepPastureWelfare:getCurrentDay()
    if g_currentMission ~= nil and g_currentMission.environment ~= nil then
        if g_currentMission.environment.currentDay ~= nil then
            return g_currentMission.environment.currentDay
        end

        if g_currentMission.environment.currentMonotonicDay ~= nil then
            return g_currentMission.environment.currentMonotonicDay
        end
    end

    return 0
end


function SheepPastureWelfare:getCurrentHour()
    if g_currentMission ~= nil and g_currentMission.environment ~= nil then
        if g_currentMission.environment.currentHour ~= nil then
            return g_currentMission.environment.currentHour
        end
    end

    return -1
end

function SheepPastureWelfare:getProfileForPlaceable(placeable)
    local placeableId = PastureProfile.getPlaceableId(placeable)

    if placeableId == nil then
        return nil
    end

    return self.profilesByPlaceableId[placeableId]
end


local function spwGrazingText(key, fallback)
    if g_i18n ~= nil and g_i18n.getText ~= nil then
        local ok, value = pcall(g_i18n.getText, g_i18n, key)
        if ok and type(value) == "string" and value ~= "" and value ~= key then
            return value
        end
    end
    return fallback
end

local function spwGrazingPercent(value, maxValue)
    return string.format("%.0f%%", SheepPastureWelfare.clamp(tonumber(value) or 0, 0, tonumber(maxValue) or 1) * 100)
end

local function spwGrazingShelterBand(value)
    value = SheepPastureWelfare.clamp(tonumber(value) or 0, 0, 1)
    if value >= 0.75 then return "Excellent" end
    if value >= 0.50 then return "Good" end
    if value >= 0.25 then return "Limited" end
    return "Poor"
end

function SheepPastureWelfare:getVirtualPastureIdentity(providerId, session)
    providerId = tostring(providerId or "unknown")
    session = session or {}
    local farmId = math.max(0, math.floor(tonumber(session.farmId) or 0))

    if providerId == "GoldenHoof" then
        return string.format("virtual:GoldenHoof:%d:field:%d", farmId, math.floor(tonumber(session.fieldId) or 0))
    end

    if session.isPaddock == true or session.locationType == "paddock" then
        local parts = {}
        for _, point in ipairs(session.polygon or {}) do
            local qx = math.floor((tonumber(point.x) or 0) * 10 + 0.5)
            local qz = math.floor((tonumber(point.z) or 0) * 10 + 0.5)
            parts[#parts + 1] = string.format("%d:%d", qx, qz)
        end
        table.sort(parts)
        local hash = 5381
        local joined = table.concat(parts, "|")
        for i = 1, #joined do
            hash = (hash * 33 + string.byte(joined, i)) % 2147483647
        end
        if #parts == 0 then
            hash = math.abs(math.floor(tonumber(session.paddockId) or tonumber(session.fieldId) or 0))
        end
        return string.format("virtual:FreeformPastures:%d:paddock:%d", farmId, hash)
    end

    return string.format("virtual:FreeformPastures:%d:field:%d", farmId, math.floor(tonumber(session.fieldId) or 0))
end

function SheepPastureWelfare:getVirtualPastureName(providerId, session)
    if tostring(providerId) == "GoldenHoof" then
        return string.format("Golden Hoof field %s", tostring(session ~= nil and session.fieldId or "?"))
    end
    if session ~= nil and (session.isPaddock == true or session.locationType == "paddock") then
        return string.format("Freeform paddock %s", tostring(session.paddockId or math.abs(tonumber(session.fieldId) or 0)))
    end
    return string.format("Freeform grass field %s", tostring(session ~= nil and session.fieldId or "?"))
end

function SheepPastureWelfare:addVirtualProfile(profile)
    if profile == nil or profile.placeableId == nil then
        return nil
    end
    self.virtualProfilesById = self.virtualProfilesById or {}
    self.virtualProfileList = self.virtualProfileList or {}
    self.profilesByPlaceableId = self.profilesByPlaceableId or {}
    self.profileList = self.profileList or {}

    if self.virtualProfilesById[profile.placeableId] == nil then
        self.virtualProfilesById[profile.placeableId] = profile
        self.virtualProfileList[#self.virtualProfileList + 1] = profile
    end
    if self.profilesByPlaceableId[profile.placeableId] == nil then
        self.profilesByPlaceableId[profile.placeableId] = profile
        self.profileList[#self.profileList + 1] = profile
    end
    return profile
end

function SheepPastureWelfare:getAnimalEntryCount(animal)
    if animal == nil then return 0 end
    if animal.getNumAnimals ~= nil then
        local ok, value = pcall(animal.getNumAnimals, animal)
        if ok and tonumber(value) ~= nil then return math.max(0, tonumber(value)) end
    end
    if tonumber(animal.numAnimals) ~= nil then return math.max(0, tonumber(animal.numAnimals)) end
    return 1
end

function SheepPastureWelfare:getAnimalEntrySubTypeName(animal)
    if animal == nil then return "" end
    local subType = nil
    if animal.getSubType ~= nil then
        local ok, value = pcall(animal.getSubType, animal)
        if ok then subType = value end
    end
    if subType == nil and type(animal.subType) == "table" then subType = animal.subType end
    if type(subType) == "table" then
        return tostring(subType.name or subType.typeName or animal.subTypeName or ""):upper()
    end
    return tostring(animal.subTypeName or animal.subType or ""):upper()
end

function SheepPastureWelfare:getAnimalEntryAgeMonths(animal)
    if animal == nil then return 0 end
    if animal.getAge ~= nil then
        local ok, value = pcall(animal.getAge, animal)
        if ok and tonumber(value) ~= nil then return math.max(0, tonumber(value)) end
    end
    return math.max(0, tonumber(animal.age) or tonumber(animal.monthsOld) or 0)
end

function SheepPastureWelfare:getAnimalStandardSheepEquivalentDetails(animal)
    if animal == nil then
        return {
            count = 0,
            equivalent = 0,
            factor = 0,
            source = "none",
            subTypeName = "UNKNOWN",
            ageMonths = 0
        }
    end

    local count = self:getAnimalEntryCount(animal)
    local subTypeName = self:getAnimalEntrySubTypeName(animal)
    local isGoat = subTypeName:find("GOAT", 1, true) ~= nil
    local referenceWeight = isGoat and 55 or 65
    local weight = tonumber(animal.weight)
    local age = self:getAnimalEntryAgeMonths(animal)
    local gender = tostring(animal.gender or ""):lower()
    local factor = 0
    local source = "none"

    local subType = nil
    if animal.getSubType ~= nil then
        local ok, value = pcall(animal.getSubType, animal)
        if ok then subType = value end
    end
    if subType == nil and type(animal.subType) == "table" then subType = animal.subType end

    if count > 0 then
        -- RLRM individual liveweight is the best hoof-load proxy when available.
        if weight ~= nil and weight > 2 and weight < 250 then
            factor = self.clamp(weight / referenceWeight, 0.30, 1.40)
            source = "RLRM liveweight"
        else
            if age < 6 then
                factor = 0.45
            elseif age < 12 then
                factor = 0.65
            elseif age < 18 then
                factor = 0.85
            else
                factor = 1.00
            end

            if gender == "male" or subTypeName:find("RAM", 1, true) ~= nil then
                factor = factor * 1.10
            elseif isGoat then
                factor = factor * 0.90
            end
            source = "age/subtype fallback"
        end
    end

    local animalName = ""
    if animal.getName ~= nil then
        local ok, value = pcall(animal.getName, animal)
        if ok and value ~= nil then animalName = tostring(value) end
    elseif animal.name ~= nil then
        animalName = tostring(animal.name)
    end

    return {
        count = math.max(0, count),
        equivalent = math.max(0, count * factor),
        factor = math.max(0, factor),
        source = source,
        subTypeName = subTypeName ~= "" and subTypeName or "UNKNOWN",
        ageMonths = age,
        gender = gender ~= "" and gender or tostring(subType ~= nil and subType.gender or "unknown"),
        weightKg = weight,
        targetWeightKg = tonumber(animal.targetWeight) or tonumber(subType ~= nil and subType.targetWeight),
        referenceWeightKg = referenceWeight,
        name = animalName,
        uniqueId = animal.uniqueId ~= nil and tostring(animal.uniqueId) or "",
        isPregnant = animal.isPregnant == true,
        isLactating = animal.isLactating == true
    }
end

function SheepPastureWelfare:calculateAnimalStandardSheepEquivalent(animal)
    local details = self:getAnimalStandardSheepEquivalentDetails(animal)
    return details.equivalent or 0
end

function SheepPastureWelfare:getProfileAnimalEntries(profile)
    local animals = {}
    if profile == nil then return animals end

    if profile.isVirtualPasture == true and type(profile.externalAnimals) == "table" then
        for _, animal in pairs(profile.externalAnimals) do
            if animal ~= nil and animal.isDead ~= true then animals[#animals + 1] = animal end
        end
        return animals
    end

    local placeable = profile.placeable
    local spec = placeable ~= nil and placeable.spec_husbandryAnimals or nil
    local clusterSystem = spec ~= nil and spec.clusterSystem or nil
    if clusterSystem == nil then return animals end

    local entries = nil
    if clusterSystem.getAnimals ~= nil then
        local ok, value = pcall(clusterSystem.getAnimals, clusterSystem)
        if ok then entries = value end
    end
    if entries == nil and clusterSystem.getClusters ~= nil then
        local ok, value = pcall(clusterSystem.getClusters, clusterSystem)
        if ok then entries = value end
    end
    entries = entries or clusterSystem.animals or clusterSystem.clusters
    for _, animal in pairs(entries or {}) do
        if animal ~= nil and animal.isDead ~= true then animals[#animals + 1] = animal end
    end
    return animals
end

function SheepPastureWelfare:getProfileStandardSheepEquivalentBreakdown(profile)
    local rows = {}
    local total = 0
    for index, animal in ipairs(self:getProfileAnimalEntries(profile)) do
        local details = self:getAnimalStandardSheepEquivalentDetails(animal)
        local demand, nativeDemand = self:calculateAnimalDailyFoodDemand(animal)
        details.index = index
        details.dailyFoodDemandLitres = math.max(0, tonumber(demand) or 0)
        details.dailyFoodDemandSource = nativeDemand and "native animal input" or (self.isAlpacaAnimal ~= nil and self:isAlpacaAnimal(animal) and "alpaca native demand unavailable" or "SSE fallback")
        rows[#rows + 1] = details
        total = total + math.max(0, tonumber(details.equivalent) or 0)
    end
    if total <= 0 then
        total = math.max(0, tonumber(profile ~= nil and profile.numSheep) or 0)
    end
    return rows, total
end

function SheepPastureWelfare:calculateProfileStandardSheepEquivalents(profile)
    local _, total = self:getProfileStandardSheepEquivalentBreakdown(profile)
    return total
end

function SheepPastureWelfare:calculateAnimalDailyFoodDemand(animal)
    if animal == nil then return 0, false end
    local count = math.max(1, self:getAnimalEntryCount(animal))

    if animal.getInput ~= nil then
        local ok, foodPerHour = pcall(animal.getInput, animal, "food")
        if ok and tonumber(foodPerHour) ~= nil and tonumber(foodPerHour) >= 0 then
            return tonumber(foodPerHour) * 24 * count, true
        end
    end

    local subType = nil
    if animal.getSubType ~= nil then
        local ok, value = pcall(animal.getSubType, animal)
        if ok then subType = value end
    elseif type(animal.subType) == "table" then
        subType = animal.subType
    end
    local foodCurve = subType ~= nil and subType.input ~= nil and subType.input.food or nil
    if foodCurve ~= nil and foodCurve.get ~= nil then
        local ok, daily = pcall(foodCurve.get, foodCurve, self:getAnimalEntryAgeMonths(animal))
        if ok and tonumber(daily) ~= nil then return math.max(0, tonumber(daily)) * count, true end
    end

    return self:calculateAnimalStandardSheepEquivalent(animal) * 100, false
end

function SheepPastureWelfare:calculateProfileDailyFoodDemand(profile)
    if profile == nil then return 0, "none" end
    if profile.isVirtualPasture == true and (tonumber(profile.externalDailyFoodDemandLitres) or 0) > 0 then
        return math.max(0, tonumber(profile.externalDailyFoodDemandLitres)), tostring(profile.externalDailyFoodDemandSource or "provider native demand")
    end

    local total = 0
    local nativeCount = 0
    for _, animal in ipairs(self:getProfileAnimalEntries(profile)) do
        local demand, native = self:calculateAnimalDailyFoodDemand(animal)
        total = total + math.max(0, tonumber(demand) or 0)
        if native then nativeCount = nativeCount + 1 end
    end
    if total <= 0 then total = math.max(0, tonumber(profile.standardSheepEquivalents) or tonumber(profile.numSheep) or 0) * 100 end
    return total, nativeCount > 0 and string.format("native animal demand (%d entries)", nativeCount) or "standard-equivalent fallback"
end

function SheepPastureWelfare:calculateForagePressure(profile)
    if profile == nil or (profile.numSheep or 0) <= 0 then return 0, 0, 0, "none" end

    local tuning = self.TUNING ~= nil and self.TUNING.forage or {}
    local plentifulDays = tonumber(tuning.plentifulDays) or 21
    local comfortableDays = tonumber(tuning.comfortableDays) or 14
    local adequateDays = tonumber(tuning.adequateDays) or 7
    local shortDays = tonumber(tuning.shortDays) or 3
    local criticalDays = tonumber(tuning.criticalDays) or 1
    local comfortablePressure = tonumber(tuning.comfortablePressure) or 0.15
    local adequatePressure = tonumber(tuning.adequatePressure) or 0.40
    local shortPressure = tonumber(tuning.shortPressure) or 0.75
    local criticalPressure = tonumber(tuning.criticalPressure) or 1.10
    local emptyExtraPressure = tonumber(tuning.emptyExtraPressure) or 0.50

    local dailyDemand, demandSource = self:calculateProfileDailyFoodDemand(profile)
    local currentFood = 0
    if profile.isVirtualPasture == true then
        currentFood = math.max(0, tonumber(profile.externalSustainableForageRemainingLitres) or tonumber(profile.externalFeedCurrent) or 0)
    else
        -- Husbandry welfare continues to count both meadow and supplementary feed.
        -- Residual-sward pressure is a separate provider-only land calculation.
        currentFood = math.max(0, tonumber(profile.meadowFoodCurrent) or 0) + math.max(0, tonumber(profile.supplementaryFoodCurrent) or 0)
    end
    local days = dailyDemand > 0 and currentFood / dailyDemand or 0

    local pressure = 0
    if days >= plentifulDays then
        pressure = 0
    elseif days >= comfortableDays then
        pressure = ((plentifulDays - days) / math.max(0.001, plentifulDays - comfortableDays)) * comfortablePressure
    elseif days >= adequateDays then
        pressure = comfortablePressure + ((comfortableDays - days) / math.max(0.001, comfortableDays - adequateDays)) * (adequatePressure - comfortablePressure)
    elseif days >= shortDays then
        pressure = adequatePressure + ((adequateDays - days) / math.max(0.001, adequateDays - shortDays)) * (shortPressure - adequatePressure)
    elseif days >= criticalDays then
        pressure = shortPressure + ((shortDays - days) / math.max(0.001, shortDays - criticalDays)) * (criticalPressure - shortPressure)
    else
        pressure = criticalPressure + (criticalDays - math.max(0, days)) * emptyExtraPressure
    end

    return self.clamp(pressure, 0, tonumber(tuning.maximumPressure) or 1.6), math.max(0, days), dailyDemand, demandSource
end

function SheepPastureWelfare:calculateResidualSwardPressure(profile)
    local tuning = self.TUNING ~= nil and self.TUNING.sward or {}
    if tuning.enabled == false or profile == nil then
        return 1.0, 0.0, "Not available", false, 0, 0
    end

    local remaining = tonumber(profile.externalPhysicalForageRemainingLitres)
    local capacity = tonumber(profile.externalPhysicalForageCapacityLitres)
    if profile.isVirtualPasture ~= true then
        remaining, capacity = self:getMeadowFoodTotalsRaw(profile.placeable)
    end
    if remaining == nil or capacity == nil or capacity <= 0 then
        return 1.0, 0.0, "Not available", false, math.max(0, remaining or 0), math.max(0, capacity or 0)
    end

    remaining = math.max(0, remaining)
    capacity = math.max(remaining, capacity)
    local ratio = self.clamp(remaining / math.max(0.001, capacity), 0, 1)

    local healthy = tonumber(tuning.healthyThreshold) or 0.30
    local low = tonumber(tuning.lowThreshold) or 0.20
    local depleted = tonumber(tuning.depletedThreshold) or 0.10
    local severe = tonumber(tuning.severeThreshold) or 0.05
    local lowPressure = tonumber(tuning.lowPressure) or 0.20
    local depletedPressure = tonumber(tuning.depletedPressure) or 0.55
    local severePressure = tonumber(tuning.severePressure) or 0.85
    local barePressure = tonumber(tuning.barePressure) or 1.00

    local pressure = 0
    local band = "Healthy cover"
    if ratio >= healthy then
        pressure = 0
    elseif ratio >= low then
        local fraction = (healthy - ratio) / math.max(0.001, healthy - low)
        pressure = lowPressure * fraction
        band = "Low cover"
    elseif ratio >= depleted then
        local fraction = (low - ratio) / math.max(0.001, low - depleted)
        pressure = lowPressure + ((depletedPressure - lowPressure) * fraction)
        band = "Depleted"
    elseif ratio >= severe then
        local fraction = (depleted - ratio) / math.max(0.001, depleted - severe)
        pressure = depletedPressure + ((severePressure - depletedPressure) * fraction)
        band = "Severely depleted"
    else
        local fraction = (severe - ratio) / math.max(0.001, severe)
        pressure = severePressure + ((barePressure - severePressure) * fraction)
        band = "Bare"
    end

    return ratio, self.clamp(pressure, 0, 1), band, true, remaining, capacity
end

function SheepPastureWelfare:calculateGroundSuitabilityFactor(profile)
    if profile == nil then return 1 end
    local tuning = self.TUNING ~= nil and self.TUNING.groundSuitability or {}
    local condition = self.clamp(profile.currentCondition or 0.75, 0, 1)
    local maxCondition = math.max(0.05, self.clamp(profile.maxCondition or 0.75, 0.05, 1))
    local conditionFactor = self.clamp(condition / maxCondition, tonumber(tuning.minimumConditionFactor) or 0.45, 1.0)
    local wetness = self.clamp(profile.effectiveWetness or profile.wetness or 0, 0, 1)
    local poaching = self.clamp(profile.poachingRisk or 0, 0, 1)

    local function interpolate(value, lowX, highX, lowY, highY)
        local fraction = self.clamp((value - lowX) / math.max(0.001, highX - lowX), 0, 1)
        return lowY + ((highY - lowY) * fraction)
    end

    local wetDry = tonumber(tuning.wetnessDry) or 0.30
    local wetDamp = tonumber(tuning.wetnessDamp) or 0.50
    local wetWet = tonumber(tuning.wetnessWet) or 0.70
    local wetVeryWet = tonumber(tuning.wetnessVeryWet) or 0.85
    local wetDryFactor = tonumber(tuning.wetFactorDry) or 1.00
    local wetDampFactor = tonumber(tuning.wetFactorDamp) or 0.85
    local wetWetFactor = tonumber(tuning.wetFactorWet) or 0.60
    local wetVeryWetFactor = tonumber(tuning.wetFactorVeryWet) or 0.38
    local wetSaturatedFactor = tonumber(tuning.wetFactorSaturated) or 0.25

    local wetFactor = wetDryFactor
    if wetness <= wetDry then
        wetFactor = wetDryFactor
    elseif wetness <= wetDamp then
        wetFactor = interpolate(wetness, wetDry, wetDamp, wetDryFactor, wetDampFactor)
    elseif wetness <= wetWet then
        wetFactor = interpolate(wetness, wetDamp, wetWet, wetDampFactor, wetWetFactor)
    elseif wetness <= wetVeryWet then
        wetFactor = interpolate(wetness, wetWet, wetVeryWet, wetWetFactor, wetVeryWetFactor)
    else
        wetFactor = interpolate(wetness, wetVeryWet, 1.0, wetVeryWetFactor, wetSaturatedFactor)
    end

    local poachingLow = tonumber(tuning.poachingLow) or 0.25
    local poachingMedium = tonumber(tuning.poachingMedium) or 0.50
    local poachingHigh = tonumber(tuning.poachingHigh) or 0.75
    local poachingLowFactor = tonumber(tuning.poachingFactorLow) or 1.00
    local poachingMediumFactor = tonumber(tuning.poachingFactorMedium) or 0.85
    local poachingHighFactor = tonumber(tuning.poachingFactorHigh) or 0.65
    local poachingSevereFactor = tonumber(tuning.poachingFactorSevere) or 0.45

    local poachingFactor = poachingLowFactor
    if poaching <= poachingLow then
        poachingFactor = poachingLowFactor
    elseif poaching <= poachingMedium then
        poachingFactor = interpolate(poaching, poachingLow, poachingMedium, poachingLowFactor, poachingMediumFactor)
    elseif poaching <= poachingHigh then
        poachingFactor = interpolate(poaching, poachingMedium, poachingHigh, poachingMediumFactor, poachingHighFactor)
    else
        poachingFactor = interpolate(poaching, poachingHigh, 1.0, poachingHighFactor, poachingSevereFactor)
    end

    return self.clamp(conditionFactor * wetFactor * poachingFactor, tonumber(tuning.minimumOverallFactor) or 0.25, 1.0)
end
function SheepPastureWelfare:createVirtualProfile(providerId, session, profileId)
    local profile = PastureProfile.new(nil)
    profile.isVirtualPasture = true
    profile.placeableId = profileId
    profile.virtualPastureKey = profileId
    profile.virtualProviderId = tostring(providerId or "unknown")
    profile.farmId = tonumber(session ~= nil and session.farmId) or 0
    profile.name = self:getVirtualPastureName(providerId, session)
    profile.createdAtDay = self:getCurrentDay()

    local saved = self.savedProfilesByPlaceableId ~= nil and self.savedProfilesByPlaceableId[profileId] or nil
    if saved ~= nil then
        profile:applySavedData(saved)
        profile.name = saved.name or profile.name
        profile.farmId = saved.farmId or profile.farmId
        profile.drainageLevel = saved.drainageLevel or profile.drainageLevel
        profile.loadedFromSave = true
    else
        local variationSeed = math.abs(math.floor((tonumber(session ~= nil and session.originX) or 0) * 7 + (tonumber(session ~= nil and session.originZ) or 0) * 11)) % 11
        local variation = (variationSeed - 5) / 100
        profile.maxCondition = self.clamp(0.75 + variation, 0.60, 0.90)
        profile.currentCondition = profile.maxCondition
    end

    self:addVirtualProfile(profile)
    return profile
end

function SheepPastureWelfare:restoreVirtualProfilesFromSavedData()
    local restored = 0
    for profileId, saved in pairs(self.savedProfilesByPlaceableId or {}) do
        if saved ~= nil and saved.isVirtualPasture == true and self.profilesByPlaceableId[profileId] == nil then
            local profile = PastureProfile.new(nil)
            profile.isVirtualPasture = true
            profile.placeableId = profileId
            profile.virtualPastureKey = saved.virtualPastureKey or profileId
            profile.virtualProviderId = saved.virtualProviderId or "unknown"
            profile.name = saved.name or "Virtual pasture"
            profile.farmId = saved.farmId or 0
            profile.areaHa = saved.areaHa or 0
            profile.originX = saved.originX
            profile.originZ = saved.originZ
            profile.externalNumSheep = 0
            profile.externalCapacity = saved.externalCapacity or math.max(1, math.floor((profile.areaHa or 0) * (self.virtualStockingReferencePerHa or 12) + 0.5))
            profile.externalFeedCurrent = 0
            profile.externalFeedCapacity = saved.externalFeedCapacity or 0
            profile.externalSessionActive = false
            profile.externalGateSecure = saved.externalGateSecure ~= false
            profile:applySavedData(saved)
            self:addVirtualProfile(profile)
            profile:refreshDynamicValues(self)
            restored = restored + 1
        end
    end
    if restored > 0 then
        print(string.format("SheepPastureWelfare: Restored %d Golden Hoof/Freeform virtual pasture profile(s)", restored))
    end
    return restored
end

function SheepPastureWelfare:registerOrUpdateGrazingSession(providerId, session)
    if session == nil then
        return nil
    end
    if g_currentMission ~= nil and g_currentMission.getIsServer ~= nil and not g_currentMission:getIsServer() then
        return self:getGrazingSessionSnapshot(providerId, session)
    end

    local profileId = self:getVirtualPastureIdentity(providerId, session)
    local profile = self.profilesByPlaceableId[profileId] or self.virtualProfilesById[profileId]
    if profile == nil then
        profile = self:createVirtualProfile(providerId, session, profileId)
        print(string.format("SheepPastureWelfare: Registered virtual pasture %s", tostring(profile.name)))
    end

    local areaHa = math.max(0.01, tonumber(session.areaHa) or ((tonumber(session.forageAreaSqm) or 0) / 10000) or 0.01)
    profile.isVirtualPasture = true
    profile.virtualProviderId = tostring(providerId or "unknown")
    profile.virtualPastureKey = profileId
    profile.name = self:getVirtualPastureName(providerId, session)
    profile.farmId = tonumber(session.farmId) or profile.farmId or 0
    profile.areaHa = areaHa
    profile.originX = tonumber(session.originX) or profile.originX
    profile.originZ = tonumber(session.originZ) or profile.originZ
    profile.externalNumSheep = math.max(0, math.floor(tonumber(session.sheepCount) or 0))
    profile.externalCapacity = math.max(1, math.floor(tonumber(session.baseOutdoorCapacity) or (areaHa * (self.virtualStockingReferencePerHa or 40)) + 0.5))
    profile.externalAnimals = session.storedClusters
    local equivalentBreakdown, standardEquivalents = self:getProfileStandardSheepEquivalentBreakdown(profile)
    profile.standardSheepEquivalentBreakdown = equivalentBreakdown
    profile.externalStandardSheepEquivalents = standardEquivalents
    profile.externalDailyFoodDemandLitres = tonumber(session.dailyFoodDemandLitres)
    profile.externalDailyFoodDemandSource = tostring(session.dailyFoodDemandSource or "provider native demand")
    local sustainableForageRemaining = math.max(0,
        tonumber(session.sustainableForageRemainingLitres)
        or tonumber(session.remainingFeedLitres)
        or 0)
    local sustainableForageBudget = math.max(sustainableForageRemaining,
        tonumber(session.sustainableForageBudgetLitres)
        or tonumber(session.totalFeedLitres)
        or tonumber(session.baseTotalFeedLitres)
        or 0)
    local physicalForageRemaining = math.max(0,
        tonumber(session.physicalForageRemainingLitres)
        or tonumber(session.remainingPhysicalForageLitres)
        or tonumber(session.remainingFeedLitres)
        or 0)
    local physicalForageCapacity = math.max(physicalForageRemaining,
        tonumber(session.physicalForageCapacityLitres)
        or tonumber(session.totalFeedLitres)
        or tonumber(session.baseTotalFeedLitres)
        or 0)
    profile.externalSustainableForageRemainingLitres = sustainableForageRemaining
    profile.externalSustainableForageBudgetLitres = sustainableForageBudget
    profile.externalPhysicalForageRemainingLitres = physicalForageRemaining
    profile.externalPhysicalForageCapacityLitres = physicalForageCapacity
    profile.externalFeedCurrent = math.max(0, tonumber(session.remainingFeedLitres) or physicalForageRemaining)
    profile.externalFeedCapacity = math.max(profile.externalFeedCurrent, tonumber(session.totalFeedLitres) or tonumber(session.baseTotalFeedLitres) or physicalForageCapacity)
    profile.externalStockingPressure = nil
    profile.externalSessionActive = profile.externalNumSheep > 0
    profile.externalGateSecure = session.gateSecure ~= false and session.grazingPausedByGate ~= true
    profile.externalLocationType = tostring(session.locationType or (session.isPaddock == true and "paddock" or "field"))
    profile.externalIsPaddock = session.isPaddock == true or profile.externalLocationType == "paddock"
    if profile.externalIsPaddock and type(session.polygon) == "table" then
        profile.externalPasturePolygon = {}
        for _, point in ipairs(session.polygon) do
            if point ~= nil and tonumber(point.x) ~= nil and tonumber(point.z) ~= nil then
                profile.externalPasturePolygon[#profile.externalPasturePolygon + 1] = {x = tonumber(point.x), z = tonumber(point.z)}
            end
        end
    else
        profile.externalPasturePolygon = nil
    end
    local vegetationShelter = nil
    if tostring(providerId) == "FreeformPastures" then
        if type(session.vegetationProfile) == "table" then
            vegetationShelter = tonumber(session.vegetationProfile.shelterScore)
        end
        if vegetationShelter == nil and session.hasVegetationSurvey == true then
            vegetationShelter = tonumber(session.shelterScore)
        end
    end
    if vegetationShelter ~= nil then
        profile.naturalShelterScore = self.clamp(vegetationShelter, 0, 1)
        profile.naturalShelterAvailable = true
        profile.naturalShelterSource = "Freeform vegetation survey"
        profile.externalShelterAvailable = true
        profile.externalShelterSource = profile.naturalShelterSource
    else
        profile.naturalShelterScore = 0
        profile.naturalShelterAvailable = false
        profile.naturalShelterSource = nil
        profile.externalShelterAvailable = false
        profile.externalShelterSource = nil
    end

    if profile.externalIsPaddock == true and type(profile.externalPasturePolygon) == "table" and #profile.externalPasturePolygon >= 3 then
        local polygonSignature = self:getShelterPolygonSignature(profile.externalPasturePolygon)
        if polygonSignature ~= profile.shelterPolygonSignature then
            profile.shelterPolygonSignature = polygonSignature
            profile.shelterScanCompleted = false
            self:scheduleShelterRescan("Freeform paddock boundary synced")
        end
    end

    profile.lastUpdatedDay = self:getCurrentDay()
    profile:refreshDynamicValues(self)

    local snapshot = self:getGrazingProfileSnapshot(profile)
    session.spwProfileId = snapshot.profileId
    session.spwCondition = snapshot.condition
    session.spwRawWetness = snapshot.rawWetness
    session.spwNormalisedWetness = snapshot.normalisedWetness
    session.spwWetness = snapshot.effectiveWetness or snapshot.wetness
    session.spwWetnessSource = snapshot.wetnessSource
    session.spwDrainage = snapshot.drainage
    session.spwPoaching = snapshot.poaching
    session.spwWelfare = snapshot.welfare
    session.spwShelter = snapshot.hasShelterData and snapshot.shelter or -1
    session.spwCapacityFactor = snapshot.capacityFactor
    session.spwGroundSuitabilityFactor = snapshot.groundSuitabilityFactor
    session.standardSheepEquivalents = snapshot.standardSheepEquivalents
    session.spwAnimalEquivalentBreakdown = snapshot.standardSheepEquivalentBreakdown
    session.baseOutdoorCapacity = snapshot.baseCapacity
    session.recommendedMaxAnimals = snapshot.safeCapacity
    session.physicalStockingRatio = snapshot.stockingLoad
    session.groundPressure = snapshot.groundPressure
    session.foragePressure = snapshot.foragePressure
    session.residualSwardRatio = snapshot.residualSwardRatio
    session.residualSwardPressure = snapshot.residualSwardPressure
    session.residualSwardBand = snapshot.residualSwardBand
    session.hasResidualSwardData = snapshot.hasResidualSwardData
    session.grazingPressure = snapshot.overallPressure
    return snapshot
end

function SheepPastureWelfare:endGrazingSession(providerId, session)
    if session == nil then
        return false
    end
    if g_currentMission ~= nil and g_currentMission.getIsServer ~= nil and not g_currentMission:getIsServer() then
        return false
    end
    local profileId = session.spwProfileId or self:getVirtualPastureIdentity(providerId, session)
    local profile = self.profilesByPlaceableId[profileId]
    if profile == nil then
        return false
    end
    profile.externalNumSheep = 0
    profile.numSheep = 0
    profile.externalStandardSheepEquivalents = 0
    profile.externalAnimals = nil
    profile.externalDailyFoodDemandLitres = nil
    profile.externalSustainableForageRemainingLitres = 0
    profile.externalSustainableForageBudgetLitres = 0
    profile.externalPhysicalForageRemainingLitres = nil
    profile.externalPhysicalForageCapacityLitres = nil
    profile.externalSessionActive = false
    profile.externalFeedCurrent = math.max(0, tonumber(session.remainingFeedLitres) or 0)
    profile:refreshDynamicValues(self)
    self:saveToXMLFile()
    return true
end

function SheepPastureWelfare:getGrazingProfileSnapshot(profile)
    if profile == nil then
        return nil
    end
    local factor = self:calculateMeadowCapacityFactor(profile)
    return {
        profileId = tostring(profile.placeableId or ""),
        condition = self.clamp(profile.currentCondition or 0.75, 0, 1),
        rawWetness = self.clamp(profile.wetness or 0, 0, 1),
        normalisedWetness = self.clamp(profile.normalisedWetness or profile.wetness or 0, 0, 1),
        effectiveWetness = self.clamp(profile.effectiveWetness or profile.normalisedWetness or profile.wetness or 0, 0, 1),
        wetness = self.clamp(profile.effectiveWetness or profile.normalisedWetness or profile.wetness or 0, 0, 1),
        wetnessSource = tostring(profile.wetnessSource or "unknown"),
        drainage = self.clamp(profile.drainageLevel or 0, 0, 1),
        poaching = self.clamp(profile.poachingRisk or 0, 0, 1),
        poachingPressure = self.clamp(profile.poachingPressure or 0, 0, 1),
        poachingMonthlyRate = self.clamp(profile.lastPoachingMonthlyRate or 0, -1, 1),
        poachingChangeReason = tostring(profile.poachingChangeReason or ""),
        conditionMonthlyRate = self.clamp(self:getProfileConditionMonthlyTrend(profile), -1, 1),
        daysPerPeriod = self:getDaysPerPeriod(),
        welfare = self.clamp(profile.welfareScore or 0.75, 0, 1),
        shelter = self.clamp(profile.shelterScore or 0, 0, 1),
        hasShelterData = profile.shelterDataAvailable == true,
        naturalShelter = self.clamp(profile.naturalShelterScore or 0, 0, 1),
        builtShelter = self.clamp(profile.builtShelterCapacity or 0, 0, 1),
        builtShelterAreaSqm = math.max(0, tonumber(profile.builtShelterAreaSqm) or 0),
        capacityFactor = self.clamp(factor or 1, 0.10, 1),
        conditionBand = tostring(profile.conditionBand or PastureProfile.getBand(profile.currentCondition)),
        poachingBand = tostring(profile.poachingBand or PastureProfile.getRiskBand(profile.poachingRisk)),
        welfareBand = tostring(profile.welfareBand or PastureProfile.getBand(profile.welfareScore)),
        shelterBand = spwGrazingShelterBand(profile.shelterScore or 0),
        animalCount = profile.numSheep or 0,
        baseCapacity = profile.capacity or 0,
        safeCapacity = profile.safeCapacity or profile.capacity or 0,
        recommendedMaxAnimals = profile.safeCapacity or profile.capacity or 0,
        standardSheepEquivalents = profile.standardSheepEquivalents or profile.numSheep or 0,
        standardSheepEquivalentBreakdown = profile.standardSheepEquivalentBreakdown,
        sustainableGrazingDaysRemaining = profile.sustainableGrazingDaysRemaining or 0,
        dailyFoodDemandLitres = profile.dailyFoodDemandLitres or 0,
        stockingLoad = profile.stockingPressure or 0,
        groundPressure = profile.pressureScore or 0,
        foragePressure = profile.foragePressure or 0,
        residualSwardRatio = profile.residualSwardRatio or 1,
        residualSwardPressure = profile.residualSwardPressure or 0,
        residualSwardBand = tostring(profile.residualSwardBand or "Not available"),
        hasResidualSwardData = profile.hasResidualSwardData == true,
        physicalForageRemainingLitres = profile.physicalForageRemainingLitres or 0,
        physicalForageCapacityLitres = profile.physicalForageCapacityLitres or 0,
        overallPressure = profile.overallPressure or profile.pressureScore or 0,
        stockingPressure = profile.overallPressure or profile.pressureScore or 0,
        groundSuitabilityFactor = profile.groundSuitabilityFactor or 1
    }
end

function SheepPastureWelfare:getGrazingSessionSnapshot(providerId, session)
    if session == nil then
        return nil
    end
    local syncedCondition = tonumber(session.spwCondition)
    if syncedCondition ~= nil and syncedCondition >= 0 then
        local syncedWetness = math.max(0, tonumber(session.spwWetness) or 0)
        local syncedPoaching = math.max(0, tonumber(session.spwPoaching) or 0)
        local syncedWelfare = math.max(0, tonumber(session.spwWelfare) or syncedCondition)
        local syncedShelter = tonumber(session.spwShelter)
        local hasShelterData = syncedShelter ~= nil and syncedShelter >= 0
        syncedShelter = hasShelterData and self.clamp(syncedShelter, 0, 1) or 0
        return {
            profileId = tostring(session.spwProfileId or ""),
            condition = self.clamp(syncedCondition, 0, 1),
            rawWetness = self.clamp(tonumber(session.spwRawWetness) or syncedWetness, 0, 1),
            normalisedWetness = self.clamp(tonumber(session.spwNormalisedWetness) or syncedWetness, 0, 1),
            effectiveWetness = self.clamp(syncedWetness, 0, 1),
            wetness = self.clamp(syncedWetness, 0, 1),
            wetnessSource = tostring(session.spwWetnessSource or "unknown"),
            drainage = self.clamp(tonumber(session.spwDrainage) or 0, 0, 1),
            poaching = self.clamp(syncedPoaching, 0, 1),
            welfare = self.clamp(syncedWelfare, 0, 1),
            shelter = syncedShelter,
            hasShelterData = hasShelterData,
            capacityFactor = self.clamp(session.spwCapacityFactor or 1, 0.10, 1),
            conditionBand = PastureProfile.getBand(syncedCondition),
            poachingBand = PastureProfile.getRiskBand(syncedPoaching),
            welfareBand = PastureProfile.getBand(syncedWelfare),
            shelterBand = spwGrazingShelterBand(syncedShelter),
            animalCount = tonumber(session.sheepCount) or 0,
            baseCapacity = tonumber(session.baseOutdoorCapacity) or tonumber(session.recommendedMaxAnimals) or 0,
            safeCapacity = tonumber(session.recommendedMaxAnimals) or 0,
            recommendedMaxAnimals = tonumber(session.recommendedMaxAnimals) or 0,
            standardSheepEquivalents = tonumber(session.standardSheepEquivalents) or tonumber(session.sheepCount) or 0,
            standardSheepEquivalentBreakdown = session.spwAnimalEquivalentBreakdown,
            sustainableGrazingDaysRemaining = tonumber(session.sustainableGrazingDaysRemaining) or 0,
            dailyFoodDemandLitres = tonumber(session.dailyFoodDemandLitres) or 0,
            stockingLoad = tonumber(session.physicalStockingRatio) or 0,
            groundPressure = tonumber(session.groundPressure) or 0,
            foragePressure = tonumber(session.foragePressure) or 0,
            overallPressure = tonumber(session.grazingPressure) or 0,
            stockingPressure = tonumber(session.grazingPressure) or 0,
            groundSuitabilityFactor = tonumber(session.spwGroundSuitabilityFactor) or 1
        }
    end
    local profileId = self:getVirtualPastureIdentity(providerId, session)
    return self:getGrazingProfileSnapshot(self.profilesByPlaceableId[profileId])
end

function SheepPastureWelfare:getAdjustedGrazingFoodFactor(providerId, session, originalFoodFactor)
    -- Legacy companion API: nutrition/health stays with the feeding provider.
    -- Preserve the caller's value exactly; pasture conditions remain available
    -- through registerOrUpdateGrazingSession/getGrazingSessionSnapshot.
    return originalFoodFactor
end

function SheepPastureWelfare:buildGrazingInfoHudLines(providerId, session)
    local snapshot = self:getGrazingSessionSnapshot(providerId, session)
    if snapshot == nil then
        return nil
    end
    local lines = {
        {title = spwGrazingText("spw_hud_condition", "Condition"), text = string.format("%s (%s)", snapshot.conditionBand, spwGrazingPercent(snapshot.condition)), accentuate = snapshot.condition < 0.45},
        {title = spwGrazingText("spw_hud_wetness", "Wetness"), text = spwGrazingPercent(snapshot.wetness), accentuate = snapshot.wetness >= 0.75},
        {title = "Grazing capacity", text = string.format("%d / %d", math.floor((snapshot.animalCount or 0) + 0.5), math.max(1, math.floor((snapshot.recommendedMaxAnimals or 1) + 0.5))), accentuate = (snapshot.animalCount or 0) > (snapshot.recommendedMaxAnimals or 1)},
        {title = "Forage outlook", text = (snapshot.sustainableGrazingDaysRemaining or 0) >= 10 and string.format("%.0f days", snapshot.sustainableGrazingDaysRemaining or 0) or string.format("%.1f days", snapshot.sustainableGrazingDaysRemaining or 0), accentuate = (snapshot.sustainableGrazingDaysRemaining or 0) < 1},
        {title = "Pasture pressure", text = spwGrazingPercent(snapshot.overallPressure or snapshot.stockingPressure or 0, 1.6), accentuate = (snapshot.overallPressure or snapshot.stockingPressure or 0) > 1.0}
    }
    if snapshot.hasShelterData == true then
        lines[#lines + 1] = {title = spwGrazingText("spw_hud_shelter", "Shelter"), text = string.format("%s (%s)", snapshot.shelterBand, spwGrazingPercent(snapshot.shelter)), accentuate = snapshot.shelter < 0.25}
    end
    lines[#lines + 1] = {title = spwGrazingText("spw_hud_poaching", "Poaching"), text = snapshot.poachingBand, accentuate = snapshot.poaching >= 0.60}
    lines[#lines + 1] = {title = spwGrazingText("spw_hud_welfare", "Welfare"), text = string.format("%s (%s)", snapshot.welfareBand, spwGrazingPercent(snapshot.welfare)), accentuate = snapshot.welfare < 0.45}
    return lines
end

function SheepPastureWelfare:installGrazingIntegrationHooks()
    local installed = false
    local welfareManager = self
    local goldenHoofManager = DerwenFieldGrazing
    local freeformManager = DerwenFieldPastures

    -- Each mod has its own Lua environment. Golden Hoof and Freeform Pastures
    -- publish their managers on the shared mission object for reliable discovery.
    if g_currentMission ~= nil then
        goldenHoofManager = goldenHoofManager or g_currentMission.DerwenFieldGrazing
        freeformManager = freeformManager or g_currentMission.DerwenFieldPastures
    end

    if goldenHoofManager ~= nil and type(goldenHoofManager.registerInfoHudProvider) == "function" then
        goldenHoofManager.registerInfoHudProvider("SheepPastureWelfare", function(session)
            return welfareManager:buildGrazingInfoHudLines("GoldenHoof", session)
        end)
        installed = true
    end

    if freeformManager ~= nil and type(freeformManager.registerInfoHudProvider) == "function" then
        freeformManager.registerInfoHudProvider("SheepPastureWelfare", function(session)
            return welfareManager:buildGrazingInfoHudLines("FreeformPastures", session)
        end)
        installed = true
    end

    self.grazingInfoProvidersInstalled = installed
    return installed
end

function SheepPastureWelfare:uninstallGrazingIntegrationHooks()
    local goldenHoofManager = DerwenFieldGrazing
    local freeformManager = DerwenFieldPastures

    if g_currentMission ~= nil then
        goldenHoofManager = goldenHoofManager or g_currentMission.DerwenFieldGrazing
        freeformManager = freeformManager or g_currentMission.DerwenFieldPastures
    end

    if goldenHoofManager ~= nil and type(goldenHoofManager.unregisterInfoHudProvider) == "function" then
        goldenHoofManager.unregisterInfoHudProvider("SheepPastureWelfare")
    end
    if freeformManager ~= nil and type(freeformManager.unregisterInfoHudProvider) == "function" then
        freeformManager.unregisterInfoHudProvider("SheepPastureWelfare")
    end
    self.grazingInfoProvidersInstalled = false
end

function SheepPastureWelfare:getProductionOutputFactor(placeable, outputName)
    -- Keep older companions callable without applying any PW production effect.
    return 1.0
end

function SheepPastureWelfare:getProductionOutputFactorForProfile(profile, outputName)
    return 1.0
end



function SheepPastureWelfare:debugPrintProfiles()
    print("SheepPastureWelfare: ---- Sheep Pasture Profiles ----")

    if #self.profileList == 0 then
        print("SheepPastureWelfare: No owned sheep pastures found")
        return
    end

    for index, profile in ipairs(self.profileList) do
        print("SheepPastureWelfare: " .. profile:getDebugText())
        print("SheepPastureWelfare: Summary: " .. profile:getListText(index))
    end
end

function SheepPastureWelfare:debugPrintHusbandries()
    print("SheepPastureWelfare: ---- Husbandry diagnostics ----")

    local placeables = self:getAllHusbandryPlaceables()
    print(string.format("SheepPastureWelfare: HusbandrySystem placeable count: %d", #placeables))

    if #placeables == 0 then
        return
    end

    for index, placeable in ipairs(placeables) do
        local farmId = PastureProfile.getOwnerFarmId(placeable)
        local name = PastureProfile.getPlaceableName(placeable)
        local filename = placeable.configFileName
        local animalTypeIndex = self:getAnimalTypeIndex(placeable)
        local animalTypeName = self:getAnimalTypeName(animalTypeIndex)
        local hasAnimalsSpec = placeable.spec_husbandryAnimals ~= nil
        local hasFoodSpec = placeable.spec_husbandryFood ~= nil
        local hasMeadowSpec = placeable.spec_husbandryMeadow ~= nil
        local numAnimals = 0
        local maxAnimals = 0

        if placeable.getNumOfAnimals ~= nil then
            numAnimals = placeable:getNumOfAnimals() or 0
        end

        if placeable.getMaxNumOfAnimals ~= nil then
            maxAnimals = placeable:getMaxNumOfAnimals() or 0
        end

        print(string.format(
            "SheepPastureWelfare: Husbandry[%d] name='%s' farmId=%s typeIndex=%s typeName='%s' animals=%s/%s hasAnimals=%s hasFood=%s hasMeadow=%s file='%s'",
            index,
            tostring(name),
            tostring(farmId),
            tostring(animalTypeIndex),
            tostring(animalTypeName),
            tostring(numAnimals),
            tostring(maxAnimals),
            tostring(hasAnimalsSpec),
            tostring(hasFoodSpec),
            tostring(hasMeadowSpec),
            tostring(filename)
        ))

        if placeable.spec_husbandryAnimals ~= nil and placeable.spec_husbandryAnimals.animalType ~= nil then
            local animalType = placeable.spec_husbandryAnimals.animalType
            print(string.format(
                "SheepPastureWelfare: Husbandry[%d] animalType.name='%s' animalType.configFilename='%s'",
                index,
                tostring(animalType.name),
                tostring(animalType.configFilename)
            ))
        end
    end
end

function SheepPastureWelfare:getAnimalTypeName(animalTypeIndex)
    if animalTypeIndex == nil then
        return nil
    end

    if g_currentMission ~= nil and g_currentMission.animalSystem ~= nil then
        if g_currentMission.animalSystem.typeIndexToName ~= nil then
            return g_currentMission.animalSystem.typeIndexToName[animalTypeIndex]
        end

        if g_currentMission.animalSystem.types ~= nil and g_currentMission.animalSystem.types[animalTypeIndex] ~= nil then
            return g_currentMission.animalSystem.types[animalTypeIndex].name
        end
    end

    return nil
end


function SheepPastureWelfare:getSavegameFilePath(missionInfo)
    missionInfo = missionInfo or (g_currentMission ~= nil and g_currentMission.missionInfo or nil)

    if missionInfo == nil then
        return nil
    end

    local savegameFolderPath = missionInfo.savegameDirectory

    if savegameFolderPath == nil and missionInfo.savegameIndex ~= nil then
        savegameFolderPath = string.format("%ssavegame%d", getUserProfileAppPath(), missionInfo.savegameIndex)
    end

    if savegameFolderPath == nil then
        return nil
    end

    return savegameFolderPath .. "/" .. self.SAVE_FILE_NAME
end

function SheepPastureWelfare:loadFromXMLFile()
    -- Savegame profile data is authoritative only on the server/singleplayer host.
    if g_currentMission ~= nil and g_currentMission.getIsServer ~= nil and not g_currentMission:getIsServer() then
        return
    end

    self.savedProfilesByPlaceableId = {}
    self.didLoadFromXML = false

    local filePath = self:getSavegameFilePath()

    if filePath == nil then
        print("SheepPastureWelfare: No savegame path available; using fresh pasture profiles")
        return
    end

    if not fileExists(filePath) then
        print("SheepPastureWelfare: No saved profile XML found; new profiles will be initialised")
        return
    end

    local xmlFile = XMLFile.load("sheepPastureWelfareXML", filePath)

    if xmlFile == nil then
        print("SheepPastureWelfare: Could not load saved profile XML: " .. tostring(filePath))
        return
    end

    local loadedCount = 0
    local i = 0

    while true do
        local key = string.format("%s.profiles.profile(%d)", self.SAVE_KEY, i)
        local placeableId = xmlFile:getString(key .. "#placeableId")

        if placeableId == nil or placeableId == "" then
            break
        end

        local terrainWearPatchRecords = {}
        local patchIndex = 0
        while true do
            local patchKey = string.format("%s.terrainWearPatches.patch(%d)", key, patchIndex)
            local patchX = xmlFile:getFloat(patchKey .. "#x")
            local patchZ = xmlFile:getFloat(patchKey .. "#z")
            if patchX == nil or patchZ == nil then
                break
            end
            table.insert(terrainWearPatchRecords, {
                x = patchX,
                z = patchZ,
                radius = xmlFile:getFloat(patchKey .. "#radius") or 0.35,
                patchType = xmlFile:getString(patchKey .. "#type") or "dirt",
                severity = xmlFile:getFloat(patchKey .. "#severity") or 0,
                day = xmlFile:getInt(patchKey .. "#day") or 0
            })
            patchIndex = patchIndex + 1
        end

        self.savedProfilesByPlaceableId[placeableId] = {
            terrainWearPatchRecords = terrainWearPatchRecords,
            placeableId = placeableId,
            name = xmlFile:getString(key .. "#name"),
            farmId = xmlFile:getInt(key .. "#farmId"),
            restorationTotal = xmlFile:getFloat(key .. "#restorationTotal"),
            restorationRemaining = xmlFile:getFloat(key .. "#restorationRemaining"),
            restorationFarmId = xmlFile:getInt(key .. "#restorationFarmId"),
            isVirtualPasture = xmlFile:getBool(key .. "#isVirtualPasture"),
            species = xmlFile:getString(key .. "#species"),
            virtualProviderId = xmlFile:getString(key .. "#virtualProviderId"),
            virtualPastureKey = xmlFile:getString(key .. "#virtualPastureKey"),
            areaHa = xmlFile:getFloat(key .. "#areaHa"),
            originX = xmlFile:getFloat(key .. "#originX"),
            originZ = xmlFile:getFloat(key .. "#originZ"),
            externalNumSheep = xmlFile:getInt(key .. "#externalNumSheep"),
            externalCapacity = xmlFile:getInt(key .. "#externalCapacity"),
            externalFeedCurrent = xmlFile:getFloat(key .. "#externalFeedCurrent"),
            externalFeedCapacity = xmlFile:getFloat(key .. "#externalFeedCapacity"),
            externalSessionActive = xmlFile:getBool(key .. "#externalSessionActive"),
            externalGateSecure = xmlFile:getBool(key .. "#externalGateSecure"),
            maxCondition = xmlFile:getFloat(key .. "#maxCondition"),
            currentCondition = xmlFile:getFloat(key .. "#currentCondition"),
            wetness = xmlFile:getFloat(key .. "#wetness"),
            wetnessSource = xmlFile:getString(key .. "#wetnessSource"),
            lastWetnessDelta = xmlFile:getFloat(key .. "#lastWetnessDelta"),
            wetnessChangeReason = xmlFile:getString(key .. "#wetnessChangeReason"),
            shelterScore = xmlFile:getFloat(key .. "#shelterScore"),
            drainageLevel = xmlFile:getFloat(key .. "#drainageLevel"),
            effectiveWetness = xmlFile:getFloat(key .. "#effectiveWetness"),
            lastDrainageCost = xmlFile:getFloat(key .. "#lastDrainageCost"),
            lastDrainageGain = xmlFile:getFloat(key .. "#lastDrainageGain"),
            lastDrainageMaxGain = xmlFile:getFloat(key .. "#lastDrainageMaxGain"),
            stockingPressure = xmlFile:getFloat(key .. "#stockingPressure"),
            poachingRisk = xmlFile:getFloat(key .. "#poachingRisk"),
            poachingPressure = xmlFile:getFloat(key .. "#poachingPressure"),
            lastPoachingDelta = xmlFile:getFloat(key .. "#lastPoachingDelta"),
            lastPoachingMonthlyRate = xmlFile:getFloat(key .. "#lastPoachingMonthlyRate"),
            poachingChangeReason = xmlFile:getString(key .. "#poachingChangeReason"),
            welfareScore = xmlFile:getFloat(key .. "#welfareScore"),
            lastConditionDelta = xmlFile:getFloat(key .. "#lastConditionDelta"),
            lastConditionMonthlyRate = xmlFile:getFloat(key .. "#lastConditionMonthlyRate"),
            daysPerPeriodAtLastUpdate = xmlFile:getInt(key .. "#daysPerPeriodAtLastUpdate"),
            daysSinceConditionUpdate = xmlFile:getInt(key .. "#daysSinceConditionUpdate"),
            conditionChangeReason = xmlFile:getString(key .. "#conditionChangeReason"),
            grazingState = xmlFile:getString(key .. "#grazingState"),
            pressureScore = xmlFile:getFloat(key .. "#pressureScore"),
            conditionVulnerability = xmlFile:getFloat(key .. "#conditionVulnerability"),
            meadowFoodCurrent = xmlFile:getFloat(key .. "#meadowFoodCurrent"),
            meadowFoodCapacity = xmlFile:getFloat(key .. "#meadowFoodCapacity"),
            meadowAllowedFood = xmlFile:getFloat(key .. "#meadowAllowedFood"),
            meadowCapacityFactor = xmlFile:getFloat(key .. "#meadowCapacityFactor"),
            lastMeadowAdjustment = xmlFile:getFloat(key .. "#lastMeadowAdjustment"),
            meadowCapReason = xmlFile:getString(key .. "#meadowCapReason"),
            createdAtDay = xmlFile:getInt(key .. "#createdAtDay"),
            lastUpdatedDay = xmlFile:getInt(key .. "#lastUpdatedDay")
        }

        loadedCount = loadedCount + 1
        i = i + 1
    end

    xmlFile:delete()
    self.didLoadFromXML = true

    if self.debugEnabled then
        print(string.format("SheepPastureWelfare: Loaded %d saved pasture profile record(s)", loadedCount))
    end
end

function SheepPastureWelfare:saveToXMLFile(missionInfo)
    if g_currentMission ~= nil and g_currentMission.getIsServer ~= nil and not g_currentMission:getIsServer() then
        return
    end

    local filePath = self:getSavegameFilePath(missionInfo)

    if filePath == nil then
        print("SheepPastureWelfare: Could not save profile XML; no savegame path available")
        return
    end

    -- A fresh career has a slot path before GIANTS creates its save directory.
    -- Keep profiles in memory until the normal first-save callback can write them.
    local directory = filePath:match("^(.*)/[^/]+$")
    if directory == nil or not folderExists(directory) then
        return
    end

    local xmlFile = XMLFile.create("sheepPastureWelfareXML", filePath, self.SAVE_KEY)

    if xmlFile == nil then
        print("SheepPastureWelfare: Could not create profile XML: " .. tostring(filePath))
        return
    end

    xmlFile:setString(self.SAVE_KEY .. "#version", tostring(self.VERSION or "1.1.1.2"))

    local savedCount = 0

    for _, profile in ipairs(self.profileList) do
        if profile ~= nil and profile.placeableId ~= nil then
            profile:updateBasicAnimalCounts()
            profile.lastUpdatedDay = self:getCurrentDay()

            local key = string.format("%s.profiles.profile(%d)", self.SAVE_KEY, savedCount)
            profile:saveToXMLFile(xmlFile, key)
            savedCount = savedCount + 1
        end
    end

    xmlFile:save()
    xmlFile:delete()

    if self.debugEnabled then
        print(string.format("SheepPastureWelfare: Saved %d pasture profile record(s)", savedCount))
    end
end

addModEventListener(SheepPastureWelfare)

Mission00.loadMission00Finished = Utils.appendedFunction(
    Mission00.loadMission00Finished,
    function()
        if SheepPastureWelfare ~= nil then
            SheepPastureWelfare:onMissionLoaded()
        end
    end
)


FSCareerMissionInfo.saveToXMLFile = Utils.appendedFunction(
    FSCareerMissionInfo.saveToXMLFile,
    function(missionInfo)
        if SheepPastureWelfare ~= nil and SheepPastureWelfare.isLoaded then
            SheepPastureWelfare:saveToXMLFile(missionInfo)
        end
    end
)
