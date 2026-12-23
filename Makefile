.PHONY: all compile test test-all eunit ct e2e check fmt fmt-check dialyzer xref rel docker up down shell clean

all: compile

compile:
	rebar3 compile

## Unit tests + Common Test (integration groups skip without Postgres/RabbitMQ)
test: eunit ct

## Unit + integration tests with Postgres/RabbitMQ started and stopped for you
test-all:
	docker compose up -d --wait postgres rabbitmq
	$(MAKE) test; status=$$?; docker compose down; exit $$status

eunit:
	rebar3 eunit

ct:
	rebar3 ct --cover

## Opt-in MongooseIM 5.1.0 Docker E2E Common Test suite
e2e:
	MONGOOSEIM_E2E=true rebar3 ct --suite=test/notifier_mongooseim_e2e_SUITE

## Everything CI runs (needs Docker for the integration tests)
check: fmt-check compile xref dialyzer test-all

fmt:
	rebar3 fmt

fmt-check:
	rebar3 fmt --check

dialyzer:
	rebar3 dialyzer

xref:
	rebar3 xref

rel:
	rebar3 as prod release

shell:
	rebar3 shell

docker:
	docker build -t erlang-notifier .

## Local Postgres + RabbitMQ for the integration tests
up:
	docker compose up -d postgres rabbitmq

down:
	docker compose down

clean:
	rm -rf _build
