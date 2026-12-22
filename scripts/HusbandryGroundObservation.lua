-- Environmental observations for real outdoor husbandries without a PW grazing
-- model. No animal rules, simulation defaults, feed changes or persistent state.
local M=SheepPastureWelfare
local function finite(v) return type(v)=='number' and v==v and math.abs(v)<math.huge end
local function live(p,owner)
 if type(p)~='table' or not p.spec_husbandryAnimals or p.isDeleted or p.isDeleting or p.markedForDeletion
  or p.fpIsFreeformPastureUIProxy or p.fpIsFreeformPastureVisualProxy or p.fpIsFreeformPastureOwner
  or type(p.getOwnerFarmId)~='function' or type(p.getUniqueId)~='function' then return nil end
 local ok,id,farm=pcall(function()return p:getUniqueId(),p:getOwnerFarmId()end)
 if not ok or farm~=owner or type(id)~='string' or #id==0 or #id>256 or id:find('[%c]') then return nil end
 local list=g_currentMission and g_currentMission.placeableSystem and g_currentMission.placeableSystem.placeables
 for _,candidate in pairs(list or {}) do if candidate==p then return id end end
end
local function boundary(p)
 if type(p.getOutdoorContourPolygon)~='function' then return nil end
 local ok,poly=pcall(p.getOutdoorContourPolygon,p)
 if not ok or type(poly)~='table' or type(poly.getNumVertices)~='function'
  or type(poly.getVertices)~='function' or type(poly.iteratorVertices)~='function' then return nil end
 local counted,n=pcall(poly.getNumVertices,poly);local read,src=pcall(poly.getVertices,poly)
 if not counted or not finite(n) or n%1~=0 or n<3 or n>512 or not read or type(src)~='table' or #src~=2*n then return nil end
 local v,area,entries={},0,0
 for k,x in pairs(src) do
  if not finite(k) or k%1~=0 or k<1 or k>2*n or not finite(x) or math.abs(x)>10000000 then return nil end
  entries=entries+1;v[k]=x
 end
 if entries~=2*n then return nil end
 for i=1,n do local j=i%n+1;area=area+v[2*i-1]*v[2*j]-v[2*j-1]*v[2*i] end
 if not finite(area) or math.abs(area)<.000001 then return nil end
 return v,n
end
local function inside(x,z,v,n)
 local yes=false;local j=n
 for i=1,n do
  local ax,az,bx,bz=v[i*2-1],v[i*2],v[j*2-1],v[j*2]
  if (az>z)~=(bz>z) and x<(bx-ax)*(z-az)/(bz-az)+ax then yes=not yes end
  j=i
 end
 return yes
end
local fields={wetness={'surfaceSaturation01',1.25,'ratio'},bearingCapacity={'bearingCapacity01',1,'ratio'},
 topsoilCompaction={'topsoilCompaction01',1,'ratio'},shearDamage={'shearDamage01',1,'ratio'},rutDepth={'rutDepthM',1,'m'}}
