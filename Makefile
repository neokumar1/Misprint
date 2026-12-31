.PHONY: app try test pictures icon release install clean

app: ## Build build/Misprint.app
	@scripts/bundle.sh

try: ## Open a separate copy with settings of its own
	@TRY=1 scripts/bundle.sh
	@open -n "build/Misprint Try.app"

test: ## Build and run every test
	@scripts/test.sh

pictures: ## Print the README's pictures again
	@scripts/swift.sh run -c release MisprintRender pictures docs/pictures

icon: ## Make the app icon again after changing it
	@scripts/swift.sh run -c release MisprintRender icon build/Misprint.iconset
	@iconutil -c icns build/Misprint.iconset -o Support/Misprint.icns

release: ## Make build/release/Misprint.dmg
	@scripts/release.sh

install: app ## Copy Misprint to the Applications folder and open it
	@scripts/install.sh

clean:
	@rm -rf .build build
