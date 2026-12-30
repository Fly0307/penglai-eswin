"""Prepare only the login files needed by each HF106 rootfs builder."""
import os
import secrets
import subprocess
import sys
from pathlib import Path


def prepare(work, config):
    sides = ('normal', 'secure')
    names = {side + suffix for side in sides
             for suffix in ('.password', '.root.password', '.pub')}
    if config is not None:
        if not config.is_absolute() or not config.is_dir():
            sys.exit('HF106_LOGIN_DIR must be an absolute directory')
        files = list(config.iterdir())
        if not files or any(p.name not in names or p.is_symlink() or not p.is_file()
                            for p in files):
            sys.exit('Use a dedicated HF106_LOGIN_DIR containing only login files')
    for side in sides:
        dest = work / side
        dest.mkdir(mode=0o700)
        for user, suffix in [('eswin', '.password'), ('root', '.root.password')]:
            source = config / (side + suffix) if config else None
            if source and source.exists():
                if source.stat().st_mode & 0o077:
                    sys.exit(f'Protect {source.name} with chmod 600')
                value = source.read_bytes().removesuffix(b'\n')
                if not value or any(c in value for c in b'\r\n\0:') or len(value) > 256:
                    sys.exit(f'Invalid password in {source.name}')
            elif user == 'eswin':
                value = secrets.token_hex(12).encode()
                (dest / 'generated').touch()
            else:
                continue
            (dest / (user + '.password')).write_bytes(value + b'\n')

        public = config / (side + '.pub') if config else None
        if public and public.exists():
            line = public.read_bytes().removesuffix(b'\n')
            fields = line.split()
            if (len(fields) < 2 or fields[0] not in (b'ssh-ed25519', b'ssh-rsa')
                    or any(c in line for c in b'\r\n\0')):
                sys.exit(f'Expected one OpenSSH Ed25519 or RSA public key in {public.name}')
            key = dest / 'authorized_keys'
            key.write_bytes(b' '.join(fields[:2]) + b'\n')
            subprocess.run(['ssh-keygen', '-lf', str(key)], check=True)


if __name__ == '__main__':
    os.umask(0o077)
    folder = os.environ.get('HF106_LOGIN_DIR')
    prepare(Path(sys.argv[1]), Path(folder) if folder is not None else None)
