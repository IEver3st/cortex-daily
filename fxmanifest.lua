fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'cortex-daily'
author 'GSDMODS/CORTEX'
description 'Daily rewards earned by playing: the reward finds you'
version '1.0.0'

dependency 'cortex-lib'

shared_scripts {
    '@cortex-lib/init.lua',
    'config/shared.lua',
    'shared/locale.lua',
}

client_scripts {
    '@cortex-lib/presentation-client.lua',
    'client/images.lua',
    'client/main.lua',
}

server_scripts {
    'config/server.lua',
    'config/rewards.lua',
    'server/util.lua',
    'server/validate.lua',
    'server/bridge/framework.lua',
    'server/bridge/inventory.lua',
    'server/storage.lua',
    'server/clock.lua',
    'server/rewards.lua',
    'server/tracks.lua',
    'server/store.lua',
    'server/progress.lua',
    'server/playtime.lua',
    'server/admin.lua',
    'server/main.lua',
}

ui_page 'web/dist/index.html'

files {
    'web/dist/index.html',
    'web/dist/assets/*',
    'locales/*.json',
}

escrow_ignore {
    'config/*.lua',
    'locales/*.json',
    'server/bridge/*.lua',
}
