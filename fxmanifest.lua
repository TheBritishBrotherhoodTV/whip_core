fx_version 'cerulean'
game 'gta5'

name 'whip_core'
author 'Whippy'
description 'Custom FiveM framework — Beta 1.6.3'
version '1.6.3'   -- shown in the start-up banner
-- whip_core checks this repository's releases for a newer version
whip_updates 'WHIPFX/whip_core'

-- first on both sides
shared_script 'shared/invoker.lua'
shared_script 'shared/error_tap.lua'

shared_script 'config.lua'
-- stops the start on a mistake in config.lua and names its line
shared_script 'shared/config_guard.lua'

-- /whip settings over config.lua's defaults: before every file that reads a setting as it loads
shared_script 'shared/config_schema.lua'
shared_script 'shared/settings.lua'
shared_script 'shared/inventory_shape.lua'

shared_script 'shared/statebags.lua'
shared_script 'shared/vehicle_logos.lua'
shared_script 'shared/emote_list.lua'

-- before every server and client file
shared_script 'shared/registry.lua'

-- Legacy or Enhanced: before every file that asks which
shared_script 'shared/platform.lua'

shared_script 'shared/assets_index.lua'
shared_script 'shared/assets.lua'
shared_script 'shared/events.lua'
shared_script 'shared/hands.lua'
shared_script 'shared/body_state.lua'
shared_script 'shared/skillcheck.lua'

