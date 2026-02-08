#!/usr/bin/env python3
"""
AES67 Dashboard Server - serves the web UI and streams level data via SSE.

Reads state.json written by monitor.py (via shared volume) and pushes
updates to connected browsers via Server-Sent Events.
"""

import json
import os
import socket
import threading
import time
from http.server import HTTPServer, BaseHTTPRequestHandler
from socketserver import ThreadingMixIn
from pathlib import Path

MONITOR_PORT = int(os.environ.get('MONITOR_PORT', '8080'))
STATE_FILE = os.environ.get('MONITOR_STATE_FILE', '/monitor-data/state.json')
DASHBOARD_PATH = Path(__file__).parent / 'dashboard.html'
AUDIO_STREAM_HOST = os.environ.get('AUDIO_STREAM_HOST', 'receiver')
AUDIO_STREAM_PORT = int(os.environ.get('AUDIO_STREAM_PORT', '8081'))

# SSE client tracking
sse_clients = []
sse_clients_lock = threading.Lock()
last_state = '{}'


def poll_state():
    """Poll state.json and push to SSE clients."""
    global last_state
    while True:
        time.sleep(0.15)  # ~7Hz polling
        try:
            with open(STATE_FILE, 'r') as f:
                data = f.read()
            if not data:
                continue
        except (FileNotFoundError, IOError):
            continue

        # Only broadcast if changed
        if data == last_state:
            continue
        last_state = data

        msg = f"data: {data}\n\n".encode()
        with sse_clients_lock:
            dead = []
            for client in sse_clients:
                try:
                    client.wfile.write(msg)
                    client.wfile.flush()
                except Exception:
                    dead.append(client)
            for c in dead:
                sse_clients.remove(c)


class DashboardHandler(BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass

    def do_GET(self):
        if self.path == '/' or self.path == '/index.html':
            self.serve_dashboard()
        elif self.path == '/events':
            self.serve_sse()
        elif self.path == '/api/state':
            self.serve_state()
        elif self.path == '/audio':
            self.serve_audio()
        else:
            self.send_error(404)

    def serve_dashboard(self):
        try:
            content = DASHBOARD_PATH.read_bytes()
            self.send_response(200)
            self.send_header('Content-Type', 'text/html; charset=utf-8')
            self.send_header('Content-Length', str(len(content)))
            self.end_headers()
            self.wfile.write(content)
        except FileNotFoundError:
            self.send_error(500, 'Dashboard HTML not found')

    def serve_state(self):
        try:
            with open(STATE_FILE, 'r') as f:
                data = f.read().encode()
        except (FileNotFoundError, IOError):
            data = b'{}'
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def serve_sse(self):
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.send_header('Cache-Control', 'no-cache')
        self.send_header('Connection', 'keep-alive')
        self.send_header('Access-Control-Allow-Origin', '*')
        self.end_headers()

        with sse_clients_lock:
            sse_clients.append(self)

        try:
            while True:
                time.sleep(1)
        except Exception:
            pass
        finally:
            with sse_clients_lock:
                if self in sse_clients:
                    sse_clients.remove(self)

    def serve_audio(self):
        """Proxy the Ogg/Vorbis audio stream from the receiver's tcpserversink."""
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            s.settimeout(5.0)
            s.connect((AUDIO_STREAM_HOST, AUDIO_STREAM_PORT))
            s.settimeout(None)
        except (socket.error, OSError) as e:
            self.send_error(502, f'Audio stream unavailable: {e}')
            return

        self.send_response(200)
        self.send_header('Content-Type', 'audio/ogg')
        self.send_header('Cache-Control', 'no-cache')
        self.send_header('Connection', 'close')
        self.send_header('Access-Control-Allow-Origin', '*')
        self.end_headers()

        try:
            while True:
                data = s.recv(4096)
                if not data:
                    break
                self.wfile.write(data)
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError, OSError):
            pass
        finally:
            s.close()


def main():
    print(f"[DASHBOARD] Serving on http://0.0.0.0:{MONITOR_PORT}", flush=True)
    print(f"[DASHBOARD] Reading state from {STATE_FILE}", flush=True)

    # Start state poller
    poller = threading.Thread(target=poll_state, daemon=True)
    poller.start()

    class ThreadingHTTPServer(ThreadingMixIn, HTTPServer):
        daemon_threads = True

    server = ThreadingHTTPServer(('0.0.0.0', MONITOR_PORT), DashboardHandler)
    server.serve_forever()


if __name__ == '__main__':
    main()
