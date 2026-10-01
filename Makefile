.PHONY: lint test

lint:
	swiftlint lint --strict --quiet

test: lint
	swift run -c release holdfn selftest
