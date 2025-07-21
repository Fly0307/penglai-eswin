#include "penglai-enclave.h"
#include "util.h"
#include <assert.h>
#include <stdlib.h>

void hash_test()
{
    struct PLenclave *enclave = malloc(sizeof(struct PLenclave));
    PLenclave_init(enclave);
    if (enclave->fd < 0)
    {
        fprintf(stderr, "Failed to open enclave device\n");
        goto clear_return;
    }
    struct random_sign_request_t* request = malloc(sizeof(struct random_sign_request_t));
    struct random_sign_response_t* response = malloc(sizeof(struct random_sign_response_t));
    memset(request, 0, sizeof(struct random_sign_request_t));
    memset(response, 0, sizeof(struct random_sign_response_t));
    request->random_len = 32; // Fixed size random data
    for (int i = 0; i < request->random_len; i++)
    {
        request->random_data[i] = i; // Fill with some data
    }
    int ret = PLenclave_sign_random_data(enclave, request, response);
    if (ret < 0)
    {
        fprintf(stderr, "Failed to sign random data\n");
        goto clear_return;
    }
    printf("Hash of random data: \n");
    printHex(response->hash, HASH_SIZE);
    printf("Signature of the hash: \n");
    printHex(response->signature, SIGNATURE_SIZE);
    printf("SM public key for verification: \n");
    printHex(response->sm_pub_key, PUBLIC_KEY_SIZE);
clear_return:
    PLenclave_finalize(enclave);
    free(enclave);
}


int main(int argc, char **argv)
{
    printf("Welcome to PENGLAI REE_HOST!\n");
    hash_test();
    return 0;
}
