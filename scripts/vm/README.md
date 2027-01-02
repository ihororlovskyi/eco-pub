# VM tests of EcoPub

They install EcoPub in a disposable macOS VM, give it made-up keys, check it and delete the VM.
No person and no password take part. The Mac you work on is not touched: `run` and `functional` open no window on it, and its
clipboard, folders, Keychain and permissions are not shared with the VM.

Everything the tests need is in this repository.

## On a new Mac

1. An Apple Silicon Mac, Xcode, and [Tart](https://tart.run). Tart is found in `PATH`,
   `/Applications` and `~/Applications`, or through the variable `TART`.
2. The test account of the VM in the file `.env/.env`, which Git ignores. In the root of the main checkout:

   ```sh
   mkdir -p .env && (umask 077; printf 'TART_USERNAME=\nTART_USER_PASSWORD=\n' >> .env/.env)
   ```

   Then write the two values into the file with an editor. They belong to the account inside the VM, which the
   [documentation of the image](https://github.com/cirruslabs/macos-image-templates) names. Never use an account of your Mac.
3. From the root of the repository:

   ```sh
   scripts/vm-test.sh setup --download  # once: the image of macOS (about 30 GB) and the clean VM made from it
   scripts/vm-test.sh doctor            # what is ready, by names and without values; starts nothing
   ```

Nothing starts without the file. The tests read the name from it and compare it with the user of the guest. Of the password they
only check that it is there: nothing they do needs it, and they never type, print or copy it. It is for a person who works in
the window of `open`. The VM itself is described in [app.py](app.py).

## Every day

```sh
scripts/vm-test.sh run                      # life cycle of the released version
scripts/vm-test.sh run --candidate <path>   # the same with an .app or its ZIP as the update
scripts/vm-test.sh functional               # what the app does, for the last commit
scripts/vm-test.sh functional --candidate <commit, .app or ZIP>
scripts/vm-test.sh open --candidate <path>  # the same installation in a window, for a person
scripts/vm-test.sh prepare                  # once: keeps a VM with the released app ready to use
scripts/vm-test.sh run --profile ready      # starts from that VM instead of the clean one
```

`open` leaves the VM running and prints the command that stops and deletes it. With `--candidate` the question of the Keychain
about the new build is open in its window, unless macOS lets this build read the keys already. When macOS wants an approval of Launch at Login, the page
for it is open. `prepare` keeps a stopped VM. Every other command deletes its VM, also after a failure or Control-C.

`--profile ready` tests an update, a restart and an uninstall sooner. When that VM was made from a candidate, Homebrew installed
nothing there, and the uninstall is skipped too. Its result is at best `INCOMPLETE`, because the installation
and the first open are not in it.

macOS allows two running VMs. When both places are taken the command names them and stops, or waits with `--wait MINUTES`. It
never stops a VM it did not start, and neither should you.

## Results

There are two verdicts, and one never stands for the other:

1. **Lifecycle** (`run`): installation, first start, keys in the Keychain, update, restart of macOS, uninstall.
2. **Functional** (`functional`): what a user does with the app. The functions and the checks that prove them are in `app.py`.

| Verdict | Exit code | Meaning |
| --- | --- | --- |
| `PASS` | 0 | every check was made and passed |
| `FAIL` | 1 | a check failed, or there is no report to judge |
| `NOT RUN` | 2 | nothing was started |
| `INCOMPLETE` | 3 | nothing failed, but something was not tested. This is no pass |

`build/vm/<time>` holds `report.md` and `report.json` with every check, screenshots, and `lifecycle.json` or `functional.json`:
the same fields in both, `contract`, `app`, `kind`, `verdict`, `exit code`, `version`, `commit`, `functions` and `apart`.

`APART` in the output names what no VM can show: the real EcoFlow server and real devices. Check that on a Mac.

Always Allow in the Keychain question after an update needs a person. `functional` counts it as a function that was skipped, and
`Lifecycle PASS` says only that the app takes the keys again after Deny. `open --candidate` shows the question.

## The made-up EcoFlow account

`fake-ecoflow.py` answers inside the VM under the names `api-e.ecoflow.com` and `api.ecoflow.com`, with a certificate that only this VM
trusts. So the released app runs unchanged, with its own signing, Keychain and network code, and nothing reaches
EcoFlow. The keys, devices and serial numbers are made up. The server checks every signature and records every
command. On port 8883 it is also the MQTT server that sends what each STREAM battery reports. It shows that EcoPub sends what the documentation says, not that a real device obeys.

`open` has the same account. `run` needs no answers of EcoFlow, so there its addresses lead nowhere. No request of a test leaves the VM for EcoFlow.

## The Keychain without a password

1. The app stores the made-up keys itself, typed into its Settings. macOS lets the build that stored them read them.
2. After an update macOS asks for the password of the Keychain, because every ad-hoc signed build is another app to it. The
   runner never types a password. It chooses Deny, checks the message of EcoPub and enters the made-up keys again.
3. The state after Always Allow is made without the click: a made-up item in a keychain with an empty password, which
   exists only for this check, inside the clone, and only after the guest has said that it is a virtual machine.
4. EcoPub needs no permission in Privacy & Security.

## The candidate

Give it a new version in `CHANGELOG.md` and commit. `functional` builds the commit with `bundle.sh --release`, so the VM gets
the same kind of archive as a user. To test the very archive you are going to publish, name it with `--candidate`. A build of
`bundle.sh --rc` names its source folder on purpose, and the script refuses it. The report also keeps the tested ZIP and
`requests.log` with what the app sent.

## What this does not test

Items 1-5 are in every report as skipped checks with the names `vm-…`. Four of them are functions of the app, the global server,
Allow in the Keychain question, Run in Terminal and the messages, so `functional` is at best `INCOMPLETE`. `scripts/test-vm.py` started alone leaves all of them out of its
exit code.

1. Real devices, the real EcoFlow server and its limits.
2. The global server: its address leads to the made-up server too, but no check chooses it.
3. Allow in the Keychain question, and candidates signed with the certificate (`bundle.sh --rc N`), which keep the
   keys after an update.
4. Run in Terminal in the update window: the released version is never older than the latest release here.
5. The messages about wall power and a low battery: macOS asks a person whether EcoPub may send them. `open` shows them:
   choose Allow in the question of macOS, wait until VM Ultra has its own charge of 76% in the menu (the second reading
   brings it, a minute after the first), then write this in Terminal of the VM. Both messages come with the next reading.
   Written too early it brings none, because only a change is news: delete the file, wait for 76% and write it again.

   ```sh
   echo '{"BK11VMTEST000001": {"gridConnectionSta": "PANEL_GRID_NOT_ONLINE", "gridConnectionPower": 0, "soc": 10}}' > /Users/Shared/vm-test/requests.log.changes
   ```
6. Smart plugs with a switch are only in the sample devices.
7. Other macOS versions, dark and light menu bars side by side, several displays, sleep.
8. SIP is off in the images of Cirrus Labs.

Check 1 and 3 on a real Mac before a release.

## Rules

1. Never put a real account, key or password into the VM or into a test, and never print or commit a value of `.env/.env`.
2. Never run the commands of these scripts that change the guest on a Mac.
3. The clean VM is only cloned. The tests refuse to start when it is running.
4. When macOS wants a person, do not get around it: the check is `skipped`, and the report names it.
5. What was skipped is not tested, whatever the reason is.

## CI

`python3 scripts/vm/test_vmtest.py` tests the runner itself, its verdicts, its reports and what it leaves behind. It needs no VM
and no `.env/.env`, runs in the CI of every pull request, and a failure makes the CI red. GitHub's runners cannot start a VM, so
`run` and `functional` are a stage of their own on an Apple Silicon Mac. A green CI is no proof of them.

Later that Mac can be a runner of its own. On a dedicated Apple Silicon Mac the same commands work
without a person: `doctor` ends with 2 while something is missing and with 0 when only both
places are `BUSY`, `--wait` queues, the exit codes are above, and `build/vm`
is the artifact to keep. The user of that Mac has to be logged in. Run one job at a time, and never one for a pull request of a
stranger: a build runs its code on that Mac before the VM starts.

## Files

1. `vmtest.py` is the command, `tartvm.py` the VM and the report, `ui.swift` looks at windows and presses keys inside the guest.
2. `functional.py` starts `scripts/test-vm.py` and judges its report. The contract of that script is at its top.
3. `app.py` is what is special about EcoPub, `auth.py` the Keychain, `fake-ecoflow.py` the made-up server.
4. `account.py` reads `.env/.env`.
5. After a change run `python3 scripts/vm/test_vmtest.py`, then `run` and `functional`.
