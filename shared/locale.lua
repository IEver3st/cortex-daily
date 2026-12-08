local RESOURCE = GetCurrentResourceName()

local function readLocale(code)
    local raw = LoadResourceFile(RESOURCE, ('locales/%s.json'):format(code))
    if not raw then return nil end
    local ok, decoded = pcall(json.decode, raw)
    if ok and type(decoded) == 'table' then return decoded end
    print(('^1[%s] locales/%s.json is not valid JSON^7'):format(RESOURCE, code))
    return nil
end

local fallback = readLocale('en') or {}
local active = Config.Locale ~= 'en' and readLocale(Config.Locale) or nil
if Config.Locale ~= 'en' and not active then
    print(('^3[%s] locales/%s.json is missing; using en^7'):format(RESOURCE, tostring(Config.Locale)))
end

Strings = setmetatable({}, { __index = function(_, key) return (active and active[key]) or fallback[key] end })

function L(key, vars)
    local template = Strings[key]
    if type(template) ~= 'string' then return key end
    if not vars then return template end
    return (template:gsub('{(%w+)}', function(name)
        local value = vars[name]
        if value == nil then return '' end
        return tostring(value)
    end))
end

function AllStrings()
    local merged = {}
    for k, v in pairs(fallback) do merged[k] = v end
    for k, v in pairs(active or {}) do merged[k] = v end
    return merged
end
