-- Read-only, server-authoritative integration evidence. This never refreshes,
-- creates or synchronises a pasture profile; model values are not examinations.
PW_WelfareObservation = {}
local O=PW_WelfareObservation
O.CAPABILITY='welfare.observation';O.PROVIDER='PastureWelfare.observation'
O.MANIFEST_VERSION='1.3.11.3'
O.runtimeModName=g_currentModName or 'unknown'
local function finite(n) return type(n)=='number' and n==n and math.abs(n)<math.huge end
local function farm(n) return finite(n) and n%1==0 and n>0 and n<=256 end
local function server()
    return g_currentMission~=nil and type(g_currentMission.getIsServer)=='function' and g_currentMission:getIsServer()==true
end
local function manager() return SheepPastureWelfare or (g_currentMission and g_currentMission.SheepPastureWelfare) end
local function provider()
    local m=manager()
    return {runtimeModName=O.runtimeModName,providerId=O.PROVIDER,manifestVersion=O.MANIFEST_VERSION,
        version=tostring(m and m.VERSION or 'unknown')}
end
local function captured()
    local e=g_currentMission and g_currentMission.environment
    if not e then return nil end
    local t={}
    if finite(e.currentMonotonicDay) then t.monotonicDay=e.currentMonotonicDay end
    if finite(e.currentDay) then t.gameDay=e.currentDay end
    if finite(e.dayTime) and e.dayTime>=0 and e.dayTime<=86400000 then t.dayTime=e.dayTime end
    return t
end
local function envelope(status,reason,owner)
    return {contractVersion=1,status=status,reason=reason,provider=provider(),ownerFarmId=owner,capturedAt=captured(),metrics={}}
end
local function livePlaceable(p)
    local list=g_currentMission and g_currentMission.placeableSystem and g_currentMission.placeableSystem.placeables
    if type(list)~='table' then return false end
    for _,entry in pairs(list) do if entry==p then return p.markedForDeletion~=true and p.isDeleted~=true end end
    return false
end
local function identity(p)
    if type(p)~='table' or not livePlaceable(p) or type(p.getUniqueId)~='function' or type(p.getOwnerFarmId)~='function' then return nil end
    local ok,id,owner=pcall(function() return p:getUniqueId(),p:getOwnerFarmId() end)
    if not ok or type(id)~='string' or #id==0 or #id>256 or id:find('[%c]') or not farm(owner) then return nil end
    return id,owner
end
local function requestedFarm(context)
    if type(context)~='table' then return nil end
    local owner=context.ownerFarmId or context.farmId
    return farm(owner) and owner or nil
end
local profileObservation
function O:isAvailable() return server() end
function O:getObservation(context)
    local owner=requestedFarm(context)
    if not server() then return envelope('unsupported','Server observations only.') end
    if not owner then return envelope('unsupported','A valid owner farm is required.') end
    if context.site and context.site.kind=='FREEFORM_PASTURE' then return self:getFreeformObservation(context) end
    if context.site and context.site.kind~='HUSBANDRY' then return envelope('unsupported','Unsupported pasture site kind.',owner) end
    local m=manager()
    if type(m)~='table' or not m.isLoaded then return envelope('loading','Pasture Welfare is not ready.',owner) end
    local p=context.placeable
    local id,actual=identity(p)
    if not id then return envelope('unsupported','A live husbandry with persistent identity is required.',owner) end
    if context.site and context.site.id~=nil and context.site.id~=id then return envelope('unsupported','Site reference does not match the live husbandry.',owner) end
    if actual~=owner then return envelope('unavailable','Site does not belong to the requested farm.',owner) end
    if not p.spec_husbandryAnimals then return envelope('unsupported','This site is not an animal husbandry.',owner) end
    local result=envelope('unavailable','No existing pasture profile is available.',owner)
    result.site={kind='HUSBANDRY',id=id}
    if type(m.getProfileForPlaceable)~='function' then return result end
    local ok,profile=pcall(m.getProfileForPlaceable,m,p)
    if not ok then result.status='error';result.reason='Pasture profile lookup failed.';return result end
    if type(profile)~='table' or profile.placeable~=p or profile.isVirtualPasture==true then return self:groundObservation(p,result,owner) end
    if profile.farmId~=owner then result.reason='Pasture profile ownership has not been refreshed.';return result end
    return profileObservation(profile,result)
