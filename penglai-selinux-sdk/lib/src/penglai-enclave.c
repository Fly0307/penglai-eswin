#include "penglai-enclave.h"

void PLenclave_init(struct PLenclave *PLenclave)
{
    PLenclave->bin_file = NULL;
    PLenclave->dtb_file = NULL;
    PLenclave->css_file = NULL;
    PLenclave->fd = open(PENGLAI_ENCLAVE_DEV_PATH, O_RDWR);
    if (PLenclave->fd < 0)
    {
        fprintf(stderr, "LIB: cannot open enclave dev\n");
    }
}

void PLenclave_finalize(struct PLenclave *PLenclave)
{
    if (PLenclave->fd >= 0)
        close(PLenclave->fd);
}

int PLenclave_load_and_run(struct PLenclave *PLenclave, 
                           struct elf_args *u_bin_file, unsigned long bin_loadaddr, 
                           struct elf_args *u_dtb_file, unsigned long dtb_loadaddr, struct elf_args *u_css_file)
{
    int ret = 0;
    if (!u_bin_file)
    {
        fprintf(stderr, "LIB: bin_file is not existed\n");
        return -1;
    }

    PLenclave->bin_file = u_bin_file;
    PLenclave->user_param.bin_ptr = (unsigned long)u_bin_file->ptr;
    PLenclave->user_param.bin_size = u_bin_file->size;
    PLenclave->user_param.bin_loadaddr = bin_loadaddr;

    if (PLenclave->user_param.bin_ptr == 0 || PLenclave->user_param.bin_size <= 0)
    {
        fprintf(stderr, "LIB: ioctl create enclave: bin_ptr is NULL\n");
        return -1;
    }

    if (!u_dtb_file)
    {
        fprintf(stderr, "LIB: bin_file is not existed\n");
        return -1;
    }

    PLenclave->dtb_file = u_dtb_file;
    PLenclave->user_param.dtb_ptr = (unsigned long)u_dtb_file->ptr;
    PLenclave->user_param.dtb_size = u_dtb_file->size;
    PLenclave->user_param.dtb_loadaddr = dtb_loadaddr;

    if (PLenclave->user_param.dtb_ptr == 0 || PLenclave->user_param.dtb_size <= 0)
    {
        fprintf(stderr, "LIB: ioctl create enclave: dtb_ptr is NULL\n");
        return -1;
    }

    PLenclave->css_file = u_css_file;
    PLenclave->user_param.css_ptr = (unsigned long)u_css_file->ptr;
    PLenclave->user_param.css_size = u_css_file->size;
    if (PLenclave->user_param.css_ptr == 0 || PLenclave->user_param.css_size <= 0)
    {
        fprintf(stderr, "LIB: ioctl create enclave: dtb_ptr is NULL\n");
        return -1;
    }

    ret = ioctl(PLenclave->fd, PENGLAI_IOC_LOAD_AND_RUN_LINUX, &(PLenclave->user_param));
    if (ret < 0)
    {
        fprintf(stderr, "LIB: ioctl create enclave is failed\n");
        return -1;
    }

    return 0;
}

int PLenclave_attest(struct PLenclave *PLenclave, unsigned long nonce)
{
    int ret = 0;

    PLenclave->attest_param.nonce = nonce;

    ret = ioctl(PLenclave->fd, PENGLAI_IOC_ATTEST_LINUX, &(PLenclave->attest_param));
    if (ret < 0)
    {
        fprintf(stderr, "LIB: ioctl attest enclave is failed\n");
        return -1;
    }

    return 0;
}
static void printHex(unsigned char *c, int n)
{
	int i;
	for (i = 0; i < n; i+=16) {
		printf("0x%02X, 0x%02X, 0x%02X, 0x%02X,  0x%02X, 0x%02X, 0x%02X, 0x%02X,  0x%02X, 0x%02X, 0x%02X, 0x%02X,  0x%02X, 0x%02X, 0x%02X, 0x%02X, ", 
            c[i], c[i+1], c[i+2], c[i+3], c[i+4], c[i+5], c[i+6], c[i+7], c[i+8], c[i+9], c[i+10], c[i+11], c[i+12], c[i+13], c[i+14], c[i+15]);
	}
}

