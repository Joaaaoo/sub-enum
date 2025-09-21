#!/bin/bash
# still need to fix amass to run more faster and add all tools to path on local computer. 

if [ -z "$1" ]; then
    echo "Usage: $0 <domain1,domain2,domain3> [--deep] [--no-amass] or $0 <domains.txt> [--deep] [--no-amass]"
    echo "Examples:"
    echo "  $0 soundcloud.com,soundcloud.org,soundcloud.net"
    echo "  $0 domains.txt"
    echo "  $0 soundcloud.com --deep"
    echo "  $0 domains.txt --deep --no-amass"
    echo "  $0 soundcloud.com --no-amass"
    exit 1
fi

# Check for deep mode flag
DEEP_MODE=false
NO_AMASS=false

# Parse arguments
for arg in "$@"; do
    case $arg in
        --deep)
            DEEP_MODE=true
            shift
            ;;
        --no-amass)
            NO_AMASS=true
            shift
            ;;
        *)
            if [ -z "$domains_input" ]; then
                domains_input="$arg"
            fi
            ;;
    esac
done

# Set first argument as domains_input if not set
if [ -z "$domains_input" ]; then
    domains_input="$1"
fi

# Check if input is a file or comma-separated domains
if [ -f "$domains_input" ]; then
    # Input is a file
    domains_file="$domains_input"
    domains_list=$(cat "$domains_file" | tr '\n' ',' | sed 's/,$//')
    output_dir="subdomains-multiple"
else
    # Input is comma-separated domains
    domains_list="$domains_input"
    output_dir="subdomains-multiple"
fi

mkdir -p "$output_dir"

# ---- Tool paths ----
TOOLS="$HOME/go/bin"
SUBFINDER="subfinder"
ASSETFINDER="assetfinder"
AMASS="amass"
GAU="$TOOLS/gau"
DNSX="$TOOLS/dnsx"
HTTPX="httpx-toolkit"

# check dependencies
for cmd in $SUBFINDER $ASSETFINDER $AMASS $GAU $DNSX $HTTPX jq curl; do
    if [ ! -x "$cmd" ] && ! command -v $(basename $cmd) &>/dev/null; then
        echo "[!] $(basename $cmd) not found. Please install it."
        exit 1
    fi
done

echo "[*] Starting subdomain enumeration for: $domains_list"
if [ "$DEEP_MODE" = true ]; then
    echo "[*] Deep mode enabled - using all sources"
else
    echo "[*] Basic mode - fast enumeration"
fi
if [ "$NO_AMASS" = true ]; then
    echo "[*] Skipping amass"
fi
echo "[*] Output folder: $output_dir"
echo "-------------------------------------------"

# Function to run command and count lines
run_and_count() {
    description=$1
    file=$2
    shift 2
    echo "[*] $description..."
    "$@" >> "$file" 2>/dev/null
    count=$(wc -l < "$file" | tr -d ' ')
    echo "[+] $description done. Lines in $file: $count"
}

# Convert comma-separated list to array
IFS=',' read -ra DOMAINS <<< "$domains_list"

# Process each domain
for target in "${DOMAINS[@]}"; do
    # Remove any whitespace
    target=$(echo "$target" | xargs)
    
    echo "[*] Processing domain: $target"
    
    # subfinder 
    run_and_count "Running subfinder for $target" "$output_dir/subs.txt" $SUBFINDER -d $target -silent
    
    # assetfinder
    run_and_count "Running assetfinder for $target" "$output_dir/subs.txt" $ASSETFINDER --subs-only $target
    
    # crt.sh
    echo "[*] Fetching from crt.sh for $target..."
    curl -s "https://crt.sh/?q=%25.$target&output=json" \
     | jq -r '.[].name_value' 2>/dev/null | sed 's/\*\.//g' | grep -v "^$" >> "$output_dir/subs.txt"
    echo "[+] crt.sh done for $target. Current lines: $(wc -l < "$output_dir/subs.txt")"
    
    # Deep mode sources
    if [ "$DEEP_MODE" = true ]; then
        # amass
        echo "[*] Running amass passive for $target (lightweight config)..."
        timeout 180 $AMASS enum -passive -d $target -noalts -nocolor -brute -min-for-recursive 3 -max-dns-queries 500 | grep -oE "[a-zA-Z0-9._-]+\.$target" >> "$output_dir/subs.txt" 2>/dev/null
        echo "[+] Amass done for $target. Current lines: $(wc -l < "$output_dir/subs.txt")"
        
        # gau
        echo "[*] Running GAU for $target (multiple sources: Wayback, CommonCrawl, AlienVault, URLScan)..."
        echo $target | $GAU --subs --verbose --threads 10 | grep -oE "[a-zA-Z0-9._-]+\.$target" | sort -u >> "$output_dir/subs.txt" 2>/dev/null
        echo "[+] GAU done for $target. Current lines: $(wc -l < "$output_dir/subs.txt")"
    fi
    
    echo "---"
done

# cleaning
echo "[*] Cleaning and deduplication..."
grep -v "^$" "$output_dir/subs.txt" | \
grep -oE "[a-zA-Z0-9._-]+\.([a-zA-Z0-9-]+\.[a-zA-Z]{2,})" | \
sort -u > "$output_dir/all-subs.txt"
echo "[+] Unique clean subs: $(wc -l < "$output_dir/all-subs.txt")"

# DNS resolution 
echo "[*] Resolving with dnsx (threaded)..."
$DNSX -l "$output_dir/all-subs.txt" -silent -t 100 -o "$output_dir/resolved.txt"
echo "[+] Resolved subs: $(wc -l < "$output_dir/resolved.txt")"

# httpx
echo "[*] Checking alive with httpx-toolkit (threaded)..."
$HTTPX -l "$output_dir/resolved.txt" -threads 50 -timeout 10 -o "$output_dir/alive.txt"
echo "[+] Alive hosts: $(wc -l < "$output_dir/alive.txt")"

# Cleanup temporary files
rm -f "$output_dir/subs.txt"

echo "-------------------------------------------"
echo "[✔] Done! Files saved in $output_dir"
echo "[✔] Final results:"
echo "    - All subdomains: $output_dir/all-subs.txt ($(wc -l < "$output_dir/all-subs.txt" | tr -d ' '))"
echo "    - Resolved: $output_dir/resolved.txt ($(wc -l < "$output_dir/resolved.txt" | tr -d ' '))"
echo "    - Alive: $output_dir/alive.txt ($(wc -l < "$output_dir/alive.txt" | tr -d ' '))"