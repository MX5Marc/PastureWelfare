-- Derwen Farming Integration API
-- Bundled source library: include this file in each participating mod.
-- The first sourced copy creates the global API; later copies reuse it.

local globalRoot = _G
local globalMeta = getmetatable(_G)
if globalMeta ~= nil and type(globalMeta.__index) == "table" then
    globalRoot = globalMeta.__index
end

-- GIANTS gives each mod its own script environment. Store the singleton in the
-- shared root, then expose a local alias for the provider code in this mod.
local sharedApi = rawget(globalRoot, "g_derwenFarming")
if sharedApi == nil then
    sharedApi = rawget(globalRoot, "DerwenFarming")
end

if sharedApi ~= nil and sharedApi.apiMajor ~= nil then
    g_derwenFarming = sharedApi
    return
end

local DerwenFarmingAPI = {}
DerwenFarmingAPI.__index = DerwenFarmingAPI

local function dfLog(level, message, ...)
    local prefix = string.format("[%s] [DerwenFarming] ", level)
    local ok, text = pcall(string.format, message, ...)
    if not ok then
        text = tostring(message)
    end

    if level == "ERROR" and Logging ~= nil and Logging.error ~= nil then
        Logging.error(prefix .. text)
    elseif level == "WARNING" and Logging ~= nil and Logging.warning ~= nil then
        Logging.warning(prefix .. text)
    elseif Logging ~= nil and Logging.info ~= nil then
        Logging.info(prefix .. text)
    else
        print(prefix .. text)
    end
end

local function copyArray(source)
    local result = {}
    if source ~= nil then
        for index, value in ipairs(source) do
            result[index] = value
        end
    end
    return result
end

local function sortByPriorityThenOrder(left, right)
    if left.priority == right.priority then
        return left.registrationOrder < right.registrationOrder
    end
    return left.priority > right.priority
end

local function isNonEmptyString(value)
    return type(value) == "string" and value ~= ""
end

function DerwenFarmingAPI.new()
    local self = setmetatable({}, DerwenFarmingAPI)

    self.apiName = "DerwenFarming"
    self.apiVersion = "0.1.5"
    self.apiMajor = 1
    self.apiMinor = 5

    self.mods = {}
    self.capabilityOwners = {}
    self.providers = {}
    self.subscribers = {}
    self.registrationCounter = 0
    self.failureDisableThreshold = 3
    self.consoleCommandRegistered = false

    self.transferTransactions = {}
    self.transferLocks = {}
    self.transferHistory = {}
    self.transferTransactionCounter = 0

    return self
end

function DerwenFarmingAPI:registerMod(modId, version, metadata)
    if not isNonEmptyString(modId) then
        return false, "modId must be a non-empty string"
    end

    self.mods[modId] = {
        modId = modId,
        version = tostring(version or "unknown"),
        metadata = metadata or {}
    }

    return true
end

function DerwenFarmingAPI:registerCapabilityOwner(capability, ownerId, contractVersion, metadata)
    if not isNonEmptyString(capability) then
        return false, "capability must be a non-empty string"
    end
    if not isNonEmptyString(ownerId) then
        return false, "ownerId must be a non-empty string"
    end

    local existing = self.capabilityOwners[capability]
    if existing ~= nil and existing.ownerId ~= ownerId then
        dfLog(
            "WARNING",
            "Capability '%s' owner changed from '%s' to '%s'",
            capability,
            existing.ownerId,
            ownerId
        )
    end

    self.capabilityOwners[capability] = {
        capability = capability,
        ownerId = ownerId,
        contractVersion = tonumber(contractVersion) or 1,
        metadata = metadata or {}
    }

    return true
end

function DerwenFarmingAPI:getCapabilityOwner(capability)
    return self.capabilityOwners[capability]
end

