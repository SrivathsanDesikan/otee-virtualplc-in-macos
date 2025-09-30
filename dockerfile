# Multi-arch base (works on arm64 or amd64); use --platform if needed
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

# Base packages + minimal desktop + VNC/noVNC + Firefox (deb, not snap)
RUN apt-get update \
 && apt-get upgrade -y \
 && apt-get install -y --no-install-recommends \
      software-properties-common ca-certificates sudo curl apt-utils\
      openbox xterm dbus-x11 xauth iproute2 netcat-openbsd \
      tigervnc-standalone-server tigervnc-common tigervnc-tools \
      novnc websockify nano chrony\
 && rm -rf /var/lib/apt/lists/*

# Firefox (deb variant via Mozilla Team PPA; avoids snap in containers)
RUN add-apt-repository -y ppa:mozillateam/ppa \
 && printf "Package: firefox*\nPin: release o=LP-PPA-mozillateam\nPin-Priority: 1001\n" \
      > /etc/apt/preferences.d/mozillateamppa \
 && apt-get update \
 && apt-get install -y --no-install-recommends firefox \
 && rm -rf /var/lib/apt/lists/*

# Install docker
RUN curl -fsSL https://get.docker.com -o install-docker.sh \
 && sh install-docker.sh \
 && rm install-docker.sh \
 && rm -rf /var/lib/apt/lists/*

# Create the desktop user (no password baked in)
ARG DESKTOP_USER=OTee
RUN useradd -ms /bin/bash "${DESKTOP_USER}" \
 && echo "${DESKTOP_USER} ALL=(ALL) NOPASSWD:ALL" >> /etc/sudoers

# Copy entrypoint
COPY --chmod=755 ./startup.sh /usr/local/bin/startup.sh

# Helpful but optional port exposure
EXPOSE 5901 6080

# Defaults (can be overridden at runtime)
ENV DESKTOP_USER=${DESKTOP_USER} \
    VNC_DISPLAY=:1 \
    VNC_GEOMETRY=1280x800 \
    VNC_DEPTH=24 \
    NOVNC_WEB_DIR=/usr/share/novnc \
    NOVNC_PORT=6080

ENTRYPOINT ["/usr/local/bin/startup.sh"]
CMD []