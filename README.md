# Firegirl in first-person VR

A fan-made UEVR profile for **Firegirl: Hack 'n Splash Rescue DX**, by BamaSuperman. Aim the hose up and down with your right hand, walk along the original side-scrolling path, and switch between first person and side-scrolling VR during a mission. The characters keep their original animated pixel art.

[Download the V48 UEVR profile](https://github.com/BamaSuperman/Firegirl-UEVR/raw/refs/heads/main/downloads/FireG-Win64-Shipping.zip)

[Download the 1-minute VR gameplay highlight (MP4, 8.9 MB)](https://github.com/BamaSuperman/Firegirl-UEVR/raw/refs/heads/main/media/firegirl-vr-gameplay.mp4)

## Installation

1. Install the Steam version of [Firegirl](https://store.steampowered.com/app/1608550/) and [UEVR](https://github.com/praydog/UEVR/releases).
2. Download **FireG-Win64-Shipping.zip** using the profile link above. In UEVRInjector, choose **Import Config** and select that ZIP. If upgrading from a test build, disable older Firegirl scripts before starting a fresh session.
3. Launch Firegirl, select **FireG-Win64-Shipping** in the injector, and inject with **OpenXR**.
4. In the firehouse, look level and point your right controller straight ahead. Hold the **left stick click** for about one second, then release to calibrate.

## Controls

| Input | Action |
| --- | --- |
| Left stick forward or back | Walk along the gameplay lane |
| Right controller pitch | Aim the hose up or down while spraying |
| Right stick up or down | Tilt the camera |
| Tap left stick | Toggle the side peek |
| Hold left stick, then release | Calibrate hose aim and recenter camera pitch |
| Tap right stick | Turn 180 degrees in first person |
| Hold right stick for about one second, then release | Switch between first person and side-scrolling VR |

## Playtest notes

Tested on Quest 3 via Virtual Desktop with a GTX 1060 3 GB. The tester saw about 18–30 FPS with occasional dips and was able to play through missions. A fatal-error popup on exit also occurred with default UEVR.

## Source and credits

The [Lua source](scripts/firegirl_first_person.lua) matches the V48 script inside the profile ZIP. The [configuration files](profile/) are the settings bundled with that release.

Firegirl was developed by Dejima and published by Thunderful Publishing. UEVR was created by praydog and contributors. This unofficial first-person profile builds on the game's existing UEVR community profile.
