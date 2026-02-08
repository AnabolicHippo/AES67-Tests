#!/usr/bin/env python3
"""
SAP Announcer for AES67 Streams
Sends periodic SAP (RFC 2974) announcements containing an SDP description
of the AES67 RTP stream so that receivers (PipeWire, Dante, etc.) can
auto-discover it.
"""

import socket
import struct
import hashlib
import time
import os
import sys

# ---------------------------------------------------------------------------
# Configuration from environment
# ---------------------------------------------------------------------------
MULTICAST_ADDR = os.environ.get("MULTICAST_ADDR", "239.69.0.1")
RTP_PORT       = int(os.environ.get("RTP_PORT", "5004"))
SAMPLE_RATE    = int(os.environ.get("SAMPLE_RATE", "48000"))
CHANNELS       = int(os.environ.get("CHANNELS", "2"))
ENCODING       = os.environ.get("ENCODING", "L24")
STREAM_NAME    = os.environ.get("STREAM_NAME", "AES67-GStreamer-TestTone")
PTP_DOMAIN     = int(os.environ.get("PTP_DOMAIN", "0"))
SOURCE_IP      = os.environ.get("SOURCE_IP", "172.30.0.10")

# SAP multicast address and port (standard)
SAP_ADDR = "224.2.127.254"
SAP_PORT = 9875

# Announce interval in seconds (SAP spec recommends not faster than every
# 200 bytes / 4000 bits per second; for a small SDP this is ~every 5s)
SAP_INTERVAL = 5

# RTP payload type for dynamic encoding
PAYLOAD_TYPE = 96

# Compute packet time in ms — AES67 typically 1ms
# 1ms at 48kHz = 48 samples per packet
PTIME = 1.0


def get_local_ip():
    """Get the container's IP on the Docker network."""
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return SOURCE_IP


def build_sdp(origin_ip, session_id):
    """
    Build an SDP (RFC 4566) description for an AES67 stream.
    Conforms to AES67 Section 8 (Session Description).
    """
    sdp_lines = [
        "v=0",
        f"o=- {session_id} {session_id} IN IP4 {origin_ip}",
        f"s={STREAM_NAME}",
        f"c=IN IP4 {MULTICAST_ADDR}/32",
        "t=0 0",
        f"m=audio {RTP_PORT} RTP/AVP {PAYLOAD_TYPE}",
        f"i={CHANNELS} channels: {', '.join(f'Ch{i+1}' for i in range(CHANNELS))}",
        f"a=rtpmap:{PAYLOAD_TYPE} {ENCODING}/{SAMPLE_RATE}/{CHANNELS}",
        f"a=ptime:{PTIME}",
        f"a=ts-refclk:ptp=IEEE1588-2008:00-00-00-FF-FE-00-00-01:{PTP_DOMAIN}",
        "a=mediaclk:direct=0",
        f"a=recvonly",
    ]
    return "\r\n".join(sdp_lines) + "\r\n"


def build_sap_packet(origin_ip, sdp_body, msg_id_hash):
    """
    Build a SAP (RFC 2974) announcement packet.

    SAP Header (32 bits):
      - V (3 bits): version = 1
      - A (1 bit): address type = 0 (IPv4)
      - R (1 bit): reserved = 0
      - T (1 bit): message type = 0 (announcement)
      - E (1 bit): encryption = 0
      - C (1 bit): compressed = 0
      - Auth len (8 bits): 0
      - Message ID Hash (16 bits)
      - Originating Source (32 bits): IPv4 address
      - Payload type: "application/sdp\0"
      - Payload: SDP body
    """
    # Version=1, A=0 (IPv4), R=0, T=0 (announce), E=0, C=0
    # First byte: V(3)=001, A=0, R=0, T=0, E=0, C=0 = 0b00100000 = 0x20
    first_byte = 0x20
    auth_len = 0

    # Pack the origin IP as 4 bytes
    ip_parts = [int(x) for x in origin_ip.split(".")]

    header = struct.pack(
        "!BBH4B",
        first_byte,
        auth_len,
        msg_id_hash,
        *ip_parts,
    )

    payload_type = b"application/sdp\x00"
    payload = sdp_body.encode("utf-8")

    return header + payload_type + payload


def main():
    origin_ip = get_local_ip()
    session_id = int(time.time())
    print(f"[SAP] Origin IP: {origin_ip}", flush=True)
    print(f"[SAP] Announcing stream: {STREAM_NAME}", flush=True)
    print(f"[SAP] Multicast: {MULTICAST_ADDR}:{RTP_PORT}", flush=True)
    print(f"[SAP] Format: {ENCODING}/{SAMPLE_RATE}/{CHANNELS}", flush=True)

    sdp = build_sdp(origin_ip, session_id)
    print(f"[SAP] SDP:\n{sdp}", flush=True)

    # Generate a stable message ID hash from the SDP
    msg_id_hash = struct.unpack("!H", hashlib.md5(sdp.encode()).digest()[:2])[0]

    packet = build_sap_packet(origin_ip, sdp, msg_id_hash)

    # Create multicast UDP socket for SAP
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
    sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 32)

    # Optionally bind to specific interface
    sock.setsockopt(
        socket.IPPROTO_IP,
        socket.IP_MULTICAST_IF,
        socket.inet_aton(origin_ip),
    )

    print(f"[SAP] Sending announcements to {SAP_ADDR}:{SAP_PORT} every {SAP_INTERVAL}s",
          flush=True)

    try:
        while True:
            sock.sendto(packet, (SAP_ADDR, SAP_PORT))
            time.sleep(SAP_INTERVAL)
    except KeyboardInterrupt:
        print("[SAP] Shutting down", flush=True)
    finally:
        sock.close()


if __name__ == "__main__":
    main()
