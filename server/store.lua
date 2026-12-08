Store = {}

local ACCOUNT_KINDS = { 'fivem', 'license', 'license2', 'discord', 'steam' }
local KNOWN_KIND = {}
for _, kind in ipairs(ACCOUNT_KINDS) do KNOWN_KIND[kind] = true end

local END_STATES = { refund = 'refunded', refunded = 'refunded', chargeback = 'chargeback', expired = 'expired', expiry = 'expired' }
local MAX_DAYS = 3650
local BURST_SECONDS = 600
local VOID = '*'

local function setting(key, fallback)
    local store = type(Config.Store) == 'table' and Config.Store or {}
    local value = store[key]
    if type(value) == 'string' and value:match('^[%w_%-]+$') then return value end
    return fallback
end

local GRANT = setting('grantCommand', 'dailygrant')
local REMOVE = setting('removeCommand', 'dailyremove')

local busy = false
local writes = 0

function Store.stamp()
    return busy and -1 or writes
end

local function exclusive(fn)
    local waited = 0
    while busy do
        Wait(50)
        waited = waited + 50
        if waited >= 10000 then return false, 'error' end
    end
    busy = true
    local results = table.pack(pcall(fn))
    writes = writes + 1
    busy = false
    if not results[1] then
        Daily.error('store change failed: %s', tostring(results[2]))
        return false, 'error'
    end
    return table.unpack(results, 2, results.n)
end

