#!/usr/bin/env python3
"""Tests the released EcoPub and a candidate in the macOS VM apps-shared, away from the Mac you work on.

  scripts/test-vm.py                      the released version, then the current commit as an update to it
  scripts/test-vm.py --candidate FILE     the same with a ZIP of bundle.sh --release or an EcoPub.app

The earlier version in the VM goes first, and the candidate stays there. Needs Tart and `scripts/vm-test.sh setup`. Results go to
build/vm/<time>-functional. Exit code: 0 the candidate passed, 1 a check failed, 2 nothing was started, 3 nothing failed but the
candidate was not tested in full.
"""
import argparse
import json
from pathlib import Path
import plistlib
import re
import shlex
import shutil
import signal
import subprocess
import sys
import time

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent / "vm"))
import shared  # noqa: E402
from tartvm import GUEST_DIR, Failed, NotApplicable, Refused, Skipped  # noqa: E402
import vmtest  # noqa: E402
from vmtest import extract, start_at_login  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
APP = "/Applications/EcoPub.app"
BUNDLE = "com.ihororlovskyi.efbr"
CASK = "ihororlovskyi/tap/eco-pub"
# Both addresses the app knows, so that not even a mistake in the choice of the server reaches EcoFlow.
SERVER, GLOBAL_SERVER = "api-e.ecoflow.com", "api.ecoflow.com"
GATEKEEPER = "com.apple.coreservices.uiagent"
KEYCHAIN = "com.apple.SecurityAgent"
ESCAPE, W = 53, 13
MACOS = "14"
# Reported as skipped in every run, so that nobody takes them for tested.
LIMITS = {
  "vm-devices": ("real devices and the real EcoFlow server", "the VM gets no real keys, only a made-up account"),
  "vm-keychain-allow": ("Allow in the Keychain question after an update", "it needs a password, and the script never types one"),
  "vm-certificate": ("a candidate signed with the certificate of the owner", "the certificate does not go into a VM or a test"),
  "vm-terminal": ("Run in Terminal for an available update", "the released version is the newest one here"),
  "vm-global-server": ("the global server", "its address leads to the made-up server too, but no check chooses it"),
}
REQUESTS, DAEMON = f"{GUEST_DIR}/requests.log", "vm-test.fake-ecoflow"
# The made-up account of vm/fake-ecoflow.py.
ACCESS, SECRET, CHARGE = "vm-access-key", "vm-secret-key", "EcoPub, lowest battery 73%"
SERIALS, STATION = "VMTEST0000", "R331VMTEST000003"
CANARY = "vm-test-canary"


class EcoPub:
  """The installed app as its user sees it."""
  bundle = BUNDLE

  def __init__(self, vm):
    self.vm = vm

  def info(self):
    return plistlib.loads(self.vm.run(f"plutil -convert xml1 -o - {APP}/Contents/Info.plist").stdout)

  def version(self):
    info = self.info()
    return "v" + info["CFBundleShortVersionString"] + ("-" + info["AppPrerelease"] if "AppPrerelease" in info else "")

  def since(self, version):
    """Whether the installed version should have what came with `version`."""
    return tuple(map(int, self.info()["CFBundleShortVersionString"].split("."))) >= version

  def running(self):
    return self.vm.run("pgrep -x efbr", check=False).returncode == 0

  def status(self):
    item = self.vm.element(BUNDLE, "AXMenuBarItem", "")
    return item.get("label", "") if item else ""

  def icon(self):
    """The pixels of the menu bar icon: a BMP holds no date."""
    item = self.vm.wait_element(BUNDLE, "AXMenuBarItem", "")
    area = ",".join(str(item[side]) for side in "xywh")
    return self.vm.run(f"screencapture -x -t bmp -R {area} /tmp/icon.bmp && cat /tmp/icon.bmp", timeout=30).stdout

  def wait_status(self, expected, seconds=20):
    self.vm.wait_for(f"menu bar icon says {expected}", lambda: self.status() == expected, seconds)

  def wait_charge(self, seconds=20, outlet_off=False):
    """The charge of the made-up system, which takes 1030 W and gives 141 W."""
    new = self.since((0, 0, 2))
    self.wait_status(CHARGE + (", charging" if new else "") + (", an outlet is off" if new and outlet_off else ""), seconds)

  # Menu

  def items(self):
    """What the menu of the icon holds, without the main menu, which nobody sees."""
    result, inside = [], False
    for item in self.vm.elements(BUNDLE):
      if item["depth"] == 0:
        inside = False
      if item["role"] == "AXMenuBarItem":
        inside = item.get("subrole") == "AXMenuExtra"
      if inside:
        result.append(item)
    return result

  def texts(self):
    return [item["value"] for item in self.items() if item["role"] == "AXStaticText" and "value" in item]

  def is_open(self):
    return any(item["role"] == "AXMenu" and item["w"] > 0 for item in self.items())

  def open_menu(self):
    if not self.is_open():
      self.vm.press(BUNDLE, "AXMenuBarItem", "")
      self.vm.wait_for("the menu opens", self.is_open)

  def close_menu(self):
    if self.is_open():
      self.vm.ui("key", ESCAPE)
      self.vm.wait_for("the menu closes", lambda: not self.is_open())

  def menu(self, item):
    self.open_menu()
    self.vm.press(BUNDLE, "AXMenuItem", item)

  # Settings

  def settings(self):
    self.close_menu()
    # Also when it is open: another window can cover it, and a click would land there.
    self.menu("Settings…")
    self.vm.wait_element(BUNDLE, "AXWindow", "EcoPub Settings")

  def tab(self, name):
    """0.0.1 has everything on one page."""
    if self.since((0, 0, 2)):
      self.vm.press(BUNDLE, "AXButton", name)

  def checkbox(self, name):
    self.tab("Devices" if name.startswith("Show ") else "General")
    return self.vm.wait_element(BUNDLE, "AXCheckBox", name)["value"] == "1"

  def start_at_login(self):
    self.set_checkbox("Launch at Login", True)

  def set_checkbox(self, name, on):
    self.settings()
    if self.checkbox(name) != on:
      self.vm.press(BUNDLE, "AXCheckBox", name)
    self.vm.wait_for(f"{name} is {'on' if on else 'off'}", lambda: self.checkbox(name) == on)

  def close_settings(self):
    if self.vm.element(BUNDLE, "AXWindow", "EcoPub Settings"):
      self.tab("API")
      self.vm.press(BUNDLE, "AXButton", "Cancel")

  def enter_keys(self):
    self.settings()
    self.tab("API")
    for field, text in (("Access key", ACCESS), ("Secret key", SECRET)):
      self.vm.ui("click", BUNDLE, "AXTextField", field)
      time.sleep(0.4)
      self.vm.ui("type", text)
    self.vm.wait_for("Save can be pressed", lambda: self.vm.element(BUNDLE, "AXButton", "Save").get("enabled") == "1")
    self.vm.press(BUNDLE, "AXButton", "Save")

  # The made-up server

  def requests(self):
    lines = self.vm.run(f"cat {REQUESTS}", check=False).stdout.decode().splitlines()
    return [json.loads(line) for line in lines]

  def evidence(self):
    log = self.vm.run("/usr/bin/log show --last 5m --style compact --predicate 'process == \"efbr\"' | tail -200",
                      check=False, timeout=90).text
    return "\n".join(map(json.dumps, self.requests()[-40:])) + "\n\n" + log


