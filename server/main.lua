Daily.started = false

local limits = {}

local function limited(src, kind, seconds)
    local now = GetGameTimer()
    local entry = limits[src]
    if not entry then
        entry = {}
        limits[src] = entry
    end
    if entry[kind] and now - entry[kind] < seconds * 1000 then return true end
    entry[kind] = now
    return false
end

local function refuse(src, key, vars)
    TriggerClientEvent('cortex-daily:refused', src, key, vars)
end

local greeted = {}

RegisterNetEvent('cortex-daily:hello', function()
    local src = source
    greeted[src] = true
    if not Daily.started or limited(src, 'hello', 3) then return end
    local session = Progress.attach(src)
    if session then Store.deliver(session) end
end)

RegisterNetEvent('cortex-daily:claim', function()
    local src = source
    if not Daily.started then return refuse(src, 'refused_offline') end
    if limited(src, 'claim', 1.5) then return refuse(src, 'refused_busy') end
    if not Progress.sessions[src] then Progress.attach(src) end
    local ok, reason, vars = Progress.claim(src)
    if not ok and reason then refuse(src, reason, vars) end
end)

RegisterNetEvent('cortex-daily:storeOpened', function(trackId)
    local src = source
    if not Daily.started or not Progress.sessions[src] then return end
    Store.opened(src, trackId)
end)

AddEventHandler('playerDropped', function()
    local src = source
    Progress.detach(src)
    limits[src] = nil
    greeted[src] = nil
end)

local function notify(src, kind, text)
    TriggerClientEvent('cortex-lib:notify', src, { sender = 'cortex-daily', type = kind, description = text })
end

local function registerCodeCommand()
    RegisterCommand(Config.CodeCommand, function(src, args)
        if src == 0 then return Daily.log('%s is for players; use %s code create', Config.CodeCommand, Config.AdminCommand) end
        if not args[1] then return notify(src, 'inform', L('code_usage')) end
        if Tracks.throttled(src) then return notify(src, 'error', L('code_slow')) end
        local session = Progress.sessions[src] or Progress.attach(src)
        if not session then return notify(src, 'error', L('refused_offline')) end
        local ok, trackOrReason, expires, code = Tracks.redeem(session.identity, args[1])
        if not ok then
            return notify(src, 'error', L(trackOrReason == 'used' and 'code_used' or 'code_bad'))
        end
        Progress.refreshGrants(src)
        local untilText = (expires or 0) > 0 and L('code_until', { date = os.date('!%Y-%m-%d', expires) }) or ''
        notify(src, 'success', L('code_ok', { track = trackOrReason.label, ['until'] = untilText }))
        Audit.write('code', session, ('redeemed %s for %s'):format(code, trackOrReason.id))
    end, false)
end

local function watchRollover()
    CreateThread(function()
        local day = Clock.today()
        while true do
            Wait(30000)
            local today = Clock.today()
            if today ~= day then
                day = today
                local ok, err = pcall(Progress.rollover)
                if not ok then Daily.error('rollover failed: %s', tostring(err)) end
            end
        end
    end)
end

