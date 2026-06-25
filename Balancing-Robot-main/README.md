# VoxBot — Self-Balancing Robot Control System

VoxBot is a self-balancing two-wheeled robot powered by an **ESP32** microcontroller. It can be controlled in real-time via a **React dashboard**, **manual button commands**, **typed NLP text**, or **voice commands** — all routed over WebSocket and Bluetooth Low Energy (BLE).

---

## System Architecture

```
┌────────────────────────────────────────────────────────────────┐
│                  React Dashboard (Frontend)                    │
│           http://localhost:8000  —  "soft white" UI            │
└───────────────────────────┬────────────────────────────────────┘
                            │ WebSocket  ws://localhost:8765
                            ▼
┌────────────────────────────────────────────────────────────────┐
│                   Python Backend (main.py)                     │
│  ┌─────────────┐  ┌──────────────┐  ┌───────────────────────┐ │
│  │  WS Server  │  │  HTTP Server │  │     BLE Client        │ │
│  │  port 8765  │  │  port 8000   │  │  bleak → "VoxBot"     │ │
│  └─────────────┘  └──────────────┘  └───────────────────────┘ │
│  ┌─────────────────────────────────────────────────────────┐   │
│  │  Voice Pipeline: VAD Recorder → Whisper STT → NLP      │   │
│  └─────────────────────────────────────────────────────────┘   │
└───────────────────────────┬────────────────────────────────────┘
                            │ BLE (Write / Notify)
                            ▼
┌────────────────────────────────────────────────────────────────┐
│                    ESP32 Firmware (Voxbot.ino)                 │
│   Core 0: BLE Server + 5Hz Telemetry Task                     │
│   Core 1: 200Hz Angle PID + Complementary Filter              │
│   Motors: DRV8833 PWM  |  IMU: MPU6050 I²C                   │
└────────────────────────────────────────────────────────────────┘
```

---

## Directory Structure

```
project_1st_year/
├── Voxbot/
│   ├── Voxbot.ino              # ESP32 firmware (dual-core FreeRTOS)
│   └── diagnostic_test.h       # Compile-time diagnostic mode flag
└── idpl/                       # Desktop control system
    ├── main.py                 # Main orchestrator & thread manager
    ├── run.sh                  # One-shot startup script
    ├── requirements.txt        # Python dependencies
    ├── dashboard.html          # Standalone fallback dashboard (no build needed)
    ├── ble_diag.py             # Standalone BLE diagnostic tool
    ├── ble/
    │   └── client.py           # Bleak BLE client (thread-safe)
    ├── nlp/
    │   └── pipeline.py         # Regex intent classification pipeline
    ├── server/
    │   ├── http_server.py      # FastAPI/Uvicorn — serves React dist or dashboard.html
    │   └── ws_server.py        # WebSocket server — telemetry + command routing
    ├── stt/
    │   ├── recorder.py         # VAD-gated audio recorder (sounddevice)
    │   └── transcriber.py      # Faster-Whisper wrapper (tiny.en model)
    └── frontend/               # Vite + React dashboard source
        ├── src/
        │   ├── App.jsx         # Main dashboard component & chart logic
        │   ├── App.css         # Soft-white editorial theme
        │   └── main.jsx
        └── dist/               # Built production files (served by HTTP server)
```

---

## Hardware

| Component | Details |
|---|---|
| Microcontroller | ESP32 Dev Module (dual-core Xtensa LX6) |
| IMU / Sensor | MPU6050 (I²C at 400kHz, SDA=21, SCL=22) |
| Motor Driver | DRV8833 (dual H-bridge, 20kHz PWM) |
| Motors | N20 600 RPM gear motors (no encoders) |
| Left Motor | IN1=GPIO25 (FWD), IN2=GPIO26 (REV) |
| Right Motor | IN3=GPIO27 (FWD), IN4=GPIO14 (REV) |

---

## ESP32 Firmware (`Voxbot.ino`)

### Overview

Firmware v2.0 — encoder-free single-loop angle PID on a dual-core FreeRTOS build.

- **Core 0** handles BLE advertising, accepting write commands, and broadcasting 5Hz telemetry notifications.
- **Core 1** runs the 200Hz balance control loop.

### Balance Control Loop (200Hz — Core 1)

Each 5ms tick runs the following pipeline:

1. **Timing gate** — busy-waits until exactly 5ms since the last tick (`esp_timer_get_time`)
2. **Queue drain** — reads any new `DriveCommand` structs from the FreeRTOS inter-core queue, keeps the freshest
3. **IMU read** — single 14-byte I²C burst: `ACCEL(6) + TEMP(2) + GYRO(6)` from the MPU6050
4. **Complementary filter** — fuses gyro integration with accelerometer `atan2` angle:
   ```
   cfAngle = 0.95 × (cfAngle + gy × dt) + 0.05 × atan2(ax, az)
   ```
