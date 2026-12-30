#!/bin/bash
set -e
cd "$(dirname "$0")"
if [[ ! -d /sys/module/penglai_linux ]]; then
    sudo /usr/sbin/insmod penglai_linux.ko
fi
exec taskset -c 0 ./host run -image secure_img.img -imageaddr 0xc0000000 \
    -dtb eic7700-hifive-premier-p550.dtb -dtbaddr 0x120000000 -cssfile ccs-file
