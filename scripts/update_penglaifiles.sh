#!/bin/bash
# WORK_DIR="/home/zhaoxi/ipads/ESWIN/p550/penglai-eswin" # 替换为你的$WORK_DIR路径

PENGLAI_FLIES="${WORK_DIR}/source/penglai-files"
SECURE_KERNEL="${WORK_DIR}/HF106/secure-linux-eswin"
# SECURE_KERNEL="/home/zhaoxi/ipads/ESWIN/p550/eswin-sdk-20240910/HF106/linux-eswin"
if [ ! -d ${PENGLAI_FLIES} ]; then
    echo "Error: ${PENGLAI_FLIES} does not exist."
    exit 1
fi

cd ${WORK_DIR}/penglai-selinux-driver/
#update penglai_linux.ko
make 
echo "copy penglai_linux.ko"
cp penglai_linux.ko ${PENGLAI_FLIES}

#update penglai_secure.ko
echo "make secure module"
make secure
if [ $? -ne 0 ]; then
    echo "Error: Failed to make secure module."
    exit 1
fi
echo "copy penglai_secure.ko"
cp penglai_linux.ko ${PENGLAI_FLIES}/penglai_secure.ko

echo "build penglai-selinux-sdk"
cd ${WORK_DIR}/penglai-selinux-sdk
make
cp host/host ${PENGLAI_FLIES}

#update dtb
echo "copy eic7700-hifive-premier-p550.dtb"
rm -f ${PENGLAI_FLIES}/eic7700-hifive-premier-p550.dtb
cp -f ${SECURE_KERNEL}/debian/linux-image/boot/dtbs/linux-image-6.6.18-eic7x/eswin/eic7700-hifive-premier-p550.dtb ${PENGLAI_FLIES}

#update secure image
cd ${PENGLAI_FLIES}
# echo "copy rootfs.cpio.gz"
# cp ${WORK_DIR}/source/secure-linux-eswin/rootfs.cpio.gz .
echo "copy vmlinuz-6.6.18-eic7x"
cp ${SECURE_KERNEL}/debian/linux-image/boot/vmlinuz-6.6.18-eic7x . || { echo "Error: Failed to copy vmlinuz-6.6.18-eic7x"; exit 1; }
rm -f secure_linux.img
cp vmlinuz-6.6.18-eic7x vmlinuz-6.6.18-eic7x.gz || { echo "Error: Failed to copy vmlinuz file"; exit 1; }
gunzip -c vmlinuz-6.6.18-eic7x.gz > secure_img.img || { echo "Error: Failed to decompress vmlinuz file"; exit 1; }
rm -f vmlinuz-6.6.18-eic7x.gz

echo "make run.sh"
rm -f run.sh
echo "#!/bin/bash" > run.sh
echo "sudo /usr/sbin/insmod penglai_linux.ko" >> run.sh
echo "./host run -image secure_img.img -imageaddr 0xc0000000 -dtb eic7700-hifive-premier-p550.dtb -dtbaddr 0x186000000 -cssfile ccs-file" >> run.sh
echo 'echo "启动执行完毕"' >> run.sh
# echo '# 添加持续输出的提示' >> run.sh
# echo 'while true; do' >> run.sh
# echo '    echo "启动执行完毕。如果您需要，请按 Ctrl+C 退出。"' >> run.sh
# echo '    sleep 3  # 暂停5秒再输出，避免不会刷屏' >> run.sh
# echo 'done' >> run.sh
chmod +x run.sh

echo "make test.sh"
rm -f test.sh
echo "#!/bin/bash" > test.sh
echo "sudo /usr/sbin/insmod penglai_linux.ko" >> test.sh
echo "./host attest -nonce 0x1234" >> test.sh
echo 'echo "attest测试执行完毕"' >> test.sh
chmod +x test.sh

#update css
echo "copy test.css"
cd ${WORK_DIR}/penglai-selinux-sdk/sign_tool/eswin-test
cp ${PENGLAI_FLIES}/secure_img.img sec-image
cp ${PENGLAI_FLIES}/eic7700-hifive-premier-p550.dtb sec-dtb.dtb
../penglai_sign sign -image sec-image -imageaddr 0xc0000000 -dtb sec-dtb.dtb -dtbaddr 0x186000000 -key SM2PrivateKey.pem -out ccs-file
cp -f ${WORK_DIR}/penglai-selinux-sdk/sign_tool/eswin-test/ccs-file ${PENGLAI_FLIES}


cd ${PENGLAI_FLIES}
ls -l -h