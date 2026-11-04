-- Alpaca pasture policy. These are bounded gameplay coefficients, not husbandry standards.
-- Animal health, happiness, fleece, production and native feeding remain GIANTS/RLRM-owned.
local M = SheepPastureWelfare
M.ALPACA_POLICY = {groundImpact = 0.75, coveredSqmPerAnimal = 3.0}
local function finite(n) return type(n) == "number" and n == n and math.abs(n) < math.huge end
function M:isAlpacaType(index)
    return AnimalType ~= nil and AnimalType.ALPACA ~= nil and index == AnimalType.ALPACA
end
function M:isAlpacaAnimal(animal)
    if animal == nil then return false end
    local index = animal.animalTypeIndex
    local system = g_currentMission ~= nil and g_currentMission.animalSystem or nil
    if index == nil and animal.subTypeIndex ~= nil and system ~= nil and type(system.getSubTypeByIndex) == "function" then
        local sub = system:getSubTypeByIndex(animal.subTypeIndex)
        index = sub ~= nil and sub.typeIndex or nil
    end
    return self:isAlpacaType(index)
end
function M:isAlpacaProfile(profile)
    if profile == nil then return false end
    if profile.placeable ~= nil then return self:isAlpacaType(self:getAnimalTypeIndex(profile.placeable)) end
    return profile.species == "ALPACA"
end
function M:hasAlpacaGrassMeadow(placeable)
    local meadow = placeable ~= nil and placeable.spec_husbandryMeadow or nil
    if meadow == nil or type(meadow.fruitTypeInfos) ~= "table" or #meadow.fruitTypeInfos == 0
        or type(placeable.getOutdoorContourPolygon) ~= "function" then return false end
    for _, info in ipairs(meadow.fruitTypeInfos) do
        local name = info.fruitType ~= nil and string.upper(tostring(info.fruitType.name)) or ""
        if name ~= "GRASS" and name ~= "MEADOW" then return false end
    end
    -- Native outdoor contours are Polygon2D objects with a flat vertices array,
    -- not Lua arrays of point tables. Read only: getArea() would populate a cache.
    local ok, polygon = pcall(placeable.getOutdoorContourPolygon, placeable)
    if not ok or type(polygon) ~= "table" or type(polygon.getNumVertices) ~= "function"
        or type(polygon.getVertices) ~= "function" or type(polygon.iteratorVertices) ~= "function" then return false end
    local counted, count = pcall(polygon.getNumVertices, polygon)
    local read, vertices = pcall(polygon.getVertices, polygon)
    if not counted or not finite(count) or count < 3 or count % 1 ~= 0
        or not read or type(vertices) ~= "table" or #vertices ~= count * 2 then return false end
    local entries = 0
    for key, value in pairs(vertices) do
        if not finite(key) or key % 1 ~= 0 or key < 1 or key > count * 2 or not finite(value) then return false end
        entries = entries + 1
    end
    if entries ~= count * 2 then return false end
    local twiceArea = 0
    for i = 1, count do
        local j = i % count + 1
        twiceArea = twiceArea + vertices[i*2-1]*vertices[j*2] - vertices[j*2-1]*vertices[i*2]
    end
    return finite(twiceArea) and math.abs(twiceArea) > 0.00000001
end
local eligible = M.isOwnedSheepPasture
function M:isOwnedSheepPasture(placeable)
    if eligible(self, placeable) then return true end
    return placeable ~= nil and not placeable.isDeleted and not placeable.isDeleting
        and placeable.spec_husbandryAnimals ~= nil and self:isOwnedPlaceable(placeable)
        and self:isAlpacaType(self:getAnimalTypeIndex(placeable)) and self:hasAlpacaGrassMeadow(placeable)
end
local equivalent = M.getAnimalStandardSheepEquivalentDetails
function M:getAnimalStandardSheepEquivalentDetails(animal)
    if not self:isAlpacaAnimal(animal) then return equivalent(self, animal) end
    local count = math.max(0, self:getAnimalEntryCount(animal))
    -- Alpaca husbandry capacity is alpaca slots. Never apply sheep liveweight/age/sex assumptions.
    return {count=count, equivalent=count, factor=1, source="alpaca capacity slots (gameplay)",
        subTypeName=self:getAnimalEntrySubTypeName(animal), ageMonths=self:getAnimalEntryAgeMonths(animal),
        name=tostring(animal.name or ""), uniqueId=tostring(animal.uniqueId or "")}
