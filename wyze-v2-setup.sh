#!/usr/bin/env bash

#############################################################
# Wyze Cam V2 OpenMiko Setup Script
# 
# Automatically generates a complete configuration directory
# for OpenMiko firmware on Wyze Cam V2
#
# Features:
# - Auto-detects WiFi credentials from NetworkManager
# - SSH key-based authentication support
# - Automatic firmware binary handling
# - Optional SD card formatting and writing
#############################################################

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUTPUT_DIR="${SCRIPT_DIR}/output"

# Configuration variables
WIFI_SSID=""
WIFI_PASSWORD=""
WIFI_HIDDEN="0"
WIFI_MODULE="8189fs"  # Default for Wyze V2
ENABLE_MJPEG="1"
ENABLE_LEDS="1"
HOSTNAME="wyzecam-openmiko"
TIMEZONE="America/New_York"
SSH_KEY_ONLY="n"
SSH_PUBLIC_KEY=""
FIRMWARE_SOURCE=""
AUTO_MODE=false
SD_CARD_DEVICE=""

#############################################################
# Helper Functions
#############################################################

print_header() {
    echo -e "${BLUE}======================================${NC}"
    echo -e "${BLUE}  Wyze Cam V2 OpenMiko Setup${NC}"
    echo -e "${BLUE}======================================${NC}"
    echo ""
}

print_success() {
    echo -e "${GREEN}✓${NC} $1"
}

print_error() {
    echo -e "${RED}✗${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}!${NC} $1"
}

print_info() {
    echo -e "${BLUE}ℹ${NC} $1"
}

#############################################################
# WiFi Detection
#############################################################

detect_wifi() {
    print_info "Detecting WiFi connection..."
    
    if ! command -v nmcli &> /dev/null; then
        print_warning "nmcli not found. WiFi auto-detection unavailable."
        return 1
    fi
    
    # Get active WiFi connection
    local active_wifi=$(nmcli -t -f active,ssid dev wifi 2>/dev/null | grep '^yes' | cut -d: -f2)
    
    if [ -z "$active_wifi" ]; then
        print_warning "No active WiFi connection detected."
        return 1
    fi
    
    WIFI_SSID="$active_wifi"
    
    # Get WiFi password
    local password=$(nmcli -s -g 802-11-wireless-security.psk connection show "$WIFI_SSID" 2>/dev/null)
    
    if [ -n "$password" ]; then
        WIFI_PASSWORD="$password"
        print_success "Detected WiFi: $WIFI_SSID"
        return 0
    else
        print_warning "Could not retrieve password for $WIFI_SSID"
        return 1
    fi
}

#############################################################
# SSH Key Detection
#############################################################

