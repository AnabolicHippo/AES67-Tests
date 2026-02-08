# =============================================================================
# AES67 Receiver – PipeWire + PTP Slave
# =============================================================================
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive
ENV XDG_RUNTIME_DIR=/run/user/0
ENV DBUS_SESSION_BUS_ADDRESS=unix:path=/run/dbus/system_bus_socket

RUN apt-get update && apt-get install -y --no-install-recommends \
    # PipeWire and modules
    pipewire \
    pipewire-bin \
    pipewire-audio-client-libraries \
    # For pw-record, pw-dump, pw-cli, pw-cat, pw-top
    pipewire-bin \
    # WirePlumber session manager
    wireplumber \
    # PTP daemon
    linuxptp \
    # D-Bus (needed by PipeWire)
    dbus \
    # GStreamer (for alternative verification)
    gstreamer1.0-tools \
    gstreamer1.0-plugins-base \
    gstreamer1.0-plugins-good \
    gstreamer1.0-plugins-bad \
    # SoX for quick audio verification
    sox \
    # Network debugging
    iproute2 \
    iputils-ping \
    tcpdump \
    net-tools \
    # Python for verification scripts and monitor dashboard
    python3 \
    python3-gi \
    gir1.2-gstreamer-1.0 \
    gir1.2-gst-plugins-base-1.0 \
    && rm -rf /var/lib/apt/lists/*

# Create runtime directories
RUN mkdir -p /run/user/0 /run/dbus /data /monitor-data \
    && chmod 700 /run/user/0

# Copy configs and scripts
COPY ptp4l-slave.conf          /etc/ptp/ptp4l-slave.conf
COPY pipewire-aes67.conf       /etc/pipewire/pipewire-aes67.conf
COPY pipewire-aes67.conf.d/    /etc/pipewire/pipewire-aes67.conf.d/
COPY verify_stream.sh          /usr/local/bin/verify_stream.sh
COPY entrypoint.sh             /entrypoint.sh

# Copy monitor dashboard
COPY monitor/                  /usr/local/lib/aes67-monitor/

RUN chmod +x /entrypoint.sh /usr/local/bin/verify_stream.sh \
             /usr/local/lib/aes67-monitor/monitor.py

EXPOSE 5004/udp 9875/udp 319/udp 320/udp 8081/tcp

CMD ["/entrypoint.sh"]
