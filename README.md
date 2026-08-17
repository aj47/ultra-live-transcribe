# Ultra Live Transcribe

Ultra Live Transcribe is a native macOS broadcast-caption console. It captures
one explicitly selected Core Audio input and runs English speech recognition
locally with FluidAudio 0.15.5 and Parakeet Realtime EOU 120M. Replaceable
partial words appear in the app and its OBS overlay as Parakeet decodes them;
end-of-utterance results become rolling transcript history.

There is no account, API key, cloud service, audio recording, Python runtime,
Electron shell, database, or frontend toolchain. SwiftUI, AVAudioEngine, Core
Audio, Core ML, and Network.framework are native; FluidAudio is the only
third-party package. Core ML is configured for CPU plus Apple Neural Engine so
OBS keeps the GPU available.

## Requirements

- Apple Silicon Mac running macOS 14.0 or newer
- Xcode and its Swift 6.2 command-line toolchain
- Internet access the first time a latency variant is prepared

## Build and run

From this directory:

```bash
make app          # release build + ad-hoc-signed .app
make run          # build, sign, and open the app
make test         # hardware-free automated tests
```

The bundle is created at `.build/app/Ultra Live Transcribe.app`. Use this
bundle for real capture so macOS attaches microphone permission to the stable
bundle identifier `com.techfren.ultralivetranscribe`.

For a complete UI and overlay smoke test that requires neither microphone
permission nor a model download:

```bash
make run ARGS=--demo
```

Equivalent direct commands are:

```bash
swift test --no-parallel
swift build -c release --product UltraLiveTranscribe
./scripts/build-app.sh
./scripts/run.sh --demo
./scripts/install.sh       # optional: install in /Applications
```

## Live use

1. Select a microphone or virtual Core Audio input. Selection is persisted by
   stable device UID. If it disappears, the app stops and asks you to reconnect
   or explicitly select another device; it never silently changes inputs.
2. Leave **Balanced · 320 ms** selected initially.
3. Press **Start** and approve microphone access if macOS asks.
4. Speak. Normal text is finalized; the subdued accent span is the current,
   replaceable hypothesis.
5. Press **Stop** to flush the live utterance. **Clear** also resets the active
   decoder phrase, while **Copy** copies the bounded transcript.

On first use FluidAudio lists, downloads, compiles, and caches only the selected
Core ML latency variant. Progress is shown in the app. FluidAudio's download can
temporarily use roughly 430 MB because it includes redundant source packages;
after a successful load, the app removes those re-downloadable copies and keeps
roughly 215 MB of compiled models. A warm restart reuses the cache, and only one
variant is loaded at a time.

Parakeet Realtime EOU is English-only. It does not natively guarantee
capitalization or punctuation, so the app preserves its output. “Word-by-word”
means each newly decoded partial is published promptly; an individual word is
not guaranteed at a fixed cadence or stable until the utterance is finalized.

## Co-host agent and Exa search

The optional co-host runs Pi through the `cheapseek` model combo via local
9Router. Keeping the combo selected lets 9Router use its configured routing;
cache hits therefore depend on the backend selected for each turn. Pi receives
the co-host instructions as a stable system prompt and requests long cache
retention; the changing transcript is sent as the user payload. The app bundles a
search-only Pi extension that exposes `web_search_exa` through the configured Exa
MCP server when current or unfamiliar facts materially improve a topic
suggestion. Pi shell, file, and other built-in tools remain disabled.

The co-host interval controls both analysis cadence and automatic Twitch question
posting, from 10 seconds up to 10 minutes. A queued question replaces an older
queued question while that interval is active.

### Screen vision

**Screen Vision** (on by default, toggleable in co-host settings) attaches a
still of the main display to every analysis, so the co-host can react to what
the audience is actually looking at instead of the transcript alone. The app's
own windows are excluded from the capture, and the still is downscaled to 1024
pixels on its longest edge and JPEG encoded to keep each turn cheap. Because a
fresh screenshot arrives every interval, the co-host resets Pi's conversation
each vision turn and carries continuity through the previous topic and question
in the prompt; otherwise old screenshots would fill the context window.

Vision needs the Screen Recording permission, which macOS requests on the first
capture. If it is denied or capture otherwise fails, the analysis silently falls
back to transcript-only rather than skipping a turn.

Pi drops images before sending whenever its model catalog marks the selected
model text-only. `cheapseek` is a 9Router combo that reports no capabilities, so
its entry in `~/.pi/agent/models.json` must read `"input": ["text", "image"]` —
9Router then routes any request carrying an image to a vision-capable member of
the combo.

By default the extension reads the Exa URL and credential from
`~/.agents/mcp.json`; `EXA_MCP_URL` can override the URL, and
`EXA_MCP_CONFIG` can point to another config file. Keep that configuration out
of source control. Each analysis may make at most one search, capped at five
results and 8 KiB of returned context.

## OBS browser overlay

