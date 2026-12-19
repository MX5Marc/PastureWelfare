-- Local construction advice only. Never register the ghost as a live pasture.
local M=SheepPastureWelfare
local Preview={enabled=false}
local function finite(x) return type(x)=='number' and x==x and math.abs(x)<math.huge end

-- A single default perimeter may be accompanied by short gate/barn sections.
-- Resolve the preview's own mapped nodes, never the player's edited fence.
local function defaultNodes(p)
    local xml=p.xmlFile
    if not xml or not p.i3dMappings then return end
    local selected
    for i=0,32 do
        local key='placeable.husbandry.fence.sections.section('..i..')'
        if not xml:hasProperty(key) then return selected end
        if xml:hasProperty(key..'.node(2)') then
            if selected then return end
            selected={}
            for j=0,128 do
                local id=xml:getString(key..'.node('..j..')#node')
                if not id then break end
                local entry=p.i3dMappings[id]
                if j==128 or type(entry)~='table' or not entry.nodeId or entry.nodeId==0 then return end
                selected[#selected+1]=entry.nodeId
            end
            if #selected<3 then return end
        end
    end
end

local function footprint(nodes)
    local vertices={}
    for _,node in ipairs(nodes) do
        if not entityExists(node) then return end
        local x,_,z=getWorldTranslation(node)
        if not finite(x) or not finite(z) then return end
        vertices[#vertices+1]=x
        vertices[#vertices+1]=z
    end
    return vertices
end

local function grassCoverage(points)
    local manager=g_fruitTypeManager
    if not manager or not FSDensityMapUtil or not FSDensityMapUtil.getFruitTypeIndexAtWorldPos then return end
    local plane=manager:getDefaultDataPlaneId()
    if not plane or plane==0 then return end
    local grasses={}
    for _,name in ipairs({'GRASS','MEADOW'}) do
        local fruit=manager:getFruitTypeByName(name)
        if fruit and fruit.terrainDataPlaneId and fruit.terrainDataPlaneId~=0 then
            grasses[fruit.index]=fruit:getGrowthStateByName('invisible') or -1
        end
    end
    if not next(grasses) then return end
    local covered=0
    for _,point in ipairs(points) do
        local index,state=FSDensityMapUtil.getFruitTypeIndexAtWorldPos(point.x,point.z)
        if grasses[index] then
            if not finite(state) then return end
            if state>0 and state~=grasses[index] then covered=covered+1 end
        end
    end
    return covered/#points
end

-- Advisory gameplay bands, evaluated on the worst sampled patch.
local metrics={
    {'wetness','Surface saturation',0.55,0.80},
    {'bearingCapacity','Bearing capacity',0.80,0.50,true},
    {'topsoilCompaction','Topsoil compaction',0.40,0.70},
    {'shearDamage','Surface damage',0.25,0.55},
    {'rutDepth','Rut depth',0.03,0.08}
}
local function severity(row,metric)
    if metric[5] then
        return row.minimum<=metric[4] and 3 or row.minimum<=metric[3] and 2 or 1
    end
    return row.maximum>=metric[4] and 3 or row.maximum>=metric[3] and 2 or 1
end
local function assess(vertices)
    local points,rows=M:sampleConstructionGround(vertices)
    if not points then return end
    local result={count=#points,lines={}}
    local ok,grass=pcall(grassCoverage,points)
    if ok then result.grass=grass end
    local worst,complete=1,true
    for _,metric in ipairs(metrics) do
        local row=rows[metric[1]]
        local line={label=metric[2],value='Unavailable'}
        if row then
            line.level=severity(row,metric)
            worst=math.max(worst,line.level)
            local fmt=metric[1]=='rutDepth' and '%.1f cm   (%.1f - %.1f)' or '%.0f%%   (%.0f - %.0f)'
            line.value=string.format(fmt,row.value*100,row.minimum*100,row.maximum*100)
        else
            complete=false
        end
        result.lines[#result.lines+1]=line
    end
    if complete then result.level=worst end
    return result
end

local colours={{0.50,0.93,0.48},{1,0.77,0.28},{1,0.43,0.32}}
local labels={'Good','Caution','Poor'}
local function text(x,y,size,value,level)
    local c=colours[level]
    if c then setTextColor(c[1],c[2],c[3],1) else setTextColor(1,1,1,1) end
    renderText(x,y,size,value)
end
local function drawPanel(result,moving)
    local x,y=0.675,0.805
    local h=result and 0.314 or 0.092
    drawFilledRect(x,y-h,0.305,h,0.025,0.045,0.043,0.94)
    drawFilledRect(x,y-0.004,0.305,0.004,0.48,0.79,0.30,1)
    setTextAlignment(RenderText.ALIGN_LEFT)
    x=x+0.012
    text(x,y-0.032,0.017,'PASTURE CONDITION PREVIEW')
    if not result then
        text(x,y-0.066,0.014,moving and 'Checking ground...' or 'Default pasture boundary unavailable')
        return
    end
    text(x,y-0.062,0.015,'Ground suitability')
    text(x+0.154,y-0.062,0.015,labels[result.level] or 'Unassessed',result.level)
    text(x,y-0.087,0.012,string.format('%d points   /   Mean (range)   /   Worst patch sets rating',result.count))
    for i,line in ipairs(result.lines) do
        local top=y-0.090-i*0.025
        text(x,top,0.014,line.label)
        text(x+0.154,top,0.014,line.value,line.level)
    end
    text(x,y-0.240,0.014,'Grass / meadow')
    text(x+0.154,y-0.240,0.014,result.grass and string.format('%.0f%% of points',result.grass*100) or 'Unavailable')
    text(x,y-0.270,0.012,'Default pasture before building. Custom fencing excluded.')
    text(x,y-0.294,0.012,result.level and 'Check water, shelter and feed separately.' or 'Full soil readings require RWSM on the host.')
end

local function clear(brush)
    brush.pwPreview=nil
end
local function update(brush,dt)
    local p=brush.placeable
    if not Preview.enabled or not brush.isActive or brush.isLoading or brush.isPlacing
        or brush.findPlaceableWithId or brush.errorText or not p or p.isDeleted or p.isDeleting
        or p.propertyState~=PlaceablePropertyState.CONSTRUCTION_PREVIEW or not brush.cursor:getPosition() then
        clear(brush)
        return
    end
    local cache=brush.pwPreview
    if not cache or cache.placeable~=p then
        cache={placeable=p,nodes=defaultNodes(p),elapsed=2000}
        brush.pwPreview=cache
    end
    if not cache.nodes then return end
    cache.elapsed=cache.elapsed+dt
    -- Track the snapped preview, not the unsnapped cursor. Never display a
    -- previous field's readings during a fast pan or a substantial rotation.
    local x,_,z=getWorldTranslation(p.rootNode)
    local _,yaw=getRotation(p.rootNode)
    if cache.x==x and cache.z==z and cache.yaw==yaw and cache.elapsed<2000 then
        cache.moving=false
        return
    end
    if cache.elapsed<250 then
        if (x-cache.x)^2+(z-cache.z)^2>9 or math.abs(yaw-cache.yaw)>0.10 then
            cache.moving=true
        end
        return
    end
    local vertices=footprint(cache.nodes)
    if not vertices then cache.result=nil;cache.nodes=nil;return end
    cache.x,cache.z,cache.yaw,cache.moving=x,z,yaw,false
    cache.elapsed=0
    cache.result=assess(vertices)
end

local function guarded(brush,callback,...)
    if brush.pwPreviewFailed then return end
    local ok,err=pcall(callback,...)
    if not ok then
        clear(brush)
        brush.pwPreviewFailed=true
        setTextColor(1,1,1,1)
        print('[Pasture Welfare] Construction preview unavailable: '..tostring(err))
    end
end
local function actionText()
    return Preview.enabled and 'Hide pasture conditions' or 'Show pasture conditions'
end
local function toggle(screen)
    Preview.enabled=not Preview.enabled
    clear(screen.brush)
    g_inputBinding:setActionEventText(screen.pwPreviewEvent,actionText())
end
local function register(screen)
    local brush=screen.brush
    local action=InputAction.PW_PASTURE_PREVIEW
    if not action or not brush or not brush.isa or not brush:isa(ConstructionBrushHusbandry) then return end
    local ok,id=g_inputBinding:registerActionEvent(action,screen,toggle,false,true,false,true)
    if not ok or not id or id=='' then return end
    screen.pwPreviewEvent=id
    table.insert(screen.brushEvents,id)
    g_inputBinding:setActionEventText(id,actionText())
    g_inputBinding:setActionEventTextPriority(id,GS_PRIO_HIGH)
    g_inputBinding:setActionEventTextVisibility(id,true)
end

local function install()
    Preview.enabled=false
    local brush=ConstructionBrushHusbandry
    if Preview.installed or not brush or not ConstructionScreen then return end
    Preview.installed=true
    ConstructionScreen.registerBrushActionEvents=Utils.appendedFunction(ConstructionScreen.registerBrushActionEvents,register)
    ConstructionScreen.removeBrushActionEvents=Utils.appendedFunction(ConstructionScreen.removeBrushActionEvents,function(screen)
        screen.pwPreviewEvent=nil
    end)
    brush.update=Utils.appendedFunction(brush.update,function(self,dt)
        guarded(self,update,self,dt)
    end)
    brush.draw=Utils.appendedFunction(brush.draw,function(self)
        if Preview.enabled and self.pwPreview and not self.isPlacing then
            local cache=self.pwPreview
            guarded(self,drawPanel,not cache.moving and cache.result or nil,cache.moving)
        end
    end)
    brush.deactivate=Utils.appendedFunction(brush.deactivate,clear)
    brush.onPlaceableCreated=Utils.appendedFunction(brush.onPlaceableCreated,function(self,state)
        if state==BuyPlaceableEvent.STATE_SUCCESS then
            Preview.enabled=false
            clear(self)
            local screen=g_constructionScreen
            if screen and screen.brush==self and screen.pwPreviewEvent then
                g_inputBinding:setActionEventText(screen.pwPreviewEvent,actionText())
            end
        end
    end)
end
M.loadMap=Utils.appendedFunction(M.loadMap,install)
