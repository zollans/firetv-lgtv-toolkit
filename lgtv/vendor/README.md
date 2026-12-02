# Third-party code (not included)

Nothing in this folder is committed except this file; `.gitignore` keeps everything else out.
Exploit code is not redistributed here. Get it from its authors, read it, then place it as below.

## `ssd/exploit.py`: the webOS 10 pre-auth `sync-demo` chain

Used by `../relock.sh` (root without Developer Mode, PIN or USB) and by
`../tools/priv_settings.py` and `../tools/decline_terms.py`, which reuse its first stage to get a
SECURE-tier SSAP key for reading and writing protected settings.

- Advisory and PoC: <https://ssd-disclosure.com/lg-webos-sync-demo-preauth-rce/>
- Chain by 78ResearchLab (TyphoonPWN 2026), published by SSD Secure Disclosure.

```bash
mkdir -p lgtv/vendor/ssd
# save the advisory's exploit.py as lgtv/vendor/ssd/exploit.py, then:
uv run --with websockets python lgtv/tools/priv_settings.py <tv-ip> read option
```

The tools import `exploit.py` from `lgtv/vendor/ssd`, or from the folder in `LG_SSD_DIR`.
Any `secure.key` or pairing key written next to it is a credential to your TV: it stays local
and is gitignored.

## Older firmware

If your set predates the fixes, the community autoroot tools are simpler and install Homebrew
Channel for you. Check <https://cani.rootmy.tv> first, then see `docs/lgtv-guide.md`:

- [faultmanager-autoroot](https://github.com/throwaway96/faultmanager-autoroot)
- [slopbro](https://github.com/throwaway96/slopbro)
- [dejavuln-autoroot](https://github.com/throwaway96/dejavuln-autoroot)
