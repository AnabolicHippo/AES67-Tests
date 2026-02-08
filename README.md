# AES67 Docker Test Lab

A self-contained Docker environment for testing AES67 audio-over-IP streams with a **GStreamer sender** and **PipeWire receiver**.

## Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                    Docker Network: aes67net                      │
│                      172.30.0.0/24                               │
│                                                                  │
│  ┌──────────────────────┐       ┌──────────────────────────┐    │
│  │   aes67-sender       │       │   aes67-receiver          │    │
│  │   172.30.0.10        │       │   172.30.0.20             │    │
│  │                      │       │                           │    │
│  │  ┌────────────────┐  │  PTP  │  ┌─────────────────────┐ │    │
│  │  │ ptp4l (master)  │──┼──────┼──│ ptp4l (slave)        │ │    │
│  │  └────────────────┘  │       │  └─────────────────────┘ │    │
│  │                      │       │                           │    │
│  │  ┌────────────────┐  │  SAP  │  ┌─────────────────────┐ │    │
│  │  │ SAP Announcer   │──┼──────┼──│ PipeWire rtp-sap     │ │    │
│  │  │ (Python)        │  │       │  │ (auto-discovery)     │ │    │
│  │  └────────────────┘  │       │  └─────────────────────┘ │    │
│  │                      │       │                           │    │
│  │  ┌────────────────┐  │  RTP  │  ┌─────────────────────┐ │    │
│  │  │ GStreamer       │──┼──────┼──│ PipeWire rtp-source   │ │    │
│  │  │ audiotestsrc    │  │ L24  │  │                       │ │    │
│  │  │ → rtpL24pay     │  │48kHz │  │ Also: GStreamer for   │ │    │
│  │  │ → UDP multicast │  │ 2ch  │  │ direct verification   │ │    │
│  │  └────────────────┘  │       │  └─────────────────────┘ │    │
│  └──────────────────────┘       └──────────────────────────┘    │
│                                                                  │
│  Multicast Groups:                                               │
│    239.69.0.1:5004     – RTP audio stream                       │
│    224.2.127.254:9875  – SAP announcements                      │
│    224.0.1.129:319/320 – PTP event/general messages             │
└─────────────────────────────────────────────────────────────────┘
```

## AES67 Protocol Stack

This test environment implements the three pillars of AES67:

| Layer              | Protocol        | Implementation             |
|--------------------|-----------------|----------------------------|
| **Clock Sync**     | PTPv2 (IEEE 1588-2008) | `linuxptp` (software timestamping) |
| **Audio Transport**| RTP with L24 PCM | GStreamer `rtpL24pay` → PipeWire `rtp-source` |
| **Discovery**      | SAP/SDP (RFC 2974/4566) | Python SAP announcer → PipeWire `rtp-sap` |

## Stream Parameters

| Parameter      | Value                    |
|----------------|--------------------------|
| Format         | L24 (24-bit PCM, big-endian) |
| Sample Rate    | 48,000 Hz                |
| Channels       | 2 (stereo)               |
| Packet Time    | 1 ms (48 samples/packet) |
| RTP Payload    | 96 (dynamic)             |
| Multicast      | 239.69.0.1:5004          |
| PTP Domain     | 0                        |

## Prerequisites

- Docker Engine 20.10+ with Docker Compose v2
- Linux host (recommended — macOS Docker Desktop may have multicast limitations)
- ~500 MB disk space for images

## Quick Start

```bash
# 1. Build the images
docker compose build

# 2. Start the environment
docker compose up -d

# 3. Wait ~10 seconds for PTP to sync, then verify
docker exec aes67-receiver /usr/local/bin/verify_stream.sh

# 4. Capture audio to prove it works
docker exec aes67-receiver timeout 8 gst-launch-1.0 \
    udpsrc address=239.69.0.1 port=5004 auto-multicast=true \
      caps="application/x-rtp,media=audio,clock-rate=48000,encoding-name=L24,channels=2,payload=96" \
    ! rtpL24depay ! audioconvert \
    ! "audio/x-raw,format=S16LE,rate=48000,channels=2" \
    ! wavenc ! filesink location=/data/test-capture.wav

# 5. Copy the captured file to your host
docker cp aes67-receiver:/data/test-capture.wav ./test-capture.wav

# 6. Shut down
docker compose down
```

Or use the convenience script:

```bash
chmod +x scripts/lab.sh
./scripts/lab.sh build
./scripts/lab.sh start
./scripts/lab.sh verify
./scripts/lab.sh capture
./scripts/lab.sh stop
```

## Convenience Script Commands

| Command       | Description                                    |
|---------------|------------------------------------------------|
| `build`       | Build both Docker images                       |
| `start`       | Start sender and receiver                      |
| `stop`        | Stop and remove containers                     |
| `verify`      | Run verification checks on the receiver        |
| `capture`     | Capture audio from the AES67 stream            |
| `logs`        | Tail logs from both containers                 |
| `shell-send`  | Open bash in the sender container              |
| `shell-recv`  | Open bash in the receiver container            |
| `tcpdump`     | Capture AES67 network traffic                  |
| `clean`       | Remove everything including images and volumes |

## Debugging

### Check if RTP packets are flowing

```bash
docker exec aes67-receiver tcpdump -i any -c 10 'udp port 5004'
```

### Check if SAP announcements are arriving

```bash
docker exec aes67-receiver tcpdump -i any -c 5 'udp port 9875'
```

### Check PTP sync status

```bash
# Sender (master)
docker exec aes67-sender pmc -u -b 0 'GET CURRENT_DATA_SET'

