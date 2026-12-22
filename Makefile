SHELL := /bin/bash
CLUSTER ?= kind-calico
CONTEXT ?= kind-kind-calico
KUBECTL ?= kubectl
HELM ?= helm
MONITORING_RELEASE ?= prometheus-operator
MONITORING_NAMESPACE ?= monitoring
MONITORING_CHART_VERSION ?= 75.3.5
ARGOCD_REPO_URL ?= https://github.com/deepeshbarod80/kubernetes-kind.git

.DEFAULT_GOAL := help
.PHONY: help check-context status \
        kind-create kind-delete \
        apply-namespaces diff-namespaces delete-namespaces \
        apply-system diff-system delete-system \
        apply-argocd diff-argocd delete-argocd \
        apply-cert-manager diff-cert-manager delete-cert-manager \
        helm-repo apply-monitoring delete-monitoring \
        apply-logging diff-logging delete-logging \
        apply-dashboard diff-dashboard delete-dashboard \
        apply-sre-agent diff-sre-agent delete-sre-agent \
        apply-apps diff-apps delete-apps \
        apply-platform delete-platform \
        apply-argocd-apps delete-argocd-apps \
        apply-bootstrap delete-bootstrap \
        apply-all delete-all \
        apply-file diff-file delete-file

help: ## Show available targets
	@grep -E '^[a-zA-Z0-9_.-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-24s\033[0m %s\n", $$1, $$2}'

check-context: ## Warn if kubeconfig context is not kind-kind-calico
	@ctx=$$($(KUBECTL) config current-context 2>/dev/null || true); \
	if [[ "$$ctx" != "$(CONTEXT)" ]]; then echo "WARNING: current context is '$$ctx' (expected '$(CONTEXT)')"; fi; \
	$(KUBECTL) get nodes

status: ## Show cluster, Argo CD and Helm status
	@echo "== kubeconfig context =="; $(KUBECTL) config current-context
	@echo; echo "== nodes =="; $(KUBECTL) get nodes -o wide
	@echo; echo "== pods =="; $(KUBECTL) get pods -A -o wide
	@echo; echo "== Argo CD applications =="; $(KUBECTL) get applications -n argocd -o wide 2>/dev/null || true
	@echo; echo "== Helm releases =="; $(HELM) list -A 2>/dev/null || true

# ---------------------------------------------------------------------------
# Cluster lifecycle (kind)
# ---------------------------------------------------------------------------
kind-create: ## Create the kind cluster from kind/kind-config.yaml
	kind create cluster --name $(CLUSTER) --config kind/kind-config.yaml

kind-delete: ## Delete the kind cluster (requires CONFIRM=1)
	@if [[ "$(CONFIRM)" != "1" ]]; then echo "Refusing: set CONFIRM=1 to delete cluster $(CLUSTER)"; exit 1; fi
	kind delete cluster --name $(CLUSTER)

# ---------------------------------------------------------------------------
# Bootstrap layer (direct kubectl / helm)
# ---------------------------------------------------------------------------
apply-namespaces: ## Create/update namespaces
	$(KUBECTL) apply -f bootstrap/namespaces.yaml
diff-namespaces: ## Diff namespaces
	-$(KUBECTL) diff -f bootstrap/namespaces.yaml
delete-namespaces: ## Delete managed namespaces (destructive; requires CONFIRM=1)
	@if [[ "$(CONFIRM)" != "1" ]]; then echo "Refusing: set CONFIRM=1 to delete namespaces"; exit 1; fi
	$(KUBECTL) delete -f bootstrap/namespaces.yaml --ignore-not-found

apply-system: ## Apply system addons (Calico, CoreDNS, metrics-server, local-path, kube-proxy)
	$(KUBECTL) apply -f addons/system/calico/manifest.yaml
	$(KUBECTL) apply -f addons/system/coredns/manifest.yaml
	$(KUBECTL) apply -f addons/system/metrics-server/manifest.yaml
	$(KUBECTL) apply -f addons/system/local-path-storage/manifest.yaml
	$(KUBECTL) apply -f addons/system/kube-proxy/manifest.yaml
diff-system: ## Diff system addons
	-$(KUBECTL) diff -f addons/system/calico/manifest.yaml
	-$(KUBECTL) diff -f addons/system/coredns/manifest.yaml
	-$(KUBECTL) diff -f addons/system/metrics-server/manifest.yaml
	-$(KUBECTL) diff -f addons/system/local-path-storage/manifest.yaml
	-$(KUBECTL) diff -f addons/system/kube-proxy/manifest.yaml
