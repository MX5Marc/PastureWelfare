SheepPastureWelfarePastureManagementScreen = {}
local S = SheepPastureWelfarePastureManagementScreen
local mt = Class(S, ScreenElement)
local modDirectory = g_currentModDirectory

function S.new(target, customMt)
    local self = ScreenElement.new(target, customMt or mt)
    self.profileIndex, self.dialogueIndex, self.refreshTimer = 1, 1, 0
    self.page, self.topic = "pastures", "overview"
    return self
end
function S.register()
    if g_gui == nil then return false end
    if S.INSTANCE == nil then
        local screen = S.new()
        g_gui:loadGui(modDirectory .. "gui/PastureManagementScreen.xml", "SPW_PastureManagementScreen", screen)
        S.INSTANCE = screen
    end
    return true
end
function S.show(profile)
    if not S.register() then return false end
    local self = S.INSTANCE
    self.profile, self.page, self.topic = profile, "pastures", "overview"
    self.returnToPhone = nil
    g_gui:showGui("SPW_PastureManagementScreen")
    return true
end
function S.showAdvisor(returnToPhone)
    if not S.register() then return false end
    local self = S.INSTANCE
    self.returnToPhone = returnToPhone
    self.page, self.topic, self.dialogueIndex = "advisor", "overview", 1
    g_gui:showGui("SPW_PastureManagementScreen")
    return true
end
function S:onOpen()
    S:superClass().onOpen(self)
    if self.advisorPortrait ~= nil then self.advisorPortrait:setImageFilename(SheepPastureWelfare.advisor.portrait) end
    self:updateScreen()
    self:focusPage()
end
function S:onClose() S:superClass().onClose(self) end
function S:setText(element, text)
    if element ~= nil then element:setText(tostring(text or "")) end
end
function S:update(dt)
    if S:superClass().update ~= nil then S:superClass().update(self, dt) end
    self.refreshTimer = (self.refreshTimer or 0) + dt
    if self.refreshTimer >= 1000 then self.refreshTimer = 0; self:updateScreen() end
