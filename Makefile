SHELL := /bin/bash

CLUSTER ?= devops-lab
NAMESPACE ?= url-shortener
RELEASE ?= url-shortener
IMAGE ?= url-service
TAG ?= local

.PHONY: help up down logs ps test build kind-up kind-down deploy undeploy port-forward monitoring smoke clean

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
