.PHONY: app run test

app:
	./scripts/build-app.sh

run:
	./scripts/run.sh $(ARGS)

test:
	swift test --no-parallel
