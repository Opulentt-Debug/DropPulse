local addonName = ...

-- Polished Dynamic HUD Frame (taint-free texture borders)
local f = CreateFrame("Frame", "DropPulseFrame", UIParent)
f:SetSize(290, 68)
f:SetPoint("CENTER", 0, 180)
f:SetMovable(true)
f:EnableMouse(true)

local bg = f:CreateTexture(nil, "BACKGROUND")
bg:SetAllPoints()
bg:SetColorTexture(0.04, 0.05, 0.06, 0.86)

local borderColor = { 0.25, 0.30, 0.32, 0.9 }
local topBorder = f:CreateTexture(nil, "BORDER")
topBorder:SetPoint("TOPLEFT"); topBorder:SetPoint("TOPRIGHT"); topBorder:SetHeight(1)
topBorder:SetColorTexture(unpack(borderColor))

local bottomBorder = f:CreateTexture(nil, "BORDER")
bottomBorder:SetPoint("BOTTOMLEFT"); bottomBorder:SetPoint("BOTTOMRIGHT"); bottomBorder:SetHeight(1)
bottomBorder:SetColorTexture(unpack(borderColor))

local leftBorder = f:CreateTexture(nil, "BORDER")
leftBorder:SetPoint("TOPLEFT"); leftBorder:SetPoint("BOTTOMLEFT"); leftBorder:SetWidth(1)
leftBorder:SetColorTexture(unpack(borderColor))

local rightBorder = f:CreateTexture(nil, "BORDER")
rightBorder:SetPoint("TOPRIGHT"); rightBorder:SetPoint("BOTTOMRIGHT"); rightBorder:SetWidth(1)
rightBorder:SetColorTexture(unpack(borderColor))

-- Header Row: Session Gold/Hr (Left) + Live HH:MM:SS Timer (Right)
local headerLine = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
headerLine:SetPoint("TOPLEFT", 10, -8)

local timerLine = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
timerLine:SetPoint("TOPRIGHT", -10, -8)

-- Sub-header Row: Active Target Mob (Left) + Status Tag (Right)
local mobSubLine = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
mobSubLine:SetPoint("TOPLEFT", 10, -23)

local statusLine = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
statusLine:SetPoint("TOPRIGHT", -10, -23)

local divider = f:CreateTexture(nil, "ARTWORK")
divider:SetPoint("TOPLEFT", 8, -38)
divider:SetPoint("TOPRIGHT", -8, -38)
divider:SetHeight(1)
divider:SetColorTexture(1, 1, 1, 0.12)

local itemLeftLines = {}
local itemRightLines = {}

-- Session states: "READY", "RUNNING", "PAUSED", "STOPPED", "INSTANCE"
local session = {
    state = "READY",
    activeElapsed = 0,
    lastResumeTime = 0,
    totalCopper = 0,
    activeMob = nil,
    mobStats = {},
    instanceOverride = false, -- set true if user manually resumes inside an instance
}

local engagedGUIDs = {}
local countedDeadGUIDs = {}
local lastKilledMobName = nil
local dbRateMultiplier = 1

-- Secret-value guard (prevents Midnight/16001 instance combat crashes)
local function IsSecret(val)
    return val ~= nil and issecretvalue and issecretvalue(val)
end

local function Trim(s)
    if not s or IsSecret(s) then return "" end
    return (s:gsub("^%s*(.-)%s*$", "%1"))
end

local function SafeGetItemInfo(item)
    if not item or IsSecret(item) then return nil end
    if C_Item and C_Item.GetItemInfo then
        return C_Item.GetItemInfo(item)
    elseif GetItemInfo then
        return GetItemInfo(item)
    end
end

local function SafeGetItemInfoInstant(item)
    if not item or IsSecret(item) then return nil end
    if C_Item and C_Item.GetItemInfoInstant then
        return C_Item.GetItemInfoInstant(item)
    elseif GetItemInfoInstant then
        return GetItemInfoInstant(item)
    elseif type(item) == "string" then
        return tonumber(item:match("item:(%d+)"))
    elseif type(item) == "number" then
        return item
    end
