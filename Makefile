# Yana-chan 4K
#
# Local:
#   make deps      install the Go and npm dependencies
#   make run       build everything and serve the dashboard on one port
#   make dev       hot-reloading backend and frontend on two ports
#   make down      stop everything running locally
#
# Kubernetes:
#   make k8s-up    cluster, image, deploy, wait, tunnel -- one command
#   make k8s-down  tear it all back down again
#
# Run `make help` for the full list.

SHELL := /bin/bash

API_PORT      ?= 19080
WEB_PORT      ?= 19090
API_HOST      ?= 127.0.0.1

IMAGE_NAME    ?= yanachan
IMAGE_TAG     ?= dev
IMAGE         := $(IMAGE_NAME):$(IMAGE_TAG)

ROOT      := $(shell pwd)
BACKEND   := $(ROOT)/backend
FRONTEND  := $(ROOT)/frontend
EMBED_DIR := $(BACKEND)/internal/webui/dist
BIN       := $(ROOT)/bin/yanachan
RUN_DIR   := $(ROOT)/.run

VERSION    := $(shell cat $(ROOT)/VERSION 2>/dev/null || echo dev)
COMMIT     := $(shell git rev-parse --short HEAD 2>/dev/null || echo none)
# The commit's time, not now: the same commit then builds the same binary, and
# docker reuses the go build layer instead of redoing it on every make images.
BUILD_DATE := $(shell TZ=UTC git log -1 --format=%cd --date=format-local:%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo unknown)
BUILDINFO  := github.com/christiannarbon/yanachan-4k/backend/internal/buildinfo
LDFLAGS    := -s -w -X $(BUILDINFO).Version=$(VERSION) -X $(BUILDINFO).Commit=$(COMMIT) -X $(BUILDINFO).Date=$(BUILD_DATE)

DEV_ORIGIN := http://localhost:$(WEB_PORT)

# Kubernetes: the developer loop installs the chart (CHART, below) in local mode.
NS           := yana-chan-4k
RELEASE      := yanachan
CHART_VALUES ?= $(ROOT)/deploy/values-local.yaml
K8S_SECRET   := $(RELEASE)
PF_PORT    ?= $(API_PORT)
PF_PID     := .k8s-portforward.pid
PF_LOG     := .k8s-portforward.log

# A minikube profile is not always called "minikube" -- the kube context carries
# the profile name, so ask minikube whether it owns the context rather than
# matching the name. Expects $$ctx to be set by the recipe using it.
IS_MINIKUBE = minikube profile list -o json 2>/dev/null | grep -q '"Name":"'"$$ctx"'"'

.DEFAULT_GOAL := help

