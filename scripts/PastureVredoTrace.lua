-- Per-instance Agri 290 repair and opt-in work area diagnostics.
local M = SheepPastureWelfare
local attached = {}
local traceEnabled = false
local unpackValues = unpack or table.unpack

local function pack(...)
    return {n=select("#", ...), ...}
end

local function isAgri290(vehicle)
    local filename = tostring(vehicle.configFileName or ""):lower():gsub("\\", "/")
    local suffix = "/vehicles/vredo/agri290/agri290.xml"
    return filename:sub(-#suffix) == suffix
        and (vehicle.customEnvironment == "pdlc_vredoPack"
            or filename:find("$pdlcdir$vredopack/", 1, true)
            or ("/"..filename):find("/pdlc/vredopack/", 1, true))
end

local function seedLevel(vehicle)
    if not FillType or not FillType.SEEDS or not vehicle.getFillUnits
        or not vehicle.getFillUnitFillType or not vehicle.getFillUnitFillLevel then return nil end
    local total = 0
    for index in ipairs(vehicle:getFillUnits()) do
        if vehicle:getFillUnitFillType(index) == FillType.SEEDS then
            total = total + vehicle:getFillUnitFillLevel(index)
        end
    end
    return total
end

local function grassPixels(x, z, wx, wz, hx, hz)
    if not g_fruitTypeManager or not DensityMapModifier or not DensityMapFilter then return nil end
    local result, stateSum = 0, 0
    for _, name in ipairs({"GRASS", "MEADOW"}) do
        local fruit = g_fruitTypeManager:getFruitTypeByName(name)
        if fruit and fruit.terrainDataPlaneId and fruit.numStateChannels > 0 then
            local modifier = DensityMapModifier.new(fruit.terrainDataPlaneId, fruit.startStateChannel,
                fruit.numStateChannels, g_terrainNode)
            modifier:setParallelogramWorldCoords(x,z,wx,wz,hx,hz,DensityCoordType.POINT_POINT_POINT)
            local filter = DensityMapFilter.new(modifier)
            filter:setValueCompareParams(DensityValueCompareType.BETWEEN, 1, 2^fruit.numStateChannels-1)
            local states, pixels = modifier:executeGet(filter)
            result = math.max(result, pixels or 0)
            stateSum = stateSum + (states or 0)
        end
    end
    return result, stateSum
end

local function areaSample(vehicle, area)
    local x, _, z = getWorldTranslation(area.start)
    local wx, _, wz = getWorldTranslation(area.width)
    local hx, _, hz = getWorldTranslation(area.height)
    local cx, cz = (wx+hx)/2, (wz+hz)/2
    local field = FSDensityMapUtil.getFieldDataAtWorldPosition(cx, 0, cz)
    local site = "none"
    local farm = vehicle:getActiveFarm()
    for _, profile in ipairs(M.profileList or {}) do
        if profile.farmId == farm then
            for _, record in ipairs(profile.terrainWearPatchRecords or {}) do
                if record.bare and math.abs(cx-record.x) <= record.radius and math.abs(cz-record.z) <= record.radius then
                    site = profile.name or profile.placeableId
                    break
                end
            end
        end
        if site ~= "none" then break end
    end
    local pixels, states = grassPixels(x,z,wx,wz,hx,hz)
    return {x=x,z=z,wx=wx,wz=wz,hx=hx,hz=hz,field=field,site=site,before=pixels,statesBefore=states}
end

local function finish(vehicle, trace)
    if #trace.samples == 0 then return end
    local after = seedLevel(vehicle)
    for _, sample in ipairs(trace.samples) do
        local pixels, states = grassPixels(sample.x,sample.z,sample.wx,sample.wz,sample.hx,sample.hz)
        print(string.format(("SPW Vredo trace function=%s type=%s fieldAtCenter=%s scarAtCenter=%s area=%.2f,%.2f/%.2f,%.2f/%.2f,%.2f result=%s,%s "
            .. "seedBefore=%s seedAfter=%s grassBefore=%s grassAfter=%s grassStateBefore=%s grassStateAfter=%s repair=%s"),
            sample.callback, sample.kind, tostring(sample.field), tostring(sample.site),
            sample.x,sample.z,sample.wx,sample.wz,sample.hx,sample.hz,
            tostring(sample.result[1]),tostring(sample.result[2]),tostring(trace.seedBefore),tostring(after),
            tostring(sample.before),tostring(pixels),tostring(sample.statesBefore),tostring(states),trace.repairOutcome))
    end
end

local function repairAfterNative(vehicle, area, seedBefore)
    local x, _, z = getWorldTranslation(area.start)
    local wx, _, wz = getWorldTranslation(area.width)
    local hx, _, hz = getWorldTranslation(area.height)
    local after = seedLevel(vehicle)
    if after and after < seedBefore then
        local farm = vehicle:getActiveFarm()
        local pixels = M:repairAgri290Strip(farm, x, z, wx, wz, hx, hz)
        if pixels > 0 and traceEnabled and (g_currentMission.time or 0) >= (M.nextAgriRepairLog or 0) then
            M.nextAgriRepairLog = (g_currentMission.time or 0) + 1000
            print(string.format("SPW Vredo repair pixels=%d farm=%d at=%.2f,%.2f", pixels, farm, x, z))
        end
        return pixels > 0 and "planted" or "no-eligible-pixels"
    end
    return "no-native-debit"
end

-- Refresh cached slots after the native start listeners, before WorkArea
-- checks access and invokes the processor for this tick.
local function bindAreas(vehicle, trace)
    for _, area in ipairs(vehicle.spec_workArea.workAreas or {}) do
        local original = area.processingFunction
        local entry = trace.areas[area]
        if type(original) == "function" and (not entry or original ~= entry.observe) then
            local function observe(target, workArea, dt)
                local ok, sample
                if trace.capture then
                    ok, sample = pcall(areaSample, target, workArea)
                    if not ok and not trace.sampleError then
                        trace.sampleError = true
                        print("SPW Vredo trace area read failed: " .. tostring(sample))
                    end
                end
                if traceEnabled then trace.calls = trace.calls + 1 end
                trace.processed = (trace.processed or 0) + 1
                local seedBefore
                if M.isLoaded and workArea.functionName == "processOverSeedingArea" then
                    local read, level = pcall(seedLevel, target)
                    if read then seedBefore = level end
                end
                local result = pack(original(target, workArea, dt))
                if seedBefore and seedBefore > 0 and type(result[1]) == "number" and result[1] > 0 then
                    -- Debit may happen in postprocessing or a native end listener.
                    -- Only attribute it to the Agri if this was the sole processor.
                    trace.repair = {area=workArea, seedBefore=seedBefore}
                end
                if ok and sample then
                    sample.callback, sample.kind = tostring(workArea.functionName), tostring(workArea.type)
                    sample.result = result
                    trace.samples[#trace.samples+1] = sample
                end
                return unpackValues(result, 1, result.n)
            end
            trace.areas[area] = {original=original, observe=observe}
            area.processingFunction = observe
        end
    end
end

local function attach(vehicle)
    if not isAgri290(vehicle) or not vehicle.isServer or not vehicle.spec_workArea then return false end
    local listeners = vehicle.eventListeners
    if type(listeners) ~= "table" or type(listeners.onStartWorkAreaProcessing) ~= "table"
        or type(listeners.onEndWorkAreaProcessing) ~= "table" then return false end
    local trace = {areas={}, samples={}, nextSample=0, cycles=0, calls=0}
    local start = {onStartWorkAreaProcessing=function(target)
        bindAreas(target, trace)
        if traceEnabled then trace.cycles = trace.cycles + 1 end
        trace.samples = {}
        trace.processed = 0
        trace.repair = nil
        trace.capture = traceEnabled and (g_currentMission.time or 0) >= trace.nextSample
        if trace.capture then
            local ok, level = pcall(seedLevel, target)
            trace.seedBefore = ok and level or nil
        end
    end}
    local stop = {onEndWorkAreaProcessing=function(target)
        local repair = trace.repair
        trace.repairOutcome = repair and "multiple-processors" or "no-positive-work"
        if repair and trace.processed == 1 then
            local repaired, err = pcall(repairAfterNative, target, repair.area, repair.seedBefore)
            trace.repairOutcome = repaired and err or "error"
            if not repaired and not trace.repairError then
                trace.repairError = true
                print("SPW Vredo repair failed: " .. tostring(err))
            end
        end
        if #trace.samples > 0 then
            trace.nextSample = (g_currentMission.time or 0) + 1000
            local ok, err = pcall(finish, target, trace)
            if not ok then print("SPW Vredo trace sample failed: " .. tostring(err)) end
        end
    end}
    trace.start, trace.stop = start, stop
    trace.startList, trace.stopList = listeners.onStartWorkAreaProcessing, listeners.onEndWorkAreaProcessing
    bindAreas(vehicle, trace)
    if next(trace.areas) == nil then return false end
    table.insert(trace.startList, start)
    table.insert(trace.stopList, stop)
    attached[vehicle] = trace
    return true
end

local function removeListener(list, listener)
    for index, current in ipairs(list or {}) do
        if current == listener then table.remove(list, index); return end
    end
end

local function detach(vehicle, trace)
    removeListener(trace.startList, trace.start)
    removeListener(trace.stopList, trace.stop)
    for area, entry in pairs(trace.areas) do
        if area.processingFunction == entry.observe then area.processingFunction = entry.original end
    end
    attached[vehicle] = nil
end

function M:stopAgri290Trace()
    for vehicle, trace in pairs(attached) do detach(vehicle, trace) end
    traceEnabled = false
    self.nextAgriRepairScan, self.nextAgriRepairLog = nil, nil
end

function M:refreshAgri290Implements()
    if not g_currentMission or not g_currentMission:getIsServer() then return 0 end
    local count, live = 0, {}
    local system = g_currentMission.vehicleSystem
    for _, vehicle in pairs(system and system.vehicles or {}) do
        local trace = attached[vehicle]
        local listeners = vehicle.eventListeners
        if trace and (not listeners or trace.startList ~= listeners.onStartWorkAreaProcessing
            or trace.stopList ~= listeners.onEndWorkAreaProcessing) then
            detach(vehicle, trace)
            trace = nil
        end
        if trace then bindAreas(vehicle, trace) end
        if trace or attach(vehicle) then
            live[vehicle] = true
            count = count + 1
        end
    end
    for vehicle, trace in pairs(attached) do
        if not live[vehicle] then detach(vehicle, trace) end
    end
    return count
end

function M:updateAgri290Implements()
    if not g_currentMission or not g_currentMission:getIsServer() then return end
    local now = g_currentMission.time or 0
    if now < (self.nextAgriRepairScan or 0) then return end
    self.nextAgriRepairScan = now + 1000
    self:refreshAgri290Implements()
    if self.flushAgriSeedFinish then self:flushAgriSeedFinish() end
end

function M:consoleTraceAgri290(mode)
    if mode == "off" then
        local cycles, calls = 0, 0
        for _, trace in pairs(attached) do
            cycles, calls = cycles + trace.cycles, calls + trace.calls
        end
        traceEnabled = false
        if not self.isLoaded then self:stopAgri290Trace() end
        return string.format("SPW Vredo trace stopped: work cycles=%d processor calls=%d", cycles, calls)
    end
    if mode ~= "on" or not g_currentMission or not g_currentMission:getIsServer() then
        return "Usage on the server: spwTraceAgri290 on|off"
    end
    self:stopAgri290Trace()
    traceEnabled = true
    return string.format("SPW Vredo trace attached to %d loaded Agri 290 implements", self:refreshAgri290Implements())
end
