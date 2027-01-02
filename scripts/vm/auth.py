"""Questions of the Keychain, answered inside the VM without any password.

Everything here runs in the guest through `security` of macOS, and only after the guest has shown that it is a virtual
machine. The VM stays, so everything is put back; the Mac of the user is not touched.
"""
from contextlib import contextmanager

from tartvm import GUEST_DIR, Failed

AGENT = "com.apple.SecurityAgent"
# The keychain of a check, with an empty password, and what the user had before it.
KEYCHAIN, BEFORE = "~/Library/Keychains/vmtest.keychain-db", f"{GUEST_DIR}/keychains"


def only_in_guest(vm):
  if vm.run("sysctl -n kern.hv_vmm_present", check=False).text != "1":
    raise Failed("this is no virtual machine, nothing was changed")


@contextmanager
def allowed_item(vm, service, account, value, app):
  """Inside the block a made-up item exists that this build of the app may read: the state after Always Allow.

  It is in a keychain of its own, with an empty password: it holds nothing but the made-up item and goes away.
  """
  only_in_guest(vm)
  keychain = KEYCHAIN
  vm.run(f"security default-keychain -d user > {BEFORE}.default && security list-keychains -d user > {BEFORE}.list")
  try:
    vm.run(f"""set -e
security create-keychain -p '' {keychain}
security set-keychain-settings {keychain}
security unlock-keychain -p '' {keychain}
security list-keychains -d user -s {keychain}
security default-keychain -d user -s {keychain}
security add-generic-password -s '{service}' -a '{account}' -X {value.encode().hex()} -T '{app}' {keychain}
hash=$(codesign -dvvv '{app}' 2>&1 | sed -n 's/^CDHash=//p')
security set-generic-password-partition-list -S "cdhash:$hash" -s '{service}' -a '{account}' -k '' {keychain} >/dev/null""")
    yield
  finally:
    leave_keychain(vm)


def leave_keychain(vm):
  vm.run(f"xargs security default-keychain -d user -s < {BEFORE}.default && "
         f"xargs security list-keychains -d user -s < {BEFORE}.list && security delete-keychain {KEYCHAIN}")


def forget_keys(vm, service):
  """The made-up keys of an earlier job. One that died in the middle can have left its keychain too."""
  only_in_guest(vm)
  if vm.run(f"test -e {KEYCHAIN}", check=False).returncode == 0:
    leave_keychain(vm)
  vm.run(f"while security delete-generic-password -s {service} >/dev/null 2>&1; do :; done")
  if vm.run(f"security find-generic-password -s {service}", check=False).returncode != 44:
    raise Failed("keys of an earlier job are still in the Keychain")


def deny_keychain(vm, seconds=30):
  vm.press(AGENT, "AXButton", "Deny", seconds)
