Images = {}

local DISPLAY = Config.Display or {}
local ENABLED = DISPLAY.photos ~= false
local MAX = 300

local function usable(folder)
    return type(folder) == 'string' and #folder <= 200 and not folder:find('[%s"\'<>\\]')
        and (folder:match('^https://') ~= nil or folder:match('^nui://[%w%._%-]+/') ~= nil)
end

local CUSTOM = usable(DISPLAY.imagePath) and DISPLAY.imagePath or nil

local FOLDERS = {
    { 'qb-inventory', 'nui://qb-inventory/html/images/' },
    { 'ps-inventory', 'nui://ps-inventory/html/images/' },
    { 'lj-inventory', 'nui://lj-inventory/html/images/' },
    { 'qs-inventory', 'nui://qs-inventory/html/images/' },
    { 'codem-inventory', 'nui://codem-inventory/html/itemimages/' },
    { 'origen_inventory', 'nui://origen_inventory/html/images/' },
    { 'tgiann-inventory', 'nui://inventory_images/images/' },
    { 'esx_inventoryhud', 'nui://esx_inventoryhud/html/img/items/' },
}

local cache = {}

local function started(resource)
    return GetResourceState(resource) == 'started'
end

local function linked(value)
    return type(value) == 'string' and value:match('^%a[%w+.-]*://') ~= nil
end

local function clean(link)
    if type(link) ~= 'string' or #link > MAX or link:find('[%s"\'<>\\]') then return nil end
    if link:match('^https://') or link:match('^nui://[%w%._%-]+/.+') then return link end
    return nil
end

local function fileOf(image, name)
    if type(image) == 'string' and image ~= '' then return image end
    return name .. '.png'
end

local function definition(resource, name)
    local ok, item = pcall(function() return exports[resource]:Items(name) end)
    if ok and type(item) == 'table' then return item end
    return nil
end

local function fromOx(resource, name)
    local item = definition(resource, name)
    if not item and name:upper():match('^WEAPON_') then
        name = name:upper()
        item = definition(resource, name)
    end
    local image = item and type(item.client) == 'table' and item.client.image or nil
    if linked(image) then return image, true end
    local base = GetConvar('inventory:imagepath', 'nui://ox_inventory/web/images'):gsub('/+$', '')
    return ('%s/%s'):format(base, fileOf(image, name)), item ~= nil
end

local function sharedImage(name)
    if not started('qb-core') then return nil end
    local ok, core = pcall(function() return exports['qb-core']:GetCoreObject() end)
    local items = ok and type(core) == 'table' and type(core.Shared) == 'table' and core.Shared.Items or nil
    local item = type(items) == 'table' and (items[name:lower()] or items[name]) or nil
    return type(item) == 'table' and type(item.image) == 'string' and item.image or nil
end

local function fromFolder(base, name)
    local image = sharedImage(name)
    if linked(image) then return image, true end
    return base .. fileOf(image, name:lower()), true
end

local function custom(name)
    if CUSTOM:find('{name}', 1, true) then return (CUSTOM:gsub('{name}', function() return name end)), true end
    return ('%s/%s.png'):format((CUSTOM:gsub('/+$', '')), name), true
end

local function find(name)
    if CUSTOM then return custom(name) end
    if started('cortex-inventory') then return fromOx('cortex-inventory', name) end
    if started('ox_inventory') then return fromOx('ox_inventory', name) end
    for _, entry in ipairs(FOLDERS) do
        if started(entry[1]) then return fromFolder(entry[2], name) end
    end
    return nil, false
end

function Images.of(name)
    if not ENABLED or type(name) ~= 'string' or name == '' or #name > 64 or name:find('[^%w_%-%.]') then return nil end
    local known = cache[name]
    if known then return known end
    local ok, link, sure = pcall(find, name)
    link = ok and clean(link) or nil
    if link and sure then cache[name] = link end
    return link
end

function Images.pick(item, art)
    if not ENABLED then return nil end
    if type(art) == 'string' then return clean(art) end
    return Images.of(item)
end

function Images.sources()
    local list = { 'cortex-inventory', 'ox_inventory', 'qb-core' }
    for _, entry in ipairs(FOLDERS) do list[#list + 1] = entry[1] end
    return list
end

function Images.forget()
    cache = {}
end