end

local function GetNpcIDFromGUID(guid)
    if not guid or IsSecret(guid) or type(guid) ~= "string" then return nil end
    return tonumber(guid:match("^[^%-]+%-%d+%-%d+%-%d+%-%d+%-(%d+)%-"))
end

local function DetectDbRateScale()
    local db = _G.LootCodexDB or _G.DropPulseStaticDB
    if not db then return end
    local checked = 0
    for _, entries in pairs(db) do
        if type(entries) == "table" then
            for _, entry in ipairs(entries) do
                local r = tonumber(entry[3])
                if r and r > 1 then
                    dbRateMultiplier = 1
                    return
                end
            end
            checked = checked + 1
            if checked >= 50 then
                dbRateMultiplier = 100
                return
            end
        end
    end
end

local function GetItemValue(itemLinkOrID)
    if not itemLinkOrID or IsSecret(itemLinkOrID) then return 0 end
    local itemID = type(itemLinkOrID) == "number" and itemLinkOrID or SafeGetItemInfoInstant(itemLinkOrID)
    if not itemID then return 0 end

    if Auctionator and Auctionator.API and Auctionator.API.v1 and Auctionator.API.v1.GetAuctionPriceByItemID then
        local ok, ahPrice = pcall(Auctionator.API.v1.GetAuctionPriceByItemID, addonName, itemID)
        if ok and ahPrice and ahPrice > 0 then
            return ahPrice
        end
    end

    local _, _, _, _, _, _, _, _, _, _, vendorPrice = SafeGetItemInfo(itemID)
    return vendorPrice or 0
end

local function FormatMoney(copper)
    copper = math.floor(copper or 0)
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    if g > 0 then
        return string.format("%dg %ds", g, s)
    elseif s > 0 then
        return string.format("%ds %dc", s, c)
    else
        return string.format("%dc", c)
    end
end

local function FormatDuration(totalSeconds)
    totalSeconds = math.max(0, math.floor(totalSeconds or 0))
    local hrs = math.floor(totalSeconds / 3600)
    local mins = math.floor((totalSeconds % 3600) / 60)
    local secs = totalSeconds % 60
    return string.format("%02d:%02d:%02d", hrs, mins, secs)
end

local function FormatKillConfidence(kills)
    kills = kills or 0
    if kills >= 200 then
        return string.format("|cff00ff96(Kills: %d · Reliable)|r", kills)
    elseif kills >= 50 then
        return string.format("|cffffffff(Kills: %d · Solid)|r", kills)
    else
        return string.format("|cffaaaaaa(Kills: %d · Early)|r", kills)
    end
end

local function IsLotteryRate(dbRate)
    local raw = tonumber(dbRate)
    if not raw or raw <= 0 then return false end
    return (raw * dbRateMultiplier) < 0.5
end

local function GetShortTierTag(dbRate)
    local raw = tonumber(dbRate)
    if not raw or raw <= 0 then return nil end
    local pct = raw * dbRateMultiplier
    if pct > 15 then
        return "|cffaaaaaaCommon|r"
    elseif pct >= 3 then
        return "|cffffffffUncommon|r"
    elseif pct >= 0.5 then
        return "|cffffaa00Rare|r"
    else
        return "|cffff5555Lottery|r"
    end
end

local function GetActiveSeconds()
    if session.state == "RUNNING" then
        return session.activeElapsed + (GetTime() - session.lastResumeTime)
    end
    return session.activeElapsed
end

local function EnsureMobSessionStats(mobName)
    if not mobName or IsSecret(mobName) then return {} end
    session.mobStats[mobName] = session.mobStats[mobName] or {}
    local watchList = (DropPulseDB and DropPulseDB.mobWatch and DropPulseDB.mobWatch[mobName]) or {}
    for _, displayName in ipairs(watchList) do
        local key = displayName:lower()
        session.mobStats[mobName][key] = session.mobStats[mobName][key] or {
            name = displayName,
            kills = 0,
            drops = 0,
        }
    end
    return session.mobStats[mobName]
end

