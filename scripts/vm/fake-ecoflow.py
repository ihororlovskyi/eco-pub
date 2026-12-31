"""A made-up EcoFlow account for the VM: the Open API requests EcoPub sends, answered over TLS.

  fake-ecoflow.py CERTIFICATE KEY LOG

Only for the guest, where the name of the EcoFlow server leads to 127.0.0.1. It checks the signature of
every request like the real server and writes each request to LOG as one JSON line, without the key.
While a file LOG.fail exists every answer is HTTP 500.
"""
import hashlib
import hmac
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import ssl
import sys
import threading
from urllib.parse import parse_qsl, urlsplit

ACCESS, SECRET = "vm-access-key", "vm-secret-key"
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
# What a command holds besides sn and params. Anything else is refused, as an unknown command.
STREAM_COMMAND = {"cmdId": 17, "cmdFunc": 254, "dirDest": 1, "dirSrc": 1, "dest": 2, "needAck": True}
DELTA_COMMAND = {"moduleType": 5, "operateType": "acChgCfg"}
RELAYS = {"cfgRelay2Onoff": "relay2Onoff", "cfgRelay3Onoff": "relay3Onoff"}
LOCK = threading.Lock()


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
    return {"code": "0", "data": QUOTAS[sn]}

  def do_GET(self):
    self.answer("GET")

  def do_PUT(self):
    self.answer("PUT")


if __name__ == "__main__":
  server = ThreadingHTTPServer(("127.0.0.1", 443), Handler)
  context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
  context.load_cert_chain(sys.argv[1], sys.argv[2])
  server.socket = context.wrap_socket(server.socket, server_side=True)
  server.serve_forever()