-- before property_math.lua
shared_script 'shared/shapes.lua'
shared_script 'shared/property_math.lua'
shared_script 'shared/garage_bay.lua'
shared_script 'shared/spot_shape.lua'
shared_script 'shared/bubbles.lua'
shared_script 'shared/gta_weapons.lua'
shared_script 'shared/gta_weapon_models.lua'
shared_script 'shared/weapon_catalog.lua'
shared_script 'shared/tattoo_list.lua'
shared_script 'shared/hair_fades.lua'
shared_script 'shared/hair_decor.lua'
shared_script 'shared/interact_spec.lua'
shared_script 'shared/cam_math.lua'
shared_script 'shared/cam_sequence.lua'
shared_script 'shared/take_track.lua'
shared_script 'shared/throw_aim.lua'
-- the seat engine's words, for server/seats.lua and client/seat_kit.lua
shared_script 'shared/seat_rules.lua'
-- before any Director file on either side
shared_script 'shared/director/kit.lua'
shared_script 'shared/director/steps.lua'
shared_script 'shared/director/things.lua'
-- the animated props, data first
shared_script 'shared/director/anim_props_data.lua'
shared_script 'shared/director/anim_props.lua'

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    -- right after oxmysql's lib: no database call waits forever
    'server/db_guard.lua',
    -- whip_core's stop steps: before every file below
    'server/lifecycle.lua',
    'server/db_health.lua',
    'server/migrations.lua',
    'server/testseams.lua',

    -- the security layer: before every file that uses SecureEvent as it loads
    'server/callback.lua',
    'server/sanitize.lua',
    'server/secure.lua',
    -- after secure.lua, before any file that writes a player statebag as it loads
    'server/sentinel.lua',

    'server/player.lua',
    'server/skillcheck.lua',
    'server/timed_action.lua',
    'server/ask.lua',
    'server/character.lua',
    'server/portraits.lua',
    'server/permissions.lua',
    'server/settings.lua',
    'server/camera_sequences.lua',
    'server/item_holds.lua',
    'server/held_props.lua',
    'server/clock.lua',
    'server/audience.lua',
    'server/task_seq.lua',
    'server/npcs.lua',
    'server/actors.lua',
    'server/vision.lua',
    'server/bank.lua',
    'server/money.lua',
    -- before inventory.lua
    'server/item_options.lua',
    'server/item_settings.lua',
    'server/retired_items.lua',
    'server/inventory.lua',
    'server/activity_log.lua',  -- before every file whose handlers call Log
    'server/stores.lua',
    'server/ground.lua',
    'server/containers.lua',
    -- before server/items/*.lua
    'server/panels.lua',
    -- where each media pack's pictures come from: before the catalogs
    'server/media.lua',
    -- the built-in prop list: before prop_catalog.lua
    'server/prop_catalog_seed.lua',
    'server/prop_catalog_seed_world.lua',
    'server/prop_catalog.lua',
    -- no JavaScript on the server
    'server/clothing_pictures.lua',
    'server/garages.lua',
    'server/garage_spots.lua',
    'server/properties.lua',
    'server/property_objects.lua',
    'server/property_stashes.lua',
    'server/spawn_choices.lua',
    'server/screenshot.lua',
    'server/property_themes.lua',
    -- before property_packs.lua
    'server/property_validate.lua',
    'server/property_packs.lua',
    'server/property_export.lua',
    'server/property_admin.lua',
    'server/vehicles.lua',
    'server/vehicle_stats.lua',
    'server/vehicle_damage.lua',
    'server/vehicle_data.lua',
    'server/vehicle_claim.lua',
    'server/money_holds.lua',
    'server/pending_gives.lua',
    -- before vehicle_catalog_list.lua
    'server/vehicle_catalog.lua',
    'server/vehicle_catalog_list.lua',
    'server/jobs.lua',
    'server/atm_positions.lua',   -- where GTA's own cash machines stand
    'server/atm.lua',
    'server/gta_stores.lua',   -- GTA's own 24/7s and LTDs (Config.GtaStores)
    'server/shops.lua',
    'server/prices.lua',
    'server/zones.lua',
    'server/time.lua',
    'server/stats.lua',
    'server/voice_system.lua',
    'server/emotes.lua',
    'server/bubbles.lua',
    'server/doors.lua',
    'server/commands.lua',
    'server/helpers.lua',
    'server/hands.lua',
    'server/devtools_base.lua',
    'server/inventory_sync.lua',
    'server/item_notices.lua',   -- items coming and going, shown in the hint capsule
    -- before player_lifecycle.lua
    'server/themes.lua',
    'server/requirements.lua',
    'server/runtime_points.lua',
    'server/conversations.lua',
    'server/player_text.lua',
    'server/blips.lua',
    'server/player_flags.lua',
    'server/prop_sets.lua',
    -- the Director, in this order
    'server/director/core.lua',
    'server/director/fields.lua',
    'server/director/effects.lua',
    'server/director/nodes.lua',
    'server/director/doc.lua',
    'server/director/tasks.lua',
    'server/director/refs.lua',
    'server/director/routes.lua',
    'server/director/graph.lua',
    'server/director/runtime.lua',
    'server/director/band.lua',
    'server/director/spots.lua',
    'server/director/talk.lua',
    'server/director/nodes_core.lua',
    'server/director/nodes_world.lua',
    'server/director/nodes_heist.lua',
    'server/director/nodes_talk.lua',
    'server/director/nodes_props.lua',
    'server/director/nodes_tasks.lua',
    'server/director/guards.lua',
    'server/director/nodes_cars.lua',
    'server/director/nodes_basics.lua',
    'server/director/nodes_goals.lua',
    'server/director/nodes_conditions.lua',
    'server/director/nodes_npcs.lua',
    'server/director/nodes_script.lua',
    'server/director/nodes_weapons.lua',
    'server/director/lore.lua',
    'server/director/lore_voice.lua',
    'server/director/speakers.lua',
    'server/director/store.lua',
    'server/director/takes.lua',
    'server/director/packs.lua',
    'server/director/main.lua',
    'server/director/commands.lua',
    'server/director/npctests.lua',
    'server/director/room.lua',
    'server/director/hub.lua',
    -- after main.lua
    'server/director/api.lua',
    -- after api.lua and main.lua
    'server/director/cards_api.lua',
    -- after cards_api.lua and tasks.lua
    'server/director/satellite_api.lua',
    -- after api.lua and main.lua
    'server/director/testing.lua',
    'server/director/live.lua',
    -- the Systems Creator: after every module its cards and hooks call
    'shared/systems/formula.lua',
    'shared/systems/cards.lua',
    'shared/systems/compile.lua',
    'shared/systems/walk.lua',
    'shared/systems/cards_core.lua',
    'server/systems/store.lua',
    'server/systems/test_items.lua',
    'server/systems/cards_server.lua',
    'server/systems/cards_people.lua',
    'server/systems/cards_world.lua',
    'server/systems/cards_screen.lua',
    'server/systems/cards_others.lua',
    'server/systems/cards_npcs.lua',
    'server/systems/cards_places.lua',
    'server/systems/cards_make.lua',
    'server/systems/main.lua',
    'server/systems/hub.lua',
    'server/player_lifecycle.lua',
    'server/satellites_back.lua',
    'server/events_inventory.lua',
    'server/events_containers.lua',
    'server/events_vehicles.lua',
    'server/seats.lua',
    'server/events_misc.lua',
    'server/appearance_store.lua',   -- looks bought at clothes shops, barbers and tattoo parlours
    'server/shop_counters.lua',
    'server/shop_talk.lua',
    -- after inventory.lua and panels.lua
    'server/items/*.lua',
    'server/devtools.lua',
    'server/bank_admin.lua',
    'server/dev_players.lua',
    'server/dev_ground.lua',
    'server/property_probe.lua',
    -- after devtools_base.lua
    'server/vehicle_manager.lua',
    'server/object_viewer.lua',
    -- after devtools_base.lua, before setup_report.lua
    'server/updates.lua',
    'server/setup_report.lua',
    'lib/cost.lua',
    'server/whipcost.lua',
}

client_scripts {
    -- first
    'client/profiling.lua',
    -- /whipcost's timer: before every file that uses it
    'lib/cost.lua',
    'client/callback.lua',
    -- before every file that uses DevCommand
    'client/dev_commands.lua',
    'client/clock.lua',
    -- early
    'client/settings.lua',
    'client/item_settings.lua',
    -- players' own settings: before every file below that adds one as it loads
    'client/player_prefs.lua',
    -- the black screen, used by player.lua, spawn.lua and charselect.lua
    'client/curtain.lua',
    -- used by every screen below
    'client/focus.lua',
    'client/ped_hold.lua',
    'client/body_state.lua',
    'client/streaming.lua',
    'client/player.lua',
    'client/spawn.lua',
    'client/arrival_list.lua',
    'client/arrival.lua',
    'client/stats.lua',
    'client/voice_system.lua',
    'client/hud.lua',
    'client/clean_screen.lua',
    'client/hud_skin.lua',
    'client/minimap.lua',
    'client/radar_debug.lua',   -- after hud.lua
    'client/aim_dot.lua',
    'client/controller.lua',
    -- after controller.lua
    'client/controller_debug.lua',
    'client/keyboard.lua',
    'client/appearance.lua',
    'client/place_point.lua',
    'client/portrait.lua',
    'client/inventory.lua',
    'client/item_notices.lua',
    -- after inventory.lua
    'client/hands.lua',
    -- before every file that calls DuiPage.new as it loads
    'client/dui_page.lua',
    -- before interact_world.lua and garage_helper.lua
    'client/world_quad.lua',
    -- what is on screen this frame: before director_spots.lua, world_marks.lua and furnish_builder.lua
    'client/world_view.lua',
    'client/interact_style.lua',
    -- before interact_nui.lua and interact_world.lua
    'client/interact.lua',
    'client/interact_nui.lua',
    'client/interact_world.lua',
    -- typing a value into a prompt: after dui_page.lua
    'client/prompt_typing.lua',
    'client/bubbles.lua',
    'client/vision.lua',
    'client/ped_outfit.lua',
    -- the seat engine's hands: before npcs.lua and seats.lua, whose steps and jobs run on it
    'client/seat_kit.lua',
    'client/anim_prop_actor.lua',   -- before npcs.lua and anim_prop_use.lua: the actor's side of animated props
    'client/npcs.lua',
    'client/actors.lua',
    'client/director_tasks.lua',
    'client/escort.lua',
    'client/zones.lua',
    'client/doors.lua',
    'client/ground.lua',
    'client/placing.lua',
    'client/interior_rooms.lua',
    'client/viewport_room.lua',
    'client/freecam.lua',
    -- before containers.lua and shops.lua
    'client/streamprops.lua',
    'client/containers.lua',
    'client/vehicle_properties.lua',
    -- before vehicles.lua
    'client/seats.lua',
    'client/vehicles.lua',
    -- the next files: after vehicles.lua
    'client/vehicle_points.lua',
    'client/vehicle_prompts.lua',
    'client/vehicle_stats.lua',
    'client/vehicle_data.lua',
    'client/vehicle_damage.lua',
    'client/vehicle_handling.lua',
    'client/vehicle_hud.lua',
    'client/garage_spots.lua',
    -- after world_quad.lua
    'client/garage_helper.lua',
    -- after garage_helper.lua and world_quad.lua
    'client/director_spots.lua',
    -- after world_quad.lua
    'client/director_talk.lua',
    'client/prompt_offset.lua',
    -- before atm.lua and actions.lua
    'client/prop_finder.lua',
    'client/atm.lua',
    'client/property_listing.lua',
    -- after streamprops.lua
    'client/properties.lua',
    'client/property_objects.lua',
    'client/furnish_view.lua',
    'client/highlight.lua',
    -- after world_quad.lua
    'client/world_marks.lua',
    -- before property_furnish.lua
    'client/furnish_builder.lua',
    'client/property_furnish.lua',
    'client/property_themes.lua',
    'client/jobs.lua',
    'client/shops.lua',
    'client/time.lua',
    -- before ui.lua
    'client/controls.lua',
    'client/ui.lua',
    'client/nui_caps.lua',
    'client/screen_probe.lua',
    'client/screenshot.lua',
    'client/composer.lua',
    'client/radial.lua',
    'client/aim_box.lua',
    'client/interact_press.lua',
    -- after interact.lua, vehicle_prompts.lua, radial.lua and the helpers it reads
    'client/actions.lua',
    'client/runtime_points.lua',
    'client/conversations.lua',
    'client/director.lua',
    'client/director_room.lua',
    'client/director_npcdebug.lua',
    'client/director_weapons.lua',
    'client/director_live.lua',
    'client/live_world.lua',
    'client/director_takes.lua',
    'client/take_copies.lua',
    -- an NPC who follows this game's player: the trail first
    'client/stalk_trail.lua',
    'client/stalker.lua',
    'client/director_preview.lua',
    'client/director_buttons.lua',
    'client/director_runs.lua',
    'client/director_standon.lua',
    'client/lore_reactions.lua',
    'client/systems_editor.lua',
    'client/blips.lua',
    'client/prop_sets.lua',
    'client/anim_props.lua',    -- after prop_sets.lua
    'client/anim_prop_use.lua', -- after anim_prop_actor.lua and controls.lua
    'client/anim_prop_preview.lua',   -- the world builder's Preview animation (called once the builder is open)
    'client/emotes.lua',
    'client/emote_place.lua',   -- after emotes.lua
    'client/death.lua',
    'client/ov_effects.lua',
    'client/weapon_guard.lua',
    'client/action_mode.lua',   -- after controls.lua
    'client/pad.lua',
    'client/idle_cam.lua',
    'client/pause.lua',         -- after controls.lua
    'client/game_settings.lua', -- GTA's own settings, on the pause menu's Settings page
    'client/cam_shots.lua',
    -- before tools/camera.lua
    'client/cam_gizmo.lua',
    'client/camera.lua',
    'client/drive_cam.lua',     -- after camera.lua
    'client/charselect.lua',
    'client/landing.lua',
    'client/main.lua',
    'client/items/*.lua',
    'tools/core.lua',
    -- after core.lua, before tools/panel_sections/*.lua
    'tools/whip_panel.lua',
    'tools/panel_sections/*.lua',
    'tools/noclip.lua',
    'tools/player.lua',
    'tools/show_players.lua',
    'tools/ground_debug.lua',
    'tools/debug_cards.lua',
    'tools/mousedebug.lua',
    'tools/propcheck.lua',
    'tools/nativecost.lua',
    'tools/whipcost.lua',
    'tools/vehpoints.lua',
    'tools/coords.lua',
    'tools/camera.lua',
    'tools/door_leaf.lua',
    'tools/zones.lua',
    'tools/prop.lua',
    -- after client/interact.lua
    'tools/objectviewer.lua',
    'tools/ov_panel.lua',
    'tools/ov_move.lua',
    'tools/place_point.lua',   -- the settings page's Place button
    'tools/hand_edit.lua',
    'tools/prompt_offset.lua',
    -- before every tool that shows the editor HUD
    'tools/editor_hud.lua',
    -- before property_wizard.lua
    'tools/interior.lua',
    -- after editor_hud.lua
    'tools/property_editor.lua',
    -- after property_editor.lua and interior.lua
    'tools/property_wizard.lua',
    'tools/property_scale.lua',
    'tools/property_probe.lua',
    'tools/throw_test.lua',   -- /throwtest: try thrown items in the world
    'tools/stalker_test.lua', -- /stalker: an NPC follows you (client/stalker.lua)

    -- last
    'client/ready.lua',
}

ui_page 'html/index.html'

-- the for-sale sign props
data_file 'DLC_ITYP_REQUEST' 'stream/forsale_signs/whip_forsale_signs.ytyp'

-- NUI callbacks answer only whip_core's own page
nui_callback_strict_mode 'true'

files {
    'html/index.html',
    -- the settings saved from /whip
    'settings*.json',
    -- the page's styles and scripts
    'html/css/*.css',
    'html/js/*.js',
    -- DUI pages: the screens drawn in the world
    'html/interact3d/*.html',
    'html/bubble3d/*.html',
    'html/vision3d/*.html',
    'html/debug3d/*.html',
    'html/js/core/*.js',
    'html/js/wp/*.js',
    'html/js/director/*.js',
    'html/js/systems/*.js',
    'html/keyboard/*.json',
    'html/keyboard/*.txt',
    'html/js/vehicle_hud/*.js',
    'html/js/vehicle_hud/fonts/*.woff2',
    'html/js/vehicle_hud/vendor/three.module.min.js',
    'html/js/map3d/*.js',
    -- the vehicle HUD's data, read as files, not run as scripts
    'data/rpm_by_model.lua',
    'data/dash_skins.lua',
    -- where the hands go when pressing a button or grabbing from the ground
    'data/interact_press.json',
    'data/interact_press_arm.json',
    'data/interact_grab_lowcover.json',
    'html/fonts/*.woff2',
    'html/img/manufacturers/*.png',
    'html/img/items/*.webp',   -- used over the PNG of the same item
    'html/img/items/*.png',
    'html/img/jobs/*.png',
    'html/img/pad/*.svg',
    -- the world builder's Places pictures
    'html/img/places/*.webp',
    -- only the "no picture" stand-in; the vehicle pictures are in the media packs
    'html/img/vehicles/*.png',
    -- loaded by satellites, not by whip_core
    'lib/satellite.lua',
}

lua54 'yes'

dependency 'oxmysql'
