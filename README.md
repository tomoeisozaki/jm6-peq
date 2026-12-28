# JM6 PEQ

An experimental 9-band equalizer for the **JCALLY JM6 Pro 2** USB-C DAC on macOS. The filters run on the chip inside the DAC, not on your Mac.

![JM6 PEQ window](docs/screenshot.png)

## Read this first

- **Only for the JM6 Pro 2 with firmware 9.5.2.5.** The app checks the device name and firmware version and refuses anything else. The regular JM6 Pro has not been tested.
- **It does not modify the firmware.** The EQ is kept in the DAC's RAM, so it is lost when you unplug the DAC. If something sounds wrong, unplug it and plug it back in.
- **Start at a low volume.** Raising a slider makes the sound louder and can cause distortion.
- **Tested on a single DAC.** EQ values were confirmed by reading them back from the DAC, but the effect on the sound has not been measured with instruments.

## Disclaimer

This project is an **experiment**, made without official vendor documentation. The author and contributors are **not responsible** for damage to your DAC, earphones or other devices, hearing damage, data loss, or a voided warranty. By using it, you accept these risks.

## Requirements

- macOS 14 or later
- Xcode Command Line Tools. If you don't have them, run `xcode-select --install`

## Installation

1. Download this project (**Code > Download ZIP**) and extract it, or use `git clone`.
2. Open Terminal, type `cd ` (with a space), drag the folder into the Terminal window, and press Enter.
3. Build the app:

   ```sh
   zsh build-jm6-app.sh
   ```

4. Open it:

   ```sh
   open "JM6 PEQ.app"
   ```

You do not need to dump or flash any firmware.

## Usage

The app's interface is currently in Indonesian. The labels you need are translated below.

1. Plug in the DAC and open the app. A green dot means the DAC was read successfully.
2. Drag a slider. The EQ is sent when you release it.
3. Double-click a slider to return it to 0, or click **Flat semua** (reset all) to reset every band.
4. **Save preset** saves your settings to a file. After **Load preset**, click **Apply ke DAC** (apply to DAC).

Use **Advanced** mode to set the filter type, frequency, gain and Q of each band. The example preset in the `presets` folder needs this mode.

If the sample rate changes, click **Apply ke DAC** again so the filters are recalculated.

You can close the app after the EQ has been applied. It stays active until the DAC loses power.

## Troubleshooting

| Problem | Solution |
|---|---|
| The DAC is not detected | Unplug it, wait 5 seconds, plug it back in, then click **Read DAC** |
| "Expected JM6PRO_2 firmware 9.5.2.5" | Your DAC has a different version, which is not supported. Do not remove the check |
| Distorted sound | Lower the volume or reduce the raised sliders |
| Cannot apply at 352.8 or 384 kHz | Very low filters exceed the DAC's precision. Use 192 kHz or lower |
| The EQ is gone | This is normal after unplugging. Load your preset and apply it again |

## Roadmap

The long-term goal is to support all devices: other DACs, other firmware versions, and Windows, Linux and Android. **Only the JM6 Pro 2 on macOS is supported today**, and there is no schedule for the rest. Every DAC has to be tested first, so please do not edit the code to force the app onto an unsupported device.

## Reporting problems

Open an **issue** and include your macOS version, sample rate, DAC firmware version, and the contents of the **Log** button. Please do not upload firmware files.

## For developers

The EQ protocol is described in [docs/PROTOCOL.md](docs/PROTOCOL.md). The build also creates a command-line tool, `jm6-peq`. Run it without arguments to list its commands. To test without a DAC:

```sh
"JM6 PEQ.app/Contents/MacOS/JM6 PEQ" --self-test
```

## License

[MIT](LICENSE). This is an independent project, not affiliated with JCALLY, Synaptics, Conexant or TTGK. This repository contains no vendor firmware.