local function GetCurrentTargetOrActiveMob()
    if UnitExists("target") and not UnitIsPlayer("target") then
        local tName = UnitName("target")
        if tName and not IsSecret(tName) then
            session.activeMob = tName
        end
    end
    return session.activeMob
end

local function StartOrResumeSession()
    local inInstance = IsInInstance()
    if inInstance then
        session.instanceOverride = true
    end
    if session.state == "STOPPED" then
        session.activeElapsed = 0
        session.totalCopper = 0
        session.mobStats = {}
        print("|cff00ff96DropPulse:|r Started new session.")
    elseif session.state == "PAUSED" or session.state == "INSTANCE" then
        print("|cff00ff96DropPulse:|r Session resumed.")
    elseif session.state == "READY" then
        print("|cff00ff96DropPulse:|r Session timer started manually.")
    end
    if session.state ~= "RUNNING" then
        session.lastResumeTime = GetTime()
        session.state = "RUNNING"
    end
end

local function PauseSession()
    if session.state == "RUNNING" then
        session.activeElapsed = session.activeElapsed + (GetTime() - session.lastResumeTime)
        session.state = "PAUSED"
        print("|cff00ff96DropPulse:|r Session paused (timer & loot frozen).")
    end
end

local function StopSession()
    if session.state == "RUNNING" then
        session.activeElapsed = session.activeElapsed + (GetTime() - session.lastResumeTime)
    end
    session.state = "STOPPED"
    print("|cff00ff96DropPulse:|r Session stopped. Right-click HUD -> Resume or Reset to farm again.")
end

local function ArmReadySession()
    session.activeElapsed = 0
    session.lastResumeTime = 0
    session.totalCopper = 0
    session.mobStats = {}
    session.instanceOverride = false
    if IsInInstance() then
        session.state = "INSTANCE"
    else
        session.state = "READY"
    end
end

local function CheckInstanceState()
    local inInstance, instanceType = IsInInstance()
    if inInstance and not session.instanceOverride then
        if session.state == "RUNNING" then
            session.activeElapsed = session.activeElapsed + (GetTime() - session.lastResumeTime)
        end
        if session.state ~= "INSTANCE" then
            session.state = "INSTANCE"
            engagedGUIDs = {}
            countedDeadGUIDs = {}
            print("|cff00ff96DropPulse:|r Auto-paused inside " .. (instanceType or "instance") .. ". Right-click HUD -> Resume to track solo farms.")
        end
    elseif not inInstance then
        session.instanceOverride = false
        if session.state == "INSTANCE" then
            session.state = (session.activeElapsed > 0) and "PAUSED" or "READY"
            print("|cff00ff96DropPulse:|r Returned to open world (" .. session.state .. ").")
        end
    end
end

