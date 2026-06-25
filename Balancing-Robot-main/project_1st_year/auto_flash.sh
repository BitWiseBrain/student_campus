#!/bin/bash
# =============================================================================
#  VoxBot Auto-Flash & Monitor
#  
#  1. Waits for a healthy /dev/ttyUSB0
#  2. Compiles the firmware
#  3. Flashes at 115200 baud (most reliable for noisy USB)
#  4. Opens serial monitor to read diagnostic output
#
#  Usage: bash auto_flash.sh
#  Pre-req: Unplug and replug USB cable before running
# =============================================================================

PORT="/dev/ttyUSB0"
ARDUINO_CLI="/home/charlie/Downloads/idpl/bin/arduino-cli"
FQBN="esp32:esp32:esp32"
SKETCH="/home/charlie/Downloads/idpl/project_1st_year/Voxbot"

echo ""
echo "╔══════════════════════════════════════════════╗"
echo "║   VoxBot Auto-Flash & Diagnostic Monitor     ║"
echo "╚══════════════════════════════════════════════╝"
echo ""
echo "Step 1: Waiting for healthy $PORT..."
echo "  (If the port has I/O errors, unplug and replug the USB cable)"
echo ""

# Wait for healthy port (up to 2 minutes)
for i in $(seq 1 120); do
    if [ -e "$PORT" ] && stty -F "$PORT" 115200 2>/dev/null; then
        echo "  ✓ Port $PORT is healthy!"
        break
    fi
    if [ $((i % 10)) -eq 0 ]; then
        echo "  ... still waiting ($i/120)"
    fi
    sleep 1
done

# Verify port
if ! stty -F "$PORT" 115200 2>/dev/null; then
    echo "  ✗ Port still not healthy after 2 minutes. Exiting."
    exit 1
fi

echo ""
echo "Step 2: Compiling firmware..."
if ! $ARDUINO_CLI compile --fqbn "$FQBN" "$SKETCH/Voxbot.ino"; then
    echo "  ✗ Compilation failed!"
    exit 1
fi
echo "  ✓ Compiled successfully"

echo ""
echo "Step 3: Flashing..."
echo "  ┌─────────────────────────────────────────────┐"
echo "  │  HOLD the BOOT button on the ESP32 NOW!     │"
echo "  │  Then PRESS and RELEASE the EN/RST button   │"
echo "  │  RELEASE BOOT after 1 second                │"
echo "  └─────────────────────────────────────────────┘"
echo ""
echo "  Flashing will start in 5 seconds..."
sleep 5

# Try arduino-cli upload first (simpler)
if $ARDUINO_CLI upload --fqbn "$FQBN" --port "$PORT" "$SKETCH/Voxbot.ino" 2>&1; then
    echo "  ✓ Flash successful!"
else
    echo "  ✗ arduino-cli upload failed. Retrying with esptool at 115200..."
    
    # Find the compiled binary
    CACHE_DIR=$(find /home/charlie/.cache/arduino/sketches -name "Voxbot.ino.bin" -printf '%h\n' 2>/dev/null | head -1)
    ESPTOOL="/home/charlie/.arduino15/packages/esp32/tools/esptool_py/5.3.0/esptool"
    BOOT_APP="/home/charlie/.arduino15/packages/esp32/hardware/esp32/3.3.10/tools/partitions/boot_app0.bin"
    
    echo ""
    echo "  Hold BOOT + press EN/RST again, then release BOOT..."
    sleep 5
    
    $ESPTOOL --chip esp32 --port "$PORT" --baud 115200 \
        --before default-reset --after hard-reset \
        write-flash --flash-mode dio --flash-freq 80m --flash-size detect \
        0x1000 "${CACHE_DIR}/Voxbot.ino.bootloader.bin" \
        0x8000 "${CACHE_DIR}/Voxbot.ino.partitions.bin" \
        0xe000 "${BOOT_APP}" \
        0x10000 "${CACHE_DIR}/Voxbot.ino.bin"
    
    if [ $? -eq 0 ]; then
        echo "  ✓ Flash successful (esptool fallback)!"
    else
        echo "  ✗ Flash failed. Try:"
        echo "    1. Use a shorter/better USB cable"
        echo "    2. Unplug, replug, and run this script again"
        exit 1
    fi
fi

echo ""
echo "Step 4: Opening serial monitor (Ctrl+C to exit)..."
echo "  ─────────────────────────────────────────────────"
sleep 3

python3 -c "
import serial, sys
try:
    s = serial.Serial('$PORT', 115200, timeout=1)
    print('  ✓ Serial monitor connected')
    print('')
    while True:
        line = s.readline().decode('utf-8', errors='replace').strip()
        if line:
            print(line)
except KeyboardInterrupt:
    print('\\n  Monitor closed.')
except Exception as e:
    print(f'  Serial error: {e}')
    print('  The port may have gone into I/O error again.')
    print('  Unplug and replug the USB cable and run this script again.')
"
