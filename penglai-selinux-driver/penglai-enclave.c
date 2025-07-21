#include "penglai-enclave.h"
#include "penglai-enclave-ioctl.h"

int load_linux()
{
	struct sbiret ret = {0};
	int retval;

	ret = SBI_CALL_0(SBI_SM_LOAD_SEC_LINUX);
	if (ret.error)
	{
		printk("KERNEL MODULE: sbi call load secure linux is failed \n");
	}
	retval = ret.value;
	return retval;
}

int run_linux(struct tee_sbi_param_t *tee_sbi_param)
{
	struct sbiret ret = {0};
	int retval;

	ret = SBI_CALL_1(SBI_SM_RUN_SEC_LINUX, __pa(tee_sbi_param));
	if (ret.error)
	{
		printk("KERNEL MODULE: sbi call run secure linux is failed \n");
	}
	retval = ret.value;
	return retval;
}

int attest_linux(struct tee_report_t *report, unsigned long nonce)
{
	struct sbiret ret = {0};
	int retval;
	dprintk("KERNEL MODULE: attest linux, report: %p _pa(report): %lx, nonce: %lx\n", report, __pa(report), nonce);
	ret = SBI_CALL_2(SBI_SM_ATTEST_SEC_LINUX, __pa(report), nonce);
	if (ret.error)
	{
		printk("KERNEL MODULE: sbi call attest secure linux is failed \n");
	}
	retval = ret.value;
	return retval;
}

int sign_random_data(struct random_sign_request_t *request, struct random_sign_response_t *response)
{
	struct sbiret ret = {0};
	int retval;
	dprintk("KERNEL MODULE: sign random data, request: %p _pa(request): %lx, response: %p _pa(response): %lx\n",
		request, __pa(request), response, __pa(response));
	ret = SBI_CALL_2(SBI_SM_SIGN_RANDOM_DATA, __pa(request), __pa(response));
	if (ret.error)
	{
		printk("KERNEL MODULE: sbi call sign random data is failed \n");
	}
	retval = ret.value;
	return retval;
}

int read_secure_key(unsigned char* secret_key, unsigned long key_size)
{
	struct sbiret ret = {0};
	int retval;
	dprintk("KERNEL MODULE: read secure key, secret_key: %p _pa(secret_key): %lx, key_size: %ld\n",
		secret_key, __pa(secret_key), key_size);
	ret = SBI_CALL_2(SBI_SM_GET_SEC_LINUX_KEY, __pa(secret_key), key_size);
	if (ret.error)
	{
		printk("KERNEL MODULE: sbi call read secure key is failed \n");
	}
	retval = ret.value;
	return retval;
}
