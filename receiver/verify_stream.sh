#!/bin/bash
# =============================================================================
# AES67 Stream Verification Script
# Run inside the receiver container to verify the stream is working.
# =============================================================================

echo "=============================================="
echo "  AES67 Receive Verification"
echo "=============================================="

# ---- 1. Check PTP sync status ----
echo ""
echo "--- PTP Status ---"
if pgrep -x ptp4l > /dev/null; then
    echo "✓ ptp4l is running"
else
    echo "✗ ptp4l is NOT running"
fi

# ---- 2. Check for multicast traffic on the RTP port ----
echo ""
echo "--- Multicast Traffic Check (5 second sample) ---"
echo "  Listening for RTP packets on 239.69.0.1:5004..."
timeout 5 tcpdump -i any -c 20 'udp port 5004' 2>&1 | tail -5
if [ $? -eq 0 ]; then
    echo "✓ RTP packets detected"
else
    echo "? No RTP packets seen (might need more time)"
fi

# ---- 3. Check for SAP announcements ----
echo ""
echo "--- SAP Announcement Check (5 second sample) ---"
echo "  Listening for SAP on 224.2.127.254:9875..."
timeout 5 tcpdump -i any -c 5 'udp port 9875' 2>&1 | tail -3
if [ $? -eq 0 ]; then
    echo "✓ SAP announcements detected"
else
    echo "? No SAP announcements seen"
fi

# ---- 4. Check PipeWire status ----
echo ""
echo "--- PipeWire Status ---"
if pgrep -f "pipewire" > /dev/null; then
    echo "✓ PipeWire is running"

    # List PipeWire nodes
    echo ""
    echo "  PipeWire nodes:"
    pw-cli list-objects Node 2>/dev/null | head -20 || echo "  (pw-cli not available or no nodes)"

    # Check for RTP source nodes
    echo ""
    echo "  Looking for RTP/AES67 sources:"
    pw-dump 2>/dev/null | python3 -c "
import json, sys
try:
    data = json.load(sys.stdin)
    found = False
    for obj in data:
        props = obj.get('info', {}).get('props', {})
        name = props.get('node.name', '')
        desc = props.get('node.description', '')
        media_class = props.get('media.class', '')
        if 'rtp' in name.lower() or 'aes67' in name.lower() or 'rtp' in desc.lower():
            print(f'  ✓ Found: {name} ({desc}) [{media_class}]')
            found = True
    if not found:
        print('  (no RTP/AES67 source nodes found yet)')
except:
    print('  (could not parse pw-dump output)')
" || echo "  (pw-dump not available)"
else
    echo "✗ PipeWire is NOT running"
fi

# ---- 5. GStreamer direct verification ----
echo ""
echo "--- GStreamer Direct Receive Test (5 seconds) ---"
echo "  Attempting to capture 5s of audio via GStreamer..."
timeout 8 gst-launch-1.0 \
    udpsrc address=239.69.0.1 port=5004 auto-multicast=true \
        caps="application/x-rtp,media=audio,clock-rate=48000,encoding-name=L24,channels=2,payload=96" \
    ! rtpL24depay \
    ! audioconvert \
    ! audio/x-raw,format=S16LE,rate=48000,channels=2 \
    ! wavenc \
    ! filesink location=/data/aes67-capture.wav \
    2>&1 &
GST_PID=$!
sleep 6
kill $GST_PID 2>/dev/null
wait $GST_PID 2>/dev/null

if [ -f /data/aes67-capture.wav ] && [ -s /data/aes67-capture.wav ]; then
    SIZE=$(stat -c%s /data/aes67-capture.wav)
    echo "✓ Captured audio: /data/aes67-capture.wav ($SIZE bytes)"
    # Show file info with sox
    soxi /data/aes67-capture.wav 2>/dev/null || true
else
    echo "✗ No audio captured"
fi

echo ""
echo "=============================================="
echo "  Verification complete"
echo "=============================================="
