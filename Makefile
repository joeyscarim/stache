.PHONY: help run build test cli release

help: ## Show available commands
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{ printf "  make %-10s %s\n", $$1, $$2 }'

build: ## Build a Debug copy of the app
	@xcodebuild -project Stache.xcodeproj -scheme Stache -configuration Debug -derivedDataPath build/DerivedData -packageAuthorizationProvider netrc build -quiet

run: build ## Build and open the app
	@open build/DerivedData/Build/Products/Debug/Stache.app

test: ## Run StacheKit's tests
	@cd StacheKit && swift test

cli: ## Build the stache command-line tool into build/stache
	@cd StacheKit && swift build -c release --product stache
	@mkdir -p build && cp StacheKit/.build/release/stache build/stache
	@echo "Built build/stache. Try: build/stache help"

release: ## Build a signed, notarized DMG for GitHub Releases
	@scripts/release.sh
