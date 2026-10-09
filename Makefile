.PHONY: lint test

lint:
	swiftlint lint --strict --quiet --baseline .swiftlint-baseline.json

test: lint
	scripts/lib/identity.sh --selftest
	swift run -c release parrot selftest
