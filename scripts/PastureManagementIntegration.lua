-- Read-only management access. A Freeform menu proxy is not a real placeable.
local M=SheepPastureWelfare
local function finite(n) return type(n)=='number' and n==n and math.abs(n)<math.huge end
local function farm(n) return finite(n) and n%1==0 and n>0 and n<=256 end
local function root()
    local meta=getmetatable(_G)
    return meta and type(meta.__index)=='table' and meta.__index or _G
end
function M:getManagementLocalFarm()
    if g_currentMission==nil then return nil end
    if type(g_currentMission.getFarmId)=='function' then
        local ok,id=pcall(g_currentMission.getFarmId,g_currentMission)
        if ok and farm(id) then return id end
    end
    local id=g_localPlayer and g_localPlayer.farmId
    return farm(id) and id or nil
end
function M:getManagementProfileForSelection(selected)
    if self.managementIntegrationStopped or not self.isLoaded or type(selected)~='table' then return nil end
    local owner=self:getManagementLocalFarm()
    if not owner then return nil end
    if selected.fpIsFreeformPastureUIProxy==true then
        local session,manager=selected.fpSession,selected.fpManager
        if type(session)~='table' or type(manager)~='table' or manager~=g_currentMission.DerwenFieldPastures
            or type(manager.sessions)~='table' or session.isDeleted or session.stopped
            or session.farmId~=owner or selected.ownerFarmId~=owner then return nil end
        local live=false
        for _,candidate in pairs(manager.sessions) do if candidate==session then live=true;break end end
        if not live or type(session.assessmentSiteId)~='string' or selected.fpAssessmentSiteId~=session.assessmentSiteId then return nil end
        local ok,id=pcall(self.getVirtualPastureIdentity,self,'FreeformPastures',session)
        if not ok or session.spwProfileId~=id then return nil end
        if type(g_currentMission.getIsServer)=='function' and not g_currentMission:getIsServer() then
            return self:getManagementClientView(session,manager)
        end
        local profile=(self.profilesByPlaceableId or {})[id]
        if type(profile)~='table' or profile.isVirtualPasture~=true or profile.farmId~=owner
            or profile.virtualProviderId~='FreeformPastures' or profile.placeableId~=id or profile.isDeleted then return nil end
        return profile
    end
    local list=g_currentMission.placeableSystem and g_currentMission.placeableSystem.placeables
    local live=false
    for _,p in pairs(list or {}) do if p==selected then live=true;break end end
    if not live or selected.isDeleted or selected.isDeleting or selected.markedForDeletion then return nil end
    if type(selected.getOwnerFarmId)~='function' then return nil end
    local ok,actual=pcall(selected.getOwnerFarmId,selected)
    if not ok or actual~=owner then return nil end
    local found,profile=pcall(self.getProfileForPlaceable,self,selected)
    if found and type(profile)=='table' and profile.placeable==selected and profile.isVirtualPasture~=true
        and profile.farmId==owner and not profile.isDeleted then return profile end
    return nil
end
function M:appendManagePastureButton(frame)
    if self.animalsMenuIntegrationEnabled~=true or type(frame)~='table' or type(frame.menuButtonInfo)~='table' then return end
    local profile=self:getManagementProfileForSelection(frame.selectedHusbandry)
    local used,existing,existingCount={ },nil,0
    for _,row in ipairs(frame.menuButtonInfo) do
        if row.spwManagePastureButton then existing=row;existingCount=existingCount+1
        elseif row.inputAction~=nil then used[row.inputAction]=true end
    end
    local action
    if profile then
        for _,name in ipairs({'MENU_EXTRA_2','MENU_ACTIVATE','MENU_EXTRA_1'}) do
            local value=InputAction and InputAction[name]
            if value~=nil and not used[value] then action=value;break end
        end
    end
    if action and existingCount==1 and existing.spwSelected==frame.selectedHusbandry and existing.inputAction==action then return end
    local changed=false
    for i=#frame.menuButtonInfo,1,-1 do
        if frame.menuButtonInfo[i] and frame.menuButtonInfo[i].spwManagePastureButton then
            table.remove(frame.menuButtonInfo,i);changed=true
        end
    end
    if action then
        local selected=frame.selectedHusbandry
        table.insert(frame.menuButtonInfo,{inputAction=action,text='Manage Pasture',profile='buttonOk',showWhenPaused=true,
            spwManagePastureButton=true,spwSelected=selected,callback=function()
                if frame.selectedHusbandry==selected then M:onAnimalsMenuManagePasture(frame) end
            end})
        changed=true
    end
    if changed and type(frame.setMenuButtonInfoDirty)=='function' then frame:setMenuButtonInfoDirty() end
