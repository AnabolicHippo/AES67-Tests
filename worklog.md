# AES67 Docker Lab - Work Log

## Session: 2026-02-08

### Initial Problem

Running `docker exec aes67-receiver /usr/local/bin/verify_stream.sh` caused the receiver container to crash with exit code 144.

### Investigation

#### Step 1: Check Container Status
```
docker ps -a --filter "name=aes67"
```
Found that `aes67-receiver` had exited (code 144) while `aes67-sender` was still running.

#### Step 2: Examine Container Logs
```
docker logs aes67-receiver --tail 50
```
Key error messages found:
```
[E] mod.rtp-sap | can't connect: Host is down
[E] pw.conf | could not load mandatory module "libpipewire-module-rtp-sap": Host is down
[E] default | failed to create context: Host is down
```

#### Step 3: Understand the Crash Sequence
1. The entrypoint script starts PTP slave and PipeWire
2. PipeWire loads `libpipewire-module-rtp-sap` which tries to join multicast group 224.2.127.254:9875
3. The multicast join fails with `EHOSTDOWN` ("Host is down")
4. Since the module is mandatory, PipeWire crashes
5. The entrypoint uses `wait -n` which exits when any child process dies
6. Container exits with code 144

#### Step 4: Verify Sender is Working
```
docker exec aes67-sender ps aux | grep sap
docker exec aes67-sender timeout 3 tcpdump -i any -c 5 'udp port 9875'
```
Confirmed SAP announcer (Python script) is running and sending packets to 224.2.127.254:9875.

### Root Cause

**Docker bridge networks have limited multicast support.** While basic multicast works (RTP packets on 239.69.0.1:5004 were arriving), PipeWire's socket operations for joining multicast groups fail with `EHOSTDOWN`.

The error occurs in PipeWire's module initialization when it tries to:
1. Create a UDP socket
2. Set socket options for multicast
3. Join the multicast group

This is a known limitation of Docker's default bridge networking.

### Resolution Attempts

#### Attempt 1: Make rtp-sap Module Optional
Modified `receiver/pipewire-aes67.conf`:
```
{
    name = libpipewire-module-rtp-sap
    flags = [ ifexists nofail ]
    args = { ... }
}
```
**Result:** Still crashed. The `nofail` flag wasn't preventing the crash.

#### Attempt 2: Add Manual RTP Source as Fallback
Added `libpipewire-module-rtp-source` with `flags = [ ifexists nofail ]` to directly subscribe to the RTP stream without SAP discovery.

**Result:** Still crashed. Same `EHOSTDOWN` error when trying to join 239.69.0.1 multicast group.

#### Attempt 3: Remove All RTP Modules
Simplified `pipewire-aes67.conf` to only load core modules:
```
context.modules = [
    { name = libpipewire-module-protocol-native }
    { name = libpipewire-module-client-node }
]
```
**Result:** Still crashed!

#### Attempt 4: Discovered conf.d Auto-Loading
Examined logs more carefully and found PipeWire was still loading RTP modules. The config showed:
```
[I] pw.module | ... name:libpipewire-module-rtp-source args:{ source.ip = "239.69.0.1" ...
```

This was coming from `receiver/pipewire-aes67.conf.d/manual-rtp-source.conf` which PipeWire auto-loads from the conf.d directory.

#### Attempt 5: Disable conf.d Config
```
mv receiver/pipewire-aes67.conf.d/manual-rtp-source.conf \
   receiver/pipewire-aes67.conf.d/manual-rtp-source.conf.disabled
```
Rebuilt container.

**Result:** Success! Container now stays running.

### Verification

Tested GStreamer direct capture:
```bash
docker exec aes67-receiver bash -c "timeout 6 gst-launch-1.0 \
  udpsrc address=239.69.0.1 port=5004 auto-multicast=true \
  caps='application/x-rtp,media=audio,clock-rate=48000,encoding-name=L24,channels=2,payload=96' \
  ! rtpL24depay ! audioconvert ! wavenc ! filesink location=/data/test-capture.wav"
```