delete-system: ## Delete system addons (destructive; requires CONFIRM=1)
	@if [[ "$(CONFIRM)" != "1" ]]; then echo "Refusing: set CONFIRM=1 to delete system addons"; exit 1; fi
	$(KUBECTL) delete -f addons/system/kube-proxy/manifest.yaml --ignore-not-found
	$(KUBECTL) delete -f addons/system/local-path-storage/manifest.yaml --ignore-not-found
	$(KUBECTL) delete -f addons/system/metrics-server/manifest.yaml --ignore-not-found
	$(KUBECTL) delete -f addons/system/coredns/manifest.yaml --ignore-not-found
	$(KUBECTL) delete -f addons/system/calico/manifest.yaml --ignore-not-found

apply-argocd: ## Apply Argo CD install manifests (secrets are managed out-of-band)
	$(KUBECTL) apply -f addons/argocd/manifest.yaml
diff-argocd: ## Diff Argo CD install manifests
	-$(KUBECTL) diff -f addons/argocd/manifest.yaml
delete-argocd: ## Delete Argo CD install manifests (destructive; requires CONFIRM=1)
	@if [[ "$(CONFIRM)" != "1" ]]; then echo "Refusing: set CONFIRM=1 to delete Argo CD"; exit 1; fi
	$(KUBECTL) delete -f addons/argocd/manifest.yaml --ignore-not-found

apply-bootstrap: apply-namespaces apply-system apply-argocd ## Apply bootstrap layer (namespaces, system addons, Argo CD)
delete-bootstrap: ## Delete bootstrap layer (requires CONFIRM=1)
	@if [[ "$(CONFIRM)" != "1" ]]; then echo "Refusing: set CONFIRM=1"; exit 1; fi
	$(MAKE) delete-argocd delete-system delete-namespaces CONFIRM=1

# ---------------------------------------------------------------------------
# Platform layer
# ---------------------------------------------------------------------------
apply-cert-manager: ## Apply cert-manager v1.18.1 manifests and ClusterIssuers
	$(KUBECTL) apply -f addons/cert-manager/cert-manager.yaml
	$(KUBECTL) apply -f addons/cert-manager/issuers.yaml
diff-cert-manager: ## Diff cert-manager manifests and issuers
	-$(KUBECTL) diff -f addons/cert-manager/issuers.yaml
delete-cert-manager: ## Delete cert-manager manifests and issuers (requires CONFIRM=1)
	@if [[ "$(CONFIRM)" != "1" ]]; then echo "Refusing: set CONFIRM=1 to delete cert-manager"; exit 1; fi
	$(KUBECTL) delete -f addons/cert-manager/issuers.yaml --ignore-not-found
	$(KUBECTL) delete -f addons/cert-manager/cert-manager.yaml --ignore-not-found

helm-repo: ## Add/update the prometheus-community Helm repository
	$(HELM) repo add prometheus-community https://prometheus-community.github.io/helm-charts || true
	$(HELM) repo update

apply-monitoring: helm-repo ## Install/upgrade kube-prometheus-stack from addons/monitoring/values.yaml
	$(HELM) upgrade --install $(MONITORING_RELEASE) prometheus-community/kube-prometheus-stack \
	  --namespace $(MONITORING_NAMESPACE) \
	  --version $(MONITORING_CHART_VERSION) \
	  --values addons/monitoring/values.yaml \
	  --create-namespace --atomic --timeout 10m
delete-monitoring: ## Uninstall the monitoring Helm release (requires CONFIRM=1)
	@if [[ "$(CONFIRM)" != "1" ]]; then echo "Refusing: set CONFIRM=1 to uninstall $(MONITORING_RELEASE)"; exit 1; fi
	$(HELM) uninstall $(MONITORING_RELEASE) --namespace $(MONITORING_NAMESPACE)

apply-logging: ## Deploy the EFK logging stack (Elasticsearch, Kibana, Fluent Bit)
	$(KUBECTL) apply -k addons/logging
diff-logging: ## Diff the EFK logging stack
	-$(KUBECTL) diff -k addons/logging
delete-logging: ## Delete EFK logging workload objects (requires CONFIRM=1; es-data PVC is kept)
	@if [[ "$(CONFIRM)" != "1" ]]; then echo "Refusing: set CONFIRM=1 to delete logging"; exit 1; fi
	$(KUBECTL) delete -k addons/logging --ignore-not-found

apply-dashboard: ## Apply Kubernetes Dashboard manifests (NodePort 32529)
	$(KUBECTL) apply -f addons/kubernetes-dashboard/manifest.yaml
diff-dashboard: ## Diff Kubernetes Dashboard manifests
	-$(KUBECTL) diff -f addons/kubernetes-dashboard/manifest.yaml