function Store.accounts(src)
    local list, set = {}, {}
    for _, kind in ipairs(ACCOUNT_KINDS) do
        local value = GetPlayerIdentifierByType(tostring(src), kind)
        if type(value) == 'string' and value ~= '' then
            value = value:lower()
            if not set[value] then
                set[value] = true
                list[#list + 1] = value
            end
        end
    end
    return list, set
end

function Store.account(raw)
    if type(raw) ~= 'string' then return nil, 'bad_account' end
    if raw:find('[{}]') then return nil, 'unfilled' end
    raw = raw:lower():gsub('%s', '')
    if raw:match('^%d+$') then
        if #raw > 20 then return nil, 'bad_account' end
        return 'fivem:' .. raw
    end
    local kind, value = raw:match('^(%a+%d?):([%w]+)$')
    if not kind or #value > 64 then return nil, 'bad_account' end
    if kind == 'sid' then
        local src = value:match('^%d+$') and #value <= 6 and tonumber(value) or nil
        if not src or not GetPlayerName(src) then return nil, 'not_online' end
        local found = GetPlayerIdentifierByType(tostring(src), 'fivem') or GetPlayerIdentifierByType(tostring(src), 'license')
        if type(found) ~= 'string' or found == '' then return nil, 'bad_account' end
        return found:lower()
    end
    if not KNOWN_KIND[kind] then return nil, 'bad_account' end
    return kind .. ':' .. value
end

function Store.ref(raw)
    if raw == nil or raw == '' then return nil end
    if type(raw) ~= 'string' then return nil, 'bad_order' end
    if raw:find('[{}]') then return nil, 'unfilled' end
    if #raw > 64 or not raw:match('^[%w%-_:%.]+$') then return nil, 'bad_order' end
    return raw
end

local function autoRef()
    return ('auto:%d:%06d'):format(Daily.now(), math.random(0, 999999))
end

function Store.sold(track)
    return track ~= nil and track.sell ~= nil
end

function Store.offered(track)
    return track ~= nil and track.sell ~= nil and track.sell.url ~= nil
end

function Store.standing(orders, now)
    now = now or Daily.now()
    table.sort(orders, function(a, b)
        if a.created_at ~= b.created_at then return a.created_at < b.created_at end
        return tostring(a.ref) < tostring(b.ref)
    end)
    local state = {}
    for _, order in ipairs(orders) do
        if order.state == 'active' and Daily.tracks[order.track] then
            local entry = state[order.track]
            if not entry then
                entry = { cursor = 0, span = 0, permanent = false }
                state[order.track] = entry
            end
            if order.days == 0 then
                entry.permanent = true
                entry.permanentKind = order.kind
            else
                local floating = order.kind == 'store' and tostring(order.ref):sub(1, 5) == 'auto:'
                local start = floating and order.created_at or math.max(entry.cursor, order.created_at)
                local finish = start + order.days * 86400
                if start > entry.cursor then entry.span = 0 end
                if finish > entry.cursor then
                    entry.span = entry.span + math.ceil((finish - math.max(entry.cursor, start)) / 86400)
                    entry.cursor = finish
                end
                if start <= now and now < finish then entry.kind = order.kind end
                if order.kind ~= 'trial' and finish > now then entry.paid = order.kind end
            end
        end
    end
    local out = {}
    for track, entry in pairs(state) do
        if entry.permanent then
            out[track] = { expires = 0, source = 'store', kind = entry.permanentKind or 'store' }
        elseif entry.cursor > now then
            out[track] = { expires = entry.cursor, source = 'store', kind = entry.paid or entry.kind or 'store', span = entry.span }
        end
    end
    return out
end

function Store.load(identity, accounts)
    local grants = Storage.tracks(identity) or {}
    if not accounts or #accounts == 0 then return grants, true end
    local orders = Storage.ordersFor(accounts)
    if not orders then return grants, false end
    local now = Daily.now()
    local unseen = false
    for _, order in ipairs(orders) do unseen = unseen or (order.seen_at or 0) == 0 end
    if unseen then Storage.markSeen(accounts) end
    for track, standing in pairs(Store.standing(orders, now)) do
        local existing = grants[track]
        local keep = Tracks.grantValid(existing, now)
            and ((existing.expires or 0) == 0 or (standing.expires ~= 0 and existing.expires >= standing.expires))
        if not keep then grants[track] = standing end
    end
    return grants, true
end

local function daysLeft(expires, now)
    local remaining = expires - now
    if remaining < 86400 then return 0 end
    return math.ceil(remaining / 86400)
end

local function holds(session, trackId)
    for _, track in ipairs(Tracks.active(session.src, session.identity, session.grants)) do
        if track.id == trackId then return true end
    end
    return false
end

Store.holds = holds

local function unlockedPayload(session, track, kind)
    local grant = session.grants and session.grants[track.id]
    local expires = grant and grant.expires or 0
    return {
        track = track.id, label = track.label, color = track.color, trial = kind == 'trial',
        days = expires > 0 and math.max(1, math.ceil((expires - Daily.now()) / 86400))
            or (kind == 'trial' and track.sell and track.sell.trialDays or 0),
    }
end

local function announce(session, track, kind)
    if GetPlayerName(session.src) then
        TriggerClientEvent('cortex-daily:unlocked', session.src, unlockedPayload(session, track, kind))
    end
    TriggerEvent('cortex-daily:trackUnlocked', session.src, track.id, kind)
end

function Store.refresh(account, trackId, kind)
    local track = Daily.tracks[trackId]
    for _, session in ipairs(Progress.list()) do
        if session.accountSet and session.accountSet[account] then
            local had = holds(session, trackId)
            Progress.refreshGrants(session.src)
            local has = holds(session, trackId)
            if kind and has and track then
                announce(session, track, kind)
            elseif had and not has and track and GetPlayerName(session.src) then
                TriggerClientEvent('cortex-lib:notify', session.src, {
                    sender = 'cortex-daily', type = 'inform', description = L('track_revoked', { track = track.label }),
                })
            end
        end
    end
end

function Store.grant(rawAccount, trackId, days, rawRef, kind, by)
    local account, why = Store.account(rawAccount)
    if not account then return false, why end
    local track = Daily.tracks[trackId or '']
    if not track then return false, 'unknown_track' end
    if not Store.sold(track) then return false, 'not_sold' end
    days = tonumber(days)
    if not days or days < 0 or days > MAX_DAYS or days ~= math.floor(days) then return false, 'bad_days' end
    days = math.floor(days)
    local ref, refWhy = Store.ref(rawRef)
    if refWhy then return false, refWhy end
    if ref and (ref:lower():match('^auto:') or ref:lower():match('^trial:')) then return false, 'bad_order' end
    kind = kind or 'store'
    return exclusive(function()
        if not ref and kind == 'store' then
            local recent = Storage.recentOrder(account, track.id, days, Daily.now() - BURST_SECONDS)
            if recent == nil then return false, 'error' end
            if recent then return false, 'repeat' end
        end
        local order = {
            ref = ref or autoRef(), track = track.id, account = account, days = days,
            kind = kind, state = 'active', created_at = Daily.now(),
        }
        local ok, reason = Storage.addOrder(order)
        if not ok then return false, reason end
        Audit.write('store', { identity = by or 'console' }, ('order %s gave %s to %s for %s'):format(
            order.ref, track.id, account, days > 0 and (days .. ' days') or 'good'))
        Store.refresh(account, track.id, kind)
        return true, order
    end)
end

function Store.remove(rawRef, reason, by)
    local ref, why = Store.ref(rawRef)
    if not ref then return false, why or 'bad_order' end
    local state = END_STATES[tostring(reason or ''):lower()] or 'removed'
    return exclusive(function()
        local ended, known = Storage.endOrders(ref, state)
        if not ended then return false, 'error' end
        if #ended == 0 then
            if known then return false, 'already' end
            if not Storage.voidOrder(ref, state) then return false, 'error' end
            Audit.write('store', { identity = by or 'console' }, ('order %s is %s before it arrived; it will be refused'):format(ref, state))
            return true, {}, true
        end
        for _, order in ipairs(ended) do
            Audit.write('store', { identity = by or 'console' }, ('order %s %s: %s taken from %s'):format(ref, state, order.track, order.account))
            Store.refresh(order.account, order.track, nil)
        end
        return true, ended, false
    end)
end

function Store.removeAccount(rawAccount, trackId, reason, by)
    local track = Daily.tracks[trackId or '']
    if not track then return false, 'unknown_track' end
    local account, why = Store.account(rawAccount)
    if not account then return false, why end
    local state = END_STATES[tostring(reason or ''):lower()] or 'removed'
    return exclusive(function()
        local ended = Storage.endAccount(account, track.id, state)
        if not ended then return false, 'error' end
        if #ended == 0 then return false, 'nothing' end
        Audit.write('store', { identity = by or 'console' }, ('%s %s: %d order(s) of %s taken back'):format(account, state, #ended, track.id))
        Store.refresh(account, track.id, nil)
        return true, ended, false
    end)
end

function Store.move(rawRef, rawAccount, by)
    local ref, why = Store.ref(rawRef)
    if not ref then return false, why or 'bad_order' end
    local account, accountWhy = Store.account(rawAccount)
    if not account then return false, accountWhy end
    return exclusive(function()
        local before = Storage.moveOrder(ref, account)
        if not before then return false, 'error' end
        if #before == 0 then return false, 'unknown' end
        for _, order in ipairs(before) do
            Audit.write('store', { identity = by or 'console' }, ('order %s moved from %s to %s'):format(ref, order.account, account))
            Store.refresh(order.account, order.track, nil)
            Store.refresh(account, order.track, order.state == 'active' and order.kind or nil)
        end
        return true, before
    end)
end

function Store.startTrials(session)
    local license = GetPlayerIdentifierByType(tostring(session.src), 'license')
    if type(license) ~= 'string' or license == '' then return nil end
    license = license:lower()
    local account = session.accounts and session.accounts[1] or license
    local started
    for _, id in ipairs(Daily.trackOrder) do
        local track = Daily.tracks[id]
        if Store.offered(track) and track.sell.trialDays > 0 and not holds(session, id) then
            local ref = 'trial:' .. license
            if Storage.orderKnown(ref, id) == false then
                local order = {
                    ref = ref, track = id, account = account, days = track.sell.trialDays,
                    kind = 'trial', state = 'active', created_at = Daily.now(),
                }
                if Storage.addOrder(order) then
                    started = started or {}
                    started[#started + 1] = track
                    Audit.write('store', session, ('started a %d day trial of %s'):format(order.days, id), true)
                end
            end
        end
    end
    return started
end

function Store.afterAttach(session, trials)
    local fresh, notices = {}, {}
    for _, track in ipairs(trials or {}) do
        fresh[track.id] = true
        notices[#notices + 1] = { event = 'cortex-daily:unlocked', payload = unlockedPayload(session, track, 'trial') }
        TriggerEvent('cortex-daily:trackUnlocked', session.src, track.id, 'trial')
    end
    local now = Daily.now()
    local window = Config.Store.remindDays * 86400
    for _, id in ipairs(Daily.trackOrder) do
        local track, grant = Daily.tracks[id], session.grants[id]
        if window > 0 and Store.offered(track) and not fresh[id] and grant and grant.source == 'store'
            and (grant.expires or 0) > now and grant.expires - now <= window then
            notices[#notices + 1] = { event = 'cortex-daily:ending', payload = {
                label = track.label, trial = grant.kind == 'trial', days = daysLeft(grant.expires, now),
            } }
        end
    end
    session.notices = #notices > 0 and notices or nil
    if session.listening then Store.deliver(session) end
end

function Store.deliver(session)
    session.listening = true
    local notices = session.notices
    if not notices or not GetPlayerName(session.src) then return end
    session.notices = nil
    for _, notice in ipairs(notices) do TriggerClientEvent(notice.event, session.src, notice.payload) end
end

function Store.reach(track, bonus, step, grant)
    local from = track.backfill and ((bonus or 0) + 1) or step
    local cap = track.sell and track.sell.catchUpDays or nil
    if grant and grant.source == 'store' and (grant.span or 0) > 0 then cap = math.min(cap or grant.span, grant.span) end
    if grant and grant.source == 'store' and grant.kind == 'trial' then cap = 1 end
    if cap then from = math.max(from, step - math.max(cap, 1) + 1) end
    return math.max(1, from)
end

function Store.lockedTracks(active)
    local list = {}
    if not Config.Store.showLocked then return list end
    local has = {}
    for _, track in ipairs(active) do has[track.id] = true end
    for _, id in ipairs(Daily.trackOrder) do
        local track = Daily.tracks[id]
        if Store.offered(track) and not has[id] then list[#list + 1] = track end
    end
    return list
end

function Store.offers(session, hero, length, active)
    local list = {}
    if not Config.Store.showLocked then return list end
    local has = {}
    for _, track in ipairs(active) do has[track.id] = true end
    local now = Daily.now()
    for _, id in ipairs(Daily.trackOrder) do
        local track = Daily.tracks[id]
        if Store.offered(track) and #list < 2 then
            local offer = {
                track = id, label = track.label, color = track.color, icon = track.icon, url = track.sell.url,
                locked = not has[id], holding = 0, ahead = 0, left = -1, trial = false, renew = false,
            }
            if offer.locked then
                for step = Store.reach(track, session.data.bonus[id], hero, nil), hero do
                    if track.days[step] then offer.holding = offer.holding + 1 end
                end
                for step = hero + 1, length do
                    if track.days[step] then offer.ahead = offer.ahead + 1 end
                end
            else
                local grant = session.grants[id]
                if grant and grant.source == 'store' and Tracks.grantValid(grant, now) and (grant.expires or 0) > 0 then
                    offer.left = daysLeft(grant.expires, now)
                    offer.trial = grant.kind == 'trial'
                    offer.renew = grant.expires - now <= Config.Store.remindDays * 86400
                end
            end
            list[#list + 1] = offer
        end
    end
    return list
end

function Store.missed(step, milestone, active)
    if not Config.Store.nudge or not milestone then return nil end
    for _, track in ipairs(Store.lockedTracks(active)) do
        if track.featured[step] and track.days[step] then
            local label = Payout.describe(track.days[step])
            return { track = track.label, reward = label }
        end
    end
    return nil
end

local opened = {}

function Store.opened(src, trackId)
    local track = type(trackId) == 'string' and Daily.tracks[trackId] or nil
    if not Store.offered(track) then return end
    local now = GetGameTimer()
    if opened[src] and now - opened[src] < 30000 then return end
    opened[src] = now
    Storage.bump('opens:' .. track.id)
end

function Store.forget(src)
    opened[src] = nil
end

function Store.stats()
    local orders = Storage.allOrders() or {}
    local now = Daily.now()
    local groups, out, unseen = {}, {}, {}
    for _, id in ipairs(Daily.trackOrder) do
        if Store.sold(Daily.tracks[id]) then
            out[id] = {
                holders = 0, ending = 0, orders = 0, refunded = 0, chargeback = 0, expired = 0, removed = 0,
                trials = 0, converted = 0, opens = Storage.counter('opens:' .. id),
            }
        end
    end
    for _, order in ipairs(orders) do
        local stat = out[order.track]
        if stat then
            local key = order.account .. '|' .. order.track
            local group = groups[key]
            if not group then
                group = { track = order.track, list = {}, trial = false, bought = false }
                groups[key] = group
            end
            group.list[#group.list + 1] = order
            if order.kind == 'trial' then
                stat.trials = stat.trials + 1
                group.trial = true
            else
                stat.orders = stat.orders + 1
                if order.state == 'active' or order.state == 'expired' then group.bought = true end
                if stat[order.state] then stat[order.state] = stat[order.state] + 1 end
                if order.state == 'active' and (order.seen_at or 0) == 0 then unseen[#unseen + 1] = order end
            end
        end
    end
    for _, group in pairs(groups) do
        local stat = out[group.track]
        local standing = Store.standing(group.list, now)[group.track]
        if standing then
            stat.holders = stat.holders + 1
            if standing.expires > 0 and standing.expires - now <= 7 * 86400 then stat.ending = stat.ending + 1 end
        end
        if group.trial and group.bought then stat.converted = stat.converted + 1 end
    end
    return out, unseen
end

function Store.ordersOf(rawAccount)
    local account, why = Store.account(rawAccount)
    if not account then return nil, why end
    local list = Storage.accountOrders(account)
    if not list then return nil, 'error' end
    return list, account
end

local REASONS = {
    bad_account = 'the account must be a Cfx.re id (Tebex {id}) or fivem:, license:, license2:, discord: or steam: followed by the id',
    unfilled = 'Tebex left a {variable} unfilled; check the package command and turn off "require player to be online"',
    not_online = 'no player with that server id is online',
    unknown_track = 'no such track; after the account comes the track id, after an order id comes refund, chargeback or expired',
    not_sold = 'that track has no sell = { } block; add one so its rewards are checked against the Creator PLA',
    bad_days = ('days must be a whole number from 0 (for good) to %d'):format(MAX_DAYS),
    bad_order = 'the order id may only hold letters, digits, - _ : and . (64 at most)',
    duplicate = 'that order was already delivered; nothing changed',
    ['repeat'] = 'the same grant with no order id arrived twice within ten minutes; the second one was ignored',
    voided = 'that order was refunded before it arrived; nothing given',
    already = 'that order was already taken back; nothing changed',
    unknown = 'no order with that id',
    nothing = 'that account has no active order for the track',
    error = 'storage failed; check the lines above',
}

local QUIET = { duplicate = true, ['repeat'] = true, voided = true, already = true, nothing = true }

function Store.reason(code)
    return REASONS[code] or tostring(code)
end

local function nextKey(prefix)
    local n = (Storage.kv.get('seq:' .. prefix) or 0) + 1
    Storage.kv.set('seq:' .. prefix, n)
    return ('%s:%010d'):format(prefix, n)
end

local function held(prefix)
    local keys = Storage.kv.keys(prefix .. ':')
    table.sort(keys)
    local list = {}
    for _, key in ipairs(keys) do
        local entry = Storage.kv.get(key)
        if type(entry) == 'table' then
            entry.key = key
            list[#list + 1] = entry
        end
    end
    return list
end

function Store.unapplied()
    return held('fail'), held('inbox')
end

function Store.clearUnapplied()
    local failed = held('fail')
    for _, entry in ipairs(failed) do Storage.kv.delete(entry.key) end
    return #failed
end

local function apply(command, args, by)
    if command == 'grant' then
        if #args < 3 then return false, 'usage' end
        return Store.grant(args[1], args[2], args[3], args[4], 'store', by)
    end
    if #args < 1 then return false, 'usage' end
    local second = tostring(args[2] or ''):lower()
    local named = #args == 2 and second ~= 'removed' and not END_STATES[second]
    if #args >= 3 or named or Daily.tracks[args[2] or ''] then return Store.removeAccount(args[1], args[2], args[3], by) end
    return Store.remove(args[1], args[2], by)
end

local function report(command, args, ok, result, early)
    local name = command == 'grant' and GRANT or REMOVE
    local line = ('%s %s'):format(name, table.concat(args, ' '))
    if ok and command == 'grant' then
        Daily.log('%s: %s has %s%s (order %s)', name, result.account, result.track,
            result.days > 0 and (' for %d more days'):format(result.days) or ' for good', result.ref)
    elseif ok and early then
        Daily.log('%s: that order has not arrived yet; it will be refused when it does', line)
    elseif ok then
        Daily.log('%s: taken back (%d grant(s))', line, #result)
    elseif result == 'usage' then
        Daily.log(command == 'grant' and 'Usage: %s <account> <track> <days> [order]'
            or 'Usage: %s <order> [refund|chargeback|expired]  or  %s <account> <track> [refund|chargeback|expired]', name, name)
    elseif QUIET[result] then
        Daily.log('%s: %s', line, Store.reason(result))
    else
        Daily.error('%s: %s', line, Store.reason(result))
    end
end

local function run(command, args, by)
    local ok, result, early = apply(command, args, by)
    report(command, args, ok, result, early)
    if not ok and result ~= 'usage' and not QUIET[result] then
        Storage.kv.set(nextKey('fail'), { command = command, args = args, reason = result, at = Daily.now() })
        Daily.warn('kept as unapplied; fix the cause and run /%s order retry', Config.AdminCommand)
    end
    return ok, result
end

function Store.retry(by)
    local failed = held('fail')
    local applied = 0
    for _, entry in ipairs(failed) do
        Storage.kv.delete(entry.key)
        if run(entry.command, entry.args, by) then applied = applied + 1 end
    end
    return applied, #failed
end

function Store.drain()
    local waiting = held('inbox')
    for _, entry in ipairs(waiting) do
        Storage.kv.delete(entry.key)
        run(entry.command, entry.args, 'console')
    end
    return #waiting
end

local function receive(command)
    return function(src, args)
        if src ~= 0 then return end
        if not Daily.started then
            Storage.kv.set(nextKey('inbox'), { command = command, args = args, at = Daily.now() })
            Daily.warn('%s arrived before Daily was running; it is held and applies as soon as Daily starts',
                command == 'grant' and GRANT or REMOVE)
            return
        end
        run(command, args, 'console')
    end
end

RegisterCommand(GRANT, receive('grant'), true)
RegisterCommand(REMOVE, receive('remove'), true)
