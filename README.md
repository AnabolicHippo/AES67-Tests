# AES67 Docker Test Lab

A self-contained Docker environment for testing AES67 audio-over-IP streams with a **GStreamer sender**, **PipeWire receiver**, and **web dashboard** for real-time monitoring and listening.

## Architecture

```
┌────────────────────────────────────────────────────────────────────────┐
│                    Docker Bridge Network: aes67-net                     │
│                                                                        │
│  ┌──────────────────────┐       ┌──────────────────────────────────┐  │
│  │   aes67-sender       │       │   aes67-receiver                  │  │
│  │                      │       │                                   │  │
│  │  ┌────────────────┐  │  PTP  │  ┌─────────────────────────────┐ │  │
│  │  │ ptp4l (master)  │──┼──────┼──│ ptp4l (slave)                │ │  │
│  │  └────────────────┘  │       │  └─────────────────────────────┘ │  │
│  │                      │       │                                   │  │
│  │  ┌────────────────┐  │  SAP  │  ┌─────────────────────────────┐ │  │
│  │  │ SAP Announcer   │──┼──────┼──│ PipeWire rtp-sap             │ │  │
│  │  │ (Python)        │  │       │  │ (auto-discovery)             │ │  │
│  │  └────────────────┘  │       │  └─────────────────────────────┘ │  │
│  │                      │       │                                   │  │
│  │  ┌────────────────┐  │  RTP  │  ┌─────────────────────────────┐ │  │
│  │  │ GStreamer       │──┼──────┼──│ Monitor (levels → JSON)      │ │  │
│  │  │ Audio source:   │  │ L24  │  │ Audio stream (Ogg/Vorbis     │ │  │
│  │  │  tone/external/ │  │48kHz │  │   → tcpserversink:8081)      │ │  │
│  │  │  file           │  │ 2ch  │  └──────────────┬──────────────┘ │  │
│  │  └────────────────┘  │       │                  │ TCP            │  │
│  │         ▲             │       └──────────────────┼───────────────┘  │
│  │         │ UDP:15004   │                          │                  │
│  │  (external audio in)  │  ┌───────────────────────┴───────────────┐ │
│  │                      │  │   aes67-dashboard (:8080)              │ │
│  └──────────────────────┘  │                                        │ │
│                            │  SSE events (/events)                  │ │
│                            │  Audio proxy (/audio → receiver:8081)  │ │
│                            │  Dashboard UI (/)                      │ │
│                            └────────────────────────────────────────┘ │
│                                         │                              │
│  Multicast Groups:                      │ :8080                        │
│    239.69.0.1:5004  – RTP audio         │                              │
│    224.2.127.254:9875 – SAP             │                              │
│    224.0.1.129:319/320 – PTP            │                              │
└─────────────────────────────────────────┼──────────────────────────────┘
                                          │
                            ┌─────────────┴────────────┐
                            │  Windows Host             │
                            │                           │
                            │  Browser → localhost:8080 │
                            │  FFmpeg  → UDP :15004     │
                            └───────────────────────────┘
```

## Containers

| Container | Purpose | Exposed Ports |
|-----------|---------|---------------|
| **aes67-sender** | PTP master + SAP announcer + GStreamer audio source | `15004/udp` (external audio input) |
| **aes67-receiver** | PTP slave + PipeWire + audio level monitor + Ogg stream server | (internal only) |
| **aes67-dashboard** | Web UI with level meters, SSE events, audio listen proxy | `8080/tcp` (dashboard) |

## AES67 Protocol Stack

| Layer | Protocol | Implementation |
|-------|----------|----------------|
| **Clock Sync** | PTPv2 (IEEE 1588-2008) | `linuxptp` (software timestamping) |
| **Audio Transport** | RTP with L24 PCM | GStreamer `rtpL24pay` → PipeWire `rtp-source` |
| **Discovery** | SAP/SDP (RFC 2974/4566) | Python SAP announcer → PipeWire `rtp-sap` |

## Stream Parameters

| Parameter | Value |
|-----------|-------|
| Format | L24 (24-bit PCM, big-endian) |
| Sample Rate | 48,000 Hz |
| Channels | 2 (stereo) |
| Packet Time | 1 ms (48 samples/packet) |
| RTP Payload | 96 (dynamic) |
| Multicast | 239.69.0.1:5004 |
| PTP Domain | 0 |

