# BikeControl (formerly SwiftControl)

<img src="logo.jpg" alt="BikeControl Logo"/>

## Description

With BikeControl you can **control your favorite trainer app** using your Zwift Click, Zwift Ride, Zwift Play, Shimano Di2, or other similar devices. Here's what you can do with it, depending on your configuration:
- Add Virtual Shifting for trainer apps that do not support it natively
- Adjust Virtual Shifting to your liking: change the number of gears, adjust the gear ratios, and more
- Steering / navigation
- adjust workout intensity
- control music on your device
- create screenshots or launch any command / shortcut
- gestures: single click, double click, long press, etc. can be configured to do different things
- more? If you can do it via keyboard, mouse, or touch, you can do it with BikeControl

You can also connect your smart trainer directly to BikeControl to:
- Add virtual shifting capability if your trainer app doesn't support it
- Adjust virtual shifting gears to your liking
- Direct gear / intensity / mode changes via your controller
- Start a mini workout
- Proxy to WiFi

[![Youtube Video](https://github.com/user-attachments/assets/14a45ca1-e31b-4fbd-8d03-95aa60470405)](https://youtu.be/0r3LO5lFlyc)


## Download
Best follow our landing page and the "Get Started" button: [bikecontrol.app](https://bikecontrol.app/) to understand on which platform you want to run BikeControl. A testing period is available, allowing you to try out the full functionality of BikeControl:

<a href="https://play.google.com/store/apps/details?id=de.jonasbark.swiftcontrol"><img width="270" height="80" alt="GetItOnGooglePlay_Badge_Web_color_English" src="https://github.com/user-attachments/assets/a059d5a1-2efb-4f65-8117-ef6a99823b21" /></a>

<a href="https://apps.apple.com/us/app/swiftcontrol/id6753721284?platform=iphone"><img width="270" alt="App Store" src="https://github.com/user-attachments/assets/c23f977a-48f6-4951-811e-ae530dbfa014" /></a>

<a href="https://apps.apple.com/us/app/swiftcontrol/id6753721284?platform=mac"><img width="270" height="80" alt="Mac App Store" src="https://github.com/user-attachments/assets/b3552436-409c-43b0-ba7d-b6a72ae30ff1" /></a>

<a href="https://apps.microsoft.com/detail/9NP42GS03Z26"><img width="270" alt="Microsoft Store" src="https://github.com/user-attachments/assets/7a8a3cd6-ec26-4678-a850-732eedd27c48" /></a>

(or direct download for Windows [here](https://bikecontrol.app/download/bikecontrol.windows.zip))

## Supported Apps
- MyWhoosh
- Zwift
- TrainingPeaks Virtual
- Biketerra.com
- Rouvy
- Strappo
- Ride Cave
- Velotoss
- Grimpa
- icTrainer
- Auuki
- VoxVelo
- VeloWorkout
- Pedalparty
- VeloPopuli
- Vieta
- DirtWatts
- WattLog.pro
- REZVIVO
- OpenRadlr
- zwoTrainer
- Incyclist
- Tour du Pain
- Rampida
- Everycol
- PedalCraft
- suffer.online
- Kardiacs
- Sueur
- TrainerKit
- Pedal Mania
- Warp
- hupser
- SaddleOut
- Tacx Training
- FulGaz
- [OpenBikeControl](https://openbikecontrol.org) compatible apps
- any other!
  - You can add custom mapping and adjust touch points or keyboard shortcuts to your liking

## Supported Devices
- Zwift Click
- Zwift Click v2 (mostly, see issue #68)
- Zwift Ride
- Zwift Play
- Shimano Di2
  - Configure your levers to use D-Fly channels with Shimano E-Tube app
- SRAM AXS/eTap
  - BikeControl will handle the configuration of the buttons to no longer perform actual shifting on your derailleurs
- Wahoo Kickr Bike Shift
- Wahoo Kickr Bike Pro
- Wahoo Kickr Bike V1
- Wahoo Kickr Bike V2
- Stages SB20 Smart Bike (beta)
- CYCPLUS BC2 Virtual Shifter
- Thinkrider VS200 Virtual Shifter (beta)
- Magene Onelap Key (five-button controller, beta; [connection and protocol](INSTRUCTIONS_ONELAP_KEY.md))
- Elite Sterzo Smart (for steering support)
- Garmin Tacx Alpine (steering and incline, beta)
- Elite Square Smart Frame (beta)
- Your Phone!
  - Mount your phone on the handlebar to detect e.g. steering
  - Available on Android and iOS
- Gamepads
- Keyboard input
  - like a Companion App
  - some trainers do not support keyboard input for all functions - now they do!
  - useful when remapping keys from other devices using e.g. AutoHotkey
- Cheap Bluetooth buttons such as [these](https://www.amazon.com/s?k=bluetooth+remote) (beta)
  - BLE HID devices and classic Bluetooth HID devices are supported
  - works out of the box on Android
  - on Windows, iOS and macOS requires BikeControl to act as media player
- We're working on creating an affordable alternative based on an open standard, supported by all major trainer apps
  - register your interest [here](https://openbikecontrol.org/#HARDWARE)

Support for other devices can be added; check the issues tab here on GitHub.

## Supported Accessories
- Wahoo KICKR HEADWIND (beta)
    - control fan speed using your controller

## Supported Platforms

Follow the "Get Started" button over at [bikecontrol.app](https://bikecontrol.app) to understand on which platform you want to run BikeControl.
You can even try it out in your [Browser](https://openbikecontrol.github.io/bikecontrol/), if it supports Bluetooth connections. No controlling possible, though.

## Help
Check the troubleshooting guide [here](TROUBLESHOOTING.md).

## Riding outside?
BikeControl is for the trainer. For outdoor rides there's [BikeOtter](https://bikeotter.app), my companion app for Wahoo ELEMNT and Garmin Edge bike computers: plan a route, send it with water and café stops straight to the unit over Bluetooth, pull rides off it without the cloud, and share a live map with friends.

## How does it work?
The app connects to your Controller devices (such as Zwift ones) automatically. BikeControl uses different methods of connecting to the trainer app, depending on the trainer app and operating system:
- Connect to the trainer app on the same device or on another device using Network
    - available on Android, iOS, iPadOS, macOS, Windows
    - supported by e.g. MyWhoosh, Rouvy and Zwift
- Connect to the trainer app on another device by simulating a Bluetooth device
  - available on Android, iOS, iPadOS, macOS, Windows
  - supported by e.g. Rouvy and Zwift
- Directly control the trainer app via Accessibility features (simulating touch and keyboard input)
  - available on Android, macOS, Windows
  - supported by all trainer apps
- Connect to the supported trainer app using the [OpenBikeControl](https://openbikecontrol.org) protocol
  - available on Android, iOS, iPadOS, macOS, Windows

## Building from source

```bash
git clone https://github.com/OpenBikeControl/bikecontrol.git
cd bikecontrol
flutter pub get

# The localization accessors under lib/gen/ are generated, not committed.
flutter pub global activate intl_utils
flutter pub global run intl_utils:generate

flutter build apk --debug          # or: flutter run
```

### About the `prop` submodule

`.gitmodules` references a private `prop` repository. **You do not need it, and
`git submodule update --init` is expected to fail for you** — leave it
uninitialised.

`prop` holds the trainer/controller emulator implementations, which are not
open source. If you want to have a look at it, contact me :) 
The repository ships `prop_public/`, an API-compatible stub of the
same package, and `pubspec.yaml` points at it. A clone therefore builds,
analyzes and runs against the stub without any extra setup.

What that means in practice: the app launches and the UI, settings,
localization and non-emulator code are all fully buildable and hackable, but
the stubbed calls are inert, so trainer emulation and virtual shifting do not
actually do anything in a build made this way. If you need the full
implementation, get in touch.

Release APKs are signed with a key that is not in the repository. When
`android/keystore.properties` is absent the release build falls back to the
debug key, so `flutter build apk --release` works from a plain clone.

`flutter test` runs, except for 20 of the 577 test files which exercise the
emulator implementations themselves and import test seams from `prop`. Those
need the private package; the rest of the suite does not.