local function reader()
 local root=_G;local meta=getmetatable(_G)
 if meta and type(meta.__index)=='table' then root=meta.__index end
 local owners={_G,root}
 for _,name in ipairs({'FS25_RealisticWaterSoilManagement','RealisticWaterSoilManagement'}) do
  local env=rawget(root,name) or rawget(_G,name)
  if type(env)=='table' then owners[#owners+1]=env end
 end
 for _,owner in ipairs(owners) do
  local api=rawget(owner,'RWSM85Agronomy')
  if type(api)=='table' and type(api.getReadOnlyStateAtPosition)=='function' then return api.getReadOnlyStateAtPosition end
 end
end
local function ratio(value) return finite(value) and value/100 or nil end
-- The construction ghost has no persistent ID. Keep its bounded samples
-- separate from live husbandry validation, profiles and their observation cache.
function M:sampleConstructionGround(vertices)
 local n=#vertices/2
 if n<3 or n>128 or n%1~=0 then return end
 local minX,maxX,minZ,maxZ=vertices[1],vertices[1],vertices[2],vertices[2]
 local area=0
 for i=1,n do
  local x,z=vertices[2*i-1],vertices[2*i]
  if not finite(x) or not finite(z) then return end
  local j=i%n+1
  area=area+x*vertices[2*j]-z*vertices[2*j-1]
  minX,maxX=math.min(minX,x),math.max(maxX,x)
  minZ,maxZ=math.min(minZ,z),math.max(maxZ,z)
 end
 if math.abs(area)<0.000001 then return end
 local points,rows={},{}
 for ix=1,5 do for iz=1,5 do
  local x,z=minX+(maxX-minX)*(ix-.5)/5,minZ+(maxZ-minZ)*(iz-.5)/5
  if inside(x,z,vertices,n) then points[#points+1]={x=x,z=z} end
 end end
 if #points<3 then return end
 local read=g_currentMission and g_currentMission:getIsServer() and reader()
 if not read then return points,rows end
 local samples={}
 for i,point in ipairs(points) do
  local ok,state=pcall(read,point.x,point.z)
  if not ok or type(state)~='table' then return points,rows end
  samples[i]={surfaceSaturation01=ratio(state.surfaceSaturation),bearingCapacity01=state.bearingCapacity,
   topsoilCompaction01=ratio(state.topCompaction),shearDamage01=ratio(state.shearDamage),rutDepthM=state.rutDepth}
 end
 for name,def in pairs(fields) do
  local total,low,high=0,math.huge,-math.huge
  for _,sample in ipairs(samples) do
   local value=sample[def[1]]
   if not finite(value) or value<0 or value>def[2] then total=nil;break end
   total=total+value;low=math.min(low,value);high=math.max(high,value)
  end
  if total then rows[name]={value=total/#samples,minimum=low,maximum=high} end
 end
 return points,rows
end
function M:getHusbandryGroundObservation(p,owner)
 local out={status='unavailable',reason='A verified outdoor boundary and current server ground readings are required.',metrics={}}
 local mission=g_currentMission
 if not self.isLoaded or not mission or type(mission.getIsServer)~='function' or not mission:getIsServer() then return out end
 local id=live(p,owner);if not id then return out end
 local vertices,n=boundary(p);if not vertices or live(p,owner)~=id then return out end
 local env=mission.environment or {};local day,time=env.currentDay,env.dayTime
 if not finite(day) or day<1 or not finite(time) or time<0 or time>=86400000 then return out end
 local signature=table.concat(vertices,',')
 local read=reader();if not read then return out end
 self.husbandryGroundCache=self.husbandryGroundCache or setmetatable({},{__mode='k'})
 local cache=self.husbandryGroundCache[p]
 if cache and cache.reader==read and cache.owner==owner and cache.id==id and cache.boundary==signature and cache.day==day
  and time>=cache.time and time-cache.time<60000 then return cache.value end
 local minX,maxX,minZ,maxZ=vertices[1],vertices[1],vertices[2],vertices[2]
 for i=1,n do minX=math.min(minX,vertices[2*i-1]);maxX=math.max(maxX,vertices[2*i-1]);minZ=math.min(minZ,vertices[2*i]);maxZ=math.max(maxZ,vertices[2*i]) end
 local samples={}
 -- Bounded interior grid: report sampled ranges, never claim entire-site safety.
 for ix=1,5 do for iz=1,5 do
  local x,z=minX+(maxX-minX)*(ix-.5)/5,minZ+(maxZ-minZ)*(iz-.5)/5
  if inside(x,z,vertices,n) then
   -- Pinned RWSM declares this reader as a dot function (x,z), with a
   -- transient projection for unseen cells. Never use getAtPosition/API fallback.
   local ok,state=pcall(read,x,z)
   if not ok or type(state)~='table' then return out end
   samples[#samples+1]={surfaceSaturation01=ratio(state.surfaceSaturation),bearingCapacity01=state.bearingCapacity,
    topsoilCompaction01=ratio(state.topCompaction),shearDamage01=ratio(state.shearDamage),rutDepthM=state.rutDepth}
  end
 end end
 local finalVertices=boundary(p)
 if #samples<3 or live(p,owner)~=id or not finalVertices or table.concat(finalVertices,',')~=signature
  or g_currentMission~=mission or mission.environment~=env or env.currentDay~=day or env.dayTime~=time
  or reader()~=read then return out end
 out.status='available';out.reason=nil;out.source='RWSM sampled outdoor ground';out.sampleCount=#samples
 out.observedDay=day;out.observedDayTime=time;out.ownerFarmId=owner;out.siteId=id
 for key,def in pairs(fields) do
  local row={status='unavailable',unit=def[3],basis='modelled',provenance='RWSM_READ_ONLY_OUTDOOR_SAMPLES:'..key,
   timeBasis='environment.currentDay',observedDay=day,reason='A valid reading is required at every sampled point.'}
  local total,low,high=0,math.huge,-math.huge
  for _,state in ipairs(samples) do
   local value=state[def[1]]
   if not finite(value) or value<0 or value>def[2] then total=nil;break end
   total=total+value;low=math.min(low,value);high=math.max(high,value)
  end
  if total then row.status='available';row.value=total/#samples;row.minimum=low;row.maximum=high;row.reason=nil end
  out.metrics[key]=row
 end
 self.husbandryGroundCache[p]={reader=read,owner=owner,id=id,boundary=signature,day=day,time=time,value=out}
 return out
end
local view=M.getUnassessedHusbandryView
function M:getUnassessedHusbandryView(p)
 local result=view(self,p)
 if result then result.pwGroundObservation=self:getHusbandryGroundObservation(p,result.farmId) end
 if result and not self:isLiveManagementHusbandry(p) then return nil end
 return result
end
local S=SheepPastureWelfarePastureManagementScreen
if S and type(S.updateScreen)=='function' then
 local update=S.updateScreen
 function S:updateScreen()
  update(self)
  local profile=self.profile
  if not profile or not profile.pwUnassessedHusbandry or not M:isLiveManagementHusbandry(profile.placeable) then return end
  local observation=profile.pwGroundObservation
  if not observation or observation.status~='available' then return end
  local metrics=observation.metrics
  local function value(key)
   local row=metrics[key]
   return row and row.status=='available' and row.value or nil
  end
  local function percent(key) local v=value(key);return v and string.format('%.0f%%',v*100) or 'Unavailable' end
  self:setText(self.conditionLabel,'GROUND BEARING');self:setText(self.damageLabel,'GROUND SHEAR')
  self:setText(self.conditionValue,percent('bearingCapacity'));self:setText(self.damageValue,percent('shearDamage'))
  self:setText(self.coverValue,'Not assessed')
  self:setText(self.statusValue,'Outdoor ground observations')
  self:setText(self.explanationText,'Current RWSM modelled environmental readings from '..tostring(observation.sampleCount)
      ..' outdoor sample points. Ground bearing and shear damage are distinct from animal welfare and PW grazing-condition scores.')
  local rut=value('rutDepth')
  self:setText(self.conditionsText,'Surface saturation: '..percent('wetness')..' | Topsoil compaction: '..percent('topsoilCompaction')..' | Rut depth: '
      ..(rut and string.format('%.1f cm',rut*100) or 'Unavailable'))
  self:setText(self.recoveryText,'Restocking readiness is not assessed by these ground readings alone. Check forage, feed, water, fencing, weather and proposed stock before moving animals in.')
 end
end
for _,name in ipairs({'loadMap','deleteMap'}) do
 local original=M[name]
 if type(original)=='function' then M[name]=function(self,...) self.husbandryGroundCache=nil;return original(self,...) end end
end
