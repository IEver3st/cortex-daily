Inventory = { name = 'none' }

local function started(resource)
    return GetResourceState(resource) == 'started'
end

local adapters = {}

adapters.ox_inventory = {
    resource = 'ox_inventory',
    definition = function(name)
        local item = exports.ox_inventory:Items(name)
        if type(item) ~= 'table' and name:upper():match('^WEAPON_') then item = exports.ox_inventory:Items(name:upper()) end
        return type(item) == 'table' and item or nil
    end,
    canCarry = function(src, name, count)
        return exports.ox_inventory:CanCarryItem(src, name, count) == true
    end,
    addItem = function(src, name, count, metadata)
        local ok, response = exports.ox_inventory:AddItem(src, name, count, metadata)
        if ok then return 'paid' end
        return 'owed', tostring(response or 'rejected')
    end,
    addWeapon = function(src, name, ammo)
        local ok, response = exports.ox_inventory:AddItem(src, name, 1, ammo > 0 and { ammo = ammo } or nil)
        if ok then return 'paid' end
        return 'owed', tostring(response or 'rejected')
    end,
    canCarryWeapon = function(src, name)
        return exports.ox_inventory:CanCarryItem(src, name, 1) == true
    end,
}

local function qbCanAdd(src, name, count)
    local ok, result = pcall(function() return exports['qb-inventory']:CanAddItem(src, name:lower(), count) end)
    if ok then return result == true end
    return true
end

local function qbAdd(src, name, count, metadata)
    local ok, result = pcall(function() return exports['qb-inventory']:AddItem(src, name:lower(), count, false, metadata, 'cortex-daily') end)
    if not ok then
        if GetResourceState('qb-inventory') ~= 'started' then return 'owed', 'inventory_stopped' end
        if not tostring(result):find('No such export', 1, true) then return 'uncertain', tostring(result) end
        local player = Framework.player(src)
        if not player then return 'owed', 'offline' end
        if not player.Functions or type(player.Functions.AddItem) ~= 'function' then return 'owed', 'no_add_item' end
        ok, result = pcall(player.Functions.AddItem, name:lower(), count, false, metadata)
        if not ok then return 'uncertain', tostring(result) end
    end
    if result then return 'paid' end
    return 'owed', 'rejected'
end

adapters['qb-inventory'] = {
    resource = 'qb-inventory',
    definition = function(name)
        local items = Framework.sharedItems()
        local item = items and items[name:lower()]
        return type(item) == 'table' and item or nil
    end,
    canCarry = function(src, name, count)
        return qbCanAdd(src, name, count)
    end,
    addItem = function(src, name, count, metadata)
        return qbAdd(src, name, count, metadata or false)
    end,
    addWeapon = function(src, name, ammo)
        return qbAdd(src, name, 1, { ammo = ammo, quality = 100 })
    end,
    canCarryWeapon = function(src, name)
        return qbCanAdd(src, name, 1)
    end,
}

adapters.esx = {
    definition = function(name)
        local ESX = Framework.esx()
        if not ESX then return nil end
        if name:upper():match('^WEAPON_') then
            local label = ESX.GetWeaponLabel and ESX.GetWeaponLabel(name:upper())
            return label and { label = label } or nil
        end
        local item = ESX.Items and ESX.Items[name]
        return type(item) == 'table' and item or nil
    end,
    canCarry = function(src, name, count)
        local player = Framework.player(src)
        return player ~= nil and player.canCarryItem(name, count) == true
    end,
    addItem = function(src, name, count)
        local player = Framework.player(src)
        if not player then return 'owed', 'offline' end
        if player.addInventoryItem(name, count) == false then return 'owed', 'rejected' end
        return 'paid'
    end,
    addWeapon = function(src, name, ammo)
        local player = Framework.player(src)
        if not player then return 'owed', 'offline' end
        if player.hasWeapon and player.hasWeapon(name) then
            if ammo > 0 and player.addWeaponAmmo then player.addWeaponAmmo(name, ammo) end
            return 'paid', 'already_owned'
        end
        player.addWeapon(name, ammo)
        return 'paid'
    end,
    canCarryWeapon = function() return true end,
}

adapters.none = {
    definition = function() return nil end,
    canCarry = function() return true end,
    addItem = function() return 'unpayable', 'no_inventory' end,
    addWeapon = function(src, name, ammo)
        local ped = GetPlayerPed(src)
        if ped == 0 then return 'owed', 'no_ped' end
        GiveWeaponToPed(ped, joaat(name), ammo, false, false)
        return 'paid', 'not_persistent'
    end,
    canCarryWeapon = function() return true end,
}

local active = adapters.none

function Inventory.detect()
    local chosen = Config.Inventory
    if chosen == 'auto' then
        if started('ox_inventory') then chosen = 'ox_inventory'
        elseif started('qb-inventory') then chosen = 'qb-inventory'
        elseif Framework.name == 'esx' then chosen = 'esx'
        else chosen = 'none' end
    end
    local adapter = adapters[chosen]
    if adapter.resource and not started(adapter.resource) then
        Daily.warn('Config.Inventory is %s but %s is not started; items cannot be paid', chosen, adapter.resource)
        chosen, adapter = 'none', adapters.none
    end
    if chosen == 'esx' and Framework.name ~= 'esx' then
        Daily.warn('Config.Inventory is esx but the framework is %s; items cannot be paid', Framework.name)
        chosen, adapter = 'none', adapters.none
    end
    Inventory.name = chosen
    active = adapter
    return chosen
end

function Inventory.definition(name)
    local ok, item = pcall(active.definition, name)
    return ok and item or nil
end

function Inventory.known(name)
    if Inventory.name == 'none' then return nil end
    return Inventory.definition(name) ~= nil
end

function Inventory.label(name)
    local item = Inventory.definition(name)
    return item and type(item.label) == 'string' and item.label or nil
end

function Inventory.canCarry(src, name, count, weapon)
    local ok, result
    if weapon then
        ok, result = pcall(active.canCarryWeapon, src, name)
    else
        ok, result = pcall(active.canCarry, src, name, count)
    end
    return ok and result == true
end

function Inventory.addItem(src, name, count, metadata)
    local ok, status, detail = pcall(active.addItem, src, name, count, metadata)
    if not ok then return 'uncertain', tostring(status) end
    return status, detail
end

function Inventory.addWeapon(src, name, ammo)
    local ok, status, detail = pcall(active.addWeapon, src, name, ammo)
    if not ok then return 'uncertain', tostring(status) end
    return status, detail
end