**Result:** Successfully captured 1.12 MB of audio (48kHz, 16-bit, stereo).

### Final State

| Component | Status | Notes |
|-----------|--------|-------|
| aes67-sender | Running | PTP master + GStreamer RTP + SAP announcer |
| aes67-receiver | Running | PTP slave + minimal PipeWire (no RTP modules) |
| RTP multicast (239.69.0.1:5004) | Working | Verified via tcpdump and GStreamer |
| SAP multicast (224.2.127.254:9875) | Partial | Sender transmits, receiver sees packets via tcpdump |
| PipeWire RTP receive | Not working | Docker multicast socket limitation |
| GStreamer RTP receive | Working | Can capture audio to file |
| PTP sync | Working | High jitter expected with software timestamping |

### Files Modified

1. `receiver/pipewire-aes67.conf` - Removed RTP modules, simplified to core modules only
2. `receiver/pipewire-aes67.conf.d/manual-rtp-source.conf` - Renamed to `.disabled`

### Lessons Learned

1. **Docker bridge networks have multicast limitations** - While packets may be visible via tcpdump, socket operations to join multicast groups can fail
2. **PipeWire's `nofail` flag may not prevent all crashes** - Module init failures can still cause context creation to fail
3. **Check conf.d directories** - PipeWire auto-loads config fragments from conf.d directories
4. **GStreamer's udpsrc works differently** - It can receive multicast even when PipeWire's modules cannot
5. **Exit code 144 = signal 16 (128 + 16)** - Or could indicate a specific application error

---

## Session: 2026-02-08 (Part 2) - Host Networking Solution

### Objective

Enable PipeWire RTP receive functionality using `network_mode: host`.

### Changes Made

#### 1. Updated docker-compose.yml for Host Networking

Changed both services from bridge network to host network:
```yaml
services:
  sender:
    network_mode: host
    # Removed: networks, ipv4_address

  receiver:
    network_mode: host
    environment:
      - PTP_MASTER_IP=127.0.0.1  # Updated for host networking
```

#### 2. Restored PipeWire RTP Configuration

Re-enabled the rtp-sap module in `pipewire-aes67.conf`.

### Issues Encountered

#### Issue 1: "Host is down" Error Persisted Initially

Even with host networking, the initial error remained. Investigation revealed:

**Root Cause:** The rtp-sap module was trying to connect to `pipewire-0` socket, but our daemon was named `pipewire-aes67` (via `core.name` setting).

**Solution:** Set `PIPEWIRE_REMOTE=pipewire-0` environment variable and changed `core.name = pipewire-0` in the config.

#### Issue 2: "No adapter factory found"

After fixing the socket name, a new error appeared:
```
[E] pw.stream | no adapter factory found
[E] pw.stream | can't make node: No such file or directory
```

**Root Cause:** Missing SPA libraries and adapter module.

**Solution:** Added to `pipewire-aes67.conf`:
```
context.spa-libs = {
    audio.convert.* = audioconvert/libspa-audioconvert
    support.*       = support/libspa-support
    api.alsa.*      = alsa/libspa-alsa
    api.v4l2.*      = v4l2/libspa-v4l2
    api.libcamera.* = libcamera/libspa-libcamera
    api.bluez5.*    = bluez5/libspa-bluez5
    api.vulkan.*    = vulkan/libspa-vulkan
    api.jack.*      = jack/libspa-jack
    adapter         = adapter/libspa-adapter
}

context.modules = [
    { name = libpipewire-module-protocol-native }
    { name = libpipewire-module-client-node }
    { name = libpipewire-module-adapter }  # Added
    { name = libpipewire-module-rtp-sap ... }
]
```

#### Issue 3: MSYS Path Translation

Commands run through Git Bash were mangling Linux paths:
```
unable to open lockfile 'C:/Program Files/Git/run/user/0/pipewire-aes67.lock'
```

