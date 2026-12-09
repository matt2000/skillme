# List available recipes
default:
    @just --list

# Build release binary into dist/skillme
make:
    mkdir -p dist .nimcache
    nim c -d:release --hints:off --nimcache:.nimcache -o:dist/skillme src/skillme.nim

# Build debug binary into dist/skillme
debug:
    mkdir -p dist .nimcache
    nim c --hints:off --nimcache:.nimcache -o:dist/skillme src/skillme.nim

# Build and run install.sh (pass optional args, e.g. `just install --skills`)
install *ARGS: make
    ./install.sh {{ARGS}}

# Build and run all unit, integration, CLI, and installer tests
test: make
    #!/usr/bin/env bash
    set -euo pipefail
    mkdir -p tests/bin .nimcache
    for t in tests/test_*.nim; do
        name=$(basename "$t" .nim)
        echo "=== Compiling $name ==="
        nim c --hints:off --nimcache:.nimcache -p:src -o:"tests/bin/$name" "$t"
        echo "=== Running $name ==="
        "tests/bin/$name"
    done
    echo "=== Running test_install_sh.sh ==="
    bash tests/test_install_sh.sh
    echo "=== Running test_pre_push_hook.sh ==="
    bash tests/test_pre_push_hook.sh

# Remove build artifacts, caches, and compiled test binaries
clean:
    rm -rf dist .nimcache tests/bin
