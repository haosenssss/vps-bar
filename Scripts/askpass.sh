#!/bin/sh
# ssh runs this to get the password that the app put in the environment.
printf '%s\n' "$VPSBAR_PASSWORD"
