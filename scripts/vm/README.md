# Tests in a disposable macOS VM

`scripts/test-vm.py` installs the released EcoPub in a clean macOS, updates it to a candidate and uses both like a
person: through Finder, the menu bar, Settings and the keyboard. The Mac you work on is not touched: no window
opens, the clipboard is not shared, and no key, Keychain item or file of yours goes into the VM.

## Run

1. Once: install [Tart](https://tart.run) and make the template,
   `tart clone ghcr.io/cirruslabs/macos-sonoma-base:latest sonoma-base`. Leave it stopped.
2. Give the candidate a new version in `CHANGELOG.md`, commit, and test the commit. The script builds it with
   `bundle.sh --release`, so the VM gets the same kind of archive as a user:

   ```sh
   scripts/test-vm.py
   ```

   To test the very archive you are going to publish, name it:
   `scripts/test-vm.py --candidate build/release/EcoPub-v<version>.zip`.

A cycle takes 12 to 17 minutes. The script starts nothing when less than 10 GiB of disk or too little memory is
free, when the template runs, or when two VMs already run: macOS allows no more, so agree with the other sessions
first. The template is only cloned, and the report says whether its disk changed. The clone `ecopub-test-…` is
deleted at the end, also after an error or Control-C. After `kill -9` delete it yourself: `tart delete <name>`.

| Exit code | Meaning |
| --- | --- |
| 0 | every check of the candidate passed |
| 1 | a check failed |
| 2 | nothing was started, the reason is printed |
| 3 | nothing failed, but the checks after `NOT TESTED` could not run |

Results are in `build/vm/<time>`, which Git ignores: `report.md` and `report.json` with versions, commits and
SHA-256, the tested ZIP, a screenshot after every check, `requests.log` with what the app sent, and for a failed check
`FAILED-<check>` with the screen and the log. Look at the screenshots too: the script reads names and values, not
colors and layout.

## The made-up EcoFlow account

`fake-ecoflow.py` answers inside the VM under the name `api-e.ecoflow.com`, with a certificate that only this VM
trusts. So the released app runs unchanged, with its own signing, Keychain and network code, and nothing reaches
EcoFlow. The keys, devices and serial numbers are made up. The server checks every signature and records every
command. It shows that EcoPub sends what the documentation says, not that a real device obeys.

## macOS protection

1. Gatekeeper is on. The app is opened the way a user does it, with Open in the context menu of Finder.
2. After an update macOS asks for the password of the Keychain, because every ad-hoc signed build is another app to
   it. The script never types a password: it chooses Deny, checks the message of EcoPub, and enters the made-up keys
   again. That Allow keeps the keys is not tested.
3. EcoPub needs no permission in Privacy & Security. The permission database is not touched.

## What this does not test

Items 1-4 are in every report as skipped checks with the names `vm-…`. They do not change the exit code.

1. Real devices, the real EcoFlow server and its limits.
2. The global server: only the address of the European one leads to the made-up server.
3. Allow in the Keychain question, and candidates signed with the certificate (`bundle.sh --rc N`), which keep the
   keys after an update.
4. Run in Terminal in the update window: the released version is never older than the latest release here.
5. Smart plugs with a switch are only in the sample devices.
6. Other macOS versions, dark and light menu bars side by side, several displays, sleep.
7. SIP is off in the images of Cirrus Labs.

Check 1 and 3 on a real Mac before a release.

## Shared with Chytanka

`tartvm.py` and `ui.swift` come from `ihororlovskyi/chytanka` and know no app. `ui.swift` has one more command
here, `type`. Until there is a shared tool, bring a fix of either file to both repositories.
