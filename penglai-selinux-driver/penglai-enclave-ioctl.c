#include "penglai-enclave-ioctl.h"
#include "syscall.h"

void printHex(unsigned char *c, int n)
{
	int i;
	for (i = 0; i < n; i+=16) {
		printk("0x%02X, 0x%02X, 0x%02X, 0x%02X,  0x%02X, 0x%02X, 0x%02X, 0x%02X,  0x%02X, 0x%02X, 0x%02X, 0x%02X,  0x%02X, 0x%02X, 0x%02X, 0x%02X, ", 
            c[i], c[i+1], c[i+2], c[i+3], c[i+4], c[i+5], c[i+6], c[i+7], c[i+8], c[i+9], c[i+10], c[i+11], c[i+12], c[i+13], c[i+14], c[i+15]);
	}
}

int penglai_load_and_run_linux(struct file *filep, unsigned long args)
{
    struct penglai_enclave_user_param *enclave_param = (struct penglai_enclave_user_param *)args;
    unsigned long payload_bin_start = (unsigned long)(__va(enclave_param->bin_loadaddr));
    unsigned long payload_dtb_start = (unsigned long)(__va(enclave_param->dtb_loadaddr));
    struct tee_sbi_param_t *tee_sbi_param = kmalloc(sizeof(struct tee_sbi_param_t), GFP_KERNEL);
    int ret;

    ret = load_linux();
    if(ret)
        goto out;

    dprintk("KERNEL MODULE : hello qy\n");
    dprintk("KERNEL MODULE : load linux_img: linear va: 0x%lx, and pa: 0x%lx\n", payload_bin_start, (unsigned long)(__pa(payload_bin_start)));
    if(copy_from_user((void*)payload_bin_start, (void*)enclave_param->bin_ptr, enclave_param->bin_size))
	{
		printk("KERNEL MODULE : bin copy from the user is failed\n");
		ret = -EFAULT;
        goto out;
	}

    dprintk("KERNEL MODULE : load linux dtb: linear va: 0x%lx, and pa: 0x%lx\n", payload_dtb_start, (unsigned long)(__pa(payload_dtb_start)));
    if(copy_from_user((void*)payload_dtb_start, (void*)enclave_param->dtb_ptr, enclave_param->dtb_size))
	{
		printk("KERNEL MODULE : dtb copy from the user is failed\n");
		ret = -EFAULT;
        goto out;
	}

    dprintk("KERNEL MODULE : load css file\n");
    if(enclave_param->dtb_size < sizeof(enclave_css_t))
    {
        printk("KERNEL MODULE : css file is too small\n");
        ret = -EFAULT;
        goto out;
    }
    if(copy_from_user(&(tee_sbi_param->enclave_css), (void*)enclave_param->css_ptr, sizeof(enclave_css_t)))
    {
        printk("KERNEL MODULE : css copy from the user is failed\n");
		ret = -EFAULT;
        goto out;
    }

    dprintk("KERNEL MODULE : ecall run sec linux\n");
    tee_sbi_param->bin_loadaddr = enclave_param->bin_loadaddr;
    tee_sbi_param->bin_size = enclave_param->bin_size;
    tee_sbi_param->dtb_loadaddr = enclave_param->dtb_loadaddr;
    tee_sbi_param->dtb_size = enclave_param->dtb_size;

    ret = run_linux(tee_sbi_param);

    dprintk("KERNEL MODULE : bye\n");

out:
    kfree(tee_sbi_param);
    return ret;
}

int penglai_attest_linux(struct file *filep, unsigned long args)
{
    struct penglai_enclave_ioctl_attest_tee *enclave_param = (struct penglai_enclave_ioctl_attest_tee *)args;
    struct tee_report_t* report = kmalloc(sizeof(struct tee_report_t), GFP_KERNEL);
    int ret;

    dprintk("KERNEL MODULE : hello qy\n");
    dprintk("KERNEL MODULE : ecall attest sec linux\n");
    ret = attest_linux(report, enclave_param->nonce);
    if(ret == -2UL){
        printk("KERNEL MODULE : TEE haven't finished boot yet\n");
    }

    enclave_param->report = *report;

    dprintk("KERNEL MODULE : bye\n");
    kfree(report);
    return ret;
}

