#!/bin/bash
docker rm -f hub-test host-test alpine-test
docker network rm vpsbar
docker rmi vpsbar-hub-test vpsbar-host-test vpsbar-alpine-test
rm -rf "${TMPDIR:-/tmp}/vpsbar-servers"
