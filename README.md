# EcoPub

[Українською](README.uk.md)

A small macOS menu bar app for EcoFlow STREAM systems. It lists your STREAM batteries, power
stations and smart plugs with their power, and puts the AC1 / AC2 outlet switches right into the
menu, so you no longer open every device page in the EcoFlow app. The menu bar shows the charge
of your STREAM system, or the lowest one if you have several. The executable keeps
the working name `efbr`.

![EcoPub menu in demo mode](docs/screenshot.png)

Status: 0.0.3. Reading and switching are built on the official EcoFlow IoT Open API.
Both have been checked with a real STREAM system of several batteries, reading also with
a DELTA 2 and a RIVER 2 Pro, and the charging limit with a DELTA 2.

## Requirements

1. macOS 14 or later on Apple silicon.
2. An EcoFlow account with the devices bound to it (shared devices are not returned by
   the API).
3. Developer keys from the EcoFlow Developer Platform: https://developer-eu.ecoflow.com for
   Europe, https://developer.ecoflow.com elsewhere.

## Install

```sh
brew tap ihororlovskyi/tap
brew trust --cask ihororlovskyi/tap/eco-pub
brew install --cask ihororlovskyi/tap/eco-pub
```

The app is ad-hoc signed and not notarized. If macOS blocks the first launch, open
System Settings > Privacy & Security and choose **Open Anyway**. If you installed EcoPub from a
clone, run `./install.sh uninstall` first.

<details>
<summary>Update</summary>

```sh
brew update && brew upgrade --cask eco-pub
```

After an update macOS asks again to let EcoPub read its Keychain item: allow it. It also switches
**Launch at Login** off: switch it on again in **Settings…**.

</details>

<details>
<summary>Uninstall</summary>

```sh
brew uninstall --cask eco-pub
```

The keys stay in the login Keychain. **Settings…** -> **API** -> **Forget keys** removes them before you
uninstall, and this command removes them later:

```sh
security delete-generic-password -s com.ihororlovskyi.efbr
```

</details>

### From a clone

This builds the app on your Mac and needs Xcode or its command line tools:

```sh
git clone https://github.com/ihororlovskyi/eco-pub.git && cd eco-pub && ./install.sh
```

`./install.sh update` pulls the current branch and reinstalls the app when the build has changed,
`./install.sh uninstall` removes it.

## Get the keys

1. Sign in to the Developer Platform with your EcoFlow app account and apply to become a
   developer; EcoFlow approves the application by email.
2. Open the Access Key section and create a key pair (access key and secret key).
3. Click the EF icon in the menu bar, choose **Settings…** -> **API**, paste both keys and pick the
   server that matches your account region (Europe: `api-e.ecoflow.com`).

The keys go to your login Keychain (item `com.ihororlovskyi.efbr`), are never shown again and
are sent only to sign requests to the EcoFlow server you picked. macOS may ask to let EcoPub
read the item: allow it, or the app shows sample devices. **Settings…** -> **API** -> **Forget keys**
removes them.

## Use

Click the barrel in the menu bar to see your devices. It shows:

| Icon | Meaning |
| --- | --- |
| a number | charge of your STREAM system, or the lowest one if you have several |
| a bolt before the number, open sides | the battery with this charge is charging |
| red with an exclamation mark | AC1 or AC2 of a connected STREAM battery in the menu is off |
| a dash | the charge is not known now |
| the EF logo | no keys are saved, or the percentage is switched off in Settings; gray while EcoPub is switched off |

1. **AC1**, **AC2** and **On** / **Off** are switches: one click turns the real outlet on or
   off at once, without a question. Green means on.
2. **AC charging limit** under a DELTA 2 sets how fast it charges from the grid, 200 to 1200 W.
3. The devices are read every 60 seconds. The round arrow beside **Updated** reads them now.
4. The line under the name of a device says:

| Text | Meaning |
| --- | --- |
| `64% · 840 W in · 45 W out` | charge of this device, the power that enters it and the power it gives |
| `620 W in` | a STREAM battery that has not sent its charge yet: this can take two minutes after the start |
| `offline` | EcoFlow says that the device is not connected |
| `no data` | connected, but its values could not be read |