Keep the app running, then add an OBS **Browser Source** with:

- URL: `http://127.0.0.1:7357/overlay`
- Width: `1920`
- Height: `240`
- FPS: `15`
- **Shutdown source when not visible**: enabled
- Page permissions / access: **No access to OBS**

The page defaults to a transparent background, two centered white lines, and a
dark outline. **Style** in the app adjusts line count, font size, alignment, and
background opacity live. It contains no external fonts, animation, or remote
assets, and inserts captions with `textContent`.

The loopback-only server accepts GET requests at:

- `GET /overlay` — embedded HTML/CSS/JavaScript page
- `GET /events` — reconnecting Server-Sent Events stream
- `GET /healthz` — bounded diagnostic snapshot

SSE snapshots have exactly
`{revision,state,committed,partial,style}`. The server sends the current state on
connect, coalesces changes to at most 10 Hz, heartbeats every 15 seconds, caps
clients at eight, and retains only the latest pending state for a slow client.
Requests are limited to 8 KiB, responses disable caching, and the server binds
only to `127.0.0.1` with no CORS access.

See the official [OBS Browser Source guide](https://obsproject.com/kb/browser-source).

## Caption OBS audio with BlackHole

Microphone input needs no special routing: select the same microphone directly
in this app. To caption audio OBS is monitoring, use the existing BlackHole
route:

1. In **OBS → Settings → Audio → Advanced**, set **Monitoring Device** to
   **BlackHole 2ch**.
2. Set each desired OBS source to **Monitor and Output**.
3. Select **BlackHole 2ch** as this app's input.
4. Do **not** add BlackHole back into OBS as an input; that can duplicate audio
   or create feedback.
5. If monitored audio must also reach headphones or speakers, select the
   existing Multi-Output Device that includes BlackHole and that output.

See the [BlackHole routing guide](https://existential.audio/blackhole/support/).

## Latency and resource tuning

| Profile | Dispatch size | Tradeoff |
| --- | ---: | --- |
| Low latency | 160 ms | Earliest partials; highest dispatch/energy cost and lower measured accuracy |
| Balanced | 320 ms | Default; best starting balance for an M1 Pro livestream |
| Eco | 1280 ms | Lowest dispatch frequency; updates arrive about 1.28 seconds apart |

Start at 320 ms. Choose Eco if OBS encoding, denoising, or filters need more
headroom. Choose 160 ms only when caption immediacy matters more than energy and
accuracy. FluidAudio publishes comparative [streaming ASR benchmarks](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/Benchmarks.md#streaming-asr-parakeet-eou).

Memory remains bounded for an indefinite stream:

- the capture-to-worker stream retains only the newest 12 audio buffers;
- a sequence gap resets the unstable phrase and reports dropped buffers rather
  than building latency;
- an active utterance is forcibly finalized at 30 seconds;
- partial text is capped at 4 KiB;
- finalized history is capped at the newest 512 segments or 64 KiB UTF-8;
- the native transcript view renders only a 2,000-character tail and the overlay receives
  only its newest caption words.

Audio conversion and Parakeet inference run away from `MainActor`; the realtime
tap only copies the input buffer, samples its level, and yields it to the
bounded stream. The interface performs no decorative animation or continuous
redraw.

## Troubleshooting

**Saved input is disconnected:** reconnect it, stop transcription if needed,
and press Refresh. To change devices, make an explicit selection from the menu.

**Microphone access is denied:** enable Ultra Live Transcribe in **System
Settings → Privacy & Security → Microphone**, quit, and reopen the signed app.

**The co-host ignores the screen:** enable Ultra Live Transcribe in **System
Settings → Privacy & Security → Screen Recording**, then quit and reopen it.
`/tmp/ultra-cohost.log` records `screenshot captured` or `screenshot failed` for
each analysis. If capture succeeds but replies stay screen-blind, check that the
selected model advertises image input in `~/.pi/agent/models.json`.

**Input is silent:** verify the selected input's level. For BlackHole, confirm
OBS Monitoring Device and **Monitor and Output** are both configured. The app
shows a warning after sustained silence.

**Device is busy or format is unsupported:** close other exclusive audio tools,
verify the device is online, then Stop and Start. Inputs must expose one or two
channels with a valid sample rate.

**Model preparation fails:** confirm network access for first use and available
disk space, then retry. Later starts use FluidAudio's on-disk cache.

**Overlay cannot start or is blank:** only one process can own port 7357. Quit
any older app instance, relaunch, reload the Browser Source, and check:

```bash
curl http://127.0.0.1:7357/healthz
curl -N http://127.0.0.1:7357/events
```

## Privacy and licensing

Audio is processed in bounded memory and is never written to disk. Transcript
text leaves the process only through the local OBS endpoint or an explicit Copy
action. The project is MIT licensed; FluidAudio 0.15.5 is Apache-2.0 and model
assets use their upstream license. See `THIRD_PARTY_NOTICES.md`.
