-- [[ 🪅 PinataEvent.lua - Piñata Rush Event (แยกจาก Culling Games Event) ]]
-- Module | Sorcerer Final Macro - Modular Edition
--
-- การทำงาน (เมื่อเปิด _G.AutoPinata):
--   1) ใกล้เวลา Event (ทุกต้นชั่วโมง) → ถ้าอยู่ในด่านอื่น จะพักระบบ Auto Join อื่นๆ แล้ว Exit กลับ Lobby
--   2) อยู่ Lobby + ประตูเปิด → วาร์ปไปที่ workspace.PinataTeleporters[*].Part แล้วกด E (ProximityPrompt)
--   3) เข้าคิว Piñata Rush แล้ว → เขียนไฟล์สถานะไว้ (เกมจะเทเลพอร์ต + autoexec รันสคริปใหม่)
--   4) รันใหม่ในด่าน Piñata → เล่น macro ที่เลือกไว้ (_G.PinataMacroFile)
--   5) จบด่าน → Exit กลับ Lobby → คืนค่า Auto Join อื่นๆ ที่พักไว้ แล้วฟาร์มต่อตามปกติ

local HttpService = _G._Services.HttpService
local Player = _G._Player
local ReplicatedStorage = _G._Services.ReplicatedStorage
local FOLDER = _G._FOLDER
local PROFILE_FOLDER = _G._PROFILE_FOLDER or FOLDER
local SaveConfig = _G.SaveConfig
local IsInLobby = _G.IsInLobby

local STATE_FILE = PROFILE_FOLDER .. "/pinata_state.json"
local HOUR = 3600

-- ระบบที่จะถูก "พัก" ระหว่างรอ/เล่น Piñata แล้วคืนค่าให้ทีหลัง
local SUSPEND_FLAGS = {
    "AutoJoinCasino", "AutoJoinRaid", "AutoJoinRaidGojo", "AutoJoinGauntlet",
    "AutoEvent", "AutoStory", "StoryMacroMode", "AutoGoodFarm",
    "AutoReplay", "AutoCasinoPlay", "AutoCasinoEnabled",
}

-- ค่าเริ่มต้น (LoadConfig จะเขียนทับ)
if _G.AutoPinata == nil then _G.AutoPinata = false end
_G.PinataMacroFile = _G.PinataMacroFile or "None"
_G.PinataLeadMinutes = _G.PinataLeadMinutes or 2
_G.PinataOpenMinutes = _G.PinataOpenMinutes or 15
if _G.AutoPinataEquip == nil then _G.AutoPinataEquip = false end

_G.PinataStatus = "ปิดอยู่"
_G.PinataStatusColor = Color3.fromRGB(180, 180, 180)

local Pinata = {}

local function SetStatus(text, color)
    _G.PinataStatus = text
    _G.PinataStatusColor = color or Color3.fromRGB(255, 235, 59)
end

-- ═══════════════════════════════════════════════════════
-- 💾 STATE FILE (อยู่รอดข้ามการเทเลพอร์ต / autoexec)
-- ═══════════════════════════════════════════════════════

local function LoadState()
    local st = {}
    pcall(function()
        if isfile(STATE_FILE) then
            st = HttpService:JSONDecode(readfile(STATE_FILE)) or {}
        end
    end)
    return st
end

local function SaveState(st)
    pcall(function()
        if not isfolder(PROFILE_FOLDER) then makefolder(PROFILE_FOLDER) end
        writefile(STATE_FILE, HttpService:JSONEncode(st))
    end)
end

local State = LoadState()

-- ═══════════════════════════════════════════════════════
-- ⏰ TIME / PORTAL TIMER
-- ═══════════════════════════════════════════════════════

local function HourKey(t) return math.floor((t or os.time()) / HOUR) end

local function ParseMMSS(text)
    local h, m, s = text:match("(%d+):(%d+):(%d+)")
    if h then return tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(s) end
    m, s = text:match("(%d+):(%d+)")
    if m then return tonumber(m) * 60 + tonumber(s) end
    return nil
end