def skip(reason):
  raise Skipped(reason)


def expect(condition, otherwise):
  if not condition:
    raise Failed(otherwise)


# Checks of one installed version


def check_version(vm, app, facts, key, expected=None):
  info = app.info()
  facts[key + " version"], facts[key + " commit"] = app.version(), info.get("AppCommit", "unknown")
  facts[key + " executable sha256"] = vm.run(f"shasum -a 256 {APP}/Contents/MacOS/efbr").text.split()[0]
  expect(not expected or expected.startswith(info.get("AppCommit", "-")), f"commit {info.get('AppCommit')}, {expected} expected")
  return f"{app.version()}, commit {info.get('AppCommit')}"


def check_signature(vm):
  vm.run(f"codesign --verify --deep --strict {APP}")
  details = vm.run(f"codesign -dvv {APP}").text
  expect(vm.run(f"xattr -p com.apple.quarantine {APP}", check=False).returncode == 0,
         "Homebrew left no quarantine mark, so Gatekeeper would not look at the app")
  accepted = vm.run(f"spctl -a -t exec {APP}", check=False).returncode == 0
  kind = "ad-hoc" if "Signature=adhoc" in details else "certificate"
  return f"seal intact, {kind} signature, Gatekeeper {'accepts' if accepted else 'rejects (not notarized)'}"


def check_blocked(vm, app):
  expect(vm.run("spctl --status").text == "assessments enabled", "Gatekeeper is off in the VM")
  opening = vm.background(f"open {APP}")
  try:
    button = vm.wait_for("the warning or the app", lambda: next(
      (name for name in ("OK", "Cancel") if vm.element(GATEKEEPER, "AXButton", name)), app.running() and "none"), 30)
    if button != "none":
      vm.press(GATEKEEPER, "AXButton", button)
    opening.communicate(timeout=30)
  finally:
    opening.kill()
  if button != "OK":
    vmtest.App(vm).quit()
    raise NotApplicable("macOS remembers that this build was opened in the VM before, so it does not stop it")
  expect(not app.running(), "the app started although Gatekeeper showed its warning")
  return "a plain open is stopped with a warning"


def check_sample_devices(vm, app):
  """Without keys: sample devices, no charge in the menu bar, and the switches move only the sample."""
  no_key = "EcoPub, API key not configured" if app.since((0, 0, 2)) else "EcoPub, battery level unavailable"
  app.wait_status(no_key)
  app.open_menu()
  expect({"DEMO", "STREAM Pro", "DELTA 2"} <= set(app.texts()), f"menu: {app.texts()}")
  vm.press(BUNDLE, "AXButton", "STREAM Pro AC1 off")
  vm.wait_element(BUNDLE, "AXButton", "STREAM Pro AC1 on")
  expect(app.status() == no_key, f"icon: {app.status()}")
  return "sample devices marked DEMO, a sample outlet switches, no charge in the menu bar"


