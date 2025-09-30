# Ubuntu Desktop with Firefox, VNC/noVNC, and Docker-in-Docker

This container provides a minimal Ubuntu 24.04 desktop environment with:
•	Firefox (pre-configured to start at app.otee.io)
•	TigerVNC and noVNC for remote desktop access
•	Docker-in-Docker (dind) for running containers inside

It allows you to connect either via a VNC client or directly in your browser, run GUI apps, and use Docker inside the container.


Use case

This setup is especially useful when virtualizing an OTee Virtual PLC on macOS 26.0+ with Docker Desktop 4.46.0 installed.


Accessing the desktop

Start the container and set a VNC password:

```bash
docker run -d \
  -p 5901:5901 \
  -p 6080:6080 \
  --privileged \
  --name otee-dind \
  -e USER_PASSWORD=<user_password:changeme> \
  -e VNC_PASSWORD=<vnc_password:changeme> \
  <image_name>
```

- Browser access: Open http://localhost:6080/vnc.html
- VNC client access: Connect to localhost:5901 using the same password


## Getting started with OTee

1.	Launch Firefox (opens automatically to app.otee.io).
2.	Sign in with your OTee account or sign up if you’re a new user.
3.	Create a Program and a Device inside OTee.
4.	Download and install the OTee agent inside this container using the provided install command, for example:

```bash
curl -X GET "https://app.otee.io/api/autoinstaller/static/as...."
```

The agent should install seamlessly inside the DinD environment.

### Notes

-   The VNC password must be provided at container startup (-e VNC_PASSWORD=...).
-   Docker runs inside the container (docker:dind setup). You can build and run OTee agents directly.
-   For advanced setup, please refer to the official OTee documentation for program and device creation.


## 🖼️ Screenshots & Usage

### OTee Virtual PLC
![OTee Virtual PLC setup progress](docs/img/otee-plc.png)

### Firefox Running
![Firefox on Ubuntu Desktop](docs/img/firefox-example.png)

### Docker in Action
![Docker CLI inside container](docs/img/docker-cli.png)


## ✨ Features

- Based on **Ubuntu 24.04** (multi-arch: `amd64` and `arm64`)
- Minimal desktop with **Openbox** window manager
- **Firefox (deb variant)** via Mozilla Team PPA (avoids Snap packages)
- **TigerVNC** and **noVNC** for remote desktop access  
  - VNC server on `:1` (default port 5901)  
  - noVNC web client served on port 6080  
- **Docker Engine** installed inside the container
- Non-root desktop user (`OTee` by default) with `sudo` and `docker` group access
- Ports exposed: `5901` (VNC) and `6080` (noVNC in browser)
- Lightweight, suitable for running GUI apps or remote dev


## 🛠️ Build

Clone the repo and build:

```bash
docker build -t otee-dind .
```

## 🚀 Run
With noVNC (browser access)

```bash
docker run -d \
  -p 5901:5901 \
  -p 6080:6080 \
  --privileged \
  --name otee-dind \
  -e USER_PASSWORD=<user_password:changeme> \
  -e VNC_PASSWORD=<vnc_password:changeme> \
  otee-dind
```
Then open:
👉 http://localhost:6080/vnc.html in your browser.
```bash
http://localhost:6080/vnc.html
```

## With VNC client

Connect a VNC viewer to:
```bash
vnc://localhost:5901
```

## 🔑 Environment Variables

You can override defaults at runtime:
|Variable        |   Default     |   Description                        |
|----------------|---------------|--------------------------------------|
|STD_USER        |   OTee        |   Desktop username                   |
|VNC_DISPLAY     |   :1          |   VNC display number                 |
|VNC_GEOMETRY    |   1280x800    |   Desktop resolution                 |
|VNC_DEPTH       |   24          |   Color depth                        |
|NOVNC_PORT      |   6080        |   noVNC web client port              |
|VNC_SERVER_PORT |   5901        |   Vnc server port                    |

```bash
docker run -d \
  -e VNC_GEOMETRY=1920x1080 \
  -p 6080:6080 -p 5901:5901 \
  -e STD_USER=<newuser>
  --privileged otee-dind
```

## 🐳 Running Docker Inside

The container includes Docker. To use it:
### 1.	Run the container with --privileged or mount the host’s Docker socket

```bash
docker run -d \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -p 6080:6080 -p 5901:5901 \
  otee-dind
```
### 2.	Switch to the desktop user:

```bash
su - OTee
```
### 3.	Run Docker commands without sudo:
```bash
docker ps
```
### 4.  Ensure enough resources (RAM/CPU) when running GUI workloads.
```bash
docker run -d \
  -p 6080:6080 -p 5901:5901 \
  --privileged \
  --shm-size=2g \
  otee-dind
```
## 📝 Notes
-   nano is included for quick file editing.
-   To add more desktop apps, install via apt-get.

## 📜 License
Licensed under the Apache License, Version 2.0.
You may obtain a copy of the License at:

http://www.apache.org/licenses/LICENSE-2.0