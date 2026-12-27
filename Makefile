.PHONY: help check lint test coverage pages typecheck project build-sim publish

help: ## List targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "}; {printf "  %-10s %s\n", $$1, $$2}'

check: lint test pages typecheck ## Run lint, test, pages and typecheck; stops at the first failure

lint: ## Check Swift style with swift format (settings in .swift-format)
	./scripts/lint.sh

test: ## Run the engine tests (Command Line Tools are enough)
	cd Packages/ColoringKit && swift test

coverage: ## Run the engine tests and print line coverage per file
	./scripts/coverage.sh

pages: ## Validate every bundled page and the catalog
	cd Packages/ColoringKit && swift run -c release pagetool catalog ../../Content/catalog.json

typecheck: ## Type-check the iPad app without Xcode (Mac Catalyst SDK)
	./scripts/typecheck-app.sh

project: ## Generate Splotch.xcodeproj (brew install xcodegen)
	xcodegen generate

build-sim: project ## Build for the iPad simulator (needs Xcode)
	xcodebuild build -quiet -project Splotch.xcodeproj -scheme Splotch \
		-destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO

publish: project ## Build, sign and upload to your ota server (needs Xcode + ota)
	ota publish
