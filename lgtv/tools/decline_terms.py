#!/usr/bin/env python3
"""decline_terms.py -- decline LG's user agreements over the privileged SSAP settings path.

    python3 decline_terms.py <tv-ip> show
    python3 decline_terms.py <tv-ip> apply

Two records hold the state, both in the settings DB (category ""):

- eulaStatus: the *Allowed flags. /usr/sbin/update reads generalTermsAllowed and skips its
  auto check ("User doesn't agree general terms") when it is false.
- eulaInfoNetwork: one entry per agreement, each with "accepted". eula-service rebuilds
  eulaStatus from these at boot, so both must be off for the decline to survive a reboot.

apply turns every flag off except networkAllowed, and marks every agreement not accepted.
Tested on webOS 10.3.1 across a full reboot: generalTermsAllowed stayed false and no update alert.
Undo on the TV: Settings > General > System > Additional Settings > User Agreements.
"""
import asyncio, json, os, ssl, sys
# SSD's public sync-demo PoC (exploit.py) is not shipped here; see lgtv/vendor/README.md.
SSD_DIR = os.environ.get("LG_SSD_DIR") or os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "vendor", "ssd")
sys.path.insert(0, SSD_DIR)
import websockets  # noqa: E402
import exploit as E  # noqa: E402

KEEP_TRUE = {"networkAllowed"}


def summary(s):
    st, net = s["eulaStatus"], s["eulaInfoNetwork"]["eulaList"]
    return ("generalTermsAllowed=%s | flags on: %s | agreements accepted: %s"
            % (st.get("generalTermsAllowed"), sorted(k for k, v in st.items() if v),
               [e["id"] for e in net if e.get("accepted")]))


async def main(ip, mode):
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    get = {"type": "request", "uri": "ssap://settings/getSystemSettings",
           "payload": {"category": "", "keys": ["eulaStatus", "eulaInfoNetwork"]}}
    async with websockets.connect("wss://%s:3001" % ip, ssl=ctx) as ws:
        task = asyncio.create_task(E._recv_loop(ws))
        try:
            await E.acquire_a2(ws)
            s = (await E._send(ws, get, timeout=12))["payload"]["settings"]
            print("before:", summary(s))
            if mode != "apply":
                return
            status = {k: bool(k in KEEP_TRUE and v) for k, v in s["eulaStatus"].items()}
            net = s["eulaInfoNetwork"]
            for e in net["eulaList"]:
                e["accepted"] = False
            for key, val in (("eulaStatus", status), ("eulaInfoNetwork", net)):
                r = await E._send(ws, {"type": "request", "uri": "ssap://settings/setSystemSettings",
                                       "payload": {"category": "", "settings": {key: val}}}, timeout=12)
                print("set %s -> %s" % (key, json.dumps(r.get("payload"))[:200]))
            await asyncio.sleep(2)
            s = (await E._send(ws, get, timeout=12))["payload"]["settings"]
            print("after: ", summary(s))
        finally:
            task.cancel()


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[2] not in ("show", "apply"):
        sys.exit(__doc__)
    asyncio.run(main(sys.argv[1], sys.argv[2]))
