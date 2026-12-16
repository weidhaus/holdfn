.PHONY: lint test icon

lint:
	swiftlint lint --strict --quiet
	@$(MAKE) --no-print-directory link-check

# HoldFn Link's protocol file is one file in three places (MacLink.swift's header).
link-check:
	@cmp -s Sources/holdfn/Link/MacLink.swift iOS/Shared/MacLink.swift || \
		{ echo "iOS/Shared/MacLink.swift differs from Sources/holdfn/Link/MacLink.swift: copy it over" >&2; exit 1; }

test:
	scripts/lib/identity.sh --selftest
	gtimeout 300 swift run -c release holdfn selftest

# Branding/ from the mark's one geometry: the script compiled together with
# the files the app draws and installs its icon and menu-bar glyph from (Branding/brand.md).
icon:
	mkdir -p .build
	swiftc scripts/make-icon.swift Sources/holdfn/UI/BrandMark.swift Sources/holdfn/UI/AppIcon.swift -o .build/make-icon
	.build/make-icon Branding
