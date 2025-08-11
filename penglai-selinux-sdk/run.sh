#!/bin/bash
sudo /usr/sbin/insmod penglai_linux.ko
./host run -image secure_img.img -imageaddr 0xc0000000 -dtb eic7700-hifive-premier-p550.dtb -dtbaddr 0x186000000 -cssfile ccs-file
echo "启动执行完毕"
