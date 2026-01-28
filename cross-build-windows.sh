#!/bin/bash
#
# Cross-compile whatsapp-rust from Linux to Windows
#
# Prerequisites:
#   Ubuntu/Debian: sudo apt install mingw-w64
#   Fedora: sudo dnf install mingw64-gcc
#   Arch: sudo pacman -S mingw-w64-gcc
#
# Usage:
#   ./cross-build-windows.sh          # Build for Windows x64
#   ./cross-build-windows.sh --clean  # Clean before building
#

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

TARGET="x86_64-pc-windows-gnu"
CLEAN=false

# Parse arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        --clean|-c)
            CLEAN=true
            shift
            ;;
        --target|-t)
            TARGET="$2"
            shift 2
            ;;
        *)
            echo "Unknown option: $1"
            exit 1
            ;;
    esac
done

echo -e "${CYAN}"
cat << 'EOF'
    _      ____    __    _____ ____ __ __
   | | /| / / /__ / /__/ ___// __// // /
   | |/ |/ / / _ \/ __/\__ \/ _/ / _  /
   |__/|__/_/\___/\__//___/___//_//_/

   WhatsApp-Rust Cross-Compilation Script
EOF
echo -e "   Target: $TARGET${NC}"
echo ""

# ============== Preflight Checks ==============
echo -e "${YELLOW}[1/5] Checking prerequisites...${NC}"

# Check Rust
if ! command -v rustup &> /dev/null; then
    echo -e "${RED}ERROR: Rust not installed. Install from https://rustup.rs${NC}"
    exit 1
fi
echo -e "  ${GREEN}* Rust is installed${NC}"

# Install target if needed
if ! rustup target list --installed | grep -q "$TARGET"; then
    echo -e "  ${YELLOW}* Installing target: $TARGET${NC}"
    rustup target add "$TARGET"
fi
echo -e "  ${GREEN}* Target $TARGET is available${NC}"

# Check for MinGW (for GNU target)
if [[ "$TARGET" == *"-gnu" ]]; then
    if ! command -v x86_64-w64-mingw32-gcc &> /dev/null; then
        echo -e "${YELLOW}WARNING: MinGW not found. Install with:${NC}"
        echo "  Ubuntu/Debian: sudo apt install mingw-w64"
        echo "  Fedora: sudo dnf install mingw64-gcc"
        echo "  Arch: sudo pacman -S mingw-w64-gcc"
        echo ""
        echo "Attempting build anyway (may fail at linking)..."
    else
        echo -e "  ${GREEN}* MinGW toolchain is available${NC}"
    fi
fi

# ============== Clean (Optional) ==============
if [ "$CLEAN" = true ]; then
    echo -e "${YELLOW}[2/5] Cleaning previous build...${NC}"
    cargo clean
    echo -e "  ${GREEN}* Clean completed${NC}"
else
    echo -e "${CYAN}[2/5] Skipping clean (use --clean to enable)${NC}"
fi

# ============== Build ==============
echo -e "${YELLOW}[3/5] Building release binary...${NC}"
echo -e "  ${CYAN}* This may take several minutes on first build${NC}"

export RUSTFLAGS="-C target-feature=+crt-static"

START_TIME=$(date +%s)

cargo build --release --target "$TARGET"

END_TIME=$(date +%s)
DURATION=$((END_TIME - START_TIME))

echo -e "  ${GREEN}* Build completed in ${DURATION}s${NC}"

# ============== Prepare Distribution ==============
echo -e "${YELLOW}[4/5] Preparing distribution...${NC}"

ARCH=$(echo "$TARGET" | cut -d'-' -f1)
DIST_DIR="./dist/windows-$ARCH"
RELEASE_DIR="./target/$TARGET/release"

mkdir -p "$DIST_DIR"

# Copy executables
COPIED=0
for exe in "$RELEASE_DIR"/*.exe; do
    if [ -f "$exe" ]; then
        BASENAME=$(basename "$exe")
        # Skip build artifacts with hashes in name
        if [[ "$BASENAME" =~ ^whatsapp.*\.exe$ ]]; then
            cp "$exe" "$DIST_DIR/"
            echo -e "  ${GREEN}* Copied: $BASENAME${NC}"
            COPIED=$((COPIED + 1))
        fi
    fi
done

# Copy example binaries
if [ -d "$RELEASE_DIR/examples" ]; then
    for exe in "$RELEASE_DIR/examples"/*.exe; do
        if [ -f "$exe" ]; then
            cp "$exe" "$DIST_DIR/"
            echo -e "  ${GREEN}* Copied example: $(basename "$exe")${NC}"
            COPIED=$((COPIED + 1))
        fi
    done
fi

if [ $COPIED -eq 0 ]; then
    echo -e "  ${YELLOW}* No standalone executables found (library-only build)${NC}"
fi

# ============== Summary ==============
echo -e "${YELLOW}[5/5] Build Summary:${NC}"

TOTAL_SIZE=0
for exe in "$DIST_DIR"/*.exe; do
    if [ -f "$exe" ]; then
        SIZE=$(stat -f%z "$exe" 2>/dev/null || stat -c%s "$exe" 2>/dev/null)
        SIZE_MB=$(echo "scale=2; $SIZE / 1048576" | bc)
        TOTAL_SIZE=$((TOTAL_SIZE + SIZE))
        echo -e "  * $(basename "$exe"): ${SIZE_MB} MB"
    fi
done

if [ $TOTAL_SIZE -gt 0 ]; then
    TOTAL_MB=$(echo "scale=2; $TOTAL_SIZE / 1048576" | bc)
    echo ""
    echo -e "${CYAN}Total size: ${TOTAL_MB} MB${NC}"
fi

echo ""
echo -e "${GREEN}Build Complete!${NC}"
echo -e "Output directory: $(realpath "$DIST_DIR")"
echo ""

exit 0