**Solution:** Use `MSYS_NO_PATHCONV=1` prefix or run commands inside the container with `bash -c`.

### Final Configuration

#### receiver/entrypoint.sh
Added environment variable:
```bash
export PIPEWIRE_REMOTE=pipewire-0
```

#### receiver/pipewire-aes67.conf
Key settings:
```
context.properties = {
    core.daemon = true
    core.name   = pipewire-0  # Must match PIPEWIRE_REMOTE
    ...
}

context.modules = [
    { name = libpipewire-module-protocol-native }
    { name = libpipewire-module-client-node }
    { name = libpipewire-module-adapter }
    { name = libpipewire-module-rtp-sap ... }
]
```

### Verification

Container logs show successful RTP source creation:
```
[I] mod.rtp-sap | loading new RTP source
[I] pw.module | name:libpipewire-module-rtp-source args:{"source.ip" = "239.69.0.1", ...}
[I] spa.audioconvert | ... channel mixing configured
[I] pw.node | (AES67-GStreamer-TestTone-0) creating -> suspended
[I] mod.rtp-source | Successfully loaded module-rtp-source
```

### Final State

| Component | Status | Notes |
|-----------|--------|-------|
| aes67-sender | Running | PTP master + GStreamer RTP + SAP announcer |
| aes67-receiver | Running | PTP slave + PipeWire with RTP-SAP |
| RTP multicast | Working | 239.69.0.1:5004 |
| SAP discovery | Working | PipeWire auto-discovers streams |
| PipeWire RTP receive | **Working** | Node created: AES67-GStreamer-TestTone-0 |
| PTP sync | Working | Software timestamping |

### Key Lessons

1. **Host networking on Docker Desktop (Windows/macOS)** connects to the Docker VM's network, not the actual host - but it still provides better multicast support than bridge networks

2. **PipeWire socket naming is critical** - The `core.name` config and `PIPEWIRE_REMOTE` environment variable must match for modules to connect

3. **The adapter module is required** for RTP source nodes to be created - it provides the audio format conversion factory

4. **MSYS/Git Bash path translation** can break Docker commands - use `MSYS_NO_PATHCONV=1` or wrap commands in `bash -c`

### Files Modified

1. `docker-compose.yml` - Changed to `network_mode: host`
2. `receiver/pipewire-aes67.conf` - Added adapter module, SPA libs, fixed core.name
3. `receiver/entrypoint.sh` - Added `PIPEWIRE_REMOTE=pipewire-0` export

---

## Session: 2026-02-08 (Part 3) - Windows Audio Streaming

### Objective

Stream live Windows system audio through the AES67 pipeline and record it on the receiver.

### Architecture

```
Windows Audio (Stereo Mix)
    ↓ [FFmpeg capture to WAV]
audio-input/my-music.wav
    ↓ [Docker volume mount]
Sender Container (GStreamer)
    ↓ [RTP L24 encoding]
AES67 Multicast (239.69.0.1:5004)
    ↓ [SAP discovery + PipeWire/GStreamer]
Receiver Container
    ↓ [GStreamer recording]
/data/aes67-music-recording.wav
    ↓ [docker cp]
Windows filesystem
```

### Setup Steps

#### 1. Install FFmpeg on Windows

```powershell
winget install ffmpeg
```

#### 2. Enable Windows Stereo Mix

1. Right-click speaker icon in system tray → Sounds
2. Go to "Recording" tab
3. Right-click empty area → "Show Disabled Devices"
4. Right-click "Stereo Mix" → Enable

#### 3. Add Shared Volume for Audio Input

Updated `docker-compose.yml`:
```yaml
sender:
  volumes:
    - ./audio-input:/audio-input
```

#### 4. Create File Playback Script

