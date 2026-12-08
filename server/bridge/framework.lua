Framework = { name = 'standalone' }

local function started(resource)
    return GetResourceState(resource) == 'started'
end

local function license(src)
    return GetPlayerIdentifierByType(tostring(src), 'license2') or GetPlayerIdentifierByType(tostring(src), 'license')
end

local ESX, QBCore

local adapters = {}

adapters.qbox = {
    resource = 'qbx_core',
    player = function(src) return exports.qbx_core:GetPlayer(src) end,
    character = function(src)
        local player = exports.qbx_core:GetPlayer(src)
        return player and player.PlayerData and player.PlayerData.citizenid or nil
    end,
    addMoney = function(src, account, amount, reason, operationId)
        local ok, receipt = exports.qbx_core:AddMoney(src, account, amount, reason, operationId)
        if ok then return 'paid' end
        if type(receipt) == 'table' and (receipt.status == 'unknown' or receipt.durable == false) then
            return 'uncertain', tostring(receipt.code or receipt.status)
        end
        return 'owed', type(receipt) == 'table' and tostring(receipt.code or receipt.status) or 'rejected'
    end,
    hasGroup = function(src, groups)
        return exports.qbx_core:HasGroup(src, groups) == true
    end,
    loaded = 'QBCore:Server:PlayerLoaded',
    unloaded = 'QBCore:Server:OnPlayerUnload',
    loadedSource = function(player) return player and player.PlayerData and player.PlayerData.source end,
}

adapters.qbcore = {
    resource = 'qb-core',
    init = function() QBCore = exports['qb-core']:GetCoreObject() end,
    player = function(src) return QBCore.Functions.GetPlayer(src) end,
    character = function(src)
        local player = QBCore.Functions.GetPlayer(src)
        return player and player.PlayerData and player.PlayerData.citizenid or nil
    end,
    addMoney = function(src, account, amount, reason)
        local player = QBCore.Functions.GetPlayer(src)
        if not player then return 'owed', 'offline' end
        local ok = player.Functions.AddMoney(account, amount, reason)
        if ok then return 'paid' end
        return 'owed', 'rejected'
    end,
    hasGroup = function(src, groups)
        local player = QBCore.Functions.GetPlayer(src)
        if not player then return false end
        local data = player.PlayerData
        for name, minimum in pairs(groups) do
            if data.job and data.job.name == name and (data.job.grade and data.job.grade.level or 0) >= minimum then return true end
            if data.gang and data.gang.name == name and (data.gang.grade and data.gang.grade.level or 0) >= minimum then return true end
        end
        return false
    end,
    loaded = 'QBCore:Server:PlayerLoaded',
    unloaded = 'QBCore:Server:OnPlayerUnload',
    loadedSource = function(player) return player and player.PlayerData and player.PlayerData.source end,
    items = function() return QBCore.Shared.Items end,
}

local ESX_ACCOUNTS = { cash = 'money' }

adapters.esx = {
    resource = 'es_extended',
    init = function() ESX = exports.es_extended:getSharedObject() end,
    character = function(src)
        local player = ESX.GetPlayerFromId(src)
        return player and player.identifier or nil
    end,
    addMoney = function(src, account, amount, reason)
        local player = ESX.GetPlayerFromId(src)
        if not player then return 'owed', 'offline' end
        local name = ESX_ACCOUNTS[account] or account
        if player.getAccount and not player.getAccount(name) then return 'unpayable', 'no_account_' .. name end
        local ok, result = pcall(player.addAccountMoney, name, amount, reason)
        if not ok then return 'uncertain', tostring(result) end
        if result ~= false then return 'paid' end
        return 'owed', 'rejected'
    end,
    hasGroup = function(src, groups)
        local player = ESX.GetPlayerFromId(src)
        if not player then return false end
        local job = player.job
        for name, minimum in pairs(groups) do
            if job and job.name == name and (tonumber(job.grade) or 0) >= minimum then return true end
            if player.getGroup and player.getGroup() == name then return true end
        end
        return false
    end,
    loaded = 'esx:playerLoaded',
    unloaded = 'esx:playerLogout',
    loadedSource = function(playerId) return playerId end,
    player = function(src) return ESX.GetPlayerFromId(src) end,
}

