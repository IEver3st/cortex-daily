Payout = { handlers = {}, index = {} }

local ICON_HINTS = {
    { 'armou?r', 'shield' }, { 'vest', 'shield' },
    { 'advancedlockpick', 'key' }, { 'lockpick', 'key' }, { 'key', 'key' },
    { 'repair', 'wrench' }, { 'clean', 'wrench' }, { 'tool', 'wrench' },
    { 'bandage', 'plus' }, { 'firstaid', 'plus' }, { 'ifak', 'plus' }, { 'medkit', 'plus' }, { 'pain', 'plus' },
    { 'ammo', 'ammo' },
    { 'water', 'food' }, { 'sandwich', 'food' }, { 'burger', 'food' }, { 'food', 'food' }, { 'cola', 'food' }, { 'coffee', 'food' },
    { 'radio', 'phone' }, { 'phone', 'phone' },
    { 'fuel', 'fuel' }, { 'jerry', 'fuel' },
}

local function iconFor(name)
    local lower = name:lower()
    for _, hint in ipairs(ICON_HINTS) do
        if lower:find(hint[1]) then return hint[2] end
    end
    return 'box'
end

local function accountLabel(account)
    local key = 'account_' .. account
    local text = Strings[key]
    return type(text) == 'string' and text or account
end

function Payout.describe(reward)
    local kind = reward.type
    if kind == 'money' then
        local amount = Daily.commas(reward.amount)
        local label = reward.account == 'cash' and L('reward_money', { amount = amount })
            or L('reward_money_account', { amount = amount, account = accountLabel(reward.account) })
        return reward.label or label, reward.icon or (reward.account == 'bank' and 'bank' or 'money'), label
    elseif kind == 'item' then
        local base = reward.label or Inventory.label(reward.name) or reward.name
        local label = reward.count > 1 and L('reward_item_count', { count = reward.count, label = base }) or L('reward_item', { label = base })
        return label, reward.icon or iconFor(reward.name), label
    elseif kind == 'weapon' then
        local base = reward.label or Inventory.label(reward.name) or reward.name:gsub('^WEAPON_', ''):lower():gsub('^%l', string.upper)
        local label = L('reward_weapon', { label = base })
        return label, reward.icon or 'gun', label
    elseif kind == 'pool' then
        local label = reward.label or L('reward_mystery')
        return label, reward.icon or 'gift', label
    end
    return reward.label, reward.icon or 'star', reward.label
end

function Payout.art(reward, name)
    if reward.image == false then return nil, nil end
    if type(reward.image) == 'string' then return nil, reward.image end
    local kind = reward.type or reward.kind
    if kind == 'item' or kind == 'weapon' then return name or reward.name, nil end
    if kind == 'money' then return 'money', nil end
    return nil, nil
end

