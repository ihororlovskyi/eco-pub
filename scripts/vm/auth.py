"""Questions of the Keychain, answered inside a disposable clone without any password.

Everything here runs in the guest through `security` of macOS, and only after the guest has shown that it is a virtual
machine. The clone is deleted afterwards; the template and the Mac of the user are not touched.
"""
from contextlib import contextmanager

from tartvm import Failed

AGENT = "com.apple.SecurityAgent"


def only_in_guest(vm):
  if vm.run("sysctl -n kern.hv_vmm_present", check=False).text != "1":
    raise Failed("this is no virtual machine, nothing was changed")


@contextmanager
def allowed_item(vm, service, account, value, app):
  """Inside the block a made-up item exists that this build of the app may read: the state after Always Allow.

  It is in a keychain of its own, with an empty password: it holds nothing but the made-up item and goes away.
  """
  only_in_guest(vm)
  keychain, login = "~/Library/Keychains/vmtest.keychain-db", "~/Library/Keychains/login.keychain-db"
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
    vm.run(f"security default-keychain -d user -s {login}; security list-keychains -d user -s {login}; "
           f"security delete-keychain {keychain}")


def deny_keychain(vm, seconds=30):
  vm.press(AGENT, "AXButton", "Deny", seconds)