Created `sender/play_file.sh`:
```bash
#!/bin/bash
AUDIO_FILE="${1:-/audio-input/test-audio.wav}"
IFACE=$(ip -o -4 route show to default | awk '{print $5}' | head -1)

gst-launch-1.0 -v \
    filesrc location="$AUDIO_FILE" \
    ! wavparse ! audioconvert ! audioresample \
    ! audio/x-raw,format=S24BE,rate=48000,channels=2,layout=interleaved \
    ! rtpL24pay pt=96 min-ptime=1000000 max-ptime=1000000 \
    ! udpsink host=239.69.0.1 port=5004 auto-multicast=true ttl=32 sync=true
```

### Issues Encountered

#### Issue 1: FFmpeg Can't Find Audio Devices via Git Bash

Running FFmpeg through Git Bash/MSYS couldn't enumerate DirectShow devices:
```
[dshow @ ...] Could not enumerate audio only devices (or none found).
```

**Solution:** Run FFmpeg via PowerShell instead, which has proper Windows integration.

#### Issue 2: Device Name Discovery

The Stereo Mix device had a full name that needed to be discovered:
```
"Stereo Mix (Realtek(R) Audio)"
```

**Solution:** Created PowerShell script to list devices and use exact name.

#### Issue 3: Network Isolation Between Windows and Docker

Multicast from Windows to Docker Desktop doesn't work due to VM network isolation.

**Solution:** File-based approach:
1. Capture audio to WAV file on Windows
2. Mount file into sender container via Docker volume
3. Play file through GStreamer in container

### Final Scripts

#### scripts/capture-realtek.ps1
```powershell
$ffmpeg = "C:\Users\...\ffmpeg.exe"
$outputFile = "D:\Work Tests\AES67 Tests\audio-input\my-music.wav"

& $ffmpeg -y -f dshow -i "audio=Stereo Mix (Realtek(R) Audio)" `
    -t 20 -ar 48000 -ac 2 -c:a pcm_s16le $outputFile