function DerwenFarmingAPI:registerProvider(definition)
    if type(definition) ~= "table" then
        return false, "provider definition must be a table"
    end

    local capability = definition.capability
    local providerId = definition.providerId
    local implementation = definition.implementation

    if not isNonEmptyString(capability) then
        return false, "provider capability must be a non-empty string"
    end
    if not isNonEmptyString(providerId) then
        return false, "providerId must be a non-empty string"
    end
    if type(implementation) ~= "table" then
        return false, "provider implementation must be a table"
    end

    local providers = self.providers[capability]
    if providers == nil then
        providers = {}
        self.providers[capability] = providers
    end

    for index = #providers, 1, -1 do
        if providers[index].providerId == providerId then
            table.remove(providers, index)
        end
    end

    self.registrationCounter = self.registrationCounter + 1

    local entry = {
        capability = capability,
        providerId = providerId,
        ownerMod = tostring(definition.ownerMod or providerId),
        providerVersion = tostring(definition.providerVersion or "unknown"),
        contractVersion = tonumber(definition.contractVersion) or 1,
        priority = tonumber(definition.priority) or 0,
        implementation = implementation,
        metadata = definition.metadata or {},
        enabled = definition.enabled ~= false,
        failureCount = 0,
        lastError = nil,
        lastUnavailableReason = nil,
        registrationOrder = self.registrationCounter
    }

    table.insert(providers, entry)
    table.sort(providers, sortByPriorityThenOrder)

    dfLog(
        "INFO",
        "Registered provider '%s' for '%s' contract=%d priority=%d",
        providerId,
        capability,
        entry.contractVersion,
        entry.priority
    )

    self:publish("integration.providerRegistered", {
        capability = capability,
        providerId = providerId,
        contractVersion = entry.contractVersion,
        priority = entry.priority
    })

    return true, entry
end

function DerwenFarmingAPI:unregisterProvider(capability, providerId)
    local providers = self.providers[capability]
    if providers == nil then
        return false
    end

    for index = #providers, 1, -1 do
        if providers[index].providerId == providerId then
            table.remove(providers, index)
            self:publish("integration.providerUnregistered", {
                capability = capability,
                providerId = providerId
            })
            return true
        end
    end

    return false
end

function DerwenFarmingAPI:getProviders(capability, includeDisabled)
    local result = {}
    local providers = self.providers[capability]

    if providers ~= nil then
        for _, entry in ipairs(providers) do
            if includeDisabled or entry.enabled then
                table.insert(result, entry)
            end
        end
    end

    return result
end

function DerwenFarmingAPI:resetProviderFailures(capability, providerId)
    local providers = self.providers[capability]
    if providers == nil then
        return false
    end

    for _, entry in ipairs(providers) do
        if entry.providerId == providerId then
            entry.failureCount = 0
            entry.lastError = nil
            entry.enabled = true
            return true
        end
    end

    return false
end

function DerwenFarmingAPI:_providerSupports(entry, context)
    local implementation = entry.implementation
    entry.lastUnavailableReason = nil

    if type(implementation.isAvailable) == "function" then
        local ok, available, reason = pcall(implementation.isAvailable, implementation, context)
        if not ok then
            self:_recordProviderFailure(entry, available)
            return false
        end
        if available == false then
            entry.lastUnavailableReason = tostring(reason or "isAvailable returned false")
            return false
        end
    end

    if type(implementation.supports) == "function" then
        local ok, supported, reason = pcall(implementation.supports, implementation, context)
        if not ok then
            self:_recordProviderFailure(entry, supported)
            return false
        end
        if supported == false then
            entry.lastUnavailableReason = tostring(reason or "context not supported")
            return false
        end
    end

    return true
end

function DerwenFarmingAPI:resolveProvider(capability, context, requiredContractVersion)
    local requiredVersion = tonumber(requiredContractVersion) or 1
    local providers = self.providers[capability]

    if providers == nil then
        return nil
    end

    for _, entry in ipairs(providers) do
        if entry.enabled
            and entry.contractVersion >= requiredVersion
            and self:_providerSupports(entry, context) then
            return entry
        end
    end

    return nil
end

function DerwenFarmingAPI:_recordProviderFailure(entry, errorValue)
    entry.failureCount = entry.failureCount + 1
    entry.lastError = tostring(errorValue)

    dfLog(
        "WARNING",
        "Provider '%s' for '%s' failed (%d/%d): %s",
        entry.providerId,
        entry.capability,
        entry.failureCount,
        self.failureDisableThreshold,
        entry.lastError
    )

    if entry.failureCount >= self.failureDisableThreshold then
        entry.enabled = false
        dfLog(
            "WARNING",
            "Provider '%s' for '%s' disabled for this session after repeated failures",
            entry.providerId,
            entry.capability
        )
    end
