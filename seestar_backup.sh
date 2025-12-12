#!/bin/bash

# Seestar S50 Backup Script
# Copies all folders from Seestar Network Drive to Mac Mini SSD Staging folder
# Optimized for speed with high priority execution and force copy

set -o pipefail

# ============================================
# CONFIGURATION
# ============================================
SEESTAR_HOST="SEESTAR._smb._tcp.local"
SEESTAR_SHARE="EMMC Images"
SEESTAR_SUBFOLDER="MyWorks"
MOUNT_POINT="/Volumes/EMMC Images"
STAGING_BASE="$HOME/Staging"
TIMESTAMP=$(date +"%Y-%m-%d_%H-%M-%S")
STAGING_DIR="$STAGING_BASE/$TIMESTAMP"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

# ============================================
# FUNCTIONS
# ============================================
print_header() {
    echo -e "${CYAN}════════════════════════════════════════${NC}"
    echo -e "${CYAN}   Seestar S50 → Mac Mini Backup${NC}"
    echo -e "${CYAN}════════════════════════════════════════${NC}"
}

log_info()    { echo -e "${GREEN}[✓]${NC} $1"; }
log_warn()    { echo -e "${YELLOW}[!]${NC} $1"; }
log_error()   { echo -e "${RED}[✗]${NC} $1"; }
log_step()    { echo -e "${CYAN}[→]${NC} $1"; }

cleanup() {
    log_step "Cleaning up..."
    diskutil unmount force "$MOUNT_POINT" &>/dev/null
    [[ -d "$MOUNT_POINT" ]] && rmdir "$MOUNT_POINT" &>/dev/null
}

error_exit() {
    log_error "$1"
    cleanup
    exit 1
}

trap cleanup EXIT

# ============================================
# MAIN SCRIPT
# ============================================
print_header

# Set high priority (nice -20 is highest)
log_step "Setting high process priority..."
renice -n -20 -p $$ &>/dev/null && log_info "High priority set" || log_warn "Running with normal priority"

# Create Staging directory with timestamp
log_step "Creating backup folder..."
mkdir -p "$STAGING_DIR" || error_exit "Failed to create Staging directory"
log_info "Backup folder: $STAGING_DIR"

# Prepare mount point
[[ -d "$MOUNT_POINT" ]] && diskutil unmount force "$MOUNT_POINT" &>/dev/null
mkdir -p "$MOUNT_POINT" 2>/dev/null

# Mount Seestar SMB share
log_step "Connecting to Seestar S50..."

# Try to resolve the host first
log_step "Resolving Seestar on network..."
if ! ping -c 1 -W 2 "$SEESTAR_HOST" &>/dev/null; then
    # Try alternate hostname
    SEESTAR_HOST="SEESTAR.local"
    if ! ping -c 1 -W 2 "$SEESTAR_HOST" &>/dev/null; then
        log_warn "Cannot ping Seestar, attempting connection anyway..."
    fi
fi

# Method 1: Direct mount with guest credentials (most reliable)
log_step "Mounting as Guest..."
SEESTAR_SMB_URL="//guest:@$SEESTAR_HOST/$SEESTAR_SHARE"
mount_smbfs -N -o nobrowse "$SEESTAR_SMB_URL" "$MOUNT_POINT" 2>/dev/null

# Check if mounted
if ! mount | grep -q "$SEESTAR_SHARE"; then
    log_warn "First attempt failed, trying alternate method..."
    
    # Method 2: Try with empty password explicitly
    mount_smbfs "//guest:guest@$SEESTAR_HOST/$SEESTAR_SHARE" "$MOUNT_POINT" 2>/dev/null
fi

# Method 3: Use osascript to mount via Finder as guest
if ! mount | grep -q "$SEESTAR_SHARE"; then
    log_warn "Trying Finder mount as Guest..."
    osascript <<EOF
    tell application "Finder"
        try
            mount volume "smb://guest:@$SEESTAR_HOST/$SEESTAR_SHARE"
        end try
    end tell