delete-dashboard: ## Delete Kubernetes Dashboard manifests (requires CONFIRM=1)
	@if [[ "$(CONFIRM)" != "1" ]]; then echo "Refusing: set CONFIRM=1 to delete dashboard"; exit 1; fi
	$(KUBECTL) delete -f addons/kubernetes-dashboard/manifest.yaml --ignore-not-found

apply-sre-agent: ## Apply sre-agent deployment/service/RBAC (create sre-agent-secret first)
	$(KUBECTL) apply -f addons/sre-agent/deployment.yaml
	$(KUBECTL) apply -f addons/sre-agent/service.yaml
	$(KUBECTL) apply -f addons/sre-agent/rbac.yaml
diff-sre-agent: ## Diff sre-agent manifests
	-$(KUBECTL) diff -f addons/sre-agent/deployment.yaml
	-$(KUBECTL) diff -f addons/sre-agent/service.yaml
	-$(KUBECTL) diff -f addons/sre-agent/rbac.yaml
delete-sre-agent: ## Delete sre-agent manifests (requires CONFIRM=1)
	@if [[ "$(CONFIRM)" != "1" ]]; then echo "Refusing: set CONFIRM=1 to delete sre-agent"; exit 1; fi
	$(KUBECTL) delete -f addons/sre-agent/deployment.yaml -f addons/sre-agent/service.yaml -f addons/sre-agent/rbac.yaml --ignore-not-found

apply-apps: ## Apply demo apps (geocentric, heliocentric, heliocentric-no-pluto)
	$(KUBECTL) apply -R -f apps/
diff-apps: ## Diff demo apps
	-$(KUBECTL) diff -R -f apps/
delete-apps: ## Delete demo apps (requires CONFIRM=1)
	@if [[ "$(CONFIRM)" != "1" ]]; then echo "Refusing: set CONFIRM=1 to delete apps"; exit 1; fi
	$(KUBECTL) delete -R -f apps/ --ignore-not-found

apply-platform: apply-cert-manager apply-monitoring apply-logging apply-dashboard apply-sre-agent apply-apps ## Apply platform layer directly
delete-platform: ## Delete platform layer directly (requires CONFIRM=1)
	@if [[ "$(CONFIRM)" != "1" ]]; then echo "Refusing: set CONFIRM=1"; exit 1; fi
	$(MAKE) delete-apps delete-sre-agent delete-dashboard delete-logging delete-monitoring delete-cert-manager CONFIRM=1

# ---------------------------------------------------------------------------
# Argo CD GitOps wiring
# ---------------------------------------------------------------------------
apply-argocd-apps: ## Apply root app-of-apps pointing Argo CD at this repo
	@$(KUBECTL) get crd applications.argoproj.io >/dev/null 2>&1 || { echo "Argo CD CRDs not found; run 'make apply-argocd' first"; exit 1; }
	$(KUBECTL) apply -f argocd/app-of-apps.yaml
delete-argocd-apps: ## Delete root app-of-apps (cascades child apps; requires CONFIRM=1)
	@if [[ "$(CONFIRM)" != "1" ]]; then echo "Refusing: set CONFIRM=1 to delete Argo CD apps"; exit 1; fi
	$(KUBECTL) delete -f argocd/app-of-apps.yaml --ignore-not-found

# ---------------------------------------------------------------------------
# Everything
# ---------------------------------------------------------------------------
apply-all: apply-bootstrap apply-platform apply-argocd-apps ## Apply bootstrap + platform + Argo CD root app
delete-all: ## Delete everything managed by this repo (requires CONFIRM=1)
	@if [[ "$(CONFIRM)" != "1" ]]; then echo "Refusing: set CONFIRM=1 to delete all"; exit 1; fi
	$(MAKE) delete-argocd-apps delete-platform delete-bootstrap CONFIRM=1

# ---------------------------------------------------------------------------
# Generic CRUD helpers: make apply-file FILE=path/to/file-or-dir
# ---------------------------------------------------------------------------
apply-file: ## Apply an arbitrary manifest file/dir: FILE=path
	@test -n "$(FILE)" || { echo "usage: make apply-file FILE=path"; exit 1; }
	$(KUBECTL) apply -f $(FILE)
diff-file: ## Diff an arbitrary manifest file/dir: FILE=path
	@test -n "$(FILE)" || { echo "usage: make diff-file FILE=path"; exit 1; }
	-$(KUBECTL) diff -f $(FILE)
delete-file: ## Delete an arbitrary manifest file/dir: FILE=path
	@test -n "$(FILE)" || { echo "usage: make delete-file FILE=path"; exit 1; }
	$(KUBECTL) delete -f $(FILE) --ignore-not-found
