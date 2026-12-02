# No-root plan, and why the other chains failed on webOS 10.3.1

> **Update:** this set was later **rooted** via the pre-auth `sync-demo` chain.
> See [lgtv-rooted-notes.md](lgtv-rooted-notes.md). This file is kept for two reasons: the appendix is the record of
> why every other public chain failed on 10.3.1, and the no-root plan below is what to fall back
> on if a future firmware update closes the current hole.

**Set:** LG 50UR8000AUA
**Firmware:** webOS **10.3.1** (reported by the TV's own SSAP endpoint, not inferred)
**Root status:** not achievable with any current public exploit — see the appendix for
what was tried and the exact failure evidence.

Everything below needs **no root, no LG account, and no Developer Mode app**.

---

## 1. Five toggles on the TV (2 minutes)

Paths drift by firmware; on 10.3.x they are under these menus:

| Setting | Path | Set to |
|---|---|---|
| Live Plus (ACR — fingerprints what you watch) | General → Live Plus | **OFF** |
| Home Promotion | General → Home Settings → Home Promotion | **OFF** |
| Quick Start+ (keeps the network stack live in standby) | General → Devices → TV Management | **OFF** |
| AI Recommendation / AI service | General → AI Service | **OFF** |
| Limit Ad Tracking | General → Additional Settings → Advertising | **ON** |

Also: `Support → Software Update → Allow Automatic Updates → OFF` (see §2, it is not enough alone).

## 2. Block updates

### 2a. DNS (do this first — it is the layer that survives everything)

dnsmasq / Pi-hole / AdGuard Home:

```
address=/snu.lge.com/0.0.0.0
address=/su.lge.com/0.0.0.0
address=/su-ssl.lge.com/0.0.0.0
address=/snu-dev.lge.com/0.0.0.0
address=/su-dev.lge.com/0.0.0.0
# address=/nsu.lge.com/0.0.0.0   # add ONLY if updates still land; may break store search
```

Pi-hole UI: *Settings → Local DNS → DNS records*. AdGuard Home: *Filters → DNS rewrites*.
Neither supports `address=/` syntax — use the host/record form (`snu.lge.com` → `0.0.0.0`).

### 2b. Firewall (DNS alone is not enough)

`/usr/sbin/update` contains a hardcoded fallback that ignores DNS:

```
reject  tcp  156.147.69.32:8080                      # OTA fallback IP
reject  udp/tcp 53 from TV to any host except your resolver
```

The second rule matters: some firmware hardcodes a public resolver, which would walk
straight around §2a.

### 2c. Verify

Open the TV's Software Update screen. A **failed check** (not a version number) means the
block is live. Then confirm in the resolver log that `snu.lge.com` is being answered `0.0.0.0`.

Do **not** block `.lge.com` wholesale — it breaks the Content Store.

## 3. What this does and does not get you

**Gets you:** no ACR fingerprinting, no ad/telemetry egress from the TV's own services, no
recommendation/CDP fetches on the home screen (which also makes it paint faster), no OTA.

**Does not get you:** killing `sdx`/`admanager` processes, preload tuning, consent-file
edits, hidden bloat tiles, or per-process blocking. Those need root.

**Watch for a future exploit:** [cani.rootmy.tv](https://cani.rootmy.tv). 10.3.1 is *newer*
than every public chain's test target, which is why they all fail; a future release may
cover it. Do not update firmware if you want to keep that door open.

---

## Appendix — exploits attempted on this TV, and why each failed

| Attempt | Target | Result / evidence |
|---|---|---|
| SlopBro v0.6 (`adoverlayex`) | `jsserver` | payload page loaded, all 4 files served, no elevation |
| SlopBro, forced `dangbei-overlay` | `jsserver` | identical failure |
| SlopBro, `--no-fake-service-path` | `jsserver` | identical failure |
| Direct probe from inside the app webview | `jsserver/run`, `getStatus` | `{"returnValue":false,"errorCode":-1,"errorText":"Message status unknown."}` — method absent, not merely denied |
| `settingsservice` read/write (no-root privacy toggles) | luna | `404 no such service or method` — paired client has launcher scope only |
| webOS-10 browser chain (`devx00/webos10_exploit`) | V8 12.0 → `/dev/hma` | `trigger.wasm` + `fakeobj.wasm` compiled (so WasmGC *is* present, V8 12.0 confirmed); died compiling the 2 MB `rw.wasm`, never reported `s8-rw-ok`; no prisoner shell on :4919 |
| DejaVuln (staged, not run) | Music app path traversal | author: "2024 models patched from the start"; this is a 10.3.1 build |
| faultmanager (not run) | Dev Mode SSH | author: latest firmware for essentially all webOS 5/6/7/9 is patched; requires the Dev Mode app anyway |

The TV was left **unmodified**: no Homebrew Channel, no settings written, ports 22/23/4919
closed, no payload executed (the root beacon never fired).

Pairing keys that tools leave on your computer grant remote-control (not root) access to
the TV. Delete them when you are done.
