.PHONY: lint test

lint:
	swiftlint lint --strict --quiet --baseline .swiftlint-baseline.json

test:
	gtimeout 300 swift run -c release holdfn selftest
