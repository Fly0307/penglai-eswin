CC=riscv64-linux-gnu-gcc

HOST=hashtest

all:
	$(CC) -o $(HOST) -static -I ../lib/include/  hashtest.c util.c ../lib/libpenglai-enclave-host.a  -lpthread

clean:
	rm -f *.o $(HOST)
