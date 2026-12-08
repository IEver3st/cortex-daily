Progress = { sessions = {}, byIdentity = {} }

local Sessions = Progress.sessions
local OWED_ATTEMPTS = 5

local function lockKey(identity)
    return 'id:' .. identity
end

function Progress.daysFor(key)
    if type(key) == 'string' and key:sub(1, 2) == 's:' then
        local id = key:sub(3)
        for _, season in ipairs(Daily.seasons) do
            if season.id == id then return season.days, season.name end
        end
    end
    return Daily.days, ''
end

local function fresh(today)
    return {
        v = 1, step = 1, streak = 0, best = 0, total = 0, cycles = 0,
        lastEarned = 0, lastClaimed = 0, pending = nil,
        minutes = 0, minutesDay = today, cycle = Clock.cycle(today).key, bonus = {},
    }
end

local function clean(data, today)
    if type(data) ~= 'table' then return fresh(today) end
    local out = fresh(today)
    for _, key in ipairs({ 'step', 'streak', 'best', 'total', 'cycles', 'lastEarned', 'lastClaimed', 'minutes', 'minutesDay' }) do
        if tonumber(data[key]) then out[key] = math.floor(tonumber(data[key])) end
    end
    if type(data.cycle) == 'string' then out.cycle = data.cycle end
    if type(data.bonus) == 'table' then
        for id, step in pairs(data.bonus) do
            if type(id) == 'string' and tonumber(step) then out.bonus[id] = math.floor(tonumber(step)) end
        end
    end
    local pending = data.pending
    if type(pending) == 'table' and tonumber(pending.day) and tonumber(pending.step) and type(pending.cycle) == 'string' then
        out.pending = { day = math.floor(tonumber(pending.day)), step = math.floor(tonumber(pending.step)), cycle = pending.cycle }
        if type(pending.rolls) == 'table' then
            out.pending.rolls = {}
            for key, index in pairs(pending.rolls) do
                if type(key) == 'string' and tonumber(index) then out.pending.rolls[key] = math.floor(tonumber(index)) end
            end
        end
    end
    out.step = math.max(1, out.step)
    return out
end

function Progress.project(data, today)
    local step, streak = data.step, data.streak
    if data.lastEarned > 0 then
        local missed = today - data.lastEarned - 1
        if missed > Config.Streak.graceDays then
            streak = 0
            local policy = Config.Streak.onMiss
            if policy == 'reset' then
                step = 1
            elseif policy == 'back' then
                step = math.max(1, step - (missed - Config.Streak.graceDays))
            end
        end
    end
    return step, streak + 1
end

