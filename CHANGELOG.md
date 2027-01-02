# Changelog

## [0.0.3] - 2027-01-02

### Added

1. The charge of every STREAM battery, the power that enters it and the power it gives, each in the row of
   the battery.
2. Drag the devices in **Settings…** -> **Devices** to change their order in the menu.
3. A message when STREAM devices lose power from the wall, with their number and names.
4. A message when a battery goes down to 10%, for every device with a battery that the API opens.

### Changed

1. The battery of a charging device has a bolt inside, as in macOS.
2. A device that EcoFlow does not open to the API is no longer in the menu. **Settings…** -> **Devices** lists
   it with the reason.

### Removed

1. The row of the whole STREAM system. Its charge stays in the menu bar.

## [0.0.2] - 2026-12-31

### Added

1. AC charging limit of a DELTA 2: 200 to 1200 W in steps of 200, in a submenu under the device.
2. A row for the whole STREAM system with its charge and the power that enters and leaves it, and the
   power through the plug of every STREAM battery.
3. The power that enters a DELTA 2 or RIVER 2 Pro, beside the power it gives.
4. New icon in the menu bar with the charge inside the barrel, no longer beside it. A bolt and open sides
   mean that the battery with this charge is charging. A dash means that the charge is not known, the EF
   logo that no keys are saved.
5. The icon is red with an exclamation mark while AC1 or AC2 of a connected STREAM battery in the menu is
   off.
6. **Battery percentage in the menu bar**, a setting that shows the EF logo instead of the number when it is
   off.

### Changed

1. Settings has three tabs: General, API and Devices.

### Fixed

1. `Open Terminal` and `Run in Terminal` in the update window work again after you have quit the terminal.

## [0.0.1] - 2026-12-29

First public version.

### Added

1. Menu bar list of the devices bound to your EcoFlow account: STREAM batteries, DELTA and RIVER
   power stations and smart plugs. A device without a name of its own is shown by its model and the
   last four characters of its serial number.
2. A button for AC1 and AC2 of every STREAM Ultra, STREAM Pro, STREAM AC Pro and STREAM
   Ultra X, and for every smart plug, right in the menu. It is green when the outlet is on
   and shows the power.
3. EF barrel icon in the menu bar with the charge of the STREAM system beside it, or the lowest one
   of several. The charge comes from the main device of the system. When it is not known, the menu bar
   shows no number.
4. Charge and output of the DELTA and RIVER power stations that EcoFlow opens to the API. Their charge
   reaches the menu bar only when the menu has no STREAM battery open to the API. Devices closed to
   the API say `not available in API`.
5. Settings with a checkbox for every device of the menu, Launch at Login, the developer keys and the
   server: Europe (`api-e.ecoflow.com`) or Global (`api.ecoflow.com`).
6. About and Check for Updates windows. The check runs only when you ask for it.
7. Enabled, the first row under About and the first setting. Switched off, EcoPub reads no
   device and sends no command, the menu hides the devices and the icon is gray.
8. Keys stored in the login Keychain and never shown again.
9. Demo mode with sample devices when no keys are stored (`--demo` forces it) and
   `--snapshot <file.png>` to render the menu to an image.
10. Homebrew cask `ihororlovskyi/tap/eco-pub`, and `install.sh` for a build from a clone.
