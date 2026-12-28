# Armoury Crate - ROG Ryujin III GIF Repair

A small Windows PowerShell utility for detecting and repairing missing GIF files referenced by the ASUS Armoury Crate profile for the **ROG Ryujin III**.

It is designed for a specific failure pattern: a GIF appears in the local profile's `uploadImages` list, but the corresponding UUID-named `.gif` file is missing from the Ryujin III AIO media folder. The Armoury Crate GIF preview code may then try to decode an empty or invalid frame list and fail while reading frame dimensions (`dims`).

> **Important:** This is an unofficial community utility. It is based on the profile and folder layout observed on one Windows 10/11 Armoury Crate installation. ASUS may change these paths or the profile format in future releases.

## Features

- Decodes the Ryujin III profile format observed on the tested system: Base64 containing URL-encoded JSON.
- Compares GIF UUIDs in `display.media.uploadImages` and `display.animation.uploadImages` with physical files in the Ryujin III AIO folder.
- Reports missing GIF files and files whose first six bytes are not a GIF87a/GIF89a signature.
- Offers two repair options:
  1. **Remove orphaned records (recommended):** removes missing GIF records from the local profile, removes slideshow rows whose `uiID` points to those records, and returns unused media indexes to `availableGifIndex`.
  2. **Recreate missing files:** copies a selected valid GIF to each missing UUID filename. The source must be chosen from the Ryujin III AIO folder; arbitrary paths are not accepted.
- Creates a timestamped profile backup before modifying the profile.
- Uses a temporary file and validates the encoded profile before replacing the original.
- Never overwrites an existing GIF file.

## Requirements

- Windows 10 or Windows 11.
- Windows PowerShell 5.1 or later.
- Administrator privileges (needed to write the Armoury Crate profile and media folder).
- Armoury Crate installed with a ROG Ryujin III device.

No Python, third-party modules, or external downloads are required.

## Usage

1. Close the Armoury Crate application window.
2. Extract this repository to a local folder.
3. Keep `Run-Repair.bat` and `Repair-RyujinIII-GIFs.ps1` in the same directory.
4. Run `Run-Repair.bat`. It requests administrator permission through UAC when needed.
5. Review the scan results.
6. Choose one of the available actions:
   - `1` to remove missing-file records from the profile (recommended).
   - `2` to recreate missing files using an existing GIF from the Ryujin III AIO folder.
   - `0` to exit without changes.
7. Type the explicit confirmation word requested by the tool.
8. Reopen Armoury Crate and test the Ryujin III GIF manager.

## Paths used by default

**Profile:**

```text
C:\ProgramData\ASUS\Framework\aioFan\RYUJIN3\fp_1_config.xml
```

**Ryujin III GIF directory:**

```text
C:\Program Files (x86)\ASUS\ArmouryDevice\View\externalFiles\aio\RYUJIN_III
```

The paths are defined near the top of `Repair-RyujinIII-GIFs.ps1` and can be reviewed before running the script.

## What the removal option changes

For each missing GIF record, the removal option updates the local profile:

- Removes the corresponding object from `uploadImages`.
- Removes slideshow entries whose `uiID` refers to that missing GIF.
- Resets `selectedSlideShowID` if its selected slideshow row was removed.
- Adds the record's media index back to `availableGifIndex`, but only when no remaining GIF record uses that index.

It does **not** delete any physical GIF file, and it does **not** send a delete command to the cooler firmware. The operation only repairs the local profile data. A timestamped backup is saved beside the profile before the update.

## What the replacement option changes

The replacement option leaves the profile unchanged. It copies one selected GIF from the Ryujin III AIO folder to each missing UUID filename. It does not overwrite existing destinations.

This can be useful when preserving the profile entry is preferred. It is not the recommended choice for a genuinely stale/orphaned record; removing the orphaned record is usually cleaner.

## Limitations

- The utility checks the GIF file signature only. It does not fully decode every frame or guarantee that a GIF is playable.
- It does not repair a failed upload that stopped **before** Armoury Crate returned a filename/UUID and saved a profile record. In that situation, no orphaned UUID record may exist to remove.
- It does not directly communicate with the Ryujin III firmware or invoke ASUS internal APIs. If the cooler's firmware slot state is inconsistent, a separate device-side recovery may be required.
- It targets the `RYUJIN_III` profile/media layout observed on the tested installation; other ASUS devices and Armoury Crate versions may use different paths or schemas.

## Safety and recovery

- Review the paths in the script before running it.
- Close Armoury Crate before modifying the profile to reduce the chance that the application writes stale in-memory settings back to disk.
- The removal option creates a backup named similar to `fp_1_config.xml.backup-YYYYMMDD-HHMMSS-mmm` in the same directory as the original profile.
- If anything unexpected happens, close Armoury Crate and restore the backup by copying it over `fp_1_config.xml`.
- Do not run multiple copies of the repair utility simultaneously.

## License

No license is granted by default. Add a license file if you intend to publish this project for reuse under specific terms.