5. **Fall detection** — cuts motors and resets PID if `|pitch| > 40°`
6. **Angle PID** — computes raw PWM from the error between setpoint and measured pitch
7. **Deadband** — floors PWM to 15 to overcome N20 gearbox stiction; hard ceiling at 200
8. **Turn mixing** — adds/subtracts a differential offset for left/right turning
9. **Motor drive** — writes to DRV8833 via LEDC hardware PWM (compatible with ESP32 Arduino core v2 and v3)

### Lean-to-Move Locomotion

The robot has **no encoders**. Locomotion is achieved by shifting the balance setpoint:

```
angleSetpoint = BALANCE_ANGLE_DEG + (linearVelocity × MAX_LEAN_DEG)
```

`DRIVE_FORWARD` sets `linearVelocity = +0.5` → setpoint shifts to `+1.75°` → robot leans forward → physics drives wheels forward.

### PID Tuning Constants

| Parameter | Value | Notes |
|---|---|---|
| `ANGLE_KP` | 22.0 | Proportional gain |
| `ANGLE_KI` | 0.6 | Integral gain |
| `ANGLE_KD` | 1.8 | Derivative gain (primary brake — no speed feedback) |
| `ANGLE_I_CLAMP` | 60.0 | Anti-windup integral clamp |
| `BALANCE_ANGLE_DEG` | 0.0° | Trim in ±0.2° steps until idle drift stops |
| `MAX_LEAN_DEG` | 3.5° | Max setpoint shift at full speed |
| `FALL_ANGLE_DEG` | 40.0° | Motor cut threshold |
| `PWM_DEADBAND_MIN` | 15 | Jump-start PWM (gearbox stiction) |
| `PWM_MAX` | 200 | Hard ceiling |
| `CF_ALPHA` | 0.95 | Complementary filter weight (gyro bias) |

### MPU6050 Configuration

| Register | Value | Effect |
|---|---|---|
| `PWR_MGMT` | 0x00 | Wake from sleep |
| `SMPLRT_DIV` | 0x04 | 200Hz sample rate (1kHz / 5) |
| `CONFIG` (DLPF) | 0x04 | 21Hz accel / 20Hz gyro bandwidth — removes motor vibration noise |
| `GYRO_CFG` | 0x00 | ±250°/s full-scale (131 LSB/°/s) |
| `ACCEL_CFG` | 0x00 | ±2g full-scale (16384 LSB/g) |

### Fallback Direct-Drive Mode

If the MPU6050 fails to initialize, the firmware starts `Task_DirectDrive` on Core 1 instead of the PID loop. BLE commands still drive the motors at a fixed PWM of 120 — no balancing, but the robot remains responsive.

### BLE Interface

| Item | Value |
|---|---|
| Device Name | `VoxBot` |
| Service UUID | `4fafc201-1fb5-459e-8fcc-c5c9c331914b` |
| Command Characteristic UUID | `beb5483e-36e1-4688-b7f5-ea07361b26a8` (WRITE / WRITE_NR) |
| Status Characteristic UUID | `1c95d5e3-d8f7-413a-bf3d-7a2e5d7be87e` (NOTIFY) |
| Telemetry format | `P:+1.23,W:+045` (pitch °, base PWM) |
| Telemetry rate | 5Hz |

#### Accepted BLE Command Strings (UTF-8, plain text)

| Command | Effect |
|---|---|
| `DRIVE_FORWARD` | Lean forward at 50% speed |
| `DRIVE_BACKWARD` | Lean backward at 50% speed |
| `TURN_LEFT` | Counterclockwise spin at 50% |
| `TURN_RIGHT` | Clockwise spin at 50% |
| `STOP` | Zero all velocities |
| `SPEED:0.75` | Custom forward speed (float ±1.0) |
| `TURN:-0.4` | Custom turn rate (float ±1.0) |

---

## Python Backend

### `main.py` — Orchestrator

Launches all subsystems as daemon threads and the HTTP server on the main thread:

| Thread | Purpose |
|---|---|
| `t_ble` | Runs the BLE asyncio loop — scans, connects, handles telemetry |
| `t_ws` | Runs the WebSocket server asyncio loop — bridges dashboard ↔ BLE |
| `t_voice` | Voice recognition loop — VAD → Whisper → NLP → BLE |
| `t_uptime` | Increments `state.uptime` every second |
| Main thread | Uvicorn HTTP server on port 8000 |

