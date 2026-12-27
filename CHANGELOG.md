# Changelog

## [0.0.1] - 2026-12-27

First version. The prototype was called efbr; the app is now EcoPub, in `EcoPub.app`. The
bundle id, the Keychain item and the executable `efbr` are unchanged.

### Added

1. Menu bar list of the devices bound to your EcoFlow account: STREAM batteries with charge
   level and power, and smart plugs.
2. A button for AC1 and AC2 of every STREAM Ultra, STREAM Pro, STREAM AC Pro and STREAM
   Ultra X, and for every smart plug, right in the menu. It is green when the outlet is on
   and shows the power.
3. EF barrel icon in the menu bar with the lowest level among the connected batteries beside
   it. With no reading it shows no number.
4. About, Settings and Check for Updates windows. Settings has Launch at Login, the developer
   keys and the server: Europe (`api-e.ecoflow.com`) or Global (`api.ecoflow.com`). The
   check for updates is off in this version.
5. Enabled, the first row under About and the first setting. Switched off, EcoPub reads no
   device and sends no command, the menu hides the devices and the icon is gray.
6. EcoFlow IoT Open API client: request signing, device list, all quotas, outlet commands.
7. Keys stored in the login Keychain and never shown again.
8. Demo mode with sample devices when no keys are stored (`--demo` forces it) and
   `--snapshot <file.png>` to render the menu to an image.
9. Blue glass EcoPub app icon and `install.sh` with `install`, `update` and `uninstall`.
