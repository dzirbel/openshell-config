#!/usr/bin/env bash

uses_jvm() {
    [[ $1 == kotlin-jvm || $1 == android ]]
}

toolchain_libc() {
    if [[ $1 == plasma ]]; then
        printf 'glibc\n'
    else
        printf 'musl\n'
    fi
}
