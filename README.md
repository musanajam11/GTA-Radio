# GTA-Radio
Synchronized in-car radio for your BeamMP Server.

Every player on the server hears the same point in each station — tune in, and you're all listening together. Drive past another player and hear their radio through the car's speakers with 3D positional audio.

## Features

- Synchronized playback — all clients compute the same position in each station so everyone hears the same moment
- 3D positional audio — radio sound comes from the vehicle with smooth position lerp and directional panning
- Proximity radio — hear other players' radios within 20 m, with quadratic distance falloff
- Door-aware muffling — sound is muted when doors are closed and camera is outside the car
- Ignition-linked — radio only plays when the vehicle ignition is on
- ImGui HUD — power button with glow pulse, station dropdown, volume slider
- 13 stations — hot-swappable OGG files in `sounds/beamradio/`

## Requirements

- BeamNG.drive ≥ 0.32
- BeamMP ≥ 3.0

## Install

Download a release:
https://github.com/musanajam11/GTA-Radio/releases
place the .zip next to your BeamMP Server executable and unpack it.

## Adding / Replacing Stations

Drop `.ogg` files into `Resources/Client/beamradio/sounds/beamradio/`. The client discovers stations at load time by scanning that directory. File names become station names (numeric prefixes are stripped).

## Building

```powershell
.\build-beamradio.ps1 -Version "0.8.0"
```

This produces `Releases/beamradio-v0.8.0.zip` with the standard BeamMP `Resources/` layout (inner client zip + server plugin).

## License

[MIT](LICENSE)

## Author

Justmusa
