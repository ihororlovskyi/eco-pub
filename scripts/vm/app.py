"""What the tests have to know about EcoPub: its names, its VM, and how it shows that macOS lets it read its keys."""
import json
from pathlib import Path
import plistlib
import subprocess
import time

from auth import AGENT, allowed_item, deny_keychain
from tartvm import GUEST_DIR, Failed, Skipped, VM


class App:
  name, bundle, process, cask = "EcoPub", "com.ihororlovskyi.efbr", "efbr", "eco-pub"
  # The clean VM and the image it is made from.
  template = "sonoma-base"
  image = "ghcr.io/cirruslabs/macos-sonoma-base@sha256:e2ebdfc4d354b336fe00d729c11a8136a019b8046f41cc183a2fe51b85d18f49"
  # The VM that `open` shows to a person.
  window_vm = VM
  # Both addresses the app knows. They lead into the VM, so that nothing reaches EcoFlow.
  hosts = ("api-e.ecoflow.com", "api.ecoflow.com")
  # What a user needs from the app, and the checks of scripts/test-vm.py that prove it. No check: not tested.
  functions = {
    "sample devices without keys": ("candidate-samples",),
    "keys and the first reading": ("candidate-keys",),
    "charge and power in the menu": ("candidate-readings",),
    "outlet off and on": ("candidate-outlet",),
    "charging limit of a DELTA 2": ("candidate-limit",),
    "device left out of the menu": ("candidate-hidden",),
    "order of the devices": ("candidate-order",),
    "tabs and keyboard of Settings": ("candidate-tabs",),
    "percentage left out of the icon": ("candidate-percentage",),
    "server error": ("candidate-error",),
    "Enabled switch": ("candidate-enabled",),
    "no secrets in files": ("candidate-files",),
    "Check for Updates": ("candidate-updates",),
    "state after a restart": ("candidate-restart",),
    "Always Allow in the Keychain question after an update": ("vm-keychain-allow",),
    "Run in Terminal for an update": ("vm-terminal",),
    "messages about wall power and a low battery": ("vm-notifications",),
    "the global server": ("vm-global-server",),
    "a smart plug of the account": (),
  }
  # What no VM can show. A person checks it on a Mac, and no result here speaks about it.
  apart = ("the real EcoFlow server and real devices",)
  PERMISSIONS = ()
  ACCESS, SECRET = "vm-access-key", "vm-secret-key"
  # What the app asked the made-up server for.
  REQUESTS = f"{GUEST_DIR}/requests.log"
  # As the app stores them: account and value of its Keychain item.
  ACCOUNT, STORED = "open-api", json.dumps({"accessKey": ACCESS, "secretKey": SECRET, "region": "europe"})
  UNREADABLE = "Couldn’t read the keys from Keychain. Showing sample devices."

  def __init__(self, vm):
    self.vm = vm
    self.path = f"/Applications/{self.name}.app"

  def serve(self):
    """A made-up EcoFlow server inside the guest, under the names of the real one."""
    vm, server = self.vm, self.hosts[0]
    script = vm.put(Path(__file__).resolve().parent / "fake-ecoflow.py", "fake-ecoflow.py")
    names = ",".join("DNS:" + host for host in self.hosts)
    vm.run(f"""cd {GUEST_DIR} && umask 077 && o=/usr/bin/openssl &&
$o req -x509 -newkey rsa:2048 -nodes -days 30 -keyout ca.key -out ca.pem -subj '/CN=EcoPub VM Test CA' \\
  -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign &&
$o req -newkey rsa:2048 -nodes -keyout server.key -out server.csr -subj /CN={server} &&
printf 'subjectAltName={names}\\nextendedKeyUsage=serverAuth\\nbasicConstraints=CA:FALSE\\n' > server.ext &&
$o x509 -req -in server.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 30 -extfile server.ext -out server.pem""")
    try:
      vm.run(f"sudo -n security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain {GUEST_DIR}/ca.pem", timeout=30)
    except (Failed, subprocess.TimeoutExpired):
      raise Skipped("macOS wants a password to trust the test certificate, and the script never types one")
    arguments = ["/usr/bin/python3", script, f"{GUEST_DIR}/server.pem", f"{GUEST_DIR}/server.key", self.REQUESTS]
    daemon = vm.write("daemon.plist", plistlib.dumps(
      {"Label": "vm-test.fake-ecoflow", "ProgramArguments": arguments, "RunAtLoad": True, "KeepAlive": True}).decode())
    target = "/Library/LaunchDaemons/vm-test.fake-ecoflow.plist"
    vm.run(f"echo '127.0.0.1 {' '.join(self.hosts)}' | sudo -n tee -a /etc/hosts >/dev/null && sudo -n dscacheutil -flushcache && "
           f"sudo -n install -o root -g wheel -m 644 {daemon} {target} && sudo -n launchctl bootstrap system {target}")
    vm.wait_for("the made-up server answers", lambda: "signature is wrong" in vm.run(
      f"curl -s https://{server}/iot-open/sign/device/list", check=False).text)
    return f"{server} is a made-up server in the guest and refuses a wrong signature"

  def running(self):
    return self.vm.run(f"pgrep -x '{self.process}'", check=False).returncode == 0

  def open(self):
    if not self.running():
      self.vm.run(f"open '{self.path}'")
    self.vm.wait_for("the menu bar icon", lambda: self.vm.element(self.bundle, "AXMenuBarItem", ""), 30)

  def quit(self):
    if self.running():
      # Not through Apple Events: macOS would ask whether the guest agent may send them.
      self.vm.run(f"pkill -x '{self.process}'", check=False)
      self.vm.wait_for("the app quits", lambda: not self.running())

  def menu(self, item):
    self.vm.press(self.bundle, "AXMenuBarItem", "")
    self.vm.press(self.bundle, "AXMenuItem", item)

  def texts(self):
    self.vm.press(self.bundle, "AXMenuBarItem", "")
    self.vm.wait_element(self.bundle, "AXMenuItem", "Quit EcoPub", 10)
    texts = [item.get("value") for item in self.vm.elements(self.bundle) if item["role"] == "AXStaticText"]
    self.vm.ui("key", 53)
    return texts

  def enter_keys(self):
    self.settings()
    self.tab("API")
    if self.vm.element(self.bundle, "AXButton", "Forget keys"):
      self.vm.press(self.bundle, "AXButton", "Forget keys")
      time.sleep(1)
    for field, text in (("Access key", self.ACCESS), ("Secret key", self.SECRET)):
      self.vm.ui("click", self.bundle, "AXTextField", field)
      time.sleep(0.4)
      self.vm.ui("type", text)
    self.vm.wait_for("Save can be pressed", lambda: self.vm.element(self.bundle, "AXButton", "Save").get("enabled") == "1")
    self.vm.press(self.bundle, "AXButton", "Save")

  def confirm(self):
    """The menu shows the account, without entering the keys again."""
    self.open()
    if self.vm.element(AGENT, "AXButton", "Deny"):
      raise Failed("macOS asks for the password of the Keychain")
    texts = self.texts()
    # The app reads the item once, before it has a menu. The header without the badge DEMO means that it has the keys.
    if "EcoFlow" not in texts:
      raise Failed(f"the menu does not show the account: {texts}")
    if self.UNREADABLE in texts or "DEMO" in texts:
      raise Failed(f"the app shows sample devices instead of the account: {texts}")
    return "the app reads its Keychain item, macOS asks nothing"

  def authorize(self):
    """The app stores the keys itself, so macOS lets it read them. A new start proves it."""
    self.enter_keys()
    time.sleep(2)
    self.quit()
    return self.confirm()

  def new_build(self):
    self.quit()
    with allowed_item(self.vm, self.bundle, self.ACCOUNT, self.STORED, self.path):
      self.confirm()
      self.quit()
    self.vm.run(f"open '{self.path}'")
    deny_keychain(self.vm)
    self.vm.wait_for("the message in the menu", lambda: self.UNREADABLE in self.texts())
    self.authorize()
    return "reads an item it may read; asked for the old one it is denied, says so, and takes the keys again"

  def for_person(self):
    """In a window: the question of the Keychain about a new build stays open. A build that may read the keys has none."""
    self.quit()
    if not self.asked():
      return self.confirm()
    raise Skipped("macOS asks in the window whether the new build may read the keys. Type the password of the user of the VM there "
                  "(TART_USER_PASSWORD of .env/.env, never the one of this Mac) and choose Always Allow")

  def settings(self):
    self.open()
    # Also when it is open: another window can cover it, and a click would land there.
    self.menu("Settings…")
    self.vm.wait_element(self.bundle, "AXWindow", "EcoPub Settings")
    self.tab("General")
    self.vm.wait_element(self.bundle, "AXCheckBox", "Launch at Login")

  def tab(self, name):
    """0.0.1 has everything on one page."""
    version = self.vm.run(f"plutil -extract CFBundleShortVersionString raw '{self.path}/Contents/Info.plist'").text
    if version != "0.0.1":
      self.vm.press(self.bundle, "AXButton", name)

  def switch(self, name, on):
    """A checkbox of the Settings window."""
    self.settings()
    value = "1" if on else "0"
    if self.vm.wait_element(self.bundle, "AXCheckBox", name)["value"] != value:
      self.vm.press(self.bundle, "AXCheckBox", name)
    self.vm.wait_for(f"{name} is {value}", lambda: self.vm.element(self.bundle, "AXCheckBox", name)["value"] == value)

  def asked(self):
    """Starts the app. A new build asks for the Keychain before it has a menu."""
    self.vm.run(f"open '{self.path}'")
    question = lambda: self.vm.element(AGENT, "AXButton", "Deny")
    self.vm.wait_for("the icon or the question", lambda: question() or self.vm.element(self.bundle, "AXMenuBarItem", ""), 30)
    return bool(question())

  def start_at_login(self):
    if not self.running() and self.asked():
      deny_keychain(self.vm)
    self.switch("Launch at Login", True)
