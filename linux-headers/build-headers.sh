#!/bin/bash
# Build linux-headers package for OrangePi RISC-V

set -e

KERNEL_SRC="$1"

if [ -z "$KERNEL_SRC" ]; then
    echo "Usage: $0 /path/to/kernel/source"
    exit 1
fi

cd "$KERNEL_SRC"

# Check if kernel is built
if [ ! -f "Module.symvers" ]; then
    echo "Error: Kernel not built. Module.symvers not found."
    echo "Please build the kernel first:"
    echo "  cd $KERNEL_SRC"
    echo "  make -j\$(nproc)"
    echo "  make modules -j\$(nproc)"
    exit 1
fi

# Get kernel information
KERNEL_VERSION=$(make kernelversion)
KERNEL_RELEASE=$(cat include/config/kernel.release 2>/dev/null || uname -r)
ARCH="riscv64"

echo "Building headers package for:"
echo "  Kernel version: $KERNEL_VERSION"
echo "  Kernel release: $KERNEL_RELEASE"
echo "  Architecture:   $ARCH"
echo ""

# Create package directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG_DIR="/tmp/linux-headers-${KERNEL_RELEASE}"
HEADERS_DIR="${PKG_DIR}/usr/src/linux-headers-${KERNEL_RELEASE}"

# Clean up
rm -rf "$PKG_DIR"
mkdir -p "$HEADERS_DIR"
mkdir -p "${PKG_DIR}/DEBIAN"
mkdir -p "${PKG_DIR}/lib/modules/${KERNEL_RELEASE}"

echo "Copying kernel build files..."

# Core build files
cp -a .config "$HEADERS_DIR/"
cp -a Module.symvers "$HEADERS_DIR/"
cp -a System.map "$HEADERS_DIR/"
cp -a Makefile "$HEADERS_DIR/"

# Headers
echo "Copying include files..."
cp -a include "$HEADERS_DIR/"

# Architecture-specific files (RISC-V)
echo "Copying RISC-V architecture files..."
mkdir -p "$HEADERS_DIR/arch"
cp -a arch/riscv "$HEADERS_DIR/arch/"

# Build scripts
echo "Copying build scripts..."
cp -a scripts "$HEADERS_DIR/"

# Build scripts host programs...
echo "Building scripts host programs..."
cd "$HEADERS_DIR"

# Disable Rust to avoid unnecessary dependencies
if grep -q "CONFIG_RUST=y" .config; then
    echo "  Disabling Rust support (not needed for most modules)..."
    sed -i 's/CONFIG_RUST=y/# CONFIG_RUST is not set/' .config
    sed -i '/CONFIG_RUSTC_VERSION_TEXT/d' .config
    sed -i '/CONFIG_BINDGEN_VERSION_TEXT/d' .config
    sed -i '/CONFIG_RUST_/d' .config

    # Regenerate auto.conf without Rust
    cd "$KERNEL_SRC"
    make LOCALVERSION=-ky oldconfig >/dev/null 2>&1 || true
    cd "$HEADERS_DIR"
fi

# Build only essential scripts (skip Rust)
make -C scripts basic || make -C scripts || true

cd "$KERNEL_SRC"

# Copy kernel Makefile
mkdir -p "$HEADERS_DIR/kernel"
cp -a kernel/Makefile "$HEADERS_DIR/kernel/" || true

# Copy module linker script if exists
mkdir -p "$HEADERS_DIR/arch/riscv/kernel"
cp arch/riscv/kernel/module.lds "$HEADERS_DIR/arch/riscv/kernel/" 2>/dev/null || true

# Copy Kbuild infrastructure
echo "Copying Kbuild files..."
find . -name "Kbuild" -o -name "Kconfig*" | while read file; do
    dir="$HEADERS_DIR/$(dirname $file)"
    mkdir -p "$dir"
    cp -a "$file" "$dir/" 2>/dev/null || true
done

# Copy tools if needed
if [ -d "tools/objtool" ]; then
    echo "Copying objtool..."
    mkdir -p "$HEADERS_DIR/tools"
    cp -a tools/objtool "$HEADERS_DIR/tools/" || true
fi

# TODO: this below doesn't work, needs fixing up
# Create symlink
echo "Creating module build symlink..."
cd "${PKG_DIR}/lib/modules/${KERNEL_RELEASE}"
ln -s /usr/src/linux-headers-${KERNEL_RELEASE} build

# Create control file
echo "Creating DEBIAN control file..."
cat > "${PKG_DIR}/DEBIAN/control" << EOF
Package: linux-headers-${KERNEL_RELEASE}
Version: ${KERNEL_VERSION}-1
Section: kernel
Priority: optional
Architecture: ${ARCH}
Depends: make, gcc, libc6-dev, bc, bison, flex
Provides: linux-headers
Maintainer: OrangePi RISC-V Community <community@orangepi.org>
Description: Linux kernel headers for ${KERNEL_RELEASE}
 This package provides kernel headers and build infrastructure
 for compiling kernel modules on OrangePi RISC-V systems.
 .
 These headers match the running kernel exactly and enable:
  - Manual compilation of kernel modules
  - DKMS (Dynamic Kernel Module Support)
  - Building out-of-tree drivers
 .
 Architecture: RISC-V 64-bit
EOF

# Copy postinst script
cp "$SCRIPT_DIR/DEBIAN/postinst" "${PKG_DIR}/DEBIAN/"
chmod +x "${PKG_DIR}/DEBIAN/postinst"

# Build package
echo "Building .deb package..."
cd /tmp
dpkg-deb --build "linux-headers-${KERNEL_RELEASE}"

# Move to script directory
mv "linux-headers-${KERNEL_RELEASE}.deb" "$SCRIPT_DIR/"

echo ""
echo "=== Package built successfully ==="
echo "Package: $SCRIPT_DIR/linux-headers-${KERNEL_RELEASE}.deb"
echo ""
echo "Install with:"
echo "  sudo dpkg -i $SCRIPT_DIR/linux-headers-${KERNEL_RELEASE}.deb"
