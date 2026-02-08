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

### Next Steps

To get PipeWire RTP working in Docker, options include:
1. Use `--network=host` to bypass Docker's network namespace
2. Use a macvlan network for proper L2 multicast support
3. Use a custom bridge with explicit multicast configuration
