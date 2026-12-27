.PHONY: help test pages typecheck project build-sim test-app publish

help: ## List targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "}; {printf "  %-10s %s\n", $$1, $$2}'

test: ## Run the engine tests (Command Line Tools are enough)
	cd Packages/ColoringKit && swift test

pages: ## Validate every bundled page and the catalog
	cd Packages/ColoringKit && swift run -c release pagetool catalog ../../Content/catalog.json

typecheck: ## Type-check the iPad app without Xcode (Mac Catalyst SDK)
	./scripts/typecheck-app.sh

project: ## Generate Splotch.xcodeproj (brew install xcodegen)
	xcodegen generate

build-sim: project ## Build for the iPad simulator (needs Xcode)
	xcodebuild build -quiet -project Splotch.xcodeproj -scheme Splotch \
		-destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO

test-app: project ## Run the app tests on an iPad simulator (needs Xcode)
	./scripts/test-app.sh

publish: project ## Build, sign and upload to your ota server (needs Xcode + ota)
	ota publish
