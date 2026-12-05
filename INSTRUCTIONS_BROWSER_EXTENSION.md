## What is the browser extension?

Some trainer apps run in the browser, for example [Grimpa](https://www.grimpa.cc). They find controllers over Bluetooth, but a computer's browser cannot see a Bluetooth device that the same computer pretends to be. So when Grimpa and BikeControl run on the same computer, BikeControl can't reach Grimpa over Bluetooth.

The BikeControl browser extension closes that gap. It adds BikeControl's devices to the trainer app's Bluetooth device list:

- **BikeControl**, the controller: your button presses go from BikeControl to the trainer app.
- **BikeControl's virtual trainer** (for virtual shifting): the trainer app controls your trainer through BikeControl, as it does with the Bridge in Zwift or MyWhoosh.

The trainer app doesn't need any changes, and your login stays as it is. Your heart rate monitor and other sensors still connect through the browser's normal Bluetooth device chooser.

## Which browsers work?

Chrome, Microsoft Edge, Brave and Opera on macOS, Windows and Linux, and Safari on macOS.

Safari has no Bluetooth for websites at all. With the extension, the trainer app finds BikeControl's devices in Safari, but no other Bluetooth device: connect your heart rate monitor and other sensors to BikeControl instead.

## Setup

1. Install the BikeControl extension in your browser.
   On a Mac, the Safari extension comes with BikeControl: in BikeControl, click **Turn on the Safari extension**, then tick **BikeControl** in Safari's settings. Allow it on the trainer app's website when Safari asks.
2. Open BikeControl on the same computer, choose your trainer app and "This device", and turn on **Connect using the browser extension**.
3. Open the trainer app in your browser. When it asks you to pair a controller or a trainer, a small window appears: choose the BikeControl device.
   To pair a real Bluetooth device instead, choose **Another Bluetooth device…**.

For virtual shifting, set up BikeControl's virtual trainer as usual. When the trainer app asks for a trainer, choose it in the same small window.

The extension's toolbar button shows whether it can see BikeControl.

## Install the extension before it is in the store (developer mode)

1. Download the `browser_extension` folder of the BikeControl repository.
2. Open `chrome://extensions` (in Edge: `edge://extensions`) and turn on **Developer mode**.
3. Click **Load unpacked** and choose the `browser_extension` folder.

## Troubleshooting

- **No BikeControl window appears in the trainer app:** check that BikeControl is open and **Connect using the browser extension** is on. The extension's toolbar button should say "BikeControl is running".
- **Safari doesn't list the extension:** open BikeControl once, then check Safari › Settings › Extensions again.
- **The trainer app is not on the extension's list:** the extension runs on the browser trainer apps listed on smarttrainerapps.com. For any other app, open it, click the extension's toolbar button and turn on **Use BikeControl on this site**.