```

### Verification Results

#### Windows Audio Capture
```
Input: Stereo Mix (Realtek(R) Audio)
Duration: 20 seconds
Output: 3.66 MB WAV file (48kHz, stereo, 16-bit)
```

#### AES67 Stream Recording
```
Receiver captured: 6.83 MB
Format: 48kHz, stereo, 16-bit PCM
File: aes67-music-recording.wav
```

### Final State

| Step | Status | Details |
|------|--------|---------|
| Windows audio capture | ✓ | Via Stereo Mix + FFmpeg |
| File mount to sender | ✓ | Docker volume at /audio-input |
| AES67 RTP streaming | ✓ | 239.69.0.1:5004, L24 encoding |
| PipeWire SAP discovery | ✓ | Auto-detected stream |
| Receiver recording | ✓ | GStreamer to WAV |
| Copy to Windows | ✓ | docker cp to local filesystem |

### Files Created

1. `audio-input/` - Directory for Windows audio files
2. `sender/play_file.sh` - GStreamer file-to-AES67 script
3. `scripts/capture-realtek.ps1` - Windows audio capture script
4. `scripts/capture-now.ps1` - Auto-detect audio device script
5. `aes67-music-recording.wav` - Final recorded output

### Usage Instructions

**To stream Windows audio through AES67:**

1. Capture audio (while music is playing):
   ```powershell
   powershell -ExecutionPolicy Bypass -File "D:\Work Tests\AES67 Tests\scripts\capture-realtek.ps1"
   ```

2. Stream through AES67:
   ```bash
   docker exec aes67-sender /audio-input/play_file.sh /audio-input/my-music.wav
   ```

3. Record on receiver:
   ```bash
   docker exec aes67-receiver bash -c "timeout 20 gst-launch-1.0 \
       udpsrc address=239.69.0.1 port=5004 auto-multicast=true \
       caps='application/x-rtp,media=audio,clock-rate=48000,encoding-name=L24,channels=2,payload=96' \
       ! rtpL24depay ! audioconvert ! wavenc ! filesink location=/data/recording.wav"
   ```

4. Copy recording to Windows:
   ```bash
   docker cp aes67-receiver:/data/recording.wav ./my-recording.wav
   ```

### Key Lessons

1. **Windows audio capture requires native Windows tools** - Git Bash/MSYS can't access DirectShow devices properly; use PowerShell instead

2. **Docker Desktop network isolation** - Windows cannot send multicast directly to Docker containers; file-based transfer is a reliable workaround

3. **Stereo Mix device naming** - The full device name includes the audio chipset (e.g., "Realtek(R) Audio") and must be used exactly

4. **End-to-end pipeline verified** - Successfully demonstrated Windows → AES67 → Recording workflow

---

## Session: 2026-02-08 (Part 4) - Fix External Audio Mode + Dashboard Listen Button

### Objectives

1. Fix `AUDIO_SOURCE=external` mode so Windows system audio reaches the sender container
2. Add a "Listen Now" button to the dashboard so you can hear the stream in the browser

### Problem Analysis: External Audio Not Working

With `AUDIO_SOURCE=external`, the sender starts a GStreamer pipeline listening on UDP port 15004 for raw PCM audio from the Windows host. The PowerShell script (`scripts/stream_windows_audio.ps1`) captures system audio via FFmpeg and sends it to `127.0.0.1:15004`.

**Root cause:** Both sender and receiver used `network_mode: host`, which on Docker Desktop for Windows means they run inside the Docker Desktop Linux VM — NOT on the Windows host's network. UDP packets sent to Windows `127.0.0.1:15004` never reach the container's `udpsrc` listening on the VM's port 15004. Docker Desktop does not reliably forward UDP with host networking.

### Solution: Bridge Networking

Replaced `network_mode: host` with a custom Docker bridge network (`aes67-net`). Bridge networking gives us proper port forwarding via Docker Desktop, while multicast between containers on the same bridge still works.

### Changes Made

#### 1. docker-compose.yml — Network architecture overhaul

- Removed `network_mode: host` from sender and receiver
- Created custom bridge network `aes67-net`
- Added all 3 containers (sender, receiver, dashboard) to `aes67-net`
- Added `ports: "15004:15004/udp"` to sender — Docker Desktop properly forwards this with bridge networking
- Changed receiver's `PTP_MASTER_IP` from `127.0.0.1` to `sender` (Docker DNS resolves service names on custom networks)
- Added `AUDIO_STREAM_HOST=receiver` and `AUDIO_STREAM_PORT=8081` env vars to dashboard for audio proxy

#### 2. receiver/entrypoint.sh — Audio stream server

Added a GStreamer pipeline that transcodes the RTP multicast stream to Ogg/Vorbis and serves it via `tcpserversink` on port 8081:

```bash
gst-launch-1.0 \
    udpsrc address=$MULTICAST_ADDR port=$RTP_PORT auto-multicast=true \
        caps="application/x-rtp,..." \
    ! rtpL24depay ! audioconvert ! vorbisenc quality=0.3 \
    ! oggmux ! tcpserversink host=0.0.0.0 port=8081
```

- Process is `disown`ed so a failure won't crash the receiver (non-critical feature)
- Added `$AUDIO_PID` to cleanup function
- Added audio stream port to status output

#### 3. receiver/monitor/dashboard_server.py — Audio proxy endpoint

Added `/audio` route that proxies the receiver's TCP audio stream as HTTP:

- Connects to `receiver:8081` via TCP socket (Docker DNS on bridge network)
- Sends HTTP response with `Content-Type: audio/ogg`
- Forwards raw Ogg/Vorbis bytes to the browser
- Returns 502 if the audio stream server is unavailable

#### 4. receiver/monitor/dashboard.html — Listen button UI

- Added styled "Listen" / "Stop" toggle button between the meters and info panel
- Uses HTML5 `<audio>` element pointing to `/audio`
- Button turns green when active, shows play/stop icons
- Matches existing dark theme styling

### How It Works Now

```
Windows (PowerShell + FFmpeg)
    ↓ UDP raw PCM to 127.0.0.1:15004
