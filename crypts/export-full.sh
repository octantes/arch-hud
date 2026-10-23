#!/usr/bin/env bash

set -euo pipefail

cd "$(dirname "$0")"

cp ~/.bashrc    /home/cadenas/.arch/
cp ~/.dircolors /home/cadenas/.arch/
cp ~/.xinitrc   /home/cadenas/.arch/

bash export-a-nvim.sh     # a
bash export-b-pipewire.sh # b
bash export-c-dunst.sh    # c
bash export-d-arch.sh     # 01
bash export-e-obs.sh      # 02
bash export-f-havitat.sh  # 03