def check_about(vm, app):
  app.close_menu()
  app.menu("About EcoPub")
  version = app.info()["CFBundleShortVersionString"]
  vm.wait_for("the version in About", lambda: any(
    version in item.get("value", "") and item["value"].startswith("Version") for item in vm.elements(BUNDLE)))
  return "About shows " + version


def check_keys(vm, app):
  before = len(app.requests())
  app.enter_keys()
  app.wait_charge(30, outlet_off(app))
  sent = app.requests()[before:]
  expect(sent and all(item["signed"] for item in sent), "a request without a valid signature")
  vm.run(f"security find-generic-password -s {BUNDLE}")
  # The version before the update has left it out.
  app.set_checkbox("Show VM Delta", True)
  app.close_settings()
  app.open_menu()
  texts = app.texts()
  expect("DEMO" not in texts and {"VM Ultra", "VM Pro", "VM Delta", "not available in API"} <= set(texts), f"menu: {texts}")
  return f"keys typed and saved in the Keychain, {len(sent)} signed requests, 73% in the menu bar"


def outlet_off(app):
  return any(re.fullmatch(r"VM .* AC\d off", item.get("label", "")) for item in app.items())


def check_readings(app):
  app.open_menu()
  texts = app.texts()
  if app.since((0, 0, 2)):
    wanted = {"STREAM system", "73% · 1030 W in · 141 W out", "620 W in", "410 W in", "64% · 840 W in · 45 W out"}
  else:
    wanted = {"64% · 45 W out"}
  expect(wanted <= set(texts), f"missing: {wanted - set(texts)}")
  return ", ".join(sorted(wanted))


def check_outlet(vm, app):
  app.open_menu()
  for state, target in (("on", "off"), ("off", "on")):
    before = len(app.requests())
    vm.press(BUNDLE, "AXButton", f"VM Pro AC1 {state}")
    vm.wait_element(BUNDLE, "AXButton", f"VM Pro AC1 {target}")
    # The button waits for the next reading, which shows what the device says itself.
    vm.wait_for("the device is read after the command", lambda: [
      item["method"] for item in app.requests()[before:]].count("GET") >= 4)
    sent = [item["parameters"] for item in app.requests()[before:] if item["method"] == "PUT"]
    expect(sent == [{"sn": "BK12VMTEST000002", "cmdId": 17, "cmdFunc": 254, "dirDest": 1, "dirSrc": 1, "dest": 2,
                     "needAck": True, "params": {"cfgRelay2Onoff": target == "on"}}], f"commands: {sent}")
    vm.wait_for("the button can be pressed", lambda: vm.element(BUNDLE, "AXButton", f"VM Pro AC1 {target}")["enabled"] == "1")
    if app.since((0, 0, 2)):
      app.wait_charge(outlet_off=target == "off")
      if target == "off":
        vm.screenshot("outlet-off")
  return "off and on again: one command each, confirmed by a reading"


def check_charge_limit(vm, app):
  if not app.since((0, 0, 2)):
    raise Skipped("the charging limit came with 0.0.2")
  app.open_menu()
  title = next((item["title"] for item in app.items() if item.get("title", "").startswith("AC charging limit")), None)
  expect(title, "no charging limit under the DELTA 2")
  target = 600 if "400" in title else 400
  # From here to the end of the check the app may send only the one command.
  before = len(app.requests())
  vm.press(BUNDLE, "AXMenuItem", title)
  is_open = lambda: any(item.get("title") == f"{target} W" and item["w"] > 0 for item in app.items())
  vm.wait_for("the submenu opens", is_open)
  since_open = len(app.requests())
  # The reading of every 60 seconds once closed it.
  vm.wait_for("a reading while the submenu is open", lambda: any(
    item["path"].endswith("/quota/all") and item["parameters"].get("sn") == STATION for item in app.requests()[since_open:]), 75)
  time.sleep(3)
  expect(is_open(), "the reading closed the submenu")
  choices = [item["title"] for item in app.items() if re.fullmatch(r"\d+ W", item.get("title", ""))]
  expect(choices == [f"{watts} W" for watts in range(200, 1201, 200)], f"choices: {choices}")
  vm.screenshot("charge-limit")
  expect(not any(item["method"] == "PUT" for item in app.requests()[before:]), "a command before a limit was chosen")
  vm.press(BUNDLE, "AXMenuItem", f"{target} W")
  # The new value appears only after the device has been read again. When the reading of every 60 seconds comes
  # before the one that confirms the command, the row shows the value but still waits.
  vm.wait_for("the limit is confirmed", lambda: (
    vm.element(BUNDLE, "AXMenuItem", f"AC charging limit: {target} W") or {}).get("enabled") == "1")
  after = app.requests()[before:]
  sent = [index for index, item in enumerate(after) if item["method"] == "PUT"]
  expect(len(sent) == 1, f"{len(sent)} commands")
  command = after[sent[0]]["parameters"]
  expect(command == {"sn": STATION, "moduleType": 5, "operateType": "acChgCfg",
                     "params": {"chgWatts": target, "chgPauseFlag": 255}}, f"command: {command}")
  expect(any(item["path"].endswith("/quota/all") and item["parameters"].get("sn") == STATION for item in after[sent[0] + 1:]),
         "the device was not read after the command")
  return f"{title} -> {target} W, one command, confirmed by a reading, and the submenu stays open during a reading"


