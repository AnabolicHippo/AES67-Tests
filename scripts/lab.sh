#!/bin/bash
# =============================================================================
# AES67 Docker Lab – Launcher
# =============================================================================
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LAB_DIR="$(dirname "$SCRIPT_DIR")"
cd "$LAB_DIR"

usage() {
    cat <<EOF
AES67 Docker Test Lab

Usage: $0 <command>

Commands:
  build       Build both Docker images
  start       Start the sender and receiver containers
  stop        Stop and remove all containers
  restart     Stop then start
  status      Show container status and logs
  verify      Run the verification script on the receiver
  capture     Capture 10s of audio from the AES67 stream
  logs        Tail logs from both containers
  sender-log  Tail sender logs only
  recv-log    Tail receiver logs only
  shell-send  Open a shell in the sender container
  shell-recv  Open a shell in the receiver container
  tcpdump     Capture network traffic between containers
  clean       Stop containers and remove images/volumes
  help        Show this help

Examples:
  $0 build && $0 start    # Build and launch
  $0 verify               # Check if audio is flowing
  $0 capture              # Save 10s of received audio
  $0 shell-recv           # Debug inside receiver
EOF
}

case "${1:-help}" in
    build)
        echo "Building AES67 Docker images..."
        docker compose build --no-cache
        echo "Done."
        ;;

    start)
        echo "Starting AES67 test environment..."
        docker compose up -d
        echo ""
        echo "Waiting for containers to initialize..."
        sleep 5
        docker compose ps
        echo ""
        echo "Tip: Run '$0 verify' after ~10s to check if audio is flowing."
        echo "Tip: Run '$0 logs' to see what's happening."
        ;;

    stop)
        echo "Stopping AES67 test environment..."
        docker compose down
        echo "Done."
        ;;

    restart)
        $0 stop
        sleep 2
        $0 start
        ;;

    status)
        echo "=== Container Status ==="
        docker compose ps
        echo ""
        echo "=== Recent Sender Logs ==="
        docker compose logs --tail=15 sender
        echo ""
        echo "=== Recent Receiver Logs ==="
        docker compose logs --tail=15 receiver
        ;;

    verify)
        echo "Running verification on receiver..."
        docker exec aes67-receiver /usr/local/bin/verify_stream.sh
        ;;

    capture)
        DURATION=${2:-10}
        echo "Capturing ${DURATION}s of AES67 audio..."
        docker exec aes67-receiver timeout $((DURATION + 3)) \
            gst-launch-1.0 \
                udpsrc address=239.69.0.1 port=5004 auto-multicast=true \
                    caps="application/x-rtp,media=audio,clock-rate=48000,encoding-name=L24,channels=2,payload=96" \
                ! rtpL24depay \
                ! audioconvert \
                ! "audio/x-raw,format=S16LE,rate=48000,channels=2" \
                ! wavenc \
                ! filesink location=/data/aes67-capture-$(date +%s).wav \
            || true
        echo ""
        echo "Captured files:"
        docker exec aes67-receiver ls -lh /data/*.wav 2>/dev/null || echo "  (no files found)"
        ;;

    logs)
        docker compose logs -f --tail=50
        ;;

    sender-log)
        docker compose logs -f --tail=50 sender
        ;;

    recv-log)
        docker compose logs -f --tail=50 receiver
        ;;

    shell-send)
        docker exec -it aes67-sender /bin/bash
        ;;

    shell-recv)
        docker exec -it aes67-receiver /bin/bash
        ;;

    tcpdump)
        echo "Capturing AES67 traffic (Ctrl+C to stop)..."
        docker exec aes67-receiver tcpdump -i any -n \
            'udp port 5004 or udp port 9875 or udp port 319 or udp port 320' \
            -c ${2:-100}
        ;;

    clean)
        echo "Cleaning up everything..."
        docker compose down -v --rmi all 2>/dev/null || true
        echo "Done."
        ;;

    help|*)
        usage
        ;;
esac
