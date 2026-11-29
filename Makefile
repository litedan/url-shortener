SHELL := /bin/bash

CLUSTER ?= devops-lab
NAMESPACE ?= url-shortener
RELEASE ?= url-shortener
IMAGE ?= url-service
TAG ?= local

ARGOCD_VERSION ?= v3.6.3
ARGOCD_NAMESPACE ?= argocd
APPLICATION ?= url-shortener
TF_DIR ?= infra/terraform

.PHONY: help up down logs ps test build kind-up kind-down deploy undeploy port-forward monitoring smoke clean \
	gitops-install gitops-apply gitops-status gitops-password argocd-port-forward gitops-bootstrap gitops-tag \
	tf-init tf-fmt tf-validate tf-plan tf-apply tf-destroy

help: ## Show available targets
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

up: ## Start the local stack with Docker Compose
	docker compose up -d --build

down: ## Stop the local stack
	docker compose down

logs: ## Follow application logs
	docker compose logs -f url-service

ps: ## Show local containers
	docker compose ps

test: ## Run tests
	pytest -q

build: ## Build the application image
	docker build -t $(IMAGE):$(TAG) -f services/url-service/Dockerfile .

kind-up: ## Create the local kind cluster
	kind create cluster --name $(CLUSTER) --config deploy/kind/kind-config.yaml

kind-down: ## Delete the local kind cluster
	kind delete cluster --name $(CLUSTER)

deploy: build ## Build, load into kind and deploy with Helm
	kind load docker-image $(IMAGE):$(TAG) --name $(CLUSTER)
	helm upgrade --install $(RELEASE) ./deploy/helm \
		-n $(NAMESPACE) \
		--create-namespace \
		--set urlService.image.tag=$(TAG) \
		--atomic \
		--wait \
		--timeout 5m

undeploy: ## Remove the Helm release
	helm uninstall $(RELEASE) -n $(NAMESPACE)

port-forward: ## Forward the app to localhost:5000
	kubectl port-forward -n $(NAMESPACE) svc/$(RELEASE)-url-service 5000:5000

monitoring: ## Install kube-prometheus-stack (optional)
	helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
	helm repo update
	helm upgrade --install monitoring prometheus-community/kube-prometheus-stack \
		-n monitoring \
		--create-namespace \
		--set grafana.adminPassword=admin \
		--wait \
		--timeout 10m

smoke: ## Run a quick smoke test against localhost:5000
	curl --fail http://localhost:5000/readyz
	curl --fail -X POST http://localhost:5000/shorten \
		-H 'Content-Type: application/json' \
		-d '{"url":"https://example.com"}'

clean: ## Stop the stack and remove its volumes
	docker compose down -v

gitops-install: ## Install ArgoCD into the kind cluster
	kubectl create namespace $(ARGOCD_NAMESPACE) --dry-run=client -o yaml | kubectl apply -f -
	kubectl apply -n $(ARGOCD_NAMESPACE) --server-side --force-conflicts -f \
		https://raw.githubusercontent.com/argoproj/argo-cd/$(ARGOCD_VERSION)/manifests/install.yaml
	kubectl -n $(ARGOCD_NAMESPACE) rollout status deployment/argocd-server --timeout=300s
	kubectl -n $(ARGOCD_NAMESPACE) rollout status deployment/argocd-repo-server --timeout=300s

gitops-apply: ## Register the ArgoCD Application for this repository
	kubectl apply -f deploy/gitops/argocd/url-shortener-application.yaml

gitops-status: ## Show the ArgoCD Application status
	kubectl -n $(ARGOCD_NAMESPACE) get application $(APPLICATION) -o wide

gitops-password: ## Print the initial ArgoCD admin password
	@kubectl -n $(ARGOCD_NAMESPACE) get secret argocd-initial-admin-secret \
		-o jsonpath='{.data.password}' | base64 -d; echo

argocd-port-forward: ## Forward the ArgoCD UI to https://localhost:8080
	kubectl -n $(ARGOCD_NAMESPACE) port-forward svc/argocd-server 8080:443

gitops-bootstrap: gitops-install gitops-apply ## Install ArgoCD and register the Application

gitops-tag: ## Update the GitOps image tag: make gitops-tag TAG=<tag>
	python3 scripts/update-gitops-tag.py $(TAG)

tf-init: ## Initialise the Terraform working directory
	terraform -chdir=$(TF_DIR) init

tf-fmt: ## Format Terraform files
	terraform fmt -recursive $(TF_DIR)

tf-validate: tf-init ## Validate the Terraform configuration
	terraform -chdir=$(TF_DIR) validate

tf-plan: tf-init ## Show the Terraform plan
	terraform -chdir=$(TF_DIR) plan

tf-apply: tf-init ## Apply the Terraform configuration
	terraform -chdir=$(TF_DIR) apply

tf-destroy: ## Destroy the resources tracked by Terraform
	terraform -chdir=$(TF_DIR) destroy