def check_hidden(vm, app):
  app.set_checkbox("Show VM Delta", False)
  app.close_settings()
  app.open_menu()
  expect("VM Delta" not in app.texts() and "VM Pro" in app.texts(), f"menu: {app.texts()}")
  stored = vm.run(f"defaults read {BUNDLE} hiddenDevices").text
  expect(SERIALS not in stored, "the settings hold a serial number")
  return "VM Delta left the menu, the settings hold no serial number"


def check_tabs(vm, app):
  if not app.since((0, 0, 2)):
    raise Skipped("the tabs came with 0.0.2")
  window = lambda: vm.element(BUNDLE, "AXWindow", "EcoPub Settings")
  for tab in ("General", "API", "Devices"):
    app.settings()
    app.tab(tab)
    time.sleep(1)
    vm.screenshot("settings-" + tab.lower())
    vm.ui("key", W, "command")
    vm.wait_for(f"Command-W closes {tab}", lambda: not window())
  # Save needs both keys, so it tells whether the first one survived the other tabs. A secure field does not show its text.
  save = lambda: vm.element(BUNDLE, "AXButton", "Save").get("enabled") == "1"
  def typed(field):
    vm.ui("click", BUNDLE, "AXTextField", field)
    time.sleep(0.4)
    vm.ui("type", "unfinished")
    time.sleep(0.4)
  app.settings()
  app.tab("API")
  typed("Access key")
  for tab in ("Devices", "General"):
    app.tab(tab)
    vm.ui("key", ESCAPE)
    time.sleep(1)
    expect(window(), f"Escape closes {tab}")
  app.tab("API")
  expect(not save(), "Save can be pressed with one key")
  typed("Secret key")
  vm.wait_for("the first key survives the other tabs", save)
  vm.ui("key", ESCAPE)
  vm.wait_for("Escape closes API", lambda: not window())
  app.settings()
  app.tab("API")
  dropped = not save()
  typed("Secret key")
  dropped = dropped and not save()
  app.close_settings()
  expect(dropped, "unfinished typing came back with the window")
  return "Command-W closes every tab, Escape only API; unfinished typing survives the other tabs and goes with the window"


def check_percentage(vm, app):
  if not app.since((0, 0, 2)):
    raise Skipped("the setting came with 0.0.2")
  name = "Battery percentage in the menu bar"
  before = app.status()
  expect("73%" in before, f"icon: {before}")
  shown = app.icon()
  time.sleep(1)
  expect(shown and app.icon() == shown, "the icon changes by itself, its pixels prove nothing")
  app.set_checkbox(name, False)
  app.close_settings()
  stored = vm.run(f"defaults read {BUNDLE} showsPercentage").text.strip()
  expect(app.status() == before, f"icon: {app.status()}")
  time.sleep(1)
  changed = app.icon() != shown
  vm.screenshot("no-percentage")
  app.set_checkbox(name, True)
  app.close_settings()
  expect(stored == "0", f"stored: {stored}")
  expect(changed, "the icon looks the same without the percentage")
  vm.wait_for("the icon looks as before", lambda: app.icon() == shown)
  return "the icon changes, still names the charge to VoiceOver, and looks as before when it is on again"


def check_server_error(vm, app):
  vm.run(f"touch {REQUESTS}.fail")
  try:
    app.open_menu()
    vm.press(BUNDLE, "AXButton", "Refresh")
    vm.wait_for("the error in the menu", lambda: "HTTP 500" in app.texts())
    expect("%" not in app.status(), f"an old charge stays: {app.status()}")
    expect(all(item["enabled"] == "0" for item in app.items() if re.search(r"AC\d (on|off)$", item.get("label", ""))),
           "an outlet can be switched from an old state")
    vm.screenshot("server-error")
  finally:
    vm.run(f"rm -f {REQUESTS}.fail")
  vm.press(BUNDLE, "AXButton", "Refresh")
  app.wait_charge()
  return "the error is shown, the old charge and the switches go, all is back with the next reading"


def check_enabled(vm, app):
  app.close_menu()
  app.menu("Enabled")
  app.wait_status("EcoPub, off")
  before = len(app.requests())
  app.open_menu()
  titles = [item["title"] for item in app.items() if item["role"] == "AXMenuItem" and "title" in item]
  vm.screenshot("switched-off")
  app.close_menu()
  # The app reads every 60 seconds while it is on.
  time.sleep(65)
  sent = len(app.requests()) - before
  app.menu("Enabled")
  app.wait_charge()
  expect(titles == ["About EcoPub", "Enabled", "Settings…", "Check for Updates…", "Quit EcoPub"], f"menu while off: {titles}")
  expect(sent == 0, f"{sent} requests while off")
  return "no request in 65 s, the devices leave the menu, the charge is back after switching on"


def check_updates(vm, app, message):
  app.close_menu()
  app.menu("Check for Updates…")
  answers = [message, "GitHub is limiting requests from this network. Try again later."]
  found = vm.wait_for("an answer of GitHub", lambda: next(
    (text for text in answers if vm.element(BUNDLE, "AXStaticText", text)), None), 30)
  if found != message:
    raise Skipped(found)
  return message


