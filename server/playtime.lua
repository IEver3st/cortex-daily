Playtime = {}

local function sample(src)
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 or not DoesEntityExist(ped) then return nil end
    local vehicle = GetVehiclePedIsIn(ped, false)
    if vehicle ~= 0 and GetPedInVehicleSeat(vehicle, -1) ~= ped then
        return { passenger = true }
    end
    local coords = GetEntityCoords(ped)
    return { x = coords.x, y = coords.y, z = coords.z, h = GetEntityHeading(ped) }
end

local function moved(before, now)
    if not before or not now or before.passenger or now.passenger then return false end
    local dx, dy, dz = now.x - before.x, now.y - before.y, now.z - before.z
    if dx * dx + dy * dy + dz * dz >= Config.Playtime.afkMoveMetres ^ 2 then return true end
    local turn = math.abs(now.h - before.h) % 360
    if turn > 180 then turn = 360 - turn end
    return turn >= Config.Playtime.afkTurnDegrees
end

local function credit(session)
    local window = Config.Playtime.afkAfterMinutes
    local now = sample(session.src)
    if not now then return 0 end
    if window == 0 then
        session.last = now
        return 1
    end
    local active = moved(session.last, now)
    if not now.passenger then session.last = now end
    local still = session.still or 0
    if active then
        session.still = 0
        return still >= 0 and still + 1 or 1
    end
    if still >= 0 then
        still = still + 1
        session.still = still >= window and -1 or still
    end
    return 0
end

local function tick()
    local today = Clock.today()
    for _, session in ipairs(Progress.list()) do
        if Progress.sessions[session.src] == session and Progress.canEarn(session.data, today) then
            local minutes = credit(session)
            session.afk = session.still == -1
            if minutes > 0 then Progress.addMinutes(session, minutes) end
        end
    end
end

function Playtime.start()
    if Playtime.running then return end
    Playtime.running = true
    CreateThread(function()
        while Playtime.running do
            Wait(60000)
            local ok, err = pcall(tick)
            if not ok then Daily.error('playtime tick failed: %s', tostring(err)) end
        end
    end)
end
