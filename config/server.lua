Config = Config or {}

Config.Framework = GetConvar('cortex_daily_framework', 'auto')
Config.Inventory = GetConvar('cortex_daily_inventory', 'auto')
Config.Storage = GetConvar('cortex_daily_storage', 'auto')
Config.Identity = 'character'

Config.Playtime = {
    minutesToUnlock = 15,
    afkAfterMinutes = 10,
    afkMoveMetres = 1.0,
    afkTurnDegrees = 15.0,
}

Config.Day = {
    resetHour = 6,
    utcOffsetHours = 0,
}

Config.Streak = {
    graceDays = 1,
    onMiss = 'hold',
}

Config.Cycle = {
    mode = 'loop',
    seasons = {
        { id = 'winter-2026', name = 'Winter Run', starts = '2026-12-14', ends = '2027-01-06' },
    },
}

Config.BonusBackfill = true

Config.Codes = {
    attemptsPerWindow = 5,
    windowSeconds = 300,
}

Config.Store = {
    showLocked = false,
    nudge = false,
    remindDays = 3,
    allowWeapons = false,
    currencyItems = { 'money', 'cash', 'black_money', 'dirty_money', 'markedbills' },
    grantCommand = 'dailygrant',
    removeCommand = 'dailyremove',
}

Config.AdminAce = 'cortexdaily.admin'
Config.AdminCommand = 'dailyadmin'

Config.Webhook = GetConvar('cortex_daily_webhook', '')
Config.WebhookClaims = false

Config.Standalone = {
    money = nil,
}