end
-- Ordinary outdoor ground is a separate observation, never a grazing profile.
-- Existing v1 metrics keep their meanings; extra physical quantities are namespaced.
function O:groundObservation(p,result,owner)
    local m=manager()
    if type(m.getHusbandryGroundObservation)~='function' then return result end
    local ok,ground=pcall(m.getHusbandryGroundObservation,m,p,owner)
    local id,actual=identity(p)
    if not ok or not id or actual~=owner or not result.site or result.site.id~=id
        or type(ground)~='table' or ground.status~='available' or ground.ownerFarmId~=owner or ground.siteId~=id then return result end
    local e=g_currentMission.environment or {}
    if ground.observedDay~=e.currentDay then return result end
    result.status='available';result.reason='Outdoor ground observations; no supported animal grazing-condition model.'
    result.observedDay=ground.observedDay;result.ageDays=0;result.observationTimeBasis='environment.currentDay'
    result.groundMetrics={};result.groundSampleCount=ground.sampleCount
    for key,row in pairs(ground.metrics or {}) do
        local copy={};for k,v in pairs(row) do if type(v)~='table' then copy[k]=v end end
        result.groundMetrics[key]=copy
    end
    for _,key in ipairs({'condition','welfare','poaching','shelter','residualSward'}) do
        result.metrics[key]={status='unavailable',unit='ratio',basis='modelled',reason='No supported PW grazing model for this husbandry.'}
    end
    local wet=result.groundMetrics.wetness
    result.metrics.wetness={status='unavailable',unit='ratio',basis='modelled',reason='Current ground moisture unavailable.'}
    if wet and wet.status=='available' and finite(wet.value) and wet.value>=0 and wet.value<=1.25 then
        result.metrics.wetness={status='available',value=math.min(1,wet.value),unit='ratio',basis='modelled',
            provenance='RWSM_READ_ONLY_OUTDOOR_SAMPLES:SURFACE_SATURATION_CAPPED_AT_ONE',
            timeBasis='environment.currentDay',observedDay=ground.observedDay}
    end
    return result
end
function profileObservation(profile,result)
    local m=manager()
    -- Profile.lastUpdatedDay is game-calendar day (manager:getCurrentDay), not
    -- necessarily monotonic day. Keep the clock basis explicit for consumers.
    local e=g_currentMission.environment or {}
    local sourceDay=profile.lastUpdatedDay
    local currentDay=finite(e.currentDay) and e.currentDay or e.currentMonotonicDay
    local ready=finite(sourceDay) and sourceDay>=1 and finite(profile.lastRefreshHour)
        and profile.lastRefreshHour>=0 and profile.lastRefreshHour<24 and finite(currentDay) and sourceDay<=currentDay
    result.status='available';result.reason=nil
    result.observationTimeBasis=finite(e.currentDay) and 'environment.currentDay' or 'environment.currentMonotonicDay'
    if ready then result.observedDay=sourceDay;result.ageDays=currentDay-sourceDay end
    local function metric(key,value,valid,provenance,reason)
        local row={unit='ratio',status='unavailable',basis='modelled',timeBasis='profile-last-refresh',provenance=provenance,reason=reason}
        if not ready then row.status='initial';row.reason='No completed profile refresh is available.'
        elseif valid and finite(value) and value>=0 and value<=1 then
            row.status=sourceDay<currentDay and 'stale' or 'available'
            row.value=value;row.observedDay=sourceDay
            row.reason=sourceDay<currentDay and 'The model was last refreshed on an earlier game day.' or nil
        end
        result.metrics[key]=row
    end
    local alpaca = type(m.isAlpacaProfile)=='function' and m:isAlpacaProfile(profile)
    local complete = not alpaca or profile.alpacaDemandAvailable==true
    metric('condition',profile.currentCondition,complete,'MODELLED_PASTURE_CONDITION','Condition model or native alpaca feed demand is unavailable.')
    metric('welfare',profile.welfareScore,complete,'MODELLED_PASTURE_WELFARE','Welfare model or native alpaca feed demand is unavailable.')
    metric('poaching',profile.poachingRisk,true,'MODELLED_ACCUMULATED_POACHING','Poaching model is unavailable.')
    local wet=profile.wetnessSource
    metric('wetness',profile.effectiveWetness,type(wet)=='string' and wet~='' and wet~='initial' and wet~='unknown',
        'MODELLED_WETNESS:'..tostring(wet or 'unknown'),'Wetness source is initial or unavailable.')
    metric('shelter',profile.shelterScore,profile.shelterDataAvailable==true and profile.shelterScanCompleted==true,
        'MODELLED_SHELTER:'..tostring(profile.shelterScanSource or 'unknown'),'A completed shelter observation is unavailable.')
    if finite(profile.shelterLastScanDay) and profile.shelterLastScanDay>=1 then
        result.metrics.shelter.inputObservedDay=profile.shelterLastScanDay
    end
    metric('residualSward',profile.residualSwardRatio,profile.hasResidualSwardData==true,
        'MODELLED_RESIDUAL_SWARD','Residual sward data is unavailable.')

    -- This timestamp belongs to the model, unlike capturedAt which dates this read.
    local stamp=profile.refreshStamp
    if server() and stamp and stamp.ownerFarmId==result.ownerFarmId then
        result.refreshStamp={day=stamp.day,hour=stamp.hour,calendarDay=stamp.calendarDay}
    end
    return result
