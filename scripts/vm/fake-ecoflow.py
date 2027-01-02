"""A made-up EcoFlow account for the VM: the Open API requests EcoPub sends, answered over TLS.

  fake-ecoflow.py CERTIFICATE KEY LOG

Only for the guest, where the name of the EcoFlow server leads to 127.0.0.1. It checks the signature of
every request like the real server and writes each request to LOG as one JSON line, without the key.
While a file LOG.fail exists every answer is HTTP 500.

Port 8883 is the MQTT side: a listener with the password of the account gets what each STREAM battery reports, every
two seconds. A file LOG.changes with JSON like {"BK11VMTEST000001": {"soc": 9}} changes what both sides say.
"""
import hashlib
import hmac
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import select
import socketserver
import ssl
import sys
import threading
import time
from urllib.parse import parse_qsl, urlsplit

ACCESS, SECRET = "vm-access-key", "vm-secret-key"
LISTENER, PASSWORD = "open-vmtest", "vm-mqtt-password"
DEVICES = [
  {"sn": "BK11VMTEST000001", "deviceName": "VM Ultra", "online": 1},
  {"sn": "BK12VMTEST000002", "deviceName": "VM Pro", "online": 1},
  {"sn": "R331VMTEST000003", "deviceName": "VM Delta", "online": 1, "productName": "DELTA 2"},
  {"sn": "HW52VMTEST000004", "deviceName": "VM Closed", "online": 1, "productName": "Smart Plug"},
]
QUOTAS = {
  "BK11VMTEST000001": {"cmsBattSoc": 73.0, "relay2Onoff": True, "relay3Onoff": True, "gridConnectionPower": -620.4,
                       "powGetSysGrid": 1030.0, "powGetSysLoad": 141.0, "powGetPvSum": 0.0},
  "BK12VMTEST000002": {"cmsBattSoc": 0.0, "relay2Onoff": True, "relay3Onoff": True, "gridConnectionPower": -409.6},
  "R331VMTEST000003": {"pd.soc": 64, "pd.wattsInSum": 840, "pd.wattsOutSum": 45, "mppt.cfgChgWatts": 800, "mppt.inWatts": 0},
}
# What a battery sends only on its own: its charge, its outlets and whether its plug has power.
REPORTS = {
  "BK11VMTEST000001": {"soc": 76, "gridConnectionSta": "PANEL_GRID_IN", "powGetSchuko1": 118.0, "powGetSchuko2": 0.0},
  "BK12VMTEST000002": {"soc": 68, "gridConnectionSta": "PANEL_GRID_IN", "powGetSchuko1": 0.0, "powGetSchuko2": 23.0},
}
# What a command holds besides sn and params. Anything else is refused, as an unknown command.
STREAM_COMMAND = {"cmdId": 17, "cmdFunc": 254, "dirDest": 1, "dirSrc": 1, "dest": 2, "needAck": True}
DELTA_COMMAND = {"moduleType": 5, "operateType": "acChgCfg"}
RELAYS = {"cfgRelay2Onoff": "relay2Onoff", "cfgRelay3Onoff": "relay3Onoff"}
LOCK = threading.Lock()
CHANGES = {}


def changed(sn):
  """What the file with the changes says about a device. While it is being written, the last values stay."""
  global CHANGES
  try:
    CHANGES = json.loads(Path(sys.argv[3] + ".changes").read_text())
  except FileNotFoundError:
    CHANGES = {}
  except ValueError:
    pass
  return CHANGES.get(sn, {})


def flatten(value, key=""):
  if isinstance(value, dict):
    for name, item in value.items():
      yield from flatten(item, f"{key}.{name}" if key else name)
  elif isinstance(value, list):
    for index, item in enumerate(value):
      yield from flatten(item, f"{key}[{index}]")
  else:
    yield key, str(value).lower() if isinstance(value, bool) else str(value)


