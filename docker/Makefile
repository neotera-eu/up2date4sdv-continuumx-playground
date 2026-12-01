# ContinuumX playground helpers.
#
# make build              build core images (not dtpublisher)
# make build cloud        build one service (mqtt-broker|cloud|edge|servicebus-demo|firmware-catalog)
# make build dtpublisher  clone ContinuumX dt-publisher + build optional I-4 image
# make run                start core stack + show connection info
# make run dtpublisher    start optional dtpublisher (compose profile; core stays independent)
# make down               stop containers
# make delete             remove containers (keep volumes and images)
# make prune              remove containers, volumes and project images
# make info               show SSH / URLs / MQTT info again
# make revert             restore /etc/hosts from /etc/hosts.backup

COMPOSE      ?= podman compose
COMPOSE_FILE ?= compose.yaml
export COMPOSE_FILE

SERVICES := mqtt-broker cloud edge servicebus-demo firmware-catalog
OPTIONAL_SERVICES := dtpublisher
ARGS := $(filter-out build run down delete prune info revert help dtpublisher-src,$(MAKECMDGOALS))

DTPUBLISHER_REPO ?= git@github.com:neotera-eu/continuumx.git
DTPUBLISHER_REF  ?= dt-publisher
DTPUBLISHER_SRC  := dtpublisher/.src

.has_dtpublisher = $(filter dtpublisher,$(ARGS))

.PHONY: help build run down delete prune info revert dtpublisher-src $(SERVICES) $(OPTIONAL_SERVICES)

help:
	@echo "Targets:"
	@echo "  make build [service...]   Build images (default: core only)"
	@echo "  make run [service...]     Host prep + start stack (full run prints info)"
	@echo "  make down                 Stop containers"
	@echo "  make delete               Remove containers (keep volumes/images)"
	@echo "  make prune                Remove containers + volumes + project images"
	@echo "  make info                 Print connection info"
	@echo "  make revert               Restore /etc/hosts from /etc/hosts.backup"
	@echo ""
	@echo "Optional I-4 publisher (does not affect the core stack):"
	@echo "  make build dtpublisher    Clone ContinuumX ($(DTPUBLISHER_REF)) + build image"
	@echo "  make run dtpublisher      Start dtpublisher via compose profile"
	@echo ""
	@echo "Host prep (automatic on make run):"
	@echo "  - loads overlay + br_netfilter and sets bridge/inotify sysctls"
	@echo "  - warns on conflicting /etc/hosts names (cloud, u2deb-*, mqtt-broker)"
	@echo "    and can backup + replace with a clean file (make revert undoes it)"
	@echo "  Needs sudo or run0 once."
	@echo ""
	@echo "Core services: $(SERVICES)"
	@echo "Optional:      $(OPTIONAL_SERVICES)  (profile: dtpublisher)"

$(SERVICES) $(OPTIONAL_SERVICES):
	@:

dtpublisher-src:
	@if [ ! -d "$(DTPUBLISHER_SRC)/.git" ]; then \
	  echo "cloning $(DTPUBLISHER_REPO) ($(DTPUBLISHER_REF)) into $(DTPUBLISHER_SRC)"; \
	  git clone --depth 1 --branch "$(DTPUBLISHER_REF)" "$(DTPUBLISHER_REPO)" "$(DTPUBLISHER_SRC)"; \
	else \
	  echo "updating $(DTPUBLISHER_SRC) to origin/$(DTPUBLISHER_REF)"; \
	  git -C "$(DTPUBLISHER_SRC)" fetch --depth 1 origin "$(DTPUBLISHER_REF)"; \
	  git -C "$(DTPUBLISHER_SRC)" checkout --detach FETCH_HEAD; \
	fi
	@test -f "$(DTPUBLISHER_SRC)/cloud/cmd/dtpublisher/dtpublisher.go" \
	  || { echo "missing dtpublisher sources under $(DTPUBLISHER_SRC)"; exit 1; }

build:
	@test -x ../bin/mapper/linux-amd64/virtual-ethernet-mapper \
	  || { echo "missing bin/mapper (run: git submodule update --init --recursive)"; exit 1; }
	@test -x ../bin/ecu/linux-amd64/virtual-thermal-ecu-sim-1.0.0 \
	  || { echo "missing bin/ecu amd64 (run: git submodule update --init --recursive)"; exit 1; }
	@test -x ../bin/ecu/linux-amd64/virtual-tire-pressure-ecu-sim-1.0.0 \
	  || { echo "missing bin/ecu amd64 tire binaries"; exit 1; }
	@test -x ../bin/ecu/linux-arm64/virtual-thermal-ecu-sim-1.0.0 \
	  || { echo "missing bin/ecu arm64 (run: git submodule update --init --recursive)"; exit 1; }
	@test -x ../bin/ecu/linux-arm64/virtual-tire-pressure-ecu-sim-1.0.0 \
	  || { echo "missing bin/ecu arm64 tire binaries"; exit 1; }
ifeq ($(strip $(ARGS)),)
	$(COMPOSE) build
else ifneq ($(.has_dtpublisher),)
	@$(MAKE) --no-print-directory dtpublisher-src
	COMPOSE_PROFILES=dtpublisher $(COMPOSE) build $(ARGS)
else
	$(COMPOSE) build $(ARGS)
endif

run:
ifeq ($(strip $(ARGS)),)
	@bash ./host-prep.sh
	$(COMPOSE) up -d
	@$(MAKE) --no-print-directory info
else ifneq ($(.has_dtpublisher),)
	@# Optional publisher only: host modules were already set up for the core stack.
	COMPOSE_PROFILES=dtpublisher $(COMPOSE) up -d $(ARGS)
else
	@bash ./host-prep.sh
	$(COMPOSE) up -d $(ARGS)
endif

down:
	$(COMPOSE) stop

delete:
	COMPOSE_PROFILES=dtpublisher $(COMPOSE) down --remove-orphans

prune:
	COMPOSE_PROFILES=dtpublisher $(COMPOSE) down -v --rmi local --remove-orphans

info:
	@bash ./print-info.sh

revert:
	@bash ./host-revert.sh