EOF
    sleep 3
fi

# Final check
if ! mount | grep -q "$SEESTAR_SHARE"; then
    log_error "All connection methods failed."
    echo ""
    echo -e "${YELLOW}Troubleshooting steps:${NC}"
    echo "  1. Open Finder → Go → Connect to Server (⌘K)"
    echo "  2. Enter: smb://guest:@SEESTAR.local/EMMC%20Images"
    echo "  3. Click Connect"
    echo "  4. Once connected, run this script again"
    echo ""
    exit 1
fi

# Find the actual mount point (may vary)
ACTUAL_MOUNT=$(mount | grep -i "EMMC" | head -1 | sed 's/.*on \(.*\) (.*/\1/')
if [[ -z "$ACTUAL_MOUNT" ]]; then
    ACTUAL_MOUNT="/Volumes/EMMC Images"
fi
log_info "Mount point: $ACTUAL_MOUNT"

# Verify the subfolder exists
SOURCE_PATH="$ACTUAL_MOUNT/$SEESTAR_SUBFOLDER"
if [[ ! -d "$SOURCE_PATH" ]]; then
    # Try without subfolder
    if [[ -d "$ACTUAL_MOUNT" ]]; then
        log_warn "MyWorks folder not found, using root of share..."
        SOURCE_PATH="$ACTUAL_MOUNT"
    else
        error_exit "Cannot find source folder: $SOURCE_PATH"
    fi
fi

log_info "Connected to Seestar as Guest!"
log_info "Source: $SOURCE_PATH"

# Count source folders and .fit files only
FOLDER_COUNT=$(find "$SOURCE_PATH" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l | tr -d ' ')
FIT_FILE_COUNT=$(find "$SOURCE_PATH" -type f -iname "*.fit" 2>/dev/null | wc -l | tr -d ' ')
log_info "Found $FOLDER_COUNT folders containing $FIT_FILE_COUNT .fit files"

# Start transfer
START_TIME=$(date +%s)
log_step "Starting high-speed transfer..."
echo ""

# Copy only .fit files while preserving folder structure
# Using find + rsync to filter by extension
log_step "Copying .fit files only..."

# Get list of folders and copy .fit files from each
find "$SOURCE_PATH" -mindepth 1 -maxdepth 1 -type d | while read -r folder; do
    folder_name=$(basename "$folder")
    mkdir -p "$STAGING_DIR/$folder_name"
    
    # Count .fit files in this folder
    fit_count=$(find "$folder" -type f -iname "*.fit" 2>/dev/null | wc -l | tr -d ' ')
    
    if [[ $fit_count -gt 0 ]]; then
        echo -e "${CYAN}[→]${NC} Copying $fit_count .fit files from $folder_name..."
        find "$folder" -type f -iname "*.fit" -exec cp -v {} "$STAGING_DIR/$folder_name/" \;
    fi
done

END_TIME=$(date +%s)
DURATION=$((END_TIME - START_TIME))

echo ""

# Summary
DEST_SIZE=$(du -sh "$STAGING_DIR" 2>/dev/null | cut -f1)
COPIED_FILES=$(find "$STAGING_DIR" -type f -iname "*.fit" 2>/dev/null | wc -l | tr -d ' ')
MINUTES=$((DURATION / 60))
SECONDS=$((DURATION % 60))

echo -e "${CYAN}════════════════════════════════════════${NC}"
echo -e "${GREEN}   ✓ BACKUP COMPLETE${NC}"
echo -e "${CYAN}════════════════════════════════════════${NC}"
echo -e "  Folders:  $FOLDER_COUNT"
echo -e "  .fit files: $COPIED_FILES"
echo -e "  Size:     $DEST_SIZE"
echo -e "  Time:     ${MINUTES}m ${SECONDS}s"
echo -e "  Location: $STAGING_DIR"
echo -e "${CYAN}════════════════════════════════════════${NC}"

exit 0