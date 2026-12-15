SCRIPTS_DIRECTORY ?= $(abspath $(CURDIR)/../scripts)

# Where this bot runs, and the only variable `publish-release` must not decide alone.
# `pillar/mini.sls` enables `job`; `pillar/air.sls` disables it (two schedulers on one schedule
# table take turns winning the race to start a run, so air's copy did real duplicate work).
# Until 2026-12-15 the recipe passed a literal `TARGET=air`, which discarded whatever the caller
# asked for: publishing 0.1.78 deployed to air, where nothing runs, and the job failed 60 s later
# with "no beam running 0.1.78 on air". The default is the bot's home; the caller still wins.
DEPLOY_TARGET ?= mini
TARGET ?= $(DEPLOY_TARGET)

.PHONY: test-handlers test-stores test-nats test-integration test-full setup help deps test dialyzer coverage check format clean release publish-release setup-hooks setup-db reset-db logs deploy push-and-publish

help:
	@echo "BotArmyJob - Job Scheduling Bot"
	@echo ""
	@echo "Setup commands:"
	@echo "  make setup           - Set up project (deps.get + install git hooks + setup database)"
	@echo "  make setup-hooks     - Install git hooks for pre-push validation"
	@echo "  make setup-db        - Create and migrate test database (required for testing)"
	@echo "  make reset-db        - Drop and recreate test database (useful for troubleshooting)"
	@echo ""
	@echo "Development commands:"
	@echo "  make test            - Run all tests"
	@echo "  make credo           - Run linter"
	@echo "  make dialyzer        - Run static analysis"
	@echo "  make coverage        - Run tests with coverage"
	@echo "  make check           - Run all checks (test, credo, dialyzer)"
	@echo "  make format          - Format Elixir code"
	@echo "  make clean           - Clean build artifacts"
	@echo ""
	@echo "Operations (deployed server logs):"
	@echo "  make logs            - Tail job_scheduler log with grc (brew install grc; make -C .. install-grc)"
	@echo ""
	@echo "Release commands:"
	@echo "  make release         - Build OTP release locally"
	@echo "  make publish-release - Build, package, and publish to GitHub"
	@echo "  make deploy          - Deploy built release locally via Salt (for testing)"
	@echo ""
	@echo "Normal workflow:"
	@echo "  git push             - Fast compile+test validation"
	@echo "  make push-and-publish - Push then publish release asset"
	@echo "                         Jenkins then deploys automatically"
	@echo ""

setup: init deps setup-hooks setup-db
	@echo "✓ Setup complete!"
	@echo ""
	@echo "Next steps:"
	@echo "  1. Configure .env with your database settings (if needed)"
	@echo "  2. Run: make test"
	@echo "  3. Start developing!"
	@echo ""

setup-db:
	@echo "Setting up test database..."
	@MIX_ENV=test $(MIX) ecto.create || true
	@MIX_ENV=test $(MIX) ecto.migrate
	@echo "✓ Test database created and migrations applied"

reset-db:
	@echo "⚠️  Resetting test database (dropping and recreating)..."
	@MIX_ENV=test $(MIX) ecto.drop || true
	@MIX_ENV=test $(MIX) ecto.create
	@MIX_ENV=test $(MIX) ecto.migrate
	@echo "✓ Test database reset complete"

init:
	@if [ ! -d .git ]; then git init; echo "Git initialized."; else echo "Git already initialized."; fi

_compile-impl:
	@LOG_FILE="/tmp/compile-scheduler-$$(date +%s).log"; \
	echo "Compiling scheduler and logging to $$LOG_FILE..."; \
	set -o pipefail; \
	$(MIX) compile 2>&1 | tee "$$LOG_FILE"; \
	rc=$$?; \
	echo "✓ Compilation log: $$LOG_FILE"; \
	exit $$rc

deps:
	$(MIX) deps.get

test:
	$(MIX) test

test-handlers:
	MIX_ENV=test $(MIX) test --only handlers --trace

test-stores:
	MIX_ENV=test $(MIX) test --only stores --trace

test-nats:
	MIX_ENV=test $(MIX) test --only nats --trace

test-integration:
	$(MIX) test --include integration --trace

