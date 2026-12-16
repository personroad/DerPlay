// SPDX-License-Identifier: GPL-3.0-or-later
// Build133 native candidate only. A module-wide import retains the original
// source unit's unqualified names without duplicating nominal types or runtime state.
@_exported import DerPlayNativeBoundary
#if DERPLAY_NATIVE_ENGINE_PRESENT
@_exported import CarWithinNativeUnit
#endif
