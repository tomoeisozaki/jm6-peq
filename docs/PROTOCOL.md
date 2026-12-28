# JM6 Pro 2 EQ protocol

Observed on one JCALLY JM6 Pro 2 (`JM6PRO_2`, USB `06cb:1595`, CX31993, firmware 9.5.2.5). Coefficient writes were confirmed by readback. The analog output has not been measured.

## Transport

HID output and input reports, ID 1, 62 bytes. All values are little-endian.

| Offset | Request | Reply |
|---|---|---|
| 0 | Report ID, `1` | `1` |
| 2 | Word count (u16) | Word count, or a negative error (i16) |
| 4 | Command (u16) | Command with bit 15 set |
| 6 | Module `0xB32D2300` (u32) | Same |
| 10 | Up to 13 u32 words | Reply words |

The device keeps returning its last reply. Accept a reply only if its command matches and it cannot be left over from an identical earlier command.

## Commands

| Command | Count | Request words | Reply |
|---|---|---|---|
| `0x0103` get version | 13 | none | 4 words: `9 5 2 5` |
| `0x01BE` read filter | 13 | channel, band | 8 words, same layout as below |
| `0x00BE` write filter | 8 | channel, band, format, b0, b1, b2, -a1, -a2 | status 0 |

- Channel is 0 or 1, band is 1 to 9.
- Format 3 is signed Q22, so 1.0 is `4194304`. Values must fit in 24 bits.
- Negative coefficients read back as unsigned 24-bit values and need sign extension.
- A flat band is `4194304 0 0 0 0`.
- Settings are volatile: they were lost after a replug.
- Coefficients depend on the playback sample rate.

Very low filters at 352.8 and 384 kHz lose accuracy or cannot be represented, because their poles are too close to the unit circle for 24-bit coefficients.

Other commands exist and some can permanently damage the device. Do not probe commands at random.
