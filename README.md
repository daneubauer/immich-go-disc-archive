# immich-go-disc-archive
A BASH script to process an Immich-Go export directory and prepare for archiving to Blu-Ray / M-Disc.  It features optional encryption, par2 parity, manifest files, and organizes the output into individual disc folders to be burned to disc later.  Each disc folder includes:

Archives

Checksums

PAR2 recovery

Manifest (disc-local)

No cross-disc dependencies

Requirements:

sudo apt install -y zstd par2 openssl coreutils tar

Usage:

./immich_bluray_archive.sh 'Immich-Go Export Directory' 'output folder'

Usage for optional AES-256 encryption:

./immich_bluray_archive.sh 'Immich-Go Export Directory' 'output folder' --encrypt KEY

Resulting layout:

output/
├── disc001/
│   ├── 2022-01.1.tar.zst.enc
│   ├── 2022-01.1.tar.zst.enc.sha256
│   ├── 2022-01.1.tar.zst.enc.par2
│   └── MANIFEST.txt
├── disc002/
│   └── ...

Per Disc Verification:

cd disc001
sha256sum -c *.sha256
par2 verify *.par2

Bit-Rot Check:

#!/usr/bin/env bash
set -e
for p in *.par2; do
  par2 verify "$p"
done

Restore Example:

openssl enc -d -aes-256-gcm -pbkdf2 \
  -in 2024-01.1.tar.zst.enc \
  -out 2024-01.1.tar.zst

tar -I zstd -xf 2024-01.1.tar.zst


