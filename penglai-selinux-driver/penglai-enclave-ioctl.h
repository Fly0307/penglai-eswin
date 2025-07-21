#ifndef _PENGLAI_ENCLAVE_IOCTL
#define _PENGLAI_ENCLAVE_IOCTL
#include "penglai-enclave.h"
#include <linux/uaccess.h>
#include <linux/types.h>
#include <asm/timex.h>

#define DEBUG 1
#ifdef DEBUG
#define dprintk(fmt, args...) \
    printk(KERN_DEBUG "[Penglai Enclave] " fmt, ## args)
#else
#define dprintk(fmt, args...) \
    do { } while (0)
#endif

#define PENGLAI_IOC_LOAD_AND_RUN_LINUX \
	_IOR(PENGLAI_ENCLAVE_IOC_MAGIC, 0x00, struct penglai_enclave_user_param)
#define PENGLAI_IOC_ATTEST_LINUX \
	_IOR(PENGLAI_ENCLAVE_IOC_MAGIC, 0x01, struct penglai_enclave_ioctl_attest_tee)
#define PENGLAI_IOC_SIGN_RANDOM_DATA \
    _IOR(PENGLAI_ENCLAVE_IOC_MAGIC, 0x02, struct penglai_enclave_ioctl_random_sign)
#define PENGLAI_IOC_GET_SECRET_KEY \
    _IOR(PENGLAI_ENCLAVE_IOC_MAGIC, 0x03, struct penglai_enclave_ioctl_get_secret_key)

struct penglai_enclave_user_param
{
	unsigned long bin_ptr;
	unsigned long bin_size;
    unsigned long bin_loadaddr;
    unsigned long dtb_ptr;
    unsigned long dtb_size;
    unsigned long dtb_loadaddr;
    unsigned long css_ptr;
    unsigned long css_size;
};

struct penglai_enclave_ioctl_attest_tee
{
	unsigned long nonce;
	struct tee_report_t report;
};

struct penglai_enclave_ioctl_random_sign
{
    struct random_sign_request_t random_sign_request;
    struct random_sign_response_t random_sign_response;
};

struct penglai_enclave_ioctl_get_secret_key
{
    unsigned char secure_key[PRIVATE_KEY_SIZE]; // Secure key (Market ID)
};

long penglai_enclave_ioctl(struct file* filep, unsigned int cmd, unsigned long args);

#endif