.PHONY: help
help: ## Show this help
	@echo "Yana-chan 4K"
	@echo ""
	@echo "  API port $(API_PORT)   dev web port $(WEB_PORT)   image $(IMAGE)   chart values $(notdir $(CHART_VALUES))"
	@echo ""
	@grep -hE '^[a-zA-Z0-9_-]+:.*?## ' $(MAKEFILE_LIST) \
		| sort \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[32m%-22s\033[0m %s\n", $$1, $$2}'

# ---------------------------------------------------------------- prepare ---

.PHONY: deps
deps: deps-backend deps-frontend ## Install all dependencies

.PHONY: deps-backend
deps-backend: ## Download the Go module cache
	@cd $(BACKEND) && go mod download && go mod tidy

.PHONY: deps-frontend
deps-frontend: ## Install the npm packages
	@cd $(FRONTEND) && npm install

.PHONY: doctor
doctor: ## Check that the tools this project needs are present
	@echo "checking toolchain"
	@command -v go >/dev/null   && echo "  go        $$(go version | awk '{print $$3}')"        || echo "  go        MISSING"
	@command -v node >/dev/null && echo "  node      $$(node -v)"                               || echo "  node      MISSING"
	@command -v npm >/dev/null  && echo "  npm       $$(npm -v)"                                || echo "  npm       MISSING"
	@command -v gh >/dev/null   && echo "  gh        $$(gh --version | head -1 | awk '{print $$3}')" || echo "  gh        MISSING (optional: OAuth sign-in still works)"
	@command -v gh >/dev/null   && (gh auth status >/dev/null 2>&1 && echo "  gh auth   logged in" || echo "  gh auth   not logged in")
	@command -v docker >/dev/null  && echo "  docker    $$(docker --version | awk '{print $$3}' | tr -d ,)" || echo "  docker    MISSING (optional)"
	@command -v kubectl >/dev/null && echo "  kubectl   present"                                 || echo "  kubectl   MISSING (optional)"
	@command -v minikube >/dev/null && echo "  minikube  $$(minikube version --short 2>/dev/null)" || echo "  minikube  MISSING (optional)"
	@command -v helm >/dev/null    && echo "  helm      $$(helm version --short 2>/dev/null)"  || echo "  helm      MISSING (optional: needed for make k8s-*)"
	@command -v kubeconform >/dev/null && echo "  kubeconform present"                            || echo "  kubeconform MISSING (optional: needed for make k8s-validate)"

# ------------------------------------------------------------------ build ---

.PHONY: build
build: build-frontend build-backend ## Build the frontend bundle and the server binary

.PHONY: build-frontend
build-frontend: ## Compile the Vue app and stage it for embedding
	@cd $(FRONTEND) && npm run build
	@rm -rf $(EMBED_DIR)
	@mkdir -p $(EMBED_DIR)
	@cp -R $(FRONTEND)/dist/. $(EMBED_DIR)/
	@echo "frontend staged in $(EMBED_DIR)"

.PHONY: build-backend
build-backend: ## Compile the Go server with the frontend embedded
	@mkdir -p $(ROOT)/bin
	@cd $(BACKEND) && go build -trimpath -ldflags='$(LDFLAGS)' -o $(BIN) ./cmd/server
	@echo "built $(BIN)"

.PHONY: test
test: ## Run the Go tests and the frontend type check
	@cd $(BACKEND) && go test ./...
	@cd $(FRONTEND) && npm run typecheck

.PHONY: fmt
fmt: ## Format the Go sources
	@cd $(BACKEND) && gofmt -w . && go vet ./...

.PHONY: docs-check
docs-check: ## Check every internal link in the documentation
	@node $(ROOT)/scripts/check-doc-links.mjs

.PHONY: check
check: fmt test docs-check ## Format, vet, test and check the docs

.PHONY: notices
notices: ## Regenerate THIRD_PARTY_NOTICES.md
	@node $(ROOT)/scripts/third-party-notices.mjs

# -------------------------------------------------------------------- run ---

.PHONY: run
run: build ## Build and serve the whole dashboard on the API port
	@echo "serving on http://$(API_HOST):$(API_PORT)"
	@GHDASH_ADDR=$(API_HOST):$(API_PORT) $(BIN)

.PHONY: dev
dev: dev-api dev-web ## Start the backend and the vite dev server in the background
	@echo ""
	@echo "  backend  http://$(API_HOST):$(API_PORT)   log: $(RUN_DIR)/api.log"
	@echo "  frontend http://localhost:$(WEB_PORT)     log: $(RUN_DIR)/web.log"
	@echo ""
	@echo "  open http://localhost:$(WEB_PORT)"
	@echo "  stop with: make down"

.PHONY: dev-api
dev-api: ## Start only the backend, in the background
	@mkdir -p $(RUN_DIR)
	@if [ -f $(RUN_DIR)/api.pid ] && kill -0 $$(cat $(RUN_DIR)/api.pid) 2>/dev/null; then \
		echo "backend already running (pid $$(cat $(RUN_DIR)/api.pid))"; \
	else \
		cd $(BACKEND) && GHDASH_ADDR=$(API_HOST):$(API_PORT) GHDASH_DEV_ORIGIN=$(DEV_ORIGIN) \
			nohup go run ./cmd/server > $(RUN_DIR)/api.log 2>&1 & echo $$! > $(RUN_DIR)/api.pid; \
		echo "backend starting (pid $$(cat $(RUN_DIR)/api.pid))"; \
	fi

.PHONY: dev-web
dev-web: ## Start only the vite dev server, in the background
	@mkdir -p $(RUN_DIR)
	@if [ -f $(RUN_DIR)/web.pid ] && kill -0 $$(cat $(RUN_DIR)/web.pid) 2>/dev/null; then \
		echo "frontend already running (pid $$(cat $(RUN_DIR)/web.pid))"; \
	else \
		cd $(FRONTEND) && GHDASH_API_PORT=$(API_PORT) GHDASH_WEB_PORT=$(WEB_PORT) \
			nohup npm run dev > $(RUN_DIR)/web.log 2>&1 & echo $$! > $(RUN_DIR)/web.pid; \
		echo "frontend starting (pid $$(cat $(RUN_DIR)/web.pid))"; \
	fi

.PHONY: logs
logs: ## Tail the background dev logs
	@tail -f $(RUN_DIR)/api.log $(RUN_DIR)/web.log

# ----------------------------------------------------------------- docker ---

.PHONY: images
images: ## Build the container image
	docker build -f $(ROOT)/deploy/docker/Dockerfile \
	  --build-arg VERSION=$(VERSION) --build-arg COMMIT=$(COMMIT) --build-arg BUILD_DATE=$(BUILD_DATE) \
	  -t $(IMAGE) $(ROOT)

PLATFORMS ?= linux/amd64,linux/arm64

.PHONY: image-multiarch
image-multiarch: ## Build the image for every release platform (no load, no push)
	docker buildx build -f $(ROOT)/deploy/docker/Dockerfile \
	  --platform $(PLATFORMS) \
	  --build-arg VERSION=$(VERSION) --build-arg COMMIT=$(COMMIT) --build-arg BUILD_DATE=$(BUILD_DATE) \
	  $(ROOT)

.PHONY: docker-build
docker-build: images ## Alias for images

.PHONY: docker-up
docker-up: ## Run the image with docker compose on the API port
	@set -e; \
	token="$${GH_TOKEN:-}"; \
	if [ -z "$$token" ] && [ -t 0 ] && command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then \
		echo "gh CLI is installed and logged in on this machine."; \
		echo "The container cannot reach it, but the token behind that session can be"; \
		echo "forwarded as GH_TOKEN. You still have to approve it in the app."; \
		read -r -p "Forward your gh CLI token into the container? [y/N] " reply; \
		case "$$reply" in [yY]*) token="$$(gh auth token)";; *) echo "not forwarding; use OAuth sign-in in the app";; esac; \
	fi; \
	cd $(ROOT)/deploy/docker && GHDASH_API_PORT=$(API_PORT) GHDASH_IMAGE=$(IMAGE) GH_TOKEN="$$token" \
		docker compose up -d --build
	@echo "dashboard on http://$(API_HOST):$(API_PORT)"

