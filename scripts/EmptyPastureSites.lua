-- UI-only records for live owned husbandries without a supported pasture model.
-- Empty supported pastures remain ordinary model profiles; unsupported inputs
-- never become soil/grass/welfare estimates or authoritative observation data.
local M=SheepPastureWelfare
local function finite(n) return type(n)=='number' and n==n and math.abs(n)<math.huge end
local function real(p)
 return type(p)=='table' and p.spec_husbandryAnimals~=nil and not p.isDeleted and not p.isDeleting and not p.markedForDeletion
  and p.fpIsFreeformPastureUIProxy~=true and p.fpIsFreeformPastureVisualProxy~=true and p.fpIsFreeformPastureOwner~=true
end
function M:isLiveManagementHusbandry(p)
 if self.managementIntegrationStopped or not real(p) then return false end
 local owner=self:getManagementLocalFarm()
 if not owner or type(p.getOwnerFarmId)~='function' then return false end
 local ok,id=pcall(p.getOwnerFarmId,p)
 if not ok or id~=owner then return false end
 for _,candidate in ipairs(self:getAllHusbandryPlaceables()) do if candidate==p then return true end end
 return false
end
function M:getUnassessedHusbandryView(p)
 if not self.isLoaded or not self:isLiveManagementHusbandry(p) then return nil end
 self.unassessedHusbandryViews=self.unassessedHusbandryViews or setmetatable({},{__mode='kv'})
 local view=self.unassessedHusbandryViews[p]
 if not view then view={pwUnassessedHusbandry=true,placeable=p};self.unassessedHusbandryViews[p]=view end
 view.farmId=self:getManagementLocalFarm();view.placeableId=PastureProfile.getPlaceableId(p)
 view.name=PastureProfile.getPlaceableName(p);view.advisorDisplayName=view.name
 local ok,count=false,nil
 if type(p.getNumOfAnimals)=='function' then ok,count=pcall(p.getNumOfAnimals,p) end
 view.numSheep=ok and finite(count) and count%1==0 and count>=0 and count<=10000000 and count or nil
 -- Count/name getters can invoke external callbacks. Recheck ownership and life.
 if not self:isLiveManagementHusbandry(p) then return nil end
 return view
end
local selection=M.getManagementProfileForSelection
function M:getManagementProfileForSelection(selected)
 local profile=selection(self,selected)
 if profile then return profile end
 if not self.isLoaded then return nil end
 return self:getUnassessedHusbandryView(selected)
end
local rows=M.getAdvisorPastures
function M:getAdvisorPastures()
 local out,seen={},{}
 for _,profile in ipairs(rows(self)) do
  -- Retain valid model profiles regardless of animal count, including zero.
  if profile.placeable==nil or self:isLiveManagementHusbandry(profile.placeable) then
   out[#out+1]=profile;if profile.placeable then seen[profile.placeable]=true end
  end
 end
 for _,p in ipairs(self:getAllHusbandryPlaceables()) do
  if not seen[p] then
   local view=self:getUnassessedHusbandryView(p)
   if view then out[#out+1]=view;seen[p]=true end
  end
 end
 table.sort(out,function(a,b)
  local an,bn=tostring(a.advisorDisplayName or a.name or ''),tostring(b.advisorDisplayName or b.name or '')
  return an==bn and tostring(a.placeableId or '')<tostring(b.placeableId or '') or an<bn
 end)
 return out
end
local assessment=M.getPastureAssessment
function M:getPastureAssessment(profile)
 if not profile or not profile.pwUnassessedHusbandry then return assessment(self,profile) end
 local fresh=self:getUnassessedHusbandryView(profile.placeable)
 if fresh~=profile then return nil end
 return {profile=profile,name=profile.name,condition=0,maximum=1,damage=0,wetness=0,cover=nil,
  count=fresh and profile.numSheep or 0,stocking=0,needsRest=false,good=false,recovery=0,resting=fresh and profile.numSheep==0,
  state='Pasture condition not assessed',reason='A supported pasture model or current pasture inputs are unavailable for this husbandry',
  action='Animal occupancy does not determine pasture condition. This listing does not estimate soil, grass, poaching or animal welfare.'}
end
local dialogue=M.getAdvisorDialogue
function M:getAdvisorDialogue(topic,selected)
 if selected and selected.pwUnassessedHusbandry then
  return {{title='Pasture condition not assessed',
      text=('This husbandry is listed even when empty. No supported pasture model or current pasture measurements are available here.\n\nMissing '
      .. 'data is not a finding of poor animal care. No soil-condition, grass-cover, poaching or rest recommendation is inferred.')}}
 end
 if not selected and (topic=='overview' or topic=='rest' or topic=='good') then
  for _,p in ipairs(self:getAdvisorPastures()) do if p.pwUnassessedHusbandry then
   return {{title='Assessment coverage',text=('All owned husbandries are listed, including empty sites. Supported pasture models provide environmental observations; other '
       .. 'husbandries remain explicitly not assessed.\n\nUnassessed sites are not counted as good condition or needing rest.')}}
  end end
 end
 return dialogue(self,topic,selected)
end
local screen=SheepPastureWelfarePastureManagementScreen
if screen and type(screen.updateScreen)=='function' then
 local close=screen.onClose
 if type(close)=='function' then function screen:onClose(...)
  if self.profile and self.profile.pwUnassessedHusbandry then self.profile=nil end
  return close(self,...)
 end end
 local updateScreen=screen.updateScreen
 function screen:updateScreen()
  updateScreen(self)
  local p=self.profile
  if p and p.pwUnassessedHusbandry and M:isLiveManagementHusbandry(p.placeable) then
   for _,key in ipairs({'conditionValue','coverValue','damageValue'}) do self:setText(self[key],'Not assessed') end
   self:setText(self.animalsValue,p.numSheep~=nil and tostring(p.numSheep) or 'Unavailable')
   self:setText(self.conditionsText,'Pasture moisture, stocking capacity and soil potential: not assessed')
   self:setText(self.recoveryText,'No pasture recovery estimate is available for this husbandry.')
  end
  for _,row in ipairs(M:getAdvisorPastures()) do if row.pwUnassessedHusbandry then
   self:setText(self.farmSummary,'All owned husbandries shown; unsupported pasture conditions remain not assessed')
   break
  end end
 end
end
for _,name in ipairs({'loadMap','deleteMap'}) do
 local original=M[name]
 if type(original)=='function' then M[name]=function(self,...)
  self.unassessedHusbandryViews=nil
  local current=screen and screen.INSTANCE
  if current and current.profile and current.profile.pwUnassessedHusbandry then current.profile=nil end
  return original(self,...)
 end end
end
