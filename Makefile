BIN := bin/wehelpd

.PHONY: build test test-js vet run migrate db-migrate seed compose-up compose-down ios ios-build ios-testflight clean \
	registry-db registry-migrate registry-run \
	appliance-up appliance-down appliance-status appliance-install-login appliance-stop-for-reboot

# Developer builds include the demo seed command (build tag demo); the field
# image (deploy/Dockerfile) never does (#161).
build:
	go build -tags demo -o $(BIN) ./cmd/wehelp
	go build -o bin/wehelp-registry ./cmd/wehelp-registry
	go build -o bin/wehelp-relay ./cmd/wehelp-relay

# WeHelp Registry (#60): its own Postgres on :5433, migrations in db/registry.
registry-db:
	docker compose -f deploy/docker-compose.yml --profile registry up -d registry-db

registry-migrate:
	docker compose -f deploy/docker-compose.yml --profile registry run --rm registry-migrate

registry-run: build
	bin/wehelp-registry serve

test:
	go test -race ./...

# The staff web JavaScript: the form evaluator against the shared vectors
# (#193) and the Forms tab and builder (#195). Needs Node 18+; CI runs it in
# the go job.
test-js:
	node --test web/*.test.js

vet:
	go vet ./...

run: build
	WEHELP_ENV=dev $(BIN) serve

migrate: build
	$(BIN) migrate

# Containerized Flyway — no local install needed. Starts db if down.
db-migrate:
	docker compose -f deploy/docker-compose.yml run --rm migrate

seed: build
	WEHELP_ENV=dev $(BIN) seed

compose-up:
	docker compose -f deploy/docker-compose.yml up --build -d

compose-down:
	docker compose -f deploy/docker-compose.yml down

# Always-on Back Office appliance (office Mac mini). See docs/APPLIANCE.md.
appliance-up:
	bash deploy/appliance.sh up

appliance-down:
	bash deploy/appliance.sh down

appliance-status:
	bash deploy/appliance.sh status

appliance-install-login:
	bash deploy/appliance.sh install-login

appliance-stop-for-reboot:
	bash deploy/appliance.sh stop-for-reboot

ios:
	cd ios && xcodegen generate
	open ios/WeHelp.xcodeproj

ios-build:
	cd ios && xcodegen generate
	xcodebuild -project ios/WeHelp.xcodeproj -scheme WeHelp \
		-destination 'generic/platform=iOS Simulator' \
		CODE_SIGNING_ALLOWED=NO build

# Release archive, release check, upload to TestFlight (ios/testflight.sh).
ios-testflight:
	ios/testflight.sh

clean:
	rm -rf bin ios/WeHelp.xcodeproj
