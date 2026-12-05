#!/usr/bin/env bash

uses_jvm() {
    [[ $1 == kotlin-jvm || $1 == android ]]
}
