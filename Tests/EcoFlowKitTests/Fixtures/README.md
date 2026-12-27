# Fixtures

1. `device_list.json` - response example of `GET /iot-open/sign/device/list` from the EcoFlow
   Developer Platform general docs, with `deviceName` values added (the field is documented
   as required, the example omits it). Serial numbers in all fixtures are made-up test values.
2. `stream_quota_all.json` - response example of `GET /iot-open/sign/device/quota/all` from
   the STREAM page of the EcoFlow Developer Platform docs.
3. `stream_ultra_quota_all.json` - shaped after community reports that STREAM Ultra sends
   `cmsBattSoc: 0.0` and the real level in `soc`, plus `powGetSchuko1/2` outlet power.
4. `smart_plug_quota_all.json` - composed from the Smart Plug field table (`2_1.*`) of the
   EcoFlow Developer Platform docs; the docs give no full example.
5. `error.json` - a non-zero `code` envelope.
