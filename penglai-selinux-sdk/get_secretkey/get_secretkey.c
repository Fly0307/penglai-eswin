#include "penglai-enclave.h"
#include <stdlib.h>

// print 32 bytes directly in hex format:00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff
void printHex(unsigned char *c, int n)
{
    int i;
    for (i = 0; i < n; i++) {
        printf("%02x", c[i]);
        if ((i + 1) % 32 == 0) {
            printf("\n");
            return; // Print 32 bytes and return
        }
    }
}



int main(int argc, char **argv)
{   // read 32 bytes of secret key from enclave and print it
    unsigned char secret_key[PRIVATE_KEY_SIZE];
    int ret = penglai_get_secret_key(secret_key, PRIVATE_KEY_SIZE);
    if (ret < 0)
    {        fprintf(stderr, "Failed to get secret key\n");
        return -1;
    }
    // Print the secret key in hex format directly,eg: 00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff
    printHex(secret_key, PRIVATE_KEY_SIZE);
    return 0;
}
