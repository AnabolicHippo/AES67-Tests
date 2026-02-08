#!/bin/bash
# =============================================================================
# Stream audio from external UDP source to AES67 multicast
# Listens on UDP port 15004 for raw PCM audio (S24BE, 48kHz, 2ch)
# and forwards it to the AES67 RTP multicast
# =============================================================================

# Configuration
UDP_PORT=${UDP_PORT:-15004}
MULTICAST_ADDR=${MULTICAST_ADDR:-239.69.0.1}
RTP_PORT=${RTP_PORT:-5004}
SAMPLE_RATE=${SAMPLE_RATE:-48000}
CHANNELS=${CHANNELS:-2}

echo "[STREAM] Starting external audio receiver on UDP port $UDP_PORT"
echo "[STREAM] Forwarding to AES67 multicast $MULTICAST_ADDR:$RTP_PORT"

# Detect network interface
IFACE=$(ip -o -4 route show to default 2>/dev/null | awk '{print $5}' | head -1)
if [ -z "$IFACE" ]; then
    IFACE=$(ip -o link show | awk -F': ' '{print $2}' | grep -v lo | head -1)
fi
echo "[STREAM] Using interface: $IFACE"

# GStreamer pipeline: receive UDP raw audio → convert → send as AES67 RTP
exec gst-launch-1.0 -v \
    udpsrc port=$UDP_PORT \
        caps="audio/x-raw,format=S16LE,rate=$SAMPLE_RATE,channels=$CHANNELS,layout=interleaved" \
    ! audioconvert \
    ! audio/x-raw,format=S24BE,rate=$SAMPLE_RATE,channels=$CHANNELS,layout=interleaved \
    ! rtpL24pay pt=96 min-ptime=1000000 max-ptime=1000000 \
    ! application/x-rtp,media=audio,clock-rate=$SAMPLE_RATE,encoding-name=L24,channels=$CHANNELS,payload=96 \
    ! udpsink host=$MULTICAST_ADDR port=$RTP_PORT auto-multicast=true multicast-iface=$IFACE ttl=32 sync=true