end

function M:onAnimalsMenuManagePasture(frame)
    local profile=self:getManagementProfileForSelection(frame and frame.selectedHusbandry)
    if not profile then return false end
    for index,p in ipairs(self.profileList or {}) do if p==profile then self.managementProfileIndex=index;break end end
    -- Opening an advisory screen must never refresh or mutate authoritative state.
    if SheepPastureWelfarePastureManagementScreen and type(SheepPastureWelfarePastureManagementScreen.show)=='function' then
        self.managementPendingSelection=frame.selectedHusbandry
        local opened=SheepPastureWelfarePastureManagementScreen.show(profile)==true
        self.managementPendingSelection=nil
        return opened
    end
    return false
end
function M:installRLRMManagementHook()
    local shared=root()
    local env=rawget(shared,'FS25_RealisticLivestockRM') or rawget(_G,'FS25_RealisticLivestockRM')
    local class=type(env)=='table' and env.RLMenuInfoFrame or rawget(shared,'RLMenuInfoFrame') or rawget(_G,'RLMenuInfoFrame')
    -- Registered frames are the other verified discovery path when mod-local
    -- symbols are not exported through the shared root.
    if type(class)~='table' and g_gui and g_gui.frames then
        local gui=g_gui.frames.RLMenuInfoFrame
        local target=gui and gui.target
        if type(target)=='table' and type(target.class)=='function' then
            local ok,value=pcall(target.class,target);if ok then class=value end
        end
    end
    if type(class)~='table' or type(class.updateButtonVisibility)~='function' then return false end
    self.managementHookClasses=self.managementHookClasses or setmetatable({},{__mode='k'})
    if self.managementHookClasses[class] then return true end
    local original=class.updateButtonVisibility
    class.updateButtonVisibility=function(frame,...)
        local result=original(frame,...)
        M:appendManagePastureButton(frame)
        return result
    end
    -- A later Freeform read-only wrapper may rebuild the footer after the class
    -- callback. Post-update reconciliation restores only this advisory button.
    local update=class.update
    if type(update)=='function' then
        class.update=function(frame,dt,...)
            local result=update(frame,dt,...)
            frame.spwMenuRefresh=(frame.spwMenuRefresh or 0)+(dt or 0)
            if frame.spwMenuRefresh>=250 then frame.spwMenuRefresh=0;M:appendManagePastureButton(frame) end
            return result
        end
    end
    self.managementHookClasses[class]=true
    return true
end
local previousLoadMap=M.loadMap
function M:loadMap(...)
    self.managementIntegrationStopped=false
    self.managementClientViews=nil;self.managementPendingSelection=nil;self.managementHookRetry=0
    local result=previousLoadMap(self,...)
    self:installRLRMManagementHook()
    return result
end
local update=M.update
function M:update(dt,...)
    local result=update(self,dt,...)
    self.managementHookRetry=(self.managementHookRetry or 0)+(dt or 0)
    if self.managementHookRetry>=1000 then self.managementHookRetry=0;self:installRLRMManagementHook() end
    return result
end
local delete=M.deleteMap
function M:deleteMap(...)
    self.managementIntegrationStopped=true
    self.managementClientViews=nil;self.managementPendingSelection=nil;self.managementHookRetry=0
    local screen=SheepPastureWelfarePastureManagementScreen
    if screen and screen.INSTANCE then
        screen.INSTANCE.spwSelected=nil;screen.INSTANCE.spwSelectedProfile=nil
        if screen.INSTANCE.profile and screen.INSTANCE.profile.fpManagementReplica then screen.INSTANCE.profile=nil end
    end
    return delete(self,...)
end