def check_files(vm):
  """Keys, serial numbers and answers stay out of files. The Keychain is encrypted and does not match."""
  errors = f"{GUEST_DIR}/grep.errors"
  # Two files that must be found show that the search itself works.
  canaries = vm.run(f'for d in ~/Library/Caches "$(getconf DARWIN_USER_TEMP_DIR)"; do f="${{d%/}}/{CANARY}"; echo {CANARY} > "$f"; echo "$f"; done').text.split("\n")
  # As root, because macOS keeps folders of its services from the user.
  search = vm.run(f"sudo -n env LC_ALL=C grep -rlaE '{ACCESS}|{SECRET}|{SERIALS}|{CANARY}' \"$HOME/Library\" /private/var/folders "
                  f"2>{errors}", check=False, timeout=180)
  found = {re.sub("^/private", "", path) for path in search.stdout.decode().splitlines()}
  expected = {re.sub("^/private", "", path) for path in canaries}
  expect(expected <= found, f"the search missed {expected - found}, exit {search.returncode}")
  expect(found == expected, f"found in: {found - expected}")
  # A file can go away during the search. Anything else that was not read leaves the answer open.
  complaints = vm.run(f"cat {errors}").text.splitlines()
  unread = [line for line in complaints if not line.endswith("No such file or directory")]
  if unread:
    raise Skipped(f"{len(unread)} places could not be read, the first: {unread[0]}")
  # 0: found and nothing went wrong; 2: something did, and the lines above say that files went away.
  if search.returncode != 0 and not (search.returncode == 2 and complaints):
    raise Skipped(f"the search ended with {search.returncode}")
  return "no key and no serial number in the library and the temporary folders, every file was read"


def check_restart(vm, app):
  start_at_login(vm, app)
  app.close_settings()
  before = len(app.requests())
  vm.reboot()
  vm.wait_for("the app starts at login", app.running, 60)
  app.wait_charge(60)
  expect(not vm.element(KEYCHAIN, "AXButton", "Deny"), "macOS asks for the Keychain although the app is the same")
  expect(len(app.requests()) > before, "no request after the restart")
  app.settings()
  login, shown = app.checkbox("Launch at Login"), app.checkbox("Show VM Delta")
  app.close_settings()
  expect(login and not shown, f"Launch at Login {login}, VM Delta shown {shown}")
  return "back after a restart with the keys, the hidden device and Launch at Login"


def common_checks(report, vm, app, key, update_message, opened):
  def check(name, title, body, needs=()):
    report.check(f"{key}-{name}", f"{key}: {title}", body, (opened, *needs))
  account = [f"{key}-keys"]
  check("about", "About", lambda: check_about(vm, app))
  check("updates", "Check for Updates", lambda: check_updates(vm, app, update_message))
  check("keys", "keys and the first reading", lambda: check_keys(vm, app), ["server"])
  check("readings", "charge and power in the menu", lambda: check_readings(app), account)
  check("outlet", "outlet off and on", lambda: check_outlet(vm, app), account)
  check("limit", "charging limit of a DELTA 2", lambda: check_charge_limit(vm, app), account)
  check("hidden", "device left out of the menu", lambda: check_hidden(vm, app), account)
  check("tabs", "tabs and keyboard of Settings", lambda: check_tabs(vm, app), account)
  check("percentage", "percentage left out of the icon", lambda: check_percentage(vm, app), account)
  check("error", "server error", lambda: check_server_error(vm, app), account)
  check("enabled", "Enabled switch", lambda: check_enabled(vm, app), account)
  check("restart", "restart with Launch at Login", lambda: check_restart(vm, app), [*account, f"{key}-hidden"])
  check("files", "no secrets in files", lambda: check_files(vm), account)


# The whole life of an installation


def check_guest(vm, facts):
  facts["macOS"] = vm.run("sw_vers -productVersion; sw_vers -buildVersion").text.replace("\n", " ")
  facts["SIP in the guest"] = vm.run("csrutil status").text.split(": ")[-1]
  expect(facts["macOS"].startswith(MACOS + "."), f"macOS {facts['macOS']} instead of {MACOS}, the oldest one EcoPub supports")
  return "macOS " + facts["macOS"]


