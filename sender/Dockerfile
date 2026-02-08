# =============================================================================
# AES67 Sender – GStreamer + PTP Master + SAP Announcer
# =============================================================================
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    # GStreamer core + plugins for RTP/audio
    gstreamer1.0-tools \
    gstreamer1.0-plugins-base \
    gstreamer1.0-plugins-good \
    gstreamer1.0-plugins-bad \
    # PTP daemon
    linuxptp \
    # Python for SAP announcer
    python3 \
    # Network utilities for debugging
    iproute2 \
    iputils-ping \
    tcpdump \
    net-tools \
    && rm -rf /var/lib/apt/lists/*

# Copy configuration and scripts
COPY ptp4l-master.conf        /etc/ptp/ptp4l-master.conf
COPY sap_announcer.py         /usr/local/bin/sap_announcer.py
COPY stream_from_external.sh  /usr/local/bin/stream_from_external.sh
COPY play_file.sh             /usr/local/bin/play_file.sh
COPY entrypoint.sh            /entrypoint.sh

RUN chmod +x /entrypoint.sh /usr/local/bin/sap_announcer.py \
             /usr/local/bin/stream_from_external.sh \
             /usr/local/bin/play_file.sh

EXPOSE 5004/udp 9875/udp 319/udp 320/udp 15004/udp

CMD ["/entrypoint.sh"]
