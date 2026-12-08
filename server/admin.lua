Audit = {}

local WEBHOOK_KINDS = {
    admin = 0x9bbcd3, code = 0xab9cf2, store = 0xe6c07e, uncertain = 0xe6a06e, owed_failed = 0xe6a06e, unpayable = 0xe6a06e, claimed = 0x7fd1ae,
}
local queue, sending = {}, false

local function flush()
    if sending then return end
    sending = true
    CreateThread(function()
        while #queue > 0 do
            local body = table.remove(queue, 1)
            PerformHttpRequest(Config.Webhook, function() end, 'POST', body, { ['Content-Type'] = 'application/json' })
            Wait(1500)
        end
        sending = false
    end)
end

local function who(session)
    if not session then return 'console' end
    local name = session.src and GetPlayerName(session.src)
    if name then return ('%s [%d] %s'):format(name, session.src, session.identity or '?') end
    return session.identity or '?'
end

function Audit.write(kind, session, text, quiet)
    local line = ('%s: %s, %s'):format(kind, who(session), text)
    if not quiet then Daily.log('%s', line) end
    if Config.Webhook ~= '' and WEBHOOK_KINDS[kind] and (kind ~= 'claimed' or Config.WebhookClaims) then
        if #queue < 50 then
            queue[#queue + 1] = json.encode({
                username = 'Cortex Daily',
                embeds = { { title = kind, description = line:sub(1, 1800), color = WEBHOOK_KINDS[kind] } },
            })
            flush()
        end
    end
end

local function reply(src, lines)
    if type(lines) == 'string' then lines = { lines } end
    if src == 0 then
        for _, line in ipairs(lines) do Daily.log('%s', line) end
        return
    end
    TriggerClientEvent('cortex-daily:console', src, lines)
    TriggerClientEvent('cortex-lib:notify', src, {
        sender = 'cortex-daily', type = 'inform', title = Config.AdminCommand, description = lines[1],
    })
end

local function allowed(src)
    return src == 0 or IsPlayerAceAllowed(tostring(src), Config.AdminAce)
        or IsPlayerAceAllowed(tostring(src), 'command.' .. Config.AdminCommand)
end

local function actor(src)
    if src == 0 then return nil end
    return { src = src, identity = Framework.identity(src) or GetPlayerIdentifierByType(tostring(src), 'license') }
end

local function target(src, value)
    local id = tonumber(value)
    if not id or not GetPlayerName(id) then
        reply(src, ('No player with server id %s.'):format(tostring(value)))
        return nil
    end
    local session = Progress.sessions[id]
    if not session then
        reply(src, ('Player %d has no loaded character yet.'):format(id))
        return nil
    end
    return session
end

local function dateOf(stamp)
    if not stamp or stamp == 0 then return 'never' end
    return os.date('!%Y-%m-%d %H:%M UTC', stamp)
end

local USAGE = {
    'info <id>', 'minutes <id> <n>', 'ready <id>', 'day <id> <step>', 'reset <id>',
    'grant <id> <track> [days]', 'revoke <id> <track>',
    'code create <track> [days] [uses] [validDays] [CODE]', 'code list', 'code delete <CODE>',
    'store', 'order grant <account> <track> <days> [order]', 'order remove <order>', 'order move <order> <account>',
    'order list <account>', 'order retry', 'order clear',
}

local commands = {}