**`SharedState`** is a thread-safe dataclass holding all live telemetry:

```python
pitch, pwm, uptime, last_cmd, last_intent, last_confidence,
last_raw_text, last_vel_extracted, ble_connected, voice_active
```

All access is guarded by `threading.Lock`.

---

### `ble/client.py` — BLE Client

Uses [Bleak](https://github.com/hbldh/bleak) for cross-platform BLE.

**Architecture:**
- Owns a dedicated `asyncio` event loop running in `t_ble`.
- All `bleak` calls happen exclusively on this loop (Bleak requirement).
- External threads (voice, WS) call `send_command_threadsafe()` which uses `asyncio.run_coroutine_threadsafe()` to safely schedule work on the BLE loop and block with a 3-second timeout.

**Behavior:**
- Scans for a device named `VoxBot` with a 10-second timeout.
- On connection, subscribes to the Status characteristic for telemetry notifications.
- Parses firmware telemetry `"P:+1.23,W:+045"` → updates `state.pitch` and `state.pwm`.
- On disconnect, issues a `STOP` command and immediately resumes advertising (firmware-side).
- Auto-reconnects continuously — dashboard works without BLE.

---

### `server/ws_server.py` — WebSocket Server

Runs on `ws://localhost:8765`. For each connected dashboard client, runs two concurrent async tasks:

- **`send_loop`**: broadcasts full state JSON at 10Hz (every 100ms):
  ```json
  { "pitch": 1.2, "pwm": 45, "uptime": 12.3, "last_cmd": "...",
    "last_intent": "DRIVE_FORWARD", "last_confidence": 0.92,
    "last_raw_text": "go forward", "last_vel_extracted": 0.5,
    "ble_connected": true, "voice_active": false }
  ```
- **`recv_loop`**: handles commands from the dashboard:
  - `VOICE_TOGGLE` → toggles `state.voice_active`
  - `NLP_TEXT` + `text` → runs NLP pipeline, sends BLE command
  - `SPEED` + `val` → sends `SPEED:x.xx` to robot
  - `DRIVE_FORWARD`, `TURN_LEFT`, `STOP`, etc. → forwarded directly to BLE

---

### `server/http_server.py` — HTTP Server

FastAPI + Uvicorn on `http://localhost:8000`.

- If `frontend/dist/` exists (built React app), serves it as a static SPA.
- Falls back to serving the standalone `dashboard.html` if no dist is present.
- All unknown routes serve `index.html` (SPA client-side routing).

---

### `nlp/pipeline.py` — NLP Pipeline

Lightweight regex-based intent classifier. No ML model required.

**Intent matching (priority order):**

| Keywords | Intent | Confidence |
|---|---|---|
| stop, halt, pause, freeze, brake | `STOP` | 0.92 |
| turn left, rotate left, left | `TURN_LEFT` | 0.92 |
| turn right, rotate right, right | `TURN_RIGHT` | 0.92 |
| back, backward, reverse | `DRIVE_BACKWARD` | 0.92 |
| forward, ahead, go straight, advance | `DRIVE_FORWARD` | 0.92 |
| *(no match)* | `STOP` | 0.35 |

- Optionally extracts a numeric speed value from text (e.g. `"go forward at 0.8"`).
- Returns `ble_payload` string matching firmware's `parseCommand()` exactly.
- Commands with confidence < 50% are **not** sent to the robot (prevents Whisper hallucination spam).

---

### `stt/recorder.py` — VAD Audio Recorder

Microphone recorder with Voice Activity Detection (VAD) using `sounddevice` at 16kHz.

**State machine per utterance:**

```
WAITING → (RMS > threshold) → SPEAKING → (700ms silence) → EMIT
```

**Safeguards:**
- **Minimum speech duration**: < 15 chunks (≈450ms) → discarded as noise
- **Maximum recording duration**: 5 seconds hard cap
- **`stop_flag` callback**: checked every ~30ms so recording aborts instantly when voice is toggled off
- RMS energy threshold: `0.05` (tunable)

### `stt/transcriber.py` — Whisper Transcriber

Wraps [faster-whisper](https://github.com/guillaumekln/faster-whisper) with the `tiny.en` model for fast, local speech-to-text transcription. The model is loaded once at startup and reused for all subsequent transcriptions.

---

## Frontend — React Dashboard

Built with **Vite + React**. Editorial "soft white" aesthetic.

**Features:**
- Live telemetry charts (pitch angle, motor PWM) updating at 10Hz
- Connection status badge (BLE connected / disconnected)
- Manual control buttons: Forward, Backward, Left, Right, Stop
- Voice toggle button (activates/deactivates microphone pipeline)
- NLP text input — type any natural-language command
- Status log showing last command, intent, confidence, and raw voice text

---

## Quickstart

### Prerequisites

- Python 3.10+
- Node.js & npm (for React frontend build)
- PortAudio (Linux): `sudo apt-get install portaudio19-dev`
- Arduino IDE with ESP32 core installed (for flashing firmware)

### 1. Flash the Firmware

1. Open `project_1st_year/Voxbot/Voxbot.ino` in Arduino IDE.
2. Select board: **ESP32 Dev Module**.
3. Flash to the ESP32. On power-on, the robot advertises as `VoxBot`.

### 2. Run the Desktop Control System

**Quickest method — using `run.sh`:**

```bash
cd project_1st_year/idpl/
chmod +x run.sh
./run.sh
```

**Manual method (recommended — uses the virtual environment):**

```bash
cd project_1st_year/idpl/

# Build the React frontend (first time only)
cd frontend && npm install && npm run build && cd ..

# Install Python deps into the venv
venv/bin/pip install -r requirements.txt

# Launch with unbuffered output
venv/bin/python -u main.py
```

### 3. Access the Dashboard

The browser opens automatically at **http://localhost:8000**.

Power on the robot. The backend will find and connect to `VoxBot` automatically. Once connected, live pitch and PWM telemetry streams to the dashboard.

---

## Startup Log Reference

```
╔══════════════════════════════════════════════╗
║   VoxBot Control System — Starting...       ║
╚══════════════════════════════════════════════╝

[INIT] Loading NLP pipeline...
[NLP]  Pipeline ready — pattern-matching for robot commands
[BLE]  Starting BLE scan thread (looking for 'VoxBot')...
[STT]  Loading Whisper tiny.en model...
[BLE]  Scanning for VoxBot...
[STT]  Whisper ready — voice features available.
[WS]   WebSocket server starting on ws://localhost:8765
[STT]  Voice thread started.
[HTTP] Dashboard at http://localhost:8000
[MAIN] All systems nominal. Opening browser...

[BLE]  Connected!
[BLE]  Subscribed to telemetry notifications.
```

---

## BLE Diagnostic Tool

Run `ble_diag.py` independently to verify firmware connectivity without starting the full backend:

```bash
venv/bin/python ble_diag.py
```

This scans for `VoxBot`, connects, reads the service/characteristics, and streams raw telemetry notifications to the terminal.

---

## PID Tuning Guide (Step-by-Step)

1. **Set** `Kp=20, Ki=0, Kd=0`. Hold the robot in your hand and verify motors react to tilt direction. Increase `Kp` until the robot weakly attempts to balance.
2. **Increase `Kd`** until oscillation damps out. Target: `Kd ≈ Kp × 0.08–0.12`.
3. **Add `Ki`** only if the robot drifts slowly at rest. Start at `0.3`, never exceed `2.0` without tuning `ANGLE_I_CLAMP`.
4. **Trim `BALANCE_ANGLE_DEG`** in ±0.2° steps until the robot stands without drifting in either direction.

> **Axis check first:** With the robot held upright, confirm in Serial Monitor that leaning forward gives a **positive** pitch value. If reversed, swap `imu.ax`/`imu.az` or negate `imu.gy` in the complementary filter.

---

## Python Dependencies

| Package | Purpose |
|---|---|
| `bleak` | BLE communication (asyncio) |
| `websockets` | WebSocket server |
| `fastapi` + `uvicorn` | HTTP server serving the dashboard |
| `faster-whisper` | Local Whisper STT (tiny.en model) |
| `sounddevice` | Microphone audio capture |
| `numpy` | Audio signal processing (RMS VAD) |
| `pyttsx3` | Text-to-speech (optional feedback) |

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| `ModuleNotFoundError: bleak` | Run `venv/bin/pip install -r requirements.txt` |
| BLE not finding `VoxBot` | Ensure robot is powered on and not already connected to another device |
| `[STT] Voice features disabled` | Install PortAudio: `sudo apt-get install portaudio19-dev`, then reinstall `sounddevice` |
| Dashboard blank / no telemetry | Check WebSocket at `ws://localhost:8765` — ensure `main.py` is running |
| Robot doesn't balance | Run BLE diagnostic, verify pitch sign convention, re-tune PID from Step 1 |
| Port 8000 already in use | Kill the old process: `fuser -k 8000/tcp` |
| MPU6050 not found (firmware) | Check I²C wiring (SDA=21, SCL=22), verify 3.3V power to MPU6050 |