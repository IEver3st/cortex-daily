local faults = 0

local function fault(file, path, message, ...)
    faults = faults + 1
    Daily.warn('%s: %s ' .. message, file, path, ...)
end

local function want(file, path, value, expected, fallback)
    if type(value) == expected then return value end
    if value ~= nil then
        fault(file, path, 'expected %s, got %s; using %s', expected, type(value), tostring(fallback))
    end
    return fallback
end

local function oneOf(file, path, value, allowed, fallback)
    for _, option in ipairs(allowed) do
        if value == option then return value end
    end
    fault(file, path, 'must be one of %s, got %s; using %s', table.concat(allowed, ', '), tostring(value), tostring(fallback))
    return fallback
end

local function clamp(file, path, value, low, high, fallback)
    value = want(file, path, value, 'number', fallback)
    if value < low or value > high then
        fault(file, path, 'must be between %s and %s, got %s; using %s', low, high, value, fallback)
        return fallback
    end
    return value
end

local function colour(file, path, value, fallback)
    if type(value) == 'string' and value:match('^#%x%x%x%x%x%x$') then return value:lower() end
    fault(file, path, 'expected a #rrggbb colour, got %s; using %s', tostring(value), fallback)
    return fallback
end

local RF = 'config/rewards.lua'
local SF = 'config/server.lua'

local function validImage(path, image)
    if image == nil or image == false then return image end
    local usable = type(image) == 'string' and #image <= 200 and not image:find('[%s"\'<>\\]')
        and (image:match('^https://') or image:match('^nui://[%w%._%-]+/.+'))
    if usable then return image end
    fault(RF, path .. '.image', 'expected false or a link starting with nui:// or https:// (200 characters at most); ignored')
    return nil
end

