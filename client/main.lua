local RESOURCE = GetCurrentResourceName()
local SENDER = 'cortex-daily'
local TAB = 'cortex-daily'
local ASK = 'claim'
local STORE = 'store'
local STORE_SECONDS = 120
local FLASH_MS = 4600
local CANCEL = 'daily'
local LIFT_PROGRESS = 72
local COLUMNS = 7
local BLUR_MS = 180
local REVEAL_MS = 2600
local REVEAL_MILESTONE_MS = 3200
local NOTICE_DELAY_MS = 240
local CLAIM_SOUND = { name = 'LOCAL_PLYR_CASH_COUNTER_COMPLETE', set = 'DLC_HEISTS_GENERAL_FRONTEND_SOUNDS' }
local MILESTONE_SOUND = { name = 'RANK_UP', set = 'HUD_AWARDS' }
local DISPLAY = Config.Display or {}
local ANNOUNCE_SECONDS = math.min(120, math.max(5, math.floor(tonumber(DISPLAY.announceSeconds) or 15)))
local CALM_SPEED = tonumber(DISPLAY.calmDriverSpeed) or 8.0

local state = {
    view = nil,
    ready = false,
    nuiReady = false,
    mode = 'hidden',
    pinned = false,
    asking = 0,
    prompt = false,
    focus = 0,
    storeTrack = nil,
    storeUntil = 0,
    storeHold = 0,
    flashToken = 0,
    claiming = false,
    revealing = false,
    heldView = nil,
    wantAnnounce = false,
    announceToken = 0,
    remindToken = 0,
    lift = -1,
    paused = false,
    staged = false,
}

local settings = { announce = true, remind = tostring(DISPLAY.remindMinutes or 30) }
local lifetime = 0

local function loaded()
    local player = LocalPlayer.state
    if player.cortexCharacterSelect or player.cortexCharacterHandoff or player.cortexSpawnPending or player.cortexSpawnSelect then return false end
    if GetResourceState('qbx_core') == 'started' or GetResourceState('qb-core') == 'started' then
        return player.isLoggedIn == true
    end
    return NetworkIsPlayerActive(PlayerId())
end

local function later(ms, callback)
    local generation = lifetime
    SetTimeout(ms, function()
        if generation == lifetime then callback() end
    end)
end

local function afterLoad(name, handler)
    RegisterNetEvent(name, function(...)
        if loaded() then return handler(...) end
        local generation, args = lifetime, table.pack(...)
        CreateThread(function()
            while generation == lifetime and not loaded() do Wait(500) end
            if generation == lifetime then handler(table.unpack(args, 1, args.n)) end
        end)
    end)
end

local cortexHost = nil

local function refreshCortexHost()
    if GetResourceState('cortex-lib') == 'started' then
        cortexHost = exports['cortex-lib']
    else
        cortexHost = nil
    end
end

local function cortex(name, a, b, c, d, e, f)
    if not cortexHost then
        if GetResourceState('cortex-lib') ~= 'started' then return nil end
        cortexHost = exports['cortex-lib']
    end
    local fn = cortexHost[name]
    if not fn then return nil end
    local ok, r1, r2 = pcall(fn, cortexHost, a, b, c, d, e, f)
    if not ok then
        cortexHost = nil
        return nil
    end
    return r1, r2
end

local function keys()
    return type(lib) == 'table' and type(lib.keys) == 'table' and lib.keys or nil
end

local function nui(message)
    if state.nuiReady then SendNUIMessage(message) end
end

local function sendLayout()
    local safe = (1.0 - GetSafeZoneSize()) / 2.0
    local lift = cortex('isProgressActive') == true and LIFT_PROGRESS or 0
    state.lift = lift
    nui({ action = 'layout', safeX = safe, safeY = safe, lift = lift })
end

local function asking()
    return GetGameTimer() < state.asking
end

local function drawsOwnPrompt(k)
    return k ~= nil and type(k.askActive) == 'function'
end

