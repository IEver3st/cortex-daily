Daily = {}
Daily.resource = GetCurrentResourceName()

function Daily.log(message, ...)
    print(('[%s] ' .. message):format(Daily.resource, ...))
end

function Daily.warn(message, ...)
    print(('^3[%s] ' .. message .. '^7'):format(Daily.resource, ...))
end

function Daily.error(message, ...)
    print(('^1[%s] ' .. message .. '^7'):format(Daily.resource, ...))
end

function Daily.commas(amount)
    local text = tostring(math.floor(tonumber(amount) or 0))
    local sign, digits = text:match('^(-?)(%d+)$')
    if not digits then return text end
    local grouped = digits:reverse():gsub('(%d%d%d)', '%1,'):reverse():gsub('^,', '')
    return sign .. grouped
end

function Daily.copy(value)
    if type(value) ~= 'table' then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = Daily.copy(v) end
    return out
end

function Daily.now()
    return os.time()
end

local locks = {}

function Daily.withLock(key, fn)
    if locks[key] then return false, 'busy' end
    locks[key] = true
    local ok, a, b, c = pcall(fn)
    locks[key] = nil
    if not ok then
        Daily.error('%s failed: %s', key, tostring(a))
        return false, 'error'
    end
    return a, b, c
end

function Daily.isLocked(key)
    return locks[key] == true
end
