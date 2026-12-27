### 8.4.0 (27-12-2026)
**Features**:
- (Pro) Ride your own terrain: with BikeControl as the trainer app, set the slope from -10 to +20 % and a head- or tailwind on the Ride tab.
- (Pro) "Like my bike" gears: set your wheel circumference, up to three chainrings and teeth up to 99, also with decimals.
- (Base) Garmin Tacx Alpine (beta): steer with it and let it follow your trainer app's incline.
- (Base) Wattbike Atom (beta): use the Atom's shifters as a controller.
- (Base) Panoroad is now a supported app. A Zwift paddle or a gamepad stick can look left and right, and a paddle or trigger set to Brake brakes as hard as you push it.
- (Pro) The gear overlay now works on Linux.
- (Base) BikeControl is now available in Czech.

**Improvements**:
- (Base) KICKR CLIMB follows the gradient when it is connected to BikeControl on its own.
- (Pro) The overlay shows the gear number again. Chainring × cog, such as 50×17, can be switched on in the overlay settings.
- (Base) A right Zwift Click V2 on its own moves through MyWhoosh's menus.
- (Base) On a computer, MyWhoosh's on-screen buttons no longer miss clicks. Your controller can also close the reward page and change a power or heart rate target.

**Fixes**:
- (Pro) A trainer that stops sending data mid-ride without disconnecting now reconnects by itself.
- (Pro) Apple Watch heart rate reaches BikeControl again on iOS 26 and later.
- (Base) SRAM AXS: pressing both levers at once shifts the front derailleur reliably.
- (Base) Zwift Click V2: MyWhoosh no longer loses the trainer once a minute, ROUVY connects the Click more reliably, and the left Click connects again after you remove it from Ignored devices.
- (Base) Elite Rizer, Sterzo and Tacx Alpine stop steering as soon as the bars are back in the center.
- (Base) iOS: the volume buttons of media remotes work again.
- (Base) Units follow the measurement system set on iPhone, iPad, Mac and Windows, not the country of the device language.
- (Base) "Restart to update" opens BikeControl again on Android and on a computer, instead of only closing it.

### 8.3.0 (20-12-2026)
**Features**:
- (Base) On a computer, press MyWhoosh's on-screen buttons with your controller. Choose the way at junctions, change the workout intensity, switch ERG on or off, make a U-turn, skip, pause and move through the menus.
- (Base) Pressing MyWhoosh's buttons also works on Android 11 or later when both apps run on the same device.
- (Base) On a computer, the new button action Switch App takes you from your trainer app to your last app, such as YouTube, and back. There, your controller sends arrow keys and Enter while shifting still goes to the ride.
- (Pro) Change the size of the overlay: with a slider in the settings, by dragging its corner on a computer or by pinching on Android.
- (Base) Give your controllers their own names. Two right Zwift Click V2 can be mapped separately.
- (Pro) BikeControl warns you when the battery of a power meter, heart rate strap or cadence sensor runs low.
- (Pro) Feel road surfaces in Tacx Training through BikeControl's trainer bridge, on trainers that support it.
- (Base) Choose a HEADWIND button step of 5, 10 or 25%.
- (Base) Play MyWhoosh emotes with your controller on Android.

**Improvements**:
- (Pro) With "Like my bike" gears, the overlay shows the gear as on your bike, such as 50×17.
- (Base) Distances, speeds and weights follow your device's region. A US device shows miles.
- (Pro) Elite trainers now use the chain you set for the trainer, so virtual gears no longer feel too light or too heavy.

**Fixes**:
- (Base) Zwift stays connected when a Zwift Click V2 briefly loses its connection.
- (Pro) Virtual shifting keeps working after another app, such as Zwift, used the trainer and closed.
- (Pro) Virtual shifting works again once ROUVY goes back from a fixed power target to the road gradient.
- (Base) On Android, Close ends the app completely, so controllers connect again the next time you open it.

### 8.2.0 (13-12-2026)
**Features**:
- (Base) Explore your controller in 3D. Tap a button to view or change its action for a single click, double click or long press. With Pro, you can assign different actions to all three on the same button.
- (Base) Filter by side or find unassigned buttons. Tap a plus sign to assign an action.
- (Base) On Zwift Ride, tap either hood to reveal the paddles and shift buttons.
- (Base) Choose 1 to 4 gears per press, separately for each button and press type.
- (Pro) In ERG mode, the gears-per-press setting controls how many steps each press moves.
- (Pro) Feel road surfaces on Tacx NEO trainers in Zwift and TrainingPeaks Virtual.
- (Pro) Record two sources of power, heart rate or cadence, including the trainer. Compare them on charts after the ride or in the FIT file. Selecting the second source as primary swaps the two.

**Improvements**:
- (Base) On the Ride tab, hover over a button in the list to zoom in on it. Wider cards group the buttons by side.
- (Base) Controller settings now sit below the button list.
- (Base) Zwift Ride and Play vibrate when you change gear or reach the limit. You can also assign actions while a previously connected trainer is off.