.PHONY: docker-down
docker-down: ## Stop the docker compose stack
	@cd $(ROOT)/deploy/docker && GHDASH_IMAGE=$(IMAGE) docker compose down

.PHONY: docker-logs
docker-logs: ## Follow the container logs
	@cd $(ROOT)/deploy/docker && GHDASH_IMAGE=$(IMAGE) docker compose logs -f

# ------------------------------------------------------------- kubernetes ---

.PHONY: k8s-up
k8s-up: ## Developer loop: build the image, load it, install the chart in local mode
	@echo "==> cluster"
	@$(MAKE) --no-print-directory k8s-cluster
	@echo "==> image"
	@$(MAKE) --no-print-directory k8s-load
	@echo "==> secret"
	@$(MAKE) --no-print-directory k8s-secret
	@echo "==> deploy"
	kubectl create namespace $(NS) --dry-run=client -o yaml | kubectl apply -f - >/dev/null
	kubectl label namespace $(NS) --overwrite \
	  pod-security.kubernetes.io/enforce=restricted pod-security.kubernetes.io/enforce-version=latest >/dev/null
	@# The image ID as a pod annotation, so a rebuilt image under the same tag rolls the pod.
	helm upgrade --install $(RELEASE) $(CHART) -n $(NS) -f $(CHART_VALUES) \
	  --set image.repository=$(IMAGE_NAME) --set image.tag=$(IMAGE_TAG) \
	  --set-string podAnnotations.image-id="$$(docker image inspect -f '{{.Id}}' $(IMAGE) | cut -c8-19)" \
	  --wait --timeout 300s
	@$(MAKE) --no-print-directory k8s-tunnel
	@echo
	@echo "  Yana-chan 4K is up:  http://localhost:$(PF_PORT)"
	@echo "  logs:                make k8s-logs"
	@echo "  status:              make k8s-status"
	@echo "  shut down:           make k8s-down"

