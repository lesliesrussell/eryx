# Greeting package

Run `M-x register-extension`, enter this directory, then press `e`.
`M-x greeting` increments a counter. Press `t` in `*Extensions*` to test it.
Disabling removes the owned command and mode. Re-enabling preserves the counter.
Use `reload-extension` after editing its source, and `persist-extension` to
stage startup configuration for review in your init file.

The manifest declares version `1.0.0`. `write-extension-lock` pins enabled
packages and their dependencies to relative directories, versions and SHA-256
file digests. `enable-locked-extensions` verifies the entire lock before enabling
anything; `persist-extension-lock` stages verified activation for restart.
