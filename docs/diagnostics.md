# From a symptom to a repeatable test

[WalkFi](../README.md) · [简体中文](diagnostics.zh-CN.md)

Start with a question you can answer at one location. For example, does changing the primary channel improve upload without making calls less responsive? Keep a second client and a wired host available if possible. All changes to the AP happen in your controller.

## A 10-minute experiment

1. Choose a fixed point and keep the Mac in the same orientation. Note the actual BSSID, width, firmware, power, client and time. Use a wired server on the same subnet. Check its link speed first.
2. Run **40 probes** to the router and server while the network is quiet. Save this as A. Inspect the timeline even if the mean looks good. One short run can miss a periodic problem.
3. Run **Speed test**. Keep the method, stream count and duration fixed. Record idle P95, download, upload, P95 during each transfer, timeouts and RSSI.
4. Change one AP setting. Wait for clients to reassociate. Confirm the observed BSSID and width. Run B, then return to A. Aim for three observations of each. Compare the median of the runs and the range. Repeat with a second client or at a busy time.
5. For a walk test, use the same route in both directions. Mark a position on arrival and select **In transit** when leaving. Compare the duration of missing replies around each BSSID change. Check AP logs for the same interval.

A better download result can hide poorer upload or more delay under load. Pick the configuration that meets the needs of your application. A video call and a one-way file copy can favor different settings.

## What each number means

| Reading | Definition and limits |
| --- | --- |
| RSSI, noise, TX rate | Samples from the currently associated Mac interface. TX rate is the radio link rate. The AP's receive signal, retries and airtime need controller telemetry. |
| Time and position | Wi-Fi sampling every 0.5 or 1 second, plus system event updates where available. Locations are manual labels. A short handoff can fall between samples. An interval over 4 seconds or a backwards clock jump starts a gap. |
| Probe | IPv4 ICMP echo or a TCP connect to a chosen service, bound to the Wi-Fi interface. A TCP connect does not test the application response. A baseline launches 40 rounds 340 ms apart, about 13.3 seconds between first and last launch, plus pending replies. Surveys can use a 1 second interval. |
| Loss and errors | A timeout means no reply in 1 second. ICMP loss = timeouts / (attempts − local errors). TCP failure = (timeouts + errors) / attempts. A refusal may mean the service is down. ICMP filtering or low priority can resemble loss. |
| Latency | Mean, peak, P95 and the percentage above 20 ms use successful replies only. P95 uses nearest rank, the 38th sorted reply for 40 successes. Read loss and errors alongside P95. Missing data is shown as a dash. |
| Speed | Receiver bytes × 8 / elapsed seconds / 1,000,000 in Mbps. Download is toward the Mac. iPerf3 uses reverse mode for download. Setup and cooldown are separate from the two load phases. |

The primary target is the first enabled entry in this order — router, LAN server, LAN peer, internet, TCP service. Speed tests use the router and LAN server. Idle statistics use only the rounds marked idle. Repeat at a fixed point if you changed location, channel or AP within the recording.

## What triggers a finding

These are screening thresholds in [Diagnostics.swift](../Sources/Diagnostics.swift). They help choose the next experiment. They do not establish a cause.

| Observation | Trigger | Check next |
| --- | --- | --- |
| Coverage | At least 20% of connected RSSI readings ≤ −70 dBm | Repeat closer to the same AP. Compare uplink signal at the AP. |
| Transition | A timeout or reply over 20 ms within 2 seconds on either side of a BSSID change | Repeat the route. Compare AP logs, steering decisions and signal on both sides. |
| High idle delay | At least 20 successful local replies and mean ≥ 5 ms or P95 ≥ 10 ms | Compare one channel change at fixed width. A shared spike finding takes priority. |
| Both paths slow | Both router and server exceed 20 ms in at least two paired idle rounds | Test a second client simultaneously. Check the wired path separately. |
| Load-sensitive delay | At least 20 idle and 8 successful loaded replies in the evaluated direction. Loaded P95 rises by at least 25 ms | Repeat with a lower offered load. Check queueing, retry counters and airtime. |
| Possible 100 Mbps link | Both directions between 85 and 99.9 Mbps, median TX rate ≥ 200 Mbps, data path outside SSH | Verify the Ethernet speed negotiated at both ends. Check shaping and server limits. |
| Asymmetric throughput | Faster direction above 100 Mbps and more than three times the other | Repeat with the same method on another device. Check AP receive quality and server CPU. |

**Regular spikes** is a narrow timing check. On a complete, connected, single-BSSID local sample with no observed channel change, WalkFi requires at least 35 idle rounds and five replies over 20 ms spanning at least four seconds. It anchors a 524.288 ms grid on the first slow reply's estimated arrival. At least 80% of subsequent slow replies must be within 10 ms of that grid, covering four distinct slots including an odd slot. Probe spacing and scheduling can influence this result. It cannot identify AWDL, AP scanning or a specific device. Compare another client and another primary channel with the same width.

## Understand the AP plan

A BSSID identifies a radio network. One physical device may advertise several. **AP plan** uses your connection and the latest usable observation per BSSID in the last 50 recordings. Older observations may no longer represent current settings. Save an expected channel and width to check what the Mac actually sees.

At 80 MHz on 5 GHz, primaries 36 and 44 both use the 36/40/44/48 block. Primaries 149 and 157 both use 149/153/157/161. A primary change within a block can affect performance while leaving its footprint unchanged. A shared block only indicates possible competition. Test adjacent APs at the same time from separate clients and compare with one active AP.

The overlap check requires a known matching network name, the same band and at least one shared 20 MHz component. Unknown layouts are left blank. Nearby networks on different SSIDs, partially overlapping 2.4 GHz channels and physical separation are outside this check. Use your local regulations and controller for channel availability.

## Why a comparison may be missing

- A run needs a stable interface, BSSID, band, channel and width, two complete transfers, the full idle sample, and at least three probes per target per phase with no local errors. Timeouts remain measurable. A lost identity, address change or interruption can stop a test.
- The reference picker matches BSSID, band, width, target addresses, port, data path, stream count, duration and idle count. The primary channel may differ. It prefers the nearest earlier match. Deltas are selected minus reference. Recheck position when RSSI differs by more than 5 dB or is missing. Legacy runs without addresses can match other legacy runs.
- To evaluate a width change, compare separate recordings or the CSV. A narrower width changes both available capacity and the footprint. Keep primary channel, location and load fixed.
- If iPerf3 fails, check the Mac executable, server address, port, service and local network permission. Only one client should use the server during a run. For SSH, verify that the existing trusted alias works without interactive prompts. If direct preflight fails, the SSH data path may be slower.

## Share a result

Use **Diagnose → Export anonymous report** for a summary. It includes statistics, the final observed channel and width, and suggested checks. It excludes user-entered text and network identifiers. Read it before posting. A raw CSV or `.walk` file may contain network names, identifiers, addresses, event times and locations. Keep the original locally for replay.

## Development

Use [the build and test commands](../README.md#build-and-test) first. To render synthetic screenshots on a Mac with a graphical session, run these from the repository root.

```sh
mkdir -p build/cache
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
  -module-cache-path "$PWD/build/cache" -D TESTING Sources/*.swift Tests/Preview.swift -o build/preview
WALKFI_TEST_LANG=en build/preview build/previews
WALKFI_TEST_LANG=zh build/preview build/previews
```

To check compatibility, replace `Tests/Preview.swift` with `Tests/Compatibility.swift` and the output with `build/compatibility`, then run `build/compatibility`. This optional check reads your local archives and prints dates and counts. Keep its output private. The normal suite uses isolated fixtures.
