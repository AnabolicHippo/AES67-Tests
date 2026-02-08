#!/bin/bash
# =============================================================================
# AES67 Sender Entrypoint
# Starts: PTP Grandmaster → SAP Announcer → Audio source (tone/external/file)
# =============================================================================
set -e

echo "=============================================="
echo "  AES67 Sender (GStreamer + PTP Master + SAP)"
echo "=============================================="

# ---- Detect network interface ----
IFACE=$(ip -o -4 route show to default 2>/dev/null | awk '{print $5}' | head -1)
if [ -z "$IFACE" ]; then
    IFACE=$(ip -o link show | awk -F': ' '{print $2}' | grep -v lo | head -1)
fi
echo "[INIT] Using interface: $IFACE"

# ---- Get our IP ----
OUR_IP=$(ip -4 addr show "$IFACE" | grep -oP '(?<=inet\s)\d+(\.\d+){3}')
echo "[INIT] Our IP: $OUR_IP"
export SOURCE_IP="$OUR_IP"

# ---- Enable multicast on the interface ----
ip link set "$IFACE" multicast on 2>/dev/null || true

# ---- Join SAP multicast group ----
ip route add 224.0.0.0/4 dev "$IFACE" 2>/dev/null || true

# ---- Start PTP Grandmaster (software timestamping) ----
echo "[PTP]  Starting ptp4l as Grandmaster on domain ${PTP_DOMAIN}..."
ptp4l -i "$IFACE" -f /etc/ptp/ptp4l-master.conf -S -m &
PTP_PID=$!
sleep 2
echo "[PTP]  ptp4l started (PID: $PTP_PID)"

# ---- Start SAP Announcer ----
echo "[SAP]  Starting SAP announcer..."
python3 /usr/local/bin/sap_announcer.py &
SAP_PID=$!
sleep 1
echo "[SAP]  Announcer started (PID: $SAP_PID)"

# ---- Select audio source ----
AUDIO_SOURCE="${AUDIO_SOURCE:-tone}"
echo "[GST]  Audio source mode: $AUDIO_SOURCE"
echo "[GST]  Stream: ${ENCODING}/${SAMPLE_RATE}/${CHANNELS}"
echo "[GST]  Target: ${MULTICAST_ADDR}:${RTP_PORT}"

# Calculate frames per packet for 1ms ptime at the given sample rate
FPP=$((SAMPLE_RATE / 1000))
echo "[GST]  Frames per packet: $FPP (${FPP} samples = 1ms)"

# For L24, each sample is 3 bytes × channels
PAYLOAD_SIZE=$((FPP * 3 * CHANNELS))
echo "[GST]  RTP payload size per packet: $PAYLOAD_SIZE bytes"

case "$AUDIO_SOURCE" in
    tone)
        # Generate a 1kHz sine wave test tone
        echo "[GST]  Starting GStreamer AES67 sender (test tone)..."
        gst-launch-1.0 -v \
            audiotestsrc freq=1000 is-live=true \
            ! "audio/x-raw,format=S24BE,rate=${SAMPLE_RATE},channels=${CHANNELS},layout=interleaved" \
            ! audioconvert \
            ! "audio/x-raw,format=S24BE,rate=${SAMPLE_RATE},channels=${CHANNELS},layout=interleaved" \
            ! rtpL24pay pt=96 min-ptime="${PTIME_NS:-1000000}" max-ptime="${PTIME_NS:-1000000}" \
            ! "application/x-rtp,media=audio,clock-rate=${SAMPLE_RATE},encoding-name=L24,channels=${CHANNELS},payload=96" \
            ! udpsink host="${MULTICAST_ADDR}" port="${RTP_PORT}" auto-multicast=true \
                  multicast-iface="$IFACE" ttl=32 sync=true \
            &
        GST_PID=$!
        ;;

    external)
        # Receive raw PCM from external UDP source (e.g., Windows audio via FFmpeg)
        echo "[GST]  Starting external audio receiver on UDP port ${UDP_PORT:-15004}..."
        /usr/local/bin/stream_from_external.sh &
        GST_PID=$!
        ;;

    file)
        # Play an audio file
        AUDIO_FILE="${AUDIO_FILE:-/audio-input/test-audio.wav}"
        echo "[GST]  Starting file playback: $AUDIO_FILE..."
        /usr/local/bin/play_file.sh "$AUDIO_FILE" &
        GST_PID=$!
        ;;

    *)
        echo "[ERROR] Unknown AUDIO_SOURCE: $AUDIO_SOURCE"
        echo "[ERROR] Valid options: tone, external, file"
        exit 1
        ;;
esac

echo "[GST]  GStreamer started (PID: $GST_PID)"

echo ""
echo "=============================================="
echo "  AES67 sender is running!"
echo "  Audio source:      $AUDIO_SOURCE"
echo "  PTP Master PID:    $PTP_PID"
echo "  SAP Announcer PID: $SAP_PID"
echo "  GStreamer PID:     $GST_PID"
echo "=============================================="
echo ""

# ---- Handle shutdown ----
cleanup() {
    echo "[SHUTDOWN] Stopping all services..."
    kill $GST_PID $SAP_PID $PTP_PID 2>/dev/null || true
    wait
    echo "[SHUTDOWN] Done."
}
trap cleanup SIGTERM SIGINT

# Wait for any child to exit
wait -n
echo "[WARN] A process exited unexpectedly, shutting down..."
cleanup
