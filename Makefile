# LocalGallery: every command a contributor, an agent and CI run (j23n/apple-ci, README.md).
# The settings, the shared rules (.apple-ci/apple.mk, a copy of apple-ci's make/apple.mk), then
# the app's own targets.

SHELL := /bin/bash

PROJECT_SPEC := project.yml
XCODEPROJ := LocalGallery.xcodeproj
PROJECT_INPUTS := App/Signing/Signing.xcconfig
SCHEME := LocalGallery
PLATFORMS := mac ios
SWIFT_PACKAGES := Kit
TEST_APP_PLATFORMS := mac ios
# The newest iPhone that Xcode has a simulator for.
IOS_SIMULATOR = $(shell scripts/pick_ios_simulator.sh)
# One compiler run for the whole target reports the errors of all files.
TEST_APP_FLAGS := SWIFT_COMPILATION_MODE=wholemodule
SIGNING_XCCONFIG := App/Signing.xcconfig
# App/tools/run.sh and screenshots.sh find the app there.
DERIVED_DATA := $(CURDIR)/App/build/DerivedData

include .apple-ci/apple.mk

.PHONY: help bootstrap test check-signing screenshots ci-linux ci-macos clean

help:
	@echo "make test         the package's tests (macOS and Linux)"
	@echo "make build        the app for the Mac and the iOS Simulator, unsigned"
	@echo "make test-app     the app's tests on the Mac and in the iOS Simulator"
	@echo "make screenshots  pictures of the app that test-app built, in App/build/screenshots"
	@echo "make ci-linux | ci-macos   what CI runs"
	@echo "App/tools/run.sh  runs the app, on this Mac or in a simulator"

bootstrap: tools project

# On Linux, the package needs Automerge's core built from source.
ifeq ($(shell uname),Linux)
test:
	Kit/tools/test-linux.sh
else
test: swift-test
endif

# What a team, and none, make of the signing settings.
check-signing: project
	App/tools/check-signing.sh

screenshots:
	App/tools/screenshots.sh

ci-linux: test

# test-app builds the app for both platforms.
ci-macos: test check-signing test-app

clean:
	rm -rf $(XCODEPROJ) App/build .build