.PHONY: k8s-cluster
k8s-cluster: ## Make sure a local cluster is running
	@ctx=$$(kubectl config current-context 2>/dev/null || echo none); \
	if [ "$$ctx" = none ]; then \
		echo "no kube context; start minikube or point kubectl at a cluster" >&2; exit 1; \
	elif $(IS_MINIKUBE); then \
		minikube -p "$$ctx" status >/dev/null 2>&1 || minikube -p "$$ctx" start; \
	else \
		case "$$ctx" in \
			kind-*) kind get clusters | grep -q "$${ctx#kind-}" || { echo "kind cluster $${ctx#kind-} is gone" >&2; exit 1; } ;; \
			*)      echo "  context $$ctx is not minikube or kind: $(IMAGE) must be pullable from it" ;; \
		esac; \
	fi

.PHONY: k8s-load
k8s-load: images ## Build the image and push it into the local cluster
	@ctx=$$(kubectl config current-context 2>/dev/null); \
	if $(IS_MINIKUBE); then \
		minikube -p "$$ctx" image load $(IMAGE); \
	else \
		case "$$ctx" in \
			kind-*) kind load docker-image $(IMAGE) --name "$${ctx#kind-}" ;; \
			*)      echo "  context $$ctx is not minikube or kind; push $(IMAGE) to a registry yourself" ;; \
		esac; \
	fi

.PHONY: k8s-secret
k8s-secret: ## Create or replace the GitHub secret in the cluster
	@set -e; \
	token="$${GH_TOKEN:-}"; \
	if [ -z "$$token" ] && [ -t 0 ] && command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then \
		echo "  gh CLI is logged in on this machine. The cluster cannot reach it, but the"; \
		echo "  token behind that session can be stored as a Secret. You still approve it"; \
		echo "  inside the app before anything uses it."; \
		read -r -p "  Forward your gh CLI token into the cluster? [y/N] " reply; \
		case "$$reply" in [yY]*) token="$$(gh auth token)";; *) echo "  not forwarding; sign in with the OAuth device flow instead";; esac; \
	fi; \
	kubectl create namespace $(NS) --dry-run=client -o yaml | kubectl apply -f - >/dev/null; \
	kubectl -n $(NS) create secret generic $(K8S_SECRET) \
		--from-literal=gh-token="$$token" \
		--from-literal=github-client-id="$${GITHUB_CLIENT_ID:-}" \
		--dry-run=client -o yaml | kubectl apply -f - >/dev/null; \
	echo "  secret $(K8S_SECRET) applied"

.PHONY: k8s-tunnel
k8s-tunnel: ## (Re)start the background port-forward
	@$(MAKE) --no-print-directory k8s-untunnel
	@nohup kubectl -n $(NS) port-forward svc/$(RELEASE) $(PF_PORT):19080 >$(PF_LOG) 2>&1 & echo $$! >$(PF_PID)
	@echo "==> tunnel on :$(PF_PORT) (pid $$(cat $(PF_PID)))"
	@for i in $$(seq 1 30); do \
		curl -sf http://localhost:$(PF_PORT)/api/health >/dev/null 2>&1 && exit 0; \
		sleep 1; \
	done; \
	echo "tunnel did not come up; see $(PF_LOG)" >&2; exit 1