# Receiver (slave) – look for "master offset" converging toward 0
docker logs aes67-receiver 2>&1 | grep "master offset"
```

### Inspect PipeWire state

```bash
# List all PipeWire objects
docker exec aes67-receiver pw-dump

# List nodes specifically
docker exec aes67-receiver pw-cli list-objects Node

# Check PipeWire process
docker exec aes67-receiver ps aux | grep pipewire
```

### Manual GStreamer receive test (bypasses PipeWire)

This is the most reliable way to confirm the RTP stream is valid:

```bash
docker exec aes67-receiver gst-launch-1.0 -v \
    udpsrc address=239.69.0.1 port=5004 auto-multicast=true \
      caps="application/x-rtp,media=audio,clock-rate=48000,encoding-name=L24,channels=2,payload=96" \
    ! rtpL24depay \
    ! audioconvert \
    ! level interval=500000000 \
    ! fakesink
```

This will print audio level meters to confirm the 1 kHz test tone is being received.

## Customization

### Change the test tone

Edit `sender/entrypoint.sh` and modify the GStreamer `audiotestsrc` element:

```bash
# White noise instead of sine
audiotestsrc wave=white-noise is-live=true

# 440 Hz tone (concert A)
audiotestsrc freq=440 is-live=true

# Play a file instead of test tone (add file to sender image)
filesrc location=/path/to/file.wav ! wavparse
```

### Change stream parameters

Set environment variables in `docker-compose.yml`:

```yaml
environment:
  - SAMPLE_RATE=96000     # 96 kHz
  - CHANNELS=8            # 8 channels
  - ENCODING=L16          # 16-bit instead of 24-bit
```

### Use the manual RTP source instead of SAP discovery

The receiver includes a fallback configuration at
`receiver/pipewire-aes67.conf.d/manual-rtp-source.conf` that directly
subscribes to the multicast address without waiting for SAP. To use it,
the PipeWire config would need to include this file — or you can load a
manual `rtp-source` module at runtime.

## Known Limitations

1. **Software PTP only** — Docker containers don't have access to hardware
   PTP clocks, so we use `ptp4l -S` (software timestamping). This is fine
   for testing but won't achieve the sub-microsecond accuracy needed for
   production AES67 with multiple sources.

2. **No hardware audio output** — The receiver captures audio to files or
   reports levels; there's no speaker output from inside Docker.

3. **macOS Docker Desktop** — Multicast between Docker containers may not
   work reliably on macOS. Linux hosts are recommended.

4. **PipeWire AES67 maturity** — PipeWire's AES67 support was verified
   interoperable with Dante/RAVENNA as of v1.1.0, but the Docker
   environment (no hardware PTP, no real audio devices) is not a typical
   deployment. The GStreamer direct receive test is the most reliable
   verification method.

## File Structure

```
aes67-docker-lab/
├── docker-compose.yml              # Two-container orchestration
├── README.md                       # This file
├── sender/
│   ├── Dockerfile                  # GStreamer + linuxptp + Python
│   ├── entrypoint.sh               # Starts PTP master, SAP, GStreamer
│   ├── ptp4l-master.conf           # PTP grandmaster config
│   └── sap_announcer.py            # SAP/SDP announcement sender
├── receiver/
│   ├── Dockerfile                  # PipeWire + linuxptp + GStreamer
│   ├── entrypoint.sh               # Starts PTP slave, PipeWire
│   ├── ptp4l-slave.conf            # PTP slave config
│   ├── pipewire-aes67.conf         # PipeWire AES67 main config
│   ├── pipewire-aes67.conf.d/
│   │   └── manual-rtp-source.conf  # Fallback manual RTP source
│   └── verify_stream.sh            # Stream verification script
└── scripts/
    └── lab.sh                      # Convenience launcher script
```

## References

- [AES67 Standard (draft)](https://www.aes.org/publications/standards/search.cfm?docID=96)
- [PipeWire AES67 Wiki](https://gitlab.freedesktop.org/pipewire/pipewire/-/wikis/AES67)
- [bondagit/aes67-linux-daemon](https://github.com/bondagit/aes67-linux-daemon)
- [GStreamer RTP documentation](https://gstreamer.freedesktop.org/documentation/rtp/)
- [linuxptp project](https://linuxptp.nwtime.org/)
- [SAP RFC 2974](https://tools.ietf.org/html/rfc2974)
- [SDP RFC 4566](https://tools.ietf.org/html/rfc4566)