local function sync(data, today)
    local cycle = Clock.cycle(today)
    if data.cycle ~= cycle.key then
        local wasLoop, isLoop = data.cycle:match('^loop:') ~= nil, cycle.key:match('^loop:') ~= nil
        if wasLoop and isLoop then
            data.step = ((data.step - 1) % #cycle.days) + 1
        else
            data.step = 1
            data.bonus = {}
        end
        data.cycle = cycle.key
    end
    if data.minutesDay ~= today then
        data.minutes = 0
        data.minutesDay = today
    end
    return cycle
end

function Progress.canEarn(data, today)
    if data.pending and data.pending.day == today then return false end
    if data.lastEarned >= today then return false end
    local cycle = Clock.cycle(today)
    if cycle.waiting or cycle.ended then return false end
    return data.step <= #cycle.days
end

local function send(src, event, ...)
    if GetPlayerName(src) then TriggerClientEvent(event, src, ...) end
end

local faceCache = {}

local function dayFaces(key, days)
    local cached = faceCache[key]
    if cached and cached.days == days then return cached.faces end
    local faces = {}
    for step, day in ipairs(days) do
        local face = Payout.dayFace(day)
        face.milestone = day.milestone
        faces[step] = face
    end
    faceCache[key] = { days = days, faces = faces }
    return faces
end

local bonusCache = {}

local function bonusFace(track, step, locked)
    local reward = track.days[step]
    if not reward then return nil end
    local key = track.id .. ':' .. step .. (locked and ':locked' or '')
    local cached = bonusCache[key]
    if cached and cached.reward == reward then return cached.face end
    local _, icon, summary = Payout.describe(reward)
    local face = {
        track = track.id, label = track.label, color = track.color, icon = track.icon or icon, summary = summary,
        locked = locked or nil,
    }
    bonusCache[key] = { reward = reward, face = face }
    return face
end

function Progress.view(session)
    local data, today = session.data, Clock.today()
    local cycle = Clock.cycle(today)
    local days = cycle.days
    local length = #days
    local status, hero, nextIn = 'earning', data.step, 0
    if data.pending then
        status, hero = 'ready', data.pending.step
    elseif cycle.waiting then
        status, hero = 'idle', 1
        nextIn = cycle.upcoming and ((cycle.upcoming.startDay - today - 1) * 86400 + Clock.secondsToReset()) or 0
    elseif cycle.ended or data.step > length then
        status, hero = 'idle', length
    elseif data.lastEarned >= today then
        status, nextIn = 'claimed', Clock.secondsToReset()
    else
        hero = Progress.project(data, today)
    end
    hero = math.max(1, math.min(length, hero))
    local faces = dayFaces(cycle.key, days)
    local active = Tracks.active(session.src, session.identity, session.grants)
    local allClaimed = status == 'idle' and not cycle.waiting
    local locked = Store.lockedTracks(active)
    local offers = Store.offers(session, hero, length, active)
    if status == 'idle' then
        for _, offer in ipairs(offers) do offer.holding, offer.ahead = 0, 0 end
    end
    local list = {}
    for step = 1, length do
        local face = faces[step]
        local bonus = {}
        for _, track in ipairs(active) do
            local b = bonusFace(track, step)
            if b then bonus[#bonus + 1] = b end
        end
        for _, track in ipairs(locked) do
            local b = track.featured[step] and bonusFace(track, step, true) or nil
            if b then bonus[#bonus + 1] = b end
        end
        list[step] = {
            step = step, label = face.label, icon = face.icon, summary = face.summary,
            item = face.item, art = face.art,
            milestone = face.milestone, mystery = face.mystery,
            claimed = allClaimed or step < hero, bonus = bonus,
        }
    end
    return {
        days = list, hero = hero, status = status,
        minutesPlayed = data.minutes, minutesRequired = Config.Playtime.minutesToUnlock,
        nextIn = nextIn, streak = data.streak, season = Config.Cycle.mode == 'season' and cycle.name or '',
        owed = session.owed or 0, offers = offers,
    }
end

function Progress.push(session)
    send(session.src, 'cortex-daily:state', Progress.view(session))
end

local function aggregate(lines)
    local result = 'paid'
    for _, line in ipairs(lines) do
        if line.status == 'uncertain' or line.status == 'reserved' then return 'uncertain' end
        if line.status == 'owed' then result = 'owed' end
        if (line.status == 'unpayable' or line.status == 'failed') and result == 'paid' then result = 'partial' end
    end
    return result
end

local function stillHere(session)
    return Sessions[session.src] == session and Framework.identity(session.src) == session.identity
end

local function payLines(session, day, lines)
    for _, line in ipairs(lines) do
        if line.status == 'reserved' or line.status == 'owed' then
            if not stillHere(session) then
                line.status, line.detail = 'owed', 'offline'
            else
                local status, detail = Payout.pay(session.src, session.identity, day, line)
                if status == 'owed' and line.attempts >= OWED_ATTEMPTS then
                    line.status = 'failed'
                    Audit.write('owed_failed', session, ('day %d line %d %s: %s'):format(day, line.n, line.label, tostring(detail)))
                elseif status == 'uncertain' then
                    Audit.write('uncertain', session, ('day %d line %d %s: %s'):format(day, line.n, line.label, tostring(detail)))
                elseif status == 'unpayable' then
                    Audit.write('unpayable', session, ('day %d line %d %s: %s'):format(day, line.n, line.label, tostring(detail)))
                end
            end
        end
    end
end

local function countOwed(identity)
    local count = 0
    for _, claim in ipairs(Storage.openClaims(identity)) do
        for _, line in ipairs(claim.lines) do
            if line.status == 'owed' then count = count + 1 end
        end
    end
    return count
end

local function committedUnpaid(identity, day)
    for _, claim in ipairs(Storage.openClaims(identity)) do
        if claim.day == day then
            if claim.status ~= 'reserved' then return false end
            for _, line in ipairs(claim.lines) do
                if line.status ~= 'reserved' or (line.attempts or 0) > 0 then return false end
            end
            return true
        end
    end
    return false
end

local function claimEntries(session, pending, days)
    local day = days[pending.step]
    local entries = {}
    if day then
        for _, reward in ipairs(day.rewards) do entries[#entries + 1] = { reward = reward, step = pending.step } end
    end
    local bonus = Daily.copy(session.data.bonus)
    for _, track in ipairs(Tracks.active(session.src, session.identity, session.grants)) do
        local from = Store.reach(track, bonus[track.id], pending.step, session.grants and session.grants[track.id])
        for step = from, pending.step do
            if track.days[step] then entries[#entries + 1] = { reward = track.days[step], step = step, track = track.id } end
        end
        bonus[track.id] = math.max(bonus[track.id] or 0, pending.step)
    end
    return entries, bonus
end

local function settle(session, auto)
    local data = session.data
    local pending = data.pending
    if not pending or pending.day <= data.lastClaimed then return false, 'refused_not_ready' end
    local days = Progress.daysFor(pending.cycle)
    local entries, bonus = claimEntries(session, pending, days)
    local hadRolls = pending.rolls ~= nil
    pending.rolls = pending.rolls or {}
    local lines = Payout.lines(entries, pending.rolls)
    if not hadRolls and next(pending.rolls) then Storage.savePlayer(session.identity, data) end
    if not auto then
        local room, blocked = Payout.roomFor(session.src, lines)
        if not room then return false, 'refused_room', { reward = blocked } end
    end
    local nextData = Daily.copy(data)
    local nextStep = pending.step + 1
    if nextStep > #days then
        if pending.cycle:match('^loop:') then
            nextStep = 1
            nextData.cycles = nextData.cycles + 1
            bonus = {}
        else
            nextStep = #days + 1
        end
    end
    nextData.step = nextStep
    nextData.bonus = bonus
    nextData.lastClaimed = pending.day
    nextData.pending = nil
    nextData.total = nextData.total + 1
    local claim = { day = pending.day, step = pending.step, cycle = pending.cycle, status = 'reserved', lines = lines }
    local ok, err = Storage.commitClaim(session.identity, claim, nextData)
    if not ok and err == 'duplicate' and committedUnpaid(session.identity, claim.day) then
        if not Storage.savePlayer(session.identity, nextData) then return false, 'refused_offline' end
        ok = true
        Audit.write('commit_landed', session, ('day %d reported a failed commit that had landed; paying it now'):format(claim.day), true)
    end
    if not ok then
        if err == 'duplicate' then
            local stored = Storage.loadPlayer(session.identity)
            if stored then session.data = clean(stored, Clock.today()) end
            local current = session.data
            if current.pending and current.pending.day == pending.day then
                current.lastClaimed = math.max(current.lastClaimed, pending.day)
                current.pending = nil
                Storage.savePlayer(session.identity, current)
            end
            Audit.write('duplicate', session, ('day %d was already claimed; cleared the pending day'):format(pending.day))
            return false, 'refused_claimed'
        end
        return false, 'refused_offline'
    end
    session.data = nextData
    payLines(session, claim.day, lines)
    claim.status = aggregate(lines)
    Storage.updateClaim(session.identity, claim.day, lines, claim.status)
    local face = days[pending.step] and Payout.dayFace(days[pending.step]) or { label = '', icon = 'gift' }
    local payload = {
        day = claim.day, step = claim.step, label = face.label, icon = face.icon,
        item = face.item, art = face.art,
        milestone = days[pending.step] and days[pending.step].milestone or false,
        streak = nextData.streak, auto = auto == true, status = claim.status, lines = {},
    }
    if lines[1] and lines[1].pool then
        payload.label, payload.icon = lines[1].label, lines[1].icon
        payload.item, payload.art = Payout.art(lines[1])
    end
    if not auto then
        payload.missed = Store.missed(claim.step, payload.milestone, Tracks.active(session.src, session.identity, session.grants))
    end
    for _, line in ipairs(lines) do
        local track = line.track and Daily.tracks[line.track]
        payload.lines[#payload.lines + 1] = {
            label = line.label, icon = line.icon, status = line.status, pool = line.pool,
            track = line.track, trackLabel = track and track.label or nil, color = track and track.color or nil,
        }
    end
    session.owed = countOwed(session.identity)
    Audit.write('claimed', session, ('day %d step %d %s%s'):format(claim.day, claim.step, claim.status, auto and ' auto' or ''))
    return true, payload
end

local function announceClaim(session, payload)
    if stillHere(session) then send(session.src, 'cortex-daily:claimed', payload) end
    TriggerEvent('cortex-daily:claimed', session.src, Daily.copy(payload))
end

local function earn(session, today)
    local data = session.data
    if data.pending and data.pending.day >= today then return false end
    if data.pending then
        local ok, payload = settle(session, true)
        if ok then announceClaim(session, payload) end
        data = session.data
        if data.pending then return false end
    end
    sync(data, today)
    if not Progress.canEarn(data, today) then return false end
    local step, streak = Progress.project(data, today)
    if step ~= data.step then
        for id, value in pairs(data.bonus) do data.bonus[id] = math.min(value, step - 1) end
    end
    data.step = step
    data.streak = streak
    data.best = math.max(data.best, streak)
    data.lastEarned = today
    data.pending = { day = today, step = step, cycle = data.cycle }
    Storage.savePlayer(session.identity, data)
    Audit.write('earned', session, ('day %d step %d streak %d'):format(today, step, streak), true)
    return true
end

function Progress.tryEarn(session)
    local today = Clock.today()
    if session.data.minutes < Config.Playtime.minutesToUnlock then return false end
    if not Progress.canEarn(session.data, today) then return false end
    local earned = Daily.withLock(lockKey(session.identity), function()
        if Sessions[session.src] ~= session then return false end
        return earn(session, Clock.today())
    end)
    if earned == true then
        Progress.push(session)
        send(session.src, 'cortex-daily:ready')
        TriggerEvent('cortex-daily:ready', session.src)
    end
    return earned == true
end

local function roomForLine(src, line)
    if line.kind == 'item' then return Inventory.canCarry(src, line.name, line.count, false) end
    if line.kind == 'weapon' then return Inventory.canCarry(src, line.name, 1, true) end
    return true
end

local function retryOwed(session)
    local changed = false
    for _, claim in ipairs(Storage.openClaims(session.identity)) do
        if claim.status == 'owed' or claim.status == 'uncertain' then
            local ready = {}
            for _, line in ipairs(claim.lines) do
                if line.status == 'owed' and roomForLine(session.src, line) then ready[#ready + 1] = line end
            end
            for _, line in ipairs(ready) do line.status = 'reserved' end
            if #ready > 0 and not Storage.updateClaim(session.identity, claim.day, claim.lines, 'reserved') then
                for _, line in ipairs(ready) do line.status = 'owed' end
                ready = {}
            end
            if #ready > 0 then
                local before = {}
                for _, line in ipairs(ready) do before[line] = true end
                for _, line in ipairs(claim.lines) do
                    if line.status == 'owed' and not before[line] then line.status = 'held' end
                end
                payLines(session, claim.day, claim.lines)
                for _, line in ipairs(claim.lines) do
                    if line.status == 'held' then line.status = 'owed' end
                end
                local status = aggregate(claim.lines)
                Storage.updateClaim(session.identity, claim.day, claim.lines, status)
                changed = true
                local paid = {}
                for _, line in ipairs(ready) do
                    if line.status == 'paid' then paid[#paid + 1] = { label = line.label, icon = line.icon } end
                end
                if #paid > 0 then
                    send(session.src, 'cortex-daily:owedPaid', paid)
                    Audit.write('owed_paid', session, ('day %d, %d line(s)'):format(claim.day, #paid))
                end
            end
        end
    end
    if changed then session.owed = countOwed(session.identity) end
    return changed
end

function Progress.claim(src)
    local session = Sessions[src]
    if not session then return false, 'refused_offline' end
    if not stillHere(session) then return false, 'refused_offline' end
    local ok, result, vars = Daily.withLock(lockKey(session.identity), function()
        if Sessions[src] ~= session then return false, 'refused_offline' end
        retryOwed(session)
        return settle(session, false)
    end)
    if ok then
        announceClaim(session, result)
        Progress.push(session)
        return true
    end
    if result == 'busy' then return false, 'refused_busy' end
    if result == 'error' then return false, 'refused_offline' end
    if result == 'refused_claimed' then Progress.push(session) end
    return false, result, vars
end

local attachRetries = {}

local function retryAttach(src)
    local count = (attachRetries[src] or 0) + 1
    if count > 5 then
        attachRetries[src] = nil
        Daily.warn('could not load daily progress for player %d after 5 tries', src)
        return
    end
    attachRetries[src] = count
    SetTimeout(5000 * count, function()
        if attachRetries[src] == count and GetPlayerName(src) and not Sessions[src] then Progress.attach(src) end
    end)
end

function Progress.attach(src, quiet)
    if not Storage.ready then return nil end
    local identity = Framework.identity(src)
    if not identity then return nil end
    local session = Sessions[src]
    if session and session.identity == identity then
        Progress.push(session)
        return session
    end
    if session then Progress.detach(src) end
    local other = Progress.byIdentity[identity]
    if other and other ~= src and Sessions[other] then Progress.detach(other) end
    session = { src = src, identity = identity, still = 0, owed = 0 }
    session.accounts, session.accountSet = Store.accounts(src)
    local trials
    local ok = Daily.withLock(lockKey(identity), function()
        if Framework.identity(src) ~= identity then return false end
        local today = Clock.today()
        local stored, loadErr = Storage.loadPlayer(identity)
        if loadErr then return false end
        local data = clean(stored, today)
        session.data = data
        local stamp = Store.stamp()
        local grants, loaded = Store.load(identity, session.accounts)
        if not loaded then return false end
        session.grants = grants
        Sessions[src] = session
        Progress.byIdentity[identity] = src
        if stamp < 0 or Store.stamp() ~= stamp then
            SetTimeout(2000, function()
                if Sessions[src] == session then Progress.refreshGrants(src) end
            end)
        end
        if data.pending and data.pending.cycle ~= Clock.cycle(today).key then
            local settled, payload = settle(session, true)
            if settled then announceClaim(session, payload) end
        end
        sync(session.data, today)
        trials = Store.startTrials(session)
        if trials then
            local fresh, reloaded = Store.load(identity, session.accounts)
            if reloaded then
                session.grants = fresh
            else
                SetTimeout(2000, function()
                    if Sessions[src] == session then Progress.refreshGrants(src) end
                end)
            end
        end
        Storage.savePlayer(identity, session.data)
        retryOwed(session)
        session.owed = countOwed(identity)
        return true
    end)
    if not ok or Sessions[src] ~= session then
        if Sessions[src] == session then Sessions[src] = nil end
        if Progress.byIdentity[identity] == src and not Sessions[src] then Progress.byIdentity[identity] = nil end
        if GetPlayerName(src) then retryAttach(src) end
        return nil
    end
    attachRetries[src] = nil
    Progress.push(session)
    if Config.Playtime.minutesToUnlock == 0 then Progress.tryEarn(session) end
    if session.data.pending then send(src, 'cortex-daily:ready') end
    Store.afterAttach(session, trials)
    if not quiet then Store.deliver(session) end
    return session
end

function Progress.detach(src)
    attachRetries[src] = nil
    local session = Sessions[src]
    if not session then return end
    Sessions[src] = nil
    if Progress.byIdentity[session.identity] == src then Progress.byIdentity[session.identity] = nil end
    if session.data and not Daily.isLocked(lockKey(session.identity)) then
        Storage.savePlayer(session.identity, session.data)
    end
    Tracks.forget(src)
    Store.forget(src)
end

function Progress.list()
    local list = {}
    for _, session in pairs(Sessions) do list[#list + 1] = session end
    return list
end

function Progress.rollover()
    local today = Clock.today()
    for _, session in ipairs(Progress.list()) do
        if Sessions[session.src] ~= session then goto continue end
        Daily.withLock(lockKey(session.identity), function()
            local data = session.data
            if data.pending and data.pending.cycle ~= Clock.cycle(today).key then
                local settled, payload = settle(session, true)
                if settled then announceClaim(session, payload) end
            end
            sync(session.data, today)
            session.still = 0
            Storage.savePlayer(session.identity, session.data)
        end)
        Progress.push(session)
        if Config.Playtime.minutesToUnlock == 0 then Progress.tryEarn(session) end
        ::continue::
    end
end

function Progress.edit(src, fn)
    local session = Sessions[src]
    if not session then return false, 'not_loaded' end
    local ok, result = Daily.withLock(lockKey(session.identity), function()
        if Sessions[src] ~= session then return false, 'not_loaded' end
        local changed, detail = fn(session, Clock.today())
        if changed then Storage.savePlayer(session.identity, session.data) end
        return changed, detail
    end)
    if ok then Progress.push(session) end
    return ok, result
end

function Progress.reset(src)
    local session = Sessions[src]
    if not session then return false, 'not_loaded' end
    local ok = Daily.withLock(lockKey(session.identity), function()
        local old = session.data
        Storage.deletePlayer(session.identity)
        session.data = fresh(Clock.today())
        session.data.lastEarned = old and old.lastClaimed or 0
        session.data.lastClaimed = old and old.lastClaimed or 0
        Storage.savePlayer(session.identity, session.data)
        return true
    end)
    if ok then Progress.push(session) end
    return ok
end

function Progress.refreshGrants(src)
    local session = Sessions[src]
    if not session then return end
    local grants, loaded = Store.load(session.identity, session.accounts)
    if loaded then session.grants = grants end
    Progress.push(session)
end

function Progress.addMinutes(session, minutes)
    if minutes <= 0 then return false end
    local today = Clock.today()
    if not Progress.canEarn(session.data, today) then return false end
    if session.data.minutesDay ~= today then
        session.data.minutes, session.data.minutesDay = 0, today
    end
    session.data.minutes = math.min(1440, session.data.minutes + minutes)
    if session.data.minutes >= Config.Playtime.minutesToUnlock then
        return Progress.tryEarn(session)
    end
    if not Daily.isLocked(lockKey(session.identity)) then Storage.savePlayer(session.identity, session.data) end
    send(session.src, 'cortex-daily:minutes', session.data.minutes)
    return false
end

function Progress.markReservedUncertain()
    local rows = Storage.reservedClaims()
    for _, row in ipairs(rows) do
        for _, line in ipairs(row.lines) do
            if line.status == 'reserved' then line.status, line.detail = 'uncertain', 'restart' end
        end
        Storage.updateClaim(row.identity, row.day, row.lines, 'uncertain')
        Audit.write('uncertain', { identity = row.identity }, ('day %d was mid-payout when the resource stopped; check it by hand'):format(row.day))
    end
    return #rows
end

function Progress.info(session)
    local data = session.data
    local today = Clock.today()
    local view = Progress.view(session)
    return {
        identity = session.identity, step = data.step, streak = data.streak, best = data.best, total = data.total,
        cycles = data.cycles, minutes = data.minutes, required = Config.Playtime.minutesToUnlock,
        pending = data.pending, status = view.status, today = today, lastEarned = data.lastEarned,
        lastClaimed = data.lastClaimed, owed = session.owed, cycle = data.cycle,
        tracks = (function()
            local ids = {}
            for _, track in ipairs(Tracks.active(session.src, session.identity, session.grants)) do ids[#ids + 1] = track.id end
            return ids
        end)(),
    }
end
