#!/usr/bin/env python3
"""
AES67 Receiver Monitor - Real-time audio level monitor.

Uses GStreamer to tap into the multicast RTP stream, measures audio levels
via the 'level' element, and writes JSON state to a shared file for the
dashboard container to read.
"""

import json
import os
import sys
import threading
import time
from pathlib import Path

import gi
gi.require_version('Gst', '1.0')
from gi.repository import Gst, GLib

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------
MULTICAST_ADDR = os.environ.get('MULTICAST_ADDR', '239.69.0.1')
RTP_PORT = int(os.environ.get('RTP_PORT', '5004'))
SAMPLE_RATE = int(os.environ.get('SAMPLE_RATE', '48000'))
CHANNELS = int(os.environ.get('CHANNELS', '2'))
STATE_FILE = os.environ.get('MONITOR_STATE_FILE', '/monitor-data/state.json')

# Thresholds
SILENCE_THRESHOLD_DB = -60.0  # Below this = silence
NO_SIGNAL_TIMEOUT = 3.0       # Seconds without data = no signal

# ---------------------------------------------------------------------------
# Shared state
# ---------------------------------------------------------------------------
state = {
    'status': 'NO_SIGNAL',
    'rms_left': -100.0,
    'rms_right': -100.0,
    'peak_left': -100.0,
    'peak_right': -100.0,
    'packet_count': 0,
    'last_update': 0.0,
    'start_time': time.time(),
    'multicast_addr': MULTICAST_ADDR,
    'rtp_port': RTP_PORT,
    'sample_rate': SAMPLE_RATE,
    'channels': CHANNELS,
}
state_lock = threading.Lock()
file_write_lock = threading.Lock()


def write_state():
    """Write current state to shared JSON file."""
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


# ---------------------------------------------------------------------------
# GStreamer level monitor
# ---------------------------------------------------------------------------
def on_level_message(bus, message):
    """Handle 'level' element messages."""
    if message.type != Gst.MessageType.ELEMENT:
        return
    struct = message.get_structure()
    if struct is None or struct.get_name() != 'level':
        return

    rms_values = struct.get_value('rms')
    peak_values = struct.get_value('peak')

    if rms_values is None or peak_values is None:
        return

    rms_left = rms_values[0] if len(rms_values) > 0 else -100.0
    rms_right = rms_values[1] if len(rms_values) > 1 else rms_left
    peak_left = peak_values[0] if len(peak_values) > 0 else -100.0
    peak_right = peak_values[1] if len(peak_values) > 1 else peak_left

    now = time.time()
    with state_lock:
        state['rms_left'] = round(rms_left, 1)
        state['rms_right'] = round(rms_right, 1)
        state['peak_left'] = round(peak_left, 1)
        state['peak_right'] = round(peak_right, 1)
        state['packet_count'] += 1
        state['last_update'] = now

        max_rms = max(rms_left, rms_right)
        if max_rms <= SILENCE_THRESHOLD_DB:
            state['status'] = 'SILENCE'
        else:
            state['status'] = 'RECEIVING'

    write_state()


def check_no_signal():
    """Periodically check if we've stopped receiving data."""
    while True:
        time.sleep(1.0)
        now = time.time()
        with state_lock:
            if state['last_update'] > 0 and (now - state['last_update']) > NO_SIGNAL_TIMEOUT:
                if state['status'] != 'NO_SIGNAL':
                    state['status'] = 'NO_SIGNAL'
                    state['rms_left'] = -100.0
                    state['rms_right'] = -100.0
                    state['peak_left'] = -100.0
                    state['peak_right'] = -100.0
            elif state['last_update'] == 0:
                pass  # Never received anything yet
        write_state()


def run_gstreamer():
    """Run the GStreamer pipeline for level monitoring."""
    Gst.init(None)

    pipeline_str = (
        f'udpsrc address={MULTICAST_ADDR} port={RTP_PORT} auto-multicast=true '
        f'  caps="application/x-rtp,media=audio,clock-rate={SAMPLE_RATE},'
        f'encoding-name=L24,channels={CHANNELS},payload=96" '
        f'! rtpL24depay '
        f'! audioconvert '
        f'! level interval=100000000 post-messages=true '
        f'! fakesink sync=false'
    )

    print(f"[MONITOR] GStreamer pipeline: {pipeline_str}", flush=True)
    pipeline = Gst.parse_launch(pipeline_str)

    bus = pipeline.get_bus()
    bus.add_signal_watch()
    bus.connect('message::element', on_level_message)

    def on_error(bus, msg):
        err, debug = msg.parse_error()
        print(f"[MONITOR] GStreamer error: {err.message}", flush=True)
        if debug:
            print(f"[MONITOR] Debug: {debug}", flush=True)

    def on_eos(bus, msg):
        print("[MONITOR] End of stream", flush=True)

    bus.connect('message::error', on_error)
    bus.connect('message::eos', on_eos)

    pipeline.set_state(Gst.State.PLAYING)
    print("[MONITOR] GStreamer pipeline started", flush=True)

    loop = GLib.MainLoop()
    try:
        loop.run()
    except KeyboardInterrupt:
        pass
    finally:
        pipeline.set_state(Gst.State.NULL)


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
def main():
    # Ensure state directory exists
    Path(STATE_FILE).parent.mkdir(parents=True, exist_ok=True)

    print("=" * 50, flush=True)
    print("  AES67 Receiver Monitor (level writer)", flush=True)
    print("=" * 50, flush=True)
    print(f"  Multicast: {MULTICAST_ADDR}:{RTP_PORT}", flush=True)
    print(f"  Format:    L24/{SAMPLE_RATE}/{CHANNELS}ch", flush=True)
    print(f"  State file: {STATE_FILE}", flush=True)
    print("=" * 50, flush=True)

    # Write initial state
    write_state()

    # Start no-signal checker
    ns_thread = threading.Thread(target=check_no_signal, daemon=True)
    ns_thread.start()

    # Run GStreamer in main thread
    run_gstreamer()


if __name__ == '__main__':
    main()
