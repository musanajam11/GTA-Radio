# Changelog

All notable changes to BeamRadio are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [0.7.9] — 2026-04-05

### Fixed
- Stability improvements and bug fixes

## [0.7.2] — Stable

### Fixed
- General stability pass

## [0.7.1] — Stable

### Changed
- Stability improvements

## [0.7.0]

### Added
- Door-aware muffling — radio sounds muted when doors are closed and camera is outside
- Smooth muffle transition (`MUFFLE_SMOOTH = 4`)

## [0.6.4] — Stable

### Fixed
- Stability pass for proximity radio and 3D audio

## [0.6.0]

### Added
- Proximity radio — hear other players' radios within 20 m range
- Remote vehicle 3D audio sources with quadratic distance falloff
- Server-side listener tracking for proximity sync

## [0.5.3] — Stable

### Fixed
- Stability pass for 3D audio and ignition binding

## [0.5.0]

### Added
- 3D positional audio (`AudioDefault3D`) with automatic 2D fallback
- Smooth source position lerp (`AUDIO_LERP_SPEED = 3`)
- Cockpit detection — disables spatialization inside the car (reference distance = 10)
- Server plugin version tracking (v0.5.0)

## [0.4.0]

### Added
- Ignition-linked playback — radio requires ignition level ≥ 1
- Vehicle binding — radio follows the player's current vehicle
- Unicycle filtering for vehicle detection

## [0.3.0] — Stable

### Added
- ImGui HUD — power button with glow pulse, station dropdown, volume slider
- Positioned at bottom-center of the screen

## [0.2.0]

### Added
- Server-synchronized playback via `os.time() % duration`
- BeamMP event handlers (`beamradio_tune`, `beamradio_tuneOff`, `beamradio_radioSync`)

## [0.1.0]

### Added
- Initial release
- Station discovery from `sounds/beamradio/*.ogg`
- Basic audio playback with volume control
- 13 radio stations
