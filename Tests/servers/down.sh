#!/bin/bash
docker rm -f hub-test host-test
docker network rm vpsbar
docker rmi vpsbar-hub-test vpsbar-host-test
rm -rf "${TMPDIR:-/tmp}/vpsbar-servers"