local function UpdateHUD()
    local elapsedSecs = GetActiveSeconds()
    local gphText = "0c/hr"
    if elapsedSecs > 0 then
        local effectiveHours = math.max(elapsedSecs, 1) / 3600
        local gph = session.totalCopper / effectiveHours
        gphText = FormatMoney(gph) .. "/hr"
    end

    headerLine:SetFormattedText(
        "|cffffd100Session:|r %s  |cff00ff96(%s)|r",
        FormatMoney(session.totalCopper),
        gphText
    )
    timerLine:SetFormattedText("|cffcccccc%s|r", FormatDuration(elapsedSecs))

    local mobName = session.activeMob
    if mobName then
        mobSubLine:SetFormattedText("|cffaaaaaaTarget:|r |cffffffff%s|r", mobName)
    else
        mobSubLine:SetText("|cffaaaaaaTarget a mob to load list|r")
    end

    if session.state == "INSTANCE" then
        statusLine:SetText("|cffb388ff[INSTANCE]|r")
    elseif session.state == "READY" then
        statusLine:SetText("|cff00ccff[READY]|r")
    elseif session.state == "PAUSED" then
        statusLine:SetText("|cffffaa00[PAUSED]|r")
    elseif session.state == "STOPPED" then
        statusLine:SetText("|cffff5555[STOPPED]|r")
    else
        statusLine:SetText("|cff00ff96[LIVE]|r")
    end

    local watchList = (mobName and DropPulseDB and DropPulseDB.mobWatch and DropPulseDB.mobWatch[mobName]) or {}
    local stats = mobName and EnsureMobSessionStats(mobName) or {}

    local rowCount = math.max(#watchList, 1)
    f:SetHeight(48 + (rowCount * 16))

    for i = 1, math.max(#watchList, #itemLeftLines) do
        if not itemLeftLines[i] then
            local yOffset = -28 - (i * 16)
            itemLeftLines[i] = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            itemLeftLines[i]:SetPoint("TOPLEFT", 10, yOffset)

            itemRightLines[i] = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            itemRightLines[i]:SetPoint("TOPRIGHT", -10, yOffset)
        end

        local displayName = watchList[i]
        if displayName then
            local data = stats[displayName:lower()] or { name = displayName, kills = 0, drops = 0 }
            local pct = data.kills > 0 and (data.drops / data.kills * 100) or 0
            itemLeftLines[i]:SetFormattedText("|cffffffff%s|r", data.name)
            itemRightLines[i]:SetFormattedText("|cff00ff96%.1f%%|r (%d/%d kills)", pct, data.drops, data.kills)
            itemLeftLines[i]:Show()
            itemRightLines[i]:Show()
        elseif i == 1 and #watchList == 0 then
            if session.state == "INSTANCE" then
                itemLeftLines[i]:SetText("|cffaaaaaaPaused in instance (Right-Click -> Resume)|r")
            elseif session.state == "READY" and not mobName then
                itemLeftLines[i]:SetText("|cffaaaaaaTimer auto-starts on your first kill|r")
            elseif mobName then
                itemLeftLines[i]:SetText("|cffaaaaaaType|r |cff00ff96/dp [Item]|r |cffaaaaaato save for this mob|r")
            else
                itemLeftLines[i]:SetText("|cffaaaaaaRight-Click HUD for Session Controls|r")
            end
            itemLeftLines[i]:Show()
            itemRightLines[i]:Hide()
        else
            itemLeftLines[i]:Hide()
            itemRightLines[i]:Hide()
        end
    end
end

-- Right-Click Context Menu
local menu = CreateFrame("Frame", "DropPulseContextMenu", UIParent)
menu:SetSize(165, 76)
menu:SetFrameStrata("DIALOG")
menu:Hide()

local menuBg = menu:CreateTexture(nil, "BACKGROUND")
menuBg:SetAllPoints()
menuBg:SetColorTexture(0.06, 0.07, 0.08, 0.96)

local menuBorder = menu:CreateTexture(nil, "BORDER")
menuBorder:SetPoint("TOPLEFT"); menuBorder:SetPoint("TOPRIGHT"); menuBorder:SetHeight(1)
menuBorder:SetColorTexture(unpack(borderColor))

local toggleBtnLabel = nil

local function RefreshMenuLabels()
    if not toggleBtnLabel then return end
    if session.state == "RUNNING" then
        toggleBtnLabel:SetText("|cffffaa00Pause Session|r")
    else
        toggleBtnLabel:SetText("|cff00ff96Resume Session|r")
    end
end

local menuButtons = {
    {
        isToggle = true,
        label = "|cffffaa00Pause Session|r",
        action = function()
            if session.state == "RUNNING" then
                PauseSession()
            else
                StartOrResumeSession()
            end
            UpdateHUD()
        end,
    },
    {
        label = "|cffff5555Stop Session|r",
        action = function() StopSession(); UpdateHUD() end,
    },
    {
        label = "|cff00ccffReset (Arm on 1st Kill)|r",
        action = function()
            ArmReadySession()
            UpdateHUD()
            print("|cff00ff96DropPulse:|r Counters reset. Timer armed for your next kill.")
        end,
    },
}

for idx, info in ipairs(menuButtons) do
    local btn = CreateFrame("Button", nil, menu)
    btn:SetSize(157, 20)
    btn:SetPoint("TOP", 0, -7 - ((idx - 1) * 21))

    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.12)

    local lbl = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    lbl:SetPoint("LEFT", 8, 0)
    lbl:SetText(info.label)

    if info.isToggle then
        toggleBtnLabel = lbl
    end

    btn:SetScript("OnClick", function()
        info.action()
        menu:Hide()
    end)
end

f:SetScript("OnMouseDown", function(self, btn)
    if btn == "LeftButton" then
        menu:Hide()
        self:StartMoving()
    elseif btn == "RightButton" then
        if menu:IsShown() then
            menu:Hide()
        else
            RefreshMenuLabels()
            menu:ClearAllPoints()
            menu:SetPoint("TOPLEFT", self, "BOTTOMLEFT", 0, -2)
            menu:Show()
        end
    end
end)

f:SetScript("OnMouseUp", function(self)
    self:StopMovingOrSizing()
end)

f:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("|cff00ff96DropPulse|r")
    GameTooltip:AddLine("READY: Timer auto-starts on your 1st kill", 0.4, 0.85, 1)
    GameTooltip:AddLine("Left-Drag: Move | Right-Click: Session Controls", 1, 1, 1)
    GameTooltip:Show()
end)
f:SetScript("OnLeave", function()
    GameTooltip:Hide()
end)

