#!/bin/bash

# Exit on any error
set -e

# Check if WORK_DIR is set
if [ -z "${WORK_DIR}" ]; then
    echo "Error: WORK_DIR environment variable is not set."
    exit 1
fi

PENGLAI_FLIES="${WORK_DIR}/source/penglai-files"
SECURE_KERNEL="${WORK_DIR}/HF106/secure-linux-eswin"

# Check if PENGLAI_FLIES directory exists
if [ ! -d ${PENGLAI_FLIES} ]; then
    echo "Error: ${PENGLAI_FLIES} does not exist."
    exit 1
fi

# Update penglai_linux.ko
echo "Building penglai_linux.ko..."
cd ${WORK_DIR}/penglai-selinux-driver/ || { echo "Error: Failed to change directory to penglai-selinux-driver"; exit 1; }
make || { echo "Error: Failed to build penglai_linux.ko"; exit 1; }
echo "Copying penglai_linux.ko..."
cp penglai_linux.ko ${PENGLAI_FLIES} || { echo "Error: Failed to copy penglai_linux.ko"; exit 1; }

# Update penglai_secure.ko
echo "Building secure module..."
make secure || { echo "Error: Failed to build secure module"; exit 1; }
echo "Copying penglai_secure.ko..."
cp penglai_linux.ko ${PENGLAI_FLIES}/penglai_secure.ko || { echo "Error: Failed to copy penglai_secure.ko"; exit 1; }

# Build penglai-selinux-sdk
echo "Building penglai-selinux-sdk..."
cd ${WORK_DIR}/penglai-selinux-sdk || { echo "Error: Failed to change directory to penglai-selinux-sdk"; exit 1; }
make || { echo "Error: Failed to build penglai-selinux-sdk"; exit 1; }
cp host/host ${PENGLAI_FLIES} || { echo "Error: Failed to copy host binary"; exit 1; }
cp get_secretkey/get_secretkey ${PENGLAI_FLIES} || { echo "Error: Failed to copy get_secretkey"; exit 1; }
# Update DTB
echo "Copying eic7700-hifive-premier-p550.dtb..."
DTB_PATH="${SECURE_KERNEL}/debian/linux-image/boot/dtbs/linux-image-6.6.18-eic7x/eswin/eic7700-hifive-premier-p550.dtb"
if [ ! -f "${DTB_PATH}" ]; then
    echo "Error: DTB file ${DTB_PATH} does not exist."
    exit 1
fi
rm -f ${PENGLAI_FLIES}/eic7700-hifive-premier-p550.dtb
cp -f ${DTB_PATH} ${PENGLAI_FLIES} || { echo "Error: Failed to copy DTB file"; exit 1; }

# Update secure image
echo "Updating secure image..."
cd ${PENGLAI_FLIES} || { echo "Error: Failed to change directory to ${PENGLAI_FLIES}"; exit 1; }

VMLINUZ_PATH="${SECURE_KERNEL}/debian/linux-image/boot/vmlinuz-6.6.18-eic7x"
if [ ! -f "${VMLINUZ_PATH}" ]; then
    echo "Error: vmlinuz file ${VMLINUZ_PATH} does not exist."
    exit 1
fi

echo "Copying vmlinuz-6.6.18-eic7x..."
cp ${VMLINUZ_PATH} . || { echo "Error: Failed to copy vmlinuz-6.6.18-eic7x"; exit 1; }
rm -f secure_linux.img
cp vmlinuz-6.6.18-eic7x vmlinuz-6.6.18-eic7x.gz || { echo "Error: Failed to copy vmlinuz file"; exit 1; }
gunzip -c vmlinuz-6.6.18-eic7x.gz > secure_img.img || { echo "Error: Failed to decompress vmlinuz file"; exit 1; }
rm -f vmlinuz-6.6.18-eic7x.gz

# Create run.sh
echo "Creating run.sh..."
if ! cat > run.sh << 'EOF'
#!/bin/bash
sudo /usr/sbin/insmod penglai_linux.ko
./host run -image secure_img.img -imageaddr 0xc0000000 -dtb eic7700-hifive-premier-p550.dtb -dtbaddr 0x186000000 -cssfile ccs-file
echo "启动执行完毕"
EOF
then
    echo "Error: Failed to create run.sh"
    exit 1
fi
chmod +x run.sh || { echo "Error: Failed to set executable permission for run.sh"; exit 1; }

# Create test.sh
echo "Creating test.sh..."
if ! cat > test.sh << 'EOF'
#!/bin/bash
sudo /usr/sbin/insmod penglai_linux.ko
./host attest -nonce 0x1234
echo "attest测试执行完毕"
EOF
then
    echo "Error: Failed to create test.sh"
    exit 1
fi
chmod +x test.sh || { echo "Error: Failed to set executable permission for test.sh"; exit 1; }

# Update CSS
echo "Updating CSS files..."
cd ${WORK_DIR}/penglai-selinux-sdk/sign_tool/eswin-test || { echo "Error: Failed to change directory to sign_tool"; exit 1; }

# Check if source files exist
if [ ! -f "${PENGLAI_FLIES}/secure_img.img" ]; then
    echo "Error: ${PENGLAI_FLIES}/secure_img.img does not exist."
    exit 1
fi
if [ ! -f "${PENGLAI_FLIES}/eic7700-hifive-premier-p550.dtb" ]; then
    echo "Error: ${PENGLAI_FLIES}/eic7700-hifive-premier-p550.dtb does not exist."
    exit 1
fi

cp ${PENGLAI_FLIES}/secure_img.img sec-image || { echo "Error: Failed to copy secure_img.img"; exit 1; }
cp ${PENGLAI_FLIES}/eic7700-hifive-premier-p550.dtb sec-dtb.dtb || { echo "Error: Failed to copy DTB file"; exit 1; }

# Check if signing key exists
if [ ! -f "SM2PrivateKey.pem" ]; then
    echo "Error: SM2PrivateKey.pem not found."
    exit 1
fi

../penglai_sign sign -image sec-image -imageaddr 0xc0000000 -dtb sec-dtb.dtb -dtbaddr 0x186000000 -key SM2PrivateKey.pem -out ccs-file || { echo "Error: Signing operation failed"; exit 1; }
cp -f ccs-file ${PENGLAI_FLIES} || { echo "Error: Failed to copy ccs-file"; exit 1; }

# Final listing
cd ${PENGLAI_FLIES} || { echo "Error: Failed to change directory to ${PENGLAI_FLIES}"; exit 1; }
ls -l -h

echo "All operations completed successfully."