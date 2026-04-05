-- BeamRadio v0.7.9 — Server plugin for BeamMP
-- https://github.com/musanajam11/BeamRadio
-- MIT License | Copyright (c) 2026 Justmusa
--
-- Single-file-per-station architecture: each station is one long OGG.
-- The server only tracks who is listening to what (for proximity radio).
-- Clients compute their own playback offset from os.time() % duration.

local stationCount = 13
local listeners    = {}   -- [stIdx][pid] = true

---------------------------------------------------------------------------
-- Init (top-level — onInit() is not reliably called by BeamMP v3.9)
---------------------------------------------------------------------------
for i = 1, stationCount do
    listeners[i] = {}
end

MP.RegisterEvent("beamradio_tune",      "beamradio_onTune")
MP.RegisterEvent("beamradio_tuneOff",   "beamradio_onTuneOff")
MP.RegisterEvent("onPlayerDisconnect",  "beamradio_onLeave")
MP.RegisterEvent("onPlayerJoin",        "beamradio_onPlayerJoin")

print("[BeamRadio] Server plugin v0.7.9 loaded — " .. stationCount .. " stations")

---------------------------------------------------------------------------
-- Player tunes to a station
---------------------------------------------------------------------------
function beamradio_onTune(player_id, data)
    local idx = tonumber(tostring(data)) or 0
    if idx < 1 or idx > stationCount then return end

    for i = 1, stationCount do
        listeners[i][player_id] = nil
    end
    listeners[idx][player_id] = true

    -- Broadcast to all clients for proximity radio
    MP.TriggerClientEvent(-1, "beamradio_radioSync", player_id .. "," .. idx)

    print("[BeamRadio] Player " .. player_id .. " tuned to station " .. idx)
end

---------------------------------------------------------------------------
-- Player turned radio off
---------------------------------------------------------------------------
function beamradio_onTuneOff(player_id, data)
    for i = 1, stationCount do
        listeners[i][player_id] = nil
    end
    MP.TriggerClientEvent(-1, "beamradio_radioSync", player_id .. ",0")
end

---------------------------------------------------------------------------
-- Player disconnected
---------------------------------------------------------------------------
function beamradio_onLeave(player_id)
    for i = 1, stationCount do
        listeners[i][player_id] = nil
    end
    MP.TriggerClientEvent(-1, "beamradio_radioSync", player_id .. ",0")
end

---------------------------------------------------------------------------
-- New player joined — send them the radio state of all current listeners
---------------------------------------------------------------------------
function beamradio_onPlayerJoin(player_id)
    for stIdx = 1, stationCount do
        for pid, _ in pairs(listeners[stIdx]) do
            MP.TriggerClientEvent(player_id, "beamradio_radioSync", pid .. "," .. stIdx)
        end
    end
end
