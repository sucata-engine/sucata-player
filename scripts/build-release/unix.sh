#!/usr/bin/env bash

set -e

echo "Building Sucata for Unix..."

LINKER_FLAGS="-rdynamic"
if [ -n "$SUCATA_LINKER_FLAGS" ]; then
  LINKER_FLAGS="$LINKER_FLAGS $SUCATA_LINKER_FLAGS"
fi

echo "Building sucata-player..."
odin build src/ -out:sucata-player -extra-linker-flags:"$LINKER_FLAGS" -o:speed

echo "Done!"