A bolt inside the battery means that this device is charging.

EcoPub sends two messages, which macOS asks you to allow after you have saved the keys:

1. STREAM devices have lost power from the wall: how many and which ones. It comes when EcoFlow knows it, and a
   device that was without this power from the start is not counted.
2. A device with a battery is down to 10% and is not charging, also one left out of the menu.

**Settings…** -> **Devices** has a checkbox for every device. Drag the devices there to change their order in
the menu. One switched off there
is left out of the menu and of the charge in the menu bar. EcoPub still reads it, because it can
be the device that knows the charge of a STREAM system. New devices are shown.

**Battery percentage in the menu bar** in **Settings…** -> **General** shows the EF logo in place of the
number and the bolt when you switch it off. The dash and the red warning stay, and the tooltip still names
the charge.

**Enabled**, under About in the menu and first in Settings, switches EcoPub off and on. While
it is off, the icon is gray, no device is read and no command is sent. The outlets stay as they are.

## Limits

1. The menu bar shows the charge of a whole STREAM system, and the rows the one of each battery. The batteries
   send theirs over MQTT, port 8883: in a network that closes this port the rows show only the power through the
   plug, and EcoPub sends no message about wall power or a low STREAM battery.
2. The charge in the menu bar comes from the main device of the system. While that one is offline or gives no
   answer, the menu bar shows no number.
3. Which devices the API opens is up to EcoFlow. The others are not in the menu, and **Settings…** ->
   **Devices** marks them `Not available in the EcoFlow API`. They can still work in the EcoFlow app; EcoPub
   cannot read or switch them.
4. A DELTA or RIVER open to the API shows its charge and power; EcoPub does not switch its
   outlets. The charging limit can be set only on a DELTA 2, and its Optimized and Quiet modes are only
   in the EcoFlow app. Its charge reaches the menu bar only when the menu has no STREAM battery that the
   API opens.
5. EcoPub needs the internet and the EcoFlow cloud: there is no local connection.

## Build and run

```sh
swift build
swift test
swift run efbr --demo          # sample devices, no keys needed
swift run efbr                 # your account once keys are stored
swift run efbr --snapshot docs/screenshot.png
scripts/bundle.sh              # build/EcoPub.app
scripts/bundle.sh --release    # build/release/EcoPub-v<version>.zip
scripts/vm-test.sh run         # installs, updates and removes the app in a disposable macOS VM
scripts/vm-test.sh functional  # uses the app there, with a made-up account
```

The last two need [Tart](https://tart.run) and leave your Mac and your account alone:
[scripts/vm/README.md](scripts/vm/README.md) has the setup and the meaning of the results.

## How it works

1. `GET /iot-open/sign/device/list` returns the devices, then
   `GET /iot-open/sign/device/quota/all` is read for each online device every 60 seconds
   and on **Refresh**. The charge of a STREAM system comes from its main device, which
   `GET /iot-open/sign/device/system/main/sn` names.
2. A STREAM battery reports its own charge, the power of its outlets and the state of its plug only over MQTT.
   `GET /iot-open/sign/certification` gives the address and the password, which EcoPub keeps in memory. It
   listens to `/open/<account>/<serial number>/quota` and sends nothing there.
3. A STREAM outlet switch sends `PUT /iot-open/sign/device/quota` with
   `cfgRelay2Onoff` (AC1) or `cfgRelay3Onoff` (AC2) to that device's own serial number; a
   smart plug switch sends `WN511_SOCKET_SET_PLUG_SWITCH_MESSAGE`.
4. The charging limit of a DELTA 2 is sent as `acChgCfg` with `chgWatts`.
5. Every request is signed with HMAC-SHA256 as the platform documents.

The API client lives in `Sources/EcoFlowKit` behind the `EcoFlowAPI` protocol; the demo
implements the same protocol.

## License

MIT, see [LICENSE](LICENSE). EcoFlow is a trademark of its owner; this project is not
affiliated with EcoFlow.