int penglai_sign_random_data(struct file *filep, unsigned long args)
{
    struct penglai_enclave_ioctl_random_sign *report_request = (struct penglai_enclave_ioctl_random_sign *)args;
    struct random_sign_request_t *request = kmalloc(sizeof(struct random_sign_request_t), GFP_KERNEL);
    struct random_sign_response_t *response = kmalloc(sizeof(struct random_sign_response_t), GFP_KERNEL);

    dprintk("KERNEL MODULE : ecall sign random data\n");
    int ret;
    if (report_request == NULL || request == NULL || response == NULL)
    {
        printk("KERNEL MODULE : request or response is NULL\n");
        return -EFAULT;
    }
    memcpy(request, &report_request->random_sign_request, sizeof(struct random_sign_request_t));

    // for debug
    dprintk("KERNEL MODULE : random data: ");
    printHex(request->random_data, request->random_len);
    dprintk("\n");
    ret = sign_random_data(request, response);

    if (ret < 0)
    {
        printk("KERNEL MODULE : sign random data failed\n");
        kfree(request);
        kfree(response);
        return ret;
    }

    dprintk("KERNEL MODULE : sign random data success\n");
    // Copy the response back to the user space
    memcpy(&report_request->random_sign_response, response, sizeof(struct random_sign_response_t));
    dprintk("KERNEL MODULE : bye. ret = %d\n", ret);

    kfree(request);
    kfree(response);
    return ret;
}

int penglai_get_secret_key(struct file *filep, unsigned long args)
{
    struct penglai_enclave_ioctl_get_secret_key *request = (struct penglai_enclave_ioctl_get_secret_key *)args;
    unsigned char* secret_key = kmalloc(PRIVATE_KEY_SIZE, GFP_KERNEL);
    int ret;

    dprintk("KERNEL MODULE : ecall get secret key\n");
    ret = read_secure_key(secret_key, PRIVATE_KEY_SIZE);
    if (ret < 0)
    {
        printk("KERNEL MODULE : get secret key failed\n");
        return ret;
    }

    // Copy the secret key back to the user space
    memcpy(request->secure_key, secret_key, PRIVATE_KEY_SIZE);
    dprintk("KERNEL MODULE : bye. ret = %d\n", ret);

    return ret;
}

long penglai_enclave_ioctl(struct file *filep, unsigned int cmd, unsigned long args)
{
    char ioctl_data[1024];
    int ioc_size, ret;

    ioc_size = _IOC_SIZE(cmd);
    if (ioc_size > sizeof(ioctl_data))
    {
        printk("KERNEL MODULE : ioc_data buff is not enough\n");
        return -EFAULT;
    }

    if (copy_from_user(ioctl_data, (void *)args, ioc_size))
    {
        printk("KERNEL MODULE : copy from the user is failed\n");
        return -EFAULT;
    }

    dprintk("KERNEL MODULE : ioctl sign random data, ioctl_data: %p _pa(ioctl_data): %lx\n", ioctl_data, __pa(ioctl_data));
    dprintk("KERNEL MODULE : ioctl sign random data, ioctl_data size: %d\n", ioc_size); 
    dprintk("KERNEL MODULE : ioctl sign random data\n");
    dprintk("KERNEL MODULE : ioctl_data: /n");
    for(int i = 0; i < ioc_size; i += 16)
    {
        printHex((unsigned char *)(ioctl_data + i), (ioc_size - i < 16) ? (ioc_size - i) : 16);
    }


    switch (cmd)
    {
    case PENGLAI_IOC_LOAD_AND_RUN_LINUX:
        ret = penglai_load_and_run_linux(filep, (unsigned long)ioctl_data);
        break;
    case PENGLAI_IOC_ATTEST_LINUX:
        ret = penglai_attest_linux(filep, (unsigned long)ioctl_data);
        break;
    case PENGLAI_IOC_SIGN_RANDOM_DATA:
        // for debug,print the ioctl data
        ret = penglai_sign_random_data(filep, (unsigned long)ioctl_data);
        break;
    case PENGLAI_IOC_GET_SECRET_KEY:
        ret = penglai_get_secret_key(filep, (unsigned long)ioctl_data);
        break;
    default:
        return -EFAULT;
    }

    if (copy_to_user((void *)args, ioctl_data, ioc_size))
    {
        printk("KERNEL MODULE: ioc_data buff is not enough\n");
        return -EFAULT;
    }
    return ret;
}
