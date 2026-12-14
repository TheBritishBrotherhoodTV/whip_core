-- ============================================
-- The settings page's Place (client/place_point.lua's PlacePoint)
-- ============================================
--
-- On a vec3 / vec4 entry with `place = true`, or `place = { model = 'prop or ped', ped = true, parts = { ... },
-- fly = true }` (html/js/wp/config.js): the panel steps aside, and what is placed comes back to it as an edit waiting
-- for Apply ('pointPlaced'), as "Use where I stand" does. Esc gives nothing back but the word ('pointCancelled'), so
-- a row added only to be placed goes again.

local busy = false

RegisterNUICallback('cfgPlacePoint', function(d, cb)
    cb('ok')
    if type(d) ~= 'table' or type(d.path) ~= 'string' or busy then return end
    busy = true
    local place = type(d.place) == 'table' and d.place or {}
    local section = type(d.section) == 'string' and d.section or 'config'
    CreateThread(function()
        WhipPanelSuspend()
        local point = PlacePoint({ at = d.at, model = place.model, ped = place.ped == true, parts = place.parts,
                                   partsAt = d.partsAt, fly = place.fly == true, label = d.label })
        WhipPanelResume()
        busy = false
        if point then
            -- The parts placed apart (a part's `field`: where the row keeps it) go back with the point.
            WhipPanelData(section, 'pointPlaced', { path = d.path, row = d.row, field = d.field, value = point,
                                                    parts = point.parts })
            WhipPanelResult('Placed: Apply to keep it.', 'ok')
        else
            WhipPanelData(section, 'pointCancelled', { path = d.path, row = d.row, field = d.field })
        end
    end)
end)