function commands.info(src, args)
    local session = target(src, args[1])
    if not session then return end
    local info = Progress.info(session)
    reply(src, {
        ('%s: step %d, streak %d (best %d), %d claimed, %d loops'):format(info.identity, info.step, info.streak, info.best, info.total, info.cycles),
        ('status %s, %d/%d min today, owed lines %d, cycle %s'):format(info.status, info.minutes, info.required, info.owed or 0, info.cycle),
        ('pending %s, last earned %s, last claimed %s'):format(
            info.pending and ('%s, step %d'):format(Clock.date(info.pending.day), info.pending.step) or 'none',
            info.lastEarned > 0 and Clock.date(info.lastEarned) or 'never',
            info.lastClaimed > 0 and Clock.date(info.lastClaimed) or 'never'),
        ('tracks: %s'):format(#info.tracks > 0 and table.concat(info.tracks, ', ') or 'free only'),
    })
end

function commands.minutes(src, args)
    local session = target(src, args[1])
    local minutes = math.floor(tonumber(args[2]) or -1)
    if not session then return end
    if minutes < 0 or minutes > 1440 then return reply(src, 'Usage: minutes <id> <0-1440>') end
    local edited, why = Progress.edit(session.src, function(s)
        s.data.minutes = minutes
        s.data.minutesDay = Clock.today()
        return true
    end)
    if not edited then return reply(src, why == 'not_loaded' and ('%s is no longer loaded.'):format(session.identity) or ('%s is busy; try again in a moment.'):format(session.identity)) end
    Progress.tryEarn(session)
    Audit.write('admin', actor(src), ('set minutes of %s to %d'):format(session.identity, minutes))
    reply(src, ('%s now has %d minutes today.'):format(session.identity, minutes))
end

function commands.ready(src, args)
    local session = target(src, args[1])
    if not session then return end
    if not Progress.canEarn(session.data, Clock.today()) then
        return reply(src, ('%s already earned today, or the cycle is not running.'):format(session.identity))
    end
    local edited, why = Progress.edit(session.src, function(s)
        s.data.minutes = math.max(s.data.minutes, Config.Playtime.minutesToUnlock)
        s.data.minutesDay = Clock.today()
        return true
    end)
    if not edited then return reply(src, why == 'not_loaded' and ('%s is no longer loaded.'):format(session.identity) or ('%s is busy; try again in a moment.'):format(session.identity)) end
    local earned = Progress.tryEarn(session)
    Audit.write('admin', actor(src), ('made today ready for %s'):format(session.identity))
    reply(src, earned and ('Today is ready for %s.'):format(session.identity) or 'Could not make it ready; check the console.')
end

function commands.day(src, args)
    local session = target(src, args[1])
    local step = math.floor(tonumber(args[2]) or 0)
    if not session then return end
    local length = #Clock.cycle(Clock.today()).days
    if step < 1 or step > length then return reply(src, ('Usage: day <id> <1-%d>'):format(length)) end
    local edited, why = Progress.edit(session.src, function(s)
        s.data.step = step
        if s.data.pending then s.data.pending.step, s.data.pending.rolls = step, nil end
        for _, id in ipairs(Daily.trackOrder) do s.data.bonus[id] = step - 1 end
        return true
    end)
    if not edited then return reply(src, why == 'not_loaded' and ('%s is no longer loaded.'):format(session.identity) or ('%s is busy; try again in a moment.'):format(session.identity)) end
    Audit.write('admin', actor(src), ('set day of %s to %d'):format(session.identity, step))
    reply(src, ('%s is on day %d.'):format(session.identity, step))
end

function commands.reset(src, args)
    local session = target(src, args[1])
    if not session then return end
    local edited, why = Progress.reset(session.src)
    if not edited then return reply(src, why == 'not_loaded' and ('%s is no longer loaded.'):format(session.identity) or ('%s is busy; try again in a moment.'):format(session.identity)) end
    Audit.write('admin', actor(src), ('reset %s'):format(session.identity))
    reply(src, ('%s starts again from day 1.'):format(session.identity))
end

function commands.grant(src, args)
    local session = target(src, args[1])
    if not session then return end
    local track = Daily.tracks[args[2] or '']
    if not track then return reply(src, ('Unknown track. Tracks: %s'):format(table.concat(Daily.trackOrder, ', '))) end
    local days = math.floor(tonumber(args[3]) or 0)
    local ok, expires = Tracks.grant(session.identity, track.id, days, src == 0 and 'console' or ('staff:' .. src))
    if not ok then return reply(src, 'Could not save the grant; check the console.') end
    Progress.refreshGrants(session.src)
    Audit.write('admin', actor(src), ('granted %s to %s until %s'):format(track.id, session.identity, dateOf(expires)))
    reply(src, ('%s has %s until %s.'):format(session.identity, track.label, dateOf(expires)))
end

function commands.revoke(src, args)
    local session = target(src, args[1])
    if not session then return end
    local track = Daily.tracks[args[2] or '']
    if not track then return reply(src, ('Unknown track. Tracks: %s'):format(table.concat(Daily.trackOrder, ', '))) end
    Tracks.revoke(session.identity, track.id)
    Progress.refreshGrants(session.src)
    Audit.write('admin', actor(src), ('revoked %s from %s'):format(track.id, session.identity))
    reply(src, ('%s no longer has a %s grant (ACE and job unlocks still apply).'):format(session.identity, track.label))
end

function commands.code(src, args)
    local action = args[1]
    if action == 'create' then
        local trackId = args[2] or ''
        if not Daily.tracks[trackId] then return reply(src, ('Unknown track. Tracks: %s'):format(table.concat(Daily.trackOrder, ', '))) end
        if not Daily.tracks[trackId].unlock.codes then return reply(src, ('%s does not take codes; set unlock.codes = true.'):format(trackId)) end
        local ok, record = Tracks.createCode(trackId, args[3], args[4] or 1, args[5], src == 0 and 'console' or ('staff:' .. src), args[6])
        if not ok then return reply(src, ('Could not create the code (%s).'):format(tostring(record))) end
        Audit.write('admin', actor(src), ('created code %s for %s'):format(record.code, trackId))
        return reply(src, ('Code %s: %s for %s, %s use(s), valid until %s.'):format(record.code, trackId,
            record.days > 0 and (record.days .. ' days') or 'good', record.maxUses > 0 and record.maxUses or 'unlimited', dateOf(record.expires)))
    elseif action == 'list' then
        local lines = {}
        for _, record in ipairs(Storage.listCodes()) do
            lines[#lines + 1] = ('%s  %s  %s days  %d/%s uses  until %s'):format(record.code, record.track, record.days,
                record.uses or 0, (record.maxUses or 0) > 0 and record.maxUses or 'inf', dateOf(record.expires))
        end
        if #lines == 0 then lines[1] = 'No codes yet.' end
        return reply(src, lines)
    elseif action == 'delete' then
        local code = Tracks.normaliseCode(args[2])
        if not code or not Storage.deleteCode(code) then return reply(src, 'No such code.') end
        Audit.write('admin', actor(src), ('deleted code %s'):format(code))
        return reply(src, ('Deleted %s.'):format(code))
    end
    reply(src, 'Usage: code create <track> [days] [uses] [validDays] [CODE] | code list | code delete <CODE>')
end

local function percent(part, whole)
    if whole <= 0 then return '0%' end
    return ('%d%%'):format(math.floor(part / whole * 100 + 0.5))
end

function commands.store(src)
    local stats, unseen = Store.stats()
    local lines = {}
    for _, id in ipairs(Daily.trackOrder) do
        local stat, track = stats[id], Daily.tracks[id]
        if stat then
            lines[#lines + 1] = ('%s: %d holding now, %d ending within 7 days, store %s'):format(
                track.label, stat.holders, stat.ending, track.sell.url and 'linked' or 'not linked (set sell.url to show the offer)')
            lines[#lines + 1] = ('  orders %d (refunded %d, charged back %d, expired %d, removed %d), store opened %d time(s)'):format(
                stat.orders, stat.refunded, stat.chargeback, stat.expired, stat.removed, stat.opens)
            if track.sell.trialDays > 0 or stat.trials > 0 then
                lines[#lines + 1] = ('  trials %d, bought after a trial %d (%s)'):format(stat.trials, stat.converted, percent(stat.converted, stat.trials))
            end
        end
    end
    if #lines == 0 then lines[1] = 'No track is sold. Add sell = { url = "https://..." } to a track in config/rewards.lua.' end
    if #unseen > 0 then
        lines[#lines + 1] = ('%d paid order(s) belong to an account that has not joined since:'):format(#unseen)
        for index = 1, math.min(#unseen, 8) do
            local order = unseen[index]
            lines[#lines + 1] = ('  %s  %s  %s  %s'):format(order.ref, order.track, order.account, dateOf(order.created_at))
        end
        lines[#lines + 1] = ('  wrong account? /%s order move <order> <account>'):format(Config.AdminCommand)
    end
    local failed, waiting = Store.unapplied()
    if #failed > 0 or #waiting > 0 then
        lines[#lines + 1] = ('%d store command(s) did not apply, %d waiting for start:'):format(#failed, #waiting)
        for index = 1, math.min(#failed, 8) do
            local entry = failed[index]
            lines[#lines + 1] = ('  %s %s: %s'):format(entry.command, table.concat(entry.args or {}, ' '), Store.reason(entry.reason))
        end
        lines[#lines + 1] = ('  fix the cause, then /%s order retry (or order clear)'):format(Config.AdminCommand)
    end
    reply(src, lines)
end

function commands.order(src, args)
    local action = args[1]
    local by = src == 0 and 'console' or ('staff:' .. src)
    if action == 'grant' then
        if not args[4] then return reply(src, 'Usage: order grant <account> <track> <days> [order]') end
        local ok, result = Store.grant(args[2], args[3], args[4], args[5], 'staff', by)
        if not ok then return reply(src, ('Not granted: %s.'):format(Store.reason(result))) end
        return reply(src, ('%s has %s%s (order %s).'):format(result.account, result.track,
            result.days > 0 and (' for %d more days'):format(result.days) or ' for good', result.ref))
    elseif action == 'remove' then
        if not args[2] then return reply(src, 'Usage: order remove <order> [refund|chargeback|expired]') end
        local ok, result, early = Store.remove(args[2], args[3], by)
        if not ok then return reply(src, ('Not removed: %s.'):format(Store.reason(result))) end
        return reply(src, early and 'That order has not arrived yet; it will be refused when it does.'
            or ('Order %s taken back (%d grant(s)).'):format(args[2], #result))
    elseif action == 'move' then
        if not args[3] then return reply(src, 'Usage: order move <order> <account>') end
        local ok, result = Store.move(args[2], args[3], by)
        if not ok then return reply(src, ('Not moved: %s.'):format(Store.reason(result))) end
        return reply(src, ('Order %s now belongs to %s.'):format(args[2], args[3]))
    elseif action == 'list' then
        if not args[2] then return reply(src, 'Usage: order list <account>') end
        local list, account = Store.ordersOf(args[2])
        if not list then return reply(src, ('Not listed: %s.'):format(Store.reason(account))) end
        local lines = { ('%s: %s order(s), newest first'):format(account, #list >= 50 and '50 or more' or tostring(#list)) }
        for index = 1, math.min(#list, 12) do
            local order = list[index]
            lines[#lines + 1] = ('  %s  %s  %s  %s  %s  %s'):format(order.ref, order.track, order.days > 0 and (order.days .. ' days') or 'for good',
                order.kind, order.state, dateOf(order.created_at))
        end
        return reply(src, lines)
    elseif action == 'retry' then
        local applied, total = Store.retry(by)
        return reply(src, ('%d of %d unapplied store command(s) went through.'):format(applied, total))
    elseif action == 'clear' then
        return reply(src, ('Dropped %d unapplied store command(s).'):format(Store.clearUnapplied()))
    end
    reply(src, 'Usage: order grant | remove | move | list | retry | clear')
end

function Audit.registerCommands()
    RegisterCommand(Config.AdminCommand, function(src, args)
        if not allowed(src) then return end
        local name = table.remove(args, 1)
        local fn = name and commands[name:lower()]
        if not fn then
            local lines = { ('/%s commands:'):format(Config.AdminCommand) }
            for _, usage in ipairs(USAGE) do lines[#lines + 1] = '  ' .. usage end
            return reply(src, lines)
        end
        if not Storage.ready then return reply(src, 'Storage is not ready; check the startup log.') end
        local ok, err = pcall(fn, src, args)
        if not ok then
            Daily.error('%s %s failed: %s', Config.AdminCommand, name, tostring(err))
            reply(src, 'That command failed; check the server console.')
        end
    end, false)
end
