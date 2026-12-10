# SWD Programmer

Turns your VESC-based ESC into an SWD programmer. With it you can flash firmware to other chips, such as:

* The built-in Bluetooth module (nRF51/nRF52) of many VESC-based ESCs.
* A VESC BMS, VESC power switch or other STM32-based VESC hardware, for example to recover one that no longer boots.
* An nRF-based remote, such as the Wand remote.

It is based on the Black Magic Probe, which used to be built into the VESC firmware.

It also runs on the VESC Express and other ESP32-based VESC devices, as the separate package **SWD Programmer Express**.

## Wiring

Connect the target to the ESC that runs this package:

| ESC | Target |
|---|---|
| SWDIO | SWDIO |
| SWCLK | SWCLK |
| GND | GND |

Keep the wires short: no longer than about 20 cm, and preferably under 10 cm. SWD is not made for long wires, and with longer ones connecting or uploading fails, or the firmware is written with errors. Running GND next to SWDIO and SWCLK, or twisting them together, also helps. If you cannot avoid longer wires, choose a lower **Speed**, see below.

The target must be powered, either from its own supply or from the 3.3 V pin of the ESC.

Other pins of the ESC can be used instead of SWDIO and SWCLK, for example COMM_RX and COMM_TX. Choose them in the SWDIO and SWCLK lists.

The built-in Bluetooth module needs no wiring. Its SWD pins are connected inside the ESC.

On the VESC Express, use any two free GPIOs for SWDIO and SWCLK, and choose their numbers in the lists.

## Usage

1. Install this package on the ESC you program from, or SWD Programmer Express on an Express. It replaces any other Lisp script or package on that ESC until you install the other one again.
2. Open the package UI.
3. Leave **Speed** at Normal, unless the wires are long or uploads fail. Slower speeds give the signals more time, at the cost of a slower upload.
4. Click **Connect**, or **Built-in nRF** to program the built-in Bluetooth module. The connected chip is shown below the buttons.
5. Choose what to upload:
	* **Firmware:** pick one of the firmwares that come with VESC Tool for the connected chip.
	* **File:** choose your own .bin or .hex file. A .bin file is written to the start of the flash, a .hex file to the addresses in it.
6. Click **Upload**. The flash is erased first, then the firmware is written and the chip is restarted. With **Verify** checked, every part is read back and compared, which is slower but safer.
7. Click **Disconnect** when you are done.

While connected, the SWD pins of the ESC are used for programming, so that ESC cannot itself be programmed over SWD. Disconnect, or close the package UI, to release them.

## More tools

* **Reset** restarts the connected chip.
* **Erase Flash** erases all flash of the connected chip.
* **UICR** reads, writes and erases the configuration registers of nRF chips.
* **Terminal** runs the Black Magic Probe terminal commands, such as `bm_swdp_scan` to list the chips that are found. Type `help` for all commands.

## Requirements

* A VESC-based ESC, or a VESC Express with firmware 7.00 or later.
* For **Built-in nRF**: VESC firmware 8.00 or later, and hardware with the module connected over SWD.
* VESC Tool from July 2024 or later, and a newer one for .hex files.

## Troubleshooting

* **Could not connect to target:** check the wiring, that the wires are short and that the target is powered. With long wires, try a lower Speed. Try `bm_swdp_scan` in the Terminal tab.
* **The pins are not available on this hardware:** this hardware does not have the selected pins, or the firmware is too old to know them.
* **Verification failed:** the wires are most likely too long. Make them shorter, or choose a lower Speed, and try again.

## For developers

The UI talks to a native library over custom app data. The first byte of each message is the command. Every reply is the command, a signed 16-bit result and, for memory reads, the data.

| Command | Data | Result |
|---|---|---|
| 0 Connect | | Target type, < 0 on failure |
| 1 Erase flash | | 1, or < 0 on failure |
| 2 Write flash | u32 address, data | 1, or < 0 on failure |
| 3 Reboot | | 1, or < 0 on failure |
| 4 Halt | | 1 |
| 5 Disconnect | | 1 |
| 6 Set pins | VESC_PIN of SWDIO, VESC_PIN of SWCLK | 1, or -1 when the hardware does not have them |
| 7 Read memory | u32 address, u16 length (max 256) | 1 and the data, or < 0 |
| 8 Write memory | u32 address, data | 1, or < 0 on failure |
| 9 Erase UICR | | 1, or < 0 on failure |
| 10 Terminal | Command line, such as `bm_swdp_scan` | The attached target type, 0 for none |
| 11 Set speed | u16 delay loops per clock edge, 0 for full speed | 1 |

While a terminal command runs, its output is sent as text messages that start with the byte 0x80.

The pins are VESC_PIN values from vesc_c_if.h. The built-in nRF module has its SWD pins as NRF_SWDIO and NRF_SWCLK.
