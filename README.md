# WalkFi

**Troubleshoot Wi-Fi access points from a Mac.** Check which AP you actually joined, see when a roam interrupted traffic, and measure whether a channel change helped.

[Download for macOS](https://github.com/lyeeonardo/WalkFi/releases/latest) · [简体中文](README.zh-CN.md) · [How the checks work](docs/diagnostics.md) · [Apache-2.0](LICENSE)

![WalkFi showing dual-target delay spikes, an upload bottleneck and a comparison with another channel](docs/images/en-diagnose.png)

*Screenshots use synthetic test data. The app runs locally and never changes AP settings.*

## Start with one question

| Symptom | What to do in WalkFi |
| --- | --- |
| Strong signal, slow response | **Diagnose → Run 40 probes**. Add a wired LAN server in Settings to see whether both paths slow down together. |
| A call drops between rooms | Start a **Live** survey, mark each position, then **Replay** the handoff. Compare RSSI, channel, AP changes and timeouts on the same timeline. |
| Two APs use different channels but still compete | In **AP plan**, compare the highlighted primary channel with the full 20 MHz blocks. Verify overlapping APs under simultaneous load. |
| A new channel looks faster | Run **Speed test** on both settings from the same point. Open **Diagnose** to compare idle P95, download, upload and RSSI. |
| Traffic stalls near 94 Mbps in both directions | Check the AP uplink and switch negotiation. Verify the result with a cable before replacing hardware. |

## Install

macOS 13+ · Apple silicon and Intel · English and Simplified Chinese follow the system language.

1. Download the universal ZIP and its `.sha256` file from [Releases](https://github.com/lyeeonardo/WalkFi/releases/latest). In the download directory run `shasum -a 256 -c WalkFi-2.0.0-macOS-universal.zip.sha256`.
2. Unzip and move **WalkFi.app** into Applications. This build has an ad hoc signature and no Apple notarization. macOS may block first launch. Review [Apple’s security guidance](https://support.apple.com/en-us/102445) or build from source below. A matching checksum checks file integrity only.
3. Allow local network access for probes. Location permission lets macOS disclose the connected network name and BSSID. WalkFi does not request coordinates. You can use router probes without BSSID access, but roaming identification and a verified speed test require it.

**No server needed for a baseline.** WalkFi uses the Wi-Fi interface’s IPv4 gateway by default. If automatic detection is unavailable, enter the router address in Settings (⌘,). Select additional ICMP targets or a TCP service only when you need them.

## Run a reproducible test

1. In **AP plan**, give the BSSID a name. Optionally save the expected primary channel and width. The view uses your current connection and the latest observation per BSSID from the last 50 recordings. It does not scan neighboring networks.
2. Pause large transfers. Run a 40-round idle baseline at a fixed point. For a walk test, use ⌘1–5 to mark positions and ⌘6 while moving in **Live**. The menu bar shows signal and channel.
3. Change one setting in the AP controller. Check the actual BSSID and width, repeat at the same position, then restore the original setting for a control. Repeat on another client to distinguish client behavior from a shared AP issue.

![Live signal and latency traces with a channel change and handoff](docs/images/en-live.png)

<details>
<summary>See the AP plan and speed comparison</summary>

![AP plan with expected settings and overlapping subchannels](docs/images/en-plan.png)

![Channel results for idle, download and upload](docs/images/en-speed.png)

</details>

## Optional LAN speed test

Use a wired server you control on the same private IPv4 subnet. Expect significant traffic. A run begins with 40 idle probes and measures download and upload separately, with one or four streams for 5, 8 or 12 seconds each. If the Mac changes AP, band, channel, width or local address, WalkFi stops the run and excludes its throughput from recommendations.

### iPerf3

Install [iPerf3](https://formulae.brew.sh/formula/iperf3) on the Mac with `brew install iperf3`. On the wired server, start `iperf3 -s -p 5201` for the test, then stop it when finished. Keep it on a trusted LAN. Set the server IPv4 and matching port in **Settings → Speed test**. The app reads receiver-side JSON from the [iPerf3 client](https://software.es.net/iperf/invoking.html). It looks for the executable in `/opt/homebrew/bin`, `/usr/local/bin` or `/opt/local/bin`.

### SSH + Python

Use an existing trusted SSH host alias or `user@host` plus the wired server’s IPv4. The SSH client pins that address, checks existing host keys and uses noninteractive login. The Mac needs Python 3. The Linux host needs `/usr/bin/python3` and `/usr/bin/timeout`. No persistent remote agent is installed.

The remote process opens a temporary TCP listener on the server’s LAN address, checks the peer and a per-run token, then closes the listener. If direct connection preflight fails, traffic can use SSH. SSH overhead can affect results. Compare like transports. The SSH alias is stored in local preferences, never in a recording.

## Privacy and limitations

- Recordings stay in `~/Library/Application Support/WalkFi/Records/`. There is no account, analytics service or automatic upload. Only selected test destinations receive probes or test traffic. An optional internet probe contacts the address you enter.
- **Diagnose → Export anonymous report** includes aggregate metrics and troubleshooting steps. It omits SSIDs, BSSIDs, IPs, titles, AP aliases, timestamps and notes. Raw recordings and CSV exports can contain identifying data. Review any file before sharing.
- A missing ICMP response can reflect filtering. TCP failures include refused connections. Observed channel overlap, a regular timing pattern or low throughput is a clue to verify. Read [measurement rules and limitations](docs/diagnostics.md).
- Existing v1 recordings are read in place. Confirm the LAN targets before your first v2 test. Older files may lack endpoint metadata.

## Build and test

Use a Mac with Swift 6 and a compatible macOS SDK from Xcode or Command Line Tools. The application uses SwiftUI, CoreWLAN, CoreLocation and SystemConfiguration with no Swift package dependencies.

```sh
bash build.sh
bash Scripts/test.sh
```

The build script compiles both architectures, signs in a temporary directory, verifies a fresh extraction and writes the ZIP and checksum to `build/`. The tests use simulated Wi-Fi, isolated preferences and local socket pairs. `bash Scripts/test.sh --loopback` also runs real iPerf3 on `127.0.0.1` if installed. See [development notes](docs/diagnostics.md#development) for screenshots and archive compatibility checks.

Licensed under the [Apache License, Version 2.0](LICENSE).
