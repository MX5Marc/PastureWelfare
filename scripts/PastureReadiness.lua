-- Read-only advice over the existing pasture assessment, not an animal-health or new ground model.
local M=SheepPastureWelfare
local function finite(n) return type(n)=='number' and n==n and math.abs(n)<math.huge end
function M:getRestockingAdvice(profile)
 if profile and profile.placeable and type(self.isLiveManagementHusbandry)=='function' and not self:isLiveManagementHusbandry(profile.placeable) then return nil end
 if profile and profile.placeable and type(self.getManagementProfileForSelection)=='function' and self:getManagementProfileForSelection(profile.placeable)~=profile then return nil end
 if profile and type(self.getManagementLocalFarm)=='function' and self:getManagementLocalFarm()~=profile.farmId then return nil end
 if profile and profile.isVirtualPasture and not profile.fpManagementReplica and (self.profilesByPlaceableId or {})[profile.placeableId]~=profile then return nil end
 local a=self:getPastureAssessment(profile)
 if not a or not a.resting then return nil end
 local function advice(label,detail)
  if type(self.getManagementLocalFarm)=='function' and self:getManagementLocalFarm()~=profile.farmId then return nil end
  if profile.placeable and type(self.getManagementProfileForSelection)=='function' and self:getManagementProfileForSelection(profile.placeable)~=profile then return nil end
  if profile.isVirtualPasture and not profile.fpManagementReplica and (self.profilesByPlaceableId or {})[profile.placeableId]~=profile then return nil end
  return {label=label,detail=detail..' This is a modelled pasture indication, not a safety guarantee. Check feed, water, fencing, weather and proposed stocking before turning animals in.'}
 end
 if g_currentMission and type(g_currentMission.getIsServer)=='function' and not g_currentMission:getIsServer() then return advice('Restocking readiness not assessed',
     'Current server source observations are required.') end
 if profile.pwUnassessedHusbandry or profile.fpManagementReplica then return advice('Restocking readiness not assessed','A current, supported server pasture observation is required.') end
 if PastureTerrainWear and PastureTerrainWear.hasBare(profile) then
  return advice('Reseed bare mud patches',('Keep animals off until the soil firms up. Overseed bare ground with the Vredo Agri 290 when dry enough, or use the landscaping Meadow '
      .. 'or Grass foliage brush. Once grass covers the patches and ground damage has eased, the soil surface will recover in stages.'))
 end
 if profile.placeable then
  local p=profile.placeable
  local ok,count=pcall(function() return p:getNumOfAnimals() end)
  if not ok or not finite(count) or count%1~=0 or count<0 then return advice('Verify animal count','An empty pasture could not be confirmed from the current husbandry records.') end
  if count>0 then return advice('Check current stock records','The husbandry now contains animals; the retained pasture assessment needs its next refresh.') end
 elseif profile.isVirtualPasture then
  local manager=g_currentMission and g_currentMission.DerwenFieldPastures
  local live=false
  for _,session in pairs(type(manager)=='table' and manager.loaded and manager.sessions or {}) do
   if type(session)=='table' and session.farmId==profile.farmId and session.spwProfileId==profile.placeableId and not session.stopped and not session.isDeleted and not session.isNetworkReplica
    and type(session.storedClusters)=='table' and next(session.storedClusters)==nil and session.sheepCount==0 then live=true;break end
  end
  if not live then return advice('Check current Freeform observations',
      'The retained pasture model has no live verified empty Freeform session. Inspect current forage and ground before reusing this area.') end
 else return advice('Restocking readiness not assessed','No current pasture source could be verified.') end
 if not finite(profile.currentCondition) or profile.currentCondition<0 or profile.currentCondition>1
  or not finite(profile.maxCondition) or profile.maxCondition<=0 or profile.maxCondition>1
  or not finite(profile.poachingDamage or profile.poachingRisk) or (profile.poachingDamage or profile.poachingRisk)<0 or (profile.poachingDamage
      or profile.poachingRisk)>1 then return advice('Await pasture observations','Condition and ground-damage inputs are incomplete.') end
 local env=g_currentMission and g_currentMission.environment or {}
 local day=finite(env.currentDay) and env.currentDay or env.currentMonotonicDay
 if not finite(day) or not finite(profile.lastUpdatedDay) or profile.lastUpdatedDay<1 or profile.lastUpdatedDay>day
  or not finite(profile.lastRefreshHour) or profile.lastRefreshHour<0 or profile.lastRefreshHour>=24 then
  return advice('Await pasture observations','No completed current pasture refresh is available yet.')
 end
 if profile.lastUpdatedDay<day then return advice('Check current pasture conditions','The retained observations are from an earlier game day.') end
 if type(profile.wetnessSource)~='string' or profile.wetnessSource=='' or profile.wetnessSource=='initial' or profile.wetnessSource=='unknown'
  or not finite(profile.effectiveWetness) or profile.effectiveWetness<0 or profile.effectiveWetness>1 then
  return advice('Check ground moisture','A current ground-moisture source is unavailable.')
 end
 if a.needsRest or a.state=='Recovering naturally' or a.state=='Resting - weather hold' then
  return advice('Keep resting',a.action)
 end
 if not finite(a.cover) or a.cover<0 or a.cover>1 then return advice('Check forage before restocking',
     'Grass cover could not be verified; inspect the pasture and arrange supplementary feed where needed.') end
 if a.good and a.state=='Good condition' then return advice('Suitable for cautious restocking',a.action) end
 return advice('Check pasture before restocking',a.action)
end
local S=SheepPastureWelfarePastureManagementScreen
if S and type(S.updateScreen)=='function' then
 local update=S.updateScreen
 function S:updateScreen()
  update(self)
  if self.spwSelected and self.profile==self.spwSelectedProfile and M:getManagementProfileForSelection(self.spwSelected)~=self.spwSelectedProfile then
      self:setText(self.recoveryText,'Restocking readiness unavailable for this selection.');return end
  local advice=self.profile and M:getRestockingAdvice(self.profile)
  if advice then
   self:setText(self.statusValue,advice.label)
   self:setText(self.recoveryText,advice.detail)
  end
 end
end