-- อ่านป้าย workspace.PortalsTimer เช่น "Portals closing in 14:58"
-- คืนค่า: isOpen(bool|nil), seconds(number|nil), rawText
local function ReadPortalTimer()
    local isOpen, secs, raw = nil, nil, nil
    pcall(function()
        local timer = workspace:FindFirstChild("PortalsTimer")
        if not timer then return end
        for _, v in ipairs(timer:GetDescendants()) do
            if (v:IsA("TextLabel") or v:IsA("TextButton")) and v.Text and v.Text ~= "" then
                local t = v.Text:lower()
                local sec = ParseMMSS(t)
                if sec then
                    raw = v.Text
                    secs = sec
                    if t:find("clos") then
                        isOpen = true
                    elseif t:find("open") or t:find("next") or t:find("start") then
                        isOpen = false
                    end
                    break
                end
            end
        end
    end)
    return isOpen, secs, raw
end

-- คืนค่า: portalsOpen(bool), secondsUntilNextEvent(number), source("timer"/"clock")
local function GetEventTiming()
    local now = os.time()
    local intoHour = now % HOUR
    local untilNext = HOUR - intoHour

    local tOpen, tSecs = ReadPortalTimer()
    if tOpen == true then
        return true, untilNext, "timer"
    elseif tOpen == false and tSecs then
        return false, tSecs, "timer"
    end

    -- ถ้า ProximityPrompt ของทุกประตูถูกปิด (Enabled=false) = ประตูปิดแน่นอน
    local anyPrompt, anyEnabled = false, false
    pcall(function()
        local folder = workspace:FindFirstChild("PinataTeleporters")
        if folder then
            for _, d in ipairs(folder:GetDescendants()) do
                if d:IsA("ProximityPrompt") then
                    anyPrompt = true
                    if d.Enabled then anyEnabled = true end
                end
            end
        end
    end)
    if anyPrompt then
        -- ทดสอบแล้ว: ตอนประตูปิด ProximityPrompt ทุกบาน Enabled=false
        -- ประตูเปิด = มีอย่างน้อย 1 บาน Enabled=true
        return anyEnabled, untilNext, "prompt"
    end

    local openWindow = math.max(1, tonumber(_G.PinataOpenMinutes) or 15) * 60
    return intoHour < openWindow, untilNext, "clock"
end

local function FormatSecs(s)
    s = math.max(0, math.floor(s or 0))
    return string.format("%02d:%02d", math.floor(s / 60), s % 60)
end

function Pinata.GetTimingText()
    local open, untilNext, src = GetEventTiming()
    local srcTxt = (src == "timer" and "ป้ายเกม") or (src == "prompt" and "ปุ่ม E") or "นาฬิกา"
    if open then
        return "🟢 ประตูเปิดอยู่! (" .. srcTxt .. ")"
    end
    return "⏰ Event ถัดไปอีก " .. FormatSecs(untilNext) .. " (" .. srcTxt .. ")"
end

-- ═══════════════════════════════════════════════════════
-- 🔧 AUTO EQUIP (ใส่ทีมจาก macro Piñata → จบ Event ใส่ทีมเดิมคืน)
-- ═══════════════════════════════════════════════════════

local function ReadCurrentDeck()
    local deck = {}
    pcall(function()
        local invGui = Player.PlayerGui:FindFirstChild("Inventory")
        local towersFrame = invGui and invGui:FindFirstChild("Towers")
        if towersFrame then
            for _, slot in ipairs(towersFrame:GetChildren()) do
                if #slot.Name > 20 and slot.Name:find("-") then
                    table.insert(deck, slot.Name)
                end
            end
        end
    end)
    return deck
end

local function ReadMacroUUIDs(macroName)
    local list, seen = {}, {}
    pcall(function()
        local path = FOLDER .. "/" .. macroName .. ".json"
        if not isfile(path) then return end
        local data = HttpService:JSONDecode(readfile(path))
        local actions = (type(data) == "table" and data.Actions) or data
        if type(actions) ~= "table" then return end
        for _, act in ipairs(actions) do
            if type(act) == "table" and act.Type == "Spawn" then
                local uuid = act.TowerName or act.TowerID or (act.Args and act.Args[1])
                if type(uuid) == "string" and not seen[uuid] then
                    seen[uuid] = true
                    table.insert(list, uuid)
                end
            end
        end
    end)
    return list
end