local function CheckUnitKill(unit, fromCombatHit)
    if session.state == "INSTANCE" then return end
    if not unit or IsSecret(unit) or not UnitExists(unit) or UnitIsPlayer(unit) then return end

    local guid = UnitGUID(unit)
    local name = UnitName(unit)
    -- Critical Midnight/16001 guard: bail out cleanly if guid or name is a protected Secret Value
    if not guid or not name or IsSecret(guid) or IsSecret(name) then return end

    if not UnitIsDead(unit) and UnitCanAttack("player", unit) then
        if UnitIsTapDenied and UnitIsTapDenied(unit) then
            engagedGUIDs[guid] = nil
            return
        end
        local isOurFight = fromCombatHit or (UnitAffectingCombat("player") and UnitAffectingCombat(unit))
        if isOurFight then
            engagedGUIDs[guid] = { name = name, npcID = GetNpcIDFromGUID(guid) }
        end

    elseif UnitIsDead(unit) and engagedGUIDs[guid] and not countedDeadGUIDs[guid] then
        if UnitIsTapDenied and UnitIsTapDenied(unit) then
            engagedGUIDs[guid] = nil
            return
        end

        local info = engagedGUIDs[guid]
        countedDeadGUIDs[guid] = true
        engagedGUIDs[guid] = nil
        lastKilledMobName = info.name

        local hasOwnList = DropPulseDB.mobWatch and DropPulseDB.mobWatch[info.name] and #DropPulseDB.mobWatch[info.name] > 0
        if not session.activeMob or hasOwnList then
            session.activeMob = info.name
        end

        if session.state == "READY" then
            session.state = "RUNNING"
            session.lastResumeTime = GetTime()
        end

        DropPulseDB.mobs[info.name] = DropPulseDB.mobs[info.name] or { kills = 0, drops = {} }
        DropPulseDB.mobs[info.name].kills = DropPulseDB.mobs[info.name].kills + 1

        if session.state == "RUNNING" then
            local stats = EnsureMobSessionStats(info.name)
            for _, data in pairs(stats) do
                data.kills = data.kills + 1
            end
        end

        UpdateHUD()
    end
end

local elapsedTicker = 0
f:SetScript("OnUpdate", function(_, elapsed)
    elapsedTicker = elapsedTicker + elapsed
    if elapsedTicker >= 1 then
        elapsedTicker = 0
        UpdateHUD()
    end
end)

f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("PLAYER_TARGET_CHANGED")
f:RegisterEvent("UNIT_HEALTH")
f:RegisterEvent("UNIT_COMBAT")
f:RegisterEvent("LOOT_OPENED")
f:RegisterEvent("CHAT_MSG_MONEY")
f:RegisterEvent("UPDATE_MOUSEOVER_UNIT")

f:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == addonName then
        DropPulseDB = DropPulseDB or { mobWatch = {}, mobs = {} }
        DropPulseDB.mobWatch = DropPulseDB.mobWatch or {}
        DropPulseDB.mobs = DropPulseDB.mobs or {}
        DetectDbRateScale()
        ArmReadySession()
        CheckInstanceState()
        UpdateHUD()
        print("|cff00ff96DropPulse loaded!|r Status: |cff00ccff[" .. session.state .. "]|r")

    elseif event == "PLAYER_ENTERING_WORLD" then
        CheckInstanceState()
        UpdateHUD()

    elseif event == "PLAYER_TARGET_CHANGED" then
        if session.state == "INSTANCE" then return end
        if UnitExists("target") and not UnitIsPlayer("target") then
            local tName = UnitName("target")
            if tName and not IsSecret(tName) then
                if session.state == "READY" or session.state == "STOPPED" or not session.activeMob then
                    session.activeMob = tName
                end
            end
        end
        CheckUnitKill("target", false)
        UpdateHUD()

    elseif event == "UNIT_COMBAT" then
        CheckUnitKill(arg1, true)

    elseif event == "UNIT_HEALTH" then
        CheckUnitKill(arg1, false)

    elseif event == "CHAT_MSG_MONEY" and arg1 and not IsSecret(arg1) then
        if session.state == "RUNNING" then
            local g = tonumber(arg1:match("(%d+) Gold")) or 0
            local s = tonumber(arg1:match("(%d+) Silver")) or 0
            local c = tonumber(arg1:match("(%d+) Copper")) or 0
            session.totalCopper = session.totalCopper + (g * 10000) + (s * 100) + c
            UpdateHUD()
        end

    elseif event == "LOOT_OPENED" then
        if session.state == "INSTANCE" then return end
        local targetName = (UnitExists("target") and UnitIsDead("target") and UnitName("target")) or nil
        if IsSecret(targetName) then targetName = nil end
        local mobName = targetName or lastKilledMobName
        local numItems = GetNumLootItems() or 0

        for slot = 1, numItems do
            local link = GetLootSlotLink(slot)
            if link and not IsSecret(link) then
                local _, _, quantity = GetLootSlotInfo(slot)
                quantity = (quantity and quantity > 0) and quantity or 1

                local itemName = link:match("%[(.-)%]") or SafeGetItemInfo(link)
                local itemID = SafeGetItemInfoInstant(link)
                local val = GetItemValue(itemID or link) * quantity

                if session.state == "RUNNING" then
                    session.totalCopper = session.totalCopper + val
                    if mobName and itemName then
                        local stats = EnsureMobSessionStats(mobName)
                        local key = itemName:lower()
                        if stats[key] then
                            stats[key].drops = stats[key].drops + quantity
                        end
                    end
                end

                if mobName and itemName then
                    DropPulseDB.mobs[mobName] = DropPulseDB.mobs[mobName] or { kills = 1, drops = {} }
                    local mobEntry = DropPulseDB.mobs[mobName]
                    mobEntry.drops[itemName] = mobEntry.drops[itemName] or { count = 0, itemID = itemID }
                    mobEntry.drops[itemName].count = mobEntry.drops[itemName].count + quantity
                    mobEntry.drops[itemName].itemID = itemID
                end
            end
        end
        UpdateHUD()

    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        if session.state == "INSTANCE" then return end
        CheckUnitKill("mouseover", false)
        if not DropPulseDB or not GameTooltip:IsShown() then return end
        if not UnitExists("mouseover") or UnitIsPlayer("mouseover") then return end

        local mobName = UnitName("mouseover")
        local guid = UnitGUID("mouseover")
        if not mobName or IsSecret(mobName) or IsSecret(guid) then return end

        local npcID = GetNpcIDFromGUID(guid)
        local mobEntry = DropPulseDB.mobs[mobName]
        local totalKills = mobEntry and mobEntry.kills or 0

        local watchedLookup = {}
        local watchList = (DropPulseDB.mobWatch and DropPulseDB.mobWatch[mobName]) or {}
        for _, wName in ipairs(watchList) do
            watchedLookup[wName:lower()] = wName
        end

        local candidates = {}

        if mobEntry and mobEntry.drops then
            for itemName, info in pairs(mobEntry.drops) do
                local resolvedID = info.itemID or SafeGetItemInfoInstant(itemName)
                candidates[itemName] = {
                    name = itemName,
                    itemID = resolvedID,
                    value = resolvedID and GetItemValue(resolvedID) or 0,
                    count = info.count or 0,
                    dbRate = nil,
                    isWatched = watchedLookup[itemName:lower()] ~= nil,
                }
            end
        end

        local staticDB = _G.LootCodexDB or _G.DropPulseStaticDB
        if npcID and staticDB and staticDB[npcID] then
            for _, entry in ipairs(staticDB[npcID]) do
                local isWorldDrop = (entry[6] == 1 or entry[6] == true)
                local id = entry[1]
                local name = entry[2] or (id and SafeGetItemInfo(id))
                local isWatched = name and (watchedLookup[name:lower()] ~= nil)
                if id and name and (not isWorldDrop or isWatched) then
                    if not candidates[name] then
                        candidates[name] = {
                            name = name,
                            itemID = id,
                            value = GetItemValue(id),
                            count = 0,
                            dbRate = entry[3],
                            isWatched = isWatched,
                        }
                    else
                        candidates[name].dbRate = entry[3]
                        candidates[name].isWatched = candidates[name].isWatched or isWatched
                        if candidates[name].value == 0 then
                            candidates[name].value = GetItemValue(id)
                        end
                    end
                end
            end
        end

        for lowerName, displayName in pairs(watchedLookup) do
            local found = false
            for cName in pairs(candidates) do
                if cName:lower() == lowerName then
                    found = true
                    break
                end
            end
            if not found then
                local resolvedID = SafeGetItemInfoInstant(displayName)
                candidates[displayName] = {
                    name = displayName,
                    itemID = resolvedID,
                    value = resolvedID and GetItemValue(resolvedID) or 0,
                    count = 0,
                    dbRate = nil,
                    isWatched = true,
                }
            end
        end

        local farmable = {}
        local lottery = {}
        for _, data in pairs(candidates) do
            if data.value > 0 or data.isWatched then
                if data.count == 0 and not data.isWatched and IsLotteryRate(data.dbRate) then
                    table.insert(lottery, data)
                else
                    table.insert(farmable, data)
                end
            end
        end

        local function SortItems(a, b)
            if a.isWatched ~= b.isWatched then
                return a.isWatched
            end
            return a.value > b.value
        end

        table.sort(farmable, SortItems)
        table.sort(lottery, SortItems)

        local displayList = {}
        local farmableTake = math.min(#farmable, #lottery > 0 and 2 or 3)
        for i = 1, farmableTake do
            table.insert(displayList, farmable[i])
        end
        if #lottery > 0 and #displayList < 3 then
            table.insert(displayList, lottery[1])
        end
        for i = farmableTake + 1, #farmable do
            if #displayList >= 3 then break end
            table.insert(displayList, farmable[i])
        end
        for i = 2, #lottery do
            if #displayList >= 3 then break end
            table.insert(displayList, lottery[i])
        end
        table.sort(displayList, SortItems)

        if #displayList > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("|cff00ff96DropPulse Top Drops|r " .. FormatKillConfidence(totalKills))
            for _, item in ipairs(displayList) do
                local tierTag = GetShortTierTag(item.dbRate)
                local rateStr
                if totalKills > 0 and item.count > 0 then
                    rateStr = string.format("|cff00ff96%.1f%% (%d/%d)|r", (item.count / totalKills) * 100, item.count, totalKills)
                elseif totalKills > 0 then
                    if tierTag then
                        rateStr = string.format("|cff00ff960.0%% (0/%d)|r · %s", totalKills, tierTag)
                    else
                        rateStr = string.format("|cff00ff960.0%% (0/%d)|r", totalKills)
                    end
                else
                    rateStr = tierTag and ("Unfarmed · " .. tierTag) or "Unfarmed"
                end

                local priceLabel = item.value > 0 and FormatMoney(item.value) or "No AH Scan"
                GameTooltip:AddDoubleLine(
                    string.format("  |cffffffff%s|r (%s)", item.name, priceLabel),
                    rateStr
                )
            end
            GameTooltip:Show()
        end
    end
end)