.PHONY: k8s-untunnel
k8s-untunnel: ## Stop the background port-forward
	@if [ -f $(PF_PID) ]; then kill $$(cat $(PF_PID)) 2>/dev/null || true; rm -f $(PF_PID); fi
	@pkill -f "port-forward svc/$(RELEASE) $(PF_PORT):19080" 2>/dev/null || true

.PHONY: k8s-open
k8s-open: ## Port-forward in the foreground (ctrl-c to stop)
	@echo "http://localhost:$(PF_PORT)  (ctrl-c to stop)"
	kubectl -n $(NS) port-forward svc/$(RELEASE) $(PF_PORT):19080

.PHONY: k8s-logs
k8s-logs: ## Follow the dashboard logs in the cluster
	kubectl -n $(NS) logs -f deploy/$(RELEASE)

.PHONY: k8s-restart
k8s-restart: ## Restart the pod, picking up a changed secret or image
	kubectl -n $(NS) rollout restart deploy/$(RELEASE)
	kubectl -n $(NS) rollout status deploy/$(RELEASE) --timeout=300s

.PHONY: k8s-status
k8s-status: ## Show what is running in the cluster
	@if kubectl get ns $(NS) >/dev/null 2>&1; then \
		kubectl -n $(NS) get pods,pvc,svc; \
		if [ -f $(PF_PID) ] && kill -0 $$(cat $(PF_PID)) 2>/dev/null; then \
			echo; echo "tunnel: http://localhost:$(PF_PORT) (pid $$(cat $(PF_PID)))"; \
		else \
			echo; echo "tunnel: not running -- start it with 'make k8s-tunnel'"; \
		fi; \
	else \
		echo "not deployed -- bring it up with 'make k8s-up'"; \
	fi

.PHONY: k8s-down
k8s-down: ## Tear the Kubernetes stack down (deletes the PVC and the stored session)
	@$(MAKE) --no-print-directory k8s-untunnel
	-helm uninstall $(RELEASE) -n $(NS) --wait
	@# The chart keeps the PVC on uninstall; this target deletes the stored session on purpose.
	kubectl -n $(NS) delete pvc $(RELEASE)-state --ignore-not-found
	kubectl delete namespace $(NS) --ignore-not-found --wait=false
	@echo "==> waiting for the namespace to finish deleting"
	@kubectl wait --for=delete ns/$(NS) --timeout=180s 2>/dev/null || true
	@rm -f $(PF_LOG)
	@echo "yanachan removed, with its PVC and stored session. The cluster itself is still running."

.PHONY: k8s-validate
k8s-validate: ## Lint the chart and schema-check the developer-loop render
	@$(MAKE) --no-print-directory chart-lint
	@set -eo pipefail; \
	helm template $(RELEASE) $(CHART) -n $(NS) -f $(CHART_VALUES) \
	  | kubeconform -strict -summary -kubernetes-version $(lastword $(CHART_K8S_VERSIONS))

# Kept as aliases: the tunnel is the only way in, so it has a short name.
.PHONY: tunnel
tunnel: k8s-tunnel ## Alias for k8s-tunnel

.PHONY: tunnel-down
tunnel-down: k8s-untunnel ## Alias for k8s-untunnel

# ------------------------------------------------------------------ chart ---

