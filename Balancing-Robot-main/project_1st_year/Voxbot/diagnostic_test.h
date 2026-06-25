// ============================================================================
//  VoxBot Diagnostic Header — included ONLY for serial debug logging
//  This adds zero-overhead diagnostic prints that can be enabled/disabled
//  via a single #define.  When DIAG_MODE is 1, the balance loop prints
//  raw IMU values, computed angles, PID terms, and motor outputs every
//  200ms so you can diagnose exactly what's wrong without touching the
//  core algorithm.
// ============================================================================

#ifndef VOXBOT_DIAGNOSTIC_H
#define VOXBOT_DIAGNOSTIC_H

// Set to 1 to enable verbose diagnostic prints (every 200ms)
// Set to 0 for normal operation (silent balance loop)
#define DIAG_MODE 1

// Diagnostic print interval — prints every N balance ticks (200Hz / 40 = 5Hz)
#define DIAG_PRINT_EVERY 40

#endif // VOXBOT_DIAGNOSTIC_H