end

function DerwenFarmingAPI:call(capability, methodName, defaultValue, context, ...)
    local entry = self:resolveProvider(capability, context, 1)
    if entry == nil then
        return false, defaultValue, nil, "no provider"
    end

    local method = entry.implementation[methodName]
    if type(method) ~= "function" then
        return false, defaultValue, entry.providerId, "method unavailable"
    end

    local results = {pcall(method, entry.implementation, context, ...)}
    local ok = table.remove(results, 1)

    if not ok then
        self:_recordProviderFailure(entry, results[1])
        return false, defaultValue, entry.providerId, tostring(results[1])
    end

    entry.failureCount = 0
    entry.lastError = nil

    return true, results[1], entry.providerId, nil, unpack(results, 2)
end

function DerwenFarmingAPI:callProvider(capability, providerId, methodName, defaultValue, context, ...)
    local providers = self.providers[capability]
    if providers == nil then
        return false, defaultValue, nil, "no providers"
    end

    for _, entry in ipairs(providers) do
        if entry.providerId == providerId and entry.enabled then
            if not self:_providerSupports(entry, context) then
                return false, defaultValue, providerId, "provider unavailable"
            end

            local method = entry.implementation[methodName]
            if type(method) ~= "function" then
                return false, defaultValue, providerId, "method unavailable"
            end

            local results = {pcall(method, entry.implementation, context, ...)}
            local ok = table.remove(results, 1)
            if not ok then
                self:_recordProviderFailure(entry, results[1])
                return false, defaultValue, providerId, tostring(results[1])
            end

            entry.failureCount = 0
            entry.lastError = nil
            return true, results[1], providerId, nil, unpack(results, 2)
        end
    end

    return false, defaultValue, providerId, "provider unavailable"
end


local function getClusterLogicalCount(cluster)
    if cluster == nil then return 0 end
    if type(cluster.getNumAnimals) == "function" then
        local ok, count = pcall(cluster.getNumAnimals, cluster)
        if ok and count ~= nil then return math.max(1, math.floor(tonumber(count) or 1)) end
    end
    if cluster.isIndividual == true then return 1 end
    return math.max(1, math.floor(tonumber(cluster.numAnimals) or 1))
end

local function getClusterBatchLogicalCount(clusters)
    local count = 0
    for _, cluster in ipairs(clusters or {}) do
        count = count + getClusterLogicalCount(cluster)
    end
    return count
end

function DerwenFarmingAPI:newTransferTransactionId(consumer)
    self.transferTransactionCounter = (self.transferTransactionCounter or 0) + 1
    local prefix = tostring(consumer or "transfer"):gsub("[^%w_%-]", "_")
    return string.format("%s:%d:%d", prefix, self.transferTransactionCounter, math.floor((g_currentMission ~= nil and g_currentMission.time) or 0))
end

function DerwenFarmingAPI:_callTransferEndpoint(providerId, methodName, context, defaultValue, ...)
    if not isNonEmptyString(providerId) then
        return false, defaultValue, "providerId unavailable"
    end

    local ok, value, _, errorValue, detail = self:callProvider(
        "animal.transfer.endpoint",
        providerId,
        methodName,
        defaultValue,
        context,
        ...
    )

    if not ok then
        return false, defaultValue, tostring(errorValue or detail or "endpoint call failed")
    end
    if value == false or value == nil then
        return false, defaultValue, tostring(detail or errorValue or "endpoint rejected transfer")
    end

    return true, value, nil, detail
end

