CC=riscv64-linux-gnu-gcc

HOST=get_secretkey

all:
	$(CC) -o $(HOST) -static -I ../lib/include/  get_secretkey.c ../lib/libpenglai-enclave-host.a  -lpthread

clean:
	rm -f *.o $(HOST)
