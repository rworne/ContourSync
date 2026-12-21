# US meter clock-setting observation

Source: user-provided iOS sysdiagnose capture (2026-12-20, UTC−8).

The HCI summary reports no matching `bluetoothd-hci*.pklg` files. However, unified Core Bluetooth logs include the original Ascensia app's readable characteristic-write requests for the user's meter.

At local **2026-12-20 19:20:30.372**, the original app writes with response to value handle `0x0027`. The discovered service map identifies this as:

- Service: `00000000-0002-11E2-9E96-0800200C9A66`
- Characteristic: `00001022-0002-11E2-9E96-0800200C9A66` (write + indicate)
- Payload: `44 EA 07 0C 15 03 14 1E 20 FE 00 00`

The first byte is the observed time-setting opcode. The next seven bytes match the iPhone's UTC date/time, **2026-12-21 03:20:30 UTC**. The next two bytes interpreted as signed little-endian minutes are **−480**, matching the local UTC−8 offset. The final two bytes are zero in this capture; their semantics are not established.

At local **19:20:45.260**, the app sends the same structure with seconds updated to `2D` (45):

`44 EA 07 0C 15 03 14 2D 20 FE 00 00`

These observations identify a concrete clock-write candidate. The user reports that the original app changed the meter from 17:20 to 19:20. The extracted request logs alone do not prove this candidate works independently or fully specify the surrounding protocol.

## Implementation boundaries

ContourSync generates a fresh request from iOS time; it never replays the captured date/time. The vendor path is limited to the exact meter identity associated with this diagnostic capture and requires the matching writable characteristic plus a readable standard Current Time characteristic. The standard Current Time characteristic itself remains read-only on this meter.

Only the readable time-setting command is implemented. Other vendor setup messages are not interpreted or replayed. A rejection is reported as a rejection. A successful ATT write is followed by a fresh Current Time read, and success is shown only if the returned clock matches iOS within ten seconds. This does not claim that a clock which already matched was changed.

The two trailing zero bytes are retained as observed. Vendor writes are refused while iOS reports daylight saving time, because this winter capture does not establish how that case should be represented. UTC date rollover, signed timezone offsets, both observed payloads, and DST refusal have regression coverage. The user has since verified hardware acceptance: changing the physical meter clock and using Set meter date and time from iOS restores the current time, and the read-back status reports “Meter time verified against iOS.” Daylight-saving behavior remains unverified.
