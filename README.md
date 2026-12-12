# backlight

Linux brightness control for kernel backlight devices and external DDC/CI monitors. The Zig module is named `backlight`.

## Build and test

Use Zig 0.17.0, pkg-config and libdbus development files. The package resolves the sibling [display](../display/README.md) and [logind](../logind/README.md) packages. Run these commands from this directory.

```sh
zig build
zig build test
zig build probe
zig build probe -- /absolute/path/to/libddcutil.so.5
```

The probe discovers displays and reads their current levels. Tests use temporary sysfs fixtures and a test shared library and require no display hardware, logind service, or installed libddcutil.

## Zig API

Import the `backlight` and `display` Zig modules. Call `display.scan` to obtain a `display.BrightnessTarget`, then pass it to `read`, `setRaw`, or `setPercent` on `Backlight{ .io = io }`. When using custom sysfs paths, pass the same `display.Paths` to discovery and to `Backlight.options.paths`. Rescan after hotplug to obtain the current targets.

A level reports the raw current and maximum values. Panel levels also include the driver's `actual_brightness` when available. A successful write call returns one of three verification outcomes.

- `confirmed` includes the read-back level matching the requested raw value.
- `different` includes the observed level when the read-back value differs.
- `unverified` includes the read-back error after the backend accepted the write.

Calls are synchronous. Use a worker thread for DDC in a graphical application.

## Backends

- Panel reads use the kernel backlight driver. Writes default to logind's `SetBrightness` on the caller's session. The caller can supply a session object path, select `.direct` with sysfs write permission, or choose `.disabled`.
- DDC validates the DRM connector, I²C bus number and base EDID before addressing VCP brightness code `0x10`. It requires access to the relevant I²C device and monitor support for DDC/CI.
- DDC loads `libddcutil.so.5` on demand and checks its symbols and version (2.2.6 or later within 2.x). Set `ddc_library_path` to an absolute path when the library is outside the loader's search path, or set `enable_ddc = false` for panel-only use. The library stays loaded for the process lifetime and its calls are serialized.