function DerwenFarmingAPI:_finishTransferTransaction(transaction, status, message)
    transaction.status = status
    transaction.message = tostring(message or status)
    transaction.finishedMissionTime = g_currentMission ~= nil and g_currentMission.time or nil
    self.transferTransactions[transaction.transactionId] = nil
    self.transferLocks[transaction.lockKey] = nil

    table.insert(self.transferHistory, 1, {
        transactionId = transaction.transactionId,
        consumer = transaction.consumer,
        sourceProviderId = transaction.sourceProviderId,
        destinationProviderId = transaction.destinationProviderId,
        clusterCount = transaction.clusterCount,
        logicalAnimalCount = transaction.logicalAnimalCount,
        status = transaction.status,
        message = transaction.message
    })
    while #self.transferHistory > 10 do table.remove(self.transferHistory) end

    self:publish("animal.transfer." .. tostring(status), transaction)
end

function DerwenFarmingAPI:executeTransferTransaction(request)
    request = request or {}
    if g_server == nil then
        return false, nil, "animal transfers must be executed by the server"
    end

    local clusters = request.clusters
    if type(clusters) ~= "table" or #clusters == 0 then
        return false, nil, "transfer contains no animal clusters"
    end
    if not isNonEmptyString(request.destinationProviderId) then
        return false, nil, "destination transfer provider is unavailable"
    end

    local transactionId = tostring(request.transactionId or self:newTransferTransactionId(request.consumer))
    local lockKey = tostring(request.lockKey or string.format("farm:%s:type:%s", tostring(request.farmId or 0), tostring(request.animalTypeIndex or 0)))
    local sourceProviderId = request.sourceProviderId
    local sourcePrepared = request.sourceAlreadyPrepared == true and isNonEmptyString(sourceProviderId)
    local sourceToken = sourcePrepared and request.sourcePreparedToken or true

    if sourcePrepared and (sourceToken == nil or sourceToken == false) then
        return false, nil, "prepared source token is unavailable"
    end

    local function buildContext()
        return {
            transactionId = transactionId,
            consumer = tostring(request.consumer or "unknown"),
            farmId = tonumber(request.farmId) or 0,
            animalTypeIndex = tonumber(request.animalTypeIndex),
            sourceProviderId = sourceProviderId,
            destinationProviderId = request.destinationProviderId,
            sourceAreaId = request.sourceAreaId,
            destinationAreaId = request.destinationAreaId,
            sourceAdapter = request.sourceAdapter,
            destinationAdapter = request.destinationAdapter,
            clusters = clusters,
            clusterCount = #clusters,
            logicalAnimalCount = getClusterBatchLogicalCount(clusters),
            metadata = request.metadata or {},
            sourceAlreadyPrepared = sourcePrepared,
            sourcePreparedToken = sourceToken
        }
    end

    local existingLock = self.transferLocks[lockKey]
    if existingLock ~= nil then
        local message = string.format("transfer lock '%s' is already held by %s", lockKey, tostring(existingLock))
        if sourcePrepared then
            local okRollback, _, rollbackError = self:_callTransferEndpoint(
                sourceProviderId,
                "rollbackExport",
                buildContext(),
                true,
                sourceToken,
                message
            )
            if not okRollback then
                message = message .. "; prepared source rollback failed: " .. tostring(rollbackError)
                dfLog("ERROR", "Animal transfer %s could not restore its prepared source after lock rejection: %s", transactionId, message)
            else
                dfLog("WARNING", "Animal transfer %s rejected by lock and prepared source restored", transactionId)
            end
        end
        return false, nil, message
    end

    local transaction = {
        transactionId = transactionId,
        lockKey = lockKey,
        consumer = tostring(request.consumer or "unknown"),
        farmId = tonumber(request.farmId) or 0,
        animalTypeIndex = tonumber(request.animalTypeIndex),
        sourceProviderId = sourceProviderId,
        destinationProviderId = request.destinationProviderId,
        sourceAreaId = request.sourceAreaId,
        destinationAreaId = request.destinationAreaId,
        sourceAdapter = request.sourceAdapter,
        destinationAdapter = request.destinationAdapter,
        clusters = clusters,
        clusterCount = #clusters,
        logicalAnimalCount = getClusterBatchLogicalCount(clusters),
        metadata = request.metadata or {},
        sourceAlreadyPrepared = sourcePrepared,
        status = "preparing",
        startedMissionTime = g_currentMission ~= nil and g_currentMission.time or nil
    }

    self.transferLocks[lockKey] = transactionId
    self.transferTransactions[transactionId] = transaction
    self:publish("animal.transfer.preparing", transaction)

    local context = buildContext()
    local destinationPrepared = false
    local destinationToken = nil
    local destinationCommitToken = nil

    local function rollback(reason)
        transaction.status = "rollingBack"
        transaction.message = tostring(reason or "transfer failed")
        self:publish("animal.transfer.rollingBack", transaction)

        local rollbackErrors = {}
        if destinationPrepared then
            local okRollback, _, rollbackError = self:_callTransferEndpoint(
                transaction.destinationProviderId,
                "rollbackImport",
                context,
                true,
                destinationToken,
                destinationCommitToken,
                reason
            )
            if not okRollback then rollbackErrors[#rollbackErrors + 1] = "destination: " .. tostring(rollbackError) end
        end

        if sourcePrepared and isNonEmptyString(transaction.sourceProviderId) then
            local okRollback, _, rollbackError = self:_callTransferEndpoint(
                transaction.sourceProviderId,
                "rollbackExport",
                context,
                true,
                sourceToken,
                reason
            )
            if not okRollback then rollbackErrors[#rollbackErrors + 1] = "source: " .. tostring(rollbackError) end
        end

        local finalMessage = tostring(reason or "transfer failed")
        if #rollbackErrors > 0 then
            finalMessage = finalMessage .. "; rollback errors: " .. table.concat(rollbackErrors, "; ")
            self:_finishTransferTransaction(transaction, "rollbackFailed", finalMessage)
            dfLog("ERROR", "Animal transfer %s rollback failed: %s", transactionId, finalMessage)
            return false, nil, finalMessage
        end

        self:_finishTransferTransaction(transaction, "rolledBack", finalMessage)
        dfLog("WARNING", "Animal transfer %s rolled back safely: %s", transactionId, finalMessage)
        return false, nil, finalMessage
    end

    if isNonEmptyString(transaction.sourceProviderId) and not sourcePrepared then
        local okSource, token, sourceError = self:_callTransferEndpoint(
            transaction.sourceProviderId,
            "prepareExport",
            context,
            nil
        )
        if not okSource then return rollback("source prepare failed: " .. tostring(sourceError)) end
        sourceToken = token
        sourcePrepared = true
        context.sourceAlreadyPrepared = true
        context.sourcePreparedToken = sourceToken
    end

    local okDestination, token, destinationError = self:_callTransferEndpoint(
        transaction.destinationProviderId,
        "prepareImport",
        context,
        nil
    )
    if not okDestination then return rollback("destination prepare failed: " .. tostring(destinationError)) end
    destinationToken = token
    destinationPrepared = true

    transaction.status = "committing"
    self:publish("animal.transfer.committing", transaction)

    local okImport, importCommitToken, importError = self:_callTransferEndpoint(
        transaction.destinationProviderId,
        "commitImport",
        context,
        nil,
        destinationToken
    )
    if not okImport then return rollback("destination commit failed: " .. tostring(importError)) end
    destinationCommitToken = importCommitToken

    if isNonEmptyString(transaction.sourceProviderId) then
        local okExport, exportCommitToken, exportError = self:_callTransferEndpoint(
            transaction.sourceProviderId,
            "commitExport",
            context,
            true,
            sourceToken,
            destinationCommitToken
        )
        if not okExport then return rollback("source commit failed: " .. tostring(exportError)) end
        transaction.sourceCommitToken = exportCommitToken
    end

    transaction.destinationCommitToken = destinationCommitToken
    transaction.status = "committed"
    self:_finishTransferTransaction(transaction, "committed", "transfer committed")
    dfLog(
        "INFO",
        "Animal transfer %s committed: consumer=%s source=%s destination=%s clusters=%d animals=%d",
        transactionId,
        transaction.consumer,
        tostring(transaction.sourceProviderId or "external"),
        tostring(transaction.destinationProviderId),
        transaction.clusterCount,
        transaction.logicalAnimalCount
    )

    return true, {
        transactionId = transactionId,
        sourceToken = sourceToken,
        destinationToken = destinationToken,
        destinationCommitToken = destinationCommitToken,
        logicalAnimalCount = transaction.logicalAnimalCount
    }, nil
end

function DerwenFarmingAPI:subscribe(eventName, subscriberId, callback, priority)
    if not isNonEmptyString(eventName) then
        return false, "eventName must be a non-empty string"
    end
    if not isNonEmptyString(subscriberId) then
        return false, "subscriberId must be a non-empty string"
    end
    if type(callback) ~= "function" then
        return false, "callback must be a function"
    end

    local subscribers = self.subscribers[eventName]
    if subscribers == nil then
        subscribers = {}
        self.subscribers[eventName] = subscribers
    end

    for index = #subscribers, 1, -1 do
        if subscribers[index].subscriberId == subscriberId then
            table.remove(subscribers, index)
        end
    end

    self.registrationCounter = self.registrationCounter + 1
    table.insert(subscribers, {
        subscriberId = subscriberId,
        callback = callback,
        priority = tonumber(priority) or 0,
        registrationOrder = self.registrationCounter,
        failureCount = 0,
        enabled = true,
        lastError = nil
    })

    table.sort(subscribers, sortByPriorityThenOrder)
    return true
end

function DerwenFarmingAPI:unsubscribe(eventName, subscriberId)
    local subscribers = self.subscribers[eventName]
    if subscribers == nil then
        return false
    end

    for index = #subscribers, 1, -1 do
        if subscribers[index].subscriberId == subscriberId then
            table.remove(subscribers, index)
            return true
        end
    end

    return false
end

function DerwenFarmingAPI:publish(eventName, payload)
    local subscribers = self.subscribers[eventName]
    if subscribers == nil then
        return 0
    end

    local delivered = 0
    for _, entry in ipairs(copyArray(subscribers)) do
        if entry.enabled then
            local ok, errorValue = pcall(entry.callback, payload, eventName)
            if ok then
                entry.failureCount = 0
                entry.lastError = nil
                delivered = delivered + 1
            else
                entry.failureCount = entry.failureCount + 1
                entry.lastError = tostring(errorValue)
                dfLog(
                    "WARNING",
                    "Subscriber '%s' failed handling '%s': %s",
                    entry.subscriberId,
                    eventName,
                    entry.lastError
                )

                if entry.failureCount >= self.failureDisableThreshold then
                    entry.enabled = false
                end
            end
        end
    end

    return delivered
end

function DerwenFarmingAPI:dumpDiagnostics()
    dfLog("INFO", "================ Integration diagnostics ================")
    dfLog("INFO", "API %s major=%d", self.apiVersion, self.apiMajor)

    local modIds = {}
    for modId, _ in pairs(self.mods) do
        table.insert(modIds, modId)
    end
    table.sort(modIds)

    dfLog("INFO", "Registered mods: %d", #modIds)
    for _, modId in ipairs(modIds) do
        local mod = self.mods[modId]
        dfLog("INFO", "  mod=%s version=%s", mod.modId, mod.version)
    end

    local capabilities = {}
    for capability, _ in pairs(self.providers) do
        table.insert(capabilities, capability)
    end
    table.sort(capabilities)

    dfLog("INFO", "Provider capabilities: %d", #capabilities)
    for _, capability in ipairs(capabilities) do
        local owner = self.capabilityOwners[capability]
        local requiredContractVersion = owner ~= nil and owner.contractVersion or 1
        local multiProvider = owner ~= nil and owner.metadata ~= nil and owner.metadata.multiProvider == true
        local diagnosticContext = {diagnostic = true, capability = capability}
        local selected = self:resolveProvider(capability, diagnosticContext, requiredContractVersion)

        if owner ~= nil then
            dfLog(
                "INFO",
                "  capability=%s owner=%s contract=%d mode=%s selected=%s",
                capability,
                owner.ownerId,
                owner.contractVersion,
                multiProvider and "multi-provider" or "single-provider",
                multiProvider and "all-available" or (selected ~= nil and selected.providerId or "none")
            )
        else
            dfLog(
                "INFO",
                "  capability=%s owner=unassigned selected=%s",
                capability,
                selected ~= nil and selected.providerId or "none"
            )
        end

        for _, entry in ipairs(self.providers[capability]) do
            local status = "available"
            local reason = nil

            if entry.enabled ~= true then
                status = "disabled"
                reason = entry.lastError
            elseif entry.contractVersion < requiredContractVersion then
                status = "rejected-contract"
                reason = string.format("requires contract %d", requiredContractVersion)
            else
                local failuresBefore = entry.failureCount
                local available = self:_providerSupports(entry, diagnosticContext)
                if available then
                    status = multiProvider and "participating" or (selected == entry and "selected" or "available-not-selected")
                elseif entry.enabled ~= true then
                    status = "disabled"
                    reason = entry.lastError
                elseif entry.failureCount > failuresBefore then
                    status = "error"
                    reason = entry.lastError
                else
                    status = "unavailable"
                    reason = entry.lastUnavailableReason
                end
            end

            dfLog(
                "INFO",
                "    provider=%s version=%s contract=%d priority=%d enabled=%s status=%s failures=%d%s",
                entry.providerId,
                entry.providerVersion,
                entry.contractVersion,
                entry.priority,
                tostring(entry.enabled),
                status,
                entry.failureCount,
                reason ~= nil and string.format(" reason='%s'", tostring(reason)) or ""
            )
        end
    end

    local activeTransferCount = 0
    for _, _ in pairs(self.transferTransactions or {}) do activeTransferCount = activeTransferCount + 1 end
    dfLog("INFO", "Active animal-transfer transactions: %d", activeTransferCount)
    local lastTransfer = self.transferHistory ~= nil and self.transferHistory[1] or nil
    if lastTransfer ~= nil then
        dfLog(
            "INFO",
            "  lastTransfer=%s status=%s consumer=%s source=%s destination=%s clusters=%d animals=%d message='%s'",
            tostring(lastTransfer.transactionId),
            tostring(lastTransfer.status),
            tostring(lastTransfer.consumer),
            tostring(lastTransfer.sourceProviderId or "external"),
            tostring(lastTransfer.destinationProviderId),
            tonumber(lastTransfer.clusterCount) or 0,
            tonumber(lastTransfer.logicalAnimalCount) or 0,
            tostring(lastTransfer.message or "")
        )
    end

    dfLog("INFO", "=========================================================")
    return "Integration diagnostics written to log"
end

function DerwenFarmingAPI:registerConsoleCommand()
    if self.consoleCommandRegistered then
        return
    end

    if addConsoleCommand ~= nil then
        addConsoleCommand(
            "drIntegration",
            "Print Derwen Farming integration providers and state",
            "dumpDiagnostics",
            self
        )
        self.consoleCommandRegistered = true
    end
end

function DerwenFarmingAPI:removeConsoleCommand()
    if self.consoleCommandRegistered and removeConsoleCommand ~= nil then
        removeConsoleCommand("drIntegration")
        self.consoleCommandRegistered = false
    end
end

sharedApi = DerwenFarmingAPI.new()
globalRoot.g_derwenFarming = sharedApi
globalRoot.DerwenFarming = sharedApi
g_derwenFarming = sharedApi

-- The listener must also live in GIANTS' shared root, otherwise every mod gets
-- a private bootstrap and attempts to register the same console command.
local sharedBootstrap = rawget(globalRoot, "g_derwenFarmingBootstrap")
if sharedBootstrap == nil then
    sharedBootstrap = rawget(globalRoot, "DerwenFarmingBootstrap")
end

if sharedBootstrap == nil then
    sharedBootstrap = {api = sharedApi}

    function sharedBootstrap:loadMap()
        if self.api ~= nil then
            self.api:registerConsoleCommand()
        end
    end

    function sharedBootstrap:deleteMap()
        if self.api ~= nil then
            self.api:removeConsoleCommand()
        end
    end

    globalRoot.g_derwenFarmingBootstrap = sharedBootstrap
    globalRoot.DerwenFarmingBootstrap = sharedBootstrap

    if addModEventListener ~= nil then
        addModEventListener(sharedBootstrap)
    end
else
    sharedBootstrap.api = sharedApi
end

g_derwenFarmingBootstrap = sharedBootstrap

dfLog("INFO", "Shared API initialised version=%s", sharedApi.apiVersion)
