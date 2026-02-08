#!/bin/bash
# =============================================================================
# AES67 Receiver Entrypoint
# Starts: PTP Slave → PipeWire (AES67 mode)
# =============================================================================
set -e

echo "=============================================="
echo "  AES67 Receiver (PipeWire + PTP Slave)"
echo "=============================================="

# ---- Detect network interface ----
IFACE=$(ip -o -4 route show to default 2>/dev/null | awk '{print $5}' | head -1)
if [ -z "$IFACE" ]; then
    IFACE=$(ip -o link show | awk -F': ' '{print $2}' | grep -v lo | head -1)
fi
echo "[INIT] Using interface: $IFACE"

OUR_IP=$(ip -4 addr show "$IFACE" | grep -oP '(?<=inet\s)\d+(\.\d+){3}')
echo "[INIT] Our IP: $OUR_IP"

# ---- Enable multicast ----
ip link set "$IFACE" multicast on 2>/dev/null || true
ip route add 224.0.0.0/4 dev "$IFACE" 2>/dev/null || true

# ---- Prepare runtime directories ----
mkdir -p "$XDG_RUNTIME_DIR" /run/dbus
chmod 700 "$XDG_RUNTIME_DIR"

# ---- Start D-Bus (PipeWire may need it) ----
if [ ! -S /run/dbus/system_bus_socket ]; then
    echo "[DBUS] Starting D-Bus system bus..."
    dbus-daemon --system --nofork &
    DBUS_PID=$!
    sleep 1
fi

# ---- Wait for sender to be ready ----
echo "[INIT] Waiting for sender (PTP master) to be reachable..."
for i in $(seq 1 30); do
    if ping -c 1 -W 1 ${PTP_MASTER_IP:-172.30.0.10} > /dev/null 2>&1; then
        echo "[INIT] Sender is reachable."
        break
    fi
    echo "[INIT] Waiting... ($i/30)"
    sleep 1
done

# ---- Start PTP Slave ----
echo "[PTP]  Starting ptp4l as Slave on domain ${PTP_DOMAIN}..."
ptp4l -i "$IFACE" -f /etc/ptp/ptp4l-slave.conf -S -m &
PTP_PID=$!
sleep 3
echo "[PTP]  ptp4l slave started (PID: $PTP_PID)"

# ---- Start PipeWire in AES67 mode ----
echo "[PW]   Starting PipeWire AES67..."

# PipeWire needs XDG_RUNTIME_DIR and PIPEWIRE_REMOTE
export XDG_RUNTIME_DIR=/run/user/0
export PIPEWIRE_REMOTE=pipewire-0

# Start PipeWire with our AES67 config
# We use the -c flag to point to our custom config
pipewire -c /etc/pipewire/pipewire-aes67.conf &
PW_PID=$!
sleep 2
echo "[PW]   PipeWire started (PID: $PW_PID)"

# ---- Quick status check ----
echo ""
echo "[STATUS] Checking for received streams..."
sleep 5

# Check if we see RTP packets
echo "[STATUS] Checking for RTP multicast traffic..."
timeout 3 tcpdump -i any -c 5 'udp port 5004' 2>&1 | grep -c "UDP" && \
    echo "[STATUS] ✓ RTP packets are arriving" || \
    echo "[STATUS] ⏳ No RTP packets yet (may need a moment)"

# Check if we see SAP announcements
echo "[STATUS] Checking for SAP announcements..."
timeout 3 tcpdump -i any -c 2 'udp port 9875' 2>&1 | grep -c "UDP" && \
    echo "[STATUS] ✓ SAP announcements detected" || \
    echo "[STATUS] ⏳ No SAP announcements yet"

# ---- Start Monitor (level writer) ----
echo "[MON]  Starting audio level monitor..."
python3 /usr/local/lib/aes67-monitor/monitor.py &
MONITOR_PID=$!
sleep 1
echo "[MON]  Monitor started (PID: $MONITOR_PID)"

# ---- Start audio stream server (Ogg/Vorbis for dashboard listen) ----
AUDIO_STREAM_PORT=${AUDIO_STREAM_PORT:-8081}
echo "[AUDIO] Starting audio stream server on port $AUDIO_STREAM_PORT..."
gst-launch-1.0 \
    udpsrc address=${MULTICAST_ADDR} port=${RTP_PORT} auto-multicast=true \
        caps="application/x-rtp,media=audio,clock-rate=${SAMPLE_RATE},encoding-name=L24,channels=${CHANNELS},payload=96" \
    ! rtpjitterbuffer latency=100 \
    ! rtpL24depay \
    ! audioconvert \
    ! audioresample \
    ! queue max-size-buffers=0 max-size-time=3000000000 max-size-bytes=0 \
    ! vorbisenc quality=0.3 \
    ! oggmux \
    ! queue max-size-buffers=0 max-size-time=3000000000 max-size-bytes=0 \
    ! tcpserversink host=0.0.0.0 port=${AUDIO_STREAM_PORT} \
        recover-policy=keyframe sync-method=latest-keyframe \
    &
AUDIO_PID=$!
disown $AUDIO_PID  # non-critical: don't let this crash the receiver
echo "[AUDIO] Stream server started (PID: $AUDIO_PID)"

echo ""
echo "=============================================="
echo "  AES67 receiver is running!"
echo "  PTP Slave PID:  $PTP_PID"
echo "  PipeWire PID:   $PW_PID"
echo "  Monitor PID:    $MONITOR_PID"
echo "  Audio Stream:   port $AUDIO_STREAM_PORT (PID: $AUDIO_PID)"
echo ""
echo "  Dashboard: http://localhost:8080"
echo ""
echo "  To verify the stream, run:"
echo "    docker exec aes67-receiver /usr/local/bin/verify_stream.sh"
echo ""
echo "  To capture audio via GStreamer (alternative to PipeWire):"
echo "    docker exec aes67-receiver gst-launch-1.0 \\"
echo "      udpsrc address=239.69.0.1 port=5004 auto-multicast=true \\"
echo "        caps='application/x-rtp,media=audio,clock-rate=48000,encoding-name=L24,channels=2,payload=96' \\"
echo "      ! rtpL24depay ! audioconvert \\"
echo "      ! audio/x-raw,format=S16LE,rate=48000,channels=2 \\"
echo "      ! wavenc ! filesink location=/data/test-capture.wav"
echo ""
echo "  To check PipeWire nodes:"
echo "    docker exec aes67-receiver pw-dump"
echo "    docker exec aes67-receiver pw-cli list-objects"
echo "=============================================="
echo ""

# ---- Handle shutdown ----
cleanup() {
    echo "[SHUTDOWN] Stopping all services..."
    kill $AUDIO_PID $MONITOR_PID $PW_PID $PTP_PID ${DBUS_PID:-} 2>/dev/null || true
    wait
    echo "[SHUTDOWN] Done."
}
trap cleanup SIGTERM SIGINT

# Wait for any child to exit
wait -n
echo "[WARN] A process exited unexpectedly, shutting down..."
cleanup