detect_ssh_keys() {
    print_info "Detecting SSH public keys..."
    
    local ssh_dir="$HOME/.ssh"
    local keys=()
    
    if [ ! -d "$ssh_dir" ]; then
        print_warning "No .ssh directory found at $ssh_dir"
        return 1
    fi
    
    # Find all public keys
    while IFS= read -r key; do
        keys+=("$key")
    done < <(find "$ssh_dir" -maxdepth 1 -name "id_*.pub" -type f 2>/dev/null)
    
    if [ ${#keys[@]} -eq 0 ]; then
        print_warning "No SSH public keys found in $ssh_dir"
        return 1
    fi
    
    if [ ${#keys[@]} -eq 1 ]; then
        SSH_PUBLIC_KEY="${keys[0]}"
        print_success "Found SSH key: $(basename $SSH_PUBLIC_KEY)"
        return 0
    fi
    
    # Multiple keys found
    print_info "Found ${#keys[@]} SSH public keys:"
    for i in "${!keys[@]}"; do
        echo "  $((i+1))) $(basename ${keys[$i]})"
    done
    
    read -p "Select key number [1]: " key_num
    key_num=${key_num:-1}
    
    if [ "$key_num" -ge 1 ] && [ "$key_num" -le "${#keys[@]}" ]; then
        SSH_PUBLIC_KEY="${keys[$((key_num-1))]}"
        print_success "Selected: $(basename $SSH_PUBLIC_KEY)"
        return 0
    else
        print_error "Invalid selection"
        return 1
    fi
}

#############################################################
# Firmware Binary Detection
#############################################################

find_firmware() {
    print_info "Searching for firmware binary..."
    
    # Check utilities directory for zip file
    local zip_file="${SCRIPT_DIR}/utilities/demo_4.9.6.156.bin.zip"
    if [ -f "$zip_file" ]; then
        print_success "Found firmware: $(basename $zip_file)"
        FIRMWARE_SOURCE="$zip_file"
        return 0
    fi
    
    # Check for any .bin files in utilities
    local bin_file=$(find "${SCRIPT_DIR}/utilities" -maxdepth 1 -name "*.bin" -type f 2>/dev/null | head -1)
    if [ -n "$bin_file" ]; then
        print_success "Found firmware: $(basename $bin_file)"
        FIRMWARE_SOURCE="$bin_file"
        return 0
    fi
    
    print_warning "No firmware binary found in utilities directory"
    return 1
}

#############################################################
# Interactive Configuration
#############################################################

interactive_config() {
    echo ""
    echo -e "${BLUE}=== WiFi Configuration ===${NC}"
    
    # WiFi auto-detection
    if detect_wifi; then
        read -p "Use detected WiFi '$WIFI_SSID'? [Y/n]: " use_detected
        if [[ ! $use_detected =~ ^[nN]$ ]]; then
            print_success "Using detected WiFi configuration"
        else
            WIFI_SSID=""
            WIFI_PASSWORD=""
        fi
    fi
    
    # Manual WiFi input if needed
    if [ -z "$WIFI_SSID" ]; then
        read -p "Enter WiFi SSID: " WIFI_SSID
        read -sp "Enter WiFi password: " WIFI_PASSWORD
        echo ""
    fi
    
    read -p "Is this a hidden SSID? [y/N]: " hidden
    if [[ $hidden =~ ^[yY]$ ]]; then
        WIFI_HIDDEN="1"
    fi
    
    echo ""
    echo -e "${BLUE}=== Camera Configuration ===${NC}"
    
    # Camera type
    echo "Select camera type:"
    echo "  1) Wyze Cam V2 (8189fs) [default]"
    echo "  2) Wyze Cam Pan / Dafang (8189es)"
    read -p "Selection [1]: " cam_type
    cam_type=${cam_type:-1}
    
    if [ "$cam_type" = "2" ]; then
        WIFI_MODULE="8189es"
    fi
    
    # MJPEG over HTTP
    read -p "Enable MJPEG over HTTP? [Y/n]: " mjpeg
    if [[ $mjpeg =~ ^[nN]$ ]]; then
        ENABLE_MJPEG="0"
    fi
    
    # LEDs
    read -p "Enable camera LEDs? [Y/n]: " leds
    if [[ $leds =~ ^[nN]$ ]]; then
        ENABLE_LEDS="0"
    fi
    
    # Hostname
    read -p "Camera hostname [${HOSTNAME}]: " hostname_input
    if [ -n "$hostname_input" ]; then
        HOSTNAME="$hostname_input"
    fi
    
    echo ""
    echo -e "${BLUE}=== SSH Configuration ===${NC}"
    
    # SSH key-based auth
    read -p "Enable SSH key-only authentication (disable password)? [y/N]: " ssh_key
    if [[ $ssh_key =~ ^[yY]$ ]]; then
        SSH_KEY_ONLY="y"
        
        if detect_ssh_keys; then
            print_success "SSH key will be configured"
        else
            print_warning "No SSH key found. Falling back to password authentication."
            SSH_KEY_ONLY="n"
        fi
    else
        print_info "SSH will use default password authentication (root/root)"
    fi
}

#############################################################
# Generate Configuration Files
#############################################################

generate_configs() {
    print_info "Generating configuration files..."
    
    # Create directory structure
    mkdir -p "${OUTPUT_DIR}/config/overlay/etc/default"
    mkdir -p "${OUTPUT_DIR}/config/overlay/etc/dropbear"
    
    if [ "$SSH_KEY_ONLY" = "y" ]; then
        mkdir -p "${OUTPUT_DIR}/config/overlay/root/.ssh"
    fi
    
    # Generate openmiko.conf
    cat > "${OUTPUT_DIR}/config/overlay/etc/openmiko.conf" << EOF
# OpenMiko configuration file
# Generated by wyze-v2-setup.sh

ENABLE_DEBUG=0

# Starts ffmpeg on startup recording from the v4l2rtspserver
ENABLE_RECORDING=0

# Start the micropython based api
ENABLE_API=1

# Use a swapfile on the sdcard
ENABLE_SWAP=1
# Use this setting if swapfile is a dedicated partition
SWAPFILE=/dev/mmcblk0p1

# Set partition to use for mounting at /sdcard
SD_PARTITION=/dev/mmcblk0p2
SD_FILESYSTEM=vfat

# Enable MJPEG over HTTP
ENABLE_MJPEG_OVER_HTTP=${ENABLE_MJPEG}
MJPEG_FPS=15

# Script that detects nighttime/daytime and turns on IR LEDs
ENABLE_AUTONIGHT=1
AUTONIGHT_PARAMS="-j 3 -w 3 -1 1200000 -2 930000,14,10 -3 3000,17,8"

# Set alternate videocapture settings file
# VIDEO_CAPTURE_SETTINGS=/etc/videocapture_settings_1_encoder.json

# Set enable audio (is currently buggy, use at your own risk!)
ENABLE_AUDIO=0

# Make sure these settings match the /etc/videocapture_settings.json file
VIDEO_DEV_1=/dev/video3
VIDEO_DEV_2=/dev/video4
VIDEO_DEV_3=/dev/video5

# Use 8189fs for WyzeCam V2. For the WyzeCam Pan and Dafang use 8189es
WIFI_MODULE=${WIFI_MODULE}

# Disables LEDs on the camera
DISABLE_LEDS=$((ENABLE_LEDS ^ 1))

# Enable Logging
ENABLE_LOGGING=0
EOF
    
    print_success "Generated openmiko.conf"
    
    # Generate wpa_supplicant.conf
    cat > "${OUTPUT_DIR}/config/overlay/etc/wpa_supplicant.conf" << EOF
# WiFi configuration for OpenMiko
# Generated by wyze-v2-setup.sh

ctrl_interface=/var/run/wpa_supplicant
ctrl_interface_group=0
ap_scan=1
bgscan="simple:30:-45:300"

network={
        ssid="${WIFI_SSID}"
        scan_ssid=${WIFI_HIDDEN}
        key_mgmt=WPA-PSK
        pairwise=CCMP TKIP
        group=CCMP TKIP WEP104 WEP40
        psk="${WIFI_PASSWORD}"
        priority=2
}
EOF
    
    print_success "Generated wpa_supplicant.conf"
    
    # Generate hostname
    echo "${HOSTNAME}" > "${OUTPUT_DIR}/config/overlay/etc/hostname"
    print_success "Generated hostname"
    
    # Generate timezone
    echo "${TIMEZONE}" > "${OUTPUT_DIR}/config/overlay/etc/TZ"
    print_success "Generated TZ"
    
    # Configure SSH key-only if requested
    if [ "$SSH_KEY_ONLY" = "y" ] && [ -n "$SSH_PUBLIC_KEY" ]; then
        # Copy public key to authorized_keys
        cp "$SSH_PUBLIC_KEY" "${OUTPUT_DIR}/config/overlay/root/.ssh/authorized_keys"
        chmod 600 "${OUTPUT_DIR}/config/overlay/root/.ssh/authorized_keys"
        print_success "Added SSH public key to authorized_keys"
        
        # Create dropbear config to disable password auth
        cat > "${OUTPUT_DIR}/config/overlay/etc/default/dropbear" << EOF
# Dropbear SSH server configuration
# Generated by wyze-v2-setup.sh

# Disable password authentication (key-only)
DROPBEAR_EXTRA_ARGS="-s"
EOF
        print_success "Configured dropbear for key-only authentication"
    fi
}

#############################################################
# Handle Firmware Binary
#############################################################

prepare_firmware() {
    print_info "Preparing firmware binary..."
    
    if [ -z "$FIRMWARE_SOURCE" ]; then
        print_warning "No firmware source specified. Skipping firmware copy."
        print_info "You will need to manually add demo.bin to the SD card root."
        return 0
    fi
    
    local dest_file="${OUTPUT_DIR}/demo.bin"
    
    # Check if source is a zip file
    if [[ "$FIRMWARE_SOURCE" == *.zip ]]; then
        print_info "Extracting firmware from zip..."
        unzip -p "$FIRMWARE_SOURCE" "*.bin" > "$dest_file"
    else
        # Just copy the bin file
        cp "$FIRMWARE_SOURCE" "$dest_file"
    fi
    
    if [ -f "$dest_file" ]; then
        print_success "Firmware ready: demo.bin ($(du -h $dest_file | cut -f1))"
        return 0
    else
        print_error "Failed to prepare firmware binary"
        return 1
    fi
}

#############################################################
# SD Card Detection and Writing
#############################################################

detect_sd_cards() {
    print_info "Detecting SD card devices..."
    
    local devices=()
    
    # Look for removable devices
    for dev in /dev/sd[a-z] /dev/mmcblk[0-9]; do
        if [ -b "$dev" ]; then
            # Check if removable
            local devname=$(basename "$dev")
            local removable=0
            
            if [[ "$devname" == sd* ]]; then
                removable=$(cat "/sys/block/${devname}/removable" 2>/dev/null || echo 0)
            elif [[ "$devname" == mmcblk* ]]; then
                # mmcblk devices - check if it's not the system disk
                removable=1
            fi
            
            if [ "$removable" = "1" ]; then
                local size=$(lsblk -bno SIZE "$dev" 2>/dev/null | head -1)
                if [ -n "$size" ] && [ "$size" -gt 0 ]; then
                    devices+=("$dev")
                fi
            fi
        fi
    done
    
    if [ ${#devices[@]} -eq 0 ]; then
        print_warning "No SD card devices detected"
        return 1
    fi
    
    echo ""
    print_info "Found ${#devices[@]} removable device(s):"
    for i in "${!devices[@]}"; do
        local dev="${devices[$i]}"
        local size=$(lsblk -bno SIZE "$dev" 2>/dev/null | head -1 | numfmt --to=iec-i --suffix=B)
        local model=$(lsblk -no MODEL "$dev" 2>/dev/null | head -1)
        echo "  $((i+1))) $dev - $size ${model:+- $model}"
    done
    
    read -p "Select device number (or 'n' to skip): " dev_num
    
    if [[ $dev_num =~ ^[nN]$ ]] || [ -z "$dev_num" ]; then
        return 1
    fi
    
    if [ "$dev_num" -ge 1 ] && [ "$dev_num" -le "${#devices[@]}" ]; then
        SD_CARD_DEVICE="${devices[$((dev_num-1))]}"
        print_success "Selected: $SD_CARD_DEVICE"
        return 0
    else
        print_error "Invalid selection"
        return 1
    fi
}

write_to_sd_card() {
    if [ -z "$SD_CARD_DEVICE" ]; then
        return 0
    fi
    
    echo ""
    print_warning "WARNING: This will ERASE all data on $SD_CARD_DEVICE"
    echo -e "${RED}This action cannot be undone!${NC}"
    lsblk "$SD_CARD_DEVICE"
    echo ""
    
    read -p "Type 'YES' to confirm formatting and writing to $SD_CARD_DEVICE: " confirm
    
    if [ "$confirm" != "YES" ]; then
        print_info "SD card writing cancelled"
        return 0
    fi
    
    print_info "Unmounting any mounted partitions..."
    for part in ${SD_CARD_DEVICE}*; do
        if mountpoint -q "$part" 2>/dev/null || mount | grep -q "$part"; then
            sudo umount "$part" 2>/dev/null || true
        fi
    done
    
    print_info "Creating FAT32 filesystem on $SD_CARD_DEVICE..."
    
    # Create partition table and format
    (
        echo o      # Create DOS partition table
        echo n      # New partition
        echo p      # Primary
        echo 1      # Partition 1
        echo        # Default start
        echo        # Default end (use entire disk)
        echo t      # Change type
        echo c      # W95 FAT32 (LBA)
        echo w      # Write changes
    ) | sudo fdisk "$SD_CARD_DEVICE" >/dev/null 2>&1
    
    sleep 2
    
    # Determine partition device name
    local part_device
    if [[ "$SD_CARD_DEVICE" == *mmcblk* ]]; then
        part_device="${SD_CARD_DEVICE}p1"
    else
        part_device="${SD_CARD_DEVICE}1"
    fi
    
    # Format as FAT32
    print_info "Formatting $part_device as FAT32..."
    sudo mkfs.vfat -F 32 -n "OPENMIKO" "$part_device" >/dev/null
    
    sleep 2
    
    # Mount the partition
    local mount_point="/tmp/openmiko_sd_$$"
    mkdir -p "$mount_point"
    
    print_info "Mounting $part_device..."
    sudo mount "$part_device" "$mount_point"
    
    # Copy files
    print_info "Copying files to SD card..."
    
    # Copy firmware
    if [ -f "${OUTPUT_DIR}/demo.bin" ]; then
        sudo cp "${OUTPUT_DIR}/demo.bin" "$mount_point/"
        print_success "Copied demo.bin"
    fi
    
    # Copy config directory
    sudo cp -r "${OUTPUT_DIR}/config" "$mount_point/"
    print_success "Copied config directory"
    
    # Sync and unmount
    print_info "Syncing filesystem..."
    sync
    sudo umount "$mount_point"
    rmdir "$mount_point"
    
    print_success "SD card is ready!"
    echo ""
    print_info "You can now:"
    echo "  1. Remove the SD card"
    echo "  2. Insert it into your Wyze Cam V2"
    echo "  3. Hold setup button, plug in USB, hold 1-2 seconds until solid blue"
    echo "  4. Wait ~30 seconds for flashing yellow LED"
}

#############################################################
# Summary Report
#############################################################

print_summary() {
    echo ""
    echo -e "${GREEN}======================================${NC}"
    echo -e "${GREEN}  Configuration Complete!${NC}"
    echo -e "${GREEN}======================================${NC}"
    echo ""
    echo "Configuration Summary:"
    echo "  WiFi SSID:        $WIFI_SSID"
    echo "  WiFi Hidden:      $([ $WIFI_HIDDEN = "1" ] && echo "Yes" || echo "No")"
    echo "  Camera Type:      $([ $WIFI_MODULE = "8189fs" ] && echo "Wyze V2" || echo "Wyze Pan/Dafang")"
    echo "  MJPEG Enabled:    $([ $ENABLE_MJPEG = "1" ] && echo "Yes" || echo "No")"
    echo "  LEDs Enabled:     $([ $ENABLE_LEDS = "1" ] && echo "Yes" || echo "No")"
    echo "  Hostname:         $HOSTNAME"
    echo "  SSH Auth:         $([ $SSH_KEY_ONLY = "y" ] && echo "Key-only" || echo "Password (root/root)")"
    echo "  Output Dir:       $OUTPUT_DIR"
    echo ""
    
    echo "Generated files:"
    echo "  ${OUTPUT_DIR}/"
    if [ -f "${OUTPUT_DIR}/demo.bin" ]; then
        echo "    ├── demo.bin (firmware)"
    fi
    echo "    └── config/"
    echo "        └── overlay/"
    echo "            ├── etc/"
    echo "            │   ├── openmiko.conf"
    echo "            │   ├── wpa_supplicant.conf"
    echo "            │   ├── hostname"
    echo "            │   └── TZ"
    if [ "$SSH_KEY_ONLY" = "y" ]; then
        echo "            └── root/"
        echo "                └── .ssh/"
        echo "                    └── authorized_keys"
    fi
    echo ""
    
    if [ -z "$SD_CARD_DEVICE" ]; then
        print_info "Manual SD card setup:"
        echo "  1. Format SD card as FAT32"
        echo "  2. Copy all files from ${OUTPUT_DIR}/ to SD card root"
        echo "  3. Insert SD card into camera"
        echo "  4. Hold setup button, plug in USB, hold 1-2 seconds"
        echo "  5. Wait for flashing yellow LED"
    fi
}

#############################################################
# Usage Information
#############################################################

usage() {
    cat << EOF
Wyze Cam V2 OpenMiko Setup Script

Usage: $0 [OPTIONS]

Options:
    -h, --help              Show this help message
    -a, --auto              Auto mode (use all detected settings, no prompts)
    -s, --ssid SSID         WiFi SSID
    -p, --password PASS     WiFi password
    -k, --ssh-key PATH      Path to SSH public key for key-only auth
    -d, --device DEVICE     SD card device (e.g., /dev/sdb)
    -o, --output DIR        Output directory [default: ./output]
    -f, --firmware PATH     Path to firmware .bin or .zip file

Examples:
    # Interactive mode (recommended for first-time use)
    $0

    # Auto mode with WiFi detection
    $0 --auto

    # Manual WiFi and firmware specification
    $0 --ssid "MyWiFi" --password "mypass123" --firmware /path/to/firmware.bin

    # SSH key-only with auto-detection
    $0 --auto --ssh-key ~/.ssh/id_ed25519.pub

EOF
    exit 0
}

#############################################################
# Main Script
#############################################################

main() {
    print_header
    
    # Parse command line arguments
    while [[ $# -gt 0 ]]; do
        case $1 in
            -h|--help)
                usage
                ;;
            -a|--auto)
                AUTO_MODE=true
                shift
                ;;
            -s|--ssid)
                WIFI_SSID="$2"
                shift 2
                ;;
            -p|--password)
                WIFI_PASSWORD="$2"
                shift 2
                ;;
            -k|--ssh-key)
                SSH_PUBLIC_KEY="$2"
                SSH_KEY_ONLY="y"
                shift 2
                ;;
            -d|--device)
                SD_CARD_DEVICE="$2"
                shift 2
                ;;
            -o|--output)
                OUTPUT_DIR="$2"
                shift 2
                ;;
            -f|--firmware)
                FIRMWARE_SOURCE="$2"
                shift 2
                ;;
            *)
                print_error "Unknown option: $1"
                usage
                ;;
        esac
    done
    
    # Clean and create output directory
    if [ -d "$OUTPUT_DIR" ]; then
        print_info "Cleaning existing output directory..."
        rm -rf "$OUTPUT_DIR"
    fi
    mkdir -p "$OUTPUT_DIR"
    
    # Find firmware if not specified
    if [ -z "$FIRMWARE_SOURCE" ]; then
        find_firmware || true
    fi
    
    # Auto mode or interactive mode
    if [ "$AUTO_MODE" = true ]; then
        print_info "Running in auto mode..."
        
        # Auto-detect WiFi if not provided
        if [ -z "$WIFI_SSID" ]; then
            if ! detect_wifi; then
                print_error "Cannot run in auto mode without WiFi credentials"
                exit 1
            fi
        fi
        
        # Auto-detect SSH key if key-only requested but no key specified
        if [ "$SSH_KEY_ONLY" = "y" ] && [ -z "$SSH_PUBLIC_KEY" ]; then
            detect_ssh_keys || SSH_KEY_ONLY="n"
        fi
    else
        # Interactive configuration
        interactive_config
    fi
    
    # Validate required settings
    if [ -z "$WIFI_SSID" ] || [ -z "$WIFI_PASSWORD" ]; then
        print_error "WiFi credentials are required"
        exit 1
    fi
    
    # Generate all configuration files
    generate_configs
    
    # Prepare firmware binary
    prepare_firmware
    
    # Print summary
    print_summary
    
    # SD card writing
    if [ -n "$SD_CARD_DEVICE" ]; then
        write_to_sd_card
    else
        echo ""
        read -p "Would you like to write directly to an SD card? [y/N]: " write_sd
        if [[ $write_sd =~ ^[yY]$ ]]; then
            if detect_sd_cards; then
                write_to_sd_card
            fi
        fi
    fi
    
    echo ""
    print_success "Setup complete!"
}

# Run main function
main "$@"
