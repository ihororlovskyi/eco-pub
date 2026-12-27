# EcoPub

[Українською](README.uk.md)

A small macOS menu bar app for EcoFlow STREAM systems. It lists your STREAM batteries and
smart plugs with their charge level and power, and puts the AC1 / AC2 outlet switches right
into the menu, so you no longer open every device page in the EcoFlow app. The menu bar shows
the lowest charge among the connected batteries. The executable keeps
the working name `efbr`.

![EcoPub menu in demo mode](docs/screenshot.png)

Status: 0.0.1. Reading and switching are built on the official EcoFlow IoT Open
API; they are covered by tests against the documented examples and have not been run
against a real account yet.

## Requirements

1. macOS 14 or later on Apple silicon.
2. An EcoFlow account with the devices bound to it (shared devices are not returned by
   the API).
3. Developer keys from the EcoFlow Developer Platform: https://developer-eu.ecoflow.com for
   Europe, https://developer.ecoflow.com elsewhere.

## Install

The repository is private, so the script builds the app from
a clone:

```sh
git clone git@github.com:ihororlovskyi/eco-pub.git && cd eco-pub && ./install.sh
```

<details>
<summary>Update</summary>

It pulls the current branch and reinstalls the app only when the build has changed. The app is
signed ad hoc, so after a new build macOS may ask again to let it read its Keychain item.

```sh
./install.sh update
```

</details>

<details>
<summary>Uninstall</summary>

The keys stay in the login Keychain; the script prints the command that deletes them.

```sh
./install.sh uninstall
```

</details>

## Get the keys

1. Sign in to the Developer Platform with your EcoFlow app account and apply to become a
   developer; EcoFlow approves the application by email.
2. Open the Access Key section and create a key pair (access key and secret key).
3. Click the EF icon in the menu bar, choose **Settings…**, paste both keys and pick the
   server that matches your account region (Europe: `api-e.ecoflow.com`).

The keys go to your login Keychain (item `com.ihororlovskyi.efbr`). **Settings…** ->
**Forget keys** removes them.

**Enabled**, under About in the menu and first in Settings, switches EcoPub off and on. While
it is off, the icon is gray, no device is read and no command is sent. The outlets stay as they are.

## Build and run

```sh
swift build
swift test
swift run efbr --demo          # sample devices, no keys needed
swift run efbr                 # your account once keys are stored
swift run efbr --snapshot docs/screenshot.png
scripts/bundle.sh              # build/EcoPub.app
```

## How it works

1. `GET /iot-open/sign/device/list` returns the devices, then
   `GET /iot-open/sign/device/quota/all` is read for each online device every 60 seconds
   and on **Refresh**.
2. A STREAM outlet switch sends `PUT /iot-open/sign/device/quota` with
   `cfgRelay2Onoff` (AC1) or `cfgRelay3Onoff` (AC2) to that device's own serial number; a
   smart plug switch sends `WN511_SOCKET_SET_PLUG_SWITCH_MESSAGE`.
3. Every request is signed with HMAC-SHA256 as the platform documents.

The API client lives in `Sources/EcoFlowKit` behind the `EcoFlowAPI` protocol; the demo
implements the same protocol.

## License

MIT, see [LICENSE](LICENSE). EcoFlow is a trademark of its owner; this project is not
affiliated with EcoFlow.
