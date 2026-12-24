name 'd8-minimap'
version '0.1.10'
author 'Steel Hull Studio'
description 'Configurable DAY8 Minimal Dark HTML5 Canvas HUD minimap with voxel terrain footprint, blips, teammates, waypoints, and compass.'
min_core_version '0.7.156'
game_version '3.5'

config 'config.lua'
ui_page 'html/index.html'

files {
    'html/index.html',
    'html/style.css',
    'html/blocks.js',
    'html/app.js',
    'html/colors.js',
}

server_scripts {
    'server/main.lua',
}

client_scripts {
    'client/main.lua',
}
