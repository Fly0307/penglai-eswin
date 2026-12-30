##
## Author: Dong Du
## Description:
## 	The file now assumes the kernel located in ../openeuler-kernel,
##	if you would like to use your own one, please change the path

CROSS_COMPILE ?= riscv64-linux-gnu-
obj-m += penglai_linux.o
CFLAGS_penglai-enclave-ioctl.o += -iquote $(WORK_DIR)/source/opensbi-eswin/include/sm
penglai_linux-objs := penglai-enclave-driver.o \
	penglai-enclave.o \
	penglai-enclave-ioctl.o 

all:
	make -C ${WORK_DIR}/HF106/linux-eswin CROSS_COMPILE=$(CROSS_COMPILE) ARCH=riscv M=$(CURDIR) modules

secure:
	make -C ${WORK_DIR}/HF106/secure-linux-eswin CROSS_COMPILE=$(CROSS_COMPILE) ARCH=riscv M=$(CURDIR) modules

clean:
	make -C ${WORK_DIR}/HF106/linux-eswin ARCH=riscv M=$(CURDIR) clean