-- Client advisory views are presentation copies of the live replicated FP
-- session. They never enter PW profile maps, persistence or observation exports.
function M:getManagementClientView(session,manager)
    self.managementClientViews=self.managementClientViews or setmetatable({},{__mode='kv'})
    local view=self.managementClientViews[session]
    if not view or view.fpAssessmentSiteId~=session.assessmentSiteId then
        view={fpManagementReplica=true,fpAssessmentSiteId=session.assessmentSiteId}
        self.managementClientViews[session]=view
    end
    view.fpManagementSession,view.fpManagementManager=session,manager
    view.farmId=session.farmId;view.isVirtualPasture=true;view.virtualProviderId='FreeformPastures'
    view.placeableId=session.spwProfileId;view.originX=session.originX;view.originZ=session.originZ
    view.name=self:getVirtualPastureName('FreeformPastures',session);view.advisorDisplayName=view.name
    local system=g_currentMission and g_currentMission.animalSystem
    local ok,index=pcall(manager.getSessionAnimalTypeIndex,manager,session)
    local found,typ=pcall(function() return ok and system:getTypeByIndex(index) end)
    view.species=found and type(typ)=='table' and typ.name or 'UNKNOWN'
    view.alpacaDemandAvailable=session.alpacaDemandAvailable==true
    local function ratio(value) return finite(value) and value>=0 and value<=1 and value or nil end
    view.currentCondition=ratio(session.spwCondition);view.poachingRisk=ratio(session.spwPoaching)
    view.effectiveWetness=ratio(session.spwWetness);view.welfareScore=ratio(session.spwWelfare)
    view.shelterScore=ratio(session.spwShelter)
    view.hasConditionData=view.currentCondition~=nil and (view.species~='ALPACA' or view.alpacaDemandAvailable)
    view.hasWelfareData=view.welfareScore~=nil and (view.species~='ALPACA' or view.alpacaDemandAvailable)
    view.numSheep=finite(session.sheepCount) and session.sheepCount>=0 and session.sheepCount%1==0 and session.sheepCount or nil
    return view