def start_server(vm):
  """The name of the EcoFlow server leads to a made-up one inside the guest, so nothing reaches EcoFlow. It stays there with the app."""
  script = vm.put(ROOT / "scripts/vm/fake-ecoflow.py", "fake-ecoflow.py")
  # The certificate of an earlier job is good while it is valid and belongs to the key: each new one would be one more that the VM trusts.
  known = vm.run(f"cd {GUEST_DIR} && test -s server.key && /usr/bin/openssl x509 -checkend 86400 -noout -in server.pem && "
                 f"test \"$(/usr/bin/openssl x509 -pubkey -noout -in server.pem)\" = \"$(/usr/bin/openssl rsa -pubout -in server.key)\" && "
                 f"security verify-cert -c server.pem -p ssl -s {SERVER}", check=False).returncode == 0
  if not known:
    vm.run(f"""cd {GUEST_DIR} && umask 077 && o=/usr/bin/openssl &&
$o req -x509 -newkey rsa:2048 -nodes -days 365 -keyout ca.key -out ca.pem -subj '/CN=EcoPub VM Test CA' \
  -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign &&
$o req -newkey rsa:2048 -nodes -keyout server.key -out server.csr -subj /CN={SERVER} &&
printf 'subjectAltName=DNS:{SERVER},DNS:{GLOBAL_SERVER}\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n' > server.ext &&
$o x509 -req -in server.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 365 -extfile server.ext -out server.pem &&
rm -f ca.key""")
    try:
      vm.run(f"sudo -n security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain {GUEST_DIR}/ca.pem", timeout=30)
    except (Failed, subprocess.TimeoutExpired):
      # Without this the next job would take the certificate for a trusted one only when macOS does.
      vm.run(f"rm -f {GUEST_DIR}/server.key")
      raise Skipped("macOS wants a password to trust the test certificate, and the script never types one")
  # It stays in the VM and runs as root, so nobody else may change it.
  program = f"/Library/PrivilegedHelperTools/{DAEMON}.py"
  arguments = ["/usr/bin/python3", program, f"{GUEST_DIR}/server.pem", f"{GUEST_DIR}/server.key", REQUESTS]
  daemon = vm.write("daemon.plist", plistlib.dumps(
    {"Label": DAEMON, "ProgramArguments": arguments, "RunAtLoad": True, "KeepAlive": True}).decode())
  target = f"/Library/LaunchDaemons/{DAEMON}.plist"
  # The server of an earlier job ends first: it has old states of the devices and an old list of requests.
  vm.run(f"sudo -n launchctl bootout system/{DAEMON} 2>/dev/null; "
         f"for i in 1 2 3 4 5 6 7 8 9 10; do sudo -n launchctl print system/{DAEMON} >/dev/null 2>&1 || break; sleep 1; done; "
         f"sudo -n rm -f {REQUESTS} {REQUESTS}.fail && "
         f"sudo -n install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools && "
         f"sudo -n install -o root -g wheel -m 644 {script} {program} && "
         f"sudo -n install -o root -g wheel -m 644 {daemon} {target} && sudo -n launchctl bootstrap system {target}")
  vm.wait_for("the made-up server answers", lambda: "signature is wrong" in vm.run(
    f"curl -s https://{SERVER}/iot-open/sign/device/list", check=False).text)
  return f"{SERVER} is a made-up server in the guest and refuses a wrong signature"


def upgrade(vm, app, archive, version):
  """The real brew upgrade: only the version, the sum and the address of the cask point at the candidate."""
  path = vm.put(archive, f"EcoPub-v{version}.zip")
  if app.info()["CFBundleShortVersionString"] == version:
    raise Skipped(f"the candidate has the released version {version}, brew would not update to it")
  cask = vm.run("echo $(brew --repository ihororlovskyi/tap)/Casks/eco-pub.rb").text
  text = vm.run(f"cat {cask}").stdout.decode()
  digest = vm.run(f"shasum -a 256 {path}").text.split()[0]
  for field, value in (("version", version), ("sha256", digest), ("url", "file://" + path)):
    text, count = re.subn(rf'^  {field} ".*"$', f'  {field} "{value}"', text, flags=re.M)
    expect(count == 1, f"{count} lines of {field} in the cask")
  vm.run(f"cat > {cask}", stdin=text.encode())
  brew = vm.background(f"HOMEBREW_NO_AUTO_UPDATE=1 brew upgrade --cask {CASK}")
  try:
    # brew opens the app again and waits until the user answers Gatekeeper. A build that macOS knows from an earlier job has no warning.
    button = vm.wait_for("the warning or the end of brew", lambda: next(
      (name for name in ("OK", "Cancel") if vm.element(GATEKEEPER, "AXButton", name)), brew.poll() is not None and "none"), 120)
    if button != "none":
      vm.press(GATEKEEPER, "AXButton", button)
    output = brew.communicate(timeout=180)[0].decode()
  finally:
    brew.kill()
  expect(brew.returncode == 0, "brew upgrade: " + output[-1500:])
  vmtest.App(vm).quit()
  return "brew upgrade" + (", which waits at the Gatekeeper warning until the user closes it" if button != "none" else "")


def place(vm, app, archive, updated):
  """The candidate is there, whether or not brew sees a newer version in it. Its functions are tested either way."""
  if updated:
    return "by the update, for which brew checked the sum of the archive"
  vm.run("pkill -x efbr", check=False)
  vm.wait_for("the app quits", lambda: not app.running())
  path = vm.put(archive, "candidate.zip")
  # The mark of a download, which brew sets too: Gatekeeper has to ask at the first open.
  vm.run(f"rm -rf {APP} && ditto -x -k {path} /Applications && xattr -w com.apple.quarantine '0081;00000000;Homebrew Cask;' {APP}")
  return "straight from its archive, without brew"


def check_kept(vm, before):
  after = plistlib.loads(vm.run(f"defaults export {BUNDLE} -").stdout)
  expect(before, "no settings before the update")
  lost = {key: (value, after.get(key)) for key, value in before.items() if after.get(key) != value}
  expect(not lost, f"changed by the update: {lost}")
  return f"{len(before)} settings unchanged"