class Handler(BaseHTTPRequestHandler):
  protocol_version = "HTTP/1.1"

  def log_message(self, *_):
    pass

  def signed(self, parameters):
    head = "&".join(f"{key}={value}" for key, value in sorted(flatten(parameters)))
    tail = "&".join(f"{key}={self.headers.get(key)}" for key in ("accessKey", "nonce", "timestamp"))
    text = f"{head}&{tail}" if head else tail
    expected = hmac.new(SECRET.encode(), text.encode(), hashlib.sha256).hexdigest()
    return self.headers.get("accessKey") == ACCESS and hmac.compare_digest(expected, self.headers.get("sign") or "")

  def answer(self, method):
    url = urlsplit(self.path)
    body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
    parameters = json.loads(body) if body else dict(parse_qsl(url.query))
    with LOCK:
      signed = self.signed(parameters)
      reply = self.reply(method, url.path, parameters) if signed else {"code": "8521", "message": "signature is wrong"}
      with open(sys.argv[3], "a") as log:
        log.write(json.dumps({"method": method, "path": url.path, "signed": signed, "code": reply["code"],
                              "parameters": parameters}) + "\n")
    data = json.dumps(reply).encode()
    self.send_response(500 if Path(sys.argv[3] + ".fail").exists() else 200)
    self.send_header("Content-Type", "application/json")
    self.send_header("Content-Length", str(len(data)))
    self.end_headers()
    self.wfile.write(data)

  def reply(self, method, path, parameters):
    base, sn = "/iot-open/sign/device/", parameters.get("sn")
    if (method, path) == ("GET", base + "list"):
      return {"code": "0", "data": DEVICES}
    if (method, path) == ("GET", "/iot-open/sign/certification"):
      return {"code": "0", "data": {"url": self.headers.get("Host"), "port": "8883", "protocol": "mqtts",
                                    "certificateAccount": LISTENER, "certificatePassword": PASSWORD}}
    if (method, path) == ("GET", base + "system/main/sn"):
      return {"code": "0", "data": {"sn": DEVICES[0]["sn"]}}
    if path != base + "quota" + ("/all" if method == "GET" else ""):
      return {"code": "404", "message": "unknown request"}
    if sn not in QUOTAS:
      return {"code": "1006", "message": "current device is not allowed to get device info"}
    if method == "PUT":
      wanted = parameters.get("params", {})
      command = {key: value for key, value in parameters.items() if key not in ("sn", "params")}
      if sn.startswith("BK") and command == STREAM_COMMAND and wanted and set(wanted) <= set(RELAYS):
        QUOTAS[sn].update({RELAYS[key]: value for key, value in wanted.items()})
      elif sn.startswith("R331") and command == DELTA_COMMAND and set(wanted) == {"chgWatts", "chgPauseFlag"}:
        QUOTAS[sn]["mppt.cfgChgWatts"] = wanted["chgWatts"]
      else:
        return {"code": "400", "message": "unknown command"}
      return {"code": "0", "message": "Success"}
    return {"code": "0", "data": {**QUOTAS[sn], **changed(sn)}}

  def do_GET(self):
    self.answer("GET")

  def do_PUT(self):
    self.answer("PUT")


def text(data):
  return len(data).to_bytes(2, "big") + data


def texts(data):
  """The strings of a packet, each after its length."""
  while data:
    size = int.from_bytes(data[:2], "big")
    yield data[2:2 + size]
    data = data[2 + size:]


class Listener(socketserver.BaseRequestHandler):
  """One thread reads and writes: a TLS socket does not take both at once."""

  def packets(self):
    """The complete packets that have arrived, after a wait until the next report at most."""
    if not self.request.pending():
      select.select([self.request], [], [], max(0, self.next_report - time.monotonic()))
    if self.request.pending() or select.select([self.request], [], [], 0)[0]:
      part = self.request.recv(65536)
      if not part:
        raise ConnectionError
      self.buffer += part
    while len(self.buffer) > 1:
      size, index = 0, 1
      while True:
        if index >= len(self.buffer):
          return
        digit = self.buffer[index]
        size |= (digit & 0x7F) << 7 * (index - 1)
        index += 1
        if digit < 0x80:
          break
      if len(self.buffer) < index + size:
        return
      kind, body = self.buffer[0] >> 4, self.buffer[index:index + size]
      self.buffer = self.buffer[index + size:]
      yield kind, body

  def send(self, kind, body):
    size, head = len(body), bytes([kind])
    while True:
      size, digit = divmod(size, 128)
      head += bytes([digit | (0x80 if size else 0)])
      if not size:
        break
    self.request.sendall(head + body)

  def report(self):
    for sn in self.serials:
      values = {**REPORTS[sn], **changed(sn)}
      self.send(0x30, text(f"/open/{LISTENER}/{sn}/quota".encode()) + json.dumps(values).encode())

  def answer(self, kind, body):
    """False ends the connection."""
    if kind == 1:
      # The protocol name, its level, the flags and the time between pings take ten bytes.
      _, user, password = texts(body[10:])
      self.allowed = (user, password) == (LISTENER.encode(), PASSWORD.encode())
      self.send(0x20, bytes([0, 0 if self.allowed else 5]))
    elif kind == 8 and self.allowed:
      topics, rest = [], body[2:]
      while rest:
        size = int.from_bytes(rest[:2], "big")
        topics.append(rest[2:2 + size].decode())
        rest = rest[3 + size:]
      self.send(0x90, body[:2] + bytes(len(topics)))
      self.serials = [sn for sn in REPORTS if f"/open/{LISTENER}/{sn}/quota" in topics]
    elif kind == 12:
      self.send(0xD0, b"")
    return self.allowed and kind != 14

  def handle(self):
    self.buffer, self.serials, self.allowed, self.next_report = b"", [], False, time.monotonic() + 2
    try:
      while all([self.answer(*packet) for packet in self.packets()]):
        if time.monotonic() >= self.next_report:
          self.report()
          self.next_report = time.monotonic() + 2
    except (OSError, ValueError):
      pass


class MQTTServer(socketserver.ThreadingTCPServer):
  allow_reuse_address = daemon_threads = True


if __name__ == "__main__":
  context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
  context.load_cert_chain(sys.argv[1], sys.argv[2])
  servers = [ThreadingHTTPServer(("127.0.0.1", 443), Handler), MQTTServer(("127.0.0.1", 8883), Listener)]
  for server in servers:
    server.socket = context.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
  threading.Thread(target=servers[1].serve_forever, daemon=True).start()
  servers[0].serve_forever()