end
function M:getProfileGroundImpactFactor(profile)
    if self:isAlpacaProfile(profile) then return self.clamp(self.ALPACA_POLICY.groundImpact, 0.1, 1) end
    return 1
end
local supplementary = M.removeFoodWithSupplementaryPriority
function M:removeFoodWithSupplementaryPriority(placeable, original, amount, fillType)
    if placeable ~= nil and self:isAlpacaType(self:getAnimalTypeIndex(placeable)) then
        return original(placeable, amount, fillType)
    end
    return supplementary(self, placeable, original, amount, fillType)
end
local animalDemand = M.calculateAnimalDailyFoodDemand
function M:calculateAnimalDailyFoodDemand(animal)
    if not self:isAlpacaAnimal(animal) then return animalDemand(self, animal) end
    local count = math.max(0, self:getAnimalEntryCount(animal))
    if count == 0 then return 0, true end
    if type(animal.getInput) == "function" then
        local ok, hourly = pcall(animal.getInput, animal, "food")
        if ok and finite(hourly) and hourly > 0 then return hourly * 24 * count, true end
    end
    local sub = type(animal.subType) == "table" and animal.subType or nil
    if type(animal.getSubType) == "function" then local ok, value = pcall(animal.getSubType, animal);if ok then sub=value end end
    local curve = sub ~= nil and sub.input ~= nil and sub.input.food or nil
    if curve ~= nil and type(curve.get) == "function" then
        local ok, daily = pcall(curve.get, curve, self:getAnimalEntryAgeMonths(animal))
        if ok and finite(daily) and daily > 0 then return daily * count, true end
    end
    return nil, false
end
local profileDemand = M.calculateProfileDailyFoodDemand
function M:calculateProfileDailyFoodDemand(profile)
    if not self:isAlpacaProfile(profile) then return profileDemand(self, profile) end
    if (profile.numSheep or 0) <= 0 then profile.alpacaDemandAvailable=true;return 0,"empty alpaca pasture" end
    local total, count = 0, 0
    for _, animal in ipairs(self:getProfileAnimalEntries(profile)) do
        local demand, native = self:calculateAnimalDailyFoodDemand(animal)
        if not native or not finite(demand) then profile.alpacaDemandAvailable=false;return nil,"alpaca native demand unavailable" end
        total=total+demand;count=count+self:getAnimalEntryCount(animal)
    end
    profile.alpacaDemandAvailable = count == profile.numSheep and total > 0
    if not profile.alpacaDemandAvailable then return nil,"alpaca native demand unavailable" end
    return total,"native alpaca animal demand"
end
local forage = M.calculateForagePressure
function M:calculateForagePressure(profile)
    if self:isAlpacaProfile(profile) then
        local demand, source = self:calculateProfileDailyFoodDemand(profile)
        if demand == nil then return 0,0,0,source end
    end
    return forage(self, profile)
end
local shelter = M.getShelterRequiredArea
function M:getShelterRequiredArea(profile)
    if not self:isAlpacaProfile(profile) then return shelter(self, profile) end
    local count = math.max(0, tonumber(profile.numSheep) or 0)
    local covered = count * self.clamp(self.ALPACA_POLICY.coveredSqmPerAnimal, 1, 10)
    return covered,covered,count,"PW alpaca covered-area gameplay calibration"
end
local refresh = PastureProfile.refreshDynamicValues
function PastureProfile:refreshDynamicValues(manager)
    manager = manager or M
    if manager:isAlpacaProfile(self) then self.species="ALPACA"
    elseif self.placeable ~= nil then self.species=nil;self.speciesPolicy=nil;self.alpacaDemandAvailable=nil end
    refresh(self, manager)
    if manager:isAlpacaProfile(self) then
        self.species="ALPACA"
        self.speciesPolicy="ALPACA_PASTURE_GAMEPLAY_V1"
        if self.alpacaDemandAvailable == false then
            self.recommendation="Alpaca feed demand is unavailable. Check native animal support; pasture welfare cannot be assessed completely."
            self.statusText="Status: Alpaca feed evidence unavailable"
            self.adviceText="Advice: " .. self.recommendation
            self.welfareBand="Unavailable feed evidence"
        end
    end
