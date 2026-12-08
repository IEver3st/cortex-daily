local function Money(amount, account, extra)
    local reward = { type = 'money', amount = amount, account = account or 'cash' }
    for k, v in pairs(extra or {}) do reward[k] = v end
    return reward
end

local function Item(name, count, extra)
    local reward = { type = 'item', name = name, count = count or 1 }
    for k, v in pairs(extra or {}) do reward[k] = v end
    return reward
end

local function Weapon(name, ammo, extra)
    local reward = { type = 'weapon', name = name, ammo = ammo or 0 }
    for k, v in pairs(extra or {}) do reward[k] = v end
    return reward
end

local function Mystery(label, entries, extra)
    local reward = { type = 'pool', label = label, entries = entries }
    for k, v in pairs(extra or {}) do reward[k] = v end
    return reward
end

local function Custom(definition)
    definition.type = 'custom'
    return definition
end

Rewards = {}

Rewards.Days = {
    { reward = Money(500) },
    { reward = Item('water', 2) },
    { reward = Item('bandage', 3) },
    { reward = Money(750) },
    { reward = Item('lockpick', 2) },
    { reward = Item('sandwich', 2) },
    { reward = Money(5000, 'bank'), milestone = true },
    { reward = Item('repairkit', 1) },
    { reward = Money(1000) },
    { reward = Item('painkillers', 2) },
    { reward = Item('radio', 1) },
    { reward = Item('armour', 1, { label = 'Armour vest', icon = 'shield' }) },
    { reward = Money(1250) },
    { reward = Mystery('Mystery crate', {
        { weight = 50, reward = Money(2500) },
        { weight = 30, reward = Item('advancedlockpick', 2) },
        { weight = 15, reward = Item('ifaks', 2) },
        { weight = 5, reward = Money(15000, 'bank') },
    }), milestone = true },
    { reward = Item('firstaid', 2) },
    { reward = Money(1500) },
    { reward = Item('cleaningkit', 2) },
    { reward = Item('burger', 3) },
    { reward = Money(1750) },
    { reward = Item('ammo-9', 2, { label = 'Pistol ammo', icon = 'ammo' }) },
    { reward = Money(10000, 'bank'), milestone = true },
    { reward = Item('water', 3) },
    { reward = Item('repairkit', 2) },
    { reward = Money(2000) },
    { reward = Item('ifaks', 2) },
    { reward = Item('advancedlockpick', 1) },
    { reward = Money(2500) },
    { reward = Weapon('WEAPON_PISTOL', 24, { label = 'Pistol' }), milestone = true },
    { reward = Item('armour', 2, { label = 'Armour vests', icon = 'shield' }) },
    { reward = Money(25000, 'bank', { label = 'Month bonus' }), milestone = true },
}

Rewards.Tracks = {
    supporter = {
        label = 'Supporter',
        color = '#ab9cf2',
        icon = 'heart',
        unlock = {
            ace = 'cortexdaily.track.supporter',
            groups = {},
            codes = true,
        },
        sell = false,
        every = Item('bandage', 1),
        days = {
            [7] = Item('repairkit', 2),
            [14] = Item('armour', 1, { label = 'Armour vest', icon = 'shield' }),
            [21] = Item('advancedlockpick', 2),
            [28] = Item('armour', 2, { label = 'Armour vests', icon = 'shield' }),
            [30] = Item('ifaks', 5),
        },
    },
    responders = {
        label = 'Responders',
        color = '#8fc3ec',
        icon = 'plus',
        unlock = {
            groups = { police = 0, ambulance = 0 },
        },
        backfill = false,
        days = {
            [7] = Item('ifaks', 3),
            [14] = Item('firstaid', 3),
            [21] = Item('ifaks', 3),
            [28] = Item('firstaid', 3),
        },
    },
}

Rewards.SeasonDays = {
    ['winter-2026'] = {
        { reward = Money(750) },
        { reward = Item('water', 3) },
        { reward = Item('bandage', 3) },
        { reward = Money(1000) },
        { reward = Item('lockpick', 2) },
        { reward = Item('sandwich', 3) },
        { reward = Money(5000, 'bank'), milestone = true },
        { reward = Item('repairkit', 2) },
        { reward = Money(1500) },
        { reward = Item('painkillers', 3) },
        { reward = Item('armour', 1, { label = 'Armour vest', icon = 'shield' }) },
        { reward = Mystery('Holiday crate', {
            { weight = 45, reward = Money(5000) },
            { weight = 30, reward = Item('advancedlockpick', 2) },
            { weight = 18, reward = Item('ifaks', 3) },
            { weight = 7, reward = Money(15000, 'bank') },
        }), milestone = true },
        { reward = Item('firstaid', 2) },
        { reward = Money(2000) },
        { reward = Item('cleaningkit', 2) },
        { reward = Item('burger', 3) },
        { reward = Item('ammo-9', 2, { label = 'Pistol ammo', icon = 'ammo' }) },
        { reward = Money(10000, 'bank'), milestone = true },
        { reward = Item('ifaks', 3) },
        { reward = Item('armour', 2, { label = 'Armour vests', icon = 'shield' }) },
        { reward = Money(25000, 'bank', { label = 'Winter finale' }), milestone = true },
    },
}

Rewards.Examples = {
    carWash = Custom({
        label = 'Free car wash',
        icon = 'car',
        event = 'my-carwash:server:grantVoucher',
    }),
    title = Custom({
        label = 'Regular title',
        icon = 'star',
        run = function(source, context)
            return true
        end,
    }),
}