test-full:
	$(MIX) test --include integration --include nats_live --trace

dialyzer: deps
	$(MIX) dialyzer

coverage:
	$(MIX) coveralls

check: test credo
	@echo "All checks passed!"

format:
	$(MIX) format

clean:
	$(MIX) clean
	rm -rf _build cover

release: check
	@echo "==============================================="
	@echo "Building OTP release"
	@echo "==============================================="
	rm -rf _build/prod/rel/job_scheduler
	MIX_ENV=prod $(MIX) release
	@echo ""
	@echo "✓ Release built successfully"
	@echo "Location: _build/prod/rel/job_scheduler/"
	@echo ""

publish-release: release
	@set -e; \
	VERSION=$$(sed -n 's/^[[:space:]]*version:[[:space:]]*"\([^"]*\)".*/\1/p' mix.exs | head -n 1); \
	if [ -z "$$VERSION" ]; then \
		echo "Failed to resolve version from mix.exs"; \
		exit 1; \
	fi; \
	TARBALL=job_scheduler-$$VERSION.tar.gz; \
	echo "Version: $$VERSION"; \
	echo "Creating release tarball..."; \
	tar -czf "$$TARBALL" -C _build/prod/rel job_scheduler_bot/; \
	echo "✓ Tarball created: $$TARBALL"; \
	echo ""; \
	echo "Creating GitHub release v$$VERSION..."; \
	if gh release view "v$$VERSION" >/dev/null 2>&1; then \
		gh release upload "v$$VERSION" "$$TARBALL" --clobber; \
	else \
		gh release create "v$$VERSION" "$$TARBALL" \
			--title "Release v$$VERSION" \
			--notes "Job Scheduler Bot Elixir release v$$VERSION." \
			--draft=false; \
	fi; \
	echo "✓ Release published to GitHub"; \
	echo "" 

	@$(MAKE) publish-deploy-event TARGET=$(TARGET)
deploy: release
	@echo "==============================================="
	@echo "Deploying release locally via Salt"
	@echo "==============================================="
	@echo ""

	# Get version from mix.exs
	VERSION=$$(grep 'version:' mix.exs | head -1 | sed 's/.*version: "\([^"]*\)".*/\1/'); \
	echo "Version: $$VERSION"; \
	echo ""; \
	\
	# Create release directory with timestamp
	TIMESTAMP=$$(date +%Y%m%d%H%M%S); \
	DEST="/opt/ergon/releases/job_scheduler/releases/$$TIMESTAMP"; \
	echo "Deploying to: $$DEST"; \
	mkdir -p "$$DEST"; \
	\
	# Extract tarball (creates job_scheduler/ subdirectory)
	tar -xzf _build/prod/rel/job_scheduler-$$VERSION.tar.gz -C /opt/ergon/releases/job_scheduler/releases/$$TIMESTAMP; \
	\
	# Update symlink
	ln -sfn "$$DEST" /opt/ergon/releases/job_scheduler/current; \
	echo "✓ Release deployed successfully"; \
	echo ""; \
	\
	# Apply Salt state
	echo "Applying Salt state..."; \
	sudo /opt/salt/salt -G bot_army_node_type:air state.apply bots.job || true; \
	echo ""; \
	\
	echo "Next steps:"; \
	echo "1. Verify service is running: launchctl list com.botarmy.job_scheduler"; \
	echo "2. Check logs: tail -50 /var/log/bot_army/job_scheduler.log"; \
	echo ""

push-and-publish:
	@git push && $(MAKE) publish-release

logs:
	@$(SCRIPTS_DIRECTORY)/tail_bot_log.sh


# Shared targets (push, credo, pre-push-cleanup, bump-version, git-push).
# Defined once in bot_army_infra so they cannot drift per repo.
BOT_ARMY_COMMON_MK := $(abspath $(CURDIR)/../bot_army_infra/make/common.mk)
ifeq ($(wildcard $(BOT_ARMY_COMMON_MK)),)
$(warning bot_army_infra not found at $(BOT_ARMY_COMMON_MK) - shared targets unavailable)
else
include $(BOT_ARMY_COMMON_MK)
endif
