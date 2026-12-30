# ContourSync

SwiftUI iPhone app for a US CONTOUR NEXT GEN meter, Core Bluetooth glucose imports, SQLite storage, and opt-in Apple Health writes. iOS 17+, Xcode 15+. No third-party runtime dependencies.

## Screenshots

| Readings | Graph | Settings |
| :---: | :---: | :---: |
| <img src="images/main_screen.PNG" alt="Readings screen showing Latest Reading, color-coded reading cards, and My Averages" width="240" /> | <img src="images/charting.PNG" alt="14-day glucose graph with pastel range bands and legend" width="240" /> | <img src="images/settings.PNG" alt="Settings sheet for meter connection, clock prompts, time zone, and Apple Health" width="240" /> |

## Current app

- **Readings** opens first. Each reading has a card, newest first, with an Edit button and a bottom-right trash button. The six annotation icons appear only after tapping Edit, in camera/notes/activity/meal/medication/location order.
- **Connect** is the middle tab: remembered meter, automatic imports, device details, meter clock, discovery, manual imports, deletion restore, and Health settings.
- **Diagnostic** exports a bounded session log. Device identifiers and nearby device names are included, but glucose values, notes, and locations are not logged.

## Connection and imports

The app remembers one meter using its iOS peripheral UUID. Installations can optionally seed a meter identity via `Local.xcconfig` (`DIAGNOSTIC_METER_IDENTIFIER` and `DIAGNOSTIC_METER_NAME`); subsequent successful standard-glucose connections update the remembered identity. Reconnect retrieves the known peripheral without requiring another pairing scan. New meters can be discovered with **Find nearby meters**, which lists all advertising devices and places Contour names first.

**Automatically connect and import** defaults on. The app holds a pending connection for the remembered peripheral; iOS connects when it becomes available. On connection, it discovers services, compares the meter clock with iOS, and subscribes to Glucose Measurement `2A18`, optional Context `2A34`, and RACP `2A52`, counts records with `04 01`, then requests history with `01 01`. Existing records and locally deleted records are skipped by SQLite. Live measurement notifications while connected are also stored. Automatic recovery retries after disconnection or transfer failure. **Disconnect and pause** pauses reconnect until an explicit reconnect or a return to the foreground.

`bluetooth-central` background mode and Core Bluetooth state restoration are enabled. Background delivery is scheduled by iOS; immediate discovery/delivery cannot be guaranteed. Force-quitting stops background monitoring. SQLite uses complete file protection, so writes may fail while locked; history is retried on a subsequent connection. Apple Health sync runs automatically after local imports when enabled, after its read/write authorization setup has completed. Failed checks or writes remain pending for a later connection or foreground retry.