def check_keychain_after_update(vm, app, facts):
  """A new ad-hoc signature is another app for the Keychain. The script denies: it never types a password."""
  vm.press(KEYCHAIN, "AXButton", "Deny", 30)
  app.wait_status("EcoPub, battery level unavailable")
  app.open_menu()
  message = "Couldn’t read the keys from Keychain. Showing sample devices."
  vm.wait_for("the message in the menu", lambda: message in app.texts())
  vm.screenshot("keychain-denied")
  app.settings()
  facts["Launch at Login after the update"] = "on" if app.checkbox("Launch at Login") else "off"
  app.tab("API")
  vm.press(BUNDLE, "AXButton", "Forget keys")
  vm.wait_for("the keys are gone", lambda: vm.run(f"security find-generic-password -s {BUNDLE}", check=False).returncode != 0)
  if app.since((0, 0, 2)):
    app.wait_status("EcoPub, API key not configured")
  return "macOS asks for the password of the Keychain; after Deny the app says so, and Forget keys works"


def check_paths(archive, work):
  home = str(Path.home()).encode()
  bad = [str(path.relative_to(work)) for path in (work / "unpacked").rglob("*") if path.is_file() and home in path.read_bytes()]
  expect(not bad, "folders of this Mac are named in " + ", ".join(bad))
  return "no file of the archive names a folder of this Mac"


def uninstall(vm, app):
  vm.run(f"HOMEBREW_NO_AUTO_UPDATE=1 brew uninstall --zap --cask {CASK}", timeout=180)
  expect(not app.running() and vm.run(f"test -e {APP}", check=False).returncode, "the app is still there")
  expect(vm.run(f"defaults read {BUNDLE}", check=False).returncode, "the settings are still there")
  # The README says that the keys stay and names this command.
  if vm.run(f"security find-generic-password -s {BUNDLE}", check=False).returncode == 0:
    vm.run(f"security delete-generic-password -s {BUNDLE}")
    return "app and settings removed, the keys stay until the command of the README deletes them"
  return "app and settings removed, no keys were stored"


def check_installer(vm, app, source, commit, version, work):
  """The other documented way: install.sh of a clone builds, updates and removes the app."""
  if not commit:
    raise Skipped("the commit of the candidate is not in --source, so there is nothing to build")
  repository = work / "installer.git"
  git(source, "clone", "-q", "--bare", str(source), str(repository), at=None)
  git(repository, "update-ref", "refs/heads/vm-test", commit)
  bundle = work / "source.bundle"
  git(repository, "bundle", "create", "-q", str(bundle), "refs/heads/vm-test")
  path = vm.put(bundle, "source.bundle")
  clone = f"{GUEST_DIR}/eco-pub"
  vm.run(f"rm -rf {clone} && git clone -q -b vm-test {path} {clone}")
  vm.run(f"cd {clone} && ./install.sh", timeout=600)
  vm.wait_for("the built app runs", app.running)
  expect(app.info()["CFBundleShortVersionString"] == version, f"{app.version()} installed")
  vm.screenshot("installer")
  again = vm.run(f"cd {clone} && ./install.sh update", timeout=600).text
  expect("EcoPub is up to date." in again, "an unchanged build was installed again")
  vm.run(f"cd {clone} && ./install.sh uninstall")
  vm.wait_for("the app quits", lambda: not app.running())
  expect(vm.run(f"test -e {APP}", check=False).returncode, "the app is still there")
  return f"{version} built in the guest, an update without changes keeps it, then removed"


# Commands


def git(repository, *arguments, at=True):
  place = ["-C", str(repository)] if at else []
  return subprocess.run(["git", *place, *arguments], check=True, capture_output=True).stdout.decode().strip()


def find_commit(source, name):
  try:
    return git(source, "rev-parse", "--verify", "-q", name + "^{commit}")
  except subprocess.CalledProcessError:
    return None


def build_candidate(candidate, source, work):
  """A ZIP of the candidate and its Info.plist. A commit is built from a clean clone, as a release is."""
  path = Path(candidate)
  if path.suffix == ".zip" and path.is_file():
    archive = path.resolve()
  elif path.suffix == ".app" and path.is_dir():
    archive = work / "candidate.zip"
    subprocess.run(["ditto", "--norsrc", "-c", "-k", "--keepParent", str(path), str(archive)], check=True)
  else:
    commit = find_commit(source, candidate)
    if not commit:
      raise Refused(f"{candidate} is no app, no ZIP and no commit")
    clone = work / "source"
    git(source, "clone", "-q", "--no-checkout", str(source), str(clone), at=None)
    git(clone, "checkout", "-q", commit)
    print("Building the candidate", flush=True)
    result = subprocess.run([str(clone / "scripts/bundle.sh"), "--release"], capture_output=True)
    if result.returncode:
      raise Refused("bundle.sh --release: " + result.stderr.decode()[-2000:])
    archive = next((clone / "build/release").glob("EcoPub-v*.zip"))
  info = extract(archive, work)
  version = info["CFBundleShortVersionString"]
  if git(source, "tag", "--list", version, "v" + version):
    raise Refused(f"{version} is already released. A candidate needs a new heading in CHANGELOG.md.")
  return archive, info


