.PHONY: pub-get analyze test test-core format clean-docker

DOCKER := ./scripts/flutter_docker.sh

pub-get:
	$(DOCKER) flutter pub get

analyze:
	$(DOCKER) dart analyze --fatal-infos

test:
	$(DOCKER) flutter test --reporter expanded

test-core:
	$(DOCKER) flutter test test/core --reporter expanded

format:
	$(DOCKER) dart format lib test