**Fixes**:
- (Base) Restoring defaults now asks for confirmation and resets the active button mapping.
- (Base) Zwift Click V2 and Ride V2 reconnect more reliably in ROUVY. The left Click works with a local connection alone. Zwift can unlock a Click even if it connects late.
- (Pro) Trainer discovery works more reliably over phone hotspots and when switching from a Wi-Fi app to a Bluetooth-only app.
- (Base) ROUVY can reconnect after a start without a network.
- (Pro) Zwift receives power from a separate meter. BikeControl recognizes Magene P515 meters and avoids advertising heart rate without a source.
- (Base) KICKR CLIMB keeps the road gradient when you shift. The HEADWIND heart rate button also works with a strap paired directly to the fan.
- (Pro) TrainingPeaks Virtual shows the correct gear after a restart. The gear overlay follows the trainer after reconnection.
- (Base) Media key assignments survive restarts.
- (Base) SRAM setup retries busy Bluetooth connections on Android.
- (Pro) Apple Health pauses in the background when heart rate is no longer needed.
- (Pro) Zone labels no longer cover readings on small tiles.

### 8.1.0 (06-12-2026)
**Features**:
- (Pro) ERG in % of FTP: under Virtual shifting › ERG, set and step the ERG target as a share of your FTP instead of watts, 1, 2, 5 or 10 % per press. "Trainer: Set ERG Target" buttons can save a percent too.
- (Pro) Ride data view: tap the readings on the Ride tab for big numbers: ERG target or gear, power and heart rate on top, cadence, ride time, distance and speed smaller below, with − and +. With your FTP and max heart rate set, power and heart rate show their training zone in colour. Arrange the tiles yourself, average power can be added too.
- (Pro) Manual ERG now goes up to 2000 W. Before, locking your power or pressing + stopped at 500 W.
- (Base) Windows, Mac and Linux: browser trainer apps like Grimpa, running on the same computer as BikeControl, now find BikeControl as a controller through the new BikeControl browser extension (Chrome, Edge, Brave and Opera, and Safari on Mac). With Pro, they also find BikeControl's virtual trainer for virtual shifting.
- (Pro) New button action "Trainer: Set ERG Target": one press sets ERG straight to the watts you saved with that button, e.g. for a sprint. Each button keeps its own watts.
- (Base) Help assistant: ask it in the Help Center and get answers right away about setting up BikeControl, your controllers, your trainer and your trainer app, based on your current setup. If it can't help, support takes over with your question already filled in.