def run(args, output, work):
  source = args.source.resolve()
  archive, info = build_candidate(args.candidate, source, work)
  version, commit = info["CFBundleShortVersionString"], find_commit(source, info.get("AppCommit", "unknown"))
  shutil.copy(archive, output / archive.name)
  facts = {"command": shlex.join(sys.argv),
           "test script commit": git(ROOT, "describe", "--always", "--dirty", "--abbrev=40", "--exclude=*"),
           "candidate archive": archive.name, "candidate full commit": commit or "not in --source",
           "candidate archive sha256": subprocess.check_output(["shasum", "-a", "256", str(archive)]).decode().split()[0]}
  with shared.session(args.wait, output, facts) as (vm, report):
    app, known = EcoPub(vm), vmtest.App(vm)
    report.on_failure = app.evidence
    vmtest.keep(report, vm, archive)
    vmtest.previous(report, vm, known)
    report.check("guest", "macOS of the VM", lambda: check_guest(vm, facts))
    report.check("candidate-paths", "candidate: no paths of this Mac", lambda: check_paths(archive, work))
    report.check("server", "made-up EcoFlow server", lambda: start_server(vm), ["hosts"])
    report.check("stable-install", "stable: install with Homebrew", lambda: vmtest.install_release(vm, known), ["previous", "hosts"])
    report.check("stable-version", "stable: version and commit", lambda: check_version(vm, app, facts, "stable"), ["stable-install"])
    report.check("stable-signature", "stable: signature", lambda: check_signature(vm), ["stable-install"])
    report.check("stable-gatekeeper", "stable: Gatekeeper stops the first open", lambda: check_blocked(vm, app), ["stable-install"])
    report.check("stable-open", "stable: first open through Finder", lambda: vmtest.open_past_gatekeeper(vm, known), ["stable-install"])
    report.check("stable-samples", "stable: sample devices without keys", lambda: check_sample_devices(vm, app), ["stable-open"])
    common_checks(report, vm, app, "stable", "EcoPub is up to date.", "stable-open")

    before = {}
    if report.result("stable-restart") == "passed":
      before = plistlib.loads(vm.run(f"defaults export {BUNDLE} -").stdout)
    report.check("candidate-update", "candidate: update with Homebrew", lambda: upgrade(vm, app, archive, version), ["stable-install"])
    report.check("candidate-install", "candidate: installed", lambda: place(
      vm, app, archive, report.result("candidate-update") == "passed"), ["stable-install"])
    report.check("candidate-version", "candidate: version and commit",
                 lambda: check_version(vm, app, facts, "candidate", commit), ["candidate-install"])
    report.check("candidate-signature", "candidate: signature", lambda: check_signature(vm), ["candidate-install"])
    report.check("candidate-settings", "candidate: settings kept by the update", lambda: check_kept(vm, before),
                 ["candidate-update", "stable-restart"])
    report.check("candidate-open", "candidate: first open through Finder", lambda: vmtest.open_past_gatekeeper(vm, known), ["candidate-install"])
    report.check("candidate-keychain", "candidate: Keychain after the update",
                 lambda: check_keychain_after_update(vm, app, facts), ["candidate-open", "stable-keys"])
    report.check("candidate-samples", "candidate: sample devices without keys", lambda: check_sample_devices(vm, app),
                 ["candidate-keychain"])
    newer = facts.get("stable version") != "v" + version
    common_checks(report, vm, app, "candidate", "This version is newer than the latest release." if newer else
                  "EcoPub is up to date.", "candidate-open")
    report.check("uninstall", "candidate: uninstall with Homebrew", lambda: uninstall(vm, app), ["candidate-install"])
    report.check("installer", "candidate: install.sh from a clone",
                 lambda: check_installer(vm, app, source, commit, version, work), ["uninstall"])
    report.check("candidate-again", "candidate: installed again", lambda: vmtest.put_back(vm, known, archive), vmtest.ground())
    (output / "requests.log").write_text("".join(json.dumps(item) + "\n" for item in app.requests()))
  for name, (title, reason) in LIMITS.items():
    report.check(name, title, lambda: skip(reason))
  facts["finished"] = time.strftime("%Y-%m-%d %H:%M:%S %z")
  report.save()
  counts = report.counts()
  print(", ".join(f"{count} {name}" for name, count in counts.items()) + f"\n{output}/report.md")
  if counts["failed"]:
    return 1
  # The released version can lack a new function, the candidate cannot.
  skipped = [item["id"] for item in report.items if item["result"] == "skipped" and not item["id"].startswith(("stable-", "vm-"))]
  skipped += vmtest.missing(report, ("others-before", "previous", "stays", "others"))
  if skipped:
    print("NOT TESTED: " + ", ".join(skipped))
    return 3
  return 0


def main():
  parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
  parser.add_argument("--candidate", default="HEAD", help="a commit, a ZIP of bundle.sh --release or an EcoPub.app")
  parser.add_argument("--source", type=Path, default=ROOT, help="the clone that holds the commit of the candidate")
  parser.add_argument("--wait", type=float, default=0, metavar="MINUTES", help="wait for the turn, and while another VM runs")
  signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
  return vmtest.job(run, parser.parse_args(), "functional")


if __name__ == "__main__":
  sys.exit(main())
