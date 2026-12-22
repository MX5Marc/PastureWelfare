-- Pasture advice is read-only. Disease and animal outcomes belong to RLRM.
local M = SheepPastureWelfare
local modDirectory = g_currentModDirectory
M.advisor = {id = "derwen.mayaSantos.pastures", name = "Maya Santos", role = "Livestock Welfare & Business Advisor",
    portrait = modDirectory .. "gui/mayaSantos.dds"}

function M:getAdvisorPastures()
    local farmId = g_currentMission ~= nil and g_currentMission:getFarmId() or 0
    local rows = {}
    for _, profile in ipairs(self.profileList or {}) do
        if farmId > 0 and profile.farmId == farmId and profile.isDeleted ~= true
            and (profile.placeable == nil or (not profile.placeable.isDeleted and not profile.placeable.isDeleting)) then
            if not profile.isVirtualPasture and profile.placeable ~= nil then
                profile.name = PastureProfile.getPlaceableName(profile.placeable)
            end
            profile.advisorDisplayName = tostring(profile.name or "Pasture")
            rows[#rows + 1] = profile
        end
    end
    local counts = {}
    for _, profile in ipairs(rows) do
        counts[profile.advisorDisplayName] = (counts[profile.advisorDisplayName] or 0) + 1
    end
    for _, profile in ipairs(rows) do
        if counts[profile.advisorDisplayName] > 1 then
            local x, z
            if profile.placeable ~= nil and profile.placeable.getPosition ~= nil then
                local px, _, pz = profile.placeable:getPosition()
                x, z = px, pz
            elseif profile.isVirtualPasture then
                x, z = profile.originX, profile.originZ
            end
            local location = type(x) == "number" and type(z) == "number" and string.format("%.0f, %.0f", x, z)
                or tostring(profile.placeableId or profile.id or profile.profileId or "unknown"):sub(-8)
            profile.advisorDisplayName = profile.advisorDisplayName .. " [" .. location .. "]"
        end
    end
    table.sort(rows, function(a, b)
        local an, bn = a.advisorDisplayName, b.advisorDisplayName
        if an == bn then return tostring(a.placeableId or a.id or "") < tostring(b.placeableId or b.id or "") end
        return an < bn
    end)
    return rows
end

function M:getPastureAssessment(profile)
    if profile == nil then return nil end
    local condition = self.clamp(tonumber(profile.currentCondition) or 0.75, 0, 1)
    local maximum = math.max(0.05, tonumber(profile.maxCondition) or 0.75)
    local damage = self.clamp(tonumber(profile.poachingDamage) or tonumber(profile.poachingRisk) or 0, 0, 1)
    local wetness = self.clamp(tonumber(profile.effectiveWetness or profile.wetness) or 0, 0, 1)
    local cover = nil
    if profile.placeable ~= nil and profile.placeable.spec_husbandryMeadow ~= nil then
        local food, capacity = self:getMeadowFoodTotalsRaw(profile.placeable)
        if capacity ~= nil and capacity > 0 then cover = self.clamp(food / capacity, 0, 1) end
    elseif profile.hasResidualSwardData == true then
        cover = self.clamp(tonumber(profile.residualSwardRatio) or 0, 0, 1)
    end
    local count = math.max(0, tonumber(profile.numSheep) or 0)
    local stock = math.max(0, tonumber(profile.stockingPressure) or 0)
    local needsRest = condition / maximum < 0.70 or damage >= 0.30 or (cover ~= nil and cover < 0.30)
    local watch = wetness >= 0.65 or stock > 1 or condition / maximum < 0.90 or damage >= 0.15
    local factors = self:getPastureEnvironmentFactors(profile)
    local recovery = factors ~= nil and factors.conditionRecovery or (wetness < 0.55 and 1 or 0)
    local state, action
    if count > 0 then
        state = needsRest and "Rest needed" or (watch and "Keep an eye on it" or "Good condition")
        action = needsRest and "I'd move the animals onto better ground and give this pasture a rest. Let the grass put on some growth before you bring them back."
            or (watch and "Watch grass cover and wet-ground wear. Ease stocking or rotate before damage builds."
                or "Keep stocking within the pasture's capacity and continue checking grass cover and ground conditions.")
    elseif recovery <= 0.001 then
        state = "Resting - weather hold"
        action = "The animals are off, which is the right first step. Keep it rested while the ground and weather become suitable for recovery."
    elseif needsRest or condition < maximum - 0.005 or damage > 0.01 or (cover ~= nil and cover < 0.80) then
        state = "Recovering naturally"
        action = "Leave the animals off while grass and ground recover. Check soil condition and poaching as well as grass cover before grazing again."
    else
        state = "Good condition"
        action = "This pasture is in good condition. Check the proposed stocking level and weather before bringing animals back."
    end
    if cover == nil and not needsRest and not watch then
        state = "Check grass cover"
        action = "I cannot judge the grass here just yet. Have a walk through it and check there is enough forage before you turn animals in."
    end
    local reasons = {}
    if cover ~= nil and cover < 0.30 then reasons[#reasons + 1] = "grass cover is low" end
    if condition / maximum < 0.70 then reasons[#reasons + 1] = "soil condition needs time to recover" end
    if damage >= 0.30 then reasons[#reasons + 1] = "poaching damage has built up" end
    if wetness >= 0.65 then reasons[#reasons + 1] = "the ground is wet" end
    if stock > 1 then reasons[#reasons + 1] = "stocking exceeds the pasture's current capacity" end
    local reason = #reasons > 0 and table.concat(reasons, "; ") or "the grass and ground look to be holding up well"
    return {profile = profile, name = tostring(profile.advisorDisplayName or profile.name or "Pasture"), condition = condition, maximum = maximum,
        damage = damage, wetness = wetness, cover = cover, count = count, stocking = stock,
        needsRest = needsRest, good = cover ~= nil and not needsRest and not watch, state = state, reason = reason,
        action = action, recovery = recovery, resting = count <= 0}
end

function M:getAdvisorDialogue(topic, selected)
    local rows, pages, rest, good = self:getAdvisorPastures(), {}, 0, 0
    for _, profile in ipairs(rows) do
        local a = self:getPastureAssessment(profile)
        if a.needsRest then rest = rest + 1 end
        if a.good then good = good + 1 end
        local include = topic == "rest" and a.needsRest or topic == "good" and a.good
            or topic == "selected" and profile == selected
        if include then
            pages[#pages + 1] = {title = a.name, text = "Looking at " .. a.name .. ", " .. a.reason .. ".\n\n" .. a.action}
        end
    end
    if topic == "recovery" then
        pages = {{title = "Give it a proper rest", text = ("I'd start by moving the animals onto a pasture with enough grass and firmer ground. Give the worn one a chance to "
            .. "recover.\n\nKeep an eye on the ground wear as well as the grass. A fresh flush of green can look promising while the ground " .. "underneath is still soft and damaged.")},
            {title = "Let the weather help", text = ("If the ground is wet or frozen, I'd leave it alone for a while. Recovery takes longer in those conditions, and turning "
                .. "animals back too soon can undo the progress.\n\nLook for the ground firming up, the poaching easing and a decent cover of "
                .. "grass. Those signs tell us more than a date on the calendar.")},
            {title = "Bring them back gradually", text = ("When the pasture is ready, keep the grazing pressure light to begin with. Watch how quickly the animals take the grass down, "
                .. "and move them on before it gets too short.\n\nIf your other fields are short of grass too, make sure there is enough "
                .. "supplementary feed. A rested field is only useful if the animals are well fed elsewhere.")}}
    elseif topic == "overview" then
        local greeting = #rows == 0 and "Hello, Maya here. I haven't got enough information about your pastures yet. Once I do, we can talk through where to graze and which ground could use a rest."
            or string.format(("Hello, Maya here. I've had a look at your %s. %s\n\nWhat would you like to talk through? We can look at the fields that need "
                .. "a rest, the ones doing well, or how to help the ground recover."),
                #rows == 1 and "pasture" or "pastures",
                rest == 0 and "Nothing stands out as needing a rest just now."
                    or rest == 1 and "There's one I'd give a rest."
                    or string.format("There are %d I'd give a rest.", rest))
        pages = {{title = "Let's look at your pastures", text = greeting}}
    end
    if #pages == 0 then
        pages[1] = {title = "Let's look at your pastures", text = topic == "good"
            and "I'd be cautious about turning animals out on these just now. Let's check the grass, the ground and how heavily each field is stocked before choosing the next one."
            or topic == "rest" and "Nothing stands out as needing a rest just now. Keep an eye on the grass and the ground, especially after rain or when you move more animals in."
            or "Pick a pasture and we can have a closer look at how it's doing."}
    end
    return pages
end

function M:registerAdvisorPhoneContact()
    local api = g_currentMission ~= nil and g_currentMission.derwenPhoneAPI or nil
    if api == nil or type(api.registerContact) ~= "function" or self.advisorPhoneAPI == api then return end
    local ok, registered = pcall(api.registerContact, self.advisor.id, {personId = "derwen.mayaSantos", name = self.advisor.name, role = self.advisor.role,
        portrait = self.advisor.portrait, serviceName = "Pasture welfare",
        onCall = function(returnToPhone)
            return SheepPastureWelfarePastureManagementScreen.showAdvisor(returnToPhone)
        end})
    if ok and registered then self.advisorPhoneAPI = api end
end

local originalUpdate = M.update
function M:update(dt)
    originalUpdate(self, dt)
    self.advisorPhoneTimer = (self.advisorPhoneTimer or 0) + dt
    if self.advisorPhoneTimer >= 1000 then
        self.advisorPhoneTimer = 0
        self:registerAdvisorPhoneContact()
    end
end
local originalDelete = M.deleteMap
function M:deleteMap()
    if self.advisorPhoneAPI ~= nil and type(self.advisorPhoneAPI.unregisterContact) == "function" then
        pcall(self.advisorPhoneAPI.unregisterContact, self.advisor.id)
    end
    self.advisorPhoneAPI = nil
    self.advisorPhoneTimer = 0
    originalDelete(self)
end
