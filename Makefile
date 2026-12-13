# LocalGallery: the j23n/apple-ci build contract, used here for TestFlight only (README.md there,
# "TestFlight"; docs/release.md). The settings, the shared rules (.apple-ci/apple.mk, a copy of
# apple-ci's make/apple.mk, refreshed by `make update-apple-ci`), then this app's own targets.
#
# CI and local development still run the commands in .claude/CLAUDE.md ("Build & test") and the
# workflows in .github/workflows/{test,build}.yml; this file adds `make archive` and
# `make testflight` on top of them, which the TestFlight workflow runs.

SHELL := /bin/bash

PROJECT_SPEC := project.yml
XCODEPROJ := LocalGallery.xcodeproj
SCHEME := LocalGallery
# The iOS app. Apple Silicon Macs run it as an iPad app; there is no native Mac target.
PLATFORMS := ios
# xcodegen needs the xcframework and build/pack to exist as paths (CLAUDE.md, "Build & test").
PROJECT_PREREQUISITES := core pack
TEST_APP_FLAGS := -testLanguage en -testRegion US

# A build that goes to TestFlight never carries the research / non-commercial face models
# (docs/adr/0006-testflight.md): it stages the newest tagging-only pack, or none, and it does so on
# every archive, so a full pack staged earlier for development can't ride along.
ifneq ($(filter archive% testflight%,$(MAKECMDGOALS)),)
export PACK_VARIANT := tagging
APP_PREREQUISITES := pack
endif

include .apple-ci/apple.mk

.PHONY: help bootstrap core pack test ci-linux ci-macos clean

help:
	@echo "make bootstrap    XcodeGen, the Rust core, an (optional) model pack and the Xcode project"
	@echo "make build        the app for the iOS Simulator, unsigned"
	@echo "make test-app     the app's tests in the iOS Simulator"
	@echo "make testflight   signed archive uploaded to TestFlight (owner only; see docs/release.md)"

bootstrap: tools project

# The Rust core's xcframework and UniFFI bindings. Xcode's Build Rust Core phase rebuilds it for the
# configuration and platform being built, so this only has to make the path exist.
core:
	@[ -d build/core/GalleryCore.xcframework ] || ./scripts/build_core.sh

# The newest built model pack under build/model_packs, or an empty build/pack when there is none
# (tagging and faces off). CI has none.
pack:
	./scripts/prepare_pack.sh --optional

test:
	cd core && cargo test --workspace

ci-linux: test

ci-macos: test build test-app

clean:
	rm -rf $(XCODEPROJ) .build