local function validReward(path, reward, depth)
    if type(reward) ~= 'table' then
        fault(RF, path, 'expected a reward table, got %s; dropped', type(reward))
        return nil
    end
    local kind = reward.type
    if kind == 'money' then
        local amount = tonumber(reward.amount)
        if not amount or amount <= 0 or amount ~= math.floor(amount) then
            fault(RF, path .. '.amount', 'expected a whole number above 0, got %s; dropped', tostring(reward.amount))
            return nil
        end
        reward.amount = math.floor(amount)
        reward.account = want(RF, path .. '.account', reward.account, 'string', 'cash')
    elseif kind == 'item' then
        if type(reward.name) ~= 'string' or reward.name == '' then
            fault(RF, path .. '.name', 'expected an item name; dropped')
            return nil
        end
        reward.count = math.max(1, math.floor(tonumber(reward.count) or 1))
        if reward.metadata ~= nil and type(reward.metadata) ~= 'table' then
            fault(RF, path .. '.metadata', 'expected a table; ignored')
            reward.metadata = nil
        end
    elseif kind == 'weapon' then
        if type(reward.name) ~= 'string' or not reward.name:upper():match('^WEAPON_') then
            fault(RF, path .. '.name', 'expected a WEAPON_ name, got %s; dropped', tostring(reward.name))
            return nil
        end
        reward.name = reward.name:upper()
        reward.ammo = math.max(0, math.floor(tonumber(reward.ammo) or 0))
    elseif kind == 'pool' then
        if depth > 0 then
            fault(RF, path, 'a mystery pool cannot hold another pool; dropped')
            return nil
        end
        local entries = {}
        for index, entry in ipairs(type(reward.entries) == 'table' and reward.entries or {}) do
            local entryPath = ('%s.entries[%d]'):format(path, index)
            local weight = tonumber(type(entry) == 'table' and entry.weight)
            if not weight or weight <= 0 then
                fault(RF, entryPath .. '.weight', 'expected a number above 0; entry dropped')
            else
                local inner = validReward(entryPath .. '.reward', entry.reward, depth + 1)
                if inner then entries[#entries + 1] = { weight = weight, reward = inner } end
            end
        end
        if #entries == 0 then
            fault(RF, path, 'mystery pool has no valid entries; dropped')
            return nil
        end
        reward.entries = entries
        reward.label = want(RF, path .. '.label', reward.label, 'string', 'Mystery')
    elseif kind == 'custom' then
        local runs = type(reward.run) == 'function' or type(reward.event) == 'string' or type(reward.handler) == 'string'
            or (type(reward.export) == 'table' and type(reward.export[1]) == 'string' and type(reward.export[2]) == 'string')
        if not runs then
            fault(RF, path, 'custom reward needs run = function, event = "name", handler = "name" or export = { resource, fn }; dropped')
            return nil
        end
        if type(reward.label) ~= 'string' then
            fault(RF, path .. '.label', 'custom reward needs a label; dropped')
            return nil
        end
    else
        fault(RF, path .. '.type', 'unknown reward type %s; dropped', tostring(kind))
        return nil
    end
    if reward.label ~= nil and type(reward.label) ~= 'string' then reward.label = nil end
    if reward.icon ~= nil and type(reward.icon) ~= 'string' then reward.icon = nil end
    reward.image = validImage(path, reward.image)
    return reward
end

local function rewardList(path, entry)
    local list = {}
    if type(entry.rewards) == 'table' then
        for index, reward in ipairs(entry.rewards) do
            local valid = validReward(('%s.rewards[%d]'):format(path, index), reward, 0)
            if valid then list[#list + 1] = valid end
        end
    elseif entry.reward ~= nil then
        local valid = validReward(path .. '.reward', entry.reward, 0)
        if valid then list[1] = valid end
    end
    return list
end

local function validDays(path, days)
    if type(days) ~= 'table' or #days == 0 then
        fault(RF, path, 'needs a list of days')
        return nil
    end
    if #days < 7 or #days > 31 then
        fault(RF, path, 'needs 7 to 31 days, has %d', #days)
        if #days < 7 then return nil end
        while #days > 31 do table.remove(days) end
    end
    local out = {}
    for step = 1, #days do
        local entry = days[step]
        local dayPath = ('%s[%d]'):format(path, step)
        if type(entry) ~= 'table' then
            fault(RF, dayPath, 'expected a table')
            entry = {}
        end
        local rewards = rewardList(dayPath, entry)
        if #rewards == 0 then fault(RF, dayPath, 'has no valid reward; the day pays nothing') end
        out[step] = {
            rewards = rewards,
            milestone = entry.milestone == true,
            label = type(entry.label) == 'string' and entry.label or nil,
            icon = type(entry.icon) == 'string' and entry.icon or nil,
            image = validImage(dayPath, entry.image),
        }
    end
    return out
end

local function validGroups(path, groups)
    if groups == nil then return nil end
    if type(groups) ~= 'table' then
        fault(RF, path, 'expected a table of group = minimum grade; ignored')
        return nil
    end
    local out = {}
    for key, value in pairs(groups) do
        if type(key) == 'number' and type(value) == 'string' then
            out[value] = 0
        elseif type(key) == 'string' and tonumber(value) then
            out[key] = math.floor(tonumber(value))
        else
            fault(RF, ('%s.%s'):format(path, tostring(key)), 'expected a grade number; ignored')
        end
    end
    return next(out) and out or nil
end

local CASH_ITEMS = {}

local function soldAllowed(path, reward)
    local kind = reward.type
    if kind == 'money' then
        fault(RF, path, 'pays in-game money on a track that is sold; Creator PLA 3.1(3) forbids selling in-game currency for real money; dropped')
        return false
    elseif kind == 'pool' then
        fault(RF, path, 'is a mystery pool on a track that is sold; Creator PLA 3.1(2) forbids selling chance-based rewards; dropped')
        return false
    elseif kind == 'item' and CASH_ITEMS[reward.name:lower()] then
        fault(RF, path, 'pays %s, which is money, on a track that is sold; Creator PLA 3.1(3) forbids selling in-game currency for real money; dropped', reward.name)
        return false
    elseif kind == 'weapon' or (kind == 'item' and reward.name:lower():match('^weapon_')) then
        if Config.Store.allowWeapons then
            Daily.warn('%s: %s pays a weapon on a track that is sold; Creator PLA 3.1(4) covers items Rockstar made. Kept because Config.Store.allowWeapons is on', RF, path)
            return true
        end
        fault(RF, path, 'pays a weapon on a track that is sold; Creator PLA 3.1(4) forbids selling access to items Rockstar made; dropped (Config.Store.allowWeapons keeps it at your own risk)')
        return false
    end
    return true
end

local function sellRisk(reward)
    local kind = reward.type
    if kind == 'money' or (kind == 'item' and CASH_ITEMS[reward.name:lower()]) then return 'money' end
    if kind == 'pool' then return 'a mystery pool' end
    if kind == 'weapon' or (kind == 'item' and reward.name:lower():match('^weapon_')) then return 'a weapon' end
    return nil
end

local function validSell(path, sell)
    if sell == nil or sell == false then return nil end
    if type(sell) ~= 'table' then
        fault(RF, path, 'expected a table; the track counts as sold with no store link')
        sell = {}
    end
    local out = {
        trialDays = math.floor(clamp(RF, path .. '.trialDays', sell.trialDays, 0, 30, 0)),
        catchUpDays = math.floor(clamp(RF, path .. '.catchUpDays', sell.catchUpDays, 0, 31, 7)),
    }
    local url = sell.url
    if url ~= nil and url ~= '' then
        if type(url) == 'string' and #url <= 200 and url:match('^https://[%w%-%.]+%.%a+[%w%-%._~:/%?#@!%$&%*%+,;=%%]*$') then
            out.url = url
        else
            fault(RF, path .. '.url', 'must be an https:// link of 200 characters or fewer; the offer stays hidden')
        end
    end
    return out
end

local RESERVED_IDS = { refund = true, refunded = true, chargeback = true, expired = true, expiry = true, removed = true }

local function validTracks(length)
    local tracks, order = {}, {}
    CASH_ITEMS = {}
    for _, name in ipairs(Config.Store.currencyItems) do CASH_ITEMS[name:lower()] = true end
    for id, track in pairs(type(Rewards.Tracks) == 'table' and Rewards.Tracks or {}) do
        local path = ('Rewards.Tracks.%s'):format(tostring(id))
        if type(id) ~= 'string' or not id:match('^[%w_%-]+$') or #id > 24 then
            fault(RF, path, 'track ids are 1-24 letters, digits, - or _; dropped')
        elseif RESERVED_IDS[id:lower()] then
            fault(RF, path, 'this id is a word the remove command reads as a reason; rename the track; dropped')
        elseif type(track) ~= 'table' then
            fault(RF, path, 'expected a table; dropped')
        else
            local unlock = type(track.unlock) == 'table' and track.unlock or {}
            local out = {
                id = id,
                label = want(RF, path .. '.label', track.label, 'string', id),
                color = colour(RF, path .. '.color', track.color, '#9bbcd3'),
                icon = want(RF, path .. '.icon', track.icon, 'string', 'star'),
                backfill = track.backfill == nil and Config.BonusBackfill or track.backfill == true,
                unlock = {
                    ace = type(unlock.ace) == 'string' and unlock.ace or nil,
                    groups = validGroups(path .. '.unlock.groups', unlock.groups),
                    codes = unlock.codes == true,
                    check = type(unlock.check) == 'function' and unlock.check or nil,
                },
                sell = validSell(path .. '.sell', track.sell),
                days = {},
                featured = {},
            }
            local sold = out.sell ~= nil
            local every = track.every ~= nil and validReward(path .. '.every', track.every, 0) or nil
            local risky = every ~= nil and sellRisk(every) or nil
            if every and sold and not soldAllowed(path .. '.every', every) then every = nil end
            local hasCustom = every ~= nil and every.type == 'custom'
            for step = 1, length do
                local specific = type(track.days) == 'table' and track.days[step] or nil
                if specific ~= nil then
                    local stepPath = ('%s.days[%d]'):format(path, step)
                    local reward = validReward(stepPath, specific, 0)
                    risky = risky or (reward ~= nil and sellRisk(reward) or nil)
                    if reward and sold and not soldAllowed(stepPath, reward) then reward = nil end
                    out.days[step] = reward
                    out.featured[step] = reward ~= nil or nil
                    hasCustom = hasCustom or (reward ~= nil and reward.type == 'custom')
                elseif every then
                    out.days[step] = Daily.copy(every)
                end
            end
            if sold and hasCustom then
                Daily.warn('%s: %s is sold and pays custom rewards; Daily cannot check those against the Creator PLA, so make sure they hand out no money and nothing by chance', RF, path)
            end
            if not sold and track.sell ~= false and risky and (out.unlock.ace or out.unlock.codes) then
                Daily.warn('%s: %s unlocks by an ACE or a code and pays %s. If you sell that ACE or those codes, give the track a sell block so the Creator PLA check runs; sell = false says it is never sold and hides this', RF, path, risky)
            end
            if sold and not next(out.days) then
                fault(RF, path, 'is sold but has no reward left to pay')
            end
            if type(track.days) == 'table' then
                for step in pairs(track.days) do
                    if type(step) ~= 'number' or step < 1 or step > length then
                        fault(RF, ('%s.days[%s]'):format(path, tostring(step)), 'is outside the %d-day cycle; ignored', length)
                    end
                end
            end
            tracks[id] = out
            order[#order + 1] = id
        end
    end
    table.sort(order)
    return tracks, order
end

local function parseDate(value)
    if type(value) ~= 'string' then return nil end
    local y, m, d = value:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)$')
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if not y or m < 1 or m > 12 or d < 1 or d > 31 then return nil end
    local a = math.floor((14 - m) / 12)
    local yy = y + 4800 - a
    local mm = m + 12 * a - 3
    local jdn = d + math.floor((153 * mm + 2) / 5) + 365 * yy + math.floor(yy / 4) - math.floor(yy / 100) + math.floor(yy / 400) - 32045
    return jdn - 2440588
end

function Daily.validateConfig()
    faults = 0
    Config.Framework = oneOf(SF, 'Config.Framework', Config.Framework, { 'auto', 'qbox', 'qbcore', 'esx', 'ox', 'standalone' }, 'auto')
    Config.Inventory = oneOf(SF, 'Config.Inventory', Config.Inventory, { 'auto', 'ox_inventory', 'qb-inventory', 'esx', 'none' }, 'auto')
    Config.Storage = oneOf(SF, 'Config.Storage', Config.Storage, { 'auto', 'oxmysql', 'kvp' }, 'auto')
    Config.Identity = oneOf(SF, 'Config.Identity', Config.Identity, { 'character', 'license' }, 'character')

    Config.Playtime = want(SF, 'Config.Playtime', Config.Playtime, 'table', {})
    Config.Playtime.minutesToUnlock = math.floor(clamp(SF, 'Config.Playtime.minutesToUnlock', Config.Playtime.minutesToUnlock, 0, 600, 15))
    Config.Playtime.afkAfterMinutes = math.floor(clamp(SF, 'Config.Playtime.afkAfterMinutes', Config.Playtime.afkAfterMinutes, 0, 120, 10))
    Config.Playtime.afkMoveMetres = clamp(SF, 'Config.Playtime.afkMoveMetres', Config.Playtime.afkMoveMetres, 0.1, 50, 1.0)
    Config.Playtime.afkTurnDegrees = clamp(SF, 'Config.Playtime.afkTurnDegrees', Config.Playtime.afkTurnDegrees, 1, 180, 15.0)

    Config.Day = want(SF, 'Config.Day', Config.Day, 'table', {})
    Config.Day.resetHour = math.floor(clamp(SF, 'Config.Day.resetHour', Config.Day.resetHour, 0, 23, 6))
    Config.Day.utcOffsetHours = clamp(SF, 'Config.Day.utcOffsetHours', Config.Day.utcOffsetHours, -12, 14, 0)

    Config.Streak = want(SF, 'Config.Streak', Config.Streak, 'table', {})
    Config.Streak.graceDays = math.floor(clamp(SF, 'Config.Streak.graceDays', Config.Streak.graceDays, 0, 30, 1))
    Config.Streak.onMiss = oneOf(SF, 'Config.Streak.onMiss', Config.Streak.onMiss, { 'hold', 'back', 'reset' }, 'hold')

    Config.BonusBackfill = Config.BonusBackfill == true
    Config.Codes = want(SF, 'Config.Codes', Config.Codes, 'table', {})
    Config.Codes.attemptsPerWindow = math.floor(clamp(SF, 'Config.Codes.attemptsPerWindow', Config.Codes.attemptsPerWindow, 1, 100, 5))
    Config.Codes.windowSeconds = math.floor(clamp(SF, 'Config.Codes.windowSeconds', Config.Codes.windowSeconds, 10, 86400, 300))
    Config.AdminAce = want(SF, 'Config.AdminAce', Config.AdminAce, 'string', 'cortexdaily.admin')
    Config.AdminCommand = want(SF, 'Config.AdminCommand', Config.AdminCommand, 'string', 'dailyadmin')
    Config.Webhook = want(SF, 'Config.Webhook', Config.Webhook, 'string', '')
    if Config.Webhook ~= '' and not Config.Webhook:match('^https://') then
        fault(SF, 'Config.Webhook', 'must start with https://; webhook off')
        Config.Webhook = ''
    end
    Config.WebhookClaims = Config.WebhookClaims == true
    Config.Store = want(SF, 'Config.Store', Config.Store, 'table', {})
    Config.Store.showLocked = Config.Store.showLocked ~= false
    Config.Store.nudge = Config.Store.nudge ~= false
    Config.Store.allowWeapons = Config.Store.allowWeapons == true
    Config.Store.remindDays = math.floor(clamp(SF, 'Config.Store.remindDays', Config.Store.remindDays, 0, 30, 3))
    Config.Store.grantCommand = want(SF, 'Config.Store.grantCommand', Config.Store.grantCommand, 'string', 'dailygrant')
    Config.Store.removeCommand = want(SF, 'Config.Store.removeCommand', Config.Store.removeCommand, 'string', 'dailyremove')
    local currency = {}
    for index, name in ipairs(want(SF, 'Config.Store.currencyItems', Config.Store.currencyItems, 'table', { 'money', 'cash', 'black_money', 'dirty_money', 'markedbills' })) do
        if type(name) == 'string' and name ~= '' then
            currency[#currency + 1] = name
        else
            fault(SF, ('Config.Store.currencyItems[%d]'):format(index), 'expected an item name; ignored')
        end
    end
    Config.Store.currencyItems = currency
    Config.Standalone = want(SF, 'Config.Standalone', Config.Standalone, 'table', {})
    if Config.Standalone.money ~= nil and type(Config.Standalone.money) ~= 'function' then
        fault(SF, 'Config.Standalone.money', 'expected a function; ignored')
        Config.Standalone.money = nil
    end

    Config.Display = want('config/shared.lua', 'Config.Display', Config.Display, 'table', {})
    Config.Display.announceSeconds = math.floor(clamp('config/shared.lua', 'Config.Display.announceSeconds', Config.Display.announceSeconds, 5, 120, 15))
    if Config.Display.photos ~= nil and type(Config.Display.photos) ~= 'boolean' then
        fault('config/shared.lua', 'Config.Display.photos', 'expected true or false; using true')
        Config.Display.photos = true
    end
    local folder = Config.Display.imagePath
    if folder ~= nil and folder ~= '' then
        local usable = type(folder) == 'string' and #folder <= 200 and not folder:find('[%s"\'<>\\]')
            and (folder:match('^https://') or folder:match('^nui://[%w%._%-]+/'))
        if not usable then
            fault('config/shared.lua', 'Config.Display.imagePath', 'expected a folder or {name} link starting with nui:// or https://; ignored')
            Config.Display.imagePath = nil
        end
    end

    Rewards = want(RF, 'Rewards', Rewards, 'table', {})
    local days = validDays('Rewards.Days', Rewards.Days)
    if not days then
        Daily.error('%s: Rewards.Days is unusable; daily rewards are off until it is fixed', RF)
        return false, faults
    end
    Daily.days = days

    Config.Cycle = want(SF, 'Config.Cycle', Config.Cycle, 'table', {})
    Config.Cycle.mode = oneOf(SF, 'Config.Cycle.mode', Config.Cycle.mode, { 'loop', 'season' }, 'loop')
    Daily.seasons = {}
    if Config.Cycle.mode == 'season' then
        local seen = {}
        for index, season in ipairs(type(Config.Cycle.seasons) == 'table' and Config.Cycle.seasons or {}) do
            local path = ('Config.Cycle.seasons[%d]'):format(index)
            local start = type(season) == 'table' and parseDate(season.starts)
            if type(season) ~= 'table' or type(season.id) ~= 'string' or not season.id:match('^[%w_%-]+$') or #season.id > 32 then
                fault(SF, path .. '.id', 'needs an id of 1-32 letters, digits, - or _; dropped')
            elseif seen[season.id] then
                fault(SF, path .. '.id', 'duplicate id %s; dropped', season.id)
            elseif not start then
                fault(SF, path .. '.starts', 'needs a date as YYYY-MM-DD; dropped')
            else
                seen[season.id] = true
                local seasonDays = type(Rewards.SeasonDays) == 'table' and Rewards.SeasonDays[season.id]
                local list = seasonDays and validDays(('Rewards.SeasonDays.%s'):format(season.id), seasonDays) or days
                local endDay = start + #list - 1
                if season.ends ~= nil then
                    local parsedEnd = parseDate(season.ends)
                    if not parsedEnd then
                        fault(SF, path .. '.ends', 'needs a date as YYYY-MM-DD; using %d-day length', #list)
                    elseif parsedEnd < start then
                        fault(SF, path .. '.ends', 'must be on or after starts; using %d-day length', #list)
                    else
                        endDay = parsedEnd
                    end
                end
                Daily.seasons[#Daily.seasons + 1] = {
                    id = season.id,
                    name = type(season.name) == 'string' and season.name or season.id,
                    startDay = start,
                    endDay = endDay,
                    days = list,
                }
            end
        end
        table.sort(Daily.seasons, function(a, b) return a.startDay < b.startDay end)
        for i = 2, #Daily.seasons do
            local previous = Daily.seasons[i - 1]
            if previous.endDay + 1 > Daily.seasons[i].startDay then
                fault(SF, 'Config.Cycle.seasons', '%s overlaps %s; the later one starts when the first ends', previous.id, Daily.seasons[i].id)
                local shift = (previous.endDay + 1) - Daily.seasons[i].startDay
                Daily.seasons[i].startDay = previous.endDay + 1
                Daily.seasons[i].endDay = Daily.seasons[i].endDay + shift
            end
        end
        if #Daily.seasons == 0 then
            fault(SF, 'Config.Cycle.seasons', 'no valid season; falling back to loop')
            Config.Cycle.mode = 'loop'
        end
    end

    Daily.tracks, Daily.trackOrder = validTracks(#days)
    return true, faults
end
