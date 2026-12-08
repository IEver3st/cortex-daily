Clock = {}

local function shifted(now)
    return (now or Daily.now()) + math.floor(Config.Day.utcOffsetHours * 3600) - Config.Day.resetHour * 3600
end

function Clock.today(now)
    return math.floor(shifted(now) / 86400)
end

function Clock.secondsToReset(now)
    local into = shifted(now) % 86400
    return 86400 - into
end

function Clock.date(epochDay)
    local stamp = epochDay * 86400
    return os.date('!%Y-%m-%d', stamp)
end

function Clock.season(day)
    if Config.Cycle.mode ~= 'season' then return nil end
    local current
    for _, season in ipairs(Daily.seasons) do
        if season.startDay <= day then current = season end
    end
    return current
end

function Clock.upcomingSeason(day)
    if Config.Cycle.mode ~= 'season' then return nil end
    for _, season in ipairs(Daily.seasons) do
        if season.startDay > day then return season end
    end
    return nil
end

function Clock.cycle(day)
    local season = Clock.season(day)
    if season then
        local endDay = season.endDay or (season.startDay + #season.days - 1)
        local ended = day > endDay
        return {
            key = 's:' .. season.id,
            days = season.days,
            name = season.name,
            season = season,
            ended = ended,
        }
    end
    if Config.Cycle.mode == 'season' then
        local upcoming = Clock.upcomingSeason(day)
        return { key = 's:none', days = upcoming and upcoming.days or Daily.days, name = upcoming and upcoming.name or '', waiting = true, upcoming = upcoming }
    end
    return { key = ('loop:%d'):format(#Daily.days), days = Daily.days, name = '' }
end