end
local register = M.registerOrUpdateGrazingSession
function M:registerOrUpdateGrazingSession(providerId, session)
    if g_currentMission ~= nil and type(g_currentMission.getIsServer) == "function" and not g_currentMission:getIsServer() then
        return register(self,providerId,session)
    end
    if session ~= nil and self:isAlpacaType(session.animalTypeIndex) then
        if not finite(session.baseOutdoorCapacity) or session.baseOutdoorCapacity <= 0 then return nil end
        local id = self:getVirtualPastureIdentity(providerId,session)
        local profile=self.profilesByPlaceableId[id] or self.virtualProfilesById[id]
        if profile == nil then profile=self:createVirtualProfile(providerId,session,id) end
        profile.species="ALPACA"
    elseif session ~= nil then
        local id=self:getVirtualPastureIdentity(providerId,session)
        local profile=self.profilesByPlaceableId[id] or self.virtualProfilesById[id]
        if profile ~= nil then profile.species=nil;profile.speciesPolicy=nil;profile.alpacaDemandAvailable=nil end
    end
    return register(self,providerId,session)
end
local management = M.buildManagementScreenData
function M:buildManagementScreenData()
    local data = management(self)
    if data ~= nil and self:isAlpacaProfile(data.profile) and data.profile.alpacaDemandAvailable == false then
        data.welfareText="Unavailable: native alpaca feed demand"
        data.adviceText=data.profile.recommendation
    end
    return data
end

local assessment = M.getPastureAssessment
function M:getPastureAssessment(profile)
    local result = assessment(self,profile)
    if result ~= nil and self:isAlpacaProfile(profile) and profile.alpacaDemandAvailable == false then
        result.good=false;result.state="Feed evidence unavailable"
        result.reason="Native alpaca feed demand is unavailable; this is not a finding of poor animal care"
        result.action="Check animal-provider support and feed supplies. Ground and pasture observations remain modelled indicators."
    end
    return result
end

-- Optional validity metadata for companion UI; legacy numeric fields retain stream compatibility.
local profileSnapshot = M.getGrazingProfileSnapshot
function M:getGrazingProfileSnapshot(profile)
    local snapshot = profileSnapshot(self,profile)
    if snapshot ~= nil and self:isAlpacaProfile(profile) then
        snapshot.hasForageDemandData=profile.alpacaDemandAvailable==true
        snapshot.hasWelfareData=snapshot.hasForageDemandData
    end
    return snapshot
end
local sessionSnapshot = M.getGrazingSessionSnapshot
function M:getGrazingSessionSnapshot(providerId,session)
    local snapshot = sessionSnapshot(self,providerId,session)
    if snapshot ~= nil and session ~= nil and self:isAlpacaType(session.animalTypeIndex) then
        local id=self:getVirtualPastureIdentity(providerId,session)
        local profile=self.profilesByPlaceableId[id] or self.virtualProfilesById[id]
        local server=g_currentMission ~= nil and type(g_currentMission.getIsServer)=="function" and g_currentMission:getIsServer()
        local available
        if server and profile ~= nil then available=profile.alpacaDemandAvailable==true
        else
            local demand=tonumber(session.dailyFoodDemandLitres)
            local water=tonumber(session.dailyWaterDemandLitres)
            available=(tonumber(session.sheepCount) or 0)==0 or (session.alpacaDemandAvailable==true
                and finite(demand) and demand>0 and finite(water) and water>0)
        end
        snapshot.hasForageDemandData=available
        snapshot.hasWelfareData=available
    end
    return snapshot
end
local grazingHud = M.buildGrazingInfoHudLines
function M:buildGrazingInfoHudLines(providerId,session)
    local lines=grazingHud(self,providerId,session)
    local snapshot=self:getGrazingSessionSnapshot(providerId,session)
    if lines ~= nil and snapshot ~= nil and snapshot.hasForageDemandData==false then
        if lines[1] ~= nil then lines[1].text="Unavailable: native alpaca feed demand";lines[1].accentuate=false end
        for _,line in ipairs(lines) do
            if line.title=="Forage outlook" then line.text="Unavailable: native alpaca feed demand";line.accentuate=false end
        end
        if lines[#lines] ~= nil then lines[#lines].text="Unavailable: native alpaca feed demand";lines[#lines].accentuate=false end
    end
    return lines
end