[Read about BikeControl 8.1 on the blog](https://bikecontrol.app/blog/bikecontrol-8-1-browser-extension-help-assistant/)

### 8.0.0 (30-11-2026)
**Features**:
- (Pro) Zwift and Rouvy now show BikeControl's gear in their own gear display, with chainring and sprocket when the virtual front derailleur is on.
- (Pro) TrainingPeaks Virtual's gear display now follows BikeControl's gear. Keep TrainingPeaks Virtual's Compatibility Mode off for this.
- (Pro) New gear preset "Like my bike": enter your crankset and cassette, and your virtual gears match your own bike. With a double crank, the virtual front derailleur switches between your chainrings.
- (Pro) Zone mode: ride in SIM with a power floor, a ceiling or both. Stay outside your range for too long and the trainer holds the limit in ERG for a moment, then hands back to SIM. Set the range in watts, % of FTP or as a power zone under Settings › Zone mode, and pick ZONE on the Ride tab. Trent's idea, built for him: SIM while watching a show, without drifting off.
- (Base) Connected accounts: connect Strava or intervals.icu and your rides upload automatically. For Garmin Connect, BikeControl saves the ride file and opens Garmin's import page. Connecting needs a BikeControl account.
- (Base) Android: Bluetooth media remotes and keyboards now work as controllers, also when the trainer app runs on another device.

**Fixes**:
- (Base) Windows: a heart rate band or watch that is paired with Windows now connects to BikeControl.
- (Base) Zwift Click V2 with only the right controller: B shifts down again. Before, every press failed with "not connected" when BikeControl reached the trainer app through the keyboard.

[Read about BikeControl 8.0 on the blog](https://bikecontrol.app/blog/bikecontrol-8-0-gear-display-presets-strava/)

### 7.7.0 (24-11-2026)
**Features**:
- (Pro) The Wahoo app is now selectable as a trainer app: run BikeControl on an Android device or a Windows PC, and it shows up in the Wahoo app as a Bluetooth smart trainer and does the virtual shifting.
- (Pro) Android with a Bluetooth-only trainer app like Grimpa: the Ride tab and setup now offer the gear overlay. The app runs on another device, so you can use your phone for anything else and still see your gear on top.
- (Base) PedalCraft, suffer.online, Kardiacs, Sueur, TrainerKit, Pedal Mania, Warp, hupser and SaddleOut are now officially supported via OpenBikeControl.
- (Base) iPhone / Android: Trainer Controls (the big on-screen buttons) can now be locked to landscape, even with the system rotation lock on. Handy when your phone only fits sideways on its mount, e.g. with the charging cable plugged in.

**Fixes**:
- (Base) Android: "Close" in BikeControl's notification now also removes the gear overlay. Before, the overlay stayed on screen after BikeControl had quit.
- (Base) iPhone / iPad: BikeControl now stays awake in the background while it waits for your trainer app (up to 15 minutes), and for 5 minutes after the app disconnects. Before, iOS could put BikeControl to sleep before MyWhoosh and other apps had found it, so the app found nothing or could not connect.
- (Base) iPhone / iPad: when iOS did put BikeControl to sleep, it is found on the network again by itself once you return to it. Before, the network method had to be restarted.
- (Base) iPhone / iPad: BikeControl follows a change of Wi-Fi or hotspot right away instead of advertising the old address.
- (Base) iPhone, iPad and Mac: the home screen tells you when BikeControl cannot be found on the network, with the network check one tap away.
- (Base) Mac: BikeControl is found again after the Mac wakes from sleep, without restarting the network method.
- (Base) Network check: no longer reports a failure while BikeControl is searching the network itself, or when you only use the trainer bridge and have the controller connection switched off.
- (Base) Windows: screenshots taken with a controller button have the right colours. Before, red and blue were swapped.
- (Base) Windows: BikeControl no longer freezes while a controller reconnects, e.g. the left Zwift Click V2 in the mode where it restarts about once a minute. Before, the window could stop responding after a while and had to be closed in Task Manager.
- (Base) Custom mappings on buttons that share their name with another controller's button (e.g. the KICKR BIKE's steering buttons) are kept after a restart. Before, they went back to the default every time.
- (Pro) Virtual front derailleur: opening the Virtual shifting settings keeps you on the big ring. Before, it dropped you to the small ring.

### 7.6.2 (23-11-2026)
**Features**:
- (Base) Zwift Play / Zwift Ride paddles: tilting inward and tilting outward are now two separate buttons, each mappable to its own action. Your existing paddle mapping applies to both.
- (Base) Elite Rizer and Sterzo: the steering dead zone can now be set on the device's page.
- (Base) Accessory actions (e.g. the Rizer's incline up / down) go straight onto a button of your connected controller from the accessory's page: tap the button on the controller's picture, then choose single, double or long press.
- (Base) Everycol is now officially supported via OpenBikeControl.

**Fixes**:
- (Base) Windows: screenshots taken with a controller button now capture the whole screen, also with display scaling above 100 %. Before, the right and bottom could be cut off.
- (Base) Elite Rizer: when the Rizer is locked (red LED) and refuses to tilt, its page and the Ride tab now say so, instead of claiming it follows the gradient.
- (Base) Elite Rizer: a locked Rizer now shows as locked as soon as it connects, not only once a gradient arrives.
- (Pro) MyWhoosh over Bluetooth, Grimpa and other OpenBikeControl apps over Bluetooth: the app now finds both BikeControl's controller and the bridged trainer. Before, Android only showed the controller.
- (Base) Zwift Click V2 with Rouvy: Rouvy's unlock now reaches the Click V2 through BikeControl.
- (Base) Zwift Click V2: no more "Couldn't connect" message every minute while the controller restarts itself.
- (Base) Windows, Mac and Linux: simulated key presses are held for 50 ms. Before, apps that check the keyboard once per frame missed many single presses.

### 7.6.1 (20-11-2026)
**Features**:
- (Base) MyWhoosh over Bluetooth: pair BikeControl in MyWhoosh as a steering device, then shift gears and choose your way at junctions (long press). If the network connection doesn't come up, BikeControl offers Bluetooth instead.
- (Pro) Sensors: one list shows where power, heart rate, cadence and speed come from, your trainer included, and lets you replace any of them with your own sensor. Sending sensors to the trainer app only shows up when no trainer is connected, since the trainer already carries them.
- (Pro) Control protocol: on Auto, the trainer page now shows which protocol Auto picked (e.g. "Auto: FTMS").

**Fixes**:
- (Base) Shimano Di2: the D-Fly channel setup now recognises which shifter is left and which is right, and no button it changes keeps shifting the bike.
- (Pro) Gear overlay: keeps showing your trainer's gears after the trainer reconnects.
- (Base) Elite Square: custom mappings for the Y, A, B and Z buttons are kept after a restart.
- (Base) A second remembered trainer no longer connects by itself next to the one you ride. Before, it could connect unseen and mix up readings and commands.
- (Base) Trainer bridge: with two trainers connected, the power of the one you ride no longer flickers to 0.

### 7.6.0 (17-11-2026)
**Features**:
- (Base) Incyclist, Tour du Pain and Rampida are now officially supported via OpenBikeControl.
- (Base) CYCPLUS T7 shifters work as controllers: all eight buttons, steering on the rear arrows by default.
- (Pro) OpenBikeControl apps now see your virtual gear, live.
- (Base) A clearer button editor: actions are grouped by what they do (Gears, Trainer, Workout, Riding, …), and on phones it opens as a bottom sheet.
- (Base) Shimano Di2: a third setup option – set the D-Fly channels yourself in E-TUBE, with a step-by-step guide.
- (Base) Zwift Click V2: you can optionally use the right controller without unlocking it.
- More room to try: 120 button presses a day during the trial (was 80), 40 a day after it (was 15), and 30 minutes a day of BikeControl's own virtual shifting without Pro (was 20).
- Clearer trial: BikeControl warns you (also as a notification) when 10 button presses are left for today, and the trial card shows what you get after the trial. If your trainer app does its own shifting, Ride no longer suggests BikeControl's virtual shifting, and keyboard control is marked optional next to an OpenBikeControl connection.
- (Base) KICKR Headwind: the fan can follow your heart rate (from a strap connected to BikeControl) as well as your power, and you set where it starts and where it reaches full speed. The page shows the live reading and the speed it gives.
- (Base) Elite Rizer: incline now works with any smart trainer.
- (Pro) Trainer Controls (Companion mode) now opens in ride mode: a big − and + with your gear, power, cadence and ratio between them, and every other button a scroll below. Tap Edit to move and resize tiles or add buttons, readings and music controls, and go full screen. Its − and + now shift BikeControl's own virtual shifting, with the shift vibration.

**Fixes**:
- Zwift: Ride On Bomb fires on a short press too (Zwift needs the button held for a moment).
- Elite trainers no longer show up twice (WiFi and Bluetooth).
- Windows: BikeControl no longer crashes when it closes, or on network, notification and Bluetooth errors.
- Android: no more crash when Android restarts the background service, and Close & quit always quits.
- Shimano Di2: the channel setup stops cleanly when a shifter doesn't take the setting.
- Windows & macOS: Take screenshot now lets you choose the folder (starting in Pictures) instead of saving next to the app, and reports when a screenshot can't be saved.

[Read about BikeControl 7.6 on the blog](https://bikecontrol.app/blog/bikecontrol-7-6-button-editor-more-controllers/)

### 7.5.0 (09-11-2026)
**Features**:
- BikeControl is now available on Linux (.deb and AppImage).
- A lot more trainer apps are now officially supported via OpenBikeControl: Grimpa, icTrainer, Auuki, VoxVelo, VeloWorkout, Pedalparty, VeloPopuli, Vieta, DirtWatts, WattLog.pro, REZVIVO, OpenRadlr and zwoTrainer.
- More actions are supported with Zwift.
- Power Lock: one press holds the power you're pushing right now, whatever the road does. Stop pedalling and it lets go, so you don't restart against a wall of resistance.
- Shimano Di2: choose between E-TUBE channels (recommended: the Di2 never shifts from the paddles, even if BikeControl disconnects) and button mode. Wired levers now work too.
- Older trainers that predate FTMS, such as the Saris Hammer on older firmware and older Wahoo KICKR models, can now be controlled.

**Fixes**:
- Windows: the Bluetooth bridge to a phone sends data again and no longer crashes. If a trainer app gets stuck on an old Bluetooth connection, BikeControl tells you to pair again.
- Android: controllers that drop after a long session are found again.
- Gamepads you forget stay forgotten after a restart.
- TrainingPeaks Virtual: the controller no longer keeps spinning after it connects, and two iPhones no longer clash.
- Target Power no longer feels suddenly very heavy when you slow down on trainers with a slow cadence reading (e.g. Decathlon D500).
- Virtual speed includes your front chainring.
- The Windows overlay opens with the opacity and position you saved.
- Shimano crank power meters are recognised as power meters.

[Read about BikeControl 7.5 on the blog](https://bikecontrol.app/blog/bikecontrol-7-5-power-lock-linux-apps/)

### 7.4.0 (29-10-2026)
**Features**:
- Chain on the trainer: set the chainring and cog your real chain sits on, and every virtual gear feels like its real counterpart.
- ERG your way: start at your last target or your current power, with a step of 1, 5, 10 or 25 W.
- Ride Cave and Velotoss are now officially supported via OpenBikeControl.
- Gamepads rumble when you shift.
- MUOV smart bike buttons (beta) and better virtual shifting on modern trainers.

**Fixes**:
- Shimano Di2: hood and satellite buttons work in button mode.
- A controller you disconnect "for this session" stays disconnected.
- Magene PES-P power meters are recognised.

[Read about BikeControl 7.4 on the blog](https://bikecontrol.app/blog/bikecontrol-7-4-customizability-fun-apps/)

### 7.3.0 (19-10-2026)
**Features**:
- Shimano Di2: much better integration. The shifters work as BikeControl buttons right away, without assigning D-Fly channels in the E-Tube app first. The Di2 shifts normally again once BikeControl disconnects, and no Di2 setting is changed.
- Biketerra is now officially supported: it connects to BikeControl over Bluetooth via OpenBikeControl, with buttons and steering.
- Stages SB20: the bike's shift buttons work as a controller (beta).

**Fixes**:
- Gamepads keep working while the trainer app is in the foreground (Android, macOS, Windows).
- Improved virtual shifting on trainers that apply gears without confirming them (KICKR family, Tacx Neo).
- Van Rysel trainers are now detected

[Read about BikeControl 7.3 on the blog](https://bikecontrol.app/blog/bikecontrol-7-3-di2-biketerra-steering/)

### 7.2.0 (08-10-2026)
**Features**:
- A new look with Ride, Devices, Activity and Settings tabs.
- Rides are recorded automatically, with zones, gears and .fit export to Strava, Apple Health or Health Connect.
- Reworked phone steering with improved accuracy and calibration; OpenBikeControl apps can steer from the real handlebar angle - including Elite Sterzo and Rizer (thanks @michidk).
- Clearer setup steps and a new Plan & account page.
- BKool Trainer support

**Fixes**:
- More reliable network check and connections
- Wahoo KICKR Bike adjustments
- Friendlier messages and in-app answers when something doesn't work.

[Read about BikeControl 7.2 on the blog](https://bikecontrol.app/blog/bikecontrol-7-2-a-fresh-look-simpler-to-ride/)

### 7.1.0 (29-09-2026)
**Features**:
- Smoother first-time setup, with a clearer Help Center and support flow.
- Accessibility: all buttons are labelled for screen readers, toasts are read aloud, touch targets on phones are larger, and "Reduce motion" is respected.
- A refreshed light and dark theme that's easier to read.

**Fixes**:
- Home: a trainer that is still connecting no longer briefly shows "lost connection".
- Text on phones is a more comfortable size, and the last English-only text is now translated.
- Faster home screen and workout history.

### 7.0.0 (18-09-2026)
**Features**:
- Sensors: pair a heart-rate strap, cadence sensor or power meter and choose, per signal, whether your trainer app gets the trainer's reading or the sensor's, over the one Bridge connection you already have.
- AirPods Pro 3 & Apple Watch heart rate (iOS 26) flows from Apple Health into your trainer app. No strap needed.
- Save rides to Apple Health (iOS, Pro): with a smart trainer connected, BikeControl records your ride on its own and saves it to Apple Health as an indoor cycling workout with power, cadence, speed, distance, heart rate and energy — for MyWhoosh, TrainingPeaks Virtual, Apple TV setups and any other app that doesn't write to Health itself.
- New Sensors page: broadcast "BikeControl" over Bluetooth or Wi-Fi, so Zwift on an Apple TV or MyWhoosh on a PC pairs it like a strap, trainer or not.
- Better virtual shifting from a real cadence sensor: an external cadence sensor feeds virtual shifting directly, which sharpens it on trainers with a poor cadence signal and makes it work on trainers that report none at all.
- Shift feedback: optional sound and vibration on this phone or tablet on every shift, with a distinct cue when you reach the last gear.

[Read about BikeControl 7.0 on the blog](https://bikecontrol.app/blog/bikecontrol-7-0-one-connection-for-everything/)

**Fixes**:
- Smart trainers: trainers with no cadence signal (ThinkRider XX Pro and others) get a felt step on every gear that holds; the ThinkRider ramp follows your gear ratios; Tacx Neo appears on Windows; improved compatibility with more FTMS and Zwift Ready trainers under virtual shifting.
- Resistance self-test runs on trainers that report no cadence and keeps its step-by-step log in the support bundle.
- TrainerRoad: the Bridge now pairs with and is controlled by TrainerRoad over the network.

### 6.6.0 (31-08-2026)
**Features**:
- FulGaz & Tacx Training apps are now supported: BikeControl acts as a Bluetooth smart trainer to it on a second device and provides the virtual shifting.
- New Help Center
- Improved compatibility with Zwift Ready & FTMS smart trainers
- Desktop floating overlay: a new 20-100% opacity slider lets you fade it over your trainer app.

**Fixes**:
- Rouvy: Zwift Ride D-pad up/down and left/right now navigate menus over the network, your gear and shifting are no longer overridden by Rouvy's own gear stream, and the trainer's FTMS service is back in Rouvy's device list.
- Android gear overlay: it now closes when you close the app, keeps the screen awake during a ride, and re-tops itself when a trainer app comes to the front.
- Zwift Ride: no more false "update firmware" prompt on a healthy unit.
- Zwift Click V2: one press now triggers exactly one action in Zwift.
- Improved network recovery when e.g. your internal IP changes

[Read about BikeControl 6.6 on the blog](https://bikecontrol.app/blog/bikecontrol-6-6-more-trainers-more-apps/)

### 6.5.0 (22-08-2026)
**Features**:
- Tacx Training is now selectable as a trainer app: the Bridge shows up in its device list over the network, and your controller buttons drive its keyboard shortcuts (pause/resume, quit, difficulty, screens, skip step).
- Zwift Click V2: when you use the right side only, the puck no longer falls asleep after a minute of inactivity — and the LEDs stay on.
- Network issues: you can now troubleshoot network related issues, e.g. connection to MyWhoosh
- Virtual Shifting:
  - shifting on Zwift Ready trainers now feels instant
  - more FTMS trainers are supported
  - a new resistance test lets you confirm your trainer really responds

### 6.4.0 (10-08-2026)
**Features**:
- Added a guided setup on first launch
- Zwift Click V2: a new full-screen explainer lets you choose your unlock mode when the controller is first discovered — right side only (no Zwift unlock and no restarts, ever) or unlock with Zwift (both controllers, re-unlock every 24 hours). Picking the right side also remaps it so ＋ shifts up and B shifts down, since one puck now covers both directions.
- Trainer connection: a new "Help me decide" link explains the connect modes before you pick one.

**Fixes**:
- Accessories (Headwind, KICKR Climb) now appear on the main screen, so one that isn't yours — a neighbour's fan picked up through the wall — can be opened and put on the ignored list.
- Windows: connection issues with virtual trainers are solved for MyWhoosh & Rouvy  
- SRAM AXS: the shifter no longer disconnects after about three minutes of coasting.
- Windows: Bluetooth advertising fixes when switching the Virtual Shifting transport.

### 6.3.0 (09-07-2026)
**Features**:
- SRAM AXS: After a lot of tinkering, SRAM AXS levers are now fully supported - all individual buttons are supported now.
- WHEELTOP EDS shifters (beta): use your EDS OX or TX shifter as a controller — top/bottom buttons shift up/down by default and are fully remappable.
- The Strappo Trainer app is now officially supported

[Read about BikeControl 6.3 on the blog](https://bikecontrol.app/blog/bikecontrol-6-3-sram-wheeltop-release/)

### 6.2.0 (26-06-2026)
**Features**:
- Virtual front derailleur: adds a second chainring (2× drivetrain) for more realism. The new assignable "Front Shift (Chainring)" action toggles between your small and large rings, changing resistance by the exact chainring ratio while staying on the same rear cog.
- SRAM style shifting: when you click shift up & down at the same time, the front chainring switches
- iOS / iPadOS: Floating gear overlay (Picture-in-Picture): your current gear can now show in a floating window over your trainer app during a ride.
- Screen recording: a new assignable "Record Screen" action starts a screen recording from a controller button.

[Read about BikeControl 6.2 on the blog](https://bikecontrol.app/blog/bikecontrol-6-2-virtual-front-derailleur/)

### 6.1.0 (19-06-2026)
**Features**:
- WiFi enabled Smart Trainers are now supported
- Zwift Click V2: the new unlock handling is now available to everyone. A new "Use new unlock method" setting lets you switch back to the classic single controller at any time.
- To conserve battery, Bluetooth Controllers are disconnected after a few minutes when BikeControl is no longer connected to your trainer app (e.g. training session ended)

### 6.0.0 (06-06-2026)
 
TrainingPeaks has now partnered with BikeControl, supporting a whooping number of 28 mappable controller actions!

[Read about the TrainingPeaks partnership on the blog](https://bikecontrol.app/blog/trainingpeaks-bikecontrol-partnership/)

**Features**:
- Zwift Click V2: Pro users will now no longer require unlocking with Zwift every 24 hours – hooray! Once some feedback is collected, it will be available for Base users as well :) 

### 5.6.0 (02-06-2026)

- Zwift Play firmware 2.0.1 is now supported

Connection overhaul:
- Network connection to Zwift is now improved: only connect to a single device in Zwift, instead of two (one for the trainer and one for the controller).
- lots of internal changes to make the connection process more reliable and robust. 

### 5.5.0 (14-05-2026)

**Features**:
Virtual Shifting overlay:
- on macOS, Windows, and Android you can now show the Smart Trainer gear & more on top of your trainer app, when using the virtual shifting functionality introduced in 5.4.0
- on iOS the gears can be shown as part of the Dynamic Island / Live Activity functionality

Virtual Shifting:
- Support for virtual shifting for devices without FTMS:
  - FE-C over BLE devices (e.g. Tacx trainers)
  - fix for Zwift ready Smart Trainers
- new Cadence filter setting to suppress sensor spikes that cause resistance pulses

### 5.4.0 (05-05-2026)

You can now connect your smart trainer directly to BikeControl. Connect your trainer for:
- Fully customize Virtual Shifting gears to your liking
- Add virtual shifting capability if your trainer app doesn't support it
- Direct gear / intensity / mode changes via your controller
- Start a mini workout
- Proxy Bluetooth devices to WiFi
- and much more.

**Other new Features**:
- In-app chat support: reach out from the app with attachments and diagnostics
- Redesigned controller visualization with per-device contours: adjust buttons right from the main screen
- Android: broadcast a custom Intent on button press – connect your controller to automation apps like MacroDroid or Tasker to turn your phone into a ringbell, trigger Shortcuts, toggle lights, and more

**Fixes**:
- Many UI adjustments and bug fixes

[Read about BikeControl 5.4 on the blog](https://bikecontrol.app/blog/bikecontrol-5-4-smart-trainers-virtual-shifting/)

### 5.3.0 (15-04-2026)

Rouvy is now officially supported by BikeControl! Read more about it [in our blog](https://bikecontrol.app/blog/rouvy-bikecontrol-integration)

**Features**:
- Long press now repeats the single click action by default, useful for continuous gear shifting or volume adjustments
- Improved Gamepad support

**Fixes**:
- Bluetooth Media Remotes now trigger actions correctly
- a number of UI improvements and bug fixes

### 5.2.0 (06-04-2026)
Great news for MyWhoosh users: MyWhoosh has partnered with BikeControl to provide official support for controller hardware.

- A new network-based connection method is now available on all platforms, deprecating the previous “Link” connection method
- To use it, open the connection screen in MyWhoosh and tap the OpenBikeControl icon in the top right

This integration enables seamless and reliable controller support directly within MyWhoosh.

Read the full announcement for more details:
https://bikecontrol.app/blog/mywhoosh-bikecontrol-partnership

### 5.1.0 (25-03-2026)
**Features**:
- show latest blog posts from bikecontrol.app
- Add two extra Wahoo KICKR headwind actions for cyclic speed increase/decrease (thanks @Tumlinh)

**Fixes**:
- offer "Mark as unlocked" to mark your Click V2 as unlocked when having unlocked manually

### 5.0.0 (10-03-2026)

****BikeControl Pro is now available - subscribe to the Pro version to support the project and get access to newly added features. *Everyone who has already purchased will keep all their functions*.

Pro Features:
- Cross Platform license: use the same subscription on all your devices (Windows, macOS, Android, and iOS) without additional charge
- Synchronize and backup your keymap settings across devices
- Individual actions for single, long, and double clicks, e.g. hold a button to steer, double click to perform a specific action. This means your two button devices can now have up to 6 different actions!
- Windows, iOS, macOS: start any command/Shortcut, e.g. capture a screenshot, screen video, open a specific app, ... the possibilities are endless!
- Windows, macOS: new screenshot action to capture a screenshot of the current screen and save it to your specified folder
- Android: Open Assistant
- and much more to come in the future!

**Features**:
- New app design - let me know what you think about it!
- Bluetooth media buttons are now supported on iOS
- Shimano Di2: long press and double clicks are now supported:
  - perform steering using long presses
  - gear changes are now reflected properly without losing any button presses
- support for Wahoo KICKR BIKE V1 & KICKR BIKE V2
- App is now available in Spanish

**Fixes**:
- macOS: Send keyboard key even if the trainer app isn't in foreground
- You can now download BikeControl on Windows without the Microsoft Store****

[Read about BikeControl 5.0 on the blog](https://bikecontrol.app/blog/bikecontrol-5-release/)

### 4.7.0 (04-02-2026)

**Features**:
- new connection method: act as Bluetooth Keyboard:
Your device can now act as Bluetooth keyboard, allowing you to send keyboard shortcuts (e.g. for virtual shifting) directly to your connected device. Especially useful for tablets / iPads.
- added new keyboard shortcuts for Rouvy (Kudos, Pause workout)

**Fixes**:
- you can now finally buy the full version on Android :)
- save "Enable Media Key detection" setting across app restarts
- UI adjustments and fixes in the controller configuration screen
- iOS: Remote pairing now works again

### 4.6.0 (28-01-2026)

**Features**:
- Improve Zwift Click V2 connection and handling
- Buttons in Configuration are now grouped by device

### 4.5.0 (22-01-2026)

**Features**:
- Android: simulate additional actions for local connection method (Left, Down, Right, Up, Select, Back, Home, Recent Apps)
  - control your phone with your controller
  - control UI within the trainer app (if supported)
- BikeControl now supports individual mapping when you use more than one Cycplus BC2 and ThinkRider VS200 controller
- Windows & macOS: allow configuration of volume keys on Bluetooth HID devices

### 4.4.0 (16-01-2026)

**Features**:
- Support for Thinkrider VS200

**Fixes**:
- Android: Local connection method allows passing keyboard events to the trainer app
- macOS: Compatibility with macOS Tahoe
- Windows: send keyboard events to the correct window when using multiple monitors or when another app is focused
- Windows: fix media key detection

### 4.3.0 (07-01-2026)

**Features**:
- Onboarding for new users
- support controlling music & volume for Windows, macOS, and Android
- App is now available in Italian (thanks to Connect_Thanks2613)

**Fixes**:
- Vibration setting now available for Zwift Ride devices

### 4.2.0 (20-12-2025)

BikeControl now offers a free trial period of 5 days for all features, so you can test everything before deciding to purchase a license. Please contact the support if you experience any issues!

**Features**:
- support for SRAM AXS/eTap
  - only single or double click is supported (no individual button mapping possible, yet)
- use your phone/tablet for steering by attaching your device on your handlebar!
- App is now available in Polish (thanks to Wandrocek)

**Fixes**:
- You will now be notified when a connection to your controller is lost
- improved UI of the Keymap customization screen

### 4.1.0 (16-12-2025)

**Features**:
- control your trainer manually without requiring a controller - just like a Companion app
- support for Wahoo KICKR HEADWIND: control the fan via your controller 

**Fixes**:
- Gamepads: handle analog values correctly on Windows
- MyWhoosh: updated default keymap to use the new A+D keys for steering 

### 4.0.0 (07-12-2025)

- a brand-new design
  - Accessibility Permission is now optional on Android
- Zwift is now fully supported on all operating systems
    - you can choose between network based control or bluetooth based control
- MyWhoosh can now also be controlled with BikeControl running on the same iPad / iPhone
- Translations available in German and French
- support for Wahoo KICKR BIKE PRO
- support for the OpenBikeControl protocol for supported Trainer apps
  - this enables seamless and official integration, independent of the operating system
  - learn more at https://openbikecontrol.org

### 3.6.0 (23-11-2025)

SwiftControl is now called BikeControl!

**Features:**
- show a list of predefined keymaps for the selected trainer app when using a custom keymap
- status icons so it's clear what's missing

**Fixes:**
- Update Rouvy keymap to support virtual shifting in their latest version 

### 3.5.0 (16-11-2025)
**New Features:**
- Dark mode support
- Cycplus BC2 support (thanks @schneewoehner)
- Ignored devices now persist across app restarts - remove them from ignored devices via the menu

**Fixes:**
- resolve issues during app start

### 3.4.0 (08-11-2025)
**New Features:**
- Support for Shimano Di2
- Support Keyboard shortcuts with modifier keys (Ctrl, Alt, Shift, ...)
- Support cheap BLE HID remotes 
- add Keymap for Rouvy, supporting the new keyboard shortcuts for virtual shifting

**Fixes:**
- fix detection of Elite Square Sterzo devices
- recognize cheap Bluetooth device clicks also when BikeControl is in the background

### 3.3.0 (31-10-2025)

**New Features:**
- Support for Elite Sterzo (thanks @michidk)
- Support for Gamepads
- Support for cheap bluetooth remotes (such as [these](https://www.amazon.com/s?k=bluetooth+remote))
- you can now customize the Keymap right from the Customize section
- show signal strength of connected devices (thanks @michidk)
- Android and Windows only: simulate bluetooth controllers
  - enables gamepad and bluetooth remotes support for Zwift, Rouvy and Biketerra

**Fixes:**
- fix firmware version display for Zwift Click V2 devices
- fix touch position on some Android devices
- Wahoo Kickr Bike Shift can now be connected
- update default keymap for TrainingPeaks

### 3.2.0 (2025-10-22)
- a brand-new way of controlling MyWhoosh:
  - device pairing no longer required as mouse emulation is no longer needed  
  - BikeControl can now stay in the background
  - more devices can be controlled
  - do more, such as define Emotes, Camera angles, and steering

### 3.1.0 (2025-10-17) 
- new app icon
- adjusted MyWhoosh keyboard navigation mapping (thanks @bin101)
- support for Wahook Kickr Bike Shift (thanks @MattW2)
- initial support for Elite Square Smart Frame
- reconnects to your device automatically when connection is lost
- BikeControl now warns you if your device firmware is outdated
- BikeControl is now available in Microsoft Store: https://apps.microsoft.com/detail/9NP42GS03Z26

### 3.0.3 (2025-10-12)
- BikeControl now supports iOS!
  - Note that you can't run BikeControl and your trainer app on the same iPhone due to iOS limitations but...:
- You can now use BikeControl as "remote control" for other devices, such as an iPad. Example scenario:
    - your phone (Android/iOS) runs BikeControl and connects to your Click devices
    - your iPad or other tablet runs e.g. MyWhoosh (does not need to have BikeControl installed)
    - after pairing BikeControl to your iPad / tablet via Bluetooth your phone will send the button presses to your iPad / tablet
- Ride: analog paddles are now supported thanks to contributor @jmoro
- you can now zoom in and out in the Keymap customization screen

### 2.6.3 (2025-10-01)
- fix a few issues with the new touch placement feature
- add a workaround for Zwift Click V2 which resets the device when button events are no longer sent
- fix issue on Android and Desktop where only a "touch down" was sent, but no "touch up"
- improve UI when handling custom keymaps around the edges of the screen

### 2.6.0 (2025-09-30)
- refactor touch placements: show touches on screen, fix misplaced coordinates - should fix #64
- show firmware version of connected device
- Fix crashes on some Android devices
- warn the user how to make Zwift Click V2 work properly
- many UI improvements
- add setting to enable or disable vibration on button press for Zwift Ride and Zwift Play controllers

### 2.5.0 (2025-09-25)
- Improve usability
- BikeControl is now available via the Play Store: https://play.google.com/store/apps/details?id=de.jonasbark.swiftcontrol
  - BikeControl will continue to be available to download for free on GitHub
  - contact me if you already donated and I'll get a voucher for you :)

### 2.4.0+1 (2025-09-17)
- Windows: fix mouse clicks at wrong location due to display scaling (fixes #64)

### 2.4.0 (2025-09-16)
- Show an overview of the keymap bindings
- Allow customizing an existing keymap
- Add more donation options

### 2.3.0 (2025-09-11)
- Add support for latest Zwift Click v2

### 2.2.0 (2025-09-08)
- Add Long Press Mode option for custom keymaps - buttons can now send sustained key presses instead of repeated taps, perfect for movement controls in games (fixes #61)
- Windows: adjust key sending method to improve compatibility with more apps (fixes #62)

### 2.1.0 (2025-07-03)
- Windows: automatically focus compatible training apps (MyWhoosh, IndieVelo, Biketerra) when sending keystrokes, enabling seamless multi-window usage

### 2.0.9 (2025-05-04)
- you can now assign Escape and arrow down key to your custom keymap (#18)

### 2.0.8 (2025-05-02)
- only use the light theme for the app
- more troubleshooting information

### 2.0.7 (2025-04-18)
- add Biketerra.com keymap
- some UX improvements

### 2.0.6 (2025-04-15)
- fix MyWhoosh up / downshift button assignment (I key vs K key)

### 2.0.5 (2025-04-13)
- fix Zwift Click button assignment (#12)

### 2.0.4 (2025-04-10)
- vibrate Zwift Play / Zwift Ride controller on gear shift (thanks @cagnulein, closes #16)

### 2.0.3 (2025-04-08)
- adjust TrainingPeaks Virtual key mapping (#12)
- attempt to reconnect device if connection is lost 
- Android: detect freeform windows for MyWhoosh + TrainingPeaks Virtual keymaps 

### 2.0.2 (2025-04-07)
- fix bluetooth scan issues on older Android devices by asking for location permission

### 2.0.1 (2025-04-06)
- long pressing a button will trigger the action again every 250ms

### 2.0.0 (2025-04-06)
- You can now customize the actions (touches, mouse clicks, or keyboard keys) for all buttons on all supported Zwift devices
- now shows the battery level of the connected devices
- add more troubleshooting information

### 1.1.10 (2025-04-03)
- Add more troubleshooting during connection

### 1.1.8 (2025-04-02)
- Android: make sure the touch reassignment page is fullscreen

### 1.1.7 (2025-04-01)
- Zwift Ride: fix connection issues by connecting only to the left controller
- Windows: connect sequentially to fix (finally?) fix connection issues
- Windows: change the way keyboard is simulated, should fix glitches

### 1.1.6 (2025-03-31)
- Zwift Ride: add buttonPowerDown to shift gears
- Zwift Play: Fix buttonShift assignment
- Android: fix action to go to next song
- App now checks if you run the latest available version

### 1.1.5 (2025-03-30)
- fix bluetooth connection #6, also add missing entitlement on macOS

### 1.1.3 (2025-03-30)
- Windows: fix custom keyboard profile recreation after restart, also warn when choosing MyWhoosh profile (may fix #7)
- Zwift Ride: button map adjustments to prevent double shifting
- potential fix for #6 

### 1.1.1 (2025-03-30)
- potential fix for Bluetooth device detection

### 1.1.0 (2025-03-30)
- Windows & macOS: allow setting custom keymap and store the setting
- Android: allow customizing the touch area, so it can work with any device without guesswork where the buttons are (#4)
- Zwift Ride: update Zwift Ride decoding based on Feedback from @JayyajGH (#3)

### 1.0.6 (2025-03-29)
- Another potential keyboard fix for Windows
- Zwift Play: actually also use the dedicated shift buttons 

### 1.0.5 (2025-03-29)
- Zwift Ride: remap the shifter buttons to the correct values

### 1.0.0+4 (2025-03-29)
- Zwift Ride: attempt to fix button parsing
- Android: fix missing permissions
- Windows: potential fix for key press issues

### 1.0.0+3 (2025-03-29)

- Windows: fix connection by using a different Bluetooth stack (issue #1)
- Android: fix non-working touch propagation (issue #2)