Meter wall times have no time zone. Imports use the selected meter time zone (initially the iPhone's). Confirm this matches the meter. The parser supports signed time offsets, SFLOAT concentrations, kg/L and mol/L to mg/dL conversion, and the standard location-unavailable code. It rejects malformed/unknown/future dates, nonnumeric values, control solution readings, and sensor warnings. Historical daylight-saving ambiguities cannot be resolved from these packets alone. Meal context notifications are subscribed but not automatically interpreted; user annotations can be added to cards.

## Clock setting

The app reads Current Time `1805/2A2B` and displays the meter clock. It can use a writable standard Current Time characteristic when available. This user's US meter exposes that characteristic as read + notify only.

The user's later sysdiagnose contains readable original-app writes identifying a vendor clock-setting candidate: opcode `44` on `00001022-0002-11E2-9E96-0800200C9A66`, containing UTC date/time, signed local UTC-offset minutes, and two trailing zero bytes. [Trace evidence and limits](docs/MeterClockTrace.md) records both observed requests. The app now supports this candidate specifically for the captured meter identity and requires its writable vendor characteristic plus a readable Current Time characteristic. It subscribes for command responses, writes a fresh iOS-generated timestamp, and reads Current Time back. A successful ATT write alone is never called a successful clock sync.

On **every connection**, the app reads the meter clock and compares its local wall time with the iPhone. If the absolute difference is at least **two minutes** by default, a modal offers **Correct time** and **Leave as-is**. Connect allows thresholds of 1, 2, 5, or 10 minutes. The comparison is made in the iPhone's current zone, separately from the meter-history import zone.

The modal includes a **Do not prompt again** checkbox. On either action, checking it disables future prompts for that meter; it does **not** enable silent automatic correction. The setting and threshold are persisted per meter. Re-enable **Ask to correct meter time** in Connect to restore prompting. This replaces the previous silent first-connection setting. Manual **Set meter date and time from iOS** remains available while connected and idle.

The initial history request waits for clock reading and any user decision/correction to finish. Background clock differences wait for the app to become active; an open annotation editor is not interrupted. There is at most one prompt per connection; disconnecting invalidates any pending choice. Failed/invalid/timed-out clock reads continue without changing the meter time. Previously imported timestamps are not rewritten.

The user verified this meter-specific write path independently: changing the physical meter clock and using the app's manual setting restores the current time, and the app's read-back check reports a match. Failed or unverified writes remain errors; no unrelated vendor setup messages are interpreted or replayed.

The capture was made in winter at UTC−8. The last two zero bytes have unconfirmed meaning; writes on this vendor path are refused during daylight saving time until that representation is validated. This restriction does not apply to a supported standard writable-clock path. Previously imported reading timestamps are not rewritten when the meter clock changes.

## Device details

Connect reads and caches the original Device Information strings (manufacturer `2A29`, model-number field `2A24`, hardware field `2A27` if exposed, firmware `2A26`, software `2A28`, and Device Name `2A00` if exposed). Raw values remain cached without relabeling.

For display and HKDevice metadata, the owner's product mapping is applied consistently:

| Hardware version | Model | Name |
| --- | --- | --- |
| 7902H / 7901H | Contour Next Gen | CONTOUR™ |
| 7802H / 7801H | Contour Next One | CONTOUR™ |

A recognized code may arrive in a raw field or in the advertised `Contour` + hardware + numeric serial name. Unknown identifiers retain their reported values; the app does not assign them a Contour product identity. The supplied logs confirm `7902H`, manufacturer `AscensiaDiabetesCare`, firmware `0400`, and software `0213`. Although Bluetooth labels `7902H` as its Model Number String, the app presents it as Hardware version according to this mapping.

## Cards, annotations, and deletion

Tap **Edit** on a reading card to reveal its annotation buttons. Each opens a separate sheet with Save and Cancel:

- **Camera:** Take a photo (camera permission on demand) or Add photo from library (system Photos picker). A single food photo is stored per reading. Photos are downsampled and encoded to protected local JPEG files without original EXIF/location metadata. Replacing/removing a photo removes the old file after the annotation save succeeds; Cancel does not store a new file. Deleted cards retain photos for Restore.
- **Notes:** a multiline Notes editor.
- **Activity:** a 100-character description, total duration in minutes, and None/Light/Moderate/Intense intensity.
- **Meal:** initially opens Select Carb Units with Grams (g), Carb Units (KE), Bread Units (BE), Carb Choice (CC), and Points (CP). The meal card includes a 100-character description, carbohydrate amount in the selected units, and Other carbs always in grams. Unit selection does not apply assumed conversions. Meal timing and fasting controls remain here.
- **Medication:** a 100-character medication description and optional Fast acting Insulin (Bolus) / Long acting Insulin (Basal) selection. This is an annotation, not a dosage calculation or insulin delivery record.
- **Location:** optional Home/Work/Gym selection and one-shot Approximate location capture. Reverse geocoding uses only neighborhood/city/region/postal-code/country fields; street fields, house numbers, and placemark address/name are excluded. New location annotations save the area label and capture time, without coordinates. Existing legacy coordinates remain until that location is edited or removed. A captured location represents where the user is now, not where an older test was taken.

Activity/meal/medication descriptions are limited to 100 Swift characters, including pasted Unicode text; duration and carbohydrate amounts reject negative or nonfinite values. Old annotation JSON remains readable because new fields are optional. SQLite persists the new fields with the existing versioned annotations; the original readings and Health markers are preserved.

Deleting a card requires confirmation and hides it locally using a tombstone. Meter records and Health samples stay unchanged. Repeated or automatic imports do not resurrect deleted cards. **Restore deleted readings** in Connect reveals them again with their original annotations and Health sync state.

## Apple Health

**Automatically save to Apple Health** defaults on for the new automatic mode. The first foreground launch requests Blood Glucose read and write access. The setting can be turned off in Connect. Bluetooth imports are saved locally first, then a serialized worker checks Health before writing each pending reading. Connect also offers **Check and sync pending readings** to retry. There are no automatic authorization prompts while the app is handling a background meter event.

The duplicate query includes all sources visible to the app and normalizes concentrations to mg/dL. A match requires timestamps within **one second** and glucose values within **0.5 mg/dL**, accommodating small representation/rounding differences without using a broad multi-minute window. If a matching sample comes from another source, or has another import identity, it is left untouched and no new sample is written. The local reading is retained and labeled **Already in Health**. Its later annotations stay local, preserving the matched original. Persistent skip markers survive repeated imports, annotation edits, and deletion/restore.

For this app's own matching sync identifier, an equal/newer Health version is skipped; an older version is updated through HealthKit's versioned replacement mechanism. This allows annotation updates to this app's own samples without creating another sample. A query failure never becomes an empty query result: the record remains pending and no save is attempted. A reading deleted or edited while its query is in flight is rechecked before saving. A single writer prevents concurrent writes from ContourSync itself; HealthKit provides no atomic cross-app check-and-insert operation, so simultaneous writes by another app remain a possible race.

**Read permission is required for cross-app duplicate checks.** HealthKit intentionally does not reveal whether read access was denied; denied reads can return only this app's own samples. Therefore an empty result cannot prove that hidden samples do not exist. Enable Blood Glucose reading as well as writing in Health settings. Time-limited or revoked read access likewise limits what can be checked. The app does not claim complete duplicate prevention for inaccessible data.

Every written glucose sample includes custom `originalUnit: "mg/dL"` and standard `HKMetadataKeyWasUserEntered: false`. Meal timing uses `HKMetadataKeyBloodGlucoseMealTime`. Fasting, notes, place, activity, meal amounts/units, medication classification, approximate area, and location capture time use namespaced custom metadata; Health may not display these custom fields. Food photos stay local. No separate workout, dietary, or insulin-delivery samples are created from these annotations.

Sync identifier and numeric sync version are always included; External UUID and source app version are different fields. HealthKit sync identifiers/versions replace this app's previous sample when an update has a greater version. Local markers are conditional on the revision saved, so an older in-flight save cannot mark a newer edit synced. The prior provenance-metadata migration preserves stable identifiers; those queued records now also pass duplicate checks before any save.

Deleting a sample directly in Health does not reset a local completed/existing marker. Deleting the app removes its local database; Health samples remain managed separately in Health. The protected database is excluded from backup. There is no analytics or cloud service.

## Build and run

Copy `Local.xcconfig.example` to `Local.xcconfig` (gitignored) to set your own `PRODUCT_BUNDLE_IDENTIFIER`, optional `DEVELOPMENT_TEAM`, and optional diagnostic meter settings (`DIAGNOSTIC_METER_IDENTIFIER`, `DIAGNOSTIC_METER_NAME`). Open `ContourSync.xcodeproj`, choose your development team in Signing & Capabilities if not set in `Local.xcconfig` (HealthKit support required), select a physical iPhone, and Run. Use the meter's own guide for first-time pairing and approve iOS Bluetooth/pairing prompts. Close other apps connected to the meter during testing.

```sh
xcodegen generate           # After changing project.yml; requires XcodeGen
swift test                 # Core tests on an M-series Mac
xcodebuild -project ContourSync.xcodeproj -scheme ContourSync \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

## Verification

Hardware already verified by the user: connection, four stored records, accurate values/dates compared with the original app and Apple Health, and repeated imports retaining exactly four readings. The previous parser's location-validation issue was fixed before these checks passed.

Twenty-five core tests cover unit/time conversion, malformed measurements, control solution exclusion, unavailable sample location, RACP response validation, persistence and duplicate prevention, migration from the original schema, annotations/version races, deletion/restore, iOS clock encoding, legacy annotation compatibility, extended annotation persistence, description/amount validation, area-only location formatting, and both observed vendor clock packets with UTC date rollover and DST refusal, drift threshold boundaries in both directions, and per-meter prompt persistence/suppression/re-enabling. The updated signed iOS build passes. New automatic background behavior, annotation Health updates, location capture, and on-device deletion/restore still need user acceptance; the new connection-time correction modal still needs on-device acceptance. Manual clock setting has passed physical-display and read-back acceptance.

References: [US Ascensia guide](https://shop.ascensiadiabetes.com/pages/contour-next-gen-ug-pamphlet), [Bluetooth Glucose Profile](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/GLP_v1.0.1/out/en/index-en.html), [Bluetooth Current Time Service](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/CTS_v1.0/out/en/index-en.html), [Apple reconnection guidance](https://developer.apple.com/library/archive/documentation/NetworkingInternetWeb/Conceptual/CoreBluetooth_concepts/BestPracticesForInteractingWithARemotePeripheralDevice/BestPracticesForInteractingWithARemotePeripheralDevice.html), [Health glucose meal timing](https://developer.apple.com/documentation/healthkit/hkmetadatakeybloodglucosemealtime), [HealthKit sync identity](https://developer.apple.com/documentation/healthkit/hkmetadatakeysyncidentifier).
