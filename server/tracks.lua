Tracks = {}

local ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'
local attempts = {}

function Tracks.normaliseCode(code)
    if type(code) ~= 'string' then return nil end
    code = code:upper():gsub('[^%w%-]', '')
    if #code < 4 or #code > 32 then return nil end
    return code
end

function Tracks.generateCode()
    local parts = {}
    for i = 1, 8 do
        local index = math.random(1, #ALPHABET)
        parts[i] = ALPHABET:sub(index, index)
    end
    return table.concat(parts, '', 1, 4) .. '-' .. table.concat(parts, '', 5, 8)
end

function Tracks.grantValid(grant, now)
    return grant ~= nil and ((grant.expires or 0) == 0 or grant.expires > (now or Daily.now()))
end

function Tracks.active(src, identity, grants)
    local list, now = {}, Daily.now()
    for _, id in ipairs(Daily.trackOrder) do
        local track = Daily.tracks[id]
        local unlock = track.unlock
        local on = Tracks.grantValid(grants and grants[id], now)
        if not on and unlock.ace and src and IsPlayerAceAllowed(tostring(src), unlock.ace) then on = true end
        if not on and unlock.groups and src and Framework.hasGroup(src, unlock.groups) then on = true end
        if not on and unlock.check then
            local ok, result = pcall(unlock.check, src, identity)
            on = ok and result == true
        end
        if on then list[#list + 1] = track end
    end
    return list
end

function Tracks.grant(identity, trackId, days, source)
    if not Daily.tracks[trackId] then return false, 'unknown_track' end
    days = math.max(0, math.floor(tonumber(days) or 0))
    local grants = Storage.tracks(identity) or {}
    local existing = grants[trackId]
    local expires = 0
    if days > 0 then
        if existing and (existing.expires or 0) == 0 then
            expires = 0
        else
            local base = math.max(existing and existing.expires or 0, Daily.now())
            expires = base + days * 86400
        end
    end
    if not Storage.setTrack(identity, trackId, expires, tostring(source):sub(1, 48)) then return false, 'storage' end
    return true, expires
end

function Tracks.revoke(identity, trackId)
    if not Daily.tracks[trackId] then return false, 'unknown_track' end
    return Storage.deleteTrack(identity, trackId), nil
end

function Tracks.throttled(src)
    local now = Daily.now()
    local entry = attempts[src]
    if not entry or now - entry.since >= Config.Codes.windowSeconds then
        entry = { since = now, count = 0 }
        attempts[src] = entry
    end
    entry.count = entry.count + 1
    return entry.count > Config.Codes.attemptsPerWindow
end

function Tracks.forget(src)
    attempts[src] = nil
end

function Tracks.redeem(identity, rawCode)
    local code = Tracks.normaliseCode(rawCode)
    if not code then return false, 'bad' end
    local record = Storage.getCode(code)
    if not record then return false, 'bad' end
    local track = Daily.tracks[record.track]
    if not track or not track.unlock.codes then return false, 'bad' end
    if (record.expires or 0) > 0 and record.expires <= Daily.now() then return false, 'bad' end
    local ok, reason = Storage.redeem(code, identity)
    if not ok then return false, reason == 'used' and 'used' or 'bad' end
    local granted, expires = Tracks.grant(identity, record.track, record.days, 'code:' .. code)
    if not granted then
        Storage.unredeem(code, identity)
        return false, 'bad'
    end
    return true, track, expires, code
end

function Tracks.createCode(trackId, days, maxUses, validDays, by, wanted)
    if not Daily.tracks[trackId] then return false, 'unknown_track' end
    local record = {
        track = trackId,
        days = math.max(0, math.floor(tonumber(days) or 0)),
        maxUses = math.max(0, math.floor(tonumber(maxUses) or 1)),
        expires = (tonumber(validDays) or 0) > 0 and Daily.now() + math.floor(tonumber(validDays) * 86400) or 0,
        createdBy = tostring(by):sub(1, 64),
    }
    if wanted then
        record.code = Tracks.normaliseCode(wanted)
        if not record.code then return false, 'bad_code' end
        if not Storage.createCode(record) then return false, 'exists' end
        return true, record
    end
    for _ = 1, 5 do
        record.code = Tracks.generateCode()
        if Storage.createCode(record) then return true, record end
    end
    return false, 'storage'
end
