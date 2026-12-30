#!/bin/sh
# Partition layout is board-specific. Keep the UUID-based fstab from mkrootfs.
set -e
ssh-keygen -A