function Payout.dayFace(day)
    local first = day.rewards[1]
    if not first then return { label = day.label or '', icon = day.icon or 'gift', summary = '', mystery = false } end
    local label, icon, summary = Payout.describe(first)
    local item, art = Payout.art(first)
    if day.image == false then
        item, art = nil, nil
    elseif type(day.image) == 'string' then
        item, art = nil, day.image
    end
    if #day.rewards > 1 then
        local parts = {}
        for _, reward in ipairs(day.rewards) do
            local _, _, part = Payout.describe(reward)
            parts[#parts + 1] = part
        end
        summary = table.concat(parts, ', ')
    end
    return {
        label = day.label or label,
        icon = day.icon or icon,
        item = item,
        art = art,
        summary = summary,
        mystery = first.type == 'pool',
    }
end

local function assign(prefix, reward)
    reward.key = prefix
    Payout.index[prefix] = reward
    if reward.type == 'pool' then
        for index, entry in ipairs(reward.entries) do assign(('%s.e%d'):format(prefix, index), entry.reward) end
    end
end

function Payout.indexRewards()
    Payout.index = {}
    for step, day in ipairs(Daily.days) do
        for index, reward in ipairs(day.rewards) do assign(('d%d.%d'):format(step, index), reward) end
    end
    for _, season in ipairs(Daily.seasons) do
        if season.days ~= Daily.days then
            for step, day in ipairs(season.days) do
                for index, reward in ipairs(day.rewards) do assign(('s:%s:%d.%d'):format(season.id, step, index), reward) end
            end
        end
    end
    for id, track in pairs(Daily.tracks) do
        for step, reward in pairs(track.days) do assign(('t:%s:%d'):format(id, step), reward) end
    end
end

function Payout.register(name, fn)
    if type(name) ~= 'string' or type(fn) ~= 'function' then return false end
    Payout.handlers[name] = fn
    return true
end

local function roll(pool)
    local total = 0
    for _, entry in ipairs(pool.entries) do total = total + entry.weight end
    local pick = math.random() * total
    for index, entry in ipairs(pool.entries) do
        pick = pick - entry.weight
        if pick <= 0 then return index end
    end
    return #pool.entries
end

local function serial(reward, step, track, pool)
    local label, icon = Payout.describe(reward)
    local line = {
        kind = reward.type, key = reward.key, step = step, track = track, pool = pool,
        label = label, icon = icon, status = 'reserved', attempts = 0,
    }
    if reward.image ~= nil then line.image = reward.image end
    if reward.type == 'money' then
        line.amount, line.account = reward.amount, reward.account
    elseif reward.type == 'item' then
        line.name, line.count, line.metadata = reward.name, reward.count, reward.metadata
        line.base, line.mark = reward.label, reward.icon
    elseif reward.type == 'weapon' then
        line.name, line.ammo = reward.name, reward.ammo
    elseif reward.type == 'custom' then
        line.event = reward.event
        line.export = reward.export
        line.handler = reward.handler
        line.data = type(reward.data) == 'table' and reward.data or nil
    end
    return line
end

function Payout.lines(entries, rolls)
    local lines, money, items = {}, {}, {}
    for position, entry in ipairs(entries) do
        local reward, pool = entry.reward, nil
        if reward.type == 'pool' then
            pool = reward.label
            local rollKey = ('%s:%d'):format(reward.key or 'pool', position)
            local index = tonumber(rolls[rollKey])
            if not index or not reward.entries[index] then
                index = roll(reward)
                rolls[rollKey] = index
            end
            reward = reward.entries[index].reward
        end
        local line = serial(reward, entry.step, entry.track, pool)
        if line.kind == 'money' and not pool then
            local mergeKey = ('%s:%s'):format(line.track or '', line.account)
            local existing = money[mergeKey]
            if existing then
                existing.amount = existing.amount + line.amount
                existing.label = select(1, Payout.describe({ type = 'money', amount = existing.amount, account = existing.account }))
                existing.merged = true
            else
                money[mergeKey] = line
                lines[#lines + 1] = line
            end
        elseif line.kind == 'item' and not pool and line.track and not line.metadata then
            local mergeKey = ('%s:%s:%s'):format(line.track, line.name, line.base or '')
            local existing = items[mergeKey]
            if existing then
                existing.count = existing.count + line.count
                existing.label = select(1, Payout.describe({ type = 'item', name = existing.name, count = existing.count, label = existing.base, icon = existing.mark }))
                existing.merged = true
            else
                items[mergeKey] = line
                lines[#lines + 1] = line
            end
        else
            lines[#lines + 1] = line
        end
    end
    for index, line in ipairs(lines) do
        line.n = index
        line.base, line.mark = nil, nil
        if line.merged then line.key, line.merged = nil, nil end
    end
    return lines
end

function Payout.roomFor(src, lines)
    for _, line in ipairs(lines) do
        if line.kind == 'item' and Inventory.name ~= 'none' and not Inventory.canCarry(src, line.name, line.count, false) then
            return false, line.label
        end
        if line.kind == 'weapon' and Inventory.name ~= 'none' and not Inventory.canCarry(src, line.name, 1, true) then
            return false, line.label
        end
    end
    return true
end

local function custom(src, line, context)
    local reward = line.key and Payout.index[line.key]
    local fn
    if reward and type(reward.run) == 'function' then
        fn = reward.run
    elseif line.handler then
        fn = Payout.handlers[line.handler]
        if not fn then return 'owed', 'handler_missing' end
    elseif line.export then
        local resource, name = line.export[1], line.export[2]
        if GetResourceState(resource) ~= 'started' then return 'owed', resource .. '_stopped' end
        local target = exports[resource]
        fn = function(...) return target[name](target, ...) end
    elseif line.event then
        TriggerEvent(line.event, src, context)
        return 'paid', 'event'
    else
        return 'unpayable', 'custom_missing'
    end
    local ok, result = pcall(fn, src, context)
    if not ok then return 'uncertain', tostring(result) end
    if result == true then return 'paid' end
    if result == false then return 'owed', 'handler' end
    return 'uncertain', 'handler_returned_' .. type(result)
end

function Payout.pay(src, identity, day, line)
    local operationId = ('cortex-daily:%s:%d:%d'):format(identity, day, line.n)
    local reason = ('cortex-daily day %d'):format(line.step or 0)
    local status, detail
    if line.kind == 'money' then
        status, detail = Framework.addMoney(src, line.account, line.amount, reason, operationId)
    elseif line.kind == 'item' then
        status, detail = Inventory.addItem(src, line.name, line.count, line.metadata)
    elseif line.kind == 'weapon' then
        status, detail = Inventory.addWeapon(src, line.name, line.ammo or 0)
    elseif line.kind == 'custom' then
        status, detail = custom(src, line, {
            identity = identity, day = day, step = line.step, track = line.track,
            operationId = operationId, data = line.data, label = line.label,
        })
    else
        status, detail = 'unpayable', 'unknown_kind'
    end
    line.attempts = (line.attempts or 0) + 1
    line.status, line.detail = status, detail
    return status, detail
end

local function seenList(seen)
    local list = {}
    for name in pairs(seen) do list[#list + 1] = name end
    return list
end

function Payout.checkItems()
    if Inventory.name == 'none' then
        local hasItems = false
        for key, reward in pairs(Payout.index) do
            if reward.type == 'item' then
                hasItems = true
                Daily.warn('%s pays item %s but there is no inventory; that line is skipped', key, reward.name)
            end
        end
        return not hasItems
    end
    local missing, seen = {}, {}
    for key, reward in pairs(Payout.index) do
        if (reward.type == 'item' or reward.type == 'weapon') and not seen[reward.name] then
            seen[reward.name] = true
            if Inventory.known(reward.name) == false then missing[#missing + 1] = ('%s (%s)'):format(reward.name, key) end
        end
    end
    table.sort(missing)
    if #missing > 0 and #missing == #seenList(seen) and Inventory.name == 'ox_inventory'
        and GetResourceMetadata('ox_inventory', 'cortex_inventory_bridge', 0) == '1' then
        Daily.warn('ox_inventory is the cortex-inventory bridge and refused every item lookup: add %s to trustedResources in cortex-inventory/config/suite-trust.lua, then restart the server', Daily.resource)
    elseif #missing > 0 then
        Daily.warn('%s does not know these reward items: %s', Inventory.name, table.concat(missing, ', '))
    end
    return #missing == 0
end
