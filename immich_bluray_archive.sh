#!/usr/bin/env bash
set -euo pipefail

# ============================
# CONFIGURATION
# ============================
DISC_CAPACITY_BYTES=$((24500 * 1024 * 1024))
PAR2_REDUNDANCY=10
ZSTD_LEVEL=19        # higher compression, multithreaded
COMPRESSION_RATIO=0.80
MAX_JOBS=4           # number of concurrent archive+par2 jobs

# Encryption (optional)
ENABLE_ENCRYPTION=0
ENCRYPTION_PASSWORD=""

# ============================
# ARGUMENTS
# ============================
if [[ $# -lt 2 || $# -gt 3 ]]; then
  echo "Usage: $0 <immich-export-root> <output-dir> [--encrypt]"
  exit 1
fi

INPUT_DIR="$(realpath "$1")"
OUTPUT_DIR="$(realpath "$2")"

if [[ "${3:-}" == "--encrypt" ]]; then
  ENABLE_ENCRYPTION=1
  read -s -p "Enter encryption password: " ENCRYPTION_PASSWORD
  echo
  read -s -p "Confirm encryption password: " CONFIRM
  echo
  [[ "$ENCRYPTION_PASSWORD" == "$CONFIRM" ]] || { echo "Passwords do not match"; exit 1; }
fi

mkdir -p "$OUTPUT_DIR"
tmp_dir=$(mktemp -d)

# ============================
# STATE
# ============================
disc=1
disc_size=0
disc_dir=""
manifest=""

new_disc() {
  disc_dir="$OUTPUT_DIR/disc$(printf "%03d" "$disc")"
  mkdir -p "$disc_dir"
  manifest="$disc_dir/MANIFEST.txt"
  {
    echo "IMMICH BLU-RAY ARCHIVE"
    echo "Disc $(printf "%03d" "$disc")"
    echo "Created: $(date -u)"
    echo
  } > "$manifest"
  disc_size=0
}

encrypt_file() {
  openssl enc -aes-256-gcm -salt -pbkdf2 \
    -in "$1" -out "$1.enc" -pass pass:"$ENCRYPTION_PASSWORD"
  rm "$1"
  echo "$1.enc"
}

add_to_disc() {
  local file="$1"
  local size
  size=$(stat -c%s "$file")

  if (( disc_size + size > DISC_CAPACITY_BYTES )); then
    disc=$((disc + 1))
    new_disc
  fi

  mv "$file"* "$disc_dir/"
  echo "$(basename "$file")" >> "$manifest"
  disc_size=$((disc_size + size))
}

# ============================
# Compression + PAR2 Job
# ============================
process_archive() {
  local files=("${!1}")
  local archive_basename="$2"
  local archive_path="$tmp_dir/$archive_basename.tar.zst"

  # Multithreaded compression
  tar -I "zstd -T0 -$ZSTD_LEVEL" -cf "$archive_path" "${files[@]}"

  [[ $ENABLE_ENCRYPTION -eq 1 ]] && archive_path=$(encrypt_file "$archive_path")

  sha256sum "$archive_path" > "$archive_path.sha256"

  # PAR2 multi-threaded (-m uses all cores)
  par2 create -m -r"$PAR2_REDUNDANCY" "$archive_path.par2" "$archive_path"

  # Move to disc
  add_to_disc "$archive_path"
}

# ============================
# START
# ============================
new_disc

jobs=()
find "$INPUT_DIR" -mindepth 2 -maxdepth 2 -type d | sort | while read -r MONTH_DIR; do
  MONTH="$(basename "$MONTH_DIR")"
  mapfile -t FILES < <(find "$MONTH_DIR" -type f | sort)
  (( ${#FILES[@]} == 0 )) && continue

  part=1
  current_files=()
  current_size=0
  MAX_ARCHIVE_BYTES=$DISC_CAPACITY_BYTES

  for file in "${FILES[@]}"; do
    size=$(stat -c%s "$file")
    est=$(awk -v s="$size" -v r="$COMPRESSION_RATIO" 'BEGIN {printf "%.0f", s*r}')

    if (( current_size + est > MAX_ARCHIVE_BYTES )); then
      archive_name="${MONTH}.${part}"
      process_archive current_files[@] "$archive_name" &
      jobs+=($!)

      # Limit concurrent jobs
      while (( ${#jobs[@]} >= MAX_JOBS )); do
        wait -n
        # Remove finished jobs
        tmp=()
        for j in "${jobs[@]}"; do
          kill -0 "$j" 2>/dev/null && tmp+=($j)
        done
        jobs=("${tmp[@]}")
      done

      part=$((part + 1))
      current_files=()
      current_size=0
    fi

    current_files+=("$file")
    current_size=$((current_size + est))
  done

  if (( ${#current_files[@]} > 0 )); then
    archive_name="${MONTH}.${part}"
    process_archive current_files[@] "$archive_name" &
    jobs+=($!)
  fi
done

# Wait for all jobs to finish
wait

echo "====================================="
echo "Blu-ray disc layout complete:"
ls -d "$OUTPUT_DIR"/disc*
echo "====================================="
