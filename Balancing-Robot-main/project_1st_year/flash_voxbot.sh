#!/bin/bash
# =============================================================================
#  VoxBot Flash Script — handles bootloader entry + reliable flashing
# =============================================================================
#
#  USAGE:
#    1. Unplug and replug the ESP32 USB cable
#    2. Run: bash flash_voxbot.sh
#    3. When prompted, hold BOOT + press EN/RST on the ESP32
#    4. The script will handle the rest
#
# =============================================================================

set -e

ARDUINO_CLI="/home/charlie/Downloads/idpl/bin/arduino-cli"
ESPTOOL="/home/charlie/.arduino15/packages/esp32/tools/esptool_py/5.3.0/esptool"
SKETCH_DIR="/home/charlie/Downloads/idpl/project_1st_year/Voxbot"
FQBN="esp32:esp32:esp32"
PORT="/dev/ttyUSB0"

echo ""
echo "╔══════════════════════════════════════════╗"
echo "║    VoxBot Firmware Flash Script          ║"
echo "╚══════════════════════════════════════════╝"
echo ""

# Step 1: Check port
echo "[1/5] Checking serial port..."
if [ ! -e "$PORT" ]; then
    echo "ERROR: $PORT not found."
    echo "  → Plug in the ESP32 USB cable and try again."
    exit 1
fi

if ! stty -F "$PORT" 115200 2>/dev/null; then
    echo "ERROR: $PORT has I/O error."
    echo "  → Unplug the USB cable, wait 5 seconds, plug it back in."
    exit 1
fi
echo "  ✓ $PORT is healthy"

# Step 2: Compile
echo ""
echo "[2/5] Compiling firmware..."
$ARDUINO_CLI compile --fqbn $FQBN "$SKETCH_DIR/Voxbot.ino"
echo "  ✓ Compilation successful"

# Step 3: Bootloader entry
echo ""
echo "[3/5] ══════════════════════════════════════"
echo "       PUT ESP32 IN BOOTLOADER MODE NOW"
echo "       ──────────────────────────────────"
echo "       1. Hold down the BOOT button"
echo "       2. Press and release the EN/RST button"
echo "       3. Release BOOT after 1 second"
echo "       ══════════════════════════════════════"
echo ""
read -p "       Press ENTER when ready to flash..."

# Step 4: Flash
echo ""
echo "[4/5] Flashing firmware at 115200 baud..."
SKETCH_CACHE=$(find /home/charlie/.cache/arduino/sketches -name "Voxbot.ino.bin" -printf '%h\n' 2>/dev/null | head -1)
BOOT_APP="/home/charlie/.arduino15/packages/esp32/hardware/esp32/3.3.10/tools/partitions/boot_app0.bin"

$ESPTOOL \
    --chip esp32 \
    --port "$PORT" \
    --baud 115200 \
    --before default-reset \
    --after hard-reset \
    write-flash \
    --flash-mode dio \
    --flash-freq 80m \
    --flash-size detect \
    0x1000 "${SKETCH_CACHE}/Voxbot.ino.bootloader.bin" \
    0x8000 "${SKETCH_CACHE}/Voxbot.ino.partitions.bin" \
    0xe000 "${BOOT_APP}" \
    0x10000 "${SKETCH_CACHE}/Voxbot.ino.bin"

echo ""
echo "  ✓ Flash complete!"

# Step 5: Serial monitor
echo ""
echo "[5/5] Opening serial monitor (press Ctrl+C to exit)..."
sleep 2
python3 -c "
import serial, sys, time
try:
    s = serial.Serial('$PORT', 115200, timeout=1)
    print('  ✓ Serial monitor connected. Watching output...')
    print('  ─────────────────────────────────────────────')
    while True:
        line = s.readline().decode('utf-8', errors='replace').strip()
        if line:
            print(line)
except KeyboardInterrupt:
    print('\n  Serial monitor closed.')
except Exception as e:
    print(f'  Serial error: {e}')
"
