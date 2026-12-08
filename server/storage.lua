Storage = { name = 'none', ready = false, schema = 0 }

local PREFIX = 'cortex-daily:'

local function sql(method, query, params)
    local p = promise.new()
    exports.oxmysql[method](nil, query, params or {}, function(result, err)
        if err then p:reject(err) else p:resolve(result) end
    end, Daily.resource, true)
    return Citizen.Await(p)
end

local function try(method, query, params)
    local ok, result = pcall(sql, method, query, params)
    if not ok then
        Daily.error('database %s failed: %s', method, tostring(result))
        return nil, result
    end
    return result
end

local MIGRATIONS = {
    {
        version = 1,
        statements = {
            [[CREATE TABLE IF NOT EXISTS `cortex_daily_players` (
                `identity` VARCHAR(64) NOT NULL PRIMARY KEY,
                `data` TEXT NOT NULL,
                `updated_at` INT UNSIGNED NOT NULL
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
            [[CREATE TABLE IF NOT EXISTS `cortex_daily_claims` (
                `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
                `identity` VARCHAR(64) NOT NULL,
                `day` INT NOT NULL,
                `step` SMALLINT UNSIGNED NOT NULL,
                `cycle` VARCHAR(64) NOT NULL,
                `status` VARCHAR(16) NOT NULL,
                `lines` TEXT NOT NULL,
                `created_at` INT UNSIGNED NOT NULL,
                UNIQUE KEY `identity_day` (`identity`, `day`),
                KEY `open_claims` (`identity`, `status`)
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
            [[CREATE TABLE IF NOT EXISTS `cortex_daily_tracks` (
                `identity` VARCHAR(64) NOT NULL,
                `track` VARCHAR(32) NOT NULL,
                `expires_at` INT UNSIGNED NOT NULL DEFAULT 0,
                `source` VARCHAR(48) NOT NULL,
                PRIMARY KEY (`identity`, `track`)
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
            [[CREATE TABLE IF NOT EXISTS `cortex_daily_codes` (
                `code` VARCHAR(32) NOT NULL PRIMARY KEY,
                `track` VARCHAR(32) NOT NULL,
                `days` INT UNSIGNED NOT NULL DEFAULT 0,
                `max_uses` INT UNSIGNED NOT NULL DEFAULT 0,
                `uses` INT UNSIGNED NOT NULL DEFAULT 0,
                `expires_at` INT UNSIGNED NOT NULL DEFAULT 0,
                `created_by` VARCHAR(64) NOT NULL,
                `created_at` INT UNSIGNED NOT NULL
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
            [[CREATE TABLE IF NOT EXISTS `cortex_daily_redemptions` (
                `code` VARCHAR(32) NOT NULL,
                `identity` VARCHAR(64) NOT NULL,
                `redeemed_at` INT UNSIGNED NOT NULL,
                PRIMARY KEY (`code`, `identity`)
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
        },
    },
    {
        version = 2,
        statements = {
            [[CREATE TABLE IF NOT EXISTS `cortex_daily_orders` (
                `ref` VARCHAR(64) NOT NULL,
                `track` VARCHAR(32) NOT NULL,
                `account` VARCHAR(80) NOT NULL,
                `days` INT UNSIGNED NOT NULL DEFAULT 0,
                `kind` VARCHAR(16) NOT NULL,
                `state` VARCHAR(16) NOT NULL,
                `created_at` INT UNSIGNED NOT NULL,
                `ended_at` INT UNSIGNED NOT NULL DEFAULT 0,
                `seen_at` INT UNSIGNED NOT NULL DEFAULT 0,
                PRIMARY KEY (`ref`, `track`),
                KEY `account_state` (`account`, `state`)
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
        },
    },
}

local VOID = '*'

local function migrate()
    local ok = try('query', [[CREATE TABLE IF NOT EXISTS `cortex_daily_meta` (
        `k` VARCHAR(32) NOT NULL PRIMARY KEY, `v` VARCHAR(64) NOT NULL) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]])
    if not ok then return false end
    local current = tonumber(try('scalar', 'SELECT `v` FROM `cortex_daily_meta` WHERE `k` = ?', { 'schema' })) or 0
    for _, migration in ipairs(MIGRATIONS) do
        if migration.version > current then
            for _, statement in ipairs(migration.statements) do
                if not try('query', statement) then return false end
            end
            if not try('query', 'INSERT INTO `cortex_daily_meta` (`k`, `v`) VALUES (?, ?) ON DUPLICATE KEY UPDATE `v` = VALUES(`v`)',
                { 'schema', tostring(migration.version) }) then return false end
            current = migration.version
            Daily.log('database schema %d applied', current)
        end
    end
    Storage.schema = current
    return true
end

local function encode(value)
    return json.encode(value)
end

local function decode(value)
    if type(value) ~= 'string' then return nil end
    local ok, result = pcall(json.decode, value)
    return ok and result or nil
end

local SqlStore = {}

function SqlStore.loadPlayer(identity)
    local row, err = try('single', 'SELECT `data` FROM `cortex_daily_players` WHERE `identity` = ?', { identity })
    if err then return nil, 'error' end
    if not row then return nil end
    local data = decode(row.data)
    if not data then
        Daily.error('progress row for %s could not be read; leaving it untouched', identity)
        return nil, 'error'
    end
    return data
end

function SqlStore.savePlayer(identity, data)
    return try('update', [[INSERT INTO `cortex_daily_players` (`identity`, `data`, `updated_at`) VALUES (?, ?, ?)
        ON DUPLICATE KEY UPDATE `data` = VALUES(`data`), `updated_at` = VALUES(`updated_at`)]],
        { identity, encode(data), Daily.now() }) ~= nil
end

function SqlStore.deletePlayer(identity)
    return try('update', 'DELETE FROM `cortex_daily_players` WHERE `identity` = ?', { identity }) ~= nil
end

function SqlStore.commitClaim(identity, claim, data)
    local ok, result = pcall(sql, 'transaction', {
        { query = [[INSERT INTO `cortex_daily_claims` (`identity`, `day`, `step`, `cycle`, `status`, `lines`, `created_at`)
            VALUES (?, ?, ?, ?, ?, ?, ?)]],
          values = { identity, claim.day, claim.step, claim.cycle, claim.status, encode(claim.lines), Daily.now() } },
        { query = [[INSERT INTO `cortex_daily_players` (`identity`, `data`, `updated_at`) VALUES (?, ?, ?)
            ON DUPLICATE KEY UPDATE `data` = VALUES(`data`), `updated_at` = VALUES(`updated_at`)]],
          values = { identity, encode(data), Daily.now() } },
    })
    if ok and result then return true end
    local exists = try('scalar', 'SELECT 1 FROM `cortex_daily_claims` WHERE `identity` = ? AND `day` = ?', { identity, claim.day })
    if exists then return false, 'duplicate' end
    Daily.error('claim commit failed for %s day %d: %s', identity, claim.day, tostring(result))
    return false, 'error'
end

function SqlStore.updateClaim(identity, day, lines, status)
    return try('update', 'UPDATE `cortex_daily_claims` SET `lines` = ?, `status` = ? WHERE `identity` = ? AND `day` = ?',
        { encode(lines), status, identity, day }) ~= nil
end

function SqlStore.openClaims(identity)
    local rows = try('query', [[SELECT `day`, `step`, `cycle`, `status`, `lines` FROM `cortex_daily_claims`
        WHERE `identity` = ? AND `status` IN ('owed', 'uncertain', 'reserved') ORDER BY `day`]], { identity }) or {}
    local out = {}
    for _, row in ipairs(rows) do
        out[#out + 1] = { day = row.day, step = row.step, cycle = row.cycle, status = row.status, lines = decode(row.lines) or {} }
    end
    return out
end

function SqlStore.recentClaims(identity, count)
    local rows = try('query', [[SELECT `day`, `step`, `status`, `lines`, `created_at` FROM `cortex_daily_claims`
        WHERE `identity` = ? ORDER BY `day` DESC LIMIT ?]], { identity, count }) or {}
    for _, row in ipairs(rows) do row.lines = decode(row.lines) or {} end
    return rows
end

function SqlStore.reservedClaims()
    local rows = try('query', [[SELECT `identity`, `day`, `lines` FROM `cortex_daily_claims` WHERE `status` = 'reserved']]) or {}
    for _, row in ipairs(rows) do row.lines = decode(row.lines) or {} end
    return rows
end

function SqlStore.tracks(identity)
    local rows = try('query', 'SELECT `track`, `expires_at`, `source` FROM `cortex_daily_tracks` WHERE `identity` = ?', { identity }) or {}
    local out = {}
    for _, row in ipairs(rows) do out[row.track] = { expires = tonumber(row.expires_at) or 0, source = row.source } end
    return out
end

function SqlStore.setTrack(identity, track, expires, source)
    return try('update', [[INSERT INTO `cortex_daily_tracks` (`identity`, `track`, `expires_at`, `source`) VALUES (?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE `expires_at` = VALUES(`expires_at`), `source` = VALUES(`source`)]],
        { identity, track, expires, source }) ~= nil
end

function SqlStore.deleteTrack(identity, track)
    return try('update', 'DELETE FROM `cortex_daily_tracks` WHERE `identity` = ? AND `track` = ?', { identity, track }) ~= nil
end

function SqlStore.getCode(code)
    local row = try('single', 'SELECT * FROM `cortex_daily_codes` WHERE `code` = ?', { code })
    if not row then return nil end
    return { code = row.code, track = row.track, days = row.days, maxUses = row.max_uses, uses = row.uses,
        expires = row.expires_at, createdBy = row.created_by, createdAt = row.created_at }
end

function SqlStore.createCode(record)
    local affected = try('update', [[INSERT IGNORE INTO `cortex_daily_codes`
        (`code`, `track`, `days`, `max_uses`, `uses`, `expires_at`, `created_by`, `created_at`) VALUES (?, ?, ?, ?, 0, ?, ?, ?)]],
        { record.code, record.track, record.days, record.maxUses, record.expires, record.createdBy, Daily.now() })
    return affected == 1
end

function SqlStore.listCodes()
    local rows = try('query', 'SELECT * FROM `cortex_daily_codes` ORDER BY `created_at` DESC LIMIT 50') or {}
    local out = {}
    for _, row in ipairs(rows) do
        out[#out + 1] = { code = row.code, track = row.track, days = row.days, maxUses = row.max_uses, uses = row.uses, expires = row.expires_at }
    end
    return out
end

function SqlStore.deleteCode(code)
    return (try('update', 'DELETE FROM `cortex_daily_codes` WHERE `code` = ?', { code }) or 0) > 0
end

function SqlStore.redeem(code, identity)
    local inserted = try('update', 'INSERT IGNORE INTO `cortex_daily_redemptions` (`code`, `identity`, `redeemed_at`) VALUES (?, ?, ?)',
        { code, identity, Daily.now() })
    if inserted == nil then return false, 'error' end
    if inserted ~= 1 then return false, 'used' end
    local counted = try('update', [[UPDATE `cortex_daily_codes` SET `uses` = `uses` + 1
        WHERE `code` = ? AND (`max_uses` = 0 OR `uses` < `max_uses`) AND (`expires_at` = 0 OR `expires_at` > ?)]], { code, Daily.now() })
    if counted == 1 then return true end
    try('update', 'DELETE FROM `cortex_daily_redemptions` WHERE `code` = ? AND `identity` = ?', { code, identity })
    return false, 'exhausted'
end

function SqlStore.unredeem(code, identity)
    try('update', 'UPDATE `cortex_daily_codes` SET `uses` = GREATEST(`uses` - 1, 0) WHERE `code` = ?', { code })
    return try('update', 'DELETE FROM `cortex_daily_redemptions` WHERE `code` = ? AND `identity` = ?', { code, identity }) ~= nil
end

local ORDER_COLUMNS = '`ref`, `track`, `account`, `days`, `kind`, `state`, `created_at`, `ended_at`, `seen_at`'

local function orderRows(rows)
    for _, row in ipairs(rows) do
        row.days = tonumber(row.days) or 0
        row.created_at = tonumber(row.created_at) or 0
        row.ended_at = tonumber(row.ended_at) or 0
        row.seen_at = tonumber(row.seen_at) or 0
    end
    return rows
end

local function marks(count)
    return ('?,'):rep(count):sub(1, -2)
end

function SqlStore.addOrder(order)
    local void, voidErr = try('scalar', 'SELECT 1 FROM `cortex_daily_orders` WHERE `ref` = ? AND `track` = ?', { order.ref, VOID })
    if voidErr then return false, 'error' end
    if void then return false, 'voided' end
    local inserted = try('update', [[INSERT IGNORE INTO `cortex_daily_orders`
        (`ref`, `track`, `account`, `days`, `kind`, `state`, `created_at`) VALUES (?, ?, ?, ?, ?, 'active', ?)]],
        { order.ref, order.track, order.account, order.days, order.kind, order.created_at })
    if inserted == nil then return false, 'error' end
    if inserted ~= 1 then return false, 'duplicate' end
    return true
end

function SqlStore.endOrders(ref, state)
    local rows, err = try('query', 'SELECT ' .. ORDER_COLUMNS .. ' FROM `cortex_daily_orders` WHERE `ref` = ?', { ref })
    if err or not rows then return nil end
    local active = {}
    for _, row in ipairs(orderRows(rows)) do
        if row.state == 'active' and row.track ~= VOID then active[#active + 1] = row end
    end
    if #active > 0 then
        local changed = try('update', [[UPDATE `cortex_daily_orders` SET `state` = ?, `ended_at` = ?
            WHERE `ref` = ? AND `state` = 'active' AND `track` <> ?]], { state, Daily.now(), ref, VOID })
        if changed == nil then return nil end
    end
    return active, #rows > 0
end

function SqlStore.endAccount(account, track, state)
    local rows, err = try('query', 'SELECT ' .. ORDER_COLUMNS .. [[ FROM `cortex_daily_orders`
        WHERE `account` = ? AND `track` = ? AND `state` = 'active' AND `kind` = 'store' AND `ref` LIKE 'auto:%'
        AND (`days` = 0 OR `created_at` + `days` * 86400 > ?)]], { account, track, Daily.now() })
    if err or not rows then return nil end
    if #rows > 0 then
        local changed = try('update', [[UPDATE `cortex_daily_orders` SET `state` = ?, `ended_at` = ?
            WHERE `account` = ? AND `track` = ? AND `state` = 'active' AND `kind` = 'store' AND `ref` LIKE 'auto:%'
            AND (`days` = 0 OR `created_at` + `days` * 86400 > ?)]], { state, Daily.now(), account, track, Daily.now() })
        if changed == nil then return nil end
    end
    return orderRows(rows)
end

function SqlStore.voidOrder(ref, state)
    return try('update', [[INSERT IGNORE INTO `cortex_daily_orders`
        (`ref`, `track`, `account`, `days`, `kind`, `state`, `created_at`, `ended_at`) VALUES (?, ?, '', 0, 'void', ?, ?, ?)]],
        { ref, VOID, state, Daily.now(), Daily.now() }) ~= nil
end

function SqlStore.orderKnown(ref, track)
    local found, err = try('scalar', 'SELECT 1 FROM `cortex_daily_orders` WHERE `ref` = ? AND `track` = ?', { ref, track })
    if err then return nil end
    return found ~= nil
end

function SqlStore.ordersFor(accounts)
    if #accounts == 0 then return {} end
    local rows, err = try('query', 'SELECT ' .. ORDER_COLUMNS .. ' FROM `cortex_daily_orders` WHERE `account` IN (' .. marks(#accounts)
        .. [[) AND `state` = 'active']], accounts)
    if err or not rows then return nil end
    return orderRows(rows)
end

function SqlStore.markSeen(accounts)
    if #accounts == 0 then return true end
    local params = { Daily.now() }
    for _, account in ipairs(accounts) do params[#params + 1] = account end
    return try('update', 'UPDATE `cortex_daily_orders` SET `seen_at` = ? WHERE `account` IN (' .. marks(#accounts) .. ') AND `seen_at` = 0', params) ~= nil
end

function SqlStore.moveOrder(ref, account)
    local rows, err = try('query', 'SELECT ' .. ORDER_COLUMNS .. ' FROM `cortex_daily_orders` WHERE `ref` = ? AND `track` <> ?', { ref, VOID })
    if err or not rows then return nil end
    if #rows == 0 then return {} end
    if try('update', 'UPDATE `cortex_daily_orders` SET `account` = ?, `seen_at` = 0 WHERE `ref` = ? AND `track` <> ?', { account, ref, VOID }) == nil then return nil end
    return orderRows(rows)
end

function SqlStore.allOrders()
    local rows, err = try('query', 'SELECT ' .. ORDER_COLUMNS .. ' FROM `cortex_daily_orders` WHERE `track` <> ? ORDER BY `created_at` DESC LIMIT 20000', { VOID })
    if err or not rows then return nil end
    return orderRows(rows)
end

function SqlStore.recentOrder(account, track, days, since)
    local found, err = try('scalar', [[SELECT 1 FROM `cortex_daily_orders` WHERE `account` = ? AND `track` = ? AND `days` = ?
        AND `kind` = 'store' AND `state` = 'active' AND `ref` LIKE 'auto:%' AND `created_at` >= ? LIMIT 1]], { account, track, days, since })
    if err then return nil end
    return found ~= nil
end

function SqlStore.accountOrders(account)
    local rows, err = try('query', 'SELECT ' .. ORDER_COLUMNS
        .. ' FROM `cortex_daily_orders` WHERE `account` = ? AND `track` <> ? ORDER BY `created_at` DESC LIMIT 50', { account, VOID })
    if err or not rows then return nil end
    return orderRows(rows)
end

function SqlStore.bump(key)
    return try('update', [[INSERT INTO `cortex_daily_meta` (`k`, `v`) VALUES (?, '1')
        ON DUPLICATE KEY UPDATE `v` = CAST(`v` AS UNSIGNED) + 1]], { key:sub(1, 32) }) ~= nil
end

function SqlStore.counter(key)
    local value = try('scalar', 'SELECT `v` FROM `cortex_daily_meta` WHERE `k` = ?', { key:sub(1, 32) })
    return tonumber(value) or 0
end

local KvpStore = {}

local function kvpGet(key)
    return decode(GetResourceKvpString(PREFIX .. key))
end

local function kvpSet(key, value)
    SetResourceKvp(PREFIX .. key, encode(value))
end

local function kvpKeys(prefix)
    local keys = {}
    local handle = StartFindKvp(PREFIX .. prefix)
    if handle == -1 then return keys end
    repeat
        local key = FindKvp(handle)
        if key then keys[#keys + 1] = key:sub(#PREFIX + 1) end
    until not key
    EndFindKvp(handle)
    return keys
end

function KvpStore.loadPlayer(identity)
    local raw = GetResourceKvpString(PREFIX .. 'p:' .. identity)
    if not raw then return nil end
    local data = decode(raw)
    if not data then
        Daily.error('progress for %s could not be read; leaving it untouched', identity)
        return nil, 'error'
    end
    return data
end
function KvpStore.savePlayer(identity, data) kvpSet('p:' .. identity, data) return true end
function KvpStore.deletePlayer(identity) DeleteResourceKvp(PREFIX .. 'p:' .. identity) return true end

function KvpStore.commitClaim(identity, claim, data)
    local key = ('c:%s:%d'):format(identity, claim.day)
    if kvpGet(key) then return false, 'duplicate' end
    kvpSet(key, { day = claim.day, step = claim.step, cycle = claim.cycle, status = claim.status, lines = claim.lines, at = Daily.now() })
    kvpSet('p:' .. identity, data)
    return true
end

function KvpStore.updateClaim(identity, day, lines, status)
    local key = ('c:%s:%d'):format(identity, day)
    local claim = kvpGet(key)
    if not claim then return false end
    claim.lines, claim.status = lines, status
    kvpSet(key, claim)
    return true
end

function KvpStore.openClaims(identity)
    local out = {}
    for _, key in ipairs(kvpKeys(('c:%s:'):format(identity))) do
        local claim = kvpGet(key)
        if claim and (claim.status == 'owed' or claim.status == 'uncertain' or claim.status == 'reserved') then out[#out + 1] = claim end
    end
    table.sort(out, function(a, b) return a.day < b.day end)
    return out
end

function KvpStore.recentClaims(identity, count)
    local all = {}
    for _, key in ipairs(kvpKeys(('c:%s:'):format(identity))) do
        local claim = kvpGet(key)
        if claim then claim.created_at = claim.at all[#all + 1] = claim end
    end
    table.sort(all, function(a, b) return a.day > b.day end)
    while #all > count do table.remove(all) end
    return all
end

function KvpStore.reservedClaims()
    local out = {}
    for _, key in ipairs(kvpKeys('c:')) do
        local claim = kvpGet(key)
        if claim and claim.status == 'reserved' then
            claim.identity = key:match('^c:(.+):%-?%d+$')
            out[#out + 1] = claim
        end
    end
    return out
end

function KvpStore.tracks(identity) return kvpGet('t:' .. identity) or {} end

function KvpStore.setTrack(identity, track, expires, source)
    local tracks = kvpGet('t:' .. identity) or {}
    tracks[track] = { expires = expires, source = source }
    kvpSet('t:' .. identity, tracks)
    return true
end

function KvpStore.deleteTrack(identity, track)
    local tracks = kvpGet('t:' .. identity) or {}
    tracks[track] = nil
    kvpSet('t:' .. identity, tracks)
    return true
end

function KvpStore.getCode(code) return kvpGet('code:' .. code) end

function KvpStore.createCode(record)
    if kvpGet('code:' .. record.code) then return false end
    record.uses = 0
    record.createdAt = Daily.now()
    kvpSet('code:' .. record.code, record)
    return true
end

function KvpStore.listCodes()
    local out = {}
    for _, key in ipairs(kvpKeys('code:')) do
        local record = kvpGet(key)
        if record then out[#out + 1] = record end
    end
    table.sort(out, function(a, b) return (a.createdAt or 0) > (b.createdAt or 0) end)
    return out
end

function KvpStore.deleteCode(code)
    if not kvpGet('code:' .. code) then return false end
    DeleteResourceKvp(PREFIX .. 'code:' .. code)
    return true
end

function KvpStore.redeem(code, identity)
    local record = kvpGet('code:' .. code)
    if not record then return false, 'exhausted' end
    local key = ('r:%s:%s'):format(code, identity)
    if kvpGet(key) then return false, 'used' end
    if (record.maxUses or 0) > 0 and (record.uses or 0) >= record.maxUses then return false, 'exhausted' end
    if (record.expires or 0) > 0 and record.expires <= Daily.now() then return false, 'exhausted' end
    record.uses = (record.uses or 0) + 1
    kvpSet('code:' .. code, record)
    kvpSet(key, { at = Daily.now() })
    return true
end

function KvpStore.unredeem(code, identity)
    local record = kvpGet('code:' .. code)
    if record then
        record.uses = math.max(0, (record.uses or 0) - 1)
        kvpSet('code:' .. code, record)
    end
    DeleteResourceKvp(PREFIX .. ('r:%s:%s'):format(code, identity))
    return true
end

local function orderKey(ref, track)
    return ('o:%s|%s'):format(ref, track)
end

local function indexAdd(account, key)
    if account == '' then return end
    local index = kvpGet('oa:' .. account) or {}
    for _, existing in ipairs(index) do
        if existing == key then return end
    end
    index[#index + 1] = key
    kvpSet('oa:' .. account, index)
end

local function indexRemove(account, key)
    local index = kvpGet('oa:' .. account)
    if not index then return end
    for position, existing in ipairs(index) do
        if existing == key then
            table.remove(index, position)
            break
        end
    end
    if #index == 0 then DeleteResourceKvp(PREFIX .. 'oa:' .. account) else kvpSet('oa:' .. account, index) end
end

local function ordersWithRef(ref)
    local out = {}
    for _, key in ipairs(kvpKeys(('o:%s|'):format(ref))) do
        local order = kvpGet(key)
        if order and order.ref == ref then out[#out + 1] = order end
    end
    return out
end

function KvpStore.addOrder(order)
    if kvpGet(orderKey(order.ref, VOID)) then return false, 'voided' end
    local key = orderKey(order.ref, order.track)
    if kvpGet(key) then return false, 'duplicate' end
    kvpSet(key, {
        ref = order.ref, track = order.track, account = order.account, days = order.days, kind = order.kind,
        state = 'active', created_at = order.created_at, ended_at = 0, seen_at = 0,
    })
    indexAdd(order.account, key)
    return true
end

function KvpStore.endOrders(ref, state)
    local rows = ordersWithRef(ref)
    local active = {}
    for _, order in ipairs(rows) do
        if order.state == 'active' and order.track ~= VOID then
            active[#active + 1] = Daily.copy(order)
            order.state, order.ended_at = state, Daily.now()
            kvpSet(orderKey(order.ref, order.track), order)
        end
    end
    return active, #rows > 0
end

function KvpStore.endAccount(account, track, state)
    local ended = {}
    for _, key in ipairs(kvpGet('oa:' .. account) or {}) do
        local order = kvpGet(key)
        if order and order.track == track and order.state == 'active' and order.kind == 'store'
            and tostring(order.ref):sub(1, 5) == 'auto:'
            and (order.days == 0 or (order.created_at or 0) + order.days * 86400 > Daily.now()) then
            ended[#ended + 1] = Daily.copy(order)
            order.state, order.ended_at = state, Daily.now()
            kvpSet(key, order)
        end
    end
    return ended
end

function KvpStore.voidOrder(ref, state)
    local key = orderKey(ref, VOID)
    if not kvpGet(key) then
        kvpSet(key, { ref = ref, track = VOID, account = '', days = 0, kind = 'void', state = state, created_at = Daily.now(), ended_at = Daily.now(), seen_at = 0 })
    end
    return true
end

function KvpStore.orderKnown(ref, track)
    return kvpGet(orderKey(ref, track)) ~= nil
end

function KvpStore.ordersFor(accounts)
    local out = {}
    for _, account in ipairs(accounts) do
        for _, key in ipairs(kvpGet('oa:' .. account) or {}) do
            local order = kvpGet(key)
            if order and order.state == 'active' then out[#out + 1] = order end
        end
    end
    return out
end

function KvpStore.markSeen(accounts)
    for _, account in ipairs(accounts) do
        for _, key in ipairs(kvpGet('oa:' .. account) or {}) do
            local order = kvpGet(key)
            if order and (order.seen_at or 0) == 0 then
                order.seen_at = Daily.now()
                kvpSet(key, order)
            end
        end
    end
    return true
end

function KvpStore.moveOrder(ref, account)
    local before = {}
    for _, order in ipairs(ordersWithRef(ref)) do
        if order.track ~= VOID then
            before[#before + 1] = Daily.copy(order)
            local key = orderKey(order.ref, order.track)
            indexRemove(order.account, key)
            order.account, order.seen_at = account, 0
            kvpSet(key, order)
            indexAdd(account, key)
        end
    end
    return before
end

function KvpStore.allOrders()
    local out = {}
    for _, key in ipairs(kvpKeys('o:')) do
        local order = kvpGet(key)
        if order and order.track ~= VOID then out[#out + 1] = order end
    end
    table.sort(out, function(a, b) return (a.created_at or 0) > (b.created_at or 0) end)
    return out
end

function KvpStore.recentOrder(account, track, days, since)
    for _, key in ipairs(kvpGet('oa:' .. account) or {}) do
        local order = kvpGet(key)
        if order and order.track == track and order.days == days and order.kind == 'store' and order.state == 'active'
            and order.ref:sub(1, 5) == 'auto:' and (order.created_at or 0) >= since then
            return true
        end
    end
    return false
end

function KvpStore.accountOrders(account)
    local out = {}
    for _, key in ipairs(kvpGet('oa:' .. account) or {}) do
        local order = kvpGet(key)
        if order and order.track ~= VOID then out[#out + 1] = order end
    end
    table.sort(out, function(a, b) return (a.created_at or 0) > (b.created_at or 0) end)
    return out
end

function KvpStore.bump(key)
    SetResourceKvpInt(PREFIX .. 'n:' .. key, GetResourceKvpInt(PREFIX .. 'n:' .. key) + 1)
    return true
end

function KvpStore.counter(key)
    return GetResourceKvpInt(PREFIX .. 'n:' .. key)
end

Storage.kv = {
    get = kvpGet,
    set = kvpSet,
    keys = kvpKeys,
    delete = function(key) DeleteResourceKvp(PREFIX .. key) end,
}

local backend = KvpStore

function Storage.init()
    local wanted = Config.Storage
    local hasSql = GetResourceState('oxmysql') == 'started'
    if wanted == 'oxmysql' and not hasSql then
        Daily.warn('Config.Storage is oxmysql but oxmysql is not started; using server KVP')
    end
    if hasSql and wanted ~= 'kvp' then
        if migrate() then
            backend, Storage.name = SqlStore, 'oxmysql'
        else
            Daily.error('database setup failed; rewards are paused until it works (restart the resource after fixing it)')
            Storage.name = 'failed'
            return false
        end
    else
        backend, Storage.name = KvpStore, 'kvp'
    end
    Storage.ready = true
    return true
end

setmetatable(Storage, {
    __index = function(_, key)
        local fn = backend[key]
        if type(fn) == 'function' then return fn end
        return nil
    end,
})
