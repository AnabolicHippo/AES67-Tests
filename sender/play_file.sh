#!/bin/bash
# =============================================================================
# Play audio file as AES67 stream
# Usage: play_file.sh <audio_file.wav>
# =============================================================================

AUDIO_FILE="${1:-/audio-input/test-audio.wav}"
MULTICAST_ADDR="${MULTICAST_ADDR:-239.69.0.1}"
RTP_PORT="${RTP_PORT:-5004}"

if [ ! -f "$AUDIO_FILE" ]; then
    echo "Error: Audio file not found: $AUDIO_FILE"
    exit 1
fi

# Detect network interface
IFACE=$(ip -o -4 route show to default 2>/dev/null | awk '{print $5}' | head -1)
if [ -z "$IFACE" ]; then
    IFACE=$(ip -o link show | awk -F': ' '{print $2}' | grep -v lo | head -1)
fi

echo "[PLAYER] Playing: $AUDIO_FILE"
echo "[PLAYER] Streaming to: $MULTICAST_ADDR:$RTP_PORT"
echo "[PLAYER] Interface: $IFACE"

# Get file info
soxi "$AUDIO_FILE" 2>/dev/null || echo "(soxi not available)"

# GStreamer pipeline to play file and stream as AES67
exec gst-launch-1.0 -v \
    filesrc location="$AUDIO_FILE" \
    ! wavparse \
    ! audioconvert \
    ! audioresample \
    ! audio/x-raw,format=S24BE,rate=48000,channels=2,layout=interleaved \
    ! rtpL24pay pt=96 min-ptime=1000000 max-ptime=1000000 \
    ! application/x-rtp,media=audio,clock-rate=48000,encoding-name=L24,channels=2,payload=96 \
    ! udpsink host=$MULTICAST_ADDR port=$RTP_PORT auto-multicast=true multicast-iface=$IFACE ttl=32 sync=true