Docker Desktop port forwarding (bridge network)
    ↓
Sender container (udpsrc:15004 → audioconvert → rtpL24pay → udpsink multicast)
    ↓ RTP L24 multicast on 239.69.0.1:5004
Receiver container
    ├── PipeWire (SAP discovery → RTP receive)
    ├── Monitor (GStreamer level → state.json)
    └── Audio stream server (RTP → Vorbis → Ogg → tcpserversink:8081)
            ↓ TCP
Dashboard container (proxy /audio → receiver:8081)
    ↓ HTTP audio/ogg
Browser <audio> element (Listen button)
```

### Testing Instructions

1. Rebuild and restart:
   ```
   docker compose up --build
   ```

2. Run the PowerShell script on Windows to stream system audio:
   ```powershell
   powershell -ExecutionPolicy Bypass -File ".\scripts\stream_windows_audio.ps1"
   ```

3. Open `http://localhost:8080` — dashboard should show audio levels
4. Click **Listen** to hear the stream in the browser

### Key Lessons

1. **`network_mode: host` on Docker Desktop for Windows** runs in the Linux VM, not on the Windows host network — UDP port forwarding does not work
2. **Custom bridge networks** with explicit `ports:` mappings are the reliable way to get traffic from Windows into Docker Desktop containers
3. **Multicast works on Docker bridge networks** between containers on the same custom network — no need for host networking
4. **`tcpserversink`** in GStreamer handles stream headers automatically, resending them to new TCP clients so Ogg/Vorbis streaming works correctly
5. **`disown`** in bash removes a process from the job table so `wait -n` won't trigger if it exits — useful for non-critical background services

---

## Session: 2026-02-08 (Part 5) - Fix Dashboard & Audio Stream Pipeline

### Problem

After Part 4's changes, two issues remained:

1. **Dashboard completely unresponsive** — Browsing to `http://localhost:8080` hung indefinitely. API, SSE, HTML, and audio endpoints all timed out despite the TCP connection succeeding.
2. **Audio stream pipeline warning** — GStreamer's `tcpserversink` emitted: `WARNING: Pipeline construction is invalid, please add queues. Not enough buffering available for the processing deadline of 0:00:00.020000000`
3. **Monitor state file race condition** — `[Errno 2] No such file or directory: '/monitor-data/state.json.tmp' -> '/monitor-data/state.json'`

### Root Causes & Fixes

#### Fix 1: Dashboard server was single-threaded (CRITICAL)

**Root cause:** `dashboard_server.py` used Python's `HTTPServer`, which is single-threaded. `server.daemon_threads = True` has no effect without `ThreadingMixIn` — it's an attribute only used by the threading mixin. Since the SSE endpoint (`/events`) and audio proxy (`/audio`) both block indefinitely, any connected client would prevent ALL other requests from being served.

Even with no browser connected, the server appeared to hang under Docker Desktop's port forwarding. After switching to threaded mode, all endpoints responded immediately.

**Fix:** Replaced `HTTPServer` with a `ThreadingHTTPServer` using `ThreadingMixIn`:

```python
from socketserver import ThreadingMixIn

class ThreadingHTTPServer(ThreadingMixIn, HTTPServer):
    daemon_threads = True

server = ThreadingHTTPServer(('0.0.0.0', MONITOR_PORT), DashboardHandler)
```

#### Fix 2: GStreamer audio stream pipeline needed queue elements

**Root cause:** The `tcpserversink` is a network sink that may block when clients are slow or connecting. Without `queue` elements to decouple the live RTP source from the encoding and network sink stages, the pipeline couldn't buffer enough to meet the processing deadline.

**Fix:** Added `rtpjitterbuffer`, `audioresample`, and two `queue` elements to the pipeline in `receiver/entrypoint.sh`:

```bash
gst-launch-1.0 \
    udpsrc address=${MULTICAST_ADDR} port=${RTP_PORT} auto-multicast=true \
        caps="application/x-rtp,..." \
    ! rtpjitterbuffer latency=100 \
    ! rtpL24depay \
    ! audioconvert \
    ! audioresample \
    ! queue max-size-buffers=0 max-size-time=3000000000 max-size-bytes=0 \
    ! vorbisenc quality=0.3 \
    ! oggmux \
    ! queue max-size-buffers=0 max-size-time=3000000000 max-size-bytes=0 \
    ! tcpserversink host=0.0.0.0 port=${AUDIO_STREAM_PORT} \
        recover-policy=keyframe sync-method=latest-keyframe
```

- `rtpjitterbuffer latency=100` — smooths out network jitter before decoding
- Two `queue` elements with 3s time buffers — decouple source→encoder and encoder→network sink
- `recover-policy=keyframe sync-method=latest-keyframe` — new browser clients receive Ogg stream headers and start from the latest data

#### Fix 3: Monitor state file write race condition

**Root cause:** Two threads (`on_level_message` callback and `check_no_signal` timer) both called `write_state()` concurrently. Both wrote to the same temp file path (`state.json.tmp`), so one thread's `os.replace()` could run after the other had already moved the file.

**Fix:** Added a `file_write_lock` in `receiver/monitor/monitor.py` to serialize file operations:

```python
file_write_lock = threading.Lock()

def write_state():
    try:
        with state_lock:
            data = json.dumps(state)
        with file_write_lock:
            tmp = STATE_FILE + '.tmp'
            with open(tmp, 'w') as f:
                f.write(data)
            os.replace(tmp, STATE_FILE)
    except Exception as e:
        print(f"[MONITOR] Error writing state: {e}", flush=True)
```

#### Fix 4: Receiver Dockerfile updates

- Added `gstreamer1.0-plugins-bad` for additional codec/element support
- Pre-created `/monitor-data` directory at build time
- Updated `EXPOSE` to include port `8081/tcp` for the audio stream server

### Verification

After rebuilding, all endpoints work concurrently:

| Endpoint | Response | Details |
|----------|----------|---------|
| `GET /` | 200 | Dashboard HTML loads |
| `GET /api/state` | 200 | `{"status": "RECEIVING", "rms_left": -4.9, ...}` |
| `GET /events` | 200 | SSE stream at ~7Hz with level data |
| `GET /audio` | 200 | Ogg/Vorbis audio stream, `Content-Type: audio/ogg` |

Cross-container audio proxy verified: dashboard connects to `receiver:8081`, receives valid Ogg data (starts with `OggS` magic bytes), and forwards to browser.

### Files Modified

1. `receiver/monitor/dashboard_server.py` — `ThreadingHTTPServer` replacing `HTTPServer`
2. `receiver/entrypoint.sh` — Added `rtpjitterbuffer`, `queue` elements, `recover-policy`/`sync-method` to audio stream pipeline
3. `receiver/monitor/monitor.py` — Added `file_write_lock` for thread-safe state file writes
4. `receiver/Dockerfile` — Added `gstreamer1.0-plugins-bad`, pre-created `/monitor-data`, exposed port 8081

### Key Lessons

1. **Python's `HTTPServer` is single-threaded** — `daemon_threads = True` does nothing without `ThreadingMixIn`. Any blocking handler (SSE, streaming proxy) will freeze the entire server. Always use `ThreadingHTTPServer` when serving long-lived connections.
2. **GStreamer `tcpserversink` requires queue elements** — Live sources connected directly to network sinks without buffering will produce "please add queues" warnings and fail to stream properly.
3. **`os.replace()` race conditions** — When multiple threads write to the same temp file before calling `os.replace()`, the second thread's replace will fail because the first already moved the file. Use a lock around the entire write+replace operation.
4. **`recover-policy=keyframe sync-method=latest-keyframe`** — Essential for Ogg/Vorbis streaming so that newly connecting clients receive the stream headers needed to begin decoding.