## Prerequisites

- Docker Desktop (Windows/macOS) or Docker Engine 20.10+ (Linux)
- Docker Compose v2
- ~500 MB disk space for images
- For external audio streaming from Windows: FFmpeg and Stereo Mix enabled

## Quick Start

```bash
# 1. Build the images
docker compose build

# 2. Start the environment
docker compose up -d

# 3. Open the dashboard in your browser
#    http://localhost:8080

# 4. Shut down
docker compose down
```

The dashboard shows real-time audio levels, stream status, and a **Listen** button to hear the audio in your browser.

## Audio Source Modes

The sender supports three audio sources, configured via the `AUDIO_SOURCE` environment variable in `docker-compose.yml`:

### `tone` (default for testing)

Generates a 1 kHz sine wave test tone. No external setup required.

```yaml
- AUDIO_SOURCE=tone
```

### `external` (live Windows audio)

Receives raw PCM audio from the Windows host over UDP. Use this to stream live system audio (music, video, etc.) through the AES67 pipeline.

```yaml
- AUDIO_SOURCE=external
```

**Setup:**

1. Enable "Stereo Mix" in Windows Sound settings (Recording tab → right-click → Show Disabled Devices → Enable Stereo Mix)
2. Install FFmpeg (`winget install Gyan.FFmpeg`)
3. Start the Docker stack, then run:

```powershell
powershell -ExecutionPolicy Bypass -File ".\scripts\stream_windows_audio.ps1"
```

This captures system audio via FFmpeg and sends raw PCM to the sender container on UDP port 15004.

### `file` (WAV file playback)

Plays a WAV file mounted into the sender container.

```yaml
- AUDIO_SOURCE=file
- AUDIO_FILE=/audio-input/test-audio.wav
```

Place WAV files in the `audio-input/` directory (mounted as a Docker volume).

## Dashboard

The web dashboard at `http://localhost:8080` provides:

- **Status indicator** — RECEIVING (green), SILENCE (yellow), NO SIGNAL (red)
- **Level meters** — Real-time RMS and peak levels for left and right channels (dBFS)
- **Listen button** — Stream audio directly in the browser via Ogg/Vorbis
- **Stream info** — Multicast address, format, sample rate, packet count, uptime

The dashboard uses Server-Sent Events (SSE) for real-time updates at ~7 Hz.

### How the listen feature works

```
Receiver: udpsrc (RTP multicast) → rtpL24depay → vorbisenc → oggmux → tcpserversink:8081
Dashboard: /audio proxy → TCP connect to receiver:8081 → HTTP audio/ogg response
Browser: <audio> element → plays Ogg/Vorbis stream
```

## Verification

### Check RTP packets are flowing

```bash
docker exec aes67-receiver tcpdump -i any -c 10 'udp port 5004'
```

### Check SAP announcements

```bash
docker exec aes67-receiver tcpdump -i any -c 5 'udp port 9875'
```

### Check PTP sync status

```bash
# Receiver (slave) – look for rms/max values converging toward 0
docker logs aes67-receiver 2>&1 | grep "ptp4l"
```

### Capture audio to WAV file

```bash
docker exec aes67-receiver timeout 8 gst-launch-1.0 \
    udpsrc address=239.69.0.1 port=5004 auto-multicast=true \
      caps="application/x-rtp,media=audio,clock-rate=48000,encoding-name=L24,channels=2,payload=96" \
    ! rtpL24depay ! audioconvert \
    ! "audio/x-raw,format=S16LE,rate=48000,channels=2" \
    ! wavenc ! filesink location=/data/test-capture.wav

# Copy to host
docker cp aes67-receiver:/data/test-capture.wav ./test-capture.wav
```

### Inspect PipeWire state

```bash
docker exec aes67-receiver pw-dump
docker exec aes67-receiver pw-cli list-objects Node
```

### Run the verification script

```bash
docker exec aes67-receiver /usr/local/bin/verify_stream.sh
```

## Customization

### Change the test tone