adapters.ox = {
    resource = 'ox_core',
    character = function(src)
        local player = exports.ox_core:GetPlayer(src)
        local charId = player and player.charId
        return charId and ('ox:' .. tostring(charId)) or nil
    end,
    addMoney = function(src, account, amount, reason)
        if account == 'cash' or account == 'money' then
            if not started('ox_inventory') then return 'unpayable', 'ox_inventory' end
            local ok, response = exports.ox_inventory:AddItem(src, 'money', amount)
            if ok then return 'paid' end
            return 'owed', tostring(response or 'rejected')
        end
        local player = exports.ox_core:GetPlayer(src)
        if not player or not player.charId then return 'owed', 'offline' end
        local found = exports.ox_core:GetCharacterAccount(player.charId)
        if not found or not found.accountId then return 'owed', 'no_account' end
        local result = exports.ox_core:CallAccount(found.accountId, 'addBalance', { amount = amount, message = reason })
        if type(result) == 'table' and result.success == true then return 'paid' end
        return 'owed', type(result) == 'table' and tostring(result.message) or 'rejected'
    end,
    hasGroup = function(src, groups)
        local result = exports.ox_core:CallPlayer(src, 'getGroup', groups)
        return type(result) == 'table' and result[1] ~= nil
    end,
    loaded = 'ox:playerLoaded',
    unloaded = 'ox:playerLogout',
    loadedSource = function(source) return source end,
}

adapters.standalone = {
    character = function() return nil end,
    addMoney = function(src, account, amount, reason, operationId)
        local handler = Config.Standalone.money
        if not handler then return 'unpayable', 'no_money_handler' end
        local ok, result = pcall(handler, src, account, amount, { reason = reason, operationId = operationId })
        if not ok then return 'uncertain', tostring(result) end
        if result == true then return 'paid' end
        if result == false then return 'owed', 'handler' end
        return 'uncertain', 'handler_returned_' .. type(result)
    end,
    hasGroup = function() return false end,
}

local active = adapters.standalone

function Framework.detect()
    local chosen = Config.Framework
    if chosen == 'auto' then
        if started('qbx_core') then chosen = 'qbox'
        elseif started('qb-core') then chosen = 'qbcore'
        elseif started('es_extended') then chosen = 'esx'
        elseif started('ox_core') then chosen = 'ox'
        else chosen = 'standalone' end
    end
    local adapter = adapters[chosen]
    if adapter.resource and not started(adapter.resource) then
        Daily.warn('Config.Framework is %s but %s is not started; using standalone', chosen, adapter.resource)
        chosen, adapter = 'standalone', adapters.standalone
    end
    if adapter.init then
        local ok, err = pcall(adapter.init)
        if not ok then
            Daily.warn('%s bridge failed to start (%s); using standalone', chosen, tostring(err))
            chosen, adapter = 'standalone', adapters.standalone
        end
    end
    Framework.name = chosen
    active = adapter
    return chosen
end

function Framework.identity(src)
    src = tonumber(src)
    if not src or src <= 0 or not GetPlayerName(src) then return nil end
    if Config.Identity == 'license' or Framework.name == 'standalone' then
        local id = license(src)
        return id and id:sub(1, 64) or nil
    end
    local ok, id = pcall(active.character, src)
    if not ok or id == nil then return nil end
    return tostring(id):sub(1, 64)
end

function Framework.addMoney(src, account, amount, reason, operationId)
    local ok, status, detail = pcall(active.addMoney, src, account, amount, reason, operationId)
    if not ok then return 'uncertain', tostring(status) end
    return status, detail
end

function Framework.hasGroup(src, groups)
    if not groups then return false end
    local ok, result = pcall(active.hasGroup, src, groups)
    return ok and result == true
end

function Framework.player(src)
    return active.player and active.player(src) or nil
end

function Framework.sharedItems()
    if active.items then
        local ok, items = pcall(active.items)
        if ok then return items end
    end
    return nil
end

function Framework.esx()
    return ESX
end

function Framework.listen(onLoaded, onUnloaded)
    if active.loaded then
        AddEventHandler(active.loaded, function(...)
            local src = tonumber(active.loadedSource(...))
            if src then onLoaded(src) end
        end)
    end
    if active.unloaded then
        AddEventHandler(active.unloaded, function(src)
            src = tonumber(src)
            if src then onUnloaded(src) end
        end)
    end
end
