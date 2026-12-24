-- Native food remains GIANTS-owned. RLRM is optional and is only read through
-- interfaces verified against the supplied RealisticLivestockRM source.
local M = SheepPastureWelfare
local function finite(value, fallback)
    value = tonumber(value)
    if value == nil or value ~= value or value == math.huge or value == -math.huge then return fallback end
    return value
end
-- The original sheep/goat profiles stay intact. Cattle are included only when
-- they have a real, exclusively grass meadow; indoor-only cattle sheds are not
-- assigned a grass controller.
local originalEligible = M.isOwnedSheepPasture
function M:isOwnedSheepPasture(placeable)
    if originalEligible(self, placeable) then return true end
    if placeable == nil or placeable.isDeleted or placeable.isDeleting or not self:isOwnedPlaceable(placeable) then return false end
    if AnimalType == nil or AnimalType.COW == nil or self:getAnimalTypeIndex(placeable) ~= AnimalType.COW then return false end
    local spec = placeable.spec_husbandryMeadow
    if spec == nil or spec.fruitTypeInfos == nil or #spec.fruitTypeInfos == 0 then return false end
    for _, info in ipairs(spec.fruitTypeInfos) do
        local name = string.upper(tostring(info.fruitType.name))
        if name ~= "GRASS" and name ~= "MEADOW" then return false end
    end
    return type(placeable.getOutdoorContourPolygon) == "function" and placeable:getOutdoorContourPolygon() ~= nil
end

local originalEquivalent = M.getAnimalStandardSheepEquivalentDetails
function M:getAnimalStandardSheepEquivalentDetails(animal)
    local details = originalEquivalent(self, animal)
    if animal ~= nil and AnimalType ~= nil and AnimalType.COW ~= nil and animal.animalTypeIndex == AnimalType.COW then
        -- Husbandry capacity is in cattle slots. Normalize cattle load to an
        -- adult cow, rather than applying sheep liveweight thresholds to cattle.
        local weight = finite(animal.weight, 0)
        details.referenceWeightKg = 650
        if weight > 2 then
            details.factor = self.clamp(weight / details.referenceWeightKg, 0.15, 1.6)
            details.source = "RLRM cattle liveweight"
        end
        details.equivalent = details.count * details.factor
    end
    return details
end

-- GIANTS already removes matching trough food before meadow food. Keep cattle
-- on that native diet-group path; the older sheep supplement shortcut may draw
-- other trough fill types and is not suitable for cattle's multiple food groups.
local originalSupplementary = M.removeFoodWithSupplementaryPriority
function M:removeFoodWithSupplementaryPriority(placeable, originalRemoveFood, amount, fillType)
    if placeable ~= nil and AnimalType ~= nil and AnimalType.COW ~= nil
        and self:getAnimalTypeIndex(placeable) == AnimalType.COW then
        return originalRemoveFood(placeable, amount, fillType)
    end
    return originalSupplementary(self, placeable, originalRemoveFood, amount, fillType)
end

function M:getGrazingRLRMEnvironment()
    local env = _G.FS25_RealisticLivestockRM
    if type(env) == "table" and type(env.Animal) == "table" then return env end
    if type(_G.Animal) == "table" and type(_G.RealisticLivestock_PlaceableHusbandryFood) == "table" then return _G end
    return nil
end

function M:getPastureFoodScale()
    local env = self:getGrazingRLRMEnvironment()
    local food = env ~= nil and env.RealisticLivestock_PlaceableHusbandryFood or nil
    -- This is the resolved setting value, not its menu index. RLRM loads and
    -- updates it through RLSettings' foodScale callback (supported range .5-5).
    return self.clamp(finite(food ~= nil and food.foodScale, 1), 0.5, 5)
end

function M:scalePastureFoodCapacity(placeable)
    if self:getControlledGrassProfile(placeable) == nil then return end
    local spec = placeable.spec_husbandryMeadow
    local desired = self:getPastureFoodScale()
    local applied = spec.spwFoodScale or 1
    if desired == applied then return end
    local ratio = desired / applied
    for fillType, capacity in pairs(spec.capacities) do
        spec.capacities[fillType] = capacity * ratio
        -- Preserve depletion, including exactly zero. This changes units, not cover.
        spec.fillLevels[fillType] = (spec.fillLevels[fillType] or 0) * ratio
        spec.dirtyFillLevels[fillType] = true
    end
    spec.spwFoodScale = desired
    placeable:updateMeadowInfo()
    placeable:raiseDirtyFlags(spec.dirtyFlag)
end

-- Save base-scale units in GIANTS' own fields. Loading an older save, changing
-- foodScale, or removing this mod cannot multiply capacity again on each reload.
local originalMeadowSave = PlaceableHusbandryMeadow.saveToXMLFile
function PlaceableHusbandryMeadow:saveToXMLFile(xml, key, usedModNames)
    originalMeadowSave(self, xml, key, usedModNames)
    local spec = self.spec_husbandryMeadow
    local scale = spec.spwFoodScale or 1
    if scale == 1 then return end
    local index = 0
    for fillType, level in pairs(spec.fillLevels) do
        if g_fillTypeManager:getFillTypeNameByIndex(fillType) ~= nil then
            local entry = string.format("%s.fillType(%d)", key, index)
            xml:setValue(entry .. "#fillLevel", level / scale)
            xml:setValue(entry .. "#capacity", (spec.capacities[fillType] or 0) / scale)
            index = index + 1
        end
    end
end

-- Only pasture food units are changed. RLRM owns animal health, weight,
-- production, disease, persistence and network serialization.
function M:installPastureBalanceHooks(placeable)
    if not placeable.isServer or placeable.spwBalanceInstalled then return end
    placeable.spwBalanceInstalled = true
    if type(placeable.getAvailableFood) == "function" then
        local original = placeable.getAvailableFood
        placeable.getAvailableFood = function(target, ...)
            -- Resolve a changed RLRM food scale before GIANTS plans intake,
            -- not only afterwards when the planned feed is removed.
            self:scalePastureFoodCapacity(target)
            return original(target, ...)
        end
    end
    if type(placeable.removeFood) == "function" then
        local original = placeable.removeFood
        placeable.removeFood = function(target, amount, fillType, ...)
            self:scalePastureFoodCapacity(target)
            return original(target, amount, fillType, ...)
        end
    end
    if type(placeable.finishedMeadow) == "function" then
        local original = placeable.finishedMeadow
        placeable.finishedMeadow = function(target, ...)
            -- Keep all native return values while rescaling a recreated meadow.
            local function finish(...)
                target.spec_husbandryMeadow.spwFoodScale = nil
                self:scalePastureFoodCapacity(target)
                return ...
            end
            return finish(original(target, ...))
        end
    end
end