-- ถอด deck ปัจจุบันทั้งหมด แล้วใส่ตาม list (ระบบเดียวกับ Event / Good Farm)
local function EquipList(uuids, label)
    local towers = ReplicatedStorage:FindFirstChild("Remotes") and ReplicatedStorage.Remotes:FindFirstChild("Towers")
    local equipRemote = towers and towers:FindFirstChild("EquipTower")
    local unequipRemote = towers and towers:FindFirstChild("UnequipTower")
    if not equipRemote or not unequipRemote then
        warn("⚠️ [Piñata] ไม่เจอ Remotes.Towers.EquipTower/UnequipTower")
        return false
    end
    local current = ReadCurrentDeck()
    for _, uuid in ipairs(current) do
        pcall(function() unequipRemote:FireServer(uuid) end)
        task.wait(0.6)
    end
    if #current > 0 then task.wait(1.5) end
    for _, uuid in ipairs(uuids) do
        pcall(function() equipRemote:FireServer(uuid) end)
        task.wait(0.6)
    end
    print("🔧 [Piñata] " .. label .. " เสร็จ (" .. #uuids .. " ตัว)")
    return true
end

-- ใส่ทีม Piñata (ทำครั้งเดียวต่อรอบ + จำทีมเดิมไว้)
local function EquipForPinata()
    if not _G.AutoPinataEquip then return end
    if not IsInLobby() then return end
    local hk = HourKey(os.time() + 10 * 60) -- รอบ Event ที่กำลังจะมา/กำลังเปิดอยู่
    if State.EquippedHourKey == hk then return end
    local macro = _G.PinataMacroFile
    if not macro or macro == "" or macro == "None" then return end
    local uuids = ReadMacroUUIDs(macro)
    if #uuids == 0 then
        print("⚠️ [Piñata] macro " .. macro .. " ไม่มีตัวที่ต้อง Equip")
        State.EquippedHourKey = hk
        SaveState(State)
        return
    end
    if not State.PrevDeck then
        State.PrevDeck = ReadCurrentDeck() -- จำทีมเดิมไว้ใส่คืนหลังจบ Event
    end
    SaveState(State)
    SetStatus("🔧 Equip ทีม Piñata (" .. #uuids .. " ตัว)...", Color3.fromRGB(0, 255, 255))
    if EquipList(uuids, "Equip ทีม Piñata") then
        State.EquippedHourKey = hk
        SaveState(State)
    end
end

-- ใส่ทีมเดิมคืน (เรียกตอนคืนค่าระบบอื่น ใน Lobby)
local function RestorePrevDeck()
    local prev = State.PrevDeck
    if not prev then return end
    if not IsInLobby() then return end
    State.PrevDeck = nil
    SaveState(State)
    if #prev == 0 then return end
    SetStatus("🔧 ใส่ทีมเดิมคืน (" .. #prev .. " ตัว)...", Color3.fromRGB(0, 255, 255))
    EquipList(prev, "ใส่ทีมเดิมคืน")
end

-- ═══════════════════════════════════════════════════════
-- ⏸️ SUSPEND / RESTORE ระบบอื่น
-- ═══════════════════════════════════════════════════════

local function SuspendOthers(reason)
    if State.Suspended then
        -- พักไปแล้ว แค่บังคับปิดซ้ำกันระบบอื่นเปิดกลับเอง
        for _, f in ipairs(SUSPEND_FLAGS) do _G[f] = false end
        return
    end
    local saved = {}
    for _, f in ipairs(SUSPEND_FLAGS) do
        if _G[f] then saved[f] = true end
        _G[f] = false
    end
    State.Suspended = {
        Flags = saved,
        PrevAutoPlay = _G.AutoPlay and not _G._IsEventAutoPlay or false,
        PrevSelectedFile = _G.SelectedFile or "None",
        At = os.time(),
    }
    SaveState(State)
    pcall(function() if _G.SetEventToggle then _G.SetEventToggle(false) end end)
    pcall(SaveConfig)
    print("⏸️ [Piñata] พักระบบอื่นไว้ก่อน (" .. tostring(reason) .. ")")
end

local function RestoreOthers()
    local sus = State.Suspended
    if not sus then return end
    RestorePrevDeck() -- ใส่ทีมเดิมคืนก่อน แล้วค่อยเปิด Auto Join เดิม
    for f in pairs(sus.Flags or {}) do _G[f] = true end
    if sus.PrevSelectedFile then _G.SelectedFile = sus.PrevSelectedFile end
    _G._IsEventAutoPlay = false
    _G.AutoPlay = sus.PrevAutoPlay and true or false
    State.Suspended = nil
    SaveState(State)
    pcall(function()
        if _G.SetEventToggle and sus.Flags and sus.Flags.AutoEvent then _G.SetEventToggle(true) end
    end)
    pcall(SaveConfig)
    print("▶️ [Piñata] คืนค่าระบบอื่นแล้ว → ฟาร์มต่อตามปกติ")
end

-- ═══════════════════════════════════════════════════════
-- 🚪 PORTALS
-- ═══════════════════════════════════════════════════════

local function GetPortals()
    local folder = workspace:FindFirstChild("PinataTeleporters")
    if not folder then return {} end
    return folder:GetChildren()
end

local function GetPortalPart(portal)
    local p = portal:FindFirstChild("Part")
    if p and p:IsA("BasePart") then return p end
    if portal:IsA("Model") and portal.PrimaryPart then return portal.PrimaryPart end
    if portal:IsA("BasePart") then return portal end
    return portal:FindFirstChildWhichIsA("BasePart", true)
end

local function GetPortalPlayerCount(portal)
    local cur, max = nil, nil
    pcall(function()
        for _, v in ipairs(portal:GetDescendants()) do
            if v:IsA("TextLabel") and v.Text then
                local a, b = v.Text:match("(%d+)%s*/%s*(%d+)")
                if a then cur, max = tonumber(a), tonumber(b); break end
            end
        end
    end)
    return cur, max
end

local function FindPromptNear(portal, part)
    for _, d in ipairs(portal:GetDescendants()) do
        if d:IsA("ProximityPrompt") then return d end
    end
    -- เผื่อ Prompt ไม่ได้อยู่ใต้ Portal: หาในรัศมีใกล้ๆ
    if part then
        local best, bestDist = nil, 20
        for _, d in ipairs(workspace:GetDescendants()) do
            if d:IsA("ProximityPrompt") and d.Enabled then
                local par = d.Parent
                local pos = (par and par:IsA("BasePart") and par.Position)
                    or (par and par:IsA("Attachment") and par.WorldPosition)
                if pos then
                    local dist = (pos - part.Position).Magnitude
                    if dist < bestDist then best, bestDist = d, dist end
                end
            end
        end
        return best
    end
    return nil
end

-- กด E (รองรับแบบกดค้าง HoldDuration)
local function TriggerPrompt(prompt)
    if not prompt then return false end
    local hold = tonumber(prompt.HoldDuration) or 0
    local ok = false
    if fireproximityprompt then
        ok = pcall(function() fireproximityprompt(prompt, hold) end)
        if not ok then ok = pcall(function() fireproximityprompt(prompt) end) end
        if ok then return true end
    end
    ok = pcall(function()
        prompt:InputHoldBegin()
        task.wait(hold + 0.3)
        prompt:InputHoldEnd()
    end)
    if ok then return true end
    -- fallback สุดท้าย: จำลองการกดปุ่ม E ค้าง
    ok = pcall(function()
        local vim = game:GetService("VirtualInputManager")
        vim:SendKeyEvent(true, Enum.KeyCode.E, false, game)
        task.wait(hold + 0.4)
        vim:SendKeyEvent(false, Enum.KeyCode.E, false, game)
    end)
    return ok
end

-- GuiObject ต้องมองเห็นจริง (ตัวเอง + ทุก parent จนถึง ScreenGui ต้อง Visible)
local function IsReallyVisible(obj)
    local cur = obj
    while cur and not cur:IsA("LayerCollector") do
        if cur:IsA("GuiObject") and not cur.Visible then return false end
        cur = cur.Parent
    end
    if cur and cur:IsA("LayerCollector") and not cur.Enabled then return false end
    return cur ~= nil and obj.AbsoluteSize.X > 0 and obj.AbsoluteSize.Y > 0
end

-- ตรวจว่าอยู่ในคิว Piñata Rush (หน้าต่าง "Piñata Rush" + ปุ่ม Leave ที่ "มองเห็นจริง")
local function IsInPinataQueue()
    local found = false
    pcall(function()
        for _, gui in ipairs(Player.PlayerGui:GetChildren()) do
            if gui:IsA("ScreenGui") and gui.Enabled then
                local hasTitle, hasLeave = false, false
                for _, v in ipairs(gui:GetDescendants()) do
                    if (v:IsA("TextLabel") or v:IsA("TextButton")) and v.Text and v.Text ~= "" then
                        local t = v.Text:lower()
                        local isTitle = t:find("ata rush") ~= nil
                        local isLeave = t:match("^%s*leave%s*$") ~= nil
                        if (isTitle or isLeave) and IsReallyVisible(v) then
                            if isTitle then hasTitle = true end
                            if isLeave then hasLeave = true end
                        end
                    end
                end
                if hasTitle and hasLeave then found = true; return end
            end
        end
    end)
    return found
end
Pinata.IsInPinataQueue = IsInPinataQueue

local function GetRoot()
    local char = Player.Character
    return char and char:FindFirstChild("HumanoidRootPart"), char and char:FindFirstChildOfClass("Humanoid")
end

-- พยายามเข้าคิวประตูใดประตูหนึ่ง → true ถ้าเข้าคิวได้
local function TryJoinPortal()
    local portals = GetPortals()
    if #portals == 0 then
        SetStatus("⚠️ ไม่เจอ workspace.PinataTeleporters", Color3.fromRGB(255, 20, 92))
        return false
    end

    -- เรียงประตูที่คนน้อยก่อน (ถ้าอ่านจำนวนได้)
    table.sort(portals, function(a, b)
        local ca = GetPortalPlayerCount(a) or 0
        local cb = GetPortalPlayerCount(b) or 0
        return ca < cb
    end)

    for i, portal in ipairs(portals) do
        if not _G.AutoPinata and not Pinata._ManualJoin then return false end
        local root, hum = GetRoot()
        if not root then return false end
        local cur, max = GetPortalPlayerCount(portal)
        if cur and max and cur >= max then continue end

        local part = GetPortalPart(portal)
        if part then
            SetStatus("🚶 วาร์ปไปประตู " .. i .. "/" .. #portals .. "...")
            root.AssemblyLinearVelocity = Vector3.zero
            root.CFrame = part.CFrame + Vector3.new(0, 3, 0)
            if hum then hum.Sit = false; hum.PlatformStand = false end
            task.wait(0.8)

            if IsInPinataQueue() then return true end -- บางประตูแค่เดินชนก็เข้าคิว

            local prompt = FindPromptNear(portal, part)
            if prompt then
                SetStatus("⌨️ กด E ที่ประตู " .. i .. "...")
                TriggerPrompt(prompt)
            else
                print("⚠️ [Piñata] ไม่เจอ ProximityPrompt ที่ประตู " .. i)
            end

            for _ = 1, 8 do
                if IsInPinataQueue() then return true end
                task.wait(0.5)
            end
            print("❌ [Piñata] ประตู " .. i .. " เข้าไม่ได้ → ลองประตูถัดไป")
        end
    end
    return false
end

-- ═══════════════════════════════════════════════════════
-- 🎮 IN-GAME (หลัง autoexec รันใหม่ในด่าน Piñata)
-- ═══════════════════════════════════════════════════════

local function IsPendingPinataGame()
    return State.Pending and State.JoinedAt and (os.time() - State.JoinedAt) < 45 * 60
end

-- เรียกจาก LoadMainUI หลัง LoadConfig() → ตั้งไฟล์ macro ให้บรรทัด "if _G.AutoPlay then RunMacroLogic()" รันต่อ
function Pinata.OnMainUILoaded()
    if IsInLobby() then return end
    if not IsPendingPinataGame() then return end
    -- (ยังไม่นับว่าเล่นรอบนี้แล้ว — นับตอนจบด่าน/รับรางวัลเท่านั้น ถ้าหลุดกลางทางจะเข้าใหม่ได้)
    -- กันระบบอื่นที่โหลดจาก config ทำงานในด่าน Piñata
    for _, f in ipairs(SUSPEND_FLAGS) do _G[f] = false end

    local macro = _G.PinataMacroFile
    if macro and macro ~= "" and macro ~= "None" then
        local path = FOLDER .. "/" .. macro .. ".json"
        if isfile(path) then
            _G.SelectedFile = macro
            _G.AutoPlay = true
            _G._IsEventAutoPlay = true -- SaveConfig จะไม่เซฟ AutoPlay ทับของเดิม
            SetStatus("▶️ ด่าน Piñata → เล่น " .. macro, Color3.fromRGB(0, 255, 120))
            print("🪅 [Piñata] อยู่ในด่าน Piñata → รัน macro: " .. macro)
        else
            SetStatus("⚠️ ไม่เจอไฟล์ " .. macro .. ".json", Color3.fromRGB(255, 20, 92))
        end
    else
        _G.AutoPlay = false
        SetStatus("✅ อยู่ในด่าน Piñata (ยังไม่ได้เลือก macro)", Color3.fromRGB(255, 235, 59))
    end
end
_G.PinataOnMainUILoaded = Pinata.OnMainUILoaded

local function IsGameEndScreen()
    local isEnd = false
    pcall(function()
        local gg = Player.PlayerGui:FindFirstChild("GameGui")
        local es = gg and gg:FindFirstChild("EndScreen")
        if es and es.Visible then isEnd = true end
    end)
    return isEnd
end

local function ExitToLobby()
    pcall(function()
        ReplicatedStorage:WaitForChild("Events", 5):WaitForChild("ExitGame", 5):FireServer()
    end)
end

-- ═══════════════════════════════════════════════════════
-- 🧪 MANUAL ACTIONS (ปุ่มใน UI)
-- ═══════════════════════════════════════════════════════

function Pinata.JoinNow()
    if not IsInLobby() then
        SetStatus("⚠️ ต้องอยู่ใน Lobby ก่อน", Color3.fromRGB(255, 20, 92))
        return
    end
    task.spawn(function()
        Pinata._ManualJoin = true
        SuspendOthers("manual join")
        EquipForPinata()
        local ok = TryJoinPortal()
        Pinata._ManualJoin = false
        if ok then
            State.Pending = true
            State.JoinedAt = os.time()
            State.LastQueueSeen = os.time()
            SaveState(State)
            SetStatus("✅ เข้าคิว Piñata แล้ว รอเริ่มด่าน...", Color3.fromRGB(0, 255, 120))
        else
            SetStatus("❌ เข้าประตูไม่ได้ (ดู Console F9)", Color3.fromRGB(255, 20, 92))
            if not _G.AutoPinata then RestoreOthers() end
        end
    end)
end

function Pinata.Inspect()
    local lines = {}
    local portals = GetPortals()
    table.insert(lines, "PinataTeleporters: " .. #portals .. " ประตู")
    for i, portal in ipairs(portals) do
        local part = GetPortalPart(portal)
        local prompt = FindPromptNear(portal, part)
        local cur, max = GetPortalPlayerCount(portal)
        local bbOn = 0
        for _, d in ipairs(portal:GetDescendants()) do
            if d:IsA("BillboardGui") and d.Enabled then bbOn = bbOn + 1 end
        end
        table.insert(lines, string.format("  [%d] prompt=%s enabled=%s hold=%.2f | part transp=%.2f collide=%s | billboardOn=%d | %s",
            i, prompt and "yes" or "nil", prompt and tostring(prompt.Enabled) or "-",
            prompt and prompt.HoldDuration or 0,
            part and part.Transparency or -1, part and tostring(part.CanCollide) or "-",
            bbOn, cur and (cur .. "/" .. tostring(max)) or "?"))
    end
    local tOpen, tSecs, raw = ReadPortalTimer()
    table.insert(lines, "PortalsTimer: " .. tostring(raw) .. " → open=" .. tostring(tOpen) .. " secs=" .. tostring(tSecs))
    pcall(function()
        local timer = workspace:FindFirstChild("PortalsTimer")
        if timer then
            for _, d in ipairs(timer:GetDescendants()) do
                if d:IsA("TextLabel") or d:IsA("BillboardGui") or d:IsA("SurfaceGui") then
                    table.insert(lines, "    timer> " .. d.ClassName .. " " .. d.Name .. (d:IsA("TextLabel") and (" = '" .. d.Text .. "'") or (" enabled=" .. tostring(d.Enabled))))
                end
            end
        else
            table.insert(lines, "    timer> ไม่เจอ workspace.PortalsTimer")
        end
    end)
    local open, untilNext, src = GetEventTiming()
    table.insert(lines, "Timing: open=" .. tostring(open) .. " next=" .. FormatSecs(untilNext) .. " src=" .. src)
    table.insert(lines, "InQueue: " .. tostring(IsInPinataQueue()))
    print("🔍 [Piñata Inspect]\n" .. table.concat(lines, "\n"))
    SetStatus("🔍 " .. #portals .. " ประตู | ป้าย: " .. tostring(raw or "อ่านไม่ได้") .. " (ดู F9)", Color3.fromRGB(0, 255, 255))
end

function Pinata.ResetState()
    RestoreOthers()
    State = {}
    SaveState(State)
    SetStatus("♻️ รีเซ็ตสถานะ Piñata แล้ว", Color3.fromRGB(0, 255, 255))
end

-- ═══════════════════════════════════════════════════════
-- 🔁 MAIN LOOP
-- ═══════════════════════════════════════════════════════

task.spawn(function()
    if not game:IsLoaded() then game.Loaded:Wait() end
    task.wait(5)

    local lastExitTry = 0
    local endHandled = false

    while true do
        local ok, err = pcall(function()
            local inLobby = IsInLobby()

            -- ── ปิดอยู่ ──
            if not _G.AutoPinata then
                if inLobby and State.Suspended and not Pinata._ManualJoin and not IsInPinataQueue() then
                    RestoreOthers()
                end
                if not Pinata._ManualJoin then SetStatus("⏸️ ปิดอยู่", Color3.fromRGB(180, 180, 180)) end
                return
            end

            local open, untilNext = GetEventTiming()
            local lead = math.max(0, tonumber(_G.PinataLeadMinutes) or 2) * 60
            local now = os.time()
            local joinedThisHour = State.JoinedHourKey == HourKey(now)

            -- ── อยู่ในด่าน ──
            if not inLobby then
                if IsPendingPinataGame() then
                    -- ด่าน Piñata: รอจบ → กลับ Lobby
                    if IsGameEndScreen() then
                        if not endHandled then
                            endHandled = true
                            SetStatus("🏁 จบด่าน Piñata (รับรางวัลแล้ว) → กลับ Lobby ไปฟาร์มที่เดิม", Color3.fromRGB(0, 255, 120))
                            -- รับรางวัลแล้ว = รอบนี้จบจริง (เกมไม่ให้เข้าซ้ำ) → รอรอบหน้า
                            State.JoinedHourKey = HourKey(State.JoinedAt or os.time())
                            State.Pending = false
                            State.LastQueueSeen = nil
                            SaveState(State)
                            task.wait(3)
                            ExitToLobby()
                        end
                    elseif not _G.MacroRunning then
                        SetStatus("🪅 อยู่ในด่าน Piñata", Color3.fromRGB(0, 255, 120))
                    end
                    return
                end

                -- ด่านอื่น: ใกล้เวลา Event → พักระบบอื่น + ออกไป Lobby
                local needExit = (not open and untilNext <= lead) or (open and not joinedThisHour)
                if needExit then
                    SuspendOthers("ใกล้เวลา Event")
                    if now - lastExitTry > 10 then
                        lastExitTry = now
                        SetStatus("🚪 ใกล้เวลา Event → ออกไป Lobby...", Color3.fromRGB(255, 235, 59))
                        print("🚪 [Piñata] Exit ด่านปัจจุบันเพื่อไปรอ Event")
                        _G.MacroRunning = false
                        ExitToLobby()
                    end
                else
                    SetStatus(Pinata.GetTimingText(), Color3.fromRGB(180, 180, 180))
                end
                return
            end

            -- ── อยู่ Lobby ──
            endHandled = false

            if IsInPinataQueue() then
                SetStatus("⏳ อยู่ในคิว Piñata รอเริ่มด่าน...", Color3.fromRGB(0, 255, 120))
                if not State.Pending then
                    State.Pending = true
                    State.JoinedAt = now
                end
                -- จดเวลาที่ยังเห็นคิวล่าสุด (เซฟทุก 3 วิ) — ตอนนับถอยหลังจบ หน้าต่างคิวจะหายก่อนเทเลพอร์ต
                if not State.LastQueueSeen or now - State.LastQueueSeen >= 3 then
                    State.LastQueueSeen = now
                    SaveState(State)
                end
                return
            end

            -- เคยเข้าคิวแต่ไม่ถูกเทเลพอร์ตเลย (คิวล่ม/โดนเตะออก) → ล้างสถานะเพื่อเข้าใหม่
            -- รอ 90 วิหลังเห็นคิวครั้งสุดท้าย เพราะช่วงเทเลพอร์ตหน้าต่างคิวจะหายไปก่อน
            if State.Pending then
                local lastSeen = State.LastQueueSeen or State.JoinedAt or 0
                if now - lastSeen > 90 then
                    State.Pending = false
                    State.LastQueueSeen = nil
                    SaveState(State)
                else
                    SetStatus("🚀 กำลังเทเลพอร์ตเข้าด่าน Piñata...", Color3.fromRGB(0, 255, 120))
                    return
                end
            end

            if open and not joinedThisHour then
                SuspendOthers("ประตูเปิด")
                EquipForPinata()
                SetStatus("🚪 ประตูเปิดแล้ว → กำลังเข้า...", Color3.fromRGB(255, 235, 59))
                if TryJoinPortal() then
                    State.Pending = true
                    State.JoinedAt = os.time()
                    State.LastQueueSeen = os.time()
                    SaveState(State)
                    SetStatus("✅ เข้าคิว Piñata แล้ว รอเริ่มด่าน...", Color3.fromRGB(0, 255, 120))
                    print("🪅 [Piñata] เข้าคิวสำเร็จ")
                else
                    -- เข้าไม่ได้ (เช่น รอบนี้เคยเข้าไปตีมอนแล้ว เกมไม่ให้เข้าซ้ำ) → ลองสูงสุด 3 รอบแล้วข้ามชั่วโมงนี้
                    local hk = HourKey(now)
                    if State.FailHourKey ~= hk then State.FailHourKey = hk; State.FailCount = 0 end
                    State.FailCount = (State.FailCount or 0) + 1
                    SaveState(State)
                    if State.FailCount >= 3 then
                        State.JoinedHourKey = hk
                        SaveState(State)
                        RestoreOthers()
                        SetStatus("⏭️ รอบนี้เข้าไม่ได้ (อาจเล่นไปแล้ว) → ข้ามไปรอบหน้า", Color3.fromRGB(255, 235, 59))
                        print("⏭️ [Piñata] เข้าไม่ได้ 3 ครั้ง → ข้ามชั่วโมงนี้ ฟาร์มอย่างอื่นต่อ")
                    else
                        SetStatus("❌ เข้าประตูไม่ได้ (" .. State.FailCount .. "/3) ลองใหม่ใน 5 วิ", Color3.fromRGB(255, 20, 92))
                        task.wait(5)
                    end
                end
                return
            end

            if not open and untilNext <= lead then
                SuspendOthers("รอประตูเปิด")
                EquipForPinata()
                SetStatus("⏳ รอประตูเปิดใน " .. FormatSecs(untilNext) .. " (อยู่ Lobby)", Color3.fromRGB(255, 235, 59))
                return
            end

            -- นอกช่วง Event → คืนค่าระบบอื่นให้ฟาร์มต่อ
            if State.Suspended then RestoreOthers() end
            if joinedThisHour and open then
                SetStatus("✅ รอบนี้เข้าไปแล้ว | " .. Pinata.GetTimingText(), Color3.fromRGB(180, 180, 180))
            else
                SetStatus(Pinata.GetTimingText(), Color3.fromRGB(180, 180, 180))
            end
        end)
        if not ok then warn("⚠️ [Piñata] " .. tostring(err)) end
        task.wait(1)
    end
end)

-- ═══════════════════════════════════════════════════════
-- 📤 EXPORT
-- ═══════════════════════════════════════════════════════

_G.Pinata = Pinata

print("✅ [Module] PinataEvent.lua loaded successfully")