int PLenclave_sign_random_data(struct PLenclave *PLenclave, 
                                      struct random_sign_request_t *request, 
                                      struct random_sign_response_t *response)
{
    int ret = 0;
    struct penglai_enclave_ioctl_random_sign *sign_request;

    sign_request = (struct penglai_enclave_ioctl_random_sign *)malloc(sizeof(struct penglai_enclave_ioctl_random_sign));

    if (!sign_request || !request || !response)
    {
        fprintf(stderr, "LIB: request or response is NULL\n");
        return -1;
    }

    memcpy(&sign_request->random_sign_request, request, sizeof(struct random_sign_request_t));
    sign_request->random_sign_response = (struct random_sign_response_t){0}; // Initialize response

    // for debug: print the random data
    printf("[debug]: random data: ");
    printHex(sign_request->random_sign_request.random_data, sign_request->random_sign_request.random_len);
    printf("\n");
    printf("[debug]:penglai_enclave_ioctl_random_sign length: %lu\n", sizeof(struct penglai_enclave_ioctl_random_sign));
    ret = ioctl(PLenclave->fd, PENGLAI_IOC_SIGN_RANDOM_DATA, sign_request);
    if (ret < 0)
    {
        fprintf(stderr, "LIB: ioctl sign random data is failed\n");
        return -1;
    }

    memcpy(response, &sign_request->random_sign_response, sizeof(struct random_sign_response_t));
    free(sign_request);
    return 0;
}

int penglai_sign_random_data(struct random_sign_request_t *request, 
                             struct random_sign_response_t *response)
{
    struct PLenclave PLenclave;
    PLenclave_init(&PLenclave);
    
    int ret = PLenclave_sign_random_data(&PLenclave, request, response);
    if (ret < 0)
    {
        fprintf(stderr, "LIB: penglai_sign_random_data failed\n");
        PLenclave_finalize(&PLenclave);
        return -1;
    }
    // clear response public key
    memset(response->sm_pub_key, 0, PUBLIC_KEY_SIZE);
    PLenclave_finalize(&PLenclave);

    return ret;
}

int PLenclave_get_secret_key(struct PLenclave *PLenclave, struct penglai_enclave_ioctl_get_secret_key *request)
{
    int ret = 0;
    struct penglai_enclave_ioctl_get_secret_key secret_key_request;
    memset(&secret_key_request.secure_key, 0, PRIVATE_KEY_SIZE); // Initialize to zero

    if (!request)
    {
        fprintf(stderr, "LIB: request is NULL\n");
        return -1;
    }

    ret = ioctl(PLenclave->fd, PENGLAI_IOC_GET_SECRET_KEY, &secret_key_request);
    if (ret < 0)
    {
        fprintf(stderr, "LIB: ioctl get secret key is failed\n");
        return -1;
    }

    memcpy(request->secure_key, secret_key_request.secure_key, PRIVATE_KEY_SIZE);
    return 0;
}


int penglai_get_secret_key(unsigned char* secret_key, unsigned long key_size)
{
    struct PLenclave PLenclave;
    PLenclave_init(&PLenclave);

    if (key_size != PRIVATE_KEY_SIZE)
    {
        fprintf(stderr, "LIB: key_size is not equal to PRIVATE_KEY_SIZE\n");
        PLenclave_finalize(&PLenclave);
        return -1;
    }

    struct penglai_enclave_ioctl_get_secret_key secret_key_request;
    memset(&secret_key_request.secure_key, 0, PRIVATE_KEY_SIZE); // Initialize to zero
    int ret = PLenclave_get_secret_key(&PLenclave, &secret_key_request);
    if (ret < 0)
    {
        fprintf(stderr, "LIB: penglai_get_secret_key failed\n");
        PLenclave_finalize(&PLenclave);
        return -1;
    }

    memcpy(secret_key, secret_key_request.secure_key, key_size);

    PLenclave_finalize(&PLenclave);
    return ret;
}