Edit the `AUDIO_SOURCE=tone` case in `sender/entrypoint.sh`:

```bash
# White noise instead of sine
audiotestsrc wave=white-noise is-live=true

# 440 Hz tone (concert A)
audiotestsrc freq=440 is-live=true
```

### Change stream parameters

Set environment variables in `docker-compose.yml`:

```yaml
environment:
  - SAMPLE_RATE=96000     # 96 kHz
  - CHANNELS=8            # 8 channels
  - ENCODING=L16          # 16-bit instead of 24-bit
```

## Networking

The lab uses a custom Docker bridge network (`aes67-net`). This design was chosen because:

- **Multicast works** between containers on the same custom bridge network
- **Docker Desktop port forwarding** works reliably with bridge networking (unlike `network_mode: host` on Windows/macOS, which runs inside the Docker VM)
- **Service DNS** — containers reference each other by service name (`sender`, `receiver`, `dashboard`)

Port mappings to the Windows host:

| Host Port | Container | Purpose |
|-----------|-----------|---------|
| `8080/tcp` | dashboard | Web UI |
| `15004/udp` | sender | External audio input from Windows |

## Known Limitations

1. **Software PTP only** — Docker containers don't have access to hardware PTP clocks, so we use `ptp4l -S` (software timestamping). Fine for testing but won't achieve production-grade sub-microsecond accuracy.

2. **No hardware audio output** — The receiver captures audio to files, reports levels to the dashboard, and streams Ogg/Vorbis for browser playback. There's no direct speaker output from inside Docker.

3. **PipeWire multicast socket limitation** — PipeWire's `rtp-sap` module can fail with `EHOSTDOWN` on some Docker bridge configurations. The GStreamer-based monitor and audio stream server work reliably as a fallback.

4. **External audio requires FFmpeg on Windows** — The `stream_windows_audio.ps1` script requires FFmpeg and an enabled Stereo Mix recording device.

## File Structure

```
aes67-docker-lab/
├── docker-compose.yml                  # 3-container orchestration + bridge network
├── README.md
├── worklog.md                          # Development log
├── sender/
│   ├── Dockerfile                      # GStreamer + linuxptp + Python
│   ├── entrypoint.sh                   # PTP master → SAP → audio source
│   ├── ptp4l-master.conf               # PTP grandmaster config
│   ├── sap_announcer.py                # SAP/SDP announcement sender
│   ├── stream_from_external.sh         # UDP PCM input → RTP multicast
│   └── play_file.sh                    # WAV file → RTP multicast
├── receiver/
│   ├── Dockerfile                      # PipeWire + GStreamer + linuxptp
│   ├── entrypoint.sh                   # PTP slave → PipeWire → monitor → audio stream
│   ├── ptp4l-slave.conf                # PTP slave config
│   ├── pipewire-aes67.conf             # PipeWire AES67 main config
│   ├── pipewire-aes67.conf.d/          # PipeWire config fragments
│   ├── verify_stream.sh                # Stream verification script
│   └── monitor/
│       ├── Dockerfile                  # Python 3.12-slim for dashboard
│       ├── dashboard_server.py         # Threaded HTTP + SSE + audio proxy
│       ├── dashboard.html              # Web UI (meters, listen button)
│       └── monitor.py                  # GStreamer level → state.json
├── scripts/
│   ├── lab.sh                          # Convenience launcher script
│   ├── stream_windows_audio.ps1        # Live Windows audio → UDP to sender
│   ├── capture-realtek.ps1             # Capture Windows audio to WAV
│   └── list-audio.ps1                  # List Windows audio devices
└── audio-input/                        # Mounted into sender for file playback
```

## References

- [AES67 Standard](https://www.aes.org/publications/standards/search.cfm?docID=96)
- [PipeWire AES67 Wiki](https://gitlab.freedesktop.org/pipewire/pipewire/-/wikis/AES67)
- [GStreamer RTP documentation](https://gstreamer.freedesktop.org/documentation/rtp/)
- [linuxptp project](https://linuxptp.nwtime.org/)
- [SAP RFC 2974](https://tools.ietf.org/html/rfc2974)
- [SDP RFC 4566](https://tools.ietf.org/html/rfc4566)
