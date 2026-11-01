-- Natural recovery runs in PastureProfile and PastureRegrowth automatically.
-- Only already-paid legacy jobs are completed here; no new service can be booked.
local M = SheepPastureWelfare
function M:getRestorationRate(profile)
    if profile.isVirtualPasture then return 0, "External pasture maintenance is not supported yet" end
    if (profile.numSheep or 0) > 0 then return 0, "Move animals out to rest the pasture" end
    local factors = self:getPastureEnvironmentFactors(profile)
    local rate = factors ~= nil and factors.conditionRecovery
        or ((profile.effectiveWetness or profile.wetness or 0) < 0.55 and 1 or 0)
    if rate < 0.1 then return 0, "Waiting for suitable ground and weather" end
    return rate, "Restoration progressing"
end

function M:applyPastureRepair(profile)
    return false, "Move animals off and allow natural recovery in suitable weather. No repair booking is needed."
end

function M:getRepairPastureQuote(profile)
    return {available = false, cost = 0, message = "Rest the pasture to recover naturally. No booking or payment is needed."}
end

function M:getRepairPastureActionText(profile)
    return "Recovery starts naturally when animals are removed and conditions are suitable."
end

function M:updateRestorationJobs(hours)
    if g_currentMission == nil or not g_currentMission:getIsServer() then return end
    for _, profile in ipairs(self.profileList) do
        local remaining = profile.restorationRemaining or 0
        if remaining > 0 and profile.farmId == profile.restorationFarmId then
            local rate = self:getRestorationRate(profile)
            local progress = math.min(remaining, (profile.restorationTotal or 0) * math.max(0, hours) * rate / 48)
            profile.currentCondition = self.clamp((profile.currentCondition or 0.75) + progress, 0.05, profile.maxCondition or 0.75)
            profile.restorationRemaining = math.max(0, remaining - progress)
            if progress > 0 then profile:refreshDynamicValues(self) end
        end
    end
end

local originalSave = PastureProfile.saveToXMLFile
function PastureProfile:saveToXMLFile(xml, key)
    originalSave(self, xml, key)
    xml:setFloat(key .. "#restorationTotal", self.restorationTotal or 0)
    xml:setFloat(key .. "#restorationRemaining", self.restorationRemaining or 0)
    xml:setInt(key .. "#restorationFarmId", self.restorationFarmId or 0)
end

local originalLoad = PastureProfile.applySavedData
function PastureProfile:applySavedData(data)
    originalLoad(self, data)
    self.restorationTotal = M.clamp(tonumber(data.restorationTotal) or 0, 0, 0.16)
    self.restorationRemaining = M.clamp(tonumber(data.restorationRemaining) or 0, 0, self.restorationTotal)
    self.restorationFarmId = tonumber(data.restorationFarmId) or 0
end