# Versions are pinned in charts/TOOLS.md; keep the two in step.
CHART              := charts/yanachan
CHART_K8S_VERSIONS := 1.35.11 1.37.3
CHART_KIND_CLUSTER := yana-chart
HELM_DOCS_VERSION  := v1.15.1
# Values files complete on their own, and overlays rendered on top of server mode.
CHART_ALONE    := $(wildcard $(CHART)/ci/*-values.yaml) $(CHART)/examples/production.yaml $(CHART)/examples/oauth2-proxy/yana-values.yaml
CHART_OVERLAYS := $(filter-out $(CHART)/examples/production.yaml,$(wildcard $(CHART)/examples/*.yaml)) $(wildcard $(CHART)/examples/server-mode/*-values.yaml)
CHART_SERVER   := -f $(CHART)/ci/server-values.yaml
CRD_SCHEMAS    := https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json

# Helm 4's lint does not fail on the chart's own `fail` checks, so every file is
# also rendered. helm lint cannot be given the Gateway API, so files that turn on
# an HTTPRoute are only rendered, with it.
GATEWAY_API  := --api-versions gateway.networking.k8s.io/v1
CHART_NOLINT := $(CHART)/examples/server-mode/httproute-values.yaml

.PHONY: chart-lint
chart-lint: ## Lint the chart with every ci and example values file
	@if helm template yanachan $(CHART) >/dev/null 2>&1; then \
		echo "the bare chart rendered; server mode must refuse it without values" >&2; exit 1; fi
	@echo "  bare chart refused"
	@set -e; for f in $(CHART_ALONE) $(CHART_OVERLAYS); do \
		base=""; case " $(CHART_OVERLAYS) " in *" $$f "*) base="$(CHART_SERVER)";; esac; \
		case " $(CHART_NOLINT) " in *" $$f "*) ;; *) \
			helm lint --strict $(CHART) $$base -f $$f >/dev/null || { helm lint --strict $(CHART) $$base -f $$f; exit 1; };; esac; \
		helm template yanachan $(CHART) $$base -f $$f $(GATEWAY_API) >/dev/null; \
		echo "  ok $$f$${base:+ (on server mode)}"; done

.PHONY: chart-schema
chart-schema: ## Schema-check every chart render against the oldest and newest tested Kubernetes
	@set -eo pipefail; for v in $(CHART_K8S_VERSIONS); do \
		for f in $(CHART_ALONE) $(CHART_OVERLAYS); do \
			base=""; case " $(CHART_OVERLAYS) " in *" $$f "*) base="$(CHART_SERVER)";; esac; \
			helm template yanachan $(CHART) $$base -f $$f $(GATEWAY_API) \
				| kubeconform -strict -summary -kubernetes-version $$v \
					-schema-location default -schema-location '$(CRD_SCHEMAS)' \
				| sed "s|^|  $$v $$f: |"; \
		done; done

# The second run proves the template checks hold without values.schema.json,
# which would otherwise refuse those values first.
.PHONY: chart-test
chart-test: ## Run the chart's helm-unittest suites
	helm unittest $(CHART)
	helm unittest $(CHART) --skip-schema-validation -f 'tests/without-schema/*_test.yaml'

.PHONY: chart-docs
chart-docs: ## Regenerate the chart README from values.yaml and README.md.gotmpl
	@cd $(ROOT) && go run github.com/norwoodj/helm-docs/cmd/helm-docs@$(HELM_DOCS_VERSION) --chart-search-root charts

# The examples/ overlays: kustomize's helmCharts, the external-Redis values and
# the Argo CD and Flux manifests. Needs a standalone kustomize 5.8.1 or newer.
.PHONY: chart-overlays
chart-overlays: ## Render and check the examples/ overlays (kustomize, Argo CD, Flux)
	@K8S_VERSION=$(lastword $(CHART_K8S_VERSIONS)) $(ROOT)/scripts/chart-overlays-check.sh

# A disposable kind cluster with its own kubeconfig, so ~/.kube/config and every
# other cluster are never touched. Deleted whether the test passes or not.
.PHONY: chart-install-test
chart-install-test: ## Install the chart on a throwaway kind cluster with every ci values file
	@set -e; \
	kc=$$(mktemp); \
	trap 'kind delete cluster --name $(CHART_KIND_CLUSTER) >/dev/null 2>&1 || true; rm -f "$$kc"' EXIT; \
	kind create cluster --name $(CHART_KIND_CLUSTER) --kubeconfig "$$kc" --wait 120s; \
	docker build -f $(ROOT)/deploy/docker/Dockerfile \
		--build-arg VERSION=ci --build-arg COMMIT=$(COMMIT) --build-arg BUILD_DATE=$(BUILD_DATE) \
		-t yanachan:ci $(ROOT); \
	kind load docker-image yanachan:ci --name $(CHART_KIND_CLUSTER); \
	KUBECONFIG="$$kc" $(ROOT)/scripts/chart-install-test.sh $(wildcard $(CHART)/ci/*-values.yaml)

# ----------------------------------------------------------------- valkey ---

# A throwaway Valkey on loopback for server mode and the Redis tests. The
# password is a placeholder for a container nobody else can reach, not a
# credential. Persistence is off so it never writes a token to disk.
VALKEY_IMAGE    ?= valkey/valkey:9.1.3-alpine@sha256:bf09d58e96d6b4524a15396b65b242bbe18beebbcc15a04d8ee75ddac62fae0b
VALKEY_PORT     ?= 16379
VALKEY_PASSWORD ?= yana-dev-only

.PHONY: valkey-up
valkey-up: ## Start a throwaway Valkey on 127.0.0.1 for server mode and the Redis tests
	docker run -d --rm --name yana-valkey -p 127.0.0.1:$(VALKEY_PORT):6379 \
		$(VALKEY_IMAGE) valkey-server --requirepass $(VALKEY_PASSWORD) --save "" --appendonly no

.PHONY: valkey-down
valkey-down: ## Stop the throwaway Valkey
	-docker stop yana-valkey

.PHONY: test-redis
test-redis: ## Run the kv and server-mode end-to-end tests against the throwaway Valkey
	cd $(BACKEND) && GHDASH_TEST_REDIS_URL=redis://127.0.0.1:$(VALKEY_PORT)/0 \
		GHDASH_TEST_REDIS_PASSWORD=$(VALKEY_PASSWORD) go test -race -count=1 -v ./internal/kv/...
	cd $(BACKEND) && GHDASH_TEST_REDIS_URL=redis://127.0.0.1:$(VALKEY_PORT)/0 \
		GHDASH_TEST_REDIS_PASSWORD=$(VALKEY_PASSWORD) go test -race -count=1 -v -run 'TestE2E' ./internal/api/

# ------------------------------------------------------------------- down ---

define stop_pid
	if [ -f $(RUN_DIR)/$(1).pid ]; then \
		pid=$$(cat $(RUN_DIR)/$(1).pid); \
		if kill -0 $$pid 2>/dev/null; then \
			pkill -P $$pid 2>/dev/null || true; \
			kill $$pid 2>/dev/null || true; \
			echo "stopped $(1) (pid $$pid)"; \
		else \
			echo "$(1) was not running"; \
		fi; \
		rm -f $(RUN_DIR)/$(1).pid; \
	else \
		echo "$(1) was not running"; \
	fi
endef

.PHONY: down
down: ## Stop everything running locally (dev servers, compose, tunnel, valkey)
	@$(call stop_pid,web)
	@$(call stop_pid,api)
	@$(MAKE) --no-print-directory k8s-untunnel
	@if command -v docker >/dev/null 2>&1; then docker stop yana-valkey >/dev/null 2>&1 || true; fi
	@if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then \
		cd $(ROOT)/deploy/docker && GHDASH_IMAGE=$(IMAGE) docker compose down --remove-orphans 2>/dev/null || true; \
	fi
	@echo "all stopped"

.PHONY: clean
clean: down ## Stop everything and remove build output
	@rm -rf $(ROOT)/bin $(RUN_DIR) $(FRONTEND)/dist $(PF_LOG)
	@rm -rf $(EMBED_DIR)
	@mkdir -p $(EMBED_DIR)
	@printf '%s\n' \
		'<!doctype html>' \
		'<html lang="en">' \
		'  <head><meta charset="utf-8"><title>Yana-chan 4K</title></head>' \
		'  <body>' \
		'    <p>The frontend bundle has not been built yet. Run <code>make build-frontend</code>.</p>' \
		'  </body>' \
		'</html>' > $(EMBED_DIR)/index.html
	@echo "cleaned"
