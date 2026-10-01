.PHONY: lint test

lint:
	swiftlint lint --strict --quiet

test:
	gtimeout 300 swift run -c release holdfn selftest