end
local advisorRows=M.getAdvisorPastures
function M:getAdvisorPastures()
    local rows=advisorRows(self)
    if g_currentMission==nil or type(g_currentMission.getIsServer)~='function' or g_currentMission:getIsServer() then return rows end
    local owner=self:getManagementLocalFarm()
    local manager=g_currentMission.DerwenFieldPastures
    local out={}
    -- Detached or locally simulated Freeform profiles are not the current
    -- client's authoritative presentation source.
    for _,profile in ipairs(rows) do
        if not (profile.isVirtualPasture and profile.virtualProviderId=='FreeformPastures') then out[#out+1]=profile end
    end
    if type(manager)=='table' and type(manager.sessions)=='table' then
        for _,session in pairs(manager.sessions) do
            if type(session)=='table' and session.farmId==owner and type(session.assessmentSiteId)=='string' then
                local proxy={fpIsFreeformPastureUIProxy=true,fpManager=manager,fpSession=session,
                    fpAssessmentSiteId=session.assessmentSiteId,ownerFarmId=owner}
                local view=self:getManagementProfileForSelection(proxy)
                if view then out[#out+1]=view end
            end
        end
    end
    table.sort(out,function(a,b) return tostring(a.advisorDisplayName or a.name or '')<tostring(b.advisorDisplayName or b.name or '') end)
    return out
end
local assessment=M.getPastureAssessment
function M:getPastureAssessment(profile)
    if not profile or not profile.fpManagementReplica then return assessment(self,profile) end
    local session,manager=profile.fpManagementSession,profile.fpManagementManager
    local fresh=self:getManagementProfileForSelection({fpIsFreeformPastureUIProxy=true,fpManager=manager,
        fpSession=session,fpAssessmentSiteId=profile.fpAssessmentSiteId,ownerFarmId=profile.farmId})
    if fresh~=profile then return nil end
    return {profile=profile,name=profile.name,condition=profile.currentCondition or 0,maximum=1,
        damage=profile.poachingRisk or 0,wetness=profile.effectiveWetness or 0,cover=nil,count=profile.numSheep or 0,stocking=0,
        needsRest=false,good=false,recovery=0,resting=profile.numSheep==0,
        state=profile.hasConditionData and 'Replicated pasture observations' or 'Pasture observations unavailable',
        reason='This read-only view uses replicated model values; source observation times are unavailable',
        action='Use the server assessment for verified evidence. Leading and shearing remain native husbandry activities.'}
end
local dialogue=M.getAdvisorDialogue
function M:getAdvisorDialogue(topic,selected)
    local replica=selected and selected.fpManagementReplica
    if not replica and (topic=='overview' or topic=='rest' or topic=='good') then
        for _,profile in ipairs(self:getAdvisorPastures()) do if profile.fpManagementReplica then replica=true;break end end
    end
    if replica then
        return {{title='Replicated Freeform observations',
            text=('Freeform values on this client are read-only replicated model observations. Source times and complete assessment inputs are '
            .. 'unavailable here.\n\nNo good-condition or rest recommendation is inferred from missing values. Use an RFA visit for verified server-side evidence.')}}
    end
    return dialogue(self,topic,selected)
end
local screen=SheepPastureWelfarePastureManagementScreen
if screen and type(screen.updateScreen)=='function' then
    local close=screen.onClose
    if type(close)=='function' then
        function screen:onClose(...)
            self.spwSelected=nil;self.spwSelectedProfile=nil
            if self.profile and self.profile.fpManagementReplica then self.profile=nil end
            M.managementPendingSelection=nil
            return close(self,...)
        end
    end
    for _,name in ipairs({'show','showAdvisor'}) do
        local original=screen[name]
        if type(original)=='function' then
            screen[name]=function(...)
                if screen.INSTANCE then screen.INSTANCE.spwSelected=nil;screen.INSTANCE.spwSelectedProfile=nil end
                return original(...)
            end
        end
    end
    local updateScreen=screen.updateScreen
    local function unavailable(self)
        for _,key in ipairs({'conditionValue','coverValue','damageValue','animalsValue','conditionsText','farmSummary','listPage'}) do self:setText(self[key],'--') end
        self:setText(self.pastureName,'Selected pasture unavailable')
        self:setText(self.statusValue,'Pasture selection changed')
        self:setText(self.explanationText,'The selected pasture is no longer available on your current farm. Close this screen and select a current pasture.')
        if self.advisorPage then self.advisorPage:setVisible(false) end
        if self.pasturesPage then self.pasturesPage:setVisible(true) end
        if self.dialogElement then self.dialogElement:setVisible(true) end
        for i=1,6 do if self['pastureRow'..i] then self['pastureRow'..i]:setDisabled(true);self:setText(self['pastureRow'..i],'--') end end
    end
    function screen:updateScreen()
        if M.managementPendingSelection then
            self.spwSelected=M.managementPendingSelection;self.spwSelectedProfile=self.profile
            M.managementPendingSelection=nil
        end
        if self.spwSelected and self.profile==self.spwSelectedProfile then
            if M:getManagementProfileForSelection(self.spwSelected)~=self.spwSelectedProfile then unavailable(self);return end
        elseif self.spwSelected then self.spwSelected=nil;self.spwSelectedProfile=nil end
        updateScreen(self)
        for _,row in ipairs(M:getAdvisorPastures()) do
            if row.fpManagementReplica then
                self:setText(self.farmSummary,'Freeform values are replicated observations; condition classifications are unavailable')
                break
            end
        end
        local p=self.profile
        if p and p.fpManagementReplica then
            self:setText(self.conditionValue,p.hasConditionData and string.format('%.0f%%',p.currentCondition*100) or 'Unavailable')
            self:setText(self.coverValue,'Unavailable')
            self:setText(self.damageValue,p.poachingRisk~=nil and string.format('%.0f%%',p.poachingRisk*100) or 'Unavailable')
            self:setText(self.animalsValue,p.numSheep~=nil and tostring(p.numSheep) or 'Unavailable')
            self:setText(self.conditionsText,p.effectiveWetness~=nil and string.format('Replicated wetness estimate: %.0f%%\nSource observation times and soil potential: unavailable',
                p.effectiveWetness*100) or 'Wetness and soil potential: unavailable')
        end
    end
end
