.PHONY: lint test

lint:
	swiftlint lint --strict --quiet --baseline .swiftlint-baseline.json

test: lint
	swift run -c release holdfn selftest