end
-- Virtual evidence is resolved through the authoritative inventory, never a UI proxy
-- or an arbitrary caller-provided session. This path is read-only on both mods.
function O:getFreeformObservation(context)
    local owner=requestedFarm(context)
    local site=context and context.site
    local result=envelope('unavailable','No live Freeform pasture observation is available.',owner)
    if not server() or not owner then result.status='unsupported';return result end
    if type(site)~='table' or site.kind~='FREEFORM_PASTURE' or type(site.id)~='string'
        or #site.id==0 or #site.id>200 or site.id:find('[%c]') then result.status='unsupported';return result end
    result.site={kind='FREEFORM_PASTURE',id=site.id}
    local m=manager()
    if type(m)~='table' or not m.isLoaded then result.status='loading';return result end
    local api=g_derwenFarming
    if type(api)~='table' or type(api.callProvider)~='function' then return result end
    local called,ok,value=pcall(api.callProvider,api,'pasture.inventory','FreeformPastures.inventory','getSite',nil,
        {ownerFarmId=owner,site={kind='FREEFORM_PASTURE',id=site.id}})
    if not called or not ok or type(value)~='table' or value.contractVersion~=1
        or value.status~='available' or value.ownerFarmId~=owner then return result end
    local facts=value.site
    if type(facts)~='table' or facts.kind~='FREEFORM_PASTURE' or facts.id~=site.id
        or facts.ownerFarmId~=owner or type(facts.source)~='table' or facts.source.farmId~=owner
        or type(facts.observationRef)~='table' or facts.observationRef.providerId~='FreeformPastures'
        or type(facts.observationRef.profileId)~='string' or type(m.getVirtualPastureIdentity)~='function' then return result end
    local mapped,profileId=pcall(m.getVirtualPastureIdentity,m,'FreeformPastures',facts.source)
    if not mapped or profileId~=facts.observationRef.profileId then return result end
    local profile=(m.profilesByPlaceableId or {})[profileId]
    if type(profile)~='table' or profile.isVirtualPasture~=true or profile.farmId~=owner
        or profile.virtualProviderId~='FreeformPastures' or profile.placeableId~=profileId or profile.isDeleted then return result end
    return profileObservation(profile,result)
end
function O:listSites(context)
    local owner=requestedFarm(context)
    local result=envelope('available',nil,owner);result.sites={}
    if not server() or not owner then result.status='unsupported';result.reason='A valid farm and server context are required.';return result end
    local m=manager()
    if type(m)~='table' or not m.isLoaded then result.status='loading';result.reason='Pasture Welfare is not ready.';return result end
    local list=g_currentMission.placeableSystem and g_currentMission.placeableSystem.placeables
    if type(list)~='table' then result.status='loading';result.reason='Husbandry list is not ready.';return result end
    local seen={}
    for _,p in pairs(list) do
        local id,actual=identity(p)
        if id and actual==owner and not seen[id] and p.spec_husbandryAnimals then
            local observation=self:getObservation({ownerFarmId=owner,placeable=p})
            if observation.status=='available' then seen[id]=true;result.sites[#result.sites+1]=observation end
        end
    end
    table.sort(result.sites,function(a,b) return a.site.id<b.site.id end)
    return result
end
function O:uninstall()
    local api=self.api
    if api and type(api.getProviders)=='function' and type(api.unregisterProvider)=='function' then
        for _,entry in ipairs(api:getProviders(self.CAPABILITY,true) or {}) do
            if entry.providerId==self.PROVIDER and entry.implementation==self then api:unregisterProvider(self.CAPABILITY,self.PROVIDER);break end
        end
    end
    self.api=nil
end
function O:install()
    local api=g_derwenFarming
    if self.api==api and api~=nil then return true end
    if self.api then self:uninstall() end
    if type(api)~='table' or type(api.registerProvider)~='function' then return false end
    local ok=api:registerProvider({capability=self.CAPABILITY,providerId=self.PROVIDER,ownerMod=self.runtimeModName,
        providerVersion=self.MANIFEST_VERSION,contractVersion=1,priority=100,implementation=self,
        metadata={readOnly=true,serverMutation=false,authoritative=true,sourceTime=true,perMetricValidity=true}})
    if ok then self.api=api end
    return ok==true
end
function O:loadMap() self.stopped=false;self:install() end
function O:update(dt)
    if self.stopped then return end
    self.timer=(self.timer or 0)+(dt or 0)
    if self.timer>=1000 then self.timer=0;self:install() end
end
function O:deleteMap() self.stopped=true;self:uninstall() end
O:install()
if addModEventListener then addModEventListener(O) end