local function describeCycle()
    local cycle = Clock.cycle(Clock.today())
    if Config.Cycle.mode == 'season' then
        if cycle.waiting then
            return cycle.upcoming and ('season mode, %s starts %s'):format(cycle.upcoming.name, Clock.date(cycle.upcoming.startDay)) or 'season mode, no season ahead'
        end
        local endDay = cycle.season.endDay or (cycle.season.startDay + #cycle.days - 1)
        local extra = (endDay - cycle.season.startDay + 1) - #cycle.days
        local catchUp = extra > 0 and (', ends %s, +%d catch-up day(s)'):format(Clock.date(endDay), extra) or ''
        return ('season %s (%d days%s%s)'):format(cycle.name, #cycle.days, catchUp, cycle.ended and ', ended' or '')
    end
    return ('%d-day loop'):format(#cycle.days)
end

CreateThread(function()
    local ok, faults = Daily.validateConfig()
    if not ok then
        Daily.error('not started: fix the config faults above, then restart the resource')
        return
    end
    Framework.detect()
    Inventory.detect()
    Payout.indexRewards()
    if not Storage.init() then return end
    local itemsOk = Payout.checkItems()
    local stuck = Progress.markReservedUncertain()
    Framework.listen(function(src)
        if Daily.started then Progress.attach(src) end
    end, function(src)
        Progress.detach(src)
    end)
    Audit.registerCommands()
    registerCodeCommand()
    Daily.started = true
    local storage = Storage.name == 'oxmysql' and ('oxmysql schema %d'):format(Storage.schema) or 'server KVP'
    local unlock = Config.Playtime.minutesToUnlock > 0 and ('%d min to unlock'):format(Config.Playtime.minutesToUnlock) or 'no playtime needed'
    Daily.log('^2ready^7: framework %s, inventory %s, storage %s, %s, %d bonus track(s), %s, reset %02d:00 UTC%+g, config %s',
        Framework.name, Inventory.name, storage, describeCycle(), #Daily.trackOrder, unlock,
        Config.Day.resetHour, Config.Day.utcOffsetHours,
        faults == 0 and (itemsOk and 'clean' or 'clean, items missing') or ('%d fault(s)'):format(faults))
    if Framework.name ~= 'qbox' and Framework.name ~= 'standalone' then
        Daily.warn('the %s bridge is included but untested; report anything odd', Framework.name)
    end
    if stuck > 0 then Daily.warn('%d claim(s) were mid-payout at the last stop; they are marked uncertain', stuck) end
    local sold = {}
    for _, id in ipairs(Daily.trackOrder) do
        local track = Daily.tracks[id]
        if track.sell then sold[#sold + 1] = ('%s (%s)'):format(id, track.sell.url and 'offer shown' or 'no sell.url, offer hidden') end
    end
    if #sold > 0 then Daily.log('sold track(s): %s', table.concat(sold, ', ')) end
    local held = Store.drain()
    if held > 0 then Daily.log('%d store command(s) that arrived early were applied', held) end
    local failed = Store.unapplied()
    if #failed > 0 then Daily.warn('%d store command(s) never applied; see /%s store', #failed, Config.AdminCommand) end
    for _, id in ipairs(GetPlayers()) do Progress.attach(tonumber(id), not greeted[tonumber(id)]) end
    Playtime.start()
    watchRollover()
end)

local function session(src)
    src = tonumber(src)
    return src and Progress.sessions[src] or nil
end

exports('getState', function(src)
    local s = session(src)
    return s and Progress.info(s) or nil
end)

exports('isReady', function(src)
    local s = session(src)
    return s ~= nil and s.data.pending ~= nil
end)

exports('hasTrack', function(src, trackId)
    local s = session(src)
    if not s then return false end
    for _, track in ipairs(Tracks.active(s.src, s.identity, s.grants)) do
        if track.id == trackId then return true end
    end
    return false
end)

exports('grantTrack', function(src, trackId, days)
    local s = session(src)
    if not s then return false, 'not_loaded' end
    local by = GetInvokingResource() or Daily.resource
    local ok, expires = Tracks.grant(s.identity, trackId, days, 'export:' .. by)
    if ok then
        Progress.refreshGrants(s.src)
        Audit.write('admin', { identity = by }, ('export granted %s to %s'):format(trackId, s.identity))
    end
    return ok, expires
end)

exports('revokeTrack', function(src, trackId)
    local s = session(src)
    if not s then return false, 'not_loaded' end
    local ok = Tracks.revoke(s.identity, trackId)
    if ok then
        Progress.refreshGrants(s.src)
        Audit.write('admin', { identity = GetInvokingResource() or Daily.resource }, ('export revoked %s from %s'):format(trackId, s.identity))
    end
    return ok
end)

exports('grantAccount', function(account, trackId, days, order)
    if not Daily.started then return false, 'not_started' end
    local by = 'export:' .. (GetInvokingResource() or Daily.resource)
    local ok, result = Store.grant(account, trackId, days, order, 'store', by)
    if not ok then return false, result end
    return true, result.ref
end)

exports('removeOrder', function(order, reason)
    if not Daily.started then return false, 'not_started' end
    local ok, result = Store.remove(order, reason, 'export:' .. (GetInvokingResource() or Daily.resource))
    if not ok then return false, result end
    return true
end)

exports('addMinutes', function(src, minutes)
    local s = session(src)
    minutes = math.floor(tonumber(minutes) or 0)
    if not s or minutes <= 0 then return false end
    return Progress.addMinutes(s, math.min(minutes, 1440))
end)

exports('registerReward', function(name, fn)
    return Payout.register(name, fn)
end)
