SHELL := /bin/sh
UNAME_S := $(shell uname -s)
.PHONY: image seeds seed-go test test-bridge lint install

ifeq ($(UNAME_S),Linux)
IMAGE_NET := --network=host
endif

image:
	docker build $(IMAGE_NET) --build-arg AGENT_HOME_PATH=$(HOME) --build-arg AGENT_UID=$(shell id -u) --build-arg AGENT_GID=$(shell id -g) -t pi-agent-base -f image/Dockerfile image/

seeds: seed-go
seed-go:
	docker run --rm -v pi-agent_gomodcache:/dst -v $(HOME)/go/pkg/mod:/src:ro alpine \
	  sh -c 'cp -a /src/. /dst/ && chown -R $(shell id -u):$(shell id -g) /dst'

test: test-bridge
	bash tests/test-pi-run.sh
	bash tests/test-entrypoint.sh
	bash tests/test-sync.sh

test-bridge:
	python3 -m unittest tests/test_herdr_bridge.py

lint:
	for script in bin/pi-run bin/pi launch/lib.sh launch/steps/*.sh image/entrypoint.sh scripts/install.sh tests/test-pi-run.sh tests/test-entrypoint.sh tests/test-sync.sh platform/macos/sandbox-sync platform/fedora/lib.sh platform/macos/lib.sh platform/fedora/install/*.sh platform/macos/install/*.sh; do bash -n "$$script" || exit 1; done
	shellcheck bin/pi-run bin/pi launch/lib.sh launch/steps/*.sh image/entrypoint.sh scripts/install.sh tests/test-pi-run.sh tests/test-entrypoint.sh tests/test-sync.sh platform/macos/sandbox-sync platform/fedora/lib.sh platform/macos/lib.sh platform/fedora/install/*.sh platform/macos/install/*.sh
	python3 -m py_compile bin/herdr-sock-bridge platform/fedora/bridge-transport.py platform/macos/bridge-transport.py

install:
	bash ./scripts/install.sh