end
function S:updateScreen()
    local M = SheepPastureWelfare
    if M == nil then return end
    local rows = M:getAdvisorPastures()
    local selected
    for i, p in ipairs(rows) do if p == self.profile then selected = i; break end end
    self.profileIndex = selected or math.max(1, math.min(self.profileIndex or 1, #rows))
    self.profile = rows[self.profileIndex]
    local rest, good = 0, 0
    for _, p in ipairs(rows) do
        local a = M:getPastureAssessment(p)
        if a.needsRest then rest = rest + 1 end
        if a.good then good = good + 1 end
    end
    self:setText(self.farmSummary, string.format("%d pastures   /   %d need rest   /   %d in good condition", #rows, rest, good))
    self.pasturesPage:setVisible(self.page == "pastures")
    self.advisorPage:setVisible(self.page == "advisor")
    self.dialogElement:setVisible(self.page == "pastures")
    self:setText(self.advisorBackButton, self.returnToPhone ~= nil and "End call" or "Back to pastures")
    local start = math.floor((self.profileIndex - 1) / 6) * 6
    self.listOffset = start
    for slot = 1, 6 do
        local p, button = rows[start + slot], self["pastureRow" .. slot]
        if button ~= nil then
            button:setDisabled(p == nil)
            self:setText(button, p ~= nil and ((p == self.profile and "> " or "") .. tostring(p.advisorDisplayName or p.name or "Pasture")) or "--")
        end
    end
    self:setText(self.listPage, #rows > 0 and string.format("Pasture %d of %d", self.profileIndex, #rows) or "No supported pastures")
    local a = M:getPastureAssessment(self.profile)
    self:setText(self.pastureName, a ~= nil and a.name or "No pastures available")
    self:setText(self.conditionLabel, "SOIL CONDITION")
    self:setText(self.damageLabel, "POACHING DAMAGE")
    self:setText(self.conditionValue, a ~= nil and string.format("%.0f%%", a.condition * 100) or "--")
    self:setText(self.coverValue, a ~= nil and a.cover ~= nil and string.format("%.0f%%", a.cover * 100) or "Not available")
    self:setText(self.damageValue, a ~= nil and string.format("%.0f%%", a.damage * 100) or "--")
    self:setText(self.animalsValue, a ~= nil and string.format("%d", a.count) or "--")
    self:setText(self.statusValue, a ~= nil and a.state or "Waiting for pasture information")
    self:setText(self.explanationText, a ~= nil and (a.reason .. ".\n\n" .. a.action) or "Supported pastures belonging to your current farm will appear here.")
    local surfaceText, rootText = M:getPastureMoistureText(self.profile)
    self:setText(self.conditionsText, a ~= nil and string.format("%s\n%s\nStocking: %.0f%% | Soil potential: %.0f%% | %s", surfaceText, rootText,
        a.stocking*100, a.maximum*100, a.resting and "Animals removed" or "Currently grazed") or "")
    self:setText(self.recoveryText, "Recovery is automatic when animals are removed and conditions are suitable. Grass cover, soil condition and poaching recover at different rates.")
    self:setText(self.advisorName, M.advisor.name)
    self:setText(self.advisorRole, M.advisor.role)
    local pages = M:getAdvisorDialogue(self.topic, self.profile)
    self.dialogueIndex = math.max(1, math.min(self.dialogueIndex or 1, #pages))
    self.dialogueCount = #pages
    self:setText(self.dialogueTitle, pages[self.dialogueIndex].title)
    self:setText(self.dialogueText, pages[self.dialogueIndex].text)
    self:setText(self.dialoguePage, string.format("%d / %d", self.dialogueIndex, #pages))
    self.previousDialogue:setDisabled(#pages <= 1)
    self.nextDialogue:setDisabled(#pages <= 1)
end
function S:focusPage()
    if FocusManager ~= nil then
        FocusManager:setFocus(self.page == "advisor" and self.restAdviceButton or self.backButton)
    end
end
function S:onClickPastures() self.page = "pastures"; self:updateScreen(); self:focusPage() end
function S:chooseTopic(topic)
    self.page, self.topic, self.dialogueIndex = "advisor", topic, 1
    self:updateScreen()
    self:focusPage()
end
function S:onClickAdvisor() self:chooseTopic("overview") end
function S:onClickRecovery() self:chooseTopic("recovery") end
function S:onClickRestAdvice() self:chooseTopic("rest") end
function S:onClickGoodAdvice() self:chooseTopic("good") end
function S:onClickSelectedAdvice() self:chooseTopic("selected") end
function S:onClickPreviousDialogue()
    self.dialogueIndex = math.max(1, self.dialogueIndex - 1); self:updateScreen()
end
function S:onClickNextDialogue()
    self.dialogueIndex = math.min(self.dialogueCount or 1, self.dialogueIndex + 1); self:updateScreen()
end
function S:selectRow(slot)
    self.profileIndex = (self.listOffset or 0) + slot
    self.profile = nil
    self:updateScreen()
end
for slot = 1, 6 do
    local index = slot
    S["onClickPasture" .. index] = function(self) self:selectRow(index) end
end
function S:movePasture(direction)
    local rows = SheepPastureWelfare:getAdvisorPastures()
    if #rows > 0 then self.profileIndex = ((self.profileIndex - 1 + direction) % #rows) + 1 end
    self.profile = nil
    self:updateScreen()
end
function S:onClickPreviousPasture() self:movePasture(-1) end
function S:onClickNextPasture() self:movePasture(1) end
function S:onClickBack()
    local callback = self.returnToPhone
    self.returnToPhone = nil
    if callback ~= nil then
        g_gui:showGui(""); callback()
    elseif self.page == "advisor" then
        self:onClickPastures()
    else
        g_gui:showGui("InGameMenu")
    end
end
function S:inputEvent(action, value, eventUsed)
    local used = S:superClass().inputEvent(self, action, value, eventUsed)
    if used then return true end
    if action == InputAction.MENU_BACK then self:onClickBack(); return true end
    if action == InputAction.MENU_PAGE_PREV then
        if self.page == "advisor" then self:onClickPreviousDialogue() else self:onClickPreviousPasture() end
        return true
    end
    if action == InputAction.MENU_PAGE_NEXT then
        if self.page == "advisor" then self:onClickNextDialogue() else self:onClickNextPasture() end
        return true
    end
    return used
end