SLASH_DROPPULSE1 = "/dp"
SLASH_DROPPULSE2 = "/droppulse"
SlashCmdList["DROPPULSE"] = function(msg)
    DropPulseDB = DropPulseDB or { mobWatch = {}, mobs = {} }
    DropPulseDB.mobWatch = DropPulseDB.mobWatch or {}
    msg = Trim(msg)
    local lowerMsg = msg:lower()

    if lowerMsg == "start" or lowerMsg == "resume" then
        StartOrResumeSession(); UpdateHUD()
    elseif lowerMsg == "pause" then
        PauseSession(); UpdateHUD()
    elseif lowerMsg == "stop" then
        StopSession(); UpdateHUD()
    elseif lowerMsg == "reset" then
        ArmReadySession()
        UpdateHUD()
        print("|cff00ff96DropPulse:|r Counters reset. Timer armed for your next kill.")
    elseif lowerMsg == "wipe" then
        DropPulseDB = { mobWatch = {}, mobs = {} }
        ArmReadySession()
        UpdateHUD()
        print("|cff00ff96DropPulse:|r Wiped all saved mob watch lists and tooltip history.")
    elseif lowerMsg == "clear" then
        local mobName = GetCurrentTargetOrActiveMob()
        if mobName then
            DropPulseDB.mobWatch[mobName] = {}
            session.mobStats[mobName] = {}
            UpdateHUD()
            print("|cff00ff96DropPulse:|r Cleared watch list for |cffffffff" .. mobName .. "|r.")
        else
            print("|cff00ff96DropPulse:|r Target a mob first to clear its watch list.")
        end
    elseif lowerMsg:match("^remove%s+") then
        local mobName = GetCurrentTargetOrActiveMob()
        if not mobName or not DropPulseDB.mobWatch[mobName] then
            print("|cff00ff96DropPulse:|r Target a mob first to remove an item from its watch list.")
            return
        end
        local target = Trim(msg:sub(8))
        local cleanName = (target:match("%[(.-)%]") or target):lower()
        local list = DropPulseDB.mobWatch[mobName]
        for i = #list, 1, -1 do
            if list[i]:lower() == cleanName then
                table.remove(list, i)
            end
        end
        if session.mobStats[mobName] then
            session.mobStats[mobName][cleanName] = nil
        end
        UpdateHUD()
        print("|cff00ff96DropPulse:|r Removed |cffffffff" .. cleanName .. "|r from |cffffffff" .. mobName .. "|r.")
    elseif msg ~= "" then
        local mobName = GetCurrentTargetOrActiveMob()
        if not mobName then
            print("|cff00ff96DropPulse:|r Target a mob first so DropPulse knows which mob to save this item under!")
            return
        end
        local cleanName = msg:match("%[(.-)%]") or msg
        DropPulseDB.mobWatch[mobName] = DropPulseDB.mobWatch[mobName] or {}
        local list = DropPulseDB.mobWatch[mobName]
        local exists = false
        for _, v in ipairs(list) do
            if v:lower() == cleanName:lower() then
                exists = true
                break
            end
        end
        if not exists then
            table.insert(list, cleanName)
            EnsureMobSessionStats(mobName)
            UpdateHUD()
            print("|cff00ff96DropPulse:|r Saved |cffffffff" .. cleanName .. "|r to |cffffffff" .. mobName .. "|r's watch list.")
        else
            print("|cff00ff96DropPulse:|r |cffffffff" .. cleanName .. "|r is already saved for |cffffffff" .. mobName .. "|r.")
        end
    else
        print("|cff00ff96DropPulse:|r Target a mob -> /dp [Item], /dp remove [Item], /dp clear, /dp reset, /dp wipe")
    end
end