local function offerFor(trackId)
    for _, offer in ipairs(state.view and state.view.offers or {}) do
        if offer.track == trackId then return offer end
    end
    return nil
end

local function focusedOffer()
    local view = state.view
    if not view or state.mode ~= 'open' or not state.pinned or state.focus == 0 then return nil end
    local offer = (view.offers or {})[state.focus - #view.days]
    if offer and type(offer.url) == 'string' and (offer.locked or offer.renew or offer.trial) then return offer end
    return nil
end

local function storeVerb(offer)
    return L(offer.locked and 'store_unlock' or (offer.trial and 'store_unlock' or 'store_renew'))
end

local function syncPrompt()
    local k = keys()
    local own = drawsOwnPrompt(k) and not state.paused and not state.claiming and not state.revealing
    local slot, label
    if own and state.storeTrack and k.askActive(STORE) == true then
        local offer = focusedOffer()
        if offer then slot, label = 'offer:' .. offer.track, storeVerb(offer) end
    elseif own and asking() and (state.mode == 'announce' or state.mode == 'open') and k.askActive(ASK) == true then
        slot, label = 'hero', L('claim')
    end
    local signature = slot and (slot .. '|' .. label) or false
    if signature == state.prompt then return end
    state.prompt = signature
    if slot then
        nui({ action = 'prompt', key = k.label('answer'), label = label, slot = slot })
    else
        nui({ action = 'prompt' })
    end
end

local syncStore

local function openStore(trackId)
    local offer = offerFor(trackId)
    if not offer or type(offer.url) ~= 'string' then return end
    nui({ action = 'openUrl', url = offer.url })
    TriggerServerEvent('cortex-daily:storeOpened', trackId)
end

syncStore = function()
    local k = keys()
    local offer = k and not state.paused and not state.revealing and not state.claiming and focusedOffer() or nil
    if offer and asking() then
        state.asking = 0
        k.endAsk(ASK)
    end
    if offer and GetGameTimer() >= state.storeHold then
        if state.storeTrack ~= offer.track or GetGameTimer() >= state.storeUntil then
            local track = offer.track
            state.storeTrack = track
            state.storeUntil = GetGameTimer() + STORE_SECONDS * 1000
            k.ask(STORE, { label = storeVerb(offer), seconds = STORE_SECONDS, prompt = not drawsOwnPrompt(k) }, function(accepted)
                if state.storeTrack == track then state.storeTrack = nil end
                state.storeHold = GetGameTimer() + 1500
                syncPrompt()
                if accepted == true then openStore(track) end
            end)
        end
    elseif not offer and state.storeTrack then
        state.storeTrack = nil
        if k then k.endAsk(STORE) end
    end
    syncPrompt()
end

local function setFocus(index)
    if state.focus == index then return end
    state.focus = index
    nui({ action = 'focus', index = index })
    syncStore()
end

local function moveFocus(dx, dy)
    local view = state.view
    if not view or state.mode ~= 'open' or not state.pinned then return end
    local days = #view.days
    local current = state.focus > 0 and state.focus or view.hero
    local target = current
    if current > days then
        target = current + dx + dy
        if target <= days and dy ~= 0 then target = current end
    elseif dx ~= 0 then
        target = current + dx
    else
        local row = math.ceil(current / COLUMNS)
        if dy < 0 and row > 1 then
            target = current - COLUMNS
        elseif dy > 0 and row < math.ceil(days / COLUMNS) then
            target = math.min(days, current + COLUMNS)
        end
    end
    target = math.min(days + #(view.offers or {}), math.max(1, target))
    setFocus(target == view.hero and 0 or target)
end

local function stage(on)
    if state.staged == on then return end
    state.staged = on
    if on then
        TriggerScreenblurFadeIn(BLUR_MS)
    elseif not LocalPlayer.state.cortexPauseOpen then
        TriggerScreenblurFadeOut(BLUR_MS)
    end
    if GetResourceState('cortex-hud') ~= 'started' then return end
    pcall(function()
        if on then exports['cortex-hud']:hideHud(RESOURCE) else exports['cortex-hud']:showHud(RESOURCE) end
    end)
end

local function setMode(mode, pinned)
    state.mode = mode
    state.pinned = pinned == true
    stage(state.pinned and mode ~= 'hidden')
    nui({ action = 'mode', mode = state.paused and 'hidden' or mode, pinned = state.pinned })
    if mode ~= 'open' then state.focus = 0 end
    syncStore()
end

local function endAsk()
    if asking() then
        state.asking = 0
        local k = keys()
        if k then k.endAsk(ASK) end
    end
    syncPrompt()
end

local function claim()
    if state.claiming or not state.ready or not loaded() then return end
    state.claiming = true
    endAsk()
    TriggerServerEvent('cortex-daily:claim')
    later(6000, function() state.claiming = false end)
end

local function ask(seconds)
    if not state.ready or state.claiming or focusedOffer() then return end
    local k = keys()
    if not k then return end
    state.asking = GetGameTimer() + seconds * 1000
    k.ask(ASK, { label = L('claim'), seconds = seconds, prompt = not drawsOwnPrompt(k) }, function(accepted)
        state.asking = 0
        syncPrompt()
        if accepted == true then claim() end
    end)
    syncPrompt()
end

local noticeFor

local function hide()
    endAsk()
    if state.pinned then
        local k = keys()
        if k then k.cancelable(CANCEL, false) end
    end
    state.paused = false
    setMode('hidden', false)
    local payload = state.heldNotice
    if payload then
        state.heldNotice = nil
        later(NOTICE_DELAY_MS, function() noticeFor(payload, true) end)
    end
end

local function swallowPause()
    CreateThread(function()
        local untilTime = GetGameTimer() + 300
        while GetGameTimer() < untilTime do
            DisableControlAction(0, 199, true)
            DisableControlAction(0, 200, true)
            Wait(0)
        end
    end)
end

local watchVisible

local function show(mode, pinned)
    if not state.view or not loaded() then return false end
    if state.mode == 'hidden' then sendLayout() end
    setMode(mode, pinned)
    CreateThread(watchVisible)
    return true
end

local function scheduleRemind()
    state.remindToken = state.remindToken + 1
    local token = state.remindToken
    local minutes = tonumber(settings.remind)
    if not minutes or minutes <= 0 then return end
    later(minutes * 60000, function()
        if token ~= state.remindToken or not state.ready then return end
        state.wantAnnounce = true
    end)
end

local function announce()
    if not state.ready or state.mode ~= 'hidden' then return end
    if not show('announce') then return end
    local seconds = ANNOUNCE_SECONDS
    ask(seconds)
    state.announceToken = state.announceToken + 1
    local token = state.announceToken
    later(seconds * 1000, function()
        if token ~= state.announceToken or state.mode ~= 'announce' or state.claiming or state.revealing then return end
        hide()
        scheduleRemind()
    end)
end

local function calm()
    if not loaded() or not IsScreenFadedIn() then return false end
    local ped = PlayerPedId()
    local player = PlayerId()
    if ped == 0 or IsEntityDead(ped) or IsPedFatallyInjured(ped) then return false end
    if IsPauseMenuActive() or IsNuiFocused() then return false end
    if IsCutsceneActive() or IsPlayerSwitchInProgress() or not IsPlayerControlOn(player) then return false end
    if IsPedInMeleeCombat(ped) or IsPedShooting(ped) or IsPlayerFreeAiming(player) or IsPedRagdoll(ped) then return false end
    if LocalPlayer.state.cortexPauseOpen then return false end
    local k = keys()
    if k and k.isAsking() then return false end
    if cortex('isProgressActive') == true then return false end
    local vehicle = GetVehiclePedIsIn(ped, false)
    if vehicle ~= 0 and GetPedInVehicleSeat(vehicle, -1) == ped and GetEntitySpeed(vehicle) > CALM_SPEED then return false end
    return true
end

local calmWatching = false

local function watchCalm()
    if calmWatching then return end
    calmWatching = true
    CreateThread(function()
        local streak = 0
        while state.wantAnnounce and state.ready do
            if state.mode == 'hidden' and calm() then
                streak = streak + 1
                if streak >= 2 then
                    state.wantAnnounce = false
                    announce()
                    break
                end
            else
                streak = 0
            end
            Wait(500)
        end
        calmWatching = false
    end)
end

local function wantAnnounce()
    if not settings.announce then return end
    state.wantAnnounce = true
    watchCalm()
end

local function suspendForSpawn(bag, _, value)
    if not value or state.mode == 'hidden' or GetPlayerFromStateBagName(bag) ~= PlayerId() then return end
    local pending = state.mode == 'announce' and state.ready
    hide()
    if pending then later(0, wantAnnounce) end
end

for _, key in ipairs({ 'cortexCharacterSelect', 'cortexCharacterHandoff', 'cortexSpawnPending', 'cortexSpawnSelect' }) do
    AddStateBagChangeHandler(key, nil, suspendForSpawn)
end

local function picture(view)
    if type(view) ~= 'table' or type(view.days) ~= 'table' then return end
    for _, day in ipairs(view.days) do
        if type(day) == 'table' then day.image = Images.pick(day.item, day.art) end
    end
end

local function applyView(view)
    picture(view)
    state.view = view
    state.ready = type(view) == 'table' and view.status == 'ready'
    local slots = type(view) == 'table' and (#(view.days or {}) + #(view.offers or {})) or 0
    if state.focus > slots or (type(view) == 'table' and state.focus == view.hero) then state.focus = 0 end
    nui({ action = 'view', view = view })
    nui({ action = 'focus', index = state.focus })
    if state.mode ~= 'hidden' then nui({ action = 'mode', mode = state.paused and 'hidden' or state.mode, pinned = state.pinned }) end
    if not state.ready then
        state.wantAnnounce = false
        state.remindToken = state.remindToken + 1
        endAsk()
        if state.mode == 'announce' and not state.revealing then hide() end
    elseif state.mode == 'open' and state.pinned and not asking() and not state.storeTrack then
        ask(120)
    end
    syncStore()
end

watchVisible = function()
    if state.visibleLoop then return end
    state.visibleLoop = true
    local start = GetGameTimer()
    local nextPause, nextPrompt, nextProgress = start, start + 80, start + 160
    while state.mode ~= 'hidden' do
        local now = GetGameTimer()
        if state.pinned then
            DisableAllControlActions(0)
            EnableControlAction(0, 245, true)
            EnableControlAction(0, 249, true)
            HideHudAndRadarThisFrame()
            if IsDisabledControlJustPressed(0, 174) then moveFocus(-1, 0) end
            if IsDisabledControlJustPressed(0, 175) then moveFocus(1, 0) end
            if IsDisabledControlJustPressed(0, 172) then moveFocus(0, -1) end
            if IsDisabledControlJustPressed(0, 173) then moveFocus(0, 1) end
            if not state.revealing and (IsDisabledControlJustPressed(0, 200) or IsDisabledControlJustPressed(0, 202)) then
                hide()
                swallowPause()
            end
        end
        if state.mode == 'hidden' then break end
        if now >= nextPause then
            nextPause = now + 250
            local paused = IsPauseMenuActive() or IsEntityDead(PlayerPedId()) or LocalPlayer.state.cortexPauseOpen == true
            if paused and state.pinned and not state.revealing then
                hide()
                break
            end
            if paused ~= state.paused then
                state.paused = paused
                if paused then endAsk() end
                nui({ action = 'mode', mode = paused and 'hidden' or state.mode, pinned = state.pinned })
                if not paused and state.ready and (state.pinned and state.mode == 'open' or state.mode == 'announce') then ask(state.pinned and 120 or 30) end
            end
        end
        if now >= nextPrompt then
            nextPrompt = now + 250
            syncStore()
            if state.pinned and state.mode == 'open' and state.ready and not state.paused and not state.claiming
                and not asking() and not state.storeTrack then ask(120) end
        end
        if now >= nextProgress then
            nextProgress = now + 500
            local lift = cortex('isProgressActive') == true and LIFT_PROGRESS or 0
            if lift ~= state.lift then sendLayout() end
        end
        Wait(state.pinned and 0 or 250)
    end
    state.visibleLoop = false
end

local function driving()
    local ped = PlayerPedId()
    local vehicle = GetVehiclePedIsIn(ped, false)
    return vehicle ~= 0 and GetPedInVehicleSeat(vehicle, -1) == ped and GetEntitySpeed(vehicle) > CALM_SPEED
end

local function pin()
    if state.mode == 'open' and state.pinned then return hide() end
    if not loaded() or not IsScreenFadedIn() or not IsPlayerControlOn(PlayerId()) then return end
    if state.revealing or state.claiming or IsPauseMenuActive() or IsEntityDead(PlayerPedId()) then return end
    if LocalPlayer.state.cortexPauseOpen then return end
    if driving() then
        cortex('notify', { sender = SENDER, type = 'error', description = L('refused_driving') })
        return
    end
    local k = keys()
    nui({ action = 'keys', cancel = k and k.label('cancel') or 'X' })
    if not show('open', true) then return end
    if k then k.cancelable(CANCEL, function() hide() end) end
    if state.ready then ask(120) end
end

local function linesText(lines, wanted)
    local parts = {}
    for _, line in ipairs(lines or {}) do
        if wanted(line.status) then
            local label = tostring(line.label or '')
            if line.trackLabel then label = ('%s %s'):format(line.trackLabel, label) end
            parts[#parts + 1] = label
        end
    end
    return table.concat(parts, ', ')
end

local function claimSound(payload)
    if DISPLAY.claimSound == false then return nil end
    return payload.milestone and MILESTONE_SOUND or CLAIM_SOUND
end

noticeFor = function(payload, silent)
    local sound = claimSound(payload)
    if silent then sound = false end
    local paid = linesText(payload.lines, function(status) return status == 'paid' end)
    local owed = linesText(payload.lines, function(status) return status == 'owed' end)
    local description = paid
    if (payload.streak or 0) > 1 then
        description = description ~= '' and (description .. '. ' .. L('notice_streak', { count = payload.streak })) or L('notice_streak', { count = payload.streak })
    end
    cortex('notify', {
        sender = SENDER,
        type = 'success',
        title = L(payload.milestone and 'notice_title_milestone' or 'notice_title', { day = payload.step }),
        description = description ~= '' and description or nil,
        sound = sound,
    })
    if owed ~= '' then
        cortex('notify', { sender = SENDER, type = 'warning', description = L('notice_owed', { reward = owed }) })
    end
    local missed = payload.missed
    if not payload.auto and type(missed) == 'table' and type(missed.track) == 'string' and type(missed.reward) == 'string' then
        cortex('notify', { sender = SENDER, type = 'inform', description = L('notice_missed', { track = missed.track, reward = missed.reward }) })
    end
end

local function celebrate(trackId)
    if state.revealing or state.claiming or not state.view then return end
    if IsPauseMenuActive() or IsEntityDead(PlayerPedId()) then return end
    if state.mode == 'hidden' then
        if not show('open', false) then return end
        state.flashToken = state.flashToken + 1
        local token = state.flashToken
        later(FLASH_MS, function()
            if token ~= state.flashToken or state.mode ~= 'open' or state.pinned or state.revealing then return end
            hide()
            if state.ready then scheduleRemind() end
        end)
    elseif state.mode ~= 'open' then
        return
    end
    later(260, function()
        if state.mode == 'open' then nui({ action = 'celebrate', track = trackId }) end
    end)
end

local function reveal(payload)
    state.revealing = true
    state.claiming = false
    endAsk()
    local wasPinned = state.pinned
    if state.mode == 'hidden' then show('reveal') else setMode('reveal', wasPinned) end
    nui({ action = 'reveal', revealed = {
        step = payload.step, label = payload.label, icon = payload.icon, image = Images.pick(payload.item, payload.art),
    } })
    if wasPinned then
        state.heldNotice = payload
        local sound = claimSound(payload)
        if sound then later(NOTICE_DELAY_MS, function() PlaySoundFrontend(-1, sound.name, sound.set, true) end) end
    else
        later(NOTICE_DELAY_MS, function() noticeFor(payload) end)
    end
    later(payload.milestone and REVEAL_MILESTONE_MS or REVEAL_MS, function()
        state.revealing = false
        local held = state.heldView
        state.heldView = nil
        if wasPinned and state.mode == 'reveal' then
            if held then applyView(held) end
            setMode('open', true)
        else
            hide()
            if held then later(240, function() if not state.revealing then applyView(held) end end) end
        end
    end)
end

RegisterNetEvent('QBCore:Client:OnPlayerUnload', function()
    lifetime = lifetime + 1
    state.heldNotice, state.heldView, state.view = nil, nil, nil
    state.ready, state.wantAnnounce, state.revealing, state.claiming = false, false, false, false
    hide()
end)

RegisterNetEvent('cortex-daily:state', function(view)
    if type(view) ~= 'table' then return end
    if state.revealing then
        state.heldView = view
        return
    end
    local wasReady = state.ready
    applyView(view)
    if state.ready and not wasReady and state.mode == 'hidden' then wantAnnounce() end
end)

RegisterNetEvent('cortex-daily:ready', function()
    if state.ready and state.mode == 'hidden' then wantAnnounce() end
end)

RegisterNetEvent('cortex-daily:minutes', function(minutes)
    if not state.view or type(minutes) ~= 'number' then return end
    state.view.minutesPlayed = minutes
    if state.mode ~= 'hidden' then nui({ action = 'view', view = state.view, keepFocus = true }) end
end)

afterLoad('cortex-daily:claimed', function(payload)
    if type(payload) ~= 'table' then return end
    if payload.auto then
        noticeFor(payload)
        return
    end
    reveal(payload)
end)

afterLoad('cortex-daily:refused', function(key, vars)
    state.claiming = false
    if type(key) ~= 'string' or not key:match('^refused_') then return end
    local description = L(key, type(vars) == 'table' and vars or nil)
    if state.mode == 'open' and state.pinned and not state.paused then
        nui({ action = 'refused', text = description })
    else
        cortex('notify', { sender = SENDER, type = key == 'refused_room' and 'warning' or 'error', description = description })
    end
    if key == 'refused_room' and state.mode ~= 'hidden' and state.ready then
        later(1200, function()
            if state.paused or not state.ready or asking() then return end
            if state.mode == 'announce' or state.mode == 'open' and state.pinned then ask(state.pinned and 120 or 15) end
        end)
    end
end)

afterLoad('cortex-daily:unlocked', function(payload)
    if type(payload) ~= 'table' or type(payload.label) ~= 'string' then return end
    local count = math.floor(tonumber(payload.days) or 0)
    local text
    if payload.trial == true and count > 0 then
        text = count == 1 and L('notice_trial_day', { track = payload.label }) or L('notice_trial', { track = payload.label, n = count })
    elseif count > 0 then
        text = count == 1 and L('notice_unlocked_day', { track = payload.label }) or L('notice_unlocked_days', { track = payload.label, n = count })
    else
        text = L('notice_unlocked', { track = payload.label })
    end
    cortex('notify', {
        sender = SENDER, type = 'success', description = text, duration = 6000,
        sound = DISPLAY.claimSound ~= false and MILESTONE_SOUND or nil,
    })
    if type(payload.track) == 'string' then celebrate(payload.track) end
end)

afterLoad('cortex-daily:ending', function(payload)
    if type(payload) ~= 'table' or type(payload.label) ~= 'string' then return end
    local count = math.floor(tonumber(payload.days) or 0)
    local text
    if count <= 0 then
        text = L('notice_ending_today', { track = payload.label })
    elseif count == 1 then
        text = L('notice_ending_one', { track = payload.label })
    else
        text = L('notice_ending', { track = payload.label, n = count })
    end
    cortex('notify', { sender = SENDER, type = 'inform', description = text, duration = 6000 })
end)

afterLoad('cortex-daily:owedPaid', function(list)
    if type(list) ~= 'table' then return end
    local parts = {}
    for _, line in ipairs(list) do parts[#parts + 1] = tostring(line.label or '') end
    cortex('notify', { sender = SENDER, type = 'success', description = table.concat(parts, ', ') })
end)

RegisterNetEvent('cortex-daily:console', function(lines)
    if type(lines) ~= 'table' then return end
    for _, line in ipairs(lines) do print(('[%s] %s'):format(RESOURCE, tostring(line))) end
end)

RegisterCommand(Config.Command, pin, false)
RegisterKeyMapping(Config.Command, L('keybind'), 'keyboard', type(Config.Key) == 'string' and Config.Key or '')

RegisterNUICallback('ready', function(_, cb)
    state.nuiReady = true
    nui({ action = 'strings', strings = AllStrings() })
    sendLayout()
    if state.view then nui({ action = 'view', view = state.view }) end
    nui({ action = 'mode', mode = state.mode, pinned = state.pinned })
    nui({ action = 'focus', index = state.focus })
    state.prompt = false
    syncPrompt()
    cb({ ok = true })
end)

local function registerLib()
    cortex('registerSender', SENDER, { label = L('sender'), color = DISPLAY.senderColor, icon = DISPLAY.senderIcon })
    local remindDefault = tostring(DISPLAY.remindMinutes or 30)
    if remindDefault ~= '0' and remindDefault ~= '15' and remindDefault ~= '30' and remindDefault ~= '60' then remindDefault = '30' end
    local defaults = { announce = true, remind = remindDefault }
    local ok = cortex('registerSettings', TAB, L('settings_tab'), 'cortex-daily:', {
        { key = 'announce', type = 'toggle', label = L('settings_announce'), description = L('settings_announce_desc') },
        { key = 'remind', type = 'select', label = L('settings_remind'), description = L('settings_remind_desc'), options = {
            { value = '0', label = L('settings_remind_off') },
            { value = '15', label = L('settings_remind_15') },
            { value = '30', label = L('settings_remind_30') },
            { value = '60', label = L('settings_remind_60') },
        } },
    }, defaults, { group = 'Everyday' })
    if ok == true then
        local announceValue = cortex('getTabSetting', TAB, 'announce')
        local remindValue = cortex('getTabSetting', TAB, 'remind')
        if announceValue ~= nil then settings.announce = announceValue == true end
        if remindValue ~= nil then settings.remind = tostring(remindValue) end
    else
        settings.announce, settings.remind = true, remindDefault
    end
end

AddEventHandler('cortex-lib:settingChanged', function(key, value, tabId)
    if tabId ~= TAB then return end
    if key == 'announce' then
        settings.announce = value == true
        if not settings.announce then state.wantAnnounce = false end
    elseif key == 'remind' then
        settings.remind = tostring(value)
    end
end)

AddEventHandler('onClientResourceStart', function(name)
    if name == 'cortex-lib' then
        refreshCortexHost()
        return registerLib()
    end
    for _, source in ipairs(Images.sources()) do
        if name == source then
            Images.forget()
            SetTimeout(3000, function()
                if not state.view or state.revealing then return end
                picture(state.view)
                nui({ action = 'view', view = state.view, keepFocus = true })
            end)
            return
        end
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= RESOURCE then return end
    endAsk()
    stage(false)
    local k = keys()
    if k then
        k.endAsk(STORE)
        k.cancelable(CANCEL, false)
    end
end)

CreateThread(function()
    while not NetworkIsPlayerActive(PlayerId()) do Wait(500) end
    registerLib()
    TriggerServerEvent('cortex-daily:hello')
end)
